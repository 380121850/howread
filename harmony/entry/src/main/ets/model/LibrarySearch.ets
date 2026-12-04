import fs from '@ohos.file.fs';
import { uniqueFileInDir } from './FileImport';
import { openDocument, pageCount, getText, closeDocument } from 'libmupdf_napi.so';
import { RecentBook } from './ReadingProgress';

/**
 * Round 6: library-level helpers (Android SearchCore / CheckDeletedBooksWorker parity):
 *  - scanDeviceBooks: best-effort scan of well-known device folders for book files
 *    (sandboxed app dirs always work; external /storage dirs are attempted and
 *    silently skipped when the platform denies access)
 *  - importPathToSandbox: copy a scanned native path into the app cache
 *  - searchLibraryText: full-text search across the library (per book: open,
 *    walk pages, match normalized text, collect excerpts with a progress callback)
 *  - findMissingBooks: library cleanup — paths whose files no longer exist
 */

/** File extensions treated as books during the device scan. */
const BOOK_EXTS: string[] = ['pdf', 'epub', 'epub2', 'txt', 'html', 'htm', 'xhtml', 'mhtml', 'shtml', 'mobi', 'azw', 'azw3', 'azw4', 'prc', 'pdb', 'fb2', 'fbd', 'docx', 'doc', 'rtf', 'md', 'cbz', 'cbr', 'zip', 'okular', 'odt', 'xps', 'oxps', 'tiff', 'tif', 'djvu', 'djv'];

/** Round 7: scan-format families (Android AppState.support* -> ExtUtils.seachExts).
 *  The whitelist only filters scanning/import, never decoding ability. */
/* 0.9.55: HTML/TXT merged into one family (Android HTML/TXT row: txt/html/
 * xhtml/mhtml/shtml/md); legacy 'html' key folds into 'txtmd' on parse. */
export const FORMAT_KEYS: string[] =
  ['pdf', 'epub', 'fb2', 'txtmd', 'mobi', 'djvu', 'xps', 'doc', 'rtf', 'odt', 'cbz', 'zip', 'tiff'];

export const FORMAT_EXTS: Record<string, string[]> = {
  'pdf': ['pdf'],
  'epub': ['epub', 'epub2'],
  'fb2': ['fb2', 'fbd'],
  'txtmd': ['txt', 'md', 'html', 'htm', 'xhtml', 'mhtml', 'shtml'],
  'mobi': ['mobi', 'azw', 'azw3', 'azw4', 'prc', 'pdb'],
  'djvu': ['djvu', 'djv'],
  'xps': ['xps', 'oxps'],
  'doc': ['doc', 'docx'],
  'rtf': ['rtf'],
  'odt': ['odt'],
  'cbz': ['cbz', 'cbr'],
  'zip': ['zip', 'okular'],
  'tiff': ['tiff', 'tif']
};

/** Parse the persisted whitelist JSON; an empty string = no filter (all allowed). */
export function parseScanFormats(json: string): Record<string, boolean> {
  const r: Record<string, boolean> = {};
  if (json.length === 0) {
    return r;
  }
  try {
    const o: object = JSON.parse(json) as object;
    const m: Record<string, boolean> = o as Record<string, boolean>;
    const keys: string[] = Object.keys(o);
    for (let i = 0; i < keys.length; i++) {
      if (keys[i] === 'html') {
        continue; /* legacy key merged into txtmd below */
      }
      r[keys[i]] = m[keys[i]] === true;
    }
    if (m['html'] !== undefined) {
      /* 0.9.55: HTML/TXT merged — stays on unless BOTH legacy keys were
       * explicitly off (e.g. {"html":false} with txtmd unset keeps txt on) */
      r['txtmd'] = (m['txtmd'] !== false) || (m['html'] !== false);
    }
  } catch (e) {
    return {};
  }
  return r;
}

/** Calibre metadata.opf sidecar facts (title/creator/series). */
export interface CalibreMeta {
  title: string;
  author: string;
  series: string;
  seriesIndex: number;
}

/** Read the Calibre metadata.opf sidecar next to `bookPath` (Android
 *  isUseCalibreOpf parity). Returns null when missing/unreadable/empty. */
export function readCalibreMeta(bookPath: string): CalibreMeta | null {
  const dot: number = bookPath.lastIndexOf('.');
  if (dot < 0 || dot <= bookPath.lastIndexOf('/')) {
    return null;
  }
  const opfPath: string = bookPath.substring(0, dot) + '.opf';
  let text: string = '';
  try {
    if (!fs.accessSync(opfPath)) {
      return null;
    }
    text = fs.readTextSync(opfPath);
  } catch (e) {
    return null;
  }
  if (text.length === 0) {
    return null;
  }
  const titleM: RegExpMatchArray | null = text.match(/<dc:title[^>]*>([\s\S]*?)<\/dc:title>/);
  const creatorM: RegExpMatchArray | null = text.match(/<dc:creator[^>]*>([\s\S]*?)<\/dc:creator>/);
  const seriesM: RegExpMatchArray | null = text.match(/name="calibre:series"\s+content="([^"]*)"/);
  const idxM: RegExpMatchArray | null = text.match(/name="calibre:series_index"\s+content="([^"]*)"/);
  const meta: CalibreMeta = {
    title: titleM !== null ? titleM[1].trim() : '',
    author: creatorM !== null ? creatorM[1].trim() : '',
    series: seriesM !== null ? seriesM[1].trim() : '',
    seriesIndex: idxM !== null ? parseFloat(idxM[1]) : 0
  };
  if (meta.title.length === 0 && meta.author.length === 0) {
    return null;
  }
  return meta;
}

/** Is `ext` allowed under the whitelist? Empty map = everything allowed. */
export function isExtAllowed(ext: string, fmt: Record<string, boolean>): boolean {
  const keys: string[] = Object.keys(fmt);
  if (keys.length === 0) {
    return true;
  }
  const e: string = ext.toLowerCase();
  const fkeys: string[] = Object.keys(FORMAT_EXTS);
  for (let i = 0; i < fkeys.length; i++) {
    const exts: string[] = FORMAT_EXTS[fkeys[i]];
    if (exts.indexOf(e) >= 0) {
      return fmt[fkeys[i]] !== false;
    }
  }
  return true; /* unknown family: not filtered */
}

/** Per-book page cap for full-text search (keeps huge PDFs bounded). */
const SEARCH_PAGE_CAP: number = 300;

/** Excerpt length shown around a match. */
const EXCERPT_LEN: number = 48;

export interface ScanHit {
  path: string;
  name: string;
}

export interface LibSearchHit {
  path: string;
  title: string;
  page: number;    /* 0-based */
  excerpt: string;
}

function hasBookExt(name: string, fmt: Record<string, boolean>): boolean {
  const dot: number = name.lastIndexOf('.');
  if (dot < 0 || dot === name.length - 1) {
    return false;
  }
  const ext: string = name.substring(dot + 1).toLowerCase();
  return BOOK_EXTS.indexOf(ext) >= 0 && isExtAllowed(ext, fmt);
}

function listBooksInDir(dir: string, out: ScanHit[], depth: number, maxDepth: number,
  fmt: Record<string, boolean>, skipNoMedia: boolean): void {
  if (depth > maxDepth) {
    return;
  }
  let names: string[] = [];
  try {
    names = fs.listFileSync(dir);
  } catch (e) {
    return; /* unreadable/forbidden dir — skip silently */
  }
  if (skipNoMedia && names.indexOf('.nomedia') >= 0) {
    return; /* Android semantics: folder marked with .nomedia is skipped */
  }
  for (let i = 0; i < names.length; i++) {
    const full: string = dir.endsWith('/') ? dir + names[i] : dir + '/' + names[i];
    let isDir = false;
    try {
      isDir = fs.statSync(full).isDirectory();
    } catch (e) {
      continue;
    }
    if (isDir) {
      listBooksInDir(full, out, depth + 1, maxDepth, fmt, skipNoMedia);
    } else if (hasBookExt(names[i], fmt)) {
      out.push({ path: full, name: names[i] });
    }
  }
}

/**
 * Scan well-known folders for book files. Directories that cannot be listed
 * (platform sandbox limits) are skipped; the result contains whatever was
 * reachable. External paths are attempted before the app sandbox ones.
 * `fmt` (Round 7) is the optional scan-format whitelist; `skipNoMedia`
 * skips folders marked with a .nomedia file.
 */
export function scanDeviceBooks(ctx: Context, maxDepth: number = 3,
  fmt: Record<string, boolean> = {}, skipNoMedia: boolean = true,
  extraRoots: string[] = []): ScanHit[] {
  const candidates: string[] = [];
  /* 0.9.75 P1: caller-supplied roots first (public Download on tablet/PC) */
  for (let e = 0; e < extraRoots.length; e++) {
    if (extraRoots[e].length > 0) {
      candidates.push(extraRoots[e]);
    }
  }
  candidates.push('/storage/emulated/0/Download');
  candidates.push('/storage/emulated/0/Documents');
  candidates.push('/storage/emulated/0/Books');
  candidates.push(ctx.filesDir);
  candidates.push(ctx.cacheDir);
  const out: ScanHit[] = [];
  for (let i = 0; i < candidates.length; i++) {
    listBooksInDir(candidates[i], out, 0, maxDepth, fmt, skipNoMedia);
  }
  return out;
}

/** Scan ONE folder (recursively) for book files (Android scanSingleFolder
 * parity, 2026-09-25): per-folder quick scan for the library-folder rows. */
export function scanFolderBooks(ctx: Context, root: string, maxDepth: number = 3,
  fmt: Record<string, boolean> = {}, skipNoMedia: boolean = true): ScanHit[] {
  const out: ScanHit[] = [];
  listBooksInDir(root, out, 0, maxDepth, fmt, skipNoMedia);
  return out;
}

/** Copy a scanned native-path book into the app cache; returns the sandbox path. */
export function importPathToSandbox(ctx: Context, srcPath: string): string {
  return importPathToDir(ctx, srcPath, ctx.cacheDir);
}

/** 0.9.75 P1: copy a scanned book into a persistent directory (no overwrite). */
export function importPathToDir(ctx: Context, srcPath: string, dir: string): string {
  const name: string = srcPath.substring(srcPath.lastIndexOf('/') + 1);
  try {
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
  } catch (e) {
    /* exists */
  }
  const target: string = uniqueFileInDir(dir, name);
  try {
    fs.copyFileSync(srcPath, target);
    return target;
  } catch (e) {
    console.error('[LibrarySearch] copy failed: ' + srcPath);
    return '';
  }
}

function normalize(s: string): string {
  return s.toLowerCase().replace(/\s+/g, ' ');
}

/** Build a short excerpt around the first match inside `text`. */
function excerptFor(text: string, q: string): string {
  const idx: number = text.indexOf(q);
  if (idx < 0) {
    return text.substring(0, EXCERPT_LEN);
  }
  const start: number = Math.max(0, idx - EXCERPT_LEN / 2);
  let ex: string = text.substring(start, Math.min(text.length, start + EXCERPT_LEN));
  if (start > 0) {
    ex = '…' + ex;
  }
  if (start + EXCERPT_LEN < text.length) {
    ex = ex + '…';
  }
  return ex;
}

/**
 * Full-text search across the library. Books are opened one at a time so the
 * MuPDF handle count stays at 1; `onProgress(done, total)` updates the UI and
 * a `true` return from it cancels the run. Reflowable/binary failures are
 * skipped book-by-book so one bad file cannot abort the whole search.
 */
export async function searchLibraryText(
  books: RecentBook[],
  query: string,
  onProgress: (done: number, total: number) => boolean
): Promise<LibSearchHit[]> {
  const hits: LibSearchHit[] = [];
  const q: string = normalize(query);
  if (q.length === 0) {
    return hits;
  }
  for (let i = 0; i < books.length; i++) {
    if (!onProgress(i, books.length)) {
      break;
    }
    const book = books[i];
    let handle: ESObject | undefined = undefined;
    try {
      handle = openDocument(book.path);
      const total: number = pageCount(handle) as number;
      const cap: number = Math.min(total, SEARCH_PAGE_CAP);
      for (let p = 0; p < cap; p++) {
        let raw: string = '';
        try {
          raw = getText(handle, p, 1.0) as string;
        } catch (e) {
          break; /* page text unreadable — stop inside this book */
        }
        if (raw.length === 0) {
          continue;
        }
        if (normalize(raw).indexOf(q) >= 0) {
          hits.push({ path: book.path, title: book.title, page: p, excerpt: excerptFor(raw, query) });
          if (hits.length >= 200) {
            onProgress(books.length, books.length);
            return hits;
          }
        }
      }
    } catch (e) {
      /* unopenable book — skip */
    } finally {
      if (handle !== undefined) {
        try {
          closeDocument(handle);
        } catch (e2) {
          /* ignore */
        }
      }
    }
  }
  onProgress(books.length, books.length);
  return hits;
}

/** Library cleanup: return paths whose backing file has disappeared. */
export function findMissingBooks(books: RecentBook[]): string[] {
  const missing: string[] = [];
  for (let i = 0; i < books.length; i++) {
    if (books[i].path.startsWith('remote://')) {
      continue; /* Round 8: remote books have no local file; they stream or use the cache */
    }
    try {
      if (!fs.accessSync(books[i].path)) {
        missing.push(books[i].path);
      }
    } catch (e) {
      missing.push(books[i].path);
    }
  }
  return missing;
}
