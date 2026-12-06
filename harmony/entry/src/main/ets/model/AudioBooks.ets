import preferences from '@ohos.data.preferences';
import fs from '@ohos.file.fs';

/**
 * C1: audiobook library + per-book position (preferences, ReadingProgress
 * style). Files imported by the picker are copied into filesDir/Audio so they
 * survive cache purges and picker grants.
 */

export interface AudioChapter {
  title: string;
  startMs: number;
}

export interface AudioBook {
  /** sandbox path of the imported copy */
  path: string;
  title: string;
  author: string;
  durationMs: number;
  positionMs: number;
  lastPlayed: string;
  chapters: AudioChapter[];
}

const PREF_NAME = 'librera_audiobooks';
const KEY_BOOKS = 'books';
const MAX_BOOKS = 500;

let pref: preferences.Preferences | undefined = undefined;

async function getPrefs(ctx: Context): Promise<preferences.Preferences> {
  if (pref === undefined) {
    pref = await preferences.getPreferences(ctx, PREF_NAME);
  }
  return pref;
}

export async function loadAudioBooks(ctx: Context): Promise<AudioBook[]> {
  try {
    const p = await getPrefs(ctx);
    const json: string = await p.get(KEY_BOOKS, '[]') as string;
    const arr: ESObject = JSON.parse(json) as ESObject;
    if (!Array.isArray(arr)) {
      return [];
    }
    const src: ESObject[] = arr as ESObject[];
    const out: AudioBook[] = [];
    for (let i = 0; i < src.length; i++) {
      const r: ESObject = src[i];
      if (r === null || r === undefined) {
        continue;
      }
      const path: string = typeof r.path === 'string' ? r.path as string : '';
      if (path.length === 0) {
        continue;
      }
      const chapters: AudioChapter[] = [];
      const cr: ESObject = r.chapters;
      if (Array.isArray(cr)) {
        const ca: ESObject[] = cr as ESObject[];
        for (let j = 0; j < ca.length; j++) {
          const c: ESObject = ca[j];
          const ch: AudioChapter = {
            title: typeof c.title === 'string' ? c.title as string : '',
            startMs: typeof c.startMs === 'number' ? Math.round(c.startMs as number) : 0
          };
          chapters.push(ch);
        }
      }
      const b: AudioBook = {
        path: path,
        title: typeof r.title === 'string' ? r.title as string : path.substring(path.lastIndexOf('/') + 1),
        author: typeof r.author === 'string' ? r.author as string : '',
        durationMs: typeof r.durationMs === 'number' ? Math.round(r.durationMs as number) : 0,
        positionMs: typeof r.positionMs === 'number' ? Math.round(r.positionMs as number) : 0,
        lastPlayed: typeof r.lastPlayed === 'string' ? r.lastPlayed as string : '',
        chapters: chapters
      };
      out.push(b);
    }
    return out;
  } catch (e) {
    return [];
  }
}

async function saveAll(ctx: Context, books: AudioBook[]): Promise<void> {
  try {
    const p = await getPrefs(ctx);
    const cap: AudioBook[] = books.length > MAX_BOOKS ? books.slice(0, MAX_BOOKS) : books;
    await p.put(KEY_BOOKS, JSON.stringify(cap));
    await p.flush();
  } catch (e) { /* best effort */ }
}

/** Insert or update by path (keeps position/duration on import collision). */
export async function upsertAudioBook(ctx: Context, book: AudioBook): Promise<void> {
  const list: AudioBook[] = await loadAudioBooks(ctx);
  let found = false;
  for (let i = 0; i < list.length; i++) {
    if (list[i].path === book.path) {
      list[i] = book;
      found = true;
      break;
    }
  }
  if (!found) {
    list.unshift(book);
  }
  await saveAll(ctx, list);
}

export async function updateAudioProgress(ctx: Context, path: string,
  positionMs: number, durationMs: number): Promise<void> {
  const list: AudioBook[] = await loadAudioBooks(ctx);
  for (let i = 0; i < list.length; i++) {
    if (list[i].path === path) {
      list[i].positionMs = Math.max(0, Math.round(positionMs));
      if (durationMs > 0) {
        list[i].durationMs = Math.round(durationMs);
      }
      list[i].lastPlayed = new Date().toISOString();
      await saveAll(ctx, list);
      return;
    }
  }
}

export async function removeAudioBook(ctx: Context, path: string): Promise<void> {
  const list: AudioBook[] = await loadAudioBooks(ctx);
  const out: AudioBook[] = [];
  for (let i = 0; i < list.length; i++) {
    if (list[i].path !== path) {
      out.push(list[i]);
    }
  }
  await saveAll(ctx, out);
  try {
    fs.unlinkSync(path);
  } catch (e) { /* already gone */ }
}

/** Copy a picked audio URI into filesDir/Audio with a unique name. */
export async function importAudioUri(ctx: Context, uri: string, name: string): Promise<string> {
  const dir: string = ctx.filesDir + '/Audio';
  try {
    fs.mkdirSync(dir, true);
  } catch (e) { /* exists */ }
  let safe: string = name.replace(/[\\/]/g, '_');
  if (safe.length === 0) {
    safe = 'audio_' + Date.now();
  }
  let dest: string = dir + '/' + safe;
  /* D22: an earlier import with the same file name must not be overwritten */
  if (fs.accessSync(dest)) {
    const dot: number = safe.lastIndexOf('.');
    const stem: string = dot > 0 ? safe.substring(0, dot) : safe;
    const ext: string = dot > 0 ? safe.substring(dot) : '';
    dest = dir + '/' + stem + '_' + Date.now() + ext;
  }
  const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const st: fs.Stat = fs.statSync(src.fd);
    const out = fs.openSync(dest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    let done: number = 0;
    try {
      const buf: ArrayBuffer = new ArrayBuffer(256 * 1024);
      while (done < st.size) {
        const got: number = fs.readSync(src.fd, buf);
        if (got <= 0) {
          break;
        }
        fs.writeSync(out.fd, buf, { length: got });
        done += got;
      }
    } finally {
      fs.closeSync(out);
    }
    if (done !== st.size) {
      /* N-03: a short source stream used to register a half audio book */
      try {
        fs.unlinkSync(dest);
      } catch (e) { /* best effort */ }
      throw new Error('音频导入不完整');
    }
    return dest;
  } finally {
    fs.closeSync(src);
  }
}

export function audioExtOk(ext: string): boolean {
  return ext === 'mp3' || ext === 'm4a' || ext === 'm4b' || ext === 'aac'
    || ext === 'flac' || ext === 'ogg' || ext === 'wav';
}

/** mm:ss for a millisecond position. */
export function fmtAudioTime(ms: number): string {
  const total: number = Math.max(0, Math.floor(ms / 1000));
  const h: number = Math.floor(total / 3600);
  const m: number = Math.floor((total % 3600) / 60);
  const s: number = total % 60;
  if (h > 0) {
    return h + ':' + (m < 10 ? '0' : '') + m + ':' + (s < 10 ? '0' : '') + s;
  }
  return m + ':' + (s < 10 ? '0' : '') + s;
}
