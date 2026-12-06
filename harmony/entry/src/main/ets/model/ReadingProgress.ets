import preferences from '@ohos.data.preferences';
import { storeName } from './Profiles';
import { bookMd5 } from './BookHash';

/**
 * Reading progress persistence using @ohos.data.preferences.
 * Stores: recent book list (up to 20), per-book page position + timestamp,
 * star (favorite) flag, cover thumbnail path, and basic metadata.
 */

export interface RecentBook {
  /** sandbox path where the PDF copy lives */
  path: string;
  /** original file name for display */
  title: string;
  /** last read page index (0-based) */
  page: number;
  /** total pages at time of save (0.9.23: <=0 = layout epoch not complete -
   * staged window end, not the book's real total) */
  totalPages: number;
  /** ISO timestamp of last read */
  lastRead: string;
  /** favorite flag */
  star: boolean;
  /** cached cover PNG path in sandbox ('' if not generated yet) */
  coverPath: string;
  /** author from metadata, if any */
  author: string;
  /* Sprint N: tags + series/genre metadata */
  /** user-assigned tags */
  tags: string[];
  /** book series name (e.g. "Harry Potter") */
  series: string;
  /** genre/category (e.g. "Fantasy", "Sci-Fi") */
  genre: string;
  /* Phase 2: reading status 0=unread 1=reading 2=finished */
  status: number;
  /* 0.9.71: favorite timestamp (epoch ms, 0 = unknown) - Android
   * SimpleMeta.time / FileMeta.isStarTime parity; drives the 添加日期 sort */
  starTime?: number;
}

/** Derive a reading status from page progress (0 unread / 1 reading / 2 finished). */
function deriveStatus(page: number, totalPages: number): number {
  if (totalPages <= 0) {
    return 0;
  }
  if (page + 1 >= totalPages) {
    return 2;
  }
  if (page > 0) {
    return 1;
  }
  return 0;
}

const PREF_NAME = 'librera_reader';
const KEY_RECENT = 'recent_books';
/* 0.9.47: the store doubles as the SHELF master list (android library
 * parity - every book stays listed). MRU views slice RECENT_VIEW_LIMIT. */
const MAX_SHELF = 1000;
export const RECENT_VIEW_LIMIT = 20;

/* 0.9.70: 清空/✕ semantics (Android RecentFragment2 clearAllRecent +
 * onDeleteRecentClick). Android keeps progress in BookStateStore and only
 * empties the AppData MRU list, but the harmony recent store doubles as the
 * progress store - so removals are recorded as a hidden-path set and the
 * store itself is never touched (progress/tags/star/sync all survive; a
 * book re-enters the list when it is opened again, Android MRU parity). */
const KEY_HIDDEN = 'recent_hidden';

async function getHiddenList(ctx: Context): Promise<string[]> {
  try {
    const prefs = await getPrefs(ctx);
    const json: string = await prefs.get(KEY_HIDDEN, '[]') as string;
    const arr: string[] = JSON.parse(json) as string[];
    const out: string[] = [];
    for (let i = 0; i < arr.length; i++) {
      const p: string = arr[i];
      if (typeof p === 'string' && p.length > 0) {
        out.push(p);
      }
    }
    return out;
  } catch (e) {
    return [];
  }
}

/** Paths hidden from the visible recent list (清空/✕), store untouched. */
export async function getRecentHidden(ctx: Context): Promise<string[]> {
  return await getHiddenList(ctx);
}

/** Drop one book from the visible recent list (progress preserved). */
export async function hideRecentBook(ctx: Context, path: string): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    const h = await getHiddenList(ctx);
    if (h.indexOf(path) >= 0) {
      return;
    }
    h.push(path);
    await prefs.put(KEY_HIDDEN, JSON.stringify(h));
    await prefs.flush();
    console.info(`[Progress] Hidden from recent: ${path}`);
  } catch (e) {
    console.error('[Progress] hideRecentBook failed');
  }
}

/** A book re-opens -> it re-enters the visible recent list (Android MRU). */
export async function unhideRecentBook(ctx: Context, path: string): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    const h = await getHiddenList(ctx);
    if (h.indexOf(path) < 0) {
      return;
    }
    const out: string[] = [];
    for (let i = 0; i < h.length; i++) {
      if (h[i] !== path) {
        out.push(h[i]);
      }
    }
    await prefs.put(KEY_HIDDEN, JSON.stringify(out));
    await prefs.flush();
  } catch (e) {
    console.error('[Progress] unhideRecentBook failed');
  }
}

/** 0.9.75 P1: restore un-hides every path present in the backup. */
export async function unhideRecentBooks(ctx: Context, paths: string[]): Promise<void> {
  if (paths.length === 0) {
    return;
  }
  try {
    const prefs = await getPrefs(ctx);
    const h = await getHiddenList(ctx);
    const out: string[] = [];
    for (let i = 0; i < h.length; i++) {
      if (paths.indexOf(h[i]) < 0) {
        out.push(h[i]);
      }
    }
    if (out.length === h.length) {
      return;
    }
    await prefs.put(KEY_HIDDEN, JSON.stringify(out));
    await prefs.flush();
  } catch (e) {
    console.error('[Progress] unhideRecentBooks failed');
  }
}

/** 清空: hide every book currently in the store (progress preserved); dead
 * hidden paths (books already gone) are pruned. Returns the list size. */
export async function clearRecentBooks(ctx: Context): Promise<number> {
  try {
    const prefs = await getPrefs(ctx);
    const list = await getRecentBooks(ctx);
    const paths: string[] = [];
    for (let i = 0; i < list.length; i++) {
      paths.push(list[i].path);
    }
    await prefs.put(KEY_HIDDEN, JSON.stringify(paths));
    await prefs.flush();
    console.info(`[Progress] Recent list cleared (${paths.length} books hidden, progress kept)`);
    return paths.length;
  } catch (e) {
    console.error('[Progress] clearRecentBooks failed');
    return 0;
  }
}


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

export async function saveRecentBook(ctx: Context, book: RecentBook): Promise<void> {
  try {
    const prefs = await getPrefs(ctx);
    const list = await getRecentBooks(ctx);
    /* Phase 2: merge instead of blind replace — callers like the Reader only
       pass page/totalPages/lastRead, so preserve star/cover/author/tags/series/
       genre and keep status in sync with the progress. */
    let old: RecentBook | undefined = undefined;
    let rehomePath = '';
    for (let i = 0; i < list.length; i++) {
      if (list[i].path === book.path) {
        old = list[i];
        break;
      }
    }
    /* 0.9.48 (plan-4 batch-2): re-home - the same book re-imported at a
     * new location (content MD5 match within equal display titles)
     * inherits the archived record instead of duplicating it; the old
     * entry is dropped. */
    if (old === undefined && book.title.length > 0 && book.path.indexOf('remote://') !== 0) {
      const newMd5 = await bookMd5(ctx, book.path);
      if (newMd5.length > 0) {
        for (let i = 0; i < list.length; i++) {
          const c = list[i];
          if (c.title === book.title && c.path !== book.path && c.path.indexOf('remote://') !== 0) {
            const oldMd5 = await bookMd5(ctx, c.path);
            if (oldMd5.length > 0 && oldMd5 === newMd5) {
              old = c;
              rehomePath = c.path;
              break;
            }
          }
        }
      }
    }
    let status: number = typeof book.status === 'number' ? book.status : deriveStatus(book.page, book.totalPages);
    if (old !== undefined) {
      if (book.totalPages <= 0) {
        /* 0.9.23: sentinel epoch - the staged layout is still running, so the
         * page count is a moving window end, not the book's total. Keep the
         * archived epoch/status; settleProgressEpoch re-derives at full count. */
        status = old.status;
      } else if (old.page === book.page) {
        /* same-page metadata update → keep the explicit status */
        status = old.status;
      } else {
        /* progress changed → re-derive */
        status = deriveStatus(book.page, book.totalPages);
      }
      /* 0.9.19 (Android 10-01 parity): a book whose archived status is
       * finished stays finished — re-opening it writes a lower re-derived
       * progress which must not flip the status back. Manual marking goes
       * through setBookStatus and is unaffected. */
      if (old.status === 2 && status !== 2) {
        status = 2;
      }
    }
    const merged: RecentBook = {
      path: book.path,
      title: book.title,
      page: book.page,
      /* 0.9.23: a sentinel (<=0) keeps the archived epoch - only a completed
       * full layout may publish a new epoch to the progress entry */
      totalPages: book.totalPages > 0 ? book.totalPages : (old !== undefined ? old.totalPages : 0),
      lastRead: book.lastRead,
      star: old !== undefined ? old.star : book.star === true,
      coverPath: (old !== undefined && (book.coverPath === undefined || book.coverPath.length === 0)) ? old.coverPath : book.coverPath,
      author: (old !== undefined && (book.author === undefined || book.author.length === 0)) ? old.author : book.author,
      tags: (old !== undefined && (book.tags === undefined || book.tags.length === 0)) ? old.tags : book.tags,
      series: (old !== undefined && (book.series === undefined || book.series.length === 0)) ? old.series : book.series,
      genre: (old !== undefined && (book.genre === undefined || book.genre.length === 0)) ? old.genre : book.genre,
      status: status,
      /* 0.9.71: keep the favorite timestamp unless this save carries one */
      starTime: (old !== undefined && typeof book.starTime !== 'number')
        ? (old.starTime || 0) : (book.starTime || 0)
    };
    if (rehomePath.length > 0 && old !== undefined && book.page === 0) {
      /* the fresh import carries no position - adopt the archived one
       * (same content, new location); finished stays finished */
      merged.page = old.page;
      merged.totalPages = old.totalPages;
      merged.lastRead = old.lastRead;
      if (old.status === 2) {
        merged.status = 2;
      } else {
        merged.status = deriveStatus(merged.page, merged.totalPages);
      }
    }
    /* Remove existing entry for same path (and the re-homed old one),
     * keep merged at front */
    const filtered: RecentBook[] = [];
    for (let i = 0; i < list.length; i++) {
      if (list[i].path !== book.path && list[i].path !== rehomePath) {
        filtered.push(list[i]);
      }
    }
    filtered.unshift(merged);
    /* Cap at MAX_SHELF */
    const trimmed: RecentBook[] = [];
    for (let i = 0; i < filtered.length && i < MAX_SHELF; i++) {
      trimmed.push(filtered[i]);
    }
    await prefs.put(KEY_RECENT, JSON.stringify(trimmed));
    await prefs.flush();
    /* 0.9.70: an opened book always re-enters the visible recent list */
    const hidden = await getHiddenList(ctx);
    if (hidden.indexOf(book.path) >= 0) {
      const out: string[] = [];
      for (let i = 0; i < hidden.length; i++) {
        if (hidden[i] !== book.path) {
          out.push(hidden[i]);
        }
      }
      await prefs.put(KEY_HIDDEN, JSON.stringify(out));
      await prefs.flush();
    }
    console.info(`[Progress] Saved recent: ${book.title} page=${book.page}/${book.totalPages} status=${status}`);
  } catch (e) {
    console.error('[Progress] saveRecentBook failed');
  }
}

/** Set the explicit reading status of one book (0 unread / 1 reading / 2 finished). */
export async function setBookStatus(ctx: Context, path: string, status: number): Promise<void> {
  try {
    const list = await getRecentBooks(ctx);
    for (let i = 0; i < list.length; i++) {
      if (list[i].path === path) {
        list[i].status = status;
        break;
      }
    }
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_RECENT, JSON.stringify(list));
    await prefs.flush();
    console.info(`[Progress] setBookStatus ${path} -> ${status}`);
  } catch (e) {
    console.error('[Progress] setBookStatus failed');
  }
}

/** Set the reading status of multiple books at once (batch selection). */
export async function setBooksStatus(ctx: Context, paths: string[], status: number): Promise<void> {
  try {
    const list = await getRecentBooks(ctx);
    for (let i = 0; i < list.length; i++) {
      for (let j = 0; j < paths.length; j++) {
        if (list[i].path === paths[j]) {
          list[i].status = status;
          break;
        }
      }
    }
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_RECENT, JSON.stringify(list));
    await prefs.flush();
    console.info(`[Progress] setBooksStatus ${paths.length} books -> ${status}`);
  } catch (e) {
    console.error('[Progress] setBooksStatus failed');
  }
}

/** 0.9.47: adopt a merged READING override by book FILE NAME
 * (app-BookStates.json key parity = ExtUtils.getFileName). Matches title or
 * path base name; only upgrades unread (0 -> 1), never demotes finished. */
export async function setStatusByFileName(ctx: Context, fileName: string,
  status: number): Promise<boolean> {
  const list = await getRecentBooks(ctx);
  let changed = false;
  for (let i = 0; i < list.length; i++) {
    const b = list[i];
    const base = b.path.substring(b.path.lastIndexOf('/') + 1);
    if (status === 1 && b.status === 0 && (b.title === fileName || base === fileName)) {
      b.status = 1;
      changed = true;
    }
  }
  if (!changed) {
    return false;
  }
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_RECENT, JSON.stringify(list));
    await prefs.flush();
    console.info(`[Progress] setStatusByFileName ${fileName} -> ${status}`);
  } catch (e) {
    console.error('[Progress] setStatusByFileName failed');
    return false;
  }
  return true;
}

export async function getRecentBooks(ctx: Context): Promise<RecentBook[]> {
  try {
    const prefs = await getPrefs(ctx);
    const json: string = await prefs.get(KEY_RECENT, '[]') as string;
    if (json.length === 0 || json === '[]') {
      return [];
    }
    const raw: object[] = JSON.parse(json) as object[];
    /* drop entries with a corrupted shape; backfill fields added later */
    const list: RecentBook[] = [];
    for (let i = 0; i < raw.length; i++) {
      const b = raw[i] as RecentBook;
      if (typeof b.path === 'string' && typeof b.title === 'string' && typeof b.page === 'number') {
        const clean: RecentBook = {
          path: b.path,
          title: b.title,
          page: typeof b.page === 'number' ? b.page : 0,
          totalPages: typeof b.totalPages === 'number' ? b.totalPages : 0,
          lastRead: typeof b.lastRead === 'string' ? b.lastRead : '',
          star: b.star === true,
          coverPath: typeof b.coverPath === 'string' ? b.coverPath : '',
          author: typeof b.author === 'string' ? b.author : '',
          tags: Array.isArray(b.tags) ? b.tags as string[] : [],
          series: typeof b.series === 'string' ? b.series : '',
          genre: typeof b.genre === 'string' ? b.genre : '',
          status: typeof b.status === 'number' ? b.status : deriveStatus(b.page, b.totalPages),
          /* 0.9.71: backfill - legacy starred books take their last-read
           * time as the favorite timestamp (best available approximation) */
          starTime: typeof b.starTime === 'number' ? b.starTime
            : (b.star === true ? (Date.parse(b.lastRead) || 0) : 0)
        };
        list.push(clean);
      }
    }
    return list;
  } catch (e) {
    console.error('[Progress] getRecentBooks failed');
    return [];
  }
}

export async function getRecentBooksStarred(ctx: Context): Promise<RecentBook[]> {
  const all = await getRecentBooks(ctx);
  const starred: RecentBook[] = [];
  for (let i = 0; i < all.length; i++) {
    if (all[i].star) {
      starred.push(all[i]);
    }
  }
  return starred;
}

/** Toggle the favorite flag for a book path; returns the new star value. */
export async function toggleStar(ctx: Context, path: string): Promise<boolean> {
  const list = await getRecentBooks(ctx);
  let newStar = false;
  for (let i = 0; i < list.length; i++) {
    if (list[i].path === path) {
      list[i].star = !list[i].star;
      /* 0.9.71: timestamp the moment a book joins/leaves the favorites */
      list[i].starTime = list[i].star ? Date.now() : 0;
      newStar = list[i].star;
      break;
    }
  }
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_RECENT, JSON.stringify(list));
    await prefs.flush();
    console.info(`[Progress] toggleStar ${path} -> ${newStar}`);
  } catch (e) {
    console.error('[Progress] toggleStar failed');
  }
  return newStar;
}

/** Update the cover thumbnail path for a book. */
export async function updateCover(ctx: Context, path: string, coverPath: string): Promise<void> {
  const list = await getRecentBooks(ctx);
  for (let i = 0; i < list.length; i++) {
    if (list[i].path === path) {
      list[i].coverPath = coverPath;
      break;
    }
  }
  try {
    const prefs = await getPrefs(ctx);
    await prefs.put(KEY_RECENT, JSON.stringify(list));
    await prefs.flush();
    console.info(`[Progress] updateCover ${path} -> ${coverPath}`);
  } catch (e) {
    console.error('[Progress] updateCover failed');
  }
}

export async function getPageForPath(ctx: Context, path: string): Promise<number> {
  try {
    const list = await getRecentBooks(ctx);
    for (let i = 0; i < list.length; i++) {
      if (list[i].path === path) {
        return list[i].page;
      }
    }
  } catch (e) {
    /* ignore */
  }
  return 0;
}

/** One entry for a path (0.9.23: the layout-era settle reads the archived
 * page + epoch before rewriting it at the full count). */
export async function getRecentBookForPath(ctx: Context, path: string): Promise<RecentBook | undefined> {
  try {
    const list = await getRecentBooks(ctx);
    for (let i = 0; i < list.length; i++) {
      if (list[i].path === path) {
        return list[i];
      }
    }
  } catch (e) {
    /* ignore */
  }
  return undefined;
}

/** Full cleaned list, for backup export (sprint E). */
export async function exportRecentBooks(ctx: Context): Promise<RecentBook[]> {
  return await getRecentBooks(ctx);
}

/** Replace the whole recent list (backup restore, sprint E).
 * Returns false when the store write failed (V-20 migration marker). */
export async function replaceRecentBooks(ctx: Context, list: RecentBook[]): Promise<boolean> {
  try {
    const prefs = await getPrefs(ctx);
    const trimmed: RecentBook[] = [];
    for (let i = 0; i < list.length && i < MAX_SHELF; i++) {
      trimmed.push(list[i]);
    }
    await prefs.put(KEY_RECENT, JSON.stringify(trimmed));
    await prefs.flush();
    console.info(`[Progress] Restored ${trimmed.length} recent books from backup`);
    return true;
  } catch (e) {
    console.error('[Progress] replaceRecentBooks failed');
    return false;
  }
}
