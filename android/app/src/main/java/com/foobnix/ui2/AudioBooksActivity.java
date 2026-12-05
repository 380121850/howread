package com.foobnix.ui2;

import android.app.Dialog;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import com.foobnix.android.utils.Dips;
import com.foobnix.android.utils.ResultResponse2;
import com.foobnix.audio.AudioBookService;
import com.foobnix.model.AppSP;
import com.foobnix.pdf.info.AudioBooks;
import com.foobnix.pdf.info.AudioBooks.AudioBook;
import com.foobnix.pdf.info.AudioBooks.AudioChapter;
import com.foobnix.pdf.info.ExtUtils;
import com.foobnix.pdf.info.R;
import com.foobnix.pdf.info.widget.ChooserDialogFragment;
import com.foobnix.tts.TTSService;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/**
 * P2: audiobook library + player screen (Android alignment with the
 * HarmonyOS audiobook page). Import a single audio file or a folder of
 * chapters, play/pause/prev/next, seek over the whole-book timeline,
 * cycle the playback speed and set a sleep timer. Leaving the activity
 * keeps the foreground service playing (notification controls stay live).
 * Import references the original file path (no copy — Android has no
 * sandbox requirement), matching the P2 plan.
 */
public class AudioBooksActivity extends AdsFragmentActivity {

    static final float[] SPEEDS = {0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f};
    static final int[] SLEEPS = {0, 5, 10, 15, 30, 60};

    LinearLayout listHost;
    TextView emptyView;
    LinearLayout playerPanel;
    TextView playerTitle;
    SeekBar seek;
    TextView timeCur;
    TextView timeTotal;
    Button btnPlay;
    Button btnSpeed;
    Button btnSleep;

    final Handler ui = new Handler(Looper.getMainLooper());
    List<AudioBook> books = new ArrayList<AudioBook>();

    final Runnable refresh = new Runnable() {
        @Override
        public void run() {
            updatePlayerPanel();
            ui.postDelayed(this, 1000);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = Dips.dpToPx(12);
        root.setPadding(pad, pad, pad, pad);

        /* header: title + import buttons */
        TextView title = new TextView(this);
        title.setText(R.string.audio_library);
        title.setTextSize(20);
        title.setPadding(0, 0, 0, pad);
        root.addView(title);

        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        Button importFile = new Button(this);
        importFile.setText(R.string.audio_import_file);
        importFile.setOnClickListener(v -> chooseAudioFile());
        Button importFolder = new Button(this);
        importFolder.setText(R.string.audio_import_folder);
        importFolder.setOnClickListener(v -> chooseAudioFolder());
        header.addView(importFile, new LinearLayout.LayoutParams(0,
                ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        header.addView(importFolder, new LinearLayout.LayoutParams(0,
                ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        root.addView(header);

        emptyView = new TextView(this);
        emptyView.setText(R.string.audio_no_books);
        emptyView.setPadding(0, pad * 3, 0, 0);
        emptyView.setGravity(Gravity.CENTER);
        root.addView(emptyView);

        listHost = new LinearLayout(this);
        listHost.setOrientation(LinearLayout.VERTICAL);
        root.addView(listHost);

        root.addView(buildPlayerPanel());

        setContentView(root);
        reload();
        ui.post(refresh);
    }

    void reload() {
        books = AudioBooks.get().load();
        listHost.removeAllViews();
        emptyView.setVisibility(books.isEmpty() ? View.VISIBLE : View.GONE);
        int pad = Dips.dpToPx(10);
        for (final AudioBook b : books) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.VERTICAL);
            row.setPadding(pad, pad, pad, pad);
            GradientDrawable bg = new GradientDrawable();
            bg.setColor(0x0F888888);
            bg.setCornerRadius(Dips.dpToPx(8));
            row.setBackground(bg);

            TextView name = new TextView(this);
            name.setText(b.title);
            name.setTextSize(16);
            name.setTextColor(0xFF222222);
            row.addView(name);

            TextView meta = new TextView(this);
            boolean missing = !new File(b.path).exists();
            String info = (Txt(b.author) + "  " + AudioBooks.formatTime(b.totalDurationMs())
                    + (Txt(b.lastPlayed).isEmpty() ? "" : "  " + b.lastPlayed)).trim();
            meta.setText(missing ? getString(R.string.audio_missing) : info);
            meta.setTextSize(12);
            meta.setTextColor(missing ? 0xFFB00020 : 0xFF777777);
            row.addView(meta);

            row.setOnClickListener(v -> playBook(b));
            row.setOnLongClickListener(v -> {
                showBookMenu(b);
                return true;
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = Dips.dpToPx(6);
            listHost.addView(row, lp);
        }
    }

    static String Txt(String s) {
        return s == null ? "" : s;
    }

    void showBookMenu(final AudioBook b) {
        List<String> items = new ArrayList<String>();
        items.add(getString(R.string.audio_play));
        items.add(getString(R.string.audio_restart));
        items.add(getString(R.string.audio_remove));
        new android.app.AlertDialog.Builder(this)
                .setTitle(b.title)
                .setItems(items.toArray(new String[items.size()]), (dg, which) -> {
                    if (which == 0) {
                        playBook(b);
                    } else if (which == 1) {
                        AudioBooks.get().updateProgress(b.path, 0, 0);
                        if (AudioBookService.currentPath().equals(b.path)) {
                            AudioBookService svc = AudioBookService.current();
                            if (svc != null) {
                                svc.seekWhole(0);
                            }
                        }
                        playBook(b);
                    } else {
                        if (AudioBookService.currentPath().equals(b.path)) {
                            AudioBookService.stopService(this);
                        }
                        AudioBooks.get().remove(b.path);
                        toast(R.string.audio_removed);
                        reload();
                    }
                })
                .show();
    }

    void playBook(AudioBook b) {
        if (!new File(b.path).exists()) {
            toast(R.string.audio_missing);
            return;
        }
        /* P2 risk #5: TTS and audiobook playback are exclusive */
        if (TTSService.isServiceRunning(TTSService.class, this)) {
            toast(R.string.audio_tts_running);
            return;
        }
        AudioBookService.playBook(this, b);
        ui.postDelayed(this::reload, 800);
    }

    /* ---- import ---- */

    void chooseAudioFile() {
        ChooserDialogFragment.chooseFile(this, getString(R.string.audio_import_file))
                .setOnSelectListener(new ResultResponse2<String, Dialog>() {
                    @Override
                    public boolean onResultRecive(String path, Dialog dialog) {
                        File src = new File(path);
                        if (!AudioBooks.isAudioFile(src)) {
                            toast(R.string.audio_bad_file);
                            return false;
                        }
                        addBook(src, AudioBooks.get().chaptersFor(src));
                        return false;
                    }
                });
    }

    void chooseAudioFolder() {
        ChooserDialogFragment.chooseFolder(this, android.os.Environment.getExternalStorageDirectory().getPath())
                .setOnSelectListener(new ResultResponse2<String, Dialog>() {
                    @Override
                    public boolean onResultRecive(String path, Dialog dialog) {
                        File dir = new File(path);
                        if (!dir.isDirectory()) {
                            toast(R.string.audio_bad_file);
                            return false;
                        }
                        List<AudioChapter> chapters = AudioBooks.get().chaptersFor(dir);
                        if (chapters.isEmpty()) {
                            toast(R.string.audio_bad_file);
                            return false;
                        }
                        addBook(dir, chapters);
                        return false;
                    }
                });
    }

    void addBook(File rootPath, List<AudioChapter> chapters) {
        AudioBooks.get().add(AudioBooks.get().createBook(rootPath, chapters));
        toast(R.string.audio_added);
        reload();
    }

    /* ---- player panel ---- */

    LinearLayout buildPlayerPanel() {
        playerPanel = new LinearLayout(this);
        playerPanel.setOrientation(LinearLayout.VERTICAL);
        int pad = Dips.dpToPx(10);
        playerPanel.setPadding(pad, pad, pad, pad);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(0x1F888888);
        bg.setCornerRadius(Dips.dpToPx(10));
        playerPanel.setBackground(bg);

        playerTitle = new TextView(this);
        playerTitle.setTextSize(15);
        playerPanel.addView(playerTitle);

        seek = new SeekBar(this);
        seek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar bar, int value, boolean fromUser) {
                if (fromUser) {
                    timeCur.setText(AudioBooks.formatTime(value));
                }
            }

            @Override
            public void onStartTrackingTouch(SeekBar bar) {
            }

            @Override
            public void onStopTrackingTouch(SeekBar bar) {
                AudioBookService svc = AudioBookService.current();
                if (svc != null) {
                    svc.seekWhole(bar.getProgress());
                }
            }
        });
        playerPanel.addView(seek);

        LinearLayout times = new LinearLayout(this);
        timeCur = new TextView(this);
        timeCur.setTextSize(11);
        TextView spacer = new TextView(this);
        spacer.setLayoutParams(new LinearLayout.LayoutParams(0, 1, 1));
        timeTotal = new TextView(this);
        timeTotal.setTextSize(11);
        times.addView(timeCur);
        times.addView(spacer);
        times.addView(timeTotal);
        playerPanel.addView(times);

        LinearLayout controls = new LinearLayout(this);
        controls.setOrientation(LinearLayout.HORIZONTAL);
        controls.setGravity(Gravity.CENTER);

        Button prev = new Button(this);
        prev.setText(R.string.audio_prev);
        prev.setOnClickListener(v -> AudioBookService.prevChapter(this));
        btnPlay = new Button(this);
        btnPlay.setOnClickListener(v -> AudioBookService.playPause(this));
        Button next = new Button(this);
        next.setText(R.string.audio_next);
        next.setOnClickListener(v -> AudioBookService.nextChapter(this));
        btnSpeed = new Button(this);
        btnSpeed.setOnClickListener(v -> cycleSpeed());
        btnSleep = new Button(this);
        btnSleep.setOnClickListener(v -> cycleSleep());

        controls.addView(prev, row());
        controls.addView(btnPlay, row());
        controls.addView(next, row());
        controls.addView(btnSpeed, row());
        controls.addView(btnSleep, row());
        playerPanel.addView(controls);

        playerPanel.setVisibility(View.GONE);
        return playerPanel;
    }

    LinearLayout.LayoutParams row() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0,
                ViewGroup.LayoutParams.WRAP_CONTENT, 1);
        lp.setMargins(Dips.dpToPx(2), 0, Dips.dpToPx(2), 0);
        return lp;
    }

    void cycleSpeed() {
        float cur = AppSP.get().audioSpeed;
        int idx = 2;
        for (int i = 0; i < SPEEDS.length; i++) {
            if (Math.abs(SPEEDS[i] - cur) < 0.01f) {
                idx = i;
                break;
            }
        }
        float next = SPEEDS[(idx + 1) % SPEEDS.length];
        AudioBookService svc = AudioBookService.current();
        if (svc != null) {
            svc.setSpeed(next);
        } else {
            AppSP.get().audioSpeed = next;
            AppSP.get().save();
        }
        btnSpeed.setText(String.format(java.util.Locale.US, "%.2fx", next));
    }

    void cycleSleep() {
        int cur = AppSP.get().audioSleepMin;
        int idx = 0;
        for (int i = 0; i < SLEEPS.length; i++) {
            if (SLEEPS[i] == cur) {
                idx = i;
                break;
            }
        }
        int next = SLEEPS[(idx + 1) % SLEEPS.length];
        AppSP.get().audioSleepMin = next;
        AppSP.get().save();
        AudioBookService svc = AudioBookService.current();
        if (svc != null) {
            svc.resetSleep(next);
        }
        updateSleepLabel();
    }

    void updateSleepLabel() {
        int min = AppSP.get().audioSleepMin;
        btnSleep.setText(min > 0
                ? getString(R.string.audio_sleep) + " " + min + "m"
                : getString(R.string.audio_sleep));
    }

    void updatePlayerPanel() {
        if (!AudioBookService.isActive()) {
            playerPanel.setVisibility(View.GONE);
            return;
        }
        playerPanel.setVisibility(View.VISIBLE);
        playerTitle.setText(ExtUtils.getFileName(AudioBookService.currentPath()));
        long total = AudioBookService.totalDurationMs();
        long cur = AudioBookService.wholePositionMs();
        seek.setMax((int) Math.max(1, total));
        if (!seek.isPressed()) {
            seek.setProgress((int) Math.min(cur, total));
        }
        timeCur.setText(AudioBooks.formatTime(cur));
        timeTotal.setText(AudioBooks.formatTime(total));
        btnPlay.setText(AudioBookService.isAudioPlaying() ? R.string.audio_pause : R.string.audio_play);
        btnSpeed.setText(String.format(java.util.Locale.US, "%.2fx", AppSP.get().audioSpeed));
        updateSleepLabel();
    }

    void toast(int res) {
        Toast.makeText(this, res, Toast.LENGTH_SHORT).show();
    }

    @Override
    public void onFinishActivity() {
        finish();
    }

    @Override
    public void onBackPressedImpl() {
        /* leaving the screen keeps the service playing in the background */
        finish();
    }

    @Override
    public void onBackPressedFinishImpl() {
        finish();
    }

    @Override
    protected void onResume() {
        super.onResume();
        reload();
    }

    @Override
    protected void onDestroy() {
        ui.removeCallbacks(refresh);
        super.onDestroy();
    }

}
