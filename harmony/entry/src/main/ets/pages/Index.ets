import fs from '@ohos.file.fs';
import image from '@ohos.multimedia.image';
import router from '@ohos.router';
import picker from '@ohos.file.picker';
import util from '@ohos.util';
import common from '@ohos.app.ability.common';
import { systemShare } from '@kit.ShareKit';
import window from '@ohos.window';
import {
  version, openDocument, pageCount, renderPage, renderPageAsync,
  getText, searchText, searchDocument, getDocumentInfo, getToc, getPageSize, layoutDocument, closeDocument,
  getAnnotations, addHighlight, deleteAnnotation, saveDocument, isReflowable,
  RenderResult, TextRect, DocumentInfo, TocEntry, RenderOptions, CropRect, AnnotationInfo
} from 'libmupdf_napi.so';
import {
  saveRecentBook, getRecentBooks, getRecentBooksStarred, toggleStar,
  exportRecentBooks, replaceRecentBooks, setBookStatus, setBooksStatus,
  getRecentHidden, hideRecentBook, clearRecentBooks, unhideRecentBooks,
  RecentBook
} from '../model/ReadingProgress';
import { exportBookmarks, replaceBookmarks, getBookmarks, removeBookmark, addBookmark, clearBookmarkTombstonesFor, Bookmark } from '../model/Bookmarks';
import { OpenPrefetch } from '../model/OpenPrefetch';
import {
  loadSettings, saveSettings, defaultSettings, THEME_NAMES, ReaderSettings
} from '../model/Settings';
import {
  booksRoot, importBookUri, uniquePathInDir, exportBookToUser, exportBooksZip,
  publicDownloadSupported, requestPublicDownloadPermission, publicDownloadDir,
  migrateCacheBooks
} from '../model/BookStorage';
import { scanDeviceBooks, scanFolderBooks, importPathToDir, searchLibraryText, findMissingBooks, readCalibreMeta, ScanHit, LibSearchHit } from '../model/LibrarySearch';
import { DictProvider, DICT_KIND_DICT, DICT_KIND_SEARCH, DICT_LANGS, dictLangLabel, parseDictProviders, serializeDictProviders, validateDictUrl, newDictId, findDictProvider, firstEnabledDict } from '../model/WebDict';
import { initProfiles, listProfiles, createProfile, switchProfile, deleteProfile, getCurrentProfile, storeName, DEFAULT_PROFILE } from '../model/Profiles';
import { getTagList, addTagToBook, removeTagFromBook, addTagsToBooks, getSeriesList } from '../model/Tags';
import { getReadingStats, getDailyStats, getMonthlyStats, clearReadingStats, exportStatsSyncPayload, importStatsSyncPayload, ReadingStatsData, DayStat, MonthStat } from '../model/ReadingStats';
import { fetchOpdsFeed, fetchOpdsFile, OpdsEntry, OpdsFeed, OpdsAuth, OpdsAuthRequiredError, OpdsHttpError, OpdsDownloadResult } from '../model/Opds';
import { AudioBook, importAudioUri, upsertAudioBook, audioExtOk } from '../model/AudioBooks';
import { OpdsServer, DavServer, SmbServer, SftpServer, getOpdsServers, saveOpdsServer, removeOpdsServer, opdsKey, getDavServers, saveDavServer, removeDavServer, getSmbServers, saveSmbServer, removeSmbServer, getSftpServers, saveSftpServer, removeSftpServer, LibFolder, getLibFolders, saveLibFolders } from '../model/Servers';
import { DavAuth, DavUploadOutcome, davMkdir, davMove, davRemove, davPutFile, davErrorCodeKey } from '../model/DavWrite';
import { SmbTarget, SftpTarget, NetOutcome, smbMkdir, smbRemove, smbRename, smbPutFile,
  sftpMkdir, sftpRemove, sftpRename, sftpPutFile } from '../model/NetWrite';
import { parseBookmarkJson, buildBookmarkJson, mergeBookmarks, BookmarkImportResult } from '../model/BookmarkIO';
import { SyncConfig, SyncLogEntry, SYNC_CONFLICTS, defaultSyncConfig, loadSyncConfig, saveSyncConfig, exportNetworkSourcesPayload, importNetworkSourcesMerge, getSyncLog, runSync, testSyncConnection, syncAiProfiles, syncBookStateMark, davBrowseDirs, davCreateDir } from '../model/Sync';
import { AiConfig, AiMessage, loadAiConfig, saveAiConfig, chatCompletion, listModels, testChat, aiConfigReady, PROTOCOL_OPENAI, PROTOCOL_ANTHROPIC, PROTOCOL_GOOGLE, defaultUrl, lastTruncated } from '../model/AiClient';
import { AiVendorEntry, listVendors, activeVendorName, activeVendor, saveVendor, deleteVendor, exportAiPayload, importAiPayload, clearAiDeleted } from '../model/AiVendors';
import { addNote, getNotes, removeNote, exportAllNotes, replaceAllNotes, AiNote } from '../model/Notes';
import { biometricAvailable, startBiometricAuth } from '../model/Biometric';
import { PlaylistMeta, getAllPlaylists, createPlaylist, deletePlaylist, getPlaylistItems, updatePlaylist, addToPlaylist, exportPlaylistsPayload, importPlaylistsPayload } from '../model/Playlists';
import http from '@ohos.net.http';
import zlib from '@ohos.zlib';
import display from '@ohos.display';
import promptAction from '@ohos.promptAction';
import { KEY_PENDING_URI } from '../entryability/EntryAbility';
import { tlog } from '../model/TestLog';
import { debugLogIsOn, debugLogSetEnabled, debugLogClear, debugLogPath } from '../model/DebugLog';
import web_webview from '@ohos.web.webview';
import i18n from '@ohos.i18n';
import preferences from '@ohos.data.preferences';
import bundleManager from '@ohos.bundle.bundleManager';
import Want from '@ohos.app.ability.Want';
import { BUILD_TIME, IS_DEBUG_BUILD } from '../model/BuildInfo';
import { LANGS, LangOption, bcp47Of, nativeNameOf, migrateLangCode, localizedString, localizedStringByName, isRtlLang } from '../model/Lang';
import { initProState, isProUnlocked, purchasePro, restorePro, simulateRefund, stubPurchase,
  getChannelKind, getPurchaseTime, getOrderIdSuffix, ProPurchaseKind } from '../model/ProState';
import { initAds, bannerVisible, maybeShowInterstitial, bannerParams, loadOptions, displayOpts,
  bannerListener } from '../model/AdsService';
import { AutoAdComponent } from '@kit.AdsKit';
import { parseScanFormats, FORMAT_EXTS } from '../model/LibrarySearch';
import { isNativeConvertExt, convertForOpen, packFolderToCbz, listArchive, extractArchiveEntry, ArchiveEntry } from '../model/FormatConvert';
import { convertToHtml, isConvertibleExt } from '../model/DocConvert';
import {
  RemoteSession, RemoteFileSource, WebDavFileSource, SmbFileSource, SftpFileSource, RemoteBookRec, DavListEntry, RemoteCacheSettings, RemoteUriParts,
  loadRemoteCacheSettings, buildRemoteUri, parseRemoteUri, serverIdOf, sha256Hex,
  resolveWebDavServer, resolveSmbServer, resolveSftpServer, webdavListDir, basicAuthHeader,
  smbListDir, sftpListDir, sftpProbeFingerprint, sftpHomeOf, smbHostPort, sftpHostPort, epubIsEncrypted,
  fileExtOf, isDirectOpenExt, isSimpleFetchExt, isHeavyExt, isPageFormatExt, isEngineUnsupportedExt,
  checkRemoteMagic,
  BlockCacheStore, cachedPercent, remoteCacheTotalBytes, clearRemoteCacheBook, clearRemoteCacheAll, fixHostileExt,
  fetchWholeBookToCache, materializeBook, mobiIsEncrypted, upsertRemoteBook, removeRemoteBook, getRemoteBooks,
  isMeteredNetwork,
} from '../model/RemoteBook';

/* Round 7: module-level resources & constants (Android PrefFragment2 parity) */
const THEME_LABELS: Resource[] = [$r('app.string.set_theme_light'), $r('app.string.set_theme_dark'), $r('app.string.set_theme_oled'), $r('app.string.set_theme_ink')];
const TAB_ICONS: Resource[] = [$r('app.media.ic_home'), $r('app.media.ic_book_open'), $r('app.media.ic_folder'), $r('app.media.ic_settings')];
const TAB_NAMES: Resource[] = [$r('app.string.tab_home'), $r('app.string.tab_library'), $r('app.string.tab_my_files'), $r('app.string.tab_prefs')];
/* 0.9.50: 书架排序弹单 (Android SORT_BY order, SearchFragment2.sortByPopup) */
const SORT_IDS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13];
const SORT_LABELS: Resource[] = [$r('app.string.libsort_folder'), $r('app.string.libsort_filename'), $r('app.string.libsort_size'), $r('app.string.libsort_date'), $r('app.string.libsort_title'), $r('app.string.libsort_author'), $r('app.string.libsort_series'), $r('app.string.libsort_series_no'), $r('app.string.libsort_pages'), $r('app.string.libsort_ext'), $r('app.string.libsort_language'), $r('app.string.libsort_pubdate'), $r('app.string.libsort_publisher'), $r('app.string.libsort_recent')];
/* 0.9.50: 书架视图弹单 (SearchFragment2.popupMenu names/icons order; Android
 * 标签 reuses the 关键词 tags icon) */
const VIEW_IDS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
/* 0.9.70: recent page popup shows the 4 layout modes only (Android RecentFragment2) */
const RECENT_VIEW_IDS: number[] = [0, 1, 2, 3];
const VIEW_MENU_LABELS: Resource[] = [$r('app.string.vm_list'), $r('app.string.vm_compact'), $r('app.string.vm_grid'), $r('app.string.vm_cover'), $r('app.string.vm_shelf'), $r('app.string.vm_author'), $r('app.string.vm_genre'), $r('app.string.vm_series'), $r('app.string.vm_keywords'), $r('app.string.vm_language'), $r('app.string.vm_tags'), $r('app.string.vm_publisher'), $r('app.string.vm_pubdate')];
const VIEW_MENU_ICONS: Resource[] = [$r('app.media.ic_view_list'), $r('app.media.ic_view_compact'), $r('app.media.ic_view_grid'), $r('app.media.ic_view_cover'), $r('app.media.ic_view_shelf'), $r('app.media.ic_view_author'), $r('app.media.ic_view_genre'), $r('app.media.ic_view_series'), $r('app.media.ic_view_keywords'), $r('app.media.ic_view_language'), $r('app.media.ic_view_keywords'), $r('app.media.ic_view_publisher'), $r('app.media.ic_view_pubdate')];
/* 0.9.71: 我的珍藏 sort popup (Android FavoritesFragment2 sortEntries order:
 * 添加日期/文件名/时间/文件大小/标题/作者/丛书编号/页数/格式) */
const STAR_SORT_IDS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8];
const STAR_SORT_LABELS: Resource[] = [$r('app.string.star_date_added'), $r('app.string.libsort_filename'), $r('app.string.libsort_date'), $r('app.string.libsort_size'), $r('app.string.libsort_title'), $r('app.string.libsort_author'), $r('app.string.libsort_series_no'), $r('app.string.libsort_pages'), $r('app.string.libsort_ext')];
const THEME_PRESETS: string[] = ['#3949AB', '#1565C0', '#00897B', '#2E7D32', '#6D4C41', '#455A64', '#AD1457', '#37474F'];
const ACCENT_PRESETS: string[] = ['#03A9F4', '#FF4081', '#7CB342', '#FFB300', '#9575CD', '#4DD0E1', '#F06292', '#90A4AE'];
/* 0.9.56: Android AppState.STYLE_COLORS / ACCENT_COLORS (row palettes) */
const STYLE_COLORS: string[] = ['#3949AB', '#EA5964', '#00897B', '#000000'];
const ACCENT_COLORS: string[] = ['#E3C800', '#EA5964', '#00897B', '#FFFFFF', '#000000'];
/* 0.9.55: Android formatEntries order (PrefFragment2.formatEntries); the
 * HTML/TXT family merges txt/md/html/xhtml/mhtml/shtml (legacy 'html' key
 * folds into 'txtmd' at parse time). */
const FORMAT_ROWS: string[][] = [['pdf', 'PDF'], ['djvu', 'DJVU'], ['fb2', 'FB2'], ['mobi', 'MOBI/AZW/PRC'], ['epub', 'EPUB'], ['xps', 'XPS'], ['doc', 'DOC/DOCX'], ['rtf', 'RTF'], ['odt', 'ODT'], ['cbz', 'CBZ/CBR'], ['zip', 'ZIP'], ['txtmd', 'HTML/TXT']];
/* 0.9.57: 定时同步 popup options in minutes (Android interval picker; 0 = off) */
const SYNC_INTERVAL_MINUTES: number[] = [0, 5, 15, 30, 60, 180, 360, 1440];
/* 2026-09-20 port: same what-is-new page as Android v1.3.13 */
const WHATSNEW_URL: string = 'https://380121850.github.io/howread/what-is-new/zh.html';
const HOME_URL: string = 'https://380121850.github.io/howread/';
const SUPPORT_MAIL: string = 'leestudio_support@163.com';
const SUPPORT_MAIL_DISPLAY: string = 'leestudio_support';
const PRIVACY_URL: string = 'https://380121850.github.io/howread/PrivacyPolicy/zh.html';
const FEEDBACK_URL: string = 'https://github.com/380121850/howread/issues';

/** Backup payload shape: v1 = settings/recents/bookmarks, v2 (0.9.75) adds
 *  notes/playlists/stats/AI/servers/sync (Android ZIP content parity). */
interface BackupFile {
  app: string;
  version: number;
  exportedAt: string;
  profile?: string;
  settings: ReaderSettings;
  recents: RecentBook[];
  bookmarks: Bookmark[];
  notes?: AiNote[];
  playlists?: Record<string, string[]>;
  stats?: Record<string, Object>;
  ai?: Record<string, Object>;
  servers?: Record<string, Object>;
  sync?: SyncConfig;
  /** 0.9.75 P1: legacy flat AI config (covers installs without vendor list) */
  aiFlat?: AiConfig;
  includeSecrets?: boolean;
}

/* Android DashboardFragment2.FileSource: one quick-access circle in 首页-我的文件 */
interface HomeSource {
  icon: Resource;
  color: string;
  label: string;
  kind: number;
}

/* 0.9.71: unified 书签/笔记 entry row model for the 书签笔记 page
 * (Android AppBookmark: bookmarks + AI notes in one list). */
interface BmEntry {
  path: string;
  isNote: boolean;
  page: number;
  pgs: number;
  label: string;
  kind: string;
  text: string;
  date: string;
  cover: string;
  title: string;
}

/** 书签笔记 by-book group card (one per book that has entries). */
interface BmGroup {
  path: string;
  title: string;
  cover: string;
  count: number;
}

/** Home 书签笔记 card model (one per book that has bookmarks). */
interface BookmarkCard {
  path: string;
  title: string;
  cover: string;
  percent: string;
}

/**
 * Library page: multi-tab shell (Recent / Favorites / Settings).
 * Recent and Favorites show cover thumbnails, progress, and a star toggle.
 * The Settings tab hosts the reader settings + backup/restore, followed by
 * the NAPI self-test output.
 */
@Entry
@Component
struct Index {
  @State currentTab: number = 0;
  @State title: string = 'HowRead';
  @State status: string = 'initializing...';
  @State recentBooks: RecentBook[] = [];
  @State starredBooks: RecentBook[] = [];

  // ---- Sprint G: Bookmark manager + Browse tab ----
  @State allBookmarks: Bookmark[] = [];
  @State allNotes: AiNote[] = [];
  @State bookmarkFilter: string = '';
  /* 0.9.71: 书签笔记 page (Android BookmarksFragment2 parity) */
  @State bmDetailPath: string = '';        /* detail mode: book path ('' = list) */
  @State showBmCfg: boolean = false;       /* config popup */
  @State showBmViewMenu: boolean = false;  /* view-mode popup */
  @State showBmSearch: boolean = false;    /* search box visibility */
  @State missingBooks: string[] = [];      /* local paths whose file no longer exists */
  @State browseViewMode: number = 0; /* 0=list, 1=grid */
  /* 2026-09-20 port: Android sortByBrowse - 0 name asc / 1 name desc / 2 newest / 3 largest */
  @State browseSortMode: number = 0;
  @State browseCurrentDir: string = '';

  // ---- Settings (sprint E) ----
  @State settings: ReaderSettings = defaultSettings();
  @State backupText: string = '';

  // ---- NAPI self-test states (Settings tab, hidden by default; toggle = tap title 3x) ----
  @State showApiTest: boolean = false;
  private apiTestTaps: number = 0;
  @State pixelMap: image.PixelMap | undefined = undefined;
  @State pageInfo: string = '';
  @State textResult: string = '';
  @State docInfo: string = '';
  @State tocText: string = '';
  @State pageSizeText: string = '';
  @State asyncRenderText: string = '';
  @State rotatedText: string = '';
  @State invertedText: string = '';
  @State epubText: string = '';
  @State cropText: string = '';
  @State layoutText: string = '';
  @State fmtText: string = '';
  @State currentPage: number = 0;
  /* Sprint J6: WebDAV cloud drive */
  @State webdavUrl: string = '';
  @State webdavFiles: string[] = [];
  /* 0.9.19: remote multi-select batch download (Android 10-01 parity) */
  @State remoteSelMode: boolean = false;
  @State remoteSelPanel: string = '';   /* webdav | smb | sftp */
  @State remoteSelKeys: string[] = [];  /* selected file names */
  @State remoteBatchBusy: boolean = false;
  @State webdavStatus: string = 'Enter server URL and tap Connect';
  @State webdavConnecting: boolean = false;
  /* Round 5: WebDAV directory browsing + download progress */
  @State webdavPath: string = '';        /* relative dir path, '' = root */
  @State webdavDirs: string[] = [];      /* subdirectories of the current dir */
  @State webdavProgress: number = -1;    /* 0..100 while downloading, -1 = idle */
  @State webdavDownloading: string = ''; /* file name being downloaded */
  /* B2: WebDAV write operations (new folder / rename / delete / upload) */
  @State davNewName: string = '';
  @State showDavNewDir: boolean = false;
  @State davRenameSrc: string = '';
  @State davRenameIsDir: boolean = false;
  @State davRenameTo: string = '';
  @State showDavRename: boolean = false;
  @State showDavDelete: boolean = false;
  @State davDeleteTargets: string[] = [];
  @State davDeleteIsDir: boolean = false;
  @State davBusy: boolean = false;
  @State davOpMsg: string = '';
  @State davOpOk: boolean = false;
  @State davUploadingName: string = '';
  /* Sprint N: tags + author browsing */
  @State allTags: string[] = [];
  @State activeTagFilter: string = '';
  @State recentSortMode: number = 0; /* 0=recent, 1=title A-Z, 2=author */
  @State recentViewMode: number = 0; /* 0=list, 1=by author, 2=by series, 3=by genre */
  @State showTagDialog: boolean = false;
  @State tagEditTarget: string = '';
  @State newTagInput: string = '';
  @State tagEditTags: string[] = [];   /* snapshot of the edited book's tags */
  @State showTagFilter: boolean = false;
  /* Android 2026-09-13: WebDAV 起始目录 / 测试连接 / 浏览目录 */
  @State davEditStart: string = '';
  @State showDavBrowse: boolean = false;
  @State davBrowsePath: string = '';
  @State davBrowseDirs: string[] = [];
  /* 0.9.50: grouping = view-menu modes: 0=off 1=作者 2=丛书 3=流派(genre)
   * 4=关键词/标签(tags) 5=语言 6=出版商 7=出版时间 (5..7 have no metadata yet) */
  @State libGroupBy: number = 0;

  // ---- Phase 1: Android-aligned shell (top bar + 4 tabs + left drawer + FAB) ----
  /** top bar title = current tab name (Android 18sp bold white) */
  @State topTitle: string = this.L($r('app.string.tab_home'));
  /** left drawer visibility (Android DrawerLayout) */
  @State showDrawer: boolean = false;
  @State uiRtl: boolean = false;   /* C4: mirror the chrome for RTL languages */
  /** modal overlay: 0=none 1=bookmarks 2=network(OPDS/WebDAV) 3=about */
  @State activeOverlay: number = 0;
  /** random reading quote shown in the drawer (refreshed each open) */
  @State drawerQuote: string = '';
  /** cached quote pool loaded once from rawfile/reading_quotes.txt */
  quotePool: string[] = [];
  private quotePoolEn: string[] = [];
  /** library tab: true -> show only starred books */
  @State libStarFilter: boolean = false;
  /* ---- Phase 2: library search / status chips / sort / view modes / batch select ---- */
  /** library search query (title/author/tag) */
  @State libQuery: string = '';
  /** status chip filter: -1=all 0=unread 1=reading 2=finished */
  @State libStatusFilter: number = -1;
  /** view mode: 0=list 1=compact 2=grid 3=cover 4=bookshelf */
  @State libViewMode: number = 4;
  /* ---- device scan + missing cleanup (Round 6) ---- */
  @State missingCount: number = 0;
  private scanBusy: boolean = false;
  /* Round 6: profile management */
  @State showProfile: boolean = false;
  @State profileList: string[] = [DEFAULT_PROFILE];
  @State profileInput: string = '';
  /* ---- Round 7: collapsible pref groups ---- */
  /* group bars (lib/gen/ui) render their rows directly like Android; the
   * sub config containers start collapsed so the page opens as a compact
   * link-row list (Android PrefFragment2 parity) */
  @State groupExp: Record<string, boolean> = { 'lib': true, 'gen': true, 'ui': true, 'backup': false, 'fmt': false, 'libset': false, 'libdisp': false, 'cov': false, 'read': false, 'theme': false, 'tabs': false, 'remote': false, 'cachemgr': false, 'dbglog': false, 'dict': false, 'dl': false };
  @State subPage: number = 0;           /* full-screen sub-page: 0=none 1=最近阅读 2=书签笔记 3=我的珍藏 */
  /* 0.9.70: Android RecentFragment2 parity - view mode (0=列表 1=简表 2=网格
   * 3=封面, session-only like the shelf libViewMode) + the hidden-path set
   * behind 清空/✕ (progress-safe removal; a book re-enters the list when it
   * is opened again) */
  @State recentMode: number = 0;
  @State recentHidden: string[] = [];
  @State showRecentViewMenu: boolean = false;
  @State showRecentClear: boolean = false;
  /* 0.9.71: 我的珍藏 sub-page (Android FavoritesFragment2) - section filter
   * toggles persist in settings; the tag filter is a transient chip state */
  @State starTagFilter: string = '';
  @State showStarViewMenu: boolean = false;
  @State showStarSortMenu: boolean = false;
  @State showStarFilter: boolean = false;
  @State showStarTagMenu: boolean = false;
  @State showDirPick: boolean = false;  /* local directory picker dialog */
  @State dirPickTarget: string = '';    /* root | fonts | downloads | libFolder | libFolderEdit */
  private dirPickEditOld: string = '';  /* libFolderEdit: the path being replaced */
  @State dirPickPath: string = '';
  @State dirPickDirs: string[] = [];
  /* ---- Round 7: option popup sheet (orientation/language/columns/font scale/taps) ---- */
  @State showOptSheet: boolean = false;
  @State optTitle: string = '';
  @State optLabels: string[] = [];
  @State optSel: number = 0;
  @State optTarget: string = '';
  /* 0.9.75 P1: web dictionary editor (设置→通用→网页词典) */
  @State dictProviderList: DictProvider[] = [];
  @State showDictEdit: boolean = false;
  @State dictEditKind: string = 'dict';
  @State dictEditId: string = '';
  @State dictEditName: string = '';
  @State dictEditUrl: string = '';
  @State dictEditEnabled: boolean = true;
  @State dictEditError: string = '';
  /* ---- Round 7: color picker ---- */
  @State showColorPick: boolean = false;
  @State colorTarget: number = 0;   /* 0 = theme, 1 = accent */
  @State colorHexIn: string = '';
  /* ---- Round 7: exit confirm + licenses viewer + tab order editor ---- */
  @State showExitConfirm: boolean = false;
  @State showLicenses: boolean = false;
  /* ---- Round 7: tab display order + Tabs bar position ---- */
  @State tabDisplay: number[] = [0, 1, 2, 3];
  @State tabPos: number = 0;
  /** app versionName read from bundleManager (About version pill) */
  @State appVersion: string = '';
  /** licenses.html Web controller */
  private licWebCtl: web_webview.WebviewController = new web_webview.WebviewController();
  /** guard: auto open-last-book only once per launch */
  private lastBookAutoOpened: boolean = false;
  /* Round 7: observed AppStorage mirrors so dynamic colors / font scale re-render */
  @StorageProp('themeColorHex') stThemeHex: string = '#3949AB';
  @StorageProp('accentColorHex') stAccentHex: string = '#03A9F4';
  @StorageProp('fontScale') stFontScale: number = 1.0;
  /** sort mode: 0=recent 1=name 2=date 3=author 4=series */
  /* 0.9.50: libSortMode follows Android SORT_BY indexes (0=文件夹..13=最近);
   * default 3=时间 like Android AppState.sortBy=DATA, descending (newest first) */
  @State libSortMode: number = 3;
  @State libSortAsc: boolean = false;
  @State showSortMenu: boolean = false;
  @State showViewMenu: boolean = false;
  /* cached file sizes for the 文件大小 sort (sync stat, guarded, per path) */
  private sizeCache: Map<string, number> = new Map();
  /* 0.9.51: 多文档搜索 (Android MultyDocSearchDialog) */
  @State showMultySearch: boolean = false;
  @State msPath: string = '';
  @State msSub: boolean = true;
  @State msInLib: boolean = false;
  @State msText: string = '';
  @State msBusy: boolean = false;
  @State msProgress: string = '';
  @State msResults: LibSearchHit[] = [];
  private msCancel: boolean = false;
  /** batch selection mode (long-press a row to enter) */
  @State selMode: boolean = false;
  /** selected book paths in batch mode */
  @State selSet: string[] = [];
  /* 0.9.77 A4: batch delete / batch tag dialogs */
  @State showBatchDelete: boolean = false;
  @State showBatchTag: boolean = false;
  @State batchTagSel: string[] = [];
  @State batchTagInput: string = '';
  // ---- Phase 3: dashboard reading stats ----
  /** aggregated stats for the 5 dashboard cards */
  @State statsData: ReadingStatsData = { totalMs: 0, todayMs: 0, monthMs: 0, todayPages: 0, speedPpm: 0 };
  /** daily stats, last 30 days (most recent last) */
  @State dailyStats: DayStat[] = [];
  /** monthly stats, last 12 months (most recent last) */
  @State monthlyStats: MonthStat[] = [];
  /** chart range: 0=week 1=month 2=year */
  @State chartRange: number = 0;
  /** chart series bound by updateChartData() (reactive @Builder args are not tracked) */
  @State chartValues: number[] = [];
  @State chartLabels: string[] = [];
  // ---- Phase 4: my-files browser ----
  /** subdirectories of the current browse dir */
  @State browseDirs: string[] = [];
  /** files of the current browse dir */
  @State browseFiles: string[] = [];
  /** 书库文件夹 list: {name, path} */
  @State libFolders: LibFolder[] = [];
  /** new-folder input dialog */
  /** file/dir long-press ops dialog */
  @State opsFile: string = '';
  @State showFileOps: boolean = false;
  /* 0.9.73 P2-5/P2-7: folder-as-book + archive browser */
  @State archivePath: string = '';
  @State archiveEntries: ArchiveEntry[] = [];
  @State archiveBusy: boolean = false;
  @State showArchiveBrowser: boolean = false;
  /** rename dialog */
  @State showRename: boolean = false;
  @State renameInput: string = '';
  // ---- Phase 5: OPDS 网上书库 ----
  /** 0=OPDS 目录 1=WebDAV 云盘 (network overlay sections) */
  @State netSection: number = 0;
  /** OPDS feed navigation history (urls) */
  @State opdsStack: string[] = [];
  /** current OPDS feed entries */
  @State opdsEntries: OpdsEntry[] = [];
  @State opdsStatus: string = '';
  @State opdsLoading: boolean = false;
  /** custom OPDS feed URL input */
  @State opdsUrl: string = '';
  /* 0.9.76 P2: OPDS v2 feed metadata / search / next / auth */
  @State opdsFeedTitle: string = '';
  @State opdsSearchHref: string = '';
  @State opdsNextHref: string = '';
  @State opdsSearchQuery: string = '';
  @State opdsTitles: string[] = [];
  @State showOpdsAuth: boolean = false;
  @State opdsAuthUrl: string = '';
  @State opdsAuthChallenge: string = '';
  @State opdsAuthFailed: boolean = false;
  @State opdsAuthUser: string = '';
  @State opdsAuthPass: string = '';
  @State opdsAuthRemember: boolean = true;
  private opdsTempHost: string = '';
  private opdsTempUser: string = '';
  private opdsTempPass: string = '';
  private opdsPendingEntry: OpdsEntry | undefined = undefined;
  /* 0.9.76 P2: library display-level metadata editor */
  @State showLibEdit: boolean = false;
  @State libEditPath: string = '';
  @State libEditTitle: string = '';
  @State libEditAuthor: string = '';
  @State libEditSeries: string = '';
  @State libEditTags: string = '';
  @State libEditGenre: string = '';
  // ---- Phase 6: app lock ----
  /** true once the passcode has been accepted this session */
  @State appUnlocked: boolean = false;
  /* Round 5: biometric unlock in progress */
  private biometricBusy: boolean = false;
  /** passcode input for the lock overlay */
  @State lockPin: string = '';
  /** cached cover images for the dashboard carousel */
  @State dashCovers: string[] = [];
  /** 阅读统计 chart dialog visibility (home stats header) */
  @State showStatsChart: boolean = false;
  /** per-book action menu target path ('' = hidden) */
  @State libMenuPath: string = '';
  /* round 4 B: playlists */
  @State showPlPick: boolean = false;      /* add-current-book picker */
  @State plAddPath: string = '';
  @State plBatchPaths: string[] = [];      /* B7: multi-select playlist add */
  /* B1: SMB/SFTP write dialog state (dav* reused via these op fields) */
  @State netKind: string = '';             /* 'smb' | 'sftp' */
  @State netNewName: string = '';
  @State netRenameSrc: string = '';
  @State netRenameTo: string = '';
  @State netRenameIsDir: boolean = false;
  @State netDeleteTargets: string[] = [];
  @State netDeleteIsDir: boolean = false;
  @State showNetNewDir: boolean = false;
  @State showNetRename: boolean = false;
  @State showNetDelete: boolean = false;
  @State netBusy: boolean = false;
  @State netOpMsg: string = '';
  @State netOpOk: boolean = false;
  @State netUploadName: string = '';
  @State netUploadPct: number = -1;
  @State plPickName: string = '';
  @State plList: PlaylistMeta[] = [];
  @State showPlManage: boolean = false;    /* playlists management dialog */
  @State plNewName: string = '';
  @State showPlItems: boolean = false;     /* one playlist's items */
  @State plItemsName: string = '';
  @State plItems: string[] = [];
  // ---- Phase 10: AI 大模型接入 (Android hr08/13/17/18/19 parity) ----
  /** AI config dialog visibility (prefs) */
  @State showAiDialog: boolean = false;
  /* 0.9.14: named AI vendor profiles (Android AiConfigDialog parity) */
  @State aiVendorEntries: AiVendorEntry[] = [];
  @State aiVendorNames: string[] = [];
  @State aiVendorName: string = '';
  @State aiKeyVisible: boolean = false;
  @State aiNewName: string = '';
  /* 0.9.57: sync-path picker + sync option sheet + AI popup sheet +
   * online-read direct inputs */
  @State showDavPicker: boolean = false;
  @State davPickerRel: string = '';
  @State davPickerDirs: string[] = [];
  @State davPickerBusy: boolean = false;
  @State davPickerMsg: string = '';
  @State davPickerAdding: boolean = false;
  @State davPickerName: string = '';
  @State syncSheet: string = '';
  @State aiSheet: string = '';
  @State remoteCfgThreshold: string = '';
  @State remoteCfgBefore: string = '';
  @State remoteCfgAfter: string = '';
  @State remoteCfgRetry: string = '';
  @State remoteCfgInterval: string = '';
  @State remoteNetMetered: boolean = true;
  /** editable AI config bound to the dialog inputs */
  @State aiCfg: AiConfig = {
    protocol: PROTOCOL_OPENAI,
    provider: '', url: '', key: '', model: '', maxTokens: 8192, thinking: false
  };
  @State aiTestIn: string = '';
  @State aiTestOut: string = '';
  @State aiBusy: boolean = false;
  @State aiModels: string[] = [];
  /** AI 配置 dialog */
  @State showAiIntro: boolean = false;
  @State aiIntroBusy: boolean = false;
  @State aiIntroText: string = '';
  @State aiIntroTitle: string = '';
  private aiIntroPath: string = '';
  // ---- Phase 10: OPDS/WebDAV server persistence (Android hr05/hr06) ----
  @State opdsServers: OpdsServer[] = [];
  @State davServers: DavServer[] = [];
  /** OPDS add/edit dialog: index into davServers, -1 = add */
  @State showOpdsEdit: boolean = false;
  @State opdsEditIdx: number = -1;
  @State opdsEditUrl: string = '';
  @State opdsEditName: string = '';
  @State opdsEditUser: string = '';
  @State opdsEditPass: string = '';
  @State opdsEditTrusted: boolean = false;
  /** WebDAV add/edit dialog (hr06) */
  @State showDavEdit: boolean = false;
  @State davEditIdx: number = -1;
  @State davEditUrl: string = '';
  @State davEditName: string = '';
  @State davEditUser: string = '';
  @State davEditPass: string = '';
  @State davEditTrusted: boolean = false;
  /** index of the WebDAV server used by webdavConnect */
  @State davSelected: number = -1;
  // ---- Phase 10: WebDAV sync basic edition (Android hr09/hr09b) ----
  @State showSyncDialog: boolean = false;
  @State syncCfg: SyncConfig = defaultSyncConfig();
  @State syncBusy: boolean = false;
  @State syncTestOut: string = '';
  @State showSyncLog: boolean = false;
  @State syncLogs: SyncLogEntry[] = [];

  /* ---- Round 8: online cache reading ---- */
  /** Scanned remote books (Android RemoteScanner bookshelf) */
  /* 2026-09-18: dedicated network browse page header (server name) */
  @State netBrowseTitle: string = '';
  @State remoteBooks: RemoteBookRec[] = [];
  @State remoteScanBusy: boolean = false;
  /** cached percent per remote uri */
  @State remotePercents: Record<string, number> = {};
  /** remote whole-book fetch progress: -1 = idle */
  @State remoteFetchName: string = '';
  @State remoteCacheUsage: string = '';
  @State convCacheUsage: string = '';
  @State tempCacheUsage: string = '';
  @State appCacheUsage: string = '';
  @State cacheTotalUsage: string = '';
  /* 0.9.58: cache cap editor + path-migration dialog state */
  @State cacheMaxInput: string = '500';
  @State showMigrate: boolean = false;
  @State migrateFrom: string = '';
  @State migrateTo: string = '';
  @State dbgLogOn: boolean = false;
  /* 0.9.69: Pro card UI state + stub purchase dialog + reader-close
   * interstitial flag (Android AppSP.iapProUnlocked view parity) */
  @State proUnlockedUi: boolean = false;
  @State showProStubBuy: boolean = false;
  private wasReaderOpen: boolean = false;
  /* 0.9.55: remote/cache manager + lock-password dialogs */
  @State showRemoteCfg: boolean = false;
  @State showCacheMgr: boolean = false;
  @State showLockPass: boolean = false;
  @State lockPassInput: string = '';
  private seekMaxCache: number = 0;

  /* ---- SMB/SFTP servers (native libsmb2 / libssh2 clients) ---- */
  @State smbServers: SmbServer[] = [];
  @State sftpServers: SftpServer[] = [];
  /** SMB add/edit dialog */
  @State showSmbEdit: boolean = false;
  @State smbEditIdx: number = -1;
  @State smbEditName: string = '';
  @State smbEditHost: string = '';
  @State smbEditPort: string = '';
  @State smbEditShare: string = '';
  @State smbEditDomain: string = '';
  @State smbEditUser: string = '';
  @State smbEditPass: string = '';
  @State smbTestStatus: string = '';
  /** SFTP add/edit dialog */
  @State showSftpEdit: boolean = false;
  @State sftpEditIdx: number = -1;
  @State sftpEditName: string = '';
  @State sftpEditHost: string = '';
  @State sftpEditPort: string = '';
  @State sftpEditUser: string = '';
  @State sftpEditPass: string = '';
  @State sftpEditKeyPath: string = '';
  @State sftpEditKeyPass: string = '';
  @State sftpEditTrustAll: boolean = false;
  /* 0.9.53: Android AddRemoteDialog parity fields (起始目录 + SMB trust) */
  @State smbEditStart: string = '';
  @State smbEditTrustAll: boolean = false;
  @State sftpEditStart: string = '';
  /* 0.9.53: SMB/SFTP 起始目录 remote dir picker (浏览目录) */
  @State showRemoteDirPick: boolean = false;
  @State rdpProto: string = '';
  @State rdpPath: string = '';
  @State rdpDirs: string[] = [];
  @State rdpStatus: string = '';
  @State sftpTestStatus: string = '';
  /** SMB/SFTP cloud browse panels (netSection 2 / 3) */
  @State smbSelected: number = -1;
  @State smbPath: string = '';
  @State smbEntries: DavListEntry[] = [];
  @State sftpSelected: number = -1;
  @State sftpPath: string = '';
  @State sftpEntries: DavListEntry[] = [];

  /** A3-P0: runtime resource-key lookup (error codes). */
  private LKey(name: string): string {
    return localizedStringByName(getContext(this).resourceManager, name);
  }

  /** A3-P0: WebDAV/net failure text from the shared error vocabulary. */
  private davErrMsg(code: number): string {
    return this.LKey(davErrorCodeKey(code)).replace('%d', String(code));
  }

  /* Round 6: resolve a string resource into a plain string */
  private L(r: Resource): string {
    /* P2: honour the app-preferred language, not the system locale */
    return localizedString(getContext(this).resourceManager, r);
  }

  /** 0.9.75 P1: serial startup (settings -> storage migration -> shelf). */
  private async startupInit(): Promise<void> {
    try {
      await this.initSettings();
      await this.migrateBookStorage();
      await this.sweepInvalidRecents();
    } catch (e) {
      console.error('[Index] startup settings/migration failed');
    }
    await this.loadLibrary();
    /* 0.9.75 P1: run the optional startup scan only after the migration,
     * so a scan import can never race the cacheDir -> Books move. */
    if (this.settings.autoScanOnStart) {
      this.runDeviceScan();
    }
    this.ensureDemoBook();
    this.consumePendingUri();
    this.consumeSeedUrl();
    this.consumeSeedFolder();
  }

  /** 0.9.75: drop empty-path recents left by a failed open-with import. */
  private async sweepInvalidRecents(): Promise<void> {
    try {
      const ctx = getContext(this);
      const books = await getRecentBooks(ctx);
      const clean: RecentBook[] = [];
      for (let i = 0; i < books.length; i++) {
        if (books[i].path.length > 0) {
          clean.push(books[i]);
        }
      }
      if (clean.length !== books.length) {
        await replaceRecentBooks(ctx, clean);
        console.info('[Index] swept ' + (books.length - clean.length) + ' empty-path recents');
      }
    } catch (e) {
      console.error('[Index] sweepInvalidRecents failed');
    }
  }

  /** 0.9.75 P1: move legacy cacheDir books into the persistent library. */
  private async migrateBookStorage(): Promise<number> {
    try {
      const moved: number = await migrateCacheBooks(getContext(this));
      if (moved > 0) {
        promptAction.showToast({
          message: this.L($r('app.string.storage_migrate_done_fmt')).replace('%d', String(moved))
        });
        tlog('storage_migrated', 'moved=' + moved);
        console.info('[Index] cache books migrated: ' + moved);
      }
      return moved;
    } catch (e) {
      console.error('[Index] migrateBookStorage failed');
      return 0;
    }
  }


  aboutToAppear(): void {
    this.runApiTest();
    /* 0.9.75 P1: settings -> cache-book migration -> library, strictly serial.
     * Seed/demo books are created AFTER the migration, so they keep living in
     * cacheDir exactly like before and are never duplicated by a later start. */
    this.startupInit();
    this.loadBookmarkData();
    this.initBrowseDir();
    this.loadQuotes();
    this.loadStats();
    loadAiConfig(getContext(this)).then((c: AiConfig) => {
      this.aiCfg = c;
    });
    this.loadServers();
    loadSyncConfig(getContext(this)).then((c: SyncConfig) => {
      /* 0.9.42: consume the hrSyncCfg seed (aa start --ps, hrSeedUrl parity)
       * before the config drives anything else */
      const seeded: string | undefined = AppStorage.get<string>('hrSyncCfg');
      if (seeded !== undefined && seeded.length > 0) {
        try {
          const r = JSON.parse(seeded) as Record<string, Object>;
          const c2: SyncConfig = {
            enabled: r['enabled'] === true,
            url: typeof r['url'] === 'string' ? r['url'] as string : '',
            user: typeof r['user'] === 'string' ? r['user'] as string : '',
            password: typeof r['password'] === 'string' ? r['password'] as string : '',
            trusted: r['trusted'] === true,
            remotePath: typeof r['remotePath'] === 'string' && (r['remotePath'] as string).length > 0
              ? r['remotePath'] as string : 'HowRead',
            conflict: typeof r['conflict'] === 'string' && (r['conflict'] as string).length > 0
              ? r['conflict'] as string : c.conflict,
            autoSync: r['autoSync'] === true,
            autoSyncMin: typeof r['autoSyncMin'] === 'number' && (r['autoSyncMin'] as number) > 0
              ? r['autoSyncMin'] as number : 5,
            lastSyncTime: '',
            lastUp: 0,
            lastLinked: 0,
            lastMs: 0
          };
          this.syncCfg = c2;
          saveSyncConfig(getContext(this), c2);
          console.info('[Index] hrSyncCfg seed applied: ' + c2.url);
        } catch (e) {
          console.error('[Index] hrSyncCfg parse failed');
        }
        AppStorage.setOrCreate<string>('hrSyncCfg', '');
      }
      /* 0.9.43: consume the hrAiCfg seed ('name,url,key,model' — comma
       * separated so it survives the shell; hrSeedUrl parity): upsert one
       * vendor, make it active, fire a tlog the CI case waits for */
      const aiSeed: string | undefined = AppStorage.get<string>('hrAiCfg');
      if (aiSeed !== undefined && aiSeed.length > 0) {
        const parts = aiSeed.split(',');
        if (parts.length >= 4) {
          const seededVendor: AiVendorEntry = {
            name: parts[0].length > 0 ? parts[0] : 'hrtest_ci',
            protocol: PROTOCOL_OPENAI,
            url: parts[1],
            key: parts[2],
            model: parts[3],
            maxTokens: 4096,
            thinking: false
          };
          saveVendor(getContext(this), seededVendor).then((): void => {
            tlog('ai_cfg_seeded', 'name=' + seededVendor.name);
          }).catch((err: Error): void => {
            tlog('ai_cfg_seed_fail', 'err=' + err.message);
          });
          console.info('[Index] hrAiCfg seed applied: ' + seededVendor.name);
        }
        AppStorage.setOrCreate<string>('hrAiCfg', '');
      }
      this.armAutoSync();
      /* 0.9.39 (Android MainTabs2 parity): silent background sync shortly
       * after launch, so progress/bookmarks from other devices appear
       * without opening the sync dialog. */
      setTimeout(() => {
        if (this.syncCfg.enabled && this.syncCfg.url.length > 0 && !this.syncBusy) {
          this.runSyncWithAi(getContext(this), this.syncCfg);
        }
      }, 4000);
    });
    /* Round 7: read the real versionName for the About pill */
    try {
      this.appVersion = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;
    } catch (e) {
      this.appVersion = '0.8.6';
      console.error('[Index] getBundleInfoForSelfSync failed');
    }
    /* 0.9.69: Pro entitlement load (+ release-only IAP ownership re-sync,
     * Android MainTabs2.syncOwnershipSilently parity) and ads facade init —
     * both fire-and-forget, never block first paint. */
    initProState(getContext(this) as common.UIAbilityContext).then((): void => {
      this.refreshProCard();
    }).catch((_e: Error) => {
    });
    initAds(getContext(this));
  }

  /** hr05: load persisted OPDS/WebDAV server lists. */
  private loadServers(): void {
    getOpdsServers(getContext(this)).then((l: OpdsServer[]) => {
      this.opdsServers = l;
    });
    getDavServers(getContext(this)).then((l: DavServer[]) => {
      this.davServers = l;
      if (this.davSelected >= l.length) {
        this.davSelected = l.length - 1;
      }
    });
    getSmbServers(getContext(this)).then((l: SmbServer[]) => {
      this.smbServers = l;
      if (this.smbSelected >= l.length) {
        this.smbSelected = l.length - 1;
      }
    });
    getSftpServers(getContext(this)).then((l: SftpServer[]) => {
      this.sftpServers = l;
      if (this.sftpSelected >= l.length) {
        this.sftpSelected = l.length - 1;
      }
    });
  }

  /** Credentials of the selected WebDAV server ('' when none/basic disabled). */
  private davAuthHeader(): string {
    if (this.davSelected < 0 || this.davSelected >= this.davServers.length) {
      return '';
    }
    const s = this.davServers[this.davSelected];
    if (s.user.length === 0) {
      return '';
    }
    const raw = s.user + ':' + s.password;
    return 'Basic ' + new util.Base64Helper().encodeToStringSync(new Uint8Array(this.toBytes(raw)));
  }

  private toBytes(s: string): number[] {
    const arr: number[] = [];
    for (let i = 0; i < s.length; i++) {
      arr.push(s.charCodeAt(i) & 0xff);
    }
    return arr;
  }

  /** Phase 3: refresh stats + library whenever the Index page becomes visible
   *  again (e.g. after returning from the Reader via router back). */
  onPageShow(): void {
    /* 0.9.69: interstitial after the reader closes (Android
     * AdsFragmentActivity.closeActivity parity); wasReaderOpen keeps the
     * app's own first onPageShow ad-free. */
    if (this.wasReaderOpen) {
      this.wasReaderOpen = false;
      maybeShowInterstitial(getContext(this) as common.UIAbilityContext);
    }
    this.loadStats();
    this.loadLibrary();
    /* 0.9.71 fix: bookmarks/notes added inside the reader used to reach the
     * 书签笔记 page only after an app restart — reload on every page show. */
    this.loadBookmarkData();
    if (this.settings.appLockEnabled && !this.appUnlocked) {
      this.checkAppLock();
    }
    this.consumeCardOpen();
    this.consumeSharedText();
    this.consumeShortcut();
    /* 0.9.66: refresh the in-memory settings copy after returning from the
     * reader router page. The reader persists typography/scroll-mode/... to
     * disk on its own; a stale snapshot here would silently revert those on
     * the next saveNow (observed: typography era flip-flopped 71/80 pages
     * across warm reopens on the emulator). The short delay lets the
     * reader's exit-time async persist land first; Index saves every change
     * immediately, so there is no unsaved in-memory state to lose. */
    setTimeout((): void => {
      loadSettings(getContext(this)).then((s: ReaderSettings): void => {
        this.settings = s;
      }).catch((_e: Error) => {
        /* disk read failed — keep the current copy */
      });
    }, 500);
  }

  /** P2: static home-screen shortcuts (continue / tts / search / settings). */
  private consumeShortcut(): void {
    const raw: string | undefined = AppStorage.get<string>('shortcutAction');
    if (raw === undefined || raw.length === 0) {
      return;
    }
    AppStorage.setOrCreate<string>('shortcutAction', '');
    const sep: number = raw.indexOf('#');
    const action: string = sep > 0 ? raw.substring(0, sep) : raw;
    console.info('[Index] Shortcut action: ' + action);
    tlog('shortcut_action', 'action=' + action);
    if (action === 'continue') {
      this.shortcutOpenLast(false);
    } else if (action === 'tts') {
      this.shortcutOpenLast(true);
    } else if (action === 'search') {
      this.switchTab(1);
      setTimeout((): void => {
        try {
          this.getUIContext().getFocusController().requestFocus('lib_search_input');
        } catch (e) {
          /* focus is best effort */
        }
      }, 350);
    } else if (action === 'settings') {
      this.switchTab(3);
      const g = this.groupExp;
      g['read'] = true;
      this.groupExp = g;
    }
  }

  private async shortcutOpenLast(withTts: boolean): Promise<void> {
    const ctx = getContext(this);
    let books: RecentBook[] = await getRecentBooks(ctx);
    if (books.length === 0) {
      promptAction.showToast({ message: this.L($r('app.string.shortcut_no_recent')) });
      return;
    }
    const b: RecentBook = books[0];
    this.wasReaderOpen = true;
    this.prefetchOpen(b.path);
    router.pushUrl({
      url: 'components/Reader',
      params: {
        docPath: b.path,
        title: b.title,
        autoTts: withTts ? '1' : '0',
        alwaysPage1: this.settings.alwaysPage1 ? '1' : '0'
      }
    }).then(() => {
      console.info('[Index] Shortcut opened book: ' + b.title);
    }).catch((e: Error) => {
      console.error('[Index] Shortcut open failed');
    });
  }

  /** Round 5: save text received via system share as a TXT book. */
  private consumeSharedText(): void {
    const t = AppStorage.get<string>('sharedText');
    if (t === undefined || t.length === 0) {
      return;
    }
    AppStorage.setOrCreate('sharedText', '');
    try {
      const ctx = getContext(this);
      const dir = ctx.filesDir + '/shared';
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
      const path = dir + '/shared_' + Date.now() + '.txt';
      const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, t);
      fs.closeSync(f);
      const name = path.substring(path.lastIndexOf('/') + 1);
      const book: RecentBook = {
        path: path,
        title: name,
        page: 0,
        totalPages: 0,
        lastRead: new Date().toISOString(),
        star: false,
        coverPath: '',
        author: '',
        tags: [],
        series: '',
        genre: '',
        status: 0
      };
      saveRecentBook(ctx, book).then(() => {
        this.loadLibrary();
        promptAction.showToast({ message: $r('app.string.shared_saved') });
      });
      console.info(`[Index] Shared text saved: ${name}`);
    } catch (e) {
      console.error('[Index] Shared text save failed');
    }
  }

  /** Round 5: open a book requested from the desktop service card. */
  private consumeCardOpen(): void {
    const p = AppStorage.get<string>('cardOpenPath');
    if (p === undefined || p.length === 0) {
      return;
    }
    AppStorage.setOrCreate('cardOpenPath', '');
    const name = p.substring(p.lastIndexOf('/') + 1);
    const book: RecentBook = {
      path: p,
      title: name,
      page: 0,
      totalPages: 0,
      lastRead: new Date().toISOString(),
      star: false,
      coverPath: '',
      author: '',
      tags: [],
      series: '',
      genre: '',
      status: 0
    };
    this.openBook(book);
    console.info(`[Index] Card requested book open: ${name}`);
  }

  private async initSettings(): Promise<void> {
    const ctx = getContext(this);
    /* Round 6: load the active profile before any profile-aware store opens */
    await initProfiles(ctx);
    this.settings = await loadSettings(ctx);
    this.uiRtl = isRtlLang(this.settings.appLang);
    this.dictProviderList = parseDictProviders(this.settings.dictProviders);
    console.info(`[Index] Settings loaded: theme=${this.settings.theme} font=${this.settings.fontSize}`);
    /* Round 6: honor the preferred screen orientation */
    if (this.settings.screenOrientation > 0) {
      this.applyOrientation();
    }
    /* Round 7: dynamic theme/accent colors + UI font scale (AppStorage for all pages) */
    AppStorage.setOrCreate<string>('themeColorHex', this.settings.themeColor.length > 0 ? this.settings.themeColor : '#3949AB');
    AppStorage.setOrCreate<string>('accentColorHex', this.settings.accentColor.length > 0 ? this.settings.accentColor : '#03A9F4');
    AppStorage.setOrCreate<number>('fontScale', this.settings.appFontScale > 0 ? this.settings.appFontScale : 1.0);
    /* Round 7: tab display order */
    this.loadTabOrder();
    /* Round 7: fullscreen hides the status bar */
    if (this.settings.fullscreen) {
      this.applyFullscreen(true);
    }
    /* 0.9.55: restore the shelf search query (Android isRestoreSearchQuery) */
    if (this.settings.restoreSearchQuery && this.settings.lastLibQuery.length > 0) {
      this.libQuery = this.settings.lastLibQuery;
    }
    /* 0.9.55: cache-manager row shows the usage total upfront */
    this.refreshCacheUsage();
    this.checkAppLock();
  }

  /** Phase 6: show the lock overlay if the app lock is enabled and not yet unlocked. */
  private checkAppLock(): void {
    if (this.settings.appLockEnabled && !this.appUnlocked) {
      this.lockPin = '';
      this.activeOverlay = 7;
      console.info('[Index] App lock requested');
      /* Round 5: auto-trigger biometric unlock when enabled + available */
      if (this.settings.appLockBiometric && biometricAvailable()) {
        this.tryBiometric();
      }
    }
  }

  /** Round 5: biometric unlock (fingerprint/face) with passcode fallback. */
  private tryBiometric(): void {
    if (this.biometricBusy) {
      return;
    }
    this.biometricBusy = true;
    startBiometricAuth(() => {
      this.biometricBusy = false;
      this.appUnlocked = true;
      this.activeOverlay = 0;
      console.info('[Index] Biometric unlock success');
    }, (msg: string) => {
      this.biometricBusy = false;
      console.warn(`[Index] Biometric unlock failed: ${msg}`);
    });
  }

  /** Verify the entered passcode; unlock on match. */
  private tryUnlock(): void {
    if (this.lockPin.trim() === this.settings.appLockPass) {
      this.appUnlocked = true;
      this.activeOverlay = 0;
      console.info('[Index] App unlocked');
    } else {
      this.lockPin = '';
      console.info('[Index] App lock: wrong passcode');
    }
  }

  private async saveNow(): Promise<void> {
    /* 0.9.55: remember the shelf search query (restore at startup) */
    this.settings.lastLibQuery = this.libQuery;
    await saveSettings(getContext(this), this.settings);
  }

  /** Load all bookmarks across documents for the Bookmark manager tab (sprint G). */
  private async loadAllBookmarks(): Promise<void> {
    try {
      const ctx = getContext(this);
      this.allBookmarks = await exportBookmarks(ctx);
      console.info(`[Index] All bookmarks loaded: ${this.allBookmarks.length}`);
    } catch (e) {
      console.error('[Index] loadAllBookmarks failed');
    }
  }

  /** Load all AI notes (简介/翻译) across books for the 书签笔记 page. */
  private async loadAllNotes(): Promise<void> {
    try {
      const ctx = getContext(this);
      this.allNotes = await getNotes(ctx, '');
      console.info(`[Index] All notes loaded: ${this.allNotes.length}`);
    } catch (e) {
      console.error('[Index] loadAllNotes failed');
    }
  }

  /** Refresh bookmarks + notes together and announce the result (HRTEST):
   *  reader-added entries reached the 书签笔记 page only after an app
   *  restart before 0.9.71 fix — Index now reloads them on every page show. */
  private async loadBookmarkData(): Promise<void> {
    await this.loadAllBookmarks();
    await this.loadAllNotes();
    this.verifyBookExistence();
    tlog('bm_data_loaded', 'bm=' + this.allBookmarks.length + ' notes=' + this.allNotes.length);
  }

  /** Phase 4: start at the my-files: root and load the 书库文件夹 list
   *  (persisted since 2026-09-18; falls back to the 书库 seed). */
  private initBrowseDir(): void {
    try {
      const ctx = getContext(this);
      this.browseCurrentDir = '';
      this.browseDirs = [];
      this.browseFiles = [];
      getLibFolders(ctx).then((list: LibFolder[]) => {
        if (list.length > 0) {
          this.libFolders = list;
        } else {
          const seed: LibFolder = { name: this.L($r('app.string.lib_folder_seed')), path: ctx.cacheDir };
          this.libFolders = [seed];
        }
      });
      console.info('[Index] Browse root initialized');
    } catch (e) {
      this.browseCurrentDir = '';
    }
  }

  /** Get filtered bookmarks based on search query. */
  private getFilteredBookmarks(): Bookmark[] {
    if (this.bookmarkFilter.length === 0) {
      return this.allBookmarks;
    }
    const q: string = this.bookmarkFilter.toLowerCase();
    const result: Bookmark[] = [];
    for (let i = 0; i < this.allBookmarks.length; i++) {
      const bm = this.allBookmarks[i];
      const name = bm.path.substring(bm.path.lastIndexOf('/') + 1).toLowerCase();
      if (name.indexOf(q) >= 0 || bm.label.toLowerCase().indexOf(q) >= 0) {
        result.push(bm);
      }
    }
    return result;
  }

  /** 书签/笔记 unified entries (Android AppBookmark list parity): newest
   *  first; search + config filters applied (quick bookmarks / existing). */
  private bmEntries(): BmEntry[] {
    const quick = this.L($r('app.string.fast_bookmark'));
    const out: BmEntry[] = [];
    for (let i = 0; i < this.allBookmarks.length; i++) {
      const b = this.allBookmarks[i];
      if (!this.settings.bmShowQuick && b.label === quick) {
        continue;
      }
      const info = this.bmInfoFor(b.path);
      out.push({ path: b.path, isNote: false, page: b.page, pgs: b.pgs, label: b.label,
        kind: '', text: '', date: b.date, cover: info.cover, title: info.title });
    }
    for (let j = 0; j < this.allNotes.length; j++) {
      const n = this.allNotes[j];
      const info = this.bmInfoFor(n.path);
      out.push({ path: n.path, isNote: true, page: n.page, pgs: 0, label: '', kind: n.kind,
        text: n.text, date: n.date, cover: info.cover, title: info.title });
    }
    let list = out;
    if (this.bookmarkFilter.length > 0) {
      const q = this.bookmarkFilter.toLowerCase();
      const hit: BmEntry[] = [];
      for (let k = 0; k < list.length; k++) {
        const e = list[k];
        const hay = (e.title + ' ' + e.kind + ' ' + e.label + ' ' + e.text).toLowerCase();
        if (hay.indexOf(q) >= 0) {
          hit.push(e);
        }
      }
      list = hit;
    }
    if (!this.settings.bmOnlyExisting) {
      list.sort((a: BmEntry, b2: BmEntry) => b2.date.localeCompare(a.date));
      return list;
    }
    const kept: BmEntry[] = [];
    for (let m = 0; m < list.length; m++) {
      if (this.missingBooks.indexOf(list[m].path) < 0) {
        kept.push(list[m]);
      }
    }
    kept.sort((a: BmEntry, b2: BmEntry) => b2.date.localeCompare(a.date));
    return kept;
  }

  /** By-book group cards (cover + name + item count), store order. */
  private bmGroups(): BmGroup[] {
    const entries = this.bmEntries();
    const groups: BmGroup[] = [];
    for (let i = 0; i < entries.length; i++) {
      let found: BmGroup | undefined = undefined;
      for (let j = 0; j < groups.length; j++) {
        if (groups[j].path === entries[i].path) {
          found = groups[j];
          break;
        }
      }
      if (found === undefined) {
        groups.push({ path: entries[i].path, title: entries[i].title, cover: entries[i].cover, count: 1 });
      } else {
        found.count++;
      }
    }
    return groups;
  }

  /** Detail entries of one book (newest first). */
  private bmDetailEntries(path: string): BmEntry[] {
    const all = this.bmEntries();
    const out: BmEntry[] = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].path === path) {
        out.push(all[i]);
      }
    }
    return out;
  }

  /** Cover/title lookup by book path (recentBooks first, filename fallback). */
  private bmInfoFor(path: string): BmGroup {
    for (let i = 0; i < this.recentBooks.length; i++) {
      if (this.recentBooks[i].path === path) {
        return { path: path, title: this.recentBooks[i].title, cover: this.recentBooks[i].coverPath, count: 0 };
      }
    }
    return { path: path, title: path.substring(path.lastIndexOf('/') + 1), cover: '', count: 0 };
  }

  /** Bookmark percent [0,100] from the stored page/total, -1 = unknown. */
  private bmPercent(e: BmEntry): number {
    return e.pgs > 0 ? Math.round((e.page + 1) * 100 / e.pgs) : -1;
  }

  /** Info line of an entry row (percent/label or kind/text). */
  private bmEntryInfo(e: BmEntry): string {
    if (e.isNote) {
      return e.kind + ' \u00B7 ' + e.text;
    }
    const tail = e.label.length > 0 ? e.label : this.L($r('app.string.reader_bookmark'));
    const pct = this.bmPercent(e);
    if (pct >= 0) {
      return pct + '% \u00B7 ' + tail;
    }
    return `\u7B2C ${e.page + 1} \u9875 \u00B7 ` + tail;
  }

  /** Async: mark local book paths whose file no longer exists (仅存在的书籍).
   *  remote:// paths cannot be checked cheaply and count as existing. */
  private async verifyBookExistence(): Promise<void> {
    try {
      const paths: string[] = [];
      for (let i = 0; i < this.allBookmarks.length; i++) {
        const p = this.allBookmarks[i].path;
        if (p.startsWith('/') && paths.indexOf(p) < 0) {
          paths.push(p);
        }
      }
      for (let j = 0; j < this.allNotes.length; j++) {
        const p = this.allNotes[j].path;
        if (p.startsWith('/') && paths.indexOf(p) < 0) {
          paths.push(p);
        }
      }
      const missing: string[] = [];
      for (let m = 0; m < paths.length; m++) {
        try {
          const ok = await fs.access(paths[m]);
          if (!ok) {
            missing.push(paths[m]);
          }
        } catch (e2) {
          missing.push(paths[m]);
        }
      }
      this.missingBooks = missing;
    } catch (e) {
      console.error('[Index] verifyBookExistence failed');
    }
  }

  /** Open a book from a bookmark entry. */
  private openBookmarkBook(bm: Bookmark): void {
    const name = bm.path.substring(bm.path.lastIndexOf('/') + 1);
    this.prefetchOpen(bm.path);
    router.pushUrl({ url: 'components/Reader', params: { docPath: bm.path, title: name } })
      .then(() => {
        console.info(`[Index] Opened book from bookmark: ${name} page=${bm.page}`);
      })
      .catch((err: Error) => {
        console.error('[Index] Navigate to bookmark book failed');
      });
  }

  /** Delete a bookmark entry. */
  private async deleteBookmarkEntry(bm: Bookmark): Promise<void> {
    try {
      const ctx = getContext(this);
      await removeBookmark(ctx, bm.path, bm.page);
      await this.loadBookmarkData();
      console.info(`[Index] Bookmark deleted: page ${bm.page} of ${bm.path}`);
    } catch (e) {
      console.error('[Index] deleteBookmarkEntry failed');
    }
  }

  /** List files in current browse directory. */
  private getBrowseFiles(): string[] {
    try {
      const entries: string[] = fs.listFileSync(this.browseCurrentDir);
      /* filter to known book extensions */
      const exts: string[] = ['.pdf', '.epub', '.epub2', '.txt', '.html', '.htm', '.xhtml', '.mhtml', '.shtml',
        '.cbz', '.cbr', '.zip', '.okular', '.mobi', '.azw', '.azw3', '.azw4', '.prc', '.pdb', '.fb2', '.fbd',
        '.doc', '.docx', '.rtf', '.odt', '.xps', '.oxps', '.tif', '.tiff', '.djvu', '.djv', '.md'];
      const result: string[] = [];
      for (let i = 0; i < entries.length; i++) {
        const lower = entries[i].toLowerCase();
        for (let j = 0; j < exts.length; j++) {
          if (lower.endsWith(exts[j])) {
            result.push(entries[i]);
            break;
          }
        }
      }
      return result;
    } catch (e) {
      console.error('[Index] getBrowseFiles failed');
      return [];
    }
  }

  /** Open a file from the browse tab. */
  private openBrowseFile(fileName: string): void {
    const fullPath = this.browseCurrentDir + '/' + fileName;
    const book: RecentBook = {
      path: fullPath,
      title: fileName,
      page: 0,
      totalPages: 0,
      lastRead: new Date().toISOString(),
      star: false,
      coverPath: '',
      author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
    };
    const ctx = getContext(this);
    saveRecentBook(ctx, book).then(() => {
      this.generateCover(ctx, book);
      this.loadLibrary();
    });
    this.prefetchOpen(fullPath);
    router.pushUrl({ url: 'components/Reader', params: { docPath: fullPath, title: fileName } })
      .then(() => {
        console.info(`[Index] Opened from browse: ${fileName}`);
      })
      .catch((err: Error) => {
        console.error('[Index] Navigate to browse file failed');
      });
  }

  /** 0.9.75 P1: v2 backup — settings + shelf/tags + bookmarks + AI notes +
   *  playlists + stats + AI config + servers + sync config (Android ZIP
   *  content parity in one JSON file; book files are never included). */
  private async doBackup(): Promise<void> {
    const ctx = getContext(this);
    try {
      /* persist the in-memory settings first, then re-read the normalized copy */
      await this.saveNow();
      const settings: ReaderSettings = await loadSettings(ctx);
      if (settings.backupIncludeSecrets) {
        const go: boolean = await this.confirmSecretBackup();
        if (!go) {
          return;
        }
      }
      const recents = await exportRecentBooks(ctx);
      const bookmarks = await exportBookmarks(ctx);
      const notes = await exportAllNotes(ctx);
      const playlists: Record<string, string[]> = exportPlaylistsPayload(ctx);
      let stats: Record<string, Object> = {};
      try {
        stats = JSON.parse(await exportStatsSyncPayload(ctx)) as Record<string, Object>;
      } catch (e) {
        stats = {};
      }
      let ai: Record<string, Object> = {};
      try {
        ai = JSON.parse(await exportAiPayload(ctx)) as Record<string, Object>;
      } catch (e) {
        ai = {};
      }
      let servers: Record<string, Object> = {};
      try {
        servers = JSON.parse(await exportNetworkSourcesPayload(ctx)) as Record<string, Object>;
      } catch (e) {
        servers = {};
      }
      const sync: SyncConfig = await loadSyncConfig(ctx);
      const aiFlat: AiConfig = await loadAiConfig(ctx);
      if (!settings.backupIncludeSecrets) {
        this.scrubBackupSecrets(ai, servers, sync);
        aiFlat.key = '';
      }
      const payload: BackupFile = {
        app: 'librera-harmony',
        version: 2,
        exportedAt: new Date().toISOString(),
        profile: getCurrentProfile(),
        settings: settings,
        recents: recents,
        bookmarks: bookmarks,
        notes: notes,
        playlists: playlists,
        stats: stats,
        ai: ai,
        servers: servers,
        sync: sync,
        aiFlat: aiFlat,
        includeSecrets: settings.backupIncludeSecrets
      };
      const body: string = JSON.stringify(payload, null, 2);
      const stamp: string = new Date().toISOString().substring(0, 16)
        .replace('T', '-').replace(':', '');
      const name: string = 'HowReadPro-backup-' + stamp + '.json';
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      opts.newFileNames = [name];
      const uris: Array<string> = await docPicker.save(opts);
      if (uris.length === 0) {
        return;
      }
      const f: fs.File = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, body);
      } finally {
        fs.closeSync(f);
      }
      const short: string = uris[0].substring(uris[0].lastIndexOf('/') + 1);
      const plCount: number = Object.keys(playlists).length;
      this.backupText = this.L($r('app.string.backup_exported')) + short;
      promptAction.showToast({ message: this.backupText });
      console.info(`[Index] Backup v2 written: ${short} (${recents.length} books / `
        + `${bookmarks.length} bookmarks / ${notes.length} notes / ${plCount} playlists)`);
      tlog('backup_exported', 'books=' + recents.length + ' bm=' + bookmarks.length
        + ' notes=' + notes.length + ' pl=' + plCount);
    } catch (e) {
      /* cancel (reject) or write failure: report, never fake success */
      this.backupText = this.L($r('app.string.common_export_failed'));
      console.error('[Index] backup cancelled or failed');
    }
  }

  /** 0.9.75 P1: one-time confirmation before writing plain-text secrets. */
  private confirmSecretBackup(): Promise<boolean> {
    return new Promise<boolean>((resolve: (v: boolean) => void) => {
      AlertDialog.show({
        title: this.L($r('app.string.backup_export')),
        message: this.L($r('app.string.backup_secrets_warn')),
        primaryButton: {
          value: this.L($r('app.string.common_cancel')),
          action: () => {
            resolve(false);
          }
        },
        secondaryButton: {
          value: this.L($r('app.string.common_confirm')),
          action: () => {
            resolve(true);
          }
        }
      });
    });
  }

  /** 0.9.75 P1: strip API keys / passwords (backupIncludeSecrets = false). */
  private scrubBackupSecrets(ai: Record<string, Object>,
    servers: Record<string, Object>, sync: SyncConfig): void {
    const vendors = ai['vendors'];
    if (vendors !== undefined) {
      const vm = vendors as Record<string, Object>;
      const names: string[] = Object.keys(vm);
      for (let i = 0; i < names.length; i++) {
        const v = vm[names[i]] as Record<string, Object>;
        v['apiKey'] = '';
      }
    }
    ai['apiKey'] = '';
    this.scrubServerPasswords(servers['webdav']);
    this.scrubServerPasswords(servers['smb']);
    this.scrubServerPasswords(servers['sftp']);
    this.scrubServerPasswords(servers['opdsAuth']);
    sync.password = '';
  }

  private scrubServerPasswords(arrObj: Object | undefined): void {
    if (arrObj === undefined) {
      return;
    }
    const arr = arrObj as Object[];
    if (!Array.isArray(arr)) {
      return;
    }
    for (let i = 0; i < arr.length; i++) {
      const item = arr[i] as Record<string, Object>;
      item['password'] = '';
      if (item['keyPass'] !== undefined) {
        item['keyPass'] = '';
      }
    }
  }

  /** 0.9.75 P1: import a backup JSON picked by the user (v1 and v2 accepted). */
  private async doRestore(): Promise<void> {
    const ctx = getContext(this);
    let tmp = '';
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      opts.fileSuffixFilters = ['json|json'];
      opts.maxSelectNumber = 1;
      const uris: Array<string> = await docPicker.select(opts);
      if (uris.length === 0) {
        return;
      }
      tmp = ctx.cacheDir + '/restore.json';
      const src: fs.File = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      try {
        fs.copyFileSync(src.fd, tmp);
      } finally {
        fs.closeSync(src);
      }
      const payload = JSON.parse(fs.readTextSync(tmp)) as BackupFile;
      try {
        fs.unlinkSync(tmp);
      } catch (e) { /* best effort */ }
      tmp = '';
      if (payload.app !== 'librera-harmony' || payload.settings === undefined) {
        this.backupText = this.L($r('app.string.backup_invalid'));
        promptAction.showToast({ message: this.L($r('app.string.backup_invalid')) });
        return;
      }
      if (typeof payload.version === 'number' && payload.version > 2) {
        this.backupText = this.L($r('app.string.backup_too_new'));
        promptAction.showToast({ message: this.backupText });
        return;
      }
      let warn: string = this.L($r('app.string.backup_import_warn'));
      if (typeof payload.profile === 'string' && payload.profile.length > 0
        && payload.profile !== getCurrentProfile()) {
        warn = warn + '\n(' + payload.profile + ' -> ' + getCurrentProfile() + ')';
      }
      AlertDialog.show({
        title: this.L($r('app.string.backup_import')),
        message: warn,
        primaryButton: { value: this.L($r('app.string.common_cancel')), action: () => {} },
        secondaryButton: {
          value: this.L($r('app.string.backup_import')),
          action: () => {
            this.applyRestore(payload);
          }
        }
      });
    } catch (e) {
      if (tmp.length > 0) {
        try { fs.unlinkSync(tmp); } catch (ee) { /* best effort */ }
      }
      this.backupText = this.L($r('app.string.backup_restore_failed'));
      console.error('[Index] import cancelled or failed');
    }
  }

  /** Replace %d placeholders in order (ArkTS String.replace only does one). */
  private fmtCounts(tpl: string, a: number, b: number, c: number, d: number): string {
    let out: string = tpl.replace('%d', String(a));
    out = out.replace('%d', String(b));
    out = out.replace('%d', String(c));
    out = out.replace('%d', String(d));
    return out;
  }

  /** 0.9.75 P1: cheap data-safety net before a multi-step restore overwrites. */
  private async snapshotBeforeRestore(ctx: Context): Promise<void> {
    try {
      const snap: BackupFile = {
        app: 'librera-harmony',
        version: 2,
        exportedAt: new Date().toISOString(),
        profile: getCurrentProfile(),
        settings: await loadSettings(ctx),
        recents: await exportRecentBooks(ctx),
        bookmarks: await exportBookmarks(ctx),
        notes: await exportAllNotes(ctx),
        playlists: exportPlaylistsPayload(ctx)
      };
      const p: string = ctx.cacheDir + '/pre-restore.json';
      const f: fs.File = fs.openSync(p, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, JSON.stringify(snap));
      } finally {
        fs.closeSync(f);
      }
      console.info('[Index] Pre-restore snapshot written: ' + p);
    } catch (e) {
      console.error('[Index] pre-restore snapshot failed');
    }
  }

  private async applyRestore(payload: BackupFile): Promise<void> {
    const ctx = getContext(this);
    const version: number = typeof payload.version === 'number' ? payload.version : 1;
    await this.snapshotBeforeRestore(ctx);
    /* 0.9.58 review: old exports lack newer fields — normalize via loadSettings */
    await saveSettings(ctx, payload.settings);
    this.settings = await loadSettings(ctx);
    this.dictProviderList = parseDictProviders(this.settings.dictProviders);
    const recents = Array.isArray(payload.recents) ? payload.recents : [];
    const marks = Array.isArray(payload.bookmarks) ? payload.bookmarks : [];
    await replaceRecentBooks(ctx, recents);
    const paths: string[] = [];
    for (let i = 0; i < recents.length; i++) {
      paths.push(recents[i].path);
    }
    await unhideRecentBooks(ctx, paths);
    await replaceBookmarks(ctx, marks);
    await clearBookmarkTombstonesFor(ctx, marks);
    let noteCount: number = 0;
    let plCount: number = 0;
    if (version >= 2) {
      /* 0.9.75: a missing field in a hand-edited/truncated v2 file must not
       * clear local data (only an explicitly present array replaces). */
      const notes: AiNote[] = Array.isArray(payload.notes) ? payload.notes : [];
      noteCount = notes.length;
      if (Array.isArray(payload.notes)) {
        await replaceAllNotes(ctx, notes);
      }
      const pls: Record<string, string[]> = payload.playlists !== undefined ? payload.playlists : {};
      plCount = Object.keys(pls).length;
      if (payload.playlists !== undefined) {
        importPlaylistsPayload(ctx, pls, true);
      }
      if (payload.stats !== undefined) {
        await importStatsSyncPayload(ctx, payload.stats as Record<string, Object>);
      }
      if (payload.ai !== undefined && Object.keys(payload.ai).length > 0) {
        /* the user explicitly re-imports the config: bypass tombstones */
        await clearAiDeleted(ctx);
        await importAiPayload(ctx, JSON.stringify(payload.ai as Record<string, Object>));
      }
      if (payload.aiFlat !== undefined) {
        const flat: AiConfig = payload.aiFlat;
        const curFlat: AiConfig = await loadAiConfig(ctx);
        if (flat.key.length === 0) {
          flat.key = curFlat.key;
        }
        await saveAiConfig(ctx, flat);
      }
      if (payload.servers !== undefined) {
        await importNetworkSourcesMerge(ctx, payload.servers as Record<string, Object>);
      }
      if (payload.sync !== undefined) {
        const incoming: SyncConfig = payload.sync as SyncConfig;
        const local: SyncConfig = await loadSyncConfig(ctx);
        const pw: string = typeof incoming.password === 'string' ? incoming.password : '';
        incoming.password = pw.length > 0 ? pw : local.password;
        await saveSyncConfig(ctx, incoming);
        this.syncCfg = await loadSyncConfig(ctx);
      }
    }
    /* 0.9.58 review: importing must not trigger loadLibrary's auto-open
     * last-book side effect mid-session. */
    this.lastBookAutoOpened = true;
    await this.loadLibrary();
    await this.loadBookmarkData();
    await this.loadStats();
    loadAiConfig(ctx).then((c: AiConfig) => {
      this.aiCfg = c;
    });
    this.loadServers();
    this.backupText = this.fmtCounts(this.L($r('app.string.backup_restored_items_fmt')),
      recents.length, marks.length, noteCount, plCount);
    promptAction.showToast({ message: this.backupText });
    tlog('backup_restored', 'books=' + recents.length + ' bm=' + marks.length
      + ' notes=' + noteCount + ' pl=' + plCount);
    console.info('[Index] Backup restored: ' + this.backupText);
  }

  /** 0.9.58: Android migrationDialog parity — rewrite a path prefix in
   *  recents + bookmarks (dk tombstones are basename-keyed, unaffected). */
  private async doMigrate(): Promise<void> {
    const fromRaw = this.migrateFrom;
    const toRaw = this.migrateTo;
    /* 0.9.58 review: normalize to trailing-slash prefixes — '/Books' must
     * not match '/Books2', and concatenation must keep the separator
     * (Android migrationDialog seeds prefixes with trailing '/'); 'to' must
     * be absolute like 'from' (the toast copy promises both). */
    const from = fromRaw.endsWith('/') ? fromRaw : fromRaw + '/';
    const to = toRaw.endsWith('/') ? toRaw : toRaw + '/';
    if (fromRaw.length === 0 || toRaw.length === 0 || from === to
      || !fromRaw.startsWith('/') || !toRaw.startsWith('/')) {
      promptAction.showToast({ message: this.L($r('app.string.migrate_invalid')) });
      return;
    }
    const ctx = getContext(this);
    const recents = await getRecentBooks(ctx);
    let changed = 0;
    for (let i = 0; i < recents.length; i++) {
      if (recents[i].path.startsWith(from)) {
        recents[i].path = to + recents[i].path.substring(from.length);
        changed++;
      }
    }
    if (changed > 0) {
      await replaceRecentBooks(ctx, recents);
    }
    const marks = await exportBookmarks(ctx);
    let markChanged = 0;
    for (let i = 0; i < marks.length; i++) {
      if (marks[i].path.startsWith(from)) {
        marks[i].path = to + marks[i].path.substring(from.length);
        markChanged++;
      }
    }
    if (markChanged > 0) {
      await replaceBookmarks(ctx, marks);
    }
    await this.loadLibrary();
    /* 0.9.58 review: the bookmarks page reads allBookmarks — refresh it so
     * rewritten paths show up without an app restart. */
    await this.loadBookmarkData();
    this.showMigrate = false;
    promptAction.showToast({ message: this.L($r('app.string.migrate_done_fmt')).replace('%d', String(changed + markChanged)) });
    console.info(`[Index] migrated ${changed} recents + ${markChanged} bookmarks: ${from} -> ${to}`);
  }

  /**
   * Seed a demo book (rawfile test.pdf) into the library on first run and
   * exercise the cover-generation pipeline (metadata + thumbnail PNG).
   */
  private async ensureDemoBook(): Promise<void> {
    try {
      const ctx = getContext(this);
      const demoPath = ctx.cacheDir + '/test.pdf';
      let existing: RecentBook | undefined = undefined;
      const list = await getRecentBooks(ctx);
      for (let i = 0; i < list.length; i++) {
        if (list[i].path === demoPath) {
          existing = list[i];
          break;
        }
      }
      if (existing !== undefined) {
        console.info(`[Index] Demo book exists: totalPages=${existing.totalPages} cover='${existing.coverPath}'`);
        if (existing.coverPath.length > 0 && existing.totalPages > 0) {
          return; /* demo book already has a cover */
        }
        await this.generateCover(ctx, existing);
      } else {
        /* extract rawfile into the sandbox and add a library entry */
        const content: Uint8Array = await ctx.resourceManager.getRawFileContent('test.pdf');
        const f = fs.openSync(demoPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, content.buffer);
        fs.closeSync(f);
        const book: RecentBook = {
          path: demoPath,
          title: 'test.pdf (demo)',
          page: 0,
          totalPages: 0,
          lastRead: new Date().toISOString(),
          star: false,
          coverPath: '',
          author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        await saveRecentBook(ctx, book);
        console.info('[Index] Demo book seeded');
        await this.generateCover(ctx, book);
      }

      /* Also seed a reflowable demo (Alice in Wonderland) so the EPUB
       * pipeline (layout / font size / reflow) is reachable from the UI. */
      const epubPath = ctx.cacheDir + '/test.epub';
      let epubExisting: RecentBook | undefined = undefined;
      const epubList = await getRecentBooks(ctx);
      for (let i = 0; i < epubList.length; i++) {
        if (epubList[i].path === epubPath) {
          epubExisting = epubList[i];
          break;
        }
      }
      if (epubExisting === undefined) {
        const epubContent: Uint8Array = await ctx.resourceManager.getRawFileContent('test.epub');
        const ef = fs.openSync(epubPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(ef.fd, epubContent.buffer);
        fs.closeSync(ef);
        const epubBook: RecentBook = {
          path: epubPath,
          title: 'Alice (demo EPUB)',
          page: 0,
          totalPages: 0,
          lastRead: new Date().toISOString(),
          star: false,
          coverPath: '',
          author: 'Lewis Carroll',
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        await saveRecentBook(ctx, epubBook);
        console.info('[Index] Demo EPUB seeded');
        await this.generateCover(ctx, epubBook);
      } else if (epubExisting.coverPath.length === 0 || epubExisting.totalPages === 0) {
        await this.generateCover(ctx, epubExisting);
      }

      /* Format demos (sprint F): TXT / HTML (reflowable) + CBZ (image comic) */
      await this.seedFormatDemo(ctx, 'demo.txt', 'demo.txt (TXT)', '');
      await this.seedFormatDemo(ctx, 'demo.html', 'demo.html (HTML)', '');
      await this.seedFormatDemo(ctx, 'demo.cbz', 'demo.cbz (CBZ)', '');
      /* Sprint J: MOBI / XPS / TIFF format demos */
      await this.seedFormatDemo(ctx, 'demo.mobi', 'demo.mobi (MOBI)', '');
      await this.seedFormatDemo(ctx, 'demo.xps', 'demo.xps (XPS)', '');
      await this.seedFormatDemo(ctx, 'demo.tiff', 'demo.tiff (TIFF)', '');
      await this.loadLibrary();
    } catch (e) {
      console.error('[Index] ensureDemoBook failed');
    }
  }

  /** Seed a rawfile demo book into the library, generating its cover once. */
  private async seedFormatDemo(ctx: Context, rawName: string, title: string, author: string): Promise<void> {
    try {
      const path = ctx.cacheDir + '/' + rawName;
      const list = await getRecentBooks(ctx);
      let existing: RecentBook | undefined = undefined;
      for (let i = 0; i < list.length; i++) {
        if (list[i].path === path) {
          existing = list[i];
          break;
        }
      }
      if (existing === undefined) {
        const content: Uint8Array = await ctx.resourceManager.getRawFileContent(rawName);
        const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, content.buffer);
        fs.closeSync(f);
        const book: RecentBook = {
          path: path,
          title: title,
          page: 0,
          totalPages: 0,
          lastRead: new Date().toISOString(),
          star: false,
          coverPath: '',
          author: author,
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        await saveRecentBook(ctx, book);
        console.info(`[Index] Demo seeded: ${title}`);
        await this.generateCover(ctx, book);
      } else if (existing.coverPath.length === 0 || existing.totalPages === 0) {
        await this.generateCover(ctx, existing);
      }
    } catch (e) {
      console.error(`[Index] seedFormatDemo failed: ${rawName}`);
    }
  }

  private async loadLibrary(): Promise<void> {
    try {
      const ctx = getContext(this);
      this.recentBooks = await getRecentBooks(ctx);
      this.starredBooks = await getRecentBooksStarred(ctx);
      /* 0.9.70: hidden-path set behind 清空/✕ */
      this.recentHidden = await getRecentHidden(ctx);
      /* Sprint N: load tag list */
      this.allTags = await getTagList(ctx);
      console.info(`[Index] Library loaded: ${this.recentBooks.length} recent, ${this.starredBooks.length} starred`);
      tlog('home_ready', 'recent=' + this.recentBooks.length + ' starred=' + this.starredBooks.length);
      /* Round 6: refresh the missing-files badge */
      this.missingCount = findMissingBooks(this.recentBooks).length;
      /* Round 8: scanned remote books + cache usage */
      this.loadRemoteBooks();
      /* Round 7: open the last book on launch (once, after the library is ready) */
      if (this.settings.openLastBook && !this.lastBookAutoOpened && this.recentBooks.length > 0) {
        this.lastBookAutoOpened = true;
        this.openBook(this.recentBooks[0]);
      }
    } catch (e) {
      console.error('[Index] loadLibrary failed');
    }
  }

  /* ---- Round 6: device scan / full-text search / missing cleanup (block B) ---- */

  /** Scan well-known folders and import books that are not in the library yet. */
  async runDeviceScan(): Promise<void> {
    if (this.scanBusy) {
      return;
    }
    this.scanBusy = true;
    try {
      const ctx = getContext(this);
      /* Round 7: scan-format whitelist + .nomedia skip (Android AppState.support*) */
      let extraRoots: string[] = [];
      if (publicDownloadSupported()) {
        const pub: string = publicDownloadDir();
        if (pub.length > 0) {
          extraRoots.push(pub);
        }
      }
      const hits: ScanHit[] = scanDeviceBooks(ctx, 3, parseScanFormats(this.settings.scanFormats), this.settings.skipNoMediaFolders, extraRoots);
      const known: string[] = [];
      for (let i = 0; i < this.recentBooks.length; i++) {
        known.push(this.recentBooks[i].path);
      }
      let added: number = 0;
      for (let i = 0; i < hits.length && added < 20; i++) {
        if (known.indexOf(hits[i].path) >= 0) {
          continue;
        }
        const target: string = importPathToDir(ctx, hits[i].path, booksRoot(ctx));
        if (target.length === 0) {
          continue;
        }
        /* 0.9.55: title/author derivation (Android BooksService parity):
         * original filename, or the Calibre metadata.opf facts when enabled */
        const base: string = hits[i].name.replace(/\.[^.]*$/, '');
        let title: string = base;
        let author: string = '';
        let series: string = '';
        let seriesIdx: number = 0;
        if (!this.settings.showOnlyOriginalFileNames) {
          const meta = this.settings.useCalibreOpf ? readCalibreMeta(hits[i].path) : null;
          if (meta !== null) {
            if (meta.title.length > 0) {
              title = meta.title;
            }
            if (meta.author.length > 0) {
              author = meta.author;
            }
            if (meta.series.length > 0) {
              series = meta.series;
              seriesIdx = meta.seriesIndex;
            }
          }
        }
        if (this.settings.seriesNumberInTitle && series.length > 0 && seriesIdx > 0) {
          title = title + ' (#' + (seriesIdx % 1 === 0 ? String(Math.round(seriesIdx)) : String(seriesIdx)) + ')';
        }
        const book: RecentBook = {
          path: target,
          title: title,
          page: 0,
          totalPages: 0,
          lastRead: new Date().toISOString(),
          star: false,
          coverPath: '',
          author: author,
          tags: [],
          series: series,
          genre: '',
          status: 0
        };
        await saveRecentBook(ctx, book);
        this.generateCover(ctx, book);
        added++;
      }
      await this.loadLibrary();
      promptAction.showToast({ message: `\u626B\u63CF\u5B8C\u6210\uFF1A\u53D1\u73B0 ${hits.length} \u4E2A\u6587\u4EF6\uFF0C\u65B0\u5BFC\u5165 ${added} \u672C` });
      console.info(`[Index] Device scan: ${hits.length} files, ${added} imported`);
      tlog('device_scan_done', 'found=' + hits.length + ' imported=' + added);
    } finally {
      this.scanBusy = false;
    }
  }

  /** Open a full-text hit at its page. */
  openLibHit(hit: LibSearchHit): void {
    this.prefetchOpen(hit.path);
    router.pushUrl({ url: 'components/Reader', params: { docPath: hit.path, title: hit.title, jumpPage: String(hit.page) } });
  }

  /** Remove library entries whose backing files have disappeared. */
  async cleanupMissing(): Promise<void> {
    const missing: string[] = findMissingBooks(this.recentBooks);
    if (missing.length === 0) {
      return;
    }
    const keep: RecentBook[] = this.recentBooks.filter((b: RecentBook) => missing.indexOf(b.path) < 0);
    await replaceRecentBooks(getContext(this), keep);
    await this.loadLibrary();
    promptAction.showToast({ message: `\u5DF2\u79FB\u9664 ${missing.length} \u6761\u5931\u6548\u8BB0\u5F55` });
  }

  /* ---- Round 6: profile management (block G) ---- */

  /** Open the profile panel and refresh the profile list. */
  async openProfilePanel(): Promise<void> {
    this.profileList = await listProfiles(getContext(this));
    this.profileInput = '';
    this.showProfile = true;
  }

  /** Create a new empty profile. */
  async doCreateProfile(): Promise<void> {
    const ok: boolean = await createProfile(getContext(this), this.profileInput);
    if (!ok) {
      promptAction.showToast({ message: $r('app.string.prof_invalid') });
      return;
    }
    this.profileInput = '';
    this.profileList = await listProfiles(getContext(this));
    promptAction.showToast({ message: $r('app.string.prof_created') });
  }

  /** Switch the active profile and reload all profile-scoped data. */
  async doSwitchProfile(name: string): Promise<void> {
    const ok: boolean = await switchProfile(getContext(this), name);
    if (!ok) {
      return;
    }
    this.showProfile = false;
    this.settings = await loadSettings(getContext(this));
    await this.loadLibrary();
    this.loadBookmarkData();
    this.loadStats();
    promptAction.showToast({ message: `\u5DF2\u5207\u6362\u5230\u6863\u6848\uFF1A${name}` });
    console.info(`[Index] Profile switched to ${name}`);
  }

  /** Delete a non-default profile (its data becomes unreachable). */
  async doDeleteProfile(name: string): Promise<void> {
    const ok: boolean = await deleteProfile(getContext(this), name);
    if (!ok) {
      promptAction.showToast({ message: $r('app.string.prof_nodelete') });
      return;
    }
    if (getCurrentProfile() === DEFAULT_PROFILE) {
      this.settings = await loadSettings(getContext(this));
      await this.loadLibrary();
      this.loadBookmarkData();
      this.loadStats();
    }
    this.profileList = await listProfiles(getContext(this));
    promptAction.showToast({ message: `\u6863\u6848 ${name} \u5DF2\u5220\u9664` });
  }

  /** Profile management overlay (list / switch / create / delete). */
  @Builder
  buildProfileOverlay() {
    Column({ space: 10 }) {
      Text($r('app.string.prof_title'))
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.txtPri())
      Text($r('app.string.prof_hint'))
        .fontSize(11).fontColor(this.txtHint())
      Text(`\u5F53\u524D\uFF1A${getCurrentProfile()}`)
        .fontSize(12).fontColor(this.thm())
      List() {
        ForEach(this.profileList, (name: string) => {
          ListItem() {
            Row({ space: 8 }) {
              Text(name === DEFAULT_PROFILE ? $r('app.string.common_default') : name)
                .fontSize(13).fontColor(this.txtPri()).layoutWeight(1)
              if (name !== getCurrentProfile()) {
                Text($r('app.string.common_switch')).fontSize(12).fontColor(this.thm())
                  .onClick(() => {
                    this.doSwitchProfile(name);
                  })
                Text($r('app.string.common_delete')).fontSize(12).fontColor('#b71c1c')
                  .onClick(() => {
                    this.doDeleteProfile(name);
                  })
              } else {
                Text('\u2713').fontSize(14).fontColor('#2a7')
              }
            }
            .width('100%').padding({ top: 8, bottom: 8, left: 8, right: 8 })
          }
        }, (name: string) => name)
      }
      .height(140)
      .divider({ strokeWidth: 1, color: this.inputBg(), startMargin: 8, endMargin: 8 })

      Row({ space: 8 }) {
        TextInput({ placeholder: $r('app.string.prof_new_name'), text: this.profileInput })
          .fontSize(13).height(34).layoutWeight(1)
          .onChange((v: string) => {
            this.profileInput = v;
          })
        Button($r('app.string.common_new'))
          .fontSize(13).height(34)
          .backgroundColor(this.thm()).fontColor(Color.White)
          .onClick(() => {
            this.doCreateProfile();
          })
      }
      .width('100%')

      Button($r('app.string.common_close'))
        .fontSize(13).height(34).width('100%')
        .backgroundColor(this.chipBg()).fontColor(this.txtPri())
        .onClick(() => {
          this.showProfile = false;
        })
    }
    .width('78%')
    .padding(14)
    .borderRadius(12)
    .backgroundColor(this.cardBg())
  }

  /**
   * Handle "open with" file-association launches: EntryAbility stashed the
   * want URI in AppStorage; import it and jump straight to the Reader.
   */
  private consumePendingUri(): void {
    const uri: string | undefined = AppStorage.get<string>(KEY_PENDING_URI);
    if (uri === undefined || uri.length === 0) {
      return;
    }
    AppStorage.setOrCreate(KEY_PENDING_URI, '');
    console.info(`[Index] Pending open-with URI: ${uri}`);
    tlog('open_with_uri', 'uri=' + uri);
    try {
      const ctx = getContext(this);
      const target = importBookUri(ctx, uri);
      if (target.length === 0) {
        tlog('open_with_import_fail', 'uri=' + uri);
        promptAction.showToast({ message: this.L($r('app.string.import_failed')) });
        console.error('[Index] open-with import failed');
        return;
      }
      const lastSlash: number = target.lastIndexOf('/');
      const fileName = lastSlash >= 0 ? target.substring(lastSlash + 1) : target;
      tlog('open_with_import_ok', 'name=' + fileName);
      /* 0.9.56 review fix: open-with imports copy ONE file into the sandbox,
       * so no <base>.opf sidecar is reachable here (readCalibreMeta would
       * always return null) — the title is the file base name; author/series
       * unknown. Auto-add gate: Android isAutoAddToLibrary. */
      const book: RecentBook = {
        path: target,
        title: fileName.replace(/\.[^.]*$/, ''),
        page: 0,
        totalPages: 0,
        lastRead: new Date().toISOString(),
        star: false,
        coverPath: '',
        author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
      };
      if (this.settings.autoAddToLibrary) {
        saveRecentBook(ctx, book);
        this.generateCover(ctx, book);
      }
      this.prefetchOpen(target);
      router.pushUrl({ url: 'components/Reader', params: { docPath: target, title: fileName } })
        .then(() => {
          console.info(`[Index] Navigated to Reader (open-with: ${fileName})`);
        })
        .catch((err: Error) => {
          console.error('[Index] Navigate failed: ' + JSON.stringify(err));
        });
    } catch (e) {
      console.error('[Index] Open-with import failed: ' + JSON.stringify(e));
    }
  }

  /** ci/autotest-hmos seed hook: download hrSeedUrl into the sandbox cache and
   *  register it as a library book (test-only; triggered by aa start --ps). */
  private consumeSeedUrl(): void {
    const url: string | undefined = AppStorage.get<string>('hrSeedUrl');
    if (url === undefined || url.length === 0) {
      return;
    }
    AppStorage.setOrCreate('hrSeedUrl', '');
    tlog('seed_start', 'url=' + url);
    const ctx = getContext(this);
    let fileName = url.substring(url.lastIndexOf('/') + 1);
    const q: number = fileName.indexOf('?');
    if (q > 0) {
      fileName = fileName.substring(0, q);
    }
    if (fileName.length === 0) {
      fileName = 'seed_book';
    }
    const dl = http.createHttp();
    dl.request(url, { connectTimeout: 10000, readTimeout: 120000,
      expectDataType: http.HttpDataType.ARRAY_BUFFER })
      .then((resp: http.HttpResponse) => {
        dl.destroy();
        /* 0.9.45: a non-2xx body (e.g. the 503-byte 401 page from an
         * authenticated WebDAV URL) must never land as a "book" - the
         * garbage file later aborts the engine when opened. */
        const seedCode: number = resp.responseCode;
        if (seedCode < 200 || seedCode > 299) {
          tlog('seed_fail', 'code=' + seedCode);
          return;
        }
        const buf = resp.result as ArrayBuffer;
        const path: string = ctx.cacheDir + '/' + fileName;
        const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, buf);
        fs.closeSync(f);
        const seedExt: string = fileName.indexOf('.') >= 0
          ? fileName.substring(fileName.lastIndexOf('.') + 1).toLowerCase() : '';
        if (audioExtOk(seedExt)) {
          /* ci seed hook: audio fixtures land in the 有声书 list (FN-33) */
          importAudioUri(ctx, path, fileName).then((ap: string): void => {
            const ab: AudioBook = { path: ap, title: fileName, author: '', durationMs: 0,
              positionMs: 0, lastPlayed: new Date().toISOString(), chapters: [] };
            upsertAudioBook(ctx, ab).then((): void => {
              this.loadLibrary();
              tlog('audio_seed_done', 'name=' + fileName);
            });
          }).catch((err: Error): void => {
            tlog('seed_fail', 'audio=' + String(err));
          });
          return;
        }
        const book: RecentBook = { path: path, title: fileName, page: 0, totalPages: 0,
          lastRead: new Date().toISOString(), star: false, coverPath: '', author: '',
          tags: [], series: '', genre: '', status: 0 };
        saveRecentBook(ctx, book).then(() => {
          this.loadLibrary();
          tlog('seed_done', 'name=' + fileName + ' size=' + buf.byteLength);
        });
      })
      .catch((err: Error) => {
        dl.destroy();
        tlog('seed_fail', 'err=' + String(err));
      });
  }

  /** ci seed hook: download hrSeedFolderUrl (a ZIP) and unpack it into
   *  cacheDir/<name>/ (the default 书库文件夹 row points at cacheDir, so the
   *  folder shows up in My Files). Test-only, like hrSeedUrl. */
  private consumeSeedFolder(): void {
    const url: string | undefined = AppStorage.get<string>('hrSeedFolderUrl');
    if (url === undefined || url.length === 0) {
      return;
    }
    AppStorage.setOrCreate('hrSeedFolderUrl', '');
    tlog('seed_folder_start', 'url=' + url);
    const ctx = getContext(this);
    let name: string = url.substring(url.lastIndexOf('/') + 1);
    const q: number = name.indexOf('?');
    if (q > 0) {
      name = name.substring(0, q);
    }
    if (name.toLowerCase().endsWith('.zip')) {
      name = name.substring(0, name.length - 4);
    }
    if (name.length === 0) {
      name = 'seedfolder';
    }
    const dir: string = ctx.cacheDir + '/' + name;
    const dl = http.createHttp();
    dl.request(url, { connectTimeout: 10000, readTimeout: 120000,
      expectDataType: http.HttpDataType.ARRAY_BUFFER })
      .then(async (resp: http.HttpResponse) => {
        dl.destroy();
        const code: number = resp.responseCode;
        if (code < 200 || code > 299) {
          tlog('seed_folder_fail', 'code=' + code);
          return;
        }
        const buf = resp.result as ArrayBuffer;
        const zipPath: string = ctx.filesDir + '/.seed_' + name + '.zip';
        const f = fs.openSync(zipPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, buf);
        fs.closeSync(f);
        try {
          fs.rmdirSync(dir);
        } catch (e) { /* fresh */ }
        fs.mkdirSync(dir, true);
        const zopt: zlib.Options = { level: 1 };
        await zlib.unzipFile(zipPath, dir, zopt);
        try {
          fs.unlinkSync(zipPath);
        } catch (e) { /* ignore */ }
        tlog('seed_folder_done', 'dir=' + name);
        if (this.browseCurrentDir.length > 0) {
          this.listBrowseDir();
        }
      })
      .catch((err: Error) => {
        dl.destroy();
        tlog('seed_folder_fail', 'err=' + String(err));
      });
  }

  /**
   * Generate a cover thumbnail PNG for a book: open the doc, read metadata,
   * render page 0 at low zoom, encode to PNG in cacheDir/covers/.
   * Also backfills author + totalPages into the persisted record (B2).
   */
  private async generateCover(ctx: Context, book: RecentBook): Promise<void> {
    let handle: ESObject = undefined;
    try {
      /* 0.9.72: convertible formats get a cached conversion first */
      let openPath: string = book.path;
      const bExt: string = fileExtOf(book.path);
      if (isNativeConvertExt(bExt)) {
        openPath = await convertForOpen(ctx, book.path, bExt);
      } else if (isConvertibleExt(bExt)) {
        openPath = await convertToHtml(ctx, book.path, bExt);
      }
      handle = openDocument(openPath);
      const pages: number = pageCount(handle);
      book.totalPages = pages;

      /* B2: metadata backfill — gated by 显示PDF元数据中的作者和书名
       * (Android isAuthorTitleFromMetaPDF; unconditional before 0.9.55) */
      try {
        const info: DocumentInfo = getDocumentInfo(handle);
        if (this.settings.authorTitleFromMetaPDF) {
          if (info.author !== undefined && info.author !== null && info.author.length > 0) {
            book.author = info.author;
          }
          if (info.title !== undefined && info.title !== null && info.title.length > 0
            && !this.settings.showOnlyOriginalFileNames && this.hasBareTitle(book)) {
            book.title = info.title;
          }
        }
      } catch (e) {
        /* metadata optional */
      }

      /* render page 0 at low zoom for the cover */
      const coverOpts: RenderOptions = { zoom: 0.18 };
      const res: RenderResult = await renderPageAsync(handle, 0, coverOpts);
      const opts: image.InitializationOptions = {
        size: { width: res.width, height: res.height },
        pixelFormat: image.PixelMapFormat.RGBA_8888
      };
      const pm: image.PixelMap = await image.createPixelMap(res.data, opts);

      /* encode to PNG in cacheDir/covers/ */
      const coversDir = ctx.cacheDir + '/covers';
      try {
        fs.mkdirSync(coversDir);
      } catch (e) {
        /* already exists (2nd+ cover) -> fine */
      }
      const safe = book.path.replace(/[\/\\:]/g, '_').substring(0, 60);
      const coverFile = coversDir + '/' + safe + '.png';
      const f = fs.openSync(coverFile, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      const packer: image.ImagePacker = image.createImagePacker();
      const pOpts: image.PackingOption = { format: 'image/png', quality: 80 };
      await packer.packToFile(pm, f.fd, pOpts);
      packer.release();
      fs.closeSync(f);
      book.coverPath = coverFile;
      /* persist cover + totalPages + author together */
      await saveRecentBook(ctx, book);
      console.info(`[Index] Cover generated: ${coverFile} (${res.width}x${res.height}), author='${book.author}'`);
    } catch (e) {
      const msg: string = e instanceof Error ? e.message : JSON.stringify(e);
      console.error(`[Index] Cover generation failed for ${book.title}: ${msg}`);
    } finally {
      if (handle !== undefined) {
        try { closeDocument(handle); } catch (_e) {}
      }
    }
  }

  private async openFilePicker(): Promise<void> {
    try {
      const ctx = getContext(this);
      let documentPicker = new picker.DocumentViewPicker(ctx);
      let options: picker.DocumentSelectOptions = {
        /* 0.9.75 P1: every supported book family (0.9.72+ formats too) */
        fileSuffixFilters: ['PDF|pdf', 'EPUB|epub', 'TXT|txt|md', 'HTML|html|htm|xhtml|mhtml|shtml',
          'CBZ|cbz|cbr', 'MOBI|mobi|azw|azw3|azw4|prc|pdb', 'XPS|xps|oxps', 'TIFF|tiff|tif',
          'FB2|fb2|fbd', 'DOC|doc|docx', 'RTF|rtf', 'ODT|odt', 'DJVU|djvu|djv', 'ZIP|zip|okular'],
        maxSelectNumber: 20,
      };

      const uris: Array<string> = await documentPicker.select(options);
      if (uris.length === 0) {
        console.info('[Index] Picker cancelled');
        return;
      }
      console.info(`[Index] Picked ${uris.length} file(s)`);

      /* import each, save to library, generate cover, then open the first */
      let firstPath = '';
      let firstTitle = '';
      for (let i = 0; i < uris.length; i++) {
        const target = importBookUri(ctx, uris[i]);
        if (target.length === 0) {
          continue;
        }
        const lastSlash: number = target.lastIndexOf('/');
        const fileName = lastSlash >= 0 ? target.substring(lastSlash + 1) : target;
        const book: RecentBook = {
          path: target,
          title: fileName,
          page: 0,
          totalPages: 0,
          lastRead: new Date().toISOString(),
          star: false,
          coverPath: '',
          author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        await saveRecentBook(ctx, book);
        this.generateCover(ctx, book);
        if (i === 0) {
          firstPath = target;
          firstTitle = fileName;
        }
      }
      await this.loadLibrary();
      if (firstPath.length === 0) {
        promptAction.showToast({ message: this.L($r('app.string.import_failed')) });
        return;
      }

      /* Navigate to Reader with the first picked document */
      this.prefetchOpen(firstPath);
      router.pushUrl({ url: 'components/Reader', params: { docPath: firstPath, title: firstTitle } })
        .then(() => {
          console.info(`[Index] Navigated to Reader (picked ${uris.length} file(s))`);
        })
        .catch((err: Error) => {
          console.error('[Index] Navigate failed: ' + JSON.stringify(err));
        });
    } catch (e) {
      console.error('[Index] Picker error: ' + JSON.stringify(e));
    }
  }

  private async onToggleStar(book: RecentBook): Promise<void> {
    try {
      const ctx = getContext(this);
      const newStar = await toggleStar(ctx, book.path);
      book.star = newStar;
      await this.loadLibrary();
      console.info(`[Index] Star ${book.title} -> ${newStar}`);
    } catch (e) {
      console.error('[Index] toggleStar failed');
    }
  }

  /** 0.9.34 P2-14: pre-open a tapped local book on a worker during the reader
   * startup window (Android OpenPrefetch parity). Remote URIs and convert-only
   * formats are skipped; failures fall through to the reader's own sync open. */
  private prefetchOpen(path: string): void {
    /* 2026-12-04: disabled. An openDocumentAsync handle (worker-thread MuPDF
     * context) renders EMPTY pages when its render runs on the main thread
     * (observed on PDF/EPUB/TXT). Correctness beats the ~100ms open win. */
    if (path.length >= 0) {
      return;
    }
    try {
      if (path.startsWith('remote://')) {
        return;
      }
      const dot = path.lastIndexOf('.');
      if (dot < 0) {
        return;
      }
      const ext = path.substring(dot + 1).toLowerCase();
      if (ext === 'txt' || ext === 'doc' || ext === 'docx' || ext === 'rtf' || ext === 'mht' || ext === 'mhtml'
        || ext === 'azw' || ext === 'azw3' || ext === 'cbr' || ext === 'zip' || ext === 'okular') {
        return; /* converted/container formats: a pre-open of the source would miss */
      }
      OpenPrefetch.start(path);
    } catch (_e) { /* prefetch is best effort */ }
  }

  private openBook(book: RecentBook): void {
    /* P3/R1: uniform unsupported-format gate (parity with the remote path,
     * remoteOpenCore). The list is empty today, so this never fires yet - but
     * a future ENGINE_UNSUPPORTED_EXTS addition must fail the same way for
     * local opens as for remote ones. */
    const gateExt: string = fileExtOf(book.path);
    if (isEngineUnsupportedExt(gateExt)) {
      tlog('unsupported_gate_local', 'ext=' + gateExt);
      AlertDialog.show({
        title: '无法打开',
        message: `鸿蒙版暂不支持打开 ${gateExt.toUpperCase()} 格式，文件保留在原位置。`,
        primaryButton: {
          value: '知道了',
          action: () => {}
        }
      });
      return;
    }
    this.wasReaderOpen = true; /* 0.9.69: arms the reader-close interstitial */
    this.prefetchOpen(book.path);
  tlog('book_open_tap', 'title=' + book.title);
    /* Round 7: alwaysPage1 forces page 1 in the Reader (ignores saved progress) */
    router.pushUrl({
      url: 'components/Reader',
      params: { docPath: book.path, title: book.title, alwaysPage1: this.settings.alwaysPage1 ? '1' : '0' }
    })
      .then(() => {
        console.info(`[Index] Opened book: ${book.title}`);
      })
      .catch((err: Error) => {
        console.error('[Index] Navigate to book failed');
      });
  }

  /** Render a single library list row with cover, meta and star. */
  @Builder
  BookRow(book: RecentBook) {
    Row() {
      /* cover thumbnail (Round 7: size pref + show-covers toggle) */
      if (book.coverPath.length > 0 && this.settings.showBookCovers) {
        Image(book.coverPath)
          .width(this.settings.coverListSize > 0 ? this.settings.coverListSize : 52)
          .height(this.settings.coverListSize > 0 ? Math.round(this.settings.coverListSize * 1.35) : 70)
          .objectFit(this.settings.cropCovers ? ImageFit.Cover : ImageFit.Contain)
          .borderRadius(4)
          .backgroundColor(this.divColor())
      } else {
        Column() {
          Text('📄')
            .fontSize(26)
        }
        .width(52).height(70)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.inputBg())
        .borderRadius(4)
      }

      Column({ space: 2 }) {
        Text(book.title.length > 22 ? book.title.substring(0, 22) + '…' : book.title)
          .fontSize(13)
          .fontColor(this.txtPri())
          .maxLines(1)
        if (book.author.length > 0) {
          Text(this.fmtAuthor(book.author))
            .fontSize(11)
            .fontColor(this.txtHint())
            .maxLines(1)
        }
        Text(book.totalPages > 0 ? `p${book.page + 1}/${book.totalPages}` : '')
          .fontSize(11)
          .fontColor(Color.Gray)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 8 })

      /* star toggle */
      Text(book.star ? '★' : '☆')
        .fontSize(22)
        .fontColor(book.star ? '#f5a623' : this.txtFaint())
        .margin({ right: 6 })
        .onClick(() => {
          this.onToggleStar(book);
        })
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
    .onClick(() => {
      this.openBook(book);
    })
  }

  /** Android-aligned shell: top bar + 4 bottom tabs + left drawer + FAB + overlays. */
  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      // ---- main column: top bar + tabs ----
      Column() {
        // Top bar (Android imageParent1: 48dp brand color #3949AB, hamburger + title + import)
        Row() {
          Image($r('app.media.ic_menu'))
            .width(24).height(24).fillColor(Color.White)
            .width(44).height(44).padding(10)
            .id('top_menu_btn')
            .onClick(() => {
              this.showDrawer = true;
              this.pickRandomQuote();
            })
          Text(this.topTitle)
            .fontSize(this.fsp(18)).fontWeight(FontWeight.Bold).fontColor(Color.White)
            .layoutWeight(1)
            .textAlign(TextAlign.Start)
            .padding({ left: 6 })
        }
        .width('100%').height(48)
        .backgroundColor(this.barColor())
        .direction(this.uiRtl ? Direction.Rtl : Direction.Ltr)

        /* 2026-09-19: network browse (WebDAV/SMB/SFTP/OPDS) renders as a single
           full page above the tab content; the bar-height padding strip keeps
           the tab bar visible and clickable (tap = jump away), BACK closes too. */
        Stack() {
        // 4 tabs, bottom by default; top position optional (Android tapPositionTop).
        // Round 7: tabsOrder drives the display order (content dispatcher) + icon-only labels.
        Tabs({ barPosition: this.settings.tabPositionTop ? BarPosition.Start : BarPosition.End, index: this.tabPos }) {
          TabContent() {
            this.tabContentFor(0)
          }
          .tabBar(this.tabLabelFor(0))

          TabContent() {
            this.tabContentFor(1)
          }
          .tabBar(this.tabLabelFor(1))

          TabContent() {
            this.tabContentFor(2)
          }
          .tabBar(this.tabLabelFor(2))

          TabContent() {
            this.tabContentFor(3)
          }
          .tabBar(this.tabLabelFor(3))
        }
        .width('100%')
        .height('100%')
        .barMode(BarMode.Fixed)
        .barHeight(70)
        .barBackgroundColor(this.barColor())
        .backgroundColor(this.pageBg())
        .onChange((pos: number) => {
          this.onTabPos(pos);
          /* 2026-09-19: tapping the tab bar leaves the browse page directly */
          if (this.activeOverlay === 2) {
            this.activeOverlay = 0;
          }
        })
        /* browse page above the tabs; the padding strip exposes the tab bar */
        if (this.activeOverlay === 2) {
          Column() {
            this.buildNetworkOverlay()
          }
          .width('100%')
          .height('100%')
          .padding({ top: this.settings.tabPositionTop ? 70 : 0, bottom: this.settings.tabPositionTop ? 0 : 70 })
          .hitTestBehavior(HitTestMode.Transparent)
        }
        }
        .width('100%')
        .layoutWeight(1)
        /* 0.9.69: banner ad slot above the bottom tab bar (Android MainTabs2
         * adFrame2 parity); AutoAdComponent loads itself, dormant (no node)
         * when the slot id is empty or Pro is unlocked. */
        if (bannerVisible()) {
          AutoAdComponent({
            adParam: bannerParams(),
            adOptions: loadOptions(),
            displayOptions: displayOpts(),
            interactionListener: bannerListener()
          })
            .width('100%')
            .height(80)
            .id('ads_banner')
        }
      }
      .width('100%')
      .height('100%')

      // ---- full-screen sub-page: 最近阅读 / 书签笔记 (2026-09-18, home 更多) ----
      if (this.subPage > 0) {
        this.buildSubPage()
      }

      // ---- FAB "continue last book" (Android fabLastBook: home + library only) ----
      if (this.currentTab === 0 || this.currentTab === 1) {
        Button() {
          Image($r('app.media.ic_book_open'))
            .width(24).height(24).fillColor(Color.White)
        }
        .width(52).height(52)
        .backgroundColor(this.thm())
        .borderRadius(26)
        .id('fab_open_last')
        .shadow({ radius: 8, color: '#44000000', offsetX: 0, offsetY: 2 })
        .margin({ right: 16, bottom: this.settings.tabPositionTop ? 24 : 62 })
        .translate({ x: this.fabDx, y: this.fabDy })
        .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 5 })
          .onActionStart((e: GestureEvent) => {
            this.fabBaseX = this.fabDx;
            this.fabBaseY = this.fabDy;
          })
          .onActionUpdate((e: GestureEvent) => {
            this.fabDx = this.clampFabX(this.fabBaseX + e.offsetX);
            this.fabDy = this.clampFabY(this.fabBaseY + e.offsetY);
          }))
        .onClick(() => {
          this.openLastBook();
        })
      }

      // ---- per-book action menu (Android hr19) ----
      if (this.libMenuPath.length > 0) {
        this.buildLibMenuDialog()
      }

      if (this.showLibEdit) {
        this.buildLibEditDialog()
      }

      // ---- 标签管理 dialog (Android FN-13 parity) ----
      if (this.showTagDialog) {
        this.buildTagDialog()
      }
      if (this.showTagFilter) {
        this.buildTagFilterDialog()
      }
      /* 0.9.77 A4: batch delete/tag dialogs */
      if (this.showBatchDelete) {
        this.buildBatchDeleteDialog()
      }
      if (this.showBatchTag) {
        this.buildBatchTagDialog()
      }
      /* B2: WebDAV write dialogs */
      if (this.showDavNewDir) {
        this.buildDavNewDirDialog()
      }
      if (this.showDavRename) {
        this.buildDavRenameDialog()
      }
      if (this.showDavDelete) {
        this.buildDavDeleteDialog()
      }
      /* B1: SMB/SFTP write dialogs */
      if (this.showNetNewDir) {
        this.buildNetNewDirDialog()
      }
      if (this.showNetRename) {
        this.buildNetRenameDialog()
      }
      if (this.showNetDelete) {
        this.buildNetDeleteDialog()
      }

      // ---- 阅读统计 chart dialog (Android stats chart popup) ----
      if (this.showStatsChart) {
        this.buildStatsChartDialog()
      }

      // ---- 0.9.50: 书架排序/视图弹单 (Android MyPopupMenu parity) ----
      if (this.showSortMenu) {
        this.buildSortMenuDialog()
      }
      if (this.showViewMenu) {
        this.buildViewMenuDialog()
      }
      /* 0.9.70: recent page view popup + 清空 confirm (Android RecentFragment2) */
      if (this.showRecentViewMenu) {
        this.buildRecentViewMenu()
      }
      if (this.showRecentClear) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showRecentClear = false;
          })
        this.buildRecentClearConfirm()
      }

      // ---- 0.9.51: 多文档搜索 (Android MultyDocSearchDialog) ----
      if (this.showMultySearch) {
        this.buildMultySearchDialog()
      }

      // ---- 0.9.55: 在线阅读(Pro) 调节 / 缓存管理 / 锁屏密码 dialogs ----
      if (this.showRemoteCfg) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showRemoteCfg = false;
          })
        this.buildRemoteCfgDialog()
      }
      if (this.showCacheMgr) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showCacheMgr = false;
          })
        this.buildCacheMgrDialog()
      }
      if (this.showMigrate) {
        /* 0.9.58 review: the builder carries its own centered mask — an
         * extra full-screen mask here darkened the background twice. */
        this.buildMigrateDialog()
      }
      if (this.showLockPass) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showLockPass = false;
          })
        this.buildLockPassDialog()
      }


      // ---- AI 大模型接入 dialog (Android hr08) ----
      if (this.showAiDialog) {
        this.buildAiDialog()
      }

      // ---- AI 简介书籍 dialog (Android hr19 + hr17) ----
      if (this.showAiIntro) {
        this.buildAiIntroDialog()
      }

      // ---- playlists dialogs (round 4 B) ----
      if (this.showPlPick) {
        this.buildPlaylistPickDialog()
      }
      if (this.showPlManage) {
        this.buildPlManageDialog()
      }
      if (this.showPlItems) {
        this.buildPlItemsDialog()
      }

      // ---- 0.9.71: 我的珍藏 popups (view/sort/section-filter/tag-chooser) ----
      if (this.showStarViewMenu) {
        this.buildStarViewMenu()
      }
      if (this.showStarSortMenu) {
        this.buildStarSortMenu()
      }
      if (this.showStarFilter) {
        this.buildStarFilterMenu()
      }
      if (this.showStarTagMenu) {
        this.buildStarTagMenu()
      }
      if (this.showBmViewMenu) {
        this.buildBmViewMenu()
      }
      if (this.showBmCfg) {
        this.buildBmCfgMenu()
      }

      // ---- OPDS add/edit dialog (hr05) ----
      if (this.showOpdsEdit) {
        this.buildOpdsEditDialog()
      }

      if (this.showOpdsAuth) {
        this.buildOpdsAuthDialog()
      }

      // ---- WebDAV add/edit dialog (hr06) ----
      if (this.showDavEdit) {
        this.buildDavEditDialog()
      }
      if (this.showDavBrowse) {
        this.buildDavBrowseDialog()
      }

      if (this.showDirPick) {
        this.buildDirPickDialog()
      }

      // ---- SMB/SFTP add/edit dialogs ----
      if (this.showSmbEdit) {
        this.buildSmbEditDialog()
      }
      if (this.showSftpEdit) {
        this.buildSftpEditDialog()
      }

      // ---- 0.9.53: SMB/SFTP 起始目录浏览 ----
      if (this.showRemoteDirPick) {
        this.buildRemoteDirPickDialog()
      }

      // ---- WebDAV 同步 dialog (hr09) ----
      if (this.showSyncDialog) {
        this.buildSyncDialog()
      }

      // ---- 同步日志 page (hr09b) ----
      if (this.showSyncLog) {
        this.buildSyncLogDialog()
      }

      // ---- 0.9.57: WebDAV 同步路径 server-folder picker ----
      if (this.showDavPicker) {
        this.buildDavPickerDialog()
      }

      // ---- left drawer (Android DrawerLayout overlay) ----
      if (this.showDrawer) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showDrawer = false;
          })
        /* Row guarantees the panel sits at the LEFT; the weight-1 area closes it */
        Row() {
          this.buildDrawerPanel()
          Column() {}
            .layoutWeight(1).height('100%')
            .onClick(() => {
              this.showDrawer = false;
            })
        }
        .width('100%').height('100%')
      }

      // ---- modal overlays: bookmarks / about (network browse moved into the
      //      main column as a single full page, 2026-09-19) ----
      if (this.activeOverlay === 3) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.activeOverlay = 0;
          })
        this.buildAboutOverlay()
      }

      /* 0.9.69: Pro stub purchase confirm (debug builds only) — rendered
       * after the about overlay so it stacks ON TOP of it (the dialog is
       * opened from the about card; earlier placement put it underneath and
       * the confirm button was covered by the card). */
      if (this.showProStubBuy) {
        this.buildProStubBuyDialog()
      }
      /* Round 6: profile management overlay */
      if (this.showProfile) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showProfile = false;
          })
        this.buildProfileOverlay()
      }

      /* Round 7 dialogs: option sheet / color picker / tab order / exit confirm / licenses */
      if (this.showDictEdit) {
        this.buildDictEditDialog();
      }

      if (this.showOptSheet) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showOptSheet = false;
          })
        this.buildOptSheet()
      }
      if (this.showColorPick) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showColorPick = false;
          })
        this.buildColorPick()
      }
      if (this.showExitConfirm) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showExitConfirm = false;
          })
        this.buildExitConfirm()
      }
      if (this.showLicenses) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showLicenses = false;
          })
        this.buildLicenses()
      }


      if (this.activeOverlay === 5) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.activeOverlay = 0;
            this.showFileOps = false;
          })
        this.buildFileOpsOverlay()
      }
      if (this.activeOverlay === 6) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.activeOverlay = 0;
            this.showRename = false;
          })
        this.buildRenameOverlay()
      }
      if (this.showArchiveBrowser) {
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.showArchiveBrowser = false;
            this.archivePath = '';
            this.archiveEntries = [];
          })
        this.buildArchiveBrowser()
      }
      if (this.activeOverlay === 7) {
        /* app lock: full-screen, not dismissible by scrim */
        this.buildLockOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }

  /* Sprint O3: cross-library full-text search */
  @State libSearchQuery: string = '';
  @State libSearchResults: [string, number][] = []; /* [bookTitle, hitCount] */
  @State libSearching: boolean = false;

  private async doLibrarySearch(): Promise<void> {
    const q: string = this.libSearchQuery.trim();
    if (q.length === 0 || this.recentBooks.length === 0) return;
    this.libSearching = true;
    this.libSearchResults = [];
    console.info(`[Index] Library search '${q}' across ${this.recentBooks.length} books...`);
    const maxBooks: number = Math.min(this.recentBooks.length, 20);
    for (let i = 0; i < maxBooks; i++) {
      try {
        let sp: string = this.recentBooks[i].path;
        const bExt: string = fileExtOf(sp);
        if (isNativeConvertExt(bExt)) {
          sp = await convertForOpen(getContext(this), sp, bExt);
        } else if (isConvertibleExt(bExt)) {
          sp = await convertToHtml(getContext(this), sp, bExt);
        }
        const h: ESObject = openDocument(sp);
        const jsonStr: string = searchDocument(h, q);
        closeDocument(h);
        const parsed: object = JSON.parse(jsonStr) as object;
        const totalHits: number = parsed['totalHits'] !== undefined ? parsed['totalHits'] as number : 0;
        if (totalHits > 0) {
          this.libSearchResults.push([this.recentBooks[i].title, totalHits]);
        }
      } catch (e) {
        /* skip unreadable docs */
      }
    }
    this.libSearching = false;
    console.info(`[Index] Library search '${q}': ${this.libSearchResults.length} books with hits`);
  }

  /** Sprint N: return recent books filtered by star + active tag + sorted. */
  private getFilteredRecent(): RecentBook[] {
    let list: RecentBook[] = [];
    for (let i = 0; i < this.recentBooks.length; i++) {
      if (this.libStarFilter && !this.recentBooks[i].star) {
        continue;
      }
      if (this.activeTagFilter.length === 0 ||
          this.recentBooks[i].tags.includes(this.activeTagFilter)) {
        list.push(this.recentBooks[i]);
      }
    }
    if (this.recentSortMode === 1) {
      list = list.sort((a: RecentBook, b: RecentBook) => a.title.localeCompare(b.title));
    } else if (this.recentSortMode === 2) {
      list = list.sort((a: RecentBook, b: RecentBook) => a.author.localeCompare(b.author));
    }
    return list;
  }

  /** Sprint N: group books by author or series. */
  private getGroupedBooks(): [string, RecentBook[]][] {
    const groups: Map<string, RecentBook[]> = new Map();
    const filtered = this.getFilteredRecent();
    for (let i = 0; i < filtered.length; i++) {
      const book = filtered[i];
      const key = this.recentViewMode === 2 ? book.series
        : this.recentViewMode === 3 ? book.genre
          : book.author;
      const label = key.length > 0 ? key : this.L($r('app.string.tag_none'));
      if (groups.has(label)) {
        groups.get(label)!.push(book);
      } else {
        groups.set(label, [book]);
      }
    }
    const result: [string, RecentBook[]][] = [];
    groups.forEach((val: RecentBook[], keyStr: string) => {
      result.push([keyStr, val]);
    });
    return result;
  }

  @Builder
  buildRecentTab() {
    Scroll() {
      Column({ space: 8 }) {
        /* Sprint N: sort + filter bar */
        Row() {
          Button(this.recentSortMode === 0 ? $r('app.string.sort_recent') : this.recentSortMode === 1 ? 'A-Z' : $r('app.string.sort_author'))
            .fontSize(11).height(26)
            .onClick(() => { this.recentSortMode = (this.recentSortMode + 1) % 3; })
          Button(this.recentViewMode === 0 ? $r('app.string.view_list') : this.recentViewMode === 1 ? $r('app.string.sort_author') : this.recentViewMode === 2 ? $r('app.string.sort_series') : $r('app.string.view_genre'))
            .fontSize(11).height(26).margin({ left: 6 })
            .onClick(() => { this.recentViewMode = (this.recentViewMode + 1) % 4; })
          if (this.allTags.length > 0) {
            Text(this.activeTagFilter ? '\u7B5B:' + this.activeTagFilter : $r('app.string.lib_tags'))
              .fontSize(11).fontColor('#2a7').height(26)
              .margin({ left: 6 })
              .onClick(() => {
                this.showTagFilter = true;
              })
          }
        }.width('94%').margin({ bottom: 8 })

        if (this.getFilteredRecent().length === 0) {
          Text($r('app.string.lib_empty'))
            .fontSize(13).fontColor(this.txtFaint())
            .margin({ top: 40 })
        } else if (this.recentViewMode > 0) {
          /* Sprint N: grouped view */
          ForEach(this.getGroupedBooks(), (group: [string, RecentBook[]]) => {
            Column() {
              Text(group[0] + ' (' + group[1].length + ')')
                .fontSize(13).fontWeight(FontWeight.Bold)
                .width('94%').margin({ top: 8, bottom: 4 })
              ForEach(group[1], (book: RecentBook) => {
                Column() {
                  this.BookRow(book)
                  Divider().color(this.divColor())
                }
              }, (item: RecentBook) => item.path)
            }
          }, (g: [string, RecentBook[]]) => g[0])
        } else {
          ForEach(this.getFilteredRecent(), (book: RecentBook) => {
            Column() {
              this.BookRow(book)
              Divider().color(this.divColor())
            }
          }, (item: RecentBook) => item.path)
        }
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 8 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  buildStarredTab() {
    Scroll() {
      Column({ space: 8 }) {
        if (this.starredBooks.length === 0) {
          Text($r('app.string.star_empty'))
            .fontSize(13).fontColor(this.txtFaint())
            .margin({ top: 40 })
        } else {
          ForEach(this.starredBooks, (book: RecentBook) => {
            Column() {
              this.BookRow(book)
              Divider().color(this.divColor())
            }
          }, (item: RecentBook) => item.path)
        }
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 8 })
    }
    .width('100%')
    .height('100%')
  }

  /* ====== Sprint J6: WebDAV cloud drive =============================================== */
  /** Full URL of the current WebDAV directory (root + webdavPath). */
  private webdavDirUrl(): string {
    let u = this.webdavUrl.replace(/\/+$/, '');
    if (this.webdavPath.length > 0) {
      u = u + this.davEncodePath(this.webdavPath);
    }
    return u.endsWith('/') ? u : u + '/';
  }

  /** Navigate into a subdirectory (relative to the current dir). */
  private davOpenDir(dir: string): void {
    this.webdavPath = this.webdavPath + dir;
    this.webdavConnect();
  }

  /** Go up one directory level. */
  private davUp(): void {
    const p = this.webdavPath.replace(/\/+$/, '');
    const cut = p.lastIndexOf('/');
    this.webdavPath = cut >= 0 ? p.substring(0, cut + 1) : '';
    this.webdavConnect();
  }

  /* ---- B2: WebDAV write operations (Android has none; Harmony-side contract) ---- */
  private davAuth(): DavAuth {
    const s: DavServer | undefined = this.davSelected >= 0 && this.davSelected < this.davServers.length
      ? this.davServers[this.davSelected] : undefined;
    const a: DavAuth = {
      url: this.webdavUrl, user: s !== undefined ? s.user : '',
      password: s !== undefined ? s.password : ''
    };
    return a;
  }

  private davEntryUrl(name: string, isDir: boolean): string {
    return this.webdavDirUrl() + encodeURIComponent(name) + (isDir ? '/' : '');
  }

  /** Long-press on a directory row: rename / delete entry (rename dialog hosts both). */
  private davDirMenu(dir: string): void {
    this.davRenameSrc = dir;
    this.davRenameIsDir = true;
    this.davRenameTo = dir;
    this.davOpMsg = '';
    this.showDavRename = true;
    tlog('dav_dir_menu', dir);
  }

  private davNameBad(name: string): boolean {
    return name.indexOf('/') >= 0 || name.indexOf('\\') >= 0 || name === '.' || name === '..';
  }

  private async doDavMkdir(): Promise<void> {
    const name: string = this.davNewName.trim();
    if (name.length === 0 || this.davBusy) {
      return;
    }
    if (this.davNameBad(name)) {
      this.davOpMsg = this.L($r('app.string.dav_bad_name'));
      this.davOpOk = false;
      return;
    }
    this.davBusy = true;
    const code: number = await davMkdir(this.davAuth(), this.webdavDirUrl(), name);
    this.davBusy = false;
    if (code >= 200 && code < 300 || code === 301) {
      this.showDavNewDir = false;
      this.davNewName = '';
      this.davOpMsg = this.L($r('app.string.dav_dir_created'));
      this.davOpOk = true;
      await this.webdavConnect();
    } else {
      this.davOpMsg = this.davErrMsg(code);
      this.davOpOk = false;
    }
    tlog('dav_mkdir', 'code=' + code);
  }

  private async doDavRename(): Promise<void> {
    const to: string = this.davRenameTo.trim();
    if (to.length === 0 || this.davBusy || to === this.davRenameSrc) {
      return;
    }
    if (this.davNameBad(to)) {
      this.davOpMsg = this.L($r('app.string.dav_bad_name'));
      this.davOpOk = false;
      return;
    }
    this.davBusy = true;
    const src: string = this.davEntryUrl(this.davRenameSrc, this.davRenameIsDir);
    const dst: string = this.davEntryUrl(to, this.davRenameIsDir);
    const code: number = await davMove(this.davAuth(), src, dst);
    this.davBusy = false;
    if (code >= 200 && code < 300) {
      this.showDavRename = false;
      this.davOpMsg = this.L($r('app.string.dav_renamed'));
      this.davOpOk = true;
      await this.webdavConnect();
    } else {
      this.davOpMsg = this.davErrMsg(code);
      this.davOpOk = false;
    }
    tlog('dav_rename', 'code=' + code);
  }

  private async doDavDelete(): Promise<void> {
    if (this.davBusy || this.davDeleteTargets.length === 0) {
      return;
    }
    this.davBusy = true;
    let ok: number = 0;
    let fail: number = 0;
    let lastCode: number = 0;
    for (let i = 0; i < this.davDeleteTargets.length; i++) {
      const url: string = this.davEntryUrl(this.davDeleteTargets[i], this.davDeleteIsDir);
      const code: number = await davRemove(this.davAuth(), url);
      if (code >= 200 && code < 300 || code === 404) {
        ok++;
      } else {
        fail++;
        lastCode = code;
      }
    }
    this.davBusy = false;
    this.showDavDelete = false;
    this.davDeleteTargets = [];
    this.remoteSelCancel();
    if (fail === 0) {
      this.davOpMsg = this.L($r('app.string.dav_deleted_n')).replace('%d', String(ok));
      this.davOpOk = true;
    } else {
      this.davOpMsg = this.davErrMsg(lastCode) + ' (' + ok + ' / ' + fail + ')';
      this.davOpOk = false;
    }
    await this.webdavConnect();
    tlog('dav_delete', 'ok=' + ok + ' fail=' + fail);
  }

  /** Chunked copy of a picker URI into the cache under a unique prefix
   *  (keeps the ORIGINAL file name for the remote side). */
  private copyPickedToCache(uri: string, name: string): string {
    const ctx = getContext(this);
    const tmp: string = ctx.cacheDir + '/davup_' + Date.now() + '_' + name;
    let src: fs.File | undefined = undefined;
    try {
      src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const st: fs.Stat = fs.statSync(src.fd);
      const dst: fs.File = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      let done: number = 0;
      try {
        const buf: ArrayBuffer = new ArrayBuffer(64 * 1024);
        while (done < st.size) {
          const n: number = fs.readSync(src.fd, buf);
          if (n <= 0) {
            break;
          }
          fs.writeSync(dst.fd, buf, { length: n });
          done += n;
        }
      } finally {
        fs.closeSync(dst);
      }
      if (done !== st.size) {
        try {
          fs.unlinkSync(tmp);
        } catch (e) {
          /* best effort */
        }
        return '';
      }
      return tmp;
    } catch (e) {
      console.error('[Index] pick copy failed: ' + String(e));
      return '';
    } finally {
      if (src !== undefined) {
        fs.closeSync(src);
      }
    }
  }

  private async doDavUpload(): Promise<void> {
    if (this.davBusy) {
      return;
    }
    let tmp: string = '';
    try {
      const ctx = getContext(this);
      const dv = new picker.DocumentViewPicker(ctx);
      const sel: string[] = await dv.select();
      if (sel === undefined || sel.length === 0) {
        return;
      }
      const srcUri: string = sel[0];
      const rawName: string = srcUri.substring(srcUri.lastIndexOf('/') + 1);
      let name: string = rawName;
      try {
        name = decodeURIComponent(rawName);
      } catch (e2) {
        /* keep the raw name */
      }
      /* 100MB cap: check the picker fd BEFORE copying and before any request */
      let probe: fs.File | undefined = undefined;
      try {
        probe = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
        const pst: fs.Stat = fs.statSync(probe.fd);
        if (pst.size > 100 * 1024 * 1024) {
          this.davOpMsg = this.davErrMsg(413);
          this.davOpOk = false;
          tlog('dav_upload', 'code=413 size=' + pst.size);
          return;
        }
      } finally {
        if (probe !== undefined) {
          fs.closeSync(probe);
        }
      }
      /* copy into the sandbox first: PUT needs a seekable path for stat/read
       * (the picker URI itself is only readable through the granted fd) */
      tmp = this.copyPickedToCache(srcUri, name);
      if (tmp.length === 0) {
        this.davOpMsg = this.L($r('app.string.dav_upload_failed'));
        this.davOpOk = false;
        return;
      }
      this.davBusy = true;
      this.davUploadingName = name;
      this.webdavProgress = 0;
      this.davOpMsg = this.L($r('app.string.dav_uploading')).replace('%s', name);
      this.davOpOk = false;
      const out: DavUploadOutcome = await davPutFile(this.davAuth(),
        this.webdavDirUrl() + encodeURIComponent(name), tmp,
        (pct: number): void => {
          this.webdavProgress = pct;
        });
      this.davBusy = false;
      this.webdavProgress = -1;
      this.davUploadingName = '';
      if (out.code >= 200 && out.code < 300) {
        this.davOpMsg = this.L($r('app.string.dav_uploaded')).replace('%s', name);
        this.davOpOk = true;
        await this.webdavConnect();
      } else {
        this.davOpMsg = this.davErrMsg(out.code);
        this.davOpOk = false;
      }
      tlog('dav_upload', 'code=' + out.code + ' size=' + out.size);
    } catch (e) {
      this.davBusy = false;
      this.webdavProgress = -1;
      this.davUploadingName = '';
      this.davOpMsg = this.davErrMsg(-1);
      this.davOpOk = false;
      console.error('[Index] dav upload failed: ' + String(e));
    } finally {
      if (tmp.length > 0) {
        try {
          fs.unlinkSync(tmp);
        } catch (e) {
          /* best effort */
        }
      }
    }
  }

  /** Decode %XX escapes for display; falls back to the raw name. */
  private davDecodeName(s: string): string {
    try {
      return decodeURIComponent(s);
    } catch (e) {
      return s;
    }
  }

  private async webdavConnect(): Promise<void> {
    if (this.webdavUrl.length === 0) {
      this.webdavStatus = 'Please enter a WebDAV URL';
      return;
    }
    this.webdavConnecting = true;
    this.webdavStatus = 'Connecting...';
    try {
      const url: string = this.webdavDirUrl();
      const hdr: Record<string, string> = { 'Depth': '1' };
      const auth: string = this.davAuthHeader();
      if (auth.length > 0) {
        hdr['Authorization'] = auth;
      }
      let xml = '';
      /* Round 5: real PROPFIND first (RequestMethod is a string enum); GET fallback */
      try {
        const req1 = http.createHttp();
        const r1 = await req1.request(url, {
          method: 'PROPFIND' as ESObject as http.RequestMethod,
          header: hdr,
          connectTimeout: 10000,
          readTimeout: 15000
        });
        xml = String(r1.result);
        console.info(`[WEBDAV] PROPFIND ${url} -> HTTP ${r1.responseCode}`);
        req1.destroy();
        if (r1.responseCode !== 207 && r1.responseCode !== 200) {
          xml = '';
        }
      } catch (_e) {
        xml = '';
      }
      if (xml.length === 0) {
        let req = http.createHttp();
        let resp = await req.request(url, {
          method: http.RequestMethod.GET,
          header: hdr,
          connectTimeout: 10000,
          readTimeout: 15000
        });
        if (resp.responseCode === 207 || resp.responseCode === 200) {
          xml = String(resp.result);
        } else {
          this.webdavStatus = `Server responded: ${resp.responseCode}`;
          this.webdavConnecting = false;
          req.destroy();
          return;
        }
        req.destroy();
      }
      /* Parse entries: multistatus <href> tags (PROPFIND 207, any namespace
       * prefix like <D:href>) or HTML directory listing <a href="..."> links. */
      const dirs: string[] = [];
      const files: string[] = [];
      let pos: number = 0;
      while (true) {
        const a1: number = xml.indexOf('<D:href>', pos);
        const a2: number = xml.indexOf('<href>', pos);
        let start: number = -1;
        let tagLen: number = 6;
        if (a1 >= 0 && a2 >= 0) {
          start = Math.min(a1, a2);
          tagLen = start === a1 ? 8 : 6;
        } else if (a1 >= 0) {
          start = a1;
          tagLen = 8;
        } else if (a2 >= 0) {
          start = a2;
          tagLen = 6;
        } else {
          break;
        }
        const close: number = xml.indexOf('</', start + tagLen);
        if (close < 0) {
          break;
        }
        const gt: number = xml.indexOf('>', close);
        const href: string = xml.substring(start + tagLen, close).trim();
        this.davClassifyEntry(href, dirs, files);
        pos = gt >= 0 ? gt + 1 : close + 2;
      }
      if (dirs.length === 0 && files.length === 0) {
        pos = 0;
        while (true) {
          const hStart: number = xml.indexOf('href="', pos);
          if (hStart < 0) {
            break;
          }
          const hEnd: number = xml.indexOf('"', hStart + 6);
          if (hEnd < 0) {
            break;
          }
          const href: string = xml.substring(hStart + 6, hEnd).trim();
          this.davClassifyEntry(href, dirs, files);
          pos = hEnd + 1;
        }
      }
      this.webdavDirs = dirs;
      this.webdavFiles = files;
      console.info(`[WEBDAV] ${url} -> ${dirs.length} dirs, ${files.length} files`);
      tlog('dav_panel_loaded', 'dirs=' + dirs.length + ' files=' + files.length);
      this.webdavStatus = `Connected! ${dirs.length} dirs, ${files.length} files`;
    } catch (e) {
      this.webdavStatus = 'Connection failed [' + this.webdavUrl + ']: ' + JSON.stringify(e);
    }
    this.webdavConnecting = false;
  }

  /** Classify one entry href (multistatus or HTML listing) into dirs/files. */
  private davClassifyEntry(rawHref: string, dirs: string[], files: string[]): void {
    if (rawHref.length === 0 || rawHref.startsWith('http') && rawHref.indexOf('://') < 0) {
      return;
    }
    /* server hrefs are percent-encoded (apache lowercases the hex); decode
     * once, tolerantly, so the prefix check below compares against the raw
     * this.webdavPath text (v0.9.5, 50.100 NAS blank-list fix) */
    let href = rawHref.indexOf('%') >= 0 ? this.davDecodeName(rawHref) : rawHref;
    /* strip query string; strip URL prefix up to the path */
    const q: number = href.indexOf('?');
    if (q >= 0) {
      href = href.substring(0, q);
    }
    const schemeEnd: number = href.indexOf('://');
    if (schemeEnd > 0) {
      const pathStart: number = href.indexOf('/', schemeEnd + 3);
      href = pathStart >= 0 ? href.substring(pathStart) : href;
    }
    /* normalize both sides to absolute paths (leading slash) */
    if (!href.startsWith('/') && href.indexOf('://') < 0) {
      href = '/' + href;
    }
    const baseRel: string = this.webdavPath.length === 0 ? '/'
      : (this.webdavPath.startsWith('/') ? this.webdavPath : '/' + this.webdavPath);
    if (!href.startsWith(baseRel) || href.length <= baseRel.length) {
      return;
    }
    let rel: string = href.substring(baseRel.length).replace(/^\/+|\/+$/g, '');
    if (rel.length === 0 || rel.indexOf('/') >= 0) {
      return; /* only single segments inside the current dir */
    }
    const isDir: boolean = href.length > href.replace(/\/+$/, '').length;
    if (isDir) {
      dirs.push(this.davDecodeName(rel));
    } else {
      files.push(this.davDecodeName(rel));
    }
  }

  /** 0.9.75 P1: where a downloaded book is written (persistent library or
   *  the public Download/HowRead folder on tablet/2in1). */
  private async downloadTargetFolder(): Promise<string> {
    const ctx = getContext(this);
    if (this.settings.downloadLocation === 1 && publicDownloadSupported()) {
      let granted: boolean = false;
      try {
        granted = await requestPublicDownloadPermission(ctx as common.UIAbilityContext);
      } catch (e) {
        granted = false;
      }
      if (granted) {
        const dir: string = publicDownloadDir();
        if (dir.length > 0) {
          try {
            if (!fs.accessSync(dir)) {
              fs.mkdirSync(dir, true);
            }
            if (fs.accessSync(dir)) {
              return dir;
            }
          } catch (e) {
            /* fall back to the private library below */
          }
        }
      }
      this.settings.downloadLocation = 0;
      this.saveNow();
      promptAction.showToast({ message: this.L($r('app.string.set_dl_public_unsupported')) });
    }
    return booksRoot(ctx);
  }

  /** 0.9.75 P1: mode 2 = offer the system save dialog after each download. */
  private async maybePromptExport(path: string, fileName: string): Promise<void> {
    if (this.settings.downloadLocation !== 2) {
      return;
    }
    try {
      const uri: string = await exportBookToUser(getContext(this), path, fileName);
      if (uri.length > 0) {
        const short: string = uri.substring(uri.lastIndexOf('/') + 1);
        promptAction.showToast({
          message: this.L($r('app.string.export_done_fmt')).replace('%s', short)
        });
        tlog('book_exported', 'name=' + fileName);
      }
    } catch (e) {
      console.error('[Index] export after download failed');
    }
  }


  /** Round 5: stream-download a file with a progress callback (requestInStream). */
  private async webdavDownload(fileName: string): Promise<void> {
    if (this.webdavUrl.length === 0 || fileName.length === 0) return;
    const url: string = this.webdavDirUrl() + encodeURIComponent(fileName);
    const hdr: Record<string, string> = {};
    const auth: string = this.davAuthHeader();
    if (auth.length > 0) {
      hdr['Authorization'] = auth;
    }
    this.webdavDownloading = fileName;
    this.webdavProgress = 0;

tlog('download_start', 'name=' + fileName);    try {
      let total = 0;
      const chunks: ArrayBuffer[] = [];
      let req = http.createHttp();
      req.on('headersReceive', (h: Object) => {
        try {
          const head = h as Record<string, string>;
          const cl: string = head['content-length'] !== undefined ? head['content-length']
            : head['Content-Length'] !== undefined ? head['Content-Length'] : '';
          if (cl.length > 0) {
            total = parseInt(cl, 10);
          }
        } catch (_e) { /* ignore */ }
      });
      req.on('dataReceive', (chunk: ArrayBuffer) => {
        chunks.push(chunk);
      });
      req.on('dataReceiveProgress', (info: http.DataReceiveProgressInfo) => {
        this.webdavProgress = total > 0 ? Math.min(100, Math.round(info.receiveSize * 100 / total))
          : Math.min(99, Math.round(info.receiveSize / 10240));
      });
      const code: number = await req.requestInStream(url, {
        method: http.RequestMethod.GET,
        header: hdr,
        connectTimeout: 10000,
        readTimeout: 60000
      });
      req.destroy();
      if (code === 200) {
        let size = 0;
        for (let i = 0; i < chunks.length; i++) {
          size += chunks[i].byteLength;
        }
        const merged = new Uint8Array(size);
        let off = 0;
        for (let i = 0; i < chunks.length; i++) {
          merged.set(new Uint8Array(chunks[i]), off);
          off += chunks[i].byteLength;
        }
        /* 0.9.75 P1: persistent library (or public Download/HowRead on tablet/PC) */
        const ctx = getContext(this);
        const dir: string = await this.downloadTargetFolder();
        const path: string = uniquePathInDir(dir, fileName);
        let f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, merged.buffer);
        fs.closeSync(f);
        this.webdavStatus = `Downloaded: ${fileName} (${size} bytes)`;
        console.info('[Index] download saved: ' + path);
        tlog('download_done', 'name=' + fileName + ' size=' + size);
        /* Add to library */
        const book: RecentBook = {
          path: path,
          title: fileName,
          page: 0,
          totalPages: 0,
          lastRead: new Date().toISOString(),
          star: false,
          coverPath: '',
          author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        await saveRecentBook(ctx, book);
        await this.loadLibrary();
        await this.maybePromptExport(path, fileName);
      } else {
        this.webdavStatus = `Download failed: ${code}`;
        tlog('download_fail', 'code=' + code);
      }
    } catch (e) {
      this.webdavStatus = 'Download error: ' + String(e);
      tlog('download_fail', 'err=1');
    }
    this.webdavProgress = -1;
    this.webdavDownloading = '';
  }

  // ---- Round 8: online cache reading (Android RemoteBookOpener) ----

  private fmtBytes(n: number): string {
    if (n >= 1024 * 1024 * 1024) {
      return (n / 1024 / 1024 / 1024).toFixed(2) + ' GB';
    }
    if (n >= 1024 * 1024) {
      return (n / 1024 / 1024).toFixed(1) + ' MB';
    }
    if (n >= 1024) {
      return (n / 1024).toFixed(0) + ' KB';
    }
    return n + ' B';
  }

  /** Load the scanned remote-book shelf (+ cached percent per book). */
  private async loadRemoteBooks(): Promise<void> {
    const ctx = getContext(this);
    this.remoteBooks = await getRemoteBooks(ctx);
    const percents: Record<string, number> = {};
    for (let i = 0; i < this.remoteBooks.length; i++) {
      const rec: RemoteBookRec = this.remoteBooks[i];
      try {
        percents[rec.uri] = await cachedPercent(ctx, await sha256Hex(rec.uri));
      } catch (e) {
        percents[rec.uri] = 0;
      }
    }
    this.remotePercents = percents;
    const total: number = await remoteCacheTotalBytes(ctx);
    this.remoteCacheUsage = this.fmtBytes(total);
  }

  /** Tap on a WebDAV file row: online-open (streaming) or download-and-open. */
  private async remoteOpenOrDownload(fileName: string): Promise<void> {
    if (this.webdavUrl.length === 0 || fileName.length === 0) {
      return;
    }
    const settings = await loadRemoteCacheSettings(getContext(this));
    const server: DavServer | undefined = this.davServers[this.davSelected];
    if (server === undefined) {
      this.webdavDownload(fileName);
      return;
    }
    const fileUrl: string = this.webdavDirUrl() + encodeURIComponent(fileName);
    const uri: string = buildRemoteUri('webdav', await serverIdOf(this.webdavUrl), fileUrl);
    const source = new WebDavFileSource(fileUrl, server.user, server.password,
      settings.retryCount, settings.retryIntervalMs);
    await this.remoteOpenCore(fileName, uri, source, settings, (): void => {
      this.webdavDownload(fileName);
    });
  }

  /** Protocol-agnostic tap decision tree (Android RemoteBookOpener.openOrDownload):
   * heavy -> confirm + whole-book fetch; simple -> silent fetch; direct-open -> probe (+ EPUB DRM pre-probe) then stream; unknown -> download fallback. */
  private async remoteOpenCore(fileName: string, uri: string, source: RemoteFileSource,
    settings: RemoteCacheSettings, fallbackDownload: () => void): Promise<void> {
    const ctx = getContext(this);
    const ext: string = fileExtOf(fileName);
    const fetchOpen = (): void => {
      this.remoteFetchAndOpenSource(uri, fileName, settings, source);
    };

    /* 0.9.25 P0-4: no engine handler exists - a whole-book download would
     * end on a file that cannot open at all. Hint and offer local-only. */
    if (isEngineUnsupportedExt(ext)) {
      tlog('unsupported_gate_remote', 'ext=' + ext);
      AlertDialog.show({
        title: '无法打开',
        message: `鸿蒙版暂不支持打开 ${ext.toUpperCase()} 格式，文件仍可下载到本地。是否下载？`,
        primaryButton: {
          value: '取消',
          action: () => {}
        },
        secondaryButton: {
          value: '下载',
          action: () => {
            fallbackDownload();
          }
        }
      });
      return;
    }

    /* heavy formats: confirm then whole-book download (Android confirmHeavyFetch) */
    if (!settings.onlineFirst || !(isDirectOpenExt(ext) || isSimpleFetchExt(ext))) {
      if (isHeavyExt(ext)) {
        /* mobi family: DRM probe first (Android checkMobiDrmThenFetch) */
        if (ext === 'mobi' || ext === 'azw' || ext === 'azw3' || ext === 'prc') {
          try {
            const head: ArrayBuffer = await source.readAt(0, 8192);
            if (mobiIsEncrypted(head)) {
              AlertDialog.show({
                title: '受 DRM 保护',
                message: '该文件受 DRM 权限保护，无法在线阅读。是否下载到本地后打开？',
                primaryButton: {
                  value: '取消',
                  action: () => {}
                },
                secondaryButton: {
                  value: '下载',
                  action: () => {
                    fallbackDownload();
                  }
                }
              });
              return;
            }
          } catch (_e) { /* probe failed: continue to normal flow */ }
        }
        AlertDialog.show({
          title: '整本下载',
          message: `${fileName} 需要整本下载后才能打开，是否继续？`,
          primaryButton: {
            value: '取消',
            action: () => {}
          },
          secondaryButton: {
            value: '下载',
            action: () => {
              fetchOpen();
            }
          }
        });
        return;
      }
      /* unknown/other formats: plain download */
      fallbackDownload();
      return;
    }

    /* simple fetch formats (txt/html/fb2/rtf): silent download then open */
    if (!isDirectOpenExt(ext)) {
      fetchOpen();
      return;
    }

    /* direct-open formats: EPUB DRM pre-probe, then probe and stream (P0) */
    if (ext === 'epub') {
      try {
        const probe = await source.probe();
        if (probe !== null && await epubIsEncrypted((off: number, want: number): Promise<ArrayBuffer> => {
          return source.readAt(off, want);
        }, probe.size)) {
          promptAction.showToast({ message: '该书受 DRM 权限保护，不支持打开' });
          return;
        }
      } catch (_e) { /* fall through to normal flow */ }
    }

    this.webdavStatus = '正在探测远程文件...';
    const probe = await source.probe();
    if (probe === null) {
      this.webdavStatus = '无法读取远程文件';
      return;
    }
    if (!probe.supportsRange) {
      /* server without Range support: degrade to whole-book download
       * (android RemoteBookOpener CONFIRM_FULL_FETCH_BYTES parity: huge
       * books ask first - a silent multi-hundred-MB download with nothing
       * opening reads like a hang) */
      if (probe.size >= 50 * 1024 * 1024) {
        const sizeMb: string = (probe.size / 1024 / 1024).toFixed(0);
        AlertDialog.show({
          title: '需要整本下载',
          message: '该服务器不支持分段下载（HTTP Range），需先整本缓存（' + sizeMb + ' MB）后才能打开。',
          primaryButton: {
            value: '下载',
            action: (): void => {
              this.remoteFetchAndOpenSource(uri, fileName, settings, source);
            }
          },
          secondaryButton: {
            value: '取消',
            action: (): void => {
            }
          }
        });
      } else {
        this.remoteFetchAndOpenSource(uri, fileName, settings, source);
      }
      return;
    }
    /* 0.9.26 P0-1 tail (Android RemoteVariantDetector parity): a hostile
     * file whose content does not match its extension would fail deep in
     * the engine - verify the magic up front and fall back to the
     * download-and-open path (which tolerates arbitrary content). */
    const magicOk: boolean = await checkRemoteMagic(ext,
      (off: number, want: number): Promise<ArrayBuffer> => {
        return source.readAt(off, want);
      });
    if (!magicOk) {
      promptAction.showToast({ message: '文件内容与扩展名不符，转为整本下载后打开' });
      this.remoteFetchAndOpenSource(uri, fileName, settings, source);
      return;
    }
    const cacheKey: string = await sha256Hex(uri);
    const meta = await BlockCacheStore.readMeta(ctx, cacheKey);
    if (meta !== null && meta.versionTag !== probe.versionTag) {
      /* remote file changed (Android versionChanged dialog) */
      AlertDialog.show({
        title: '文件已更新',
        message: '远程文件已更新，是否清除旧缓存并重新加载？',
        primaryButton: {
          value: '取消',
          action: () => {}
        },
        secondaryButton: {
          value: '重新加载',
          action: () => {
            clearRemoteCacheBook(ctx, cacheKey);
            this.remoteOpenOnline(fileName, uri);
          }
        }
      });
      return;
    }
    this.remoteOpenOnline(fileName, uri);
  }

  /** Register the book and jump into the streaming reader. */
  private async remoteOpenOnline(fileName: string, uri: string): Promise<void> {
    const ctx = getContext(this);
    const book: RecentBook = {
      path: uri,
      title: fileName,
      page: 0,
      totalPages: 0,
      lastRead: new Date().toISOString(),
      star: false,
      coverPath: '',
      author: '',
      tags: [],
      series: '',
      genre: '',
      status: 0
    };
    await saveRecentBook(ctx, book);
    await this.loadLibrary();
    this.webdavStatus = `在线打开: ${fileName}`;
    router.pushUrl({ url: 'components/Reader', params: { docPath: uri, title: fileName } });
  }

  /** Whole-book fetch through the block cache, then open the local copy. */
  private async remoteFetchAndOpen(uri: string, fileUrl: string, fileName: string,
    server: DavServer, settings: RemoteCacheSettings, silent: boolean): Promise<void> {
    const source = new WebDavFileSource(fileUrl, server.user, server.password,
      settings.retryCount, settings.retryIntervalMs);
    await this.remoteFetchAndOpenSource(uri, fileName, settings, source);
    void silent;
  }

  /** Protocol-agnostic whole-book fetch (WebDAV/SMB/SFTP share this path). */
  private async remoteFetchAndOpenSource(uri: string, fileName: string,
    settings: RemoteCacheSettings, source: RemoteFileSource): Promise<void> {
    const ctx = getContext(this);
    const ext: string = fileExtOf(fileName);
    const session = new RemoteSession(ctx, uri, await sha256Hex(uri), source, settings);
    try {
      this.remoteFetchName = fileName;
      let path: string;
      /* Round 8: fully-cached books materialize from the block cache only */
      const cachedMeta = await BlockCacheStore.readMeta(ctx, session.cacheKey);
      if (cachedMeta !== null && cachedMeta.fullyCached) {
        await session.store.loadOrCreate(cachedMeta.size, cachedMeta.versionTag, cachedMeta.blockSize);
        this.webdavProgress = 100;
        this.webdavDownloading = fileName;
        path = await materializeBook(session, ext);
      } else {
        const probe = await source.probe();
        if (probe === null) {
          this.webdavProgress = -1;
          this.remoteFetchName = '';
          this.webdavStatus = `下载失败: ${fileName}（无法连接）`;
          promptAction.showToast({ message: '无法连接远程文件' });
          return;
        }
        /* 0.9.44: block size follows the reader-session rule (android
         * BlockCacheStore parity: page formats 64KB, everything else 1MB).
         * The old direct/simple split fought RemoteSession.open's
         * blockSize meta: the same book flipped block sizes between
         * download and stream paths and wiped the cache (txt joining
         * DIRECT made this hot). */
        await session.store.loadOrCreate(probe.size, probe.versionTag,
          isPageFormatExt(ext) ? 64 * 1024 : 1024 * 1024);
        path = await fetchWholeBookToCache(session, ext, (p: number) => {
          this.webdavProgress = p;
          this.webdavDownloading = fileName;
        });
      }
      /* 0.9.29 P0-1 tail: a hostile variant caught only after the download
       * gets its real extension before the reader touches it */
      path = fixHostileExt(path, ext);
      this.webdavProgress = -1;
      this.remoteFetchName = '';
      this.webdavStatus = `下载完成: ${fileName}`;
      const book: RecentBook = {
        path: path,
        title: fileName,
        page: 0,
        totalPages: 0,
        lastRead: new Date().toISOString(),
        star: false,
        coverPath: '',
        author: '',
        tags: [],
        series: '',
        genre: '',
        status: 0
      };
      await saveRecentBook(ctx, book);
      await this.loadLibrary();
      this.prefetchOpen(path);
      router.pushUrl({ url: 'components/Reader', params: { docPath: path, title: fileName } });
    } catch (e) {
      this.webdavProgress = -1;
      this.remoteFetchName = '';
      const msg: string = e instanceof Error ? e.message : String(e);
      this.webdavStatus = `下载失败: ${fileName} ${msg}`;
      console.error(`[Index] remote fetch FAILED: ${fileName}: ${msg}`);
      promptAction.showToast({ message: `下载失败：${msg}` });
    } finally {
      session.close();
    }
  }

  /** Recursively scan a WebDAV server into the remote-book shelf. */
  private async remoteScanServer(s: DavServer): Promise<void> {
    if (this.remoteScanBusy) {
      return;
    }
    this.remoteScanBusy = true;
    promptAction.showToast({ message: '正在扫描远程目录...' });
    try {
      const ctx = getContext(this);
      let added = 0;
      /* start from the server's configured start directory (Android 起始目录) */
      const startUrl: string = s.startPath.length > 0
        ? s.url.replace(/\/+$/, '') + this.davEncodePath(s.startPath)
        : s.url;
      const queue: string[] = [startUrl];
      let depth = 0;
      let dirsVisited = 0;
      while (queue.length > 0 && depth < 5 && dirsVisited < 200) {
        const level: string[] = queue.splice(0, queue.length);
        depth++;
        for (let i = 0; i < level.length; i++) {
          const entries: DavListEntry[] | null = await webdavListDir(level[i], s.user, s.password);
          if (entries === null) {
            console.warn(`[Index] remote scan listing failed: ${level[i]}`);
            continue;
          }
          dirsVisited++;
          for (let k = 0; k < entries.length; k++) {
            const e: DavListEntry = entries[k];
            if (e.isDir) {
              const base: string = level[i].replace(/\/+$/, '');
              queue.push(base + '/' + encodeURIComponent(e.name) + '/');
              continue;
            }
            const ext: string = fileExtOf(e.name);
            if (!isDirectOpenExt(ext) && !isSimpleFetchExt(ext) && !isHeavyExt(ext)) {
              continue;
            }
            if (e.size <= 0) {
              continue;
            }
            const fileUrl: string = level[i].replace(/\/+$/, '') + '/' + encodeURIComponent(e.name);
            const uri: string = buildRemoteUri('webdav', await serverIdOf(s.url), fileUrl);
            await upsertRemoteBook(ctx, {
              uri: uri,
              title: e.name,
              size: e.size,
              ext: ext,
              serverName: s.name,
              addedAt: new Date().toISOString()
            });
            added++;
          }
        }
      }
      await this.loadRemoteBooks();
      promptAction.showToast({ message: `扫描完成：${added} 本已加入书库` });
    } finally {
      this.remoteScanBusy = false;
    }
  }

  /** Open a scanned remote book (same tiering as tapping in the browse panel). */
  private async remoteOpenRec(rec: RemoteBookRec): Promise<void> {
    const parts = parseRemoteUri(rec.uri);
    if (parts === null) {
      return;
    }
    const ctx = getContext(this);
    const settings = await loadRemoteCacheSettings(ctx);
    if (parts.type === 'smb' || parts.type === 'sftp') {
      if (settings.onlineFirst && isDirectOpenExt(rec.ext)) {
        this.remoteOpenOnline(rec.title, rec.uri);
        return;
      }
      const source = await this.buildSourceForUri(parts, settings);
      if (source === null) {
        promptAction.showToast({ message: '远程服务器配置不存在，请重新添加' });
        return;
      }
      await this.remoteFetchAndOpenSource(rec.uri, rec.title, settings, source);
      return;
    }
    const server = await resolveWebDavServer(ctx, parts.serverId);
    if (server === null) {
      promptAction.showToast({ message: '远程服务器配置不存在，请重新添加' });
      return;
    }
    if (settings.onlineFirst && isDirectOpenExt(rec.ext)) {
      this.remoteOpenOnline(rec.title, rec.uri);
      return;
    }
    const source = new WebDavFileSource(parts.fileUrl, server.user, server.password,
      settings.retryCount, settings.retryIntervalMs);
    await this.remoteFetchAndOpenSource(rec.uri, rec.title, settings, source);
  }

  /** Build the protocol source for an SMB/SFTP remote uri (null when the
   * server record is gone). fileUrl formats:
   * smb: '<host>[:<port>]|<share>|<path>'  sftp: '<host>[:<port>]|<path>' */
  private async buildSourceForUri(parts: RemoteUriParts, settings: RemoteCacheSettings): Promise<RemoteFileSource | null> {
    const ctx = getContext(this);
    const segs: string[] = parts.fileUrl.split('|');
    if (parts.type === 'smb') {
      if (segs.length < 3) {
        return null;
      }
      const server = await resolveSmbServer(ctx, parts.serverId);
      if (server === null) {
        return null;
      }
      return new SmbFileSource(segs[0], segs[1], segs[2], server.user, server.domain, server.password);
    }
    if (segs.length < 2) {
      return null;
    }
    const server = await resolveSftpServer(ctx, parts.serverId);
    if (server === null) {
      return null;
    }
    const hp: string[] = segs[0].split(':');
    const src = new SftpFileSource(hp[0], hp.length > 1 ? parseInt(hp[1], 10) : 22,
      server.user, server.password, server.keyPath, server.keyPass,
      server.trustAll, server.fingerprint);
    src.openPath = segs[1];
    return src;
  }

  /** Long-press on a scanned remote book: delete record + cached blocks. */
  private remoteRemoveRec(rec: RemoteBookRec): void {
    AlertDialog.show({
      title: '删除远程书籍',
      message: `移除《${rec.title}》的记录与已缓存内容？\n不会删除服务器上的文件。`,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '删除',
        action: () => {
          removeRemoteBook(getContext(this), rec.uri).then(() => {
            this.loadRemoteBooks();
            promptAction.showToast({ message: '已移除' });
          });
        }
      }
    });
  }

  // ---- SMB / SFTP servers (native protocol clients) ----

  private openSmbEdit(idx: number): void {
    this.smbTestStatus = '';
    if (idx >= 0 && idx < this.smbServers.length) {
      const s = this.smbServers[idx];
      this.smbEditName = s.name;
      this.smbEditHost = s.host;
      this.smbEditPort = String(s.port > 0 ? s.port : 445);
      this.smbEditShare = s.share;
      this.smbEditDomain = s.domain;
      this.smbEditUser = s.user;
      this.smbEditPass = s.password;
      this.smbEditStart = s.startPath ? s.startPath : '';
      this.smbEditTrustAll = s.trustAll ? true : false;
      this.smbEditIdx = idx;
    } else {
      this.smbEditName = '';
      this.smbEditHost = '';
      this.smbEditPort = '445';
      this.smbEditShare = '';
      this.smbEditDomain = '';
      this.smbEditUser = '';
      this.smbEditPass = '';
      this.smbEditStart = '';
      this.smbEditTrustAll = false;
      this.smbEditIdx = -1;
    }
    this.showSmbEdit = true;
  }

  /** 测试连接 (Android AddRemoteDialog): auth vs network error shown. */
  private smbTestConnect(): void {
    const host: string = this.smbEditHost.trim();
    const share: string = this.smbEditShare.trim();
    if (host.length === 0 || share.length === 0) {
      this.smbTestStatus = '请填写主机与共享名';
      return;
    }
    this.smbTestStatus = '连接中...';
    const hp: string = smbHostPort(host, parseInt(this.smbEditPort, 10) || 445);
    smbListDir(hp, share, '', this.smbEditUser.trim(), this.smbEditDomain.trim(), this.smbEditPass)
      .then((entries: DavListEntry[]) => {
        this.smbTestStatus = `连接成功 (${entries.length} 项)`;
      })
      .catch((e: Error) => {
        this.smbTestStatus = e.message.startsWith('SMB_AUTH') ? '认证失败：账号/密码/共享名错误' : `连接失败：${e.message}`;
      });
  }

  private saveSmbEdit(): void {
    const host: string = this.smbEditHost.trim();
    if (host.length === 0) {
      this.status = '请填写 SMB 主机地址';
      return;
    }
    const original: string = this.smbEditIdx >= 0 && this.smbEditIdx < this.smbServers.length
      ? this.smbServers[this.smbEditIdx].host : '';
    const s: SmbServer = {
      host: host,
      port: parseInt(this.smbEditPort, 10) || 445,
      share: this.smbEditShare.trim(),
      domain: this.smbEditDomain.trim(),
      name: this.smbEditName.trim().length > 0 ? this.smbEditName.trim() : host,
      user: this.smbEditUser.trim(),
      password: this.smbEditPass,
      trustAll: this.smbEditTrustAll,
      startPath: this.smbEditStart.trim()
    };
    saveSmbServer(getContext(this), s, original).then(() => {
      this.showSmbEdit = false;
      this.loadServers();
      this.status = 'SMB 服务器已保存';
    }).catch((err: Error): void => {
      this.status = '保存失败：' + err.message;
    });
  }

  private deleteSmbServerAt(idx: number): void {
    if (idx < 0 || idx >= this.smbServers.length) {
      return;
    }
    const host = this.smbServers[idx].host;
    removeSmbServer(getContext(this), host).then(() => {
      if (this.smbSelected === idx) {
        this.smbSelected = -1;
      }
      this.loadServers();
      this.status = 'SMB 服务器已删除';
    }).catch((err: Error): void => {
      this.status = '删除失败：' + err.message;
    });
  }

  private openSftpEdit(idx: number): void {
    this.sftpTestStatus = '';
    if (idx >= 0 && idx < this.sftpServers.length) {
      const s = this.sftpServers[idx];
      this.sftpEditName = s.name;
      this.sftpEditHost = s.host;
      this.sftpEditPort = String(s.port > 0 ? s.port : 22);
      this.sftpEditUser = s.user;
      this.sftpEditPass = s.password;
      this.sftpEditKeyPath = s.keyPath;
      this.sftpEditKeyPass = s.keyPass;
      this.sftpEditTrustAll = s.trustAll;
      this.sftpEditStart = s.startPath ? s.startPath : '';
      this.sftpEditIdx = idx;
    } else {
      this.sftpEditName = '';
      this.sftpEditHost = '';
      this.sftpEditPort = '22';
      this.sftpEditStart = '';
      this.sftpEditUser = '';
      this.sftpEditPass = '';
      this.sftpEditKeyPath = '';
      this.sftpEditKeyPass = '';
      this.sftpEditTrustAll = false;
      this.sftpEditIdx = -1;
    }
    this.showSftpEdit = true;
  }

  /** 测试连接 + TOFU: on first success store the host key fingerprint. */
  private sftpTestConnect(): void {
    const host: string = this.sftpEditHost.trim();
    if (host.length === 0) {
      this.sftpTestStatus = '请填写主机地址';
      return;
    }
    this.sftpTestStatus = '连接中...';
    const port: number = parseInt(this.sftpEditPort, 10) || 22;
    const expectFp: string = this.sftpEditIdx >= 0 && this.sftpEditIdx < this.sftpServers.length
      ? this.sftpServers[this.sftpEditIdx].fingerprint : '';
    sftpListDir(host, port, this.sftpEditUser.trim(), this.sftpEditPass, this.sftpEditKeyPath.trim(),
      this.sftpEditKeyPass, this.sftpEditTrustAll, expectFp, '/')
      .then((entries: DavListEntry[]) => {
        this.sftpTestStatus = `连接成功 (${entries.length} 项)`;
        /* TOFU: persist the host key fingerprint on first successful connect */
        sftpProbeFingerprint(host, port, this.sftpEditUser.trim(), this.sftpEditPass,
          this.sftpEditKeyPath.trim(), this.sftpEditKeyPass, this.sftpEditTrustAll, expectFp)
          .then((fp: string) => {
            if (fp.length === 0 || this.sftpEditIdx < 0 || this.sftpEditIdx >= this.sftpServers.length) {
              return;
            }
            const rec = this.sftpServers[this.sftpEditIdx];
            if (fp !== rec.fingerprint) {
              rec.fingerprint = fp;
              saveSftpServer(getContext(this), rec, rec.host).then(() => {
                this.loadServers();
              }).catch((err: Error): void => {
                console.error('[Index] sftp fingerprint save failed: ' + err.message);
              });
            }
          })
          .catch((_e: Error) => { /* fingerprint fetch is best-effort */ });
      })
      .catch((e: Error) => {
        if (e.message.startsWith('SFTP_AUTH')) {
          this.sftpTestStatus = '认证失败：账号/密码/私钥错误';
        } else if (e.message.startsWith('SFTP_HOSTKEY_CHANGED')) {
          this.sftpTestStatus = '主机密钥已变化，拒绝连接';
        } else {
          this.sftpTestStatus = `连接失败：${e.message}`;
        }
      });
  }

  private saveSftpEdit(): void {
    const host: string = this.sftpEditHost.trim();
    if (host.length === 0) {
      this.status = '请填写 SFTP 主机地址';
      return;
    }
    const original: string = this.sftpEditIdx >= 0 && this.sftpEditIdx < this.sftpServers.length
      ? this.sftpServers[this.sftpEditIdx].host : '';
    /* keep an already-stored host key fingerprint (TOFU) when editing; a brand
     * new entry inherits the fingerprint recorded by 测试连接 for the same host */
    let prevFp: string = '';
    for (let i = 0; i < this.sftpServers.length; i++) {
      const rec = this.sftpServers[i];
      if ((original.length > 0 && rec.host === original) || rec.host === host) {
        prevFp = rec.fingerprint;
        if (original.length === 0) {
          this.sftpEditIdx = i; /* replace the TOFU-seeded record instead of duplicating */
        }
        break;
      }
    }
    const s: SftpServer = {
      host: host,
      port: parseInt(this.sftpEditPort, 10) || 22,
      name: this.sftpEditName.trim().length > 0 ? this.sftpEditName.trim() : host,
      user: this.sftpEditUser.trim(),
      password: this.sftpEditPass,
      keyPath: this.sftpEditKeyPath.trim(),
      keyPass: this.sftpEditKeyPass,
      trustAll: this.sftpEditTrustAll,
      startPath: this.sftpEditStart.trim(),
      fingerprint: prevFp
    };
    saveSftpServer(getContext(this), s, original).then(() => {
      this.showSftpEdit = false;
      this.loadServers();
      this.status = 'SFTP 服务器已保存';
    }).catch((err: Error): void => {
      this.status = '保存失败：' + err.message;
    });
  }

  private deleteSftpServerAt(idx: number): void {
    if (idx < 0 || idx >= this.sftpServers.length) {
      return;
    }
    const host = this.sftpServers[idx].host;
    removeSftpServer(getContext(this), host).then(() => {
      if (this.sftpSelected === idx) {
        this.sftpSelected = -1;
      }
      this.loadServers();
      this.status = 'SFTP 服务器已删除';
    }).catch((err: Error): void => {
      this.status = '删除失败：' + err.message;
    });
  }

  /** Panel subtitle helpers (avoid local declarations inside @Builder). */
  private smbServerSubtitle(idx: number): string {
    if (idx < 0 || idx >= this.smbServers.length) {
      return '';
    }
    const s = this.smbServers[idx];
    return `${s.name}（\\\\${s.host}\\${s.share}）`;
  }

  private sftpServerSubtitle(idx: number): string {
    if (idx < 0 || idx >= this.sftpServers.length) {
      return '';
    }
    const s = this.sftpServers[idx];
    return `${s.name}（${s.host}:${s.port > 0 ? s.port : 22}）`;
  }

  /** Tap an SMB server row: open its browse panel (netSection 2). */
  private smbConnectServer(idx: number): void {
    this.smbSelected = idx;
    /* 0.9.53: honor the configured 起始目录 (start path) */
    const start: string = idx >= 0 && idx < this.smbServers.length && this.smbServers[idx].startPath
      ? this.smbServers[idx].startPath : '';
    this.smbPath = start;
    this.netSection = 2;
    this.netBrowseTitle = idx >= 0 && idx < this.smbServers.length ? this.smbServers[idx].name : 'SMB';
    this.activeOverlay = 2;
    this.smbBrowse(start);
  }

  /** List a directory of the selected SMB server (path relative to share). */
  private smbBrowse(path: string): void {
    if (this.smbSelected < 0 || this.smbSelected >= this.smbServers.length) {
      return;
    }
    const s = this.smbServers[this.smbSelected];
    this.webdavConnecting = true;
    this.webdavStatus = '连接中...';
    smbListDir(smbHostPort(s.host, s.port), s.share, path, s.user, s.domain, s.password)
      .then((entries: DavListEntry[]) => {
        this.smbEntries = entries;
        this.smbPath = path;
        this.webdavStatus = `已连接: ${entries.length} 项`;
        this.webdavConnecting = false;
      })
      .catch((e: Error) => {
        this.webdavStatus = e.message.startsWith('SMB_AUTH') ? '认证失败' : `连接失败：${e.message}`;
        this.webdavConnecting = false;
      });
  }

  private smbUp(): void {
    const p: string = this.smbPath.replace(/\/+$/, '');
    const cut: number = p.lastIndexOf('/');
    this.smbBrowse(cut >= 0 ? p.substring(0, cut) : '');
  }

  /** Tap an SMB file row in the browse panel. */
  private async remoteOpenOrDownloadSmb(fileName: string): Promise<void> {
    if (this.smbSelected < 0 || this.smbSelected >= this.smbServers.length) {
      return;
    }
    const s = this.smbServers[this.smbSelected];
    const settings = await loadRemoteCacheSettings(getContext(this));
    const relPath: string = (this.smbPath.length > 0 ? this.smbPath + '/' : '') + fileName;
    const fileUrl: string = `${smbHostPort(s.host, s.port)}|${s.share}|${relPath}`;
    const uri: string = buildRemoteUri('smb', await serverIdOf(smbHostPort(s.host, s.port)), fileUrl);
    const source = new SmbFileSource(smbHostPort(s.host, s.port), s.share, relPath, s.user, s.domain, s.password);
    await this.remoteOpenCore(fileName, uri, source, settings, (): void => {
      AlertDialog.show({
        title: '整本下载',
        message: `${fileName} 需要整本下载后才能打开，是否继续？`,
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '下载', action: () => {
          this.remoteFetchAndOpenSource(uri, fileName, settings, source);
        } }
      });
    });
  }

  /** Recursively scan the selected SMB server into the remote-book shelf. */
  private async remoteScanSmb(s: SmbServer): Promise<void> {
    if (this.remoteScanBusy) {
      return;
    }
    this.remoteScanBusy = true;
    promptAction.showToast({ message: '正在扫描 SMB 目录...' });
    try {
      const ctx = getContext(this);
      let added = 0;
      const serverId: string = await serverIdOf(smbHostPort(s.host, s.port));
      const queue: string[] = [''];
      let dirsVisited = 0;
      while (queue.length > 0 && dirsVisited < 200) {
        const path: string = queue.shift() as string;
        let entries: DavListEntry[];
        try {
          entries = await smbListDir(smbHostPort(s.host, s.port), s.share, path, s.user, s.domain, s.password);
        } catch (_e) {
          console.warn(`[Index] smb scan listing failed: ${path}`);
          continue;
        }
        dirsVisited++;
        for (let k = 0; k < entries.length; k++) {
          const e: DavListEntry = entries[k];
          if (e.isDir) {
            queue.push(path.length > 0 ? path + '/' + e.name : e.name);
            continue;
          }
          const ext: string = fileExtOf(e.name);
          if (!isDirectOpenExt(ext) && !isSimpleFetchExt(ext) && !isHeavyExt(ext)) {
            continue;
          }
          if (e.size <= 0) {
            continue;
          }
          const fileUrl: string = `${smbHostPort(s.host, s.port)}|${s.share}|` +
            (path.length > 0 ? path + '/' : '') + e.name;
          await upsertRemoteBook(ctx, {
            uri: buildRemoteUri('smb', serverId, fileUrl),
            title: e.name,
            size: e.size,
            ext: ext,
            serverName: s.name,
            addedAt: new Date().toISOString()
          });
          added++;
        }
      }
      await this.loadRemoteBooks();
      promptAction.showToast({ message: `扫描完成：${added} 本已加入书库` });
    } finally {
      this.remoteScanBusy = false;
    }
  }

  /** Tap an SFTP server row: open its browse panel (netSection 3). */
  private sftpConnectServer(idx: number): void {
    this.sftpSelected = idx;
    /* 0.9.53: honor the configured 起始目录 (start path) */
    const start: string = idx >= 0 && idx < this.sftpServers.length && this.sftpServers[idx].startPath
      ? this.sftpServers[idx].startPath : '/';
    this.sftpPath = start;
    this.netSection = 3;
    this.netBrowseTitle = idx >= 0 && idx < this.sftpServers.length ? this.sftpServers[idx].name : 'SFTP';
    this.activeOverlay = 2;
    this.sftpBrowse(start);
  }

  /** List an SFTP directory of the selected server (absolute path). */
  private sftpBrowse(path: string): void {
    if (this.sftpSelected < 0 || this.sftpSelected >= this.sftpServers.length) {
      return;
    }
    const s = this.sftpServers[this.sftpSelected];
    this.webdavConnecting = true;
    this.webdavStatus = '连接中...';
    sftpListDir(s.host, s.port, s.user, s.password, s.keyPath, s.keyPass, s.trustAll, s.fingerprint, path)
      .then((entries: DavListEntry[]) => {
        this.sftpEntries = entries;
        this.sftpPath = path;
        this.webdavStatus = `已连接: ${entries.length} 项`;
        this.webdavConnecting = false;
      })
      .catch((e: Error) => {
        if (e.message.startsWith('SFTP_AUTH')) {
          this.webdavStatus = '认证失败';
        } else if (e.message.startsWith('SFTP_HOSTKEY_CHANGED')) {
          this.webdavStatus = '主机密钥已变化，拒绝连接';
        } else {
          this.webdavStatus = `连接失败：${e.message}`;
        }
        this.webdavConnecting = false;
      });
  }

  private sftpUp(): void {
    const p: string = this.sftpPath.replace(/\/+$/, '');
    const cut: number = p.lastIndexOf('/');
    this.sftpBrowse(cut > 0 ? p.substring(0, cut) : '/');
  }

  /** Tap an SFTP file row in the browse panel. */
  private async remoteOpenOrDownloadSftp(fileName: string): Promise<void> {
    if (this.sftpSelected < 0 || this.sftpSelected >= this.sftpServers.length) {
      return;
    }
    const s = this.sftpServers[this.sftpSelected];
    const settings = await loadRemoteCacheSettings(getContext(this));
    const path: string = (this.sftpPath === '/' ? '' : this.sftpPath) + '/' + fileName;
    const fileUrl: string = `${sftpHostPort(s.host, s.port)}|${path}`;
    const uri: string = buildRemoteUri('sftp', await serverIdOf(sftpHostPort(s.host, s.port)), fileUrl);
    const source = new SftpFileSource(s.host, s.port, s.user, s.password, s.keyPath, s.keyPass,
      s.trustAll, s.fingerprint);
    source.openPath = path;
    await this.remoteOpenCore(fileName, uri, source, settings, (): void => {
      AlertDialog.show({
        title: '整本下载',
        message: `${fileName} 需要整本下载后才能打开，是否继续？`,
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '下载', action: () => {
          this.remoteFetchAndOpenSource(uri, fileName, settings, source);
        } }
      });
    });
  }

  /** Recursively scan the selected SFTP server into the remote-book shelf. */
  private async remoteScanSftp(s: SftpServer): Promise<void> {
    if (this.remoteScanBusy) {
      return;
    }
    this.remoteScanBusy = true;
    promptAction.showToast({ message: '正在扫描 SFTP 目录...' });
    try {
      const ctx = getContext(this);
      let added = 0;
      const serverId: string = await serverIdOf(sftpHostPort(s.host, s.port));
      /* BFS with home-relative paths: the SFTP server resolves relative paths
       * against the user's home ('' lists home), so no realpath round-trip is
       * needed and the stored fileUrl stays directly openable (sftpOpenAsync
       * resolves it the same way) */
      const queue: string[] = [''];
      let dirsVisited = 0;
      while (queue.length > 0 && dirsVisited < 200) {
        const path: string = queue.shift() as string;
        let entries: DavListEntry[];
        try {
          entries = await sftpListDir(s.host, s.port, s.user, s.password, s.keyPath, s.keyPass,
            s.trustAll, s.fingerprint, path);
        } catch (e) {
          const msg: string = e instanceof Error ? e.message : String(e);
          console.warn(`[Index] sftp scan listing failed: ${path.length === 0 ? '~' : path}: ${msg}`);
          continue;
        }
        dirsVisited++;
        for (let k = 0; k < entries.length; k++) {
          const e: DavListEntry = entries[k];
          if (e.isDir) {
            queue.push(path.length > 0 ? path + '/' + e.name : e.name);
            continue;
          }
          const ext: string = fileExtOf(e.name);
          if (!isDirectOpenExt(ext) && !isSimpleFetchExt(ext) && !isHeavyExt(ext)) {
            continue;
          }
          if (e.size <= 0) {
            continue;
          }
          const fileUrl: string = `${sftpHostPort(s.host, s.port)}|` +
            (path.length > 0 ? path + '/' : '') + e.name;
          await upsertRemoteBook(ctx, {
            uri: buildRemoteUri('sftp', serverId, fileUrl),
            title: e.name,
            size: e.size,
            ext: ext,
            serverName: s.name,
            addedAt: new Date().toISOString()
          });
          added++;
        }
      }
      await this.loadRemoteBooks();
      promptAction.showToast({ message: `扫描完成：${added} 本已加入书库` });
    } catch (e) {
      const msg: string = e instanceof Error ? e.message : String(e);
      console.error(`[Index] sftp scan FAILED: ${msg}`);
      promptAction.showToast({ message: `扫描失败：${msg}` });
    } finally {
      this.remoteScanBusy = false;
    }
  }

  // ---- Phase 5: OPDS 网上书库 ----

  /** Match an OPDS entry URL to its saved server (host|port identity). */
  private opdsServerFor(url: string): OpdsServer | undefined {
    const key: string = opdsKey(url);
    for (let i = 0; i < this.opdsServers.length; i++) {
      if (opdsKey(this.opdsServers[i].url) === key) {
        return this.opdsServers[i];
      }
    }
    return undefined;
  }

  private opdsTrustedFor(url: string): boolean {
    const s: OpdsServer | undefined = this.opdsServerFor(url);
    return s !== undefined && s.trusted === true;
  }

  /** Credentials for this host (saved server first, then the session login). */
  private opdsAuthFor(url: string): OpdsAuth | undefined {
    const s: OpdsServer | undefined = this.opdsServerFor(url);
    if (s !== undefined && s.user.length > 0) {
      const a: OpdsAuth = { user: s.user, password: s.password !== undefined ? s.password : '' };
      return a;
    }
    if (this.opdsTempHost === opdsKey(url) && this.opdsTempUser.length > 0) {
      const a: OpdsAuth = { user: this.opdsTempUser, password: this.opdsTempPass };
      return a;
    }
    return undefined;
  }

  private opdsAskAuth(url: string, challenge: string, failed: boolean): void {
    this.opdsAuthUrl = url;
    this.opdsAuthChallenge = challenge;
    this.opdsAuthFailed = failed;
    const s: OpdsServer | undefined = this.opdsServerFor(url);
    if (s !== undefined && s.user.length > 0) {
      this.opdsAuthUser = s.user;
      this.opdsAuthPass = s.password !== undefined ? s.password : '';
    } else if (this.opdsTempHost === opdsKey(url)) {
      this.opdsAuthUser = this.opdsTempUser;
      this.opdsAuthPass = this.opdsTempPass;
    } else {
      this.opdsAuthUser = '';
      this.opdsAuthPass = '';
    }
    this.showOpdsAuth = true;
    this.opdsStatus = this.L($r('app.string.opds_auth_failed'));
  }

  private async submitOpdsAuth(): Promise<void> {
    const user: string = this.opdsAuthUser.trim();
    if (user.length === 0) {
      return;
    }
    const url: string = this.opdsAuthUrl;
    this.opdsTempHost = opdsKey(url);
    this.opdsTempUser = user;
    this.opdsTempPass = this.opdsAuthPass;
    if (this.opdsAuthRemember) {
      const s: OpdsServer | undefined = this.opdsServerFor(url);
      if (s !== undefined) {
        s.user = user;
        s.password = this.opdsAuthPass;
        try {
          await saveOpdsServer(getContext(this), s, s.url);
        } catch (err) {
          console.error('[Index] opds auth save failed: ' + String(err));
        }
        this.loadServers();
      }
    }
    this.showOpdsAuth = false;
    const pending: OpdsEntry | undefined = this.opdsPendingEntry;
    this.opdsPendingEntry = undefined;
    if (pending !== undefined) {
      await this.opdsDownload(pending);
      return;
    }
    if (this.opdsStack.length > 0 && this.opdsStack[this.opdsStack.length - 1] === url) {
      await this.opdsFetch(url, '', false);
    } else {
      await this.opdsOpen(url, '');
    }
  }

  /** Fetch one feed into the current view. push=false is used by Back. */
  private async opdsFetch(url: string, title: string, push: boolean): Promise<void> {
    this.opdsLoading = true;
    this.opdsStatus = this.L($r('app.string.common_loading'));
    try {
      const feed: OpdsFeed = await fetchOpdsFeed(url, 15000, getContext(this),
        this.opdsAuthFor(url), this.opdsTrustedFor(url));
      this.opdsEntries = feed.entries;
      this.opdsFeedTitle = feed.title;
      this.opdsSearchHref = feed.searchHref;
      this.opdsNextHref = feed.nextHref;
      this.opdsSearchQuery = '';
      this.opdsStatus = feed.entries.length > 0
        ? this.L($r('app.string.opds_items_fmt')).replace('%d', String(feed.entries.length))
        : this.L($r('app.string.dash_empty'));
      if (push) {
        this.opdsStack.push(url);
        this.opdsTitles.push(title.length > 0 ? title : (feed.title.length > 0 ? feed.title : url));
      }
      console.info(`[Index] OPDS opened: ${url} -> ${feed.entries.length} entries`);
      tlog('opds_feed_loaded', 'url=' + url + ' entries=' + feed.entries.length);
    } catch (e) {
      if (e instanceof OpdsAuthRequiredError) {
        this.opdsAskAuth(url, (e as OpdsAuthRequiredError).challenge,
          (e as OpdsAuthRequiredError).failed);
      } else if (e instanceof OpdsHttpError) {
        const code: number = (e as OpdsHttpError).status;
        this.opdsStatus = code === 403 ? this.L($r('app.string.opds_no_permission'))
          : code === 404 ? this.L($r('app.string.opds_not_found'))
            : this.L($r('app.string.opds_http_failed')).replace('%d', String(code));
      } else {
        this.opdsStatus = this.L($r('app.string.opds_conn_failed'));
      }
      console.error('[Index] OPDS fetch failed: ' + url);
    }
    this.opdsLoading = false;
  }

  /** Open an OPDS feed URL (pushed onto the nav stack). */
  private async opdsOpen(url: string, title: string = ''): Promise<void> {
    if (url.length === 0) {
      return;
    }
    await this.opdsFetch(url, title, true);
  }

  /** Back to the previous OPDS feed (or the preset home). */
  private opdsBack(): void {
    if (this.opdsStack.length <= 1) {
      this.opdsStack = [];
      this.opdsTitles = [];
      this.opdsEntries = [];
      this.opdsStatus = '';
      this.opdsFeedTitle = '';
      this.opdsSearchHref = '';
      this.opdsNextHref = '';
      return;
    }
    this.opdsStack.pop();
    this.opdsTitles.pop();
    const prev: string = this.opdsStack[this.opdsStack.length - 1];
    this.opdsFetch(prev, '', false);
  }

  /** Tap an OPDS entry: sub-catalog navigates, book downloads. */
  private opdsOpenEntry(e: OpdsEntry): void {
    if (e.isSub) {
      this.opdsOpen(e.href, e.title);
    } else {
      this.opdsDownload(e);
    }
  }

  /** Server-side search using the feed rel=search template. */
  private opdsSearch(): void {
    const q: string = this.opdsSearchQuery.trim();
    if (q.length === 0 || this.opdsSearchHref.length === 0) {
      return;
    }
    const enc: string = encodeURIComponent(q).replace(/%20/g, '+');
    const url: string = this.opdsSearchHref
      .replace(/\{searchTerms\}/g, enc)
      .replace(/\{searchterms\}/g, enc)
      .replace(/%s/g, enc);
    this.opdsOpen(url, this.L($r('app.string.opds_search_title')) + ': ' + q);
  }

  /** Next page link (feed rel=next). */
  private opdsNext(): void {
    if (this.opdsNextHref.length === 0) {
      return;
    }
    if (this.opdsStack.length > 0 && this.opdsStack[this.opdsStack.length - 1] === this.opdsNextHref) {
      return;
    }
    this.opdsOpen(this.opdsNextHref, this.L($r('app.string.opds_next_page')));
  }

  private opdsExtForMime(mime: string): string {
    const m: string = mime.toLowerCase().split(';')[0].trim();
    if (m.indexOf('epub') >= 0) return '.epub';
    if (m.indexOf('pdf') >= 0) return '.pdf';
    if (m.indexOf('mobipocket') >= 0) return '.mobi';
    if (m.indexOf('amazon.ebook') >= 0) return '.azw3';
    if (m.indexOf('fictionbook') >= 0) return '.fb2';
    if (m.indexOf('comicbook') >= 0 || m.indexOf('cbz') >= 0) return '.cbz';
    if (m.indexOf('x-mobipocket') >= 0) return '.mobi';
    if (m.indexOf('html') >= 0) return '.html';
    if (m.indexOf('plain') >= 0) return '.txt';
    if (m.indexOf('zip') >= 0) return '.zip';
    return '.epub';
  }

  /** Content-Disposition first, then URL segment, then entry title. */
  private opdsDownloadName(e: OpdsEntry, disposition: string, mime: string): string {
    let name: string = '';
    const star = /filename\*\s*=\s*UTF-8''([^;]+)/i.exec(disposition);
    if (star !== null && star[1] !== undefined) {
      try {
        name = decodeURIComponent(star[1].trim().replace(/^"|"$/g, ''));
      } catch (ee) {
        name = star[1].trim();
      }
    }
    if (name.length === 0) {
      const plain = /filename\s*=\s*(?:"([^"]+)"|([^;]+))/i.exec(disposition);
      if (plain !== null) {
        name = plain[1] !== undefined ? plain[1] : (plain[2] !== undefined ? plain[2] : '');
        name = name.trim().replace(/^"|"$/g, '');
      }
    }
    if (name.length === 0) {
      let seg: string = e.href;
      const q: number = seg.indexOf('?');
      if (q >= 0) {
        seg = seg.substring(0, q);
      }
      const h: number = seg.indexOf('#');
      if (h >= 0) {
        seg = seg.substring(0, h);
      }
      seg = seg.substring(seg.lastIndexOf('/') + 1);
      try {
        seg = decodeURIComponent(seg);
      } catch (ee) { /* keep raw */ }
      name = seg;
    }
    if (name.length === 0) {
      name = e.title.length > 0 ? e.title : 'book';
    }
    name = name.replace(/[\\/:*?"<>|\x00-\x1f]/g, '_').trim();
    if (name.length === 0) {
      name = 'book';
    }
    const dot: number = name.lastIndexOf('.');
    if (dot <= 0 || name.length - dot < 2 || name.length - dot > 6) {
      name = name + this.opdsExtForMime(mime.length > 0 ? mime : e.type);
    }
    if (name.length > 120) {
      const d2: number = name.lastIndexOf('.');
      const ext: string = d2 > 0 ? name.substring(d2) : '';
      name = name.substring(0, 120 - ext.length) + ext;
    }
    return name;
  }

  /** Download an OPDS acquisition entry into the library. */
  private async opdsDownload(e: OpdsEntry): Promise<void> {
    const ctx = getContext(this);
    let partPath: string = '';
    try {
      this.opdsStatus = this.L($r('app.string.opds_downloading_fmt')).replace('%s', e.title);
      const auth: OpdsAuth | undefined = this.opdsAuthFor(e.href);
      const trusted: boolean = this.opdsTrustedFor(e.href);
      let resp: OpdsDownloadResult | undefined = undefined;
      let lastCode: number = 0;
      for (let attempt = 0; attempt < 2; attempt++) {
        try {
          resp = await fetchOpdsFile(e.href, 120000, ctx, auth, trusted);
        } catch (err) {
          if (err instanceof OpdsAuthRequiredError) {
            this.opdsPendingEntry = e;
            this.opdsAskAuth(e.href, (err as OpdsAuthRequiredError).challenge,
              (err as OpdsAuthRequiredError).failed);
            this.opdsStatus = '';
            return;
          }
          throw err as Error;
        }
        if (resp.status === 200 && resp.data.byteLength > 0) {
          break;
        }
        lastCode = resp.status;
        await new Promise<void>((resolve: () => void): void => {
          setTimeout(resolve, 600);
        });
      }
      if (resp === undefined || resp.status !== 200) {
        tlog('opds_download_fail', 'code=' + lastCode);
        this.opdsStatus = (lastCode === 401)
          ? this.L($r('app.string.opds_auth_failed'))
          : this.L($r('app.string.opds_download_failed')).replace('%d', String(lastCode));
        return;
      }
      if (resp.data.byteLength === 0) {
        this.opdsStatus = this.L($r('app.string.opds_download_failed')).replace('%d', '0');
        return;
      }
      const fileName: string = this.opdsDownloadName(e, resp.disposition, resp.contentType);
      const dir: string = await this.downloadTargetFolder();
      const dest: string = uniquePathInDir(dir, fileName);
      partPath = dest + '.part';
      const f = fs.openSync(partPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, resp.data);
      } finally {
        fs.closeSync(f);
      }
      fs.renameSync(partPath, dest);
      partPath = '';
      const title: string = e.title.length > 0 ? e.title : fileName;
      const tags: string[] = e.category.length > 0 ? [e.category] : [];
      const book: RecentBook = {
        path: dest,
        title: title,
        page: 0,
        totalPages: 0,
        lastRead: new Date().toISOString(),
        star: false,
        coverPath: '',
        author: e.author,
        tags: tags,
        series: '',
        genre: e.category,
        status: 0
      };
      await saveRecentBook(ctx, book);
      await this.loadLibrary();
      await this.maybePromptExport(dest, fileName);
      this.opdsStatus = this.L($r('app.string.opds_downloaded')).replace('%s', fileName);
      console.info(`[Index] OPDS downloaded: ${fileName} (${resp.data.byteLength} bytes) -> ${dest}`);
      tlog('opds_download_done', 'name=' + fileName);
    } catch (e2) {
      if (partPath.length > 0) {
        try { fs.unlinkSync(partPath); } catch (ee) { /* best effort */ }
      }
      this.opdsStatus = this.L($r('app.string.dav_download_error'));
      tlog('opds_download_fail', 'err=1');
      console.error('[Index] OPDS download failed');
    }
  }

  @Builder
  buildWebdavTab() {
    Column() {
      Text('☁ WebDAV Cloud Drive')
        .fontSize(16).fontWeight(FontWeight.Bold)
        .margin({ top: 12, bottom: 8 })

      TextInput({ placeholder: 'https://example.com/webdav/', text: this.webdavUrl })
        .width('90%').height(36)
        .onChange((v: string) => { this.webdavUrl = v; })

      Button(this.webdavConnecting ? 'Connecting...' : 'Connect')
        .width('90%').height(36).margin({ top: 8 })
        .onClick(() => { this.webdavConnect(); })

      Text(this.webdavStatus)
        .fontSize(12).fontColor(this.txtMid())
        .width('90%').margin({ top: 8 }).textAlign(TextAlign.Center)

      if (this.webdavProgress >= 0) {
        Text(`Downloading ${this.webdavDownloading} ${this.webdavProgress}%`)
          .fontSize(11).fontColor('#3949AB').width('90%')
        Progress({ value: this.webdavProgress, total: 100 })
          .width('90%').height(6).margin({ top: 4 })
      }

      if (this.webdavPath.length > 0) {
        Row() {
          Text($r('app.string.dav_up_dir')).fontSize(13).fontColor('#3949AB')
          Text(this.webdavPath).fontSize(11).fontColor(this.txtHint()).margin({ left: 10 }).layoutWeight(1).maxLines(1)
        }
        .width('90%').padding({ top: 6, bottom: 6 })
        .onClick(() => { this.davUp(); })
      }

      this.davActionRow()

      if (this.webdavDirs.length === 0 && this.webdavFiles.length === 0 && !this.webdavConnecting) {
        Text($r('app.string.dav_empty_hint'))
          .fontSize(13).fontColor(this.txtHint()).margin({ top: 24 })
      }

      if (this.webdavDirs.length > 0 || this.webdavFiles.length > 0) {
        if (this.remoteSelMode && this.remoteSelPanel === 'webdav') {
          this.remoteSelToolbar()
        }
        List() {
          ForEach(this.webdavDirs, (dir: string) => {
            ListItem() {
              Row() {
                Text('📁').fontSize(14).margin({ right: 8 })
                Text(dir).fontSize(13).layoutWeight(1).fontColor('#3949AB')
              }
              .width('90%').padding({ top: 6, bottom: 6 })
              .onClick(() => { this.davOpenDir(dir + '/'); })
              .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
                this.davDirMenu(dir);
              }))
            }
          }, (dir: string) => 'd_' + dir)
          ForEach(this.webdavFiles, (file: string) => {
            ListItem() {
              Row() {
                if (this.remoteSelMode && this.remoteSelPanel === 'webdav') {
                  Text(this.remoteSelKeys.includes(file) ? '☑' : '☐')
                    .fontSize(15).fontColor(this.thm()).margin({ right: 8 })
                }
                Text('📄').fontSize(14).margin({ right: 8 })
                Text(file).fontSize(13).layoutWeight(1).maxLines(1)
                if (!(this.remoteSelMode && this.remoteSelPanel === 'webdav')) {
                  Button('⬇')
                    .width(32).height(28).fontSize(12)
                    .onClick(() => { this.webdavDownload(file); })
                }
              }
              .width('90%').padding({ top: 6, bottom: 6 })
              .onClick(() => {
                if (this.remoteSelMode && this.remoteSelPanel === 'webdav') {
                  this.remoteSelToggle(file);
                  return;
                }
                /* Round 8: online-open first (streaming), download fallback by tier */
                this.remoteOpenOrDownload(file);
              })
              .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
                this.remoteSelEnter('webdav', file);
              }))
            }
          }, (file: string) => file)
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Center)
  }

  /** Tab bar label with icon + text (Android: selected white / unselected #ddffffff). */
  /**
   * Round 7: tab bar label for display position `pos` (order-aware, icon-only
   * option). The old buildTabLabel(icon, text, idx) remains for any other use.
   */
  @Builder
  tabLabelFor(pos: number) {
    Column({ space: 2 }) {
      Image(TAB_ICONS[this.tabDisplay[pos]])
        .width(22).height(22)
        .fillColor(this.tabPos === pos ? '#FFFFFF' : '#B3FFFFFF')
        .id('app_tab_' + pos)
      if (!this.settings.tabIconOnly) {
        Text(TAB_NAMES[this.tabDisplay[pos]])
          .fontSize(this.fsp(10))
          .fontColor(this.tabPos === pos ? '#FFFFFF' : '#DDFFFFFF')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  /** Round 7: content dispatcher so tabsOrder can remap pages (TabContent slots are static).
   *  Takes the SLOT position and reads tabDisplay inside the body so the content
   *  re-renders when the order changes (by-value builder params are not tracked). */
  @Builder
  tabContentFor(pos: number) {
    if (this.tabDisplay[pos] === 0) {
      this.buildDashboardTab()
    } else if (this.tabDisplay[pos] === 1) {
      this.buildLibraryTab()
    } else if (this.tabDisplay[pos] === 2) {
      this.buildBrowseTab()
    } else {
      this.buildSettingsTab()
    }
  }

  @Builder
  buildTabLabel(icon: Resource, text: ResourceStr, idx: number) {
    Column({ space: 2 }) {
      Image(icon)
        .width(22).height(22)
        .fillColor(this.currentTab === idx ? '#FFFFFF' : '#B3FFFFFF')
      Text(text).fontSize(10).fontColor(this.currentTab === idx ? '#FFFFFF' : '#DDFFFFFF')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  // ---- Phase 1: shell helpers (top bar / drawer / dashboard / overlays) ----

  /** 2026-09-18: system back closes the full-screen sub-page first. */
  onBackPress(): boolean {
    if (this.subPage > 0) {
      this.subPage = 0;
      return true;
    }
    /* 2026-09-19: BACK leaves the network browse page / about page / folder
       browser directly (Android fragment back-stack parity). */
    if (this.activeOverlay === 2) {
      this.activeOverlay = 0;
      return true;
    }
    if (this.activeOverlay === 3) {
      this.activeOverlay = 0;
      return true;
    }
    if (this.browseCurrentDir.length > 0) {
      this.browseHome();
      return true;
    }
    return false;
  }

  /** Switch to a TAB ID (0..3): map to its display position first (Round 7). */
  switchTab(index: number): void {
    /* 2026-09-19: drawer navigation also leaves the browse page directly */
    if (this.activeOverlay === 2) {
      this.activeOverlay = 0;
    }
    this.currentTab = index;
    this.tabPos = this.tabIndexOf(index);
    const names: string[] = [this.L($r('app.string.tab_home')), this.L($r('app.string.tab_library')), this.L($r('app.string.tab_my_files')), this.L($r('app.string.tab_prefs'))];
    this.topTitle = names[index];
    /* Phase 3: refresh stats whenever the dashboard becomes visible (also after Reader back) */
    if (index === 0) {
      this.loadStats();
    }
    console.info(`[Index] Tab switched to ${index} (${this.topTitle})`);
  }

  /* Android fabLastBook parity (2026-09-24): draggable, in-memory only —
   * the default bottom-right spot is back on every app start; a tap still
   * opens the last book. */
  @State private fabDx: number = 0;
  @State private fabDy: number = 0;
  private fabBaseX: number = 0;
  private fabBaseY: number = 0;

  private clampFabX(x: number): number {
    let w = 360;
    try {
      const d = display.getDefaultDisplaySync();
      w = px2vp(d.width);
    } catch (err) {
      /* keep default */
    }
    return Math.max(-(w - 120), Math.min(8, x));
  }

  private clampFabY(y: number): number {
    let h = 780;
    try {
      const d = display.getDefaultDisplaySync();
      h = px2vp(d.height);
    } catch (err) {
      /* keep default */
    }
    const downMax = this.settings.tabPositionTop ? 16 : 52;
    return Math.max(-(h - 200), Math.min(downMax, y));
  }

  /** FAB: open the most recently read book. */
  openLastBook(): void {
    if (this.recentBooks.length === 0) {
      return;
    }
    this.openBook(this.recentBooks[0]);
  }

  /** Load the reading-quote pool from rawfile/reading_quotes.txt (Android assets). */
  loadQuotes(): void {
    if (this.quotePool.length > 0) {
      return;
    }
    try {
      const ctx = getContext(this);
      const parse = (content: Uint8Array): string[] => {
        const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
        const text: string = decoder.decodeToString(content);
        const lines: string[] = text.split('\n');
        const pool: string[] = [];
        for (let i = 0; i < lines.length; i++) {
          const line: string = lines[i].trim();
          if (line.length > 0) {
            pool.push(line);
          }
        }
        return pool;
      };
      ctx.resourceManager.getRawFileContent('reading_quotes.txt').then((content: Uint8Array) => {
        this.quotePool = parse(content);
        console.info(`[Index] Quotes loaded: ${this.quotePool.length}`);
      }).catch((e: Error) => {
        console.error('[Index] loadQuotes failed: ' + e.message);
      });
      /* English pool (Android reading_quotes_en.txt parity, 2026-09-25) */
      ctx.resourceManager.getRawFileContent('reading_quotes_en.txt').then((content: Uint8Array) => {
        this.quotePoolEn = parse(content);
        console.info(`[Index] Quotes EN loaded: ${this.quotePoolEn.length}`);
      }).catch((e: Error) => {
        console.error('[Index] loadQuotes EN failed: ' + e.message);
      });
    } catch (e) {
      console.error('[Index] loadQuotes error');
    }
  }

  /** Pick a random quote for the drawer (refreshed every drawer open).
   * Language rule (Android 2026-09-25 parity): zh app language (or a zh
   * system language when following the system) -> Chinese pool, any other
   * language -> English pool; fall back to the Chinese pool when a file is
   * unavailable so the drawer always shows a quote. */
  pickRandomQuote(): void {
    /* follow the language the app UI actually resolves to: the app
     * preferred language (set by the in-app language picker; falls back to
     * the system language when unset) */
    let lang: string = '';
    try {
      lang = i18n.System.getAppPreferredLanguage();
    } catch (err) {
      lang = '';
    }
    if (lang.length === 0) {
      try {
        lang = i18n.System.getSystemLanguage();
      } catch (err) {
        lang = 'zh';
      }
    }
    console.info(`[Index] Quote lang: appLang=${this.settings.appLang} preferred=${lang}`);
    let pool: string[] = lang.startsWith('zh') ? this.quotePool : this.quotePoolEn;
    if (pool.length === 0) {
      pool = this.quotePool;
    }
    if (pool.length === 0) {
      this.drawerQuote = '';
      return;
    }
    const idx: number = Math.floor(Math.random() * pool.length);
    this.drawerQuote = pool[idx];
  }

  /** Drawer "night mode" toggle: switch light <-> dark theme (from any theme, incl. OLED/ink). */
  toggleNightMode(): void {
    this.settings.theme = this.isDark() ? 0 : 1;
    this.saveNow();
    console.info(`[Index] Night mode -> theme ${this.settings.theme}`);
  }

  /** Drawer "exit" button: optional confirm, then terminate the ability. */
  /** 0.9.21: right-side hint of the collapsed 调试日志 row (last export). */
  private dbgLogExportHint(): string {
    const p: string = this.settings.debugLogExportPath;
    if (p.length === 0) {
      return '未导出';
    }
    const cut: number = p.lastIndexOf('/');
    return cut >= 0 ? p.substring(cut + 1) : p;
  }

  /** 0.9.21: gear on the stats header -> confirm -> wipe reading stats. */
  private confirmClearStats(): void {
    AlertDialog.show({
      title: '清空阅读统计',
      message: '确定清空总阅读时间、今日阅读与阅读速度统计吗？月/日明细将同时清空，书籍数量不受影响。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '清空',
        action: () => {
          clearReadingStats(getContext(this)).then(() => {
            this.loadStats();
            tlog('stats_cleared');
            promptAction.showToast({ message: '阅读统计已清空' });
          });
        }
      }
    });
  }

  /** 0.9.58: recursive dir size (Android dirSize parity — the old one-level
   *  sum under-counted nested caches like converted/<key>/book.epub). */
  private async dirSizeR(dir: string): Promise<number> {
    let sum: number = 0;
    try {
      /* 0.9.58 review: async fs API (stat/listFile) — sync variants ran the
       * whole recursive walk on the UI thread (Android uses a background
       * executor for the same computation). */
      const st: fs.Stat = await fs.stat(dir);
      if (st.isDirectory()) {
        const names: string[] = await fs.listFile(dir);
        for (let i = 0; i < names.length; i++) {
          sum += await this.dirSizeR(dir + '/' + names[i]);
        }
      } else {
        sum += st.size;
      }
    } catch (e) { /* raced entry / no dir yet */ }
    return sum;
  }

  /* 0.9.58: Android showAppCacheDialog five buckets — online = filesDir/Remote
   * block cache; convert = cacheDir/converted; temp = bilingual + pdftrans +
   * loose cacheDir files; runtime = the rest of cacheDir; total = sum. */
  private async refreshCacheUsage(): Promise<void> {
    const ctx = getContext(this) as common.UIAbilityContext;
    const remote: number = await remoteCacheTotalBytes(ctx);
    let conv = 0;
    let temp = 0;
    let runtime = 0;
    try {
      const names: string[] = await fs.listFile(ctx.cacheDir);
      for (let i = 0; i < names.length; i++) {
        const p: string = ctx.cacheDir + '/' + names[i];
        let isDir = false;
        try {
          isDir = (await fs.stat(p)).isDirectory();
        } catch (e) { continue; }
        /* 0.9.58 review: books live in cacheDir on HarmonyOS — they are not
         * cache and must not inflate the runtime bucket. */
        if (!isDir && this.isBookExtFile(names[i])) {
          continue;
        }
        if (names[i] === 'converted') {
          conv += await this.dirSizeR(p);
        } else if (names[i] === 'bilingual' || names[i] === 'pdftrans') {
          temp += await this.dirSizeR(p);
        } else if (isDir) {
          runtime += await this.dirSizeR(p);
        } else {
          temp += await this.dirSizeR(p);
        }
      }
    } catch (e) { /* no cacheDir yet */ }
    this.remoteCacheUsage = this.fmtBytes(remote);
    this.convCacheUsage = this.fmtBytes(conv);
    this.tempCacheUsage = this.fmtBytes(temp);
    this.appCacheUsage = this.fmtBytes(runtime);
    this.cacheTotalUsage = this.fmtBytes(remote + conv + temp + runtime);
  }

  /* 0.9.58 review: Android clears getCacheDir() wholesale, but on HarmonyOS
   * legacy cacheDir books (demo seeds / CI seeds / pre-0.9.75 imports) may
   * still live there — a wholesale delete would break those shelf entries
   * while the confirm dialog promises books are untouched. 0.9.75 downloads
   * and imports go to filesDir/Books. Clear only known cache subdirs +
   * non-book files. */
  private cacheSubdirs: string[] = ['converted', 'bilingual', 'pdftrans', 'toc', 'accels', 'covers'];

  /* distinct from isBookFile() below (browse-page short list): this one
   * uses the full FORMAT_EXTS set so cache clearing never deletes a book. */
  private isBookExtFile(name: string): boolean {
    const i = name.lastIndexOf('.');
    if (i <= 0) {
      return false;
    }
    const ext = name.substring(i + 1).toLowerCase();
    const keys = Object.keys(FORMAT_EXTS);
    for (let g = 0; g < keys.length; g++) {
      const exts: string[] = FORMAT_EXTS[keys[g]];
      for (let k = 0; k < exts.length; k++) {
        if (exts[k] === ext) {
          return true;
        }
      }
    }
    return false;
  }

  private async clearLocalCache(): Promise<void> {
    const ctx = getContext(this) as common.UIAbilityContext;
    try {
      const names: string[] = await fs.listFile(ctx.cacheDir);
      for (let i = 0; i < names.length; i++) {
        const p: string = ctx.cacheDir + '/' + names[i];
        try {
          const st: fs.Stat = await fs.stat(p);
          if (st.isDirectory()) {
            /* unknown subdirs are kept — under-clean beats deleting data */
            if (this.cacheSubdirs.indexOf(names[i]) >= 0) {
              fs.rmdirSync(p);
            }
          } else if (!this.isBookExtFile(names[i])) {
            fs.unlinkSync(p);
          }
        } catch (e) { /* skip entry */ }
      }
    } catch (e) { /* no dir yet */ }
  }

  /** 0.9.58: clear ALL caches (Android cache_clear_all: remote + convert +
   *  temp + runtime). The cache cap is saved first, Android parity. */
  private async clearAllCaches(): Promise<void> {
    const ctx = getContext(this) as common.UIAbilityContext;
    this.saveCacheCap();
    await clearRemoteCacheAll(ctx);
    await this.clearLocalCache();
    this.loadRemoteBooks();
    await this.refreshCacheUsage();
    promptAction.showToast({ message: this.L($r('app.string.cache_cleared')) });
    /* 0.9.58 review: covers/ was cleared — regenerate shelf thumbnails in
     * the background (generateCover otherwise only runs on import/open). */
    try {
      fs.mkdirSync(ctx.cacheDir + '/covers', true);
    } catch (e) { /* exists */ }
    const books = this.recentBooks.slice();
    (async (): Promise<void> => {
      for (let i = 0; i < books.length; i++) {
        try {
          await this.generateCover(ctx, books[i]);
        } catch (e) { /* skip book */ }
      }
    })();
  }

  /** 0.9.58: persist the cache cap (clamp 50..65536 MB, Android parity). */
  private saveCacheCap(): void {
    /* 0.9.58 review: empty/garbage input must NOT silently clamp to 50 MB
     * (Android keeps the stored cap when parseInt throws). */
    const raw = this.cacheMaxInput.trim();
    const n = parseInt(raw, 10);
    if (raw.length === 0 || Number.isNaN(n) || n <= 0) {
      promptAction.showToast({ message: this.L($r('app.string.cache_limit_invalid')) });
      return;
    }
    this.settings.remoteCacheMaxMB = Math.min(65536, Math.max(50, n));
    this.cacheMaxInput = String(this.settings.remoteCacheMaxMB);
    this.saveNow();
    promptAction.showToast({ message: this.L($r('app.string.cache_limit_saved')) });
  }

  /** 0.9.21: export debug-log.txt via the system save picker (Android
   * 2026-10-05: write straight to a user folder, no share panel). */
  private async exportDebugLog(): Promise<void> {
    const ctx = getContext(this) as common.UIAbilityContext;
    try {
      const src: string = debugLogPath(ctx);
      try {
        fs.statSync(src);
      } catch (e) {
        promptAction.showToast({ message: '日志为空：先打开调试日志并复现一次' });
        return;
      }
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      opts.newFileNames = ['HowRead-debug-' + new Date().toISOString().replace(/[:.]/g, '-') + '.log'];
      const uris: Array<string> = await docPicker.save(opts);
      if (uris.length === 0) {
        return;
      }
      const f: fs.File = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.copyFileSync(src, f.fd);
      fs.closeSync(f);
      const name: string = uris[0].substring(uris[0].lastIndexOf('/') + 1);
      this.settings.debugLogExportPath = name;
      this.saveNow();
      tlog('debug_log_exported', 'name=' + name);
      promptAction.showToast({ message: '已导出：' + name });
    } catch (e) {
      console.error('[Index] debug log export failed: ' + JSON.stringify(e));
      promptAction.showToast({ message: '导出未完成' });
    }
  }

  /** 0.9.21: 恢复默认配置 — full factory reset + auto restart (Android
   * CHANGES 2026-10-06). Books on user storage are never touched. */
  private confirmFactoryReset(): void {
    AlertDialog.show({
      title: '恢复默认配置',
      message: '将清空：全部设置、书籍索引与书库、阅读进度/统计/收藏、书签与笔记、AI 配置、服务器列表、远程与应用缓存、调试与崩溃日志。\n书籍文件本身不受影响。\n\n确定继续吗？应用将自动重启。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '恢复并重启',
        action: () => {
          this.performFactoryReset();
        }
      }
    });
  }

  private async performFactoryReset(): Promise<void> {
    tlog('factory_reset');
    const ctx = getContext(this) as common.UIAbilityContext;
    /* 1) preference stores: raw names + current-profile variants */
    /* 0.9.23 (Android 10-08 parity): the sync base snapshots must die with
     * the reset - a stale base + empty local bookmarks would make the next
     * sync propagate "deleted locally" and wipe the server-side copies. */
    const stores: string[] = ['librera_settings', 'librera_reader', 'librera_stats', 'librera_bookmarks',
      'librera_notes', 'librera_ai', 'librera_servers', 'librera_remote', 'librera_profiles', 'librera_debug', 'librera_syncbase'];
    for (let i = 0; i < stores.length; i++) {
      const names: string[] = [stores[i], storeName(stores[i])];
      for (let j = 0; j < names.length; j++) {
        try {
          await preferences.deletePreferences(ctx, names[j]);
        } catch (e) { /* may not exist */ }
      }
    }
    /* 2) logs */
    try {
      fs.unlinkSync(ctx.filesDir + '/debug-log.txt');
    } catch (e) { }
    try {
      fs.unlinkSync(ctx.filesDir + '/crash.txt');
    } catch (e) { }
    /* 3) caches */
    try {
      await clearRemoteCacheAll(ctx);
    } catch (e) { }
    try {
      const names2: string[] = fs.listFileSync(ctx.cacheDir);
      for (let i = 0; i < names2.length; i++) {
        const p: string = ctx.cacheDir + '/' + names2[i];
        try {
          const st: fs.Stat = fs.statSync(p);
          if (st.isDirectory()) {
            fs.rmdirSync(p);
          } else {
            fs.unlinkSync(p);
          }
        } catch (e) { /* skip entry */ }
      }
    } catch (e) { }
    /* 4) restart: start a fresh instance first, then exit (Android 2026-10-05
     * fix: front-start before exit so the relaunch survives process death). */
    try {
      const want: Want = { bundleName: ctx.abilityInfo.bundleName, abilityName: ctx.abilityInfo.name };
      await ctx.startAbility(want);
    } catch (e) {
      console.error('[Index] factory reset restart failed: ' + JSON.stringify(e));
    }
    try {
      ctx.terminateSelf();
    } catch (e) { }
  }

  exitApp(): void {
    if (this.settings.showExitDialog) {
      this.showExitConfirm = true;
      tlog('exit_confirm_shown');
      return;
    }
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      ctx.terminateSelf();
    } catch (e) {
      console.error('[Index] exitApp failed');
    }
  }

  /** Profile display name (Android shows the brand profile "HowRead"). */
  private profileDisplayName(): string {
    const p: string = getCurrentProfile();
    return p === 'default' ? 'HowRead' : p;
  }

  /** Theme-aware drawer background (ink theme stays light like Android). */
  drawerBg(): string {
    return this.isDark() ? '#1e1e1e' : '#ffffff';
  }

  /** Theme-aware drawer foreground text. */
  drawerFg(): string {
    return this.isDark() ? '#e0e0e0' : '#212121';
  }

  // ---- Phase 3: reading stats ----

  /** Load aggregated stats + chart series from the ReadingStats store. */
  async loadStats(): Promise<void> {
    try {
      const ctx = getContext(this);
      this.statsData = await getReadingStats(ctx);
      this.dailyStats = await getDailyStats(ctx, 30);
      this.monthlyStats = await getMonthlyStats(ctx, 12);
      this.updateChartData();
      console.info(`[Index] Stats loaded: total=${this.statsData.totalMs} today=${this.statsData.todayMs} pages=${this.statsData.todayPages}`);
    } catch (e) {
      console.error('[Index] loadStats failed');
    }
  }

  /** Recompute the chart series for the active 统计周期 range. */
  updateChartData(): void {
    this.chartValues = this.getChartValues();
    this.chartLabels = this.getChartLabels();
  }

  /** Count of finished (status=2) books in the library. */
  countFinishedBooks(): number {
    let n = 0;
    for (let i = 0; i < this.recentBooks.length; i++) {
      if (this.recentBooks[i].status === 2) {
        n++;
      }
    }
    return n;
  }

  /** Duration like Android (X小时Y分 / X分钟; other languages Xh Ym / Xm). */
  fmtDuration(ms: number): string {
    const minutes = Math.floor(ms / 60000);
    let zh = true;
    try {
      zh = i18n.System.getAppPreferredLanguage().startsWith('zh');
    } catch (err) {
      zh = true;
    }
    if (minutes >= 60) {
      const h = Math.floor(minutes / 60);
      const m = minutes % 60;
      return zh ? `${h}小时${m}分` : `${h}h ${m}m`;
    }
    return zh ? `${minutes}分钟` : `${minutes}m`;
  }

  /** Max value of the active chart series (avoid div-by-zero). */
  chartMax(values: number[]): number {
    let m = 0;
    for (let i = 0; i < values.length; i++) {
      if (values[i] > m) {
        m = values[i];
      }
    }
    return m > 0 ? m : 1;
  }

  /** Active chart series values for 阅读统计 */
  getChartValues(): number[] {
    const out: number[] = [];
    if (this.chartRange === 0) {
      for (let i = Math.max(0, this.dailyStats.length - 7); i < this.dailyStats.length; i++) {
        out.push(this.dailyStats[i].ms);
      }
    } else if (this.chartRange === 1) {
      for (let i = 0; i < this.dailyStats.length; i++) {
        out.push(this.dailyStats[i].ms);
      }
    } else {
      for (let i = 0; i < this.monthlyStats.length; i++) {
        out.push(this.monthlyStats[i].ms);
      }
    }
    return out;
  }

  /** Active chart series labels for 阅读统计 (short). */
  getChartLabels(): string[] {
    const out: string[] = [];
    if (this.chartRange === 0) {
      for (let i = Math.max(0, this.dailyStats.length - 7); i < this.dailyStats.length; i++) {
        out.push(this.dailyStats[i].day.substring(5));
      }
    } else if (this.chartRange === 1) {
      for (let i = 0; i < this.dailyStats.length; i++) {
        out.push(this.dailyStats[i].day.substring(5));
      }
    } else {
      for (let i = 0; i < this.monthlyStats.length; i++) {
        out.push(this.monthlyStats[i].month.substring(5));
      }
    }
    return out;
  }

  /** Simple vertical bar chart (reads chartValues/chartLabels so it stays reactive). */
  @Builder
  buildBarChart() {
    Row({ space: 4 }) {
      ForEach(this.chartValues, (v: number, idx: number) => {
        Column({ space: 2 }) {
          Column() {}
            .width(16)
            .height(v > 0 ? Math.max(4, Math.round(v / this.chartMax(this.chartValues) * 88)) : 3)
            .backgroundColor(this.thm())
            .borderRadius(2)
          Text(this.chartLabels[idx].length > 5 ? this.chartLabels[idx].substring(5) : this.chartLabels[idx])
            .fontSize(7).fontColor(this.txtFaint())
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .justifyContent(FlexAlign.End)
      }, (v: number, idx: number) => `bar_${idx}_${v}`)
    }
    .width('92%').height(118)
    .alignItems(VerticalAlign.Bottom)
  }

  /** Section title row: bold dark title + blue 更多 link (Android DashboardFragment2).
   * moreAction: 0..3 = switch tab, 2 = my files, 9 = bookmarks sub-page,
   * 10 = recent sub-page, 11 = starred sub-page, -1 = none. */
  @Builder
  sectionHeader(title: string, moreAction: number) {
    Row() {
      Text(title)
        .fontSize(17).fontWeight(FontWeight.Medium).fontColor(this.txtPri())
      Blank()
      if (moreAction >= 0) {
        Text($r('app.string.common_more'))
          .fontSize(14).fontColor(this.thm())
          .onClick(() => {
            if (moreAction === 9) {
              this.subPage = 2;
              this.bmDetailPath = '';
              this.loadBookmarkData();
            } else if (moreAction === 10) {
              this.openRecentPage();
            } else if (moreAction === 11) {
              /* 0.9.71: 我的珍藏 opens its own sub-page (Android FavoritesFragment2) */
              this.openStarredPage();
            } else {
              this.switchTab(moreAction);
            }
          })
      }
    }
    .width('94%')
    .padding({ top: 14, bottom: 8 })
  }

  /** Big cover tile for the home carousels (no caption, Android hr01 style). */
  @Builder
  coverTile(book: RecentBook) {
    Stack({ alignContent: Alignment.BottomStart }) {
      if (book.coverPath.length > 0) {
        Image(book.coverPath)
          .width(92).height(126)
          .borderRadius(3)
          .objectFit(ImageFit.Cover)
          .backgroundColor(this.divColor())
          .onClick(() => {
            this.openBook(book);
          })
      } else {
        Column() {
          Text(book.title.length > 6 ? book.title.substring(0, 6) : book.title)
            .fontSize(12).fontColor('#fff').maxLines(3).textAlign(TextAlign.Center)
        }
        .width(92).height(126)
        .justifyContent(FlexAlign.Center)
        .padding(6)
        .borderRadius(3)
        .backgroundColor(this.coverFallbackColor(book.title))
        .onClick(() => {
          this.openBook(book);
        })
      }
      if (book.totalPages > 0) {
        Text('' + Math.floor((book.page + 1) * 100 / book.totalPages) + '%')
          .fontSize(11).fontColor(Color.White)
          .width(36).height(36).borderRadius(18)
          .textAlign(TextAlign.Center)
          .backgroundColor('#66000000')
          .margin({ left: 4, bottom: 4 })
      }
    }
  }

  /** White stat card: big blue number + grey caption (Android hr01).
   * kind: 0=书籍总数 1=已读书籍 2=总阅读时间 3=今日阅读 4=阅读速度.
   * Values are read via statValue() inside build so @State changes re-render. */
  @Builder
  statCard(kind: number, h: number) {
    Column({ space: 6 }) {
      Text(this.statValue(kind))
        .fontSize(24).fontWeight(FontWeight.Bold).fontColor(this.thm()).maxLines(1)
      Text(this.statLabel(kind))
        .fontSize(13).fontColor(this.txtMid()).maxLines(1)
    }
    .width('100%')
    .height(h)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.cardBg())
    .borderRadius(4)
    .onClick(() => {
      if (kind === 2) {
        this.updateChartData();
        this.showStatsChart = true;
      } else if (kind === 0 || kind === 1) {
        this.switchTab(1);
        this.libQuery = '';
        this.libStarFilter = false;
        this.activeTagFilter = '';
        this.libStatusFilter = kind === 1 ? 2 : -1;
      }
    })
    .shadow({ radius: 2, color: '#22000000', offsetX: 0, offsetY: 1 })
  }

  statValue(kind: number): string {
    if (kind === 0) {
      /* Android: 书籍总数 counts the whole library (recent + unique remote) */
      let n: number = this.recentBooks.length;
      for (let i = 0; i < this.remoteBooks.length; i++) {
        let dup = false;
        for (let j = 0; j < this.recentBooks.length; j++) {
          if (this.recentBooks[j].path === this.remoteBooks[i].uri) {
            dup = true;
            break;
          }
        }
        if (!dup) {
          n++;
        }
      }
      return '' + n;
    }
    if (kind === 1) {
      return '' + this.countFinishedBooks();
    }
    if (kind === 2) {
      return this.fmtDuration(this.statsData.totalMs);
    }
    if (kind === 3) {
      return this.fmtDuration(this.statsData.todayMs);
    }
    return this.statsData.speedPpm.toFixed(1);
  }

  statLabel(kind: number): string {
    if (kind === 0) {
      return this.L($r('app.string.stat_books'));
    }
    if (kind === 1) {
      return this.L($r('app.string.stat_finished'));
    }
    if (kind === 2) {
      return this.L($r('app.string.stat_time'));
    }
    if (kind === 3) {
      return this.L($r('app.string.stat_today'));
    }
    return this.L($r('app.string.stat_speed'));
  }

  /** Quick-access circle: colored disc + icon + caption (Android 我的文件/网上书库 rows). */
  @Builder
  shortcutCircle(icon: Resource, color: string, label: string, target: number) {
    Column({ space: 8 }) {
      Column() {
        Image(icon).width(28).height(28).fillColor(Color.White)
      }
      .width(64).height(64)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(color)
      .borderRadius(32)
      Text(label)
        .fontSize(13).fontColor(this.txtMid()).maxLines(1)
    }
    .onClick(() => {
      this.switchTab(target);
    })
  }

  /** Android buildFileSources: configured WebDAV/SMB/SFTP servers + library
   *  folders as quick circles (disc colors from DashboardFragment2). */
  homeSources(): HomeSource[] {
    const out: HomeSource[] = [];
    for (let i = 0; i < this.davServers.length; i++) {
      const nm = this.davServers[i].name.length > 0 ? this.davServers[i].name : 'WebDAV';
      out.push({ icon: $r('app.media.my_nas_webdav'), color: '#80cbc4', label: nm, kind: 1 });
    }
    for (let i = 0; i < this.smbServers.length; i++) {
      const nm = this.smbServers[i].name.length > 0 ? this.smbServers[i].name : 'SMB';
      out.push({ icon: $r('app.media.my_nas_smb'), color: '#7986cb', label: nm, kind: 2 });
    }
    for (let i = 0; i < this.sftpServers.length; i++) {
      const nm = this.sftpServers[i].name.length > 0 ? this.sftpServers[i].name : 'SFTP';
      out.push({ icon: $r('app.media.my_nas_sftp'), color: '#7986cb', label: nm, kind: 3 });
    }
    for (let i = 0; i < this.libFolders.length; i++) {
      out.push({ icon: $r('app.media.ic_folder_open'), color: '#bdbdbd', label: this.libFolders[i].name, kind: 4 });
    }
    return out;
  }

  /** Group allBookmarks into one card per book (cover + title + 最新书签 + percent). */
  private bookmarkCards(): BookmarkCard[] {
    const cards: BookmarkCard[] = [];
    for (let i = 0; i < this.allBookmarks.length; i++) {
      const b: Bookmark = this.allBookmarks[i];
      let found: BookmarkCard | undefined = undefined;
      for (let j = 0; j < cards.length; j++) {
        if (cards[j].path === b.path) {
          found = cards[j];
          break;
        }
      }
      if (found === undefined) {
        let cover = '';
        let title = b.path.substring(b.path.lastIndexOf('/') + 1);
        let total = 0;
        for (let k = 0; k < this.recentBooks.length; k++) {
          if (this.recentBooks[k].path === b.path) {
            cover = this.recentBooks[k].coverPath;
            title = this.recentBooks[k].title;
            total = this.recentBooks[k].totalPages;
            break;
          }
        }
        const card: BookmarkCard = { path: b.path, title: title, cover: cover, percent: '' };
        if (total > 0) {
          const pct: number = Math.floor((b.page + 1) * 100 / total);
          card.percent = pct + '%';
        }
        cards.push(card);
      }
    }
    return cards;
  }

  /** Home tab (Android hr01/hr03): recents shelf + bookmark cards + favorites + stats + shortcuts + OPDS. */
  @Builder
  buildDashboardTab() {
    Scroll() {
      Column() {
        /* 最近阅读 horizontal cover shelf */
        this.sectionHeader(this.L($r('app.string.sec_recent')), 10)
        if (this.settings.widgetLayout === 1) {
          /* 布局=网格 (Android widgetType WIDGET_GRID) */
          Grid() {
            ForEach(this.widgetCardBooks(), (book: RecentBook) => {
              this.coverTile(book)
            }, (item: RecentBook) => item.path)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(8).rowsGap(8)
          .height(300)
          .width('100%')
          .padding({ left: 12, right: 12 })
        } else {
          Scroll() {
            Row({ space: 12 }) {
              ForEach(this.widgetCardBooks(), (book: RecentBook) => {
                this.coverTile(book)
              }, (item: RecentBook) => item.path)
            }
            .padding({ left: 12, right: 12 })
            .constraintSize({ minWidth: '100%' })
          }
          .scrollable(ScrollDirection.Horizontal)
          .width('100%')
        }

        /* 书签笔记: per-book cards */
        this.sectionHeader(this.L($r('app.string.sec_bookmarks')), 9)
        if (this.bookmarkCards().length === 0) {
          Text($r('app.string.dash_no_bookmarks'))
            .fontSize(12).fontColor(this.txtFaint())
            .width('94%').padding({ left: 12, top: 2, bottom: 6 })
        } else {
          Scroll() {
            Row({ space: 12 }) {
              ForEach(this.bookmarkCards(), (card: BookmarkCard) => {
                Row({ space: 10 }) {
                  if (card.cover.length > 0) {
                    Image(card.cover).width(48).height(64).borderRadius(2).objectFit(ImageFit.Cover).backgroundColor(this.divColor())
                  } else {
                    Column() {
                      Text(card.title.length > 4 ? card.title.substring(0, 4) : card.title)
                        .fontSize(10).fontColor('#fff').maxLines(2).textAlign(TextAlign.Center)
                    }
                    .width(48).height(64).justifyContent(FlexAlign.Center).backgroundColor(this.coverFallbackColor(card.title)).borderRadius(2)
                  }
                  Column({ space: 4 }) {
                    Text(card.title.length > 16 ? card.title.substring(0, 16) + '\u2026' : card.title)
                      .fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.txtPri()).maxLines(1)
                    Text($r('app.string.quick_bookmark')).fontSize(12).fontColor(this.txtHint())
                    Text(card.percent).fontSize(12).fontColor(this.txtFaint())
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width(250)
                .padding(10)
                .backgroundColor(this.cardBg())
                .borderRadius(4)
                .shadow({ radius: 2, color: '#22000000', offsetX: 0, offsetY: 1 })
                .onClick(() => {
                  this.subPage = 2;
                })
              }, (card: BookmarkCard) => card.path)
            }
            .padding({ left: 12, right: 12 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .width('100%')
        }

        /* 我的珍藏 (Android keeps the header visible even when empty);
         * 0.9.71: 更多 opens the dedicated starred sub-page */
        this.sectionHeader(this.L($r('app.string.sec_favorites')), 11)
        if (this.starredBooks.length > 0) {
          Scroll() {
            Row({ space: 12 }) {
              ForEach(this.starredBooks, (book: RecentBook) => {
                this.coverTile(book)
              }, (item: RecentBook) => item.path)
            }
            .padding({ left: 12, right: 12 })
            .constraintSize({ minWidth: '100%' })
          }
          .scrollable(ScrollDirection.Horizontal)
          .width('100%')
        }

        /* 阅读统计: 2x2 + 右侧整列白卡（0.9.49 五框对齐）; 0.9.21: gear =
         * one-tap stats clear (Android 阅读统计一键清空, CHANGES 2026-10-06) */
        Row() {
          Text(this.L($r('app.string.sec_stats')) + ' (Pro)')
            .fontSize(17).fontWeight(FontWeight.Medium).fontColor(this.txtPri())
          Blank()
          Image($r('app.media.ic_settings'))
            .width(18).height(18).fillColor(this.txtMid())
            .onClick(() => {
              this.confirmClearStats();
            })
        }
        .width('94%')
        .padding({ top: 14, bottom: 8 })
        /* 五框对齐（用户要求，对齐安卓 fragment_dashboard.xml）：三列等宽 ->
         * [书籍总数][已读书籍][总阅读时间]
         * [今日阅读][阅读速度][  (占两行)  ]
         * 右框高度 = 96 x 2 + 10 间距 = 202。 */
        Row({ space: 10 }) {
          Column({ space: 10 }) {
            this.statCard(0, 96)
            this.statCard(3, 96)
          }
          .layoutWeight(1)
          Column({ space: 10 }) {
            this.statCard(1, 96)
            this.statCard(4, 96)
          }
          .layoutWeight(1)
          Column() {
            this.statCard(2, 202)
          }
          .layoutWeight(1)
        }
        .width('94%')
        .alignItems(VerticalAlign.Top)

        /* 我的文件: quick circles for every configured source (Android
           buildFileSources: WebDAV/SMB/SFTP servers + library folders;
           the whole section hides when nothing is configured) */
        if (this.homeSources().length > 0) {
          this.sectionHeader(this.L($r('app.string.tab_my_files')), 2)
          Scroll() {
            Row({ space: 20 }) {
              ForEach(this.homeSources(), (s: HomeSource) => {
                this.shortcutCircle(s.icon, s.color, s.label, 2)
              }, (s: HomeSource) => s.kind + '_' + s.label)
            }
            .padding({ left: 12, right: 12, top: 4, bottom: 6 })
            .constraintSize({ minWidth: '100%' })
          }
          .scrollable(ScrollDirection.Horizontal)
          .width('100%')
        }

        /* 网上书库: OPDS circles (persisted server list, first 2) */
        this.sectionHeader(this.L($r('app.string.sec_online')), 2)
        Row({ space: 20 }) {
          ForEach(this.opdsServers.slice(0, 2), (s: OpdsServer) => {
            Column({ space: 6 }) {
              Column() {
                Image($r('app.media.ic_globe'))
                  .width(28).height(28).fillColor(Color.White)
              }
              .width(64).height(64)
              .justifyContent(FlexAlign.Center)
              .backgroundColor(this.thm())
              .borderRadius(32)
              Text(s.name.length > 10 ? s.name.substring(0, 10) + '\u2026' : s.name)
                .fontSize(12).fontColor(this.txtMid()).maxLines(1)
            }
            .onClick(() => {
              this.activeOverlay = 2;
            })
          }, (s: OpdsServer) => s.url)
        }
        .width('94%')
        .padding({ top: 4, bottom: 24 })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.inputBg())
    .scrollBar(BarState.Off)
  }

  /** 0.9.50: current view icon for the 视图 button (Android sets
   * onGridList.setImageResource to the selected mode's icon). */
  viewIcon(): Resource {
    if (this.libGroupBy === 1) {
      return $r('app.media.ic_view_author');
    }
    if (this.libGroupBy === 2) {
      return $r('app.media.ic_view_series');
    }
    if (this.libGroupBy === 3) {
      return $r('app.media.ic_view_genre');
    }
    if (this.libGroupBy === 4) {
      return $r('app.media.ic_view_keywords');
    }
    if (this.libGroupBy === 5) {
      return $r('app.media.ic_view_language');
    }
    if (this.libGroupBy === 6) {
      return $r('app.media.ic_view_publisher');
    }
    if (this.libGroupBy === 7) {
      return $r('app.media.ic_view_pubdate');
    }
    return this.libViewMode === 0 ? $r('app.media.ic_view_list')
      : this.libViewMode === 1 ? $r('app.media.ic_view_compact')
        : this.libViewMode === 2 ? $r('app.media.ic_view_grid')
          : this.libViewMode === 3 ? $r('app.media.ic_view_cover')
            : $r('app.media.ic_view_shelf');
  }

  /* view-menu id (>=5) -> libGroupBy value; 0..4 = layout modes */
  viewMenuGroup(id: number): number {
    return id === 5 ? 1 : id === 6 ? 3 : id === 7 ? 2 : id === 8 ? 4
      : id === 9 ? 5 : id === 10 ? 4 : id === 11 ? 6 : 7;
  }

  viewMenuSelected(id: number): boolean {
    if (id <= 4) {
      return this.libGroupBy === 0 && this.libViewMode === id;
    }
    /* 标签(10) shares the tags group with 关键词(8); highlight 关键词 only */
    return id !== 10 && this.libGroupBy === this.viewMenuGroup(id);
  }

  applySort(id: number): void {
    this.libSortMode = id;
    this.showSortMenu = false;
  }

  applyViewMenu(id: number): void {
    if (id <= 4) {
      this.libViewMode = id;
      this.libGroupBy = 0;
    } else {
      this.libGroupBy = this.viewMenuGroup(id);
      /* Android clears the search box when switching to a grouping mode */
      this.libQuery = '';
    }
    this.showViewMenu = false;
  }

  /* folder part of a book path (Android PATH sort/group key) */
  folderOf(p: string): string {
    const s: string = p.indexOf('file://') === 0 ? p.substring(7) : p;
    const i: number = s.lastIndexOf('/');
    return i > 0 ? s.substring(0, i) : '/';
  }

  /* file size for the 文件大小 sort (cached; remote/missing = 0) */
  fileSizeOf(p: string): number {
    if (this.sizeCache.has(p)) {
      return this.sizeCache.get(p)!;
    }
    let sz: number = 0;
    try {
      if (p.indexOf('remote://') !== 0) {
        const st: fs.Stat = fs.statSync(p);
        sz = st.size;
      }
    } catch (err) {
      sz = 0;
    }
    this.sizeCache.set(p, sz);
    return sz;
  }

  /** 0.9.50: 书架排序弹单 (Android sortByPopup: plain text list, SORT_BY order). */
  @Builder
  buildSortMenuDialog() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showSortMenu = false;
        })
      Column({ space: 2 }) {
        ForEach(SORT_IDS, (id: number) => {
          Row({ space: 8 }) {
            Text(SORT_LABELS[id])
              .fontSize(14).fontColor(this.libSortMode === id ? this.thm() : this.txtPri())
              .layoutWeight(1)
            if (this.libSortMode === id) {
              Image($r('app.media.ic_check'))
                .width(16).height(16).fillColor(this.thm())
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .borderRadius(6)
          .onClick(() => {
            this.applySort(id);
          })
        }, (id: number) => `sortm_${id}`)
      }
      .width(200)
      .padding(8)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
      .shadow({ radius: 6, color: '#33000000', offsetX: 0, offsetY: 2 })
      .margin({ top: 100, right: 12 })
    }
    .width('100%').height('100%')
  }

  /** 0.9.50: 书架视图弹单 (Android popupMenu: icon + label rows, 13 modes). */
  @Builder
  buildViewMenuDialog() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showViewMenu = false;
        })
      Column({ space: 2 }) {
        ForEach(VIEW_IDS, (id: number) => {
          Row({ space: 10 }) {
            Image(VIEW_MENU_ICONS[id])
              .width(18).height(18)
              .fillColor(this.viewMenuSelected(id) ? this.thm() : this.txtMid())
            Text(VIEW_MENU_LABELS[id])
              .fontSize(14).fontColor(this.viewMenuSelected(id) ? this.thm() : this.txtPri())
              .layoutWeight(1)
            if (this.viewMenuSelected(id)) {
              Image($r('app.media.ic_check'))
                .width(16).height(16).fillColor(this.thm())
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(6)
          .onClick(() => {
            this.applyViewMenu(id);
          })
        }, (id: number) => `viewm_${id}`)
      }
      .width(220)
      .padding(8)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
      .shadow({ radius: 6, color: '#33000000', offsetX: 0, offsetY: 2 })
      .margin({ top: 100, right: 12 })
    }
    .width('100%').height('100%')
  }

  /** 0.9.51: open the multi-doc search dialog (default path = storage root). */
  private openMultySearch(): void {
    if (this.msPath.length === 0) {
      this.msPath = this.resolveFolderPath(this.settings.rootFolder);
      if (this.msPath.length === 0) {
        this.msPath = getContext(this).filesDir;
      }
    }
    this.showMultySearch = true;
  }

  /** 0.9.51: run the multi-doc search — folder walk (sub-folders optional) or
   *  the whole library, per-file first-match results (Android MultyDocSearch). */
  private async runMultySearch(): Promise<void> {
    const q: string = this.msText.trim();
    if (q.length === 0) {
      promptAction.showToast({ message: this.L($r('app.string.ms_bad_value')) });
      return;
    }
    if (this.msBusy) {
      return;
    }
    this.msBusy = true;
    this.msCancel = false;
    this.msResults = [];
    let books: RecentBook[] = [];
    if (this.msInLib) {
      books = this.getLibraryBooks();
    } else {
      const ctx = getContext(this);
      const root: string = this.msPath.length > 0 ? this.msPath : this.resolveFolderPath(this.settings.rootFolder);
      const hits: ScanHit[] = scanFolderBooks(ctx, root, this.msSub ? 3 : 0,
        parseScanFormats(this.settings.scanFormats), this.settings.skipNoMediaFolders);
      for (let i = 0; i < hits.length; i++) {
        const b: RecentBook = {
          path: hits[i].path,
          title: hits[i].name,
          page: 0,
          totalPages: 0,
          lastRead: '',
          star: false,
          coverPath: '',
          author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        books.push(b);
      }
    }
    this.msProgress = '0/' + books.length;
    const found: LibSearchHit[] = await searchLibraryText(books, q, (done: number, total: number) => {
      let cur: string = '';
      if (done < books.length) {
        cur = books[done].title;
      }
      this.msProgress = done < total ? '[' + (done + 1) + '/' + total + '] ' + cur : done + '/' + total;
      return !this.msCancel;
    });
    /* Android lists one line per file with the first matching page */
    const seen: Record<string, boolean> = {};
    const per: LibSearchHit[] = [];
    for (let i = 0; i < found.length; i++) {
      if (!seen[found[i].path]) {
        seen[found[i].path] = true;
        per.push(found[i]);
      }
    }
    this.msResults = per;
    if (per.length > 0) {
      this.msProgress = '';
    }
    this.msBusy = false;
    tlog('multy_search_done', 'hits=' + found.length + ' files=' + per.length);
  }

  /** 0.9.51: 多文档搜索 dialog (dialog_multy_search.xml parity). */
  @Builder
  buildMultySearchDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.msCancel = true;
          this.showMultySearch = false;
        })
      Column({ space: 10 }) {
        Text(this.L($r('app.string.browse_search_docs')))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        if (!this.msInLib) {
          Row({ space: 8 }) {
            Text(this.msPath.length > 0 ? this.msPath : '/')
              .fontSize(12).fontColor(this.txtFaint()).maxLines(1)
              .layoutWeight(1)
            Button($r('app.string.libsort_folder'))
              .fontSize(13).height(32).backgroundColor(this.chipBg()).fontColor(this.txtPri())
              .onClick(() => {
                this.openDirPick('multySearch');
              })
          }
          .width('100%')
          Row({ space: 8 }) {
            Checkbox({ name: 'msSub' })
              .select(this.msSub).selectedColor(this.thm())
              .onChange((v: boolean) => {
                this.msSub = v;
              })
            Text(this.L($r('app.string.ms_subfolders')))
              .fontSize(14).fontColor(this.txtPri())
          }
          .width('100%')
        }
        Row({ space: 8 }) {
          Checkbox({ name: 'msInLib' })
            .select(this.msInLib).selectedColor(this.thm())
            .onChange((v: boolean) => {
              this.msInLib = v;
            })
          Text(this.L($r('app.string.ms_inlib')))
            .fontSize(14).fontColor(this.txtPri())
        }
        .width('100%')
        Row({ space: 8 }) {
          TextInput({ placeholder: this.L($r('app.string.sel_text')), text: this.msText })
            .fontSize(14).height(36).layoutWeight(1)
            .backgroundColor(this.inputBg())
            .onChange((v: string) => {
              this.msText = v;
            })
          Button(this.L($r('app.string.common_search')))
            .fontSize(13).height(36).backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.runMultySearch();
            })
          Button(this.L($r('app.string.ms_stop')))
            .fontSize(13).height(36).backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.msCancel = true;
            })
        }
        .width('100%')
        if (this.msProgress.length > 0) {
          Text(this.msProgress)
            .fontSize(11).fontColor(this.txtFaint())
            .width('100%').maxLines(1)
        }
        if (this.msResults.length > 0) {
          List({ space: 2 }) {
            ForEach(this.msResults, (h: LibSearchHit) => {
              ListItem() {
                Text(h.title + ' [' + (h.page + 1) + ']')
                  .fontSize(13).fontColor(this.thm())
                  .maxLines(1)
                  .width('100%')
                  .padding({ left: 4, right: 4, top: 6, bottom: 6 })
                  .onClick(() => {
                    this.msCancel = true;
                    this.showMultySearch = false;
                    this.openLibHit(h);
                  })
              }
            }, (h: LibSearchHit) => h.path + '_' + h.page)
          }
          .width('100%')
          .height(180)
        }
        Row() {
          Blank()
          Text(this.L($r('app.string.common_close')))
            .fontSize(15).fontColor('#00897B')
            .padding({ left: 16, top: 6, bottom: 2 })
            .onClick(() => {
              this.msCancel = true;
              this.showMultySearch = false;
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(16)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /** 阅读统计 chart dialog (Android hr02): range tabs + bar chart + 更多. */
  @Builder
  buildStatsChartDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showStatsChart = false;
        })
      Column({ space: 14 }) {
        Row({ space: 28 }) {
          ForEach([$r('app.string.range_week'), $r('app.string.range_month'), $r('app.string.range_year')], (label: string, idx: number) => {
            Column({ space: 4 }) {
              Text(label)
                .fontSize(15)
                .fontColor(this.chartRange === idx ? this.thm() : this.txtMid())
              Divider()
                .width(label.length * 15 + 8)
                .strokeWidth(2)
                .color(this.chartRange === idx ? this.thm() : Color.Transparent)
            }
            .onClick(() => {
              this.chartRange = idx;
              this.updateChartData();
            })
          }, (label: string, idx: number) => `rng_${idx}`)
        }
        .width('100%')
        this.buildBarChart()
        Row() {
          Blank()
          Text($r('app.string.common_confirm'))
            .fontSize(16).fontColor('#00897B')
            .padding({ left: 20, top: 6, bottom: 2 })
            .onClick(() => {
              this.showStatsChart = false;
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(16)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /** Cover thumbnail used in dashboard carousels. */
  @Builder
  coverThumb(book: RecentBook) {
    Column({ space: 4 }) {
      if (book.coverPath.length > 0) {
        Image(book.coverPath)
          .width(72).height(96).borderRadius(4).objectFit(ImageFit.Cover).backgroundColor(this.divColor())
      } else {
        Column() {
          Text('\u{1F4C4}').fontSize(30)
        }
        .width(72).height(96)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.inputBg()).borderRadius(4)
      }
      Text(book.title.length > 8 ? book.title.substring(0, 8) + '\u2026' : book.title)
        .fontSize(10).fontColor(this.txtSec()).maxLines(1)
    }
    .onClick(() => {
      this.openBook(book);
    })
  }

  /** Library tab (Android SearchFragment2): search + status chips + sort + 5 views + batch select. */
  @Builder
  buildLibraryTab() {
    Column() {
      /* search + tools row (Android hr04: white search box on brand blue + sort/refresh/view) */
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Row({ space: 6 }) {
            Image($r('app.media.ic_search'))
              .width(18).height(18).fillColor(this.txtFaint())
            TextInput({ placeholder: $r('app.string.common_search'), text: this.libQuery })
              .fontSize(14).height(38).layoutWeight(1)
              .backgroundColor(Color.Transparent)
              .padding(0)
              .id('lib_search_input')
              .onChange((v: string) => {
                this.libQuery = v;
              })
            if (this.selMode) {
              Button($r('app.string.common_cancel')).fontSize(12).height(28).backgroundColor(this.thm()).fontColor(Color.White)
                .onClick(() => {
                  this.exitSel();
                })
            } else {
              Text('' + this.getLibraryBooks().length)
                .fontSize(14).fontColor(this.thm())
            }
          }
          .layoutWeight(1).height(38)
          .backgroundColor(this.cardBg())
          .borderRadius(3)
          .padding({ left: 8, right: 8 })

          /* 0.9.50: Android 书架 toolbar (fragment_search2.xml secondTopPanel):
           * three labeled groups 排序(icon+direction chevron) / 添加(scan) / 视图(menu) */
          Column({ space: 1 }) {
            Row({ space: 2 }) {
              Image($r('app.media.ic_sort_amount'))
                .width(22).height(22).fillColor(Color.White)
              Image(this.libSortAsc ? $r('app.media.ic_chevron_up') : $r('app.media.ic_chevron_down'))
                .width(16).height(16).fillColor(Color.White)
                .onClick(() => {
                  this.libSortAsc = !this.libSortAsc;
                })
            }
            Text($r('app.string.label_sort')).fontSize(9).fontColor(Color.White)
          }
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.showSortMenu = true;
          })

          Divider().vertical(true).height(40).color('#54FFFFFF').margin({ left: 4, right: 4 })

          Column({ space: 1 }) {
            Image($r('app.media.ic_add_thick'))
              .width(22).height(22).fillColor(Color.White)
            Text($r('app.string.label_add')).fontSize(9).fontColor(Color.White)
          }
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.runDeviceScan();
          })

          Divider().vertical(true).height(40).color('#54FFFFFF').margin({ left: 4, right: 4 })

          Column({ space: 1 }) {
            Image(this.viewIcon())
              .width(22).height(22).fillColor(Color.White)
            Text($r('app.string.label_view')).fontSize(9).fontColor(Color.White)
          }
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.showViewMenu = true;
          })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 6, bottom: 8 })
      .backgroundColor(this.thm())

      /* status chips: 全部 / 未读 / 在读 / 已读 (Android readingStatusChips
       * parity; 0.9.54 dropped the 全文 chip — the Android shelf has only
       * these four; white chip + blue border, selected = blue bg) */
      Scroll() {
        Row({ space: 8 }) {
          ForEach([$r('app.string.chip_all'), $r('app.string.chip_unread'), $r('app.string.chip_reading'), $r('app.string.chip_finished')], (label: string, idx: number) => {
            Text(label)
              .fontSize(13)
              .fontColor(this.libStatusFilter === idx - 1 ? Color.White : this.thm())
              .height(28)
              .padding({ left: 14, right: 14 })
              .borderRadius(3)
              .backgroundColor(this.libStatusFilter === idx - 1 ? this.thm() : this.chipBg())
              .border({ width: 1, color: this.libStatusFilter === idx - 1 ? this.thm() : '#9FA8DA' })
              .onClick(() => {
                this.libStatusFilter = this.libStatusFilter === idx - 1 ? -1 : idx - 1;
              })
          }, (label: string, idx: number) => `chip_${idx}`)
        }
        .padding({ left: 12, right: 12 })
        .constraintSize({ minWidth: '100%' })
      }
      .scrollable(ScrollDirection.Horizontal)
      .width('94%').margin({ top: 8 })

      /* Round 6: missing-files cleanup banner */
      if (this.missingCount > 0) {
        Text(`\u26A0 ${this.missingCount} \u672C\u4E66\u6587\u4EF6\u5DF2\u4E22\u5931\uFF0C\u70B9\u51FB\u6E05\u7406\u4E66\u5E93\u8BB0\u5F55`)
          .fontSize(12).fontColor('#b71c1c')
          .height(30).padding({ left: 12, right: 12 }).margin({ top: 6 })
          .borderRadius(3).backgroundColor('#ffcdd2')
          .onClick(() => {
            this.cleanupMissing();
          })
      }

      /* batch selection bar (0.9.77 A4: + tags / delete / cancel) */
      if (this.selMode) {
        Scroll() {
          Row({ space: 6 }) {
            Text(this.selSet.length + ' \u9879\u5DF2\u9009').fontSize(12).fontColor(this.thm())
            Button($r('app.string.lib_select_all')).fontSize(11).height(26).backgroundColor(this.thm()).fontColor(Color.White)
              .onClick(() => {
                this.selectAll();
              })
            Button($r('app.string.chip_finished')).fontSize(11).height(26).backgroundColor(this.chipBg()).fontColor(this.txtPri())
              .onClick(() => {
                this.batchMarkStatus(2);
              })
            Button($r('app.string.chip_unread')).fontSize(11).height(26).backgroundColor(this.chipBg()).fontColor(this.txtPri())
              .onClick(() => {
                this.batchMarkStatus(0);
              })
            Button($r('app.string.chip_reading')).fontSize(11).height(26).backgroundColor(this.chipBg()).fontColor(this.txtPri())
              .onClick(() => {
                this.batchMarkStatus(1);
              })
            Button($r('app.string.pl_batch_add')).fontSize(11).height(26).backgroundColor(this.chipBg()).fontColor(this.txtPri())
              .id('lib_batch_playlist')
              .onClick(() => {
                this.batchAddToPlaylist();
              })
            Button($r('app.string.lib_batch_tag')).fontSize(11).height(26).backgroundColor(this.chipBg()).fontColor(this.txtPri())
              .id('lib_batch_tag')
              .onClick(() => {
                this.openBatchTagEditor();
              })
            Button($r('app.string.common_delete')).fontSize(11).height(26).backgroundColor('#ffcdd2').fontColor('#b71c1c')
              .id('lib_batch_delete')
              .onClick(() => {
                if (this.selSet.length > 0) {
                  this.showBatchDelete = true;
                }
              })
            Button($r('app.string.common_cancel')).fontSize(11).height(26).backgroundColor(this.chipBg()).fontColor(this.txtFaint())
              .onClick(() => this.exitSel())
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .width('94%').margin({ top: 6 })
      }

      /* content by view mode */
      if (this.getLibraryBooks().length === 0) {
        Text($r('app.string.lib_empty_import'))
          .fontSize(13).fontColor(this.txtFaint()).margin({ top: 60 })
      } else if (this.libGroupBy > 0 || this.libSortMode === 0 || this.libSortMode === 6 || this.libSortMode === 9) {
        /* grouped view: view-menu modes (author/series/genre/tags/...) or the
         * Android header-sorts 文件夹/丛书/格式 (empty groups impossible here —
         * the branch above handles the empty list) */
        Scroll() {
          Column({ space: 0 }) {
            ForEach(this.getGroupedLibrary(), (group: [string, RecentBook[]]) => {
              Column() {
                Text(group[0] + ' (' + group[1].length + ')')
                  .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtSec())
                  .width('100%').padding({ left: 8, top: 10, bottom: 4 })
                  .textAlign(TextAlign.Start)
                ForEach(group[1], (book: RecentBook) => {
                  this.LibRow(book, false, false)
                  Divider().color(this.inputBg())
                }, (item: RecentBook) => `${item.path}_${item.page}_${item.status}_${item.star}`)
              }
              .width('100%')
            }, (g: [string, RecentBook[]]) => g[0])
          }
          .width('100%').padding({ left: 8, right: 8, top: 4 })
        }
        .layoutWeight(1).width('100%')
      } else if (this.libViewMode <= 1) {
        /* list / compact */
        Scroll() {
          Column({ space: 0 }) {
            ForEach(this.getLibraryBooks(), (book: RecentBook) => {
              this.LibRow(book, this.libViewMode === 1, false)
              Divider().color(this.inputBg())
            }, (item: RecentBook) => `${item.path}_${item.page}_${item.status}_${item.star}`)
          }
          .width('100%').padding({ left: 8, right: 8, top: 4 })
        }
        .layoutWeight(1).width('100%')
      } else {
        /* grid / cover / bookshelf (wood shelf background, Android hr04) */
        Scroll() {
          Stack({ alignContent: Alignment.TopStart }) {
            Image($r('app.media.bg_wood'))
              .width('100%').height('100%')
              .objectFit(ImageFit.Cover)
            Column() {
              Grid() {
                ForEach(this.getLibraryBooks(), (book: RecentBook) => {
                  GridItem() {
                    this.LibGridCell(book, this.libViewMode === 2)
                  }
                }, (item: RecentBook) => `${item.path}_${item.page}_${item.status}_${item.star}`)
              }
              .columnsTemplate(this.coverColsTemplate())
              .columnsGap(8).rowsGap(14)
              .width('94%')
              .padding({ top: 4 })
            }
            .width('100%')
            .padding({ top: 4, bottom: 16 })
          }
          .width('100%')
        }
        .layoutWeight(1).width('100%')
      }
    }
    .width('100%')
    .height('100%')
  }

  /** Filtered + sorted library list (search / star / status + sort). */
  getLibraryBooks(): RecentBook[] {
    const list: RecentBook[] = [];
    const q: string = this.libQuery.trim().toLowerCase();
    /* 2026-09-18: scanned remote books render inside the library
       (Android RemoteScanner parity); recent entries win on path clash. */
    const base: RecentBook[] = this.recentBooks.slice();
    for (let r = 0; r < this.remoteBooks.length; r++) {
      const rec = this.remoteBooks[r];
      let dup = false;
      for (let i = 0; i < base.length; i++) {
        if (base[i].path === rec.uri) {
          dup = true;
          break;
        }
      }
      if (!dup) {
        const nb: RecentBook = {
          path: rec.uri,
          title: rec.title,
          page: 0,
          totalPages: 0,
          lastRead: rec.addedAt,
          star: false,
          coverPath: '',
          author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        base.push(nb);
      }
    }
    for (let i = 0; i < base.length; i++) {
      const b = base[i];
      if (this.libStarFilter && !b.star) {
        continue;
      }
      if (this.libStatusFilter >= 0 && b.status !== this.libStatusFilter) {
        continue;
      }
      if (this.activeTagFilter.length > 0 && !b.tags.includes(this.activeTagFilter)) {
        continue;
      }
      /* Round 6: hide fully-read books (pref hideReadBooks) */
      if (this.settings.hideReadBooks && b.status === 2) {
        continue;
      }
      if (q.length > 0) {
        const hay: string = (b.title + ' ' + b.author + ' ' + b.series + ' ' + b.tags.join(' ')).toLowerCase();
        if (hay.indexOf(q) < 0) {
          continue;
        }
      }
      list.push(b);
    }
    /* 0.9.50: Android SORT_BY order + direction chevron; ties fall back to
     * title. 文件夹/丛书/格式 also render grouped headers (Android parity). */
    const dir: number = this.libSortAsc ? 1 : -1;
    if (this.libSortMode === 0) {
      list.sort((a: RecentBook, b2: RecentBook) => {
        const fa: string = this.folderOf(a.path);
        const fb: string = this.folderOf(b2.path);
        if (fa !== fb) {
          return dir * fa.localeCompare(fb);
        }
        return a.title.localeCompare(b2.title);
      });
    } else if (this.libSortMode === 1 || this.libSortMode === 4) {
      /* 文件名 / 标题 */
      list.sort((a: RecentBook, b2: RecentBook) => dir * a.title.localeCompare(b2.title));
    } else if (this.libSortMode === 2) {
      /* 文件大小 (cached stat; remote/missing = 0) */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const sa: number = this.fileSizeOf(a.path);
        const sb: number = this.fileSizeOf(b2.path);
        if (sa !== sb) {
          return dir * (sa - sb);
        }
        return a.title.localeCompare(b2.title);
      });
    } else if (this.libSortMode === 3 || this.libSortMode === 13) {
      /* 时间 / 最近 */
      list.sort((a: RecentBook, b2: RecentBook) => dir * a.lastRead.localeCompare(b2.lastRead));
    } else if (this.libSortMode === 5) {
      /* 作者 */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const c: number = dir * a.author.localeCompare(b2.author);
        return c !== 0 ? c : a.title.localeCompare(b2.title);
      });
    } else if (this.libSortMode === 6 || this.libSortMode === 7) {
      /* 丛书 / 丛书编号 (series order not tracked on this platform) */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const c: number = dir * a.series.localeCompare(b2.series);
        return c !== 0 ? c : a.title.localeCompare(b2.title);
      });
    } else if (this.libSortMode === 8) {
      /* 页数 */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const c: number = dir * (a.totalPages - b2.totalPages);
        return c !== 0 ? c : a.title.localeCompare(b2.title);
      });
    } else if (this.libSortMode === 9) {
      /* 格式 -> aggregate groups (EPUB (12) headers) */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const fa: string = fileExtOf(a.path);
        const fb: string = fileExtOf(b2.path);
        if (fa !== fb) {
          return fa.localeCompare(fb);
        }
        return a.title.localeCompare(b2.title);
      });
    } else {
      /* 语言 / 出版时间 / 出版商: per-book metadata not tracked on this
       * platform — stable title order */
      list.sort((a: RecentBook, b2: RecentBook) => a.title.localeCompare(b2.title));
    }
    return list;
  }

  /** Grouped library: view-menu modes (1=作者 2=丛书 3=流派 4=关键词/标签
   * 5=语言 6=出版商 7=出版时间) or the header-sorts 文件夹/丛书/格式. */
  getGroupedLibrary(): [string, RecentBook[]][] {
    const groups: Map<string, RecentBook[]> = new Map();
    const filtered = this.getLibraryBooks();
    const noneLabel: string = this.L($r('app.string.tag_none'));
    for (let i = 0; i < filtered.length; i++) {
      const book = filtered[i];
      let keys: string[] = [];
      if (this.libGroupBy === 1) {
        keys = [book.author];
      } else if (this.libGroupBy === 2) {
        keys = [book.series];
      } else if (this.libGroupBy === 3) {
        keys = [book.genre];
      } else if (this.libGroupBy === 4) {
        /* 关键词/标签: a book appears under every one of its tags */
        keys = book.tags.length > 0 ? book.tags : [noneLabel];
      } else if (this.libGroupBy === 5 || this.libGroupBy === 6 || this.libGroupBy === 7) {
        /* 语言/出版商/出版时间: metadata not tracked on this platform yet */
        keys = [noneLabel];
      } else if (this.libSortMode === 0) {
        keys = [this.folderOf(book.path)];
      } else if (this.libSortMode === 6) {
        keys = [book.series];
      } else {
        const extKey: string = fileExtOf(book.path).toUpperCase();
        keys = [extKey.length > 0 ? extKey : '其它'];
      }
      for (let k = 0; k < keys.length; k++) {
        const label = keys[k].length > 0 ? keys[k] : noneLabel;
        if (groups.has(label)) {
          groups.get(label)!.push(book);
        } else {
          groups.set(label, [book]);
        }
      }
    }
    const result: [string, RecentBook[]][] = [];
    groups.forEach((val: RecentBook[], keyStr: string) => {
      result.push([keyStr, val]);
    });
    result.sort((x: [string, RecentBook[]], y: [string, RecentBook[]]) => x[0].localeCompare(y[0]));
    return result;
  }

  /** Round 6: grid columns template from the coverColumns pref (1..8). */
  coverColsTemplate(): string {
    const n: number = Math.max(1, Math.min(8, this.settings.coverColumns));
    let t: string = '';
    for (let i = 0; i < n; i++) {
      t = t + (i > 0 ? ' ' : '') + '1fr';
    }
    return t;
  }

  /** Round 6: apply the preferred screen orientation (auto/portrait/landscape). */
  applyOrientation(): void {
    window.getLastWindow(getContext(this)).then((win: window.Window) => {
      const o: number = this.settings.screenOrientation;
      const target = o === 1 ? window.Orientation.AUTO_ROTATION
        : o === 2 ? window.Orientation.LANDSCAPE
        : o === 3 ? window.Orientation.PORTRAIT
        : window.Orientation.UNSPECIFIED;
      win.setPreferredOrientation(target).then(() => {
        console.info(`[Index] Orientation set to ${o}`);
      }).catch((err: Error) => {
        console.error('[Index] setPreferredOrientation failed: ' + JSON.stringify(err));
      });
    }).catch((err: Error) => {
      console.error('[Index] getLastWindow failed: ' + JSON.stringify(err));
    });
  }

  statusLabel(s: number): string {
    return s === 0 ? this.L($r('app.string.chip_unread')) : s === 1 ? this.L($r('app.string.chip_reading')) : this.L($r('app.string.chip_finished'));
  }

  statusColor(s: number): string {
    return s === 0 ? this.txtFaint() : s === 1 ? '#2a7' : '#3949AB';
  }

  toggleSelect(path: string): void {
    const idx: number = this.selSet.indexOf(path);
    if (idx >= 0) {
      this.selSet.splice(idx, 1);
    } else {
      this.selSet.push(path);
    }
  }

  selectAll(): void {
    const books: RecentBook[] = this.getLibraryBooks();
    const all: string[] = [];
    for (let i = 0; i < books.length; i++) {
      all.push(books[i].path);
    }
    this.selSet = all;
  }

  exitSel(): void {
    this.selMode = false;
    this.selSet = [];
  }

  /** Batch-mark selected books with a reading status (0/1/2). */
  /** B7: add every selected book to an existing/new playlist. */
  private batchAddToPlaylist(): void {
    if (this.selSet.length === 0) {
      return;
    }
    this.plBatchPaths = this.selSet.slice();
    this.plAddPath = '';
    this.plPickName = '';
    this.refreshPlList();
    this.showPlPick = true;
  }

  /** B7: add one or many paths to a playlist; returns the added count. */
  private addPathsToPlaylist(name: string): number {
    const paths: string[] = this.plBatchPaths.length > 0 ? this.plBatchPaths : [this.plAddPath];
    let ok: number = 0;
    for (let i = 0; i < paths.length; i++) {
      if (addToPlaylist(getContext(this), name, paths[i])) {
        ok++;
      }
    }
    this.plBatchPaths = [];
    return ok;
  }

  async batchMarkStatus(status: number): Promise<void> {
    if (this.selSet.length === 0) {
      return;
    }
    await setBooksStatus(getContext(this), this.selSet, status);
    /* 0.9.47: keep app-BookStates.json in step (android saveOwn parity);
     * remote:// entries are skipped (no shelf record to mark) */
    const books: RecentBook[] = this.getLibraryBooks();
    for (let i = 0; i < this.selSet.length; i++) {
      const p = this.selSet[i];
      if (p.startsWith('remote://')) {
        continue;
      }
      let fn = p.substring(p.lastIndexOf('/') + 1);
      for (let j = 0; j < books.length; j++) {
        if (books[j].path === p && books[j].title.length > 0) {
          fn = books[j].title;
          break;
        }
      }
      await syncBookStateMark(getContext(this), fn, status === 1);
    }
    this.syncRunNow();
    await this.loadLibrary();
    this.exitSel();
  }

  /* ---- 0.9.77 A4: batch delete / batch tag ---- */
  private openBatchTagEditor(): void {
    if (this.selSet.length === 0) {
      return;
    }
    this.batchTagSel = [];
    this.batchTagInput = '';
    this.showBatchTag = true;
  }

  private toggleBatchTag(t: string): void {
    this.batchTagSel = this.batchTagSel.includes(t)
      ? this.batchTagSel.filter((x: string): boolean => x !== t)
      : this.batchTagSel.concat([t]);
  }

  private addBatchTagInput(): void {
    const name: string = this.batchTagInput.trim();
    if (name.length === 0) {
      return;
    }
    this.batchTagInput = '';
    if (!this.batchTagSel.includes(name)) {
      this.batchTagSel = this.batchTagSel.concat([name]);
    }
  }

  /** A4: delete every selected book (file + record + orphan bookmarks; remote
   *  entries drop the record only, single-book parity). */
  async confirmBatchDelete(): Promise<void> {
    const paths: string[] = this.selSet.slice();
    if (paths.length === 0) {
      this.showBatchDelete = false;
      return;
    }
    let filesDeleted: number = 0;
    let filesFailed: number = 0;
    for (let i = 0; i < paths.length; i++) {
      const p: string = paths[i];
      if (p.startsWith('remote://')) {
        await removeRemoteBook(getContext(this), p);
        continue;
      }
      try {
        fs.unlinkSync(p);
        filesDeleted++;
        console.info(`[Index] Batch deleted file: ${p}`);
      } catch (e) {
        filesFailed++;
        console.error(`[Index] batch delete failed for ${p}`);
      }
    }
    const keep: RecentBook[] =
      this.recentBooks.filter((b: RecentBook): boolean => paths.indexOf(b.path) < 0);
    await replaceRecentBooks(getContext(this), keep);
    /* orphan bookmark cleanup (Android delete semantics) */
    try {
      const bms: Bookmark[] = await exportBookmarks(getContext(this));
      const bmKeep: Bookmark[] =
        bms.filter((b: Bookmark): boolean => paths.indexOf(b.path) < 0);
      if (bmKeep.length !== bms.length) {
        await replaceBookmarks(getContext(this), bmKeep);
      }
    } catch (e) { /* best effort */ }
    this.showBatchDelete = false;
    this.exitSel();
    await this.loadLibrary();
    this.loadRemoteBooks();
    this.syncRunNow();
    promptAction.showToast({
      message: this.L($r('app.string.batch_delete_done_fmt'))
        .replace('%1$d', String(paths.length))
        .replace('%2$d', String(filesDeleted))
        .replace('%3$d', String(filesFailed))
    });
    tlog('batch_delete', `n=${paths.length} del=${filesDeleted} fail=${filesFailed}`);
  }

  async confirmBatchTag(): Promise<void> {
    if (this.batchTagSel.length === 0 || this.selSet.length === 0) {
      return;
    }
    const n: number = this.selSet.length;
    const tags: number = this.batchTagSel.length;
    await addTagsToBooks(getContext(this), this.selSet, this.batchTagSel);
    this.allTags = await getTagList(getContext(this));
    this.showBatchTag = false;
    this.exitSel();
    await this.loadLibrary();
    this.syncRunNow();
    promptAction.showToast({
      message: this.L($r('app.string.batch_tag_done_fmt'))
        .replace('%1$d', String(n))
        .replace('%2$d', String(tags))
    });
    tlog('batch_tag', `n=${n} tags=${tags}`);
  }

  /** Library list / compact row with selection + progress + star.
   *  0.9.70: withRemove renders the recent-page trailing group ✕ ☆ ⋮
   *  (Android RecentFragment2 row; ✕ hides the book from the recent list). */
  @Builder
  LibRow(book: RecentBook, compact: boolean, withRemove: boolean) {
    Row() {
      if (this.selMode) {
        Text(this.selSet.indexOf(book.path) >= 0 ? '\u2611' : '\u2610')
          .fontSize(20).fontColor(this.thm()).width(28).textAlign(TextAlign.Center)
      }
      if (book.coverPath.length > 0) {
        Image(book.coverPath)
          .width(compact ? 40 : 52).height(compact ? 54 : 70)
          .objectFit(ImageFit.Cover).borderRadius(4).backgroundColor(this.divColor())
      } else {
        Column() {
          /* 2026-09-18: scanned remote books show the protocol icon */
          if (book.path.startsWith('remote://')) {
            Image(this.remoteProtoIcon(book.path))
              .width(compact ? 18 : 24).height(compact ? 18 : 24)
              .fillColor(this.thm())
          } else {
            Text('\u{1F4C4}').fontSize(compact ? 20 : 26)
          }
        }
        .width(compact ? 40 : 52).height(compact ? 54 : 70)
        .justifyContent(FlexAlign.Center).backgroundColor(this.inputBg()).borderRadius(4)
      }
      Column({ space: 2 }) {
        Text(book.title.length > 24 ? book.title.substring(0, 24) + '\u2026' : book.title)
          .fontSize(compact ? 12 : 13).fontColor(this.txtPri()).maxLines(1)
        if (!compact && book.author.length > 0) {
          Text(this.fmtAuthor(book.author)).fontSize(11).fontColor(this.txtHint()).maxLines(1)
        }
        Row({ space: 8 }) {
          Text(this.statusLabel(book.status)).fontSize(10).fontColor(this.statusColor(book.status))
          Text(book.totalPages > 0 ? 'p' + (book.page + 1) + '/' + book.totalPages : '')
            .fontSize(10).fontColor(Color.Gray)
        }
        if (book.totalPages > 0) {
          Progress({ value: Math.min(book.page + 1, book.totalPages), total: book.totalPages, type: ProgressType.Linear })
            .width('100%').height(3).color(this.thm()).backgroundColor(this.chipBg())
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 8 })

      if (!this.selMode) {
        if (withRemove) {
          /* 0.9.70: recent page trailing ✕ ☆ ⋮ (Android RecentFragment2) */
          Text('\u2716')
            .fontSize(16).fontColor(this.txtFaint())
            .width(30).height(36).textAlign(TextAlign.Center)
            .id('recent_row_del')
            .onClick(() => {
              this.onRecentRemove(book);
            })
          Text(book.star ? '\u2605' : '\u2606')
            .fontSize(22).fontColor(book.star ? '#f5a623' : this.txtFaint())
            .onClick(() => {
              this.onToggleStar(book);
            })
          Column() {
            Image($r('app.media.ic_more_vert')).width(20).height(20).fillColor(this.txtHint())
          }
          .width(32).height(36).justifyContent(FlexAlign.Center)
          .margin({ left: 2 })
          .onClick(() => {
            this.libMenuPath = book.path;
            console.info(`[Index] Book menu: ${book.title}`);
          })
        } else {
          Column() {
            Image($r('app.media.ic_more_vert')).width(20).height(20).fillColor(this.txtHint())
          }
          .width(32).height(36).justifyContent(FlexAlign.Center)
          .margin({ right: 4 })
          .onClick(() => {
            this.libMenuPath = book.path;
            console.info(`[Index] Book menu: ${book.title}`);
          })
          Text(book.star ? '\u2605' : '\u2606')
            .fontSize(22).fontColor(book.star ? '#f5a623' : this.txtFaint())
            .onClick(() => {
              this.onToggleStar(book);
            })
        }
      }
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
    .onClick(() => {
      if (this.selMode) {
        this.toggleSelect(book.path);
      } else {
        this.openBook(book);
      }
    })
    .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
      if (!this.selMode) {
        this.selMode = true;
        this.toggleSelect(book.path);
      }
    }))
  }

  /** Library grid / cover / bookshelf cell (Android hr04: cover + progress/star/more
   *  overlay). 0.9.70: showTitle is the caller's grid-vs-cover decision (grid
   *  shows the caption under the cell, cover does not). */
  @Builder
  LibGridCell(book: RecentBook, showTitle: boolean) {
    Column({ space: 4 }) {
      Stack({ alignContent: Alignment.Bottom }) {
        /* shelf plank under the book (Android ShelfBoardsDecoration: walnut
           board + lit/dark edges; negative margins bridge the column gap so
           boards run continuously across the row) */
        Column() {
          Column()
            .width('100%').height(2)
            .backgroundColor('#C29A6E')
          Column()
            .width('100%').layoutWeight(1)
            .linearGradient({ angle: 180, colors: [['#94745A', 0.0], ['#6b5140', 1.0]] })
          Column()
            .width('100%').height(3)
            .backgroundColor('#4A3018')
        }
        .width('100%').height(20)
        .margin({ left: -4, right: -4 })
        .shadow({ radius: 5, color: '#38000000', offsetX: 0, offsetY: -3 })
        .offset({ y: 9 })
        if (book.coverPath.length > 0 && this.settings.showBookCovers) {
          Image(book.coverPath)
            .width(this.settings.coverGridSize > 0 ? this.settings.coverGridSize : '100%')
            .aspectRatio(0.72)
            .objectFit(this.settings.cropCovers ? ImageFit.Cover : ImageFit.Contain)
            .backgroundColor(this.divColor())
            .border({ width: this.settings.coverBorderShadow ? 1 : 0, color: '#00000022' })
            .shadow(this.settings.coverEffect || this.settings.coverBorderShadow
              ? { radius: 6, color: '#66000000', offsetX: 0, offsetY: 3 }
              : { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 })
        } else {
          Column() {
            Text(book.title.length > 8 ? book.title.substring(0, 8) : book.title)
              .fontSize(14).fontColor('#fff').maxLines(3).textAlign(TextAlign.Center)
          }
          .width('100%').aspectRatio(0.72)
          .justifyContent(FlexAlign.Center).padding(6).backgroundColor(this.coverFallbackColor(book.title))
        }
        if (!this.selMode) {
          Row({ space: 4 }) {
            if (book.totalPages > 0) {
              Text('' + Math.floor((book.page + 1) * 100 / book.totalPages) + '%')
                .fontSize(10).fontColor(book.status === 2 ? '#7cb342' : '#ffffff')
                .backgroundColor('#66000000')
                .width(36).height(36).borderRadius(18).textAlign(TextAlign.Center)
            }
            Blank()
            Column() {
              Image(book.star ? $r('app.media.ic_star') : $r('app.media.ic_star_border'))
                .width(16).height(16).fillColor(Color.White)
            }
            .width(28).height(28).justifyContent(FlexAlign.Center)
            .backgroundColor('#66000000').borderRadius(14)
            .onClick(() => {
              this.onToggleStar(book);
            })
            Column() {
              Image($r('app.media.ic_more_vert'))
                .width(16).height(16).fillColor(Color.White)
            }
            .width(28).height(28).justifyContent(FlexAlign.Center)
            .backgroundColor('#66000000').borderRadius(14)
            .onClick(() => {
              this.libMenuPath = book.path;
              console.info(`[Index] Book menu: ${book.title}`);
            })
          }
          .width('100%')
          .padding({ left: 4, right: 4, bottom: 6 })
          .onClick(() => {
            /* swallow taps on the overlay row so the cover tap doesn't fire */
          })
        }
      }
      .width('100%')
      .onClick(() => {
        if (this.selMode) {
          this.toggleSelect(book.path);
        } else {
          this.openBook(book);
        }
      })
      .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
        if (!this.selMode) {
          this.selMode = true;
          this.toggleSelect(book.path);
        }
      }))
      if (showTitle) {
        Text(book.title.length > 10 ? book.title.substring(0, 10) + '\u2026' : book.title)
          .fontSize(11).fontColor(this.txtPri()).maxLines(1)
      }
    }
  }

  /** Manual sync run + AI profile merge (0.9.14). AI-sync failures never
   * fail the main progress/bookmark sync; the outcome goes to the log. */
  private runSyncWithAi(ctx: Context, cfg: SyncConfig): Promise<SyncLogEntry> {
    return runSync(ctx, cfg).then((entry: SyncLogEntry) => {
      syncAiProfiles(ctx, cfg).then((msg: string) => {
        console.info('[Sync] ' + msg);
      });
      return entry;
    });
  }

  /* ---- Phase 10: AI 大模型接入 (Android hr08) ---- */

  private saveAiDialog(): void {
    if (this.aiCfg.maxTokens <= 0) {
      this.aiCfg.maxTokens = 4096;
    }
    /* named-profile save: upsert under the selected name, make it active,
     * clear its tombstone and mirror the legacy blob (Android 0926 parity).
     * An unnamed filled form lands under the stable name "default". */
    let name = this.aiVendorName;
    if (name.length === 0 && (this.aiCfg.url.length > 0 || this.aiCfg.key.length > 0)) {
      name = 'default';
    }
    if (name.length === 0) {
      this.status = this.L($r('app.string.ai_saved'));
      this.showAiDialog = false;
      return;
    }
    const e: AiVendorEntry = {
      name: name, protocol: this.aiCfg.protocol, url: this.aiCfg.url, key: this.aiCfg.key,
      model: this.aiCfg.model, maxTokens: this.aiCfg.maxTokens, thinking: this.aiCfg.thinking
    };
    saveVendor(getContext(this), e).then(() => {
      this.status = this.L($r('app.string.ai_saved'));
      this.showAiDialog = false;
    }).catch((err: Error): void => {
      this.status = '保存失败：' + err.message;
    });
  }

  private refreshAiVendors(): void {
    listVendors(getContext(this)).then((v: AiVendorEntry[]) => {
      this.aiVendorEntries = v;
      const names: string[] = [];
      for (let i = 0; i < v.length; i++) {
        names.push(v[i].name);
      }
      this.aiVendorNames = names;
    });
    activeVendorName(getContext(this)).then((n: string) => {
      this.aiVendorName = n;
    });
  }

  private selectAiVendor(name: string): void {
    for (let i = 0; i < this.aiVendorEntries.length; i++) {
      const e = this.aiVendorEntries[i];
      if (e.name === name) {
        this.aiCfg.provider = e.name;
        this.aiCfg.protocol = e.protocol;
        this.aiCfg.url = e.url;
        this.aiCfg.key = e.key;
        this.aiCfg.model = e.model;
        this.aiCfg.maxTokens = e.maxTokens;
        this.aiCfg.thinking = e.thinking;
        this.aiVendorName = name;
        return;
      }
    }
  }

  private beginAddAiVendor(): void {
    this.aiNewName = '';
    this.aiSheet = 'name';
  }

  private confirmAddAiVendor(): void {
    const name = this.aiNewName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: $r('app.string.ai_profile_name_empty') });
      return;
    }
    /* clean sheet with the protocol's default endpoint (Android parity) */
    this.aiCfg.protocol = PROTOCOL_OPENAI;
    this.aiCfg.url = defaultUrl(PROTOCOL_OPENAI);
    this.aiCfg.key = '';
    this.aiCfg.model = '';
    this.aiCfg.maxTokens = 4096;
    this.aiCfg.thinking = false;
    this.aiCfg.provider = name;
    this.aiVendorName = name;
    this.aiSheet = '';
  }

  private removeAiVendor(): void {
    if (this.aiVendorName.length === 0) {
      return;
    }
    deleteVendor(getContext(this), this.aiVendorName).then(() => {
      /* clean sheet so a later save cannot re-persist the deleted values */
      this.aiCfg.protocol = PROTOCOL_OPENAI;
      this.aiCfg.url = defaultUrl(PROTOCOL_OPENAI);
      this.aiCfg.key = '';
      this.aiCfg.model = '';
      this.aiCfg.maxTokens = 4096;
      this.aiCfg.thinking = false;
      this.aiCfg.provider = '';
      this.aiVendorName = '';
      this.refreshAiVendors();
      this.status = this.L($r('app.string.ai_profile_deleted'));
    }).catch((err: Error): void => {
      this.status = '删除失败：' + err.message;
    });
  }

  private switchAiProtocol(p: string): void {
    const was = this.aiCfg.url;
    this.aiCfg.protocol = p;
    const d = defaultUrl(p);
    if (was.length === 0 || was === defaultUrl(PROTOCOL_OPENAI)
      || was === defaultUrl(PROTOCOL_ANTHROPIC) || was === defaultUrl(PROTOCOL_GOOGLE)) {
      this.aiCfg.url = d;
    }
  }

  private fetchAiModels(): void {
    if (this.aiBusy) {
      return;
    }
    this.aiBusy = true;
    this.aiModels = [];
    listModels(this.aiCfg, getContext(this)).then((ids: string[]) => {
      this.aiModels = ids;
      this.aiBusy = false;
      this.status = '\u83B7\u53D6\u5230 ' + ids.length + ' \u4E2A\u6A21\u578B';
    }).catch((e: Object) => {
      this.aiTestOut = '\u83B7\u53D6\u6A21\u578B\u5931\u8D25\uFF1A' + (e instanceof Error ? e.message : String(e));
      this.aiBusy = false;
    });
  }

  private aiTestSend(): void {
    if (this.aiBusy) {
      return;
    }
    this.aiBusy = true;
    this.aiTestOut = '';
    /* 0.9.57 review: android sends the test chat with the typed values and
     * persists only on 保存 — do the same so testing cannot write a
     * half-filled profile to disk (FN-17 asserts on the seeded config). */
    testChat(this.aiCfg, this.aiTestIn, getContext(this)).then((out: string) => {
      this.aiTestOut = lastTruncated ? out + '\n' + this.L($r('app.string.ai_reply_truncated')) : out;
      this.aiBusy = false;
    }).catch((e: Object) => {
      this.aiTestOut = '\u6D4B\u8BD5\u5931\u8D25\uFF1A' + (e instanceof Error ? e.message : String(e));
      this.aiBusy = false;
    });
  }

  /** hr08: AI 大模型接入 dialog (Android AiConfigDialog parity 0.9.57):
   *  协议 + 模型厂商 header links (vendor sheet: pick / delete / add with
   *  name prompt), hint-styled url/key/model inputs, key show/hide,
   *  获取模型 list, output budget, thinking checkbox, test + chat-send. */
  @Builder
  buildAiDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showAiDialog = false;
          this.aiSheet = '';
        })
      Column({ space: 8 }) {
        Row() {
          Text($r('app.string.ai_config_title'))
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
            .layoutWeight(1)
        }
        .width('100%')
        /* 0.9.58: Android title bar sits flush on the first row (3dip padding). */
        .margin({ bottom: -4 })

        /* 0.9.43 comment kept: the dialog grows with the model list and its
         * tail (test area, Close/Save) must stay pinned — middle scrolls. */
        Scroll() {
        Column({ space: 10 }) {

        /* 0.9.57: 协议 | 模型厂商 header (Android dialog_ai_config row 1) */
        Row({ space: 6 }) {
          Text($r('app.string.ai_protocol')).fontSize(14).fontColor(this.txtPri())
          Text(this.aiCfg.protocol === PROTOCOL_ANTHROPIC ? $r('app.string.ai_proto_anthropic')
            : (this.aiCfg.protocol === PROTOCOL_GOOGLE ? $r('app.string.ai_proto_google') : $r('app.string.ai_proto_openai')))
            .fontSize(14).fontColor(this.thm())
            .decoration({ type: TextDecorationType.Underline, color: this.thm() })
            .layoutWeight(1)
            .maxLines(1)
            .onClick(() => {
              this.aiSheet = this.aiSheet === 'proto' ? '' : 'proto';
            })
          Text($r('app.string.ai_provider')).fontSize(14).fontColor(this.txtPri()).margin({ left: 10 })
          Text(this.aiVendorName.length > 0 ? this.aiVendorName : $r('app.string.ai_profile_none'))
            .fontSize(14).fontColor(this.thm())
            .decoration({ type: TextDecorationType.Underline, color: this.thm() })
            .layoutWeight(1)
            .maxLines(1)
            .onClick(() => {
              this.aiSheet = this.aiSheet === 'vendor' ? '' : 'vendor';
            })
        }
        .width('100%')

        TextInput({ text: this.aiCfg.url, placeholder: $r('app.string.ai_config_url_hint') })
          .fontSize(13).height(38).width('100%')
          .backgroundColor(this.cardBg())
          .border({ width: 1, color: this.divColor() })
          .borderRadius(4)
          .onChange((v: string) => {
            this.aiCfg.url = v;
          })

        Row({ space: 8 }) {
          TextInput({ text: this.aiCfg.key, placeholder: $r('app.string.ai_config_key_hint') })
            .type(this.aiKeyVisible ? InputType.Normal : InputType.Password)
            .fontSize(13).height(38).layoutWeight(1)
            .backgroundColor(this.cardBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.aiCfg.key = v;
            })
          Text(this.aiKeyVisible ? $r('app.string.ai_key_hide') : $r('app.string.ai_key_show'))
            .fontSize(13).fontColor('#00897B')
            .onClick(() => {
              this.aiKeyVisible = !this.aiKeyVisible;
            })
        }
        .width('100%')

        Row({ space: 8 }) {
          TextInput({ text: this.aiCfg.model, placeholder: $r('app.string.ai_config_model_hint') })
            .fontSize(13).height(38).layoutWeight(1)
            .backgroundColor(this.cardBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.aiCfg.model = v;
            })
          Text($r('app.string.ai_list_models'))
            .fontSize(13).fontColor('#00897B')
            .onClick(() => {
              this.fetchAiModels();
            })
        }
        .width('100%')

        if (this.aiModels.length > 0) {
          Scroll() {
            Column() {
              ForEach(this.aiModels, (m: string) => {
                Text(m)
                  .fontSize(13).fontColor(this.txtPri())
                  .width('100%')
                  .padding({ top: 6, bottom: 6 })
                  .onClick(() => {
                    this.aiCfg.model = m;
                    this.aiModels = [];
                  })
              }, (m: string) => m)
            }
            .width('100%')
          }
          .width('100%')
          .height(110)
          .backgroundColor(this.inputBg())
          .borderRadius(4)
        }

        Row({ space: 8 }) {
          Text($r('app.string.ai_max_tokens')).fontSize(14).fontColor(this.txtPri())
          TextInput({ text: this.aiCfg.maxTokens + '' })
            .type(InputType.Number)
            .fontSize(13).height(38).layoutWeight(1)
            .backgroundColor(this.cardBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              /* 0.9.57 review: parseInt('') is 0 but garbage is NaN, which
               * slipped past the maxTokens<=0 save guard. */
              const n = parseInt(v.length > 0 ? v : '0');
              this.aiCfg.maxTokens = Number.isNaN(n) ? 0 : n;
            })
        }
        .width('100%')

        Row({ space: 8 }) {
          Checkbox({ name: 'aiThinking' })
            .select(this.aiCfg.thinking)
            .selectedColor(this.thm())
            .width(18).height(18)
            .onChange((v: boolean) => {
              this.aiCfg.thinking = v;
            })
          Text($r('app.string.ai_thinking')).fontSize(13).fontColor(this.txtPri())
        }
        .width('100%')

        Text($r('app.string.common_test_connection'))
          .fontSize(13).fontColor('#00897B')
          .width('100%')
          .onClick(() => {
            this.aiTestSend();
          })

        if (this.aiTestOut.length > 0 || this.aiBusy) {
          Text(this.aiBusy ? $r('app.string.ai_requesting') : this.aiTestOut)
            .fontSize(12).fontColor(this.aiTestOut.startsWith(this.L($r('app.string.common_test_failed'))) || this.aiTestOut.startsWith(this.L($r('app.string.ai_models_failed'))) ? '#d32f2f' : this.txtPri())
            .width('100%')
            .maxLines(6)
            .padding(8)
            .backgroundColor(this.inputBg())
            .borderRadius(4)
        }

        Row({ space: 8 }) {
          TextInput({ text: this.aiTestIn, placeholder: $r('app.string.ai_test_hint') })
            .fontSize(13).height(38).layoutWeight(1)
            .backgroundColor(this.cardBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.aiTestIn = v;
            })
          Text($r('app.string.aichat_send'))
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onClick(() => {
              this.aiTestSend();
            })
        }
        .width('100%')

        }
        .width('100%')
        }
        /* 0.9.58: no layoutWeight — the card must hug its content so the
         * Close/Save footer follows the send row (Android dialog parity). */
        .width('100%')
        .constraintSize({ maxHeight: 420 })
        .scrollBar(BarState.Auto)

        Row({ space: 12 }) {
          Blank()
          Button($r('app.string.common_close'))
            .fontSize(14).height(36)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.showAiDialog = false;
              this.aiSheet = '';
            })
          Button($r('app.string.common_save'))
            .fontSize(14).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.saveAiDialog();
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(14)
      .constraintSize({ maxHeight: '92%' })
      .backgroundColor(this.cardBg())
      .borderRadius(8)

      /* 0.9.57: nested popup sheets (Android PopupMenu parity) —
       * protocol picker / vendor picker / vendor-name prompt */
      if (this.aiSheet.length > 0) {
        Column()
          .width('100%').height('100%')
          .onClick(() => {
            this.aiSheet = '';
          })
        Column({ space: 2 }) {
          if (this.aiSheet === 'proto') {
            ForEach([PROTOCOL_OPENAI, PROTOCOL_ANTHROPIC, PROTOCOL_GOOGLE], (p: string) => {
              Text(p === PROTOCOL_OPENAI ? $r('app.string.ai_proto_openai')
                : (p === PROTOCOL_ANTHROPIC ? $r('app.string.ai_proto_anthropic') : $r('app.string.ai_proto_google')))
                .fontSize(14)
                .fontColor(this.aiCfg.protocol === p ? this.thm() : this.txtPri())
                .width('100%')
                .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                .onClick(() => {
                  this.switchAiProtocol(p);
                  this.aiSheet = '';
                })
            }, (p: string) => p)
          } else if (this.aiSheet === 'vendor') {
            ForEach(this.aiVendorNames, (n: string) => {
              Text(n)
                .fontSize(14)
                .fontColor(this.aiVendorName === n ? this.thm() : this.txtPri())
                .width('100%')
                .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                .onClick(() => {
                  this.selectAiVendor(n);
                  this.aiSheet = '';
                })
            }, (n: string) => n)
            Divider().color(this.divColor()).margin({ left: 8, right: 8 })
            Text($r('app.string.ai_profile_delete'))
              .fontSize(14).fontColor('#d32f2f')
              .width('100%')
              .padding({ left: 16, right: 16, top: 10, bottom: 10 })
              .onClick(() => {
                this.removeAiVendor();
                this.aiSheet = '';
              })
            Text($r('app.string.ai_profile_add'))
              .fontSize(14).fontColor('#00897B')
              .width('100%')
              .padding({ left: 16, right: 16, top: 10, bottom: 10 })
              .onClick(() => {
                this.beginAddAiVendor();
              })
          } else {
            Text($r('app.string.ai_profile_add'))
              .fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
              .width('100%')
              .padding({ left: 4, right: 4, top: 6, bottom: 6 })
            TextInput({ text: this.aiNewName, placeholder: $r('app.string.ai_profile_name_hint') })
              .fontSize(13).height(38).width('100%')
              .backgroundColor(this.inputBg())
              .border({ width: 1, color: this.divColor() })
              .borderRadius(4)
              .onChange((v: string) => {
                this.aiNewName = v;
              })
            Row({ space: 14 }) {
              Blank()
              Text($r('app.string.common_cancel'))
                .fontSize(14).fontColor(this.txtPri())
                .padding(6)
                .onClick(() => {
                  this.aiSheet = '';
                })
              Text($r('app.string.common_save'))
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.thm())
                .padding(6)
                .onClick(() => {
                  this.confirmAddAiVendor();
                })
            }
            .width('100%')
          }
        }
        .width('70%')
        .constraintSize({ maxHeight: '62%' })
        .backgroundColor(this.cardBg())
        .borderRadius(8)
        .padding({ top: 6, bottom: 6 })
      }
    }
    .width('100%').height('100%')
  }


  /** hr19+hr17: AI 问答: ask the model about the book, show + save as AI note. */
  private startAiIntro(): void {
    /* 0.9.69: Pro gate (Android AiTranslateDialog parity) */
    if (!isProUnlocked()) {
      promptAction.showToast({ message: $r('app.string.pro_toast_locked') });
      return;
    }
    const book = this.libMenuBook();
    if (book === undefined) {
      return;
    }
    if (!aiConfigReady(this.aiCfg)) {
      loadAiConfig(getContext(this)).then((c: AiConfig) => {
        this.aiCfg = c;
        if (!aiConfigReady(c)) {
          this.status = this.L($r('app.string.ai_not_configured'));
          this.refreshAiVendors();
          this.showAiDialog = true;
        } else {
          this.aiIntroRun(book);
        }
      });
      return;
    }
    this.aiIntroRun(book);
  }

  private aiIntroRun(book: RecentBook): void {
    this.libMenuPath = '';
    this.aiIntroPath = book.path;
    this.aiIntroTitle = book.title;
    this.aiIntroText = '';
    this.aiIntroBusy = true;
    this.showAiIntro = true;
    const author = book.author.length > 0 ? this.fmtAuthor(book.author) : $r('app.string.common_unknown');
    const msgs: AiMessage[] = [
      { role: 'system', content: '\u4F60\u662F\u4E13\u4E1A\u7684\u9605\u8BFB\u52A9\u624B\uFF0C\u8BF7\u7528\u7B80\u4F53\u4E2D\u6587\u56DE\u7B54\u3002' },
      {
        role: 'user',
        content: '\u8BF7\u7528\u7B80\u4F53\u4E2D\u6587\u4E3A\u8FD9\u672C\u4E66\u5199\u4E00\u6BB5 150 \u5B57\u5DE6\u53F3\u7684\u7B80\u4ECB\uFF0C\u5E76\u7B80\u8981\u70B9\u8BC4\u3002\u4E66\u540D\uFF1A' + book.title + '\uFF0C\u4F5C\u8005\uFF1A' + author
      }
    ];
    chatCompletion(this.aiCfg, msgs, 1024, getContext(this)).then((out: string) => {
      this.aiIntroText = out;
      this.aiIntroBusy = false;
    }).catch((e: Object) => {
      this.aiIntroText = '\u8BF7\u6C42\u5931\u8D25\uFF1A' + (e instanceof Error ? e.message : String(e));
      this.aiIntroBusy = false;
    });
  }

  private saveAiIntro(): void {
    if (this.aiIntroText.length === 0 || this.aiIntroBusy) {
      return;
    }
    const n: AiNote = {
      path: this.aiIntroPath,
      title: this.aiIntroTitle,
      page: 0,
      date: new Date().toISOString(),
      kind: this.L($r('app.string.ai_intro_title')),
      text: this.aiIntroText
    };
    addNote(getContext(this), n).then((ok: boolean) => {
      promptAction.showToast({ message: ok ? $r('app.string.ai_intro_saved') : $r('app.string.common_save_failed') });
      if (ok) {
        this.showAiIntro = false;
      }
    });
  }

  @Builder
  buildAiIntroDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showAiIntro = false;
        })
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Image($r('app.media.ic_sparkle'))
            .width(20).height(20).fillColor(this.thm())
          Text($r('app.string.ai_intro_book'))
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
            .layoutWeight(1)
          Image($r('app.media.ic_close'))
            .width(20).height(20).fillColor(this.txtHint())
            .onClick(() => {
              this.showAiIntro = false;
            })
        }
        .width('100%')

        Text(this.aiIntroTitle)
          .fontSize(14).fontColor(this.txtMid()).maxLines(1)
          .width('100%')

        Scroll() {
          Column() {
            if (this.aiIntroBusy) {
              Row({ space: 8 }) {
                LoadingProgress().width(20).height(20).color(this.thm())
                Text($r('app.string.ai_intro_generating')).fontSize(13).fontColor(this.txtHint())
              }
            } else {
              Text(this.aiIntroText)
                .fontSize(14).fontColor(this.txtPri())
                .width('100%')
            }
          }
          .width('100%')
        }
        .width('100%')
        .height(220)
        .backgroundColor(this.inputBg())
        .borderRadius(4)
        .padding(8)

        Row({ space: 12 }) {
          Blank()
          Button($r('app.string.common_close'))
            .fontSize(14).height(36)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.showAiIntro = false;
            })
          Button($r('app.string.trans_save_note'))
            .fontSize(14).height(36)
            .backgroundColor('#00897B').fontColor(Color.White)
            .opacity(this.aiIntroText.length > 0 && !this.aiIntroBusy ? 1 : 0.4)
            .onClick(() => {
              this.saveAiIntro();
            })
        }
        .width('100%')
      }
      .width('82%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /* ---- Phase 10: WebDAV sync basic edition (hr09/hr09b) ---- */

  private syncTimerId: number = -1;

  /** (Re)arm the scheduled sync interval (round 4 C; only while app alive). */
  private armAutoSync(): void {
    if (this.syncTimerId >= 0) {
      clearInterval(this.syncTimerId);
      this.syncTimerId = -1;
    }
    if (!this.syncCfg.enabled || !this.syncCfg.autoSync || this.syncCfg.autoSyncMin <= 0) {
      return;
    }
    const ms = this.syncCfg.autoSyncMin * 60000;
    this.syncTimerId = setInterval(() => {
      /* 0.9.57 review: the periodic sync must use the persisted config
       * (android service reads AppState directly), never the in-dialog
       * draft — while the dialog is open a tick would sync and save
       * half-typed values. */
      if (this.showSyncDialog || this.syncBusy) {
        return;
      }
      loadSyncConfig(getContext(this)).then((c: SyncConfig) => {
        if (!c.enabled || !c.autoSync || c.autoSyncMin <= 0 || this.showSyncDialog) {
          return;
        }
        this.syncCfg = c;
        this.syncRunNow();
      }).catch((e: Object) => {
        console.info('[Index] Auto-sync tick skipped: ' + String(e));
      });
    }, ms);
    console.info('[Index] Auto-sync armed every ' + this.syncCfg.autoSyncMin + ' min');
  }

  private saveSyncDialog(): void {
    saveSyncConfig(getContext(this), this.syncCfg).then(() => {
      this.armAutoSync();
      this.status = this.L($r('app.string.sync_saved'));
      this.showSyncDialog = false;
    });
  }

  private syncTest(): void {
    if (this.syncBusy) {
      return;
    }
    this.syncBusy = true;
    this.syncTestOut = '';
    /* 0.9.57 review: android testConnection reads the typed fields without
     * persisting (saveTyped runs on 立即同步/保存 only) — testing a half
     * typed form no longer writes the draft to disk. */
    testSyncConnection(this.syncCfg, getContext(this)).then((out: string) => {
      this.syncTestOut = out;
      this.syncBusy = false;
    });
  }

  private syncRunNow(): void {
    if (this.syncBusy) {
      return;
    }
    this.syncBusy = true;
    this.syncTestOut = this.L($r('app.string.sync_running'));
    saveSyncConfig(getContext(this), this.syncCfg);
    this.runSyncWithAi(getContext(this), this.syncCfg).then((entry: SyncLogEntry) => {
      this.syncCfg.lastSyncTime = entry.time;
      this.syncCfg.lastUp = entry.up;
      this.syncCfg.lastLinked = entry.linked;
      this.syncCfg.lastMs = entry.ms;
      tlog('sync_run_done', 'ms=' + entry.ms + ' up=' + entry.up + ' linked=' + entry.linked);
      this.syncTestOut = `\u540C\u6B65\u5B8C\u6210\uFF1A\u5173\u8054 ${entry.linked} \u672C\uFF0C\u4E0A\u4F20 ${entry.up} \u672C\uFF0C\u8017\u65F6 ${entry.ms}ms`;
      this.syncBusy = false;
      this.status = this.L($r('app.string.sync_done'));
    }).catch((e: Object) => {
      tlog('sync_run_fail', 'err=1');
      this.syncTestOut = '\u540C\u6B65\u5931\u8D25\uFF1A' + (e instanceof Error ? e.message : String(e));
      this.syncBusy = false;
    });
  }

  private openSyncLog(): void {
    getSyncLog(getContext(this)).then((l: SyncLogEntry[]) => {
      this.syncLogs = l;
      this.showSyncLog = true;
    });
  }

  private fmtLogTime(iso: string): string {
    return iso.substring(0, 16).replace('T', ' ');
  }

  /* 0.9.57: 定时同步 popup label (Android webdav_sync_interval_*). */
  private syncIntervalLabel(min: number): string {
    if (min <= 0) {
      return this.L($r('app.string.sync_iv_off'));
    }
    if (min === 5) {
      return this.L($r('app.string.sync_iv_5'));
    }
    if (min === 15) {
      return this.L($r('app.string.sync_iv_15'));
    }
    if (min === 30) {
      return this.L($r('app.string.sync_iv_30'));
    }
    if (min === 60) {
      return this.L($r('app.string.sync_iv_60'));
    }
    if (min === 180) {
      return this.L($r('app.string.sync_iv_180'));
    }
    if (min === 360) {
      return this.L($r('app.string.sync_iv_360'));
    }
    if (min === 1440) {
      return this.L($r('app.string.sync_iv_1440'));
    }
    return this.L($r('app.string.sync_iv_fmt')).replace('%d', min + '');
  }

  private normRel(p: string): string {
    return p.replace(/^\/+|\/+$/g, '');
  }

  private joinRel(rel: string, name: string): string {
    return rel.length === 0 ? name : rel + '/' + name;
  }

  /** 0.9.57: open the server-folder picker for 同步路径
   *  (Android WebDavPathPickerDialog entry; empty URL toasts 不正确的值). */
  private openDavPicker(): void {
    if (this.syncCfg.url.trim().length === 0) {
      promptAction.showToast({ message: $r('app.string.sync_pick_bad') });
      return;
    }
    this.davPickerRel = this.normRel(this.syncCfg.remotePath);
    this.davPickerDirs = [];
    this.davPickerMsg = '';
    this.davPickerAdding = false;
    this.davPickerName = '';
    this.showDavPicker = true;
    this.loadDavPickerDirs();
  }

  private loadDavPickerDirs(): void {
    /* 0.9.57 review: latest navigation wins — clicks that arrived while a
     * PROPFIND was in flight were swallowed; stale responses are dropped
     * by comparing the folder the request was made for. */
    const rel = this.davPickerRel;
    this.davPickerBusy = true;
    this.davPickerMsg = '';
    davBrowseDirs(getContext(this), this.syncCfg, rel).then((dirs: string[] | null) => {
      if (this.davPickerRel !== rel) {
        return;
      }
      this.davPickerBusy = false;
      if (dirs === null) {
        this.davPickerMsg = this.L($r('app.string.common_test_failed'));
        return;
      }
      this.davPickerDirs = dirs;
    }).catch((e: Object) => {
      if (this.davPickerRel !== rel) {
        return;
      }
      this.davPickerBusy = false;
      this.davPickerMsg = String(e);
    });
  }

  private davPickerCreate(): void {
    const name = this.davPickerName.trim();
    if (name.length === 0 || this.davPickerBusy) {
      return;
    }
    /* 0.9.57 review: MKCOL creates one level only — 'a/b', '.' and '..'
     * produced a confusing failure after 新建; validate like android's
     * incorrect_value guard. */
    if (name.indexOf('/') >= 0 || name.indexOf('\\') >= 0 || name === '.' || name === '..') {
      this.davPickerMsg = this.L($r('app.string.sync_pick_bad'));
      return;
    }
    this.davPickerBusy = true;
    davCreateDir(getContext(this), this.syncCfg, this.davPickerRel, name).then((ok: boolean) => {
      this.davPickerBusy = false;
      if (!ok) {
        this.davPickerMsg = this.L($r('app.string.common_test_failed'));
        return;
      }
      this.davPickerAdding = false;
      this.davPickerName = '';
      this.davPickerRel = this.joinRel(this.davPickerRel, name);
      this.loadDavPickerDirs();
    }).catch((e: Object) => {
      this.davPickerBusy = false;
      this.davPickerMsg = String(e);
    });
  }

  private davPickerSelect(): void {
    this.syncCfg.remotePath = this.davPickerRel;
    this.showDavPicker = false;
  }

  /** 0.9.57: WebDAV 同步 dialog (Android WebDavSyncDialog parity): 同步路径
   *  opens the server-folder picker, 进度冲突策略/定时同步 popups, status +
   *  footer always visible, no ✕ — 关闭/保存 at the bottom right. */
  @Builder
  buildSyncDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showSyncDialog = false;
          this.syncSheet = '';
        })
      Scroll() {
        Column({ space: 10 }) {
          Row() {
            Text($r('app.string.sync_title'))
              .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
              .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 6 }) {
            Checkbox({ name: 'syncEnabled' })
              .width(18).height(18)
              .selectedColor(this.thm())
              .select(this.syncCfg.enabled)
              .onChange((v: boolean) => {
                this.syncCfg.enabled = v;
              })
            Text($r('app.string.sync_enable')).fontSize(13).fontColor(this.txtPri())
          }
          .width('100%')

          TextInput({ text: this.syncCfg.url, placeholder: $r('app.string.sync_addr_hint') })
            .fontSize(13).height(38).width('100%')
            .backgroundColor(this.cardBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.syncCfg.url = v;
            })
          TextInput({ text: this.syncCfg.user, placeholder: $r('app.string.common_account') })
            .fontSize(13).height(38).width('100%')
            .backgroundColor(this.cardBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.syncCfg.user = v;
            })
          TextInput({ text: this.syncCfg.password, placeholder: $r('app.string.common_password') })
            .type(InputType.Password)
            .fontSize(13).height(38).width('100%')
            .backgroundColor(this.cardBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.syncCfg.password = v;
            })

          Row({ space: 6 }) {
            Checkbox({ name: 'syncTrust' })
              .width(18).height(18)
              .selectedColor(this.thm())
              .select(this.syncCfg.trusted)
              .onChange((v: boolean) => {
                this.syncCfg.trusted = v;
              })
            Text($r('app.string.sync_trust_selfsigned')).fontSize(13).fontColor(this.txtPri())
          }
          .width('100%')

          /* 0.9.57: 同步路径 — click browses the server (no hand-typed field) */
          Row({ space: 8 }) {
            Text($r('app.string.sync_path')).fontSize(14).fontColor(this.txtPri()).width(96)
            Text('/' + this.normRel(this.syncCfg.remotePath))
              .fontSize(14).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .layoutWeight(1)
              .maxLines(1)
          }
          .width('100%')
          .onClick(() => {
            this.openDavPicker();
          })

          Row({ space: 8 }) {
            Text($r('app.string.sync_conflict')).fontSize(14).fontColor(this.txtPri()).width(96)
            Text(this.syncCfg.conflict)
              .fontSize(14).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .layoutWeight(1)
              .maxLines(1)
          }
          .width('100%')
          .onClick(() => {
            this.syncSheet = this.syncSheet === 'conflict' ? '' : 'conflict';
          })

          Row({ space: 8 }) {
            Text($r('app.string.sync_auto')).fontSize(14).fontColor(this.txtPri()).width(96)
            Text(this.syncIntervalLabel(this.syncCfg.autoSync ? this.syncCfg.autoSyncMin : 0))
              .fontSize(14).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .layoutWeight(1)
              .maxLines(1)
          }
          .width('100%')
          .onClick(() => {
            this.syncSheet = this.syncSheet === 'interval' ? '' : 'interval';
          })

          Row({ space: 16 }) {
            Text($r('app.string.common_test_connection'))
              .fontSize(13).fontColor('#00897B')
              .onClick(() => {
                this.syncTest();
              })
            Text($r('app.string.sync_log'))
              .fontSize(13).fontColor('#00897B')
              .onClick(() => {
                this.openSyncLog();
              })
            Text($r('app.string.sync_now'))
              .fontSize(13).fontColor('#00897B')
              .onClick(() => {
                this.syncRunNow();
              })
          }
          .width('100%')

          if (this.syncTestOut.length > 0) {
            Text(this.syncTestOut)
              .fontSize(12).fontColor(this.txtPri())
              .width('100%')
              .maxLines(4)
              .padding(8)
              .backgroundColor(this.inputBg())
              .borderRadius(4)
          }

          /* 0.9.57: status + footer always visible (Android parity) */
          if (this.syncCfg.lastSyncTime.length > 0) {
            Text(`\u4E0A\u6B21\u540C\u6B65\uFF1A${this.fmtLogTime(this.syncCfg.lastSyncTime)} \u00B7 \u2191${this.syncCfg.lastUp}\u672C \u00B7 \u5173\u8054${this.syncCfg.lastLinked} \u00B7 ${this.syncCfg.lastMs}ms`)
              .fontSize(12).fontColor(this.txtMid())
              .width('100%')
          } else {
            Text($r('app.string.sync_last_never'))
              .fontSize(12).fontColor(this.txtMid())
              .width('100%')
          }
          Text($r('app.string.sync_independent'))
            .fontSize(11).fontColor(this.txtFaint())
            .width('100%')

          Row({ space: 12 }) {
            Blank()
            Button($r('app.string.common_close'))
              .fontSize(14).height(36)
              .backgroundColor(this.chipBg()).fontColor(this.txtPri())
              .onClick(() => {
                this.showSyncDialog = false;
              })
            Button($r('app.string.common_save'))
              .fontSize(14).height(36)
              .backgroundColor(this.thm()).fontColor(Color.White)
              .onClick(() => {
                this.saveSyncDialog();
              })
          }
          .width('100%')
        }
        .width('86%')
        .padding(14)
        .backgroundColor(this.cardBg())
        .borderRadius(8)
      }
      .width('100%').height('100%')

      /* 0.9.57: nested popup sheet — 进度冲突策略 / 定时同步 */
      if (this.syncSheet.length > 0) {
        Column()
          .width('100%').height('100%')
          .onClick(() => {
            this.syncSheet = '';
          })
        Column({ space: 2 }) {
          if (this.syncSheet === 'conflict') {
            ForEach(SYNC_CONFLICTS, (s: string) => {
              Text(s)
                .fontSize(14)
                .fontColor(this.syncCfg.conflict === s ? this.thm() : this.txtPri())
                .width('100%')
                .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                .onClick(() => {
                  this.syncCfg.conflict = s;
                  this.syncSheet = '';
                })
            }, (s: string) => s)
          } else {
            ForEach(SYNC_INTERVAL_MINUTES, (m: number) => {
              Text(this.syncIntervalLabel(m))
                .fontSize(14)
                .fontColor((this.syncCfg.autoSync ? this.syncCfg.autoSyncMin : 0) === m ? this.thm() : this.txtPri())
                .width('100%')
                .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                .onClick(() => {
                  this.syncCfg.autoSync = m > 0;
                  if (m > 0) {
                    this.syncCfg.autoSyncMin = m;
                  }
                  this.syncSheet = '';
                })
            }, (m: number) => '' + m)
          }
        }
        .width('70%')
        .constraintSize({ maxHeight: '62%' })
        .backgroundColor(this.cardBg())
        .borderRadius(8)
        .padding({ top: 6, bottom: 6 })
      }
    }
    .width('100%').height('100%')
  }

  /** 0.9.57: server-folder picker for 同步路径 (Android WebDavPathPickerDialog):
   *  PROPFIND dir listing, tap to enter, '..' up, new-folder (MKCOL),
   *  选择此目录 confirms back into the sync dialog. */
  @Builder
  buildDavPickerDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showDavPicker = false;
        })
      Column({ space: 10 }) {
        Row() {
          Text($r('app.string.sync_pick_title'))
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
            .layoutWeight(1)
        }
        .width('100%')

        Text('/' + this.davPickerRel)
          .fontSize(13).fontColor(this.thm())
          .width('100%')
          .maxLines(1)

        if (this.davPickerAdding) {
          Row({ space: 8 }) {
            TextInput({ text: this.davPickerName, placeholder: $r('app.string.sync_pick_new') })
              .fontSize(13).height(36).layoutWeight(1)
              .backgroundColor(this.inputBg())
              .border({ width: 1, color: this.divColor() })
              .borderRadius(4)
              .onChange((v: string) => {
                this.davPickerName = v;
              })
            Button($r('app.string.common_ok'))
              .fontSize(12).height(32)
              .backgroundColor(this.thm()).fontColor(Color.White)
              .onClick(() => {
                this.davPickerCreate();
              })
            Button($r('app.string.common_cancel'))
              .fontSize(12).height(32)
              .backgroundColor(this.chipBg()).fontColor(this.txtPri())
              .onClick(() => {
                this.davPickerAdding = false;
                this.davPickerName = '';
              })
          }
          .width('100%')
        }

        List({ space: 2 }) {
          ListItem() {
            Text('..')
              .fontSize(14).fontColor(this.txtPri())
              .width('100%')
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .onClick(() => {
                const idx: number = this.davPickerRel.lastIndexOf('/');
                this.davPickerRel = idx <= 0 ? '' : this.davPickerRel.substring(0, idx);
                this.loadDavPickerDirs();
              })
          }
          ForEach(this.davPickerDirs, (d: string) => {
            ListItem() {
              Text(d)
                .fontSize(14).fontColor(this.txtPri())
                .width('100%')
                .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                .onClick(() => {
                  this.davPickerRel = this.joinRel(this.davPickerRel, d);
                  this.loadDavPickerDirs();
                })
            }
          }, (d: string) => d)
        }
        .width('100%')
        .constraintSize({ maxHeight: 340 })
        .backgroundColor(this.inputBg())
        .borderRadius(4)

        if (this.davPickerBusy) {
          Text($r('app.string.common_loading'))
            .fontSize(12).fontColor(this.txtMid())
            .width('100%')
        }
        if (this.davPickerMsg.length > 0) {
          Text(this.davPickerMsg)
            .fontSize(12).fontColor('#e57373')
            .width('100%')
            .maxLines(2)
        }

        Row({ space: 16 }) {
          Text($r('app.string.sync_pick_new'))
            .fontSize(13).fontColor('#00897B')
            .onClick(() => {
              this.davPickerAdding = true;
              this.davPickerName = '';
            })
          Blank()
          Text($r('app.string.common_close'))
            .fontSize(13).fontColor(this.txtPri())
            .onClick(() => {
              this.showDavPicker = false;
            })
          Text($r('app.string.sync_pick_select'))
            .fontSize(13).fontWeight(FontWeight.Bold).fontColor(this.thm())
            .onClick(() => {
              this.davPickerSelect();
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(14)
      .constraintSize({ maxHeight: '88%' })
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }


  /** hr09b: 同步日志 page (reverse chronological, per-book details). */
  @Builder
  buildSyncLogDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showSyncLog = false;
        })
      Column({ space: 10 }) {
        Row() {
          Text($r('app.string.sync_log'))
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
            .layoutWeight(1)
          Image($r('app.media.ic_close'))
            .width(20).height(20).fillColor(this.txtHint())
            .onClick(() => {
              this.showSyncLog = false;
            })
        }
        .width('100%')

        if (this.syncLogs.length === 0) {
          Text($r('app.string.sync_log_empty'))
            .fontSize(13).fontColor(this.txtFaint())
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 30, bottom: 30 })
        } else {
          List({ space: 8 }) {
            ForEach(this.syncLogs, (e: SyncLogEntry) => {
              ListItem() {
                Column({ space: 4 }) {
                  Text(`${this.fmtLogTime(e.time)} \u00B7 \u2191${e.up}\u672C \u00B7 \u5173\u8054${e.linked} \u00B7 ${e.ms}ms`)
                    .fontSize(12).fontColor(this.thm())
                  ForEach(e.details, (d: string, di: number) => {
                    Text(d)
                      .fontSize(11).fontColor(this.txtSec())
                      .width('100%')
                  }, (d: string, di: number) => `${e.time}_${di}`)
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding(8)
                .backgroundColor(this.inputBg())
                .borderRadius(4)
              }
            }, (e: SyncLogEntry) => e.time)
          }
          .width('100%')
          .layoutWeight(1)
        }

        Button($r('app.string.common_close'))
          .fontSize(14).height(36).width('40%')
          .backgroundColor(this.thm()).fontColor(Color.White)
          .onClick(() => {
            this.showSyncLog = false;
          })
      }
      .width('86%')
      .height('70%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /** Resolve the book targeted by the per-book menu. */
  private libMenuBook(): RecentBook | undefined {
    for (let i = 0; i < this.recentBooks.length; i++) {
      if (this.recentBooks[i].path === this.libMenuPath) {
        return this.recentBooks[i];
      }
    }
    /* 2026-09-18: scanned remote books merged into the library */
    for (let r = 0; r < this.remoteBooks.length; r++) {
      if (this.remoteBooks[r].uri === this.libMenuPath) {
        const rec = this.remoteBooks[r];
        const nb: RecentBook = {
          path: rec.uri,
          title: rec.title,
          page: 0,
          totalPages: 0,
          lastRead: rec.addedAt,
          star: false,
          coverPath: '',
          author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        return nb;
      }
    }
    return undefined;
  }

  /** Find a library book by path (tag editor support). */
  private findRecentBook(path: string): RecentBook | undefined {
    for (let i = 0; i < this.recentBooks.length; i++) {
      if (this.recentBooks[i].path === path) {
        return this.recentBooks[i];
      }
    }
    return undefined;
  }

  private openTagEditor(path: string): void {
    this.tagEditTarget = path;
    const b = this.findRecentBook(path);
    this.tagEditTags = b !== undefined ? b.tags.slice() : [];
    this.newTagInput = '';
    this.showTagDialog = true;
  }

  private async toggleBookTag(tag: string): Promise<void> {
    const ctx = getContext(this);
    if (this.tagEditTags.includes(tag)) {
      this.tagEditTags = this.tagEditTags.filter((t: string): boolean => t !== tag);
      await removeTagFromBook(ctx, this.tagEditTarget, tag);
    } else {
      this.tagEditTags = this.tagEditTags.concat([tag]);
      await addTagToBook(ctx, this.tagEditTarget, tag);
    }
    this.allTags = await getTagList(ctx);
    await this.loadLibrary();
  }

  private async createBookTag(): Promise<void> {
    const name: string = this.newTagInput.trim();
    if (name.length === 0) {
      return;
    }
    this.newTagInput = '';
    const ctx = getContext(this);
    await addTagToBook(ctx, this.tagEditTarget, name);
    if (!this.tagEditTags.includes(name)) {
      this.tagEditTags = this.tagEditTags.concat([name]);
    }
    this.allTags = await getTagList(ctx);
    await this.loadLibrary();
  }

  /** Per-book actions (Android hr19 subset): status marks / star / delete. */
  @Builder
  buildLibMenuDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.libMenuPath = '';
        })
      Column() {
        this.libMenuAiItem()
        Divider().color(this.divColor())
        this.libMenuPlItem()
        Divider().color(this.divColor())
        this.libMenuTagsItem()
        Divider().color(this.divColor())
        this.libMenuEditItem()
        Divider().color(this.divColor())
        this.libMenuItem($r('app.media.ic_check'), this.L($r('app.string.menu_mark_finished')), 2)
        this.libMenuItem($r('app.media.ic_circle_half'), this.L($r('app.string.menu_mark_reading')), 1)
        this.libMenuItem($r('app.media.ic_circle_empty'), this.L($r('app.string.menu_mark_unread')), 0)
        Divider().color(this.divColor())
        this.libMenuStarItem()
        Divider().color(this.divColor())
        this.libMenuDeleteItem()
      }
      .width('78%')
      .padding({ top: 8, bottom: 8 })
      .backgroundColor(this.cardBg())
      .borderRadius(6)
    }
    .width('100%').height('100%')
  }

  /** Per-book tag editor (Android FN-13: File info -> Add tags). */
  @Builder
  buildTagDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showTagDialog = false;
        })
      Column({ space: 10 }) {
        Text($r('app.string.menu_tags'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        if (this.tagEditTarget.length > 0) {
          Text(this.tagEditTarget.substring(this.tagEditTarget.lastIndexOf('/') + 1))
            .fontSize(11).fontColor(this.txtFaint()).maxLines(1).width('100%')
        }
        if (this.allTags.length === 0) {
          Text($r('app.string.tag_empty'))
            .fontSize(12).fontColor(this.txtFaint()).width('100%')
        }
        Scroll() {
          Column() {
            ForEach(this.allTags, (t: string) => {
              Row({ space: 10 }) {
                Text(this.tagEditTags.includes(t) ? '☑' : '☐')
                  .fontSize(16).fontColor(this.thm())
                Text(t)
                  .fontSize(14).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .onClick(() => {
                this.toggleBookTag(t);
              })
            }, (t: string) => t)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 220 })

        Row({ space: 8 }) {
          TextInput({ placeholder: $r('app.string.tag_new_hint'), text: this.newTagInput })
            .fontSize(13).height(36).layoutWeight(1)
            .onChange((v: string) => {
              this.newTagInput = v;
            })
          Button($r('app.string.tag_create'))
            .fontSize(12).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.createBookTag();
            })
        }
        .width('100%')

        Button($r('app.string.common_close'))
          .fontSize(13).height(34).width('60%')
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showTagDialog = false;
          })
      }
      .width('80%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** Tag filter chooser (replaces the old cycle-chip). */
  @Builder
  buildTagFilterDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showTagFilter = false;
        })
      Column({ space: 10 }) {
        Text($r('app.string.lib_tags'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        Scroll() {
          Column() {
            Row({ space: 10 }) {
              Text(this.activeTagFilter.length === 0 ? '☑' : '☐')
                .fontSize(16).fontColor(this.thm())
              Text($r('app.string.tag_filter_all'))
                .fontSize(14).fontColor(this.txtPri()).layoutWeight(1)
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .onClick(() => {
              this.activeTagFilter = '';
              this.showTagFilter = false;
            })
            ForEach(this.allTags, (t: string) => {
              Row({ space: 10 }) {
                Text(this.activeTagFilter === t ? '☑' : '☐')
                  .fontSize(16).fontColor(this.thm())
                Text(t)
                  .fontSize(14).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .onClick(() => {
                this.activeTagFilter = t;
                this.showTagFilter = false;
              })
            }, (t: string) => t)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 260 })

        Button($r('app.string.common_close'))
          .fontSize(13).height(34).width('60%')
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showTagFilter = false;
          })
      }
      .width('70%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** 0.9.77 A4: batch delete confirm (count + irreversible warning). */
  @Builder
  buildBatchDeleteDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showBatchDelete = false;
        })
      Column({ space: 12 }) {
        Text($r('app.string.common_delete'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        Text(this.L($r('app.string.batch_delete_confirm_fmt'))
          .replace('%1$d', String(this.selSet.length)))
          .fontSize(13).fontColor(this.txtPri()).width('100%')
        Row({ space: 10 }) {
          Button($r('app.string.common_cancel'))
            .fontSize(13).height(34).layoutWeight(1)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.showBatchDelete = false;
            })
          Button($r('app.string.common_delete'))
            .fontSize(13).height(34).layoutWeight(1)
            .backgroundColor('#d32f2f').fontColor(Color.White)
            .id('batch_delete_ok')
            .onClick(() => {
              this.confirmBatchDelete();
            })
        }
        .width('100%')
      }
      .width('78%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** 0.9.77 A4: batch tag editor (existing tags + new tag, applied to all). */
  @Builder
  buildBatchTagDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showBatchTag = false;
        })
      Column({ space: 10 }) {
        Text($r('app.string.lib_batch_tag'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        Text(this.L($r('app.string.batch_tag_target_fmt'))
          .replace('%1$d', String(this.selSet.length)))
          .fontSize(11).fontColor(this.txtFaint()).width('100%')
        if (this.allTags.length === 0) {
          Text($r('app.string.tag_empty'))
            .fontSize(12).fontColor(this.txtFaint()).width('100%')
        }
        Scroll() {
          Column() {
            ForEach(this.allTags, (t: string) => {
              Row({ space: 10 }) {
                Text(this.batchTagSel.includes(t) ? '☑' : '☐')
                  .fontSize(16).fontColor(this.thm())
                Text(t)
                  .fontSize(14).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .onClick(() => {
                this.toggleBatchTag(t);
              })
            }, (t: string) => t)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 220 })

        Row({ space: 8 }) {
          TextInput({ placeholder: $r('app.string.tag_new_hint'), text: this.batchTagInput })
            .fontSize(13).height(36).layoutWeight(1)
            .id('batch_tag_input')
            .onChange((v: string) => {
              this.batchTagInput = v;
            })
          Button($r('app.string.tag_create'))
            .fontSize(12).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .id('batch_tag_create')
            .onClick(() => {
              this.addBatchTagInput();
            })
        }
        .width('100%')

        Button(this.L($r('app.string.batch_tag_apply_fmt'))
          .replace('%1$d', String(this.batchTagSel.length)))
          .fontSize(13).height(34).width('60%')
          .backgroundColor(this.thm()).fontColor(Color.White)
          .id('batch_tag_ok')
          .enabled(this.batchTagSel.length > 0)
          .onClick(() => {
            this.confirmBatchTag();
          })
        Button($r('app.string.common_close'))
          .fontSize(13).height(34).width('60%')
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showBatchTag = false;
          })
      }
      .width('80%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  @Builder
  /** P2: display-level metadata editor (does not touch the book file). */
  @Builder
  libMenuEditItem() {
    Row({ space: 12 }) {
      Image($r('app.media.ic_edit'))
        .width(20).height(20).fillColor(this.thm())
      Text($r('app.string.meta_edit_title'))
        .fontSize(14).fontColor(this.txtPri()).layoutWeight(1)
    }
    .width('100%').height(44).padding({ left: 14, right: 14 })
    .id('lib_menu_edit_info')
    .onClick(() => {
      const bk: RecentBook | undefined = this.libMenuBook();
      if (bk === undefined) {
        return;
      }
      this.libEditPath = bk.path;
      this.libEditTitle = bk.title;
      this.libEditAuthor = bk.author;
      this.libEditSeries = bk.series;
      this.libEditTags = bk.tags.join(', ');
      this.libEditGenre = bk.genre;
      this.libMenuPath = '';
      this.showLibEdit = true;
    })
  }

  private saveLibEdit(): void {
    const ctx = getContext(this);
    let old: RecentBook | undefined = undefined;
    for (let i = 0; i < this.recentBooks.length; i++) {
      if (this.recentBooks[i].path === this.libEditPath) {
        old = this.recentBooks[i];
        break;
      }
    }
    if (old === undefined) {
      tlog('lib_edit_save', 'found=0 path=' + this.libEditPath);
      this.showLibEdit = false;
      return;
    }
    tlog('lib_edit_save', 'found=1 title=' + this.libEditTitle);
    const tags: string[] = [];
    const rawTags: string[] = this.libEditTags.split(/[,，;；]/);
    for (let i = 0; i < rawTags.length; i++) {
      const t: string = rawTags[i].trim();
      if (t.length > 0 && tags.indexOf(t) < 0) {
        tags.push(t);
      }
    }
    const book: RecentBook = {
      path: old.path,
      title: this.libEditTitle.trim().length > 0 ? this.libEditTitle.trim() : old.title,
      page: old.page,
      totalPages: old.totalPages,
      lastRead: old.lastRead,
      star: old.star,
      coverPath: '',
      author: this.libEditAuthor.trim(),
      tags: tags,
      series: this.libEditSeries.trim(),
      genre: this.libEditGenre.trim(),
      status: old.status,
      starTime: old.starTime
    };
    saveRecentBook(ctx, book).then(() => {
      tlog('lib_edit_saved', 'title=' + book.title);
      this.showLibEdit = false;
      this.generateCover(ctx, book);
      this.loadLibrary();
      promptAction.showToast({ message: this.L($r('app.string.meta_saved')) });
    }).catch((e: Error) => {
      tlog('lib_edit_fail', 'err=' + e.message);
    });
  }

  @Builder
  buildLibEditDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showLibEdit = false;
        })
      Column({ space: 8 }) {
        Text($r('app.string.meta_edit_title'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        Text($r('app.string.meta_edit_hint'))
          .fontSize(10).fontColor(this.txtHint()).width('100%')
        TextInput({ text: this.libEditTitle, placeholder: $r('app.string.meta_edit_title') })
          .fontSize(13).height(36).width('100%').id('lib_edit_title')
          .onChange((v: string) => { this.libEditTitle = v; })
        TextInput({ text: this.libEditAuthor, placeholder: $r('app.string.meta_edit_author') })
          .fontSize(13).height(36).width('100%').id('lib_edit_author')
          .onChange((v: string) => { this.libEditAuthor = v; })
        TextInput({ text: this.libEditSeries, placeholder: $r('app.string.meta_edit_series') })
          .fontSize(13).height(36).width('100%')
          .onChange((v: string) => { this.libEditSeries = v; })
        TextInput({ text: this.libEditTags, placeholder: $r('app.string.meta_edit_tags') })
          .fontSize(13).height(36).width('100%')
          .onChange((v: string) => { this.libEditTags = v; })
        TextInput({ text: this.libEditGenre, placeholder: $r('app.string.meta_edit_genre') })
          .fontSize(13).height(36).width('100%')
          .onChange((v: string) => { this.libEditGenre = v; })
        Row({ space: 12 }) {
          Blank()
          Button($r('app.string.common_cancel'))
            .fontSize(14).height(36)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => { this.showLibEdit = false; })
          Button($r('app.string.common_save'))
            .fontSize(14).height(36).id('lib_edit_save')
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => { this.saveLibEdit(); })
        }
        .width('100%')
      }
      .width('84%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  @Builder
  libMenuTagsItem() {
    Row({ space: 14 }) {
      Image($r('app.media.ic_tag')).width(20).height(20).fillColor(this.thm())
      Text($r('app.string.menu_tags')).fontSize(15).fontColor(this.txtPri())
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 13, bottom: 13 })
    .onClick(() => {
      const path: string = this.libMenuPath;
      this.libMenuPath = '';
      this.openTagEditor(path);
    })
  }

  @Builder
  libMenuAiItem() {
    Row({ space: 14 }) {
      Image($r('app.media.ic_sparkle')).width(20).height(20).fillColor(this.thm())
      Text($r('app.string.ai_intro_book')).fontSize(15).fontColor(this.txtPri())
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 13, bottom: 13 })
    .onClick(() => {
      this.startAiIntro();
    })
  }

  @Builder
  libMenuPlItem() {
    Row({ space: 14 }) {
      Image($r('app.media.ic_list')).width(20).height(20).fillColor(this.thm())
      Text($r('app.string.pl_add')).fontSize(15).fontColor(this.txtPri())
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 13, bottom: 13 })
    .onClick(() => {
      this.plAddPath = this.libMenuPath;
      this.libMenuPath = '';
      this.refreshPlList();
      this.showPlPick = true;
    })
  }

  @Builder
  libMenuItem(icon: Resource, label: string, status: number) {
    Row({ space: 14 }) {
      Image(icon).width(20).height(20).fillColor(this.thm())
      Text(label).fontSize(15).fontColor(this.txtPri())
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 13, bottom: 13 })
    .onClick(() => {
      const path: string = this.libMenuPath;
      const bk = this.libMenuBook();
      this.libMenuPath = '';
      /* 0.9.47: keep app-BookStates.json in step (android saveOwn parity);
       * remote:// entries have no shelf record - marking them is a no-op
       * today, so no override is written for them either */
      if (!path.startsWith('remote://')) {
        const fn = bk !== undefined && bk.title.length > 0
          ? bk.title
          : path.substring(path.lastIndexOf('/') + 1);
        setBookStatus(getContext(this), path, status).then(() => {
          return syncBookStateMark(getContext(this), fn, status === 1);
        }).then(() => {
          this.syncRunNow();
          return this.loadLibrary();
        });
        return;
      }
      setBookStatus(getContext(this), path, status).then(() => {
        return this.loadLibrary();
      });
    })
  }

  @Builder
  libMenuStarItem() {
    Row({ space: 14 }) {
      Image(this.libMenuBook()?.star ? $r('app.media.ic_star_border') : $r('app.media.ic_star'))
        .width(20).height(20).fillColor(this.thm())
      Text(this.libMenuBook()?.star ? $r('app.string.menu_unstar') : $r('app.string.menu_star'))
        .fontSize(15).fontColor(this.txtPri())
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 13, bottom: 13 })
    .onClick(() => {
      const path: string = this.libMenuPath;
      this.libMenuPath = '';
      toggleStar(getContext(this), path).then(() => {
        return this.loadLibrary();
      });
    })
  }

  @Builder
  libMenuDeleteItem() {
    Row({ space: 14 }) {
      Image($r('app.media.ic_close')).width(20).height(20).fillColor('#d32f2f')
      Text($r('app.string.common_delete')).fontSize(15).fontColor('#d32f2f')
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 13, bottom: 13 })
    .onClick(() => {
      const path: string = this.libMenuPath;
      this.libMenuPath = '';
      if (path.startsWith('remote://')) {
        /* 2026-09-18: scanned remote book — remove the record, never a local file */
        removeRemoteBook(getContext(this), path).then(() => {
          this.loadRemoteBooks();
          this.loadLibrary();
          promptAction.showToast({ message: '已从书库移除' });
        });
        return;
      }
      try {
        fs.unlinkSync(path);
        console.info(`[Index] Deleted book file: ${path}`);
      } catch (e) {
        console.error('[Index] delete book failed');
      }
      this.loadLibrary();
    })
  }

  /* ---- Round 4 B: playlists (Android Playlists.java parity) ---- */

  private refreshPlList(): void {
    this.plList = getAllPlaylists(getContext(this));
  }

  private openPlManage(): void {
    this.plNewName = '';
    this.refreshPlList();
    this.showPlManage = true;
  }

  private plBookTitle(path: string): string {
    for (let i = 0; i < this.recentBooks.length; i++) {
      if (this.recentBooks[i].path === path) {
        return this.recentBooks[i].title;
      }
    }
    const parts = path.replace(/\\/g, '/').split('/');
    return parts[parts.length - 1];
  }

  private openPlItems(name: string): void {
    this.plItemsName = name;
    this.plItems = getPlaylistItems(getContext(this), name);
    this.showPlItems = true;
  }

  private plMoveItem(idx: number, delta: number): void {
    const to = idx + delta;
    if (to < 0 || to >= this.plItems.length) {
      return;
    }
    const tmp = this.plItems[idx];
    this.plItems[idx] = this.plItems[to];
    this.plItems[to] = tmp;
    updatePlaylist(getContext(this), this.plItemsName, this.plItems);
  }

  private plRemoveItem(idx: number): void {
    const kept: string[] = [];
    for (let i = 0; i < this.plItems.length; i++) {
      if (i !== idx) {
        kept.push(this.plItems[i]);
      }
    }
    this.plItems = kept;
    updatePlaylist(getContext(this), this.plItemsName, kept);
  }

  private plOpenPath(path: string): void {
    for (let i = 0; i < this.recentBooks.length; i++) {
      if (this.recentBooks[i].path === path) {
        this.showPlItems = false;
        this.showPlManage = false;
        this.openBook(this.recentBooks[i]);
        return;
      }
    }
    promptAction.showToast({ message: $r('app.string.pl_not_in_library') });
  }

  /** Add-to-playlist picker (from the per-book menu). */
  @Builder
  buildPlaylistPickDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showPlPick = false;
        })
      Column({ space: 10 }) {
        Text($r('app.string.pl_add'))
          .fontSize(16).fontWeight(FontWeight.Bold)
        if (this.plList.length === 0) {
          Text($r('app.string.pl_empty'))
            .fontSize(12).fontColor(this.txtFaint())
        }
        Scroll() {
          Column() {
            ForEach(this.plList, (p: PlaylistMeta) => {
              Row() {
                Text('\u25B6').fontSize(14).fontColor(this.thm())
                Text(p.name)
                  .fontSize(14).fontColor(this.txtPri()).layoutWeight(1)
                  .margin({ left: 10 }).maxLines(1)
              }
              .width('100%')
              .padding({ top: 10, bottom: 10 })
              .onClick(() => {
                const hadBatch: boolean = this.plBatchPaths.length > 0;
                const added = this.addPathsToPlaylist(p.name);
                if (hadBatch) {
                  promptAction.showToast({
                    message: this.L($r('app.string.pl_batch_done')).replace('%d', String(added))
                  });
                  this.exitSel();
                } else {
                  promptAction.showToast({
                    message: added ? '\u5DF2\u52A0\u5165\u300C' + p.name + '\u300D' : $r('app.string.pl_already')
                  });
                }
                this.showPlPick = false;
              })
            }, (p: PlaylistMeta) => p.name)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 220 })

        Row({ space: 8 }) {
          TextInput({ placeholder: $r('app.string.pl_new_name'), text: this.plPickName })
            .fontSize(13).height(36).layoutWeight(1)
            .onChange((v: string) => {
              this.plPickName = v;
            })
          Button($r('app.string.pl_new_add'))
            .fontSize(12).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              const err = createPlaylist(getContext(this), this.plPickName);
              if (err.length > 0) {
                promptAction.showToast({ message: err });
                return;
              }
              this.addPathsToPlaylist(this.plPickName.trim());
              promptAction.showToast({ message: $r('app.string.pl_created_added') });
              this.showPlPick = false;
            })
        }
        .width('100%')

        Button($r('app.string.common_cancel'))
          .fontSize(13).height(34).width('60%')
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showPlPick = false;
          })
      }
      .width('80%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** Playlists management (library chip entry). */
  @Builder
  buildPlManageDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showPlManage = false;
        })
      Column({ space: 10 }) {
        Text($r('app.string.pl_title'))
          .fontSize(16).fontWeight(FontWeight.Bold)
        if (this.plList.length === 0) {
          Text($r('app.string.pl_empty'))
            .fontSize(12).fontColor(this.txtFaint())
        }
        Scroll() {
          Column() {
            ForEach(this.plList, (p: PlaylistMeta) => {
              Row() {
                Text('\u25B6').fontSize(14).fontColor(this.thm())
                Text(p.name)
                  .fontSize(14).fontColor(this.txtPri()).layoutWeight(1)
                  .margin({ left: 10 }).maxLines(1)
                Text('\u203A').fontSize(16).fontColor(this.txtFaint())
              }
              .width('100%')
              .padding({ top: 10, bottom: 10 })
              .onClick(() => {
                this.showPlManage = false;
                this.openPlItems(p.name);
              })
            }, (p: PlaylistMeta) => p.name)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 260 })

        Row({ space: 8 }) {
          TextInput({ placeholder: $r('app.string.pl_new_name'), text: this.plNewName })
            .fontSize(13).height(36).layoutWeight(1)
            .onChange((v: string) => {
              this.plNewName = v;
            })
          Button($r('app.string.common_create'))
            .fontSize(12).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              const err = createPlaylist(getContext(this), this.plNewName);
              if (err.length > 0) {
                promptAction.showToast({ message: err });
                return;
              }
              this.plNewName = '';
              this.refreshPlList();
            })
        }
        .width('100%')

        Button($r('app.string.common_close'))
          .fontSize(13).height(34).width('60%')
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showPlManage = false;
          })
      }
      .width('80%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** One playlist's ordered items (open / reorder / remove). */
  @Builder
  buildPlItemsDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showPlItems = false;
        })
      Column({ space: 10 }) {
        Text('\u25B6 ' + this.plItemsName)
          .fontSize(16).fontWeight(FontWeight.Bold)
          .maxLines(1)
        if (this.plItems.length === 0) {
          Text($r('app.string.pl_no_items'))
            .fontSize(12).fontColor(this.txtFaint())
        }
        Scroll() {
          Column() {
            ForEach(this.plItems, (path: string, idx: number) => {
              Row({ space: 6 }) {
                Text((idx + 1) + '. ' + this.plBookTitle(path))
                  .fontSize(13).fontColor(this.txtPri())
                  .layoutWeight(1)
                  .maxLines(1)
                  .onClick(() => {
                    this.plOpenPath(path);
                  })
                Text('\u2191')
                  .fontSize(14).fontColor(this.thm()).padding(6)
                  .onClick(() => {
                    this.plMoveItem(idx, -1);
                  })
                Text('\u2193')
                  .fontSize(14).fontColor(this.thm()).padding(6)
                  .onClick(() => {
                    this.plMoveItem(idx, 1);
                  })
                Text('\u2715')
                  .fontSize(14).fontColor('#e57373').padding(6)
                  .onClick(() => {
                    this.plRemoveItem(idx);
                  })
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
            }, (path: string, idx: number) => `${idx}_${path}`)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 320 })

        Row({ space: 8 }) {
          Button($r('app.string.pl_play_first'))
            .fontSize(12).height(34).layoutWeight(1)
            .backgroundColor('#00897B').fontColor(Color.White)
            .onClick(() => {
              if (this.plItems.length > 0) {
                this.plOpenPath(this.plItems[0]);
              }
            })
          Button($r('app.string.pl_delete'))
            .fontSize(12).height(34).layoutWeight(1)
            .backgroundColor('#e57373').fontColor(Color.White)
            .onClick(() => {
              deletePlaylist(getContext(this), this.plItemsName);
              this.showPlItems = false;
              this.refreshPlList();
              this.showPlManage = true;
            })
        }
        .width('100%')

        Button($r('app.string.common_close'))
          .fontSize(13).height(34).width('60%')
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showPlItems = false;
          })
      }
      .width('84%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** Left drawer panel (Android DrawerLayout: banner + nav + quote + bottom bar). */
  @Builder
  buildDrawerPanel() {
    Column() {
      /* banner with brand tagline (2026-09-18: day/night images, Android
         drawer_banner_day/night parity) */
      Stack({ alignContent: Alignment.Center }) {
        Image(this.isDark() ? $r('app.media.drawer_banner_night')
          : $r('app.media.drawer_banner_day'))
          .width('100%').height(170)
          .objectFit(ImageFit.Cover)
        Text($r('app.string.drawer_tagline'))
          .fontSize(30).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .textAlign(TextAlign.Center)
          .shadow({ radius: 6, color: '#88000000', offsetX: 0, offsetY: 2 })
      }
      .width('100%').height(170)

      /* nav items: 最近阅读 / 我的珍藏 / 我的书架 / 我的书库 / 书签笔记
       * (2026-11-06 Android v1.3.14 parity: 网上书库 row removed;
       *  OPDS stays reachable from the home quick-access block) */
      Column({ space: 0 }) {
        this.drawerNavItem($r('app.media.ic_toc'), this.L($r('app.string.sec_recent')), 0)
        this.drawerNavItem($r('app.media.ic_star'), this.L($r('app.string.sec_favorites')), 4)
        this.drawerNavItem($r('app.media.ic_book_open'), this.L($r('app.string.drawer_library')), 1)
        this.drawerNavItem($r('app.media.ic_folder'), this.L($r('app.string.tab_my_files')), 2)
        this.drawerNavItem($r('app.media.ic_bookmark'), this.L($r('app.string.sec_bookmarks')), 3)
        this.drawerNavItem($r('app.media.ic_playlist'), this.L($r('app.string.audio_title')), 5)
      }
      .width('100%').margin({ top: 6 })

      Blank()

      /* random reading quote, refreshed every drawer open
         (2026-09-18: anchored above the bottom bar, Android drawerQuote parity) */
      Text(this.drawerQuote)
        .fontSize(15)
        .fontColor(this.thm())
        .lineHeight(22)
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .width('100%')
        .margin({ bottom: 8 })

      Divider().color(this.isDark() ? '#3a3a3a' : '#e0e0e0')

      /* bottom bar: 设置选项 / 关于说明 / 晚上模式 / 偏好 (Round 7: prefs entry optional) */
      Row() {
        if (this.settings.showPrefsInDrawer) {
          this.drawerBottomButton($r('app.media.ic_settings'), this.L($r('app.string.drawer_settings')), 0)
        }
        this.drawerBottomButton($r('app.media.ic_info'), this.L($r('app.string.drawer_about')), 1)
        this.drawerBottomButton($r('app.media.ic_brightness'), this.L($r('app.string.drawer_night')), 2)
        this.drawerBottomButton($r('app.media.ic_close'), this.L($r('app.string.common_exit')), 3)
      }
      .width('100%')
    }
    .width(280)
    .height('100%')
    .backgroundColor(this.drawerBg())
    .direction(this.uiRtl ? Direction.Rtl : Direction.Ltr)
  }

  /** One drawer nav row. target: 0=recent sub-page, 4=starred sub-page,
   *  1=shelf tab, 2=my-library tab, 3=bookmarks sub-page. */
  @Builder
  drawerNavItem(icon: Resource, label: string, target: number) {
    Row({ space: 18 }) {
      Image(icon).width(24).height(24).fillColor(this.isDark() ? '#9e9e9e' : '#737373')
      Text(label).fontSize(16).fontColor(this.drawerFg())
    }
    .width('100%').height(52)
    .padding({ left: 16 })
    .id('drawer_nav_' + target)
    .onClick(() => {
      this.showDrawer = false;
      if (target === 0) {
        /* 0.9.70: 最近阅读 opens the recent sub-page (Android RecentFragment2) */
        this.openRecentPage();
      } else if (target === 1) {
        this.switchTab(1);
      } else if (target === 2) {
        this.switchTab(2);
      } else if (target === 3) {
        this.subPage = 2;
        this.bmDetailPath = '';
        this.loadBookmarkData();
      } else if (target === 4) {
        /* 0.9.71: 我的珍藏 sub-page (Android FavoritesFragment2) */
        this.openStarredPage();
      } else if (target === 5) {
        /* C1: audiobook player page */
        router.pushUrl({ url: 'pages/AudioPlayer' }).catch((e: Error) => {
          console.error('[Index] audio page open failed: ' + e.message);
        });
      }
      console.info(`[Index] Drawer nav: ${label}`);
    })
  }

  /** One drawer bottom-bar button. kind: 0=settings, 1=about, 2=night, 3=exit. */
  @Builder
  drawerBottomButton(icon: Resource, label: string, kind: number) {
    Column({ space: 2 }) {
      Column() {
        Image(icon).width(22).height(22).fillColor(this.isDark() ? '#9e9e9e' : '#737373')
      }
      .width(46).height(46)
      .justifyContent(FlexAlign.Center)
      .borderRadius(23)
      .backgroundColor(this.isDark() ? '#333333' : '#e3e3e3')
      Text(label).fontSize(10).fontColor(this.isDark() ? '#cccccc' : '#333333')
    }
    .layoutWeight(1)
    .height(58)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      if (kind === 0) {
        this.switchTab(3);
        this.showDrawer = false;
      } else if (kind === 1) {
        this.activeOverlay = 3;
        this.showDrawer = false;
      } else if (kind === 2) {
        this.toggleNightMode();
      } else if (kind === 3) {
        this.exitApp();
      }
    })
  }

  /* ---- 0.9.70: recent sub-page (Android RecentFragment2 parity) ---- */

  /** Recent page entry (drawer 最近阅读 / home 更多): open + refresh hidden set. */
  openRecentPage(): void {
    this.subPage = 1;
    const ctx = getContext(this);
    getRecentHidden(ctx).then((h: string[]) => {
      this.recentHidden = h;
    });
    tlog('recent_page', 'mode=' + this.recentMode + ' hidden=' + this.recentHidden.length);
    console.info('[Index] Recent page opened');
  }

  /* ---- 0.9.71: 我的珍藏 sub-page (Android FavoritesFragment2 parity) ---- */

  /** Starred page entry (drawer / home 更多). */
  openStarredPage(): void {
    this.subPage = 3;
    this.starTagFilter = '';
    this.refreshPlList();
    tlog('star_page', 'mode=' + this.settings.starViewMode + ' sort=' + this.settings.starSortMode);
    console.info('[Index] Starred page opened');
  }

  /** Tags aggregated from the starred books, '#tag (n)' rows sorted by name. */
  private starTagRows(): string[] {
    const names: string[] = [];
    const counts: number[] = [];
    for (let i = 0; i < this.starredBooks.length; i++) {
      const tags = this.starredBooks[i].tags;
      for (let j = 0; j < tags.length; j++) {
        let idx = -1;
        for (let k = 0; k < names.length; k++) {
          if (names[k] === tags[j]) {
            idx = k;
            break;
          }
        }
        if (idx < 0) {
          names.push(tags[j]);
          counts.push(1);
        } else {
          counts[idx] = counts[idx] + 1;
        }
      }
    }
    const rows: string[] = [];
    for (let i = 0; i < names.length; i++) {
      rows.push(names[i] + '\u2002(' + counts[i] + ')');
    }
    rows.sort();
    return rows;
  }

  /** Tag name behind a rendered row ('#tag (n)' -> '#tag'). */
  private starTagRowName(row: string): string {
    const p = row.lastIndexOf('\u2002(');
    return p > 0 ? row.substring(0, p) : row;
  }

  /** Sorted starred books (Android getFavoritesSorted): tag filter first,
   *  then the 9-mode sort + direction (ties fall back to title). */
  private getStarredSorted(): RecentBook[] {
    const list: RecentBook[] = [];
    for (let i = 0; i < this.starredBooks.length; i++) {
      const b = this.starredBooks[i];
      if (this.starTagFilter.length > 0 && !b.tags.includes(this.starTagFilter)) {
        continue;
      }
      list.push(b);
    }
    const dir: number = this.settings.starSortAsc ? 1 : -1;
    if (this.settings.starSortMode === 0) {
      /* 添加日期 (starTime; legacy 0 falls back last, ties by title) */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const ta: number = a.starTime || 0;
        const tb: number = b2.starTime || 0;
        if (ta !== tb) {
          return dir * (ta - tb);
        }
        return a.title.localeCompare(b2.title);
      });
    } else if (this.settings.starSortMode === 1 || this.settings.starSortMode === 4) {
      /* 文件名 / 标题 */
      list.sort((a: RecentBook, b2: RecentBook) => dir * a.title.localeCompare(b2.title));
    } else if (this.settings.starSortMode === 2) {
      /* 时间 (last opened) */
      list.sort((a: RecentBook, b2: RecentBook) => dir * a.lastRead.localeCompare(b2.lastRead));
    } else if (this.settings.starSortMode === 3) {
      /* 文件大小 (cached stat; remote/missing = 0) */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const sa: number = this.fileSizeOf(a.path);
        const sb: number = this.fileSizeOf(b2.path);
        if (sa !== sb) {
          return dir * (sa - sb);
        }
        return a.title.localeCompare(b2.title);
      });
    } else if (this.settings.starSortMode === 5) {
      /* 作者 */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const c: number = dir * a.author.localeCompare(b2.author);
        return c !== 0 ? c : a.title.localeCompare(b2.title);
      });
    } else if (this.settings.starSortMode === 6) {
      /* 丛书编号 (series order not tracked on this platform) */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const c: number = dir * a.series.localeCompare(b2.series);
        return c !== 0 ? c : a.title.localeCompare(b2.title);
      });
    } else if (this.settings.starSortMode === 7) {
      /* 页数 */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const c: number = dir * (a.totalPages - b2.totalPages);
        return c !== 0 ? c : a.title.localeCompare(b2.title);
      });
    } else if (this.settings.starSortMode === 8) {
      /* 格式 */
      list.sort((a: RecentBook, b2: RecentBook) => {
        const fa: string = fileExtOf(a.path);
        const fb: string = fileExtOf(b2.path);
        if (fa !== fb) {
          return fa.localeCompare(fb);
        }
        return a.title.localeCompare(b2.title);
      });
    }
    return list;
  }

  /** View mode change (persisted, Android starsMode). */
  private applyStarView(id: number): void {
    this.settings.starViewMode = id;
    this.showStarViewMenu = false;
    this.saveNow();
    tlog('star_mode', 'id=' + id);
    console.info('[Index] Starred view mode: ' + id);
  }

  /** Sort mode change (persisted, Android sortByFavorite). */
  private applyStarSort(id: number): void {
    this.settings.starSortMode = id;
    this.showStarSortMenu = false;
    this.saveNow();
    tlog('star_sort', 'id=' + id);
    console.info('[Index] Starred sort mode: ' + id);
  }

  /** Sort direction chevron (persisted). */
  private toggleStarSortAsc(): void {
    this.settings.starSortAsc = !this.settings.starSortAsc;
    this.saveNow();
    tlog('star_sort_asc', this.settings.starSortAsc ? 'asc' : 'desc');
  }

  /** Section visibility toggle (persisted, Android isShowFav* filters). */
  private toggleStarSection(key: string): void {
    let on = false;
    if (key === 'tags') {
      this.settings.starShowTags = !this.settings.starShowTags;
      on = this.settings.starShowTags;
    } else if (key === 'playlists') {
      this.settings.starShowPlaylists = !this.settings.starShowPlaylists;
      on = this.settings.starShowPlaylists;
    } else {
      this.settings.starShowBooks = !this.settings.starShowBooks;
      on = this.settings.starShowBooks;
    }
    this.saveNow();
    tlog('star_filter', key + '=' + (on ? 'on' : 'off'));
  }

  /** 书签笔记 view mode: 0=按书籍 1=按时间 (Android bookmarksMode parity). */
  private applyBmViewMode(mode: number): void {
    this.settings.bmViewMode = mode;
    this.showBmViewMenu = false;
    this.saveNow();
    tlog('bm_view_mode', 'id=' + mode);
  }

  /** 书签笔记 config toggles (Android isShowFastBookmarks / isShowOnlyAvailabeBooks). */
  private toggleBmCfg(key: string): void {
    let on = false;
    if (key === 'quick') {
      this.settings.bmShowQuick = !this.settings.bmShowQuick;
      on = this.settings.bmShowQuick;
    } else {
      this.settings.bmOnlyExisting = !this.settings.bmOnlyExisting;
      on = this.settings.bmOnlyExisting;
    }
    this.saveNow();
    tlog('bm_cfg', key + '=' + (on ? 'on' : 'off'));
  }

  /** Share the current 书签笔记 list as text (Android sendAllBookmarksTo). */
  private shareBmList(): void {
    try {
      const entries = this.bmDetailPath.length > 0 ? this.bmDetailEntries(this.bmDetailPath) : this.bmEntries();
      const lines: string[] = [];
      for (let i = 0; i < entries.length; i++) {
        const e = entries[i];
        const head = e.isNote ? e.kind : (e.label.length > 0 ? e.label : `\u7B2C ${e.page + 1} \u9875`);
        lines.push(e.title + ' \u2014 ' + head);
      }
      const rec: systemShare.SharedRecord = {
        utd: 'general.text',
        content: lines.join('\n'),
        title: this.L($r('app.string.sec_bookmarks'))
      };
      const data = new systemShare.SharedData(rec);
      const controller = new systemShare.ShareController(data);
      controller.show(getContext(this) as common.UIAbilityContext, {}).catch(() => {
      });
      tlog('bm_share', 'n=' + lines.length);
    } catch (e) {
      console.error('[Index] shareBmList failed');
    }
  }

  /** Unified delete for a 书签/笔记 entry row. */
  private async deleteBmEntry(e: BmEntry): Promise<void> {
    try {
      if (e.isNote) {
        await removeNote(getContext(this), e.date);
      } else {
        await removeBookmark(getContext(this), e.path, e.page);
      }
      await this.loadBookmarkData();
      console.info('[Index] bookmark/note entry deleted');
    } catch (err) {
      console.error('[Index] deleteBmEntry failed');
    }
  }

  /** Open the book of an entry (bookmarks and notes alike). */
  private openBmEntry(e: BmEntry): void {
    const name = e.title.length > 0 ? e.title : e.path.substring(e.path.lastIndexOf('/') + 1);
    this.prefetchOpen(e.path);
    router.pushUrl({ url: 'components/Reader', params: { docPath: e.path, title: name } })
      .then(() => {
        console.info(`[Index] Opened book from entry: ${name}`);
      })
      .catch((err: Error) => {
        console.error('[Index] Navigate to entry book failed');
      });
  }

  /** Visible recent rows = store order minus hidden minus (hide-read ? finished). */
  private recentViewList(): RecentBook[] {
    const out: RecentBook[] = [];
    for (let i = 0; i < this.recentBooks.length; i++) {
      const b = this.recentBooks[i];
      if (this.recentHidden.indexOf(b.path) >= 0) {
        continue;
      }
      if (this.settings.hideReadBooks && b.status === 2) {
        continue;
      }
      out.push(b);
    }
    return out;
  }

  /** Android populateDataInUI label: "最近 (N)"; hide-read: "最近 (total/hidden)". */
  private recentCountLabel(): string {
    let total = 0;
    let readHidden = 0;
    for (let i = 0; i < this.recentBooks.length; i++) {
      const b = this.recentBooks[i];
      if (this.recentHidden.indexOf(b.path) >= 0) {
        continue;
      }
      total++;
      if (this.settings.hideReadBooks && b.status === 2) {
        readHidden++;
      }
    }
    const title = this.L($r('app.string.sec_recent'));
    if (this.settings.hideReadBooks) {
      return title + ' (' + total + '/' + readHidden + ')';
    }
    return title + ' (' + total + ')';
  }

  /** Recent row ✕: drop from the visible list; progress preserved, the book
   * re-enters the list when opened again (ReadingProgress unhide-on-save). */
  private onRecentRemove(book: RecentBook): void {
    const ctx = getContext(this);
    hideRecentBook(ctx, book.path).then(() => {
      const h: string[] = this.recentHidden.slice();
      h.push(book.path);
      this.recentHidden = h;
      tlog('recent_remove', book.title);
      console.info('[Index] Recent removed: ' + book.title);
    });
  }

  /** 清空确认 OK: hide every book currently in the store (progress kept). */
  private onRecentClearAll(): void {
    this.showRecentClear = false;
    const ctx = getContext(this);
    clearRecentBooks(ctx).then((n: number) => {
      const all: string[] = [];
      for (let i = 0; i < this.recentBooks.length; i++) {
        all.push(this.recentBooks[i].path);
      }
      this.recentHidden = all;
      tlog('recent_clear', 'count=' + n);
      console.info('[Index] Recent cleared: ' + n + ' books hidden');
    });
  }

  /** Recent view mode (Android AppState.recentMode; session-only like the
   * shelf libViewMode). */
  private applyRecentMode(id: number): void {
    this.recentMode = id;
    this.showRecentViewMenu = false;
    tlog('recent_mode', 'id=' + id);
    console.info('[Index] Recent mode: ' + id);
  }

  /** Full-screen sub-page: 1=最近阅读 2=书签笔记 3=我的珍藏 (Android
   *  Recent/Bookmarks/FavoritesFragment; 2026-09-18: home 更多 opens a
   *  full page instead of a popup). */
  @Builder
  buildSubPage() {
    Column() {
      Row({ space: 8 }) {
        Text('\u2039')
          .fontSize(26).fontColor(this.txtPri())
          .width(40).height(40).textAlign(TextAlign.Center)
          .id('subpage_back')
          .onClick(() => {
            this.subPage = 0;
          })
        Text(this.subPage === 1 ? this.L($r('app.string.sec_recent'))
          : (this.subPage === 3 ? this.L($r('app.string.sec_favorites')) : this.L($r('app.string.sec_bookmarks'))))
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor(this.txtPri())
          .layoutWeight(1)
          .maxLines(1)
      }
      .width('100%').height(48).padding({ left: 4, right: 12 })
      .backgroundColor(this.cardBg())
      Divider().color(this.divColor())
      if (this.subPage === 1) {
        this.buildRecentList()
      } else if (this.subPage === 3) {
        this.buildStarredPage()
      } else {
        this.buildBookmarkList()
      }
    }
    .width('100%').height('100%')
    .backgroundColor(this.inputBg())
  }

  /** 最近阅读 sub-page body (0.9.70 Android RecentFragment2 parity):
   * panel header "最近 (N)" + 清空 + view popup, then list/compact/grid/cover
   * by recentMode. Order = store order (newest first). */
  @Builder
  buildRecentList() {
    Column() {
      Row({ space: 4 }) {
        Text(this.recentCountLabel())
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.txtPri())
          .layoutWeight(1)
          .maxLines(1)
          .id('recent_count')
        Text($r('app.string.recent_clear_all'))
          .fontSize(14).fontColor(this.thm())
          .padding({ left: 10, right: 4, top: 8, bottom: 8 })
          .id('recent_clear_btn')
          .onClick(() => {
            this.showRecentClear = true;
          })
        Column() {
          Image(VIEW_MENU_ICONS[this.recentMode])
            .width(20).height(20).fillColor(this.txtMid())
        }
        .width(34).height(34).justifyContent(FlexAlign.Center)
        .id('recent_view_btn')
        .onClick(() => {
          this.showRecentViewMenu = true;
        })
      }
      .width('100%')
      .height(42)
      .padding({ left: 12, right: 6 })
      .backgroundColor(this.cardBg())

      if (this.recentViewList().length === 0) {
        Text($r('app.string.lib_empty_import'))
          .fontSize(13).fontColor(this.txtFaint()).margin({ top: 60 })
      } else if (this.recentMode <= 1) {
        /* list / compact */
        Scroll() {
          Column({ space: 0 }) {
            ForEach(this.recentViewList(), (book: RecentBook) => {
              this.LibRow(book, this.recentMode === 1, true)
              Divider().color(this.inputBg())
            }, (item: RecentBook) => `${item.path}_${item.page}_${item.status}_${item.star}_${this.recentMode}`)
          }
          .width('100%').padding({ left: 8, right: 8, top: 4 })
        }
        .width('100%')
        .layoutWeight(1)
      } else {
        /* grid / cover — wood background, shelf grid parity */
        Scroll() {
          Stack({ alignContent: Alignment.TopStart }) {
            Image($r('app.media.bg_wood'))
              .width('100%').height('100%')
              .objectFit(ImageFit.Cover)
            Column() {
              Grid() {
                ForEach(this.recentViewList(), (book: RecentBook) => {
                  GridItem() {
                    this.LibGridCell(book, this.recentMode === 2)
                  }
                }, (item: RecentBook) => `${item.path}_${item.page}_${item.status}_${item.star}_${this.recentMode}`)
              }
              .columnsTemplate(this.coverColsTemplate())
              .columnsGap(8).rowsGap(14)
              .width('94%')
              .padding({ top: 4 })
            }
            .width('100%')
            .padding({ top: 4, bottom: 16 })
          }
          .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
  }

  /** 我的珍藏 body (0.9.71 Android FavoritesFragment2 parity): toolbar
   * 过滤/标签/播放列表/排序/视图 (left to right like fragment_starred.xml)
   * + tag rows with counts, playlist rows and the sorted book list
   * (list/compact/grid/cover reusing LibRow/LibGridCell). */
  @Builder
  buildStarredPage() {
    Column() {
      /* toolbar row: count label + five tool buttons */
      Row({ space: 4 }) {
        Text(this.L($r('app.string.sec_favorites')) + ' (' + this.starredBooks.length + ')')
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.txtPri())
          .layoutWeight(1)
          .maxLines(1)
          .id('star_count')
        Column({ space: 1 }) {
          Image($r('app.media.ic_filter')).width(18).height(18).fillColor(this.txtMid())
          Text($r('app.string.star_toolbar_filter')).fontSize(9).fontColor(this.txtMid())
        }
        .width(44)
        .justifyContent(FlexAlign.Center)
        .id('star_filter_btn')
        .onClick(() => {
          this.showStarFilter = true;
        })
        Column({ space: 1 }) {
          Image($r('app.media.ic_tag')).width(18).height(18).fillColor(this.txtMid())
          Text($r('app.string.lib_tags')).fontSize(9).fontColor(this.txtMid())
        }
        .width(44)
        .justifyContent(FlexAlign.Center)
        .id('star_tag_btn')
        .onClick(() => {
          this.showStarTagMenu = true;
        })
        Column({ space: 1 }) {
          Image($r('app.media.ic_playlist')).width(18).height(18).fillColor(this.txtMid())
          Text($r('app.string.pl_title')).fontSize(9).fontColor(this.txtMid())
        }
        .width(44)
        .justifyContent(FlexAlign.Center)
        .id('star_pl_btn')
        .onClick(() => {
          this.openPlManage();
        })
        Column({ space: 1 }) {
          Row({ space: 2 }) {
            Image($r('app.media.ic_sort_amount')).width(18).height(18).fillColor(this.txtMid())
            Image(this.settings.starSortAsc ? $r('app.media.ic_chevron_up') : $r('app.media.ic_chevron_down'))
              .width(12).height(12).fillColor(this.txtMid())
              .id('star_sort_dir')
              .onClick(() => {
                this.toggleStarSortAsc();
              })
          }
          Text($r('app.string.label_sort')).fontSize(9).fontColor(this.txtMid())
        }
        .width(44)
        .justifyContent(FlexAlign.Center)
        .id('star_sort_btn')
        .onClick(() => {
          this.showStarSortMenu = true;
        })
        Column() {
          Image(VIEW_MENU_ICONS[this.settings.starViewMode]).width(20).height(20).fillColor(this.txtMid())
        }
        .width(34).height(34).justifyContent(FlexAlign.Center)
        .id('star_view_btn')
        .onClick(() => {
          this.showStarViewMenu = true;
        })
      }
      .width('100%')
      .height(46)
      .padding({ left: 12, right: 6 })
      .backgroundColor(this.cardBg())

      Scroll() {
        Column() {
          /* tags section (Android isShowFavTags) */
          if (this.settings.starShowTags && this.starTagRows().length > 0) {
            Text($r('app.string.lib_tags'))
              .fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.txtSec())
              .width('100%').padding({ left: 12, top: 10, bottom: 2 })
            ForEach(this.starTagRows(), (row: string) => {
              Row({ space: 8 }) {
                Text(row).fontSize(14)
                  .fontColor(this.starTagFilter === this.starTagRowName(row) ? this.thm() : this.txtPri())
                  .layoutWeight(1).maxLines(1)
                if (this.starTagFilter === this.starTagRowName(row)) {
                  Image($r('app.media.ic_check')).width(16).height(16).fillColor(this.thm())
                }
              }
              .width('100%')
              .padding({ left: 14, right: 12, top: 9, bottom: 9 })
              .backgroundColor(this.cardBg())
              .id('star_tag_row')
              .onClick(() => {
                const t: string = this.starTagRowName(row);
                this.starTagFilter = this.starTagFilter === t ? '' : t;
              })
            }, (row: string) => row + '_' + this.starTagFilter)
          }

          /* playlists section (Android isShowFavPlaylist) */
          if (this.settings.starShowPlaylists && this.plList.length > 0) {
            Text($r('app.string.pl_title'))
              .fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.txtSec())
              .width('100%').padding({ left: 12, top: 10, bottom: 2 })
            ForEach(this.plList, (pl: PlaylistMeta) => {
              Row({ space: 8 }) {
                Image($r('app.media.ic_playlist')).width(18).height(18).fillColor(this.thm())
                Text(pl.name).fontSize(14).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
                Text('(' + pl.count + ')').fontSize(12).fontColor(this.txtFaint())
              }
              .width('100%')
              .padding({ left: 14, right: 12, top: 9, bottom: 9 })
              .backgroundColor(this.cardBg())
              .id('star_pl_row')
              .onClick(() => {
                this.openPlItems(pl.name);
              })
            }, (pl: PlaylistMeta) => pl.name)
          }

          /* books section (Android isShowFavBooks) */
          if (this.settings.starShowBooks) {
            Text($r('app.string.star_section_books'))
              .fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.txtSec())
              .width('100%').padding({ left: 12, top: 10, bottom: 2 })
            if (this.getStarredSorted().length === 0) {
              Text($r('app.string.lib_empty_import'))
                .fontSize(13).fontColor(this.txtFaint()).margin({ top: 30 })
            } else if (this.settings.starViewMode <= 1) {
              /* list / compact */
              Column({ space: 0 }) {
                ForEach(this.getStarredSorted(), (book: RecentBook) => {
                  this.LibRow(book, this.settings.starViewMode === 1, false)
                  Divider().color(this.inputBg())
                }, (item: RecentBook) => `${item.path}_${item.page}_${item.status}_${item.star}_${this.settings.starViewMode}_${this.settings.starSortMode}_${this.settings.starSortAsc}_${this.starTagFilter}`)
              }
              .width('100%').padding({ left: 8, right: 8, top: 4 })
            } else {
              /* grid / cover — wood background, shelf grid parity */
              Stack({ alignContent: Alignment.TopStart }) {
                Image($r('app.media.bg_wood'))
                  .width('100%').height('100%')
                  .objectFit(ImageFit.Cover)
                Column() {
                  Grid() {
                    ForEach(this.getStarredSorted(), (book: RecentBook) => {
                      GridItem() {
                        this.LibGridCell(book, this.settings.starViewMode === 2)
                      }
                    }, (item: RecentBook) => `${item.path}_${item.page}_${item.star}_${this.settings.starViewMode}_${this.settings.starSortMode}_${this.settings.starSortAsc}_${this.starTagFilter}`)
                  }
                  .columnsTemplate(this.coverColsTemplate())
                  .columnsGap(8).rowsGap(14)
                  .width('94%')
                  .padding({ top: 4 })
                }
                .width('100%')
                .padding({ top: 4, bottom: 16 })
              }
              .width('100%')
            }
          }

          /* every section hidden (Android keeps the header visible anyway) */
          if (!this.settings.starShowTags && !this.settings.starShowPlaylists && !this.settings.starShowBooks) {
            Text($r('app.string.lib_empty_import'))
              .fontSize(13).fontColor(this.txtFaint()).margin({ top: 60 })
          }
        }
        .width('100%').padding({ bottom: 16 })
        .constraintSize({ minHeight: '100%' })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  /** 书签笔记 body (0.9.71 redesign, Android BookmarksFragment2 parity):
   *  toolbar 配置/搜索/视图 + by-book groups (default) or time-ordered
   *  entries; tapping a book opens its entries, each row deletable. */
  /** B5: import an AppBookmark-compatible JSON (merge, path+page dedupe). */
  private async importBookmarksJson(): Promise<void> {
    try {
      const ctx = getContext(this);
      const dv = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['.json'];
      const sel: string[] = await dv.select(opts);
      if (sel === undefined || sel.length === 0) {
        return;
      }
      const f = fs.openSync(sel[0], fs.OpenMode.READ_ONLY);
      let text: string = '';
      try {
        const st: fs.Stat = fs.statSync(f.fd);
        const buf: ArrayBuffer = new ArrayBuffer(st.size);
        fs.readSync(f.fd, buf);
        text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
      } finally {
        fs.closeSync(f);
      }
      const incoming: Bookmark[] = parseBookmarkJson(text);
      const cur: Bookmark[] = await exportBookmarks(ctx);
      const res: BookmarkImportResult = mergeBookmarks(cur, incoming, (p: string): boolean => {
        try {
          return fs.accessSync(p);
        } catch (e) {
          return false;
        }
      });
      const saved: boolean = await replaceBookmarks(ctx, res.list);
      if (!saved) {
        throw new Error('bookmark persist failed');
      }
      this.allBookmarks = await exportBookmarks(ctx);
      promptAction.showToast({
        message: this.L($r('app.string.bm_import_done'))
          .replace('%d', String(res.added)).replace('%d', String(res.skipped))
      });
      tlog('bm_import', 'add=' + res.added + ' skip=' + res.skipped + ' bad=' + res.invalid);
    } catch (e) {
      promptAction.showToast({ message: this.L($r('app.string.common_export_failed')) });
    }
  }

  /** B5: export every bookmark as AppBookmark-compatible JSON. */
  private async exportBookmarksJson(): Promise<void> {
    try {
      const ctx = getContext(this);
      const rows: Bookmark[] = await exportBookmarks(ctx);
      const json: string = buildBookmarkJson(rows);
      const day: string = new Date().toISOString().substring(0, 10).replace(/-/g, '');
      const name: string = 'HowRead-bookmarks-' + day + '.json';
      let dest: string = '';
      try {
        const dv = new picker.DocumentViewPicker(ctx);
        const opts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
        opts.newFileNames = [name];
        const uris: string[] = await dv.save(opts);
        if (uris !== undefined && uris.length > 0) {
          dest = uris[0];
        }
      } catch (e) {
        dest = '';
      }
      if (dest.length === 0) {
        const dir: string = ctx.filesDir + '/export';
        if (!fs.accessSync(dir)) {
          fs.mkdirSync(dir, true);
        }
        dest = dir + '/' + name;
      }
      const f = fs.openSync(dest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, util.TextEncoder.create('utf-8').encodeInto(json).buffer);
      } finally {
        fs.closeSync(f);
      }
      promptAction.showToast({ message: this.L($r('app.string.bm_export_json')) + ': ' + name });
      tlog('bm_export', 'n=' + rows.length);
    } catch (e) {
      promptAction.showToast({ message: this.L($r('app.string.common_export_failed')) });
    }
  }

  @Builder
  buildBookmarkList() {
    Column({ space: 8 }) {
      Row({ space: 4 }) {
        if (this.bmDetailPath.length > 0) {
          Text('\u2039')
            .fontSize(24).fontColor(this.thm())
            .width(34).height(34).textAlign(TextAlign.Center)
            .id('bm_detail_back')
            .onClick(() => {
              this.bmDetailPath = '';
            })
        }
        Text(this.L($r('app.string.sec_bookmarks')))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.txtPri())
          .layoutWeight(1)
          .maxLines(1)
        Column() {
          Image($r('app.media.ic_settings'))
            .width(18).height(18).fillColor(this.txtMid())
        }
        .width(32).height(34).justifyContent(FlexAlign.Center)
        .id('bm_cfg_btn')
        .onClick(() => {
          this.showBmCfg = true;
        })
        Column() {
          Image($r('app.media.ic_search'))
            .width(18).height(18).fillColor(this.txtMid())
        }
        .width(32).height(34).justifyContent(FlexAlign.Center)
        .id('bm_search_btn')
        .onClick(() => {
          this.showBmSearch = !this.showBmSearch;
        })
        Column() {
          Image($r('app.media.ic_view_list'))
            .width(18).height(18).fillColor(this.txtMid())
        }
        .width(32).height(34).justifyContent(FlexAlign.Center)
        .id('bm_view_btn')
        .onClick(() => {
          this.showBmViewMenu = true;
        })
      }
      .width('100%')
      .height(42)
      .padding({ left: 12, right: 6 })
      .backgroundColor(this.cardBg())

      /* B5: JSON import/export (functional superset of Android's stub) */
      Row({ space: 10 }) {
        Text($r('app.string.bm_import_json')).fontSize(11).fontColor(this.thm())
          .id('bm_import_json')
          .onClick(() => { this.importBookmarksJson(); })
        Text($r('app.string.bm_export_json')).fontSize(11).fontColor('#2a7')
          .id('bm_export_json')
          .onClick(() => { this.exportBookmarksJson(); })
        Blank()
      }
      .width('94%')

      if (this.showBmSearch) {
        Row({ space: 8 }) {
          TextInput({ placeholder: $r('app.string.bm_search_placeholder'), text: this.bookmarkFilter })
            .fontSize(13).height(34).layoutWeight(1)
            .onChange((value: string) => {
              this.bookmarkFilter = value;
            })
        }
        .width('94%')
      }

      Scroll() {
        Column({ space: 6 }) {
          if (this.bmDetailPath.length > 0) {
            if (this.bmDetailEntries(this.bmDetailPath).length === 0) {
              Text($r('app.string.bm_no_match'))
                .fontSize(13).fontColor(this.txtFaint()).margin({ top: 40 })
            } else {
              this.bmEntryRows()
            }
          } else if (this.settings.bmViewMode === 0) {
            if (this.bmGroups().length === 0) {
              Text(this.allBookmarks.length === 0 && this.allNotes.length === 0 ? $r('app.string.bookmarks_empty_alt') : $r('app.string.bm_no_match'))
                .fontSize(13).fontColor(this.txtFaint()).margin({ top: 40 })
            } else {
              ForEach(this.bmGroups(), (g: BmGroup) => {
                Row({ space: 12 }) {
                  if (g.cover.length > 0) {
                    Image(g.cover).width(40).height(54).borderRadius(2).objectFit(ImageFit.Cover)
                  } else {
                    Column() {
                      Image($r('app.media.ic_book_open')).width(22).height(22).fillColor(this.txtFaint())
                    }
                    .width(40).height(54).justifyContent(FlexAlign.Center)
                    .backgroundColor(this.inputBg())
                    .borderRadius(2)
                  }
                  Text(`${g.title} (${g.count})`)
                    .fontSize(14).fontColor(this.txtPri())
                    .maxLines(2)
                    .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: 8, right: 8, top: 8, bottom: 8 })
                .backgroundColor(this.inputBg())
                .borderRadius(6)
                .id('bm_group_row')
                .onClick(() => {
                  this.bmDetailPath = g.path;
                })
              }, (g: BmGroup) => g.path)
            }
          } else {
            if (this.bmEntries().length === 0) {
              Text(this.allBookmarks.length === 0 && this.allNotes.length === 0 ? $r('app.string.bookmarks_empty_alt') : $r('app.string.bm_no_match'))
                .fontSize(13).fontColor(this.txtFaint()).margin({ top: 40 })
            } else {
              this.bmEntryRows()
            }
          }
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 4 })
        .constraintSize({ minHeight: '100%' })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }

  /** Entry rows: cover + title + info line + \u2716 delete (书签 & 笔记).
   *  Reads entries from state directly: a by-value @Builder param would
   *  freeze the rows and deletes would not re-render the list. */
  @Builder
  bmEntryRows() {
    ForEach(this.bmDetailPath.length > 0 ? this.bmDetailEntries(this.bmDetailPath) : this.bmEntries(), (e: BmEntry) => {
        Row({ space: 10 }) {
          if (e.cover.length > 0) {
            Image(e.cover).width(40).height(54).borderRadius(2).objectFit(ImageFit.Cover)
          } else {
            Column() {
              Image($r('app.media.ic_book_open')).width(22).height(22).fillColor(this.txtFaint())
            }
            .width(40).height(54).justifyContent(FlexAlign.Center)
            .backgroundColor(this.inputBg())
            .borderRadius(2)
          }
          Column({ space: 2 }) {
            Text(e.title)
              .fontSize(13).fontColor(this.txtPri()).maxLines(1)
            Text(this.bmEntryInfo(e))
              .fontSize(11).fontColor(this.txtHint()).maxLines(2)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Text('\u2716')
            .fontSize(14).fontColor(this.txtFaint()).margin({ right: 4 })
            .onClick(() => {
              this.deleteBmEntry(e);
            })
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 8, bottom: 8 })
        .backgroundColor(this.inputBg())
        .borderRadius(6)
        .onClick(() => {
          this.openBmEntry(e);
        })
    }, (e: BmEntry) => e.date + (e.isNote ? '_n' : '_b'))
  }
  /** Modal overlay: network library (OPDS 网上书库 + WebDAV 云盘; OPDS in Phase 5). */
  @Builder
  buildNetworkOverlay() {
    Column() {
      /* 2026-09-18: dedicated browse page (Android OpdsFragment2 parity):
         back arrow + target server name; no protocol switcher */
      Row() {
        Text('\u2039')
          .fontSize(24).fontColor(this.txtPri()).width(40).height(36).textAlign(TextAlign.Center)
          .onClick(() => {
            this.activeOverlay = 0;
          })
        Text(this.netBrowseTitle.length > 0 ? this.netBrowseTitle : $r('app.string.sec_online'))
          .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .maxLines(1).textAlign(TextAlign.Center).layoutWeight(1)
        Text('\u2716')
          .fontSize(18).fontColor(this.txtHint()).width(36).height(36).textAlign(TextAlign.Center)
          .onClick(() => {
            this.activeOverlay = 0;
          })
      }
      .width('100%').padding({ left: 4, right: 6, top: 8 })
      Divider().color(this.divColor())

      if (this.netSection === 0) {
        this.buildOpdsPanel()
      } else if (this.netSection === 1) {
        this.buildWebdavPanel()
      } else if (this.netSection === 2) {
        this.buildSmbPanel()
      } else {
        this.buildSftpPanel()
      }
    }
    .width('100%').height('100%')
    .backgroundColor(this.pageBg())
  }

  /** OPDS 目录 panel (built-in catalogs + drill-down feeds + download). */
  @Builder
  buildOpdsPanel() {
    Column() {
      if (this.opdsStack.length === 0) {
        /* preset home */
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.opdsServers, (s: OpdsServer) => {
              Row() {
                Text('\u{1F4D6}').fontSize(18)
                Column({ space: 2 }) {
                  Text(s.name).fontSize(13).fontColor(this.txtPri()).maxLines(1)
                  Text(s.url).fontSize(9).fontColor(this.txtFaint()).maxLines(1)
                }
                .layoutWeight(1).alignItems(HorizontalAlign.Start).margin({ left: 10 })
                Text('\u203A').fontSize(16).fontColor(this.txtFaint())
              }
              .width('94%').padding(10).backgroundColor(this.inputBg()).borderRadius(8)
              .onClick(() => {
                this.opdsOpen(s.url);
              })
            }, (s: OpdsServer) => s.url)
            Row({ space: 8 }) {
              TextInput({ placeholder: $r('app.string.opds_custom'), text: this.opdsUrl })
                .fontSize(12).height(34).layoutWeight(1)
                .onChange((v: string) => {
                  this.opdsUrl = v;
                })
              Button($r('app.string.common_open'))
                .fontSize(12).height(34).backgroundColor(this.thm()).fontColor(Color.White)
                .onClick(() => {
                  this.opdsOpen(this.opdsUrl);
                })
            }
            .width('94%')
          }
          .width('100%').padding({ top: 10 })
        }
        .layoutWeight(1).width('100%')
      } else {
        /* feed drill-down */
        Row({ space: 6 }) {
          Button($r('app.string.opds_back'))
            .fontSize(12).height(30).backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.opdsBack();
            })
          Text(this.opdsStatus)
            .fontSize(11).fontColor(this.txtHint()).layoutWeight(1).maxLines(1)
        }
        .width('94%').margin({ top: 8 })
        /* P2: server-side search (feed rel=search) */
        if (this.opdsSearchHref.length > 0) {
          Row({ space: 6 }) {
            TextInput({ placeholder: $r('app.string.opds_search_hint'), text: this.opdsSearchQuery })
              .fontSize(12).height(34).layoutWeight(1)
              .id('opds_search_input')
              .onChange((v: string) => {
                this.opdsSearchQuery = v;
              })
              .onSubmit(() => {
                this.opdsSearch();
              })
            Button($r('app.string.common_search'))
              .fontSize(12).height(34).backgroundColor(this.thm()).fontColor(Color.White)
              .id('opds_btn_search')
              .onClick(() => {
                this.opdsSearch();
              })
          }
          .width('94%').margin({ top: 4 })
        }

        Scroll() {
          Column({ space: 6 }) {
            ForEach(this.opdsEntries, (e: OpdsEntry) => {
              Row() {
                Text(e.isSub ? '\u{1F4C1}' : '\u{1F4C4}').fontSize(16)
                Column({ space: 2 }) {
                  Text(e.title.length > 26 ? e.title.substring(0, 26) + '\u2026' : e.title)
                    .fontSize(13).fontColor(this.txtPri()).maxLines(1)
                  if (e.author.length > 0) {
                    Text(e.author + (e.language.length > 0 ? ' · ' + e.language : '')
                      + (e.category.length > 0 ? ' · ' + e.category : ''))
                      .fontSize(9).fontColor(this.txtMid()).maxLines(1)
                  }
                  if (e.summary.length > 0) {
                    Text(e.summary.length > 40 ? e.summary.substring(0, 40) + '\u2026' : e.summary)
                      .fontSize(9).fontColor(this.txtFaint()).maxLines(1)
                  }
                }
                .layoutWeight(1).alignItems(HorizontalAlign.Start).margin({ left: 8 })
                if (!e.isSub) {
                  Button('\u2B07').width(34).height(28).fontSize(12)
                    .onClick(() => {
                      this.opdsDownload(e);
                    })
                }
              }
              .width('94%').padding(8).backgroundColor(this.inputBg()).borderRadius(6)
              .onClick(() => {
                this.opdsOpenEntry(e);
              })
            }, (e: OpdsEntry) => e.href + '_' + e.title)
            if (this.opdsNextHref.length > 0) {
              Row({ space: 8 }) {
                Text('\u21E3').fontSize(14).fontColor(this.thm())
                Text($r('app.string.opds_next_page'))
                  .fontSize(13).fontColor(this.thm()).layoutWeight(1)
              }
              .width('94%').padding(10).backgroundColor(this.inputBg()).borderRadius(6)
              .id('opds_next_page')
              .onClick(() => {
                this.opdsNext();
              })
            }
          }
          .width('100%').padding({ top: 6 })
        }
        .layoutWeight(1).width('100%')
      }
    }
    .width('100%').layoutWeight(1)
  }

  /** WebDAV 云盘 panel. */
  @Builder
  buildWebdavPanel() {
    Column() {
      /* 2026-09-18: no manual URL form — entry is always a saved-server row
         (auto-connected, Android OpdsFragment2 parity); status + list remain */
      Text(this.webdavStatus)
        .fontSize(12).fontColor(this.txtMid())
        .width('90%').margin({ top: 10 }).textAlign(TextAlign.Center)

      if (this.webdavProgress >= 0) {
        Text(`Downloading ${this.webdavDownloading} ${this.webdavProgress}%`)
          .fontSize(11).fontColor('#3949AB').width('90%')
        Progress({ value: this.webdavProgress, total: 100 })
          .width('90%').height(6).margin({ top: 4 })
      }

      if (this.webdavPath.length > 0) {
        Row() {
          Text($r('app.string.dav_up')).fontSize(13).fontColor('#3949AB')
          Text(this.webdavPath).fontSize(11).fontColor(this.txtHint()).margin({ left: 10 }).layoutWeight(1).maxLines(1)
        }
        .width('90%').padding({ top: 6, bottom: 6 })
        .onClick(() => {
          this.davUp();
        })
      }

      this.davActionRow()

      if (this.webdavDirs.length === 0 && this.webdavFiles.length === 0 && !this.webdavConnecting) {
        Text($r('app.string.dav_empty_hint'))
          .fontSize(13).fontColor(this.txtHint()).margin({ top: 24 })
      }

      if (this.webdavDirs.length > 0 || this.webdavFiles.length > 0) {
        if (this.remoteSelMode && this.remoteSelPanel === 'webdav') {
          this.remoteSelToolbar()
        }
        List() {
          ForEach(this.webdavDirs, (dir: string) => {
            ListItem() {
              Row() {
                Text('\u{1F4C1}').fontSize(14).margin({ right: 8 })
                Text(dir).fontSize(13).layoutWeight(1).fontColor('#3949AB')
              }
              .width('90%').padding({ top: 6, bottom: 6 })
              .onClick(() => {
                this.davOpenDir(dir + '/');
              })
              .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
                this.davDirMenu(dir);
              }))
            }
          }, (dir: string) => 'd_' + dir)
          ForEach(this.webdavFiles, (file: string) => {
            ListItem() {
              Row() {
                if (this.remoteSelMode && this.remoteSelPanel === 'webdav') {
                  Text(this.remoteSelKeys.includes(file) ? '☑' : '☐')
                    .fontSize(15).fontColor(this.thm()).margin({ right: 8 })
                }
                Text('\u{1F4C4}').fontSize(14).margin({ right: 8 })
                Text(file).fontSize(13).layoutWeight(1).maxLines(1)
                if (!(this.remoteSelMode && this.remoteSelPanel === 'webdav')) {
                  Button('\u2B07')
                    .width(32).height(28).fontSize(12)
                    .onClick(() => {
                      this.webdavDownload(file);
                    })
                }
              }
              .width('90%').padding({ top: 6, bottom: 6 })
              .onClick(() => {
                if (this.remoteSelMode && this.remoteSelPanel === 'webdav') {
                  this.remoteSelToggle(file);
                  return;
                }
                /* Round 8: online-open first (streaming), download fallback by tier */
                this.remoteOpenOrDownload(file);
              })
              .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
                this.remoteSelEnter('webdav', file);
              }))
            }
          }, (file: string) => file)
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%').layoutWeight(1)
  }


  /* ---- B2: shared WebDAV action row + write dialogs ---- */
  @Builder
  davActionRow() {
    Column() {
      Row({ space: 12 }) {
        Text($r('app.string.dav_new_dir'))
          .fontSize(12).fontColor(this.thm()).id('dav_new_dir')
          .onClick(() => {
            this.davNewName = '';
            this.davOpMsg = '';
            this.showDavNewDir = true;
          })
        Text($r('app.string.dav_upload'))
          .fontSize(12).fontColor('#2a7').id('dav_upload')
          .onClick(() => {
            this.doDavUpload();
          })
        Text($r('app.string.dav_refresh'))
          .fontSize(12).fontColor('#1a6aa8').id('dav_refresh')
          .onClick(() => {
            this.webdavConnect();
          })
        Blank()
        if (this.davBusy) {
          Text($r('app.string.dav_working')).fontSize(11).fontColor(this.txtFaint())
        }
      }
      .width('90%')
      .padding({ top: 4, bottom: 4 })

      if (this.davOpMsg.length > 0) {
        Text(this.davOpMsg)
          .fontSize(11)
          .fontColor(this.davOpOk ? '#2a7' : '#e57373')
          .width('90%').maxLines(2)
      }
      if (this.webdavProgress >= 0 && this.davUploadingName.length > 0) {
        Text('\u2191 ' + this.davUploadingName + ' ' + this.webdavProgress + '%')
          .fontSize(11).fontColor('#3949AB').width('90%')
        Progress({ value: this.webdavProgress, total: 100 })
          .width('90%').height(6).margin({ top: 2, bottom: 2 })
      }
    }
    .width('100%')
  }

  @Builder
  buildDavNewDirDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => { this.showDavNewDir = false; })
      Column({ space: 10 }) {
        Text($r('app.string.dav_new_dir')).fontSize(16).fontWeight(FontWeight.Bold)
        TextInput({ text: this.davNewName, placeholder: $r('app.string.dav_name_hint') })
          .fontSize(13).height(38).width('100%').id('dav_new_name')
          .onChange((v: string) => { this.davNewName = v; })
        Row({ space: 10 }) {
          Button($r('app.string.common_cancel')).layoutWeight(1).height(36)
            .backgroundColor('#e0e0e0').fontColor('#333')
            .onClick(() => { this.showDavNewDir = false; })
          Button($r('app.string.common_ok')).layoutWeight(1).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .id('dav_new_ok')
            .onClick(() => { this.doDavMkdir(); })
        }.width('100%')
      }
      .width('78%').padding(16).backgroundColor(this.cardBg()).borderRadius(10)
    }
    .width('100%').height('100%')
  }

  @Builder
  buildDavRenameDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => { this.showDavRename = false; })
      Column({ space: 10 }) {
        Text($r('app.string.common_rename')).fontSize(16).fontWeight(FontWeight.Bold)
        TextInput({ text: this.davRenameTo, placeholder: $r('app.string.dav_name_hint') })
          .fontSize(13).height(38).width('100%').id('dav_rename_input')
          .onChange((v: string) => { this.davRenameTo = v; })
        if (this.davRenameIsDir) {
          Text($r('app.string.dav_delete_dir'))
            .fontSize(12).fontColor('#e57373').id('dav_rename_delete')
            .onClick(() => {
              this.showDavRename = false;
              this.davDeleteTargets = [this.davRenameSrc];
              this.davDeleteIsDir = true;
              this.davOpMsg = '';
              this.showDavDelete = true;
            })
        }
        Row({ space: 10 }) {
          Button($r('app.string.common_cancel')).layoutWeight(1).height(36)
            .backgroundColor('#e0e0e0').fontColor('#333')
            .onClick(() => { this.showDavRename = false; })
          Button($r('app.string.common_ok')).layoutWeight(1).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .id('dav_rename_ok')
            .onClick(() => { this.doDavRename(); })
        }.width('100%')
      }
      .width('78%').padding(16).backgroundColor(this.cardBg()).borderRadius(10)
    }
    .width('100%').height('100%')
  }

  @Builder
  buildDavDeleteDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => { this.showDavDelete = false; })
      Column({ space: 10 }) {
        Text($r('app.string.common_delete')).fontSize(16).fontWeight(FontWeight.Bold)
        Text(this.L($r('app.string.dav_confirm_delete'))
          .replace('%d', String(this.davDeleteTargets.length)))
          .fontSize(13).fontColor('#666').textAlign(TextAlign.Center)
        Row({ space: 10 }) {
          Button($r('app.string.common_cancel')).layoutWeight(1).height(36)
            .backgroundColor('#e0e0e0').fontColor('#333')
            .onClick(() => { this.showDavDelete = false; })
          Button($r('app.string.common_delete')).layoutWeight(1).height(36)
            .backgroundColor('#e57373').fontColor(Color.White)
            .id('dav_delete_ok')
            .onClick(() => { this.doDavDelete(); })
        }.width('100%')
      }
      .width('78%').padding(16).backgroundColor(this.cardBg()).borderRadius(10)
    }
    .width('100%').height('100%')
  }


  /** 0.9.73 P2-7: archive entry browser (libarchive list -> extract -> open). */
  @Builder
  buildArchiveBrowser() {
    Column() {
      Text(this.archivePath.substring(this.archivePath.lastIndexOf('/') + 1))
        .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
        .margin({ top: 16, bottom: 4 }).maxLines(1)
      Text(`压缩包内 ${this.archiveEntries.length} 项`)
        .fontSize(10).fontColor(this.txtFaint()).margin({ bottom: 8 })
      Divider().color(this.divColor())
      if (this.archiveBusy) {
        Row({ space: 8 }) {
          Progress({ value: 30, total: 100 }).width(20).height(20)
          Text('正在解包…').fontSize(12).fontColor(this.txtHint())
        }
        .padding(12)
      }
      List() {
        ForEach(this.archiveEntries, (e: ArchiveEntry) => {
          ListItem() {
            Row() {
              Text(e.isDir ? '\u{1F4C1}' : '\u{1F4C4}').fontSize(14).margin({ right: 8 })
              Text(e.name).fontSize(12).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
              if (!e.isDir) {
                Text(this.fmtArchiveSize(e.size)).fontSize(10).fontColor(this.txtFaint())
              }
            }
            .width('100%').padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .onClick(() => {
              if (!e.isDir) {
                this.openArchiveEntry(e);
              }
            })
          }
        }, (e: ArchiveEntry) => e.name)
      }
      .width('100%').layoutWeight(1)
      Button($r('app.string.common_close'))
        .fontSize(13).height(40).width('90%').margin({ top: 8, bottom: 12 })
        .backgroundColor(this.chipBg()).fontColor(this.txtPri())
        .onClick(() => {
          this.showArchiveBrowser = false;
          this.archivePath = '';
          this.archiveEntries = [];
        })
    }
    .width('85%').height('70%')
    .backgroundColor(this.cardBg())
    .borderRadius(12)
    .align(Alignment.Center)
  }

  /** Modal overlay: long-press file/dir operations (open / rename / delete / share). */
  @Builder
  buildFileOpsOverlay() {
    Column() {
      Text(this.opsFile)
        .fontSize(13).fontColor(this.txtPri()).maxLines(1)
        .margin({ top: 16, bottom: 6 })
        .padding({ left: 12, right: 12 })
      Text(this.isBookFile(this.opsFile) ? $r('app.string.browse_books') : $r('app.string.browse_files'))
        .fontSize(10).fontColor(this.txtFaint()).margin({ bottom: 8 })
      Divider().color(this.divColor())
      Row() {
        Text($r('app.string.browse_open')).fontSize(14).fontColor(this.txtPri()).layoutWeight(1).padding({ left: 12 })
        Text('\u203A').fontSize(16).fontColor(this.txtFaint()).margin({ right: 12 })
      }
      .width('100%').height(46)
      .onClick(() => {
        this.showFileOps = false;
        this.activeOverlay = 0;
        this.openBrowseEntry(this.opsFile);
      })
      /* 0.9.73 P2-5: a folder of images opens as a CBZ book */
      if (this.isImageFolder(this.opsFile)) {
        Row() {
          Text('作为书籍打开').fontSize(14).fontColor(this.txtPri()).layoutWeight(1).padding({ left: 12 })
          Text('\u203A').fontSize(16).fontColor(this.txtFaint()).margin({ right: 12 })
        }
        .width('100%').height(46)
        .onClick(() => {
          this.showFileOps = false;
          this.activeOverlay = 0;
          this.openFolderAsBook(this.opsFile);
        })
      }
      /* 0.9.73 P2-7: archive browsing (zip/rar/tar/cbr/cbz) */
      if (this.isArchiveFile(this.opsFile)) {
        Row() {
          Text('浏览压缩包').fontSize(14).fontColor(this.txtPri()).layoutWeight(1).padding({ left: 12 })
          Text('\u203A').fontSize(16).fontColor(this.txtFaint()).margin({ right: 12 })
        }
        .width('100%').height(46)
        .onClick(() => {
          this.showFileOps = false;
          this.activeOverlay = 0;
          this.openArchiveBrowser(this.opsFile);
        })
      }
      Row() {
        Text($r('app.string.browse_rename')).fontSize(14).fontColor(this.txtPri()).layoutWeight(1).padding({ left: 12 })
        Text('\u203A').fontSize(16).fontColor(this.txtFaint()).margin({ right: 12 })
      }
      .width('100%').height(46)
      .onClick(() => {
        this.showRename = true;
        this.activeOverlay = 6;
      })
      Row() {
        Text($r('app.string.browse_delete')).fontSize(14).fontColor('#d32f2f').layoutWeight(1).padding({ left: 12 })
        Text('\u203A').fontSize(16).fontColor(this.txtFaint()).margin({ right: 12 })
      }
      .width('100%').height(46)
      .onClick(() => {
        this.deleteEntry();
        this.activeOverlay = 0;
      })
      Divider().color(this.divColor())
      Button($r('app.string.common_close'))
        .fontSize(13).height(40).width('90%').margin({ top: 8, bottom: 12 })
        .backgroundColor(this.chipBg()).fontColor(this.txtPri())
        .onClick(() => {
          this.showFileOps = false;
          this.activeOverlay = 0;
        })
    }
    .width('80%')
    .backgroundColor(this.cardBg())
    .borderRadius(12)
    .align(Alignment.Center)
  }

  /** Modal overlay: rename the selected file/dir. */
  @Builder
  buildRenameOverlay() {
    Column() {
      Text($r('app.string.common_rename'))
        .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
        .margin({ top: 16, bottom: 12 })
      TextInput({ placeholder: $r('app.string.common_new_name'), text: this.renameInput })
        .fontSize(13).height(38).width('86%')
        .onChange((v: string) => {
          this.renameInput = v;
        })
      Row({ space: 12 }) {
        Button($r('app.string.common_cancel'))
          .fontSize(13).height(36).layoutWeight(1).backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showRename = false;
            this.activeOverlay = 0;
          })
        Button($r('app.string.common_ok'))
          .fontSize(13).height(36).layoutWeight(1).backgroundColor(this.thm()).fontColor(Color.White)
          .onClick(() => {
            this.confirmRename();
            this.activeOverlay = 0;
          })
      }
      .width('86%').margin({ top: 14, bottom: 14 })
    }
    .width('80%')
    .backgroundColor(this.cardBg())
    .borderRadius(12)
    .align(Alignment.Center)
  }

  /** Full-screen app lock overlay (Phase 6): passcode gate. */
  @Builder
  buildLockOverlay() {
    Column() {
      Column() {
        Text('\u{1F512}').fontSize(40)
        Text($r('app.string.about_brand'))
          .fontSize(18).fontWeight(FontWeight.Bold).fontColor(Color.White).margin({ top: 8 })
        Text($r('app.string.lock_title'))
          .fontSize(12).fontColor('#dddddd').margin({ top: 4 })
      }
      .margin({ top: 40 })

      TextInput({ placeholder: $r('app.string.lock_placeholder'), text: this.lockPin })
        .fontSize(14).height(42).width('70%')
        .type(InputType.NUMBER_PASSWORD)
        .onChange((v: string) => {
          this.lockPin = v;
        })
        .margin({ top: 30 })

      Button($r('app.string.common_unlock'))
        .fontSize(14).height(40).width('70%').margin({ top: 16 })
        .backgroundColor(this.thm()).fontColor(Color.White)
        .onClick(() => {
          this.tryUnlock();
        })

      if (this.settings.appLockBiometric && biometricAvailable()) {
        Button($r('app.string.lock_biometric'))
          .fontSize(13).height(38).width('70%').margin({ top: 12 })
          .backgroundColor('#54FFFFFF').fontColor(Color.White)
          .onClick(() => {
            this.tryBiometric();
          })
      }
    }
    .width('100%').height('100%')
    .backgroundColor('#30344d')
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  buildBookmarkTab() {
    Column({ space: 8 }) {
      /* Search bar */
      Row({ space: 8 }) {
        TextInput({ placeholder: $r('app.string.bm_search_placeholder') })
          .fontSize(13)
          .height(34)
          .layoutWeight(1)
          .onChange((value: string) => {
            this.bookmarkFilter = value;
          })
      }
      .width('94%')

      /* Bookmark list */
      Scroll() {
        Column({ space: 6 }) {
          if (this.getFilteredBookmarks().length === 0) {
            Text(this.allBookmarks.length === 0 ? $r('app.string.bm_empty_index') : $r('app.string.bm_no_match'))
              .fontSize(13).fontColor(this.txtFaint())
              .margin({ top: 40 })
          } else {
            ForEach(this.getFilteredBookmarks(), (bm: Bookmark) => {
              Row() {
                Column({ space: 2 }) {
                  Text(bm.label.length > 0 ? bm.label : `第${bm.page + 1} 页`)
                    .fontSize(13).fontColor(this.txtPri()).maxLines(1)
                  Text(bm.path.substring(bm.path.lastIndexOf('/') + 1))
                    .fontSize(11).fontColor(this.txtHint()).maxLines(1)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text('✕')
                  .fontSize(14).fontColor(this.txtFaint())
                  .margin({ right: 8 })
                  .onClick(() => {
                    this.deleteBookmarkEntry(bm);
                  })
              }
              .width('100%')
              .padding({ left: 8, right: 8, top: 8, bottom: 8 })
              .backgroundColor(this.inputBg())
              .borderRadius(6)
              .onClick(() => {
                this.openBookmarkBook(bm);
              })
            }, (bm: Bookmark) => `${bm.path}_${bm.page}`)
          }
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 4 })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ top: 8 })
  }

  /** My Files tab (Android BrowseFragment2): my-files: root (网络书库 + 书库文件夹) or a folder browser. */
  @Builder
  buildBrowseTab() {
    Column({ space: 6 }) {
      if (this.browseCurrentDir.length === 0) {
        this.buildBrowseRoot()
      } else {
        /* folder browser: breadcrumb bar (home / up / path / view) */
        Row({ space: 6 }) {
          /* 2026-09-20 port: Android detached folder page toolbar - back /
           * path / sort / view (home+up merged into back; BACK key too) */
          Button('\u2039').fontSize(18).width(40).height(32).backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.browseHome();
            })
          Text(this.browseCurrentDir.length > 34 ? '\u2026' + this.browseCurrentDir.substring(this.browseCurrentDir.length - 34) : this.browseCurrentDir)
            .fontSize(10).fontColor(this.txtMid()).maxLines(1).layoutWeight(1)
          Button(this.browseSortLabel()).fontSize(11).height(32).backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.browseSortMode = (this.browseSortMode + 1) % 4;
              this.listBrowseDir();
            })
          Button(this.browseViewMode === 0 ? $r('app.string.browse_grid_btn') : $r('app.string.browse_list_btn'))
            .fontSize(10).height(32).backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.browseViewMode = this.browseViewMode === 0 ? 1 : 0;
            })
        }
        .width('96%')

        Scroll() {
          Column({ space: 2 }) {
            ForEach(this.browseDirs, (name: string) => {
              Row() {
                Text('\u{1F4C1}').fontSize(16)
                Text(name).fontSize(13).fontColor(this.txtPri()).margin({ left: 8 }).maxLines(1).layoutWeight(1)
                Text('\u203A').fontSize(16).fontColor(this.txtFaint())
              }
              .width('100%').padding({ left: 8, right: 8, top: 6, bottom: 6 })
              .onClick(() => {
                this.enterBrowseDir(name);
              })
              .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
                this.openOps(name);
              }))
              Divider().color(this.inputBg())
            }, (name: string) => 'd_' + name)

            if (this.browseViewMode === 1) {
              /* list view */
              ForEach(this.browseFiles, (name: string) => {
                Row() {
                  Text('\u{1F4C4}').fontSize(16)
                  Text(name).fontSize(13).fontColor(this.txtPri()).margin({ left: 8 }).maxLines(1).layoutWeight(1)
                }
                .width('100%').padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .onClick(() => {
                  this.openBrowseEntry(name);
                })
                .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
                  this.openOps(name);
                }))
                Divider().color(this.inputBg())
              }, (name: string) => 'f_' + name)
            } else {
              /* grid view */
              Grid() {
                ForEach(this.browseFiles, (name: string) => {
                  GridItem() {
                    Column({ space: 4 }) {
                      Text('\u{1F4C4}').fontSize(32)
                      Text(name.length > 10 ? name.substring(0, 10) + '\u2026' : name)
                        .fontSize(10).fontColor(this.txtSec()).maxLines(1)
                    }
                    .width('100%').padding(8).backgroundColor(this.inputBg()).borderRadius(6)
                    .onClick(() => {
                      this.openBrowseEntry(name);
                    })
                    .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
                      this.openOps(name);
                    }))
                  }
                }, (name: string) => 'g_' + name)
              }
              .columnsTemplate('1fr 1fr 1fr').columnsGap(8).rowsGap(8)
              .width('96%').padding({ top: 4 })
            }

            if (this.browseDirs.length === 0 && this.browseFiles.length === 0) {
              Text($r('app.string.browse_empty')).fontSize(12).fontColor(this.txtFaint()).margin({ top: 40 })
            }
          }
          .width('100%')
        }
        .layoutWeight(1).width('100%')
      }


    }
    .width('100%')
    .height('100%')
    .padding({ top: 8 })
  }

  /** 我的文件 root (Android hr05): OPDS / WebDAV / 书库文件夹 / 搜索 sections. */
  @Builder
  browseSectionHeader(title: string, addKind: number) {
    Row() {
      Text(title)
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.thm())
      Blank()
      if (addKind > 0) {
        Row({ space: 2 }) {
          Text('+').fontSize(16).fontColor(this.thm())
          Text($r('app.string.common_add')).fontSize(14).fontColor(this.thm())
        }
        .onClick(() => {
          if (addKind === 1) {
            this.openOpdsEdit(-1);
          } else if (addKind === 2) {
            /* 0.9.69: Pro gates on the WebDAV/SMB/SFTP add entries
             * (Android BrowseFragment2 buildRemoteNetSection parity); OPDS
             * and local folders stay open. */
            if (this.proNetGate()) {
              this.openDavEdit(-1);
            }
          } else if (addKind === 4) {
            this.openDirPick('libFolder');
          } else if (addKind === 5) {
            if (this.proNetGate()) {
              this.openSmbEdit(-1);
            }
          } else if (addKind === 6) {
            if (this.proNetGate()) {
              this.openSftpEdit(-1);
            }
          }
        })
      }
    }
    .width('94%')
    .padding({ top: 18, bottom: 4 })
  }

  /* ---- Phase 10: OPDS/WebDAV server management (hr05/hr06) ---- */

  private openOpdsEdit(idx: number): void {
    if (idx >= 0 && idx < this.opdsServers.length) {
      const s = this.opdsServers[idx];
      this.opdsEditUrl = s.url;
      this.opdsEditName = s.name;
      this.opdsEditUser = s.user;
      this.opdsEditPass = s.password !== undefined ? s.password : '';
      this.opdsEditTrusted = s.trusted;
      this.opdsEditIdx = idx;
    } else {
      this.opdsEditUrl = '';
      this.opdsEditName = '';
      this.opdsEditUser = '';
      this.opdsEditPass = '';
      this.opdsEditTrusted = false;
      this.opdsEditIdx = -1;
    }
    this.showOpdsEdit = true;
  }

  private saveOpdsEdit(): void {
    if (this.opdsEditUrl.trim().length === 0) {
      this.status = this.L($r('app.string.opds_url_required'));
      return;
    }
    const original: string = this.opdsEditIdx >= 0 && this.opdsEditIdx < this.opdsServers.length
      ? this.opdsServers[this.opdsEditIdx].url : '';
    const s: OpdsServer = {
      url: this.opdsEditUrl.trim(),
      name: this.opdsEditName.trim().length > 0 ? this.opdsEditName.trim() : this.opdsEditUrl.trim(),
      user: this.opdsEditUser.trim(),
      trusted: this.opdsEditTrusted,
      password: this.opdsEditPass
    };
    saveOpdsServer(getContext(this), s, original).then(() => {
      this.showOpdsEdit = false;
      this.loadServers();
      this.status = this.L($r('app.string.opds_saved'));
    }).catch((err: Error): void => {
      this.status = '保存失败：' + err.message;
    });
  }

  private deleteOpdsServerAt(idx: number): void {
    if (idx < 0 || idx >= this.opdsServers.length) {
      return;
    }
    const url = this.opdsServers[idx].url;
    removeOpdsServer(getContext(this), url).then(() => {
      this.loadServers();
      this.status = this.L($r('app.string.opds_deleted'));
    }).catch((err: Error): void => {
      this.status = '删除失败：' + err.message;
    });
  }

  private openDavEdit(idx: number): void {
    if (idx >= 0 && idx < this.davServers.length) {
      const s = this.davServers[idx];
      this.davEditUrl = s.url;
      this.davEditName = s.name;
      this.davEditUser = s.user;
      this.davEditPass = s.password;
      this.davEditTrusted = s.trusted;
      this.davEditStart = s.startPath;
      this.davEditIdx = idx;
    } else {
      this.davEditUrl = 'http://';
      this.davEditName = '';
      this.davEditUser = '';
      this.davEditPass = '';
      this.davEditTrusted = false;
      this.davEditStart = '';
      this.davEditIdx = -1;
    }
    this.showDavEdit = true;
  }

  private saveDavEdit(): void {
    if (this.davEditUrl.trim().length === 0 || this.davEditUrl.trim() === 'http://') {
      this.status = this.L($r('app.string.dav_url_required'));
      return;
    }
    const original: string = this.davEditIdx >= 0 && this.davEditIdx < this.davServers.length
      ? this.davServers[this.davEditIdx].url : '';
    const s: DavServer = {
      url: this.davEditUrl.trim(),
      name: this.davEditName.trim().length > 0 ? this.davEditName.trim() : this.davEditUrl.trim(),
      user: this.davEditUser,
      password: this.davEditPass,
      trusted: this.davEditTrusted,
      startPath: this.davNormStart(this.davEditStart)
    };
    saveDavServer(getContext(this), s, original).then(() => {
      this.showDavEdit = false;
      this.loadServers();
      this.status = this.L($r('app.string.dav_saved'));
    }).catch((err: Error): void => {
      this.status = '保存失败：' + err.message;
    });
  }

  private deleteDavServerAt(idx: number): void {
    if (idx < 0 || idx >= this.davServers.length) {
      return;
    }
    const url = this.davServers[idx].url;
    removeDavServer(getContext(this), url).then(() => {
      if (this.davSelected === idx) {
        this.davSelected = -1;
      }
      this.loadServers();
      this.status = this.L($r('app.string.dav_deleted'));
    }).catch((err: Error): void => {
      this.status = '删除失败：' + err.message;
    });
  }

  /** Normalize a start-directory string to '/a/b' ('' = server root). */
  private davNormStart(p: string): string {
    let s: string = p.trim();
    if (s.length === 0 || s === '/') {
      return '';
    }
    if (!s.startsWith('/')) {
      s = '/' + s;
    }
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /** Percent-encode each segment of a dir path (spaces/CJK break loose URLs);
   *  keeps slashes, guarantees leading + trailing '/'. v0.9.5, Android
   *  WebDavClient encodeIfNeeded parity (50.100 NAS blank-list fix). */
  private davEncodePath(p: string): string {
    const segs: string[] = p.split('/');
    const out: string[] = [];
    for (let i = 0; i < segs.length; i++) {
      if (segs[i].length > 0) {
        out.push(encodeURIComponent(segs[i]));
      }
    }
    if (out.length === 0) {
      return '/';
    }
    return '/' + out.join('/') + '/';
  }

  /** WebDAV config: PROPFIND Depth:0 connectivity test (Android 测试连接 parity). */
  private async davTestConnection(): Promise<void> {
    const base: string = this.davEditUrl.trim().replace(/\/+$/, '');
    if (base.length === 0) {
      promptAction.showToast({ message: $r('app.string.dav_url_required') });
      return;
    }
    try {
      const req = http.createHttp();
      try {
        const hdr: Record<string, string> = { 'Depth': '0' };
        const auth: string = basicAuthHeader(this.davEditUser.trim(), this.davEditPass);
        if (auth.length > 0) {
          hdr['Authorization'] = auth;
        }
        const r = await req.request(base + '/', {
          method: 'PROPFIND' as ESObject as http.RequestMethod,
          header: hdr,
          connectTimeout: 10000,
          readTimeout: 15000
        });
        const code: number = r.responseCode;
        tlog('dav_test_done', 'code=' + code);
        if (code >= 200 && code < 300) {
          promptAction.showToast({ message: $r('app.string.dav_test_ok') });
        } else if (code === 401 || code === 403) {
          promptAction.showToast({ message: $r('app.string.dav_test_auth') });
        } else {
          promptAction.showToast({ message: $r('app.string.dav_test_fail') + ': HTTP ' + code });
        }
      } finally {
        req.destroy();
      }
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.dav_test_fail') });
      tlog('dav_test_done', 'code=-1');
    }
  }

  /** WebDAV config: browse server directories to pick a start dir. */
  private davBrowseOpen(): void {
    if (this.davEditUrl.trim().length === 0) {
      promptAction.showToast({ message: $r('app.string.dav_url_required') });
      return;
    }
    this.davBrowsePath = this.davNormStart(this.davEditStart);
    this.showDavBrowse = true;
    this.davBrowseRefresh();
  }

  private async davBrowseRefresh(): Promise<void> {
    const base: string = this.davEditUrl.trim().replace(/\/+$/, '');
    const url: string = base + (this.davBrowsePath.length > 0 ? this.davEncodePath(this.davBrowsePath) : '');
    const entries: DavListEntry[] | null =
      await webdavListDir(url, this.davEditUser.trim(), this.davEditPass);
    const dirs: string[] = [];
    if (entries !== null) {
      for (let i = 0; i < entries.length; i++) {
        if (entries[i].isDir && entries[i].name.length > 0) {
          dirs.push(entries[i].name);
        }
      }
    }
    dirs.sort();
    this.davBrowseDirs = dirs;
  }

  private davBrowseDrill(name: string): void {
    this.davBrowsePath = this.davBrowsePath + '/' + name;
    this.davBrowseRefresh();
  }

  private davBrowseUp(): void {
    const p: string = this.davBrowsePath.replace(/\/+$/, '');
    const cut: number = p.lastIndexOf('/');
    this.davBrowsePath = cut >= 0 ? p.substring(0, cut) : '';
    this.davBrowseRefresh();
  }

  private davBrowsePick(): void {
    this.davEditStart = this.davBrowsePath;
    this.showDavBrowse = false;
  }

  /** hr05: OPDS server row with edit/delete actions. */
  @Builder
  browseOpdsRow(s: OpdsServer) {
    Row({ space: 12 }) {
      Image($r('app.media.ic_globe'))
        .width(24).height(24).fillColor(this.thm())
      Text(s.name)
        .fontSize(16).fontColor(this.thm()).maxLines(1)
        .layoutWeight(1)
      Image($r('app.media.ic_pencil'))
        .width(20).height(20).fillColor(this.thm())
        .onClick(() => {
          this.openOpdsEdit(this.opdsServers.indexOf(s));
        })
      Image($r('app.media.ic_close'))
        .width(20).height(20).fillColor(this.txtFaint())
        .onClick(() => {
          this.deleteOpdsServerAt(this.opdsServers.indexOf(s));
        })
    }
    .width('94%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .border({ width: { bottom: 0.5 }, color: { bottom: this.divColor() } })
    .onClick(() => {
      this.netSection = 0;
      this.netBrowseTitle = s.name;
      this.opdsOpen(s.url);
      this.activeOverlay = 2;
    })
  }

  private remotePercentOf(uri: string): number {
    const v: number | undefined = this.remotePercents[uri];
    return v !== undefined ? v : 0;
  }

  /** Direct-open formats stream instantly (brand color); heavy ones need download. */
  private isDirectOpenExtCached(ext: string): boolean {
    return isDirectOpenExt(ext);
  }

  /** Protocol-specific icon for a remote uri (v1.3.4: NAS icons per protocol). */
  private remoteProtoIcon(uri: string): Resource {
    const parts = parseRemoteUri(uri);
    if (parts === null) {
      return $r('app.media.ic_cloud');
    }
    if (parts.type === 'smb') {
      return $r('app.media.my_nas_smb');
    }
    if (parts.type === 'sftp') {
      return $r('app.media.my_nas_sftp');
    }
    return $r('app.media.my_nas_webdav');
  }

  /** Host:port of a WebDAV url without scheme/path. */
  private davHostOf(url: string): string {
    let h = url.replace(/^[a-zA-Z]+:\/\//, '');
    const cut = h.indexOf('/');
    if (cut >= 0) {
      h = h.substring(0, cut);
    }
    return h;
  }

  /** 'host \u00b7 startDir' subtitle when a start dir is set (Android remoteAddressLabel). */
  private davRowSubtitle(s: DavServer): string {
    if (s.startPath.length > 0) {
      return this.davHostOf(s.url) + ' \u00b7 ' + s.startPath;
    }
    return s.url;
  }

  /** hr05: WebDAV server row with edit/delete/scan; tap = connect + open cloud panel. */
  @Builder
  browseDavRow(s: DavServer, idx: number) {
    Row({ space: 12 }) {
      Image($r('app.media.my_nas_webdav'))
        .width(24).height(24)
      Text(s.name)
        .fontSize(16).fontColor(this.thm()).maxLines(1)
        .layoutWeight(1)
      Image($r('app.media.ic_refresh'))
        .width(20).height(20).fillColor(this.thm())
        .onClick(() => {
          /* Round 8: scan this server into the remote-book shelf */
          if (!this.proNetGate()) {
            return;
          }
          this.remoteScanServer(s);
        })
      Image($r('app.media.ic_pencil'))
        .width(20).height(20).fillColor(this.thm())
        .onClick(() => {
          if (!this.proNetGate()) {
            return;
          }
          this.openDavEdit(idx);
        })
      Image($r('app.media.ic_close'))
        .width(20).height(20).fillColor(this.txtFaint())
        .onClick(() => {
          this.deleteDavServerAt(idx);
        })
    }
    .width('94%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .border({ width: { bottom: 0.5 }, color: { bottom: this.divColor() } })
    .onClick(() => {
      this.webdavUrl = s.url;
      this.webdavPath = this.davNormStart(s.startPath);
      this.davSelected = idx;
      this.netSection = 1;
      this.netBrowseTitle = s.name;
      this.webdavConnect();
      this.activeOverlay = 2;
    })
  }

  /** hr05: OPDS add/edit dialog (URL + name). */
  @Builder
  buildOpdsEditDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showOpdsEdit = false;
        })
      Column({ space: 12 }) {
        Text(this.opdsEditIdx >= 0 ? $r('app.string.opds_edit') : $r('app.string.opds_add'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        TextInput({ text: this.opdsEditUrl, placeholder: 'https://.../opds/' })
          .fontSize(13).height(38).width('100%')
          .backgroundColor(this.cardBg())
          .border({ width: 1, color: this.divColor() })
          .borderRadius(4)
          .onChange((v: string) => {
            this.opdsEditUrl = v;
          })
        TextInput({ text: this.opdsEditName, placeholder: $r('app.string.opds_name_hint') })
          .fontSize(13).height(38).width('100%')
          .backgroundColor(this.cardBg())
          .border({ width: 1, color: this.divColor() })
          .borderRadius(4)
          .onChange((v: string) => {
            this.opdsEditName = v;
          })
        TextInput({ text: this.opdsEditUser, placeholder: $r('app.string.opds_login_user') })
          .fontSize(13).height(38).width('100%')
          .backgroundColor(this.cardBg())
          .border({ width: 1, color: this.divColor() })
          .borderRadius(4)
          .onChange((v: string) => {
            this.opdsEditUser = v;
          })
        TextInput({ text: this.opdsEditPass, placeholder: $r('app.string.opds_login_pass') })
          .type(InputType.Password)
          .fontSize(13).height(38).width('100%')
          .backgroundColor(this.cardBg())
          .border({ width: 1, color: this.divColor() })
          .borderRadius(4)
          .onChange((v: string) => {
            this.opdsEditPass = v;
          })
        Row({ space: 8 }) {
          Checkbox({ name: 'chk_opds_trusted', group: 'opds' })
            .select(this.opdsEditTrusted)
            .selectedColor(this.thm())
            .onChange((v: boolean) => {
              this.opdsEditTrusted = v;
            })
          Text($r('app.string.opds_trust_cert'))
            .fontSize(12).fontColor(this.txtPri())
        }
        .width('100%')
        Row({ space: 12 }) {
          Blank()
          Button($r('app.string.common_close'))
            .fontSize(14).height(36)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.showOpdsEdit = false;
            })
          Button(this.opdsEditIdx >= 0 ? $r('app.string.common_save') : $r('app.string.common_add'))
            .fontSize(14).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.saveOpdsEdit();
            })
        }
        .width('100%')
      }
      .width('82%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /** P2: 401 login dialog for a protected OPDS catalog. */
  @Builder
  buildOpdsAuthDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showOpdsAuth = false;
          this.opdsPendingEntry = undefined;
        })
      Column({ space: 10 }) {
        Text($r('app.string.opds_login_title'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        Text(this.opdsAuthFailed ? $r('app.string.opds_auth_failed') : this.opdsAuthUrl)
          .fontSize(10).fontColor(this.opdsAuthFailed ? '#E05252' : this.txtHint())
          .width('100%').maxLines(2)
        TextInput({ text: this.opdsAuthUser, placeholder: $r('app.string.opds_login_user') })
          .fontSize(13).height(38).width('100%').id('opds_auth_user')
          .backgroundColor(this.cardBg())
          .onChange((v: string) => {
            this.opdsAuthUser = v;
          })
        TextInput({ text: this.opdsAuthPass, placeholder: $r('app.string.opds_login_pass') })
          .type(InputType.Password)
          .fontSize(13).height(38).width('100%').id('opds_auth_pass')
          .backgroundColor(this.cardBg())
          .onChange((v: string) => {
            this.opdsAuthPass = v;
          })
        Row({ space: 8 }) {
          Checkbox({ name: 'chk_opds_remember', group: 'opds' })
            .select(this.opdsAuthRemember)
            .selectedColor(this.thm())
            .onChange((v: boolean) => {
              this.opdsAuthRemember = v;
            })
          Text($r('app.string.opds_login_remember'))
            .fontSize(12).fontColor(this.txtPri())
        }
        .width('100%')
        Row({ space: 12 }) {
          Blank()
          Button($r('app.string.common_cancel'))
            .fontSize(14).height(36)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.showOpdsAuth = false;
              this.opdsPendingEntry = undefined;
            })
          Button($r('app.string.opds_login_title'))
            .fontSize(14).height(36).id('opds_auth_submit')
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.submitOpdsAuth();
            })
        }
        .width('100%')
      }
      .width('82%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /** hr06: WebDAV add/edit dialog (URL/name/user/password/trust). */
  /** 0.9.53: underline text input (Android AddRemoteDialog EditText style). */
  @Builder
  udInput(text: string, ph: ResourceStr, isPass: boolean, onChange: (v: string) => void) {
    TextInput({ text: text, placeholder: ph })
      .fontSize(14).height(40).width('100%')
      .backgroundColor(Color.Transparent)
      .borderRadius(0)
      .type(isPass ? InputType.Password : InputType.Normal)
      .border({ width: { bottom: 1 }, color: { bottom: this.divColor() } })
      .onChange(onChange)
  }

  /** 0.9.53: centered 测试连接 text link (Android parity). The per-dialog
   * status Text is rendered INLINE by the dialog body (by-value builder
   * params never refresh). idStr: CI control hook (FN-12 taps
   * dav_btn_test on the WebDAV dialog). */
  @Builder
  testLink(idStr: string, onTap: () => void) {
    Text($r('app.string.dav_test'))
      .fontSize(14).fontColor(this.thm())
      .width('100%')
      .textAlign(TextAlign.Center)
      .padding({ top: 4, bottom: 2 })
      .id(idStr)
      .onClick(() => {
        onTap();
      })
  }

  /** 0.9.53: dialog footer 关闭/添加 text buttons (Android parity).
   * idStr: CI control hook (FN-13 taps dav_btn_add on the WebDAV dialog). */
  @Builder
  dialogFooter(onClose: () => void, addLabel: ResourceStr, onAdd: () => void, idStr: string) {
    Row({ space: 24 }) {
      Blank()
      Text($r('app.string.common_close'))
        .fontSize(15).fontColor('#00897B')
        .onClick(() => {
          onClose();
        })
      Text(addLabel)
        .fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.thm())
        .id(idStr)
        .onClick(() => {
          onAdd();
        })
    }
    .width('100%')
  }

  @Builder
  buildDavEditDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showDavEdit = false;
        })
      Column({ space: 12 }) {
        Text(this.davEditIdx >= 0 ? $r('app.string.dav_edit') : $r('app.string.dav_add'))
          .fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        this.udInput(this.davEditUrl, 'http://', false, (v: string) => {
          this.davEditUrl = v;
        })
        this.udInput(this.davEditName, $r('app.string.dav_name_hint'), false, (v: string) => {
          this.davEditName = v;
        })
        this.udInput(this.davEditUser, $r('app.string.common_account'), false, (v: string) => {
          this.davEditUser = v;
        })
        this.udInput(this.davEditPass, $r('app.string.common_password'), true, (v: string) => {
          this.davEditPass = v;
        })
        Row({ space: 10 }) {
          TextInput({ text: this.davEditStart, placeholder: $r('app.string.start_dir_optional') })
            .fontSize(14).height(40).layoutWeight(1)
            .backgroundColor(Color.Transparent)
            .borderRadius(0)
            .border({ width: { bottom: 1 }, color: { bottom: this.divColor() } })
            .onChange((v: string) => {
              this.davEditStart = v;
            })
          Text($r('app.string.dav_browse_dirs'))
            .fontSize(14).fontColor(this.thm())
            .onClick(() => {
              this.davBrowseOpen();
            })
        }
        .width('100%')
        Row({ space: 8 }) {
          Checkbox({ name: 'davTrust' })
            .width(18).height(18)
            .selectedColor(this.thm())
            .select(this.davEditTrusted)
            .onChange((v: boolean) => {
              this.davEditTrusted = v;
            })
          Text($r('app.string.sync_trust_selfsigned')).fontSize(13).fontColor(this.txtPri())
        }
        .width('100%')
        this.testLink('dav_btn_test', (): void => {
          this.davTestConnection();
        })
        this.dialogFooter((): void => {
          this.showDavEdit = false;
        }, this.davEditIdx >= 0 ? $r('app.string.common_save') : $r('app.string.common_add'), (): void => {
          this.saveDavEdit();
        }, 'dav_btn_add')
      }
      .width('82%')
      .padding(16)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /** WebDAV start-directory picker (Android RemoteDirPicker parity). */
  @Builder
  buildDavBrowseDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showDavBrowse = false;
        })
      Column({ space: 10 }) {
        Text($r('app.string.dav_browse_dirs'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        Text('/' + this.davBrowsePath.replace(/^\/+/, ''))
          .fontSize(11).fontColor(this.txtFaint()).maxLines(1).width('100%')
        Scroll() {
          Column() {
            if (this.davBrowseDirs.length === 0) {
              Text($r('app.string.dav_dir_empty'))
                .fontSize(12).fontColor(this.txtFaint())
            }
            ForEach(this.davBrowseDirs, (d: string) => {
              Row({ space: 10 }) {
                Image($r('app.media.ic_folder')).width(18).height(18).fillColor(this.thm())
                Text(d).fontSize(14).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
                Text('›').fontSize(16).fontColor(this.txtFaint())
              }
              .width('100%')
              .padding({ top: 9, bottom: 9 })
              .onClick(() => {
                this.davBrowseDrill(d);
              })
            }, (d: string) => d)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 240 })

        Row({ space: 8 }) {
          Button($r('app.string.dav_dir_up'))
            .fontSize(12).height(34)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.davBrowseUp();
            })
          Blank()
          Button($r('app.string.common_cancel'))
            .fontSize(12).height(34)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.showDavBrowse = false;
            })
          Button($r('app.string.dav_pick_here'))
            .fontSize(12).height(34)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.davBrowsePick();
            })
        }
        .width('100%')
      }
      .width('80%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** 0.9.53: SMB/SFTP 起始目录 remote dir picker (浏览目录, Android parity). */
  private rdpOpen(proto: string): void {
    this.rdpProto = proto;
    this.rdpPath = proto === 'smb' ? this.smbEditStart.trim() : this.sftpEditStart.trim();
    this.showRemoteDirPick = true;
    this.rdpRefresh();
  }

  private rdpJoin(name: string): string {
    if (this.rdpProto === 'smb') {
      return this.rdpPath.length > 0 ? this.rdpPath + '/' + name : name;
    }
    const base: string = this.rdpPath.endsWith('/') ? this.rdpPath : this.rdpPath + '/';
    return base + name;
  }

  private rdpDrill(name: string): void {
    this.rdpPath = this.rdpJoin(name);
    this.rdpRefresh();
  }

  private rdpUp(): void {
    if (this.rdpProto === 'smb') {
      const i: number = this.rdpPath.lastIndexOf('/');
      this.rdpPath = i > 0 ? this.rdpPath.substring(0, i) : '';
    } else {
      let p: string = this.rdpPath;
      if (!p.endsWith('/')) {
        p = p + '/';
      }
      const i: number = p.lastIndexOf('/', p.length - 2);
      p = i >= 0 ? p.substring(0, i + 1) : '/';
      this.rdpPath = p;
    }
    this.rdpRefresh();
  }

  private rdpChoose(): void {
    if (this.rdpProto === 'smb') {
      this.smbEditStart = this.rdpPath;
    } else {
      this.sftpEditStart = this.rdpPath;
    }
    this.showRemoteDirPick = false;
  }

  private async rdpRefresh(): Promise<void> {
    this.rdpDirs = [];
    this.rdpStatus = '加载中...';
    try {
      let entries: DavListEntry[] = [];
      if (this.rdpProto === 'smb') {
        const hp: string = smbHostPort(this.smbEditHost.trim(), parseInt(this.smbEditPort, 10) || 445);
        entries = await smbListDir(hp, this.smbEditShare.trim(), this.rdpPath,
          this.smbEditUser.trim(), this.smbEditDomain.trim(), this.smbEditPass);
      } else {
        const expectFp: string = this.sftpEditIdx >= 0 && this.sftpEditIdx < this.sftpServers.length
          ? this.sftpServers[this.sftpEditIdx].fingerprint : '';
        entries = await sftpListDir(this.sftpEditHost.trim(), parseInt(this.sftpEditPort, 10) || 22,
          this.sftpEditUser.trim(), this.sftpEditPass, this.sftpEditKeyPath.trim(), this.sftpEditKeyPass,
          this.sftpEditTrustAll, expectFp, this.rdpPath.length > 0 ? this.rdpPath : '/');
      }
      const dirs: string[] = [];
      for (let i = 0; i < entries.length; i++) {
        if (entries[i].isDir) {
          dirs.push(entries[i].name);
        }
      }
      dirs.sort();
      this.rdpDirs = dirs;
      this.rdpStatus = dirs.length > 0 ? '' : '无子目录';
    } catch (err) {
      this.rdpStatus = '连接失败';
    }
  }

  /** 0.9.53: remote dir picker dialog (blue breadcrumb bar + dir list + 选择). */
  @Builder
  buildRemoteDirPickDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showRemoteDirPick = false;
        })
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text('\u2039')
            .fontSize(22).fontColor(Color.White)
            .width(36).height(36).textAlign(TextAlign.Center)
            .onClick(() => {
              this.rdpUp();
            })
          Text(this.rdpProto === 'smb' && this.rdpPath.length > 0 ? '/' + this.rdpPath
            : (this.rdpPath.length > 0 ? this.rdpPath : '/'))
            .fontSize(12).fontColor(Color.White).maxLines(1)
            .layoutWeight(1)
          Text('(' + this.rdpDirs.length + ')')
            .fontSize(12).fontColor(Color.White)
        }
        .width('100%')
        .padding({ left: 4, right: 10 })
        .backgroundColor(this.thm())
        .height(42)
        .alignItems(VerticalAlign.Center)
        Scroll() {
          Column() {
            if (this.rdpDirs.length === 0) {
              Text(this.rdpStatus.length > 0 ? this.rdpStatus : '无子目录')
                .fontSize(12).fontColor(this.txtFaint())
                .width('100%').padding(10)
            }
            ForEach(this.rdpDirs, (d: string) => {
              Row({ space: 10 }) {
                Image($r('app.media.ic_folder')).width(22).height(22).fillColor(this.thm())
                Text(d).fontSize(14).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
              }
              .width('100%')
              .padding({ top: 11, bottom: 11 })
              .onClick(() => {
                this.rdpDrill(d);
              })
            }, (d: string) => d)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 260 })
        .width('100%')
        Row({ space: 10 }) {
          Button($r('app.string.common_close'))
            .fontSize(15).height(42).layoutWeight(1)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.showRemoteDirPick = false;
            })
          Button($r('app.string.dirpick_choose'))
            .fontSize(15).height(42).layoutWeight(1)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.rdpChoose();
            })
        }
        .width('100%')
      }
      .width('80%')
      .padding(12)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** Local directory picker dialog (备份配置 folder rows + 书库文件夹 add). */
  @Builder
  buildDirPickDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showDirPick = false;
        })
      Column({ space: 10 }) {
        /* 0.9.53: blue breadcrumb bar (Android ChooserDialogFragment top bar) */
        Row({ space: 8 }) {
          Text('\u2039')
            .fontSize(22).fontColor(Color.White)
            .width(36).height(36).textAlign(TextAlign.Center)
            .onClick(() => {
              this.dirPickUp();
            })
          Text(this.dirPickPath)
            .fontSize(12).fontColor(Color.White).maxLines(1)
            .layoutWeight(1)
          Text('(' + this.dirPickDirs.length + ')')
            .fontSize(12).fontColor(Color.White)
        }
        .width('100%')
        .padding({ left: 4, right: 10 })
        .backgroundColor(this.thm())
        .height(42)
        .alignItems(VerticalAlign.Center)
        Scroll() {
          Column() {
            if (this.dirPickDirs.length === 0) {
              Text('无子文件夹')
                .fontSize(12).fontColor(this.txtFaint())
                .width('100%').padding(10)
            }
            ForEach(this.dirPickDirs, (d: string) => {
              Row({ space: 10 }) {
                Image($r('app.media.ic_folder')).width(22).height(22).fillColor(this.thm())
                Text(d).fontSize(14).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
              }
              .width('100%')
              .padding({ top: 11, bottom: 11 })
              .onClick(() => {
                this.dirPickDrill(d);
              })
            }, (d: string) => d)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 300 })
        .width('100%')
        TextInput({ text: this.dirPickPath, placeholder: ' ' })
          .fontSize(13).height(38).width('100%')
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .border({ width: { bottom: 1 }, color: { bottom: this.divColor() } })
          .onChange((v: string) => {
            this.dirPickPath = v;
          })
        Row({ space: 10 }) {
          Button($r('app.string.common_close'))
            .fontSize(15).height(42).layoutWeight(1)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.showDirPick = false;
            })
          Button($r('app.string.dirpick_choose'))
            .fontSize(15).height(42).layoutWeight(1)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.dirPickHere();
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(12)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** SMB server row: edit/delete/scan; tap = browse panel (netSection 2). */
  @Builder
  browseSmbRow(s: SmbServer, idx: number) {
    Row({ space: 12 }) {
      Image($r('app.media.my_nas_smb'))
        .width(24).height(24)
      Text(s.name)
        .fontSize(16).fontColor(this.thm()).maxLines(1)
        .layoutWeight(1)
      Image($r('app.media.ic_refresh'))
        .width(20).height(20).fillColor(this.thm())
        .onClick(() => {
          if (!this.proNetGate()) {
            return;
          }
          this.remoteScanSmb(s);
        })
      Image($r('app.media.ic_pencil'))
        .width(20).height(20).fillColor(this.thm())
        .onClick(() => {
          if (!this.proNetGate()) {
            return;
          }
          this.openSmbEdit(idx);
        })
      Image($r('app.media.ic_close'))
        .width(20).height(20).fillColor(this.txtFaint())
        .onClick(() => {
          this.deleteSmbServerAt(idx);
        })
    }
    .width('94%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .border({ width: { bottom: 0.5 }, color: { bottom: this.divColor() } })
    .onClick(() => {
      this.smbConnectServer(idx);
    })
  }

  /** SFTP server row: edit/delete/scan; tap = browse panel (netSection 3). */
  @Builder
  browseSftpRow(s: SftpServer, idx: number) {
    Row({ space: 12 }) {
      Image($r('app.media.my_nas_sftp'))
        .width(24).height(24)
      Text(s.name)
        .fontSize(16).fontColor(this.thm()).maxLines(1)
        .layoutWeight(1)
      Image($r('app.media.ic_refresh'))
        .width(20).height(20).fillColor(this.thm())
        .onClick(() => {
          if (!this.proNetGate()) {
            return;
          }
          this.remoteScanSftp(s);
        })
      Image($r('app.media.ic_pencil'))
        .width(20).height(20).fillColor(this.thm())
        .onClick(() => {
          if (!this.proNetGate()) {
            return;
          }
          this.openSftpEdit(idx);
        })
      Image($r('app.media.ic_close'))
        .width(20).height(20).fillColor(this.txtFaint())
        .onClick(() => {
          this.deleteSftpServerAt(idx);
        })
    }
    .width('94%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .border({ width: { bottom: 0.5 }, color: { bottom: this.divColor() } })
    .onClick(() => {
      this.sftpConnectServer(idx);
    })
  }

  /** SMB add/edit dialog (Android AddRemoteDialog fields, port default 445). */
  @Builder
  buildSmbEditDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showSmbEdit = false;
        })
      Column({ space: 12 }) {
        Text(this.smbEditIdx >= 0 ? '编辑 SMB 服务器' : '添加 SMB 服务器')
          .fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        this.udInput(this.smbEditName, $r('app.string.common_name'), false, (v: string) => {
          this.smbEditName = v;
        })
        this.udInput(this.smbEditHost, $r('app.string.host_or_ip'), false, (v: string) => {
          this.smbEditHost = v;
        })
        TextInput({ text: this.smbEditPort, placeholder: '445' })
          .fontSize(14).height(40).width('100%')
          .type(InputType.Number)
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .border({ width: { bottom: 1 }, color: { bottom: this.divColor() } })
          .onChange((v: string) => {
            this.smbEditPort = v;
          })
        this.udInput(this.smbEditShare, $r('app.string.smb_share_hint'), false, (v: string) => {
          this.smbEditShare = v;
        })
        this.udInput(this.smbEditDomain, $r('app.string.smb_domain_hint'), false, (v: string) => {
          this.smbEditDomain = v;
        })
        this.udInput(this.smbEditUser, $r('app.string.common_account'), false, (v: string) => {
          this.smbEditUser = v;
        })
        this.udInput(this.smbEditPass, $r('app.string.common_password'), true, (v: string) => {
          this.smbEditPass = v;
        })
        Row({ space: 10 }) {
          TextInput({ text: this.smbEditStart, placeholder: $r('app.string.start_dir_optional') })
            .fontSize(14).height(40).layoutWeight(1)
            .backgroundColor(Color.Transparent)
            .borderRadius(0)
            .border({ width: { bottom: 1 }, color: { bottom: this.divColor() } })
            .onChange((v: string) => {
              this.smbEditStart = v;
            })
          Text($r('app.string.dav_browse_dirs'))
            .fontSize(14).fontColor(this.thm())
            .onClick(() => {
              this.rdpOpen('smb');
            })
        }
        .width('100%')
        Row({ space: 8 }) {
          Checkbox({ name: 'smbTrust' })
            .width(18).height(18)
            .selectedColor(this.thm())
            .select(this.smbEditTrustAll)
            .onChange((v: boolean) => {
              this.smbEditTrustAll = v;
            })
          Text($r('app.string.smb_sftp_trust')).fontSize(13).fontColor(this.txtPri())
        }
        .width('100%')
        this.testLink('smb_btn_test', (): void => {
          this.smbTestConnect();
        })
        if (this.smbTestStatus.length > 0) {
          Text(this.smbTestStatus)
            .fontSize(11).fontColor(this.txtMid())
            .width('100%')
            .textAlign(TextAlign.Center)
        }
        this.dialogFooter((): void => {
          this.showSmbEdit = false;
        }, this.smbEditIdx >= 0 ? $r('app.string.common_save') : $r('app.string.common_add'), (): void => {
          this.saveSmbEdit();
        }, '')
      }
      .width('82%')
      .padding(16)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /** SFTP add/edit dialog (key auth + trustAll, port default 22). */
  @Builder
  buildSftpEditDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showSftpEdit = false;
        })
      Column({ space: 12 }) {
        Text(this.sftpEditIdx >= 0 ? '编辑 SFTP 服务器' : '添加 SFTP 服务器')
          .fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        this.udInput(this.sftpEditName, $r('app.string.common_name'), false, (v: string) => {
          this.sftpEditName = v;
        })
        this.udInput(this.sftpEditHost, $r('app.string.host_or_ip'), false, (v: string) => {
          this.sftpEditHost = v;
        })
        TextInput({ text: this.sftpEditPort, placeholder: '22' })
          .fontSize(14).height(40).width('100%')
          .type(InputType.Number)
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .border({ width: { bottom: 1 }, color: { bottom: this.divColor() } })
          .onChange((v: string) => {
            this.sftpEditPort = v;
          })
        this.udInput(this.sftpEditUser, $r('app.string.common_account'), false, (v: string) => {
          this.sftpEditUser = v;
        })
        this.udInput(this.sftpEditPass, $r('app.string.common_password'), true, (v: string) => {
          this.sftpEditPass = v;
        })
        this.udInput(this.sftpEditKeyPath, $r('app.string.key_path_hint'), false, (v: string) => {
          this.sftpEditKeyPath = v;
        })
        this.udInput(this.sftpEditKeyPass, $r('app.string.key_pass_hint'), false, (v: string) => {
          this.sftpEditKeyPass = v;
        })
        Row({ space: 10 }) {
          TextInput({ text: this.sftpEditStart, placeholder: $r('app.string.start_dir_optional') })
            .fontSize(14).height(40).layoutWeight(1)
            .backgroundColor(Color.Transparent)
            .borderRadius(0)
            .border({ width: { bottom: 1 }, color: { bottom: this.divColor() } })
            .onChange((v: string) => {
              this.sftpEditStart = v;
            })
          Text($r('app.string.dav_browse_dirs'))
            .fontSize(14).fontColor(this.thm())
            .onClick(() => {
              this.rdpOpen('sftp');
            })
        }
        .width('100%')
        Row({ space: 8 }) {
          Checkbox({ name: 'sftpTrust' })
            .width(18).height(18)
            .selectedColor(this.thm())
            .select(this.sftpEditTrustAll)
            .onChange((v: boolean) => {
              this.sftpEditTrustAll = v;
            })
          Text($r('app.string.smb_sftp_trust')).fontSize(13).fontColor(this.txtPri())
        }
        .width('100%')
        this.testLink('sftp_btn_test', (): void => {
          this.sftpTestConnect();
        })
        if (this.sftpTestStatus.length > 0) {
          Text(this.sftpTestStatus)
            .fontSize(11).fontColor(this.txtMid())
            .width('100%')
            .textAlign(TextAlign.Center)
        }
        this.dialogFooter((): void => {
          this.showSftpEdit = false;
        }, this.sftpEditIdx >= 0 ? $r('app.string.common_save') : $r('app.string.common_add'), (): void => {
          this.saveSftpEdit();
        }, '')
      }
      .width('82%')
      .padding(16)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
    .width('100%').height('100%')
  }

  /* ---- 0.9.19: remote multi-select batch download (Android 10-01 parity) ---- */
  @Builder
  remoteSelToolbar() {
    Row({ space: 12 }) {
      Text(this.L($r('app.string.net_sel_n')).replace('%d', String(this.remoteSelKeys.length)))
        .fontSize(12).fontColor(this.txtFaint()).layoutWeight(1)
      Text($r('app.string.net_sel_all'))
        .fontSize(13).fontColor(this.thm())
        .onClick(() => { this.remoteSelAll(); })
      Text($r('app.string.common_download'))
        .fontSize(13).fontColor('#2a7')
        .onClick(() => { this.remoteBatchStart(); })
      if (this.remoteSelPanel === 'smb' || this.remoteSelPanel === 'sftp') {
        Text($r('app.string.common_delete'))
          .fontSize(13).fontColor('#e57373')
          .id('net_batch_delete')
          .onClick(() => {
            if (this.remoteSelKeys.length > 0) {
              this.netKind = this.remoteSelPanel;
              this.netDeleteTargets = this.remoteSelKeys.slice();
              this.netDeleteIsDir = false;
              this.netOpMsg = '';
              this.showNetDelete = true;
            }
          })
        if (this.remoteSelKeys.length === 1) {
          Text($r('app.string.common_rename'))
            .fontSize(13).fontColor(this.thm())
            .id('net_batch_rename')
            .onClick(() => {
              this.netKind = this.remoteSelPanel;
              this.netRenameSrc = this.remoteSelKeys[0];
              this.netRenameTo = this.netRenameSrc;
              this.netRenameIsDir = false;
              this.netOpMsg = '';
              this.showNetRename = true;
            })
        }
      }
      if (this.remoteSelPanel === 'webdav') {
        Text($r('app.string.common_delete'))
          .fontSize(13).fontColor('#e57373')
          .id('dav_batch_delete')
          .onClick(() => {
            if (this.remoteSelKeys.length > 0) {
              this.davDeleteTargets = this.remoteSelKeys.slice();
              this.davDeleteIsDir = false;
              this.davOpMsg = '';
              this.showDavDelete = true;
            }
          })
        if (this.remoteSelKeys.length === 1) {
          Text($r('app.string.common_rename'))
            .fontSize(13).fontColor(this.thm())
            .id('dav_batch_rename')
            .onClick(() => {
              this.davRenameSrc = this.remoteSelKeys[0];
              this.davRenameIsDir = false;
              this.davRenameTo = this.davRenameSrc;
              this.davOpMsg = '';
              this.showDavRename = true;
            })
        }
      }
      Text($r('app.string.common_cancel'))
        .fontSize(13).fontColor('#e57373')
        .onClick(() => { this.remoteSelCancel(); })
    }
    .width('90%')
    .padding({ top: 6, bottom: 6 })
  }

  private remoteSelEnter(panel: string, name: string): void {
    this.remoteSelPanel = panel;
    this.remoteSelKeys = [name];
    this.remoteSelMode = true;
  }

  private remoteSelToggle(name: string): void {
    const keys: string[] = this.remoteSelKeys.slice();
    const i: number = keys.indexOf(name);
    if (i >= 0) {
      keys.splice(i, 1);
    } else {
      keys.push(name);
    }
    this.remoteSelKeys = keys;
  }

  private remoteSelAll(): void {
    const keys: string[] = [];
    if (this.remoteSelPanel === 'webdav') {
      for (let i = 0; i < this.webdavFiles.length; i++) {
        keys.push(this.webdavFiles[i]);
      }
    } else if (this.remoteSelPanel === 'smb') {
      for (let i = 0; i < this.smbEntries.length; i++) {
        if (!this.smbEntries[i].isDir) {
          keys.push(this.smbEntries[i].name);
        }
      }
    } else {
      for (let i = 0; i < this.sftpEntries.length; i++) {
        if (!this.sftpEntries[i].isDir) {
          keys.push(this.sftpEntries[i].name);
        }
      }
    }
    this.remoteSelKeys = keys;
  }

  private remoteSelCancel(): void {
    this.remoteSelMode = false;
    this.remoteSelKeys = [];
    this.remoteSelPanel = '';
  }

  private async remoteBatchStart(): Promise<void> {
    if (this.remoteSelKeys.length === 0) {
      promptAction.showToast({ message: '请先勾选要下载的文件' });
      return;
    }
    /* 0.9.75 P1: public download mode writes there directly; otherwise the
     * picker starts at the persistent library root. */
    if (this.settings.downloadLocation === 1 && publicDownloadSupported()) {
      let granted: boolean = false;
      try {
        granted = await requestPublicDownloadPermission(getContext(this) as common.UIAbilityContext);
      } catch (e) {
        granted = false;
      }
      if (granted) {
        const dir: string = publicDownloadDir();
        if (dir.length > 0) {
          this.remoteBatchDownload(dir);
          return;
        }
      }
      promptAction.showToast({ message: this.L($r('app.string.set_dl_public_unsupported')) });
    }
    this.openDirPick('remoteBatch');
  }

  /* Fetch every selected file through the whole-book pipeline (block cache is
   * reused by later opens) and copy the result into the chosen directory. */
  private async remoteBatchDownload(targetDir: string): Promise<void> {
    if (this.remoteBatchBusy) {
      return;
    }
    const names: string[] = this.remoteSelKeys.slice();
    const panel: string = this.remoteSelPanel;
    this.remoteSelCancel();
    if (names.length === 0) {
      return;
    }
    this.remoteBatchBusy = true;
    const ctx = getContext(this);
    const settings = await loadRemoteCacheSettings(ctx);
    const exported: string[] = [];
    let ok = 0;
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      try {
        let source: RemoteFileSource;
        let uri: string;
        if (panel === 'webdav') {
          const server: DavServer | undefined = this.davServers[this.davSelected];
          if (server === undefined) {
            throw new Error('no server selected');
          }
          const fileUrl: string = this.webdavDirUrl() + encodeURIComponent(name);
          uri = buildRemoteUri('webdav', await serverIdOf(this.webdavUrl), fileUrl);
          source = new WebDavFileSource(fileUrl, server.user, server.password,
            settings.retryCount, settings.retryIntervalMs);
        } else if (panel === 'smb') {
          const srv = this.smbServers[this.smbSelected];
          if (srv === undefined) {
            throw new Error('no server selected');
          }
          const relPath: string = (this.smbPath.length > 0 ? this.smbPath + '/' : '') + name;
          const fileUrl: string = `${smbHostPort(srv.host, srv.port)}|${srv.share}|${relPath}`;
          uri = buildRemoteUri('smb', await serverIdOf(smbHostPort(srv.host, srv.port)), fileUrl);
          source = new SmbFileSource(smbHostPort(srv.host, srv.port), srv.share, relPath,
            srv.user, srv.domain, srv.password);
        } else {
          const srv2 = this.sftpServers[this.sftpSelected];
          if (srv2 === undefined) {
            throw new Error('no server selected');
          }
          const path: string = (this.sftpPath === '/' ? '' : this.sftpPath) + '/' + name;
          const fileUrl: string = `${sftpHostPort(srv2.host, srv2.port)}|${path}`;
          uri = buildRemoteUri('sftp', await serverIdOf(sftpHostPort(srv2.host, srv2.port)), fileUrl);
          source = new SftpFileSource(srv2.host, srv2.port, srv2.user, srv2.password, srv2.keyPath,
            srv2.keyPass, srv2.trustAll, srv2.fingerprint);
          (source as SftpFileSource).openPath = path;
        }
        this.webdavDownloading = `(${i + 1}/${names.length}) ${name}`;
        this.webdavProgress = 0;
        const ext: string = fileExtOf(name);
        const session = new RemoteSession(ctx, uri, await sha256Hex(uri), source, settings);
        const probe = await source.probe();
        if (probe === null) {
          throw new Error('probe failed');
        }
        /* 0.9.44: block size follows the reader-session rule (android
         * BlockCacheStore parity: page formats 64KB, everything else 1MB).
         * The old direct/simple split fought RemoteSession.open's
         * blockSize meta: the same book flipped block sizes between
         * download and stream paths and wiped the cache (txt joining
         * DIRECT made this hot). */
        await session.store.loadOrCreate(probe.size, probe.versionTag,
          isPageFormatExt(ext) ? 64 * 1024 : 1024 * 1024);
        const localPath: string = await fetchWholeBookToCache(session, ext, (p: number) => {
          this.webdavProgress = p;
          this.webdavDownloading = `(${i + 1}/${names.length}) ${name}`;
        });
        const dest: string = uniquePathInDir(targetDir, name);
        await fs.copyFile(localPath, dest);
        exported.push(dest);
        const book: RecentBook = {
          path: dest,
          title: name,
          page: 0,
          totalPages: 0,
          lastRead: new Date().toISOString(),
          star: false,
          coverPath: '',
          author: '',
          tags: [],
          series: '',
          genre: '',
          status: 0
        };
        await saveRecentBook(ctx, book);
        ok++;
        this.webdavStatus = `已下载 ${i + 1}/${names.length}，成功 ${ok}`;
      } catch (_e) {
        this.webdavStatus = `下载失败: ${name}`;
      }
    }
    this.webdavProgress = -1;
    this.webdavDownloading = '';
    this.remoteBatchBusy = false;
    await this.loadLibrary();
    if (this.settings.downloadLocation === 2 && exported.length > 0) {
      const zipName: string = 'HowRead-books-' + new Date().toISOString().substring(0, 10) + '.zip';
      const uri: string = await exportBooksZip(ctx, exported, zipName);
      if (uri.length > 0) {
        const short: string = uri.substring(uri.lastIndexOf('/') + 1);
        promptAction.showToast({
          message: this.L($r('app.string.export_done_fmt')).replace('%s', short)
        });
      }
    }
    promptAction.showToast({ message: `已下载 ${names.length} 本，成功 ${ok}，保存于 ${targetDir}` });
  }

  /* ---- B1: SMB/SFTP write operations ---- */

  private smbTarget(): SmbTarget {
    const s = this.smbServers[this.smbSelected];
    const t: SmbTarget = {
      server: smbHostPort(s.host, s.port), share: s.share,
      user: s.user, domain: s.domain, password: s.password
    };
    return t;
  }

  private sftpTarget(): SftpTarget {
    const s = this.sftpServers[this.sftpSelected];
    const t: SftpTarget = {
      host: s.host, port: s.port, user: s.user, password: s.password,
      keyPath: s.keyPath, keyPass: s.keyPass, trustAll: s.trustAll, fingerprint: s.fingerprint
    };
    return t;
  }

  /** Full remote path of a child name inside the current directory. */
  private netPathOf(name: string): string {
    if (this.netKind === 'smb') {
      return this.smbPath.length > 0 ? this.smbPath + '/' + name : name;
    }
    return this.sftpPath === '/' ? '/' + name : this.sftpPath + '/' + name;
  }

  private netNameBad(name: string): boolean {
    return name.indexOf('/') >= 0 || name.indexOf('\\') >= 0 || name === '.' || name === '..';
  }

  private refreshNet(): void {
    if (this.netKind === 'smb') {
      this.smbBrowse(this.smbPath);
    } else {
      this.sftpBrowse(this.sftpPath);
    }
  }

  private netDirMenu(name: string, isSmb: boolean): void {
    this.netKind = isSmb ? 'smb' : 'sftp';
    this.netRenameSrc = name;
    this.netRenameTo = name;
    this.netRenameIsDir = true;
    this.netOpMsg = '';
    this.showNetRename = true;
    tlog('net_dir_menu', this.netKind + ':' + name);
  }

  private async doNetMkdir(): Promise<void> {
    const name: string = this.netNewName.trim();
    if (name.length === 0 || this.netBusy) {
      return;
    }
    if (this.netNameBad(name)) {
      this.netOpMsg = this.L($r('app.string.dav_bad_name'));
      this.netOpOk = false;
      return;
    }
    this.netBusy = true;
    const out: NetOutcome = this.netKind === 'smb'
      ? await smbMkdir(this.smbTarget(), this.netPathOf(name))
      : await sftpMkdir(this.sftpTarget(), this.netPathOf(name));
    this.netBusy = false;
    if (out.code === 0) {
      this.showNetNewDir = false;
      this.netNewName = '';
      this.netOpMsg = this.L($r('app.string.dav_dir_created'));
      this.netOpOk = true;
      this.refreshNet();
    } else {
      this.netOpMsg = this.davErrMsg(out.code);
      this.netOpOk = false;
    }
    tlog('net_mkdir', this.netKind + ' code=' + out.code);
  }

  private async doNetRename(): Promise<void> {
    const to: string = this.netRenameTo.trim();
    if (to.length === 0 || this.netBusy || to === this.netRenameSrc) {
      return;
    }
    if (this.netNameBad(to)) {
      this.netOpMsg = this.L($r('app.string.dav_bad_name'));
      this.netOpOk = false;
      return;
    }
    this.netBusy = true;
    const from: string = this.netPathOf(this.netRenameSrc);
    const dst: string = this.netPathOf(to);
    const out: NetOutcome = this.netKind === 'smb'
      ? await smbRename(this.smbTarget(), from, dst)
      : await sftpRename(this.sftpTarget(), from, dst);
    this.netBusy = false;
    if (out.code === 0) {
      this.showNetRename = false;
      this.netOpMsg = this.L($r('app.string.net_renamed'));
      this.netOpOk = true;
      this.refreshNet();
    } else {
      this.netOpMsg = this.davErrMsg(out.code);
      this.netOpOk = false;
    }
    tlog('net_rename', this.netKind + ' code=' + out.code);
  }

  private async doNetDelete(): Promise<void> {
    if (this.netBusy || this.netDeleteTargets.length === 0) {
      return;
    }
    this.netBusy = true;
    let ok: number = 0;
    let fail: number = 0;
    let lastCode: number = 0;
    for (let i = 0; i < this.netDeleteTargets.length; i++) {
      const path: string = this.netPathOf(this.netDeleteTargets[i]);
      const out: NetOutcome = this.netKind === 'smb'
        ? await smbRemove(this.smbTarget(), path)
        : await sftpRemove(this.sftpTarget(), path, this.netDeleteIsDir);
      if (out.code === 0) {
        ok++;
      } else {
        fail++;
        lastCode = out.code;
      }
    }
    this.netBusy = false;
    this.showNetDelete = false;
    this.netDeleteTargets = [];
    this.remoteSelCancel();
    if (fail === 0) {
      this.netOpMsg = this.L($r('app.string.net_deleted_n')).replace('%d', String(ok));
      this.netOpOk = true;
    } else {
      this.netOpMsg = this.davErrMsg(lastCode) + ' (' + ok + ' / ' + fail + ')';
      this.netOpOk = false;
    }
    this.refreshNet();
    tlog('net_delete', this.netKind + ' ok=' + ok + ' fail=' + fail);
  }

  private async doNetUpload(): Promise<void> {
    if (this.netBusy) {
      return;
    }
    let tmp: string = '';
    try {
      const ctx = getContext(this);
      const dv = new picker.DocumentViewPicker(ctx);
      const sel: string[] = await dv.select();
      if (sel === undefined || sel.length === 0) {
        return;
      }
      const srcUri: string = sel[0];
      let name: string = srcUri.substring(srcUri.lastIndexOf('/') + 1);
      try {
        name = decodeURIComponent(name);
      } catch (e2) { /* keep raw */ }
      let probe: fs.File | undefined = undefined;
      try {
        probe = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
        const pst: fs.Stat = fs.statSync(probe.fd);
        if (pst.size > 100 * 1024 * 1024) {
          this.netOpMsg = this.davErrMsg(413);
          this.netOpOk = false;
          tlog('net_upload', 'code=413 size=' + pst.size);
          return;
        }
      } finally {
        if (probe !== undefined) {
          fs.closeSync(probe);
        }
      }
      tmp = this.copyPickedToCache(srcUri, name);
      if (tmp.length === 0) {
        this.netOpMsg = this.L($r('app.string.dav_upload_failed'));
        this.netOpOk = false;
        return;
      }
      this.netBusy = true;
      this.netUploadName = name;
      this.netUploadPct = 0;
      this.netOpMsg = this.L($r('app.string.dav_uploading')).replace('%s', name);
      this.netOpOk = false;
      const out: NetOutcome = this.netKind === 'smb'
        ? await smbPutFile(this.smbTarget(), this.netPathOf(name), tmp,
          (pct: number): void => { this.netUploadPct = pct; })
        : await sftpPutFile(this.sftpTarget(), this.netPathOf(name), tmp,
          (pct: number): void => { this.netUploadPct = pct; });
      this.netBusy = false;
      this.netUploadPct = -1;
      this.netUploadName = '';
      if (out.code === 0) {
        this.netOpMsg = this.L($r('app.string.dav_uploaded')).replace('%s', name);
        this.netOpOk = true;
        this.refreshNet();
      } else {
        this.netOpMsg = this.davErrMsg(out.code);
        this.netOpOk = false;
      }
      tlog('net_upload', this.netKind + ' code=' + out.code);
    } catch (e) {
      this.netBusy = false;
      this.netUploadPct = -1;
      this.netUploadName = '';
      this.netOpMsg = this.davErrMsg(-1);
      this.netOpOk = false;
    } finally {
      if (tmp.length > 0) {
        try {
          fs.unlinkSync(tmp);
        } catch (e) { /* best effort */ }
      }
    }
  }

  /** Shared SMB/SFTP write action row. */
  @Builder
  netActionRow(kind: string) {
    Column() {
      Row({ space: 12 }) {
        Text($r('app.string.dav_new_dir'))
          .fontSize(12).fontColor(this.thm()).id('net_new_dir_' + kind)
          .onClick(() => {
            this.netKind = kind;
            this.netNewName = '';
            this.netOpMsg = '';
            this.showNetNewDir = true;
          })
        Text($r('app.string.net_upload'))
          .fontSize(12).fontColor('#2a7').id('net_upload_' + kind)
          .onClick(() => {
            this.netKind = kind;
            this.doNetUpload();
          })
        Text($r('app.string.dav_refresh'))
          .fontSize(12).fontColor('#1a6aa8').id('net_refresh_' + kind)
          .onClick(() => {
            this.netKind = kind;
            this.refreshNet();
          })
        Blank()
        if (this.netBusy) {
          Text($r('app.string.dav_working')).fontSize(11).fontColor(this.txtFaint())
        }
      }
      .width('90%')
      .padding({ top: 4, bottom: 4 })

      if (this.netOpMsg.length > 0) {
        Text(this.netOpMsg)
          .fontSize(11)
          .fontColor(this.netOpOk ? '#2a7' : '#e57373')
          .width('90%').maxLines(2)
      }
      if (this.netUploadPct >= 0 && this.netUploadName.length > 0) {
        Text('\u2191 ' + this.netUploadName + ' ' + this.netUploadPct + '%')
          .fontSize(11).fontColor('#3949AB').width('90%')
        Progress({ value: this.netUploadPct, total: 100 })
          .width('90%').height(6).margin({ top: 2, bottom: 2 })
      }
    }
    .width('100%')
  }

  @Builder
  buildNetNewDirDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => { this.showNetNewDir = false; })
      Column({ space: 10 }) {
        Text($r('app.string.dav_new_dir')).fontSize(16).fontWeight(FontWeight.Bold)
        TextInput({ text: this.netNewName, placeholder: $r('app.string.dav_name_hint') })
          .fontSize(13).height(38).width('100%').id('net_new_name')
          .onChange((v: string) => { this.netNewName = v; })
        Row({ space: 10 }) {
          Button($r('app.string.common_cancel')).layoutWeight(1).height(36)
            .backgroundColor('#e0e0e0').fontColor('#333')
            .onClick(() => { this.showNetNewDir = false; })
          Button($r('app.string.common_ok')).layoutWeight(1).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .id('net_new_ok')
            .onClick(() => { this.doNetMkdir(); })
        }.width('100%')
      }
      .width('78%').padding(16).backgroundColor(this.cardBg()).borderRadius(10)
    }
    .width('100%').height('100%')
  }

  @Builder
  buildNetRenameDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => { this.showNetRename = false; })
      Column({ space: 10 }) {
        Text($r('app.string.common_rename')).fontSize(16).fontWeight(FontWeight.Bold)
        TextInput({ text: this.netRenameTo, placeholder: $r('app.string.dav_name_hint') })
          .fontSize(13).height(38).width('100%').id('net_rename_input')
          .onChange((v: string) => { this.netRenameTo = v; })
        if (this.netRenameIsDir) {
          Text($r('app.string.dav_delete_dir'))
            .fontSize(12).fontColor('#e57373').id('net_rename_delete')
            .onClick(() => {
              this.showNetRename = false;
              this.netDeleteTargets = [this.netRenameSrc];
              this.netDeleteIsDir = true;
              this.netOpMsg = '';
              this.showNetDelete = true;
            })
        }
        Row({ space: 10 }) {
          Button($r('app.string.common_cancel')).layoutWeight(1).height(36)
            .backgroundColor('#e0e0e0').fontColor('#333')
            .onClick(() => { this.showNetRename = false; })
          Button($r('app.string.common_ok')).layoutWeight(1).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .id('net_rename_ok')
            .onClick(() => { this.doNetRename(); })
        }.width('100%')
      }
      .width('78%').padding(16).backgroundColor(this.cardBg()).borderRadius(10)
    }
    .width('100%').height('100%')
  }

  @Builder
  buildNetDeleteDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => { this.showNetDelete = false; })
      Column({ space: 10 }) {
        Text($r('app.string.common_delete')).fontSize(16).fontWeight(FontWeight.Bold)
        Text(this.L($r('app.string.dav_confirm_delete'))
          .replace('%d', String(this.netDeleteTargets.length)))
          .fontSize(13).fontColor('#666').textAlign(TextAlign.Center)
        Row({ space: 10 }) {
          Button($r('app.string.common_cancel')).layoutWeight(1).height(36)
            .backgroundColor('#e0e0e0').fontColor('#333')
            .onClick(() => { this.showNetDelete = false; })
          Button($r('app.string.common_delete')).layoutWeight(1).height(36)
            .backgroundColor('#e57373').fontColor(Color.White)
            .id('net_delete_ok')
            .onClick(() => { this.doNetDelete(); })
        }.width('100%')
      }
      .width('78%').padding(16).backgroundColor(this.cardBg()).borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** Shared remote directory/file listing (SMB netSection 2 / SFTP netSection 3). */
  @Builder
  remoteEntriesList(isSmb: boolean) {
    if (this.remoteSelMode && this.remoteSelPanel === (isSmb ? 'smb' : 'sftp')) {
      this.remoteSelToolbar()
    }
    List() {
      ForEach(isSmb ? this.smbEntries : this.sftpEntries, (e: DavListEntry) => {
        ListItem() {
          Row({ space: 8 }) {
            if (this.remoteSelMode && !e.isDir && this.remoteSelPanel === (isSmb ? 'smb' : 'sftp')) {
              Text(this.remoteSelKeys.includes(e.name) ? '☑' : '☐')
                .fontSize(15).fontColor(this.thm())
            }
            Text(e.isDir ? '\u{1F4C1}' : '\u{1F4C4}')
              .fontSize(14)
            Text(e.name)
              .fontSize(13)
              .layoutWeight(1)
              .fontColor(e.isDir ? '#3949AB' : this.txtPri())
              .maxLines(1)
            if (!e.isDir) {
              Text(this.fmtBytes(e.size))
                .fontSize(10).fontColor(this.txtFaint())
            }
          }
          .width('90%').padding({ top: 6, bottom: 6 })
          .onClick(() => {
            if (this.remoteSelMode && !e.isDir && this.remoteSelPanel === (isSmb ? 'smb' : 'sftp')) {
              this.remoteSelToggle(e.name);
              return;
            }
            if (e.isDir) {
              if (isSmb) {
                this.smbBrowse(e.name.includes('/') ? e.name :
                  (this.smbPath.length > 0 ? this.smbPath + '/' + e.name : e.name));
              } else {
                this.sftpBrowse(this.sftpPath === '/' ? '/' + e.name : this.sftpPath + '/' + e.name);
              }
            } else if (isSmb) {
              this.remoteOpenOrDownloadSmb(e.name);
            } else {
              this.remoteOpenOrDownloadSftp(e.name);
            }
          })
          .gesture(LongPressGesture({ repeat: false, duration: 500 }).onAction(() => {
            if (e.isDir) {
              /* B1: long-press a folder -> rename / delete entry */
              this.netDirMenu(e.name, isSmb);
            } else {
              this.remoteSelEnter(isSmb ? 'smb' : 'sftp', e.name);
            }
          }))
        }
      }, (e: DavListEntry) => (isSmb ? 'smb_' + this.smbPath : 'sftp_' + this.sftpPath) + '_' + e.name)
    }
    .width('100%')
    .layoutWeight(1)
  }

  /** SMB 云盘 panel (selected server directory browser). */
  @Builder
  buildSmbPanel() {
    Column() {
      Text($r('app.string.net_smb_title'))
        .fontSize(13).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
        .margin({ top: 10, bottom: 6 })
      if (this.smbSelected < 0 || this.smbSelected >= this.smbServers.length) {
        Text($r('app.string.net_smb_need'))
          .fontSize(12).fontColor(this.txtFaint()).margin({ top: 20 })
      } else {
        Text(this.smbServerSubtitle(this.smbSelected))
          .fontSize(11).fontColor(this.txtFaint()).margin({ bottom: 4 })
        Text(this.webdavStatus)
          .fontSize(12).fontColor(this.txtMid())
          .width('90%').margin({ top: 4 }).textAlign(TextAlign.Center)
        if (this.webdavProgress >= 0) {
          Text(`Downloading ${this.webdavDownloading} ${this.webdavProgress}%`)
            .fontSize(11).fontColor('#3949AB').width('90%')
          Progress({ value: this.webdavProgress, total: 100 })
            .width('90%').height(6).margin({ top: 4 })
        }
        if (this.smbPath.length > 0) {
          Row() {
            Text($r('app.string.dav_up')).fontSize(13).fontColor('#3949AB')
            Text('/' + this.smbPath).fontSize(11).fontColor(this.txtHint()).margin({ left: 10 }).layoutWeight(1).maxLines(1)
          }
          .width('90%').padding({ top: 6, bottom: 6 })
          .onClick(() => {
            this.smbUp();
          })
        }
        this.netActionRow('smb')
        this.remoteEntriesList(true)
      }
    }
    .width('100%').layoutWeight(1)
  }

  /** SFTP 云盘 panel (selected server directory browser). */
  @Builder
  buildSftpPanel() {
    Column() {
      Text($r('app.string.net_sftp_title'))
        .fontSize(13).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
        .margin({ top: 10, bottom: 6 })
      if (this.sftpSelected < 0 || this.sftpSelected >= this.sftpServers.length) {
        Text($r('app.string.net_sftp_need'))
          .fontSize(12).fontColor(this.txtFaint()).margin({ top: 20 })
      } else {
        Text(this.sftpServerSubtitle(this.sftpSelected))
          .fontSize(11).fontColor(this.txtFaint()).margin({ bottom: 4 })
        Text(this.webdavStatus)
          .fontSize(12).fontColor(this.txtMid())
          .width('90%').margin({ top: 4 }).textAlign(TextAlign.Center)
        if (this.webdavProgress >= 0) {
          Text(`Downloading ${this.webdavDownloading} ${this.webdavProgress}%`)
            .fontSize(11).fontColor('#3949AB').width('90%')
          Progress({ value: this.webdavProgress, total: 100 })
            .width('90%').height(6).margin({ top: 4 })
        }
        if (this.sftpPath.length > 0 && this.sftpPath !== '/') {
          Row() {
            Text($r('app.string.dav_up')).fontSize(13).fontColor('#3949AB')
            Text(this.sftpPath).fontSize(11).fontColor(this.txtHint()).margin({ left: 10 }).layoutWeight(1).maxLines(1)
          }
          .width('90%').padding({ top: 6, bottom: 6 })
          .onClick(() => {
            this.sftpUp();
          })
        }
        this.netActionRow('sftp')
        this.remoteEntriesList(false)
      }
    }
    .width('100%').layoutWeight(1)
  }

  /** Root entry row: leading icon + blue label (OPDS/WebDAV items, Android hr05). */
  @Builder
  browseEntryRow(icon: Resource, label: string) {
    Row({ space: 14 }) {
      Image(icon)
        .width(24).height(24).fillColor(this.thm())
      Text(label)
        .fontSize(16).fontColor(this.thm())
        .maxLines(1)
        .layoutWeight(1)
    }
    .width('94%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .onClick(() => {
      this.netSection = 0;
      this.activeOverlay = 2;
    })
  }

  /** 书库文件夹 row: folder icon + name + star (Android hr05). */
  @Builder
  browseFolderRow(f: LibFolder) {
    Row({ space: 14 }) {
      Image($r('app.media.ic_folder'))
        .width(26).height(26).fillColor(this.thm())
      Text(f.name)
        .fontSize(16).fontColor(this.thm())
        .maxLines(1)
        .layoutWeight(1)
      /* Android 2026-09-25: per-row scan / edit / delete like server rows */
      Image($r('app.media.ic_search'))
        .width(20).height(20).fillColor(this.thm())
        .margin({ right: 10 })
        .onClick(() => {
          this.scanSingleFolder(f);
        })
      Image($r('app.media.ic_edit'))
        .width(20).height(20).fillColor(this.thm())
        .margin({ right: 10 })
        .onClick(() => {
          this.dirPickEditOld = f.path;
          this.openDirPick('libFolderEdit');
        })
      Image($r('app.media.ic_close'))
        .width(20).height(20).fillColor(this.txtFaint())
        .onClick(() => {
          this.confirmRemoveLibFolder(f.path);
        })
    }
    .width('94%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .border({ width: { bottom: 0.5 }, color: { bottom: this.divColor() } })
    .onClick(() => {
      this.enterBrowseAbs(f.path);
    })
  }

  @Builder
  buildBrowseRoot() {
    Scroll() {
      Column() {
        /* 网上书库（OPDS）: persisted server list (hr05) */
        this.browseSectionHeader(this.L($r('app.string.browse_opds')), 1)
        ForEach(this.opdsServers, (s: OpdsServer) => {
          this.browseOpdsRow(s)
        }, (s: OpdsServer) => s.url)

        Divider().color(this.divColor()).margin({ top: 8 })

        /* WebDAV: persisted server list (hr05/hr06) */
        this.browseSectionHeader('WebDAV(Pro)', 2)
        ForEach(this.davServers, (s: DavServer, idx: number) => {
          this.browseDavRow(s, idx)
        }, (s: DavServer) => s.url)
        Divider().color(this.divColor()).margin({ top: 8 })

        /* SMB servers (native libsmb2 client) */
        this.browseSectionHeader('SMB (Pro)', 5)
        ForEach(this.smbServers, (s: SmbServer, idx: number) => {
          this.browseSmbRow(s, idx)
        }, (s: SmbServer) => s.host)
        Divider().color(this.divColor()).margin({ top: 8 })

        /* SFTP servers (native libssh2 client) */
        this.browseSectionHeader('SFTP (Pro)', 6)
        ForEach(this.sftpServers, (s: SftpServer, idx: number) => {
          this.browseSftpRow(s, idx)
        }, (s: SftpServer) => s.host)
        Divider().color(this.divColor()).margin({ top: 8 })

        /* 2026-09-18: 远程书籍区移除（用户要求）——扫描与在线打开的远程书
           直接合并进书库标签展示（Android RemoteScanner parity） */

        /* 书库文件夹 */
        this.browseSectionHeader(this.L($r('app.string.browse_library_folder')), 4)
        ForEach(this.libFolders, (f: LibFolder) => {
          this.browseFolderRow(f)
        }, (f: LibFolder) => f.path)

        /* 0.9.75 P1: file-picker import into filesDir/Books */
        Row({ space: 14 }) {
          Image($r('app.media.ic_import'))
            .width(24).height(24).fillColor(this.thm())
          Text(this.L($r('app.string.lib_import')))
            .fontSize(16).fontColor(this.thm())
            .layoutWeight(1)
        }
        .width('94%')
        .padding({ left: 12, right: 12, top: 12, bottom: 12 })
        .id('browse_import_files')
        .onClick(() => {
          this.openFilePicker();
        })

        Divider().color(this.divColor()).margin({ top: 8 })

        /* 搜索 */
        this.browseSectionHeader(this.L($r('app.string.common_search')), 0)
        Row({ space: 14 }) {
          Image($r('app.media.ic_db_search'))
            .width(24).height(24).fillColor(this.thm())
          Text($r('app.string.browse_search_docs'))
            .fontSize(16).fontColor(this.thm())
            .layoutWeight(1)
        }
        .width('94%')
        .padding({ left: 12, right: 12, top: 12, bottom: 24 })
        .onClick(() => {
          this.openMultySearch();
        })
      }
      .width('100%')
      .padding({ bottom: 16 })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  /* ---- 2026-09-18: local directory picker + 书库文件夹 add/remove ---- */

  /** Relative folder values resolve against the storage root (itself
   *  app-relative against filesDir); absolute paths pass through. */
  private resolveFolderPath(v: string): string {
    if (v.length === 0) {
      return '';
    }
    if (v.startsWith('/')) {
      return v;
    }
    const ctx = getContext(this);
    let base: string = this.settings.rootFolder;
    if (base.length === 0) {
      base = ctx.filesDir;
    } else if (!base.startsWith('/')) {
      base = ctx.filesDir + '/' + base;
    }
    return base + '/' + v;
  }

  /** Open the local directory picker. target: root | fonts | downloads | libFolder. */
  private openDirPick(target: string): void {
    const ctx = getContext(this);
    let start: string = ctx.filesDir;
    if (target === 'multySearch' && this.msPath.length > 0) {
      start = this.msPath;
    }
    if (target === 'libFolderEdit' && this.dirPickEditOld.length > 0) {
      start = this.dirPickEditOld;
    }
    if (target === 'remoteBatch') {
      /* 0.9.75 P1: default to the persistent library so the user can see it */
      start = this.settings.remoteBatchDir.length > 0
        ? this.settings.remoteBatchDir : booksRoot(ctx);
    }
    if (target === 'fonts' || target === 'downloads' || target === 'tts') {
      const cur: string = this.resolveFolderPath(target === 'fonts' ? this.settings.fontsFolder
        : (target === 'tts' ? this.settings.ttsFolder : this.settings.downloadsFolder));
      if (cur.length > 0) {
        start = cur;
      }
    }
    this.dirPickTarget = target;
    this.dirPickPath = start;
    this.listDirPick();
    this.showDirPick = true;
  }

  private listDirPick(): void {
    this.dirPickDirs = [];
    try {
      const entries: string[] = fs.listFileSync(this.dirPickPath);
      for (let i = 0; i < entries.length; i++) {
        try {
          if (fs.statSync(this.dirPickPath + '/' + entries[i]).isDirectory()) {
            this.dirPickDirs.push(entries[i]);
          }
        } catch (e) {
          /* skip unreadable entry */
        }
      }
      this.dirPickDirs.sort();
    } catch (e) {
      console.error('[Index] listDirPick failed');
    }
  }

  private dirPickDrill(name: string): void {
    this.dirPickPath = this.dirPickPath + '/' + name;
    this.listDirPick();
  }

  private dirPickUp(): void {
    const i: number = this.dirPickPath.lastIndexOf('/');
    if (i > 0) {
      this.dirPickPath = this.dirPickPath.substring(0, i);
      this.listDirPick();
    }
  }

  private dirPickHere(): void {
    if (this.dirPickTarget === 'root') {
      this.settings.rootFolder = this.dirPickPath;
      this.saveNow();
    } else if (this.dirPickTarget === 'fonts') {
      this.settings.fontsFolder = this.dirPickPath;
      this.saveNow();
    } else if (this.dirPickTarget === 'downloads') {
      this.settings.downloadsFolder = this.dirPickPath;
      this.saveNow();
    } else if (this.dirPickTarget === 'tts') {
      this.settings.ttsFolder = this.dirPickPath;
      this.saveNow();
    } else if (this.dirPickTarget === 'libFolder') {
      this.addLibFolder(this.dirPickPath);
    } else if (this.dirPickTarget === 'libFolderEdit') {
      this.editLibFolder(this.dirPickEditOld, this.dirPickPath);
    } else if (this.dirPickTarget === 'remoteBatch') {
      /* 0.9.19: remember the batch-download target (not synced), then fetch */
      this.settings.remoteBatchDir = this.dirPickPath;
      this.saveNow();
      this.remoteBatchDownload(this.dirPickPath);
    } else if (this.dirPickTarget === 'multySearch') {
      /* 0.9.51: pick the folder for the multi-doc search */
      this.msPath = this.dirPickPath;
    }
    this.showDirPick = false;
  }

  private addLibFolder(path: string): void {
    for (let i = 0; i < this.libFolders.length; i++) {
      if (this.libFolders[i].path === path) {
        return;
      }
    }
    let name: string = path.substring(path.lastIndexOf('/') + 1);
    if (name.length === 0) {
      name = path;
    }
    const rec: LibFolder = { name: name, path: path };
    this.libFolders.push(rec);
    saveLibFolders(getContext(this), this.libFolders);
    console.info(`[Index] Library folder added: ${path}`);
  }

  /** Replace a library folder's path (Android editLibraryFolder parity):
   * the old path is replaced in place; a duplicate target just drops the old row. */
  private editLibFolder(oldPath: string, newPath: string): void {
    if (newPath.length === 0 || newPath === oldPath) {
      return;
    }
    let dup = false;
    for (let i = 0; i < this.libFolders.length; i++) {
      if (this.libFolders[i].path === newPath) {
        dup = true;
      }
    }
    const kept: LibFolder[] = [];
    for (let i = 0; i < this.libFolders.length; i++) {
      const f = this.libFolders[i];
      if (f.path === oldPath) {
        if (dup) {
          continue;
        }
        let name: string = newPath.substring(newPath.lastIndexOf('/') + 1);
        if (name.length === 0) {
          name = newPath;
        }
        kept.push({ name: name, path: newPath });
      } else {
        kept.push(f);
      }
    }
    this.libFolders = kept;
    saveLibFolders(getContext(this), this.libFolders);
    console.info(`[Index] Library folder edited: ${oldPath} -> ${newPath}`);
  }

  /** Delete with confirmation (Android parity: the folder on disk is kept). */
  private confirmRemoveLibFolder(path: string): void {
    const ctx = getContext(this);
    promptAction.showDialog({
      message: this.L($r('app.string.folder_remove_confirm')),
      buttons: [
        { text: this.L($r('app.string.folder_remove_ok')), color: '#d32f2f' },
        { text: this.L($r('app.string.common_cancel')), color: '#333333' }
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 0) {
        this.removeLibFolder(path);
      }
    }).catch(() => {
      /* dismissed */
    });
  }

  /** Scan just this folder and add its new books (Android scanSingleFolder parity). */
  async scanSingleFolder(f: LibFolder): Promise<void> {
    if (this.scanBusy) {
      return;
    }
    this.scanBusy = true;
    promptAction.showToast({ message: this.L($r('app.string.folder_scan_wait')) });
    try {
      const ctx = getContext(this);
      const hits: ScanHit[] = scanFolderBooks(ctx, f.path, 3, parseScanFormats(this.settings.scanFormats), this.settings.skipNoMediaFolders);
      const known: string[] = [];
      for (let i = 0; i < this.recentBooks.length; i++) {
        known.push(this.recentBooks[i].path);
      }
      let added: number = 0;
      for (let i = 0; i < hits.length && added < 20; i++) {
        if (known.indexOf(hits[i].path) >= 0) {
          continue;
        }
        const target: string = importPathToDir(ctx, hits[i].path, booksRoot(ctx));
        if (target.length === 0) {
          continue;
        }
        /* 0.9.55: title/author derivation (Android BooksService parity):
         * original filename, or the Calibre metadata.opf facts when enabled */
        const base: string = hits[i].name.replace(/\.[^.]*$/, '');
        let title: string = base;
        let author: string = '';
        let series: string = '';
        let seriesIdx: number = 0;
        if (!this.settings.showOnlyOriginalFileNames) {
          const meta = this.settings.useCalibreOpf ? readCalibreMeta(hits[i].path) : null;
          if (meta !== null) {
            if (meta.title.length > 0) {
              title = meta.title;
            }
            if (meta.author.length > 0) {
              author = meta.author;
            }
            if (meta.series.length > 0) {
              series = meta.series;
              seriesIdx = meta.seriesIndex;
            }
          }
        }
        if (this.settings.seriesNumberInTitle && series.length > 0 && seriesIdx > 0) {
          title = title + ' (#' + (seriesIdx % 1 === 0 ? String(Math.round(seriesIdx)) : String(seriesIdx)) + ')';
        }
        const book: RecentBook = {
          path: target,
          title: title,
          page: 0,
          totalPages: 0,
          lastRead: new Date().toISOString(),
          star: false,
          coverPath: '',
          author: author,
          tags: [],
          series: series,
          genre: '',
          status: 0
        };
        await saveRecentBook(ctx, book);
        this.generateCover(ctx, book);
        added++;
      }
      await this.loadLibrary();
      promptAction.showToast({ message: this.L($r('app.string.folder_scan_added')).replace('%d', String(added)) });
      console.info(`[Index] Folder scan ${f.path}: ${hits.length} files, ${added} imported`);
      tlog('folder_scan_done', `found=${hits.length} imported=${added}`);
    } finally {
      this.scanBusy = false;
    }
  }

  private removeLibFolder(path: string): void {
    const kept: LibFolder[] = [];
    for (let i = 0; i < this.libFolders.length; i++) {
      if (this.libFolders[i].path !== path) {
        kept.push(this.libFolders[i]);
      }
    }
    this.libFolders = kept;
    saveLibFolders(getContext(this), this.libFolders);
    console.info(`[Index] Library folder removed: ${path}`);
  }

  /** 备份配置 folder row: shows the value, click opens the directory picker
   *  (value read inside the body so @State refreshes after picking). */
  /* 0.9.58: Android backupConfig path-row parity — label left, value right. */
  @Builder
  folderPrefRowLR(label: string, target: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(13).fontColor(this.txtPri())
        .width(110)
      Text(this.folderPrefDisplay(target))
        .fontSize(12).fontColor(this.thm())
        .decoration({ type: TextDecorationType.Underline, color: this.thm() })
        .maxLines(1)
        .textAlign(TextAlign.End)
        .layoutWeight(1)
      Text('\u203A').fontSize(14).fontColor(this.txtHint())
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
    .onClick(() => {
      this.openDirPick(target);
    })
  }

  /* 0.9.58: '../HowRead' style display (Android TxtUtils.smallPathFormat). */
  private folderPrefDisplay(target: string): string {
    const v = this.folderPrefValue(target);
    if (v.startsWith('/')) {
      return v;
    }
    return '../' + v;
  }

  @Builder
  folderPrefRow(target: string) {
    Row({ space: 6 }) {
      Text(this.folderPrefValue(target))
        .fontSize(12).fontColor(this.thm())
        .decoration({ type: TextDecorationType.Underline, color: this.thm() })
        .maxLines(1)
        .layoutWeight(1)
      Text('\u203A').fontSize(14).fontColor(this.txtHint())
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
    .onClick(() => {
      this.openDirPick(target);
    })
  }

  private folderPrefValue(target: string): string {
    if (target === 'root') {
      return this.settings.rootFolder;
    }
    if (target === 'fonts') {
      return this.settings.fontsFolder;
    }
    if (target === 'tts') {
      return this.settings.ttsFolder;
    }
    return this.settings.downloadsFolder;
  }

  // ---- Phase 4: browse helpers ----

  /** List dirs + files of the current browse dir into browseDirs/browseFiles. */
  /* 2026-09-20 port: sort button label mirrors the active browseSortMode */
  private browseSortLabel(): string {
    if (this.browseSortMode === 1) {
      return '\u540D\u79F0\u2193';
    }
    if (this.browseSortMode === 2) {
      return '\u6700\u65B0';
    }
    if (this.browseSortMode === 3) {
      return '\u6700\u5927';
    }
    return '\u540D\u79F0\u2191';
  }

  private listBrowseDir(): void {
    const dir: string = this.browseCurrentDir;
    this.browseDirs = [];
    this.browseFiles = [];
    if (dir.length === 0) {
      return;
    }
    try {
      const entries: string[] = fs.listFileSync(dir);
      const dirs: string[] = [];
      const files: string[] = [];
      const dirMeta: [string, number, number][] = [];
      const fileMeta: [string, number, number][] = [];
      for (let i = 0; i < entries.length; i++) {
        const full: string = dir + '/' + entries[i];
        let isDir = false;
        let mtime = 0;
        let fsize = 0;
        try {
          const st = fs.statSync(full);
          isDir = st.isDirectory();
          mtime = st.mtime;
          fsize = st.size;
        } catch (e) {
          isDir = false;
        }
        if (isDir) {
          dirs.push(entries[i]);
          dirMeta.push([entries[i], mtime, fsize]);
        } else {
          files.push(entries[i]);
          fileMeta.push([entries[i], mtime, fsize]);
        }
      }
      /* 2026-09-20 port: Android sortByBrowse - name / newest / largest,
       * applied to directories too (dirs sort by name; newest/largest reuse
       * their collected stat values). */
      const sortMeta = (meta: [string, number, number][], byTime: boolean): string[] => {
        meta.sort((a: [string, number, number], b: [string, number, number]) =>
          byTime ? (b[1] - a[1]) : (b[2] - a[2]));
        const ordered: string[] = [];
        for (let i = 0; i < meta.length; i++) {
          ordered.push(meta[i][0]);
        }
        return ordered;
      };
      if (this.browseSortMode === 2 || this.browseSortMode === 3) {
        const byTime: boolean = this.browseSortMode === 2;
        this.browseDirs = sortMeta(dirMeta, byTime);
        this.browseFiles = sortMeta(fileMeta, byTime);
        tlog('browse_dir_loaded', 'dirs=' + this.browseDirs.length + ' files=' + this.browseFiles.length);
      } else {
        dirs.sort();
        files.sort();
        if (this.browseSortMode === 1) {
          dirs.reverse();
          files.reverse();
        }
        this.browseDirs = dirs;
        this.browseFiles = files;
        tlog('browse_dir_loaded', 'dirs=' + this.browseDirs.length + ' files=' + this.browseFiles.length);
      }
    } catch (e) {
      console.error('[Index] listBrowseDir failed');
    }
  }

  /** Enter an absolute sandbox path. */
  private enterBrowseAbs(path: string): void {
    if (path.length === 0) {
      return;
    }
    this.browseCurrentDir = path;
    this.listBrowseDir();
  }

  /** Enter a subdirectory of the current browse dir. */
  private enterBrowseDir(name: string): void {
    this.browseCurrentDir = this.browseCurrentDir + '/' + name;
    this.listBrowseDir();
  }

  /** Go to the my-files: root. */
  private browseHome(): void {
    this.browseCurrentDir = '';
    this.browseDirs = [];
    this.browseFiles = [];
  }

  /** Go up one directory. */
  private browseUp(): void {
    const idx: number = this.browseCurrentDir.lastIndexOf('/');
    if (idx > 0) {
      this.browseCurrentDir = this.browseCurrentDir.substring(0, idx);
      this.listBrowseDir();
    } else {
      this.browseHome();
    }
  }

  /** True if a file name has a readable book extension. */
  private isBookFile(name: string): boolean {
    const lower: string = name.toLowerCase();
    const exts: string[] = ['.pdf', '.epub', '.epub2', '.txt', '.html', '.htm', '.xhtml', '.mhtml', '.shtml',
        '.cbz', '.cbr', '.zip', '.okular', '.mobi', '.azw', '.azw3', '.azw4', '.prc', '.pdb', '.fb2', '.fbd',
        '.doc', '.docx', '.rtf', '.odt', '.xps', '.oxps', '.tif', '.tiff', '.djvu', '.djv', '.md'];
    for (let i = 0; i < exts.length; i++) {
      if (lower.endsWith(exts[i])) {
        return true;
      }
    }
    return false;
  }

  /** Tap a file: open if book, otherwise show the ops dialog. */
  private openBrowseEntry(name: string): void {
    if (this.isBookFile(name)) {
      this.openBrowseFile(name);
    } else {
      this.openOps(name);
    }
  }

  /** Long-press: show the file/dir ops dialog. */
  private openOps(name: string): void {
    this.opsFile = name;
    this.renameInput = name;
    this.showFileOps = true;
    this.activeOverlay = 5;
  }

  /** 0.9.73 P2-5: true when the entry is a directory (folder as a book). */
  private isImageFolder(name: string): boolean {
    try {
      return fs.statSync(this.browseCurrentDir + '/' + name).isDirectory();
    } catch (e) {
      return false;
    }
  }

  /** 0.9.73 P2-7: archive extensions browsable through libarchive. */
  private isArchiveFile(name: string): boolean {
    const lower: string = name.toLowerCase();
    const exts: string[] = ['.zip', '.cbz', '.cbr', '.rar', '.tar', '.cpio', '.gz'];
    for (let i = 0; i < exts.length; i++) {
      if (lower.endsWith(exts[i])) {
        return true;
      }
    }
    return false;
  }

  private fmtArchiveSize(n: number): string {
    if (n >= 1024 * 1024) {
      return (n / (1024 * 1024)).toFixed(1) + 'M';
    }
    if (n >= 1024) {
      return Math.round(n / 1024) + 'K';
    }
    return n + 'B';
  }

  /** True for extensions the Reader can open, used by archive browsing. */
  private isBookExt(ext: string): boolean {
    const exts: string[] = ['pdf', 'epub', 'epub2', 'txt', 'html', 'htm', 'xhtml', 'mhtml', 'shtml',
      'mobi', 'azw', 'azw3', 'azw4', 'prc', 'pdb', 'fb2', 'fbd', 'docx', 'doc', 'rtf', 'md',
      'cbz', 'cbr', 'zip', 'okular', 'odt', 'xps', 'oxps', 'tiff', 'tif', 'djvu', 'djv'];
    return exts.indexOf(ext) >= 0;
  }

  /** 0.9.73 P2-5: pack an image folder into a cached CBZ and open it.
   * The folder stays the logical book path (progress/bookmarks). */
  private openFolderAsBook(name: string): void {
    const dir: string = this.browseCurrentDir + '/' + name;
    promptAction.showToast({ message: '正在打包图片…' });
    packFolderToCbz(getContext(this), dir, (pct: number): void => {
      console.info(`[Index] folder pack ${pct}%`);
    }).then((cbz: string): void => {
      tlog('folder_cbz_ok', 'name=' + name);
      router.pushUrl({
        url: 'components/Reader',
        params: { docPath: cbz, title: name, logicalPath: dir }
      }).catch((err: Error): void => {
        console.error('[Index] folder open navigate failed: ' + err.message);
      });
    }).catch((err: Error): void => {
      tlog('folder_cbz_fail', 'err=1');
      promptAction.showToast({ message: '打包失败：' + err.message });
    });
  }

  /** 0.9.73 P2-7: list entries through libarchive and show the browser. */
  private openArchiveBrowser(name: string): void {
    const full: string = this.browseCurrentDir + '/' + name;
    this.archivePath = full;
    this.archiveEntries = [];
    this.archiveBusy = true;
    this.showArchiveBrowser = true;
    listArchive(full).then((entries: ArchiveEntry[]): void => {
      this.archiveBusy = false;
      this.archiveEntries = entries;
      if (entries.length === 0) {
        promptAction.showToast({ message: '压缩包为空或无法读取' });
      }
    }).catch((err: Error): void => {
      this.archiveBusy = false;
      promptAction.showToast({ message: '读取压缩包失败：' + err.message });
    });
  }

  /** 0.9.73 P2-7: extract one entry; books open in the Reader, other
   * files report the unpacked path. */
  private openArchiveEntry(e: ArchiveEntry): void {
    this.archiveBusy = true;
    extractArchiveEntry(getContext(this), this.archivePath, e.name).then((out: string): void => {
      this.archiveBusy = false;
      const leaf: string = e.name.substring(e.name.lastIndexOf('/') + 1);
      const dot: number = leaf.lastIndexOf('.');
      const ext: string = dot >= 0 ? leaf.substring(dot + 1).toLowerCase() : '';
      if (this.isBookExt(ext)) {
        this.showArchiveBrowser = false;
        this.archivePath = '';
        this.archiveEntries = [];
        router.pushUrl({ url: 'components/Reader', params: { docPath: out, title: leaf } })
          .catch((err: Error): void => {
            console.error('[Index] archive entry open failed: ' + err.message);
          });
      } else {
        promptAction.showToast({ message: '已解包到：' + out });
      }
    }).catch((err: Error): void => {
      this.archiveBusy = false;
      promptAction.showToast({ message: '解包失败：' + err.message });
    });
  }

  /** Delete the selected file/dir. */
  private deleteEntry(): void {
    const full: string = this.browseCurrentDir + '/' + this.opsFile;
    try {
      const st = fs.statSync(full);
      if (st.isDirectory()) {
        fs.rmdirSync(full);
      } else {
        fs.unlinkSync(full);
      }
      console.info(`[Index] Deleted ${this.opsFile}`);
    } catch (e) {
      console.error('[Index] deleteEntry failed');
    }
    this.showFileOps = false;
    this.listBrowseDir();
  }

  /** Rename the selected file/dir. */
  private confirmRename(): void {
    const newName: string = this.renameInput.trim();
    if (newName.length === 0) {
      return;
    }
    try {
      fs.renameSync(this.browseCurrentDir + '/' + this.opsFile, this.browseCurrentDir + '/' + newName);
      console.info(`[Index] Renamed ${this.opsFile} -> ${newName}`);
    } catch (e) {
      console.error('[Index] rename failed');
    }
    this.showRename = false;
    this.showFileOps = false;
    this.listBrowseDir();
  }

  /* ===================== Round 7: Android-aligned collapsible groups ===================== */

  /** Round 7: collapsible group header bar (Android settings section + expand icon). */
  @Builder
  settingsGroupBar(title: string, key: string) {
    /* Android hr07: plain blue section bar (title only, not collapsible;
     * the key stays for the always-expanded group keys in groupExp) */
    Row() {
      Text(title)
        .fontSize(this.fsp(15)).fontWeight(FontWeight.Medium).fontColor(Color.White)
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(this.barColor())
    .borderRadius(2)
  }

  /** Round 7 + 2026-09-18: config-button row (Android hr07: sliders icon +
   *  green underlined link + chevron; taps toggle its config container). */
  @Builder
  settingsSubBar(title: string, key: string) {
    /* Android hr07: sliders icon + green underlined link row (no chevron,
     * no card surface); tap toggles its inline config container */
    Row({ space: 10 }) {
      Image($r('app.media.ic_sliders'))
        .width(18).height(18).fillColor(this.isDark() ? this.thm() : '#00897B')
      Text(title)
        .fontSize(this.fsp(15)).fontColor(this.isDark() ? this.thm() : '#00897B')
        .decoration({ type: TextDecorationType.Underline, color: this.isDark() ? this.thm() : '#00897B' })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .onClick(() => {
      this.toggleGroup(key);
    })
  }

  /** Key-value row (Android hr07: label + blue underlined value). */
  @Builder
  settingsKvRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(14).fontColor(this.accentTextColor() ? this.acc() : this.txtPri()).width(120)
      Text(value)
        .fontSize(14).fontColor(this.thm())
        .decoration({ type: TextDecorationType.Underline, color: this.thm() })
        .maxLines(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
  }

  /* ---- 0.9.55 prefs alignment helpers ---- */

  /** Screen width in dp (Android Dips.screenWidthDP). */
  private screenWidthDp(): number {
    try {
      const d = display.getDefaultDisplaySync();
      const density: number = d.densityDPI / 160;
      return density > 0 ? Math.round(d.width / density) : 360;
    } catch (e) {
      return 360;
    }
  }

  /** Cover-size slider max (Android CustomSeek: minWH/2 - 8dp). */
  private seekMax(): number {
    if (this.seekMaxCache <= 0) {
      try {
        const d = display.getDefaultDisplaySync();
        const density: number = d.densityDPI / 160;
        this.seekMaxCache = Math.max(160, Math.floor(Math.min(d.width, d.height) / density / 2) - 8);
      } catch (e) {
        this.seekMaxCache = 160;
      }
    }
    return this.seekMaxCache;
  }

  /** Slider display floor (Android CustomSeek min 40). */
  private seekClampLo(v: number): number {
    return Math.max(40, v);
  }

  /** 列数 value: columns derived from the grid cover size (Android columsCount). */
  private gridColumnsDerived(): number {
    const w: number = this.screenWidthDp();
    return Math.max(1, Math.floor(w / Math.max(40, this.settings.coverGridSize)));
  }

  /** Reset cover sizes to the Android defaults (Android columsDefaul). */
  confirmSeekReset(): void {
    AlertDialog.show({
      title: this.L($r('app.string.set_reset')),
      message: '恢复默认的列表(80)/网格(110)封面大小与列数？',
      primaryButton: { value: this.L($r('app.string.common_cancel')), action: () => {} },
      secondaryButton: {
        value: this.L($r('app.string.set_reset')),
        action: () => {
          this.settings.coverListSize = 80;
          this.settings.coverGridSize = 110;
          this.settings.coverColumns = 3;
          this.saveNow();
        }
      }
    });
  }

  /** Display an author surname-first when the pref is on
   *  (Android TxtUtils.replaceLastFirstNameSplit). */
  fmtAuthor(name: string): string {
    if (!this.settings.authorSurnameFirst || name.length === 0) {
      return name;
    }
    const trimmed: string = name.trim();
    const sp: number = trimmed.indexOf(' ');
    if (sp <= 0 || trimmed.indexOf(';') >= 0 || trimmed.indexOf(',') >= 0) {
      return name;
    }
    return trimmed.substring(sp + 1) + ' ' + trimmed.substring(0, sp);
  }

  /** True when the book title still equals its file name (no metadata title). */
  private hasBareTitle(book: RecentBook): boolean {
    const name: string = book.path.substring(book.path.lastIndexOf('/') + 1).replace(/\.[^.]*$/, '');
    return book.title.toLowerCase() === name.toLowerCase();
  }

  /** 字体大小 value (Android getFontName): 小(-N)/正常/大(+N). */
  private fontScaleNameOf(v: number): string {
    if (v < 1) {
      return this.L($r('app.string.set_font_small')) + ' (-' + Math.round((1 - v) * 10) + ')';
    }
    if (v > 1) {
      return this.L($r('app.string.set_font_large')) + ' (+' + Math.round((v - 1) * 10) + ')';
    }
    return this.L($r('app.string.screen_normal'));
  }

  private fontScaleName(): string {
    return this.fontScaleNameOf(this.settings.appFontScale);
  }

  /** 标签栏 value (Android tapPositionTop: top/bottom ± icons-only). */
  private tabPosLabel(): string {
    const top: boolean = this.settings.tabPositionTop;
    const icons: boolean = this.settings.tabIconOnly;
    if (top && icons) {
      return this.L($r('app.string.tabpos_top_icons'));
    }
    if (top) {
      return this.L($r('app.string.tabpos_top'));
    }
    if (icons) {
      return this.L($r('app.string.tabpos_bottom_icons'));
    }
    return this.L($r('app.string.tabpos_bottom'));
  }

  /** 0.9.56: reorder tabs inline (Android DragLinearLayout parity). */
  private moveTab(pos: number, dir: number): void {
    const to: number = pos + dir;
    if (to < 0 || to >= this.tabDisplay.length) {
      return;
    }
    const arr: number[] = this.tabDisplay.slice();
    const v: number = arr[pos];
    arr[pos] = arr[to];
    arr[to] = v;
    this.settings.tabsOrder = JSON.stringify(arr);
    this.saveNow();
    this.loadTabOrder();
  }

  /** Swatch square for the color rows (Android item_color parity). */
  @Builder
  colorSwatch(hex: string, selected: boolean, target: number) {
    Column() {
      if (hex.length === 0) {
        Text('+')
          .fontSize(15).fontColor(this.txtSec())
          .width('100%').height('100%')
          .textAlign(TextAlign.Center)
      }
    }
    .width(26).height(26)
    .backgroundColor(hex.length > 0 ? hex : Color.Transparent)
    .borderRadius(3)
    .border({ width: 1, color: selected ? this.thm() : this.divColor() })
    .onClick(() => {
      if (hex.length === 0) {
        this.colorTarget = target;
        this.colorHexIn = '';
        this.showColorPick = true;
      } else {
        this.setColor(target, hex);
      }
    })
  }

  /** Dashboard card source with the 显示/书籍数 prefs applied (Android widget).
   *  0.9.70: the recent source also drops 清空/✕-hidden books (Android
   *  dashboard reads the same MRU list the RecentFragment clears). */
  private widgetCardBooks(): RecentBook[] {
    let src: RecentBook[] = this.settings.cardSource === 0 ? this.recentBooks : this.starredBooks;
    if (this.settings.cardSource === 0) {
      const f: RecentBook[] = [];
      for (let i = 0; i < src.length; i++) {
        if (this.recentHidden.indexOf(src[i].path) < 0) {
          f.push(src[i]);
        }
      }
      src = f;
    }
    return src.slice(0, Math.max(1, Math.min(6, this.settings.cardCount)));
  }

  /** 阅读时单击 value: preferred reading mode name (Android readingMode). */
  private readingModeLabel(): string {
    const v: number = this.settings.readingModePref;
    return v === 0 ? this.L($r('app.string.set_select_mode'))
      : v === 1 ? this.L($r('app.string.set_reading_scroll'))
        : this.L($r('app.string.set_reading_horiz'));
  }

  /** 0.9.57: parse+clamp one numeric field (Android RemoteCacheDialog limits:
   *  threshold >=0 default 20; window 1..90 default 20/30; retry 0..10
   *  default 3; interval 0..30000 default 100). */
  private clampInt(s: string, lo: number, hi: number, dflt: number): number {
    const n = parseInt(s.trim(), 10);
    if (isNaN(n)) {
      return dflt;
    }
    return Math.max(lo, Math.min(hi, n));
  }

  private commitRemoteCfg(): void {
    this.settings.remoteWholeBookThresholdMB = this.clampInt(this.remoteCfgThreshold, 0, 1000000, 20);
    this.settings.remoteWindowBeforePct = this.clampInt(this.remoteCfgBefore, 1, 90, 20);
    this.settings.remoteWindowAfterPct = this.clampInt(this.remoteCfgAfter, 1, 90, 30);
    this.settings.remoteRetryCount = this.clampInt(this.remoteCfgRetry, 0, 10, 3);
    this.settings.remoteRetryIntervalMs = this.clampInt(this.remoteCfgInterval, 0, 30000, 100);
    this.saveNow();
    this.showRemoteCfg = false;
  }

  /** 0.9.57: 在线阅读 dialog (Android RemoteCacheDialog parity): switch rows
   *  save immediately, numeric fields are direct TextInputs (no per-field
   *  popup), current-network note, 取消/确定 footer, no ✕. Usage + clear live
   *  in the 缓存管理 dialog (Android parity). */
  @Builder
  buildRemoteCfgDialog() {
    Column({ space: 6 }) {
      Row() {
        Text($r('app.string.remote_read_title'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri()).layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text($r('app.string.remote_online_first_row'))
          .fontSize(14).fontColor(this.accentTextColor() ? this.acc() : this.txtPri()).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.settings.remoteOnlineFirst })
          .selectedColor(this.thm())
          .onChange((v: boolean) => {
            this.applyBoolPref('remoteOnlineFirst', v);
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })

      Row({ space: 10 }) {
        Text($r('app.string.remote_wifi_full'))
          .fontSize(14).fontColor(this.accentTextColor() ? this.acc() : this.txtPri()).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.settings.remotePrefetchWifiOnly })
          .selectedColor(this.thm())
          .onChange((v: boolean) => {
            this.applyBoolPref('remotePrefetchWifiOnly', v);
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })

      Text($r('app.string.remote_threshold_label'))
        .fontSize(13).fontColor(this.txtSec())
        .width('100%')
        .padding({ left: 12, right: 12, top: 6, bottom: 2 })
      TextInput({ text: this.remoteCfgThreshold })
        .type(InputType.Number)
        .fontSize(14).height(38).width('100%')
        .backgroundColor(this.inputBg())
        .border({ width: 1, color: this.divColor() })
        .borderRadius(4)
        .onChange((v: string) => {
          this.remoteCfgThreshold = v;
        })

      Row() {
        Column({ space: 4 }) {
          Text($r('app.string.remote_before_label')).fontSize(12).fontColor(this.txtSec())
          TextInput({ text: this.remoteCfgBefore })
            .type(InputType.Number)
            .fontSize(14).height(38).width('100%')
            .backgroundColor(this.inputBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.remoteCfgBefore = v;
            })
        }
        .layoutWeight(1)
        Column({ space: 4 }) {
          Text($r('app.string.remote_after_label')).fontSize(12).fontColor(this.txtSec())
          TextInput({ text: this.remoteCfgAfter })
            .type(InputType.Number)
            .fontSize(14).height(38).width('100%')
            .backgroundColor(this.inputBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.remoteCfgAfter = v;
            })
        }
        .layoutWeight(1)
        .margin({ left: 10 })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6, bottom: 2 })

      Row() {
        Column({ space: 4 }) {
          Text($r('app.string.remote_retry_count_label')).fontSize(12).fontColor(this.txtSec())
          TextInput({ text: this.remoteCfgRetry })
            .type(InputType.Number)
            .fontSize(14).height(38).width('100%')
            .backgroundColor(this.inputBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.remoteCfgRetry = v;
            })
        }
        .layoutWeight(1)
        Column({ space: 4 }) {
          Text($r('app.string.remote_retry_interval_label')).fontSize(12).fontColor(this.txtSec())
          TextInput({ text: this.remoteCfgInterval })
            .type(InputType.Number)
            .fontSize(14).height(38).width('100%')
            .backgroundColor(this.inputBg())
            .border({ width: 1, color: this.divColor() })
            .borderRadius(4)
            .onChange((v: string) => {
              this.remoteCfgInterval = v;
            })
        }
        .layoutWeight(1)
        .margin({ left: 10 })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6, bottom: 2 })

      Text(this.remoteNetMetered ? $r('app.string.remote_net_metered') : $r('app.string.remote_net_wifi'))
        .fontSize(12).fontColor(this.txtSec())
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 4 })

      Row({ space: 18 }) {
        Blank()
        Text($r('app.string.common_cancel'))
          .fontSize(14).fontColor(this.txtPri())
          .padding({ left: 12, right: 6, top: 8, bottom: 8 })
          .onClick(() => {
            this.showRemoteCfg = false;
          })
        Text($r('app.string.common_ok'))
          .fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.thm())
          .padding({ left: 6, right: 12, top: 8, bottom: 8 })
          .onClick(() => {
            this.commitRemoteCfg();
          })
      }
      .width('100%')
    }
    .width('86%')
    .backgroundColor(this.cardBg())
    .borderRadius(12)
    .padding(12)
  }


  /** 0.9.58: cache manager rebuilt to Android showAppCacheDialog — five
   *  usage rows + size-cap editor + Clear all / Cancel / Save cap. */
  @Builder
  buildCacheMgrDialog() {
    Column({ space: 8 }) {
      Row() {
        Text(this.L($r('app.string.app_cache_manage')))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri()).layoutWeight(1)
        Text('\u2716')
          .fontSize(18).fontColor(this.txtHint()).width(36).height(36).textAlign(TextAlign.Center)
          .onClick(() => {
            this.showCacheMgr = false;
          })
      }
      .width('100%')
      Text(this.L($r('app.string.cache_usage_online')) + this.remoteCacheUsage)
        .fontSize(13).fontColor(this.txtPri()).width('100%')
      Text(this.L($r('app.string.cache_usage_convert')) + this.convCacheUsage)
        .fontSize(13).fontColor(this.txtPri()).width('100%')
      Text(this.L($r('app.string.cache_usage_temp')) + this.tempCacheUsage)
        .fontSize(13).fontColor(this.txtPri()).width('100%')
      Text(this.L($r('app.string.cache_usage_runtime')) + this.appCacheUsage)
        .fontSize(13).fontColor(this.txtPri()).width('100%')
      Text(this.L($r('app.string.cache_usage_total')) + this.cacheTotalUsage)
        .fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.thm()).width('100%')
      Text(this.L($r('app.string.cache_size_limit')))
        .fontSize(13).fontColor(this.txtPri()).width('100%').margin({ top: 6 })
      TextInput({ text: this.cacheMaxInput })
        .type(InputType.Number)
        .fontSize(14).height(38).width('100%')
        .backgroundColor(this.inputBg())
        .onChange((v: string) => {
          this.cacheMaxInput = v;
        })
      Row({ space: 12 }) {
        Text(this.L($r('app.string.cache_clear_all')))
          .fontSize(14).fontColor(this.thm())
          .decoration({ type: TextDecorationType.Underline, color: this.thm() })
          .onClick(() => {
            AlertDialog.show({
              title: this.L($r('app.string.cache_clear_all')),
              message: this.L($r('app.string.cache_clear_warn')),
              primaryButton: { value: this.L($r('app.string.common_cancel')), action: () => {} },
              secondaryButton: {
                value: this.L($r('app.string.cache_clear_all')),
                action: () => {
                  this.clearAllCaches();
                }
              }
            });
          })
        Blank()
        Button(this.L($r('app.string.common_cancel')))
          .fontSize(14).height(36)
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showCacheMgr = false;
          })
        Button(this.L($r('app.string.cache_save_limit')))
          .fontSize(14).height(36)
          .backgroundColor(this.thm()).fontColor(Color.White)
          .onClick(() => {
            this.saveCacheCap();
            this.showCacheMgr = false;
          })
      }
      .width('100%')
    }
    .width('80%')
    .backgroundColor(this.cardBg())
    .borderRadius(12)
    .padding(14)
  }

  /* 0.9.58: path-prefix migration dialog (Android migrationDialog parity). */
  @Builder
  buildMigrateDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showMigrate = false;
        })
      Column({ space: 10 }) {
        Text(this.L($r('app.string.backup_migrate')))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri()).width('100%')
        Text(this.L($r('app.string.msg_backup_warn')))
          .fontSize(12).fontColor('#d32f2f').width('100%')
        TextInput({ text: this.migrateFrom, placeholder: $r('app.string.migrate_from_hint') })
          .fontSize(13).height(38).width('100%')
          .backgroundColor(this.inputBg())
          .onChange((v: string) => {
            this.migrateFrom = v;
          })
        TextInput({ text: this.migrateTo, placeholder: $r('app.string.migrate_to_hint') })
          .fontSize(13).height(38).width('100%')
          .backgroundColor(this.inputBg())
          .onChange((v: string) => {
            this.migrateTo = v;
          })
        Row({ space: 12 }) {
          Blank()
          Button(this.L($r('app.string.common_cancel')))
            .fontSize(14).height(36)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.showMigrate = false;
            })
          Button(this.L($r('app.string.migrate_start')))
            .fontSize(14).height(36)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.doMigrate();
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
    }
  }

  /** 0.9.55: set/clear the app-lock password (Android PasswordDialog parity). */
  @Builder
  buildLockPassDialog() {
    Column({ space: 10 }) {
      Row() {
        Text(this.L($r('app.string.set_password')))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri()).layoutWeight(1)
        Text('\u2716')
          .fontSize(18).fontColor(this.txtHint()).width(36).height(36).textAlign(TextAlign.Center)
          .onClick(() => {
            this.showLockPass = false;
          })
      }
      .width('100%')
      TextInput({ placeholder: this.L($r('app.string.set_password')), text: this.lockPassInput })
        .fontSize(14).height(40).width('100%')
        .onChange((v: string) => {
          this.lockPassInput = v;
        })
      Row({ space: 16 }) {
        Text('清除')
          .fontSize(14).fontColor('#e57373')
          .onClick(() => {
            this.settings.appLockPass = '';
            this.settings.appLockEnabled = false;
            this.saveNow();
            this.showLockPass = false;
          })
        Blank()
        Text('确定')
          .fontSize(14).fontColor(this.thm())
          .onClick(() => {
            this.settings.appLockPass = this.lockPassInput;
            if (this.settings.appLockPass.length > 0) {
              this.settings.appLockEnabled = true;
            }
            this.saveNow();
            this.showLockPass = false;
          })
      }
      .width('100%')
    }
    .width('70%')
    .backgroundColor(this.cardBg())
    .borderRadius(12)
    .padding(14)
  }

  /** 0.9.75 P1: add/edit dictionary dialog. */
  @Builder
  buildDictEditDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showDictEdit = false;
        })
      Column({ space: 10 }) {
        Text(this.dictEditId.length > 0
          ? this.L($r('app.string.dict_edit'))
          : (this.dictEditKind === DICT_KIND_SEARCH
            ? this.L($r('app.string.dict_add_search')) : this.L($r('app.string.dict_add'))))
          .fontSize(16).fontWeight(FontWeight.Bold)
        TextInput({ text: this.dictEditName, placeholder: this.L($r('app.string.dict_name')) })
          .width('100%').height(38).fontSize(13)
          .onChange((v: string) => {
            this.dictEditName = v;
          })
        TextInput({ text: this.dictEditUrl, placeholder: 'https://example.com/search?q=%s' })
          .width('100%').height(38).fontSize(13)
          .onChange((v: string) => {
            this.dictEditUrl = v;
          })
        Text(this.L($r('app.string.dict_url_rule')))
          .fontSize(10).fontColor('#888').width('100%')
        Row({ space: 8 }) {
          Checkbox({ name: 'chk_dict_enabled', group: 'dictedit' })
            .select(this.dictEditEnabled)
            .selectedColor(this.thm())
            .onChange((v: boolean) => {
              this.dictEditEnabled = v;
            })
          Text(this.L($r('app.string.dict_builtin')))
            .fontSize(12).fontColor('#666').layoutWeight(1)
        }
        .width('100%')
        if (this.dictEditError.length > 0) {
          Text(this.dictEditError)
            .fontSize(11).fontColor('#E05252').width('100%')
        }
        Row({ space: 12 }) {
          Button(this.L($r('app.string.common_cancel')))
            .layoutWeight(1).height(36).fontSize(13)
            .backgroundColor('#e0e0e0').fontColor('#333')
            .onClick(() => {
              this.showDictEdit = false;
            })
          Button(this.L($r('app.string.common_save')))
            .layoutWeight(1).height(36).fontSize(13)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.saveDictEdit();
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(16)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  /** Round 7: KV row that opens the option popup (Android ListPreference).
   *  Reads the value inside the body (by-value builder params do not refresh). */
  @Builder
  settingsKvSheet(label: string, target: string) {
    Row() {
      Text(label)
        .fontSize(this.fsp(14)).fontColor(this.accentTextColor() ? this.acc() : this.txtPri())
        .layoutWeight(1)
      Text(this.kvValue(target))
        .fontSize(14).fontColor(this.thm())
        .decoration({ type: TextDecorationType.Underline, color: this.thm() })
        .maxLines(1)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .onClick(() => {
      this.openOptSheet(target);
    })
  }

  /** Round 7: label + switch row (Android CheckBox rows).
   *  Reads the pref inside the body (by-value builder params do not refresh). */
  @Builder
  settingsToggleRow(label: string, prefKey: string, hint: string) {
    /* 0.9.55: Android CheckBox row style — checkbox on the left */
    Row({ space: 10 }) {
      Checkbox({ name: 'chk_' + prefKey, group: 'prefs' })
        .select(this.boolPref(prefKey))
        .selectedColor(this.thm())
        .onChange((v: boolean) => {
          this.applyBoolPref(prefKey, v);
        })
      Text(label)
        .fontSize(this.fsp(13)).fontColor(this.accentTextColor() ? this.acc() : this.txtPri())
        .layoutWeight(1)
      if (hint.length > 0) {
        Text(hint).fontSize(10).fontColor(this.txtFaint())
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 4, bottom: 4 })
  }

  /** 0.9.75 P1: one dictionary/search provider row (toggle/edit/delete). */
  @Builder
  dictProviderRow(p: DictProvider) {
    Row({ space: 10 }) {
      Checkbox({ name: 'chk_dict_' + p.id, group: 'dictproviders' })
        .select(p.enabled)
        .selectedColor(this.thm())
        .onChange((v: boolean) => {
          this.setDictEnabled(p.id, v);
        })
      Column({ space: 1 }) {
        Text(p.name)
          .fontSize(this.fsp(13)).fontColor(this.txtPri()).maxLines(1)
        Text(p.url)
          .fontSize(10).fontColor(this.txtFaint()).maxLines(1)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(this.L($r('app.string.dict_edit')))
        .fontSize(12).fontColor(this.thm())
        .onClick(() => {
          this.openDictEdit(p);
        })
      Text(this.L($r('app.string.dict_delete')))
        .fontSize(12).fontColor('#E05252')
        .onClick(() => {
          this.deleteDict(p.id);
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
  }

  /** Providers of one kind (for the settings lists). */
  private dictProvidersOf(kind: string): DictProvider[] {
    const out: DictProvider[] = [];
    for (let i = 0; i < this.dictProviderList.length; i++) {
      if (this.dictProviderList[i].kind === kind) {
        out.push(this.dictProviderList[i]);
      }
    }
    return out;
  }

  private applyDictList(list: DictProvider[]): void {
    this.dictProviderList = list;
    this.settings.dictProviders = serializeDictProviders(list);
    /* a disabled/deleted default falls back to the first enabled dictionary */
    const def: DictProvider | undefined = findDictProvider(list, this.settings.dictDefaultId);
    if (def === undefined || def.kind !== DICT_KIND_DICT || !def.enabled) {
      const first: DictProvider | undefined = firstEnabledDict(list);
      this.settings.dictDefaultId = first !== undefined ? first.id : '';
      this.settings.dictLastId = this.settings.dictDefaultId;
    }
    this.saveNow();
  }

  private setDictEnabled(id: string, on: boolean): void {
    const list: DictProvider[] = this.dictProviderList.slice();
    const p: DictProvider | undefined = findDictProvider(list, id);
    if (p === undefined) {
      return;
    }
    p.enabled = on;
    this.applyDictList(list);
    console.info('[Index] Dict ' + p.name + ' enabled=' + (on ? '1' : '0'));
  }

  private deleteDict(id: string): void {
    const list: DictProvider[] = [];
    let name: string = '';
    for (let i = 0; i < this.dictProviderList.length; i++) {
      if (this.dictProviderList[i].id === id) {
        name = this.dictProviderList[i].name;
        continue;
      }
      list.push(this.dictProviderList[i]);
    }
    this.applyDictList(list);
    promptAction.showToast({ message: name + ' ' + this.L($r('app.string.dict_delete')) });
  }

  private restoreDefaultDicts(): void {
    const list: DictProvider[] = parseDictProviders('');
    this.settings.dictDefaultId = 'youdao';
    this.settings.dictLastId = 'youdao';
    this.applyDictList(list);
    promptAction.showToast({ message: this.L($r('app.string.dict_saved')) });
  }

  private openDictAdd(kind: string): void {
    this.dictEditKind = kind;
    this.dictEditId = '';
    this.dictEditName = '';
    this.dictEditUrl = '';
    this.dictEditEnabled = true;
    this.dictEditError = '';
    this.showDictEdit = true;
  }

  private openDictEdit(p: DictProvider): void {
    this.dictEditKind = p.kind;
    this.dictEditId = p.id;
    this.dictEditName = p.name;
    this.dictEditUrl = p.url;
    this.dictEditEnabled = p.enabled;
    this.dictEditError = '';
    this.showDictEdit = true;
  }

  private saveDictEdit(): void {
    const name: string = this.dictEditName.trim();
    const url: string = this.dictEditUrl.trim();
    if (name.length === 0) {
      this.dictEditError = this.L($r('app.string.dict_name_empty'));
      return;
    }
    if (!validateDictUrl(url)) {
      this.dictEditError = this.L($r('app.string.dict_invalid_url'));
      return;
    }
    for (let i = 0; i < this.dictProviderList.length; i++) {
      const p: DictProvider = this.dictProviderList[i];
      if (p.id !== this.dictEditId && p.kind === this.dictEditKind
        && p.name.toLowerCase() === name.toLowerCase()) {
        this.dictEditError = this.L($r('app.string.dict_duplicate_name'));
        return;
      }
    }
    const list: DictProvider[] = this.dictProviderList.slice();
    const existing: DictProvider | undefined = this.dictEditId.length > 0
      ? findDictProvider(list, this.dictEditId) : undefined;
    if (existing !== undefined) {
      existing.name = name;
      existing.url = url;
      existing.enabled = this.dictEditEnabled;
    } else {
      const np: DictProvider = {
        id: newDictId(), kind: this.dictEditKind, name: name, url: url,
        enabled: this.dictEditEnabled
      };
      list.push(np);
    }
    this.applyDictList(list);
    this.showDictEdit = false;
    promptAction.showToast({ message: this.L($r('app.string.dict_saved')) });
  }

  /** Standard options sheet for dictionaries/search engines. */
  /** 0.9.75 P1: download-location label / effective path. */
  private downloadLocationLabel(): string {
    if (this.settings.downloadLocation === 1) {
      return this.L($r('app.string.set_dl_public'));
    }
    if (this.settings.downloadLocation === 2) {
      return this.L($r('app.string.set_dl_ask'));
    }
    return this.L($r('app.string.set_dl_private'));
  }

  private downloadLocationPathText(): string {
    if (this.settings.downloadLocation === 1 && publicDownloadSupported()) {
      const d: string = publicDownloadDir();
      if (d.length > 0) {
        return d;
      }
    }
    return booksRoot(getContext(this));
  }

  /** 0.9.75 P1: export every file in filesDir/Books as one ZIP. */
  private async exportLibraryZip(): Promise<void> {
    const ctx = getContext(this);
    const paths: string[] = [];
    try {
      const names: string[] = fs.listFileSync(booksRoot(ctx));
      for (let i = 0; i < names.length && paths.length < 200; i++) {
        const p: string = booksRoot(ctx) + '/' + names[i];
        try {
          if (!fs.statSync(p).isDirectory()) {
            paths.push(p);
          }
        } catch (e) {
          /* skip unreadable entry */
        }
      }
    } catch (e) {
      /* empty library */
    }
    if (paths.length === 0) {
      promptAction.showToast({ message: this.L($r('app.string.export_library_empty')) });
      return;
    }
    const name: string = 'HowRead-books-' + new Date().toISOString().substring(0, 10) + '.zip';
    const uri: string = await exportBooksZip(ctx, paths, name);
    if (uri.length > 0) {
      const short: string = uri.substring(uri.lastIndexOf('/') + 1);
      promptAction.showToast({
        message: this.L($r('app.string.export_done_fmt')).replace('%s', short)
      });
      tlog('library_exported', 'books=' + paths.length);
    }
  }

  @Builder
  buildSettingsTab() {
    Scroll() {
      Column({ space: 8 }) {
        /* ===== 偏好 sub-bar + profile (Android hr07) ===== */
        Row() {
          Text($r('app.string.tab_prefs'))
            .fontSize(this.fsp(15)).fontWeight(FontWeight.Medium).fontColor(Color.White)
            .onClick(() => {
              /* hidden diagnostics: tap the title 3 times to toggle the NAPI self-test */
              this.apiTestTaps++;
              if (this.apiTestTaps >= 3) {
                this.showApiTest = !this.showApiTest;
                this.apiTestTaps = 0;
                console.info(`[Index] API test panel: ${this.showApiTest}`);
              }
            })
          Blank()
          Text($r('app.string.drawer_exit_app'))
            .fontSize(this.fsp(14)).fontColor(Color.White)
            .decoration({ type: TextDecorationType.Underline, color: Color.White })
            .onClick(() => {
              this.exitApp();
            })
        }
        .width('100%')
        .height(40)
        .padding({ left: 12, right: 12 })
        .backgroundColor('#4a5ac0')

        /* 配置文件 row: avatar letter + profile name + gear (Android profile section) */
        Row({ space: 12 }) {
          Text($r('app.string.drawer_config'))
            .fontSize(this.fsp(14)).fontColor(this.txtPri())
          Blank()
          Column() {
            Text(this.profileDisplayName().length > 0 ? this.profileDisplayName().charAt(0).toUpperCase() : 'H')
              .fontSize(18).fontWeight(FontWeight.Bold).fontColor(Color.White)
          }
          .width(42).height(42)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.thm())
          .borderRadius(21)
          Text(this.profileDisplayName())
            .fontSize(this.fsp(15)).fontColor(this.thm())
            .decoration({ type: TextDecorationType.Underline, color: this.thm() })
          Image($r('app.media.ic_settings'))
            .width(22).height(22).fillColor('#00897B')
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 10, bottom: 2 })
        .onClick(() => {
          this.openProfilePanel();
        })

        /* 0.9.21: 「重置」→「恢复默认配置」+ full factory reset (Android CHANGES
         * 2026-10-06: 应用重置并入原有入口). Book files are never touched. */
        Text($r('app.string.restore_default_config'))
          .fontSize(this.fsp(14)).fontColor(this.thm())
          .decoration({ type: TextDecorationType.Underline, color: this.thm() })
          .width('100%')
          .padding({ left: 12, bottom: 4 })
          .onClick(() => {
            this.confirmFactoryReset();
          })

        /* ================= 1. 书库设置 (Android section1) ================= */
        this.settingsGroupBar(this.L($r('app.string.set_library_group')), 'lib')
        if (this.groupExp['lib'] === true) {
          /* --- 格式设置 (Android populateFormats) --- */
          this.settingsSubBar(this.L($r('app.string.set_formats_group')), 'fmt')
          if (this.groupExp['fmt'] === true) {
            Column({ space: 2 }) {
              ForEach(FORMAT_ROWS, (row: string[]) => {
                Row({ space: 10 }) {
                  Checkbox({ name: 'fmt_' + row[0], group: 'formats' })
                    .select(this.fmtIsOn(row[0]))
                    .selectedColor(this.thm())
                    .onChange((v: boolean) => {
                      this.fmtToggle(row[0], v);
                    })
                  Text(row[1])
                    .fontSize(this.fsp(13)).fontColor(this.txtPri()).layoutWeight(1)
                  Text('' + this.fmtCount(row[0]))
                    .fontSize(12).fontColor(this.txtHint())
                }
                .width('100%')
                .padding({ left: 12, right: 14, top: 4, bottom: 4 })
              }, (row: string[]) => `fmt_${row[0]}`)
            }
            .width('100%')
          }

          /* --- 书库设置 (Android populateLibrarySettings) --- */
          this.settingsSubBar(this.L($r('app.string.set_library_group')), 'libset')
          if (this.groupExp['libset'] === true) {
            this.settingsToggleRow(this.L($r('app.string.set_autoscan')), 'autoScanOnStart', '')
            this.settingsToggleRow(this.L($r('app.string.set_surname_first')), 'authorSurnameFirst', '')
            this.settingsToggleRow(this.L($r('app.string.set_skip_nomedia')), 'skipNoMediaFolders', '')
            this.settingsToggleRow(this.L($r('app.string.set_pdf_meta_title')), 'authorTitleFromMetaPDF', '')
            this.settingsToggleRow(this.L($r('app.string.set_use_filename')), 'showOnlyOriginalFileNames', '')
            this.settingsToggleRow(this.L($r('app.string.set_use_calibre_opf')), 'useCalibreOpf', '')
            this.settingsToggleRow(this.L($r('app.string.set_show_desc')), 'showBookDescription', '')
            this.settingsToggleRow(this.L($r('app.string.set_hide_read')), 'hideReadBooks', '')
            this.settingsToggleRow(this.L($r('app.string.set_series_in_title')), 'seriesNumberInTitle', '')
            this.settingsToggleRow(this.L($r('app.string.set_auto_add_lib')), 'autoAddToLibrary', '')
          }

          /* --- 书库显示配置 (Android libraryDisplayConfig) --- */
          this.settingsSubBar(this.L($r('app.string.set_lib_display')), 'libdisp')
          if (this.groupExp['libdisp'] === true) {
            Row({ space: 6 }) {
              Text(this.L($r('app.string.view_list')))
                .fontSize(this.fsp(13)).fontColor(this.txtSec()).width(52)
              Text('' + this.seekClampLo(this.settings.coverListSize))
                .fontSize(13).fontColor(this.thm()).width(38).textAlign(TextAlign.End)
              Button('\u2212')
                .fontSize(13).width(28).height(28).padding(0)
                .backgroundColor(this.chipBg()).fontColor(this.txtPri())
                .onClick(() => {
                  this.settings.coverListSize = Math.max(40, this.settings.coverListSize - 2);
                  this.saveNow();
                })
              Slider({ value: this.seekClampLo(this.settings.coverListSize), min: 40, max: this.seekMax(), step: 2 })
                .layoutWeight(1)
                .onChange((value: number, mode: SliderChangeMode) => {
                  this.settings.coverListSize = Math.round(value);
                  if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                    this.saveNow();
                  }
                })
              Button('+')
                .fontSize(13).width(28).height(28).padding(0)
                .backgroundColor(this.chipBg()).fontColor(this.txtPri())
                .onClick(() => {
                  this.settings.coverListSize = Math.min(this.seekMax(), this.settings.coverListSize + 2);
                  this.saveNow();
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            Row({ space: 6 }) {
              Text(this.L($r('app.string.set_grid')))
                .fontSize(this.fsp(13)).fontColor(this.txtSec()).width(52)
              Text('' + this.seekClampLo(this.settings.coverGridSize))
                .fontSize(13).fontColor(this.thm()).width(38).textAlign(TextAlign.End)
              Button('\u2212')
                .fontSize(13).width(28).height(28).padding(0)
                .backgroundColor(this.chipBg()).fontColor(this.txtPri())
                .onClick(() => {
                  this.settings.coverGridSize = Math.max(40, this.settings.coverGridSize - 2);
                  this.saveNow();
                })
              Slider({ value: this.seekClampLo(this.settings.coverGridSize), min: 40, max: this.seekMax(), step: 2 })
                .layoutWeight(1)
                .onChange((value: number, mode: SliderChangeMode) => {
                  this.settings.coverGridSize = Math.round(value);
                  if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                    this.saveNow();
                  }
                })
              Button('+')
                .fontSize(13).width(28).height(28).padding(0)
                .backgroundColor(this.chipBg()).fontColor(this.txtPri())
                .onClick(() => {
                  this.settings.coverGridSize = Math.min(this.seekMax(), this.settings.coverGridSize + 2);
                  this.saveNow();
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            Row({ space: 8 }) {
              Text(this.L($r('app.string.set_cover_columns')))
                .fontSize(this.fsp(13)).fontColor(this.txtSec())
              Text('' + this.gridColumnsDerived())
                .fontSize(14).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.openOptSheet('cols');
                })
              Blank()
              Text(this.L($r('app.string.set_reset')))
                .fontSize(13).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.confirmSeekReset();
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            Divider().color(this.divColor())
              .margin({ left: 12, right: 12 })
            this.settingsToggleRow(this.L($r('app.string.set_show_covers')), 'showBookCovers', '')
            Row({ space: 8 }) {
              Text(this.L($r('app.string.set_show_label')))
                .fontSize(this.fsp(13)).fontColor(this.txtSec())
              Text(this.settings.cardSource === 0 ? this.L($r('app.string.sort_recent')) : this.L($r('app.string.set_starred')))
                .fontSize(14).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.openOptSheet('widgetShow');
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            Row({ space: 8 }) {
              Text(this.L($r('app.string.set_layout_label')))
                .fontSize(this.fsp(13)).fontColor(this.txtSec())
              Text(this.settings.widgetLayout === 1 ? this.L($r('app.string.set_grid')) : this.L($r('app.string.view_list')))
                .fontSize(14).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.openOptSheet('widgetLayout');
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            Row({ space: 8 }) {
              Text(this.L($r('app.string.set_books_count')))
                .fontSize(this.fsp(13)).fontColor(this.txtSec())
              Text('' + this.settings.cardCount)
                .fontSize(14).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.openOptSheet('widgetCount');
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          }

          /* --- 封面配置 (Android coversConfig) --- */
          this.settingsSubBar(this.L($r('app.string.set_covers')), 'cov')
          if (this.groupExp['cov'] === true) {
            this.settingsToggleRow(this.L($r('app.string.set_cover_shadow')), 'coverEffect', '')
            this.settingsToggleRow(this.L($r('app.string.set_cover_crop')), 'cropCovers', '')
            this.settingsToggleRow(this.L($r('app.string.set_cover_border')), 'coverBorderShadow', '')
          }

          /* --- 阅读配置 (Android readingConfig) --- */
          this.settingsSubBar(this.L($r('app.string.set_reading_cfg')), 'read')
          if (this.groupExp['read'] === true) {
            this.settingsKvSheet(this.L($r('app.string.set_single_tap')), 'readingSingle')
            this.settingsKvSheet(this.L($r('app.string.set_reading_double')), 'readingDouble')
            /* 打开应用时需输入密码 + 密码 (Android isAppPassword + appPassword) */
            Row({ space: 10 }) {
              Checkbox({ name: 'chk_appLockEnabled', group: 'prefs' })
                .select(this.settings.appLockEnabled)
                .selectedColor(this.thm())
                .onChange((v: boolean) => {
                  this.applyBoolPref('appLockEnabled', v);
                })
              Text(this.L($r('app.string.set_app_lock')))
                .fontSize(this.fsp(13)).fontColor(this.accentTextColor() ? this.acc() : this.txtPri())
                .layoutWeight(1)
              Text(this.L($r('app.string.set_password')))
                .fontSize(14).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.lockPassInput = this.settings.appLockPass;
                  this.showLockPass = true;
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 4, bottom: 4 })
            this.settingsToggleRow(this.L($r('app.string.set_open_last')), 'openLastBook', '')
            this.settingsToggleRow(this.L($r('app.string.set_always_p1')), 'alwaysPage1', '')
            this.settingsToggleRow(this.L($r('app.string.set_restore_search')), 'restoreSearchQuery', '')
            this.settingsToggleRow(this.L($r('app.string.set_lock_books')), 'lockBooksByDefault', '')
            this.settingsToggleRow(this.L($r('app.string.set_exit_confirm')), 'showExitDialog', '')
            this.settingsToggleRow(this.L($r('app.string.set_accessibility_mode')), 'accessibilityMode', '')
            this.settingsToggleRow(this.L($r('app.string.set_context_menu')), 'contextMenuIntegration', '')
          }
        }

        /* ================= 2. 常规设置 (Android section2) ================= */
        this.settingsGroupBar(this.L($r('app.string.set_general')), 'gen')
        if (this.groupExp['gen'] === true) {
          /* 调试日志 (Android debugLogHeader row + config container) — moved to
           * the top of 常规设置 per the Android row order (0.9.55) */
          Row({ space: 10 }) {
            Image($r('app.media.ic_sliders'))
              .width(18).height(18).fillColor(this.isDark() ? this.thm() : '#00897B')
            Text('调试日志')
              .fontSize(this.fsp(15)).fontColor(this.isDark() ? this.thm() : '#00897B')
              .decoration({ type: TextDecorationType.Underline, color: this.isDark() ? this.thm() : '#00897B' })
              .layoutWeight(1)
            Text('debug-log.txt')
              .fontSize(11).fontColor(this.txtFaint()).maxLines(1)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .onClick(() => {
            if (!(this.groupExp['dbglog'] === true)) {
              this.dbgLogOn = debugLogIsOn();
            }
            this.toggleGroup('dbglog');
          })

          if (this.groupExp['dbglog'] === true) {
            Row({ space: 8 }) {
              Text('启用调试日志（记录打开/远程/长按定位日志）')
                .fontSize(14).fontColor(this.accentTextColor() ? this.acc() : this.txtPri())
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.dbgLogOn })
                .selectedColor(this.thm())
                .onChange((v: boolean) => {
                  this.dbgLogOn = v;
                  debugLogSetEnabled(getContext(this), v);
                  tlog('debug_log_' + (v ? 'on' : 'off'));
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            Row() {
              Text('导出调试日志')
                .fontSize(14).fontColor(this.accentTextColor() ? this.acc() : this.txtPri())
                .layoutWeight(1)
              Text(this.settings.debugLogExportPath.length > 0 ? this.dbgLogExportHint() : '')
                .fontSize(11).fontColor(this.txtFaint()).maxLines(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 9, bottom: 9 })
            .onClick(() => {
              this.exportDebugLog();
            })
            Row() {
              Text('清空调试日志')
                .fontSize(14).fontColor(this.accentTextColor() ? this.acc() : this.txtPri())
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 9, bottom: 9 })
            .onClick(() => {
              debugLogClear(getContext(this)).then(() => {
                promptAction.showToast({ message: '调试日志已清零，下次写入自动重建' });
              });
              tlog('debug_log_cleared');
            })
          }

          this.settingsKvSheet(this.L($r('app.string.set_screen')), 'screen')
          this.settingsKvSheet(this.L($r('app.string.set_orientation')), 'orient')
          this.settingsKvSheet(this.L($r('app.string.set_language')), 'lang')
          Row() {
            Text(this.L($r('app.string.sync_title')) + '(Pro)')
              .fontSize(this.fsp(14)).fontColor(this.txtPri()).layoutWeight(1)
            Text(this.syncCfg.enabled
              ? (this.syncCfg.lastSyncTime.length > 0 ? '\u4E0A\u6B21\uFF1A' + this.syncCfg.lastSyncTime.substring(0, 16).replace('T', ' ') : $r('app.string.set_enabled'))
              : $r('app.string.set_disabled'))
              .fontSize(14).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .maxLines(2)
              .textAlign(TextAlign.End)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .onClick(() => {
            /* 0.9.69: Pro gate (Android webdavSyncRow parity) */
            if (!this.proNetGate()) {
              return;
            }
            loadSyncConfig(getContext(this)).then((c: SyncConfig) => {
              this.syncCfg = c;
              this.syncTestOut = '';
              this.showSyncDialog = true;
            });
          })
          Row() {
            Text(this.L($r('app.string.set_ai_model')) + '(Pro)')
              .fontSize(this.fsp(14)).fontColor(this.txtPri()).layoutWeight(1)
            Text(this.aiCfg.model.length > 0 ? this.aiCfg.provider + ' \u00B7 ' + this.aiCfg.model : $r('app.string.set_not_configured'))
              .fontSize(14).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .maxLines(2)
              .textAlign(TextAlign.End)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .onClick(() => {
            /* 0.9.69: Pro gate (Android aiConfigRow parity) */
            if (!this.proNetGate()) {
              return;
            }
            loadAiConfig(getContext(this)).then((c: AiConfig) => {
              this.aiCfg = c;
              this.aiTestIn = '';
              this.aiTestOut = '';
              this.aiModels = [];
              this.refreshAiVendors();
              this.showAiDialog = true;
            });
          })
          /* 在线阅读(Pro): state row -> RemoteCacheDialog (Android remoteConfigRow) */
          Row() {
            Text('在线阅读(Pro)')
              .fontSize(this.fsp(14)).fontColor(this.txtPri()).layoutWeight(1)
            Text(this.settings.remoteOnlineFirst ? this.L($r('app.string.remote_state_on')) : this.L($r('app.string.remote_state_off')))
              .fontSize(14).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .onClick(() => {
            /* 0.9.69: Pro gate (Android remoteConfigRow parity) */
            if (!this.proNetGate()) {
              return;
            }
            this.remoteCfgThreshold = '' + this.settings.remoteWholeBookThresholdMB;
            this.remoteCfgBefore = '' + this.settings.remoteWindowBeforePct;
            this.remoteCfgAfter = '' + this.settings.remoteWindowAfterPct;
            this.remoteCfgRetry = '' + this.settings.remoteRetryCount;
            this.remoteCfgInterval = '' + this.settings.remoteRetryIntervalMs;
            isMeteredNetwork().then((v: boolean) => {
              this.remoteNetMetered = v;
            });
            this.showRemoteCfg = true;
          })
          /* 缓存管理: total-usage row -> cache manager dialog (Android appCacheManageRow) */
          Row() {
            Text(this.L($r('app.string.app_cache_manage')))
              .fontSize(this.fsp(14)).fontColor(this.txtPri()).layoutWeight(1)
            Text(this.cacheTotalUsage)
              .fontSize(14).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .onClick(() => {
            promptAction.showToast({ message: this.L($r('app.string.cache_calculating')) });
            this.cacheMaxInput = String(this.settings.remoteCacheMaxMB);
            this.refreshCacheUsage();
            this.showCacheMgr = true;
          })
          /* 备份配置 (Android backupConfig sub-bar; last row of 常规设置) */
          this.settingsSubBar(this.L($r('app.string.set_backup')), 'backup')
          if (this.groupExp['backup'] === true) {
            /* 0.9.58: Android backupConfigContainer parity — description,
             * Import/Export/Migrate links, then 4 label|value path rows. */
            Text(this.L($r('app.string.msg_migration')))
              .fontSize(11).fontColor(this.txtHint())
              .width('100%')
              .padding({ left: 12, right: 12, top: 2, bottom: 2 })
            Row({ space: 24 }) {
              Text(this.L($r('app.string.backup_import')))
                .fontSize(13).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.doRestore();
                })
              Text(this.L($r('app.string.backup_export')))
                .fontSize(13).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.doBackup();
                })
              Text(this.L($r('app.string.backup_migrate')))
                .fontSize(13).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  /* 0.9.58: seed with rootFolder's ABSOLUTE path —
                   * resolveFolderPath appends a relative value under the
                   * root, so passing rootFolder itself would double it
                   * (…/HowRead/HowRead). */
                  let rootAbs = this.settings.rootFolder;
                  if (rootAbs.length === 0) {
                    rootAbs = 'HowRead';
                  }
                  this.migrateFrom = rootAbs.startsWith('/')
                    ? rootAbs
                    : (getContext(this) as common.UIAbilityContext).filesDir + '/' + rootAbs;
                  this.migrateTo = '';
                  this.showMigrate = true;
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 4, bottom: 4 })
            if (this.backupText.length > 0) {
              Text(this.backupText)
                .fontSize(11).fontColor(this.txtHint()).textAlign(TextAlign.Center).width('100%')
            }
            /* 0.9.75 P1: v2 backup content + secrets switch */
            Text(this.L($r('app.string.backup_contents')))
              .fontSize(11).fontColor(this.txtHint())
              .width('100%').padding({ left: 12, right: 12, top: 2, bottom: 2 })
            this.settingsToggleRow(this.L($r('app.string.backup_include_secrets')), 'backupIncludeSecrets', '')
            Column({ space: 2 }) {
              this.folderPrefRowLR(this.L($r('app.string.set_root_folder')), 'root')
              this.folderPrefRowLR(this.L($r('app.string.set_fonts_folder')), 'fonts')
              this.folderPrefRowLR(this.L($r('app.string.set_audio_folder')), 'tts')
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .alignItems(HorizontalAlign.Start)
            /* 0.9.75 P1: download location really drives the download target */
            this.settingsSubBar(this.L($r('app.string.set_download_location')), 'dl')
            if (this.groupExp['dl'] === true) {
              Row() {
                Text(this.L($r('app.string.set_download_location')))
                  .fontSize(this.fsp(14)).fontColor(this.txtPri())
                  .layoutWeight(1)
                Text(this.downloadLocationLabel())
                  .fontSize(14).fontColor(this.thm())
                  .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                  .maxLines(1)
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .onClick(() => {
                this.openOptSheet('dlLocation');
              })
              Text(this.L($r('app.string.set_dl_current_path')) + ': ' + this.downloadLocationPathText())
                .fontSize(10).fontColor(this.txtFaint())
                .width('100%').padding({ left: 12, right: 12, bottom: 4 })
              Row() {
                Text(this.L($r('app.string.export_library_zip')))
                  .fontSize(13).fontColor(this.thm())
                  .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 2, bottom: 8 })
              .onClick(() => {
                this.exportLibraryZip();
              })
            }
          }
        }



                /* ================= 3b. 网页词典 (0.9.75 P1) ================= */
        this.settingsSubBar(this.L($r('app.string.set_webdict')), 'dict')
        if (this.groupExp['dict'] === true) {
          this.settingsToggleRow(this.L($r('app.string.dict_remember')), 'dictRemember', '')
          this.settingsKvSheet(this.L($r('app.string.dict_default')), 'dictDefault')
          this.settingsKvSheet(this.L($r('app.string.dict_from_lang')), 'dictFrom')
          this.settingsKvSheet(this.L($r('app.string.dict_to_lang')), 'dictTo')
          Text(this.L($r('app.string.dict_list')))
            .fontSize(this.fsp(13)).fontColor(this.txtHint())
            .width('100%').padding({ left: 12, right: 12, top: 4, bottom: 2 })
          ForEach(this.dictProvidersOf(DICT_KIND_DICT), (p: DictProvider) => {
            this.dictProviderRow(p)
          }, (p: DictProvider) => 'dict_' + p.id + (p.enabled ? '_1' : '_0'))
          Row() {
            Text('+ ' + this.L($r('app.string.dict_add')))
              .fontSize(13).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .onClick(() => {
                this.openDictAdd(DICT_KIND_DICT);
              })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          Text(this.L($r('app.string.dict_search_list')))
            .fontSize(this.fsp(13)).fontColor(this.txtHint())
            .width('100%').padding({ left: 12, right: 12, top: 4, bottom: 2 })
          ForEach(this.dictProvidersOf(DICT_KIND_SEARCH), (p: DictProvider) => {
            this.dictProviderRow(p)
          }, (p: DictProvider) => 'search_' + p.id + (p.enabled ? '_1' : '_0'))
          Row({ space: 24 }) {
            Text('+ ' + this.L($r('app.string.dict_add_search')))
              .fontSize(13).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .onClick(() => {
                this.openDictAdd(DICT_KIND_SEARCH);
              })
            Text(this.L($r('app.string.dict_restore_default')))
              .fontSize(13).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .onClick(() => {
                this.restoreDefaultDicts();
              })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 4, bottom: 8 })
        }

        /* ================= 4. UI 配置 (Android section4) ================= */
        this.settingsGroupBar(this.L($r('app.string.set_ui')), 'ui')
        if (this.groupExp['ui'] === true) {
          /* --- 主题配置 (Android themeConfig; 0.9.56 row alignment:
           *      主题/主题颜色/着重色/字体大小 label-left value-right) --- */
          this.settingsSubBar(this.L($r('app.string.set_theme_cfg')), 'theme')
          if (this.groupExp['theme'] === true) {
            this.settingsKvSheet(this.L($r('app.string.set_theme')), 'themename')
            Row({ space: 8 }) {
              Text(this.L($r('app.string.set_theme_color')))
                .fontSize(this.fsp(13)).fontColor(this.accentTextColor() ? this.acc() : this.txtPri())
                .layoutWeight(1)
              ForEach(STYLE_COLORS, (hex: string) => {
                this.colorSwatch(hex, (this.settings.themeColor.length > 0 ? this.settings.themeColor : '#3949AB') === hex, 0)
              }, (hex: string) => 'sc_' + hex)
              this.colorSwatch('', false, 0)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            Row({ space: 8 }) {
              Text(this.L($r('app.string.set_accent')))
                .fontSize(this.fsp(13)).fontColor(this.accentTextColor() ? this.acc() : this.txtPri())
                .layoutWeight(1)
              Checkbox({ name: 'chk_accentTextColor', group: 'prefs' })
                .select(this.settings.accentTextColor)
                .selectedColor(this.thm())
                .onChange((v: boolean) => {
                  this.applyBoolPref('accentTextColor', v);
                })
              ForEach(ACCENT_COLORS, (hex: string) => {
                this.colorSwatch(hex, (this.settings.accentColor.length > 0 ? this.settings.accentColor : '#03A9F4') === hex, 1)
              }, (hex: string) => 'ac_' + hex)
              this.colorSwatch('', false, 1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            this.settingsKvSheet(this.L($r('app.string.set_font_size')), 'fontscale')
          }

          /* --- 标签栏配置 (Android tabsConfig; 0.9.56 row alignment:
           *      标签栏 KV + 显示动画 checkbox + per-tab 显示/⇅ + 重置/应用;
           *      显示 checkbox 是安卓的"从栏里隐藏页签"，鸿蒙页签固定 4 个
           *      不支持隐藏 → 按用户要求灰色锁定) --- */
          this.settingsSubBar(this.L($r('app.string.set_tabs_cfg')), 'tabs')
          if (this.groupExp['tabs'] === true) {
            this.settingsKvSheet(this.L($r('app.string.tabs_position')), 'tabpos')
            this.settingsToggleRow(this.L($r('app.string.set_prefs_in_drawer')), 'showPrefsInDrawer', '')
            ForEach(this.tabDisplay, (tabIdx: number, pos: number) => {
              Row({ space: 10 }) {
                Image(TAB_ICONS[tabIdx])
                  .width(22).height(22).fillColor(this.txtSec())
                Text(TAB_NAMES[tabIdx])
                  .fontSize(this.fsp(13)).fontColor(this.txtPri()).layoutWeight(1)
                Checkbox({ name: 'tabvis_' + pos, group: 'tabvis' })
                  .select(true)
                  .selectedColor('#BDBDBD')
                  .enabled(false)
                Text(this.L($r('app.string.set_visible')))
                  .fontSize(12).fontColor(this.txtFaint())
                Column({ space: 2 }) {
                  Text('\u2191')
                    .fontSize(13).fontColor(pos > 0 ? this.thm() : this.txtFaint())
                    .width(26).height(20).textAlign(TextAlign.Center)
                    .onClick(() => {
                      this.moveTab(pos, -1);
                    })
                  Text('\u2193')
                    .fontSize(13).fontColor(pos < this.tabDisplay.length - 1 ? this.thm() : this.txtFaint())
                    .width(26).height(20).textAlign(TextAlign.Center)
                    .onClick(() => {
                      this.moveTab(pos, 1);
                    })
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 5, bottom: 5 })
            }, (tabIdx: number, pos: number) => `tabrow_${pos}_${tabIdx}`)
            Row({ space: 8 }) {
              Text(this.L($r('app.string.set_reset')))
                .fontSize(14).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .layoutWeight(1)
                .onClick(() => {
                  this.settings.tabsOrder = '';
                  this.saveNow();
                  this.loadTabOrder();
                })
              Text(this.L($r('app.string.set_apply')))
                .fontSize(14).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .layoutWeight(1)
                .textAlign(TextAlign.End)
                .onClick(() => {
                  this.saveNow();
                  this.loadTabOrder();
                  promptAction.showToast({ message: $r('app.string.set_applied') });
                  tlog('tabs_apply');
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 6 })
          }

          /* 软件说明 (Android aboutSoftware row; 2026-09-18 移入 UI 配置组内) */
          Row({ space: 12 }) {
            Image($r('app.media.ic_info'))
              .width(22).height(22).fillColor(this.thm())
            Text($r('app.string.drawer_about'))
              .fontSize(this.fsp(15)).fontColor(this.thm())
              .decoration({ type: TextDecorationType.Underline, color: this.thm() })
              .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .onClick(() => {
            this.activeOverlay = 3;
          })
        }

        /* ===== NAPI self-test (diagnostics, hidden by default; tap 3x on title) ===== */
        if (this.showApiTest) {
          Text(this.status)
            .fontSize(12)
            .fontColor(Color.Gray)
            .textAlign(TextAlign.Center)
            .width('94%')

          Text(this.pageInfo)
            .fontSize(12)
            .fontColor(Color.Blue)

          if (this.pixelMap) {
            Image(this.pixelMap)
              .objectFit(ImageFit.Contain)
              .width('70%')
              .borderRadius(6)
          }

          Column() {
            Text(this.textResult)
              .fontSize(10)
              .fontColor(this.txtMid())
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Clip })
              .width('92%')
          }
          .padding(8)
          .backgroundColor(this.cardBg())
          .borderRadius(8)
          .width('94%')

          Text(this.docInfo)
            .fontSize(10)
            .fontColor(Color.Green)

          Column({ space: 4 }) {
            Text(this.tocText).fontSize(11).fontColor(this.txtSec())
            Text(this.pageSizeText).fontSize(11).fontColor(this.txtSec())
            Text(this.asyncRenderText).fontSize(11).fontColor('#2a7')
            Text(this.rotatedText).fontSize(11).fontColor('#2a7')
            Text(this.invertedText).fontSize(11).fontColor('#2a7')
            Text(this.epubText).fontSize(11).fontColor('#b60')
            Text(this.cropText).fontSize(11).fontColor('#2a7')
            Text(this.layoutText).fontSize(11).fontColor('#2a7')
            Text(this.fmtText).fontSize(11).fontColor('#b60')
          }
          .width('94%')
          .padding(8)
          .backgroundColor(this.inputBg())
          .borderRadius(8)
        }
      }
      .width('100%')
      .padding({ top: 8, bottom: 16 })
    }
    .width('100%')
    .height('100%')
  }

  /* ===================== Round 7: helpers, dialogs and About ===================== */

  /** Android-style placeholder cover color: stable per title (BookColors
   *  shelf palette), so coverless books render as colored book spines. */
  private coverFallbackColor(title: string): string {
    const palette: string[] = ['#7b3030', '#5e4b8b', '#8a8a4a', '#3d6b52', '#4a5a7a', '#7a5a3d', '#8b3d5e', '#4f6b8b'];
    let h = 0;
    for (let i = 0; i < title.length; i++) {
      h = (h * 31 + title.charCodeAt(i)) % 100000;
    }
    return palette[h % palette.length];
  }

  /** Dynamic theme (brand) color from AppStorage (prefs themeColor, '' = default). */
  private thm(): string {
    return this.stThemeHex.length > 0 ? this.stThemeHex : '#3949AB';
  }

  /** Dynamic accent color from AppStorage (prefs accentColor, '' = default). */
  private acc(): string {
    return this.stAccentHex.length > 0 ? this.stAccentHex : '#03A9F4';
  }

  /** Accent used for text highlights (Android isAccentTextColor). */
  private accentTextColor(): boolean {
    return this.settings.accentTextColor;
  }

  /** Global UI font scale for key text sites (Android appFontScale). */
  private fsp(n: number): number {
    const k: number = this.stFontScale > 0 ? this.stFontScale : 1.0;
    return Math.round(n * k);
  }

  /* ===================== night/day theme (Android night mode parity) ===================== */

  /** Dark UI active for theme=深色(1)/OLED(2); ink(3) stays light like Android. */
  private isDark(): boolean {
    return this.settings.theme === 1 || this.settings.theme === 2;
  }

  /** Bar surfaces (top bar / tabBar / group bars): dark navy at night, brand color by day. */
  private barColor(): string {
    return this.isDark() ? '#282b40' : this.thm();
  }

  /** Page/content area background. */
  private pageBg(): string {
    return this.isDark() ? '#1e1e1e' : '#f5f5f5';
  }

  /** Card / dialog surface background. */
  private cardBg(): string {
    return this.isDark() ? '#2a2a2a' : '#ffffff';
  }

  /** Primary text (was #333). */
  private txtPri(): string {
    return this.isDark() ? '#e0e0e0' : '#333';
  }

  /** Secondary text (was #555). */
  private txtSec(): string {
    return this.isDark() ? '#aaaaaa' : '#555';
  }

  /** Muted text (was #666). */
  private txtMid(): string {
    return this.isDark() ? '#999999' : '#666';
  }

  /** Hint text (was #777/#888). */
  private txtHint(): string {
    return this.isDark() ? '#8a8a8a' : '#777';
  }

  /** Faint text (was #999/#999999). */
  private txtFaint(): string {
    return this.isDark() ? '#777777' : '#999';
  }

  /** Chip / secondary button background (was #e0e0e0). */
  private chipBg(): string {
    return this.isDark() ? '#3a3a3a' : '#e0e0e0';
  }

  /** Divider / border color (was #ddd/#eee/#ccc). */
  private divColor(): string {
    return this.isDark() ? '#3a3a3a' : '#e0e0e0';
  }

  /** Input field / subtle inset background (was #f0f0f0/#f5f5f5/#fafafa). */
  private inputBg(): string {
    return this.isDark() ? '#333333' : '#f0f0f0';
  }

  /** Collapse/expand a pref group (reassign the Record so @State notices). */
  private toggleGroup(key: string): void {
    const r: Record<string, boolean> = {};
    const keys: string[] = Object.keys(this.groupExp);
    for (let i = 0; i < keys.length; i++) {
      r[keys[i]] = this.groupExp[keys[i]] === true;
    }
    r[key] = !(this.groupExp[key] === true);
    this.groupExp = r;
  }

  /** 书库中该格式族的数量（按扩展名归族，2026-09-18）。 */
  private fmtCount(key: string): number {
    const exts: string[] | undefined = FORMAT_EXTS[key];
    if (exts === undefined) {
      return 0;
    }
    let n: number = 0;
    for (let i = 0; i < this.recentBooks.length; i++) {
      const pth: string = this.recentBooks[i].path.toLowerCase();
      const dot: number = pth.lastIndexOf('.');
      if (dot >= 0 && exts.indexOf(pth.substring(dot + 1)) >= 0) {
        n++;
      }
    }
    return n;
  }

  /** Current scan-format whitelist is empty (everything on)? */
  private fmtIsOn(key: string): boolean {
    const m: Record<string, boolean> = parseScanFormats(this.settings.scanFormats);
    const keys: string[] = Object.keys(m);
    if (keys.length === 0) {
      return true;
    }
    return m[key] !== false;
  }

  /** Flip one scan-format family and persist (Android AppState.support*). */
  private fmtToggle(key: string, on: boolean): void {
    const m: Record<string, boolean> = parseScanFormats(this.settings.scanFormats);
    m[key] = on;
    this.settings.scanFormats = JSON.stringify(m);
    this.saveNow();
    console.info(`[Index] Scan format ${key}: ${on}`);
  }

  /** Apply a boolean pref by key (used by the switch rows). */
  private applyBoolPref(key: string, v: boolean): void {
    if (key === 'autoScanOnStart') {
      this.settings.autoScanOnStart = v;
    } else if (key === 'hideReadBooks') {
      this.settings.hideReadBooks = v;
      this.loadLibrary();
    } else if (key === 'showBookDescription') {
      this.settings.showBookDescription = v;
    } else if (key === 'authorSurnameFirst') {
      this.settings.authorSurnameFirst = v;
    } else if (key === 'skipNoMediaFolders') {
      this.settings.skipNoMediaFolders = v;
    } else if (key === 'showBookCovers') {
      this.settings.showBookCovers = v;
    } else if (key === 'coverEffect') {
      this.settings.coverEffect = v;
    } else if (key === 'cropCovers') {
      this.settings.cropCovers = v;
    } else if (key === 'coverBorderShadow') {
      this.settings.coverBorderShadow = v;
    } else if (key === 'appLockEnabled') {
      /* Android parity: a password must exist before the switch turns on */
      if (v && this.settings.appLockPass.length === 0) {
        this.lockPassInput = '';
        this.showLockPass = true;
        return;
      }
      this.settings.appLockEnabled = v;
    } else if (key === 'appLockBiometric') {
      if (!biometricAvailable()) {
        promptAction.showToast({ message: $r('app.string.pref_biometric_na') });
        return;
      }
      this.settings.appLockBiometric = v;
    } else if (key === 'openLastBook') {
      this.settings.openLastBook = v;
    } else if (key === 'alwaysPage1') {
      this.settings.alwaysPage1 = v;
    } else if (key === 'showExitDialog') {
      this.settings.showExitDialog = v;
    } else if (key === 'fullscreen') {
      this.settings.fullscreen = v;
      this.applyFullscreen(v);
    } else if (key === 'accentTextColor') {
      this.settings.accentTextColor = v;
    } else if (key === 'tabPositionTop') {
      this.settings.tabPositionTop = v;
    } else if (key === 'tabIconOnly') {
      this.settings.tabIconOnly = v;
    } else if (key === 'showPrefsInDrawer') {
      this.settings.showPrefsInDrawer = v;
    } else if (key === 'showTopBarInfo') {
      this.settings.showTopBarInfo = v;
    } else if (key === 'remoteOnlineFirst') {
      this.settings.remoteOnlineFirst = v;
    } else if (key === 'remotePrefetchWifiOnly') {
      this.settings.remotePrefetchWifiOnly = v;
    } else if (key === 'authorTitleFromMetaPDF') {
      this.settings.authorTitleFromMetaPDF = v;
    } else if (key === 'showOnlyOriginalFileNames') {
      this.settings.showOnlyOriginalFileNames = v;
    } else if (key === 'useCalibreOpf') {
      this.settings.useCalibreOpf = v;
    } else if (key === 'seriesNumberInTitle') {
      this.settings.seriesNumberInTitle = v;
    } else if (key === 'autoAddToLibrary') {
      this.settings.autoAddToLibrary = v;
    } else if (key === 'restoreSearchQuery') {
      this.settings.restoreSearchQuery = v;
    } else if (key === 'lockBooksByDefault') {
      this.settings.lockBooksByDefault = v;
    } else if (key === 'contextMenuIntegration') {
      this.settings.contextMenuIntegration = v;
    } else if (key === 'backupIncludeSecrets') {
      this.settings.backupIncludeSecrets = v;
    } else if (key === 'dictRemember') {
      this.settings.dictRemember = v;
    } else if (key === 'accessibilityMode') {
      /* Android accessibilityDefaults: top icon-only tabs + 1.1 UI scale;
       * disabling resets the scale (BookCSS.appFontScale = 1.0 parity) */
      this.settings.accessibilityMode = v;
      if (v) {
        this.settings.tabPositionTop = true;
        this.settings.tabIconOnly = true;
        this.settings.appFontScale = 1.1;
      } else {
        this.settings.appFontScale = 1.0;
      }
      AppStorage.setOrCreate<number>('fontScale', this.settings.appFontScale);
      this.loadTabOrder();
    }
    this.saveNow();
    console.info(`[Index] Pref ${key} = ${v}`);
  }

  /** Fullscreen: hide/show the system status bar (Android fullscreen popup). */
  private applyFullscreen(on: boolean): void {
    window.getLastWindow(getContext(this)).then((win: window.Window) => {
      win.setWindowSystemBarEnable(on ? [] : ['status', 'navigation']).then(() => {
        console.info(`[Index] Fullscreen ${on}`);
      }).catch((err: Error) => {
        console.error('[Index] setWindowSystemBarEnable failed: ' + JSON.stringify(err));
      });
    }).catch((err: Error) => {
      console.error('[Index] getLastWindow failed: ' + JSON.stringify(err));
    });
  }

  /** Open an external link / mailto via viewData want (Android Urls.open). */
  private openExternal(url: string): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        uri: url
      };
      ctx.startAbility(want).catch((err: Error) => {
        console.error('[Index] openExternal failed: ' + JSON.stringify(err));
        promptAction.showToast({ message: $r('app.string.browser_unavailable') });
      });
    } catch (e) {
      console.error('[Index] openExternal error');
    }
  }

  /** Apply in-app language; takes effect on next cold start (SDK limit). */
  private applyAppLang(v: string): void {
    try {
      i18n.System.setAppPreferredLanguage(bcp47Of(v));
      console.info(`[Index] App preferred language: ${v} -> ${bcp47Of(v)}`);
      tlog('language_applied', 'lang=' + v);
    } catch (e) {
      console.error('[Index] setAppPreferredLanguage failed');
    }
    promptAction.showToast({ message: this.L($r('app.string.set_lang_restart')) });
  }

  /* ---- option popup sheet (Android ListPreference popup) ---- */

  /** Round 7: current display value for an option-sheet KV row. */
  private kvValue(target: string): string {
    if (target === 'orient') {
      return this.orientLabel();
    }
    if (target === 'lang') {
      return this.langLabel();
    }
    if (target === 'fontscale') {
      return this.fontScaleName();
    }
    if (target === 'themename') {
      return this.L(THEME_LABELS[Math.max(0, Math.min(3, this.settings.theme))]);
    }
    if (target === 'tabpos') {
      return this.tabPosLabel();
    }
    if (target === 'screen') {
      return this.settings.fullscreen ? this.L($r('app.string.screen_full')) : this.L($r('app.string.screen_normal'));
    }
    if (target === 'readingSingle') {
      return this.readingModeLabel();
    }
    if (target === 'readingDouble') {
      return this.settings.doubleClickAction === 1 ? this.L($r('app.string.set_crop_borders')) : this.L($r('app.string.set_zoom_to_fit'));
    }
    if (target === 'widgetShow') {
      return this.settings.cardSource === 0 ? this.L($r('app.string.sort_recent')) : this.L($r('app.string.set_starred'));
    }
    if (target === 'widgetLayout') {
      return this.settings.widgetLayout === 1 ? this.L($r('app.string.set_grid')) : this.L($r('app.string.view_list'));
    }
    if (target === 'widgetCount') {
      return '' + this.settings.cardCount;
    }
    if (target === 'dlLocation') {
      return this.downloadLocationLabel();
    }
    if (target === 'dictDefault') {
      const p: DictProvider | undefined = findDictProvider(this.dictProviderList,
        this.settings.dictDefaultId);
      return p !== undefined ? p.name : '';
    }
    if (target === 'dictFrom') {
      return dictLangLabel(this.settings.dictFromLang);
    }
    if (target === 'dictTo') {
      return dictLangLabel(this.settings.dictToLang);
    }
    return '';
  }

  /** Round 7: current value of a boolean pref (switch rows read this live). */
  private boolPref(key: string): boolean {
    if (key === 'autoScanOnStart') {
      return this.settings.autoScanOnStart;
    }
    if (key === 'hideReadBooks') {
      return this.settings.hideReadBooks;
    }
    if (key === 'showBookDescription') {
      return this.settings.showBookDescription;
    }
    if (key === 'authorSurnameFirst') {
      return this.settings.authorSurnameFirst;
    }
    if (key === 'skipNoMediaFolders') {
      return this.settings.skipNoMediaFolders;
    }
    if (key === 'showBookCovers') {
      return this.settings.showBookCovers;
    }
    if (key === 'coverEffect') {
      return this.settings.coverEffect;
    }
    if (key === 'cropCovers') {
      return this.settings.cropCovers;
    }
    if (key === 'coverBorderShadow') {
      return this.settings.coverBorderShadow;
    }
    if (key === 'appLockEnabled') {
      return this.settings.appLockEnabled;
    }
    if (key === 'appLockBiometric') {
      return this.settings.appLockBiometric && biometricAvailable();
    }
    if (key === 'openLastBook') {
      return this.settings.openLastBook;
    }
    if (key === 'alwaysPage1') {
      return this.settings.alwaysPage1;
    }
    if (key === 'showExitDialog') {
      return this.settings.showExitDialog;
    }
    if (key === 'fullscreen') {
      return this.settings.fullscreen;
    }
    if (key === 'accentTextColor') {
      return this.settings.accentTextColor;
    }
    if (key === 'tabPositionTop') {
      return this.settings.tabPositionTop;
    }
    if (key === 'tabIconOnly') {
      return this.settings.tabIconOnly;
    }
    if (key === 'showPrefsInDrawer') {
      return this.settings.showPrefsInDrawer;
    }
    if (key === 'showTopBarInfo') {
      return this.settings.showTopBarInfo;
    }
    if (key === 'remoteOnlineFirst') {
      return this.settings.remoteOnlineFirst;
    }
    if (key === 'remotePrefetchWifiOnly') {
      return this.settings.remotePrefetchWifiOnly;
    }
    if (key === 'authorTitleFromMetaPDF') {
      return this.settings.authorTitleFromMetaPDF;
    }
    if (key === 'showOnlyOriginalFileNames') {
      return this.settings.showOnlyOriginalFileNames;
    }
    if (key === 'useCalibreOpf') {
      return this.settings.useCalibreOpf;
    }
    if (key === 'seriesNumberInTitle') {
      return this.settings.seriesNumberInTitle;
    }
    if (key === 'autoAddToLibrary') {
      return this.settings.autoAddToLibrary;
    }
    if (key === 'restoreSearchQuery') {
      return this.settings.restoreSearchQuery;
    }
    if (key === 'lockBooksByDefault') {
      return this.settings.lockBooksByDefault;
    }
    if (key === 'accessibilityMode') {
      return this.settings.accessibilityMode;
    }
    if (key === 'contextMenuIntegration') {
      return this.settings.contextMenuIntegration;
    }
    if (key === 'backupIncludeSecrets') {
      return this.settings.backupIncludeSecrets;
    }
    if (key === 'dictRemember') {
      return this.settings.dictRemember;
    }
    return false;
  }

  private openOptSheet(target: string): void {
    this.optTarget = target;
    if (target === 'orient') {
      this.optTitle = this.L($r('app.string.set_orientation'));
      /* 0.9.55: Android DocumentController order minus the unsupported flips */
      this.optLabels = [this.L($r('app.string.orient_system')), this.L($r('app.string.orient_auto')), this.L($r('app.string.orient_landscape')), this.L($r('app.string.orient_portrait'))];
      this.optSel = Math.max(0, Math.min(3, this.settings.screenOrientation));
    } else if (target === 'lang') {
      this.optTitle = this.L($r('app.string.set_language'));
      this.optLabels = [];
      this.optSel = 0;
      const curLang: string = migrateLangCode(this.settings.appLang);
      for (let i = 0; i < LANGS.length; i++) {
        this.optLabels.push(LANGS[i].code.length === 0
          ? this.L($r('app.string.set_lang_system')) : LANGS[i].nativeName);
        if (LANGS[i].code === curLang) {
          this.optSel = i;
        }
      }
    } else if (target === 'cols') {
      this.optTitle = this.L($r('app.string.set_cover_columns'));
      this.optLabels = ['1', '2', '3', '4', '5', '6', '7', '8'];
      this.optSel = Math.max(1, Math.min(8, this.settings.coverColumns)) - 1;
    } else if (target === 'fontscale') {
      this.optTitle = this.L($r('app.string.set_font_scale'));
      /* 0.9.56: Android popup labels use getFontName (小(-N)/正常/大(+N)) */
      const labels: string[] = [];
      for (let i = 0; i < 14; i++) {
        labels.push(this.fontScaleNameOf(0.7 + i * 0.1));
      }
      this.optLabels = labels;
      const idx: number = Math.round((this.settings.appFontScale - 0.7) / 0.1);
      this.optSel = Math.max(0, Math.min(13, idx));
    } else if (target === 'themename') {
      this.optTitle = this.L($r('app.string.set_theme'));
      this.optLabels = [this.L(THEME_LABELS[0]), this.L(THEME_LABELS[1]), this.L(THEME_LABELS[2]), this.L(THEME_LABELS[3])];
      this.optSel = Math.max(0, Math.min(3, this.settings.theme));
    } else if (target === 'tabpos') {
      this.optTitle = this.L($r('app.string.tabs_position'));
      /* Android tapPositionTop popup order: top / bottom / top-icons / bottom-icons */
      this.optLabels = [this.L($r('app.string.tabpos_top')), this.L($r('app.string.tabpos_bottom')),
        this.L($r('app.string.tabpos_top_icons')), this.L($r('app.string.tabpos_bottom_icons'))];
      this.optSel = this.settings.tabPositionTop ? (this.settings.tabIconOnly ? 2 : 0) : (this.settings.tabIconOnly ? 3 : 1);
    } else if (target === 'screen') {
      this.optTitle = this.L($r('app.string.set_screen'));
      this.optLabels = [this.L($r('app.string.screen_normal')), this.L($r('app.string.screen_full'))];
      this.optSel = this.settings.fullscreen ? 1 : 0;
    } else if (target === 'readingSingle') {
      this.optTitle = this.L($r('app.string.set_single_tap'));
      this.optLabels = [this.L($r('app.string.set_select_mode')), this.L($r('app.string.set_reading_scroll')), this.L($r('app.string.set_reading_horiz'))];
      this.optSel = Math.max(0, Math.min(2, this.settings.readingModePref));
    } else if (target === 'readingDouble') {
      this.optTitle = this.L($r('app.string.set_reading_double'));
      this.optLabels = [this.L($r('app.string.set_zoom_to_fit')), this.L($r('app.string.set_crop_borders'))];
      this.optSel = Math.max(0, Math.min(1, this.settings.doubleClickAction));
    } else if (target === 'widgetShow') {
      this.optTitle = this.L($r('app.string.set_show_label'));
      this.optLabels = [this.L($r('app.string.sort_recent')), this.L($r('app.string.set_starred'))];
      this.optSel = this.settings.cardSource === 0 ? 0 : 1;
    } else if (target === 'widgetLayout') {
      this.optTitle = this.L($r('app.string.set_layout_label'));
      this.optLabels = [this.L($r('app.string.view_list')), this.L($r('app.string.set_grid'))];
      this.optSel = Math.max(0, Math.min(1, this.settings.widgetLayout));
    } else if (target === 'widgetCount') {
      this.optTitle = this.L($r('app.string.set_books_count'));
      this.optLabels = ['1', '2', '3', '4', '5', '6'];
      this.optSel = Math.max(1, Math.min(6, this.settings.cardCount)) - 1;
    } else if (target === 'dlLocation') {
      this.optTitle = this.L($r('app.string.set_download_location'));
      this.optLabels = [this.L($r('app.string.set_dl_private')),
        this.L($r('app.string.set_dl_public')), this.L($r('app.string.set_dl_ask'))];
      this.optSel = Math.max(0, Math.min(2, this.settings.downloadLocation));
    } else if (target === 'dictDefault') {
      this.optTitle = this.L($r('app.string.dict_default'));
      const list: DictProvider[] = this.dictProvidersOf(DICT_KIND_DICT);
      this.optLabels = [];
      this.optSel = 0;
      for (let i = 0; i < list.length; i++) {
        this.optLabels.push(list[i].name);
        if (list[i].id === this.settings.dictDefaultId) {
          this.optSel = i;
        }
      }
    } else if (target === 'dictFrom' || target === 'dictTo') {
      this.optTitle = target === 'dictFrom'
        ? this.L($r('app.string.dict_from_lang')) : this.L($r('app.string.dict_to_lang'));
      this.optLabels = [];
      const cur: string = target === 'dictFrom' ? this.settings.dictFromLang : this.settings.dictToLang;
      this.optSel = 0;
      for (let i = 0; i < DICT_LANGS.length; i++) {
        this.optLabels.push(dictLangLabel(DICT_LANGS[i]));
        if (DICT_LANGS[i] === cur) {
          this.optSel = i;
        }
      }
    }
    this.showOptSheet = true;
  }

  private applyOptSel(idx: number): void {
    const t: string = this.optTarget;
    this.optSel = idx;
    if (t === 'orient') {
      this.settings.screenOrientation = idx;
      this.saveNow();
      this.applyOrientation();
    } else if (t === 'lang') {
      const code: string = idx >= 0 && idx < LANGS.length ? LANGS[idx].code : '';
      this.settings.appLang = code;
      this.saveNow();
      this.applyAppLang(code);
    } else if (t === 'cols') {
      /* 0.9.55: Android parity — k columns derive the grid cover size
       * from the screen width (coverBigSize = widthDp/k - 8) */
      this.settings.coverColumns = idx + 1;
      this.settings.coverGridSize = Math.max(40, Math.floor(this.screenWidthDp() / (idx + 1)) - 8);
      this.saveNow();
    } else if (t === 'fontscale') {
      this.settings.appFontScale = 0.7 + idx * 0.1;
      AppStorage.setOrCreate<number>('fontScale', this.settings.appFontScale);
      this.saveNow();
    } else if (t === 'screen') {
      this.settings.fullscreen = idx === 1;
      this.saveNow();
      this.applyFullscreen(this.settings.fullscreen);
    } else if (t === 'readingSingle') {
      /* Android readingMode: ask-on-open / vertical scroll / horizontal */
      this.settings.readingModePref = idx;
      if (idx === 1) {
        this.settings.scrollMode = 1;
      } else if (idx === 2) {
        this.settings.scrollMode = 0;
      }
      this.saveNow();
    } else if (t === 'readingDouble') {
      this.settings.doubleClickAction = idx;
      this.saveNow();
    } else if (t === 'themename') {
      this.settings.theme = idx;
      this.saveNow();
    } else if (t === 'tabpos') {
      /* Android tapPositionTop: 0=top 1=bottom 2=top-icons 3=bottom-icons */
      this.settings.tabPositionTop = idx === 0 || idx === 2;
      this.settings.tabIconOnly = idx >= 2;
      this.saveNow();
    } else if (t === 'widgetShow') {
      this.settings.cardSource = idx;
      this.saveNow();
    } else if (t === 'widgetLayout') {
      this.settings.widgetLayout = idx;
      this.saveNow();
    } else if (t === 'widgetCount') {
      this.settings.cardCount = idx + 1;
      this.saveNow();
    } else if (t === 'dlLocation') {
      if (idx === 1 && !publicDownloadSupported()) {
        promptAction.showToast({ message: this.L($r('app.string.set_dl_public_unsupported')) });
        this.showOptSheet = false;
        return;
      }
      this.settings.downloadLocation = idx;
      this.saveNow();
    } else if (t === 'dictDefault') {
      const list: DictProvider[] = this.dictProvidersOf(DICT_KIND_DICT);
      if (idx >= 0 && idx < list.length) {
        this.settings.dictDefaultId = list[idx].id;
        this.settings.dictLastId = list[idx].id;
        this.saveNow();
      }
    } else if (t === 'dictFrom') {
      if (idx >= 0 && idx < DICT_LANGS.length) {
        this.settings.dictFromLang = DICT_LANGS[idx];
        this.saveNow();
      }
    } else if (t === 'dictTo') {
      if (idx >= 0 && idx < DICT_LANGS.length) {
        this.settings.dictToLang = DICT_LANGS[idx];
        this.saveNow();
      }
    }
    this.showOptSheet = false;
  }

  private orientLabel(): string {
    return this.settings.screenOrientation === 0 ? this.L($r('app.string.orient_system'))
      : this.settings.screenOrientation === 1 ? this.L($r('app.string.orient_auto'))
        : this.settings.screenOrientation === 2 ? this.L($r('app.string.orient_landscape'))
          : this.L($r('app.string.orient_portrait'));
  }

  private langLabel(): string {
    const code: string = migrateLangCode(this.settings.appLang);
    if (code.length === 0) {
      return this.L($r('app.string.set_lang_system'));
    }
    return nativeNameOf(code);
  }

  @Builder
  buildOptSheet() {
    Column({ space: 8 }) {
      Text(this.optTitle)
        .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
        .width('100%')
      List({ space: 2 }) {
        ForEach(this.optLabels, (label: string, idx: number) => {
          ListItem() {
            Row({ space: 8 }) {
              Text(label)
                .fontSize(14).fontColor(this.optSel === idx ? this.thm() : this.txtPri())
                .layoutWeight(1)
              if (this.optSel === idx) {
                Image($r('app.media.ic_check'))
                  .width(18).height(18).fillColor(this.thm())
              }
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 10, bottom: 10 })
            .borderRadius(6)
            .backgroundColor(this.optSel === idx ? (this.isDark() ? '#3a4160' : '#e8eaf6') : this.inputBg())
            .onClick(() => {
              this.applyOptSel(idx);
            })
          }
        }, (label: string, idx: number) => `opt_${idx}_${label}`)
      }
      .width('100%')
      .height(Math.min(320, this.optLabels.length * 46 + 8))
      Button($r('app.string.common_cancel'))
        .fontSize(13).height(36).width('100%')
        .backgroundColor(this.chipBg()).fontColor(this.txtPri())
        .onClick(() => {
          this.showOptSheet = false;
        })
    }
    .width('72%')
    .padding(14)
    .backgroundColor(this.cardBg())
    .borderRadius(12)
  }

  /* ---- color picker (Android HSVColorPickerDialog, simplified to presets + hex) ---- */

  private setColor(target: number, hex: string): void {
    const v: string = hex.toUpperCase();
    if (target === 0) {
      this.settings.themeColor = v;
      AppStorage.setOrCreate<string>('themeColorHex', v);
    } else {
      this.settings.accentColor = v;
      AppStorage.setOrCreate<string>('accentColorHex', v);
    }
    this.saveNow();
    console.info(`[Index] Color target ${target} = ${v}`);
  }


  private confirmColorHex(): void {
    const v: string = this.colorHexIn.trim().toUpperCase();
    if (!/^#[0-9A-F]{6}$/.test(v)) {
      promptAction.showToast({ message: $r('app.string.set_color_invalid') });
      return;
    }
    this.setColor(this.colorTarget, v);
    this.showColorPick = false;
  }

  @Builder
  buildColorPick() {
    Column({ space: 10 }) {
      Text(this.colorTarget === 0 ? this.L($r('app.string.set_theme_color')) : this.L($r('app.string.set_accent_color')))
        .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
        .width('100%')
      TextInput({ placeholder: $r('app.string.set_color_hex_hint'), text: this.colorHexIn })
        .fontSize(13).height(36).width('100%')
        .onChange((v: string) => {
          this.colorHexIn = v;
        })
      Row({ space: 12 }) {
        Button($r('app.string.common_cancel'))
          .fontSize(13).height(36).layoutWeight(1)
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showColorPick = false;
          })
        Button($r('app.string.common_ok'))
          .fontSize(13).height(36).layoutWeight(1)
          .backgroundColor(this.thm()).fontColor(Color.White)
          .onClick(() => {
            this.confirmColorHex();
          })
      }
      .width('100%')
    }
    .width('72%')
    .padding(14)
    .backgroundColor(this.cardBg())
    .borderRadius(12)
  }


  /** Load the tab display order from prefs (fallback 0,1,2,3). */
  private loadTabOrder(): void {
    let order: number[] = [0, 1, 2, 3];
    try {
      if (this.settings.tabsOrder.length > 0) {
        const arr: number[] = JSON.parse(this.settings.tabsOrder) as number[];
        if (arr.length === 4) {
          let ok = true;
          let mask = 0;
          for (let i = 0; i < 4; i++) {
            if (arr[i] < 0 || arr[i] > 3 || (mask & (1 << arr[i])) !== 0) {
              ok = false;
              break;
            }
            mask = mask | (1 << arr[i]);
          }
          if (ok) {
            order = arr;
          }
        }
      }
    } catch (e) {
      order = [0, 1, 2, 3];
    }
    this.tabDisplay = order;
    if (this.tabPos >= 4) {
      this.tabPos = 0;
    }
    console.info(`[Index] Tab order: ${order[0]},${order[1]},${order[2]},${order[3]}`);
  }

  private tabIndexOf(id: number): number {
    for (let i = 0; i < this.tabDisplay.length; i++) {
      if (this.tabDisplay[i] === id) {
        return i;
      }
    }
    return id;
  }

  /** Tabs onChange: display position -> tab id. */
  private onTabPos(pos: number): void {
    this.tabPos = pos;
    const id: number = this.tabDisplay[pos] !== undefined ? this.tabDisplay[pos] : pos;
    this.currentTab = id;
    const names: string[] = [this.L($r('app.string.tab_home')), this.L($r('app.string.tab_library')), this.L($r('app.string.tab_my_files')), this.L($r('app.string.tab_prefs'))];
    this.topTitle = names[id];
    if (id === 0) {
      this.loadStats();
    }
    console.info(`[Index] Tab position ${pos} -> tab ${id}`);
  }


  /* ---- exit confirmation (Android isShowCloseAppDialog) ---- */

  /* 0.9.70: recent 清空 confirm (Android AlertDialogs.showDialog parity). */
  @Builder
  buildRecentClearConfirm() {
    Column({ space: 12 }) {
      Text($r('app.string.recent_clear_confirm'))
        .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
      Row({ space: 12 }) {
        Button($r('app.string.common_cancel'))
          .fontSize(13).height(36).layoutWeight(1)
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .id('recent_clear_cancel')
          .onClick(() => {
            this.showRecentClear = false;
          })
        Button($r('app.string.recent_clear_all'))
          .fontSize(13).height(36).layoutWeight(1)
          .backgroundColor('#e57373').fontColor(Color.White)
          .id('recent_clear_ok')
          .onClick(() => {
            this.onRecentClearAll();
          })
      }
      .width('100%')
    }
    .width('72%')
    .padding(14)
    .backgroundColor(this.cardBg())
    .borderRadius(12)
  }

  /* 0.9.70: recent view popup (Android RecentFragment2.popupMenu parity):
   * 隐藏读完的书 checkbox + 列表/简表/网格/封面. */
  @Builder
  buildRecentViewMenu() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showRecentViewMenu = false;
        })
      Column({ space: 2 }) {
        Row({ space: 10 }) {
          Text(this.settings.hideReadBooks ? '\u2611' : '\u2610')
            .fontSize(16).fontColor(this.thm())
          Text($r('app.string.set_hide_read'))
            .fontSize(14).fontColor(this.txtPri())
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .borderRadius(6)
        .id('recent_hide_read')
        .onClick(() => {
          this.settings.hideReadBooks = !this.settings.hideReadBooks;
          this.saveNow();
          tlog('recent_hide_read', this.settings.hideReadBooks ? 'on' : 'off');
          console.info('[Index] Recent hide-read: ' + this.settings.hideReadBooks);
        })
        ForEach(RECENT_VIEW_IDS, (id: number) => {
          Row({ space: 10 }) {
            Image(VIEW_MENU_ICONS[id])
              .width(18).height(18)
              .fillColor(this.recentMode === id ? this.thm() : this.txtMid())
            Text(VIEW_MENU_LABELS[id])
              .fontSize(14).fontColor(this.recentMode === id ? this.thm() : this.txtPri())
              .layoutWeight(1)
            if (this.recentMode === id) {
              Image($r('app.media.ic_check'))
                .width(16).height(16).fillColor(this.thm())
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(6)
          .id('recent_mode_' + id)
          .onClick(() => {
            this.applyRecentMode(id);
          })
        }, (id: number) => `rviewm_${id}`)
      }
      .width(220)
      .padding(8)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
      .shadow({ radius: 6, color: '#33000000', offsetX: 0, offsetY: 2 })
      .margin({ top: 110, right: 12 })
    }
    .width('100%').height('100%')
  }

  /* ---- 0.9.71: 我的珍藏 popups (Android FavoritesFragment2 parity) ---- */

  /** Starred view popup: 列表/简表/网格/封面 (Android popupMenu). */
  /** 书签笔记 view popup: 按时间 / 按书籍 (Android bookmarksMode). */
  @Builder
  buildBmViewMenu() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showBmViewMenu = false;
        })
      Column({ space: 2 }) {
        this.bmViewRow($r('app.string.bm_view_time'), 1, 'bm_view_time')
        this.bmViewRow($r('app.string.bm_view_book'), 0, 'bm_view_book')
      }
      .width(220)
      .padding(8)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
      .shadow({ radius: 6, color: '#33000000', offsetX: 0, offsetY: 2 })
      .margin({ top: 110, right: 12 })
    }
    .width('100%').height('100%')
  }

  @Builder
  bmViewRow(label: Resource, mode: number, idStr: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(14).fontColor(this.settings.bmViewMode === mode ? this.thm() : this.txtPri())
        .layoutWeight(1)
      if (this.settings.bmViewMode === mode) {
        Image($r('app.media.ic_check'))
          .width(16).height(16).fillColor(this.thm())
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .borderRadius(6)
    .id(idStr)
    .onClick(() => {
      this.applyBmViewMode(mode);
    })
  }

  /** 书签笔记 config popup (Android onSettings menu parity). */
  @Builder
  buildBmCfgMenu() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showBmCfg = false;
        })
      Column({ space: 2 }) {
        this.bmCfgRow($r('app.string.bm_cfg_quick'), this.settings.bmShowQuick, 'quick', 'bm_cfg_quick')
        this.bmCfgRow($r('app.string.bm_cfg_exist'), this.settings.bmOnlyExisting, 'exist', 'bm_cfg_exist')
        Row({ space: 10 }) {
          Image($r('app.media.ic_share'))
            .width(16).height(16).fillColor(this.txtMid())
          Text($r('app.string.bm_cfg_share'))
            .fontSize(14).fontColor(this.txtPri())
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .borderRadius(6)
        .id('bm_cfg_share')
        .onClick(() => {
          this.showBmCfg = false;
          this.shareBmList();
        })
      }
      .width(220)
      .padding(8)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
      .shadow({ radius: 6, color: '#33000000', offsetX: 0, offsetY: 2 })
      .margin({ top: 110, right: 12 })
    }
    .width('100%').height('100%')
  }

  @Builder
  bmCfgRow(label: Resource, on: boolean, key: string, idStr: string) {
    Row({ space: 10 }) {
      Text(on ? '\u2611' : '\u2610')
        .fontSize(16).fontColor(this.thm())
      Text(label)
        .fontSize(14).fontColor(this.txtPri())
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .borderRadius(6)
    .id(idStr)
    .onClick(() => {
      this.toggleBmCfg(key);
    })
  }

  @Builder
  buildStarViewMenu() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showStarViewMenu = false;
        })
      Column({ space: 2 }) {
        ForEach(RECENT_VIEW_IDS, (id: number) => {
          Row({ space: 10 }) {
            Image(VIEW_MENU_ICONS[id])
              .width(18).height(18)
              .fillColor(this.settings.starViewMode === id ? this.thm() : this.txtMid())
            Text(VIEW_MENU_LABELS[id])
              .fontSize(14).fontColor(this.settings.starViewMode === id ? this.thm() : this.txtPri())
              .layoutWeight(1)
            if (this.settings.starViewMode === id) {
              Image($r('app.media.ic_check'))
                .width(16).height(16).fillColor(this.thm())
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(6)
          .id('star_view_' + id)
          .onClick(() => {
            this.applyStarView(id);
          })
        }, (id: number) => `sviewm_${id}`)
      }
      .width(220)
      .padding(8)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
      .shadow({ radius: 6, color: '#33000000', offsetX: 0, offsetY: 2 })
      .margin({ top: 110, right: 12 })
    }
    .width('100%').height('100%')
  }

  /** Starred sort popup: 9 modes, text rows (Android sortEntries). */
  @Builder
  buildStarSortMenu() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showStarSortMenu = false;
        })
      Column({ space: 2 }) {
        ForEach(STAR_SORT_IDS, (id: number) => {
          Row({ space: 8 }) {
            Text(STAR_SORT_LABELS[id])
              .fontSize(14).fontColor(this.settings.starSortMode === id ? this.thm() : this.txtPri())
              .layoutWeight(1)
            if (this.settings.starSortMode === id) {
              Image($r('app.media.ic_check'))
                .width(16).height(16).fillColor(this.thm())
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .borderRadius(6)
          .id('star_sort_' + id)
          .onClick(() => {
            this.applyStarSort(id);
          })
        }, (id: number) => `ssortm_${id}`)
      }
      .width(200)
      .padding(8)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
      .shadow({ radius: 6, color: '#33000000', offsetX: 0, offsetY: 2 })
      .margin({ top: 110, right: 12 })
    }
    .width('100%').height('100%')
  }

  /** Starred section filter popup (Android onShowMenu checkboxes). */
  @Builder
  buildStarFilterMenu() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showStarFilter = false;
        })
      Column({ space: 2 }) {
        this.starFilterRow($r('app.string.lib_tags'), this.settings.starShowTags, 'tags', 'star_ftags')
        this.starFilterRow($r('app.string.pl_title'), this.settings.starShowPlaylists, 'playlists', 'star_fpls')
        this.starFilterRow($r('app.string.star_section_books'), this.settings.starShowBooks, 'books', 'star_fbooks')
      }
      .width(220)
      .padding(8)
      .backgroundColor(this.cardBg())
      .borderRadius(8)
      .shadow({ radius: 6, color: '#33000000', offsetX: 0, offsetY: 2 })
      .margin({ top: 110, right: 12 })
    }
    .width('100%').height('100%')
  }

  /** One filter checkbox row (used by buildStarFilterMenu only). */
  @Builder
  starFilterRow(label: Resource, on: boolean, key: string, idStr: string) {
    Row({ space: 10 }) {
      Text(on ? '\u2611' : '\u2610')
        .fontSize(16).fontColor(this.thm())
      Text(label)
        .fontSize(14).fontColor(this.txtPri())
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .borderRadius(6)
    .id(idStr)
    .onClick(() => {
      this.toggleStarSection(key);
    })
  }

  /** Starred tag chooser: 全部 + tags aggregated from starred books. */
  @Builder
  buildStarTagMenu() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showStarTagMenu = false;
        })
      Column({ space: 10 }) {
        Text($r('app.string.lib_tags'))
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
          .width('100%')
        Scroll() {
          Column() {
            Row({ space: 10 }) {
              Text(this.starTagFilter.length === 0 ? '\u2611' : '\u2610')
                .fontSize(16).fontColor(this.thm())
              Text($r('app.string.chip_all'))
                .fontSize(14).fontColor(this.txtPri()).layoutWeight(1)
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .id('star_tag_all')
            .onClick(() => {
              this.starTagFilter = '';
              this.showStarTagMenu = false;
            })
            ForEach(this.starTagRows(), (row: string) => {
              Row({ space: 10 }) {
                Text(this.starTagFilter === this.starTagRowName(row) ? '\u2611' : '\u2610')
                  .fontSize(16).fontColor(this.thm())
                Text(row)
                  .fontSize(14).fontColor(this.txtPri()).layoutWeight(1).maxLines(1)
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .onClick(() => {
                const t: string = this.starTagRowName(row);
                this.starTagFilter = this.starTagFilter === t ? '' : t;
                this.showStarTagMenu = false;
              })
            }, (row: string) => row)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 260 })

        Button($r('app.string.common_close'))
          .fontSize(13).height(34).width('60%')
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .onClick(() => {
            this.showStarTagMenu = false;
          })
      }
      .width('70%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(10)
    }
    .width('100%').height('100%')
  }

  @Builder
  buildExitConfirm() {
    Column({ space: 12 }) {
      Text($r('app.string.exit_confirm_title'))
        .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
      Text($r('app.string.exit_confirm_msg'))
        .fontSize(13).fontColor(this.txtSec())
      Row({ space: 12 }) {
        Button($r('app.string.common_cancel'))
          .fontSize(13).height(36).layoutWeight(1)
          .backgroundColor(this.chipBg()).fontColor(this.txtPri())
          .id('exit_btn_cancel')
          .onClick(() => {
            this.showExitConfirm = false;
          })
        Button($r('app.string.common_ok'))
          .fontSize(13).height(36).layoutWeight(1)
          .backgroundColor('#e57373').fontColor(Color.White)
          .id('exit_btn_ok')
          .onClick(() => {
            this.showExitConfirm = false;
            try {
              (getContext(this) as common.UIAbilityContext).terminateSelf();
              tlog('exit_confirmed');
            } catch (e) {
              console.error('[Index] exit failed');
            }
          })
      }
      .width('100%')
    }
    .width('72%')
    .padding(14)
    .backgroundColor(this.cardBg())
    .borderRadius(12)
  }

  /* ---- open-source licenses viewer (Android assets/licenses.html) ---- */

  @Builder
  buildLicenses() {
    Column({ space: 8 }) {
      Row() {
        Text($r('app.string.about_licenses'))
          .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri()).layoutWeight(1)
        Text('\u2716')
          .fontSize(18).fontColor(this.txtHint()).width(36).height(36).textAlign(TextAlign.Center)
          .onClick(() => {
            this.showLicenses = false;
          })
      }
      .width('100%')
      Web({ src: $rawfile('licenses.html'), controller: this.licWebCtl })
        .width('100%')
        .layoutWeight(1)
    }
    .width('90%')
    .height('82%')
    .padding(10)
    .backgroundColor(this.cardBg())
    .borderRadius(12)
  }

  /** Version bar text (Android section6: String.format("%s: v%s build %s",
   *  app name, version, BuildTime); BuildTime = compact yyyyMMddHHmm). */
  private appVersionLabel(): string {
    const parts: string[] = BUILD_TIME.split(' ');
    const compact: string = parts[0].split('-').join('') + (parts.length > 1 ? parts[1].split(':').join('') : '');
    return 'HowReadPro: v' + this.appVersion + ' build ' + compact;
  }

  /** About row: label + underlined link (Android about_section row style). */
  @Builder
  aboutRow(label: ResourceStr, value: ResourceStr, onTap: () => void) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(13).fontColor(this.txtSec())
        .width(120)
      Text(value)
        .fontSize(13).fontColor(this.thm())
        .decoration({ type: TextDecorationType.Underline, color: this.thm() })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .onClick(() => {
          onTap();
        })
    }
    .width('100%')
  }

/** Modal overlay: about (Android 软件说明 dialog parity — no title row,
   * content starts with the version bar; 0.9.54). */
  @Builder
  buildAboutOverlay() {
    Column() {
      /* Android 软件说明 dialog: no title, no ✕ — content starts with the
       * version bar and closes via the bottom-right 确定 (0.9.56). */
      Scroll() {
        Column({ space: 10 }) {
          /* 0.9.52: version bar (Android section6: full-width theme bar) */
          Text(this.appVersionLabel())
            .fontSize(13).fontColor(Color.White)
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor(this.thm())
          /* app description (left-aligned, Android parity) */
          Text($r('app.string.app_description'))
            .fontSize(13).fontColor(this.txtSec())
            .textAlign(TextAlign.Start)
            .padding({ left: 8, right: 8 })
          /* 0.9.69 (Android AboutSectionBinder.bindProCard parity): dynamic
           * Pro card — locked shows the upgrade button + hint, active shows
           * channel/time/order-suffix info with restore + manage links.
           * Long-press on the active links row = simulate refund (debug
           * builds only; Android simulateRefund parity). */
          Row({ space: 10 }) {
            Text($r('app.string.about_pro'))
              .fontSize(13).fontColor(this.txtSec())
              .width(120)
            if (this.proUnlockedUi) {
              Text($r('app.string.about_pro_active'))
                .fontSize(13).fontWeight(FontWeight.Bold).fontColor(this.thm())
                .layoutWeight(1)
            } else {
              Button($r('app.string.pro_upgrade_btn'))
                .fontSize(13).height(30)
                .backgroundColor(this.thm()).fontColor(Color.White)
                .onClick(() => {
                  this.onProUpgradeTap();
                })
            }
          }
          .width('100%')
          if (this.proUnlockedUi) {
            Text(this.proInfoText())
              .fontSize(13).fontColor(this.txtSec())
              .width('100%')
            Row({ space: 20 }) {
              Text($r('app.string.about_pro_restore'))
                .fontSize(13).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.onProRestoreTap();
                })
              Text($r('app.string.about_pro_manage'))
                .fontSize(13).fontColor(this.thm())
                .decoration({ type: TextDecorationType.Underline, color: this.thm() })
                .onClick(() => {
                  this.onProManageTap();
                })
            }
            .width('100%')
            .gesture(LongPressGesture().onAction(() => {
              this.onProRefundLongPress();
            }))
          } else {
            Text($r('app.string.pro_hint_locked'))
              .fontSize(13).fontColor(this.txtSec())
              .width('100%')
          }
          /* Android about_section.xml rows (2026-09-24): developer / what's
           * new / privacy / license / feedback / mail / web */
          this.aboutRow($r('app.string.about_developer'), 'LeeStudio', (): void => {
            this.openExternal(HOME_URL);
          })
          this.aboutRow($r('app.string.about_whatnew'), 'HowReadPro v' + this.appVersion, (): void => {
            this.openExternal(WHATSNEW_URL);
          })
          this.aboutRow($r('app.string.about_privacy'), $r('app.string.about_privacy_link'), (): void => {
            this.openExternal(PRIVACY_URL);
          })
          this.aboutRow($r('app.string.about_gpl'), $r('app.string.about_licenses'), (): void => {
            this.showLicenses = true;
          })
          this.aboutRow($r('app.string.about_feedback'), $r('app.string.about_feedback_link'), (): void => {
            this.openExternal(FEEDBACK_URL);
          })
          this.aboutRow($r('app.string.about_mail'), SUPPORT_MAIL_DISPLAY, (): void => {
            this.openExternal('mailto:' + SUPPORT_MAIL);
          })
          this.aboutRow($r('app.string.about_web'), '\u597D\u597D\u8BFBPro', (): void => {
            this.openExternal(HOME_URL);
          })
          /* fork footnote (Android translatable=false EN line) */
          Text($r('app.string.fork_of_librera'))
            .fontSize(11).fontColor(this.txtFaint())
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding(16)
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height(360)
      .align(Alignment.Top)
      /* Android dialog positive button: bottom-right 确定 closes the page */
      Row() {
        Blank()
        Text(this.L($r('app.string.common_ok')))
          .fontSize(15).fontColor(this.thm())
          .decoration({ type: TextDecorationType.Underline, color: this.thm() })
          .padding({ top: 8, right: 6, bottom: 10 })
          .onClick(() => {
            this.activeOverlay = 0;
          })
      }
      .width('100%')
    }
    .width('86%')
    .backgroundColor(this.cardBg())
    .borderRadius(12)
    .align(Alignment.Center)
  }

  /* ===== 0.9.69: Pro card actions (Android AboutSectionBinder parity) ===== */

  private refreshProCard(): void {
    this.proUnlockedUi = isProUnlocked();
  }

  /** Shared gate for the (Pro) rows + network add/edit/scan entries. */
  private proNetGate(): boolean {
    if (!isProUnlocked()) {
      promptAction.showToast({ message: $r('app.string.pro_toast_locked') });
      return false;
    }
    return true;
  }

  private onProUpgradeTap(): void {
    if (isProUnlocked()) {
      return;
    }
    if (IS_DEBUG_BUILD) {
      this.showProStubBuy = true;
      return;
    }
    /* release: real IAP cashier (IAP Kit, NONCONSUMABLE howread_pro_unlock) */
    purchasePro(getContext(this) as common.UIAbilityContext, (kind: ProPurchaseKind): void => {
      this.onProPurchaseDone(kind);
    });
  }

  private onProRestoreTap(): void {
    restorePro(getContext(this) as common.UIAbilityContext, (kind: ProPurchaseKind): void => {
      this.onProPurchaseDone(kind);
    });
  }

  /** Toast mapping for purchase/restore outcomes (Android pro_toast_* parity). */
  private onProPurchaseDone(kind: ProPurchaseKind): void {
    if (kind === 'purchased') {
      promptAction.showToast({ message: IS_DEBUG_BUILD ? $r('app.string.pro_toast_purchased') : $r('app.string.pro_toast_purchased_real') });
    } else if (kind === 'owned' || kind === 'restored') {
      promptAction.showToast({ message: IS_DEBUG_BUILD ? $r('app.string.pro_toast_restored') : $r('app.string.pro_toast_restored_real') });
    } else if (kind === 'none') {
      promptAction.showToast({ message: $r('app.string.pro_toast_no_purchases') });
    } else if (kind === 'fail') {
      promptAction.showToast({ message: $r('app.string.pro_iap_unavailable') });
    }
    /* 'cancel' stays silent (Android parity) */
    this.refreshProCard();
  }

  private onProManageTap(): void {
    /* HarmonyOS has no PayInfo-page API for non-consumables — an honest
     * pointer to the system purchase-history path instead of a dead button. */
    promptAction.showToast({ message: $r('app.string.pro_manage_hint_hmos') });
  }

  /** Android AboutSectionBinder long-press simulateRefund parity — debug
   * builds only, so the locked gating stays verifiable on the emulator. */
  private onProRefundLongPress(): void {
    if (!IS_DEBUG_BUILD) {
      return;
    }
    AlertDialog.show({
      title: this.L($r('app.string.pro_refund_title')),
      message: this.L($r('app.string.pro_refund_msg')),
      primaryButton: {
        value: this.L($r('app.string.common_cancel')),
        action: (): void => {
        }
      },
      secondaryButton: {
        value: this.L($r('app.string.common_ok')),
        action: (): void => {
          simulateRefund(getContext(this));
          promptAction.showToast({ message: $r('app.string.pro_toast_refunded') });
          this.refreshProCard();
        }
      }
    });
  }

  /** Pro card info line: channel / purchase time / order suffix. */
  private proInfoText(): string {
    const channel = getChannelKind() === 'stub'
      ? this.L($r('app.string.pro_channel_local_key'))
      : this.L($r('app.string.pro_channel_huawei'));
    const t = getPurchaseTime();
    let time = '';
    if (t > 0) {
      const d = new Date(t);
      const p = (n: number): string => (n < 10 ? '0' + n : '' + n);
      time = `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
    }
    const order = getOrderIdSuffix();
    return this.L($r('app.string.pro_info_channel')) + channel + '\n'
      + this.L($r('app.string.pro_info_time')) + time + '\n'
      + this.L($r('app.string.pro_info_order')) + order;
  }

  @Builder
  buildProStubBuyDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.showProStubBuy = false;
        })
      Column({ space: 12 }) {
        Text($r('app.string.pro_stub_purchase_title'))
          .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.txtPri())
        Text($r('app.string.pro_stub_purchase_msg'))
          .fontSize(13).fontColor(this.txtSec())
        Row({ space: 12 }) {
          Button($r('app.string.common_cancel'))
            .fontSize(13).height(36).layoutWeight(1)
            .backgroundColor(this.chipBg()).fontColor(this.txtPri())
            .onClick(() => {
              this.showProStubBuy = false;
            })
          Button($r('app.string.pro_stub_buy'))
            .fontSize(13).height(36).layoutWeight(1)
            .backgroundColor(this.thm()).fontColor(Color.White)
            .onClick(() => {
              this.showProStubBuy = false;
              stubPurchase(getContext(this));
              this.onProPurchaseDone('purchased');
            })
        }
        .width('100%')
      }
      .width('72%')
      .padding(14)
      .backgroundColor(this.cardBg())
      .borderRadius(12)
    }
    .width('100%').height('100%')
  }

  // ---- NAPI self-test (runs once on launch, results shown in Settings tab) ----
  private async runApiTest(): Promise<void> {
    let handle: ESObject = undefined;
    try {
      const ctx = getContext(this);
      const target = ctx.cacheDir + '/test.pdf';

      const content: Uint8Array = await ctx.resourceManager.getRawFileContent('test.pdf');
      const file = fs.openSync(target, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, content.buffer);
      fs.closeSync(file);

      const mupdfVersion: string = version();
      handle = openDocument(target);
      const pages: number = pageCount(handle);

      // 1. Sync render page 0
      const res: RenderResult = renderPage(handle, 0, 2.0);
      this.currentPage = 0;
      const imgOpts: image.InitializationOptions = {
        size: { width: res.width, height: res.height },
        pixelFormat: image.PixelMapFormat.RGBA_8888
      };
      this.pixelMap = await image.createPixelMap(res.data, imgOpts);
      console.info(`[Index] sync render OK: ${res.width}x${res.height}`);

      // 2. getText
      try {
        const text: string = getText(handle, 0, 1.0);
        this.textResult = text.length > 500 ? text.substring(0, 500) + '...' : text;
        console.info(`[Index] getText OK: ${text.length} chars`);
      } catch (e) {
        this.textResult = 'text: (N/A)';
        console.error('[Index] getText FAILED');
      }

      // 3. getDocumentInfo
      try {
        const info: DocumentInfo = getDocumentInfo(handle);
        const parts: string[] = [];
        if (info.title) parts.push(`title=${info.title}`);
        if (info.author) parts.push(`author=${info.author}`);
        if (info.creator) parts.push(`creator=${info.creator}`);
        if (info.producer) parts.push(`producer=${info.producer}`);
        this.docInfo = parts.length > 0 ? parts.join(' | ') : 'no metadata';
        console.info(`[Index] getDocumentInfo OK`);
      } catch (e) {
        this.docInfo = 'no metadata';
        console.error('[Index] getDocumentInfo FAILED');
      }

      // 4. searchText
      try {
        const rects: TextRect[] = searchText(handle, 'PDF', 0);
        if (rects.length > 0) {
          this.pageInfo = `found ${rects.length} "PDF" on page 1`;
        } else {
          this.pageInfo = `page 1 | ${rects.length} matches`;
        }
        console.info(`[Index] searchText OK: ${rects.length} hits`);
      } catch (e) {
        this.pageInfo = 'page 1 | search N/A';
        console.error('[Index] searchText FAILED');
      }

      // 5. getToc
      try {
        const toc: TocEntry[] = getToc(handle);
        if (toc.length === 0) {
          this.tocText = 'TOC: (empty)';
          console.info('[Index] getToc OK: 0 entries');
        } else {
          const lines: string[] = [];
          for (let i = 0; i < toc.length && i < 10; i++) {
            lines.push(`  ${' '.repeat(toc[i].depth * 2)}${toc[i].title} [p${toc[i].page}]`);
          }
          this.tocText = `TOC (${toc.length}): ${lines.join(' | ')}`;
          console.info(`[Index] getToc OK: ${toc.length} entries`);
        }
      } catch (e) {
        this.tocText = 'TOC: error';
        console.error('[Index] getToc FAILED');
      }

      // 6. getPageSize
      try {
        const sz: TextRect = getPageSize(handle, 0);
        const w = ((sz.x1 - sz.x0) / 1000).toFixed(1);
        const h = ((sz.y1 - sz.y0) / 1000).toFixed(1);
        this.pageSizeText = `Page size: ${w} x ${h} pt`;
        console.info(`[Index] getPageSize OK: ${w}x${h}`);
      } catch (e) {
        this.pageSizeText = 'Page size: error';
        console.error('[Index] getPageSize FAILED');
      }

      // 7. renderPageAsync
      try {
        const aOpts: RenderOptions = { zoom: 1.5 };
        const aRes: RenderResult = await renderPageAsync(handle, 0, aOpts);
        this.asyncRenderText = `async render OK: ${aRes.width}x${aRes.height}`;
        console.info(`[Index] renderPageAsync OK: ${aRes.width}x${aRes.height}`);
      } catch (e) {
        this.asyncRenderText = 'async render: error';
        console.error('[Index] renderPageAsync FAILED');
      }

      // 8. renderPageAsync with rotation 90
      try {
        const rOpts: RenderOptions = { zoom: 1.0, rotationDeg: 90 };
        const rRes: RenderResult = await renderPageAsync(handle, 0, rOpts);
        this.rotatedText = `rotated 90 OK: ${rRes.width}x${rRes.height}`;
        console.info(`[Index] renderPageAsync rot=90 OK: ${rRes.width}x${rRes.height}`);
      } catch (e) {
        this.rotatedText = 'rotated 90: error';
        console.error('[Index] renderPageAsync rot=90 FAILED');
      }

      // 9. renderPageAsync with invert
      try {
        const iOpts: RenderOptions = { zoom: 1.0, invert: true };
        const iRes: RenderResult = await renderPageAsync(handle, 0, iOpts);
        this.invertedText = `inverted OK: ${iRes.width}x${iRes.height}`;
        console.info(`[Index] renderPageAsync invert OK: ${iRes.width}x${iRes.height}`);
      } catch (e) {
        this.invertedText = 'inverted: error';
        console.error('[Index] renderPageAsync invert FAILED');
      }

      // 10. renderPageAsync with crop
      try {
        const cropRect: CropRect = { x0: 0.1, y0: 0.1, x1: 0.9, y1: 0.9 };
        const cOpts: RenderOptions = { zoom: 1.0, crop: cropRect };
        const cRes: RenderResult = await renderPageAsync(handle, 0, cOpts);
        this.cropText = `crop 10% OK: ${cRes.width}x${cRes.height}`;
        console.info(`[Index] renderPageAsync crop OK: ${cRes.width}x${cRes.height}`);
      } catch (e) {
        this.cropText = 'crop: error';
        console.error('[Index] renderPageAsync crop FAILED');
      }

      // 11. layoutDocument
      try {
        layoutDocument(handle, 595, 842, 12);
        this.layoutText = 'layout OK (reflow target 595x842 em=12)';
        console.info('[Index] layoutDocument OK (no-op on PDF)');
      } catch (e) {
        this.layoutText = 'layout: error';
        console.error('[Index] layoutDocument FAILED');
      }

      // 12. closeDocument
      try {
        closeDocument(handle);
        console.info('[Index] closeDocument OK');
        handle = undefined;
      } catch (e) {
        console.error('[Index] closeDocument FAILED');
      }

      // 13. EPUB open + render
      try {
        const epubTarget = ctx.cacheDir + '/test.epub';
        const epubContent: Uint8Array = await ctx.resourceManager.getRawFileContent('test.epub');
        const epubFile = fs.openSync(epubTarget, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(epubFile.fd, epubContent.buffer);
        fs.closeSync(epubFile);

        const epubHandle: ESObject = openDocument(epubTarget);
        const epubPages: number = pageCount(epubHandle);
        const epubRes: RenderResult = renderPage(epubHandle, 0, 1.5);
        this.epubText = `EPUB OK: ${epubPages} pages, page0=${epubRes.width}x${epubRes.height}`;
        console.info(`[Index] EPUB open+render OK: ${epubPages} pages`);

        try {
          const epubToc: TocEntry[] = getToc(epubHandle);
          if (epubToc.length > 0) {
            this.epubText += ` | TOC=${epubToc.length} entries`;
            console.info(`[Index] EPUB getToc OK: ${epubToc.length} entries, first='${epubToc[0].title}'`);
          }
        } catch (_e) {
          console.info('[Index] EPUB getToc: no outline');
        }

        closeDocument(epubHandle);
      } catch (e) {
        this.epubText = 'EPUB: error - ' + JSON.stringify(e);
        console.error('[Index] EPUB FAILED: ' + JSON.stringify(e));
      }

      // 14. Annotations round-trip (PDF only; re-open since handle was closed)
      let annHandle: ESObject = undefined;
      try {
        annHandle = openDocument(target);
        addHighlight(annHandle, 0, 0.2, 0.3, 0.8, 0.5, '#ffff00');
        console.info('[Index] addHighlight OK');

        const anns: AnnotationInfo[] = getAnnotations(annHandle, 0);
        console.info(`[Index] getAnnotations OK: ${anns.length} on page 1 (type=${anns.length > 0 ? anns[0].type : 'none'})`);

        if (anns.length > 0) {
          deleteAnnotation(annHandle, 0, 0);
          const after: AnnotationInfo[] = getAnnotations(annHandle, 0);
          console.info(`[Index] deleteAnnotation OK: now ${after.length}`);
        }

        saveDocument(annHandle, target);
        console.info('[Index] saveDocument OK (annotations persisted)');
      } catch (e) {
        const msg: string = e instanceof Error ? e.message : JSON.stringify(e);
        console.error('[Index] Annotation test FAILED: ' + msg);
      } finally {
        if (annHandle !== undefined) {
          try { closeDocument(annHandle); } catch (_e) {}
        }
      }

      // 15. Format sweep (sprint F): TXT / HTML / CBZ
      try {
        const formats: string[] = ['demo.txt', 'demo.html', 'demo.cbz', 'demo.mobi', 'demo.xps', 'demo.tiff'];
        let sweep = '';
        for (let i = 0; i < formats.length; i++) {
          try {
            const name = formats[i];
            const fmtTarget = ctx.cacheDir + '/' + name;
            const content: Uint8Array = await ctx.resourceManager.getRawFileContent(name);
            const f = fs.openSync(fmtTarget, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
            fs.writeSync(f.fd, content.buffer);
            fs.closeSync(f);
            const h: ESObject = openDocument(fmtTarget);
            const n: number = pageCount(h);
            let reflowable = false;
            try {
              reflowable = isReflowable(h);
            } catch (e) {
              /* not supported -> fixed layout */
            }
            const r: RenderResult = renderPage(h, 0, 1.0);
            let chars = -1;
            if (reflowable) {
              try {
                chars = getText(h, 0, 1.0).length;
              } catch (e) {
                /* no text layer */
              }
            }
            sweep += `${name}:${n}p${reflowable ? '/reflow' : '/fixed'}/${r.width}x${r.height}` +
              (chars >= 0 ? `/${chars}ch` : '') + '  ';
            console.info(`[Index] FMT ${name} OK: ${n} pages reflow=${reflowable} render=${r.width}x${r.height} text=${chars}`);
            closeDocument(h);
          } catch (e) {
            sweep += `${formats[i]}:ERR  `;
            console.error(`[Index] FMT ${formats[i]} FAILED`);
          }
        }
        this.fmtText = sweep;
      } catch (e) {
        this.fmtText = 'format sweep failed';
      }

      this.status = `mupdf ${mupdfVersion} | pages=${pages} | ${res.width}x${res.height}`;
    } catch (e) {
      this.status = 'error: ' + JSON.stringify(e);
      if (handle !== undefined) {
        try { closeDocument(handle); } catch (_e) {}
      }
    }
  }
}
