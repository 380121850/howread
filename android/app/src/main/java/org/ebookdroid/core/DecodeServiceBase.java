package org.ebookdroid.core;

import android.graphics.Bitmap.Config;
import android.graphics.PixelFormat;
import android.graphics.PointF;
import android.graphics.Rect;
import android.graphics.RectF;
import android.util.Pair;

import com.foobnix.android.utils.LOG;
import com.foobnix.android.utils.ResultResponse;
import com.foobnix.android.utils.Safe;
import com.foobnix.android.utils.TxtUtils;
import com.foobnix.pdf.info.AppsConfig;
import com.foobnix.pdf.info.model.AnnotationType;
import com.foobnix.pdf.info.model.BookCSS;
import com.foobnix.sys.Colors;
import com.foobnix.sys.ImageExtractor;
import com.foobnix.sys.TempHolder;

import org.ebookdroid.BookType;
import org.ebookdroid.common.bitmaps.BitmapManager;
import org.ebookdroid.common.bitmaps.BitmapRef;
import org.ebookdroid.common.settings.CoreSettings;
import org.ebookdroid.core.codec.Annotation;
import org.ebookdroid.core.codec.CodecContext;
import org.ebookdroid.core.codec.CodecDocument;
import org.ebookdroid.core.codec.CodecPage;
import org.ebookdroid.core.codec.CodecPageHolder;
import org.ebookdroid.core.codec.CodecPageInfo;
import org.ebookdroid.core.codec.OutlineLink;
import org.ebookdroid.core.codec.PageLink;
import org.ebookdroid.core.crop.PageCropper;
import org.ebookdroid.droids.mupdf.codec.TextWord;
import org.ebookdroid.ui.viewer.IView;
import org.ebookdroid.ui.viewer.IViewController.InvalidateSizeReason;
import org.emdev.utils.LengthUtils;
import org.emdev.utils.MathUtils;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import com.foobnix.android.utils.Dips;

public class DecodeServiceBase implements DecodeService {

    static final AtomicLong TASK_ID_SEQ = new AtomicLong();

    final CodecContext codecContext;
    final AtomicBoolean isRecycled = new AtomicBoolean();
    final AtomicReference<ViewState> viewState = new AtomicReference<ViewState>();
    final Map<PageTreeNode, DecodeTask> decodingTasks = new IdentityHashMap<PageTreeNode, DecodeTask>();
    final List<Task> tasks = Collections.synchronizedList(new ArrayList<Task>());
    ExecutorRunnable executor = new ExecutorRunnable();
    /** Decode threads of ExecutorRunnable instances replaced by restore().
     *  The final drain must join these too: a task started before onStop can
     *  still be inside a native call when the document is freed. */
    final List<Thread> retiredDecodeThreads = Collections.synchronizedList(new ArrayList<Thread>());
    /** In-flight performDecode calls: shutdownInner waits (bounded) for this
     * to reach 0 before freeing the native document, so a rendering thread
     * can no longer hit a freed native handle. */
    final java.util.concurrent.atomic.AtomicInteger inFlightDecodes = new java.util.concurrent.atomic.AtomicInteger();
    volatile boolean shutdownStarted;
    private CodecDocument codecDocument;
    private Map<Integer, CodecPageHolder> pages = new LinkedHashMap<Integer, CodecPageHolder>() {

        private static final long serialVersionUID = -8845124816503128098L;

        @Override
        protected boolean removeEldestEntry(final Map.Entry<Integer, CodecPageHolder> eldest) {
            if (this.size() > getCacheSize()) {
                final CodecPageHolder value = eldest != null ? eldest.getValue() : null;
                if (value != null) {
                    if (value.isInvalid(-1)) {
                        return true;
                    } else {
                        boolean recycled = value.recycle(-1, false);
                        return recycled;
                    }
                }
            }
            return false;
        }

    };
    private IView view;

    public DecodeServiceBase(final CodecContext codecContext, IView view) {
        this.codecContext = codecContext;
        this.view = view;
    }

    @Override
    public int getPixelFormat() {
        final Config cfg = getBitmapConfig();
        switch (cfg) {
            case ALPHA_8:
                return PixelFormat.A_8;
            case ARGB_8888:
                return PixelFormat.RGBA_8888;
            default:
                return PixelFormat.RGB_565;
        }
    }

    @Override
    public synchronized boolean hasAnnotationChanges() {
        return codecDocument != null && !codecDocument.isRecycled() && codecDocument.hasChanges();
    }

    @Override
    public void saveAnnotations(final String path, final Runnable response) {

        executor.addAny(new Task(0) {

            @Override
            public void run() {
                try {
                    LOG.d("saveAnnotations Begin");
                    if (hasAnnotationChanges()) {
                        codecDocument.saveAnnotations(path);
                    } else {
                        LOG.d("NO Annotations for save!!!");
                    }
                    LOG.d("saveAnnotations DONE");
                } catch (Throwable th) {
                    // a failed native save must never strand the caller: the
                    // response dismisses the uncancelable "Saving…" dialog
                    LOG.e(th);
                } finally {
                    response.run();
                }
            }
        });
    }

    @Override
    public Config getBitmapConfig() {
        return this.codecContext.getBitmapConfig();
    }

    @Override
    public void open(final String fileName, final String password) {
        ImageExtractor.clearCodeDocument();
        // open-prefetch (Plan A): the document was opened on a background
        // thread as soon as the path was known, before the reader Activity
        // existed — adopt it when the file identity and the settings
        // snapshot baked into the open still match, else fall back to the
        // normal serial openDocument below.
        CodecDocument adopted = com.foobnix.sys.OpenPrefetch.adopt(fileName, password);
        if (adopted != null) {
            codecDocument = adopted;
        } else {
            codecDocument = codecContext.openDocument(fileName, password);
        }
        // Register this reader's doc as "active" so a later book's open (which
        // runs clearCodeDocument) detaches rather than recycles it out from
        // under this reader's still-rendering decode thread (hot-switch UAF).
        // Freed by this service's own shutdownInner once the decode drains.
        if (codecDocument != null) {
            ImageExtractor.markActive(codecDocument);
        }
        ImageExtractor.init(codecDocument, fileName);

    }

    @Override
    public CodecPageInfo getUnifiedPageInfo() {
        return codecDocument != null ? codecDocument.getUnifiedPageInfo() : null;
    }

    @Override
    public CodecPageInfo getPageInfo(final int pageIndex) {
        return codecDocument != null ? codecDocument.getPageInfo(pageIndex) : null;
    }

    @Override
    public void updateViewState(final ViewState viewState) {
        this.viewState.set(viewState);
    }

    @Override
    public void addAnnotation(Map<Integer, List<PointF>> points, int color, float width, float alpha, ResultResponse<Pair<Integer, List<Annotation>>> result) {
        final AddAnnotationTask anTask = new AddAnnotationTask(points, color, width, alpha, result);
        executor.addAny(anTask);
    }

    @Override
    public void decodePage(final ViewState viewState, final PageTreeNode node) {
        if (isRecycled.get()) {
            return;
        }

        final DecodeTask decodeTask = new DecodeTask(viewState, node);
        updateViewState(viewState);
        executor.add(decodeTask);
    }

    @Override
    public void stopDecoding(final PageTreeNode node, final String reason) {
        executor.stopDecoding(null, node, reason);
    }

    @Override
    public void updateAnnotation(int page, float[] color, PointF[][] points, float width, float alpha) {
        if (points != null) {
            getPage(page).addAnnotation(color, points, width, alpha);
        }

    }

    @Override
    public void deleteAnnotation(final long pageHandle, final int page, final int index, final ResultResponse<List<Annotation>> response) {
        executor.addAny(new Task(0) {

            @Override
            public void run() {
                codecDocument.deleteAnnotation(pageHandle, index);
                pages.clear();
                response.onResultRecive(getPage(page).getAnnotations());
            }
        });

    }

    @Override
    public void searchText(final String text, final Page[] pages, final ResultResponse<Integer> response, final Runnable finish, int firstPage, int lastPage) {
        Thread t = new Thread("@T searchText") {
            @Override
            public void run() {
                // failure-safe: any exception (e.g. the document recycled mid
                // search → getPage() returns null) must still clear the global
                // search flag and finish the UI, or the search dialog hangs
                // forever and the next search click is swallowed
                try {
                    PageSearcher pageSearcher = new PageSearcher();
                    pageSearcher.setTextForSearch(text);
                    pageSearcher.setListener(new PageSearcher.OnWordSearched() {
                        @Override
                        public void onSearch(TextWord word, Object data) {
                            if (!(data instanceof Page)) return;
                            Page page = (Page) data;
                            if (page.selectedText == null || page.selectedText.size() <= 0) {
                                response.onResultRecive(page.index.docIndex);
                                LOG.d("Find on page", page.index.docIndex, text);
                            }
                            if (page.selectedText == null) page.selectedText = new ArrayList<>();
                            if (!page.selectedText.contains(word)) page.selectedText.add(word);
                        }
                    });
                    for (Page page : pages) {


                        if (!TempHolder.isSeaching) {
                            response.onResultRecive(Integer.MAX_VALUE);
                            finish.run();
                            return;
                        }
                        if (page.index.docIndex < firstPage) {
                            continue;
                        }
                        if (page.index.docIndex > lastPage) {
                            continue;
                        }

                        if (page.index.docIndex > 1) {
                            response.onResultRecive(page.index.docIndex * -1);
                        }

                        if (isRecycled.get()) {
                            TempHolder.isSeaching = false;
                            return;
                        }
                        if (page.texts == null) {
                            // owned page: recycled right after the text is
                            // taken, so it must not be the shared cache
                            // instance other threads may still be rendering
                            final CodecPage page2 = codecDocument == null
                                    ? null : codecDocument.getOwnedPage(page.index.docIndex);
                            if (page2 != null) {
                                page.texts = page2.getText();
                                // the caller is already a background thread:
                                // recycle synchronously instead of queueing a
                                // task that a dead/shut-down executor never
                                // runs (native handle leak)
                                if (!page2.isRecycled()) {
                                    page2.recycle();
                                }
                            }
                        }

                        page.selectedText = new ArrayList<TextWord>();
                        List<TextWord> findText = page.findText(text);
                        if (findText != null && !findText.isEmpty()) {
                            page.selectedText = findText;
                            response.onResultRecive(page.index.docIndex);
                            LOG.d("Find on page1", page.index.docIndex, text);
                        }
                        pageSearcher.searchAtPage(page);
                    }
                    response.onResultRecive(-1);
                    finish.run();
                    TempHolder.isSeaching = false;
                } catch (Throwable th) {
                    LOG.e(th);
                    TempHolder.isSeaching = false;
                    try {
                        response.onResultRecive(-1);
                        finish.run();
                    } catch (Throwable ignored) {
                    }
                }
            }

            ;

        };
        t.start();
    }

    @Override
    public void underlineText(final int page, final PointF[] points, final int color, final AnnotationType type, final ResultResponse<List<Annotation>> callback) {
        executor.addAny(new Task(0) {

            @Override
            public void run() {
                getPage(page).addMarkupAnnotation(points, type, Colors.toMupdfColor(color));
                pages.clear();
                callback.onResultRecive(getPage(page).getAnnotations());
            }
        });

    }

    @Override
    public void textNote(final int page, final PointF[] points, final String text, final int color, final ResultResponse<List<Annotation>> callback) {
        executor.addAny(new Task(0) {

            @Override
            public void run() {
                getPage(page).addTextNote(points, text, Colors.toMupdfColor(color));
                pages.clear();
                callback.onResultRecive(getPage(page).getAnnotations());
            }
        });
    }

    /* ---- P1-A: shape-family creation; same task/callback discipline as
     * underlineText/textNote above ---- */

    @Override
    public void addShapeAnnotation(final int page, final int kind, final PointF a, final PointF b, final int color, final float width, final boolean arrowEnd, final ResultResponse<List<Annotation>> callback) {
        executor.addAny(new Task(0) {

            @Override
            public void run() {
                getPage(page).addShapeAnnotation(kind, a, b, Colors.toMupdfColor(color), width, arrowEnd);
                pages.clear();
                callback.onResultRecive(getPage(page).getAnnotations());
            }
        });
    }

    @Override
    public void addPathAnnotation(final int page, final boolean polygon, final PointF[] points, final int color, final float width, final ResultResponse<List<Annotation>> callback) {
        executor.addAny(new Task(0) {

            @Override
            public void run() {
                getPage(page).addPathAnnotation(polygon, points, Colors.toMupdfColor(color), width);
                pages.clear();
                callback.onResultRecive(getPage(page).getAnnotations());
            }
        });
    }

    @Override
    public void addCaretAnnotation(final int page, final PointF point, final int color, final ResultResponse<List<Annotation>> callback) {
        executor.addAny(new Task(0) {

            @Override
            public void run() {
                // small insertion-caret box around the anchor point
                PointF a = new PointF(point.x - 12, point.y - 12);
                PointF b = new PointF(point.x + 12, point.y + 12);
                getPage(page).addCaretAnnotation(a, b, Colors.toMupdfColor(color));
                pages.clear();
                callback.onResultRecive(getPage(page).getAnnotations());
            }
        });
    }

    @Override
    public void addStampAnnotation(final int page, final PointF point, final String name, final int color, final ResultResponse<List<Annotation>> callback) {
        executor.addAny(new Task(0) {

            @Override
            public void run() {
                getPage(page).addStampAnnotation(point, name, Colors.toMupdfColor(color));
                pages.clear();
                callback.onResultRecive(getPage(page).getAnnotations());
            }
        });
    }

    void performDecode(final DecodeTask task) {
        final boolean benchDead = executor.isTaskDead(task);
        LOG.bench("decode-take pg=" + task.pageNumber + " dead=" + benchDead);
        if (benchDead) {
            return;
        }
        inFlightDecodes.incrementAndGet();
        com.foobnix.sys.FirstPaintGate.notifyDecodeStarted();
        try {
            performDecodeInner(task);
        } finally {
            inFlightDecodes.decrementAndGet();
            com.foobnix.sys.FirstPaintGate.notifyDecodeFinished();
        }
    }

    private void performDecodeInner(final DecodeTask task) {
        if (executor.isTaskDead(task)) {
            LOG.bench("inner-dead pg=" + task.pageNumber);
            return;
        }
        LOG.bench("inner-start pg=" + task.pageNumber);

        CodecPageHolder holder = null;
        CodecPage vuPage = null;
        Rect r = null;
        RectF croppedPageBounds = null;

        // TempHolder.lock.lock();
        try {
            final long benchPgT0 = android.os.SystemClock.elapsedRealtime();
            holder = getPageHolder(task.id, task.pageNumber);
            LOG.bench("holder-ok pg=" + task.pageNumber);
            vuPage = holder.getPage(task.id);
            LOG.bench("decode-page pg=" + task.pageNumber + " load=" + (android.os.SystemClock.elapsedRealtime() - benchPgT0) + "ms");
            if (executor.isTaskDead(task)) {
                return;
            }

            croppedPageBounds = checkCropping(task, vuPage);
            if (executor.isTaskDead(task)) {
                return;
            }

            r = getScaledSize(task.node, task.viewState.zoom, croppedPageBounds, vuPage);

            final RectF actualSliceBounds = task.node.croppedBounds != null ? task.node.croppedBounds : task.node.pageSliceBounds;

            if (shutdownStarted || executor.isTaskDead(task)) {
                return;
            }
            // TempHolder.lock.lock();
            final long benchRdT0 = android.os.SystemClock.elapsedRealtime();
            final BitmapRef bitmap = vuPage.renderBitmap(r.width(), r.height(), actualSliceBounds, true);
            // TempHolder.lock.unlock();
            LOG.bench("render-page pg=" + task.pageNumber + " render=" + (android.os.SystemClock.elapsedRealtime() - benchRdT0) + "ms " + r.width() + "x" + r.height());

            if (shutdownStarted || executor.isTaskDead(task)) {
                BitmapManager.release(bitmap);
                return;
            }
            // TempHolder.lock.lock();
            if (task.node.page.links == null) {
                task.node.page.links = vuPage.getPageLinks();
                if (LengthUtils.isNotEmpty(task.node.page.links)) {
                }
            }


            if (codecDocument.getBookType() == BookType.PDF && task.node.page.annotations == null) {
                task.node.page.annotations = vuPage.getAnnotations();
            }

            // 取词可能撞上共享 CodecPage 被回收的窗口（LRU 逐出/文档回收）而拿到
            // 空结果：空网格一旦写入就会因下方的 ==null 防重条件永久滞留，该页整个
            // 会话都无法长按选中（渲染不受影响，表现为"这本书长按没反应"）。
            // 空结果不写入，留待后续解码/长按现场补取。
            if (task.node.page.texts == null || task.node.page.texts.length == 0) {
                final TextWord[][] pageTexts = vuPage.getText();
                if (LengthUtils.isNotEmpty(pageTexts)) {
                    task.node.page.texts = pageTexts;
                }
            }
            // TempHolder.lock.unlock();

            finishDecoding(task, vuPage, bitmap, r, croppedPageBounds);
            // test
            // vuPage.recycle();

        } catch (final OutOfMemoryError ex) {
            // must hold the same monitor as getPageHolder: it iterates this
            // map concurrently and would NPE on a null entry mid-clear
            synchronized (this) {
                for (int i = 0; i <= CoreSettings.getInstance().pagesInMemory; i++) {
                    getPages().put(Integer.MAX_VALUE - i, null);
                }
                getPages().clear();
            }
            if (vuPage != null) {
                vuPage.recycle();
            }

            //BitmapManager.clear("DecodeService OutOfMemoryError: ");

            abortDecoding(task, null, null);
        } catch (final Throwable th) {
            th.printStackTrace();
            scheduleRemoteDecodeRetry(task);
            abortDecoding(task, vuPage, null);
        } finally {
            // TempHolder.lock.unlock();
            if (holder != null) {
                holder.unlock();
            }

        }
    }

    /**
     * Remote pages can fail their decode while the blocks are still on the
     * wire (or not cached at all): retry the node on a short delay so the
     * page paints automatically once its data lands, instead of staying a
     * silent blank. The global cached-MB banner keeps the user informed.
     */
    private void scheduleRemoteDecodeRetry(final DecodeTask task) {
        try {
            if (task.node.remoteDecodeRetries >= 20) {
                return;
            }
            final android.app.Activity a = task.node.page.base.getActivity();
            if (a == null || a.isFinishing()) {
                return;
            }
            final String book = com.foobnix.android.utils.Apps.getBookPathFromActivity(a);
            if (book == null || !com.foobnix.remote.RemoteBook.isRemotePathLoose(book)) {
                return;
            }
            task.node.remoteDecodeRetries++;
            final ViewState vs = task.viewState;
            final android.os.Handler h = new android.os.Handler(android.os.Looper.getMainLooper());
            h.postDelayed(() -> {
                try {
                    if (!a.isFinishing()) {
                        LOG.remote("decode retry #" + task.node.remoteDecodeRetries
                                + " page " + task.pageNumber);
                        decodePage(vs, task.node);
                    }
                } catch (Throwable ignore) {
                }
            }, 2000);
        } catch (Throwable ignore) {
        }
    }

    RectF checkCropping(final DecodeTask task, final CodecPage vuPage) {
        // Checks if cropping setting is not set
        if (task.viewState.book == null || !task.viewState.book.cp) {
            return null;
        }
        // Checks if page has been cropped before
        if (task.node.croppedBounds != null) {
            // Page size is actuall now
            return null;
        }

        RectF croppedPageBounds = null;

        // Checks if page root node has been cropped before
        final PageTreeNode root = task.node.page.nodes.root;
        if (root.croppedBounds == null) {
            final Rect rootRect = new Rect(0, 0, Math.min(PageCropper.MAX_WIDTH, vuPage.getWidth()), Math.min(PageCropper.MAX_HEIGHT, vuPage.getHeight()));
            // final Rect rootRect = new Rect(0, 0, rootRect.width(), rootRect.height());

            // TempHolder.lock.lock();
            LOG.d("DJVU1-1", rootRect.width(), rootRect.height());
            final BitmapRef rootBitmap = vuPage.renderBitmapSimple(rootRect.width(), rootRect.height(), new RectF(0, 0, 1f, 1f));
            // TempHolder.lock.unlock();

            LOG.d("DJVU1-1a", vuPage.getWidth(), vuPage.getHeight());
            LOG.d("DJVU1-1b", rootBitmap.getBitmap().getWidth(), rootBitmap.getBitmap().getHeight());

            root.croppedBounds = PageCropper.getCropBounds(rootBitmap.getBitmap(), rootRect, new RectF(0, 0, 1f, 1f));
            LOG.d("DJVU1-2", root.croppedBounds.width(), root.croppedBounds.height());

            BitmapManager.release(rootBitmap);

            final ViewState viewState = task.viewState;
            final float pageWidth = vuPage.getWidth() * root.croppedBounds.width();
            final float pageHeight = vuPage.getHeight() * root.croppedBounds.height();

            LOG.d("DJVU1-3", pageWidth, pageHeight);

            final PageIndex currentPage = viewState.book.getCurrentPage(codecDocument.getPageCount());
            final float offsetX = viewState.book.x;
            final float offsetY = viewState.book.y;

            root.page.setAspectRatio(pageWidth, pageHeight);
            viewState.ctrl.invalidatePageSizes(InvalidateSizeReason.PAGE_LOADED, task.node.page);

            croppedPageBounds = root.page.getBounds(task.viewState.zoom);


        }

        if (task.node != root) {
            task.node.croppedBounds = PageTreeNode.evaluateCroppedPageSliceBounds(task.node.pageSliceBounds, task.node.parent);
        }

        return croppedPageBounds;
    }

    Rect getScaledSize(final PageTreeNode node, final float zoom, final RectF croppedPageBounds, final CodecPage vuPage) {
        final RectF pageBounds = MathUtils.zoom(croppedPageBounds != null ? croppedPageBounds : node.page.bounds, zoom);
        final RectF r = Page.getTargetRect(node.page.type, pageBounds, node.pageSliceBounds);
        return new Rect(0, 0, (int) r.width(), (int) r.height());
    }

    void finishDecoding(final DecodeTask currentDecodeTask, final CodecPage page, final BitmapRef bitmap, final Rect bitmapBounds, final RectF croppedPageBounds) {
        stopDecoding(currentDecodeTask.node, "complete");
        updateImage(currentDecodeTask, page, bitmap, bitmapBounds, croppedPageBounds);
    }

    void abortDecoding(final DecodeTask currentDecodeTask, final CodecPage page, final BitmapRef bitmap) {
        stopDecoding(currentDecodeTask.node, "failed");
        updateImage(currentDecodeTask, page, bitmap, null, null);
    }

    CodecPage getPage(final int pageIndex) {
        return getPageHolder(-2, pageIndex).getPage(-2);
    }

    private synchronized CodecPageHolder getPageHolder(final long taskId, final int pageIndex) {
        for (final Iterator<Map.Entry<Integer, CodecPageHolder>> i = getPages().entrySet().iterator(); i.hasNext(); ) {
            final Map.Entry<Integer, CodecPageHolder> entry = i.next();
            final int index = entry.getKey();
            final CodecPageHolder ref = entry.getValue();
            if (ref == null || ref.isInvalid(-1)) {
                i.remove();
            }
        }

        CodecPageHolder holder = getPages().get(pageIndex);
        if (holder == null) {
            holder = new CodecPageHolder(codecDocument, pageIndex);
            getPages().put(pageIndex, holder);
        }

        // Preventing problem inside the MuPDF
        if (!codecContext.isParallelPageAccessAvailable()) {
            // holder.getPage(taskId);
            // TODO TEST!!!
        }
        return holder;
    }

    void updateImage(final DecodeTask currentDecodeTask, final CodecPage page, final BitmapRef bitmap, final Rect bitmapBounds, final RectF croppedPageBounds) {
        currentDecodeTask.node.decodeComplete(page, bitmap, bitmapBounds, croppedPageBounds);
    }

    @Override
    public int getPageCount() {
        // stable layout geometry: the live view size changes between the
        // first layout pass (pre edge-to-edge insets, h-44) and the settled
        // one, which mixed short and tall pages in one document and made
        // the total page count oscillate per open; TXT/FB2 already use the
        // stable screen size, epub/mobi now do too
        return codecDocument != null ? codecDocument.getPageCount(Dips.screenWidth(), Dips.screenHeight(), BookCSS.get().fontSizeSp) : 0;
    }

    @Override
    public int getPageCountProgressive(final int uptoPage) {
        return codecDocument != null
                ? codecDocument.getPageCountProgressive(Dips.screenWidth(), Dips.screenHeight(), BookCSS.get().fontSizeSp, uptoPage)
                : 0;
    }

    @Override
    public void getOutline(final ResultResponse<List<OutlineLink>> response) {

//        if (true) {
//            AppsConfig.executorService.execute(new Runnable() {
//                @Override
//                public void run() {
//                    if (codecDocument == null) {
//                        response.onResultRecive(null);
//                        return;
//                    }
//                    response.onResultRecive(codecDocument.getOutline());
//                }
//            });
//
//            return;//STOP
//        }
        executor.addAny(new Task(0) {

            @Override
            public void run() {
                if (codecDocument == null) {
                    response.onResultRecive(null);
                    return;
                }
                response.onResultRecive(codecDocument.getOutline());
            }
        });
    }

    @Override
    public void recycle() {
        // TempHolder.codecDocument = null;
        // TempHolder.path = null;
        if (isRecycled.compareAndSet(false, true)) {
            executor.recycle();
        }
    }

    protected int getCacheSize() {
        final ViewState vs = viewState.get();
        int minSize = 1;
        if (vs != null) {
            minSize = vs.pages.lastVisible - vs.pages.firstVisible + 1;
        }
        int pagesInMemory = CoreSettings.getInstance().pagesInMemory;
        return pagesInMemory == 0 ? 1 : Math.max(minSize, pagesInMemory);
    }

    @Override
    public boolean isPageSizeCacheable() {
        return codecContext.isPageSizeCacheable();
    }

    @Override
    public Map<Integer, CodecPageHolder> getPages() {
        return pages;
    }

    @Override
    public void processTextForPages(Page[] pages) {
        for (Page page : pages) {
            if (isRecycled.get()) {
                return;
            }
            if (page.texts == null || page.texts.length == 0) {
                // owned page: recycled right after the text is taken, so it
                // must not be the shared cache instance other threads may
                // still be rendering. Empty results are NOT cached (see
                // performDecodeInner): a recycled-page race used to stick an
                // empty grid on the page for the whole session.
                CodecPage page2 = codecDocument.getOwnedPage(page.index.docIndex);
                if (page2 != null) {
                    final TextWord[][] pageTexts = page2.getText();
                    if (LengthUtils.isNotEmpty(pageTexts)) {
                        page.texts = pageTexts;
                    }
                    page2.recycle();
                }
            }
        }
    }

    @Override
    public List<PageLink> getLinksForPage(int page) {
        if (codecDocument == null || codecDocument.getPage(page) == null) {
            return null;
        }
        return codecDocument.getPage(page).getPageLinks();
    }

    @Override
    public TextWord[][] getTextForPage(int page) {
        if (codecDocument == null) {
            return null;
        }
        final CodecPage page1 = codecDocument.getPage(page);
        if (page1 == null) {
            return null;
        }
        return page1.getText();
    }

    @Override
    public String getPageHTML(int page) {
        if (codecDocument == null) {
            return null;
        }
        // Owned page + recycle: getPage() serves the shared single-slot
        // cache, and every long-press fallback leaked one fz_page/display
        // list until the whole document was recycled.
        final CodecPage page1 = codecDocument.getOwnedPage(page);
        if (page1 == null) {
            return null;
        }
        try {
            return page1.getPageHTML();
        } finally {
            try {
                page1.recycle();
            } catch (Throwable th) {
                LOG.e(th);
            }
        }
    }

    @Override
    public String getFooterNote(String input, String chapter) {
        if (codecDocument == null || codecDocument.getFootNotes() == null) {
            return "";
        }
        return TxtUtils.getFooterNote(input, chapter, codecDocument.getFootNotes());
    }

    @Override
    public List<String> getAttachemnts() {
        return codecDocument.getMediaAttachments();
    }

    @Override
    public CodecDocument getCodecDocument() {
        return codecDocument;
    }

    @Override
    public void shutdown() {
        try {
            executor.run.set(false);
            synchronized (executor.run) {
                executor.run.notifyAll();
            }
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    @Override
    public void restore() {
        try {
            if (executor.run.get()) {
                return;
            }
            final ExecutorRunnable old = executor;
            executor = null;
            executor = new ExecutorRunnable();
            if (old != null && old.decodeThread != null) {
                // keep the old (stopping) loop visible to the final drain;
                // dropping the reference here is what let shutdown join only
                // the newest thread while the old one was still rendering
                retiredDecodeThreads.add(old.decodeThread);
            }
            synchronized (executor.run) {
                executor.run.notifyAll();
            }
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    class ExecutorRunnable implements Runnable, org.ebookdroid.core.ExecutorRunnable {

        final AtomicBoolean run = new AtomicBoolean(true);
        /** The dedicated decode thread, kept so the shutdown path can join it
         *  (wait for its in-flight native pass to truly return) BEFORE freeing
         *  the native document. Freeing under a still-rendering decode thread
         *  is the hot FB2→MOBI UAF/SIGSEGV (2026-10-20). */
        volatile Thread decodeThread;

        ExecutorRunnable() {
            // Dedicated thread, not the shared 2-thread executorService: the
            // loop lives as long as the document, and hosting it on the pool
            // both starves page decoding behind thumbnail/startup tasks and
            // permanently eats one pool slot. Page decoding serializes on
            // TempHolder.lock anyway, so a dedicated thread is safe.
            final Thread t = new Thread(this, "@T Decoding");
            t.setPriority(Thread.NORM_PRIORITY - 1);
            t.start();
            decodeThread = t;
        }

        @Override
        public void run() {
            try {
                while (run.get()) {
                    final Runnable r = nextTask();
                    if (r != null) {
                        //BitmapManager.release();
                        // per-task guard: one throwing task (typically an
                        // annotation op racing a document recycle) used to
                        // kill the whole loop → blank pages until the reader
                        // was reopened
                        try {
                            r.run();
                        } catch (final Throwable th) {
                            LOG.e(th);
                        }
                    }
                }
                LOG.d("Executor stopped");
            } catch (final Throwable th) {
                LOG.e(th);
            } finally {
                //BitmapManager.release();
            }
        }

        Runnable nextTask() {
            // synchronized on the executor: shutdown() flips run=false while
            // the old thread may still be picking a task, and restore() hands
            // the SAME tasks list to a fresh loop — without this monitor both
            // consumers could select the same index and run one task twice
            // (duplicated annotations in the worst case)
            synchronized (DecodeServiceBase.this) {
                try {

                    if (tasks != null && !tasks.isEmpty()) {
                        final TaskComparator comp = new TaskComparator(viewState.get());
                        Task candidate = null;
                        int cindex = 0;

                        int index = 0;
                        while (index < tasks.size() && candidate == null) {
                            candidate = tasks.get(index);
                            cindex = index;
                            index++;
                        }
                        if (candidate == null) {
                            tasks.clear();
                        } else {
                            while (index < tasks.size()) {
                                final Task next = tasks.get(index);
                                if (next != null && comp.compare(next, candidate) < 0) {
                                    candidate = next;
                                    cindex = index;
                                }
                                index++;
                            }
                            tasks.set(cindex, null);
                        }
                        if (candidate != null) {
                            return candidate;
                        }
                    }
                } catch (Exception e) {
                    LOG.e(e);
                }
            }
            // idle: wait OUTSIDE the executor monitor — the monitor is also
            // taken by UI-thread service methods and must never be held while
            // this thread sleeps
            synchronized (run) {
                try {
                    run.wait(1000);
                } catch (final InterruptedException ex) {
                    Thread.interrupted();
                }
            }
            return null;
        }

        public void addAny(final Task task) {

            // TempHolder.lock.lock();
            try {
                synchronized (DecodeServiceBase.this) {
                    boolean added = false;
                    for (int index = 0; index < tasks.size(); index++) {
                        if (null == tasks.get(index)) {
                            tasks.set(index, task);
                            added = true;
                            break;
                        }
                    }
                    if (!added) {
                        tasks.add(task);
                    }
                }

                synchronized (run) {
                    run.notifyAll();
                }
            } catch (Exception e) {
                LOG.e(e);
            } finally {
                // TempHolder.lock.unlock();
            }
        }

        public void add(final DecodeTask task) {

            // TempHolder.lock.lock();
            try {
                final DecodeTask running;
                // decodingTasks 是 IdentityHashMap：UI 线程（add）与解码线程
                // （stopDecoding / recycle）必须互斥，否则桶结构损坏、迭代
                // 还可能把主线程卡死
                synchronized (DecodeServiceBase.this) {
                    running = decodingTasks.get(task.node);
                    if (running != null && running.equals(task) && !isTaskDead(running)) {
                        return;
                    }

                    decodingTasks.put(task.node, task);
                }

                boolean added = false;
                for (int index = 0; index < tasks.size(); index++) {
                    if (null == tasks.get(index)) {
                        tasks.set(index, task);
                        added = true;
                        break;
                    }
                }
                if (!added) {
                    tasks.add(task);
                }

                synchronized (run) {
                    run.notifyAll();
                }

                if (running != null) {
                    stopDecoding(running, null, "canceled by new one");
                }
            } catch (Exception e) {
                LOG.bench("add error: " + e);
                LOG.e(e);
            } finally {
                // TempHolder.lock.unlock();
            }
        }

        public void stopDecoding(final DecodeTask task, final PageTreeNode node, final String reason) {
            // TempHolder.lock.lock();
            try {
                final DecodeTask removed;
                synchronized (DecodeServiceBase.this) {
                    removed = task == null ? decodingTasks.remove(node) : task;
                }

                if (removed != null) {
                    removed.cancelled.set(true);
                    for (int i = 0; i < tasks.size(); i++) {
                        if (removed == tasks.get(i)) {
                            tasks.set(i, null);
                            break;
                        }
                    }
                }
            } catch (Exception e) {
                LOG.e(e);
            } finally {
                // TempHolder.lock.unlock();
            }
        }

        public boolean isTaskDead(final DecodeTask task) {
            return task.cancelled.get();
        }

        public void recycle() {
            // TempHolder.lock.lock();
            try {
                final DecodeTask[] pending;
                synchronized (DecodeServiceBase.this) {
                    pending = decodingTasks.values().toArray(new DecodeTask[0]);
                }
                for (final DecodeTask task : pending) {
                    stopDecoding(task, null, "recycling");
                }

                // tasks.add(new ShutdownTask());
                shutdownInner();

                synchronized (run) {
                    run.notifyAll();
                }
            } catch (Exception e) {
                LOG.e(e);
            } finally {
                // TempHolder.lock.unlock();
            }
        }


        public void shutdown() {
            Safe.run(new Runnable() {

                @Override
                public void run() {
                    shutdownInner();
                }
            });
        }

        private void shutdownInner() {

            LOG.d("Begin shutdown 1");
            // Fast part stays on the caller thread (usually the UI destroy
            // path): stop the decode loop so no NEW native pass can start.
            run.set(false);
            shutdownStarted = true;

            // The native document + pages must be freed OFF the caller thread,
            // and only AFTER the in-flight decode has truly returned. The old
            // code freed after a 3s cap on the UI thread: a heavy reflow book
            // (e.g. a 420-page FB2) keeps its decode pass alive 11–15s, so the
            // cap expired mid-pass and the still-rendering decode thread
            // dereferenced the freed native doc (UAF → SIGSEGV in @T Decoding;
            // 2026-10-20 hot FB2→MOBI crash, reproducible 3/3). Moving the free
            // to a background thread that first joins the decode thread removes
            // both the UAF and any UI-thread ANR.
            final List<Thread> drainerTargets = new ArrayList<Thread>(retiredDecodeThreads);
            if (decodeThread != null) {
                drainerTargets.add(decodeThread);
            }
            new Thread(new Runnable() {
                @Override
                public void run() {
                    try {
                        drainAndFreeNative(drainerTargets);
                    } catch (Throwable th) {
                        LOG.e(th);
                    }
                }
            }, "@T DecodeDrain").start();
        }

        /** Bounded drain (wait for the in-flight decode pass to return, then
         *  join the decode thread) and free the native document, pages and
         *  context. Runs on a background thread so the caller (UI destroy
         *  path) is never blocked by a long decode pass. */
        private void drainAndFreeNative(final List<Thread> decodeThreads) {
            LOG.d("Begin shutdown drain");

            // Wait for the in-flight decode's native pass to return. A bounded
            // cap (generous: a normal reflow pass is ≤~15s) keeps a
            // pathological hang from leaking the native doc forever.
            final long deadline = System.currentTimeMillis() + 20000;
            while (inFlightDecodes.get() > 0 && System.currentTimeMillis() < deadline) {
                try {
                    Thread.sleep(20);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                    break;
                }
            }
            // Joining the decode thread (not just inFlightDecodes==0) also
            // covers outline / annotation / page-count tasks that run on the
            // same thread and touch the native doc without bumping that
            // counter. Once the thread has exited it cannot make further
            // native calls, so the free below is race-free.
            boolean anyAlive = false;
            for (final Thread decodeThread : decodeThreads) {
                if (decodeThread != null && decodeThread.isAlive()) {
                    try {
                        decodeThread.join(Math.max(1, deadline - System.currentTimeMillis()));
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                    }
                }
                anyAlive |= decodeThread != null && decodeThread.isAlive();
            }
            if (inFlightDecodes.get() > 0 || anyAlive) {
                // 有界折中的残余窗口：解码线程超期仍未退出（单次原生 pass >20s，
                // 本身就是另一处需要排查的挂起）。留一条取证线索后再回收。
                LOG.e(new java.util.concurrent.TimeoutException(
                        "shutdown drain timeout: inFlight=" + inFlightDecodes.get()
                        + " decodeThreadAlive=" + anyAlive));
            }

            // same monitor as nextTask/getPageHolder: without it a concurrent
            // decode mutating the pages map could throw a CME here, skipping
            // the native recycle below (per-session native memory leak)
            synchronized (DecodeServiceBase.this) {
                for (final CodecPageHolder ref : getPages().values()) {
                    if (ref != null) {
                        try {
                            ref.recycle(-3, true);
                        } catch (Throwable th) {
                            LOG.e(th);
                        }
                    }
                }

                LOG.d("Begin shutdown 2");

                getPages().clear();
            }

            LOG.d("Begin shutdown 3");
            if (getCodecDocument() != null) {
                // 先解绑静态登记（仅当仍属于本文档），再回收本体——
                // 不能无条件 clearCodeDocument()：会话内换书时静态槽
                // 已被新书接管，无条件回收=把新书文档从活线程脚下抽走
                // （热态切 PDF SIGSEGV / 热态 TXT+FB2 空白页根因，
                // 2026-10-19 定位）。
                ImageExtractor.detachIfOwner(getCodecDocument());
                ImageExtractor.unmarkActive(getCodecDocument());
                getCodecDocument().recycle();
                codecDocument = null;
            }
            LOG.d("Begin shutdown 4");
            codecContext.recycle();
            LOG.d("Begin shutdown 5");

            LOG.d("Begin shutdown 6");

            // clearCodeDocument() 已由上方 detachIfOwner(本文档) 取代：
            // 静态槽属于新书时绝不能在此回收（2026-10-19）。

        }

    }

    class TaskComparator implements Comparator<Task> {

        final PageTreeNodeComparator cmp;

        public TaskComparator(final ViewState viewState) {
            cmp = viewState != null ? new PageTreeNodeComparator(viewState) : null;
        }

        @Override
        public int compare(final Task r1, final Task r2) {
            if (r1.priority < r2.priority) {
                return -1;
            }
            if (r2.priority < r1.priority) {
                return +1;
            }

            if (r1 instanceof DecodeTask && r2 instanceof DecodeTask) {
                final DecodeTask t1 = (DecodeTask) r1;
                final DecodeTask t2 = (DecodeTask) r2;

                if (cmp != null) {
                    return cmp.compare(t1.node, t2.node);
                }
                return 0;
            }

            return Long.compare(r1.id, r2.id);
        }

    }

    abstract class Task implements Runnable {

        final long id = TASK_ID_SEQ.incrementAndGet();
        final AtomicBoolean cancelled = new AtomicBoolean();
        final int priority;

        Task(final int priority) {
            this.priority = priority;
        }

    }

    class ShutdownTask extends Task {

        public ShutdownTask() {
            super(0);
        }

        @Override
        public void run() {
            executor.shutdown();
        }
    }

    class AddAnnotationTask extends Task {

        private Map<Integer, List<PointF>> points;
        private int color;
        private ResultResponse<Pair<Integer, List<Annotation>>> onResult;
        private float width;
        private float alpha;

        public AddAnnotationTask(Map<Integer, List<PointF>> points, int color, float width, float alpha, ResultResponse<Pair<Integer, List<Annotation>>> result) {
            super(1);
            this.points = points;
            this.width = width;
            this.alpha = alpha;
            this.onResult = result;
            this.color = color;

        }

        @Override
        public void run() {
            Set<Integer> keySet = points.keySet();
            for (int docIndex : keySet) {
                List<PointF> good = points.get(docIndex);
                if (good == null) {
                    continue;
                }
                PointF[][] path = new PointF[1][good.size()];
                path[0] = good.toArray(new PointF[good.size()]);

                updateAnnotation(docIndex, Colors.toMupdfColor(color), path, width, alpha);
                pages.clear();

                onResult.onResultRecive(new Pair<Integer, List<Annotation>>(docIndex, getPage(docIndex).getAnnotations()));
            }
        }
    }

    class DecodeTask extends Task {

        final long id = TASK_ID_SEQ.incrementAndGet();
        final AtomicBoolean cancelled = new AtomicBoolean();

        final PageTreeNode node;
        final ViewState viewState;
        final int pageNumber;

        DecodeTask(final ViewState viewState, final PageTreeNode node) {
            super(2);
            this.pageNumber = node.page.index.docIndex;
            this.viewState = viewState;
            this.node = node;
        }

        @Override
        public void run() {
            performDecode(this);
        }

        @Override
        public boolean equals(final Object obj) {
            if (this == obj) {
                return true;
            }
            if (obj instanceof DecodeTask) {
                final DecodeTask that = (DecodeTask) obj;
                return this.pageNumber == that.pageNumber && this.viewState.viewRect.width() == that.viewState.viewRect.width() && this.viewState.zoom == that.viewState.zoom;
            }
            return false;
        }

        @Override
        public String toString() {
            final StringBuilder buf = new StringBuilder("DecodeTask");
            buf.append("[");

            buf.append("id").append("=").append(id);
            buf.append(", ");
            buf.append("target").append("=").append(node);
            buf.append(", ");
            buf.append("width").append("=").append((int) viewState.viewRect.width());
            buf.append(", ");
            buf.append("z").append("=").append(viewState.zoom);

            buf.append("]");
            return buf.toString();
        }

    }


}
