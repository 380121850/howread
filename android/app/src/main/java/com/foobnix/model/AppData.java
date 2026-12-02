package com.foobnix.model;

import static com.foobnix.model.AppProfile.SYNC_FOLDER_DEVICE_PROFILE;

import android.net.Uri;

import com.foobnix.LibreraApp;
import com.foobnix.android.utils.Apps;
import com.foobnix.android.utils.IO;
import com.foobnix.android.utils.LOG;
import com.foobnix.android.utils.TxtUtils;
import com.foobnix.dao2.FileMeta;
import com.foobnix.pdf.info.AppsConfig;
import com.foobnix.pdf.info.Clouds;
import com.foobnix.pdf.info.ExtUtils;
import com.foobnix.pdf.info.FileMetaComparators;
import com.foobnix.pdf.info.io.SearchCore;
import com.foobnix.pdf.info.widget.RecentUpates;
import com.foobnix.pdf.search.activity.msg.NotifyAllFragments;
import com.foobnix.ui2.AppDB;
import com.foobnix.ui2.FileMetaCore;
import com.foobnix.ui2.adapter.FileMetaAdapter;

import org.ebookdroid.common.settings.books.SharedBooks;
import org.greenrobot.eventbus.EventBus;
import org.librera.JSONArray;
import org.librera.JSONException;
import org.librera.LinkedJSONObject;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public class AppData {

    public static final int LIMIT = 3;
    static AppData inst = new AppData();

    public static AppData get() {
        return inst;
    }

    public static boolean contains(List<FileMeta> list, String path) {
        for (FileMeta f : list) {
            if (ExtUtils.getFileName(f.getPath()).equals(ExtUtils.getFileName(path))) {
                return true;
            }
        }
        return false;

    }

    public static List<SimpleMeta> getSimpleMeta(File file) {
        List<SimpleMeta> list = new ArrayList<>();
        readSimpleMeta1(list, file, true);
        return list;
    }

    public static void addSimpleMeta(List<SimpleMeta> list, File file) {
        readSimpleMeta1(list, file, false);
    }

    private static void readSimpleMeta1(List<SimpleMeta> list, File file, boolean clear) {
        if (clear) {
            list.clear();
        }
        if (!file.exists()) {
            return;
        }

        String in = IO.readString(file);
        if (TxtUtils.isEmpty(in)) {
            return;
        }

        try {
            JSONArray array = new JSONArray(in);
            for (int i = 0; i < array.length(); i++) {
                final LinkedJSONObject it = array.getJSONObject(i);
                SimpleMeta meta = new SimpleMeta();
                meta.name = it.optString(SimpleMeta.JSON_NAME);
                meta.path = it.optString(SimpleMeta.JSON_PATH);
                meta.time = it.optLong(SimpleMeta.JSON_TIME);
                meta.file = file;
                list.add(meta);
            }
        } catch (Exception e) {
            LOG.e(e);
        }

    }

    public static void writeSimpleMeta(List<SimpleMeta> list, File file) {
        JSONArray array = new JSONArray();
        for (SimpleMeta meta : list) {
            LinkedJSONObject o = new LinkedJSONObject();
            try {
                o.put(SimpleMeta.JSON_NAME, meta.name);
                o.put(SimpleMeta.JSON_PATH, meta.path);
                o.put(SimpleMeta.JSON_TIME, meta.time);
            } catch (JSONException e) {
                LOG.e(e);
            }
            array.put(o);
            LOG.d("writeSimpleMeta", o);
        }

        IO.writeObjSync(file, array);

    }

    public static List<SimpleMeta> convert(List<String> list) {
        List<SimpleMeta> res = new ArrayList<>();
        for (String string : list) {
            res.add(new SimpleMeta(string));
        }
        return res;

    }

    public static File getTestFileName() {

        File
                logFile =
                new File(AppProfile.syncTestFolder, Apps.getApplicationName(LibreraApp.context) + "_" + Apps.getVersionName(LibreraApp.context) + "_" + AppsConfig.MUPDF_FZ_VERSION + "t+_" + System.currentTimeMillis() + ".txt");
        return logFile;

    }

    public Map<String, String> getWebDictionaries(String input) {
        return getDictionaries(input, AppProfile.APP_WEB_DICT);
    }

    public Map<String, String> getWebSearch(String input) {
        return getDictionaries(input, AppProfile.APP_WEB_SEARCH);

    }

    private Map<String, String> getDictionaries(String input, String resName) {
        final Map<String, String> providers = new LinkedHashMap<>();
        String ln = AppState.get().toLang;
        String from = AppState.get().fromLang;
        String text = Uri.encode(input);

        List<SimpleMeta> allDict = AppData.get().getAll(resName);
        for (SimpleMeta it : allDict) {
            String path = it.getPath();
            String name = it.getName();
            if (TxtUtils.isEmpty(name) || name.startsWith("_")) {
                continue;
            }

            try {
                path = String.format(path, text); //1 text
            } catch (Exception e) {
                try {
                    path = String.format(path, from, text); //2 from, text
                } catch (Exception e1) {
                    try {
                        path = String.format(path, from, ln, text);//3 from, to, text
                    } catch (Exception e2) {
                        LOG.e(e2);
                        continue;
                    }
                }
            }
            LOG.d("getDictionaries", name, path);
            providers.put(name, path);
        }

        return providers;

    }

    public synchronized void add(SimpleMeta s, File file) {
        recentCacheTime = 0;
        List<SimpleMeta> current = getSimpleMeta(file);

        final SimpleMeta syncMeta = SimpleMeta.SyncSimpleMeta(s);
        current.remove(syncMeta);
        current.add(syncMeta);

        writeSimpleMeta(current, file);
        LOG.d("Objects-save-add", "SAVE Recent", s.getPath(), file.getPath(), s.time);
        RecentUpates.updateAll();
    }

    public synchronized void removeIt(SimpleMeta s) {
        List<SimpleMeta> res = getSimpleMeta(s.file);
        res.remove(s);
        writeSimpleMeta(res, s.file);
        LOG.d("AppData removeFavorite", s.getPath());
    }

    public void removeAll(FileMeta meta, String name) {
        recentCacheTime = 0;
        final List<File> allFiles = AppProfile.getAllFiles(name);
        for (File file : allFiles) {
            List<SimpleMeta> res = getSimpleMeta(file);
            boolean find = false;
            final Iterator<SimpleMeta> iterator = res.iterator();
            while (iterator.hasNext()) {
                SimpleMeta it = iterator.next();
                if (ExtUtils.getFileName(it.getPath()).equals(ExtUtils.getFileName(meta.getPath()))) {
                    iterator.remove();
                    find = true;
                }
            }
            if (find) {
                writeSimpleMeta(res, file);
            }
        }
        RecentUpates.updateAll();
    }

    public void removeRecent(FileMeta meta) {
        LOG.d("removeRecent", meta.getPath());
        // deletion must survive the meta union sync
        com.foobnix.remote.RemoteTombstones.add(
                com.foobnix.remote.RemoteTombstones.TOMB_RECENT + meta.getPath());
        removeAll(meta, AppProfile.APP_RECENT_JSON);
        EventBus.getDefault()
                .post(new NotifyAllFragments());
        // 主动删除：立即安排一次配置同步（防抖与频率阈值由 notifyConfigChanged 统一裁决）
        com.foobnix.webdav.WebDavSyncer.notifyConfigChanged(com.foobnix.LibreraApp.context);
    }

    public void removeFavorite(FileMeta meta) {
        // deletion must survive the meta union sync
        com.foobnix.remote.RemoteTombstones.add(
                com.foobnix.remote.RemoteTombstones.TOMB_FAVORITE + meta.getPath());
        removeAll(meta, AppProfile.APP_FAVORITE_JSON);
        EventBus.getDefault()
                .post(new NotifyAllFragments());
        // 主动删除：立即安排一次配置同步（防抖与频率阈值由 notifyConfigChanged 统一裁决）
        com.foobnix.webdav.WebDavSyncer.notifyConfigChanged(com.foobnix.LibreraApp.context);
    }
    public void removeFavorite(String path) {
        // delegate to the FileMeta overload so the deletion carries its sync
        // tombstone — a bare removal here resurrected on the next meta-union
        // sync (the server copy was merged back and re-published)
        removeFavorite(new FileMeta(path));
    }

    public void removeExcluded(FileMeta meta) {
        removeAll(meta, AppProfile.APP_EXCLUDE_JSON);
    }

    /**
     * Library-refresh purge (书库刷新后同步清理): entries for books that are
     * NOT in the given library path set are removed from app-Recent.json and
     * app-Favorite.json — across EVERY device-profile copy, matched by exact
     * path (removeAll matches by file NAME and could hit a different
     * folder's same-named book). Remote (remote://), cloud and folder
     * entries are always kept. Called after the scan has rebuilt the library
     * (SearchAllBooksWorker / CheckDeletedBooksWorker).
     *
     * @return the number of purged entries
     */
    public synchronized int purgeNonLibrary(java.util.Set<String> libraryPaths) {
        int removed = 0;
        try {
            removed += purgeList(AppProfile.APP_RECENT_JSON, libraryPaths);
            removed += purgeList(AppProfile.APP_FAVORITE_JSON, libraryPaths);
        } catch (Exception e) {
            LOG.e(e);
        }
        if (removed > 0) {
            invalidateListCache();
            RecentUpates.updateAll();
        }
        LOG.d("purgeNonLibrary", "removed", removed, "of", libraryPaths.size());
        return removed;
    }

    private int purgeList(String name, java.util.Set<String> libraryPaths) {
        int removed = 0;
        final List<File> allFiles = AppProfile.getAllFiles(name);
        for (File file : allFiles) {
            List<SimpleMeta> res = getSimpleMeta(file);
            boolean changed = false;
            final Iterator<SimpleMeta> iterator = res.iterator();
            while (iterator.hasNext()) {
                SimpleMeta it = iterator.next();
                // normalize to the same /sdcard form the DB/library set uses:
                // comparing the raw internal-storage:/storage/... form dropped
                // every recent/favorite entry whose shape differed (and the
                // deleteBy below then missed the DB row)
                String path = com.foobnix.model.MyPath.canonicalize(
                        SimpleMeta.SyncSimpleMeta(it).getPath());
                if (com.foobnix.remote.RemoteBook.isRemotePathLoose(path)
                        || Clouds.isCloud(path) || Clouds.isCloudFile(path)
                        || new File(path).isDirectory()) {
                    continue;
                }
                if (!libraryPaths.contains(path)) {
                    iterator.remove();
                    changed = true;
                    removed++;
                    AppDB.get().deleteBy(path);
                    LOG.d("purgeList", "drop", path);
                }
            }
            if (changed) {
                writeSimpleMeta(res, file);
            }
        }
        return removed;
    }

    public void clearAll(String name) {
        recentCacheTime = 0;
        final List<File> allFiles = AppProfile.getAllFiles(name);
        for (File file : allFiles) {
            writeSimpleMeta(new ArrayList<>(), file);
        }
        RecentUpates.updateAll();
    }

    private List<SimpleMeta> getAll(String name) {
        List<SimpleMeta> result = new ArrayList<>();
        final List<File> allFiles = AppProfile.getAllFiles(name);
        for (File file : allFiles) {
            addSimpleMeta(result, file);
        }
        return result;
    }

    public void addRecent(SimpleMeta simpleMeta) {
        // (re)adding clears the deletion marker, or the sync filter would
        // drop it again
        com.foobnix.remote.RemoteTombstones.clear(
                com.foobnix.remote.RemoteTombstones.TOMB_RECENT + simpleMeta.getPath());
        if (simpleMeta.time == 0) {
            simpleMeta.time = System.currentTimeMillis();
        }
        add(simpleMeta, AppProfile.syncRecent);
    }

    public void addFavorite(SimpleMeta simpleMeta) {
        com.foobnix.remote.RemoteTombstones.clear(
                com.foobnix.remote.RemoteTombstones.TOMB_FAVORITE + simpleMeta.getPath());
        add(simpleMeta, AppProfile.syncFavorite);
        EventBus.getDefault()
                .post(new NotifyAllFragments());
        // 主动收藏：立即安排一次配置同步（addRecent 开书热路径除外，随周期轮同步）
        com.foobnix.webdav.WebDavSyncer.notifyConfigChanged(com.foobnix.LibreraApp.context);
    }

    public void addExclue(String path) {
        add(new SimpleMeta(path), AppProfile.syncExclude);


    }

    public void clearFavorites() {
        tombAll(AppProfile.APP_FAVORITE_JSON, com.foobnix.remote.RemoteTombstones.TOMB_FAVORITE);
        clearAll(AppProfile.APP_FAVORITE_JSON);
        com.foobnix.webdav.WebDavSyncer.notifyConfigChanged(com.foobnix.LibreraApp.context);
    }

    public void clearRecents() {
        tombAll(AppProfile.APP_RECENT_JSON, com.foobnix.remote.RemoteTombstones.TOMB_RECENT);
        clearAll(AppProfile.APP_RECENT_JSON);
        com.foobnix.webdav.WebDavSyncer.notifyConfigChanged(com.foobnix.LibreraApp.context);
    }

    /** Marks every current entry of a meta list deleted (clear-all flows):
     * the union sync would otherwise bring all of them back. */
    private void tombAll(String name, String prefix) {
        try {
            for (SimpleMeta s : getAll(name)) {
                com.foobnix.remote.RemoteTombstones.add(prefix + s.getPath());
            }
        } catch (Exception e) {
            LOG.e(e);
        }
    }

    /**
     * Drops the in-memory list caches so the next UI read reflects files
     * rewritten outside of AppData (the WebDAV sync merge writes
     * app-Recent/app-Favorite directly).
     */
    public void invalidateListCache() {
        recentCacheTime = 0;
        recentCache = new ArrayList<FileMeta>();
    }

    public  List<FileMeta> getAllSyncBooks() {
        List<FileMeta> res = new ArrayList<>();

        SearchCore.search(res, AppProfile.SYNC_FOLDER_BOOKS, ExtUtils.browseExts);

        Collections.sort(res, FileMetaComparators.BY_SYNC_DATE);
        Collections.reverse(res);
        return res;
    }

    public List<FileMeta> getAllFavoriteFiles(boolean updateProgress) {

        LOG.d("getAllFavoriteFiles", "getAllFavoriteFiles-check", updateProgress);

        List<SimpleMeta> favorites = getAll(AppProfile.APP_FAVORITE_JSON);

        List<FileMeta> res = new ArrayList<>();

        AppDB.get().clearAllFavorites();

        for (SimpleMeta s : favorites) {
            s = SimpleMeta.SyncSimpleMeta(s);

            if (new File(s.getPath()).isFile() || Clouds.isCloudFile(s.getPath())) {
                FileMeta meta = AppDB.get().getOrCreate(s.getPath());
                meta.setIsStar(true);
                meta.setIsStarTime(s.time);
                // 用户策略：本地收藏书只有位于勾选的书库文件夹之下才是书架书；
                // 网络/云收藏不随本地文件夹变化。否则收藏会把已删除/未勾选
                // 文件夹里的书重新立回书架（隐藏的副作用泄漏）。
                meta.setIsSearchBook(isShelfEligible(meta.getPath()));
                meta.setCusType(null);
                res.remove(meta);
                res.add(meta);
                AppDB.get().update(meta);
            }
        }
        if (updateProgress) {
            SharedBooks.updateProgress(res, false, LIMIT);
        }
        try {
            Collections.sort(res, FileMetaComparators.BY_DATE);
        } catch (Exception e) {
            LOG.e(e);
        }

        Collections.reverse(res);
        return res;
    }

    public List<FileMeta> getAllFavoriteFolders() {
        List<SimpleMeta> favorites = getAll(AppProfile.APP_FAVORITE_JSON);

        List<FileMeta> res = new ArrayList<>();
        for (SimpleMeta s : favorites) {

            if (new File(s.getPath()).isDirectory() || Clouds.isCloudDir(s.getPath())) {
                FileMeta meta = AppDB.get().getOrCreate(s.getPath());
                meta.setIsStar(true);
                meta.setPathTxt(ExtUtils.getFileName(s.getPath()));
                meta.setIsSearchBook(false);
                meta.setIsStarTime(s.time);
                meta.setCusType(FileMetaAdapter.DISPLAY_TYPE_DIRECTORY);
                res.add(meta);
            }
        }

        Collections.sort(res, FileMetaComparators.BY_DATE);
        Collections.reverse(res);
        return res;
    }

    public List<SimpleMeta> getAllTextReplaces() {
        File rFile = new File(SYNC_FOLDER_DEVICE_PROFILE, AppProfile.APP_TEXT_REPLACEMENT);
        List<SimpleMeta> items = new ArrayList<>();
        addSimpleMeta(items, rFile);

        Collections.sort(items, FileMetaComparators.BY_DATE_SIMPLE_META);
        return items;
    }

    public long calculateHash(List<SimpleMeta> items) {
        long hash = 0;
        for (SimpleMeta it : items) {
            hash += it.name.hashCode() + it.path.hashCode();
        }
        hash += ("" + AppState.get().isEnableTextReplacement).hashCode();
        return hash;
    }

    public void saveAllTextReplaces(List<SimpleMeta> list) {
        File rFile = new File(SYNC_FOLDER_DEVICE_PROFILE, AppProfile.APP_TEXT_REPLACEMENT);
        writeSimpleMeta(list, rFile);
    }

    public List<SimpleMeta> getAllRecentSimple() {
        return getAll(AppProfile.APP_RECENT_JSON);
    }

    List<FileMeta> recentCache = new ArrayList<FileMeta>();
    long recentCacheTime = 0;

    public List<FileMeta> getAllRecent(boolean updateProgress) {

        if (System.currentTimeMillis() - recentCacheTime < 2000) {
            LOG.d("getAllRecent", "getAllRecent-check cache");
            return recentCache;
        }
        LOG.d("getAllRecent", "getAllRecent-check update", updateProgress);

        List<SimpleMeta> recent = getAll(AppProfile.APP_RECENT_JSON);
        Collections.sort(recent, FileMetaComparators.SIMPLE_META_BY_TIME);

        LOG.d("getAllRecent");
        List<FileMeta> res = new ArrayList<>();

        for (SimpleMeta it : recent) {
            SimpleMeta s = SimpleMeta.SyncSimpleMeta(it);

            if (!com.foobnix.remote.RemoteBook.isRemotePath(s.getPath())
                    && !new File(s.getPath()).isFile()) {
                LOG.d("getAllRecent can't find file", s.getPath());
                continue;
            }

            FileMeta meta = AppDB.get().getOrCreate(s.getPath());
            if (res.contains(meta)) {
                continue;
            }
            if (updateProgress && TxtUtils.isEmpty(meta.getTitle())) {
                FileMetaCore.reUpdateIfNeed(meta);
            }

            meta.setIsRecentTime(s.time);
            res.add(meta);
        }

        if (updateProgress) {
            SharedBooks.updateProgress(res, false, LIMIT);
        }
        recentCacheTime = System.currentTimeMillis();
        recentCache = res;
        return res;
    }

    public List<SimpleMeta> getAllExcluded() {
        return getAll(AppProfile.APP_EXCLUDE_JSON);
    }

    public  List<FileMeta> getAllTestedBooks() {
        List<FileMeta> res = new ArrayList<>();
        File logFile = getTestFileName();

        try {
            BufferedReader read = new BufferedReader(new FileReader(logFile));
            String line;
            String prev = "";
            while ((line = read.readLine()) != null) {
                if (line.equals("Error")) {
                    res.add(new FileMeta(prev));
                }
                prev = line;
            }
            if (!"Finish".equals(prev)) {
                res.add(new FileMeta(prev));
            }
            read.close();
        } catch (Exception e) {
            LOG.e(e);
        }

        return res;
    }


    /** 书架归属判定（用户策略）：远程/云书恒可上架；本地书必须位于当前
     * 勾选的书库文件夹（localFolderSel，缺省勾选）之下。 */
    private boolean isShelfEligible(final String path) {
        try {
            if (com.foobnix.remote.RemoteBook.isRemotePathLoose(path)
                    || Clouds.isCloud(path) || Clouds.isCloudFile(path)) {
                return true;
            }
            final android.content.SharedPreferences sel = com.foobnix.LibreraApp.context
                    .getSharedPreferences("localFolderSel", android.content.Context.MODE_PRIVATE);
            final String np = org.ebookdroid.core.codec.AbstractCodecContext.normalizeStoragePath(path);
            for (final String rp : com.foobnix.android.utils.JsonDB.get(com.foobnix.pdf.info.model.BookCSS.get().searchPathsJson)) {
                if (rp == null || rp.trim().isEmpty() || !sel.getBoolean("local:" + rp, true)) {
                    continue;
                }
                final String nr = org.ebookdroid.core.codec.AbstractCodecContext.normalizeStoragePath(rp);
                if (np.equals(nr) || np.startsWith(nr.endsWith("/") ? nr : nr + "/")) {
                    return true;
                }
            }
        } catch (Exception e) {
            LOG.e(e);
        }
        return false;
    }
}
