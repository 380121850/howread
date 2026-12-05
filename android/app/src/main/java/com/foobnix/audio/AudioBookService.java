package com.foobnix.audio;

import android.annotation.TargetApi;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.media.MediaPlayer;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.PowerManager.WakeLock;
import android.support.v4.media.session.MediaSessionCompat;
import android.view.KeyEvent;

import androidx.core.app.NotificationCompat;
import androidx.core.app.ServiceCompat;
import androidx.media.session.MediaButtonReceiver;

import com.foobnix.LibreraApp;
import com.foobnix.android.utils.LOG;
import com.foobnix.model.AppSP;
import com.foobnix.pdf.info.AudioBooks;
import com.foobnix.pdf.info.AudioBooks.AudioBook;
import com.foobnix.pdf.info.AudioBooks.AudioChapter;
import com.foobnix.pdf.info.R;
import com.foobnix.ui2.AudioBooksActivity;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * P2: audiobook foreground playback service (MediaPlayer-based). Skeleton
 * mirrors TTSService: mediaPlayback foreground type, partial wake lock,
 * MediaSessionCompat media keys, audio focus with pause-on-loss, and a
 * media notification (prev / play-pause / next / stop). Playback state is
 * persisted into the AudioBooks library so the book resumes where it
 * stopped; a sleep timer (AppSP.audioSleepMin, 0 = off) pauses at its
 * deadline. TTS and audiobook playback are mutually exclusive at the audio
 * focus level; the UI additionally warns before starting both.
 */
public class AudioBookService extends Service {

    public static final String ACTION_PLAY_BOOK = "AUDIO_PLAY_BOOK";
    public static final String ACTION_PLAY_PAUSE = "AUDIO_PLAY_PAUSE";
    public static final String ACTION_NEXT = "AUDIO_NEXT";
    public static final String ACTION_PREV = "AUDIO_PREV";
    public static final String ACTION_STOP = "AUDIO_STOP";
    public static final String EXTRA_PATH = "path";

    private static final String TAG = "AudioBookService";
    private static final String CHANNEL_ID = "audio_books";
    public static final int NOT_ID = 12;

    static volatile AudioBookService instance;

    /** Live instance for the activity UI (null when the service is down). */
    public static AudioBookService current() {
        return instance;
    }

    final Handler handler = new Handler(Looper.getMainLooper());
    MediaPlayer mp;
    AudioBook book;
    AudioManager audioManager;
    MediaSessionCompat session;
    WakeLock wakeLock;
    Object focusRequest; /* AudioFocusRequest on API 26+ */
    volatile boolean resumeOnFocusGain = false;
    volatile boolean isPlaying = false;
    volatile boolean foregroundStarted = false;
    long sleepFinishAt = 0;
    long lastSaveAt = 0;

    /* ---- current-state accessors for the activity UI ---- */
    public static boolean isActive() {
        return instance != null && instance.book != null;
    }

    public static boolean isAudioPlaying() {
        return instance != null && instance.isPlaying;
    }

    public static String currentPath() {
        return instance != null && instance.book != null ? instance.book.path : "";
    }

    public static long wholePositionMs() {
        AudioBookService s = instance;
        if (s == null || s.book == null) {
            return 0;
        }
        return s.book.wholePositionMs();
    }

    public static long totalDurationMs() {
        AudioBookService s = instance;
        return s != null && s.book != null ? s.book.totalDurationMs() : 0;
    }

    /* ---- static control entry points (like TTSService.playBookPage) ---- */

    public static void playBook(Context c, AudioBook b) {
        Intent i = new Intent(c, AudioBookService.class);
        i.setAction(ACTION_PLAY_BOOK);
        i.putExtra(EXTRA_PATH, b.path);
        if (Build.VERSION.SDK_INT >= 26) {
            c.startForegroundService(i);
        } else {
            c.startService(i);
        }
    }

    public static void playPause(Context c) {
        startSimple(c, ACTION_PLAY_PAUSE);
    }

    public static void nextChapter(Context c) {
        startSimple(c, ACTION_NEXT);
    }

    public static void prevChapter(Context c) {
        startSimple(c, ACTION_PREV);
    }

    public static void stopService(Context c) {
        startSimple(c, ACTION_STOP);
    }

    static void startSimple(Context c, String action) {
        c.startService(new Intent(c, AudioBookService.class).setAction(action));
    }

    /** Apply the persisted speed to a prepared player. */
    void applySpeed() {
        if (mp == null) {
            return;
        }
        try {
            float speed = AppSP.get().audioSpeed;
            if (speed < 0.5f) {
                speed = 0.5f;
            }
            if (speed > 2.0f) {
                speed = 2.0f;
            }
            if (Build.VERSION.SDK_INT >= 23) {
                mp.setPlaybackParams(mp.getPlaybackParams().setSpeed(speed));
            }
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    @Override
    public void onCreate() {
        super.onCreate();
        instance = this;
        LOG.d(TAG, "onCreate");
        PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Librera:AudioBookLock");
        wakeLock.setReferenceCounted(false);
        audioManager = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
        initChannel(this);
        buildSession();
        handler.post(tick);
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    void buildSession() {
        Intent mediaButtonIntent = new Intent(Intent.ACTION_MEDIA_BUTTON);
        mediaButtonIntent.setClass(this, MediaButtonReceiver.class);
        PendingIntent pendingIntent = PendingIntent.getBroadcast(getApplicationContext(), 1, mediaButtonIntent,
                PendingIntent.FLAG_IMMUTABLE);
        session = new MediaSessionCompat(getApplicationContext(), "AudioBook", null, pendingIntent);
        session.setFlags(MediaSessionCompat.FLAG_HANDLES_MEDIA_BUTTONS | MediaSessionCompat.FLAG_HANDLES_TRANSPORT_CONTROLS);
        session.setCallback(new MediaSessionCompat.Callback() {
            @Override
            public boolean onMediaButtonEvent(Intent intent) {
                KeyEvent event = (KeyEvent) intent.getExtras().get(Intent.EXTRA_KEY_EVENT);
                if (event == null || event.getAction() != KeyEvent.ACTION_DOWN) {
                    return true;
                }
                int kc = event.getKeyCode();
                List<Integer> toggles = Arrays.asList(KeyEvent.KEYCODE_HEADSETHOOK,
                        KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY,
                        KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.KEYCODE_MEDIA_STOP);
                if (toggles.contains(kc)) {
                    if (kc == KeyEvent.KEYCODE_MEDIA_STOP) {
                        stopBook();
                    } else {
                        togglePlayPause();
                    }
                } else if (kc == KeyEvent.KEYCODE_MEDIA_NEXT) {
                    next();
                } else if (kc == KeyEvent.KEYCODE_MEDIA_PREVIOUS) {
                    prev();
                }
                showNotification();
                return true;
            }
        });
        try {
            session.setActive(true);
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    @TargetApi(26)
    boolean requestFocus() {
        if (audioManager == null) {
            return false;
        }
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                AudioFocusRequest req = (AudioFocusRequest) focusRequest;
                if (req == null) {
                    req = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                            .setAudioAttributes(new AudioAttributes.Builder()
                                    .setUsage(AudioAttributes.USAGE_MEDIA)
                                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                                    .setLegacyStreamType(AudioManager.STREAM_MUSIC)
                                    .build())
                            .setOnAudioFocusChangeListener(focusListener)
                            .build();
                    focusRequest = req;
                }
                return audioManager.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
            }
            return audioManager.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
        } catch (Exception e) {
            LOG.e(e);
            return false;
        }
    }

    void abandonFocus() {
        try {
            if (audioManager == null) {
                return;
            }
            if (Build.VERSION.SDK_INT >= 26 && focusRequest != null) {
                audioManager.abandonAudioFocusRequest((AudioFocusRequest) focusRequest);
            } else {
                audioManager.abandonAudioFocus(focusListener);
            }
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    final AudioManager.OnAudioFocusChangeListener focusListener = new AudioManager.OnAudioFocusChangeListener() {
        @Override
        public void onAudioFocusChange(int focusChange) {
            LOG.d(TAG, "onAudioFocusChange", focusChange);
            if (focusChange == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK) {
                if (mp != null && isPlaying) {
                    mp.setVolume(0.2f, 0.2f);
                }
                return;
            }
            if (focusChange < 0) {
                /* LOSS or LOSS_TRANSIENT: pause and remember the cursor */
                resumeOnFocusGain = focusChange == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT;
                boolean wasPlaying = isPlaying;
                pauseInner();
                if (!wasPlaying) {
                    resumeOnFocusGain = false;
                }
            } else {
                if (mp != null) {
                    mp.setVolume(1.0f, 1.0f);
                }
                if (resumeOnFocusGain) {
                    resumeOnFocusGain = false;
                    playInner();
                }
            }
            showNotification();
        }
    };

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent != null ? intent.getAction() : null;
        LOG.d(TAG, "onStartCommand", action);

        if (action == null) {
            /* restart after a process kill: nothing safe to resume blind */
            stopSelf();
            return START_NOT_STICKY;
        }

        if (ACTION_PLAY_BOOK.equals(action)) {
            String path = intent.getStringExtra(EXTRA_PATH);
            AudioBook found = null;
            for (AudioBook b : AudioBooks.get().load()) {
                if (b.path.equals(path)) {
                    found = b;
                    break;
                }
            }
            if (found == null) {
                stopSelf();
                return START_NOT_STICKY;
            }
            if (book != null && book.path.equals(found.path) && mp != null) {
                /* same book: just resume */
                playInner();
                showNotification();
                return START_STICKY;
            }
            book = found;
            startForegroundNow();
            if (requestFocus()) {
                openChapter(book.chapterIdx, book.positionMs);
            } else {
                showNotification();
            }
            return START_STICKY;
        }

        if (ACTION_PLAY_PAUSE.equals(action)) {
            togglePlayPause();
            showNotification();
        } else if (ACTION_NEXT.equals(action)) {
            next();
            showNotification();
        } else if (ACTION_PREV.equals(action)) {
            prev();
            showNotification();
        } else if (ACTION_STOP.equals(action)) {
            stopBook();
        }
        return START_STICKY;
    }

    void startForegroundNow() {
        if (foregroundStarted) {
            return;
        }
        foregroundStarted = true;
        NotificationCompat.Builder b = new NotificationCompat.Builder(this, CHANNEL_ID)
                .setSmallIcon(R.drawable.glyphicons_smileys_100_headphones)
                .setContentTitle(book != null ? book.title : "")
                .setContentText(getString(R.string.please_wait))
                .setOngoing(true)
                .setSilent(true)
                .setOnlyAlertOnce(true);
        ServiceCompat.startForeground(this, NOT_ID, b.build(),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
    }

    /* ---- playback core (main thread) ---- */

    void openChapter(final int idx, final long positionMs) {
        if (book == null || book.chapters.isEmpty()) {
            return;
        }
        final int target = Math.max(0, Math.min(idx, book.chapters.size() - 1));
        releaseMp();
        try {
            mp = new MediaPlayer();
            mp.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build());
            mp.setDataSource(book.chapters.get(target).path);
            mp.setOnPreparedListener(new MediaPlayer.OnPreparedListener() {
                @Override
                public void onPrepared(MediaPlayer player) {
                    long dur = player.getDuration();
                    boolean changed = false;
                    if (dur > 0 && book.chapters.get(target).durationMs != dur) {
                        book.chapters.get(target).durationMs = dur;
                        changed = true;
                    }
                    if (changed) {
                        reflowChapters();
                    }
                    applySpeed();
                    player.seekTo((int) Math.max(0, positionMs));
                    player.start();
                    isPlaying = true;
                    if (wakeLock != null) {
                        wakeLock.acquire();
                    }
                    if (AppSP.get().audioSleepMin > 0 && sleepFinishAt == 0) {
                        sleepFinishAt = System.currentTimeMillis() + AppSP.get().audioSleepMin * 60 * 1000L;
                    }
                    showNotification();
                }
            });
            mp.setOnCompletionListener(new MediaPlayer.OnCompletionListener() {
                @Override
                public void onCompletion(MediaPlayer player) {
                    isPlaying = false;
                    saveProgress(0);
                    if (book != null && target < book.chapters.size() - 1) {
                        book.chapterIdx = target + 1;
                        book.positionMs = 0;
                        openChapter(book.chapterIdx, 0);
                    } else {
                        /* end of book: park at the beginning for a replay */
                        if (book != null) {
                            book.chapterIdx = 0;
                            book.positionMs = 0;
                            saveProgress(0);
                        }
                        releaseMp();
                        abandonFocus();
                        if (wakeLock != null) {
                            wakeLock.release();
                        }
                        showNotification();
                    }
                }
            });
            mp.setOnErrorListener(new MediaPlayer.OnErrorListener() {
                @Override
                public boolean onError(MediaPlayer player, int what, int extra) {
                    android.util.Log.e(TAG, "MediaPlayer error what=" + what + " extra=" + extra);
                    isPlaying = false;
                    showNotification();
                    return true;
                }
            });
            mp.prepareAsync();
            book.chapterIdx = target;
            book.positionMs = Math.max(0, positionMs);
        } catch (Exception e) {
            LOG.e(e);
            isPlaying = false;
            releaseMp();
        }
    }

    /** Recompute chapter start offsets after a duration was learned. */
    void reflowChapters() {
        if (book == null) {
            return;
        }
        long start = 0;
        for (AudioChapter c : book.chapters) {
            c.startMs = start;
            start += Math.max(0, c.durationMs);
        }
        AudioBooks.get().updateChapters(book.path, new ArrayList<AudioChapter>(book.chapters),
                book.totalDurationMs());
    }

    void playInner() {
        if (mp == null) {
            if (book != null) {
                openChapter(book.chapterIdx, book.positionMs);
            }
            return;
        }
        if (!requestFocus()) {
            return;
        }
        try {
            applySpeed();
            mp.start();
            isPlaying = true;
            if (wakeLock != null && !wakeLock.isHeld()) {
                wakeLock.acquire();
            }
            if (AppSP.get().audioSleepMin > 0 && sleepFinishAt == 0) {
                sleepFinishAt = System.currentTimeMillis() + AppSP.get().audioSleepMin * 60 * 1000L;
            }
        } catch (Exception e) {
            LOG.e(e);
        }
        showNotification();
    }

    void pauseInner() {
        try {
            if (mp != null && mp.isPlaying()) {
                book.positionMs = mp.getCurrentPosition();
                mp.pause();
            }
        } catch (Exception e) {
            LOG.e(e);
        }
        isPlaying = false;
        saveProgress(book != null ? book.positionMs : 0);
        if (wakeLock != null) {
            wakeLock.release();
        }
    }

    void togglePlayPause() {
        if (isPlaying) {
            pauseInner();
        } else {
            playInner();
        }
    }

    void next() {
        if (book == null) {
            return;
        }
        if (book.chapterIdx < book.chapters.size() - 1) {
            book.chapterIdx++;
            book.positionMs = 0;
            openChapter(book.chapterIdx, 0);
        }
    }

    void prev() {
        if (book == null) {
            return;
        }
        if (book.chapterIdx > 0) {
            book.chapterIdx--;
            book.positionMs = 0;
            openChapter(book.chapterIdx, 0);
        }
    }

    /** Whole-book seek; resolves the chapter containing the position. */
    public void seekWhole(long wholeMs) {
        if (book == null || book.chapters.isEmpty()) {
            return;
        }
        int target = 0;
        for (int i = 0; i < book.chapters.size(); i++) {
            if (book.chapters.get(i).startMs <= wholeMs) {
                target = i;
            }
        }
        long offset = wholeMs - book.chapters.get(target).startMs;
        if (target == book.chapterIdx && mp != null && isPlaying) {
            try {
                mp.seekTo((int) Math.max(0, offset));
                book.positionMs = offset;
                return;
            } catch (Exception e) {
                LOG.e(e);
            }
        }
        book.chapterIdx = target;
        book.positionMs = Math.max(0, offset);
        openChapter(book.chapterIdx, book.positionMs);
    }

    public void setSpeed(float speed) {
        AppSP.get().audioSpeed = speed;
        AppSP.get().save();
        applySpeed();
    }

    /** Restart the sleep window from now (minutes; 0 cancels). */
    public void resetSleep(int minutes) {
        sleepFinishAt = minutes > 0 ? System.currentTimeMillis() + minutes * 60 * 1000L : 0;
    }

    public long sleepFinishAt() {
        return sleepFinishAt;
    }

    void saveProgress(long positionMs) {
        if (book == null) {
            return;
        }
        book.positionMs = Math.max(0, positionMs);
        AudioBooks.get().updateProgress(book.path, book.chapterIdx, book.positionMs);
    }

    void releaseMp() {
        try {
            if (mp != null) {
                mp.stop();
                mp.release();
            }
        } catch (Exception e) {
            LOG.e(e);
        }
        mp = null;
        isPlaying = false;
    }

    void stopBook() {
        saveProgress(book != null ? book.positionMs : 0);
        releaseMp();
        abandonFocus();
        if (wakeLock != null) {
            wakeLock.release();
        }
        showNotification();
        stopForeground(true);
        foregroundStarted = false;
        stopSelf();
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        saveProgress(book != null ? book.positionMs : 0);
        super.onTaskRemoved(rootIntent);
    }

    @Override
    public void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        saveProgress(book != null ? book.positionMs : 0);
        releaseMp();
        abandonFocus();
        if (session != null) {
            try {
                session.release();
            } catch (Exception e) {
                LOG.e(e);
            }
            session = null;
        }
        if (wakeLock != null) {
            wakeLock.release();
        }
        instance = null;
        super.onDestroy();
    }

    /* ---- 1s tick: sleep timer + periodic progress save ---- */
    final Runnable tick = new Runnable() {
        @Override
        public void run() {
            long now = System.currentTimeMillis();
            if (sleepFinishAt > 0 && isPlaying && now >= sleepFinishAt) {
                sleepFinishAt = 0;
                pauseInner();
                showNotification();
            }
            if (isPlaying && book != null && mp != null) {
                try {
                    book.positionMs = mp.getCurrentPosition();
                } catch (Exception e) {
                    LOG.e(e);
                }
                if (now - lastSaveAt > 5000) {
                    lastSaveAt = now;
                    saveProgress(book.positionMs);
                }
            }
            handler.postDelayed(this, 1000);
        }
    };

    /* ---- media notification ---- */
    void showNotification() {
        if (book == null) {
            return;
        }
        try {
            PendingIntent contentIntent = PendingIntent.getActivity(this, 2,
                    new Intent(this, AudioBooksActivity.class),
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            PendingIntent playPause = PendingIntent.getService(this, 3,
                    new Intent(this, AudioBookService.class).setAction(ACTION_PLAY_PAUSE),
                    PendingIntent.FLAG_IMMUTABLE);
            PendingIntent next = PendingIntent.getService(this, 4,
                    new Intent(this, AudioBookService.class).setAction(ACTION_NEXT),
                    PendingIntent.FLAG_IMMUTABLE);
            PendingIntent prev = PendingIntent.getService(this, 5,
                    new Intent(this, AudioBookService.class).setAction(ACTION_PREV),
                    PendingIntent.FLAG_IMMUTABLE);
            PendingIntent stop = PendingIntent.getService(this, 6,
                    new Intent(this, AudioBookService.class).setAction(ACTION_STOP),
                    PendingIntent.FLAG_IMMUTABLE);

            String chapterText = book.chapters.isEmpty() ? ""
                    : getString(R.string.audio_chapters) + " " + (book.chapterIdx + 1) + "/" + book.chapters.size()
                            + " \u00b7 " + AudioBooks.formatTime(book.wholePositionMs());

            NotificationCompat.Builder builder = new NotificationCompat.Builder(this, CHANNEL_ID)
                    .setSmallIcon(R.drawable.glyphicons_smileys_100_headphones)
                    .setContentTitle(book.title)
                    .setContentText(chapterText)
                    .setContentIntent(contentIntent)
                    .setOngoing(true)
                    .setSilent(true)
                    .setOnlyAlertOnce(true)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .addAction(R.drawable.glyphicons_173_rewind, getString(R.string.audio_prev), prev)
                    .addAction(isPlaying ? R.drawable.glyphicons_174_pause : R.drawable.glyphicons_175_play,
                            getString(R.string.audio_play_pause), playPause)
                    .addAction(R.drawable.glyphicons_177_forward, getString(R.string.audio_next), next)
                    .setStyle(new androidx.media.app.NotificationCompat.MediaStyle()
                            .setShowActionsInCompactView(0, 1, 2));
            if (isPlaying) {
                builder.addAction(R.drawable.glyphicons_599_menu_close, getString(R.string.stop), stop);
            }
            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            nm.notify(NOT_ID, builder.build());
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    @TargetApi(26)
    static void initChannel(Context context) {
        if (Build.VERSION.SDK_INT < 26) {
            return;
        }
        try {
            NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
            NotificationChannel channel = new NotificationChannel(CHANNEL_ID,
                    context.getString(R.string.audio_library), NotificationManager.IMPORTANCE_LOW);
            channel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            nm.createNotificationChannel(channel);
        } catch (Exception e) {
            LOG.e(e);
        }
    }

}
