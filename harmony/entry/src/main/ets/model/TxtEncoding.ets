import fs from '@ohos.file.fs';
import util from '@ohos.util';

/**
 * B2: TXT charset detection + UTF-8 transcode cache.
 *
 * The engine opens .txt as-is; a GBK/Big5/UTF-16 file therefore renders as
 * garbage. We sniff the head bytes before the open and, when the file is not
 * UTF-8, write a UTF-8 copy into cacheDir/txt keyed by
 * (name, size, mtime, charset). The reader keeps the ORIGINAL path as its
 * logical path, so progress/bookmarks/sync are unaffected.
 */

export const TXT_CHARSETS: string[] = ['auto', 'utf-8', 'gbk', 'gb18030', 'big5'];

export interface TxtDecodePlan {
  /** decode charset; '' when the file is already UTF-8 (no transcode) */
  charset: string;
  needsTranscode: boolean;
}

const HEAD_BYTES = 64 * 1024;
const MAX_TRANSCODE_BYTES = 64 * 1024 * 1024;
const CHUNK_BYTES = 1024 * 1024;

function cjkRatio(s: string): number {
  let cjk = 0;
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c === 0xFFFD) {
      return -1;
    }
    if (c > 0x7F) {
      n++;
    }
    if ((c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3000 && c <= 0x303F)) {
      cjk++;
    }
  }
  return n === 0 ? 0 : cjk / n;
}

/** Strict UTF-8 decode that tolerates a sample cut in the middle of a
 * multi-byte character (N-05): retry after trimming up to 3 trailing bytes
 * instead of declaring the whole file non-UTF-8. */
function decodeUtf8Strict(head: Uint8Array): string | undefined {
  for (let cut = 0; cut <= 3; cut++) {
    const n: number = head.length - cut;
    if (n <= 0) {
      break;
    }
    try {
      const dec = util.TextDecoder.create('utf-8', { fatal: true });
      return dec.decodeToString(head.subarray(0, n));
    } catch (e) {
      /* truncated tail byte: try a shorter slice */
    }
  }
  return undefined;
}

function decodeHead(bytes: Uint8Array, charset: string): string {
  try {
    const dec = util.TextDecoder.create(charset);
    return dec.decodeToString(bytes);
  } catch (e) {
    return '';
  }
}

/** Decide the decode charset from the head bytes (BOM > forced > heuristic). */
export function detectTxtCharset(head: Uint8Array, forced: string): TxtDecodePlan {
  const p: TxtDecodePlan = { charset: '', needsTranscode: false };
  if (head.length >= 3 && head[0] === 0xEF && head[1] === 0xBB && head[2] === 0xBF) {
    return p;   /* UTF-8 BOM: engine handles it */
  }
  if (head.length >= 2 && head[0] === 0xFF && head[1] === 0xFE) {
    p.charset = 'utf-16le';
    p.needsTranscode = true;
    return p;
  }
  if (head.length >= 2 && head[0] === 0xFE && head[1] === 0xFF) {
    p.charset = 'utf-16be';
    p.needsTranscode = true;
    return p;
  }
  if (forced.length > 0 && forced !== 'auto') {
    /* honour the user's choice literally: decode the raw bytes AS that
     * charset and hand the engine a UTF-8 copy (forcing the wrong charset
     * shows mojibake, which is how the user can tell the choice took). */
    p.charset = forced;
    p.needsTranscode = true;
    return p;
  }
  /* strict UTF-8 first: a successful decode with sensible CJK density wins */
  let utf8Ok = false;
  const s: string | undefined = decodeUtf8Strict(head);
  if (s !== undefined && s.indexOf('\uFFFD') < 0) {
    utf8Ok = true;
    const r: number = cjkRatio(s);
    if (r >= 0 && r <= 0.98) {
      return p;
    }
  }
  /* not valid UTF-8: score the CJK-bearing single/double byte candidates */
  const cands: string[] = ['gbk', 'gb18030', 'big5'];
  let best: string = '';
  let bestScore: number = -1;
  for (let i = 0; i < cands.length; i++) {
    const s: string = decodeHead(head, cands[i]);
    if (s.length === 0) {
      continue;
    }
    const r: number = cjkRatio(s);
    if (r > bestScore) {
      bestScore = r;
      best = cands[i];
    }
  }
  if (!utf8Ok && bestScore > 0.3 && best.length > 0) {
    p.charset = best;
    p.needsTranscode = true;
  }
  return p;
}

function readHead(path: string): Uint8Array {
  const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
  try {
    const st: fs.Stat = fs.statSync(f.fd);
    const n: number = st.size < HEAD_BYTES ? st.size : HEAD_BYTES;
    const buf: ArrayBuffer = new ArrayBuffer(n);
    const got: number = fs.readSync(f.fd, buf);
    return new Uint8Array(buf.slice(0, got));
  } finally {
    fs.closeSync(f);
  }
}

/** Synchronous head sniff (avoids an extra async hop before the open). */
export function planTxtOpenSync(path: string, forced: string): TxtDecodePlan {
  try {
    const head: Uint8Array = readHead(path);
    return detectTxtCharset(head, forced);
  } catch (e) {
    const p: TxtDecodePlan = { charset: '', needsTranscode: false };
    return p;
  }
}

function cacheKeyFor(path: string, charset: string, size: number, mtime: number): string {
  let base: string = path.substring(path.lastIndexOf('/') + 1);
  base = base.replace(/[^A-Za-z0-9._-]/g, '_');
  return base + '_' + size + '_' + mtime + '_' + charset + '.txt';
}

/**
 * Transcode `path` (charset) into a cached UTF-8 copy. Returns the copy path,
 * or '' when the file is too large / decoding fails (caller keeps the
 * original: garbage text is better than a blocked open).
 */
export async function transcodeTxtToUtf8(ctx: Context, path: string, charset: string): Promise<string> {
  let tmp: string = '';
  try {
    const st: fs.Stat = fs.statSync(path);
    if (st.size > MAX_TRANSCODE_BYTES || st.size <= 0) {
      return '';
    }
    const dir: string = ctx.cacheDir + '/txt';
    try {
      fs.mkdirSync(dir, true);
    } catch (e) { /* exists */ }
    const outPath: string = dir + '/' + cacheKeyFor(path, charset, st.size, Math.floor(st.mtime));
    if (fs.accessSync(outPath)) {
      return outPath;
    }
    tmp = outPath + '.part';
    let dec: util.TextDecoder;
    try {
      dec = util.TextDecoder.create(charset, { fatal: false });
    } catch (e) {
      return '';
    }
    const enc = new util.TextEncoder();
    const src = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const dst = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      const buf: ArrayBuffer = new ArrayBuffer(CHUNK_BYTES);
      let remaining: number = st.size;
      let first: boolean = true;
      while (remaining > 0) {
        const want: number = remaining < CHUNK_BYTES ? remaining : CHUNK_BYTES;
        const got: number = fs.readSync(src.fd, buf, { length: want });
        if (got <= 0) {
          break;
        }
        let bytes: Uint8Array = new Uint8Array(buf.slice(0, got));
        if (first && bytes.length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xFE) {
          bytes = bytes.subarray(2);
        }
        first = false;
        const text: string = dec.decodeToString(bytes, { stream: true });
        if (text.length > 0) {
          const out: Uint8Array = enc.encodeInto(text);
          fs.writeSync(dst.fd, out.buffer);
        }
        remaining -= got;
      }
      const tail: string = dec.decodeToString(new Uint8Array(0));
      if (tail.length > 0) {
        fs.writeSync(dst.fd, enc.encodeInto(tail).buffer);
      }
    } finally {
      fs.closeSync(src);
      fs.closeSync(dst);
    }
    try {
      fs.renameSync(tmp, outPath);
    } catch (e) {
      return '';
    }
    tmp = '';
    return outPath;
  } catch (e) {
    return '';
  } finally {
    if (tmp.length > 0) {
      try {
        fs.unlinkSync(tmp);
      } catch (e) { /* best effort */ }
    }
  }
}

/** Human label for a charset id (auto/UTF-8/GBK/GB18030/Big5). */
export function txtCharsetLabel(id: string): string {
  if (id === 'auto') {
    return 'Auto';
  }
  if (id === 'utf-8') {
    return 'UTF-8';
  }
  if (id === 'gbk') {
    return 'GBK';
  }
  if (id === 'gb18030') {
    return 'GB18030';
  }
  if (id === 'big5') {
    return 'Big5';
  }
  return id;
}
