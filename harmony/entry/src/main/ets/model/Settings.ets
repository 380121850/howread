import preferences from '@ohos.data.preferences';
import { storeName } from './Profiles';
import { tlog } from './TestLog';
import { DEFAULT_DICT_PROVIDERS } from './WebDict';
import { defaultTtsRulesJson } from './TtsReplace';
import { migrateLangCode } from './Lang';

/**
 * Global reader settings persisted via @ohos.data.preferences (sprint E).
 * Loaded by the Reader on open and edited from the Index settings tab and
 * the Reader settings panel; every change is saved immediately.
 */

/** Theme ids */
export const THEME_LIGHT: number = 0;
export const THEME_DARK: number = 1;
export const THEME_OLED: number = 2;
export const THEME_INK: number = 3;
export const THEME_NAMES: string[] = ['浅色', '深色', 'OLED', '墨'];

export interface ReaderSettings {
  /** 0=浅色 1=深色 2=OLED 3=墨 */
  theme: number;
  /** default render zoom (0.5..4) */
  zoom: number;
  /** 0=horizontal Swiper, 1=vertical List */
  scrollMode: number;
  /** 0=single 1=double 2=musician */
  pageMode: number;
  /** night invert (derived from theme for dark/oled) */
  nightMode: boolean;
  autoFlip: boolean;
  /** seconds between flips */
  autoFlipInterval: number;
  /** continuous auto-scroll in vertical scroll mode (A round 4) */
  autoScroll: boolean;
  /** auto-scroll speed, px per 50ms tick (2..10) */
  autoScrollSpeed: number;
  /** system brightness 1..255 */
  brightness: number;
  /** TTS rate 0.5..2.0 */
  ttsRate: number;
  /** TTS pitch 0.5..2.0 */
  ttsPitch: number;
  /* Sprint M1: voice + language */
  /** Selected TTS voice index (0 = auto/default) */
  ttsVoiceIndex: number;
  /** TTS language code ('' = auto, 'zh-CN', 'en-US', etc.) */
  ttsLang: string;
  /** A3: TTS sleep timer choice in minutes (0 = off) */
  ttsSleepMin: number;
  /** RSVP speed in wpm 100..800 */
  rsvpWpm: number;
  /** base font size (em) for reflowable docs, points */
  fontSize: number;
  /** line-height multiplier for reflowable docs */
  lineHeight: number;
  /** body margin for reflowable docs, points */
  margin: number;
  /* ---- Sprint L: Full CSS typography ---- */
  /** First-line indent in em units (0-4), default 2 */
  textIndent: number;
  /** Drop cap on first paragraph letter */
  dropCapEnabled: boolean;
  /** Font family: 'default', 'serif', 'sans-serif', 'monospace' */
  fontFamily: string;
  /** 0.9.33 P2-11: active user font (absolute sandbox path; '' = none) */
  userFontPath: string;
  /** 0.9.33 P2-11: active user font display name */
  userFontName: string;
  /** 0.9.33 P2-11: imported user fonts, JSON array of {name, path} */
  userFontList: string;

  /* ---- Sprint K: System integration ---- */
  /** App lock enabled (biometric/password) */
  appLockEnabled: boolean;
  /** App lock passcode (Phase 6; default 1234) */
  appLockPass: string;
  /** Reading reminder interval in minutes (0 = off, Phase 6) */
  readReminderMinutes: number;
  /** Blue-light filter overlay opacity 0..100 (Phase 7) */
  blueLightFilter: number;
  /** User background image path for the reader ('' = none, Phase 7) */
  bgImagePath: string;
  /** Proxy server host (empty = no proxy) */
  proxyHost: string;
  /** Proxy port */
  proxyPort: number;
  /** Proxy type: 0=none, 1=http, 2=socks5 */
  proxyType: number;
  /** Render quality: 0=fast(0.75x), 1=balanced(1.0x), 2=high(1.5x) */
  renderQuality: number;
  /** Page flip animation: 0=slide, 1=curl, 2=fade */
  flipAnimation: number;
  /** Main Tab bar at top instead of bottom (round 5, Android tapPositionTop) */
  tabPositionTop: boolean;
  /** Reader top bar clock+battery indicators (round 5) */
  showTopBarInfo: boolean;
  /** Try biometric unlock (fingerprint/face) before the passcode (round 5) */
  appLockBiometric: boolean;
  /* ---- Round 6 ---- */
  /** Preferred screen orientation: 0=auto, 1=portrait, 2=landscape */
  screenOrientation: number;
  /** Scan known device folders for books on startup */
  autoScanOnStart: boolean;
  /** Hide fully-read books from the library list */
  hideReadBooks: boolean;
  /** Cover-grid column count (2..4) */
  coverColumns: number;
  /** Desktop card content: 0=recent books, 1=starred books */
  cardSource: number;
  /** Desktop card entry count (1..3) */
  cardCount: number;
  /** In-app language: ''=system, 'zh', 'en' (restart to apply) */
  appLang: string;

  /* ---- Round 7: Android-aligned preferences (PrefFragment2) ---- */
  /** Scan/import whitelist, JSON map ext->bool; '' = defaults (all known formats) */
  scanFormats: string;
  /** Cover width cap in list views, dp (40..120; 0 = auto) */
  coverListSize: number;
  /** Cover width cap in the cover grid, dp (40..200; 0 = fill the cell) */
  coverGridSize: number;
  /** Show cover images in the library (false = plain title blocks) */
  showBookCovers: boolean;
  /** Cover drop-shadow effect */
  coverEffect: boolean;
  /** Crop covers to fill the frame (Cover) instead of fit (Contain) */
  cropCovers: boolean;
  /** Cover border + shadow frame */
  coverBorderShadow: boolean;
  /** Show the book description under its title (library rows) */
  showBookDescription: boolean;
  /** Author surname first (reserved: scan metadata not yet extracted) */
  authorSurnameFirst: boolean;
  /** Skip folders containing .nomedia during scans */
  skipNoMediaFolders: boolean;
  /** Reader single tap: 0=page turn, 1=toggle scroll mode, 2=none */
  singleTapAction: number;
  /** Reader long press: 0=file info, 1=bookmark menu, 2=none */
  longTapAction: number;
  /** Open the most recent book on launch */
  openLastBook: boolean;
  /** Always open books on page 1 (ignore saved progress) */
  alwaysPage1: boolean;
  /** Confirm before exiting the app */
  showExitDialog: boolean;
  /** Fullscreen: hide the system status bar */
  fullscreen: boolean;
  /** Global UI font scale 0.7..2.0 (applied to key text sites) */
  appFontScale: number;
  /** Theme (brand) color hex like '#3949AB'; '' = resource default */
  themeColor: string;
  /** Accent color hex like '#FF4081'; '' = resource default */
  accentColor: string;
  /** Use the accent color for text highlights */
  accentTextColor: boolean;
  /** Tab label style: false = icon+name, true = icons only */
  tabIconOnly: boolean;
  /** Show the preferences entry in the left drawer */
  showPrefsInDrawer: boolean;
  /** Tab display order, JSON array of tab indexes; '' = default 0,1,2,3 */
  tabsOrder: string;
  /** Library storage root ('' = default /sdcard/HowRead) */
  rootFolder: string;
  /** Fonts folder for reflow typography ('' = none) */
  fontsFolder: string;
  /** Downloads folder for fetched books ('' = default Download/HowRead) */
  downloadsFolder: string;
  /** 0.9.58: TTS audio folder (Android BookCSS.ttsSpeakPath, Download/HowRead/TTS) */
  ttsFolder: string;

  /* ---- Round 8: online cache reading (Android AppState.remote*) ---- */
  /** Online-first: open remote books streaming when the format supports it */
  remoteOnlineFirst: boolean;
  /** Disk cache total cap in MB (50..4096) */
  remoteCacheMaxMB: number;
  /** Single metered gate (0.9.6 merged switch): prefetch AND whole-book
   *  cache run on wifi-like networks only; a stored legacy
   *  remoteWholeBookOnMetered=true migrates this to false at load
   *  (Android 2026-09-17 switch merge) */
  remotePrefetchWifiOnly: boolean;
  /** Whole-book background fill threshold in MB (0 = off) */
  remoteWholeBookThresholdMB: number;
  /** Window fill before/after the reading position in % for books above
   *  the threshold (android remoteWindowBeforePct/AfterPct) */
  remoteWindowBeforePct: number;
  remoteWindowAfterPct: number;
  /** Network retry count for range reads */
  remoteRetryCount: number;
  remoteBatchDir: string;
  /** last PDF translation mode 0..3 (0.9.20) */
  pdfTransMode: number;
  /** 0.9.21: last debug-log export file name (collapsed row header hint) */
  debugLogExportPath: string;
  /** Initial retry interval in ms (exponential backoff; default 100) */
  remoteRetryIntervalMs: number;

  /* ---- Round 9: volume-key navigation (Android enable_volume_keys) ---- */
  /** Volume keys: 0=off, 1=page turn, 2=zoom (auto-scroll speed when auto-scrolling) */
  volumeKeyAction: number;
  /** Tap zones, unified action codes: 0=prev 1=next 2=menu 3=toc 4=bookmark 5=brightness 6=fullscreen 7=none */
  tapLeftAction: number;
  tapCenterAction: number;
  tapRightAction: number;

  /* ---- 0.9.55: prefs alignment (Android PrefFragment2 rows) ---- */
  /** Extract title/author from PDF metadata (Android isAuthorTitleFromMetaPDF) */
  authorTitleFromMetaPDF: boolean;
  /** Show original file names instead of metadata (Android isShowOnlyOriginalFileNames) */
  showOnlyOriginalFileNames: boolean;
  /** Read Calibre metadata.opf sidecars (Android isUseCalibreOpf) */
  useCalibreOpf: boolean;
  /** Show the series number in the title (Android isShowSeriesNumberInTitle) */
  seriesNumberInTitle: boolean;
  /** Auto-add books opened from other apps to the library (Android isAutoAddToLibrary) */
  autoAddToLibrary: boolean;
  /** Restore the shelf search query at startup (Android isRestoreSearchQuery) */
  restoreSearchQuery: boolean;
  /** Books open with touch input locked (Android lockBooksByDefault) */
  lockBooksByDefault: boolean;
  /** Accessibility mode: top icon-only tabs + 1.1 UI scale (Android isEnableAccessibility) */
  accessibilityMode: boolean;
  /** Global context-menu integration (Android isMenuIntegration; stored, harmony share entry is static) */
  contextMenuIntegration: boolean;
  /** Preferred reading mode: 0=ask each open, 1=vertical scroll, 2=horizontal (Android readingMode) */
  readingModePref: number;
  /** Double-tap action: 0=zoom to fit, 1=crop white borders (Android doubleClickAction1) */
  doubleClickAction: number;
  /** Dashboard recent card layout: 0=list shelf, 1=grid (Android widgetType) */
  widgetLayout: number;
  /** Last shelf search query (restored at startup when restoreSearchQuery) */
  lastLibQuery: string;

  /* ---- 0.9.59: reader pref 4-tab dialog (Android dialog_reading_pref /
   * dialog_adv_preferences / dialog_status_bar_settings / ControlOptionsDialog) ---- */
  /** Status info row at the top of the reader */
  showStatusBar: boolean;
  showTitleTop: boolean;
  showClockTop: boolean;
  showBatteryTop: boolean;
  /** Thin reading-progress line + chapter ticks */
  showProgressBar: boolean;
  showChapterTicks: boolean;
  showSubChapterTicks: boolean;
  /** Seek slider enabled (滑动进度条以导航) */
  seekNav: boolean;
  /** Status row background hex ('' = default); applied in day mode */
  statusColorDay: string;
  /** Status row base font size px (8..20) */
  statusBarFontPx: number;
  /** Thin progress line height px (2..10) */
  progressBarH: number;
  /** Seek-row numbers: 0=page numbers, 1=percent */
  progressScale: number;
  /** Chapter label format index (display) */
  chapterFmtIdx: number;
  /** Bookmarks strip toggles (stored; strip rendering is a later project) */
  bmStripMusician: boolean;
  bmStripVert: boolean;
  bmStripHorz: boolean;
  /** Edge tap-zone width % (10..40) */
  tapEdgePercent: number;
  /** Anti-aliasing level (stored; engine has no AA hook yet) */
  antialiasLevel: number;
  /** Auto screen-off minutes (stored; no public power API on HarmonyOS) */
  autoOffMinutes: number;
  mirrorMode: boolean;
  allowTextSelection: boolean;
  perCharSelect: boolean;
  edgeBrightness: boolean;
  allowZeroBright: boolean;
  dayImageReplace: boolean;
  amoledEnhance: boolean;
  loopPaging: boolean;
  zoomLockedPages: boolean;
  backConfirmClose: boolean;
  selectionVibrate: boolean;
  /** Render thread pools (stored) */
  decodeThreads: number;
  drawThreads: number;
  /** Reflow typography (persisted since 0.9.59; were session-only before) */
  textAlign: number;
  letterSpacing: number;
  paragraphSpacing: number;
  hyphenationEnabled: boolean;
  hyphenLang: string;
  hyphenLangDefault: boolean;
  inlineNotes: boolean;
  imageZoomEnabled: boolean;
  imageZoomScale: number;
  /** 0=doc styles, 1=user styles, 2=doc+user */
  styleMode: number;
  userCssName: string;
  dictLookup: boolean;
  useSystemBrightness: boolean;
  invertVolume: boolean;
  /** 4-way page margins (pt): top/bottom/left/right */
  marginT: number;
  marginB: number;
  marginLeft: number;
  marginRight: number;
  /** Reflow link colors hex ('' = engine default) */
  linkColorDay: string;
  linkColorNight: string;
  /** Top/bottom tap zones (vertical mode; same action codes as left/right) */
  tapTopAction: number;
  tapBottomAction: number;

  /* ---- 0.9.71: 我的珍藏 page (Android FavoritesFragment2 starsMode /
   * sortByFavorite parity; persisted across restarts) ---- */
  /** Starred page view mode: 0=列表 1=简表 2=网格 3=封面 */
  starViewMode: number;
  /** Starred page sort: 0=添加日期 1=文件名 2=时间 3=文件大小 4=标题
   *  5=作者 6=丛书编号 7=页数 8=格式 */
  starSortMode: number;
  /** Starred page sort direction (false = descending, newest first) */
  starSortAsc: boolean;
  /** Starred page sections: show the tag rows */
  starShowTags: boolean;
  /** Starred page sections: show the playlist rows */
  starShowPlaylists: boolean;
  /** Starred page sections: show the book list */
  starShowBooks: boolean;
  /* ---- 0.9.71: 书签笔记 page (Android BookmarksFragment2 bookmarksMode /
   * isShowFastBookmarks / isShowOnlyAvailabeBooks parity) ---- */
  /** 书签笔记 view mode: 0=按书籍 (default) 1=按时间 */
  bmViewMode: number;
  /** 书签笔记 config: show quick-bookmark entries */
  bmShowQuick: boolean;
  /** 书签笔记 config: only entries whose book file still exists */
  bmOnlyExisting: boolean;

  /* ---- 0.9.74: reader P0 (Android reader UI parity) ---- */
  /** Contrast 0..100 (50 = neutral, Android contrastImage) */
  contrastLevel: number;
  /** Half-page: one page split into left/right halves side by side */
  pageSplit: boolean;
  /** Double page with the cover alone on the first view */
  coverDouble: boolean;
  /** Reader background image alpha 0..100 */
  bgImageAlpha: number;
  /** Keep the screen on while reading */
  keepScreenOn: boolean;
  /** TTS language mode: 0 = global setting, 1 = per book (reserved) */
  ttsLangMode: number;

  /* ---- A/B/C 0.9.79 ---- */
  /** A1: sentence gap in ms (0/200/500/1000; Android ttsPauseDuration parity) */
  ttsPauseMs: number;
  /** A1: pause reading on an incoming call (Android stopReadingOnCall) */
  stopReadingOnCall: boolean;
  /** B2: TXT decode charset ('auto' | 'utf-8' | 'gbk' | 'gb18030' | 'big5') */
  txtCharset: string;
  /** B3: user CSS appended to the reflow stylesheet (Android customCSS2) */
  customCssText: string;
  /** B4: Swiper/List preload page count (0/1/2) */
  preloadPages: number;
  /** C1: audiobook sleep timer minutes (0 = off) */
  audioSleepMin: number;

  /* ---- 0.9.75 P1: storage / backup / web dictionary ---- */
  /** Where downloaded books are written: 0=app private filesDir/Books,
   *  1=public Download/HowRead (tablet/PC only), 2=ask after each download */
  downloadLocation: number;
  /** Include API keys / server / sync passwords in the backup (plain text) */
  backupIncludeSecrets: boolean;
  /** Web dictionary + search providers, JSON string (see model/WebDict.ets) */
  dictProviders: string;
  /** Default dictionary id ('' = none) */
  dictDefaultId: string;
  /** Remember the last used provider (open directly, Android isRememberDictionary) */
  dictRemember: boolean;
  /** Source language (Android fromLang) */
  dictFromLang: string;
  /** Target language (Android toLang) */
  dictToLang: string;
  /** Last used provider id */
  dictLastId: string;

  /* ---- 0.9.76 P2: rotation / replace / reflow ---- */
  /** Page content rotation 0/90/180/270 (Android AppState.rotate parity) */
  pageRotation: number;
  /** Apply the TTS replacement rules while loading spoken text */
  ttsReplaceEnabled: boolean;
  /** TTS replacement rules, JSON array of ReplaceRule */
  ttsReplaceRules: string;
  /** Body-text replacement switch (reserved; TXT pipeline phase 2) */
  bodyReplaceEnabled: boolean;
  /** Body-text replacement rules, JSON array of ReplaceRule */
  bodyReplaceRules: string;
  /** PDF reflow page cap (0 = all pages) */
  reflowMaxPages: number;
}

const PREF_NAME = 'librera_settings';
const KEY_SETTINGS = 'settings';

let prefInstance: preferences.Preferences | undefined = undefined;
let prefInstanceStore: string = '';

async function getPrefs(ctx: Context): Promise<preferences.Preferences> {
  /* Round 6: profile-aware store name; re-open when the profile switches */
  const store: string = storeName(PREF_NAME);
  if (prefInstance === undefined || prefInstanceStore !== store) {
    prefInstanceStore = store;
    prefInstance = await preferences.getPreferences(ctx, store);
  }
  return prefInstance;
}

export function defaultSettings(): ReaderSettings {
  return {
    theme: 0,
    zoom: 1.5,
    scrollMode: 0,
    pageMode: 0,
    nightMode: false,
    autoFlip: false,
    autoFlipInterval: 3,
    autoScroll: false,
    autoScrollSpeed: 2,
    brightness: 128,
    ttsRate: 1.0,
    ttsPitch: 1.0,
    ttsVoiceIndex: 0,
    ttsLang: '',
    rsvpWpm: 300,
    fontSize: 16,
    lineHeight: 1.6,
    margin: 20,
    textIndent: 2,
    dropCapEnabled: false,
    fontFamily: 'default',
    userFontPath: '',
    userFontName: '',
    userFontList: '[]',
    appLockEnabled: false,
    appLockPass: '1234',
    readReminderMinutes: 0,
    blueLightFilter: 0,
    bgImagePath: '',
    proxyHost: '',
    proxyPort: 8080,
    proxyType: 0,
    renderQuality: 1,
    flipAnimation: 0,
    tabPositionTop: false,
    showTopBarInfo: false,
    appLockBiometric: false,
    screenOrientation: 0,
    autoScanOnStart: false,
    hideReadBooks: false,
    coverColumns: 3,
    cardSource: 0,
    cardCount: 4,
    appLang: '',
    scanFormats: '',
    coverListSize: 80,
    coverGridSize: 110,
    showBookCovers: true,
    coverEffect: false,
    cropCovers: true,
    coverBorderShadow: false,
    showBookDescription: false,
    authorSurnameFirst: false,
    skipNoMediaFolders: true,
    singleTapAction: 0,
    longTapAction: 0,
    openLastBook: false,
    alwaysPage1: false,
    showExitDialog: false,
    fullscreen: false,
    appFontScale: 1.0,
    themeColor: '',
    accentColor: '',
    accentTextColor: false,
    tabIconOnly: false,
    showPrefsInDrawer: true,
    tabsOrder: '',
    rootFolder: 'HowRead',
    fontsFolder: 'fonts',
    downloadsFolder: 'Download/HowRead',
    ttsFolder: 'Download/HowRead/TTS',
    /* Round 8: online cache reading defaults (Android AppState.remote*) */
    remoteOnlineFirst: true,
    remoteCacheMaxMB: 500,
    remotePrefetchWifiOnly: true,
    remoteWholeBookThresholdMB: 20,
    remoteWindowBeforePct: 20,
    remoteWindowAfterPct: 30,
    remoteRetryCount: 3,
    remoteBatchDir: '',
    pdfTransMode: 0,
    debugLogExportPath: '',
    remoteRetryIntervalMs: 100,
    volumeKeyAction: 1,
    tapLeftAction: 0,
    tapCenterAction: 2,
    tapRightAction: 1,
    /* 0.9.55 prefs alignment defaults (Android AppState) */
    authorTitleFromMetaPDF: false,
    showOnlyOriginalFileNames: false,
    useCalibreOpf: true,
    seriesNumberInTitle: true,
    autoAddToLibrary: true,
    restoreSearchQuery: false,
    lockBooksByDefault: true,
    accessibilityMode: false,
    contextMenuIntegration: false,
    readingModePref: 2,
    doubleClickAction: 0,
    widgetLayout: 0,
    lastLibQuery: '',
      /* 0.9.59: reader pref 4-tab fields */
      showStatusBar: true,
      showTitleTop: true,
      showClockTop: true,
      showBatteryTop: true,
      showProgressBar: true,
      showChapterTicks: true,
      showSubChapterTicks: false,
      seekNav: true,
      statusColorDay: '',
      statusBarFontPx: 14,
      progressBarH: 4,
      progressScale: 0,
      chapterFmtIdx: 0,
      bmStripMusician: true,
      bmStripVert: false,
      bmStripHorz: false,
      tapEdgePercent: 25,
      antialiasLevel: 8,
      autoOffMinutes: 5,
      mirrorMode: false,
      allowTextSelection: true,
      perCharSelect: false,
      edgeBrightness: true,
      allowZeroBright: false,
      dayImageReplace: false,
      amoledEnhance: false,
      loopPaging: false,
      zoomLockedPages: true,
      backConfirmClose: false,
      selectionVibrate: true,
      decodeThreads: 10,
      drawThreads: 5,
      textAlign: 0,
      letterSpacing: 0,
      paragraphSpacing: 8,
      hyphenationEnabled: false,
      hyphenLang: 'zh',
      hyphenLangDefault: false,
      inlineNotes: false,
      imageZoomEnabled: true,
      imageZoomScale: 2.0,
      styleMode: 2,
      userCssName: '',
      dictLookup: false,
      useSystemBrightness: false,
      invertVolume: false,
      marginT: 9,
      marginB: 6,
      marginLeft: 10,
      marginRight: 10,
      linkColorDay: '',
      linkColorNight: '',
      tapTopAction: 0,
      tapBottomAction: 1,
      /* 0.9.71: starred page defaults (Android starsMode=MODE_LIST_COMPACT
       * 简表, sortByFavorite=STAR_TIME 添加日期 descending) */
      starViewMode: 1,
      starSortMode: 0,
      starSortAsc: false,
      starShowTags: true,
      starShowPlaylists: true,
      starShowBooks: true,
      /* 0.9.71: 书签笔记 defaults (Android bookmarksMode=BY_BOOK) */
      bmViewMode: 0,
      bmShowQuick: true,
      bmOnlyExisting: false,
      /* 0.9.74: reader P0 defaults */
      contrastLevel: 50,
      pageSplit: false,
      coverDouble: false,
      bgImageAlpha: 60,
      keepScreenOn: true,
      ttsLangMode: 0,
      /* 0.9.75 P1 */
      downloadLocation: 0,
      backupIncludeSecrets: true,
      dictProviders: JSON.stringify(DEFAULT_DICT_PROVIDERS),
      dictDefaultId: 'youdao',
      dictRemember: false,
      dictFromLang: 'en',
      dictToLang: 'zh-CN',
      dictLastId: 'youdao',
      /* 0.9.76 P2 */
      pageRotation: 0,
      ttsReplaceEnabled: true,
      ttsReplaceRules: defaultTtsRulesJson(),
      bodyReplaceEnabled: false,
      bodyReplaceRules: '[]',
      reflowMaxPages: 800,
      /* 0.9.77 A3 */
      ttsSleepMin: 0,
      /* 0.9.79 A/B/C */
      ttsPauseMs: 0,
      stopReadingOnCall: true,
      txtCharset: 'auto',
      customCssText: '',
      preloadPages: 1,
      audioSleepMin: 0
  };
}

/* 0.9.6: one legacy key stays readable for a release (merged-switch
 * migration): old "whole-book cache on metered too"=true maps to the merged
 * wifi-only switch OFF. Not in ReaderSettings, so new saves drop it. */
interface LegacyRemoteSettings {
  remoteWholeBookOnMetered?: boolean;
}

/* 0.9.56 review fix: the 0.9.55+ schema always serializes readingModePref;
 * its ABSENCE marks a pre-0.9.55 (legacy-orientation-enum) store, which is
 * the only case where migrateOrientation may run. Without this gate the
 * NEW enum value 1 (自动) would be remapped to 3 (竖屏) on every reload. */
interface LegacyOrientationSettings {
  readingModePref?: number;
}

/* 0.9.55: orientation enum is now 0=system,1=auto,2=landscape,3=portrait
 * (Android DocumentController order minus the platform-unsupported flips).
 * Old harmony enum was 0=auto,1=portrait,2=landscape — migrate once here. */
function migrateOrientation(v: number): number {
  if (typeof v !== 'number') {
    return 0;
  }
  if (v === 0) {
    /* old harmony "auto" never locked the orientation — same behavior as
     * Android 系统 (UNSPECIFIED), so it maps to the new 0 */
    return 0;
  }
  if (v === 1) {
    return 3;
  }
  if (v === 2) {
    return 2;
  }
  return v >= 0 && v <= 3 ? v : 0;
}

export async function loadSettings(ctx: Context): Promise<ReaderSettings> {
  const d = defaultSettings();
  try {
    const prefs = await getPrefs(ctx);
    const json: string = await prefs.get(KEY_SETTINGS, '') as string;
    if (json.length === 0) {
      return d;
    }
    const raw: object = JSON.parse(json) as object;
    const r = raw as ReaderSettings;
    const legacy = raw as LegacyRemoteSettings;
    /* field-by-field merge with defaults so newer builds stay compatible */
    const s: ReaderSettings = {
      theme: typeof r.theme === 'number' ? r.theme : d.theme,
      zoom: typeof r.zoom === 'number' ? r.zoom : d.zoom,
      scrollMode: typeof r.scrollMode === 'number' ? r.scrollMode : d.scrollMode,
      pageMode: typeof r.pageMode === 'number' ? r.pageMode : d.pageMode,
      nightMode: r.nightMode === true,
      autoFlip: r.autoFlip === true,
      autoFlipInterval: typeof r.autoFlipInterval === 'number' ? r.autoFlipInterval : d.autoFlipInterval,
      autoScroll: r.autoScroll === true,
      autoScrollSpeed: typeof r.autoScrollSpeed === 'number' ? r.autoScrollSpeed : d.autoScrollSpeed,
      brightness: typeof r.brightness === 'number' ? r.brightness : d.brightness,
      ttsRate: typeof r.ttsRate === 'number' ? r.ttsRate : d.ttsRate,
      ttsPitch: typeof r.ttsPitch === 'number' ? r.ttsPitch : d.ttsPitch,
      ttsVoiceIndex: typeof r.ttsVoiceIndex === 'number' ? r.ttsVoiceIndex : d.ttsVoiceIndex,
      ttsLang: typeof r.ttsLang === 'string' ? r.ttsLang : d.ttsLang,
      ttsSleepMin: typeof r.ttsSleepMin === 'number' ? r.ttsSleepMin : d.ttsSleepMin,
      rsvpWpm: typeof r.rsvpWpm === 'number' ? r.rsvpWpm : d.rsvpWpm,
      fontSize: typeof r.fontSize === 'number' ? r.fontSize : d.fontSize,
      lineHeight: typeof r.lineHeight === 'number' ? r.lineHeight : d.lineHeight,
      margin: typeof r.margin === 'number' ? r.margin : d.margin,
      textIndent: typeof r.textIndent === 'number' ? r.textIndent : d.textIndent,
      dropCapEnabled: r.dropCapEnabled === true,
      fontFamily: typeof r.fontFamily === 'string' ? r.fontFamily : d.fontFamily,
      userFontPath: typeof r.userFontPath === 'string' ? r.userFontPath : d.userFontPath,
      userFontName: typeof r.userFontName === 'string' ? r.userFontName : d.userFontName,
      userFontList: typeof r.userFontList === 'string' ? r.userFontList : d.userFontList,
      appLockEnabled: r.appLockEnabled === true,
      appLockPass: typeof r.appLockPass === 'string' ? r.appLockPass : d.appLockPass,
      readReminderMinutes: typeof r.readReminderMinutes === 'number' ? r.readReminderMinutes : d.readReminderMinutes,
      blueLightFilter: typeof r.blueLightFilter === 'number' ? r.blueLightFilter : d.blueLightFilter,
      bgImagePath: typeof r.bgImagePath === 'string' ? r.bgImagePath : d.bgImagePath,
      proxyHost: typeof r.proxyHost === 'string' ? r.proxyHost : d.proxyHost,
      proxyPort: typeof r.proxyPort === 'number' ? r.proxyPort : d.proxyPort,
      proxyType: typeof r.proxyType === 'number' ? r.proxyType : d.proxyType,
      renderQuality: typeof r.renderQuality === 'number' ? r.renderQuality : d.renderQuality,
      flipAnimation: typeof r.flipAnimation === 'number' ? r.flipAnimation : d.flipAnimation,
      tabPositionTop: r.tabPositionTop === true,
      showTopBarInfo: r.showTopBarInfo === true,
      appLockBiometric: r.appLockBiometric === true,
      /* 0.9.55: enum migration (legacy stores only — see LegacyOrientationSettings)
       * + Android default (system) for fresh installs */
      screenOrientation: typeof r.screenOrientation === 'number'
        ? ((raw as LegacyOrientationSettings).readingModePref === undefined
            ? migrateOrientation(r.screenOrientation) : r.screenOrientation)
        : d.screenOrientation,
      autoScanOnStart: r.autoScanOnStart === true,
      hideReadBooks: r.hideReadBooks === true,
      coverColumns: typeof r.coverColumns === 'number' ? r.coverColumns : d.coverColumns,
      cardSource: typeof r.cardSource === 'number' ? r.cardSource : d.cardSource,
      cardCount: typeof r.cardCount === 'number' ? r.cardCount : d.cardCount,
      appLang: typeof r.appLang === 'string' ? migrateLangCode(r.appLang) : d.appLang,
      scanFormats: typeof r.scanFormats === 'string' ? r.scanFormats : d.scanFormats,
      /* 0.9.55: Android CustomSeek range is 40..max with no "auto" — migrate
       * the legacy 0=auto values to the Android defaults (80 / 110) */
      coverListSize: typeof r.coverListSize === 'number' && r.coverListSize >= 40 ? r.coverListSize : 80,
      coverGridSize: typeof r.coverGridSize === 'number' && r.coverGridSize >= 40 ? r.coverGridSize : 110,
      showBookCovers: r.showBookCovers !== false,
      coverEffect: r.coverEffect === true,
      cropCovers: r.cropCovers !== false,
      coverBorderShadow: r.coverBorderShadow === true,
      showBookDescription: r.showBookDescription === true,
      authorSurnameFirst: r.authorSurnameFirst === true,
      skipNoMediaFolders: r.skipNoMediaFolders !== false,
      singleTapAction: typeof r.singleTapAction === 'number' ? r.singleTapAction : d.singleTapAction,
      longTapAction: typeof r.longTapAction === 'number' ? r.longTapAction : d.longTapAction,
      openLastBook: r.openLastBook === true,
      alwaysPage1: r.alwaysPage1 === true,
      showExitDialog: r.showExitDialog === true,
      fullscreen: r.fullscreen === true,
      appFontScale: typeof r.appFontScale === 'number' ? r.appFontScale : d.appFontScale,
      themeColor: typeof r.themeColor === 'string' ? r.themeColor : d.themeColor,
      accentColor: typeof r.accentColor === 'string' ? r.accentColor : d.accentColor,
      accentTextColor: r.accentTextColor === true,
      tabIconOnly: r.tabIconOnly === true,
      showPrefsInDrawer: r.showPrefsInDrawer !== false,
      tabsOrder: typeof r.tabsOrder === 'string' ? r.tabsOrder : d.tabsOrder,
      /* 2026-09-18: '' (pre relative-path era) migrates to the app-relative defaults */
      rootFolder: typeof r.rootFolder === 'string' && r.rootFolder.length > 0 ? r.rootFolder : d.rootFolder,
      fontsFolder: typeof r.fontsFolder === 'string' && r.fontsFolder.length > 0 ? r.fontsFolder : d.fontsFolder,
      downloadsFolder: typeof r.downloadsFolder === 'string' && r.downloadsFolder.length > 0 ? r.downloadsFolder : d.downloadsFolder,
      ttsFolder: typeof r.ttsFolder === 'string' && r.ttsFolder.length > 0 ? r.ttsFolder : d.ttsFolder,
      remoteOnlineFirst: r.remoteOnlineFirst !== false,
      remoteCacheMaxMB: typeof r.remoteCacheMaxMB === 'number' ? r.remoteCacheMaxMB : d.remoteCacheMaxMB,
      remotePrefetchWifiOnly: (r.remotePrefetchWifiOnly !== false) && !(legacy.remoteWholeBookOnMetered === true),
      remoteWholeBookThresholdMB: typeof r.remoteWholeBookThresholdMB === 'number'
        ? r.remoteWholeBookThresholdMB : d.remoteWholeBookThresholdMB,
      remoteWindowBeforePct: typeof r.remoteWindowBeforePct === 'number'
        ? r.remoteWindowBeforePct : d.remoteWindowBeforePct,
      remoteWindowAfterPct: typeof r.remoteWindowAfterPct === 'number'
        ? r.remoteWindowAfterPct : d.remoteWindowAfterPct,
      remoteRetryCount: typeof r.remoteRetryCount === 'number' ? r.remoteRetryCount : d.remoteRetryCount,
      remoteBatchDir: typeof r.remoteBatchDir === 'string' ? r.remoteBatchDir : d.remoteBatchDir,
      pdfTransMode: typeof r.pdfTransMode === 'number' ? r.pdfTransMode : d.pdfTransMode,
      debugLogExportPath: typeof r.debugLogExportPath === 'string' ? r.debugLogExportPath : '',
      /* 0.9.6: a stored old default 1000 follows the new default 100
       * (Android AppState migration parity); custom values kept */
      remoteRetryIntervalMs: typeof r.remoteRetryIntervalMs === 'number' && r.remoteRetryIntervalMs !== 1000
        ? r.remoteRetryIntervalMs : d.remoteRetryIntervalMs,
      volumeKeyAction: typeof r.volumeKeyAction === 'number' ? r.volumeKeyAction : d.volumeKeyAction,
      tapLeftAction: typeof r.tapLeftAction === 'number' ? r.tapLeftAction : d.tapLeftAction,
      tapCenterAction: typeof r.tapCenterAction === 'number' ? r.tapCenterAction : d.tapCenterAction,
      tapRightAction: typeof r.tapRightAction === 'number' ? r.tapRightAction : d.tapRightAction,
      /* 0.9.55 prefs alignment fields */
      authorTitleFromMetaPDF: r.authorTitleFromMetaPDF === true,
      showOnlyOriginalFileNames: r.showOnlyOriginalFileNames === true,
      useCalibreOpf: r.useCalibreOpf !== false,
      seriesNumberInTitle: r.seriesNumberInTitle !== false,
      autoAddToLibrary: r.autoAddToLibrary !== false,
      restoreSearchQuery: r.restoreSearchQuery === true,
      lockBooksByDefault: r.lockBooksByDefault !== false,
      accessibilityMode: r.accessibilityMode === true,
      contextMenuIntegration: r.contextMenuIntegration === true,
      readingModePref: typeof r.readingModePref === 'number' ? r.readingModePref : d.readingModePref,
      doubleClickAction: typeof r.doubleClickAction === 'number' ? r.doubleClickAction : d.doubleClickAction,
      widgetLayout: typeof r.widgetLayout === 'number' ? r.widgetLayout : d.widgetLayout,
      lastLibQuery: typeof r.lastLibQuery === 'string' ? r.lastLibQuery : '',
      /* 0.9.59: reader pref 4-tab fields */
      showStatusBar: r.showStatusBar !== false,
      showTitleTop: r.showTitleTop !== false,
      showClockTop: r.showClockTop !== false,
      showBatteryTop: r.showBatteryTop !== false,
      showProgressBar: r.showProgressBar !== false,
      showChapterTicks: r.showChapterTicks !== false,
      showSubChapterTicks: r.showSubChapterTicks === true,
      seekNav: r.seekNav !== false,
      statusColorDay: typeof r.statusColorDay === 'string' ? r.statusColorDay : '',
      statusBarFontPx: typeof r.statusBarFontPx === 'number' && r.statusBarFontPx >= 8 ? r.statusBarFontPx : 14,
      progressBarH: typeof r.progressBarH === 'number' && r.progressBarH >= 2 ? r.progressBarH : 4,
      progressScale: typeof r.progressScale === 'number' ? r.progressScale : 0,
      chapterFmtIdx: typeof r.chapterFmtIdx === 'number' ? r.chapterFmtIdx : 0,
      bmStripMusician: r.bmStripMusician !== false,
      bmStripVert: r.bmStripVert === true,
      bmStripHorz: r.bmStripHorz === true,
      tapEdgePercent: typeof r.tapEdgePercent === 'number' && r.tapEdgePercent >= 5 ? r.tapEdgePercent : 25,
      antialiasLevel: typeof r.antialiasLevel === 'number' ? r.antialiasLevel : 8,
      autoOffMinutes: typeof r.autoOffMinutes === 'number' ? r.autoOffMinutes : 5,
      mirrorMode: r.mirrorMode === true,
      allowTextSelection: r.allowTextSelection !== false,
      perCharSelect: r.perCharSelect === true,
      edgeBrightness: r.edgeBrightness !== false,
      allowZeroBright: r.allowZeroBright === true,
      dayImageReplace: r.dayImageReplace === true,
      amoledEnhance: r.amoledEnhance === true,
      loopPaging: r.loopPaging === true,
      zoomLockedPages: r.zoomLockedPages !== false,
      backConfirmClose: r.backConfirmClose === true,
      selectionVibrate: r.selectionVibrate !== false,
      decodeThreads: typeof r.decodeThreads === 'number' ? r.decodeThreads : 10,
      drawThreads: typeof r.drawThreads === 'number' ? r.drawThreads : 5,
      textAlign: typeof r.textAlign === 'number' ? r.textAlign : 0,
      letterSpacing: typeof r.letterSpacing === 'number' ? r.letterSpacing : 0,
      paragraphSpacing: typeof r.paragraphSpacing === 'number' ? r.paragraphSpacing : 8,
      hyphenationEnabled: r.hyphenationEnabled === true,
      hyphenLang: typeof r.hyphenLang === 'string' ? r.hyphenLang : 'zh',
      hyphenLangDefault: r.hyphenLangDefault === true,
      inlineNotes: r.inlineNotes === true,
      imageZoomEnabled: r.imageZoomEnabled !== false,
      imageZoomScale: typeof r.imageZoomScale === 'number' ? r.imageZoomScale : 2.0,
      styleMode: typeof r.styleMode === 'number' ? r.styleMode : 2,
      userCssName: typeof r.userCssName === 'string' ? r.userCssName : '',
      dictLookup: r.dictLookup === true,
      useSystemBrightness: r.useSystemBrightness === true,
      invertVolume: r.invertVolume === true,
      marginT: typeof r.marginT === 'number' ? r.marginT : 9,
      marginB: typeof r.marginB === 'number' ? r.marginB : 6,
      marginLeft: typeof r.marginLeft === 'number' ? r.marginLeft : 10,
      marginRight: typeof r.marginRight === 'number' ? r.marginRight : 10,
      linkColorDay: typeof r.linkColorDay === 'string' ? r.linkColorDay : '',
      linkColorNight: typeof r.linkColorNight === 'string' ? r.linkColorNight : '',
      tapTopAction: typeof r.tapTopAction === 'number' ? r.tapTopAction : 0,
      tapBottomAction: typeof r.tapBottomAction === 'number' ? r.tapBottomAction : 1,
      /* 0.9.71: starred page fields (range-clamped) */
      starViewMode: typeof r.starViewMode === 'number' && r.starViewMode >= 0 && r.starViewMode <= 3
        ? r.starViewMode : d.starViewMode,
      starSortMode: typeof r.starSortMode === 'number' && r.starSortMode >= 0 && r.starSortMode <= 8
        ? r.starSortMode : d.starSortMode,
      starSortAsc: r.starSortAsc === true,
      starShowTags: r.starShowTags !== false,
      starShowPlaylists: r.starShowPlaylists !== false,
      starShowBooks: r.starShowBooks !== false,
      bmViewMode: typeof r.bmViewMode === 'number' && r.bmViewMode >= 0 && r.bmViewMode <= 1
        ? r.bmViewMode : d.bmViewMode,
      bmShowQuick: r.bmShowQuick !== false,
      bmOnlyExisting: r.bmOnlyExisting === true,
      contrastLevel: typeof r.contrastLevel === 'number'
        ? Math.max(0, Math.min(100, r.contrastLevel)) : d.contrastLevel,
      pageSplit: r.pageSplit === true,
      coverDouble: r.coverDouble === true,
      bgImageAlpha: typeof r.bgImageAlpha === 'number'
        ? Math.max(0, Math.min(100, r.bgImageAlpha)) : d.bgImageAlpha,
      keepScreenOn: r.keepScreenOn !== false,
      ttsLangMode: typeof r.ttsLangMode === 'number' ? r.ttsLangMode : d.ttsLangMode,
      /* 0.9.75 P1 */
      downloadLocation: typeof r.downloadLocation === 'number'
        && r.downloadLocation >= 0 && r.downloadLocation <= 2
        ? r.downloadLocation : d.downloadLocation,
      backupIncludeSecrets: r.backupIncludeSecrets !== false,
      dictProviders: typeof r.dictProviders === 'string' && r.dictProviders.length > 0
        ? r.dictProviders : d.dictProviders,
      dictDefaultId: typeof r.dictDefaultId === 'string' ? r.dictDefaultId : d.dictDefaultId,
      dictRemember: r.dictRemember === true,
      dictFromLang: typeof r.dictFromLang === 'string' && r.dictFromLang.length > 0
        ? r.dictFromLang : d.dictFromLang,
      dictToLang: typeof r.dictToLang === 'string' && r.dictToLang.length > 0
        ? r.dictToLang : d.dictToLang,
      dictLastId: typeof r.dictLastId === 'string' ? r.dictLastId : d.dictLastId,
      /* 0.9.76 P2 */
      pageRotation: typeof r.pageRotation === 'number'
        && (r.pageRotation === 0 || r.pageRotation === 90 || r.pageRotation === 180 || r.pageRotation === 270)
        ? r.pageRotation : d.pageRotation,
      ttsReplaceEnabled: r.ttsReplaceEnabled !== false,
      ttsReplaceRules: typeof r.ttsReplaceRules === 'string' && r.ttsReplaceRules.length > 0
        ? r.ttsReplaceRules : d.ttsReplaceRules,
      bodyReplaceEnabled: r.bodyReplaceEnabled === true,
      bodyReplaceRules: typeof r.bodyReplaceRules === 'string' ? r.bodyReplaceRules : d.bodyReplaceRules,
      reflowMaxPages: typeof r.reflowMaxPages === 'number' && r.reflowMaxPages >= 0
        ? r.reflowMaxPages : d.reflowMaxPages,
      /* 0.9.79 A/B/C */
      ttsPauseMs: typeof r.ttsPauseMs === 'number'
        && (r.ttsPauseMs === 0 || r.ttsPauseMs === 200 || r.ttsPauseMs === 500 || r.ttsPauseMs === 1000)
        ? r.ttsPauseMs : d.ttsPauseMs,
      stopReadingOnCall: r.stopReadingOnCall !== false,
      txtCharset: typeof r.txtCharset === 'string' && r.txtCharset.length > 0
        ? r.txtCharset : d.txtCharset,
      customCssText: typeof r.customCssText === 'string' ? r.customCssText : d.customCssText,
      preloadPages: typeof r.preloadPages === 'number' && r.preloadPages >= 0 && r.preloadPages <= 2
        ? r.preloadPages : d.preloadPages,
      audioSleepMin: typeof r.audioSleepMin === 'number' && r.audioSleepMin >= 0
        ? r.audioSleepMin : d.audioSleepMin
    };
    return s;
  } catch (e) {
    return d;
  }
}

export async function saveSettings(ctx: Context, s: ReaderSettings): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_SETTINGS, JSON.stringify(s));
    await prefs.flush();
    console.info('[Settings] saved: theme=' + s.theme + ' zoom=' + s.zoom.toFixed(2) +
      ' mode=' + s.scrollMode + '/' + s.pageMode + ' font=' + s.fontSize +
      ' lh=' + s.lineHeight.toFixed(1) + ' m=' + s.margin);
    tlog('settings_saved', 'theme=' + s.theme + ' font=' + s.fontSize);
  } catch (e) {
    console.error('[Settings] save failed');
  }
}

/** Build the user CSS for reflowable layout from font/line-height/margin settings. */
export function reflowCss(s: ReaderSettings): string {
  return 'body{margin:' + s.margin + 'pt;line-height:' + s.lineHeight.toFixed(2) + '}';
}
