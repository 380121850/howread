/**
 * Round 8: Online cache reading (port of Android com.foobnix.remote).
 *
 *remote://<type>/<serverId>/<encodedFileUrl> unified URI scheme; random-access
 * sources per protocol — WebDAV (HTTP Range), SMB (libsmb2 via native
 * smbOpenAsync/smbReadAtAsync) and SFTP (libssh2 via native
 * sftpConnectAsync/sftpReadAtAsync); two-level block cache (memory LRU + disk
 * data.bin/blocks.bin/meta.json); RemoteSession block assembly with P2
 * prefetch and P3 whole-book filler; format tiering / DRM probes (MOBI head +
 * EPUB encryption.xml) / whole-book fetch (Android RemoteBookOpener) and the
 * remote books store (Android RemoteScanner) live here too.
 */
import http from '@ohos.net.http';
import connection from '@ohos.net.connection';
import fs from '@ohos.file.fs';
import util from '@ohos.util';
import cryptoFramework from '@ohos.security.cryptoFramework';
import preferences from '@ohos.data.preferences';
import {
  smbOpenAsync, smbReadAtAsync, smbCloseAsync, smbListAsync,
  sftpConnectAsync, sftpOpenAsync, sftpReadAtAsync, sftpListAsync, sftpHomeAsync, sftpCloseAsync
} from 'libmupdf_napi.so';
import { DavServer, getDavServers, SmbServer, getSmbServers, SftpServer, getSftpServers } from './Servers';
import { ReaderSettings, loadSettings } from './Settings';


/* ---- HowRead page-tree sidecar (pagemap.bin; Android MuPdfDocument parity).
 * Remote pdf page index -> xref object number (+ per-page sizes), persisted
 * beside the block cache so a cached book reopens with zero page-tree
 * traffic. Layout (big-endian, matches Android's DataOutputStream output):
 * u32 'PGM1' | i64 fileSize | u16 tagLen + tag bytes | i32 n + n*i32 nums |
 * i32 m + m*2*i32 (w,h) ---- */

export interface PageTreeSidecar {
  nums: number[];
  sizes: number[];
}

export function pageMapPathOf(ctx: Context, cacheKey: string): string {
  return bookDirOf(ctx, cacheKey) + '/pagemap.bin';
}

/** Read + validate the sidecar against the file's size and version tag. */
export async function readPageTreeSidecar(ctx: Context, cacheKey: string, size: number,
  versionTag: string): Promise<PageTreeSidecar | null> {
  try {
    const path: string = pageMapPathOf(ctx, cacheKey);
    if (!fs.accessSync(path)) {
      return null;
    }
    const stat = fs.statSync(path);
    const buf = new ArrayBuffer(stat.size);
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    const dv = new DataView(buf);
    if (dv.getUint32(0, false) !== 0x50474D31 || stat.size < 18) {
      return null;
    }
    const fSize = dv.getInt32(4, false) * 4294967296 + dv.getUint32(8, false);
    const tagLen = dv.getUint16(12, false);
    if (14 + tagLen > stat.size) {
      return null;
    }
    const tag = new util.TextDecoder('utf-8').decodeToString(new Uint8Array(buf, 14, tagLen));
    if (fSize !== size || tag !== versionTag) {
      return null; /* stale sidecar for another file version */
    }
    let off = 14 + tagLen;
    const n = dv.getInt32(off, false);
    off += 4;
    if (n <= 0 || n > 1000000 || off + n * 4 > stat.size) {
      return null;
    }
    const nums: number[] = [];
    for (let i = 0; i < n; i++) {
      nums.push(dv.getInt32(off, false));
      off += 4;
    }
    const sizes: number[] = [];
    if (off + 4 <= stat.size) {
      const m = dv.getInt32(off, false);
      off += 4;
      if (m > 0 && m <= 1000000 && off + m * 8 <= stat.size) {
        for (let i = 0; i < m * 2; i++) {
          sizes.push(dv.getInt32(off, false));
          off += 4;
        }
      }
    }
    return { nums: nums, sizes: sizes };
  } catch (e) {
    return null;
  }
}

/** Persist the page map (+ optional [w,h] pairs) for this file version. */
export async function writePageTreeSidecar(ctx: Context, cacheKey: string, size: number,
  versionTag: string, nums: number[], sizes: number[]): Promise<void> {
  try {
    if (nums.length === 0) {
      return;
    }
    const tagLen = Math.min(versionTag.length, 255);
    const total = 14 + tagLen + 8 + nums.length * 4 + 4 + sizes.length * 4;
    const buf = new ArrayBuffer(total);
    const dv = new DataView(buf);
    const u8 = new Uint8Array(buf);
    dv.setUint32(0, 0x50474D31, false);
    dv.setInt32(4, Math.floor(size / 4294967296), false);
    dv.setUint32(8, size % 4294967296, false);
    dv.setUint16(12, tagLen, false);
    for (let i = 0; i < tagLen; i++) {
      u8[14 + i] = versionTag.charCodeAt(i) & 0xFF;
    }
    let off = 14 + tagLen;
    dv.setInt32(off, nums.length, false);
    off += 4;
    for (let i = 0; i < nums.length; i++) {
      dv.setInt32(off, nums[i], false);
      off += 4;
    }
    dv.setInt32(off, Math.floor(sizes.length / 2), false);
    off += 4;
    for (let i = 0; i < sizes.length; i++) {
      dv.setInt32(off, sizes[i], false);
      off += 4;
    }
    const dir: string = bookDirOf(ctx, cacheKey);
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    const f = fs.openSync(pageMapPathOf(ctx, cacheKey),
      fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, buf);
    fs.closeSync(f);
    console.info(`[RemoteBook] pagemap saved: ${nums.length} pages`);
  } catch (e) {
    console.error('[RemoteBook] pagemap save failed');
  }
}

const REMOTE_PREF_NAME = 'librera_remote';
const REMOTE_BOOKS_KEY = 'books';

export const REMOTE_PREFIX = 'remote://';

/** %XX decode that never throws: malformed names (e.g. "进度50%.pdf")
 *  fall back to the raw string (Android 2026-09-13 fix parity). */
function davDecodeSafe(s: string): string {
  try {
    return decodeURIComponent(s);
  } catch (e) {
    return s;
  }
}

/* ---- URI scheme ---- */

export interface RemoteUriParts {
  type: string;
  serverId: string;
  fileUrl: string;
}

export function buildRemoteUri(type: string, serverId: string, fileUrl: string): string {
  return REMOTE_PREFIX + type + '/' + serverId + '/' + encodeURIComponent(fileUrl);
}

export function parseRemoteUri(uri: string): RemoteUriParts | null {
  if (!uri.startsWith(REMOTE_PREFIX)) {
    return null;
  }
  const rest: string = uri.substring(REMOTE_PREFIX.length);
  const slash1: number = rest.indexOf('/');
  if (slash1 < 0) {
    return null;
  }
  const slash2: number = rest.indexOf('/', slash1 + 1);
  if (slash2 < 0) {
    return null;
  }
  try {
    return {
      type: rest.substring(0, slash1),
      serverId: rest.substring(slash1 + 1, slash2),
      fileUrl: decodeURIComponent(rest.substring(slash2 + 1))
    };
  } catch (e) {
    return null;
  }
}

/** Resolve the WebDAV server credentials stored under the uri's serverId. */
export async function resolveWebDavServer(ctx: Context, serverId: string): Promise<DavServer | null> {
  const servers: DavServer[] = await getDavServers(ctx);
  for (let i = 0; i < servers.length; i++) {
    const id: string = await serverIdOf(servers[i].url);
    if (id === serverId) {
      return servers[i];
    }
  }
  return null;
}

/** Canonical host:port identity of an SMB server (serverId key). */
export function smbHostPort(host: string, port: number): string {
  return host + ':' + (port > 0 ? port : 445);
}

/** Canonical host:port identity of an SFTP server (serverId key). */
export function sftpHostPort(host: string, port: number): string {
  return host + ':' + (port > 0 ? port : 22);
}

/** Resolve the SMB server stored under the uri's serverId (key = host:port). */
export async function resolveSmbServer(ctx: Context, serverId: string): Promise<SmbServer | null> {
  const servers: SmbServer[] = await getSmbServers(ctx);
  for (let i = 0; i < servers.length; i++) {
    const id: string = await serverIdOf(smbHostPort(servers[i].host, servers[i].port));
    if (id === serverId) {
      return servers[i];
    }
  }
  return null;
}

/** Resolve the SFTP server stored under the uri's serverId (key = host:port). */
export async function resolveSftpServer(ctx: Context, serverId: string): Promise<SftpServer | null> {
  const servers: SftpServer[] = await getSftpServers(ctx);
  for (let i = 0; i < servers.length; i++) {
    const id: string = await serverIdOf(sftpHostPort(servers[i].host, servers[i].port));
    if (id === serverId) {
      return servers[i];
    }
  }
  return null;
}

export async function serverIdOf(serverUrl: string): Promise<string> {
  const hex: string = await sha256Hex(serverUrl);
  return hex.substring(0, 12);
}

export async function sha256Hex(input: string): Promise<string> {
  const md = cryptoFramework.createMd('SHA256');
  const enc = new util.TextEncoder();
  await md.update({ data: enc.encode(input) });
  const blob = await md.digest();
  const arr: Uint8Array = new Uint8Array(blob.data);
  let hex = '';
  for (let i = 0; i < arr.length; i++) {
    hex += arr[i].toString(16).padStart(2, '0');
  }
  return hex;
}

/* ---- Format tiers (Android RemoteBook.isDirectOpen / isHeavyFormat) ---- */

/* 0.9.25 P0-1 (report 2026-11-05 section six): txt streams directly - the
 * engine txt handler opens the remote fz_stream INCREMENTALLY (txt-chunk-doc
 * keeps the stream and reads 256KB chunk by chunk, GBK transcoding included),
 * so a remote TXT shows its first page without fetching the whole book
 * (Android round-12 parity). fb2/html/mobi stay fetch-then-open: their
 * handlers slurp the stream whole (fz_read_all), streaming buys nothing. */
const DIRECT_OPEN_EXTS: string[] = ['pdf', 'epub', 'txt', 'cbz', 'xps', 'oxps'];
const SIMPLE_FETCH_EXTS: string[] = ['html', 'htm', 'fb2', 'rtf'];
/** heavy formats: whole-book download only (online parse cost too high) */
const HEAVY_EXTS: string[] = ['mobi', 'azw', 'azw3', 'azw4', 'prc', 'djvu', 'cbr', 'doc', 'docx',
  'mht', 'mhtml', 'tiff', 'tif', 'epub2', 'fbd', 'zip', 'okular'];
/** page-image formats use 1MB blocks (Android RemoteBookSession.isPageFormat) */
const PAGE_FORMAT_EXTS: string[] = ['pdf', 'cbz', 'xps', 'oxps', 'djvu'];

/* 0.9.25 P0-4: formats the engine cannot open in the HarmonyOS build - a
 * whole-book download would end on an un-openable file (djvu/cbr never had
 * a handler; azw3 has no KF8 branch; legacy .doc has no Word handler and
 * openConverted() only covers docx/rtf/odt; azw device-probed 0.9.25:
 * seeded local open -> book_open_fail err=1, while prc/mobi open fine).
 * Remote clicks now hint first and offer a local-only download. */
/* P2-12 (0.9.37): djvu left the list - the engine opens DjVu through
 * djvulibre (HR_DJVU handler); remote clicks take the HEAVY
 * download-then-open flow and the local open succeeds. */
/* 0.9.72: azw3/azw/cbr/doc are handled by the libhrfmt converters now, so
 * nothing is blocked here anymore (kept as the extension point). */
const ENGINE_UNSUPPORTED_EXTS: string[] = [];

export function isEngineUnsupportedExt(ext: string): boolean {
  return ENGINE_UNSUPPORTED_EXTS.indexOf(ext) >= 0;
}

export function fileExtOf(name: string): string {
  const dot: number = name.lastIndexOf('.');
  if (dot < 0 || dot === name.length - 1) {
    return '';
  }
  return name.substring(dot + 1).toLowerCase();
}

export function isDirectOpenExt(ext: string): boolean {
  return DIRECT_OPEN_EXTS.indexOf(ext) >= 0;
}

export function isSimpleFetchExt(ext: string): boolean {
  return SIMPLE_FETCH_EXTS.indexOf(ext) >= 0;
}

export function isHeavyExt(ext: string): boolean {
  return HEAVY_EXTS.indexOf(ext) >= 0;
}

export function isPageFormatExt(ext: string): boolean {
  return PAGE_FORMAT_EXTS.indexOf(ext) >= 0;
}

/* 0.9.6 single metered gate (Android isMeteredNetwork): a cellular bearer is
 * metered; probe failure or no default network counts as not metered
 * (fail-open, same as the Android catch path). */
export async function isMeteredNetwork(): Promise<boolean> {
  try {
    const has: boolean = await connection.hasDefaultNet();
    if (!has) {
      return false;
    }
    const handle: connection.NetHandle = await connection.getDefaultNet();
    const cap: connection.NetCapabilities = await connection.getNetCapabilities(handle);
    return cap.bearerTypes.indexOf(connection.NetBearType.BEARER_CELLULAR) >= 0;
  } catch (e) {
    return false;
  }
}

/* android RemoteBookSession.clampPct parity: <=0 -> default, capped at 90 */
function clampWindowPct(v: number, def: number): number {
  if (v <= 0) {
    return def;
  }
  return Math.min(90, v);
}

/* ---- cache settings snapshot (Android AppState.remote*) ---- */

export interface RemoteCacheSettings {
  onlineFirst: boolean;
  cacheMaxMB: number;
  /* 0.9.6 merged switch: when true, prefetch AND whole-book fill are
   * wifi-only (single metered gate, Android 2026-09-17 parity) */
  prefetchWifiOnly: boolean;
  wholeBookThresholdMB: number;
  /** window fill before/after the reading position in % for books above
   *  the threshold (android remoteWindowBeforePct/AfterPct) */
  windowBeforePct: number;
  windowAfterPct: number;
  retryCount: number;
  retryIntervalMs: number;
}

export async function loadRemoteCacheSettings(ctx: Context): Promise<RemoteCacheSettings> {
  try {
    const s: ReaderSettings = await loadSettings(ctx);
    return {
      onlineFirst: s.remoteOnlineFirst,
      cacheMaxMB: s.remoteCacheMaxMB > 0 ? s.remoteCacheMaxMB : 500,
      prefetchWifiOnly: s.remotePrefetchWifiOnly,
      wholeBookThresholdMB: s.remoteWholeBookThresholdMB,
      windowBeforePct: s.remoteWindowBeforePct,
      windowAfterPct: s.remoteWindowAfterPct,
      retryCount: s.remoteRetryCount,
      retryIntervalMs: s.remoteRetryIntervalMs
    };
  } catch (e) {
    return {
      onlineFirst: true,
      cacheMaxMB: 500,
      prefetchWifiOnly: true,
      wholeBookThresholdMB: 20,
      windowBeforePct: 20,
      windowAfterPct: 30,
      retryCount: 3,
      retryIntervalMs: 100
    };
  }
}

/* ---- Random-access sources (Android RemoteDataSource) ---- */

export interface RemoteProbe {
  size: number;
  versionTag: string;
  supportsRange: boolean;
}

/** A protocol-agnostic random-access file source. */
export interface RemoteFileSource {
  probe(): Promise<RemoteProbe | null>;
  readAt(offset: number, len: number): Promise<ArrayBuffer>;
  /** release the underlying connection (no-op for WebDAV) */
  close(): Promise<void>;
}

function respHeader(header: Object, name: string): string {
  try {
    const h = header as Record<string, string>;
    const lower = name.toLowerCase();
    for (const k of Object.keys(h)) {
      if (k.toLowerCase() === lower) {
        return String(h[k]);
      }
    }
  } catch (e) { /* ignore */ }
  return '';
}

export class WebDavFileSource implements RemoteFileSource {
  private fileUrl: string;
  private user: string;
  private password: string;
  private retryCount: number;
  private retryIntervalMs: number;

  constructor(fileUrl: string, user: string, password: string, retryCount: number, retryIntervalMs: number) {
    this.fileUrl = fileUrl;
    this.user = user;
    this.password = password;
    this.retryCount = retryCount;
    this.retryIntervalMs = retryIntervalMs;
  }

  private authHeader(): string {
    if (this.user.length === 0 && this.password.length === 0) {
      return '';
    }
    const raw: string = this.user + ':' + this.password;
    const arr: number[] = [];
    for (let i = 0; i < raw.length; i++) {
      arr.push(raw.charCodeAt(i) & 0xff);
    }
    return 'Basic ' + new util.Base64Helper().encodeToStringSync(new Uint8Array(arr));
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  private async getRange(offset: number, len: number): Promise<ArrayBuffer> {
    const hdr: Record<string, string> = {
      'Range': `bytes=${offset}-${offset + len - 1}`
    };
    const auth: string = this.authHeader();
    if (auth.length > 0) {
      hdr['Authorization'] = auth;
    }
    const req = http.createHttp();
    try {
      const resp = await req.request(this.fileUrl, {
        method: http.RequestMethod.GET,
        header: hdr,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 15000,
        readTimeout: 30000
      });
      if (resp.responseCode === 206 || (resp.responseCode === 200 && offset === 0)) {
        return resp.result as ArrayBuffer;
      }
      throw new Error(`HTTP ${resp.responseCode}`);
    } finally {
      req.destroy();
    }
  }

  /** Probe size / versionTag / Range support (Android open(): Range bytes=0-0). */
  async probe(): Promise<RemoteProbe | null> {
    const hdr: Record<string, string> = { 'Range': 'bytes=0-0' };
    const auth: string = this.authHeader();
    if (auth.length > 0) {
      hdr['Authorization'] = auth;
    }
    const req = http.createHttp();
    try {
      const resp = await req.request(this.fileUrl, {
        method: http.RequestMethod.GET,
        header: hdr,
        connectTimeout: 15000,
        readTimeout: 30000
      });
      const code: number = resp.responseCode;
      if (code !== 206 && code !== 200) {
        return null;
      }
      let size = 0;
      let supportsRange = false;
      if (code === 206) {
        supportsRange = true;
        /* Content-Range: bytes 0-0/<total> */
        const cr: string = respHeader(resp.header, 'Content-Range');
        const slash: number = cr.lastIndexOf('/');
        if (slash >= 0 && cr.substring(slash + 1) !== '*') {
          size = parseInt(cr.substring(slash + 1), 10);
        }
      }
      if (size <= 0) {
        const cl: string = respHeader(resp.header, 'Content-Length');
        if (cl.length > 0) {
          size = parseInt(cl, 10);
        }
      }
      if (size <= 0) {
        return null; /* streaming needs a known size; caller falls back to download */
      }
      let versionTag: string = respHeader(resp.header, 'ETag');
      if (versionTag.length === 0) {
        const lm: string = respHeader(resp.header, 'Last-Modified');
        versionTag = lm.length > 0 ? lm : `size-${size}`;
      }
      return { size: size, versionTag: versionTag, supportsRange: supportsRange };
    } catch (e) {
      return null;
    } finally {
      req.destroy();
    }
  }

  /** Random read with retry + exponential backoff (Android RemoteRetry). */
  async readAt(offset: number, len: number): Promise<ArrayBuffer> {
    let lastErr: Error | undefined = undefined;
    const attempts: number = Math.max(1, this.retryCount);
    for (let attempt = 0; attempt < attempts; attempt++) {
      try {
        return await this.getRange(offset, len);
      } catch (e) {
        lastErr = e as Error;
        if (attempt + 1 < attempts && this.retryIntervalMs > 0) {
          await this.sleep(this.retryIntervalMs * Math.pow(2, attempt));
        }
      }
    }
    throw lastErr !== undefined ? lastErr : new Error('readAt failed');
  }

  async close(): Promise<void> {
  }
}

/* ---- SMB random-access source (Android SmbDataSource via libsmb2) ---- */

export class SmbFileSource implements RemoteFileSource {
  private server: string;
  private share: string;
  private path: string;
  private user: string;
  private domain: string;
  private password: string;
  private handle: number = 0; /* 0 = not open */
  private size: number = 0;

  constructor(server: string, share: string, path: string, user: string, domain: string, password: string) {
    this.server = server;
    this.share = share;
    this.path = path;
    this.user = user;
    this.domain = domain;
    this.password = password;
  }

  /** Open the file + stat (SMB needs no Range probe; random reads are native). */
  async probe(): Promise<RemoteProbe | null> {
    try {
      await this.close();
      const res: string = await smbOpenAsync(this.server, this.share, this.path, this.user, this.domain, this.password);
      const obj = JSON.parse(res) as Record<string, number>;
      this.handle = obj.handle;
      this.size = obj.size;
      if (this.size <= 0) {
        return null;
      }
      return { size: this.size, versionTag: `size-${this.size}-${obj.mtime}`, supportsRange: true };
    } catch (e) {
      this.handle = 0;
      throw e as Error; /* auth/network classification lives in the error code */
    }
  }

  async readAt(offset: number, len: number): Promise<ArrayBuffer> {
    if (this.handle === 0) {
      const p: RemoteProbe | null = await this.probe();
      if (p === null) {
        throw new Error('SMB_ERROR: cannot reopen file');
      }
    }
    try {
      return await smbReadAtAsync(this.handle, offset, len);
    } catch (e) {
      /* native already retried once on a fresh connection; last resort: full reopen */
      const p: RemoteProbe | null = await this.probe();
      if (p === null) {
        throw e as Error;
      }
      return await smbReadAtAsync(this.handle, offset, len);
    }
  }

  async close(): Promise<void> {
    if (this.handle !== 0) {
      const h: number = this.handle;
      this.handle = 0;
      try {
        await smbCloseAsync(h);
      } catch (e) { /* ignore */ }
    }
  }
}

/* ---- SFTP random-access source (Android SftpDataSource via libssh2) ---- */

export class SftpFileSource implements RemoteFileSource {
  private host: string;
  private port: number;
  private user: string;
  private password: string;
  private keyPath: string;
  private keyPass: string;
  private trustAll: boolean;
  private expectFp: string;
  /** TOFU: SHA-256 host key fingerprint from the most recent connect. */
  fingerprint: string = '';
  private handle: number = 0; /* 0 = not connected */
  private size: number = 0;

  constructor(host: string, port: number, user: string, password: string, keyPath: string,
    keyPass: string, trustAll: boolean, expectFp: string) {
    this.host = host;
    this.port = port > 0 ? port : 22;
    this.user = user;
    this.password = password;
    this.keyPath = keyPath;
    this.keyPass = keyPass;
    this.trustAll = trustAll;
    this.expectFp = expectFp;
  }

  /** Connect + open the file + stat. Updates `fingerprint` for TOFU storage. */
  async probe(): Promise<RemoteProbe | null> {
    await this.close();
    const res: string = await sftpConnectAsync(this.host, this.port, this.user, this.password,
      this.keyPath, this.keyPass, this.trustAll, this.expectFp);
    const conn = JSON.parse(res) as Record<string, ESObject>;
    this.handle = conn['handle'] as number;
    this.fingerprint = conn['fingerprint'] as string;
    const st: string = await sftpOpenAsync(this.handle, this.pathOf());
    const meta = JSON.parse(st) as Record<string, number>;
    this.size = meta.size;
    if (this.size <= 0) {
      return null;
    }
    return { size: this.size, versionTag: `size-${this.size}-${meta.mtime}`, supportsRange: true };
  }

  /** The file path is carried in the uri (serverId/host identity aside);
   * the caller re-creates the source per book, so openPath is set externally. */
  openPath: string = '';

  private pathOf(): string {
    return this.openPath.length > 0 ? this.openPath : '/';
  }

  async readAt(offset: number, len: number): Promise<ArrayBuffer> {
    if (this.handle === 0) {
      const p: RemoteProbe | null = await this.probe();
      if (p === null) {
        throw new Error('SFTP_ERROR: cannot reopen file');
      }
    }
    try {
      return await sftpReadAtAsync(this.handle, offset, len);
    } catch (e) {
      const p: RemoteProbe | null = await this.probe();
      if (p === null) {
        throw e as Error;
      }
      return await sftpReadAtAsync(this.handle, offset, len);
    }
  }

  async close(): Promise<void> {
    if (this.handle !== 0) {
      const h: number = this.handle;
      this.handle = 0;
      try {
        await sftpCloseAsync(h);
      } catch (e) { /* ignore */ }
    }
  }
}

/* ---- Directory listing over native clients (Android SmbClient/SftpClient) ---- */

function listJsonToEntries(json: string): DavListEntry[] {
  const raw = JSON.parse(json) as Array<Record<string, ESObject>>;
  const out: DavListEntry[] = [];
  for (let i = 0; i < raw.length; i++) {
    out.push({
      name: raw[i]['name'] as string,
      isDir: raw[i]['isDir'] as boolean,
      size: raw[i]['size'] as number
    });
  }
  out.sort((a: DavListEntry, b: DavListEntry): number => {
    if (a.isDir !== b.isDir) {
      return a.isDir ? -1 : 1;
    }
    return a.name.localeCompare(b.name);
  });
  return out;
}

/** List an SMB directory. Throws Error('SMB_AUTH: ..' | 'SMB_ERROR: ..'). */
export async function smbListDir(server: string, share: string, path: string, user: string,
  domain: string, password: string): Promise<DavListEntry[]> {
  const json: string = await smbListAsync(server, share, path, user, domain, password);
  return listJsonToEntries(json);
}

/** List an SFTP directory. Throws Error('SFTP_AUTH: ..' | 'SFTP_ERROR: ..'). */
export async function sftpListDir(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string,
  path: string): Promise<DavListEntry[]> {
  const json: string = await sftpListAsync(host, port, user, password, keyPath, keyPass, trustAll, expectFp, path);
  return listJsonToEntries(json);
}

/** One-shot connect to read the host key fingerprint (TOFU persist), then close. */
export async function sftpProbeFingerprint(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string): Promise<string> {
  const res: string = await sftpConnectAsync(host, port, user, password, keyPath, keyPass, trustAll, expectFp);
  const conn = JSON.parse(res) as Record<string, ESObject>;
  const fp: string = conn['fingerprint'] as string;
  const h: number = conn['handle'] as number;
  try {
    await sftpCloseAsync(h);
  } catch (e) { /* ignore */ }
  return fp;
}

/** Resolve the user's home directory (absolute path) via a one-shot connection. */
export async function sftpHomeOf(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string): Promise<string> {
  const res: string = await sftpConnectAsync(host, port, user, password, keyPath, keyPass, trustAll, expectFp);
  const conn = JSON.parse(res) as Record<string, ESObject>;
  const h: number = conn['handle'] as number;
  try {
    return await sftpHomeAsync(h);
  } finally {
    try {
      await sftpCloseAsync(h);
    } catch (e) { /* ignore */ }
  }
}

/* ---- EPUB DRM pre-probe (zip central directory -> META-INF/encryption.xml) ---- */

function u16le(b: Uint8Array, off: number): number {
  return b[off] | (b[off + 1] << 8);
}

function u32le(b: Uint8Array, off: number): number {
  return (b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24)) >>> 0;
}

/**
 * Detect an encrypted EPUB by scanning the zip central directory (at the end
 * of the file — the tech doc's tail-first strategy) for META-INF/encryption.xml.
 * readAt(offset, len) must return up to len bytes; `size` is the remote file
 * size. Returns false on any parse failure (treat as unencrypted, like Android).
 */
export async function epubIsEncrypted(readAt: (offset: number, len: number) => Promise<ArrayBuffer>,
  size: number): Promise<boolean> {
  if (size < 64) {
    return false;
  }
  try {
    const tailLen: number = Math.min(65536, size);
    const tail: ArrayBuffer = await readAt(size - tailLen, tailLen);
    const b: Uint8Array = new Uint8Array(tail);
    /* locate the End Of Central Directory record (signature PK\5\6), scanning back */
    let eocd = -1;
    for (let i = b.length - 22; i >= 0; i--) {
      if (b[i] === 0x50 && b[i + 1] === 0x4b && b[i + 2] === 0x05 && b[i + 3] === 0x06) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) {
      return false;
    }
    const cdOffset: number = u32le(b, eocd + 16);
    const cdSize: number = u32le(b, eocd + 12);
    if (cdOffset <= 0 || cdOffset >= size || cdSize <= 0) {
      return false;
    }
    let cd: Uint8Array;
    if (cdOffset >= size - tailLen) {
      const base: number = size - tailLen;
      cd = b.subarray(cdOffset - base, Math.min(b.length, cdOffset - base + cdSize));
    } else {
      const want: number = Math.min(cdSize, 4 * 1024 * 1024);
      cd = new Uint8Array(await readAt(cdOffset, want));
    }
    /* walk central directory entries: sig PK\1\2, name at +46 */
    let p = 0;
    while (p + 46 <= cd.length) {
      if (!(cd[p] === 0x50 && cd[p + 1] === 0x4b && cd[p + 2] === 0x01 && cd[p + 3] === 0x02)) {
        break;
      }
      const nameLen: number = u16le(cd, p + 28);
      if (p + 46 + nameLen > cd.length) {
        break;
      }
      let name = '';
      for (let i = 0; i < nameLen; i++) {
        name += String.fromCharCode(cd[p + 46 + i]);
      }
      if (name.toLowerCase() === 'meta-inf/encryption.xml') {
        return true;
      }
      p += 46 + nameLen + u16le(cd, p + 30) + u16le(cd, p + 32) + u16le(cd, p + 34);
    }
    return false;
  } catch (e) {
    return false;
  }
}

/* ---- Two-level block cache (Android BlockCacheStore) ---- */

export interface RemoteBookMeta {
  size: number;
  versionTag: string;
  blockSize: number;
  fullyCached: boolean;
}

const MEM_BLOCK_LIMIT = 128;
const MEM_BYTE_LIMIT = 32 * 1024 * 1024;

export function remoteRoot(ctx: Context): string {
  return ctx.filesDir + '/Remote';
}

export function bookDirOf(ctx: Context, cacheKey: string): string {
  return remoteRoot(ctx) + '/' + cacheKey;
}

function sleepMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(() => {
      resolve();
    }, ms);
  });
}

export class BlockCacheStore {
  private ctx: Context;
  private dir: string;
  meta: RemoteBookMeta;
  private bitmap: Uint8Array = new Uint8Array(0);
  private blockCount: number = 0;
  private mem: Map<number, Uint8Array> = new Map(); /* insertion order = LRU order */
  private memBytes = 0;
  private dataFd: number = -1;
  /* 0.9.27 P2-15: crc.bin fd, one LE u32 per block (old caches lack the
   * file entirely - checksumming is skipped until blocks get rewritten) */
  private crcFd: number = -1;
  private inflight: Map<number, Promise<ArrayBuffer>> = new Map();

  constructor(ctx: Context, cacheKey: string) {
    this.ctx = ctx;
    this.dir = bookDirOf(ctx, cacheKey);
    this.meta = { size: 0, versionTag: '', blockSize: 1024 * 1024, fullyCached: false };
  }

  /** Read meta.json; null when no cache exists yet. */
  static async readMeta(ctx: Context, cacheKey: string): Promise<RemoteBookMeta | null> {
    try {
      const path: string = bookDirOf(ctx, cacheKey) + '/meta.json';
      if (!fs.accessSync(path)) {
        return null;
      }
      const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(path);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const obj = JSON.parse(new util.TextDecoder('utf-8').decodeToString(new Uint8Array(buf))) as RemoteBookMeta;
      return obj;
    } catch (e) {
      return null;
    }
  }

  /** Load or (re)create the cache. Wipes the dir when version/blockSize changed. */
  async loadOrCreate(size: number, versionTag: string, blockSize: number): Promise<void> {
    const old = await BlockCacheStore.readMeta(this.ctx, this.dir.substring(this.dir.lastIndexOf('/') + 1));
    const incompatible = old !== null &&
      (old.versionTag !== versionTag || old.blockSize !== blockSize || old.size !== size);
    if (old === null || incompatible) {
      /* fresh / invalidated: rebuild the directory */
      try {
        if (fs.accessSync(this.dir)) {
          fs.rmdirSync(this.dir);
        }
      } catch (e) { /* ignore */ }
      this.meta = { size: size, versionTag: versionTag, blockSize: blockSize, fullyCached: false };
    } else {
      this.meta = old;
    }
    this.blockCount = Math.ceil(size / this.meta.blockSize);
    this.bitmap = new Uint8Array(this.blockCount);
    try {
      if (!fs.accessSync(this.dir)) {
        fs.mkdirSync(this.dir, true);
      }
    } catch (e) { /* exists */ }
    /* load existing bitmap */
    try {
      const bmpPath: string = this.dir + '/blocks.bin';
      if (fs.accessSync(bmpPath)) {
        const f = fs.openSync(bmpPath, fs.OpenMode.READ_ONLY);
        const stat = fs.statSync(bmpPath);
        const n: number = Math.min(stat.size, this.blockCount);
        if (n > 0) {
          const buf = new ArrayBuffer(n);
          fs.readSync(f.fd, buf);
          this.bitmap.set(new Uint8Array(buf).subarray(0, n), 0);
        }
        fs.closeSync(f);
      }
    } catch (e) { /* ignore */ }
    /* validate data.bin actually holds the blocks the bitmap claims:
     * a truncated/corrupt data file must not serve zero-filled "good" blocks
     * (Android 2026-09-13 fix parity) */
    try {
      const dataPath: string = this.dir + '/data.bin';
      let claimedEnd: number = 0;
      for (let i = 0; i < this.blockCount; i++) {
        if (this.bitmap[i] === 1) {
          claimedEnd = (i + 1) * this.meta.blockSize;
        }
      }
      let actual: number = 0;
      if (fs.accessSync(dataPath)) {
        actual = fs.statSync(dataPath).size;
      }
      if (claimedEnd > 0 && actual < claimedEnd) {
        this.bitmap = new Uint8Array(this.blockCount);
        console.warn('[RemoteBook] data.bin smaller than bitmap claims; bitmap reset');
      }
    } catch (_e) { /* probe failure: keep as-is */ }
    /* (re)write meta */
    await this.flushMeta();
  }

  async flushMeta(): Promise<void> {
    try {
      const json: string = JSON.stringify(this.meta);
      const f = fs.openSync(this.dir + '/meta.json',
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, json);
      fs.closeSync(f);
    } catch (e) { /* ignore */ }
  }

  private async persistBitmap(): Promise<void> {
    try {
      const f = fs.openSync(this.dir + '/blocks.bin',
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, this.bitmap.buffer);
      fs.closeSync(f);
    } catch (e) { /* ignore */ }
  }

  private async openDataFd(): Promise<number> {
    if (this.dataFd < 0) {
      this.dataFd = fs.openSync(this.dir + '/data.bin',
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE).fd;
    }
    return this.dataFd;
  }

  hasBlock(bi: number): boolean {
    return bi >= 0 && bi < this.blockCount && this.bitmap[bi] === 1;
  }

  private memGet(bi: number): Uint8Array | undefined {
    const v = this.mem.get(bi);
    if (v !== undefined) {
      /* touch: re-insert to move to MRU position */
      this.mem.delete(bi);
      this.mem.set(bi, v);
    }
    return v;
  }

  private memPut(bi: number, data: Uint8Array): void {
    if (this.mem.has(bi)) {
      this.memBytes -= this.mem.get(bi)!.byteLength;
      this.mem.delete(bi);
    }
    this.mem.set(bi, data);
    this.memBytes += data.byteLength;
    while (this.mem.size > MEM_BLOCK_LIMIT ||
      (this.memBytes > MEM_BYTE_LIMIT && this.mem.size > 1)) {
      const oldest: number | undefined = this.mem.keys().next().value;
      if (oldest === undefined) {
        break;
      }
      this.memBytes -= this.mem.get(oldest)!.byteLength;
      this.mem.delete(oldest);
    }
  }

  private async diskReadBlock(bi: number): Promise<ArrayBuffer | null> {
    if (!this.hasBlock(bi)) {
      return null;
    }
    try {
      const fd = await this.openDataFd();
      const bs = this.meta.blockSize;
      const off = bi * bs;
      const want: number = Math.min(bs, this.meta.size - off);
      const buf = new ArrayBuffer(want);
      fs.readSync(fd, buf, { offset: off });
      return buf;
    } catch (e) {
      return null;
    }
  }

  private async diskWriteBlock(bi: number, data: ArrayBuffer): Promise<void> {
    try {
      const fd = await this.openDataFd();
      fs.writeSync(fd, data, { offset: bi * this.meta.blockSize });
      /* 0.9.27 P2-15: record the block checksum (best effort) */
      try {
        const cfd = await this.openCrcFd();
        const cb = new ArrayBuffer(4);
        new DataView(cb).setUint32(0, crc32Of(new Uint8Array(data)), true);
        fs.writeSync(cfd, cb, { offset: bi * 4 });
      } catch (e) { /* checksums are optional */ }
      if (bi < this.blockCount && this.bitmap[bi] !== 1) {
        this.bitmap[bi] = 1;
        await this.persistBitmap();
      }
    } catch (e) { /* ignore */ }
  }

  private async openCrcFd(): Promise<number> {
    if (this.crcFd < 0) {
      this.crcFd = fs.openSync(this.dir + '/crc.bin',
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE).fd;
    }
    return this.crcFd;
  }

  /** 0.9.27 P2-15: true when the on-disk block matches its recorded CRC
   * (or when no checksum is recorded - legacy caches stay readable). */
  private crcMatches(bi: number, data: ArrayBuffer): boolean {
    try {
      if (!fs.accessSync(this.dir + '/crc.bin')) {
        return true;
      }
      const st = fs.statSync(this.dir + '/crc.bin');
      if (st.size < (bi + 1) * 4) {
        return true; /* no record for this block yet */
      }
      const cb = new ArrayBuffer(4);
      const fd: number = fs.openSync(this.dir + '/crc.bin', fs.OpenMode.READ_ONLY).fd;
      try {
        fs.readSync(fd, cb, { offset: bi * 4 });
      } finally {
        fs.closeSync(fd);
      }
      return new DataView(cb).getUint32(0, true) === crc32Of(new Uint8Array(data));
    } catch (e) {
      return true; /* checksum housekeeping must not break reads */
    }
  }

  /** Assemble [offset, offset+len) from mem/disk/remote; caches missing blocks. */
  async readAt(offset: number, len: number,
    fetcher: (off: number, want: number) => Promise<ArrayBuffer>): Promise<ArrayBuffer> {
    const end: number = Math.min(offset + len, this.meta.size);
    const want: number = Math.max(0, end - offset);
    if (want === 0) {
      return new ArrayBuffer(0);
    }
    const out = new Uint8Array(want);
    const bs = this.meta.blockSize;
    const b0: number = Math.floor(offset / bs);
    const b1: number = Math.floor((end - 1) / bs);
    for (let bi = b0; bi <= b1; bi++) {
      const blk: ArrayBuffer = await this.ensureBlock(bi, fetcher);
      const from: number = Math.max(offset, bi * bs) - bi * bs;
      const to: number = Math.min(end, (bi + 1) * bs) - bi * bs;
      const dst: number = Math.max(0, bi * bs - offset);
      out.set(new Uint8Array(blk).subarray(from, to), dst);
    }
    return out.buffer;
  }

  /** One block from mem/disk; missing blocks go through `fetcher` once. */
  async ensureBlock(bi: number,
    fetcher: (off: number, want: number) => Promise<ArrayBuffer>): Promise<ArrayBuffer> {
    const mem = this.memGet(bi);
    if (mem !== undefined) {
      return mem.buffer.slice(mem.byteOffset, mem.byteOffset + mem.byteLength);
    }
    const existing = this.inflight.get(bi);
    if (existing !== undefined) {
      return existing;
    }
    const p = (async (): Promise<ArrayBuffer> => {
      let data: ArrayBuffer | null = await this.diskReadBlock(bi);
      if (data !== null && !this.crcMatches(bi, data)) {
        /* 0.9.27 P2-15: corrupt block on disk - drop and re-fetch once */
        this.bitmap[bi] = 0;
        await this.persistBitmap();
        data = null;
      }
      if (data === null) {
        const bs = this.meta.blockSize;
        const off = bi * bs;
        const want: number = Math.max(1, Math.min(bs, this.meta.size - off));
        data = await fetcher(off, want);
        await this.diskWriteBlock(bi, data);
      }
      this.memPut(bi, new Uint8Array(data.slice(0)));
      this.inflight.delete(bi);
      return data;
    })();
    this.inflight.set(bi, p);
    return p;
  }

  /** P2: background prefetch of `depth` blocks starting at `from` (P3-yielding). */
  async prefetchAhead(from: number, depth: number,
    fetcher: (off: number, want: number) => Promise<ArrayBuffer>): Promise<void> {
    let done = 0;
    for (let bi = from; bi < this.blockCount && done < depth; bi++) {
      if (this.hasBlock(bi) || this.inflight.has(bi)) {
        continue;
      }
      done++;
      try {
        await this.ensureBlock(bi, fetcher);
      } catch (e) {
        return; /* prefetch failures are tolerated */
      }
    }
  }

  /** 0.9.26: backward twin of prefetchAhead (page turns toward the book
   * start). */
  async prefetchBehind(end: number, depth: number,
    fetcher: (off: number, want: number) => Promise<ArrayBuffer>): Promise<void> {
    let done = 0;
    for (let bi = Math.min(end, this.blockCount - 1); bi >= 0 && done < depth; bi--) {
      if (this.hasBlock(bi) || this.inflight.has(bi)) {
        continue;
      }
      done++;
      try {
        await this.ensureBlock(bi, fetcher);
      } catch (e) {
        return; /* prefetch failures are tolerated */
      }
    }
  }

  /** P3: sequential whole-book filler; yields to foreground reads. */
  async fillWholeBook(fetcher: (off: number, want: number) => Promise<ArrayBuffer>,
    onProgress: (percent: number) => void, isCancelled: () => boolean): Promise<void> {
    for (let bi = 0; bi < this.blockCount; bi++) {
      if (isCancelled()) {
        return;
      }
      if (this.hasBlock(bi)) {
        continue;
      }
      /* yield to foreground fetches (P0/P1 priority) */
      while (this.inflight.size > 0 && !isCancelled()) {
        await sleepMs(200);
      }
      if (isCancelled()) {
        return;
      }
      try {
        await this.ensureBlock(bi, fetcher);
      } catch (e) {
        return;
      }
      onProgress(Math.round((bi + 1) * 100 / this.blockCount));
    }
    /* P1-9 (0.9.35): blocks that were already cached before the filler ran
     * are skipped without reporting, so a tiny single-block book (or any
     * book whose read-through completed it) never delivered p>=100 - the
     * whole-book-cached toast never showed and the pagemap background
     * convergence never fired. Report 100 exactly when fullyCached flips. */
    onProgress(100);
    this.meta.fullyCached = true;
    await this.flushMeta();
  }

  /** 0.9.44: bounded window fill (android filler for books above the
   *  whole-book threshold). Same foreground-yield discipline as
   *  fillWholeBook; never flips fullyCached. */
  async fillRange(from: number, to: number,
    fetcher: (off: number, want: number) => Promise<ArrayBuffer>,
    isCancelled: () => boolean): Promise<void> {
    for (let bi = from; bi < to; bi++) {
      if (isCancelled()) {
        return;
      }
      if (this.hasBlock(bi)) {
        continue;
      }
      while (this.inflight.size > 0 && !isCancelled()) {
        await sleepMs(200);
      }
      if (isCancelled()) {
        return;
      }
      try {
        await this.ensureBlock(bi, fetcher);
      } catch (e) {
        return;
      }
    }
  }

  get cachedBlockCount(): number {
    let n = 0;
    for (let i = 0; i < this.blockCount; i++) {
      if (this.bitmap[i] === 1) {
        n++;
      }
    }
    return n;
  }

  get totalBlockCount(): number {
    return this.blockCount;
  }

  close(): void {
    if (this.dataFd >= 0) {
      try {
        fs.closeSync(this.dataFd);
      } catch (e) { /* ignore */ }
      this.dataFd = -1;
    }
    if (this.crcFd >= 0) {
      try {
        fs.closeSync(this.crcFd);
      } catch (e) { /* ignore */ }
      this.crcFd = -1;
    }
  }
}

/** Cached percent of a book directory (0..100). */
export async function cachedPercent(ctx: Context, cacheKey: string): Promise<number> {
  const meta = await BlockCacheStore.readMeta(ctx, cacheKey);
  if (meta === null || meta.size <= 0) {
    return 0;
  }
  try {
    const dir: string = bookDirOf(ctx, cacheKey);
    const bmpPath: string = dir + '/blocks.bin';
    if (!fs.accessSync(bmpPath)) {
      return meta.fullyCached ? 100 : 0;
    }
    const f = fs.openSync(bmpPath, fs.OpenMode.READ_ONLY);
    const stat = fs.statSync(bmpPath);
    const buf = new ArrayBuffer(stat.size);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    const arr = new Uint8Array(buf);
    const total: number = Math.ceil(meta.size / meta.blockSize);
    let n = 0;
    for (let i = 0; i < total && i < arr.length; i++) {
      if (arr[i] === 1) {
        n++;
      }
    }
    return Math.round(n * 100 / total);
  } catch (e) {
    return 0;
  }
}

export async function remoteCacheTotalBytes(ctx: Context): Promise<number> {
  let total = 0;
  try {
    const root: string = remoteRoot(ctx);
    if (!fs.accessSync(root)) {
      return 0;
    }
    const names: string[] = fs.listFileSync(root);
    for (let i = 0; i < names.length; i++) {
      total += await dirSizeRecursive(root + '/' + names[i]);
    }
  } catch (e) { /* ignore */ }
  return total;
}

async function dirSizeRecursive(path: string): Promise<number> {
  let total = 0;
  try {
    const stat = fs.statSync(path);
    if (stat.isDirectory()) {
      const names: string[] = fs.listFileSync(path);
      for (let i = 0; i < names.length; i++) {
        total += await dirSizeRecursive(path + '/' + names[i]);
      }
    } else {
      total += stat.size;
    }
  } catch (e) { /* ignore */ }
  return total;
}

export async function clearRemoteCacheBook(ctx: Context, cacheKey: string): Promise<void> {
  try {
    const dir: string = bookDirOf(ctx, cacheKey);
    if (fs.accessSync(dir)) {
      fs.rmdirSync(dir);
    }
  } catch (e) { /* ignore */ }
}

export async function clearRemoteCacheAll(ctx: Context): Promise<void> {
  try {
    const root: string = remoteRoot(ctx);
    if (fs.accessSync(root)) {
      fs.rmdirSync(root);
    }
  } catch (e) { /* ignore */ }
}

/* ---- RemoteSession: per-open book (Android RemoteBookSession) ---- */

export class RemoteSession {
  ctx: Context;
  uri: string;
  cacheKey: string;
  source: RemoteFileSource;
  settings: RemoteCacheSettings;
  store: BlockCacheStore;
  private closed: boolean = false;
  private prefetchBusy: boolean = false;
  /* 0.9.6: probed once per open(); Android re-probes per decision — the
   * per-open snapshot is the port compromise (a network switch picked up
   * on the next open) */
  private metered: boolean = false;
  private fillerBusy: boolean = false;
  private fillerGen: number = 0;
  onFillerProgress: ((percent: number) => void) | undefined = undefined;

  constructor(ctx: Context, uri: string, cacheKey: string, source: RemoteFileSource,
    settings: RemoteCacheSettings) {
    this.ctx = ctx;
    this.uri = uri;
    this.cacheKey = cacheKey;
    this.source = source;
    this.settings = settings;
    this.store = new BlockCacheStore(ctx, cacheKey);
  }

  /** Probe remote, (re)open the cache; returns the probe (throws when unreachable). */
  async open(): Promise<RemoteProbe> {
    this.metered = await isMeteredNetwork();
    console.info(`[RemoteBook] session open: metered=${this.metered}, wifiOnly=${this.settings.prefetchWifiOnly}`);
    const probe: RemoteProbe | null = await this.source.probe();
    if (probe === null) {
      throw new Error('remote probe failed');
    }
    const ext: string = fileExtOf(this.uri.substring(this.uri.lastIndexOf('/') + 1));
    /* 0.9.44 android block-size parity (BlockCacheStore.java BLOCK_SIZE /
     * BLOCK_SIZE_PAGE_FORMAT): page formats (PDF/CBZ/XPS) 64KB, everything
     * else 1MB. loadOrCreate wipes the dir when blockSize changes, so
     * existing caches self-migrate on the first open. */
    const blockSize: number = isPageFormatExt(ext) ? 64 * 1024 : 1024 * 1024;
    await this.store.loadOrCreate(probe.size, probe.versionTag, blockSize);
    return probe;
  }

  get meta(): RemoteBookMeta {
    return this.store.meta;
  }

  /** Dispatcher entry for the native stream bridge. */
  async readAt(offset: number, len: number): Promise<ArrayBuffer> {
    const buf: ArrayBuffer = await this.store.readAt(offset, len,
      (off: number, want: number): Promise<ArrayBuffer> => {
        return this.source.readAt(off, want);
      });
    /* 0.9.25 P0-3 (Android foreground-read prefetch parity): after every
     * bridge read, nudge the blocks ahead of the engine's cursor. The
     * prefetchBusy gate serializes, the metered gate honors wifi-only. */
    this.lastBridgedBlock = Math.floor(offset / this.meta.blockSize);
    this.hasBridged = true;
    this.prefetchAfter(this.lastBridgedBlock);
    return buf;
  }

  /* 0.9.26: last block the engine asked for through the bridge - the
   * anchor for page-turn direction prefetch. */
  private lastBridgedBlock: number = 0;
  /* 0.9.44: false until the first bridged read - window fill needs a real
   * reading position (android fgPosBlock semantics) */
  private hasBridged: boolean = false;

  /** 0.9.26 P0-3 tail (Android direction-aware prefetch): on a page turn,
   * nudge the window toward the reading direction. Forward turns let the
   * bridged reads drive (their prefetch already runs ahead); backward
   * turns pull the blocks behind the cursor that the memory LRU may have
   * evicted. */
  prefetchForPageTurn(dir: number): void {
    if (this.closed) {
      return;
    }
    if (dir < 0) {
      this.prefetchBackward();
    } else {
      this.prefetchAfter(this.lastBridgedBlock);
    }
  }

  private prefetchBackward(): void {
    if (this.closed || this.prefetchBusy) {
      return;
    }
    if (this.settings.prefetchWifiOnly && this.metered) {
      return;
    }
    const ext: string = fileExtOf(this.uri.substring(this.uri.lastIndexOf('/') + 1));
    const depth: number = isPageFormatExt(ext) ? 4 : 3;
    this.prefetchBusy = true;
    this.store.prefetchBehind(this.lastBridgedBlock - 1, depth,
      (off: number, want: number): Promise<ArrayBuffer> => {
        return this.source.readAt(off, want);
      }).finally(() => {
      this.prefetchBusy = false;
    });
  }

  /** P2 format-aware prefetch after a foreground read. */
  prefetchAfter(lastBlock: number): void {
    if (this.closed || this.prefetchBusy) {
      return;
    }
    /* 0.9.6 single metered gate (Android prefetchBlocks) */
    if (this.settings.prefetchWifiOnly && this.metered) {
      return;
    }
    const ext: string = fileExtOf(this.uri.substring(this.uri.lastIndexOf('/') + 1));
    /* 0.9.25: page-format lookahead 32 -> 4: with 1MB blocks, 32 blocks
     * was a 32MB lookahead; the Android window is ~4MB */
    const depth: number = isPageFormatExt(ext) ? 4 : 3;
    this.prefetchBusy = true;
    this.store.prefetchAhead(lastBlock + 1, depth, (off: number, want: number): Promise<ArrayBuffer> => {
      return this.source.readAt(off, want);
    }).finally(() => {
      this.prefetchBusy = false;
    });
  }

  /** Whole-book filler (android RemoteBookSession.maybeStartFiller, 0.9.44
   * parity): books at/below wholeBookThresholdMB cache COMPLETELY on any
   * network; bigger books fill only a window around the reading position -
   * metered networks a fixed 10%/20%, WiFi the configured before/after
   * window (no position yet: the next bridged read restarts us). The
   * wifi-only toggle shapes the foreground prefetch depth only. */
  maybeStartFiller(): void {
    if (this.closed || this.fillerBusy || this.store.meta.fullyCached) {
      return;
    }
    const threshold: number = this.settings.wholeBookThresholdMB * 1024 * 1024;
    if (threshold <= 0) {
      return;
    }
    const total: number = this.store.totalBlockCount;
    if (total <= 0) {
      return;
    }
    let from: number = 0;
    let to: number = total;
    if (this.store.meta.size > threshold) {
      if (!this.hasBridged) {
        return;
      }
      /* android clampPct: <=0 falls back to the default, capped at 90 */
      const beforePct: number = this.metered ? 10 : clampWindowPct(this.settings.windowBeforePct, 20);
      const afterPct: number = this.metered ? 20 : clampWindowPct(this.settings.windowAfterPct, 30);
      from = Math.max(0, this.lastBridgedBlock - Math.floor(total * beforePct / 100));
      to = Math.min(total, this.lastBridgedBlock + Math.floor(total * afterPct / 100) + 1);
      if (to <= from) {
        return;
      }
    }
    const wholeBook: boolean = from === 0 && to === total;
    this.fillerBusy = true;
    const gen: number = ++this.fillerGen;
    const fetcher = (off: number, want: number): Promise<ArrayBuffer> => {
      return this.source.readAt(off, want);
    };
    this.store.fillRange(from, to, fetcher, (): boolean => {
      return this.closed || gen !== this.fillerGen;
    }).then(async (): Promise<void> => {
      /* review fix: the background whole-book fill must flip fullyCached
       * exactly like fetchWholeBookToCache does - the offline-open gate,
       * the whole-book-cached toast, the pagemap convergence and this
       * filler's own early-return all read meta.fullyCached (0.9.35 P1-9;
       * android filler tail: if (fWhole && !capped) setFullyCached). The
       * bitmap check keeps a fake 100% off a cancelled-but-incomplete
       * sweep. Window fills (partial) must NOT flip. */
      if (wholeBook && !this.closed && gen === this.fillerGen &&
        !this.store.meta.fullyCached && this.store.cachedBlockCount >= total) {
        this.store.meta.fullyCached = true;
        await this.store.flushMeta();
        if (this.onFillerProgress !== undefined) {
          this.onFillerProgress(100);
        }
      }
    }).finally(() => {
      this.fillerBusy = false;
    });
  }

  stopFiller(): void {
    this.fillerGen++;
  }

  close(): void {
    this.closed = true;
    this.stopFiller();
    this.store.close();
    /* release SMB/SFTP connections (no-op for WebDAV) */
    try {
      this.source.close();
    } catch (e) { /* ignore */ }
    /* 0.9.25 P0-3: release the eviction pin taken when the reader opened */
    pinnedCacheKeys.delete(this.cacheKey);
  }
}

/* ---- 0.9.25 P0-3: remote cache quota (Android LRU byte-eviction parity).
 * remoteCacheMaxMB existed in settings since 0.9.6 with NO consumer: the
 * value only reached a session config field nobody read, so the Remote cache
 * grew unbounded until a manual "clear". ---- */

/* Books currently opened by the user: eviction never drops them (Android
 * BlockCacheStore open-session pinKey). */
const pinnedCacheKeys: Set<string> = new Set();

export function pinRemoteCacheKey(key: string): void {
  pinnedCacheKeys.add(key);
}

interface CacheDirInfo {
  dir: string;
  key: string;
  size: number;
  mtime: number;
}

/* ---- 0.9.27 P2-15: per-block CRC32 (Android crc.bin parity) ---- */
const CRC32_TABLE: Uint32Array = buildCrc32Table();

function buildCrc32Table(): Uint32Array {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c: number = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) !== 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    t[n] = c >>> 0;
  }
  return t;
}

function crc32Of(u8: Uint8Array): number {
  let c: number = 0xFFFFFFFF;
  for (let i = 0; i < u8.length; i++) {
    c = CRC32_TABLE[(c ^ u8[i]) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) >>> 0;
}

/** 0.9.29 P0-1 tail: rename a downloaded file whose content contradicts
 * a checkable extension (a hostile variant that survived the download).
 * Today: a .pdf that is really a zip container becomes .epub - the common
 * hostile case (epub itself is a zip, so PK alone cannot separate cbz/xps). */
export function fixHostileExt(p: string, ext: string): string {
  try {
    if (ext !== 'pdf') {
      return p;
    }
    const file = fs.openSync(p, fs.OpenMode.READ_ONLY);
    const head: ArrayBuffer = new ArrayBuffer(8);
    try {
      fs.readSync(file.fd, head);
    } finally {
      fs.closeSync(file);
    }
    const u8: Uint8Array = new Uint8Array(head);
    if (u8.length >= 2 && u8[0] === 0x50 && u8[1] === 0x4B) {
      const np: string = p.substring(0, p.lastIndexOf('.')) + '.epub';
      try {
        fs.unlinkSync(np);
      } catch (e) { /* none */ }
      fs.renameSync(p, np);
      console.info('[RemoteBook] hostile variant renamed to epub');
      return np;
    }
  } catch (e) { /* keep the original name on any trouble */ }
  return p;
}

/** 0.9.27 helper: read a small text file ('' if absent). */
export function readSmallTextFile(p: string): string {
  try {
    if (!fs.accessSync(p)) {
      return '';
    }
    const file = fs.openSync(p, fs.OpenMode.READ_ONLY);
    try {
      const st = fs.statSync(p);
      const buf = new ArrayBuffer(st.size);
      fs.readSync(file.fd, buf);
      const dec = util.TextDecoder.create('utf-8');
      return dec.decodeToString(new Uint8Array(buf));
    } finally {
      fs.closeSync(file);
    }
  } catch (e) {
    return '';
  }
}

/** 0.9.27 helper: write a small text file (TRUNC), creating parents. */
export function writeSmallTextFile(p: string, content: string): void {
  const dir: string = p.substring(0, p.lastIndexOf('/'));
  try {
    fs.mkdirSync(dir, true);
  } catch (e) { /* exists */ }
  const f = fs.openSync(p, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(f.fd, content);
  } finally {
    fs.closeSync(f);
  }
}

/** 0.9.27 helper: keep only the newest `keep` files in dir (LRU by mtime). */
export function trimOldestFiles(dir: string, keep: number): void {
  try {
    if (!fs.accessSync(dir)) {
      return;
    }
    const names: string[] = fs.listFileSync(dir);
    const items: FileInfo[] = [];
    for (let i = 0; i < names.length; i++) {
      try {
        const st = fs.statSync(dir + '/' + names[i]);
        if (!st.isDirectory()) {
          items.push({ name: names[i], mtime: st.mtime * 1000 });
        }
      } catch (e) { /* gone */ }
    }
    if (items.length <= keep) {
      return;
    }
    items.sort((a: FileInfo, b: FileInfo): number => a.mtime - b.mtime);
    for (let i = 0; i < items.length - keep; i++) {
      try {
        fs.unlinkSync(dir + '/' + items[i].name);
      } catch (e) { /* fine */ }
    }
  } catch (e) { /* best effort */ }
}

interface FileInfo {
  name: string;
  mtime: number;
}

/** 0.9.26 P0-1 tail: magic-vs-extension sanity for direct-open formats.
 * Returns true when the head bytes match the extension (or cannot be
 * checked - callers open as usual and the engine error path reports it). */
export async function checkRemoteMagic(ext: string,
  read: (off: number, want: number) => Promise<ArrayBuffer>): Promise<boolean> {
  try {
    const head: ArrayBuffer = await read(0, 8);
    const u8: Uint8Array = new Uint8Array(head);
    if (u8.length < 4) {
      return true;
    }
    if (ext === 'pdf') {
      return u8[0] === 0x25 && u8[1] === 0x50 && u8[2] === 0x44 && u8[3] === 0x46; /* %PDF */
    }
    if (ext === 'epub' || ext === 'cbz' || ext === 'xps' || ext === 'oxps') {
      return u8[0] === 0x50 && u8[1] === 0x4B; /* PK zip container */
    }
    return true; /* plain text and friends have no reliable magic */
  } catch (e) {
    return true; /* head read failed: let the normal open path report it */
  }
}

/** Best-effort: drop whole book-cache dirs under filesDir/Remote, oldest
 *  data.bin first, until the total fits maxMB (<=0 = unlimited). The 'books'
 *  materialize folder and pinned/opened books are never touched. Never
 *  throws - quota housekeeping must not break a book open. */
export async function enforceRemoteCacheQuota(ctx: Context, maxMB: number, pinKey: string): Promise<void> {
  try {
    if (maxMB <= 0) {
      return;
    }
    const root: string = remoteRoot(ctx);
    if (!fs.accessSync(root)) {
      return;
    }
    const limit: number = maxMB * 1024 * 1024;
    const names: string[] = fs.listFileSync(root);
    const dirs: CacheDirInfo[] = [];
    let total: number = 0;
    for (let i = 0; i < names.length; i++) {
      if (names[i] === 'books') {
        continue;
      }
      const key: string = names[i];
      const dataPath: string = root + '/' + key + '/data.bin';
      try {
        const st = fs.statSync(dataPath);
        if (st.isDirectory()) {
          continue;
        }
        dirs.push({ dir: root + '/' + key, key: key, size: st.size, mtime: st.mtime * 1000 });
        total += st.size;
      } catch (e) {
        continue; /* no data.bin: nothing worth evicting */
      }
    }
    if (total <= limit) {
      return;
    }
    dirs.sort((a: CacheDirInfo, b: CacheDirInfo): number => {
      return a.mtime - b.mtime;
    });
    for (let i = 0; i < dirs.length && total > limit; i++) {
      const d: CacheDirInfo = dirs[i];
      if (d.key === pinKey || pinnedCacheKeys.has(d.key)) {
        continue;
      }
      try {
        /* this SDK's rmdirSync has no recursion flag; book cache dirs hold
         * only flat files (meta.json/data.bin/blocks.bin/pagemap.bin) */
        const names: string[] = fs.listFileSync(d.dir);
        for (let j = 0; j < names.length; j++) {
          try {
            fs.unlinkSync(d.dir + '/' + names[j]);
          } catch (e) { /* entry already gone */ }
        }
        fs.rmdirSync(d.dir);
        total -= d.size;
        console.info(`[RemoteBook] cache quota evicted ${d.key} (${d.size} bytes)`);
      } catch (e) { /* dir in use - skip */ }
    }
  } catch (e) {
    console.warn('[RemoteBook] cache quota enforcement failed');
  }
}

/* ---- whole-book fetch (Android fetchToCacheAndOpen) ---- */

/** Download the whole book through the block cache, then materialize a
 * local copy at filesDir/Remote/books/<cacheKey>.<ext>. Returns the path. */
export async function fetchWholeBookToCache(session: RemoteSession, ext: string,
  onProgress: (percent: number) => void): Promise<string> {
  const total: number = session.store.totalBlockCount;
  const fetcher = (off: number, want: number): Promise<ArrayBuffer> => {
    return session.source.readAt(off, want);
  };
  let lastReported = -1;
  for (let bi = 0; bi < total; bi++) {
    if (!session.store.hasBlock(bi)) {
      await session.store.ensureBlock(bi, fetcher);
    }
    const percent: number = Math.round((bi + 1) * 100 / total);
    if (percent !== lastReported) {
      lastReported = percent;
      onProgress(percent);
    }
  }
  /* mark fully-cached only after the local copy is really on disk:
   * a mid-materialize failure keeps the meta truthful */
  const materialized: string = await materializeBook(session, ext);
  session.store.meta.fullyCached = true;
  await session.store.flushMeta();
  return materialized;
}

/** Assemble the local file from cached blocks. */
export async function materializeBook(session: RemoteSession, ext: string): Promise<string> {
  const booksDir: string = remoteRoot(session.ctx) + '/books';
  try {
    if (!fs.accessSync(booksDir)) {
      fs.mkdirSync(booksDir, true);
    }
  } catch (e) { /* exists */ }
  const path: string = `${booksDir}/${session.cacheKey}${ext.length > 0 ? '.' + ext : ''}`;
  /* write to a temp file first, then rename: a failed/weak-network assembly
   * must never destroy the previous complete copy (Android 2026-09-13 fix parity) */
  const tmpPath: string = path + '.tmp';
  const f = fs.openSync(tmpPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    const bs = session.store.meta.blockSize;
    const total: number = session.store.totalBlockCount;
    for (let bi = 0; bi < total; bi++) {
      const blk: ArrayBuffer = await session.store.ensureBlock(bi, (off: number, want: number): Promise<ArrayBuffer> => {
        return session.source.readAt(off, want);
      });
      fs.writeSync(f.fd, blk, { offset: bi * bs });
    }
  } finally {
    fs.closeSync(f);
  }
  try {
    fs.renameSync(tmpPath, path);
  } catch (e) {
    try {
      fs.unlinkSync(tmpPath);
    } catch (_e2) { /* already gone */ }
    throw e as Error;
  }
  return path;
}

/* ---- MOBI DRM probe (Android MobiHead.isEncrypted) ---- */

/** PalmDB record0 -> PalmDOC header encryption field (offset +12). */
export function mobiIsEncrypted(head: ArrayBuffer): boolean {
  try {
    const u8 = new Uint8Array(head);
    if (u8.length < 134) {
      return false;
    }
    const be16 = (off: number): number => (u8[off] << 8) | u8[off + 1];
    const be32 = (off: number): number =>
      ((u8[off] << 24) | (u8[off + 1] << 16) | (u8[off + 2] << 8) | u8[off + 3]) >>> 0;
    const numRecords: number = be16(76);
    if (numRecords < 1) {
      return false;
    }
    const record0: number = be32(78) & 0x00FFFFFF;
    if (record0 === 0 || record0 + 16 > u8.length) {
      return false;
    }
    const compression: number = be16(record0);
    const encryption: number = be16(record0 + 12);
    if (compression === 0) {
      return false; /* parse failure -> treat as unencrypted, let the engine report */
    }
    return encryption !== 0;
  } catch (e) {
    return false;
  }
}

/* ---- WebDAV directory listing (Android SftpClient/SmbClient list + RemoteScanner walk) ---- */

export interface DavListEntry {
  name: string;
  isDir: boolean;
  size: number;
}

export function basicAuthHeader(user: string, password: string): string {
  if (user.length === 0 && password.length === 0) {
    return '';
  }
  const raw: string = user + ':' + password;
  const arr: number[] = [];
  for (let i = 0; i < raw.length; i++) {
    arr.push(raw.charCodeAt(i) & 0xff);
  }
  return 'Basic ' + new util.Base64Helper().encodeToStringSync(new Uint8Array(arr));
}

function xmlTagValue(xml: string, tag: string, from: number): string {
  /* tag like 'href' matches <href>…</href> and any namespaced form
   * (<D:href>, <lp1:getcontentlength>, …) */
  const namespaced: string = ':' + tag + '>';
  let start = -1;
  let tagLen = 0;
  let idx: number = xml.indexOf(namespaced, from);
  while (idx >= 0) {
    const lt: number = xml.lastIndexOf('<', idx);
    if (lt >= 0 && idx - lt <= 48) {
      start = lt;
      tagLen = idx + namespaced.length - lt;
      break;
    }
    idx = xml.indexOf(namespaced, idx + 1);
  }
  if (start < 0) {
    const bare: number = xml.indexOf('<' + tag + '>', from);
    if (bare < 0) {
      return '';
    }
    start = bare;
    tagLen = tag.length + 2;
  }
  const close: number = xml.indexOf('</', start + tagLen);
  if (close < 0) {
    return '';
  }
  return xml.substring(start + tagLen, close).trim();
}

/** PROPFIND Depth:1 listing with size/dir classification; null on failure. */
export async function webdavListDir(baseUrl: string, user: string, password: string): Promise<DavListEntry[] | null> {
  const hdr: Record<string, string> = { 'Depth': '1' };
  const auth: string = basicAuthHeader(user, password);
  if (auth.length > 0) {
    hdr['Authorization'] = auth;
  }
  const req = http.createHttp();
  try {
    const resp = await req.request(baseUrl, {
      method: 'PROPFIND' as ESObject as http.RequestMethod,
      header: hdr,
      connectTimeout: 15000,
      readTimeout: 30000
    });
    let xml: string = '';
    if (resp.responseCode === 207 || resp.responseCode === 200) {
      xml = String(resp.result);
    } else {
      console.warn(`[WEBDAV] list ${baseUrl} -> HTTP ${resp.responseCode}`);
      return null;
    }
    const out: DavListEntry[] = [];
    let pos: number = 0;
    while (true) {
      /* <D:response …> usually carries xmlns attributes — match the prefix */
      const r1: number = xml.indexOf('<D:response', pos);
      const r2: number = xml.indexOf('<response', pos);
      let rs = -1;
      if (r1 >= 0 && r2 >= 0) {
        rs = Math.min(r1, r2);
      } else if (r1 >= 0) {
        rs = r1;
      } else if (r2 >= 0) {
        rs = r2;
      }
      if (rs < 0) {
        break;
      }
      const reO: string = xml.indexOf('</D:response>', rs) >= 0 ? '</D:response>' : '</response>';
      const re: number = xml.indexOf(reO, rs);
      const block: string = re > rs ? xml.substring(rs, re) : xml.substring(rs);
      pos = re > rs ? re + reO.length : rs + 1;
      const href: string = xmlTagValue(block, 'href', 0);
      if (href.length === 0) {
        continue;
      }
      /* skip the list dir itself */
      const base_path: string = baseUrl.replace(/^https?:\/\/[^/]+/i, '');
      const normHref: string = davDecodeSafe(href);
      const normBase: string = davDecodeSafe(base_path.length === 0 ? '/' : base_path);
      if (normHref.replace(/\/+$/, '') === normBase.replace(/\/+$/, '')) {
        continue;
      }
      const isDir: boolean = block.indexOf(':collection') >= 0 || block.indexOf('<collection') >= 0 ||
        href.endsWith('/');
      let size = 0;
      const cl: string = xmlTagValue(block, 'getcontentlength', 0);
      if (cl.length > 0) {
        size = parseInt(cl, 10);
      }
      let name: string = normHref.replace(/\/+$/, '');
      const slash: number = name.lastIndexOf('/');
      name = slash >= 0 ? name.substring(slash + 1) : name;
      if (name.length === 0) {
        continue;
      }
      /* name comes from normHref (already decoded once); a second decode
       * throws on names containing a bare '%' */
      out.push({ name: name, isDir: isDir, size: size });
    }
    console.info(`[WEBDAV] list ${baseUrl} -> ${out.length} entries`);
    return out;
  } catch (e) {
    return null;
  } finally {
    req.destroy();
  }
}

/* ---- Remote books store (Android RemoteScanner + bookshelf badge) ---- */

export interface RemoteBookRec {
  uri: string;
  title: string;
  size: number;
  ext: string;
  serverName: string;
  addedAt: string;
}

export async function getRemoteBooks(ctx: Context): Promise<RemoteBookRec[]> {
  try {
    const prefs = await preferences.getPreferences(ctx, REMOTE_PREF_NAME);
    const raw: string = await prefs.get(REMOTE_BOOKS_KEY, '[]') as string;
    return JSON.parse(raw) as RemoteBookRec[];
  } catch (e) {
    return [];
  }
}

export async function saveRemoteBooks(ctx: Context, list: RemoteBookRec[]): Promise<void> {
  const prefs = await preferences.getPreferences(ctx, REMOTE_PREF_NAME);
  await prefs.put(REMOTE_BOOKS_KEY, JSON.stringify(list));
  await prefs.flush();
}

export async function upsertRemoteBook(ctx: Context, rec: RemoteBookRec): Promise<void> {
  const list: RemoteBookRec[] = await getRemoteBooks(ctx);
  const idx: number = list.findIndex((b: RemoteBookRec) => b.uri === rec.uri);
  if (idx >= 0) {
    list[idx] = rec;
  } else {
    list.unshift(rec);
  }
  await saveRemoteBooks(ctx, list);
}

export async function removeRemoteBook(ctx: Context, uri: string): Promise<void> {
  const list: RemoteBookRec[] = await getRemoteBooks(ctx);
  const keep: RemoteBookRec[] = list.filter((b: RemoteBookRec) => b.uri !== uri);
  await saveRemoteBooks(ctx, keep);
  for (let i = 0; i < list.length; i++) {
    if (list[i].uri === uri) {
      const key: string = await sha256Hex(uri);
      await clearRemoteCacheBook(ctx, key);
      break;
    }
  }
}
