import fs from '@ohos.file.fs';
import zlib from '@ohos.zlib';
import util from '@ohos.util';
import { convertFormatAsync, archiveListAsync, archiveExtractAsync, ConvertResult } from 'libmupdf_napi.so';

/**
 * 0.9.73: HarmonyOS format converters (libhrfmt), ZIP container helpers and
 * generic archive browsing.
 *
 *  - AZW/AZW3/MOBI -> cached EPUB   (libmobi)
 *  - AZW4          -> cached PDF    (libmobi Print Replica)
 *  - DOC           -> cached HTML   (antiword)
 *  - CBR           -> cached CBZ    (libarchive RAR reader + miniz writer)
 *  - image folder  -> cached CBZ    (miniz; folder as a book)
 *
 * The converted file is a cache artefact; the Reader keeps the ORIGINAL path
 * as its logicalPath so progress/bookmarks/sync stay keyed to the real book.
 * Cache: <cacheDir>/converted/<name>_<size>_<mtime>.<target-ext>, rebuilt when
 * the source changes; trimmed to 2GB / 30 days on every new conversion.
 */

export function isNativeConvertExt(ext: string): boolean {
  return ext === 'azw' || ext === 'azw3' || ext === 'azw4' || ext === 'doc' || ext === 'cbr';
}

/** MOBI-family extensions (native engine opens them; conversion is the
 * fallback for KF8 books renamed to .mobi/.prc/.pdb). */
export function isMobiFamilyExt(ext: string): boolean {
  return ext === 'mobi' || ext === 'prc' || ext === 'pdb';
}

function targetExt(ext: string): string {
  if (ext === 'azw' || ext === 'azw3' || ext === 'mobi' || ext === 'prc' || ext === 'pdb') {
    return 'epub';
  }
  if (ext === 'azw4') {
    return 'pdf';
  }
  if (ext === 'doc') {
    return 'html';
  }
  return 'cbz';
}

function kindOf(ext: string): number {
  if (ext === 'azw' || ext === 'azw3' || ext === 'mobi' || ext === 'prc' || ext === 'pdb') {
    return 0;
  }
  if (ext === 'doc') {
    return 1;
  }
  if (ext === 'cbr') {
    return 2;
  }
  if (ext === 'azw4') {
    return 3;
  }
  return 4; /* image folder -> CBZ */
}

/** Native error code -> user-facing Chinese text. */
export function convertErrorText(code: number): string {
  switch (code) {
    case 1: return '暂不支持该格式';
    case 2: return '该文件受 DRM 保护，无法打开';
    case 3: return '文件损坏或格式不正确';
    case 4: return '无法读写转换缓存';
    case 5: return '压缩包内没有找到图片';
    case 6: return '文件过大，转换失败';
    case 7: return '已取消';
    default: return '转换失败';
  }
}

type ProgressFn = (pct: number) => void;

const CACHE_MAX_BYTES: number = 2 * 1024 * 1024 * 1024;
const CACHE_MAX_AGE_MS: number = 30 * 24 * 3600 * 1000;

/* 0.9.73: one conversion per output path at a time. The reader open and
 * the cover generator both convert the same book right after a tap;
 * sharing a single promise avoids duplicate work and tmp-path races. */
const inflight: Map<string, Promise<string>> = new Map<string, Promise<string>>();

class CacheEntry {
  name: string;
  size: number;
  mtime: number;

  constructor(name: string, size: number, mtime: number) {
    this.name = name;
    this.size = size;
    this.mtime = mtime;
  }
}

/** Best-effort trim: drop expired entries, then oldest until under the cap. */
function trimConvertCache(dir: string): void {
  try {
    const names: string[] = fs.listFileSync(dir);
    if (names.length === 0) {
      return;
    }
    const items: CacheEntry[] = [];
    let total: number = 0;
    for (let i = 0; i < names.length; i++) {
      try {
        const st = fs.statSync(dir + '/' + names[i]);
        if (!st.isFile()) {
          continue;
        }
        items.push(new CacheEntry(names[i], st.size, st.mtime * 1000));
        total += st.size;
      } catch (e) { /* vanished: skip */ }
    }
    const now: number = Date.now();
    for (let i = 0; i < items.length; i++) {
      if (now - items[i].mtime > CACHE_MAX_AGE_MS) {
        try {
          fs.unlinkSync(dir + '/' + items[i].name);
          total -= items[i].size;
          items[i].size = 0;
        } catch (e) { /* skip */ }
      }
    }
    if (total <= CACHE_MAX_BYTES) {
      return;
    }
    items.sort((a: CacheEntry, b: CacheEntry): number => a.mtime - b.mtime);
    for (let i = 0; i < items.length && total > CACHE_MAX_BYTES; i++) {
      if (items[i].size === 0) {
        continue;
      }
      try {
        fs.unlinkSync(dir + '/' + items[i].name);
        total -= items[i].size;
      } catch (e) { /* skip */ }
    }
  } catch (e) { /* best effort */ }
}

function cacheSafe(name: string): string {
  return name.replace(/[^A-Za-z0-9_-]/g, '_').substring(0, 40);
}

/** Shared runner: convert to out.tmp then atomically rename to out. */
async function runConvert(src: string, out: string, kind: number, onProgress?: ProgressFn): Promise<void> {
  const tmp: string = `${out}.tmp${Date.now()}${Math.floor(Math.random() * 1000)}`;
  try {
    fs.unlinkSync(tmp);
  } catch (e) { /* none */ }

  let rc: number = -1;
  let msg: string = '';
  try {
    const cb: ProgressFn | undefined = onProgress;
    const r: ConvertResult = cb !== undefined
      ? await convertFormatAsync(src, tmp, kind, cb)
      : await convertFormatAsync(src, tmp, kind);
    rc = r.code;
    msg = r.message;
  } catch (e) {
    rc = -1;
    msg = e instanceof Error ? e.message : String(e);
  }
  if (rc !== 0) {
    try {
      fs.unlinkSync(tmp);
    } catch (e) { /* none */ }
    const text: string = msg.length > 0 ? `${convertErrorText(rc)}（${msg}）` : convertErrorText(rc);
    throw new Error(text);
  }
  try {
    fs.renameSync(tmp, out);
  } catch (e) {
    /* some filesystems refuse to replace on rename: retry once */
    try {
      fs.unlinkSync(out);
    } catch (e2) { /* none */ }
    fs.renameSync(tmp, out);
  }
}

/**
 * Convert `src` (extension `ext`) into the shared converted cache and return
 * the cached path. Throws Error with a Chinese message on failure.
 */
export async function convertForOpen(ctx: Context, src: string, ext: string,
  onProgress?: ProgressFn): Promise<string> {
  const st = fs.statSync(src);
  const base: string = cacheSafe(src.substring(src.lastIndexOf('/') + 1).replace(/\.[^.]+$/, ''));
  const key: string = `${base}_${st.size}_${Math.floor(st.mtime)}_${ext}`;
  const dir: string = ctx.cacheDir + '/converted';
  try {
    fs.mkdirSync(dir, true);
  } catch (e) { /* exists */ }
  const out: string = `${dir}/${key}.${targetExt(ext)}`;
  try {
    if (fs.statSync(out).size > 0) {
      console.info(`[FormatConvert] cache hit: ${out}`);
      return out;
    }
  } catch (e) { /* not cached yet */ }

  const prev: Promise<string> | undefined = inflight.get(out);
  if (prev !== undefined) {
    return prev;
  }
  const job: Promise<string> = convertOnce(src, out, ext, onProgress);
  inflight.set(out, job);
  try {
    return await job;
  } finally {
    inflight.delete(out);
  }
}

/** Single conversion job shared by concurrent convertForOpen callers. */
async function convertOnce(src: string, out: string, ext: string,
  onProgress?: ProgressFn): Promise<string> {
  await runConvert(src, out, kindOf(ext), onProgress);
  console.info(`[FormatConvert] ${ext} -> ${out}`);
  trimConvertCache(out.substring(0, out.lastIndexOf('/')));
  return out;
}

/**
 * 0.9.73 folder-as-book: pack the images of a local folder into a cached CBZ.
 * Folder mtime keys the cache (adding/removing images bumps it).
 */
export async function packFolderToCbz(ctx: Context, dirPath: string,
  onProgress?: ProgressFn): Promise<string> {
  const st = fs.statSync(dirPath);
  const base: string = cacheSafe(dirPath.substring(dirPath.lastIndexOf('/') + 1));
  const out: string = `${ctx.cacheDir}/folders/${base}_${Math.floor(st.mtime)}.cbz`;
  try {
    fs.mkdirSync(ctx.cacheDir + '/folders', true);
  } catch (e) { /* exists */ }
  try {
    if (fs.statSync(out).size > 0) {
      return out;
    }
  } catch (e) { /* not packed yet */ }
  await runConvert(dirPath, out, 4, onProgress);
  console.info(`[FormatConvert] folder -> ${out}`);
  return out;
}

/* ------------------------------------------------------------------ */
/* ZIP containers (comic zip / fb2.zip / okular / single-book archives) */
/* ------------------------------------------------------------------ */

function le16(b: Uint8Array, i: number): number {
  return b[i] | (b[i + 1] << 8);
}

function le32(b: Uint8Array, i: number): number {
  return (b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24)) >>> 0;
}

/**
 * Entry names of a zip archive, read from the central directory. Returns an
 * empty array when the file is not a readable zip (caller falls back to the
 * engine's own CBZ detection).
 */
export function zipEntryNames(path: string): string[] {
  const names: string[] = [];
  let file: fs.File | undefined = undefined;
  try {
    file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const st = fs.statSync(path);
    const size: number = st.size;
    if (size < 22) {
      return names;
    }
    const tailLen: number = Math.min(size, 66 * 1024);
    const tail = new ArrayBuffer(tailLen);
    fs.readSync(file.fd, tail, { offset: size - tailLen, length: tailLen });
    const b = new Uint8Array(tail);
    let eocd: number = -1;
    for (let i = b.length - 22; i >= 0; i--) {
      if (b[i] === 0x50 && b[i + 1] === 0x4B && b[i + 2] === 0x05 && b[i + 3] === 0x06) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) {
      return names;
    }
    const count: number = le16(b, eocd + 10);
    const cdSize: number = le32(b, eocd + 12);
    const cdOffset: number = le32(b, eocd + 16);
    if (count === 0 || cdSize === 0 || cdSize > 64 * 1024 * 1024) {
      return names;
    }
    const cd = new ArrayBuffer(cdSize);
    fs.readSync(file.fd, cd, { offset: cdOffset, length: cdSize });
    const c = new Uint8Array(cd);
    const dec = util.TextDecoder.create('utf-8');
    let p: number = 0;
    for (let n = 0; n < count && p + 46 <= c.length; n++) {
      if (!(c[p] === 0x50 && c[p + 1] === 0x4B && c[p + 2] === 0x01 && c[p + 3] === 0x02)) {
        break;
      }
      const nameLen: number = le16(c, p + 28);
      const extraLen: number = le16(c, p + 30);
      const commentLen: number = le16(c, p + 32);
      const nameBytes: Uint8Array = c.slice(p + 46, p + 46 + nameLen);
      try {
        names.push(dec.decodeToString(nameBytes));
      } catch (e) {
        let fallback: string = '';
        for (let i = 0; i < nameBytes.length; i++) {
          fallback += String.fromCharCode(nameBytes[i]);
        }
        names.push(fallback);
      }
      p += 46 + nameLen + extraLen + commentLen;
    }
  } catch (e) {
    console.warn('[FormatConvert] zip scan failed: ' + String(e));
  } finally {
    if (file !== undefined) {
      try {
        fs.closeSync(file);
      } catch (e) { /* ignore */ }
    }
  }
  return names;
}

/** Extract one zip entry into <cacheDir>/unzip/<key>/ and return its path. */
export async function extractZipEntry(ctx: Context, zipPath: string, entryName: string): Promise<string> {
  const st = fs.statSync(zipPath);
  const base: string = cacheSafe(zipPath.substring(zipPath.lastIndexOf('/') + 1));
  const key: string = `${base}_${st.size}_${Math.floor(st.mtime)}`;
  const outDir: string = ctx.cacheDir + '/unzip/' + key;
  const target: string = outDir + '/' + entryName;
  try {
    if (fs.statSync(target).size > 0) {
      return target;
    }
  } catch (e) { /* not extracted yet */ }
  try {
    fs.rmdirSync(outDir);
  } catch (e) { /* fresh */ }
  fs.mkdirSync(outDir, true);
  const zopt: zlib.Options = { level: 1 };
  await zlib.unzipFile(zipPath, outDir, zopt);
  console.info(`[FormatConvert] unzipped ${zipPath} -> ${outDir}`);
  return target;
}

/* ------------------------------------------------------------------ */
/* generic archive browsing (zip / tar / rar / cpio ...)                */
/* ------------------------------------------------------------------ */

export class ArchiveEntry {
  name: string = '';
  size: number = 0;
  isDir: boolean = false;
  enc: boolean = false;
}

/** List archive entries through libarchive (async worker). */
export async function listArchive(path: string): Promise<ArchiveEntry[]> {
  const out: ArchiveEntry[] = [];
  try {
    const json: string = await archiveListAsync(path);
    const arr: object[] = JSON.parse(json) as object[];
    for (let i = 0; i < arr.length; i++) {
      const r: Record<string, Object> = arr[i] as Record<string, Object>;
      const e = new ArchiveEntry();
      e.name = typeof r['name'] === 'string' ? r['name'] as string : '';
      e.size = typeof r['size'] === 'number' ? r['size'] as number : 0;
      e.isDir = r['isDir'] === true;
      e.enc = r['enc'] === true;
      if (e.name.length > 0) {
        out.push(e);
      }
    }
  } catch (e) {
    console.warn('[FormatConvert] archive list failed: ' + String(e));
  }
  return out;
}

/** Extract one archive entry into the archive cache and return its path. */
export async function extractArchiveEntry(ctx: Context, archivePath: string, entryName: string): Promise<string> {
  const st = fs.statSync(archivePath);
  const base: string = cacheSafe(archivePath.substring(archivePath.lastIndexOf('/') + 1));
  const key: string = `${base}_${st.size}_${Math.floor(st.mtime)}`;
  const outDir: string = ctx.cacheDir + '/archives/' + key;
  const leaf: string = entryName.substring(entryName.lastIndexOf('/') + 1);
  const target: string = outDir + '/' + leaf;
  try {
    if (fs.statSync(target).size > 0) {
      return target;
    }
  } catch (e) { /* not extracted yet */ }
  fs.mkdirSync(outDir, true);
  const r: ConvertResult = await archiveExtractAsync(archivePath, entryName, target);
  if (r.code !== 0) {
    try {
      fs.unlinkSync(target);
    } catch (e) { /* none */ }
    const text: string = r.message.length > 0 ? `${convertErrorText(r.code)}（${r.message}）` : convertErrorText(r.code);
    throw new Error(text);
  }
  return target;
}
