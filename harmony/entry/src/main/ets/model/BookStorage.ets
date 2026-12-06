import fs from '@ohos.file.fs';
import picker from '@ohos.file.picker';
import environment from '@ohos.file.environment';
import deviceInfo from '@ohos.deviceInfo';
import zlib from '@ohos.zlib';
import preferences from '@ohos.data.preferences';
import { abilityAccessCtrl } from '@kit.AbilityKit';
import common from '@ohos.app.ability.common';
import { importUriToDir, uniqueFileInDir } from './FileImport';
import { exportRecentBooks, replaceRecentBooks, RecentBook } from './ReadingProgress';
import { exportBookmarks, replaceBookmarks, Bookmark } from './Bookmarks';
import { exportAllNotes, replaceAllNotes, AiNote } from './Notes';
import { exportPlaylistsPayload, importPlaylistsPayload } from './Playlists';

/**
 * 0.9.75 P1: persistent book storage (Android public-storage parity within
 * HarmonyOS sandbox rules).
 *
 * Books live in filesDir/Books (survives app restarts and system cache
 * cleaning). cacheDir only keeps derived data (covers / conversions / export
 * temp). Phones expose books through DocumentViewPicker.save ("导出到手机
 * 存储"); tablets/2in1 may write the public Download/HowRead directory
 * directly after READ_WRITE_DOWNLOAD_DIRECTORY is granted.
 */

const PREF_STORAGE = 'librera_storage';
/* V-20: v3 walks recents + bookmarks + notes + playlists (v2 only scanned
 * recents and rewrote the other stores from that map). The new key makes
 * installs that already ran v2 run the wider scan once. */
const KEY_MIGRATED = 'booksMigratedV3';

/** Persistent library root: filesDir/Books. */
export function booksRoot(ctx: Context): string {
  return ctx.filesDir + '/Books';
}

export function ensureBooksRoot(ctx: Context): void {
  const dir: string = booksRoot(ctx);
  try {
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
  } catch (e) {
    /* already exists / concurrent creation */
  }
}

/** Non-colliding path inside any directory (creates the dir when needed). */
export function uniquePathInDir(dir: string, fileName: string): string {
  try {
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
  } catch (e) {
    /* exists */
  }
  return uniqueFileInDir(dir, fileName);
}

/** Import a picked document URI into the persistent library. */
export function importBookUri(ctx: Context, uri: string): string {
  ensureBooksRoot(ctx);
  return importUriToDir(ctx, uri, booksRoot(ctx));
}

/** Copy a scanned native path into the persistent library ('' on failure). */
export function importPathToBooks(ctx: Context, srcPath: string): string {
  ensureBooksRoot(ctx);
  const name: string = srcPath.substring(srcPath.lastIndexOf('/') + 1);
  const target: string = uniquePathInDir(booksRoot(ctx), name);
  try {
    fs.copyFileSync(srcPath, target);
    return target;
  } catch (e) {
    console.error('[BookStorage] copy failed: ' + srcPath);
    return '';
  }
}

/** Move a legacy cacheDir book into the persistent library (safe order). */
function moveCacheFileToBooks(ctx: Context, src: string): string {
  const name: string = src.substring(src.lastIndexOf('/') + 1);
  const dest: string = uniquePathInDir(booksRoot(ctx), name);
  try {
    fs.renameSync(src, dest);
    return dest;
  } catch (e) {
    /* cross-device or busy: copy + verify + delete source */
  }
  try {
    fs.copyFileSync(src, dest);
    const a: number = fs.statSync(src).size;
    const b: number = fs.statSync(dest).size;
    if (a === b) {
      fs.unlinkSync(src);
      return dest;
    }
    fs.unlinkSync(dest);
  } catch (e) {
    try { fs.unlinkSync(dest); } catch (ee) { /* best effort */ }
  }
  return '';
}

/** Demo/CI seed files stay in cacheDir (re-created on every launch). */
function isDemoSeedName(name: string): boolean {
  return name === 'test.pdf' || name === 'test.epub' || name === 'demo.txt'
    || name === 'demo.html' || name === 'demo.cbz' || name === 'demo.mobi'
    || name === 'demo.xps' || name === 'demo.tiff';
}

/**
 * One-time migration: move books referenced from recents/bookmarks/AI notes/
 * playlists that still live under cacheDir into filesDir/Books and re-point
 * every reference. Demo seeds are skipped. The marker is only written when
 * no file failed and every store write succeeded, so a partial run retries
 * on the next launch.
 */
export async function migrateCacheBooks(ctx: Context): Promise<number> {
  let prefs: preferences.Preferences | undefined = undefined;
  try {
    prefs = await preferences.getPreferences(ctx, PREF_STORAGE);
    const done: boolean = await prefs.get(KEY_MIGRATED, false) as boolean;
    if (done) {
      return 0;
    }
  } catch (e) {
    /* best effort: run the migration even without the marker store */
  }
  ensureBooksRoot(ctx);
  const map: Record<string, string> = {};
  let moved: number = 0;
  let failed: boolean = false;

  /* 1) collect every cacheDir book referenced by ANY store (V-20: books
   *    that only appear in bookmarks/notes/playlists used to be missed) */
  const recents: RecentBook[] = await exportRecentBooks(ctx);
  const bms: Bookmark[] = await exportBookmarks(ctx);
  const notes: AiNote[] = await exportAllNotes(ctx);
  const pls: Record<string, string[]> = exportPlaylistsPayload(ctx);
  const candidates: string[] = [];
  const seen: Record<string, boolean> = {};
  const addCandidate = (p: string): void => {
    if (p.length === 0 || !p.startsWith(ctx.cacheDir + '/')) {
      return;
    }
    const name: string = p.substring(p.lastIndexOf('/') + 1);
    if (isDemoSeedName(name) || seen[p] === true) {
      return;
    }
    seen[p] = true;
    candidates.push(p);
  };
  for (let i = 0; i < recents.length; i++) {
    addCandidate(recents[i].path);
  }
  for (let i = 0; i < bms.length; i++) {
    addCandidate(bms[i].path);
  }
  for (let i = 0; i < notes.length; i++) {
    addCandidate(notes[i].path);
  }
  const plNames: string[] = Object.keys(pls);
  for (let i = 0; i < plNames.length; i++) {
    const items: string[] = pls[plNames[i]];
    for (let j = 0; j < items.length; j++) {
      addCandidate(items[j]);
    }
  }

  /* 2) move each existing candidate once */
  for (let i = 0; i < candidates.length; i++) {
    const p: string = candidates[i];
    let exists: boolean = false;
    try {
      exists = fs.accessSync(p);
    } catch (e) {
      exists = false;
    }
    if (!exists) {
      continue;
    }
    const np: string = moveCacheFileToBooks(ctx, p);
    if (np.length > 0) {
      map[p] = np;
      moved++;
    } else {
      failed = true;
    }
  }

  /* 3) rewrite every reference store; a failed write keeps the marker from
   *    being set so the next launch retries (V-20) */
  let storeOk: boolean = true;
  let recentChanged: boolean = false;
  for (let i = 0; i < recents.length; i++) {
    const np: string | undefined = map[recents[i].path];
    if (np !== undefined) {
      recents[i].path = np;
      recentChanged = true;
    }
  }
  if (recentChanged) {
    storeOk = await replaceRecentBooks(ctx, recents) && storeOk;
  }
  let bmChanged: boolean = false;
  for (let i = 0; i < bms.length; i++) {
    const np: string | undefined = map[bms[i].path];
    if (np !== undefined) {
      bms[i].path = np;
      bmChanged = true;
    }
  }
  if (bmChanged) {
    storeOk = await replaceBookmarks(ctx, bms) && storeOk;
  }
  let ntChanged: boolean = false;
  for (let i = 0; i < notes.length; i++) {
    const np: string | undefined = map[notes[i].path];
    if (np !== undefined) {
      notes[i].path = np;
      ntChanged = true;
    }
  }
  if (ntChanged) {
    storeOk = await replaceAllNotes(ctx, notes) && storeOk;
  }
  let plChanged: boolean = false;
  for (let i = 0; i < plNames.length; i++) {
    const items: string[] = pls[plNames[i]];
    for (let j = 0; j < items.length; j++) {
      const np: string | undefined = map[items[j]];
      if (np !== undefined) {
        items[j] = np;
        plChanged = true;
      }
    }
  }
  if (plChanged) {
    storeOk = importPlaylistsPayload(ctx, pls, false) && storeOk;
  }

  if (!failed && storeOk && prefs !== undefined) {
    try {
      await prefs.put(KEY_MIGRATED, true);
      await prefs.flush();
    } catch (e) {
      console.error('[BookStorage] migration marker write failed');
    }
  }
  console.info(`[BookStorage] cache book migration: moved=${moved} failed=${failed} stores=${storeOk ? 'ok' : 'partial'}`);
  return moved;
}

/** Copy a sandbox book to the location the user picks (save dialog). */
export async function exportBookToUser(ctx: Context, srcPath: string,
  suggestedName: string): Promise<string> {
  const uri: string = await pickSaveTarget(ctx, suggestedName);
  if (uri.length === 0) {
    return '';
  }
  return copyToUserUri(srcPath, uri) ? uri : '';
}

/** Bundle several books into one ZIP picked by the user (temp ZIP in cache). */
export async function exportBooksZip(ctx: Context, paths: string[],
  suggestedName: string): Promise<string> {
  if (paths.length === 0) {
    return '';
  }
  const tmp: string = ctx.cacheDir + '/books-export-' + Date.now() + '.zip';
  try {
    const zopt: zlib.Options = { level: 1 };
    await zlib.compressFiles(paths, tmp, zopt);
    const uri: string = await pickSaveTarget(ctx, suggestedName);
    if (uri.length === 0) {
      return '';
    }
    return copyToUserUri(tmp, uri) ? uri : '';
  } catch (e) {
    console.error('[BookStorage] export zip failed');
    return '';
  } finally {
    try { fs.unlinkSync(tmp); } catch (e) { /* best effort */ }
  }
}

async function pickSaveTarget(ctx: Context, suggestedName: string): Promise<string> {
  try {
    const dv: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
    const opt: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    opt.newFileNames = [suggestedName];
    const uris: string[] = await dv.save(opt);
    return uris.length > 0 ? uris[0] : '';
  } catch (e) {
    /* user cancelled or the system save dialog is unavailable */
    console.error('[BookStorage] save picker failed: ' + String(e));
    return '';
  }
}

/** Copy to a picker URI: fast path first, 64KB chunks as the fallback. */
function copyToUserUri(srcPath: string, uri: string): boolean {
  try {
    fs.copyFileSync(srcPath, uri);
    return true;
  } catch (e) {
    /* URI targets often reject copyFileSync — fall through */
  }
  let src: fs.File | undefined = undefined;
  let dst: fs.File | undefined = undefined;
  let done: number = 0;
  let total: number = 0;
  try {
    src = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
    total = fs.statSync(src.fd).size;
    dst = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    const buf: ArrayBuffer = new ArrayBuffer(64 * 1024);
    while (done < total) {
      const n: number = fs.readSync(src.fd, buf);
      if (n <= 0) {
        break;
      }
      fs.writeSync(dst.fd, buf, { length: n });
      done += n;
    }
  } catch (e) {
    console.error('[BookStorage] export copy failed');
    /* V-22: do not leave a half-written file at the user's picked location */
    try { fs.unlinkSync(uri); } catch (e2) { /* best effort */ }
    return false;
  } finally {
    if (dst !== undefined) {
      try { fs.closeSync(dst); } catch (e) { /* ignore */ }
    }
    if (src !== undefined) {
      try { fs.closeSync(src); } catch (e) { /* ignore */ }
    }
  }
  if (done !== total) {
    console.error(`[BookStorage] export short copy ${done}/${total}`);
    try { fs.unlinkSync(uri); } catch (e) { /* best effort */ }
    return false;
  }
  return true;
}

/** Direct public Download/HowRead writes: tablet / 2in1 only. */
export function publicDownloadSupported(): boolean {
  try {
    const t: string = deviceInfo.deviceType;
    return (t === 'tablet' || t === '2in1')
      && canIUse('SystemCapability.FileManagement.File.Environment.FolderObtain');
  } catch (e) {
    return false;
  }
}

/** Ask for the public download permission (granted silently when already on). */
export async function requestPublicDownloadPermission(ctx: common.UIAbilityContext): Promise<boolean> {
  try {
    const at = abilityAccessCtrl.createAtManager();
    const res = await at.requestPermissionsFromUser(ctx,
      ['ohos.permission.READ_WRITE_DOWNLOAD_DIRECTORY']);
    return res.authResults.length > 0 && res.authResults[0] === 0;
  } catch (e) {
    console.error('[BookStorage] public download permission request failed');
    return false;
  }
}

/** Public Download/HowRead path ('' when the platform has no download dir). */
export function publicDownloadDir(): string {
  try {
    const root: string = environment.getUserDownloadDir();
    if (root.length === 0) {
      return '';
    }
    return root.endsWith('/') ? root + 'HowRead' : root + '/HowRead';
  } catch (e) {
    return '';
  }
}
