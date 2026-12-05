package com.foobnix.pdf.info;

import com.foobnix.android.utils.IO;
import com.foobnix.android.utils.LOG;
import com.foobnix.model.AppProfile;

import org.librera.JSONArray;
import org.librera.LinkedJSONObject;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;

/**
 * P2: audiobook library (Android side of the HarmonyOS AudioBooks model).
 * Kept deliberately out of the WebDAV sync family (no SYNC_FOLDER entry),
 * mirroring the HarmonyOS preference that is not synced either.
 *
 * Storage: DOWNLOADS_DIR/Librera/AudioBooks/audiobooks.json
 * {"books":[{path,title,author,durationMs,positionMs,chapterIdx,lastPlayed,
 *            chapters:[{title,path,startMs,durationMs}]}]}
 *
 * A single audio file imports as a one-chapter book; a folder imports with
 * one chapter per audio file (natural-sorted). Chapter durations are filled
 * in on first playback and written back so the whole-book timeline works
 * without re-decoding.
 */
public class AudioBooks {

    private static final String TAG = "AudioBooks";
    public static final int MAX_BOOKS = 500;
    public static final String[] AUDIO_EXTS = {".mp3", ".m4a", ".aac", ".flac", ".wav", ".ogg", ".oga", ".opus"};

    public static class AudioChapter {
        public String title = "";
        public String path = "";
        public long startMs = 0;
        public long durationMs = 0;
    }

    public static class AudioBook {
        public String path = "";
        public String title = "";
        public String author = "";
        public long durationMs = 0;
        public long positionMs = 0; /* inside the current chapter */
        public int chapterIdx = 0;
        public String lastPlayed = "";

        public final List<AudioChapter> chapters = new ArrayList<AudioChapter>();

        /** Whole-book offset of the current chapter. */
        public long chapterStartMs() {
            if (chapters.isEmpty()) {
                return 0;
            }
            int idx = Math.max(0, Math.min(chapterIdx, chapters.size() - 1));
            return chapters.get(idx).startMs;
        }

        /** Total book duration (sum of known chapter durations). */
        public long totalDurationMs() {
            if (durationMs > 0) {
                return durationMs;
            }
            long total = 0;
            for (AudioChapter c : chapters) {
                total += Math.max(0, c.durationMs);
            }
            return total;
        }

        /** Whole-book position of the playback cursor. */
        public long wholePositionMs() {
            return chapterStartMs() + Math.max(0, positionMs);
        }
    }

    static AudioBooks instance = new AudioBooks();

    public static AudioBooks get() {
        return instance;
    }

    static File storeDir() {
        File d = new File(new File(AppProfile.DOWNLOADS_DIR, "Librera"), "AudioBooks");
        if (!d.exists()) {
            d.mkdirs();
        }
        return d;
    }

    static File storeFile() {
        return new File(storeDir(), "audiobooks.json");
    }

    /** Directory that receives copies of single-file imports. */
    public static File importCopyDir() {
        File d = new File(storeDir(), "Files");
        if (!d.exists()) {
            d.mkdirs();
        }
        return d;
    }

    public synchronized List<AudioBook> load() {
        List<AudioBook> result = new ArrayList<AudioBook>();
        try {
            LinkedJSONObject root = IO.readJsonObject(storeFile());
            JSONArray arr = root.optJSONArray("books");
            if (arr == null) {
                return result;
            }
            for (int i = 0; i < arr.length(); i++) {
                try {
                    LinkedJSONObject o = arr.getJSONObject(i);
                    AudioBook b = new AudioBook();
                    b.path = o.optString("path");
                    b.title = o.optString("title");
                    b.author = o.optString("author");
                    b.durationMs = o.optLong("durationMs");
                    b.positionMs = o.optLong("positionMs");
                    b.chapterIdx = o.optInt("chapterIdx");
                    b.lastPlayed = o.optString("lastPlayed");
                    JSONArray chs = o.optJSONArray("chapters");
                    if (chs != null) {
                        for (int k = 0; k < chs.length(); k++) {
                            LinkedJSONObject c = chs.getJSONObject(k);
                            AudioChapter ch = new AudioChapter();
                            ch.title = c.optString("title");
                            ch.path = c.optString("path");
                            ch.startMs = c.optLong("startMs");
                            ch.durationMs = c.optLong("durationMs");
                            b.chapters.add(ch);
                        }
                    }
                    result.add(b);
                } catch (Exception row) {
                    LOG.e(row);
                }
            }
        } catch (Exception e) {
            LOG.e(e);
        }
        return result;
    }

    public synchronized void save(List<AudioBook> books) {
        try {
            LinkedJSONObject root = new LinkedJSONObject();
            JSONArray arr = new JSONArray();
            for (AudioBook b : books) {
                LinkedJSONObject o = new LinkedJSONObject();
                o.put("path", b.path);
                o.put("title", b.title);
                o.put("author", b.author);
                o.put("durationMs", b.durationMs);
                o.put("positionMs", b.positionMs);
                o.put("chapterIdx", b.chapterIdx);
                o.put("lastPlayed", b.lastPlayed);
                JSONArray chs = new JSONArray();
                for (AudioChapter c : b.chapters) {
                    LinkedJSONObject co = new LinkedJSONObject();
                    co.put("title", c.title);
                    co.put("path", c.path);
                    co.put("startMs", c.startMs);
                    co.put("durationMs", c.durationMs);
                    chs.put(co);
                }
                o.put("chapters", chs);
                arr.put(o);
            }
            root.put("books", arr);
            IO.writeObjSync(storeFile(), root);
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    /** Add (or replace) a book, keeping the list capped. */
    public synchronized boolean add(AudioBook book) {
        List<AudioBook> books = load();
        List<AudioBook> next = new ArrayList<AudioBook>();
        for (AudioBook b : books) {
            if (!b.path.equals(book.path)) {
                next.add(b);
            }
        }
        next.add(0, book); /* newest first */
        while (next.size() > MAX_BOOKS) {
            next.remove(next.size() - 1);
        }
        save(next);
        return true;
    }

    public synchronized void remove(String path) {
        List<AudioBook> books = load();
        List<AudioBook> next = new ArrayList<AudioBook>();
        for (AudioBook b : books) {
            if (!b.path.equals(path)) {
                next.add(b);
            }
        }
        save(next);
    }

    /** Persist the playback cursor. */
    public synchronized void updateProgress(String path, int chapterIdx, long positionMs) {
        List<AudioBook> books = load();
        for (AudioBook b : books) {
            if (b.path.equals(path)) {
                b.chapterIdx = chapterIdx;
                b.positionMs = Math.max(0, positionMs);
                b.lastPlayed = nowStamp();
                save(books);
                return;
            }
        }
    }

    /** Persist durations/start offsets learned during the first playback. */
    public synchronized void updateChapters(String path, List<AudioChapter> chapters, long totalMs) {
        List<AudioBook> books = load();
        for (AudioBook b : books) {
            if (b.path.equals(path)) {
                b.chapters.clear();
                b.chapters.addAll(chapters);
                b.durationMs = totalMs;
                save(books);
                return;
            }
        }
    }

    static String nowStamp() {
        java.text.DateFormat f = new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US);
        return f.format(new java.util.Date());
    }

    public static boolean isAudioFile(File f) {
        if (f == null || !f.isFile()) {
            return false;
        }
        String name = f.getName().toLowerCase(Locale.US);
        for (String ext : AUDIO_EXTS) {
            if (name.endsWith(ext)) {
                return true;
            }
        }
        return false;
    }

    /** Chapter list for a file (single) or a folder (audio files inside). */
    public static List<AudioChapter> chaptersFor(File f) {
        List<AudioChapter> chapters = new ArrayList<AudioChapter>();
        if (f == null) {
            return chapters;
        }
        if (f.isFile()) {
            AudioChapter c = new AudioChapter();
            c.title = ExtUtils.getFileName(f.getPath());
            c.path = f.getPath();
            chapters.add(c);
            return chapters;
        }
        File[] files = f.listFiles();
        if (files == null) {
            return chapters;
        }
        List<File> audio = new ArrayList<File>();
        for (File child : files) {
            if (isAudioFile(child)) {
                audio.add(child);
            }
        }
        Collections.sort(audio, new Comparator<File>() {
            @Override
            public int compare(File a, File b) {
                return naturalCompare(a.getName(), b.getName());
            }
        });
        for (File a : audio) {
            AudioChapter c = new AudioChapter();
            c.title = ExtUtils.getFileName(a.getPath());
            c.path = a.getPath();
            chapters.add(c);
        }
        return chapters;
    }

    /** Build a library entry (no durations yet — they fill in on play). */
    public static AudioBook createBook(File f, List<AudioChapter> chapters) {
        AudioBook b = new AudioBook();
        b.path = f.getPath();
        b.title = f.isDirectory() ? f.getName() : ExtUtils.getFileNameWithoutExt(f.getName());
        b.chapters.addAll(chapters);
        long start = 0;
        for (AudioChapter c : b.chapters) {
            c.startMs = start;
            /* duration unknown until first playback; assume nothing */
        }
        b.lastPlayed = nowStamp();
        return b;
    }

    public static String formatTime(long ms) {
        long s = Math.max(0, ms / 1000);
        return String.format(Locale.US, "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60);
    }

    /** Digit-aware filename compare ("ch2" < "ch10"). */
    public static int naturalCompare(String a, String b) {
        String la = a.toLowerCase(Locale.US);
        String lb = b.toLowerCase(Locale.US);
        int i = 0, j = 0;
        while (i < la.length() && j < lb.length()) {
            char ca = la.charAt(i), cb = lb.charAt(j);
            if (Character.isDigit(ca) && Character.isDigit(cb)) {
                long na = 0, nb = 0;
                int si = i, sj = j;
                while (i < la.length() && Character.isDigit(la.charAt(i))) {
                    na = na * 10 + (la.charAt(i) - '0');
                    i++;
                }
                while (j < lb.length() && Character.isDigit(lb.charAt(j))) {
                    nb = nb * 10 + (lb.charAt(j) - '0');
                    j++;
                }
                if (na != nb) {
                    return na < nb ? -1 : 1;
                }
                /* equal numeric values: shorter digit-run first */
                if ((i - si) != (j - sj)) {
                    return (i - si) < (j - sj) ? -1 : 1;
                }
            } else {
                if (ca != cb) {
                    return ca < cb ? -1 : 1;
                }
                i++;
                j++;
            }
        }
        return la.length() - lb.length();
    }

}
