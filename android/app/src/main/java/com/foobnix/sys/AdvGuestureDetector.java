package com.foobnix.sys;

import android.content.Context;
import android.graphics.Rect;
import android.view.GestureDetector.SimpleOnGestureListener;
import android.view.MotionEvent;
import android.widget.Toast;

import com.foobnix.LibreraApp;
import com.foobnix.android.utils.Dips;
import com.foobnix.android.utils.LOG;
import com.foobnix.android.utils.TxtUtils;
import com.foobnix.android.utils.Vibro;
import com.foobnix.model.AppSP;
import com.foobnix.model.AppState;
import com.foobnix.pdf.info.ExtUtils;
import com.foobnix.pdf.info.R;
import com.foobnix.pdf.info.model.AnnotationType;
import com.foobnix.pdf.info.widget.SelectionMagnifier;
import com.foobnix.pdf.info.view.BrightnessHelper;
import com.foobnix.pdf.info.wrapper.DocumentController;
import com.foobnix.pdf.search.activity.msg.MessagePageXY;

/* P1-A shape-annotation creation */
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.graphics.Color;
import android.graphics.PointF;
import android.view.Gravity;
import android.view.View;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.PopupWindow;
import android.widget.TextView;

import org.ebookdroid.BookType;
import org.ebookdroid.common.settings.SettingsManager;
import org.ebookdroid.common.touch.IGestureDetector;
import org.ebookdroid.common.touch.IMultiTouchListener;
import org.ebookdroid.common.touch.TouchManager;
import org.ebookdroid.core.AbstractViewController;
import org.ebookdroid.core.Page;
import org.ebookdroid.core.codec.Annotation;
import org.greenrobot.eventbus.EventBus;
import org.greenrobot.eventbus.Subscribe;

import java.util.ArrayList;

public class AdvGuestureDetector extends SimpleOnGestureListener implements IMultiTouchListener {

    private final AbstractViewController avc;
    private final DocumentController docCtrl;
    private boolean isTextFormat;

    private boolean isLongMovement = false;

    ClickUtils clickUtils;
    BrightnessHelper brightnessHelper;
    private SelectionMagnifier selectMagnifier;

    /* ---- P1-A: PDF shape-annotation creation state ---- */
    private float shapeDownX, shapeDownY;
    private Page shapePage = null;
    private final ArrayList<PointF> shapePts = new ArrayList<PointF>();
    private PopupWindow shapeChip = null;
    private TextView shapeChipDone = null;

    public AdvGuestureDetector(final AbstractViewController avc, final DocumentController listener) {
        this.avc = avc;

        this.docCtrl = listener;
        try {
            String path = avc.base.getListener().getCurrentBook().getPath();
            isTextFormat = ExtUtils.isTextFomat(path) && !BookType.TXT.is(path);
        } catch (Exception e) {
            LOG.e(e);
        }

        contex = avc.getView().getView().getContext();

        clickUtils = new ClickUtils();
        updateBorders();
        brightnessHelper = new BrightnessHelper(contex);
        EventBus.getDefault().register(this);
    }

    /**
     * Release the greenrobot EventBus subscription (strong reference). A new
     * detector is built on every controller switch / activity recreation;
     * without the unregister each retired instance leaked its whole
     * controller+activity view graph and kept receiving text-selection
     * events for a destroyed reader.
     */
    public void destroy() {
        exitShapeMode();
        if (selectMagnifier != null) {
            selectMagnifier.hide();
        }
        try {
            EventBus.getDefault().unregister(this);
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    public void updateBorders() {
        clickUtils.initMusician();
    }

    long time2 = 0;

    public IGestureDetector innerDetector = new IGestureDetector() {

        float x, y;
        float xInit, yInit;

        @Override
        public boolean onTouchEvent(MotionEvent ev) {
            final int a = ev.getAction();
            if (a == MotionEvent.ACTION_DOWN || a == MotionEvent.ACTION_UP
                    || a == MotionEvent.ACTION_CANCEL) {
                LOG.bench("TouchGD a=" + a);
            }

            if (ev.getAction() == MotionEvent.ACTION_DOWN) {
                x = ev.getX();
                y = ev.getY();
                xInit = ev.getX();
                yInit = ev.getY();
                shapeDownX = ev.getX(); /* P1-A */
                shapeDownY = ev.getY(); /* P1-A */
            }
            if (ev.getAction() == MotionEvent.ACTION_UP) {
                /* P1-A: commit a rect-family shape drawn by the drag */
                int shapeKindUp = AppState.get().annotationShapeKind;
                if (shapeKindUp == AppState.ANNOT_SHAPE_SQUARE || shapeKindUp == AppState.ANNOT_SHAPE_CIRCLE
                        || shapeKindUp == AppState.ANNOT_SHAPE_LINE) {
                    float mdx = Math.abs(ev.getX() - shapeDownX);
                    float mdy = Math.abs(ev.getY() - shapeDownY);
                    if (mdx + mdy >= Dips.dpToPx(12)) {
                        commitShapeDrag(shapeDownX, shapeDownY, ev.getX(), ev.getY());
                    }
                }
                if (selectMagnifier != null) {
                    selectMagnifier.hide();
                }
                if (isLongMovement) {
                    if (TxtUtils.isNotEmpty(AppState.get().selectedText)) {
                        docCtrl.onLongPress(ev);
                        // 静止长按选中后立即显示选中手柄（起点=终点=长按点），
                        // 选择完成后可直接左右拖动手柄微调选区，放大镜跟随手柄；
                        // 字典/脚注路径会清空 selectedText，此时不显示手柄
                        if (TxtUtils.isNotEmpty(AppState.get().selectedText)) {
                            EventBus.getDefault().post(new MessagePageXY(
                                    MessagePageXY.TYPE_SHOW, -1, ev.getX(), ev.getY(), ev.getX(), ev.getY()));
                        }
                    }
                }
                isLongMovement = false;
            }
            int delta = Dips.DP_5;
            if (isLongMovement && (Math.abs(y - ev.getY()) > delta || Math.abs(x - ev.getX()) > delta)) {
                long d = System.currentTimeMillis() - time2;
                if (d > 150) {
                    time2 = System.currentTimeMillis();
                    AppState.get().selectedText = avc.processLongTap(false, null, ev, true);
                    time2 = System.currentTimeMillis();
                }
                x = ev.getX();
                y = ev.getY();

                if (TxtUtils.isNotEmpty(AppState.get().selectedText)) {
                    EventBus.getDefault().post(new MessagePageXY(MessagePageXY.TYPE_SHOW, -1, xInit, yInit, x, y));
                    // 拖动扩展选择：手指处显示放大镜（API 28+，低版本自动降级），
                    // 事件坐标即页面绘制视图(PdfSurfaceView)坐标系，可直接作为放大源
                    try {
                        if (selectMagnifier == null) {
                            selectMagnifier = new SelectionMagnifier(avc.getView().getView());
                        }
                        selectMagnifier.showAt(ev.getX(), ev.getY());
                    } catch (Exception e) {
                        LOG.e(e);
                    }
                }

            }
            return false;
        }

        @Override
        public boolean enabled() {
            return true;
        }
    };

    /**
     * {@inheritDoc}
     *
     * @see android.view.GestureDetector.SimpleOnGestureListener#onDoubleTap(android.view.MotionEvent)
     */
    @Override
    public boolean onDoubleTap(final MotionEvent e) {
        if (clickUtils.isClickCenter(e.getX(), e.getY())) {
            docCtrl.onDoubleTap((int) e.getX(), (int) e.getY());
            // listener.onZoomInc();
        }
        return true;
    }

    private boolean isScrollFinished = true;
    private Context contex;

    @Override
    public boolean onDown(final MotionEvent e) {
        EventBus.getDefault().post(new MessagePageXY(MessagePageXY.TYPE_HIDE));
        isScrollFinished = avc.getView().getScroller().isFinished();
        if (!isScrollFinished) {
            avc.getView().getScroller().forceFinished(true);
            isScrollFinished = true;
        }

        clickUtils.initMusician();

        brightnessHelper.onActoinDown(e.getX(), e.getY());

        return true;
    }

    Annotation annotation;

    @Override
    public boolean onSingleTapConfirmed(final MotionEvent e) {
        // if (isScrollFinished) {

        if (alowConfirm && clickUtils.isClickCenter(e.getX(), e.getY())) {
            docCtrl.onSingleTap();
        }
        // }
        return true;
    }

    boolean alowConfirm = false;

    @Override
    public boolean onSingleTapUp(final MotionEvent e) {
        updateBorders();
        if (AppState.get().editWith != AppState.EDIT_DELETE && docCtrl.closeDialogs()) {
            alowConfirm = false;
            return true;
        }

        // P1-A: shape-annotation creation mode intercepts taps before
        // annotation hit-testing and tap zones
        if (AppState.get().annotationShapeKind != AppState.ANNOT_SHAPE_NONE && handleShapeTap(e)) {
            return true;
        }

        if (!(AppSP.get().readingMode == AppState.READING_MODE_MUSICIAN) && !AppState.get().isIgnoreAnnotatations || AppState.get().editWith == AppState.EDIT_DELETE) {
            alowConfirm = false;
            Annotation annotation2 = avc.isAnnotationTap(e.getX(), e.getY());

            if (annotation2 == null && annotation != null) {
                annotation = null;
                avc.selectAnnotation(null);
                return true;
            }
            annotation = annotation2;

            if (annotation != null) {
                avc.selectAnnotation(annotation);
                if (AppState.get().editWith == AppState.EDIT_DELETE) {
                    docCtrl.onAnnotationTap(annotation.getPageHandler(), annotation.getPage(), annotation.getIndex());
                    avc.selectAnnotation(null);
                    annotation = null;
                } else {
                    if (annotation.type == AnnotationType.TEXT) {
                        docCtrl.showAnnotation(annotation);
                    } else {
                        docCtrl.showEditDialogIfNeed();
                    }
                }
                return true;
            }

            if (isTextFormat) {
                if (!TempHolder.isSeaching) {
                    String text = avc.processLongTap(true, e, e, false);
                    if (TxtUtils.isFooterNote(text)) {
                        AppState.get().selectedText = text;
                        avc.processLongTap(true, e, e, true);
                        docCtrl.onLongPress(e);
                        return false;
                    }
                    if (TxtUtils.isNotEmpty(text)) {
                        docCtrl.clearSelectedText();
                        // docCtrl.closeFooterNotesDialog();
                        AppState.get().selectedText = null;
                        EventBus.getDefault().post(new MessagePageXY(MessagePageXY.TYPE_HIDE));

                    }
                }
            }

        }
        if (!(AppSP.get().readingMode == AppState.READING_MODE_MUSICIAN)) {
            boolean processTap = avc.processTap(TouchManager.Touch.SingleTap, e);
            if (processTap) {
                return false;
            }
        }

        if (clickUtils.isClickRight(e.getX(), e.getY())) {
            docCtrl.onRightPress();

        } else if (clickUtils.isClickLeft(e.getX(), e.getY())) {
            docCtrl.onLeftPress();

        } else if (clickUtils.isClickTop(e.getX(), e.getY())) {
            docCtrl.onTopPress();

        } else if (clickUtils.isClickBottom(e.getX(), e.getY())) {
            docCtrl.onBottomPress();

        } else if (clickUtils.isClickCenter(e.getX(), e.getY())) {
            // docCtrl.onSingleTap();
            alowConfirm = true;
            return false;
        }

        return true;
    }

    /**
     * {@inheritDoc}
     *
     * @see android.view.GestureDetector.SimpleOnGestureListener#onFling(android.view.MotionEvent,
     * android.view.MotionEvent, float, float)
     */
    @Override
    public boolean onFling(final MotionEvent e1, final MotionEvent e2, final float vX, final float vY) {
        try {

            if (AppState.get().isBrightnessEnable && e1.getX() < BrightnessHelper.BRIGHTNESS_WIDTH) {
                return false;
            }

            if (AppSP.get().readingMode == AppState.READING_MODE_MUSICIAN) {
                return false;
            }
            final Rect l = avc.getScrollLimits();
            float x = vX, y = vY;
            if (Math.abs(vX / vY) < 0.5) {
                x = 0;
            }
            if (Math.abs(vY / vX) < 0.5) {
                y = 0;
            }
            if (isNoLock()) {
                avc.getView().startFling(x, y, l);
                avc.getView().redrawView();
            } else {
                avc.getView().startFling(0, y, l);
                avc.getView().redrawView();

            }

            return true;
        } catch (Exception e) {
            return false;
        }
    }

    /**
     * {@inheritDoc}
     *
     * @see android.view.GestureDetector.SimpleOnGestureListener#onScroll(android.view.MotionEvent,
     * android.view.MotionEvent, float, float)
     */
    long t;

    int d1, d2;

    @Override
    public boolean onScroll(final MotionEvent e1, final MotionEvent e2, final float distanceX, final float distanceY) {
        if (docCtrl.checkReadingTimer()) {
            return true;
        }

        // P1-A: while a rect-family shape mode is active the drag draws the
        // shape instead of scrolling
        int shapeKindScroll = AppState.get().annotationShapeKind;
        if (shapeKindScroll == AppState.ANNOT_SHAPE_SQUARE || shapeKindScroll == AppState.ANNOT_SHAPE_CIRCLE
                || shapeKindScroll == AppState.ANNOT_SHAPE_LINE) {
            return true;
        }

        final float x = distanceX, y = distanceY;
        d1 += x;
        d2 += y;

        if (brightnessHelper.onActionMove(e2)) {
            return true;
        }

        long delta = System.currentTimeMillis() - t;
        long value = AppSP.get().isLocked ? 5 : 10;

        if (delta > value) {
            t = System.currentTimeMillis();
            if (isNoLock() || (e2.getPointerCount() == 2 && !(AppSP.get().readingMode == AppState.READING_MODE_MUSICIAN) && AppState.get().isZoomInOutWithLock)) {
                avc.getView().scrollBy(d1, d2);
            } else {
                avc.getView().scrollBy(0, d2);
            }
            d1 = d2 = 0;
            LOG.d("onScroll yes", avc.getView().getScrollY(), avc.getView().getHeight(), avc.getScrollLimits().bottom);

        }


        return true;
    }

    private boolean isNoLock() {
        return !AppSP.get().isLocked;
    }

    /**
     * {@inheritDoc}
     *
     * @see android.view.GestureDetector.SimpleOnGestureListener#onLongPress(android.view.MotionEvent)
     */
    @Override
    public void onLongPress(final MotionEvent e) {
        LOG.d("ADV-onLongPress");
        LOG.bench("LongTap gesture fired");
        if (!AppState.get().isAllowTextSelection) {
            LOG.bench("LongTap blocked: text-selection toggle is OFF");
            Toast.makeText(LibreraApp.context, R.string.text_highlight_mode_is_disable, Toast.LENGTH_LONG).show();
            return;
        }
        if(AppState.get().isCropNotification) {
            Vibro.vibrate();
        }
        if (AppSP.get().isCut || AppSP.get().isCrop) {
            LOG.bench("LongTap blocked: cut/crop mode isCut=" + AppSP.get().isCut + " isCrop=" + AppSP.get().isCrop);
            if(AppState.get().isCropNotification) {
                Toast.makeText(LibreraApp.context, R.string.the_page_is_clipped_the_text_selection_does_not_work,
                             Toast.LENGTH_LONG)
                     .show();
            }
            return;
        }

        isLongMovement = true;

        if (SettingsManager.getBookSettings() != null && SettingsManager.getBookSettings().cp) {
            docCtrl.onCrop();
        }
        AppState.get().selectedText = avc.processLongTap(true, e, e, true);
    }

    @Subscribe
    public void onSelectTextByAnchors(MessagePageXY event) {
        if (MessagePageXY.TYPE_SELECT_TEXT == event.getType()) {

            float x = event.getX() - Dips.DP_36;
            float y = event.getY() - Dips.DP_36 / 2;

            MotionEvent e1 = MotionEvent.obtain(0, 0, 0, x, y, 0);
            MotionEvent e2 = MotionEvent.obtain(0, 0, 0, event.getX1(), event.getY1(), 0);
            AppState.get().selectedText = avc.processLongTap(false, e1, e2, true);
        }

    }

    /**
     * {@inheritDoc}
     *
     * @see org.ebookdroid.common.touch.IMultiTouchListener#onTwoFingerPinch(float,
     * float)
     */

    long time = 0;
    float factor1 = 1;

    @Override
    public void onTwoFingerPinch(final MotionEvent e, final float oldDistance, final float newDistance) {
        LOG.d("onTwoFingerPinch", oldDistance, newDistance);
        if (AppSP.get().isLocked) {
            if (AppSP.get().readingMode == AppState.READING_MODE_MUSICIAN) {
                return;
            }
            if (!AppState.get().isZoomInOutWithLock) {
                return;
            }
        }

        final float factor = (float) Math.sqrt(newDistance / oldDistance);
        factor1 *= factor;
        long delta = System.currentTimeMillis() - time;
        if (delta > 25) {
            time = System.currentTimeMillis();
            avc.base.getZoomModel().scaleZoom(factor1);
            factor1 = 1;
        }

    }

    /**
     * {@inheritDoc}
     *
     * @see org.ebookdroid.common.touch.IMultiTouchListener#onTwoFingerPinchEnd()
     */
    @Override
    public void onTwoFingerPinchEnd(final MotionEvent e) {
        if (AppSP.get().isLocked) {
            if (AppSP.get().readingMode == AppState.READING_MODE_MUSICIAN) {
                return;
            }
            if (!AppState.get().isZoomInOutWithLock) {
                return;
            }
        }

        avc.base.getZoomModel().commit();
    }

    /**
     * {@inheritDoc}
     *
     * @see org.ebookdroid.common.touch.IMultiTouchListener#onTwoFingerTap()
     */
    @Override
    public void onTwoFingerTap(final MotionEvent e) {
        if (isScrollFinished && clickUtils.isClickCenter(e.getX(), e.getY()) && avc.getView().getScroller().isFinished()) {
            docCtrl.onSingleTap();
        }
    }

    /* ==================== P1-A: PDF shape-annotation creation ==================== */

    /** Enter a shape-annotation creation mode (selection dialog entry). */
    public void beginShapeMode(int kind) {
        exitShapeMode();
        AppState.get().annotationShapeKind = kind;
        docCtrl.clearSelectedText();
        boolean multi = kind == AppState.ANNOT_SHAPE_POLYGON || kind == AppState.ANNOT_SHAPE_POLYLINE;
        Toast.makeText(contex, multi ? R.string.annot_shape_hint_points : R.string.annot_shape_hint_tap, Toast.LENGTH_LONG).show();
        if (multi) {
            showShapeChip();
        }
    }

    /** Leave the shape mode and clean the overlay. */
    public void exitShapeMode() {
        AppState.get().annotationShapeKind = AppState.ANNOT_SHAPE_NONE;
        shapePts.clear();
        shapePage = null;
        exitChipOnly();
    }

    /** Tap handling while a shape mode is active; true = consumed. */
    private boolean handleShapeTap(final MotionEvent e) {
        final int kind = AppState.get().annotationShapeKind;
        if (kind == AppState.ANNOT_SHAPE_NONE) {
            return false;
        }
        // rect-family shapes are drag-drawn; swallow taps to avoid page turns
        if (kind == AppState.ANNOT_SHAPE_SQUARE || kind == AppState.ANNOT_SHAPE_CIRCLE || kind == AppState.ANNOT_SHAPE_LINE) {
            return true;
        }
        try {
            PointF pt = new PointF();
            Page pg = avc.pagePointAt(e.getX(), e.getY(), pt);
            if (pg == null) {
                return true;
            }
            if (kind == AppState.ANNOT_SHAPE_CARET) {
                docCtrl.addCaretAnnotation(pg.index.docIndex, pt, Color.parseColor(AppState.get().annotationTextColor));
                exitShapeMode();
                docCtrl.saveAnnotationsToFile();
                return true;
            }
            if (kind == AppState.ANNOT_SHAPE_STAMP) {
                showStampNameDialog(pg, pt);
                return true;
            }
            // polygon / polyline: collect points on one page, finish via chip
            if (shapePage == null) {
                shapePage = pg;
            } else if (shapePage.index.docIndex != pg.index.docIndex) {
                Toast.makeText(contex, R.string.annot_shape_same_page, Toast.LENGTH_SHORT).show();
                return true;
            }
            shapePts.add(pt);
            updateShapeChip();
        } catch (Exception ex) {
            LOG.e(ex);
        }
        return true;
    }

    /** Create a square/circle/line annotation from a view-space drag. */
    private void commitShapeDrag(float x0, float y0, float x1, float y1) {
        try {
            PointF pa = new PointF();
            PointF pb = new PointF();
            Page p0 = avc.pagePointAt(x0, y0, pa);
            Page p1 = avc.pagePointAt(x1, y1, pb);
            if (p0 == null || p1 == null || p0.index.docIndex != p1.index.docIndex) {
                return;
            }
            int kind = AppState.get().annotationShapeKind;
            int color = Color.parseColor(AppState.get().annotationTextColor);
            docCtrl.addShapeAnnotation(p0.index.docIndex, kind, pa, pb, color, 2.0f, kind == AppState.ANNOT_SHAPE_LINE);
            exitShapeMode();
            docCtrl.saveAnnotationsToFile();
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    private void commitShapePath() {
        try {
            int kind = AppState.get().annotationShapeKind;
            int min = kind == AppState.ANNOT_SHAPE_POLYGON ? 3 : 2;
            if (shapePage == null || shapePts.size() < min) {
                Toast.makeText(contex, contex.getString(R.string.annot_shape_min, min), Toast.LENGTH_SHORT).show();
                return;
            }
            PointF[] arr = shapePts.toArray(new PointF[shapePts.size()]);
            int color = Color.parseColor(AppState.get().annotationTextColor);
            docCtrl.addPathAnnotation(shapePage.index.docIndex, kind == AppState.ANNOT_SHAPE_POLYGON, arr, color, 2.0f);
            docCtrl.saveAnnotationsToFile();
        } catch (Exception e) {
            LOG.e(e);
        }
        exitShapeMode();
    }

    private void showStampNameDialog(final Page pg, final PointF pt) {
        final EditText input = new EditText(contex);
        input.setText("Approved");
        new AlertDialog.Builder(contex)
                .setTitle(R.string.annot_shape_stamp)
                .setView(input)
                .setPositiveButton(android.R.string.ok, new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        String name = input.getText().toString().trim();
                        try {
                            docCtrl.addStampAnnotation(pg.index.docIndex, pt, name,
                                    Color.parseColor(AppState.get().annotationTextColor));
                            docCtrl.saveAnnotationsToFile();
                        } finally {
                            exitShapeMode();
                        }
                    }
                })
                .setNegativeButton(android.R.string.cancel, new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        exitShapeMode();
                    }
                })
                .show();
    }

    private void showShapeChip() {
        exitChipOnly();
        LinearLayout bar = new LinearLayout(contex);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setBackgroundResource(R.drawable.bg_border_1_lines);
        int pad = Dips.dpToPx(8);
        bar.setPadding(pad, pad, pad, pad);
        shapeChipDone = new TextView(contex);
        shapeChipDone.setTextSize(14);
        int pd = Dips.dpToPx(12);
        shapeChipDone.setPadding(pd, 0, pd, 0);
        shapeChipDone.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                commitShapePath();
            }
        });
        TextView cancel = new TextView(contex);
        cancel.setText(android.R.string.cancel);
        cancel.setTextSize(14);
        cancel.setPadding(pd, 0, pd, 0);
        cancel.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                exitShapeMode();
            }
        });
        bar.addView(shapeChipDone);
        bar.addView(cancel);
        shapeChip = new PopupWindow(bar, LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT, true);
        showChipWindow();
        updateShapeChip();
    }

    private void exitChipOnly() {
        if (shapeChip != null) {
            try {
                shapeChip.dismiss();
            } catch (Exception e) {
                LOG.e(e);
            }
            shapeChip = null;
            shapeChipDone = null;
        }
    }

    private void showChipWindow() {
        if (shapeChip == null || shapeChip.isShowing()) {
            return;
        }
        try {
            shapeChip.showAtLocation(avc.getView().getView(), Gravity.CENTER_HORIZONTAL | Gravity.BOTTOM, 0, Dips.dpToPx(120));
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    private void updateShapeChip() {
        int kind = AppState.get().annotationShapeKind;
        int min = kind == AppState.ANNOT_SHAPE_POLYGON ? 3 : 2;
        if (shapeChipDone != null) {
            shapeChipDone.setText(contex.getString(R.string.annot_shape_done, shapePts.size()));
            shapeChipDone.setEnabled(shapePts.size() >= min);
            shapeChipDone.setAlpha(shapePts.size() >= min ? 1.0f : 0.4f);
        }
        showChipWindow();
    }

}
