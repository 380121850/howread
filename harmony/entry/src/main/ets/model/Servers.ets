import preferences from '@ohos.data.preferences';
import { SecretRead, secureRead, securePut, secureDelete } from './SecureStore';

/**
 * Persisted OPDS / WebDAV server lists (Android hr05/hr06 parity).
 * Stored via @ohos.data.preferences; seeded with the built-in OPDS presets
 * on first launch. The WebDAV sync config (Sync.ets) stays independent.
 */

export interface OpdsServer {
  url: string;
  name: string;
  /** login name; '' = anonymous. The password lives in the Asset Store. */
  user: string;
  /** allow self-signed HTTPS (Android has no such switch) */
  trusted: boolean;
  /** transient: re-hydrated from SEC_OPDS, never written to JSON */
  password?: string;
}

export interface DavServer {
  url: string;
  name: string;
  user: string;
  password: string;
  /** trust self-signed certificates (stored, informational) */
  trusted: boolean;
  /** start directory inside the server, "/sub" form; '' = root
   *  (Android 2026-09-13: WebDAV 起始目录 parity) */
  startPath: string;
}

/** SMB server (Android RemoteServer TYPE_SMB parity). Identity = host:port. */
export interface SmbServer {
  host: string;
  port: number;   /* default 445 */
  share: string;
  domain: string;
  name: string;
  user: string;
  password: string;
  /** 0.9.53: Android parity trust-all flag (display; libsmb2 does no host
   *  verification anyway) */
  trustAll: boolean;
  /** 0.9.53: start directory inside the share ('' = share root) */
  startPath: string;
}

/** SFTP server (Android RemoteServer TYPE_SFTP parity). Identity = host:port. */
export interface SftpServer {
  host: string;
  port: number;   /* default 22 */
  name: string;
  user: string;
  password: string;
  keyPath: string;
  keyPass: string;
  /** trust any host key (skips the TOFU fingerprint check) */
  trustAll: boolean;
  /** TOFU: stored SHA-256 host key fingerprint ('' until first connect) */
  fingerprint: string;
  /** 0.9.53: start directory ('' = home) */
  startPath: string;
}

const PREF_NAME = 'librera_servers';
const KEY_OPDS = 'opds';
const KEY_DAV = 'dav';
const KEY_SMB = 'smb';
const KEY_SFTP = 'sftp';
const KEY_SEEDED = 'seeded';
/* 2026-09-19: one-time purge flag for legacy OPDS presets (see ensureSeeded) */
const KEY_LEGACY = 'opds_legacy_purged';
/* FIX-5 (2026-12-03 recheck): network passwords live in the system Asset
 * Store, never in this preferences JSON. get*() re-hydrates and migrates
 * legacy plaintext rows once; save*() writes secrets to the store and keeps
 * only '' in the record (falling back to plaintext if the store is
 * unavailable). One alias per list avoids cross-module write races. */
const SEC_DAV = 'howread.servers.webdav';
const SEC_SMB = 'howread.servers.smb';
const SEC_SFTP = 'howread.servers.sftp';
const SEC_OPDS = 'howread.servers.opds';

interface SftpSecret {
  password: string;
  keyPass: string;
}

interface SecretMapRead {
  ok: boolean;
  map: Record<string, string>;
}

async function readSecretMap(alias: string): Promise<SecretMapRead> {
  const r: SecretRead = await secureRead(alias);
  if (!r.ok || !r.found || r.value.length === 0) {
    return { ok: r.ok, map: {} };
  }
  try {
    return { ok: true, map: JSON.parse(r.value) as Record<string, string> };
  } catch (e) {
    /* corrupt blob: unavailable store, never an empty secret map (V-25) */
    return { ok: false, map: {} };
  }
}

async function writeSecretMap(alias: string, map: Record<string, string>): Promise<boolean> {
  if (Object.keys(map).length === 0) {
    return await secureDelete(alias);
  }
  return await securePut(alias, JSON.stringify(map));
}

function mapValue(m: Record<string, string>, key: string): string {
  const v = m[key];
  return typeof v === 'string' ? v as string : '';
}

/** Copy of m without key (value '' means drop). ArkTS has no delete op. */
function mapSet(m: Record<string, string>, key: string, value: string): Record<string, string> {
  const out: Record<string, string> = {};
  const keys = Object.keys(m);
  for (let i = 0; i < keys.length; i++) {
    if (keys[i] !== key) {
      out[keys[i]] = m[keys[i]];
    }
  }
  if (value.length > 0) {
    out[key] = value;
  }
  return out;
}

function mapWithoutPrefix(m: Record<string, string>, prefix: string): Record<string, string> {
  const out: Record<string, string> = {};
  const keys = Object.keys(m);
  for (let i = 0; i < keys.length; i++) {
    if (!keys[i].startsWith(prefix)) {
      out[keys[i]] = m[keys[i]];
    }
  }
  return out;
}

function secKey(host: string, port: number, dflt: number): string {
  return host + '|' + (port > 0 ? port : dflt);
}

function sftpSecretOf(m: Record<string, string>, key: string): SftpSecret {
  const raw = mapValue(m, key);
  if (raw.length === 0) {
    return { password: '', keyPass: '' };
  }
  try {
    const o = JSON.parse(raw) as Record<string, string>;
    return { password: mapValue(o, 'password'), keyPass: mapValue(o, 'keyPass') };
  } catch (e) {
    return { password: '', keyPass: '' };
  }
}

function sftpSecretJson(password: string, keyPass: string): string {
  if (password.length === 0 && keyPass.length === 0) {
    return '';
  }
  const o: SftpSecret = { password: password, keyPass: keyPass };
  return JSON.stringify(o);
}

function sanitizeDav(list: DavServer[]): DavServer[] {
  const out: DavServer[] = [];
  for (let i = 0; i < list.length; i++) {
    const x = list[i];
    out.push({
      url: x.url,
      name: x.name,
      user: x.user,
      password: '',
      trusted: x.trusted === true,
      startPath: typeof x.startPath === 'string' ? x.startPath : ''
    });
  }
  return out;
}

function sanitizeSmb(list: SmbServer[]): SmbServer[] {
  const out: SmbServer[] = [];
  for (let i = 0; i < list.length; i++) {
    const x = list[i];
    out.push({
      host: x.host,
      port: x.port,
      share: x.share,
      domain: x.domain,
      name: x.name,
      user: x.user,
      password: '',
      trustAll: x.trustAll === true,
      startPath: typeof x.startPath === 'string' ? x.startPath : ''
    });
  }
  return out;
}

function sanitizeSftp(list: SftpServer[]): SftpServer[] {
  const out: SftpServer[] = [];
  for (let i = 0; i < list.length; i++) {
    const x = list[i];
    out.push({
      host: x.host,
      port: x.port,
      name: x.name,
      user: x.user,
      password: '',
      keyPath: x.keyPath,
      keyPass: '',
      trustAll: x.trustAll === true,
      fingerprint: x.fingerprint,
      startPath: typeof x.startPath === 'string' ? x.startPath : ''
    });
  }
  return out;
}

let prefInstance: preferences.Preferences | undefined = undefined;

async function getPrefs(ctx: Context): Promise<preferences.Preferences> {
  if (prefInstance === undefined) {
    prefInstance = await preferences.getPreferences(ctx, PREF_NAME);
  }
  return prefInstance;
}

/** Strict list read for the mutating paths: a transient failure must abort
 * the save/delete instead of being treated as an empty list and wiping every
 * other entry (V-26 review). */
async function readRawStrict(ctx: Context, key: string): Promise<string> {
  const prefs = await getPrefs(ctx);
  return await prefs.get(key, '[]') as string;
}

/** Display-path read: an unreadable store shows as empty. */
async function readRaw(ctx: Context, key: string): Promise<string> {
  try {
    return await readRawStrict(ctx, key);
  } catch (e) {
    console.error('[Servers] read failed: ' + key);
    return '[]';
  }
}

async function writeOpds(ctx: Context, list: OpdsServer[]): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_OPDS, JSON.stringify(list));
    await prefs.flush();
  } catch (e) {
    console.error('[Servers] write failed: ' + KEY_OPDS);
  }
}

async function writeDav(ctx: Context, list: DavServer[]): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_DAV, JSON.stringify(list));
    await prefs.flush();
  } catch (e) {
    console.error('[Servers] write failed: ' + KEY_DAV);
  }
}

/** Seed the built-in OPDS presets on first launch (2026-09-19: Project Gutenberg only). */
async function ensureSeeded(ctx: Context): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    const seeded: boolean = await prefs.get(KEY_SEEDED, false) as boolean;
    if (!seeded) {
      /* 2026-09-19: fresh installs seed Project Gutenberg only (user request) */
      const seeds: OpdsServer[] = [
        {
          url: 'https://www.gutenberg.org/opds/', name: 'Project Gutenberg',
          user: '', trusted: false, password: ''
        }
      ];
      await prefs.put(KEY_OPDS, JSON.stringify(seeds));
      await prefs.put(KEY_SEEDED, true);
      await prefs.flush();
      console.info('[Servers] seeded OPDS presets');
    }
    /* 2026-09-19: one-time upgrade purge - legacy installs still store Standard
       Ebooks / CBETA presets; OPDS now ships Project Gutenberg only. */
    const purged: boolean = await prefs.get(KEY_LEGACY, false) as boolean;
    if (!purged) {
      const list: OpdsServer[] = JSON.parse(await readRaw(ctx, KEY_OPDS)) as OpdsServer[];
      const kept: OpdsServer[] = list.filter((s: OpdsServer) =>
        s.url !== 'https://standardebooks.org/opds/' && s.url !== 'https://www.cbeta.org/opds/');
      if (kept.length !== list.length) {
        await prefs.put(KEY_OPDS, JSON.stringify(kept));
      }
      await prefs.put(KEY_LEGACY, true);
      await prefs.flush();
    }
  } catch (e) {
    console.error('[Servers] seed failed');
  }
}

/** host|port credential key (same shape as the service-card / DAV ids). */
export function opdsKey(url: string): string {
  const m = /^(https?):\/\/([^/:]+)(?::(\d+))?/i.exec(url);
  if (m === null) {
    return url;
  }
  const port: string = m[3] !== undefined ? m[3]
    : (m[1].toLowerCase() === 'https' ? '443' : '80');
  return m[2].toLowerCase() + '|' + port;
}

function sanitizeOpds(list: OpdsServer[]): OpdsServer[] {
  const out: OpdsServer[] = [];
  for (let i = 0; i < list.length; i++) {
    out.push({
      url: list[i].url,
      name: list[i].name,
      user: typeof list[i].user === 'string' ? list[i].user : '',
      trusted: list[i].trusted === true,
      password: ''
    });
  }
  return out;
}

export async function getOpdsServers(ctx: Context): Promise<OpdsServer[]> {
  await ensureSeeded(ctx);
  const json: string = await readRaw(ctx, KEY_OPDS);
  const raw: OpdsServer[] = JSON.parse(json) as OpdsServer[];
  const sec: SecretMapRead = await readSecretMap(SEC_OPDS);
  let migrated = false;
  const list: OpdsServer[] = [];
  for (let i = 0; i < raw.length; i++) {
    const key: string = opdsKey(raw[i].url);
    let pw: string = mapValue(sec.map, key);
    const rawPw: string = typeof raw[i].password === 'string' ? raw[i].password as string : '';
    if (pw.length === 0 && rawPw.length > 0) {
      pw = rawPw;
      sec.map[key] = pw;
      migrated = true;
    }
    list.push({
      url: raw[i].url,
      name: raw[i].name,
      user: typeof raw[i].user === 'string' ? raw[i].user : '',
      trusted: raw[i].trusted === true,
      password: pw
    });
  }
  if (migrated && sec.ok && await writeSecretMap(SEC_OPDS, sec.map)) {
    await writeOpds(ctx, sanitizeOpds(list));
    console.info('[Servers] opds secrets migrated to Asset Store');
  }
  list.sort((a: OpdsServer, b: OpdsServer) => a.name.localeCompare(b.name));
  return list;
}

export async function saveOpdsServer(ctx: Context, server: OpdsServer, originalUrl: string): Promise<void> {
  const json: string = await readRawStrict(ctx, KEY_OPDS);
  const list: OpdsServer[] = JSON.parse(json) as OpdsServer[];
  let replaced = false;
  for (let i = 0; i < list.length; i++) {
    if (list[i].url === originalUrl) {
      list[i] = server;
      replaced = true;
      break;
    }
  }
  if (!replaced) {
    for (let i = 0; i < list.length; i++) {
      if (list[i].url === server.url) {
        list[i] = server;
        replaced = true;
        break;
      }
    }
  }
  if (!replaced) {
    list.push(server);
  }
  /* FIX/P2: password -> Asset Store; JSON keeps only the sanitized rows */
  const sec: SecretMapRead = await readSecretMap(SEC_OPDS);
  let secMap = sec.map;
  const key: string = opdsKey(server.url);
  const oldKey: string = originalUrl.length > 0 ? opdsKey(originalUrl) : '';
  if (oldKey.length > 0 && oldKey !== key) {
    secMap = mapSet(secMap, oldKey, '');
  }
  secMap = mapSet(secMap, key, server.password !== undefined ? server.password : '');
  const stored = sec.ok ? await writeSecretMap(SEC_OPDS, secMap) : false;
  await writeOpds(ctx, sanitizeOpds(list));
  console.info('[Servers] opds saved: ' + server.name + ' secure=' + (stored ? '1' : '0'));
}

export async function removeOpdsServer(ctx: Context, url: string): Promise<void> {
  const json: string = await readRawStrict(ctx, KEY_OPDS);
  const list: OpdsServer[] = JSON.parse(json) as OpdsServer[];
  const kept: OpdsServer[] = [];
  for (let i = 0; i < list.length; i++) {
    if (list[i].url !== url) {
      kept.push(list[i]);
    }
  }
  await writeOpds(ctx, kept);
  try {
    const sec: SecretMapRead = await readSecretMap(SEC_OPDS);
    if (sec.ok) {
      await writeSecretMap(SEC_OPDS, mapSet(sec.map, opdsKey(url), ''));
    }
  } catch (e) { /* best effort */ }
  console.info('[Servers] opds removed: ' + url);
}

export async function getDavServers(ctx: Context): Promise<DavServer[]> {
  const json: string = await readRaw(ctx, KEY_DAV);
  const raw: DavServer[] = JSON.parse(json) as DavServer[];
  /* FIX-5: re-hydrate passwords from the Asset Store and lift any legacy
   * plaintext row into it once (rewrite only after the store accepted it). */
  const sec: SecretMapRead = await readSecretMap(SEC_DAV);
  let migrated = false;
  /* field merge: entries saved before startPath existed default to root */
  const list: DavServer[] = [];
  for (let i = 0; i < raw.length; i++) {
    const key = raw[i].url.replace(/\/+$/, '');
    let pw = mapValue(sec.map, key);
    if (pw.length === 0 && typeof raw[i].password === 'string' && raw[i].password.length > 0) {
      pw = raw[i].password;
      sec.map[key] = pw;
      migrated = true;
    }
    list.push({
      url: raw[i].url,
      name: raw[i].name,
      user: raw[i].user,
      password: pw,
      trusted: raw[i].trusted === true,
      startPath: typeof raw[i].startPath === 'string' ? raw[i].startPath : ''
    });
  }
  if (migrated && sec.ok && await writeSecretMap(SEC_DAV, sec.map)) {
    await writeDav(ctx, sanitizeDav(list));
    console.info('[Servers] dav secrets migrated to Asset Store');
  }
  list.sort((a: DavServer, b: DavServer) => a.name.localeCompare(b.name));
  return list;
}

export async function saveDavServer(ctx: Context, server: DavServer, originalUrl: string): Promise<void> {
  const json: string = await readRawStrict(ctx, KEY_DAV);
  const list: DavServer[] = JSON.parse(json) as DavServer[];
  /* FIX-5: secret -> Asset Store; the JSON keeps the sanitized list */
  const sec: SecretMapRead = await readSecretMap(SEC_DAV);
  const key = server.url.replace(/\/+$/, '');
  let secMap = sec.map;
  const oldKey = originalUrl.replace(/\/+$/, '');
  if (oldKey.length > 0 && oldKey !== key) {
    secMap = mapSet(secMap, oldKey, '');
  }
  secMap = mapSet(secMap, key, server.password);
  const stored = sec.ok ? await writeSecretMap(SEC_DAV, secMap) : false;
  let replaced = false;
  for (let i = 0; i < list.length; i++) {
    if (list[i].url === originalUrl) {
      list[i] = server;
      replaced = true;
      break;
    }
  }
  if (!replaced) {
    list.push(server);
  }
  await writeDav(ctx, stored ? sanitizeDav(list) : list);
  console.info('[Servers] dav saved: ' + server.name);
}

export async function removeDavServer(ctx: Context, url: string): Promise<void> {
  const json: string = await readRawStrict(ctx, KEY_DAV);
  const list: DavServer[] = JSON.parse(json) as DavServer[];
  const kept: DavServer[] = [];
  for (let i = 0; i < list.length; i++) {
    if (list[i].url !== url) {
      kept.push(list[i]);
    }
  }
  /* FIX-5: drop the stored secret together with the entry */
  const sec: SecretMapRead = await readSecretMap(SEC_DAV);
  if (sec.ok) {
    await writeSecretMap(SEC_DAV, mapSet(sec.map, url.replace(/\/+$/, ''), ''));
  }
  await writeDav(ctx, kept);
  console.info('[Servers] dav removed: ' + url);
}

async function writeSmb(ctx: Context, list: SmbServer[]): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_SMB, JSON.stringify(list));
    await prefs.flush();
  } catch (e) {
    console.error('[Servers] write failed: ' + KEY_SMB);
  }
}

async function writeSftp(ctx: Context, list: SftpServer[]): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_SFTP, JSON.stringify(list));
    await prefs.flush();
  } catch (e) {
    console.error('[Servers] write failed: ' + KEY_SFTP);
  }
}

export async function getSmbServers(ctx: Context): Promise<SmbServer[]> {
  const json: string = await readRaw(ctx, KEY_SMB);
  const list: SmbServer[] = JSON.parse(json) as SmbServer[];
  /* FIX-5: re-hydrate + one-shot plaintext migration */
  const sec: SecretMapRead = await readSecretMap(SEC_SMB);
  let migrated = false;
  list.sort((a: SmbServer, b: SmbServer) => a.name.localeCompare(b.name));
  /* 0.9.53: normalize records persisted before the new fields existed */
  for (let i = 0; i < list.length; i++) {
    if (!list[i].trustAll) {
      list[i].trustAll = false;
    }
    if (!list[i].startPath) {
      list[i].startPath = '';
    }
    const key = secKey(list[i].host, list[i].port, 445);
    let pw = mapValue(sec.map, key);
    if (pw.length === 0 && typeof list[i].password === 'string' && list[i].password.length > 0) {
      pw = list[i].password;
      sec.map[key] = pw;
      migrated = true;
    }
    list[i].password = pw;
  }
  if (migrated && sec.ok && await writeSecretMap(SEC_SMB, sec.map)) {
    await writeSmb(ctx, sanitizeSmb(list));
    console.info('[Servers] smb secrets migrated to Asset Store');
  }
  return list;
}

export async function saveSmbServer(ctx: Context, server: SmbServer, originalHost: string): Promise<void> {
  const json: string = await readRawStrict(ctx, KEY_SMB);
  const list: SmbServer[] = JSON.parse(json) as SmbServer[];
  /* FIX-5: secret -> Asset Store; the JSON keeps the sanitized list */
  const sec: SecretMapRead = await readSecretMap(SEC_SMB);
  const key = secKey(server.host, server.port, 445);
  let secMap = sec.map;
  if (originalHost.length > 0) {
    /* host/port edited: drop the record's previous secret */
    secMap = mapWithoutPrefix(secMap, originalHost + '|');
  }
  secMap = mapSet(secMap, key, server.password);
  const stored = sec.ok ? await writeSecretMap(SEC_SMB, secMap) : false;
  let replaced = false;
  for (let i = 0; i < list.length; i++) {
    if (list[i].host === originalHost) {
      list[i] = server;
      replaced = true;
      break;
    }
  }
  if (!replaced) {
    list.push(server);
  }
  await writeSmb(ctx, stored ? sanitizeSmb(list) : list);
  console.info('[Servers] smb saved: ' + server.name);
}

export async function removeSmbServer(ctx: Context, host: string): Promise<void> {
  const json: string = await readRawStrict(ctx, KEY_SMB);
  const list: SmbServer[] = JSON.parse(json) as SmbServer[];
  const kept: SmbServer[] = [];
  for (let i = 0; i < list.length; i++) {
    if (list[i].host !== host) {
      kept.push(list[i]);
    }
  }
  /* FIX-5: drop the stored secret together with the entry */
  const sec: SecretMapRead = await readSecretMap(SEC_SMB);
  if (sec.ok) {
    await writeSecretMap(SEC_SMB, mapWithoutPrefix(sec.map, host + '|'));
  }
  await writeSmb(ctx, kept);
  console.info('[Servers] smb removed: ' + host);
}

export async function getSftpServers(ctx: Context): Promise<SftpServer[]> {
  const json: string = await readRaw(ctx, KEY_SFTP);
  const list: SftpServer[] = JSON.parse(json) as SftpServer[];
  /* FIX-5: re-hydrate + one-shot plaintext migration */
  const sec: SecretMapRead = await readSecretMap(SEC_SFTP);
  let migrated = false;
  list.sort((a: SftpServer, b: SftpServer) => a.name.localeCompare(b.name));
  /* 0.9.53: normalize records persisted before the new field existed */
  for (let i = 0; i < list.length; i++) {
    if (!list[i].startPath) {
      list[i].startPath = '';
    }
    const key = secKey(list[i].host, list[i].port, 22);
    const stored: SftpSecret = sftpSecretOf(sec.map, key);
    let pw = stored.password;
    let kp = stored.keyPass;
    const legacyPw = typeof list[i].password === 'string' ? list[i].password : '';
    const legacyKp = typeof list[i].keyPass === 'string' ? list[i].keyPass : '';
    if (pw.length === 0 && kp.length === 0 && (legacyPw.length > 0 || legacyKp.length > 0)) {
      pw = legacyPw;
      kp = legacyKp;
      sec.map[key] = sftpSecretJson(pw, kp);
      migrated = true;
    }
    list[i].password = pw;
    list[i].keyPass = kp;
    /* FIX-1: legacy builds stored a truncated/UTF-8-rewritten fingerprint.
     * Accept only the new 64-hex form; anything else is treated as "not
     * stored" and the next connect records a fresh TOFU value. */
    let fp = typeof list[i].fingerprint === 'string' ? list[i].fingerprint : '';
    if (!/^[0-9a-fA-F]{64}$/.test(fp)) {
      fp = '';
    } else {
      fp = fp.toLowerCase();
    }
    list[i].fingerprint = fp;
  }
  if (migrated && sec.ok && await writeSecretMap(SEC_SFTP, sec.map)) {
    await writeSftp(ctx, sanitizeSftp(list));
    console.info('[Servers] sftp secrets migrated to Asset Store');
  }
  return list;
}

export async function saveSftpServer(ctx: Context, server: SftpServer, originalHost: string): Promise<void> {
  const json: string = await readRawStrict(ctx, KEY_SFTP);
  const list: SftpServer[] = JSON.parse(json) as SftpServer[];
  /* FIX-5: secrets -> Asset Store; the JSON keeps the sanitized list */
  const sec: SecretMapRead = await readSecretMap(SEC_SFTP);
  const key = secKey(server.host, server.port, 22);
  let secMap = sec.map;
  if (originalHost.length > 0) {
    secMap = mapWithoutPrefix(secMap, originalHost + '|');
  }
  secMap = mapSet(secMap, key, sftpSecretJson(server.password, server.keyPass));
  const stored = sec.ok ? await writeSecretMap(SEC_SFTP, secMap) : false;
  let replaced = false;
  for (let i = 0; i < list.length; i++) {
    if (list[i].host === originalHost) {
      list[i] = server;
      replaced = true;
      break;
    }
  }
  if (!replaced) {
    list.push(server);
  }
  await writeSftp(ctx, stored ? sanitizeSftp(list) : list);
  console.info('[Servers] sftp saved: ' + server.name);
}

export async function removeSftpServer(ctx: Context, host: string): Promise<void> {
  const json: string = await readRawStrict(ctx, KEY_SFTP);
  const list: SftpServer[] = JSON.parse(json) as SftpServer[];
  const kept: SftpServer[] = [];
  for (let i = 0; i < list.length; i++) {
    if (list[i].host !== host) {
      kept.push(list[i]);
    }
  }
  /* FIX-5: drop the stored secret together with the entry */
  const sec: SecretMapRead = await readSecretMap(SEC_SFTP);
  if (sec.ok) {
    await writeSecretMap(SEC_SFTP, mapWithoutPrefix(sec.map, host + '|'));
  }
  await writeSftp(ctx, kept);
  console.info('[Servers] sftp removed: ' + host);
}

/** 书库文件夹 entry (我的文件 root; add/delete + persist since 2026-09-18). */
export interface LibFolder {
  name: string;
  path: string;
}

const KEY_LIBFOLDER = 'libfolder';

async function writeLibFolder(ctx: Context, list: LibFolder[]): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_LIBFOLDER, JSON.stringify(list));
    await prefs.flush();
  } catch (e) {
    console.error('[Servers] write failed: ' + KEY_LIBFOLDER);
  }
}

export async function getLibFolders(ctx: Context): Promise<LibFolder[]> {
  const json: string = await readRaw(ctx, KEY_LIBFOLDER);
  const list: LibFolder[] = JSON.parse(json) as LibFolder[];
  return list;
}

export async function saveLibFolders(ctx: Context, list: LibFolder[]): Promise<void> {
  await writeLibFolder(ctx, list);
  console.info('[Servers] libfolders saved: ' + list.length);
}
