package com.foobnix.pdf.search.activity;

import static com.foobnix.pdf.info.ExtUtils.finishOtherViewer;

import android.app.ActionBar.LayoutParams;
import android.app.AlertDialog;
import android.app.Dialog;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.PorterDuff;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Parcelable;
import android.os.SystemClock;
import android.text.InputType;
import android.util.AttributeSet;
import android.view.KeyEvent;
import android.view.MenuItem;
import android.view.MenuItem.OnMenuItemClickListener;
import android.view.View;
import android.view.View.OnClickListener;
import android.view.View.OnLongClickListener;
import android.view.ViewGroup;
import android.view.ViewTreeObserver.OnGlobalLayoutListener;
import android.view.Window;
import android.view.WindowManager;
import android.view.animation.Animation;
import android.view.animation.Animation.AnimationListener;
import android.view.animation.TranslateAnimation;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.RelativeLayout;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import androidx.fragment.app.Fragment;
import androidx.viewpager.widget.ViewPager;
import androidx.viewpager.widget.ViewPager.OnPageChangeListener;

import com.foobnix.ai.AiTranslateDialog;
import com.foobnix.ai.AiTranslator;
import com.foobnix.ai.BilingualHintUi;
import com.foobnix.ai.BilingualSession;
import com.foobnix.ai.TranslateSession;
import com.foobnix.android.utils.Apps;
import com.foobnix.android.utils.Dips;
import com.foobnix.android.utils.Keyboards;
import com.foobnix.android.utils.LOG;
import com.foobnix.android.utils.TxtUtils;
import com.foobnix.android.utils.Vibro;
import com.foobnix.android.utils.Views;
import com.foobnix.ext.CacheZipUtils;
import com.foobnix.model.AppProfile;
import com.foobnix.model.AppSP;
import com.foobnix.model.AppState;
import com.foobnix.model.ReadingStats;
import com.foobnix.pdf.CopyAsyncTask;
import com.foobnix.pdf.info.Android6;
import com.foobnix.pdf.info.AppsConfig;
import com.foobnix.pdf.info.BookmarksData;
import com.foobnix.pdf.info.DictsHelper;
import com.foobnix.pdf.info.ExtUtils;
import com.foobnix.pdf.info.IMG;
import com.foobnix.pdf.info.OutlineHelper;
import com.foobnix.pdf.info.OutlineHelper.Info;
import com.foobnix.pdf.info.PasswordDialog;
import com.foobnix.pdf.info.R;
import com.foobnix.pdf.info.TintUtil;
import com.foobnix.pdf.info.UiSystemUtils;
import com.foobnix.pdf.info.view.AlertDialogs;
import com.foobnix.pdf.info.view.AnchorHelper;
import com.foobnix.pdf.info.view.BookmarkPanel;
import com.foobnix.pdf.info.view.BrightnessHelper;
import com.foobnix.pdf.info.view.Dialogs;
import com.foobnix.pdf.info.view.DialogsPlaylist;
import com.foobnix.pdf.info.view.DragingDialogs;
import com.foobnix.pdf.info.view.HorizontallSeekTouchEventListener;
import com.foobnix.pdf.info.view.HypenPanelHelper;
import com.foobnix.pdf.info.view.MyPopupMenu;
import com.foobnix.pdf.info.view.ProgressDraw;
import com.foobnix.pdf.info.view.UnderlineImageView;
import com.foobnix.pdf.info.widget.DraggbleTouchListener;
import com.foobnix.pdf.info.widget.SelectionMagnifier;
import com.foobnix.pdf.info.widget.ShareDialog;
import com.foobnix.pdf.info.wrapper.DocumentController;
import com.foobnix.pdf.info.wrapper.MagicHelper;
import com.foobnix.pdf.search.activity.msg.FlippingStart;
import com.foobnix.pdf.search.activity.msg.FlippingStop;
import com.foobnix.pdf.search.activity.msg.InvalidateMessage;
import com.foobnix.pdf.search.activity.msg.MessageAutoFit;
import com.foobnix.pdf.search.activity.msg.MessageEvent;
import com.foobnix.pdf.search.activity.msg.MessagePageXY;
import com.foobnix.pdf.search.activity.msg.MessegeBrightness;
import com.foobnix.pdf.search.activity.msg.NotifyAllFragments;
import com.foobnix.pdf.search.menu.MenuBuilderM;
import com.foobnix.pdf.search.view.CloseAppDialog;
import com.foobnix.pdf.search.view.VerticalViewPager;
import com.foobnix.sys.ClickUtils;
import com.foobnix.sys.ImageExtractor;
import com.foobnix.sys.LibreraAppGlideModule;
import com.foobnix.sys.TempHolder;
import com.foobnix.tts.MessagePageNumber;
import com.foobnix.tts.TTSControlsView;
import com.foobnix.tts.TTSEngine;
import com.foobnix.tts.TTSNotification;
import com.foobnix.tts.TTSService;
import com.foobnix.tts.TtsStatus;
import com.foobnix.ui2.AdsFragmentActivity;
import com.foobnix.ui2.AppDB;
import com.foobnix.ui2.MainTabs2;
import com.foobnix.ui2.MyContextWrapper;

import org.ebookdroid.common.settings.SettingsManager;
import org.ebookdroid.common.settings.books.SharedBooks;
import org.ebookdroid.droids.mupdf.codec.exceptions.MuPdfPasswordException;
import org.ebookdroid.ui.viewer.VerticalViewActivity;
import org.greenrobot.eventbus.EventBus;
import org.greenrobot.eventbus.Subscribe;
import org.greenrobot.eventbus.ThreadMode;

import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

public class HorizontalViewActivity extends AdsFragmentActivity implements BilingualHintUi {

    public boolean prev = true;
    VerticalViewPager viewPager;
    SeekBar seekBar;
    TextView showRewardVideo, toastBrightnessText, floatingBookmarkTextView, maxSeek, currentSeek, pagesCountIndicator,
            flippingIntervalView, pagesTime, pagesTime1, pagesPower, titleTxt, chapterView, modeName, pannelBookTitle;
    View bottomBar, bottomIndicators, onClose, overlay, musicButtonPanel, parentParent;
    LinearLayout actionBar, bottomPanel;
    TTSControlsView ttsActive;
    FrameLayout anchor;
    UnderlineImageView onCrop, onBC;
    ImageView moveCenter, lockModelImage, linkHistory, onModeChange, outline, onMove, textToSpeach, onPageFlip1,
            anchorX, anchorY, pagesBookmark;
    HorizontalModeController dc;
    private int readerWidth = 0;
    private int readerHeight = 0;
    private final AtomicBoolean bilingualReloading = new AtomicBoolean(false);
    private TextView aiTranHint;
    Handler handler = new Handler(Looper.getMainLooper());
    Handler flippingHandler = new Handler(Looper.getMainLooper());
    Handler handlerTimer = new Handler(Looper.getMainLooper());
    CopyAsyncTask loadinAsyncTask;
    Dialog rotatoinDialog;
    volatile Boolean isInitPosistion = null;
    volatile int isInitOrientation;
    ProgressDraw progressDraw;
    LinearLayout pageshelper;
    String quickBookmark;
    ClickUtils clickUtils;

    int flippingTimer = 0;
    boolean isFlipping = false;
    Runnable reloadDocBrigntness = new Runnable() {

        @Override
        public void run() {
            ViewBinder.updateBrightness(onBC);
            IMG.clearMemoryCache();
            int position = viewPager.getCurrentItem();
            ImagePageFragment
                    f2 =
                    (ImagePageFragment) getSupportFragmentManager().findFragmentByTag("f" + (viewPager.getCurrentItem()));
            LOG.d("reloadDocBrigntness", f2);
            if (f2 != null) {

                final Bundle b = new Bundle();
                b.putInt(ImagePageFragment.POS, position);
                b.putBoolean(ImagePageFragment.IS_TEXTFORMAT, dc.isTextFormat());
                b.putString(ImagePageFragment.PAGE_PATH, dc.getPageUrl(position).toString());

                f2.setArguments(b);

                f2.loadImageGlide();
            }
            return;
        }
    };
    Runnable closeRunnable = new Runnable() {

        @Override
        public void run() {
            LOG.d("closeRunnable","Close App");
            if (dc != null) {
                dc.saveCurrentPageAsync();
                dc.onCloseActivityAdnShowInterstial();
                dc.closeActivity();
            } else {
                finish();
            }
            MainTabs2.closeApp(HorizontalViewActivity.this);
        }
    };
    long lastClick = 0;
    long lastClickMaxTime = 300;
    Runnable onCloseDialog = new Runnable() {

        @Override
        public void run() {
            if (AppState.get().selectedText != null) {
                AppState.get().selectedText = null;
                EventBus.getDefault().post(new InvalidateMessage());
            }
        }
    };
    Runnable clearFlags = new Runnable() {

        @Override
        public void run() {
            try {
                getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                LOG.d("FLAG clearFlags", "FLAG_KEEP_SCREEN_ON", "clear");
            } catch (Exception e) {
                LOG.e(e);
            }
        }
    };
    UpdatableFragmentPagerAdapter pagerAdapter;
    Runnable doShowHideWrapperControllsRunnable = new Runnable() {

        @Override
        public void run() {
            doShowHideWrapperControlls();
        }
    };
    long keyTimeout = 0;
    OnLongClickListener onCloseLongClick = new OnLongClickListener() {

        @Override
        public boolean onLongClick(final View v) {
            Vibro.vibrate();
            CloseAppDialog.showOnLongClickDialog(HorizontalViewActivity.this, v, dc);
            hideAds();
            return true;
        }
    };
    private int currentScrollState;
    private volatile boolean isMyKey = false;

    @Override
    protected void onNewIntent(final Intent intent) {
        finishOtherViewer(this, VerticalViewActivity.class);
        if (TTSNotification.ACTION_TTS.equals(intent.getAction())) {
            return;
        }

        if (!intent.filterEquals(getIntent())) {
            finish();
            startActivity(intent);
        }
    }

    protected void onCreateTest(final Bundle savedInstanceState) {
        DocumentController.doRotation(this);
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_horiziontal_view);
    }

    @Override
    protected void onCreate(final Bundle savedInstanceState) {
        AppsConfig.ensureMuPdfLoaded();
        com.foobnix.sys.TempHolder.readerActive = true;
        LOG.bench("HV onCreate (horizontal reader) book=" + AppSP.get().lastBookPath);
        finishOtherViewer(this, VerticalViewActivity.class);
        quickBookmark = getString(R.string.fast_bookmark);
        LOG.d("getRequestedOrientation", AppState.get().orientation, getRequestedOrientation());

        flippingTimer = 0;

        long crateBegin = System.currentTimeMillis();

        requestWindowFeature(Window.FEATURE_NO_TITLE);
        BrightnessHelper.applyBrigtness(this);

        if (AppState.get().isDayNotInvert) {
            setTheme(R.style.StyledIndicatorsWhite);
        } else {
            setTheme(R.style.StyledIndicatorsBlack);
        }

        DocumentController.doRotation(this);
        DocumentController.doContextMenu(this);

        clickUtils = new ClickUtils();

        super.onCreate(savedInstanceState);

        //FirebaseAnalytics.getInstance(this);

        if (PasswordDialog.isNeedPasswordDialog(this)) {
            return;
        }
        boolean isTextFomat = ExtUtils.isTextFomat(getIntent());

        // AppSP.get().isCut = false;
        PageImageState.get().isShowCuttingLine = false;

        PageImageState.get().cleanSelectedWords();

        setContentView(R.layout.activity_horiziontal_view);
        DocumentController.applyEdgeToEdge(this);

//        if (!Android6.canWrite(this)) {
//            Android6.checkPermissions(this, true);
//            return;
//        }

        findViewById(R.id.showHypenLangPanel).setVisibility(View.GONE);

        viewPager = (VerticalViewPager) findViewById(R.id.pager2);
        viewPager.setAccessibilityDelegate(new View.AccessibilityDelegate());

        viewPager.setBackgroundColor(MagicHelper.getBgColor());

        parentParent = findViewById(R.id.parentParent);
        pannelBookTitle = findViewById(R.id.pannelBookTitle);

        overlay = findViewById(R.id.overlay);
        overlay.setVisibility(View.VISIBLE);

        progressDraw = (ProgressDraw) findViewById(R.id.progressDraw);

        actionBar = (LinearLayout) findViewById(R.id.actionBar);
        bottomPanel = (LinearLayout) findViewById(R.id.bottomPanel);

        bottomBar = findViewById(R.id.bottomBar);
        bottomIndicators = findViewById(R.id.bottomIndicators);

        anchor = (FrameLayout) findViewById(R.id.anchor);

        aiTranHint = (TextView) findViewById(R.id.aiTranHint);

        anchorX = (ImageView) findViewById(R.id.anchorX);
        anchorY = (ImageView) findViewById(R.id.anchorY);

        showRewardVideo = ViewBinder.initRewardButton(this, R.id.showRewardVideo);

        floatingBookmarkTextView = findViewById(R.id.floatingBookmark);
        floatingBookmarkTextView.setOnClickListener(new OnClickListener() {
            @Override
            public void onClick(View v) {
                if (dc == null) {
                    return;
                }
                dc.floatingBookmark = null;
                onRefresh.run();
                onBookmarks.onClick(v);
            }
        });
        floatingBookmarkTextView.setOnLongClickListener(new OnLongClickListener() {
            @Override
            public boolean onLongClick(View v) {
                if (dc == null) {
                    return true;
                }
                dc.floatingBookmark = null;
                onRefresh.run();
                return true;
            }
        });

        TintUtil.setTintImageWithAlpha(anchorX, AppState.get().isDayNotInvert ? Color.BLUE : Color.YELLOW, 150);
        TintUtil.setTintImageWithAlpha(anchorY, AppState.get().isDayNotInvert ? Color.BLUE : Color.YELLOW, 150);

        anchorX.setVisibility(View.GONE);
        anchorY.setVisibility(View.GONE);

        DraggbleTouchListener touch1 = new DraggbleTouchListener(anchorX, (View) anchorX.getParent());
        DraggbleTouchListener touch2 = new DraggbleTouchListener(anchorY, (View) anchorY.getParent());

        // 选中手柄拖动放大镜（API 28+；被放大内容取翻页视图）
        SelectionMagnifier selectMagnifier = new SelectionMagnifier(viewPager);
        touch1.setMagnifier(selectMagnifier);
        touch2.setMagnifier(selectMagnifier);

        final Runnable onMoveActionOnce = new Runnable() {

            @Override
            public void run() {
                float x = anchorX.getX() + anchorX.getWidth();
                float y = anchorX.getY() + anchorX.getHeight() / 2;

                float x1 = anchorY.getX();
                float y1 = anchorY.getY();
                EventBus.getDefault()
                        .post(new MessagePageXY(MessagePageXY.TYPE_SELECT_TEXT, viewPager.getCurrentItem(), x, y, x1, y1));
            }
        };

        final Runnable onMoveAction = new Runnable() {

            @Override
            public void run() {
                handler.removeCallbacks(onMoveActionOnce);
                handler.postDelayed(onMoveActionOnce, 150);

            }
        };

        Runnable onMoveFinish = new Runnable() {

            @Override
            public void run() {
                onMoveAction.run();
                if (AppState.get().isRememberDictionary) {
                    DictsHelper.runIntent(dc.getActivity(), anchor, AppState.get().selectedText);
                } else {
                    DragingDialogs.dialogSelectText(anchor, dc, true, onRefresh);
                }

            }
        };

        touch1.setOnMoveFinish(onMoveFinish);
        touch2.setOnMoveFinish(onMoveFinish);

        touch1.setOnMove(onMoveAction);
        touch2.setOnMove(onMoveAction);

        moveCenter = findViewById(R.id.moveCenter);

        currentSeek = (TextView) findViewById(R.id.currentSeek);
        maxSeek = (TextView) findViewById(R.id.maxSeek);

        toastBrightnessText = (TextView) findViewById(R.id.toastBrightnessText);
        toastBrightnessText.setVisibility(View.GONE);
        TintUtil.setDrawableTint(toastBrightnessText.getCompoundDrawables()[0], Color.WHITE);

        modeName = (TextView) findViewById(R.id.modeName);

        if (AppState.get().isEnableAccessibility) {
            modeName.setText(AppState.get().nameHorizontalMode + " (" + getString(R.string.accessibility) + ")");
        } else {
            modeName.setText(AppState.get().nameHorizontalMode);
        }

        pagesCountIndicator = (TextView) findViewById(R.id.pagesCountIndicator);
        flippingIntervalView = (TextView) findViewById(R.id.flippingIntervalView);
        pagesTime = (TextView) findViewById(R.id.pagesTime);
        pagesTime1 = (TextView) findViewById(R.id.pagesTime1);
        //pagesTime1.setVisibility(AppState.get().fullScreenMode == AppState.FULL_SCREEN_NORMAL ? View.GONE : View.VISIBLE);

        pagesPower = (TextView) findViewById(R.id.pagesPower);
        linkHistory = (ImageView) findViewById(R.id.linkHistory);
        onMove = (ImageView) findViewById(R.id.onMove);
        onMove.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                DragingDialogs.dialogOnMove(anchor, dc, onRefresh, reloadDoc);
            }
        });

        currentSeek.setOnLongClickListener(new OnLongClickListener() {

            @Override
            public boolean onLongClick(View v) {
                Dialogs.showDeltaPage(anchor, dc, dc.getCurentPageFirst1(), onRefresh);
                return true;
            }
        });
        maxSeek.setOnLongClickListener(new OnLongClickListener() {

            @Override
            public boolean onLongClick(View v) {
                Dialogs.showDeltaPage(anchor, dc, dc.getCurentPageFirst1(), onRefresh);
                return true;
            }
        });

        updateSeekBarColorAndSize();

        titleTxt = (TextView) findViewById(R.id.title);
        chapterView = (TextView) findViewById(R.id.chapter);

        linkHistory.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                dc.onLinkHistory();
                showHideHistory();
            }
        });
        linkHistory.setVisibility(View.GONE);

        seekBar = (SeekBar) findViewById(R.id.seekBar1);

        applyRTL();

        int color = MagicHelper.getTextOrIconColor();

        seekBar.getProgressDrawable().mutate().setColorFilter(color, PorterDuff.Mode.SRC_IN);

        seekBar.getThumb().setColorFilter(color, PorterDuff.Mode.SRC_IN);

        // the shared reader footer is simplified for the vertical-paging panel;
        // this scroll mode still uses the play/TTS/recent/goto-page controls,
        // so bring them back before wiring their listeners
        restoreFooterControls();

        onPageFlip1 = findViewById(R.id.autoScroll);
        onPageFlip1.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                DragingDialogs.dialogPageFlipping(anchor, dc, onRefresh);
            }
        });

        pageshelper = (LinearLayout) findViewById(R.id.pageshelper);
        musicButtonPanel = findViewById(R.id.musicButtonPanel);
        musicButtonPanel.setVisibility(View.GONE);

        pagesBookmark = findViewById(R.id.pagesBookmark);
        pagesBookmark.setOnClickListener(onBookmarks);
        pagesBookmark.setOnLongClickListener(onBookmarksLong);

        final ImageView onFullScreen = (ImageView) findViewById(R.id.onFullScreen);
        onFullScreen.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                if (dc == null) {
                    return;
                }

                DocumentController.showFullScreenPopup(dc.getActivity(), v, id -> {
                    AppState.get().fullScreenMode = id;
                    DocumentController.chooseFullScreen(HorizontalViewActivity.this, AppState.get().fullScreenMode);
                    onFullScreen.setImageResource(DocumentController.getFullScreenIcon(HorizontalViewActivity.this, AppState.get().fullScreenMode));
                    if (dc.isTextFormat()) {
                        if (onRefresh != null) {
                            onRefresh.run();
                        }
                        nullAdapter();
                        dc.restartActivity();
                    }
                    return true;
                }, AppState.get().fullScreenMode);

            }
        });
        onFullScreen.setImageResource(DocumentController.getFullScreenIcon(HorizontalViewActivity.this, AppState.get().fullScreenMode));

        final ImageView onTextReplacement = (ImageView) findViewById(R.id.onTextReplacement);
        onTextReplacement.setOnClickListener(new OnClickListener() {
            @Override
            public void onClick(View v) {
                AiTranslateDialog.show(HorizontalViewActivity.this, dc);
            }
        });
        // the controller (and its book) is created later in initAsync; the
        // enabled/alpha gate is applied there once the book is present
        onTextReplacement.setEnabled(false);
        onTextReplacement.setAlpha(0.3f);

        ImageView dayNightButton = (ImageView) findViewById(R.id.bookNight);
        dayNightButton.setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {
                if (dc == null) {
                    return;
                }
                v.setEnabled(false);
                AppState.get().isDayNotInvert = !AppState.get().isDayNotInvert;
                nullAdapter();
                dc.restartActivity();
            }
        });
        // if (Dips.isEInk(this)) {
        // dayNightButton.setVisibility(View.GONE);
        // AppState.get().isDayNotInvert = true;
        // }

        onBC = (UnderlineImageView) findViewById(R.id.onBC);
              onBC.setOnClickListener(
                v -> DragingDialogs.dialogContrastAndBrigtness(anchor, dc, reloadDocBrigntness, reloadDoc));

        dayNightButton.setImageResource(!AppState.get().isDayNotInvert ? R.drawable.glyphicons_232_sun : R.drawable.glyphicons_231_moon);

        moveCenter.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                authoFit();
            }
        });

        ViewBinder.updateBrightness(onBC);

        onMove.setVisibility(DocumentController.isEinkOrMode(this) && !isTextFomat ? View.VISIBLE : View.GONE);

        findViewById(R.id.thumbnail).setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {
                DragingDialogs.dialogGoToPage(anchor, dc);

            }
        });
        findViewById(R.id.onShowSearch).setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {
                showSearchDialog();
            }

        });

        outline = (ImageView) findViewById(R.id.onDocDontext);
        outline.setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {
                if (dc != null) {
                    DragingDialogs.dialogShowContent(anchor, dc);
                }
            }
        });
        findViewById(R.id.onBookmarks).setOnClickListener(onBookmarks);

        findViewById(R.id.onBookmarks).setOnLongClickListener(onBookmarksLong);

        findViewById(R.id.onRecent).setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {

                DragingDialogs.dialogRecentBooks(anchor, dc);
            }
        });

        textToSpeach = (ImageView) findViewById(R.id.textToSpeach);
        textToSpeach.setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {
                LOG.d("bookTTS", AppSP.get().isDoubleCoverAlone, AppSP.get().isDouble, AppSP.get().isCut);
                if (AppSP.get().isDouble || AppSP.get().isCut) {
                    modeOnePage();
                    return;
                }
                DragingDialogs.dialogTextToSpeech(anchor, dc);
            }
        });
        textToSpeach.setOnLongClickListener(v -> {
            AlertDialogs.showTTSDebug(dc);
            hideShow();
            return true;
        });
        ttsActive = findViewById(R.id.ttsActive);

        // ttsActive.setOnClickListener(new View.OnClickListener() {
        //
        // @Override
        // public void onClick(final View v) {
        // DragingDialogs.textToSpeachDialog(anchor, dc);
        // }
        // });

        onModeChange = (ImageView) findViewById(R.id.onModeChange);
        onModeChange.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                if (dc == null) {
                    return;
                }

                MyPopupMenu p = new MyPopupMenu(v.getContext(), v);
                p.getMenu()
                 .add(R.string.one_page)
                 .setIcon(R.drawable.my_glyphicons_two_page_one)
                 .setOnMenuItemClickListener(new OnMenuItemClickListener() {

                     @Override
                     public boolean onMenuItemClick(MenuItem item) {
                         closeDialogs();
                         onModeChange.setImageResource(R.drawable.my_glyphicons_two_page_one);
                         AppSP.get().isDouble = false;
                         AppSP.get().isDoubleCoverAlone = false;
                         AppSP.get().isCut = false;
                         AppSP.get().isSmartReflow = false;

                         SettingsManager.getBookSettings().updateFromAppState();
                         SharedBooks.save(SettingsManager.getBookSettings());

                         if (dc.isTextFormat()) {
                             nullAdapter();
                             dc.restartActivity();
                             dc.cleanImageMatrix();
                         } else {
                             TTSEngine.get().stop();
                             dc.cleanImageMatrix();
                             reloadDoc.run();
                             authoFit();
                         }
                         return false;
                     }
                 });
                p.getMenu()
                 .add(R.string.two_pages)
                 .setIcon(R.drawable.my_glyphicons_two_pages_12)
                 .setOnMenuItemClickListener(new OnMenuItemClickListener() {

                     @Override
                     public boolean onMenuItemClick(MenuItem item) {

                         closeDialogs();
                         onModeChange.setImageResource(R.drawable.my_glyphicons_two_pages_12);
                         AppSP.get().isDouble = true;
                         AppSP.get().isCut = false;
                         AppSP.get().isDoubleCoverAlone = false;
                         AppSP.get().isSmartReflow = false;

                         SettingsManager.getBookSettings().updateFromAppState();
                         SharedBooks.save(SettingsManager.getBookSettings());

                         if (dc.isTextFormat()) {
                             nullAdapter();
                             dc.restartActivity();
                             dc.cleanImageMatrix();
                         } else {
                             TTSEngine.get().stop();
                             dc.cleanImageMatrix();
                             reloadDoc.run();
                             authoFit();
                         }
                         return false;
                     }
                 });
                if (!dc.isTextFormat()) {
                    p.getMenu()
                     .add(R.string.two_pages_cover)
                     .setIcon(R.drawable.my_glyphicons_two_pages_23)
                     .setOnMenuItemClickListener(new OnMenuItemClickListener() {

                         @Override
                         public boolean onMenuItemClick(MenuItem item) {

                             closeDialogs();
                             onModeChange.setImageResource(R.drawable.my_glyphicons_two_pages_23);
                             AppSP.get().isDouble = true;
                             AppSP.get().isCut = false;
                             AppSP.get().isDoubleCoverAlone = true;
                             AppSP.get().isSmartReflow = false;
                             SettingsManager.getBookSettings().updateFromAppState();
                             SharedBooks.save(SettingsManager.getBookSettings());

                             if (dc.isTextFormat()) {
                                 nullAdapter();
                                 dc.restartActivity();
                                 dc.cleanImageMatrix();
                             } else {
                                 TTSEngine.get().stop();
                                 dc.cleanImageMatrix();
                                 reloadDoc.run();
                                 authoFit();
                             }
                             return false;
                         }
                     });
                }
                if (!dc.isTextFormat()) {
                    p.getMenu()
                     .add(R.string.half_page)
                     .setIcon(R.drawable.my_glyphicons_page_split)
                     .setOnMenuItemClickListener(new OnMenuItemClickListener() {

                         @Override
                         public boolean onMenuItemClick(MenuItem item) {

                             closeDialogs();
                             onModeChange.setImageResource(R.drawable.my_glyphicons_page_split);
                             AppSP.get().isDouble = false;
                             AppSP.get().isCut = true;
                             AppSP.get().isSmartReflow = false;
                             // AppSP.get().isCrop = false;
                             SettingsManager.getBookSettings().updateFromAppState();
                             SharedBooks.save(SettingsManager.getBookSettings());

                             TTSEngine.get().stop();

                             // onCrop.underline(AppSP.get().isCrop);

                             dc.cleanImageMatrix();
                             reloadDoc.run();
                             authoFit();
                             return false;
                         }
                     });
                }
                if ((AppsConfig.IS_FDROID || AppState.get().isExperimental) && !dc.isTextFormat()) {
                    p.getMenu()
                     .add(getString(R.string.smart_reflow))
                     .setIcon(R.drawable.glyphicons_108_text_resize)
                     .setOnMenuItemClickListener(new OnMenuItemClickListener() {

                         @Override
                         public boolean onMenuItemClick(MenuItem item) {
                             closeDialogs();
                             onModeChange.setImageResource(R.drawable.glyphicons_108_text_resize);
                             AppSP.get().isDouble = false;
                             AppSP.get().isCut = false;
                             AppSP.get().isCrop = false;
                             AppSP.get().isSmartReflow = true;

                             SettingsManager.getBookSettings().updateFromAppState();
                             SharedBooks.save(SettingsManager.getBookSettings());

                             TTSEngine.get().stop();

                             // onCrop.underline(AppSP.get().isCrop);

                             dc.cleanImageMatrix();
                             reloadDoc.run();
                             authoFit();
                             return false;
                         }
                     });
                }
                p.getMenu().add(getString(R.string.rotate)).setOnMenuItemClickListener(new OnMenuItemClickListener() {

                    @Override
                    public boolean onMenuItemClick(MenuItem item) {
                        MenuBuilderM.addRotateMenu(v, null, new Runnable() {

                            @Override
                            public void run() {
                                dc.cleanImageMatrix();
                                reloadDoc.run();
                                authoFit();
                            }
                        }).show();
                        return false;
                    }
                });
                p.show();
                Keyboards.hideNavigation(HorizontalViewActivity.this);

            }
        });

        onCrop = (UnderlineImageView) findViewById(R.id.onCrop);
        onCrop.setVisibility(isTextFomat && !AppSP.get().isCrop ? View.GONE : View.VISIBLE);
        if(AppState.get().isExperimental){
            onCrop.setVisibility(View.VISIBLE);
        }

        onCrop.setOnClickListener(v -> DragingDialogs.dialogCustomCrop(anchor, dc, onCropChange));
        onCrop.setOnLongClickListener(v -> {
            AppSP.get().isCrop = !AppSP.get().isCrop;
            onCropChange.run();
            return true;
        });

        final View bookMenu = findViewById(R.id.bookMenu);
        bookMenu.setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {
                if (dc == null || dc.getCurrentBook() == null) {
                    return;
                }
                ShareDialog.show(HorizontalViewActivity.this, dc.getCurrentBook(), new Runnable() {

                    @Override
                    public void run() {
                        if (dc.getCurrentBook().delete()) {
                            TempHolder.listHash++;
                            AppDB.get().deleteBy(dc.getCurrentBook().getPath());
                            dc.getActivity().finish();
                        }
                    }
                }, dc.getCurentPage(), dc, new Runnable() {

                    @Override
                    public void run() {
                        hideShow();

                    }
                });
                Keyboards.hideNavigation(HorizontalViewActivity.this);
                hideAds();

            }
        });
        modeName.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                bookMenu.performClick();
            }
        });
//        modeName.setOnLongClickListener(new OnLongClickListener() {
//
//            @Override
//            public boolean onLongClick(View v) {
//                dc.onChangeTextSelection();
//                AppState.get().isEditMode = false;
//                hideShow();
//
//                return true;
//            }
//        });
        modeName.setOnLongClickListener(onCloseLongClick);

        findViewById(R.id.bookPref).setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {
                if (dc != null) {
                    DragingDialogs.dialogPreferences(anchor, dc, onRefresh, reloadDoc);
                }
            }
        });

        onClose = findViewById(R.id.bookClose);
        Apps.accessibilityButtonSize(onClose);
        onClose.setVisibility(View.VISIBLE);

        onClose.setOnClickListener(new View.OnClickListener() {

            @Override
            public void onClick(final View v) {
                nullAdapter();
                closeDialogs();
                showInterstitial();
            }

        });

        onClose.setOnLongClickListener(onCloseLongClick);

        findViewById(R.id.editTop2).setVisibility(View.GONE);
        findViewById(R.id.nextTypeBootom).setVisibility(View.GONE);

        lockModelImage = (ImageView) findViewById(R.id.lockUnlock);
        lockModelImage.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                AppSP.get().isLocked = !AppSP.get().isLocked;
                updateLockMode();
            }
        });
        updateLockMode();

        Keyboards.hideNavigationOnCreate(HorizontalViewActivity.this);

        currentSeek.setVisibility(View.GONE);
        maxSeek.setVisibility(View.GONE);
        seekBar.setVisibility(View.INVISIBLE);
        bottomIndicators.setVisibility(View.GONE);

        titleTxt.setText(HorizontalModeController.getTempTitle(this));

        loadinAsyncTask = new CopyAsyncTask() {
            AlertDialog dialog;
            long start = 0;
            private volatile boolean isCancelled = false;

            @Override
            protected void onPreExecute() {

                start = System.currentTimeMillis();
                LOG.bench("h-load-begin "
                        + com.foobnix.android.utils.Apps.getBookPathFromActivity(HorizontalViewActivity.this));

                dialog = Dialogs.loadingBook(HorizontalViewActivity.this, new Runnable() {

                    @Override
                    public void run() {
                        isCancelled = true;
                        // stop in-flight remote reads now: the open task may be
                        // inside a network read holding the global native lock
                        com.foobnix.remote.RemoteSessionFactory.abortSession(
                                com.foobnix.android.utils.Apps
                                        .getBookPathFromActivity(HorizontalViewActivity.this));
                        if (loadinAsyncTask != null) {
                            loadinAsyncTask.cancel(true);
                        }
                        CacheZipUtils.removeFiles(CacheZipUtils.CACHE_BOOK_DIR.listFiles());
                        finish();
                    }
                });

                // remote books: show live cache progress in the loading box
                // (the generic "please wait" spinner gave no feedback while a
                // 200-300MB book fetched the blocks for its first pages)
                com.foobnix.remote.RemoteBookOpener.startLoadingProgress(dialog,
                        com.foobnix.android.utils.Apps.getBookPathFromActivity(HorizontalViewActivity.this));
            }

            @Override
            protected Object doInBackground(Object... params) {
                try {
                    LOG.d("doRotation(this)", AppState.get().orientation, HorizontalViewActivity.this.getRequestedOrientation());
                    try {
                        //Thread.sleep(3000);

                        while (viewPager.getHeight() == 0 && !isCancelled()) {
                            Thread.sleep(250);
                        }
                        int count = 0;
                        if (AppState.get().orientation == ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE || AppState.get().orientation == ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE) {
                            while (viewPager.getHeight() > viewPager.getWidth() && count < 20) {
                                Thread.sleep(250);
                                count++;
                            }
                        } else if (AppState.get().orientation == ActivityInfo.SCREEN_ORIENTATION_PORTRAIT || AppState.get().orientation == ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT) {
                            while (viewPager.getWidth() > viewPager.getHeight() && count < 20) {
                                Thread.sleep(250);
                                count++;
                            }
                        }

                        HorizontalViewActivity.this.runOnUiThread(new Runnable() {

                            @Override
                            public void run() {
                                updateBannnerTop();
                            }
                        });

                    } catch (InterruptedException e) {
                        if (isCancelled()) {
                            return 0;
                        }
                    }
                    if (isCancelled()) {
                        // cancelled while waiting: opening the document now
                        // would leak it (nobody will close it)
                        return 0;
                    }
                    LOG.d("viewPager", viewPager.getHeight() + "x" + viewPager.getWidth());
                    initAsync(viewPager.getWidth(), viewPager.getHeight());
                } catch (MuPdfPasswordException e) {
                    return -1;
                } catch (RuntimeException e) {
                    LOG.e(e);
                    return -2;
                }
                return 0;
            }

            @Override
            protected void onCancelled() {
                try {
                    if (dialog != null) {
                        dialog.dismiss();
                    }
                } catch (Exception e) {
                }
                isCancelled = true;
            }

            ;

            @Override
            protected void onPostExecute(Object result) {
                LOG.bench("h-load-end "
                        + (System.currentTimeMillis() - start) + "ms result=" + result);
                com.foobnix.remote.RemoteTimeline.mark("reader shell ready (horizontal)");
                if (AppsConfig.IS_LOG) {
                    long time = System.currentTimeMillis() - start;
                    float sec = (float) time / 1000;
                    //modeName.setText(modeName.getText() + " (" + String.format("%.1f", sec) + " sec" + ")");
                }
                try {
                    // onClose.setVisibility(View.VISIBLE);
                    LOG.d("RESULT", result);
                    if (dialog != null) {
                        dialog.dismiss();
                    }
                } catch (Exception e) {
                }
                if (isCancelled) {
                    LOG.d("Cancelled");
                    finish();
                    return;
                }
                if ((Integer) result == -2) {
                    final String failedPath = com.foobnix.android.utils.Apps
                            .getBookPathFromActivity(HorizontalViewActivity.this);
                    LOG.remote("open failed (-2): " + failedPath);
                    if (com.foobnix.remote.RemoteBook.isRemotePathLoose(failedPath)) {
                        // a remote book that failed to decode gets a recovery
                        // dialog (retry / download-and-open) instead of a
                        // silent empty reader shell
                        com.foobnix.remote.RemoteBookOpener.offerDownloadFallback(
                                HorizontalViewActivity.this, failedPath, 0, null);
                        return;
                    }
                    Toast.makeText(HorizontalViewActivity.this, R.string.msg_unexpected_error, Toast.LENGTH_SHORT)
                         .show();
                    AppState.get().isEditMode = true;
                    hideShow();
                    onClose.setVisibility(View.VISIBLE);
                    return;
                }
                if ((Integer) result == -1) {
                    final EditText input = new EditText(HorizontalViewActivity.this);
                    input.setSingleLine(true);
                    input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);

                    AlertDialog.Builder dialog = new AlertDialog.Builder(HorizontalViewActivity.this);
                    dialog.setTitle(R.string.enter_password);
                    dialog.setView(input);
                    dialog.setCancelable(false);
                    dialog.setNegativeButton(R.string.cancel, (dialog1, which) -> {
                        dialog1.dismiss();
                        if (dc != null) {
                            dc.onCloseActivityFinal(null);
                        } else {
                            HorizontalViewActivity.this.finish();
                        }
                    });
                    dialog.setPositiveButton(R.string.open_file, new DialogInterface.OnClickListener() {

                        @Override
                        public void onClick(DialogInterface dialog, int which) {
                            final String txt = input.getText().toString();
                            if (TxtUtils.isNotEmpty(txt)) {
                                dialog.dismiss();

                                final Runnable runnable = () -> {
                                    HorizontalViewActivity.this.finish();
                                    getIntent().putExtra(HorizontalModeController.EXTRA_PASSWORD, txt);
                                    startActivity(getIntent());
                                };
                                if (dc != null) {
                                    dc.onCloseActivityFinal(runnable);
                                } else {
                                    runnable.run();
                                }

                            } else {
                                if (dc == null) {
                                    HorizontalViewActivity.this.finish();
                                } else {
                                    dc.onCloseActivityFinal(null);
                                }
                            }
                        }
                    });
                    AlertDialog show = dialog.show();

                } else {

                    currentSeek.setVisibility(View.VISIBLE);
                    maxSeek.setVisibility(View.VISIBLE);
                    seekBar.setVisibility(View.VISIBLE);
                    bottomIndicators.setVisibility(View.VISIBLE);
                    onModeChange.setVisibility(View.VISIBLE);

                    PageImageState.get().isAutoFit = PageImageState.get().needAutoFit;

                    if (ExtUtils.isTextFomat(getIntent())) {
                        PageImageState.get().isAutoFit = true;
                        // moveCenter.setVisibility(View.GONE);
                    } else if (AppState.get().isLockPDF) {
                        // moveCenter.setVisibility(View.VISIBLE);
                        AppSP.get().isLocked = true;
                    }

                    if (ExtUtils.isNoTextLayerForamt(dc.getCurrentBook().getPath())) {
                        TintUtil.setTintImageWithAlpha(textToSpeach, Color.LTGRAY);
                    }
                    if (dc.isTextFormat()) {
                        // TintUtil.setTintImage(lockModelImage, Color.LTGRAY);
                    }

                    loadUI();

                    // AppState.get().isEditMode = false; //remember last
                    if (AppState.get().isEnableAccessibility) {
                        AppState.get().isEditMode = true;
                    }
                    int pageFromUri = dc.getCurentPage();
                    updateUI(pageFromUri);
                    hideShow();

                    Apps.accessibilityText(HorizontalViewActivity.this, getString(R.string.book_is_open), getString(R.string.m_current_page), " " + dc.getCurentPageFirst1());

                    EventBus.getDefault().post(new MessageAutoFit(pageFromUri));
                    seekBar.setOnSeekBarChangeListener(onSeek);
                    showHideInfoToolBar();

                    isInitPosistion = Dips.screenHeight() > Dips.screenWidth();
                    isInitOrientation = AppState.get().orientation;

                    updateIconMode();

                    onCrop.setVisibility(dc.isTextFormat() && !AppSP.get().isCrop ? View.GONE : View.VISIBLE);
                    if(AppState.get().isExperimental){
                        onCrop.setVisibility(View.VISIBLE);
                    }
                    onMove.setVisibility(DocumentController.isEinkOrMode(HorizontalViewActivity.this) && !dc.isTextFormat() ? View.VISIBLE : View.GONE);

                    onCrop.underline(AppSP.get().isCrop);
                    onCrop.invalidate();

                    ttsActive.setDC(dc);
                    ttsActive.addOnDialogRunnable(new Runnable() {

                        @Override
                        public void run() {
                            AppState.get().isEditMode = true;
                            hideShow();
                            DragingDialogs.dialogTextToSpeech(anchor, dc);
                        }
                    });

                    DialogsPlaylist.dispalyPlaylist(HorizontalViewActivity.this, dc);

                    // RecentUpates.updateAll(HorizontalViewActivity.this);
                    if (dc.getPageCount() == 0) {
                        onClose.setVisibility(View.VISIBLE);
                    }

                    HypenPanelHelper.init(parentParent, dc);

                    // remote text book: finish the deferred full layout in
                    // the background — the reader is already visible, pages
                    // appear as the layout completes and the rest of the
                    // book is cached meanwhile
                    if (dc != null && dc.isPendingRemoteLayout()) {
                        startRemoteTextLayout();
                    }

                }

            }



            ;
        };
        loadinAsyncTask.executeOnExecutor(AppsConfig.executorServiceSingle);
        updateIconMode();
        BrightnessHelper.updateOverlay(overlay);

        //
        tinUI();
        LOG.d("INIT end", (float) (System.currentTimeMillis() - crateBegin) / 1000);

        anchor.getViewTreeObserver().addOnGlobalLayoutListener(new OnGlobalLayoutListener() {

            @Override
            public void onGlobalLayout() {

                if (anchor.getX() < 0) {
                    anchor.setX(0);
                }
                if (anchor.getY() < 0) {
                    anchor.setY(0);
                }
            }

        });

    }

    Runnable flippingRunnable = new Runnable() {

        @Override
        public void run() {
            LOG.d("flippingRunnable");
            if (flippingTimer >= AppState.get().flippingInterval) {
                flippingTimer = 0;
                if (dc.getCurentPage() == dc.getPageCount() - 1) {
                    if (AppState.get().isLoopAutoplay) {
                        dc.onGoToPage(1);
                    } else {
                        onFlippingStop(null);
                        return;
                    }
                } else {
                    nextPage();
                }
            }

            flippingTimer += 1;
            flippingIntervalView.setText("{" + (AppState.get().flippingInterval - flippingTimer + 1) + "}");
            flippingIntervalView.setVisibility(AppState.get().isShowToolBar ? View.VISIBLE : View.GONE);
            flippingHandler.postDelayed(flippingRunnable, 1000);

        }
    };

    @Subscribe(threadMode = ThreadMode.MAIN)
    public void updates(NotifyAllFragments notify){
        DialogsPlaylist.dispalyPlaylist(HorizontalViewActivity.this, dc);
    }

    public void showPagesHelper() {
        try {
            BookmarkPanel.showPagesHelper(pageshelper, musicButtonPanel, dc, pagesBookmark, quickBookmark, onRefresh);
        } catch (Exception e) {
            LOG.e(e);
        }

    }

    @Subscribe
    public void showHideTextSelectors(MessagePageXY event) {
        if (event.getType() == MessagePageXY.TYPE_HIDE) {
            anchorX.setVisibility(View.GONE);
            anchorY.setVisibility(View.GONE);

        }
        if (event.getType() == MessagePageXY.TYPE_SHOW) {
            anchorX.setVisibility(View.VISIBLE);
            anchorY.setVisibility(View.VISIBLE);

            float x = event.getX() - anchorX.getWidth();
            float y = event.getY() - anchorX.getHeight() / 2;

            AnchorHelper.setXY(anchorX, x, y);
            AnchorHelper.setXY(anchorY, event.getX1(), event.getY1());

        }

    }

    @Subscribe
    public void onMessegeBrightness(MessegeBrightness msg) {
        BrightnessHelper.onMessegeBrightness(handler, msg, toastBrightnessText, overlay);
    }

    private boolean closeDialogs() {
        if (dc == null) {
            return false;
        }
        return dc.closeDialogs();
    }

    public void hideAds() {
        //adFrame.setTag("");
        //adFrame.setVisibility(View.GONE);
    }

    public void updateIconMode() {
        if (AppSP.get().isDouble) {
            if (AppSP.get().isDoubleCoverAlone) {
                onModeChange.setImageResource(R.drawable.my_glyphicons_two_pages_23);
            } else {
                onModeChange.setImageResource(R.drawable.my_glyphicons_two_pages_12);
            }
        } else if (AppSP.get().isCut) {
            onModeChange.setImageResource(R.drawable.my_glyphicons_page_split);
        } else if (AppSP.get().isSmartReflow) {
            onModeChange.setImageResource(R.drawable.glyphicons_108_text_resize);
        } else {
            onModeChange.setImageResource(R.drawable.my_glyphicons_two_page_one);
        }
    }

    @Override
    protected void attachBaseContext(Context context) {
        super.attachBaseContext(MyContextWrapper.wrap(context));
    }

    public void modeOnePage() {
        onModeChange.setImageResource(R.drawable.my_glyphicons_two_page_one);
        AppSP.get().isDouble = false;
        AppSP.get().isDoubleCoverAlone = false;
        AppSP.get().isCut = false;
        SettingsManager.getBookSettings().updateFromAppState();
        SharedBooks.save(SettingsManager.getBookSettings());

        nullAdapter();
        dc.restartActivity();
    }

    public void updateSeekBarColorAndSize() {

        TintUtil.setTintText(pagesPower, TintUtil.getStatusBarColor());
        TintUtil.setTintText(pagesTime, TintUtil.getStatusBarColor());
        TintUtil.setTintText(pagesCountIndicator, TintUtil.getStatusBarColor());
        TintUtil.setTintText(pannelBookTitle, TintUtil.getStatusBarColor());
        TintUtil.setTintText(flippingIntervalView, TintUtil.getStatusBarColor());

        if (false) {
            GradientDrawable bg = (GradientDrawable) pagesPower.getBackground();
            bg.setStroke(1, TintUtil.getStatusBarColor());
        } else {
            pagesPower.setBackgroundColor(Color.TRANSPARENT);
        }

        pagesPower.setTextSize(AppState.get().statusBarTextSizeEasy);
        pagesTime.setTextSize(AppState.get().statusBarTextSizeEasy);
        pagesTime1.setTextSize(AppState.get().statusBarTextSizeEasy);
        pagesCountIndicator.setTextSize(AppState.get().statusBarTextSizeEasy);
        pannelBookTitle.setTextSize((AppState.get().statusBarTextSizeEasy + 2));
        flippingIntervalView.setTextSize(AppState.get().statusBarTextSizeEasy);

        int
                progressColor =
                AppState.get().isDayNotInvert ? AppState.get().statusBarColorDay : MagicHelper.otherColor(AppState.get().statusBarColorNight, +0.2f);
        progressDraw.updateColor(progressColor);

        progressDraw.getLayoutParams().height = Dips.dpToPx(AppState.get().progressLineHeight);
        progressDraw.requestLayout();

    }

    @Subscribe(threadMode = ThreadMode.MAIN)
    public void onTTSStatus(TtsStatus status) {
        try {
            ttsActive.setVisibility(TxtUtils.visibleIf(!TTSEngine.get().isShutdown()));
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    @Subscribe(threadMode = ThreadMode.MAIN)
    public void onPageNumber(final MessagePageNumber event) {
        try {
            ttsActive.setVisibility(View.VISIBLE);
            dc.onGoToPage(event.getPage() + 1);
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    @Subscribe
    public void onFlippingStart(FlippingStart event) {
        isFlipping = true;
        flippingTimer = 0;
        flippingHandler.removeCallbacks(flippingRunnable);
        flippingHandler.post(flippingRunnable);
        flippingIntervalView.setText("");
        flippingIntervalView.setVisibility(AppState.get().isShowToolBar ? View.VISIBLE : View.GONE);

        if (AppState.get().isEditMode) {
            AppState.get().isEditMode = false;
            hideShow();
        }

        onPageFlip1.setVisibility(View.VISIBLE);
        onPageFlip1.setImageResource(R.drawable.glyphicons_174_pause);
    }

    Runnable updateTimePower = new Runnable() {

        @Override
        public void run() {
            LOG.d("Update time and updateTimePower");
            try {
                if (pagesTime != null) {
                    pagesTime.setText(UiSystemUtils.getSystemTime(HorizontalViewActivity.this));
                    pagesTime1.setText(UiSystemUtils.getSystemTime(HorizontalViewActivity.this));

                    int myLevel = UiSystemUtils.getPowerLevel(HorizontalViewActivity.this);
                    pagesPower.setText(myLevel + "%");
                }
            } catch (Exception e) {
                LOG.e(e);
            }
            LOG.d("Update time and power");
            handlerTimer.postDelayed(updateTimePower, AppState.APP_UPDATE_TIME_IN_UI);

        }
    };

    @Subscribe
    public void onFlippingStop(FlippingStop event) {
        isFlipping = false;
        flippingHandler.removeCallbacks(flippingRunnable);
        flippingHandler.removeCallbacksAndMessages(null);
        flippingIntervalView.setVisibility(View.GONE);
        onPageFlip1.setImageResource(R.drawable.glyphicons_439_video_play_empty);

    }

    public void showHideHistory() {
        linkHistory.setVisibility(!dc.getLinkHistory().isEmpty() ? View.VISIBLE : View.GONE);

    }

    public void showHideInfoToolBar() {

        int isVisible = AppState.get().isShowToolBar ? View.VISIBLE : View.GONE;
        pagesTime.setVisibility(isVisible);
        //pagesTime1.setVisibility(AppState.get().fullScreenMode == AppState.FULL_SCREEN_NORMAL ? View.GONE : View.VISIBLE);

        pagesCountIndicator.setVisibility(isVisible);
        pagesPower.setVisibility(isVisible);
        bottomIndicators.setVisibility(isVisible);

        pannelBookTitle.setVisibility(AppState.get().isShowPanelBookNameBookMode ? View.VISIBLE : View.GONE);

        progressDraw.setVisibility(AppState.get().isShowReadingProgress ? View.VISIBLE : View.GONE);

        if (AppState.get().isShowToolBar) {
            pagesPower.setVisibility(AppState.get().isShowBattery ? View.VISIBLE : View.INVISIBLE);
            pagesTime.setVisibility(AppState.get().isShowTime ? View.VISIBLE : View.INVISIBLE);
        }

        RelativeLayout.LayoutParams layoutParams = (RelativeLayout.LayoutParams) bottomPanel.getLayoutParams();

        if (AppState.get().statusBarPosition == AppState.STATUSBAR_POSITION_TOP) {

            layoutParams.addRule(RelativeLayout.ALIGN_PARENT_BOTTOM, 0);
            layoutParams.addRule(RelativeLayout.ALIGN_PARENT_TOP);
        } else {
            layoutParams.addRule(RelativeLayout.ALIGN_PARENT_TOP, 0);
            layoutParams.addRule(RelativeLayout.ALIGN_PARENT_BOTTOM);
        }

    }

    private void showSearchDialog() {

        if (AppSP.get().isCrop || AppSP.get().isCut) {
            onModeChange.setImageResource(R.drawable.my_glyphicons_two_page_one);
            AppSP.get().isCrop = false;
            AppSP.get().isCut = false;
            AppSP.get().isDouble = false;

            onCrop.underline(AppSP.get().isCrop);
            onCrop.invalidate();
            reloadDoc.run();
        }
        DragingDialogs.dialogSearchText(anchor, dc, "");
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String permissions[], int[] grantResults) {
        Android6.onRequestPermissionsResult(this, requestCode, permissions, grantResults);
    }

    // the shared reader footer is simplified for the vertical-paging panel;
    // this scroll mode still uses the play/TTS/recent/goto-page controls,
    // so bring them back before wiring their listeners
    private void restoreFooterControls() {
        ViewGroup iconRow = findViewById(R.id.footerIconRow);
        if (iconRow == null) {
            return;
        }
        Views.visible(findViewById(R.id.onRecent), true);
        Views.visible(findViewById(R.id.thumbnail), true);
        int insertAt = iconRow.indexOfChild(findViewById(R.id.lockUnlock));
        if (insertAt < 0) {
            insertAt = iconRow.getChildCount();
        }
        int[] fromHiddenRow = { R.id.autoScroll, R.id.textToSpeach };
        for (int id : fromHiddenRow) {
            View v = findViewById(id);
            ViewGroup parent = v == null ? null : (ViewGroup) v.getParent();
            if (v == null || parent == iconRow) {
                continue;
            }
            parent.removeView(v);
            v.setVisibility(View.VISIBLE);
            iconRow.addView(v, Math.min(insertAt++, iconRow.getChildCount()));
        }
    }

    public void updateLockMode() {
        if (AppSP.get().isLocked) {
            lockModelImage.setImageResource(R.drawable.glyphicons_217_lock);
        } else {
            lockModelImage.setImageResource(R.drawable.glyphicons_218_lock_open);
        }
//        if (AppState.get().l) {
//            TintUtil.setTintImageWithAlpha(moveCenter, Color.LTGRAY);
//        } else {
//            TintUtil.setTintImageWithAlpha(moveCenter, Color.WHITE);
//        }

    }

    @Override
    public void onStart() {
        super.onStart();
        // Analytics.onStart(this);
        EventBus.getDefault().register(this);

    }

    @Override
    public void onStop() {
        EventBus.getDefault().unregister(this);
        super.onStop();
        // Analytics.onStop(this);
        if (flippingHandler != null) {
            flippingHandler.removeCallbacksAndMessages(null);
        }

    }

    @Override
    protected void onDestroy() {
        LOG.bench("HV onDestroy");
        com.foobnix.sys.TempHolder.readerActive = false;
        // leaving the reader also leaves the in-page bilingual mode, so the
        // next session starts from the base book
        BilingualSession.exitOnReaderDestroy(this);
        // AI 翻译收尾（竖屏同款，横屏此前漏掉）：面板会话与页面浮层的静态
        // CURRENT 也在这里清——否则退出阅读器后旧 worker 继续翻译（烧配额），
        // 下一本书的 updateUI 还会被旧会话接管，浮层视图整链泄漏
        try {
            com.foobnix.ai.PdfBilingualOverlay.dismissCurrent();
        } catch (Throwable t) {
            LOG.e(t);
        }
        try {
            com.foobnix.ai.TranslateSession.cancelCurrent();
        } catch (Throwable t) {
            LOG.e(t);
        }
        super.onDestroy();

        if (loadinAsyncTask != null) {
            try {
                loadinAsyncTask.cancel(true);
                loadinAsyncTask = null;
            } catch (Exception e) {
                LOG.e(e);
            }
        }
        if (handler != null) {
            handler.removeCallbacksAndMessages(null);
        }
        if (flippingHandler != null) {
            flippingHandler.removeCallbacksAndMessages(null);
        }
        nullAdapter();

        // AppSP.get().isCut = false;
        PageImageState.get().clearResouces();

    }

    public void nullAdapter() {
        if (viewPager != null) {
            try {

                //ImageLoader.getInstance().clearAllTasks();
                //IMG.clearMemoryCache();
                closeDialogs();
                viewPager.setAdapter(null);
            } catch (Exception e) {
                LOG.e(e);
            }
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        ReadingStats.onResume();

        DocumentController.chooseFullScreen(this, AppState.get().fullScreenMode);
        DocumentController.doRotation(this);

        if (clickUtils != null) {
            clickUtils.init();
        }

        if (dc != null) {
            dc.onResume();
        }

        if (dc != null) {
            dc.goToPageByTTS();
        }

        attachBilingual();

        handler.removeCallbacks(closeRunnable);
        handlerTimer.post(updateTimePower);

        if (AppState.get().inactivityTime != -1) {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            LOG.d("FLAG addFlags", "FLAG_KEEP_SCREEN_ON", "add", AppState.get().inactivityTime);

        }

        if (ttsActive != null) {
            ttsActive.setVisibility(TxtUtils.visibleIf(TTSEngine.get().isTempPausing()));
        }

    }

    @Override
    protected void onPause() {
        super.onPause();
        ReadingStats.onPause();
        AppProfile.save(this);
        TempHolder.isSeaching = false;
        TempHolder.isActiveSpeedRead.set(false);
        // Flush the last read position while the document is still alive:
        // covers Home/recents exits and the back path, where the pending
        // debounced save would be cancelled or dropped after recycle.
        try {
            if (dc != null) {
                dc.saveCurrentPageNow();
            }
        } catch (Exception e) {
            LOG.e(e);
        }
        handlerTimer.removeCallbacks(updateTimePower);
        try {
            // pause background AI translation while the reader is not visible
            BilingualSession.pauseAllExcept(null);
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    public synchronized void nextPage() {
        flippingTimer = 0;

        boolean isAnimate = AppState.get().isScrollAnimation;
        long lx = System.currentTimeMillis() - lastClick;
        LOG.d("lastClick", lx);
        if (lx < lastClickMaxTime) {
            isAnimate = false;
        }
        lastClick = System.currentTimeMillis();
        viewPager.setCurrentItem(dc.getCurentPage() + 1, isAnimate);
    }

    Runnable onRefresh = new Runnable() {

        @Override
        public void run() {
            dc.saveCurrentPageAsync();
            updateUI(viewPager.getCurrentItem());
            showHideInfoToolBar();
            updateSeekBarColorAndSize();
            BrightnessHelper.updateOverlay(overlay);
            hideShow();
            TTSEngine.get().stop();
            showPagesHelper();
            ViewBinder.updateBrightness(onBC);

        }
    };

    public synchronized void prevPage() {
        flippingTimer = 0;

        boolean isAnimate = AppState.get().isScrollAnimation;
        if (System.currentTimeMillis() - lastClick < lastClickMaxTime) {
            isAnimate = false;
        }
        lastClick = System.currentTimeMillis();
        viewPager.setCurrentItem(dc.getCurentPage() - 1, isAnimate);
    }

    @Subscribe
    public void onEvent(MessageEvent ev) {

        if (currentScrollState != ViewPager.SCROLL_STATE_IDLE) {
            LOG.d("Skip event");
            return;
        }

        clickUtils.init();
        LOG.d("MessageEvent", ev.getMessage(), ev.getX(), ev.getY());
        if (ev.getMessage().equals(MessageEvent.MESSAGE_CLOSE_BOOK)) {
            showInterstitial();
        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_CLOSE_BOOK_APP)) {
            dc.onCloseActivityFinal(new Runnable() {

                @Override
                public void run() {
                    MainTabs2.closeApp(dc.getActivity());
                }
            });
        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_PERFORM_CLICK)) {
            boolean isOpen = closeDialogs();
            if (isOpen) {
                return;
            }

            int x = (int) ev.getX();
            int y = (int) ev.getY();
            if (clickUtils.isClickRight(x, y)) {
                performHvaTapAction(AppState.get().tapZoneRight);
            } else if (clickUtils.isClickLeft(x, y)) {
                performHvaTapAction(AppState.get().tapZoneLeft);
            } else if (clickUtils.isClickTop(x, y)) {
                performHvaTapAction(AppState.get().tapZoneTop);
            } else if (clickUtils.isClickBottom(x, y)) {
                performHvaTapAction(AppState.get().tapZoneBottom);
            } else {
                LOG.d("Click-center!", x, y);
                handler.removeCallbacks(doShowHideWrapperControllsRunnable);
                handler.postDelayed(doShowHideWrapperControllsRunnable, 250);
                // Toast.makeText(this, "Click", Toast.LENGTH_SHORT).show();
            }
        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_DOUBLE_TAP)) {
            handler.removeCallbacks(doShowHideWrapperControllsRunnable);
            updateLockMode();
            if (AppState.get().doubleClickAction1 == AppState.DOUBLE_CLICK_SHOW_HIDE_UI) {
                doShowHideWrapperControlls();
            } else if (AppState.get().doubleClickAction1 == AppState.DOUBLE_CLICK_CROP) {
                // toggle crop-white-borders, same as long-pressing the crop
                // button (onCropChange)
                AppSP.get().isCrop = !AppSP.get().isCrop;
                onCropChange.run();
            }
            // Toast.makeText(this, "DB", Toast.LENGTH_SHORT).show();
        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_PLAY_PAUSE)) {
            TTSService.playPause(HorizontalViewActivity.this, dc);
        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_SHARE_PAGE)) {

            ExtUtils.sharePage(dc, dc.getCurentPage());

        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_SELECTED_TEXT)) {
            if (dc.isTextFormat() && TxtUtils.isFooterNote(AppState.get().selectedText)) {
                DragingDialogs.dialogFooterNotes(anchor, dc, new Runnable() {

                    @Override
                    public void run() {
                        showHideHistory();
                    }
                });
            } else {

                if (AppState.get().isRememberDictionary) {
                    final String text = AppState.get().selectedText;
                    DictsHelper.runIntent(dc.getActivity(), anchor, text);
                    dc.clearSelectedText();
                } else {
                    DragingDialogs.dialogSelectText(anchor, dc, true, onRefresh);
                }
            }
        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_GOTO_PAGE_BY_LINK)) {
            if (ev.getPage() == -1 && TxtUtils.isNotEmpty(ev.getBody())) {
                AlertDialogs.openUrl(this, ev.getBody());
            } else {
                dc.getLinkHistory().add(dc.getCurentPage() + 1);
                dc.onGoToPage(ev.getPage() + 1);
                showHideHistory();
            }
        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_GOTO_PAGE_SWIPE)) {
            if (ev.getPage() > 0) {
                nextPage();
            } else {
                prevPage();
            }
        } else if (ev.getMessage().equals(MessageEvent.MESSAGE_AUTO_SCROLL)) {
            if (isFlipping) {
                onFlippingStop(null);
            } else {
                onFlippingStart(null);
            }

        }
    }

    private void doShowHideWrapperControlls() {
        AppState.get().isEditMode = !AppState.get().isEditMode;
        hideShow();
    }

    private void performHvaTapAction(int action) {
        if (action == AppState.TAP_DO_NOTHING) {
            return;
        }
        if (action == AppState.TAP_NEXT_PAGE) {
            nextPage();
        } else if (action == AppState.TAP_PREV_PAGE) {
            prevPage();
        } else if (action == AppState.TAP_SHOW_HIDE_UI) {
            doShowHideWrapperControlls();
        } else if (action == AppState.TAP_TOC) {
            try {
                DragingDialogs.dialogShowContent(anchor, dc);
            } catch (Exception e) {
                LOG.e(e);
            }
        } else if (action == AppState.TAP_BOOKMARKS) {
            try {
                DragingDialogs.dialogShowBookmarks(anchor, dc, null);
            } catch (Exception e) {
                LOG.e(e);
            }
        } else if (action == AppState.TAP_NIGHT_MODE) {
            dc.onNightMode();
        }
    }

    /** epub fast path: layout chunks — a small first chunk so the first
     * screen appears quickly, then big chunks until the book ends. */
    private static final int REMOTE_LAYOUT_FIRST_CHUNK = 10;
    private static final int REMOTE_LAYOUT_CHUNK_STEP = 60;

    /** Full-screen cache overlay of the deferred remote layout; removed
     * as soon as the first progressive chunk can render content. */
    private android.widget.FrameLayout remoteOverlay;
    /** Slim top banner shown while the saved position is still being
     * located after content is already visible. */
    private android.widget.TextView remoteLandBanner;
    private boolean remoteChunkSeen;

    /**
     * Deferred layout for a big remote text book: the reader shell is
     * already on screen. epub books lay out in progressive chunks — content
     * appears once the first chapters are cached, then the known page count
     * grows chunk by chunk while the rest of the book is cached in the
     * background. Other text formats (fb2/mobi/txt are parsed whole by the
     * engine) keep the one-shot full layout behind a progress overlay.
     */
    private void startRemoteTextLayout() {
        final String book = com.foobnix.android.utils.Apps.getBookPathFromActivity(this);
        final android.widget.FrameLayout overlay = new android.widget.FrameLayout(this);
        overlay.setBackgroundColor(0xFF171717);
        final android.widget.TextView tv = new android.widget.TextView(this);
        tv.setGravity(android.view.Gravity.CENTER);
        tv.setTextColor(0xFFFFFFFF);
        tv.setTextSize(16f);
        tv.setPadding(Dips.dpToPx(24), 0, Dips.dpToPx(24), 0);
        overlay.addView(tv, new android.widget.FrameLayout.LayoutParams(
                android.widget.FrameLayout.LayoutParams.MATCH_PARENT,
                android.widget.FrameLayout.LayoutParams.MATCH_PARENT));
        // round 12: escape hatch for variants the probe could not predict
        // (no-dimension scan epubs, very slow one-shot layouts): the user
        // can switch to a full download instead of waiting blind
        final android.widget.Button dlBtn = new android.widget.Button(this);
        dlBtn.setText(R.string.remote_overlay_download_btn);
        dlBtn.setVisibility(android.view.View.GONE);
        android.widget.FrameLayout.LayoutParams dlLp = new android.widget.FrameLayout.LayoutParams(
                android.view.ViewGroup.LayoutParams.WRAP_CONTENT,
                android.view.ViewGroup.LayoutParams.WRAP_CONTENT,
                android.view.Gravity.BOTTOM | android.view.Gravity.CENTER_HORIZONTAL);
        dlLp.bottomMargin = Dips.dpToPx(48);
        overlay.addView(dlBtn, dlLp);
        dlBtn.setOnClickListener(v -> {
            dlBtn.setEnabled(false);
            LOG.remote("overlay: slow layout, user chose full download: " + book);
            com.foobnix.remote.RemoteBookOpener.fetchToCache(HorizontalViewActivity.this, book, 0,
                    target -> {
                        ExtUtils.openFile(HorizontalViewActivity.this,
                                com.foobnix.ui2.AppDB.get().getOrCreate(target.getPath()));
                        finish();
                    });
        });
        // the overlay covers exactly the window in which no content can
        // be drawn yet: the whole one-shot layout for fb2/mobi/txt, and
        // for epub only the first layout chunk (with deferred images
        // that is the text part alone — seconds even for a huge scan
        // book). After it the reader is visible and the saved position
        // is located behind a slim banner.
        addContentView(overlay, new android.view.ViewGroup.LayoutParams(
                android.view.ViewGroup.LayoutParams.MATCH_PARENT,
                android.view.ViewGroup.LayoutParams.MATCH_PARENT));
        remoteOverlay = overlay;
        final android.os.Handler ui = new android.os.Handler(android.os.Looper.getMainLooper());
        final long t0 = android.os.SystemClock.elapsedRealtime();
        final Runnable tick = new Runnable() {
            @Override public void run() {
                if (overlay.getParent() == null) {
                    return; // done (or never added): the poller stops itself
                }
                try {
                    final int pct = com.foobnix.remote.BlockCacheStore.cachedPercent(book);
                    final long sec = (android.os.SystemClock.elapsedRealtime() - t0) / 1000;
                    String text;
                    if (pct >= 0) {
                        final long size = com.foobnix.remote.BlockCacheStore.peekSize(book);
                        text = size > 0
                                ? getString(R.string.remote_open_progress, pct,
                                        com.foobnix.remote.RemoteBookOpener.fmtMB(size * pct / 100),
                                        com.foobnix.remote.RemoteBookOpener.fmtMB(size))
                                : getString(R.string.remote_open_progress_nosize, pct);
                    } else {
                        text = getString(R.string.remote_open_waiting, sec);
                    }
                    if (pct >= 3) {
                        final long eta = sec * (100 - pct) / pct;
                        text += "\n" + getString(R.string.remote_open_eta,
                                String.format(java.util.Locale.US, "%d:%02d", eta / 60, eta % 60));
                    }
                    if (sec > 30) {
                        text += "\n" + getString(R.string.remote_loading_slow);
                    }
                    tv.setText(text);
                    if (sec >= 20 && dc != null && !dc.isRemoteLanded()
                            && dlBtn.getVisibility() != android.view.View.VISIBLE) {
                        dlBtn.setVisibility(android.view.View.VISIBLE);
                    }
                } catch (Throwable t) {
                    LOG.e(t);
                }
                ui.postDelayed(this, 600);
            }
        };
        ui.postDelayed(tick, 600);
        new CopyAsyncTask() {
            @Override protected Object doInBackground(Object... params) {
                try {
                    if (dc == null) {
                        return 0;
                    }
                    if (!dc.isRemoteProgressive()) {
                        return dc.runRemoteTextLayout();
                    }
                    // epub: chunked layout — the global native lock is held
                    // only per chunk, so page renders (and the back key)
                    // stay responsive between chunks
                    dc.beginRemoteLayout();
                    int upto = REMOTE_LAYOUT_FIRST_CHUNK;
                    int total = 0;
                    int guard = 0;
                    while (!isFinishing() && guard++ < 2000) {
                        final long chunkT0 = android.os.SystemClock.elapsedRealtime();
                        final int n = dc.runRemoteLayoutChunk(upto);
                        LOG.bench("remote-layout-chunk upto=" + upto + " n=" + n
                                + " " + (android.os.SystemClock.elapsedRealtime() - chunkT0) + "ms");
                        if (n <= 0) {
                            break;
                        }
                        total = n;
                        final boolean last = n < upto;
                        ui.post(new Runnable() {
                            @Override public void run() {
                                applyRemoteChunk(n, last);
                            }
                        });
                        if (last) {
                            break; // book end reached
                        }
                        upto = total + REMOTE_LAYOUT_CHUNK_STEP;
                        // yield the native lock to anyone waiting (page
                        // renders have priority over the layout loop)
                        try {
                            int yield = 0;
                            while (TempHolder.lock.hasQueuedThreads() && yield++ < 50) {
                                Thread.sleep(100);
                            }
                        } catch (InterruptedException e) {
                            break;
                        }
                    }
                    return total;
                } catch (Throwable t) {
                    LOG.e(t);
                    return 0;
                }
            }

            @Override protected void onPostExecute(Object o) {
                ui.removeCallbacks(tick);
                removeRemoteOverlay();
                hideRemoteLocateBanner();
                LOG.bench("remote-layout-end " + book
                        + " total=" + o + " overlay "
                        + (android.os.SystemClock.elapsedRealtime() - t0) + "ms");
                com.foobnix.remote.RemoteTimeline.mark("deferred layout done, content shown");
                if (dc == null) {
                    return;
                }
                if (isFinishing()) {
                    // the user backed out during the layout: the native lock
                    // is free again, so the codec can be closed without
                    // blocking the UI (onFinishActivity deferred it here)
                    dc.onCloseActivityFinal(null);
                    dc.closeActivity();
                    return;
                }
                final int total = o instanceof Integer ? (Integer) o : 0;
                // deferred remote opens start with a provisional page count of
                // 1, so the old pagesCount==0 guard never fired and a failed
                // layout stayed a silent black overlay forever
                if (total <= 0 && dc.getPagesCount() <= 1) {
                    // layout failed (network / engine error): recovery panel
                    // instead of a silently empty shell
                    LOG.remote("remote layout produced no pages, showing recovery: " + book);
                    showLayoutFailure(overlay, tv, ui, tick, book);
                    return;
                }
                if (dc.isRemoteProgressive()) {
                    // final safety apply (covers a loop aborted before the
                    // "last" chunk was posted); no-op when already applied
                    if (total > 0) {
                        applyRemoteChunk(total, true);
                    }
                    return;
                }
                dc.applyRemoteTextLayout(total);
                if (pagerAdapter != null) {
                    pagerAdapter.notifyDataSetChanged();
                }
                viewPager.setCurrentItem(dc.getCurentPage(), false);
                updateUI(dc.getCurrentPage());
            }
        }.executeOnExecutor(CopyAsyncTask.THREAD_POOL_EXECUTOR);
    }

    /** Layout task failed (network / engine error): turn the overlay into
     * a recovery panel — retry the online layout or switch to a full
     * download — instead of silently showing an empty reader shell. */
    private void showLayoutFailure(final android.widget.FrameLayout overlay,
                                   final android.widget.TextView tv,
                                   final android.os.Handler ui, final Runnable tick,
                                   final String book) {
        LOG.remote("remote layout failed, offering retry/download: " + book);
        ui.removeCallbacks(tick);
        tv.setText(R.string.remote_layout_failed);
        if (overlay.getParent() == null) {
            addContentView(overlay, new android.view.ViewGroup.LayoutParams(
                    android.view.ViewGroup.LayoutParams.MATCH_PARENT,
                    android.view.ViewGroup.LayoutParams.MATCH_PARENT));
        }
        android.widget.Button retry = new android.widget.Button(this);
        retry.setText(R.string.remote_retry);
        retry.setOnClickListener(v -> {
            try {
                ((android.view.ViewGroup) overlay.getParent()).removeView(overlay);
            } catch (Throwable ignore) {
            }
            startRemoteTextLayout();
        });
        android.widget.Button dl = new android.widget.Button(this);
        dl.setText(R.string.remote_download_and_open);
        dl.setOnClickListener(v -> {
            dl.setEnabled(false);
            com.foobnix.remote.RemoteBookOpener.fetchToCache(HorizontalViewActivity.this, book, 0,
                    target -> {
                        ExtUtils.openFile(HorizontalViewActivity.this,
                                com.foobnix.ui2.AppDB.get().getOrCreate(target.getPath()));
                        finish();
                    });
        });
        android.widget.LinearLayout box = new android.widget.LinearLayout(this);
        box.setOrientation(android.widget.LinearLayout.HORIZONTAL);
        box.setGravity(android.view.Gravity.CENTER);
        box.addView(retry);
        box.addView(dl);
        android.widget.FrameLayout.LayoutParams lp = new android.widget.FrameLayout.LayoutParams(
                android.view.ViewGroup.LayoutParams.WRAP_CONTENT,
                android.view.ViewGroup.LayoutParams.WRAP_CONTENT,
                android.view.Gravity.BOTTOM | android.view.Gravity.CENTER_HORIZONTAL);
        lp.bottomMargin = Dips.dpToPx(48);
        overlay.addView(box, lp);
    }

    /** Applies one progressive layout chunk on the UI thread (epub fast
     * path): grows the known page count and, on the first chunk covering the
     * landing page, shows content and jumps the pager. */
    private void applyRemoteChunk(final int count, final boolean last) {
        if (dc == null || isFinishing()) {
            return;
        }
        try {
            if (!remoteChunkSeen) {
                // first chunk is in: content can render, hand the screen
                // back to the reader (the saved position is still being
                // located in the background)
                remoteChunkSeen = true;
                removeRemoteOverlay();
            }
            final boolean justLanded = dc.applyRemoteLayoutResult(count, last);
            if (pagerAdapter != null) {
                pagerAdapter.notifyDataSetChanged();
            }
            if (dc.getPendingRestorePercent() > 0f && !dc.isRemoteLanded()) {
                showRemoteLocateBanner();
            } else {
                hideRemoteLocateBanner();
            }
            if (justLanded || last) {
                viewPager.setCurrentItem(dc.getCurentPage(), false);
            }
            updateUI(dc.getCurrentPage());
        } catch (Throwable t) {
            LOG.e(t);
        }
    }

    private void removeRemoteOverlay() {
        try {
            if (remoteOverlay != null && remoteOverlay.getParent() != null) {
                ((android.view.ViewGroup) remoteOverlay.getParent()).removeView(remoteOverlay);
            }
        } catch (Throwable t) {
            LOG.e(t);
        }
    }

    private void showRemoteLocateBanner() {
        if (remoteLandBanner != null || isFinishing()) {
            return;
        }
        try {
            final android.widget.TextView tv = new android.widget.TextView(this);
            tv.setText(R.string.remote_locating_position);
            tv.setTextColor(0xFFFFFFFF);
            tv.setTextSize(13f);
            tv.setBackgroundColor(0xCC2B2B2B);
            tv.setPadding(Dips.dpToPx(16), Dips.dpToPx(6), Dips.dpToPx(16), Dips.dpToPx(6));
            final android.widget.FrameLayout wrap = new android.widget.FrameLayout(this);
            wrap.addView(tv, new android.widget.FrameLayout.LayoutParams(
                    android.widget.FrameLayout.LayoutParams.WRAP_CONTENT,
                    android.widget.FrameLayout.LayoutParams.WRAP_CONTENT));
            final android.widget.FrameLayout.LayoutParams lp = new android.widget.FrameLayout.LayoutParams(
                    android.widget.FrameLayout.LayoutParams.WRAP_CONTENT,
                    android.widget.FrameLayout.LayoutParams.WRAP_CONTENT,
                    android.view.Gravity.TOP | android.view.Gravity.CENTER_HORIZONTAL);
            lp.topMargin = Dips.dpToPx(64);
            addContentView(wrap, lp);
            remoteLandBanner = tv;
        } catch (Throwable t) {
            LOG.e(t);
        }
    }

    private void hideRemoteLocateBanner() {
        try {
            if (remoteLandBanner != null && remoteLandBanner.getParent() != null
                    && remoteLandBanner.getParent().getParent() instanceof android.view.ViewGroup) {
                ((android.view.ViewGroup) remoteLandBanner.getParent().getParent())
                        .removeView((android.view.View) remoteLandBanner.getParent());
            }
            remoteLandBanner = null;
        } catch (Throwable t) {
            LOG.e(t);
        }
    }

    public void initAsync(int w, int h) {
        readerWidth = w;
        readerHeight = h;
        dc = createController(w, h);
        // dc.init(this);
        dc.initAnchor(anchor);

        // the book is set inside the controller constructor above; apply the
        // AI-translate gate now that the format is known (initAsync runs on a
        // background thread, so hop back to the UI thread for the view update).
        // PRO feature: locked/fdroid builds grey the AI-translate button too.
        final boolean aiTranslateSupported = com.foobnix.pdf.info.AppsConfig.isProFeaturesEnabled()
                && AiTranslator.isSupportedFormat(
                dc.getCurrentBook() == null ? null : dc.getCurrentBook().getPath());
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                final ImageView onTextReplacement = findViewById(R.id.onTextReplacement);
                if (onTextReplacement != null) {
                    onTextReplacement.setEnabled(aiTranslateSupported);
                    onTextReplacement.setAlpha(aiTranslateSupported ? 1f : 0.3f);
                }
            }
        });
        attachBilingual();
    }

    private HorizontalModeController createController(int w, int h) {
        return new HorizontalModeController(this, w, h) {
            @Override
            public void onGoToPageImpl(int page) {
                updateUI(page);
                EventBus.getDefault().post(new InvalidateMessage());
            }

            @Override
            public void notifyAdapterDataChanged() {
            }

            @Override
            public void showInterstialAndClose() {
                showInterstitial();
            }

        };
    }

    /** AI in-page bilingual: (re)attach the per-book session when the mode is on for this book. */
    private void attachBilingual() {
        BilingualSession.attachForController(this, dc);
    }

    /** Feed the current page to the active bilingual session (cheap when idle). */
    private void feedBilingualView() {
        BilingualSession.feedForController(dc);
        TranslateSession.feedForController(dc);
    }

    @Override
    public void setBilingualHint(String text) {
        if (aiTranHint == null) {
            return;
        }
        if (TxtUtils.isEmpty(text)) {
            aiTranHint.setVisibility(View.GONE);
        } else {
            aiTranHint.setText(text);
            aiTranHint.setVisibility(View.VISIBLE);
        }
    }

    /**
     * Silent in-place re-open of the (rebuilt) bilingual book: reuses the same
     * Activity, recreates the controller/adapter on the new file and re-lands
     * on the same content via the paragraph anchor, so no full restart / loading
     * dialog / page jump flashes. Falls back to a classic restart on any error.
     */
    public void reloadBilingualInPlace() {
        if (dc == null || viewPager == null) {
            return;
        }
        if (!bilingualReloading.compareAndSet(false, true)) {
            return;
        }
        final int page0 = dc.getCurentPageFirst1() - 1;
        final String anchorMd5 = BilingualSession.anchorOf(
                dc.getCurrentBook() == null ? null : dc.getCurrentBook().getPath());
        try {
            dc.saveCurrentPageNow();
        } catch (Throwable t) {
            LOG.e(t);
        }
        final int w = readerWidth > 0 ? readerWidth : viewPager.getWidth();
        final int h = readerHeight > 0 ? readerHeight : viewPager.getHeight();
        AppsConfig.executorServiceSingle.execute(new Runnable() {
            @Override
            public void run() {
                try {
                    LOG.bench("BilingualReload start page0=" + page0 + " anchor=" + anchorMd5);
                    ImageExtractor.clearCodeDocument();
                    IMG.clearMemoryCache();
                    LibreraAppGlideModule.clearBitmapCache();
                    final HorizontalModeController newDc = createController(w, h);
                    final int anchorPage = BilingualSession.locateAnchorPage(newDc, anchorMd5, page0);
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            try {
                                // if the user moved away while the new document
                                // was being built, don't yank them back to the
                                // old anchor page
                                final int pageNow = dc.getCurentPage();
                                dc = newDc;
                                LOG.bench("BilingualReload ui-swap pageNow=" + pageNow
                                        + " anchorPage=" + anchorPage);
                                dc.initAnchor(anchor);
                                viewPager.removeOnPageChangeListener(onViewPagerChangeListener);
                                nullAdapter();
                                createAdapter();
                                loadUI();
                                int target;
                                if (pageNow == page0 && anchorPage >= 0) {
                                    target = anchorPage;
                                } else {
                                    target = dc.getCurentPage();
                                }
                                if (viewPager.getCurrentItem() != target) {
                                    viewPager.setCurrentItem(target, false);
                                }
                                dc.setCurrentPage(target);
                                PageImageState.currentPage = target;
                                updateUI(target);
                                attachBilingual();
                                feedBilingualView();
                                LOG.bench("BilingualReload done page=" + target
                                        + " anchorPage=" + anchorPage + " pageNow=" + pageNow);
                            } catch (Throwable t) {
                                LOG.e(t);
                                fallbackRestart();
                            } finally {
                                bilingualReloading.set(false);
                            }
                        }
                    });
                } catch (Throwable t) {
                    LOG.e(t);
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            bilingualReloading.set(false);
                            fallbackRestart();
                        }
                    });
                }
            }
        });
    }

    private void fallbackRestart() {
        try {
            if (dc != null) {
                // programmatic bilingual restart: keep the mode on
                BilingualSession.suppressExitOnDestroy = true;
                dc.restartActivity();
            }
        } catch (Throwable t) {
            LOG.e(t);
            // 重启失败必须复位标志：否则下一次真实退出会误消费它，
            // 双语会话不停止、旧 Activity 的 DocumentController 泄漏
            BilingualSession.suppressExitOnDestroy = false;
        }
    }

    public void updateUI(int page) {
        if (dc == null || viewPager == null || viewPager.getAdapter() == null) {
            return;
        }

        if (page <= viewPager.getAdapter().getCount() - 1) {
            viewPager.setCurrentItem(page, false);
        }

        Info info = OutlineHelper.getForamtingInfo(dc, false);
        maxSeek.setText(info.textPage);
        currentSeek.setText(info.textMax);
        pagesCountIndicator.setText(info.chText);

        currentSeek.setContentDescription(dc.getString(R.string.m_current_page) + " " + info.textMax);
        maxSeek.setContentDescription(dc.getString(R.string.m_total_pages) + " " + info.textPage);

        seekBar.setProgress(page);
        if (dc != null) {
            dc.currentPage = page;
        }

        pagesTime.setText(UiSystemUtils.getSystemTime(this));
        //pagesTime1.setText(UiSystemUtils.getSystemTime(this));

        int myLevel = UiSystemUtils.getPowerLevel(this);
        pagesPower.setText(myLevel + "%");
        if (myLevel == -1) {
            pagesPower.setVisibility(View.GONE);
        }
        if (TxtUtils.isNotEmpty(dc.getCurrentChapter())) {
            chapterView.setText(dc.getCurrentChapter());
            chapterView.setVisibility(View.VISIBLE);
        } else {
            chapterView.setVisibility(View.GONE);
        }

        LOG.d("_PAGE", "Update UI", page);
        dc.saveCurrentPage();

        if (dc.floatingBookmark != null) {
            dc.floatingBookmark.p = dc.getPercentage();
            floatingBookmarkTextView.setText("{" + dc.getCurentPageFirst1() + "}");
            floatingBookmarkTextView.setVisibility(View.VISIBLE);

            BookmarksData.get().add(dc.floatingBookmark);
            showPagesHelper();
        } else {
            floatingBookmarkTextView.setVisibility(View.GONE);
        }

        applyRTL();

    }

    public void loadUI() {
        titleTxt.setText(dc.getTitle());
        pannelBookTitle.setText(dc.getTitle());
        createAdapter();

        // loadUI() runs again on every reload (theme/contrast/settings):
        // without the remove the same listener instance is stacked and each
        // page turn fires updateUI/saveCurrentPage/floating-bookmark-add N
        // times (side effects multiplied per reload).
        viewPager.removeOnPageChangeListener(onViewPagerChangeListener);
        viewPager.addOnPageChangeListener(onViewPagerChangeListener);
        viewPager.setCurrentItem(dc.getCurentPage(), false);

        seekBar.setMax(dc.getPageCount() - 1);
        seekBar.setProgress(dc.getCurentPage());

        bottomIndicators.setOnTouchListener(new HorizontallSeekTouchEventListener(onSeek, dc.getPageCount(), false));
        progressDraw.setOnTouchListener(new HorizontallSeekTouchEventListener(onSeek, dc.getPageCount(), false));
        bottomIndicators.setOnClickListener(new OnClickListener() {

            @Override
            public void onClick(View v) {
                if (AppState.get().tapZoneBottom == AppState.TAP_DO_NOTHING) {
                    // do nothing
                } else if (AppState.get().tapZoneBottom == AppState.TAP_NEXT_PAGE) {
                    nextPage();
                } else if (AppState.get().tapZoneBottom == AppState.TAP_PREV_PAGE) {
                    prevPage();
                }

            }
        });

        updateLockMode();

        onViewPagerChangeListener.onPageSelected(dc.getCurentPage());

        progressDraw.updatePageCount(dc.getPageCount());

        if (!com.foobnix.remote.RemoteBook.isRemotePathLoose(
                com.foobnix.android.utils.Apps.getBookPathFromActivity(this))) {
            dc.getOutline(result -> {
                onClose.setVisibility(View.VISIBLE);
                progressDraw.updateDivs(result);
                updateUI(dc.getCurrentPage());
                showPagesHelper();
                return false;
            }, false);
        } else {
            // remote books: the outline preload walks the outline tree over
            // the network (this file's damaged outline repairs by fetching
            // scattered objects) — it must not sit on the open path. The TOC
            // panel loads it on demand instead.
            LOG.remote("outline preload deferred to TOC open: "
                    + com.foobnix.android.utils.Apps.getBookPathFromActivity(this));
        }

        showHelp();
        tinUI();

    }

    public void showHelp() {
        if (AppSP.get().isFirstTimeHorizontal) {
            handler.postDelayed(new Runnable() {

                @Override
                public void run() {
                    AppSP.get().isFirstTimeHorizontal = false;
                    AppState.get().isEditMode = true;
                    hideShow();
                    Views.showHelpToast(lockModelImage);

                }
            }, 1000);
        }

    }

    private void tinUI() {
        TxtUtils.updateAllLinks(parentParent);
        TintUtil.setTintBgSimple(actionBar, AppState.get().transparencyUI);
        TintUtil.setTintBgSimple(bottomBar, AppState.get().transparencyUI);
        TintUtil.setStatusBarColor(this);
        // TintUtil.setBackgroundFillColorBottomRight(ttsActive,
        // ColorUtils.setAlphaComponent(TintUtil.color, 230));

    }

    // @Override
    @Override
    public void onConfigurationChanged(final Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        TempHolder.isActiveSpeedRead.set(false);
        clickUtils.init();
        if (isInitPosistion == null) {
            return;
        }
        handler.removeCallbacksAndMessages(null);

        final boolean currentPosistion = Dips.screenHeight() > Dips.screenWidth();
        if (ExtUtils.isTextFomat(getIntent()) && isInitOrientation == AppState.get().orientation) {

            if (rotatoinDialog != null) {
                try {
                    rotatoinDialog.dismiss();
                } catch (Exception e) {
                    LOG.e(e);
                }
            }

            if (isInitPosistion != currentPosistion) {
                AlertDialog.Builder dialog = new AlertDialog.Builder(this);
                dialog.setCancelable(false);
                dialog.setMessage(R.string.apply_a_new_screen_orientation_);
                dialog.setPositiveButton(R.string.yes, new AlertDialog.OnClickListener() {

                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        onRotateScreen();
                        isInitPosistion = currentPosistion;
                    }
                });
                rotatoinDialog = dialog.show();
                rotatoinDialog.getWindow().setLayout((int) (Dips.screenMinWH() * 0.8f), LayoutParams.WRAP_CONTENT);
            }
        } else {
            Keyboards.hideNavigationOnCreate(this);
            dc.udpateImageSize(dc.isTextFormat(), viewPager.getWidth(), viewPager.getHeight());
            onRotateScreen();
        }

        isInitOrientation = AppState.get().orientation;

    }

    public void authoFit() {
        if (handler == null) {
            return;
        }
        handler.postDelayed(new Runnable() {

            @Override
            public void run() {
                PageImageState.get().isAutoFit = true;
                if (dc != null) {
                    dc.cleanImageMatrix();
                }
                EventBus.getDefault().post(new MessageAutoFit(viewPager.getCurrentItem()));
            }
        }, 50);
    }

    @Override
    public View onCreateView(View parent, String name, Context context, AttributeSet attrs) {
        return super.onCreateView(parent, name, context, attrs);
    }

    public View.OnClickListener onBookmarks = new View.OnClickListener() {

        @Override
        public void onClick(final View v) {
            DragingDialogs.dialogShowBookmarks(anchor, dc, new Runnable() {

                @Override
                public void run() {
                    showHideHistory();
                    showPagesHelper();
                    updateUI(dc.getCurrentPage());
                }
            });
        }
    };

    public void onRotateScreen() {
        //activateAds();

        AppProfile.save(this);
        if (ExtUtils.isTextFomat(getIntent())) {
            nullAdapter();
            dc.restartActivity();
        } else {
            if (viewPager != null) {
                authoFit();
            }
        }
    }

    public void createAdapter() {
        LOG.d("createAdapter");
        nullAdapter();
        pagerAdapter = null;
        pagerAdapter = new UpdatableFragmentPagerAdapter(getSupportFragmentManager()) {

            // live count: the deferred remote layout grows the page count in
            // progressive chunks AFTER the adapter was created — the captured
            // int froze the pager at the provisional count (1 page, no
            // swiping). For books whose count never changes this is the same
            // value the capture produced.
            @Override
            public int getCount() {
                return dc == null ? 0 : dc.getPageCount();
            }

            @Override
            public Fragment getItem(final int position) {
                final ImagePageFragment imageFragment = new ImagePageFragment();

                final Bundle b = new Bundle();
                b.putInt(ImagePageFragment.POS, position);
                b.putBoolean(ImagePageFragment.IS_TEXTFORMAT, dc.isTextFormat());
                b.putString(ImagePageFragment.PAGE_PATH, dc.getPageUrl(position).toString());

                imageFragment.setArguments(b);
                return imageFragment;
            }

            @Override
            public Parcelable saveState() {
                try {
                    return super.saveState();
                } catch (Exception e) {
                    Toast.makeText(HorizontalViewActivity.this, R.string.msg_unexpected_error, Toast.LENGTH_LONG)
                         .show();
                    LOG.e(e);
                    return null;
                }
            }

            @Override
            public void restoreState(Parcelable arg0, ClassLoader arg1) {
                try {
                    super.restoreState(arg0, arg1);
                } catch (Exception e) {
                    Toast.makeText(HorizontalViewActivity.this, R.string.msg_unexpected_error, Toast.LENGTH_LONG)
                         .show();
                    LOG.e(e);
                }
            }

        };
        int pagesInMemory = AppState.get().pagesInMemory;
        if (pagesInMemory == 1 || pagesInMemory == 0) {
            pagesInMemory = 0;
        } else if (pagesInMemory == 3) {
            pagesInMemory = 1;
        } else if (pagesInMemory == 5) {
            pagesInMemory = 2;
        } else {
            pagesInMemory = 1;
        }
        viewPager.setOffscreenPageLimit(pagesInMemory);
        LOG.d("setOffscreenPageLimit", pagesInMemory);
        viewPager.setAdapter(pagerAdapter);
        viewPager.setSaveEnabled(false);
        viewPager.setSaveFromParentEnabled(false);

    }

    @Override
    public void onRewardLoaded() {
        super.onRewardLoaded();
        ViewBinder.hideShowRewardButton(this, showRewardVideo);
    }

    public void hideShow() {
        hideShow(true);
    }

    public void updateBannnerTop() {
        try {
            //((RelativeLayout.LayoutParams) adFrame.getLayoutParams()).topMargin = actionBar.getHeight() + Dips.dpToPx(24);
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    public void hideShow(boolean animated) {
        if (AppState.get().isEnableAccessibility) {
            //animated = false;
            //AppState.get().isEditMode = true;
            ttsFixPosition();
        }
        ViewBinder.hideShowRewardButton(this, showRewardVideo);

        updateBannnerTop();
        showPagesHelper();

        if (prev == AppState.get().isEditMode) {
            return;
        }
        prev = AppState.get().isEditMode;

        if (AppsConfig.IS_LOG && animated) {
            modeName.setText(R.string.mode_horizontally);
        }

        if (!animated || AppState.get().appTheme == AppState.THEME_INK) {
            actionBar.setVisibility(AppState.get().isEditMode ? View.VISIBLE : View.GONE);
            bottomBar.setVisibility(AppState.get().isEditMode ? View.VISIBLE : View.GONE);
            //adFrame.setVisibility(AppState.get().isEditMode ? View.VISIBLE : View.GONE);

            DocumentController.chooseFullScreen(this, AppState.get().fullScreenMode);
            ttsFixPosition();
            return;
        }

        final TranslateAnimation hideActionBar = new TranslateAnimation(0, 0, 0, -actionBar.getHeight());
        final TranslateAnimation hideBottomBar = new TranslateAnimation(0, 0, 0, bottomBar.getHeight());

        final TranslateAnimation showActoinBar = new TranslateAnimation(0, 0, -actionBar.getHeight(), 0);
        final TranslateAnimation showBottomBar = new TranslateAnimation(0, 0, bottomBar.getHeight(), 0);

        updateAnimation(hideActionBar);
        updateAnimation(hideBottomBar);

        updateAnimation(showActoinBar);
        updateAnimation(showBottomBar);

        if (AppState.get().isEditMode) {

            DocumentController.turnOnButtons(this);

            actionBar.startAnimation(showActoinBar);
            bottomBar.startAnimation(showBottomBar);

            showBottomBar.setAnimationListener(new AnimationListener() {

                @Override
                public void onAnimationStart(final Animation animation) {
                }

                @Override
                public void onAnimationRepeat(final Animation animation) {
                }

                @Override
                public void onAnimationEnd(final Animation animation) {
                    try {
                        actionBar.setVisibility(View.VISIBLE);
                        bottomBar.setVisibility(View.VISIBLE);
                        //adFrame.setVisibility(View.VISIBLE);
                        ///adFrame.setTag(null);

                        Keyboards.invalidateEink(parentParent);

                        ttsFixPosition();
                    } catch (Exception e) {
                        LOG.e(e);
                    }

                }
            });

        } else {
            DocumentController.turnOffButtons(this);

            actionBar.startAnimation(hideActionBar);
            bottomBar.startAnimation(hideBottomBar);

            hideBottomBar.setAnimationListener(new AnimationListener() {

                @Override
                public void onAnimationStart(final Animation animation) {
                }

                @Override
                public void onAnimationRepeat(final Animation animation) {
                }

                @Override
                public void onAnimationEnd(final Animation animation) {
                    try {
                        actionBar.setVisibility(View.GONE);
                        bottomBar.setVisibility(View.GONE);
                        //adFrame.setVisibility(View.GONE);

                        Keyboards.invalidateEink(parentParent);

                        ttsFixPosition();
                    } catch (Exception e) {
                        LOG.e(e);
                    }
                }

            });

        }

        if (pagerAdapter != null) {
            DocumentController.chooseFullScreen(this, AppState.get().fullScreenMode);
            pagerAdapter.notifyDataSetChanged();
        }

        ViewBinder.updateBrightness(onBC);

    }

    public void applyRTL() {

        // updateUI(dc.getCurrentPage());

        LOG.d("isRTL", "AppSP.isRTL", AppSP.get().isRTL);
        if (AppSP.get().isRTL) {
            seekBar.setRotation(180);
            modeName.setText(AppState.get().nameHorizontalMode + " RTL");
        } else {
            seekBar.setRotation(0);
            modeName.setText(AppState.get().nameHorizontalMode);
        }

    }

    private void ttsFixPosition() {
        RelativeLayout.LayoutParams layoutParams = (RelativeLayout.LayoutParams) ttsActive.getLayoutParams();
        if (AppState.get().isEditMode) {
            layoutParams.addRule(RelativeLayout.ALIGN_PARENT_BOTTOM, 0);
        } else {
            layoutParams.addRule(RelativeLayout.ALIGN_PARENT_BOTTOM);
        }
        ttsActive.setLayoutParams(layoutParams);
    }

    @Override
    public boolean onKeyUp(final int keyCode, final KeyEvent event) {
        if (anchor == null) {
            return false;
        }
        LOG.d("getChildCount", anchor.getChildCount(), anchor.getVisibility() == View.VISIBLE, keyCode, isMyKey);
        if (isMyKey) {
            return true;
        }

        if (anchor.getVisibility() == View.VISIBLE && (KeyEvent.KEYCODE_ESCAPE == keyCode || KeyEvent.KEYCODE_BACK == keyCode)) {
            closeDialog();
            return true;
        }

        if (anchor.getVisibility() == View.VISIBLE) {
            return false;
        }

        if (keyCode >= KeyEvent.KEYCODE_1 && keyCode <= KeyEvent.KEYCODE_9) {
            dc.onGoToPage(keyCode - KeyEvent.KEYCODE_1 + 1);
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_0) {
            DragingDialogs.dialogGoToPage(anchor, dc);
            return true;
        }

        if (KeyEvent.KEYCODE_MENU == keyCode || KeyEvent.KEYCODE_M == keyCode) {
            doShowHideWrapperControlls();
            return true;
        }
        if (KeyEvent.KEYCODE_F == keyCode) {
            dc.alignDocument();
            return true;
        }
        if (KeyEvent.KEYCODE_L == keyCode) {
            DragingDialogs.dialogRecentBooks(anchor, dc);
            return true;
        }
        if (KeyEvent.KEYCODE_T == keyCode) {
            DragingDialogs.dialogTextToSpeech(anchor, dc);
            return true;
        }
        if (KeyEvent.KEYCODE_C == keyCode) {
            DragingDialogs.dialogShowContent(anchor, dc);
            return true;
        }
        if (KeyEvent.KEYCODE_B == keyCode) {
            DragingDialogs.dialogShowBookmarks(anchor, dc, null);
            return true;
        }
        if (KeyEvent.KEYCODE_R == keyCode) {
            AppSP.get().isRTL = !AppSP.get().isRTL;
            nullAdapter();
            dc.restartActivity();
            return true;
        }

        if (KeyEvent.KEYCODE_S == keyCode || KeyEvent.KEYCODE_SEARCH == keyCode) {
            showSearchDialog();
            return true;
        }

        return super.onKeyUp(keyCode, event);
    }

    @Override
    public boolean onKeyDown(final int keyCode1, final KeyEvent event) {

        int keyCode = event.getKeyCode();
        if (keyCode == 0) {
            keyCode = event.getScanCode();
        }

        LOG.d("onKeyDown", keyCode, event);

        isMyKey = false;

        if (AppState.get().isUseVolumeKeys) {

            int repeatCount = event.getRepeatCount();
            if (repeatCount >= 1 && repeatCount < DocumentController.REPEAT_SKIP_AMOUNT) {
                isMyKey = true;
                return true;
            }
            if (repeatCount == 0 && System.currentTimeMillis() - keyTimeout < 250) {
                LOG.d("onKeyDown timeout", System.currentTimeMillis() - keyTimeout);
                isMyKey = true;
                return true;
            }

            keyTimeout = System.currentTimeMillis();

            if (keyCode == KeyEvent.KEYCODE_ENTER) {

                closeDialogs();
                AppState.get().isEditMode = false;
                hideShow();

                if (TTSEngine.get().isTempPausing()) {
                    TTSService.playPause(dc.getActivity(), dc);
                } else {
                    EventBus.getDefault().post(new MessageEvent(MessageEvent.MESSAGE_AUTO_SCROLL));
                }

                isMyKey = true;
                return true;
            }

            if (AppState.get().isZoomInOutWithVolueKeys) {
                if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) {
                    dc.onZoomInc();
                    isMyKey = true;
                    return true;
                }

                if (keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) {
                    dc.onZoomDec();
                    isMyKey = true;
                    return true;
                }

            }

            LOG.d("onKeyDown", keyCode, repeatCount, System.currentTimeMillis());

            if (AppState.get().isUseVolumeKeys && KeyEvent.KEYCODE_HEADSETHOOK == keyCode) {
                if (TTSEngine.get().isPlaying()) {
                    if (AppState.get().isFastBookmarkByTTS) {
                        TTSEngine.get().fastTTSBookmakr(dc);
                    } else {
                        TTSEngine.get().stop();
                    }
                } else {
                    //FTTSEngine.get().playCurrent();
                    TTSService.playPause(dc.getActivity(), dc);

                    anchor.setTag("");
                }
                //TTSNotification.showLast();
                //DragingDialogs.textToSpeachDialog(anchor, dc);
                return true;
            }

            if (!TTSEngine.get().isPlaying()) {
                if (AppState.get().getNextKeys().contains(keyCode)) {
                    if (closeDialogs()) {
                        isMyKey = true;
                        return true;
                    }
                    if (PageImageState.get().hasSelectedWords()) {
                        dc.clearSelectedText();
                        isMyKey = true;
                        return true;
                    }
                    nextPage();
                    flippingTimer = 0;
                    isMyKey = true;
                    return true;
                } else if (AppState.get().getPrevKeys().contains(keyCode)) {
                    if (closeDialogs()) {
                        isMyKey = true;
                        return true;
                    }
                    if (PageImageState.get().hasSelectedWords()) {
                        dc.clearSelectedText();
                        isMyKey = true;
                        return true;
                    }
                    prevPage();
                    flippingTimer = 0;
                    isMyKey = true;
                    return true;
                }
            }

        }

        return super.onKeyDown(keyCode, event);

    }

    @Override
    public boolean onKeyLongPress(final int keyCode, final KeyEvent event) {
        // Toast.makeText(this, "onKeyLongPress", Toast.LENGTH_SHORT).show();
        if (CloseAppDialog.checkLongPress(this, event)) {
            CloseAppDialog.showOnLongClickDialog(HorizontalViewActivity.this, null, dc);
            return true;
        }
        return super.onKeyLongPress(keyCode, event);
    }

    @Override
    public void onBackPressedFinishImpl() {
        showInterstitial();
    }

    public boolean closeDialog() {
        if (anchor != null && anchor.getChildCount() > 0 && anchor.getVisibility() == View.VISIBLE) {
            dc.clearSelectedText();
            try {
                findViewById(R.id.closePopup).performClick();
            } catch (Exception e) {
                LOG.e(e);
            }
            return true;
        }
        return false;
    }

    View.OnLongClickListener onBookmarksLong = new View.OnLongClickListener() {

        @Override
        public boolean onLongClick(final View arg0) {
            DragingDialogs.dialogAddBookmarksLong(anchor, dc);
            showPagesHelper();
            return true;
        }
    };

    @Override
    public void onBackPressedImpl() {
        // Toast.makeText(this, "onBackPressed", Toast.LENGTH_SHORT).show();

        if (dc != null && dc.isRemoteLayoutRunning()) {
            // the deferred layout is still running: back exits right away
            // (closing the codec here would block on the native layout lock);
            // the layout task finishes the codec cleanup afterwards
            showInterstitial();
            return;
        }

        if (dc != null && dc.floatingBookmark != null) {
            dc.floatingBookmark = null;
            onRefresh.run();
            return;
        }

        if (closeDialog()) {
            return;
        }

        if (dc != null && !dc.getLinkHistory().isEmpty()) {
            dc.onLinkHistory();
            showHideHistory();
            return;
        }

        if (AppState.get().isShowLongBackDialog) {
            CloseAppDialog.showOnLongClickDialog(HorizontalViewActivity.this, null, dc);
        } else {
            showInterstitial();
        }
    }

    @Override
    public void onFinishActivity() {
        if (handler != null) {
            handler.removeCallbacksAndMessages(null);
        }
        nullAdapter();

        // fail in-flight remote reads before the codec close below can wait
        // on the global native lock: a stuck WebDAV read used to block the UI
        // thread here until force-stop (the "app cannot be exited" ANR)
        com.foobnix.remote.RemoteSessionFactory.abortSession(
                com.foobnix.android.utils.Apps.getBookPathFromActivity(this));

        if (dc != null && dc.isRemoteLayoutRunning()) {
            // the background layout holds the native lock: closing the codec
            // here would block the UI until the layout finishes. Finish the
            // activity now; the layout task releases the codec afterwards.
            finish();
            return;
        }
        if (dc != null) {
            dc.saveCurrentPageAsync();
            dc.onCloseActivityFinal(null);
            dc.closeActivity();
        } else {
            finish();
        }
    }

    private void updateAnimation(final TranslateAnimation a) {
        a.setDuration(250);
    }

    SeekBar.OnSeekBarChangeListener onSeek = new SeekBar.OnSeekBarChangeListener() {

        @Override
        public void onStopTrackingTouch(final SeekBar seekBar) {
        }

        @Override
        public void onStartTrackingTouch(final SeekBar seekBar) {
        }

        @Override
        public void onProgressChanged(final SeekBar seekBar, final int progress, final boolean fromUser) {
            // updateUI(progress);
            viewPager.setCurrentItem(progress, false);
            flippingTimer = 0;

            if (AppState.get().isEditMode && !fromUser) {
                AppState.get().isEditMode = false;
                hideShow();
            }
            if (fromUser) {
                //Apps.accessibilityText(HorizontalViewActivity.this, getString(R.string.m_current_page) + " " + dc.getCurentPageFirst1());

            }
        }
    };

    final Runnable onCropChange = () -> {
        SettingsManager.getBookSettings().cp = AppSP.get().isCrop;
        reloadDocBrigntness.run();
        onCrop.underline(AppSP.get().isCrop);

        PageImageState.get().isAutoFit = true;
        EventBus.getDefault().post(new MessageAutoFit(viewPager.getCurrentItem()));

        AppState.get().isEditMode = false;
        hideShow();
    };

    OnPageChangeListener onViewPagerChangeListener = new OnPageChangeListener() {

        @Override
        public void onPageSelected(final int pos) {
            // reading-speed stat: count user-driven turns only — swipes and
            // animated jumps settle through DRAGGING/SETTLING, while the initial
            // restore and non-animated jumps fire with the pager still IDLE
            if (currentScrollState != ViewPager.SCROLL_STATE_IDLE) {
                ReadingStats.onFlip();
            }
            PageImageState.currentPage = pos;
            dc.setCurrentPage(viewPager.getCurrentItem());
            LOG.remote("page now " + (pos + 1) + "/"
                    + dc.getPageCount());
            updateUI(pos);

            if (PageImageState.get().isAutoFit) {
                EventBus.getDefault().post(new MessageAutoFit(pos));
            }

            if (AppState.get().inactivityTime > 0) {
                getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                LOG.d("FLAG addFlags", "FLAG_KEEP_SCREEN_ON", "add", AppState.get().inactivityTime);
                handler.removeCallbacks(clearFlags);
                handler.postDelayed(clearFlags, TimeUnit.MINUTES.toMillis(AppState.get().inactivityTime));
            }

            LOG.d("onPageSelected", pos);

            feedBilingualView();

            progressDraw.updateProgress(pos);

            EventBus.getDefault().post(new MessagePageXY(MessagePageXY.TYPE_HIDE));

            if (!TTSEngine.get().isPlaying()) {
                Apps.accessibilityText(HorizontalViewActivity.this, getString(R.string.m_current_page) + " " + dc.getCurentPageFirst1());
                dc.checkReadingTimer();
            }

        }

        @Override
        public void onPageScrolled(int arg0, float arg1, int arg2) {
            // TODO Auto-generated method stub

        }

        @Override
        public void onPageScrollStateChanged(int arg0) {
            currentScrollState = arg0;
        }
    };

    Runnable reloadDoc = new Runnable() {

        @Override
        public void run() {

            ViewBinder.updateBrightness(onBC);
            // dc.getOutline(null, false);
            //dc.saveCurrentPageAsync();
            createAdapter();

            loadUI();
            dc.onGoToPage(dc.getCurentPage() + 1);
        }
    };

}
