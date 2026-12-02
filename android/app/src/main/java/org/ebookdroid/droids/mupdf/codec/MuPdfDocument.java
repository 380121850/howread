package org.ebookdroid.droids.mupdf.codec;

import android.graphics.RectF;

import com.foobnix.android.utils.Dips;
import com.foobnix.android.utils.LOG;
import com.foobnix.ext.CacheZipUtils;
import com.foobnix.model.AppState;
import com.foobnix.pdf.info.ExtUtils;
import com.foobnix.pdf.info.model.BookCSS;
import com.foobnix.sys.TempHolder;

import org.ebookdroid.BookType;
import org.ebookdroid.core.codec.AbstractCodecContext;
import org.ebookdroid.core.codec.AbstractCodecDocument;
import org.ebookdroid.core.codec.CodecPage;
import org.ebookdroid.core.codec.CodecPageInfo;
import org.ebookdroid.core.codec.OutlineLink;
import org.ebookdroid.droids.EpubContext;

import java.io.File;
import java.util.Collection;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

public class MuPdfDocument extends AbstractCodecDocument {

    public static final int FORMAT_PDF = 0;

    public static final String META_INFO_AUTHOR = "info:Author";
    public static final String META_INFO_TITLE = "info:Title";
    public static final String META_INFO_SUBJECT = "info:Subject";
    public static final String META_INFO_KEYWORDS = "info:Keywords";
    public static final String META_INFO_CREATOR = "info:Creator";
    public static final String META_INFO_PRODUCER = "info:Producer";
    public static final String META_INFO_CREATIONDATE = "info:CreationDate";
    public static final String META_INFO_MODIFICATIONDATE = "info:ModDate";
    private static long cacheHandle;
    private static int cacheWH;
    private static long cacheSize;
    private static int cacheCount;
    int w, h;
    BookType bookType;
    private boolean isEpub = false;
    private volatile Map<String, String> footNotes;
    private volatile List<String> mediaAttachment;
    private int pagesCount = -1;
    private String fname;

    public MuPdfDocument(final MuPdfContext context, final int format, final String fname, final String pwd) {
        super(context, openFile(format, fname, pwd, BookCSS.get()
                                                           .toCssString(fname)));
        this.fname = fname;
        isEpub = ExtUtils.isTextFomat(fname);
        bookType = BookType.getByUri(fname);
    }

    static void normalizeLinkTargetRect(final long docHandle, final int targetPage, final RectF targetRect,
                                        final int flags) {

        if ((flags & 0x0F) == 0) {
            targetRect.right = targetRect.left = 0;
            targetRect.bottom = targetRect.top = 0;
            return;
        }

        final CodecPageInfo cpi = new CodecPageInfo();
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            MuPdfDocument.getPageInfo(docHandle, targetPage, cpi);
        } finally {
            TempHolder.lock.unlock();
        }

        final float left = targetRect.left;
        final float top = targetRect.top;

        if (((cpi.rotation / 90) % 2) != 0) {
            targetRect.right = targetRect.left = left / cpi.height;
            targetRect.bottom = targetRect.top = 1.0f - top / cpi.width;
        } else {
            targetRect.right = targetRect.left = left / cpi.width;
            targetRect.bottom = targetRect.top = 1.0f - top / cpi.height;
        }
    }

    native static int getPageInfo(long docHandle, int pageNumber, CodecPageInfo cpi);

    // 'info:Title'
    // 'info:Author'
    // 'info:Subject'
    // 'info:Keywords'
    // 'info:Creator'
    // 'info:Producer'
    // 'info:CreationDate'
    // 'info:ModDate'
    private native static String getMeta(long docHandle, final String option);

    private native static String setMetaData(long docHandle, final String key, String value);

    private static long openFile(final int format, String fname, final String pwd, String css) {
        if (fname != null && fname.startsWith(com.foobnix.remote.RemoteBook.PREFIX)) {
            return openRemoteFile(format, fname, pwd, css);
        }
        // 本地 txt/md 走引擎分块流入口（按需排版，与远程 txt 同一条路径）：
        // 大文本不再全文转 EPUB/PDF（2MB 文本排版内存放大 150 倍、低端机
        // 打开数十秒）。编码不友好（GBK 等）的文件由候选判定排除，保持旧链路。
        if (fname != null && com.foobnix.pdf.info.ExtUtils.isLocalChunkedTxtCandidate(fname)) {
            final long gateT0 = android.os.SystemClock.elapsedRealtime();
            final long open = openLocalTxtStream(format, fname, pwd, css);
            LOG.bench("native-open txt-chunked "
                    + (android.os.SystemClock.elapsedRealtime() - gateT0) + "ms "
                    + com.foobnix.pdf.info.ExtUtils.getFileName(fname));
            return open;
        }
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            int allocatedMemory = AppState.get().allocatedMemorySize * 1024 * 1024;
            // int allocatedMemory = CoreSettings.get().pdfStorageSize;
            LOG.d("allocatedMemory", AppState.get().allocatedMemorySize, " MB " + allocatedMemory);
            int isImageScale = AppState.get().enableImageScale ? 1 : 0;

            LOG.d("accel cache1", fname);
            // Key the accelerator by file content version too: reusing a stale
            // accelerator after the book file changed would report wrong page
            // counts.
            String accel = new EpubContext().getCacheFileName(fname + AbstractCodecContext.getFileNameSalt(fname))
                                            .getPath() + "+accel";
            accel = accel.replace(CacheZipUtils.CACHE_BOOK_DIR.getPath(), CacheZipUtils.CACHE_TEMP.getPath());
            LOG.d("accel cache2", accel, new File(accel).exists());
            CacheZipUtils.trimAccel(CacheZipUtils.CACHE_TEMP == null ? null : CacheZipUtils.CACHE_TEMP.listFiles(),
                    new File(accel), 8);

            // Round 12: local big scan EPUBs get the same deferred-image
            // layout as remote books — pagination is identical (the <img>
            // width/height drive layout) but the compressed images no
            // longer have to be resident, so 200MB+ books open fast
            // instead of loading every image at layout time (OOM risk).
            int deferHtml = 0;
            String lower = fname.toLowerCase(java.util.Locale.US);
            if (lower.endsWith(".epub") || lower.endsWith(".epub2")) {
                try {
                    if (new File(fname).length() >= 100L * 1024 * 1024) {
                        deferHtml = 1;
                        LOG.remote("local big epub: deferred image layout on");
                    }
                } catch (Throwable t) {
                    LOG.e(t);
                }
            }
            final long benchOpenT0 = android.os.SystemClock.elapsedRealtime();
            final long open = open(allocatedMemory, format, fname, pwd, css,
                    BookCSS.get().documentStyle == BookCSS.STYLES_ONLY_USER ? 0 : 1, BookCSS.get().imageScale,
                    AppState.get().antiAliasLevel, accel, isImageScale, deferHtml);
            LOG.bench("native-open " + (android.os.SystemClock.elapsedRealtime() - benchOpenT0) + "ms " + ExtUtils.getFileName(fname));
            LOG.d("TEST", "Open document " + fname + " " + open);
            LOG.d("TEST", "Open document css ", css);
            LOG.d("TEST", "Open document isImageScale ", isImageScale);
            LOG.d("MUPDF! >>> open [document]", open, ExtUtils.getFileName(fname));

            if (open == -1) {
                throw new RuntimeException("Document is corrupted");
            }

            // final int n = getPageCountWithException(open);
            return open;
        } finally {
            TempHolder.lock.unlock();
        }
    }

    /**
     * Remote book: opens MuPDF over the chunk-cached random-access stream
     * (no local file, no accelerator file — accelerators require a path).
     */
    private static long openRemoteFile(final int format, final String fname, final String pwd, final String css) {
        final long lockT0 = android.os.SystemClock.elapsedRealtime();
        LOG.remote("openRemoteFile enter, waiting lock");
        // cancellable wait: a plain lock() left "cancel/back" unresponsive
        // for as long as other work (cover probes, renders) held the lock
        while (true) {
            if (!com.foobnix.remote.OpenGate.isProbe()
                    && TempHolder.get().loadingCancelled.get()) {
                LOG.remote("openRemoteFile cancelled while waiting lock ("
                        + (android.os.SystemClock.elapsedRealtime() - lockT0) + "ms)");
                throw new RuntimeException("Open cancelled");
            }
            try {
                if (TempHolder.lock.tryLock(200, java.util.concurrent.TimeUnit.MILLISECONDS)) {
                    break;
                }
            } catch (InterruptedException ie) {
                Thread.currentThread().interrupt();
                throw new RuntimeException("Open interrupted while waiting lock", ie);
            }
        }
        final long lockedT0 = android.os.SystemClock.elapsedRealtime();
        LOG.remote("openRemoteFile locked, waited " + (lockedT0 - lockT0) + "ms");
        try {
            int allocatedMemory = AppState.get().allocatedMemorySize * 1024 * 1024;
            int isImageScale = AppState.get().enableImageScale ? 1 : 0;
            com.foobnix.remote.RemoteBookSession session;
            try {
                session = com.foobnix.remote.RemoteSessionFactory.obtain(fname);
            } catch (java.io.IOException e) {
                LOG.remote("session obtain failed: " + e, e);
                LOG.e(e);
                throw new RuntimeException("Cannot open remote book: " + e.getMessage(), e);
            }
            com.foobnix.remote.RemoteSeekableStream stream = new com.foobnix.remote.RemoteSeekableStream(session);
            final long openT0 = android.os.SystemClock.elapsedRealtime();
            LOG.remote("native openStream begin size=" + session.size);
            final long open = openStream(allocatedMemory, format, com.foobnix.remote.RemoteBook.magicFor(fname),
                    pwd, css,
                    BookCSS.get().documentStyle == BookCSS.STYLES_ONLY_USER ? 0 : 1, BookCSS.get().imageScale,
                    AppState.get().antiAliasLevel, isImageScale, stream);
            LOG.remote("native openStream done handle=" + open
                    + " in " + (android.os.SystemClock.elapsedRealtime() - openT0) + "ms");
            com.foobnix.remote.RemoteTimeline.mark("MuPDF document open done");
            if (session != null) {
                // inject the persisted page tree map (key book info from the
                // block cache): the first page access then skips the
                // O(pages) object walk over the network entirely
                boolean injected = loadPageTreeSidecar(open, fname, session.versionTag, session.size);
                if (!injected) {
                    // no complete map: resolve pages lazily (one tree path
                    // per access) — a full map build would pull the whole
                    // book before the first paint on scattered page trees
                    setLazyPageTree(open, true);
                }
            }
            LOG.d("MUPDF! >>> openStream [document]", open, fname);
            if (open == -1) {
                // the streaming open reads straight from the block cache: one
                // structurally important block may be bad. Drop the cache so
                // the next attempt re-downloads instead of failing forever.
                if (!session.isOffline()) {
                    session.invalidateCache();
                }
                LOG.remote("openStream failed, block cache invalidated: " + fname);
                throw new RuntimeException("Document is corrupted");
            }
            return open;
        } finally {
            TempHolder.lock.unlock();
        }
    }

    /**
     * 本地 txt 的引擎流入口：RandomAccessFile 桥接为 SeekableInputStream，
     * 与远程书同一条 chunked 按需排版路径（无 session/accelerator/侧车）。
     */
    private static long openLocalTxtStream(final int format, final String fname,
            final String pwd, final String css) {
        TempHolder.lock.lock();
        try {
            int allocatedMemory = AppState.get().allocatedMemorySize * 1024 * 1024;
            int isImageScale = AppState.get().enableImageScale ? 1 : 0;
            final long open;
            try {
                com.foobnix.remote.LocalSeekableStream stream =
                        new com.foobnix.remote.LocalSeekableStream(new java.io.File(fname));
                open = openStream(allocatedMemory, format, com.foobnix.remote.RemoteBook.magicFor(fname),
                        pwd, css,
                        BookCSS.get().documentStyle == BookCSS.STYLES_ONLY_USER ? 0 : 1,
                        BookCSS.get().imageScale,
                        AppState.get().antiAliasLevel, isImageScale, stream);
            } catch (java.io.IOException e) {
                throw new RuntimeException("Cannot open local txt: " + e.getMessage(), e);
            }
            LOG.d("MUPDF! >>> openStream(local txt)", open, fname);
            if (open == -1) {
                throw new RuntimeException("Document is corrupted");
            }
            return open;
        } finally {
            TempHolder.lock.unlock();
        }
    }

    public static native String getFzVersion();

    // ---- persisted page tree map (remote pdf, key book info) ----

    /** Persists the page index -> xref object number map of the currently
     * open document; returns the entry count or -1 (not a pdf / not loaded). */
    public int savePageTreeMap(String path) {
        if (documentHandle == 0 || isRecycled()) {
            return -1;
        }
        return savePageTreeMap(documentHandle, path);
    }

    /** Injects a persisted page tree map; true when accepted. */
    public boolean loadPageTreeMap(String path) {
        if (isEpub || documentHandle == 0 || isRecycled()) {
            return false;
        }
        return loadPageTreeMap(documentHandle, path);
    }

    private static native int savePageTreeMap(long handle, String path);

    private static native boolean loadPageTreeMap(long handle, String path);

    private static native int[] getPageTreeSizes(long handle);

    private static native void setLazyPageTree(long handle, boolean on);

    private static native long getWalkMs(long handle);

    private static native boolean setPageTreeSizes(long handle, int[] sizes);

    /** Page index -> xref object number of the currently open document. */
    public int[] getPageTreeNums() {
        // Text formats (epub/fb2/mobi/txt/...) run on MuPDF's html engine,
        // NOT a pdf_document: the page-tree natives would read foreign
        // struct memory (SIGSEGV). The persisted page tree is a PDF feature.
        if (isEpub) {
            return null;
        }
        if (documentHandle == 0 || isRecycled()) {
            return null;
        }
        return getPageTreeNums(documentHandle);
    }

    private static native int[] getPageTreeNums(long handle);

    public boolean setPageTreeNums(int[] nums) {
        if (isEpub || documentHandle == 0 || isRecycled() || nums == null) {
            return false;
        }
        return setPageTreeNums(documentHandle, nums);
    }

    private static native boolean setPageTreeNums(long handle, int[] nums);

    private static native boolean finishLazyPageTree(long handle);

    /** True when the block cache meta marks the whole book cached (the
     * filler finished uncapped) — the precondition for finishing the lazy
     * page tree with zero network traffic. */
    private static boolean isBookFullyCached(String bookPath) {
        try {
            java.io.File metaF = new java.io.File(new java.io.File(
                    com.foobnix.remote.BlockCacheStore.rootDir(),
                    com.foobnix.remote.RemoteBook.cacheKey(bookPath)), "meta.json");
            if (!metaF.isFile()) {
                return false;
            }
            return new org.json.JSONObject(com.foobnix.android.utils.IO.readString(metaF))
                    .optBoolean("fullyCached", false);
        } catch (Throwable t) {
            return false;
        }
    }

    /**
     * Runs the deferred full page-tree walk of a lazy session and persists
     * the v2 sidecar. Called from the size-completion thread while the book
     * is open: only when the block cache covers the whole book (the walk is
     * then all cache hits) and always under the native lock — a lazy
     * session otherwise never completes its page map, and doing this at
     * reader close races the teardown.
     */
    public void finishLazyTreeAndSaveSidecar(String bookPath) {
        if (isEpub) {
            // the lazy page tree / sidecar are PDF-only (see getPageTreeNums)
            return;
        }
        boolean locked = false;
        try {
            locked = TempHolder.lock.tryLock(5, java.util.concurrent.TimeUnit.SECONDS);
        } catch (InterruptedException e) {
            return;
        }
        if (!locked) {
            LOG.remote("lazy tree finish skipped: native lock busy");
            return;
        }
        try {
            if (documentHandle == 0 || isRecycled()
                    || TempHolder.get().lastRecycledDocument == documentHandle) {
                LOG.remote("lazy tree finish skip: doc handle=" + documentHandle);
                return;
            }
            if (!isBookFullyCached(bookPath)) {
                LOG.remote("lazy tree finish skip: not fully cached");
                return;
            }
            int[] nums = getPageTreeNums();
            if (nums == null || nums.length == 0) {
                if (!finishLazyPageTree(documentHandle)) {
                    LOG.remote("lazy tree finish skip: walk failed");
                    return;
                }
                LOG.remote("lazy page tree finished: full walk done");
            } else {
                LOG.remote("lazy tree finish: nums already present " + nums.length);
            }
        } finally {
            TempHolder.lock.unlock();
        }
        boolean saved = false;
        for (com.foobnix.remote.RemoteBookSession s
                : com.foobnix.remote.RemoteSessionFactory.liveSessions()) {
            LOG.remote("lazy tree finish: live session " + s.remotePath);
            if (bookPath.equals(s.remotePath)) {
                savePageTreeSidecar(bookPath, s.versionTag, s.size);
                saved = true;
                break;
            }
        }
        if (!saved) {
            LOG.remote("lazy tree finish: no live session for " + bookPath);
        }
    }

    private static java.io.File pageMapFile(String bookPath) {
        return new java.io.File(new java.io.File(
                com.foobnix.remote.BlockCacheStore.rootDir(),
                com.foobnix.remote.RemoteBook.cacheKey(bookPath)), "pagemap.bin");
    }

    /**
     * Saves the page tree map of this open remote pdf beside its block
     * cache — the map is the "key book info" that lets the next open render
     * cached blocks with zero tree traffic.
     */
    public void savePageTreeSidecar(String bookPath, String versionTag, long fileSize) {
        if (isEpub) {
            // an epub page tree does not exist: the natives below would cast
            // a html-engine document to pdf_document and crash (remote
            // bilingual reloads hit this on every silent reopen)
            LOG.remote("page tree save skipped: text format");
            return;
        }
        if (!com.foobnix.remote.RemoteBook.isRemotePathLoose(bookPath)) {
            return;
        }
        // Native document access must be serialized (fz_context is not
        // thread-safe): skip the best-effort save when the lock stays busy.
        boolean locked = false;
        try {
            locked = TempHolder.lock.tryLock(3, java.util.concurrent.TimeUnit.SECONDS);
        } catch (InterruptedException e) {
            return;
        }
        if (!locked) {
            LOG.remote("page tree save skipped: native lock busy");
            return;
        }
        try {
            if (TempHolder.get().lastRecycledDocument == documentHandle) {
                // best-effort save: this exact document was already torn down
                LOG.remote("page tree save skipped: stale doc handle");
                return;
            }
            int[] nums = getPageTreeNums();
            if (nums == null || nums.length == 0) {
                return;
            }
            java.io.File f = pageMapFile(bookPath);
            f.getParentFile().mkdirs();
            java.io.DataOutputStream o = new java.io.DataOutputStream(
                    new java.io.FileOutputStream(f));
            try {
                o.writeInt(0x50474D31); // 'PGM1'
                o.writeLong(fileSize);
                o.writeUTF(versionTag == null ? "" : versionTag);
                o.writeInt(nums.length);
                for (int v : nums) {
                    o.writeInt(v);
                }
                // v2: per-page [w,h] harvested at tree-walk time (zero extra
                // I/O); the next open injects them and the vertical layout
                // loop runs entirely from memory
                int[] sizes = (documentHandle != 0 && !isRecycled())
                        ? getPageTreeSizes(documentHandle) : null;
                int m = sizes == null ? 0 : sizes.length / 2;
                o.writeInt(m);
                if (sizes != null) {
                    for (int v : sizes) {
                        o.writeInt(v);
                    }
                }
                long walkMs = (documentHandle != 0 && !isRecycled())
                        ? getWalkMs(documentHandle) : 0;
                LOG.remote("page tree map saved: " + nums.length
                        + " pages (sizes " + m + ", walk " + walkMs + "ms) -> " + f.getName());
            } finally {
                o.close();
            }
        } catch (Exception e) {
            LOG.remote("page tree map save failed: " + e);
        } finally {
            TempHolder.lock.unlock();
        }
    }

    /**
     * Loads and injects the persisted page tree map. versionTag and size
     * must match the current remote file or the sidecar is ignored (a
     * changed file would otherwise render wrong pages silently).
     */
    private static boolean loadPageTreeSidecar(long handle, String bookPath,
                                                String versionTag, long fileSize) {
        if (handle == 0) {
            return false;
        }
        try {
            java.io.File f = pageMapFile(bookPath);
            if (!f.isFile() || f.length() < 24) {
                LOG.remote("page tree sidecar not found: "
                        + f.getAbsolutePath() + " (exists=" + f.exists()
                        + ", len=" + f.length() + ")");
                return false;
            }
            java.io.DataInputStream in = new java.io.DataInputStream(
                    new java.io.FileInputStream(f));
            try {
                if (in.readInt() != 0x50474D31) {
                    LOG.remote("page tree sidecar magic mismatch: " + f);
                    return false;
                }
                if (in.readLong() != fileSize) {
                    LOG.remote("page tree map size mismatch, ignored");
                    return false;
                }
                String tag = in.readUTF();
                if (!tag.equals(versionTag == null ? "" : versionTag)) {
                    LOG.remote("page tree map version mismatch, ignored");
                    return false;
                }
                int n = in.readInt();
                if (n <= 0 || n > 200000) {
                    LOG.remote("page tree sidecar bad count: " + n);
                    return false;
                }
                int[] nums = new int[n];
                for (int i = 0; i < n; i++) {
                    nums[i] = in.readInt();
                }
                // v2 sidecar: per-page [w,h] follows the map. A sidecar
                // without sizes (v1) is ignored on purpose: injecting only
                // the map would still leave the page-size loop on the
                // network, and the walk would never run to harvest sizes.
                // Ignoring it lets this open rebuild the sidecar as v2.
                int m;
                try {
                    m = in.readInt();
                } catch (java.io.EOFException eof) {
                    m = 0; // v1 sidecar: no sizes appended
                }
                if (m <= 0 || m > n) {
                    LOG.remote(
                            "page tree sidecar has no sizes (v1), ignored for rebuild: " + n + " pages");
                    return false;
                }
                int[] wh = new int[m * 2];
                for (int i = 0; i < wh.length; i++) {
                    wh[i] = in.readInt();
                }
                boolean ok = setPageTreeNums(handle, nums);
                if (ok) {
                    if (setPageTreeSizes(handle, wh)) {
                        LOG.remote("page tree map injected: " + n
                                + " pages (tree walk skipped, sizes " + m + ")");
                    } else {
                        LOG.remote("page tree map injected: " + n
                                + " pages (tree walk skipped, sizes inject failed)");
                    }
                }
                return ok;
            } finally {
                in.close();
            }
        } catch (Exception e) {
            LOG.remote("page tree map load skipped: " + e);
            return false;
        }
    }


    private static native long open(int storememory, int format, String fname, String pwd, String css, int useDocStyle,
                                    float scale, int antialias, String accel, int isImageScale, int deferHtmlImages);

    private static native long openStream(int storememory, int format, String magic, String pwd, String css,
                                          int useDocStyle, float scale, int antialias, int isImageScale,
                                          com.artifex.mupdf.fitz.SeekableInputStream stream);

    private static native void free(long handle);

    private int getPageCountWithException(final long handle, int w, int h, int size) {
        final int count = getPageCountSafe(handle, w, h, Dips.spToPx(size));
//        if (count == 0) {
//            throw new RuntimeException("Document is corrupted");
//        }
        return count;
    }

    private int getPageCountSafe(long handle, int w, int h, int size) {

        LOG.d("getPageCountSafe w h size", w, h, size);

        // key on w and h separately: w+h collides for portrait/landscape
        // (1080+1920 == 1920+1080) and served a stale page count after a
        // device rotation for reflowable formats
        final int whKey = w * 31 + h;
        if (handle == cacheHandle && size == cacheSize && whKey == cacheWH) {
            LOG.d("getPageCount from cache", cacheCount);
            return cacheCount;
        }
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            if (isRecycled()) {
                LOG.d("getPageCount", "getPageCount isRecycled");
                return 0;
            }
            final int count = getPageCount(handle, w, h, size);
            // commit the cache only after a successful native call: a throw
            // used to leave the PREVIOUS document's count cached under the
            // new key
            cacheHandle = handle;
            cacheSize = size;
            cacheWH = whKey;
            cacheCount = count;
            LOG.d("getPageCount put to  cache", cacheCount);
            return cacheCount;
        } catch (Exception e) {
            return -1;
        } finally {
            TempHolder.lock.unlock();
        }
    }

    private static native int getPageCount(long handle, int w, int h, int size);

    public String getPath() {
        return fname;
    }

    @Override public void setMeta(String key, String value) {
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            LOG.d(this.getClass(), "setMetaData", key, value);
            setMetaData(documentHandle, key, value);
            markDirty();
        } finally {
            TempHolder.lock.unlock();
        }
    }

    @Override public BookType getBookType() {
        return bookType;
    }

    @Override public String documentToHtml() {
        StringBuilder out = new StringBuilder();
        if (isRecycled()) {
            return out.toString();
        }
        int pages = getPageCount();
        for (int i = 0; i < pages; i++) {
            CodecPage pageCodec = getPage(i);
            if (pageCodec == null) {
                break; // document closed mid-export: stop instead of NPE
            }
            String pageHTML = pageCodec.getPageHTML();
            out.append(pageHTML);
        }
        return out.toString();
    }

    @Override public Map<String, String> getFootNotes() {
        return footNotes;
    }

    public void setFootNotes(Map<String, String> footNotes) {
        this.footNotes = footNotes;
    }

    @Override public synchronized List<OutlineLink> getOutline() {
        if (isRecycled()) {
            LOG.d("getOutline doc isRecycled");
            return Collections.emptyList();
        }
        final MuPdfOutline ou = new MuPdfOutline();
        return ou.getOutline(this);
    }

    @Override public CodecPage getPageInner(final int pageNumber) {
        MuPdfPage createPage = MuPdfPage.createPage(this, pageNumber + 1);
        return createPage;
    }

    @Override public int getPageCount() {
        LOG.d("MuPdfDocument,getPageCount", getW(), getH(), BookCSS.get().fontSizeSp);
        final int r = getPageCountWithException(documentHandle, getW(), getH(), BookCSS.get().fontSizeSp);
        LOG.remote("getPageCount handle=" + documentHandle
                + " w=" + getW() + " h=" + getH() + " -> " + r);
        return r;
    }

    @Override public CodecPageInfo getUnifiedPageInfo() {
        if (isEpub) {
            LOG.d("MuPdfDocument, getUnifiedPageInfo");
            return new CodecPageInfo(getW(), getH());
        } else {
            return null;
        }
    }

    @Override
    public int getPageCount(int w, int h, int size) {
        this.w = w;
        this.h = h;
        int pageCountWithException = getPageCountWithException(documentHandle, w, h, size);
        LOG.d("MuPdfDocument,, getPageCount", w, h, size, "count", pageCountWithException);
        return pageCountWithException;
    }

    private static native int getPageCountProgressive(long handle, int w, int h, int size, int uptoPage);

    @Override
    public int getPageCountProgressive(int w, int h, int size, int uptoPage) {
        this.w = w;
        this.h = h;
        if (!isEpub) {
            // Chapter-wise layout only applies to reflowable documents.
            // Return "no progressive count" (-1) instead of the full count:
            // the full count is not partial progress, and treating it as such
            // made DocumentModel mark every fixed-layout document progressive
            // (skipping the page-size sidecar and FileMeta.pages forever).
            return -1;
        }
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            if (isRecycled()) {
                return 0;
            }
            // size is in sp here (same contract as getPageCount); the native
            // layout em must match the other call sites exactly, or the
            // accelerator is invalidated on every open.
            //
            // No full-count fallback here: callers chunk the work in small
            // uptoPage steps and must never trigger a long full-document
            // layout inside a single call.
            final int n = getPageCountProgressive(documentHandle, w, h, Dips.spToPx(size), Math.max(1, uptoPage));
            LOG.d("MuPdfDocument getPageCountProgressive", uptoPage, "->", n);
            LOG.remote("getPageCountProgressive handle=" + documentHandle
                    + " w=" + w + " h=" + h + " upto=" + uptoPage + " -> " + n);
            return n;
        } finally {
            TempHolder.lock.unlock();
        }
    }

    public int getW() {
        return w > 0 ? w : Dips.screenWidth();
    }

    public int getH() {
        return h > 0 ? h : Dips.screenHeight();
    }

    @Override public CodecPageInfo getPageInfo(final int pageNumber) {
        final CodecPageInfo info = new CodecPageInfo();
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            // Re-check under the same lock that freeDocument() takes: a
            // background size/thumbnail task may have passed an outer
            // liveness check before the document was freed (native UAF).
            if (isRecycled()) {
                LOG.d("getPageInfo", "getPageInfo isRecycled");
                return null;
            }
            final int res = getPageInfo(documentHandle, pageNumber + 1, info);
            if (res == -1) {
                return null;
            } else {
                // Check rotation
                info.rotation = (360 + info.rotation) % 360;
                return info;
            }
        } finally {
            TempHolder.lock.unlock();
        }
    }

    @Override protected void freeDocument() {
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            cacheHandle = -1;
            free(documentHandle);
        } finally {
            TempHolder.lock.unlock();
        }

        LOG.d("MUPDF! <<< recycle [document]", documentHandle, ExtUtils.getFileName(fname));
    }

    @Override public String getMeta(final String option) {
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {

            if (isRecycled()) {
                LOG.d("getMeta", "getMeta isRecycled");
                return "";
            }
            if (true) {
                return getMeta(documentHandle, option);
            }

            final AtomicBoolean ready = new AtomicBoolean(false);
            final StringBuilder info = new StringBuilder();

            new Thread("@T extract meta") {
                @Override public void run() {

                    try {
                        LOG.d("getMeta", option);
                        String key = getMeta(documentHandle, option);
                        info.append(key);
                    } catch (Throwable e) {
                        LOG.e(e);
                    } finally {
                        ready.set(true);
                    }

                }

                ;
            }.start();

            while (!ready.get()) {
                try {
                    Thread.sleep(50);
                } catch (InterruptedException e) {
                }
            }

            return info.toString();
        } finally {
            TempHolder.lock.unlock();
        }
    }

    @Override public String getBookTitle() {
        return getMeta("info:Title");
    }

    @Override public String getBookAuthor() {
        return getMeta("info:Author");
    }

    private native void saveInternal(long handle, String path);

    /**
     * Session-dirty flag for the exit "save changes?" decision. Deliberately
     * Java-side only: the native pdf_has_unsaved_changes() also reports true
     * whenever any in-session object write happened (not tied to a user edit),
     * which made a freshly opened PDF prompt for unsaved changes on exit.
     * Set by the mutating wrappers (setMeta, deleteAnnotation and the page
     * annotation additions), cleared after a successful save.
     */
    volatile boolean isHasChanges = false;

    public void markDirty() {
        isHasChanges = true;
    }

    @Override public boolean hasChanges() {
        return isHasChanges;
    }

    @Override public void saveAnnotations(String path) {
        LOG.d("Save Annotations saveInternal 1");
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            saveInternal(documentHandle, path);
            // only trust the save when the output really appeared: a native
            // save failing silently must not leave the book marked clean
            // (the edits would be lost without any prompt)
            if (new File(path).isFile() && new File(path).length() > 0) {
                isHasChanges = false;
            }
            LOG.d("Save Annotations saveInternal 2");
        } finally {
            TempHolder.lock.unlock();
        }
    }

    @Override public List<RectF> searchText(final int pageNuber, final String pattern) throws DocSearchNotSupported {
        throw new DocSearchNotSupported();
    }

    @Override public void deleteAnnotation(long pageHandle, int index) {
        TempHolder.lockDiag(Thread.currentThread().getName());
        try {
            deleteAnnotationInternal(documentHandle, pageHandle, index);
            markDirty();
        } finally {
            TempHolder.lock.unlock();
        }

    }

    private native void deleteAnnotationInternal(long docHandle, long pageHandle, int annot_index);

    public void setMediaAttachment(List<String> mediaAttachment) {
        this.mediaAttachment = mediaAttachment;
    }

    @Override public List<String> getMediaAttachments() {
        return mediaAttachment;
    }

}
