package com.foobnix.ai;

import com.foobnix.android.utils.LOG;

import android.app.Activity;
import android.app.Dialog;
import android.view.LayoutInflater;
import android.view.View;
import android.widget.AdapterView;
import android.widget.ArrayAdapter;
import android.widget.CheckBox;
import android.widget.Spinner;
import android.widget.TextView;
import android.widget.Toast;

import com.foobnix.android.utils.TxtUtils;
import com.foobnix.dao2.FileMeta;
import com.foobnix.model.AppProfile;
import com.foobnix.model.AppState;
import com.foobnix.pdf.info.R;
import com.foobnix.pdf.info.wrapper.DocumentController;
import com.foobnix.ui2.AppDB;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * The AI translation entry point (replaces the old "replace text" button).
 * Lets the user pick the source language (auto-detected by default, editable)
 * and the target language (en / zh-CN / ja), then either
 * <ul>
 *   <li>in-page bilingual mode (default): translations are laid out inside the
 *       book page under their source paragraph (BilingualSession), or</li>
 *   <li>the legacy list panel (TranslatePanel).</li>
 * </ul>
 * When the in-page bilingual mode is already on for this book, an extra button
 * turns it off again.
 */
public class AiTranslateDialog {

    // spinner position -> BCP-47 code (kept in sync with the array resource)
    private static final String[] CODES = {LanguageDetector.EN, LanguageDetector.ZH, LanguageDetector.JA};

    /**
     * In-page bilingual needs a rewritable epub base. The mobi family
     * (mobi/azw/azw3/pdb/prc) now converts to an epub cache via libmobi and
     * opens through the bilingual swap, so it qualifies; azw4 (a PDF wrapper
     * inside a pdb container) stays excluded, and remote books (no real local
     * file to rewrite) keep panel-only translation.
     */
    public static boolean isBilingualFormat(String path) {
        if (!AiTranslator.isSupportedFormat(path)) {
            return false;
        }
        if (com.foobnix.remote.RemoteBook.isRemotePathLoose(path)) {
            // a remote book can only be rewritten offline: require the full
            // downloaded copy or a 100%-filled block cache. The path arrives
            // File-collapsed ("remote:/a") — canonicalize for the prefix
            // checks and the cache-key hash inside
            return com.foobnix.remote.RemoteBilingualBase.isFullyAvailable(
                    com.foobnix.remote.RemoteBook.fixCollapsed(path));
        }
        String p = path.toLowerCase(Locale.US);
        // PDF 为固定版式：页内双语（重建文档）不适用，只提供对照翻译面板
        return !p.endsWith(".azw4") && !p.endsWith(".pdf");
    }

    public static void show(final Activity a, final DocumentController dc) {
        if (a == null || dc == null) {
            return;
        }
        // PRO feature gate: AI translation (incl. in-page bilingual mode) is
        // locked in fdroid and in pro builds without the IAP unlock
        if (!com.foobnix.pdf.info.AppsConfig.isProFeaturesEnabled()) {
            com.foobnix.ui2.fragment.PrefFragment2.proLockedToast(a);
            return;
        }
        final File book = dc.getCurrentBook();
        if (!AiTranslator.isSupportedFormat(book == null ? null : book.getPath())) {
            Toast.makeText(a, R.string.ai_translate_unsupported_format, Toast.LENGTH_SHORT).show();
            return;
        }
        if (!com.foobnix.ai.AiVendors.isConfigured(a)) {
            Toast.makeText(a, R.string.ai_translate_not_configured, Toast.LENGTH_LONG).show();
            return;
        }

        final View view = LayoutInflater.from(a).inflate(R.layout.ai_translate_dialog, null, false);
        final Spinner srcSpinner = (Spinner) view.findViewById(R.id.aiTranslateSrc);
        final Spinner tgtSpinner = (Spinner) view.findViewById(R.id.aiTranslateTgt);
        final TextView start = (TextView) view.findViewById(R.id.aiTranslateStart);
        final TextView cancel = (TextView) view.findViewById(R.id.aiTranslateCancel);
        final CheckBox modeBox = (CheckBox) view.findViewById(R.id.aiTranslateMode);
        final CheckBox saveBox = (CheckBox) view.findViewById(R.id.aiTranslateSave);
        final TextView offView = (TextView) view.findViewById(R.id.aiTranslateOff);

        ArrayAdapter<CharSequence> adapter = ArrayAdapter.createFromResource(a,
                R.array.ai_translate_langs, android.R.layout.simple_spinner_item);
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        srcSpinner.setAdapter(adapter);
        tgtSpinner.setAdapter(adapter);
        // restore the last used configuration; fall back to the previous
        // defaults (source auto-detect below, target Chinese) when nothing
        // was saved yet
        final String savedSrc = AppState.get().aiBilingualSrc;
        final String savedTgt = AppState.get().aiBilingualTgt;
        final boolean hasSavedSrc = isValidCode(savedSrc);
        final boolean hasSavedTgt = isValidCode(savedTgt);
        // NOTE: the selections are applied POST-layout below (and the detect
        // path already posts via runOnUiThread) — a setSelection before the
        // dialog's first layout pass silently reverts to position 0 (classic
        // Spinner bug): the target spinner came up as 英文 for everyone and
        // 开始翻译 rejected the pair with "same language", so the in-page
        // bilingual mode looked completely dead.
        final int savedSrcPos = hasSavedSrc ? indexOf(savedSrc) : 0;
        final int savedTgtPos = hasSavedTgt ? indexOf(savedTgt) : 1; // default: Chinese

        // Use AlertDialog (like AiConfigDialog / WebDavSyncDialog) rather than a
        // bare Dialog: a bare Dialog sizes to wrap_content, which is only as wide
        // as the spinners, so the two 96dp-min buttons (取消 + 开始翻译) overflow
        // and the 开始翻译 button gets clipped off the edge — leaving the user
        // with no way to start. AlertDialog sizes the window to a proper width.
        final Dialog dialog = new android.app.AlertDialog.Builder(a)
                .setView(view)
                .create();
        dialog.show();

        // apply the spinner selections after the dialog is laid out (see the
        // Spinner-revert note above)
        tgtSpinner.post(new Runnable() {
            @Override public void run() {
                tgtSpinner.setSelection(savedTgtPos);
            }
        });
        if (hasSavedSrc) {
            srcSpinner.post(new Runnable() {
                @Override public void run() {
                    srcSpinner.setSelection(savedSrcPos);
                }
            });
        }

        final boolean isBilingualActive = AppState.get().aiBilingual
                && TxtUtils.isNotEmpty(AppState.get().aiBilingualBook)
                && AppState.get().aiBilingualBook.equals(book.getPath());
        final boolean bilingualPossible = isBilingualFormat(book.getPath());
        if (modeBox != null) {
            if (!com.foobnix.pdf.info.AppsConfig.isProFeaturesEnabled()) {
                // PRO feature: in-page bilingual is locked — dim the checkbox
                modeBox.setChecked(false);
                modeBox.setEnabled(false);
                modeBox.setAlpha(0.3f);
            } else if (!bilingualPossible) {
                // only the list panel works for this format
                modeBox.setChecked(false);
                modeBox.setVisibility(View.GONE);
            } else if (isBilingualActive) {
                // mode is ON for this book: show it truthfully and lock the
                // dialog down to "cancel" or the red "关闭页内双语模式" button
                modeBox.setChecked(true);
                modeBox.setEnabled(false);
                start.setEnabled(false);
                start.setAlpha(0.4f);
            } else {
                // bilingual is opt-in: the checkbox is never pre-selected,
                // the user turns it on explicitly each time
                modeBox.setChecked(false);
            }
        }
        final android.widget.RadioGroup pdfModeGroup =
                (android.widget.RadioGroup) view.findViewById(R.id.aiPdfModeGroup);
        final String pdfPathLc = book == null ? "" : book.getPath().toLowerCase(Locale.US);
        final boolean pdfBook = pdfPathLc.endsWith(".pdf");
        final int pdfMode = pdfBook ? AppState.get().aiPdfTranslateMode : -1;
        // 原位浮层/原位替换/段落双语三种模式把译文画进页面渲染本体，只由
        // 竖屏（上下滚动）阅读器的绘制管线承载：横屏分页阅读器没有该钩子与
        // 页面定位，选中后无呈现也退不出。横屏因此只提供列表面板模式。
        final boolean verticalReader = a instanceof org.ebookdroid.ui.viewer.VerticalViewActivity;
        if (pdfModeGroup != null) {
            if (pdfBook && verticalReader && !isBilingualActive
                    && com.foobnix.pdf.info.AppsConfig.isProFeaturesEnabled()) {
                pdfModeGroup.setVisibility(View.VISIBLE);
                int m = AppState.get().aiPdfTranslateMode;
                if (m < 0 || m > 3) {
                    m = 0;
                }
                // 按 id 定位单选钮：RadioGroup 首子是标题 TextView，不能用 getChildAt
                int rbId = m == 1 ? R.id.aiPdfModeOverlay
                        : m == 2 ? R.id.aiPdfModeReplace
                        : m == 3 ? R.id.aiPdfModeReflow : R.id.aiPdfModePanel;
                android.widget.RadioButton rb = (android.widget.RadioButton) view.findViewById(rbId);
                if (rb != null) {
                    rb.setChecked(true);
                }
                pdfModeGroup.setOnCheckedChangeListener(new android.widget.RadioGroup.OnCheckedChangeListener() {
                    @Override public void onCheckedChanged(android.widget.RadioGroup group, int checkedId) {
                        int nm = 0;
                        if (checkedId == R.id.aiPdfModeOverlay) {
                            nm = 1;
                        } else if (checkedId == R.id.aiPdfModeReplace) {
                            nm = 2;
                        } else if (checkedId == R.id.aiPdfModeReflow) {
                            nm = 3;
                        }
                        AppState.get().aiPdfTranslateMode = nm;
                    }
                });
            } else {
                pdfModeGroup.setVisibility(View.GONE);
            }
        }
        if (offView != null) {
            offView.setVisibility(isBilingualActive ? View.VISIBLE : View.GONE);
            offView.setOnClickListener(new View.OnClickListener() {
                @Override public void onClick(View v) {
                    dialog.dismiss();
                    BilingualSession.stop(book.getPath());
                    AppState.get().aiBilingual = false;
                    AppState.get().aiBilingualBook = "";
                    AppProfile.save(a);
                    dc.restartActivity();
                }
            });
        }
        if (saveBox != null) {
            if (!bilingualPossible) {
                // saving results belongs to the bilingual flow; the legacy list
                // panel keeps whatever value was last set
                saveBox.setVisibility(View.GONE);
            } else {
                saveBox.setChecked(AppState.get().aiSaveTranslation);
                // persist immediately: "start" may be disabled (bilingual
                // already active) and the list-panel path reads the value too
                saveBox.setOnCheckedChangeListener(
                        new android.widget.CompoundButton.OnCheckedChangeListener() {
                            @Override public void onCheckedChanged(
                                    android.widget.CompoundButton buttonView, boolean isChecked) {
                                AppState.get().aiSaveTranslation = isChecked;
                                AppProfile.save(a);
                            }
                        });
            }
        }

        // detect the source language in the background (metadata, then sampling);
        // skipped when the user already has a saved source language
        if (!hasSavedSrc) {
            new Thread(new Runnable() {
                @Override public void run() {
                    String detected = LanguageDetector.EN;
                    try {
                        FileMeta meta = AppDB.get().getOrCreate(book.getPath());
                        List<String> samples = samplePages(dc);
                        detected = LanguageDetector.detect(meta, samples);
                    } catch (Throwable t) {
                        // keep the default
                    }
                    final int idx = indexOf(detected);
                    a.runOnUiThread(new Runnable() {
                        @Override public void run() {
                            if (dialog.isShowing()) {
                                srcSpinner.setSelection(idx);
                            }
                        }
                    });
                }
            }, "AiLangDetect").start();
        }

        cancel.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                dialog.dismiss();
            }
        });

        start.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                String src = CODES[srcSpinner.getSelectedItemPosition()];
                String tgt = CODES[tgtSpinner.getSelectedItemPosition()];
                if (src.equals(tgt)) {
                    Toast.makeText(a, R.string.ai_translate_same_lang, Toast.LENGTH_SHORT).show();
                    return;
                }
                boolean bilingual = modeBox != null && bilingualPossible && modeBox.isChecked();
                // remember the language pair so the dialog re-opens with it
                AppState.get().aiBilingualSrc = src;
                AppState.get().aiBilingualTgt = tgt;
                dialog.dismiss();
                PdfBilingualOverlay.dismissCurrent();
                // 单选可能在此期间被用户改过：以单选组当前选中项为准；单选组
                // 不可见（非竖屏/非 PDF）时绝不能沿用上次存下的 PDF 模式
                int curMode = 0;
                if (pdfModeGroup != null && pdfModeGroup.getVisibility() == View.VISIBLE) {
                    int checked = pdfModeGroup.getCheckedRadioButtonId();
                    curMode = checked == R.id.aiPdfModeOverlay ? 1
                            : checked == R.id.aiPdfModeReplace ? 2
                            : checked == R.id.aiPdfModeReflow ? 3 : 0;
                }
                if (bilingual) {
                    startBilingual(a, dc, src, tgt);
                } else if (curMode >= 1 && curMode <= 3) {
                    AppProfile.save(a);
                    startPdfOverlay(a, dc, src, tgt, curMode);
                } else {
                    AppProfile.save(a);
                    startTranslation(a, dc, src, tgt);
                }
            }
        });
    }

    private static void startBilingual(final Activity a, final DocumentController dc,
            final String src, final String tgt) {
        // PRO feature gate (in-page bilingual): defense in depth — the
        // checkbox is already disabled for locked builds
        if (!com.foobnix.pdf.info.AppsConfig.isProFeaturesEnabled()) {
            com.foobnix.ui2.fragment.PrefFragment2.proLockedToast(a);
            return;
        }
        if (dc.getCurrentBook() == null) {
            return;
        }
        final String path = dc.getCurrentBook().getPath();
        BilingualSession.stop(path);
        AppState st = AppState.get();
        st.aiBilingual = true;
        st.aiBilingualBook = path;
        st.aiBilingualSrc = src;
        st.aiBilingualTgt = tgt;
        AppProfile.save(a);
        LOG.bench("AiTranslateDialog enable bilingual book=" + path
                + " src=" + src + " tgt=" + tgt);
        // programmatic restart: keep the mode on across the activity re-create
        BilingualSession.suppressExitOnDestroy = true;
        // re-open the book: the context chain now opens (or builds) the
        // bilingual edition and the activity attaches a BilingualSession
        try {
            dc.restartActivity();
        } catch (Throwable t) {
            LOG.e(t);
            // 与 BilingualSession.requestRestart 同口径：重启失败复位标志，
            // 防止下一次真实退出误消费（双语会话残留 + Activity 泄漏）
            BilingualSession.suppressExitOnDestroy = false;
        }
    }

    private static int indexOf(String code) {
        for (int i = 0; i < CODES.length; i++) {
            if (CODES[i].equals(code)) {
                return i;
            }
        }
        return 0;
    }

    private static boolean isValidCode(String code) {
        for (String c : CODES) {
            if (c.equals(code)) {
                return true;
            }
        }
        return false;
    }

    /** First few pages' text, for the language-detection fallback. */
    private static List<String> samplePages(DocumentController dc) {
        List<String> out = new ArrayList<String>();
        int n = Math.min(3, dc.getPageCount());
        for (int i = 1; i <= n; i++) {
            String[] paras = dc.getPageParagraphs(i - 1);
            if (paras != null) {
                for (String p : paras) {
                    out.add(p);
                }
            }
        }
        return out;
    }

    /** PDF 模式一/二/三：原位浮层 / 原位替换 / 双语重排（当前页）——复用滚动窗口翻译会话，页面浮层渲染。 */
    private static void startPdfOverlay(final Activity a, final DocumentController dc,
            final String src, final String tgt, final int kind) {
        TranslateSession.cancelCurrent();
        final TranslateSession session = new TranslateSession(a.getApplicationContext(), dc, src, tgt);
        // 浮层只挂得上竖屏阅读器（页面视图 documentView 只存在于竖屏布局）；
        // 挂不上时退回列表面板模式，绝不留下"翻译在后台跑但没有任何界面"的死状态
        if (PdfBilingualOverlay.show(a, session, kind, AiTranslator.targetLangName(tgt))) {
            session.start();
        } else {
            startTranslation(a, dc, src, tgt);
        }
    }

    private static void startTranslation(final Activity a, final DocumentController dc,
            final String src, final String tgt) {
        // opening the panel twice used to leave the old session's workers
        // running: the same paragraphs were requested (and paid) twice
        TranslateSession.cancelCurrent();
        // page-aware session: the panel follows the reader position, later
        // pages keep translating in the background
        final TranslateSession session = new TranslateSession(a.getApplicationContext(), dc, src, tgt);
        final TranslatePanel panel = new TranslatePanel(a);
        panel.setTitle(a.getString(R.string.ai_translate) + " → "
                + AiTranslator.targetLangName(tgt));
        panel.bind(session);
        // 点面板行 → 在页面上闪现对应原文段的高亮带（对照定位）
        panel.setOnLocateListener(new TranslatePanel.OnLocateListener() {
            @Override public void onLocate(float topFrac) {
                AiPanelFlash.flashPageBand(a, topFrac);
            }
        });
        session.setListener(new TranslateSession.Listener() {
            @Override public void onSessionChanged() {
                panel.onSessionChanged();
            }

            @Override public void onSlotPartial(TranslateSession.Slot slot) {
                panel.onSlotPartial(slot);
            }
        });
        session.start();
    }
}
