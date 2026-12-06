import fs from '@ohos.file.fs';
import util from '@ohos.util';
import { openDocument, pageCount, closeDocument, docOpAsync, getToc, TocEntry } from 'libmupdf_napi.so';
import { zipDir } from './Bilingual';

/**
 * 0.9.76 P2: PDF -> reflowable EPUB with images (Android ExtUtils
 * openPDFInTextReflow parity).
 *
 * Each page is rendered by native docOp 20 (custom HTML with
 * <image-begin>data:...<image-end> blocks). Images are decoded to
 * OEBPS/images/pN_M.png|jpg and the HTML points at them; the PDF outline
 * becomes nav.xhtml + toc.ncx. Output is persistent under
 * filesDir/reflow/<key>/book.epub (not cacheDir), so a system cache clean
 * cannot remove a generated book.
 */

export interface ReflowProgress {
  done: number;
  total: number;
  /** 1 = extracting pages, 2 = packing EPUB */
  phase: number;
}

export interface ReflowOptions {
  /** 0 = all pages; default cap 800 from settings */
  maxPages: number;
  includeImages: boolean;
  /** page text size hint for the native HTML generator */
  fontSizePx: number;
  onProgress?: (p: ReflowProgress) => void;
  isCancelled?: () => boolean;
}

export interface ReflowResult {
  epubPath: string;
  pages: number;
  images: number;
  cancelled: boolean;
  truncated: boolean;
}

const IMAGE_BEGIN: string = '<image-begin>';
const IMAGE_END: string = '<image-end>';
const MAX_EPUB_BYTES: number = 500 * 1024 * 1024;

function writeText(path: string, text: string): void {
  const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(f.fd, text);
  } finally {
    fs.closeSync(f);
  }
}

function escapeHtml(s: string): string {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function safeKey(srcPath: string, size: number, mtime: number, maxPages: number,
  includeImages: boolean, fontSizePx: number): string {
  let base: string = srcPath.substring(srcPath.lastIndexOf('/') + 1).replace(/\.[^.]+$/, '')
    .replace(/[^A-Za-z0-9_-]/g, '_').substring(0, 40);
  if (base.length === 0) {
    base = 'pdf';
  }
  /* N-04 (2026-12-06 review): the conversion options are part of the key -
   * changing the page cap or the font size must never return an EPUB built
   * with the old values. */
  const opt: string = 'p' + maxPages + '_' + (includeImages ? 'i1' : 'i0')
    + '_f' + Math.round(fontSizePx);
  return base + '_' + size + '_' + Math.floor(mtime) + '_' + opt;
}

function removeTree(path: string): void {
  try {
    if (!fs.accessSync(path)) {
      return;
    }
    if (!fs.statSync(path).isDirectory()) {
      fs.unlinkSync(path);
      return;
    }
    const names: string[] = fs.listFileSync(path);
    for (let i = 0; i < names.length; i++) {
      removeTree(path + '/' + names[i]);
    }
    fs.rmdirSync(path);
  } catch (e) {
    /* best effort */
  }
}

interface ReflowMeta {
  srcPath: string;
  srcSize: number;
  srcMtime: number;
  pages: number;
  createdAt: number;
  /* N-04: options + outcome; optional so metas written before 0.9.84 simply
   * fail the cache check and trigger one clean reconversion. */
  maxPages?: number;
  includeImages?: boolean;
  fontSizePx?: number;
  images?: number;
  truncated?: boolean;
}

function readMeta(path: string): ReflowMeta | null {
  try {
    if (!fs.accessSync(path)) {
      return null;
    }
    return JSON.parse(fs.readTextSync(path)) as ReflowMeta;
  } catch (e) {
    return null;
  }
}

/**
 * Convert srcPath to EPUB. Returns the persistent EPUB path; on cancel the
 * temporary work directory is removed and epubPath is ''.
 */
export async function convertPdfToEpub(ctx: Context, srcPath: string,
  title: string, opts: ReflowOptions): Promise<ReflowResult> {
  let st: fs.Stat;
  try {
    st = fs.statSync(srcPath);
  } catch (e) {
    throw new Error('源文件不存在');
  }
  const key: string = safeKey(srcPath, st.size, st.mtime, opts.maxPages,
    opts.includeImages, opts.fontSizePx);
  const root: string = ctx.filesDir + '/reflow/' + key;
  const work: string = root + '/work';
  const outPath: string = root + '/book.epub';
  const metaPath: string = root + '/meta.json';
  const meta: ReflowMeta | null = readMeta(metaPath);
  if (meta !== null && meta.srcSize === st.size && meta.srcMtime === st.mtime
    && meta.maxPages === opts.maxPages && meta.includeImages === opts.includeImages
    && meta.fontSizePx === opts.fontSizePx && fs.accessSync(outPath)) {
    return {
      epubPath: outPath, pages: meta.pages,
      images: typeof meta.images === 'number' ? meta.images : 0,
      cancelled: false, truncated: meta.truncated === true
    };
  }
  let handle: ESObject | undefined = undefined;
  let total: number = 0;
  let cap: number = 0;
  let imageCount: number = 0;
  try {
    handle = openDocument(srcPath);
    total = pageCount(handle) as number;
    cap = opts.maxPages > 0 ? Math.min(total, opts.maxPages) : total;
    if (cap <= 0) {
      throw new Error('PDF 没有可重排的页面');
    }
    removeTree(work);
    fs.mkdirSync(work + '/META-INF', true);
    fs.mkdirSync(work + '/OEBPS/images', true);
    writeText(work + '/mimetype', 'application/epub+zip');
    writeText(work + '/META-INF/container.xml',
      '<?xml version="1.0"?>\n<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">' +
      '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>' +
      '</rootfiles></container>');

    const items: string[] = [];
    const spine: string[] = [];
    const xhtmlNames: string[] = [];
    for (let i = 0; i < cap; i++) {
      if (opts.isCancelled !== undefined && opts.isCancelled()) {
        removeTree(work);
        console.info('[Reflow] cancelled at page ' + i);
        return { epubPath: '', pages: i, images: imageCount, cancelled: true, truncated: false };
      }
      if (opts.onProgress !== undefined) {
        opts.onProgress({ done: i + 1, total: cap, phase: 1 });
      }
      let html: string = '';
      try {
        const r: string | undefined = await docOpAsync(handle, 20, i, opts.fontSizePx);
        html = r !== undefined ? r : '';
      } catch (e) {
        html = '';
      }
      let body: string = '';
      if (opts.includeImages) {
        body = extractImages(html, work + '/OEBPS/images', 'p' + (i + 1), key,
          items, (n: number): void => {
            imageCount += n;
          });
      } else {
        body = stripImageBlocks(html);
      }
      const name: string = 'p' + (i + 1) + '.xhtml';
      const pageBody: string = '<div class="pdfpage"><a id="pdfpage' + i + '"></a>' +
        (body.length > 0 ? body : '<p>(empty page)</p>') + '</div>';
      writeText(work + '/OEBPS/' + name,
        '<?xml version="1.0" encoding="utf-8"?>\n' +
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>' + escapeHtml(title) +
        ' - ' + (i + 1) + '</title><style>' +
        'body{line-height:1.5;margin:0 4%}p{margin:0 0 .7em 0;text-indent:1.5em}' +
        'img{max-width:100%;height:auto;display:block;margin:.6em auto}' +
        'a{color:inherit}h1{font-size:1.4em;margin:1em 0 .4em}</style></head><body>' +
        pageBody + '</body></html>');
      items.push('<item id="p' + (i + 1) + '" href="' + name + '" media-type="application/xhtml+xml"/>');
      spine.push('<itemref idref="p' + (i + 1) + '"/>');
      xhtmlNames.push(name);
      /* P2: yield on every page so the progress/cancel overlay paints
       * while the conversion runs (an 8-page quantum kept the UI frozen
       * for the whole short-book conversion). */
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 16);
      });
    }

    if (opts.onProgress !== undefined) {
      opts.onProgress({ done: cap, total: cap, phase: 2 });
    }
    const toc: TocEntry[] = getToc(handle) as TocEntry[];
    writeText(work + '/OEBPS/nav.xhtml', buildNav(title, toc, cap));
    writeText(work + '/OEBPS/toc.ncx', buildNcx(title, toc, key));
    items.push('<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>');
    items.push('<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>');
    writeText(work + '/OEBPS/content.opf',
      '<?xml version="1.0"?>\n<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">' +
      '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">' +
      '<dc:identifier id="uid">urn:howread:reflow-' + escapeHtml(key) + '</dc:identifier>' +
      '<dc:title>' + escapeHtml(title) + '</dc:title>' +
      '<dc:language>zh</dc:language>' +
      '<meta property="dcterms:modified">2021-01-01T00:00:00Z</meta></metadata>' +
      '<manifest>' + items.join('') + '</manifest>' +
      '<spine toc="ncx">' + spine.join('') + '</spine></package>');
    zipDir(work, outPath);
    removeTree(work);
    const outStat: fs.Stat = fs.statSync(outPath);
    if (outStat.size > MAX_EPUB_BYTES) {
      try { fs.unlinkSync(outPath); } catch (e) { /* ignore */ }
      throw new Error('重排结果超过 500MB，请减少页数上限');
    }
    const outMeta: ReflowMeta = {
      srcPath: srcPath, srcSize: st.size, srcMtime: st.mtime,
      pages: cap, createdAt: Date.now(),
      maxPages: opts.maxPages, includeImages: opts.includeImages,
      fontSizePx: opts.fontSizePx, images: imageCount, truncated: cap < total
    };
    writeText(metaPath, JSON.stringify(outMeta));
    console.info(`[Reflow] epub written: ${outPath} pages=${cap} images=${imageCount}`);
    return {
      epubPath: outPath, pages: cap, images: imageCount,
      cancelled: false, truncated: cap < total
    };
  } catch (e) {
    removeTree(work);
    try {
      if (fs.accessSync(outPath)) {
        fs.unlinkSync(outPath);
      }
    } catch (ee) { /* ignore */ }
    throw e as Error;
  } finally {
    if (handle !== undefined) {
      try { closeDocument(handle); } catch (e) { /* ignore */ }
    }
  }
}

/** Extract <image-begin>data-uri<image-end> blocks to files and rewrite. */
function extractImages(html: string, imageDir: string, prefix: string, key: string,
  items: string[], onCount: (n: number) => void): string {
  let out = '';
  let pos = 0;
  let idx = 0;
  const dec = new util.Base64Helper();
  while (true) {
    const s: number = html.indexOf(IMAGE_BEGIN, pos);
    if (s < 0) {
      out += html.substring(pos);
      break;
    }
    out += html.substring(pos, s);
    const e: number = html.indexOf(IMAGE_END, s + IMAGE_BEGIN.length);
    if (e < 0) {
      out += html.substring(s);
      break;
    }
    const uri: string = html.substring(s + IMAGE_BEGIN.length, e).trim();
    const comma: number = uri.indexOf(',');
    let ext: string = 'png';
    let ok = false;
    if (comma > 0 && uri.startsWith('data:image/')) {
      const head: string = uri.substring(0, comma);
      if (head.indexOf('jpeg') >= 0 || head.indexOf('jpg') >= 0) {
        ext = 'jpg';
      }
      const b64: string = uri.substring(comma + 1);
      try {
        const bytes: Uint8Array = dec.decodeSync(b64);
        if (bytes.length > 0) {
          idx++;
          const name: string = prefix + '_' + idx + '.' + ext;
          const f = fs.openSync(imageDir + '/' + name,
            fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
          try {
            fs.writeSync(f.fd, bytes.buffer);
          } finally {
            fs.closeSync(f);
          }
          items.push('<item id="img_' + prefix + '_' + idx + '" href="images/' + name +
            '" media-type="image/' + (ext === 'jpg' ? 'jpeg' : 'png') + '"/>');
          out += '<img src="images/' + name + '" alt=""/>';
          ok = true;
          onCount(1);
        }
      } catch (ee) {
        ok = false;
      }
    }
    if (!ok) {
      out += '<p>(image omitted)</p>';
    }
    pos = e + IMAGE_END.length;
  }
  return out;
}

function stripImageBlocks(html: string): string {
  let out = '';
  let pos = 0;
  while (true) {
    const s: number = html.indexOf(IMAGE_BEGIN, pos);
    if (s < 0) {
      out += html.substring(pos);
      break;
    }
    out += html.substring(pos, s);
    const e: number = html.indexOf(IMAGE_END, s + IMAGE_BEGIN.length);
    if (e < 0) {
      break;
    }
    pos = e + IMAGE_END.length;
  }
  return out;
}

function buildNav(title: string, toc: TocEntry[], pages: number): string {
  const links: string[] = [];
  for (let i = 0; i < toc.length && links.length < 200; i++) {
    const page: number = Number(toc[i].page);
    if (page < 0 || page >= pages) {
      continue;
    }
    links.push('<li><a href="p' + (page + 1) + '.xhtml">' + escapeHtml(toc[i].title) + '</a></li>');
  }
  if (links.length === 0) {
    links.push('<li><a href="p1.xhtml">' + escapeHtml(title) + '</a></li>');
  }
  return '<?xml version="1.0" encoding="utf-8"?>\n' +
    '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">' +
    '<head><title>' + escapeHtml(title) + '</title></head><body>' +
    '<nav epub:type="toc" id="toc"><h1>' + escapeHtml(title) + '</h1><ol>' +
    links.join('') + '</ol></nav></body></html>';
}

function buildNcx(title: string, toc: TocEntry[], key: string): string {
  const points: string[] = [];
  let n = 1;
  for (let i = 0; i < toc.length && n <= 200; i++) {
    const page: number = Number(toc[i].page);
    if (page < 0) {
      continue;
    }
    points.push('<navPoint id="np' + n + '" playOrder="' + n + '"><navLabel><text>' +
      escapeHtml(toc[i].title) + '</text></navLabel><content src="p' + (page + 1) + '.xhtml"/></navPoint>');
    n++;
  }
  return '<?xml version="1.0" encoding="utf-8"?>\n' +
    '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">' +
    '<head><meta name="dtb:uid" content="urn:howread:reflow-' + escapeHtml(key) + '"/></head>' +
    '<docTitle><text>' + escapeHtml(title) + '</text></docTitle><navMap>' +
    points.join('') + '</navMap></ncx>';
}
