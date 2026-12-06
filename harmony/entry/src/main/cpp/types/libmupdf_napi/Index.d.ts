/**
 * MuPDF NAPI bindings (libmupdf_napi.so).
 */
export interface RenderResult {
  width: number;
  height: number;
  /** RGBA_8888 pixels, width * height * 4 bytes */
  data: ArrayBuffer;
}

export interface TextRect {
  x0: number;
  y0: number;
  x1: number;
  y1: number;
}

export interface DocumentInfo {
  title?: string;
  author?: string;
  subject?: string;
  creator?: string;
  producer?: string;
  creationDate?: string;
  modDate?: string;
}

export interface TocEntry {
  title: string;
  /** target page, -1 if the link is not page-based */
  page: number;
  depth: number;
}

/** Normalized (0..1) rectangle within the page, used for cropping */
export interface CropRect {
  x0: number;
  y0: number;
  x1: number;
  y1: number;
}

/** An annotation on a page. Coordinates are normalized (0..1). */
export interface AnnotationInfo {
  /** 0-based index within the page's annotation list */
  index: number;
  /** 'highlight' | 'underline' | 'strikeout' | 'ink' | 'text' | 'unknown' */
  type: string;
  x0: number;
  y0: number;
  x1: number;
  y1: number;
  /** text content for text notes / popup text */
  contents: string;
  /** A2: stroke color as '#rrggbb' (present when the annot carries one) */
  color?: string;
}

/**
 * Render options for renderPageAsync.
 * rotationDeg must be a multiple of 90 (0/90/180/270).
 * invert flips R/G/B channels after rendering.
 * crop selects a normalized sub-rectangle of the rendered page (0..1).
 */
export interface RenderOptions {
  zoom: number;
  rotationDeg?: number;
  invert?: boolean;
  crop?: CropRect;
  /** A2: anti-alias level 0..8 (0 = off, 8 = best). Omitted = engine default. */
  aa?: number;
}

export interface MupdfDocument {
  /** opaque native handle; only pass back into this module */
  handle: ESObject;
}

export function version(): string;
export function openDocument(path: string, accelPath?: string): ESObject;
/** B2: open a local TXT through the legacy whole-file handler. */
export function openDocumentTxtLegacy(path: string): ESObject;
/** 0.9.34 P2-14: open a local document on a worker thread (OpenPrefetch). */
export interface OpenAsyncResult {
  handle: ESObject;
  isReflow: boolean;
}
export function openDocumentAsync(path: string, accelPath?: string): Promise<OpenAsyncResult>;
/** 0.9.27: persist the layout accelerator after counting (best effort). */
export function saveAccelerator(handle: ESObject, accelPath: string): void;
/** Open document via file descriptor (from @ohos.file.fs.openSync) */
export function openDocumentByFd(fd: number): ESObject;
export function pageCount(handle: ESObject): number;
export function renderPage(handle: ESObject, pageNumber: number, zoom: number): RenderResult;
/** Async render: returns Promise<RenderResult>, renders on worker thread with pthread-locked fz_context */
export function renderPageAsync(handle: ESObject, pageNumber: number, options: RenderOptions): Promise<RenderResult>;
/** Get table of contents (outline) as a flat list with depth markers */
export function getToc(handle: ESObject): TocEntry[];
/** Native media size in points at 0 degrees rotation */
export function getPageSize(handle: ESObject, pageNumber: number): TextRect;
/**
 * Re-layout a reflowable document (EPUB/HTML/TXT) to the given page size.
 * widthPx/heightPx are in points; em is the base font size in points.
 * css (optional) is user CSS applied before layout (e.g. body margin /
 * line-height) — reflowable docs re-parse with it when parameters change.
 * No-op for fixed-layout documents (PDF). Call before rendering.
 */
export function layoutDocument(handle: ESObject, widthPx: number, heightPx: number, em: number, css?: string): void;
/** Whether the document is reflowable (EPUB/HTML/TXT) vs fixed-layout (PDF). */
export function isReflowable(handle: ESObject): boolean;
/** List annotations on a page (PDF only). Coordinates normalized 0..1. */
export function getAnnotations(handle: ESObject, pageNumber: number): AnnotationInfo[];
/**
 * Add a highlight annotation on a PDF page.
 * Coordinates are normalized (0..1); color is '#rrggbb' hex string.
 */
export function addHighlight(handle: ESObject, pageNumber: number, x0: number, y0: number,
  x1: number, y1: number, color: string): void;
/** Add an ink (freehand) annotation from a stroke of normalized points. */
export function addInkStroke(handle: ESObject, pageNumber: number, points: TextRect[],
  color?: string, width?: number): void;
/**
 * Add a markup annotation (underline / strikeout / squiggly / highlight) from
 * a list of normalized rects — one quad per rect. type is one of
 * 'highlight' | 'underline' | 'strikeout' | 'squiggly'.
 */
export function addMarkupAnnotation(handle: ESObject, pageNumber: number, rects: TextRect[],
  type: string, color: string): void;
/** Add a text (sticky-note) annotation at a normalized point with contents. */
export function addTextNote(handle: ESObject, pageNumber: number, x: number, y: number,
  text: string, color: string): void;
/** A2: add a shape annotation. type: 'square'|'circle'|'line'.
 *  Coords normalized 0..1 (un-rotated page space); width in pt (0.5..16).
 *  arrowEnd: 1 = closed-arrow end style (line only). */
export function addShapeAnnotation(handle: ESObject, pageNumber: number, type: string,
  x0: number, y0: number, x1: number, y1: number, color: string, width: number, arrowEnd: number): void;
/** C3: polygon/polyline annotation from normalized points (Float32 pairs). */
export function addPathAnnotation(handle: ESObject, pageNumber: number, type: string,
  points: ArrayBuffer, count: number, color: string, width: number, closed: boolean): void;
/** C3: caret (insertion point) annotation from a normalized rect. */
export function addCaretAnnotation(handle: ESObject, pageNumber: number, x0: number, y0: number,
  x1: number, y1: number, color: string): void;
/** A2: standard stamp annotation (PDF /Name, e.g. 'Approved') at a normalized point. */
export function addStampAnnotation(handle: ESObject, pageNumber: number, x: number, y: number,
  text: string, color: string): void;
/** Delete the annotation at `index` on the page. */
export function deleteAnnotation(handle: ESObject, pageNumber: number, index: number): void;
/** Save the (modified) document back to `path` (PDF only). */
export function saveDocument(handle: ESObject, path: string): void;
/** Extract text content from a page */
export function getText(handle: ESObject, pageNumber: number, zoom: number): string;
/** Search text and return bounding rectangles */
export function searchText(handle: ESObject, text: string, pageNumber: number): TextRect[];

/** Sprint O1: search entire document. Returns JSON string: {"pages":[{"page":N,"count":M}],"totalHits":T} */
export function searchDocument(handle: ESObject, text: string): string;
/** Get document metadata */
export function getDocumentInfo(handle: ESObject): DocumentInfo;
/** A text line on a page (normalized 0..1): bbox + line text + per-char x bounds. */
export interface TextLine extends TextRect {
  text: string;
  /** per-char [x0, x1] pairs flattened, same order as `text` */
  chars: number[];
}

/** Get text lines on a page (normalized 0..1). Returns JSON string: TextLine[]. */
export function getTextRects(handle: ESObject, pageNumber: number): string;
/** Load a custom font file for reflowable documents. Returns true if applied. */
export function loadFont(handle: ESObject, fontPath: string): boolean;
export function closeDocument(handle: ESObject): void;
/* Round 6: encrypted-document support */
export function needsPassword(handle: ESObject): boolean;
export function authenticateDocument(handle: ESObject, password: string): number;

/* ---- Round 8: remote (online cache reading) streaming bridge ---- */

/** Register the ArkTS read dispatcher (seq, offset, len) => void; returns reader id. */
export function registerRemoteReader(dispatcher: (seq: number, offset: number, len: number) => void): number;
/** Unregister and free a remote reader (marks it closed; pending reads fail). */
export function unregisterRemoteReader(id: number): void;
/** Deliver a completed remote read for (id, seq); pass undefined on failure. */
export function remoteReadDone(id: number, seq: number, data: ArrayBuffer | undefined): void;

/**
 * Open a document over a registered remote reader on a worker thread.
 * magic: format hint ('pdf'/'epub'/'cbz'/'xps'/'oxps'/'html'/'txt', '' = sniff).
 * size: total remote file size in bytes (required for streaming).
 * When doLayout is true (reflowable docs) the document is laid out with
 * layoutW/layoutH/em/css before the metadata is collected.
 * Resolves { handle: ESObject, meta: string } where meta is JSON:
 * {"pageCount":N,"isReflow":bool,"needsPassword":bool,"toc":[{title,page,depth}...]}
 * 0.9.25: lazy=true defers the open-time count+layout for reflowable docs -
 * meta.pageCount then comes back -1 and the caller grows the count with
 * docOpAsync op15 (progressive), mirroring the local staged open.
 * P2: op19 = set one PDF Info key (s = {"key":"info:Title","value":"..."}),
 *     op20 = page HTML with inline images (a=page, b=font size).
 */
export function openDocumentRemoteAsync(readerId: number, magic: string, size: number, doLayout: boolean,
  layoutW: number, layoutH: number, em: number, css: string, lazy?: boolean): Promise<ESObject>;

/**
 * Run a document operation on a worker thread (remote-stream safe — the
 * synchronous accessors would self-deadlock on remote documents). ops:
 * 0 pageCount | 1 toc | 2 pageSize(a=page) | 3 layout(a=w,b=h,c=em,s=css)
 * 4 text(a=page,b=zoom) | 5 search(s=text,a=page) | 6 searchdoc(s=text)
 * 7 textrects(a=page) | 8 info | 9 isReflow | 10 needsPassword
 * 11 annots(a=page) | 12 authenticate(s=password)
 * Resolves a JSON string result.
 */
export function docOpAsync(handle: ESObject, op: number, a?: number | string, b?: number, c?: number,
  s?: string): Promise<string>;

/* ---- SMB/SFTP protocol clients (remote_net.cpp, libsmb2 / libssh2) ---- */

/**
 * Connect to an SMB share and open a file. server is 'host' or 'host:port'
 * (default 445), share is the SMB share name, path is the file path inside
 * the share (no leading slash). user/domain/password may be '' for guest.
 * Resolves {"handle":N,"size":S,"mtime":M}.
 * Rejects 'SMB_AUTH: ..' on auth failure, 'SMB_ERROR: ..' otherwise.
 */
export function smbOpenAsync(server: string, share: string, path: string, user: string,
  domain: string, password: string): Promise<string>;
/** Random-access read; resolves ArrayBuffer with up to len bytes (short = EOF). */
export function smbReadAtAsync(handle: number, offset: number, len: number): Promise<ArrayBuffer>;
/** Close and free the connection. */
export function smbCloseAsync(handle: number): Promise<string>;
/** List a directory (path may be '' for share root). Resolves [{"name","isDir","size"}...] JSON. */
export function smbListAsync(server: string, share: string, path: string, user: string,
  domain: string, password: string): Promise<string>;

/**
 * Connect + handshake + authenticate an SSH session. port defaults to 22 when
 * <=0. keyPath non-empty switches to public-key auth with keyPass as
 * passphrase. expectFp is the stored host key fingerprint (SHA-256, base64
 * from libssh2_hostkey_hash); when non-empty and mismatched (and trustAll is
 * false) rejects 'SFTP_HOSTKEY_CHANGED: <newFp>'. trustAll skips the check.
 * Resolves {"handle":N,"fingerprint":".."} (store the fingerprint on first use).
 */
export function sftpConnectAsync(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string): Promise<string>;
/** Open a file for reading; resolves {"size":S,"mtime":M}. */
export function sftpOpenAsync(handle: number, path: string): Promise<string>;
/** Random-access read; resolves ArrayBuffer with up to len bytes (short = EOF). */
export function sftpReadAtAsync(handle: number, offset: number, len: number): Promise<ArrayBuffer>;
/** One-shot connection + directory listing (path '' = home). Same args as sftpConnectAsync + path. */
export function sftpListAsync(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string, path: string): Promise<string>;
/** Resolve the connection's home directory (realpath of ".") as an absolute path. */
export function sftpHomeAsync(handle: number): Promise<string>;
/** Close and free the connection. */
export function sftpCloseAsync(handle: number): Promise<string>;

/* ---- B1: write operations (one-shot connections, resolve "ok") ---- */
export function smbMkdirAsync(server: string, share: string, path: string, user: string,
  domain: string, password: string): Promise<string>;
export function smbUnlinkAsync(server: string, share: string, path: string, user: string,
  domain: string, password: string): Promise<string>;
export function smbRenameAsync(server: string, share: string, from: string, to: string,
  user: string, domain: string, password: string): Promise<string>;
export function smbWriteAsync(server: string, share: string, path: string, user: string,
  domain: string, password: string, data: ArrayBuffer): Promise<string>;
export function sftpMkdirAsync(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string, path: string): Promise<string>;
export function sftpRemoveAsync(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string, path: string,
  isDir: boolean): Promise<string>;
export function sftpRenameAsync(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string, from: string,
  to: string): Promise<string>;
export function sftpWriteAsync(host: string, port: number, user: string, password: string,
  keyPath: string, keyPass: string, trustAll: boolean, expectFp: string, path: string,
  data: ArrayBuffer): Promise<string>;

/* ---- HowRead: persisted page-tree map (remote pdf; Android JNI parity) ---- */
/** Page index -> xref object number of the open pdf, or null when unavailable. */
export function getPageTreeNums(handle: number): number[] | null;
/** Inject a persisted page map; true when accepted (all numbers must be > 0). */
export function setPageTreeNums(handle: number, nums: number[]): boolean;
/** Per-page [w0,h0,w1,h1,...] harvested at page-tree walk time, or null. */
export function getPageTreeSizes(handle: number): number[] | null;
/** Inject per-page sizes (even-length [w,h] pairs); true when accepted. */
export function setPageTreeSizes(handle: number, sizes: number[]): boolean;
/** Complete a lazy page tree now (full walk); true on success. */
export function finishLazyPageTree(handle: number): boolean;
/** Toggle lazy page-tree mode (defer the O(pages) tree walk). */
export function setLazyPageTree(handle: number, on: boolean): void;
/** Duration in ms of the last full page-tree walk. */
export function getWalkMs(handle: number): number;

/* ---- HowRead: format converters (libhrfmt) ---- */
export interface ConvertResult {
  /** 0=OK 1=UNSUPPORTED 2=DRM 3=CORRUPT 4=IO 5=EMPTY 6=OOM 7=CANCELLED */
  code: number;
  /** UTF-8 error text (empty on success) */
  message: string;
  /** page images the converter had to drop (CBR; 0/undefined = none) */
  skipped?: number;
}
/**
 * Convert a document to a cacheable format on a worker thread.
 * kind: 0 = AZW/AZW3/MOBI -> EPUB, 1 = DOC -> HTML, 2 = CBR -> CBZ,
 *       3 = AZW4 -> PDF, 4 = image folder -> CBZ.
 * The output path is written exactly as given (caller owns .tmp -> final).
 * onProgress receives 0..100 from the worker thread (best effort).
 */
export function convertFormatAsync(input: string, output: string, kind: number,
  onProgress?: (percent: number) => void): Promise<ConvertResult>;
/**
 * List archive entries as a JSON array string: [{name,size,isDir,enc}].
 * Supports zip/tar/cpio/rar/rar5 (libarchive, gzip filter included).
 */
export function archiveListAsync(path: string): Promise<string>;
/** Extract one entry (exact name match) into `out`; resolves {code,message}. */
export function archiveExtractAsync(path: string, entry: string, out: string): Promise<ConvertResult>;
