import fs from '@ohos.file.fs';

/**
 * Shared helper: import a document URI (from DocumentViewPicker or an
 * "open with" file-association want) into the app sandbox so it can be
 * opened by path with openDocument(), independent of temporary URI grants.
 *
 * 0.9.75 P1: books are imported into the persistent filesDir/Books library
 * (importUriToDir); the legacy cache import stays for derived resources
 * (background image, fonts) that may be re-created at any time.
 */

/** Sandbox-safe file name: strip query/fragment and replace reserved chars. */
export function sanitizeFileName(raw: string): string {
  let name: string = raw;
  const q: number = name.indexOf('?');
  if (q > 0) {
    name = name.substring(0, q);
  }
  const h: number = name.indexOf('#');
  if (h > 0) {
    name = name.substring(0, h);
  }
  name = name.replace(/[\\/:*?"<>|]/g, '_').trim();
  if (name.length === 0) {
    name = 'book';
  }
  return name;
}

/** Pick a non-colliding path inside `dir` (name-1.ext, name-2.ext, ...). */
export function uniqueFileInDir(dir: string, fileName: string): string {
  const safe: string = sanitizeFileName(fileName);
  const dot: number = safe.lastIndexOf('.');
  const base: string = dot > 0 ? safe.substring(0, dot) : safe;
  const ext: string = dot > 0 ? safe.substring(dot) : '';
  let target: string = dir + '/' + safe;
  let n: number = 1;
  while (true) {
    let exists: boolean = false;
    try {
      exists = fs.accessSync(target);
    } catch (e) {
      exists = false;
    }
    if (!exists) {
      return target;
    }
    target = dir + '/' + base + '-' + n + ext;
    n++;
    if (n > 9999) {
      return dir + '/' + base + '-' + Date.now() + ext;
    }
  }
}

function fileNameOfUri(uri: string): string {
  const lastSlash: number = uri.lastIndexOf('/');
  const tail: string = lastSlash >= 0 && lastSlash < uri.length - 1
    ? uri.substring(lastSlash + 1) : 'document.pdf';
  return sanitizeFileName(tail);
}

/** Legacy helper: import into ctx.cacheDir (derived resources only). */
export function importUriToSandbox(ctx: Context, uri: string): string {
  return importUriToDir(ctx, uri, ctx.cacheDir);
}

/**
 * Import a URI into `dir` with a 64KB chunked copy, so a 200MB PDF never
 * loads fully into memory. Returns the sandbox path, or '' on failure.
 */
export function importUriToDir(ctx: Context, uri: string, dir: string): string {
  const fileName: string = fileNameOfUri(uri);
  try {
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
  } catch (e) {
    /* directory exists or will be created by the write below */
  }
  const target: string = uniqueFileInDir(dir, fileName);
  let src: fs.File | undefined = undefined;
  try {
    src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const stat: fs.Stat = fs.statSync(src.fd);
    let dst: fs.File | undefined = undefined;
    let done: number = 0;
    try {
      dst = fs.openSync(target, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      const buf: ArrayBuffer = new ArrayBuffer(64 * 1024);
      while (done < stat.size) {
        const n: number = fs.readSync(src.fd, buf);
        if (n <= 0) {
          break;
        }
        fs.writeSync(dst.fd, buf, { length: n });
        done += n;
      }
    } finally {
      if (dst !== undefined) {
        fs.closeSync(dst);
      }
    }
    if (done !== stat.size || stat.size === 0) {
      try { fs.unlinkSync(target); } catch (e) { /* best effort */ }
      console.error('[FileImport] short copy: ' + fileName);
      return '';
    }
    console.info(`[FileImport] ${fileName} -> ${dir}, size=${stat.size}`);
    return target;
  } catch (e) {
    console.error('[FileImport] import failed: ' + fileName);
    return '';
  } finally {
    if (src !== undefined) {
      fs.closeSync(src);
    }
  }
}
