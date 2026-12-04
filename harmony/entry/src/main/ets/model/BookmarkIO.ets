import { Bookmark } from './Bookmarks';

/**
 * B5: bookmark JSON import/export (AppBookmark-compatible payload).
 *
 * Rows: { path, text?, p?, pg?, pgs?, t? } where pg is the 0-based page,
 * p the 0..1 position ratio and t the creation epoch-ms. Android's own
 * "import JSON" is a commented-out stub (ExtUtils.java:1322-1327), so this
 * implementation is a functional superset.
 */

export interface BookmarkJsonRow {
  path: string;
  text?: string;
  p?: number;
  pg?: number;
  pgs?: number;
  t?: number;
}

export interface BookmarkImportResult {
  list: Bookmark[];
  added: number;
  skipped: number;
  invalid: number;
}

function num(v: ESObject, def: number): number {
  return typeof v === 'number' && !isNaN(v) ? v as number : def;
}

function str(v: ESObject, def: string): string {
  return typeof v === 'string' ? v as string : def;
}

/** Parse an AppBookmark-style JSON array. Throws on malformed JSON. */
export function parseBookmarkJson(text: string): Bookmark[] {
  const raw: ESObject = JSON.parse(text) as ESObject;
  const out: Bookmark[] = [];
  if (!Array.isArray(raw)) {
    return out;
  }
  const arr: ESObject[] = raw as ESObject[];
  for (let i = 0; i < arr.length; i++) {
    const r: ESObject = arr[i];
    if (r === null || r === undefined) {
      continue;
    }
    const path: string = str(r.path, '');
    if (path.length === 0) {
      continue;
    }
    const pgs: number = Math.round(num(r.pgs, -1));
    let page: number = Math.round(num(r.pg, -1));
    if (page < 0) {
      const ratio: number = num(r.p, -1);
      if (ratio >= 0 && pgs > 0) {
        page = Math.round(ratio * pgs);
      }
    }
    if (page < 0) {
      page = 0;
    }
    const t: number = num(r.t, 0);
    const date: string = t > 0 ? new Date(t).toISOString() : new Date().toISOString();
    const bm: Bookmark = {
      path: path,
      page: page,
      label: str(r.text, ''),
      date: date,
      pgs: pgs
    };
    out.push(bm);
  }
  return out;
}

/** Serialize bookmarks into the AppBookmark-compatible shape. */
export function buildBookmarkJson(rows: Bookmark[]): string {
  const out: BookmarkJsonRow[] = [];
  for (let i = 0; i < rows.length; i++) {
    const b: Bookmark = rows[i];
    const pgs: number = b.pgs > 0 ? b.pgs : 0;
    const ratio: number = pgs > 0 ? Math.min(1, Math.max(0, b.page / pgs)) : 0;
    const t: number = Date.parse(b.date);
    const r: BookmarkJsonRow = {
      path: b.path,
      text: b.label,
      p: Math.round(ratio * 10000) / 10000,
      pg: b.page,
      pgs: pgs,
      t: t > 0 ? t : 0
    };
    out.push(r);
  }
  return JSON.stringify(out);
}

/** Merge imported rows into the current list (dedupe by path+page). */
export function mergeBookmarks(current: Bookmark[], incoming: Bookmark[],
  pathExists: (p: string) => boolean): BookmarkImportResult {
  const list: Bookmark[] = current.slice();
  const seen: string[] = [];
  for (let i = 0; i < list.length; i++) {
    seen.push(list[i].path + '#' + list[i].page);
  }
  let added: number = 0;
  let skipped: number = 0;
  let invalid: number = 0;
  for (let j = 0; j < incoming.length; j++) {
    const b: Bookmark = incoming[j];
    const key: string = b.path + '#' + b.page;
    if (b.path.length === 0 || b.page < 0) {
      invalid++;
      continue;
    }
    if (seen.indexOf(key) >= 0) {
      skipped++;
      continue;
    }
    if (!pathExists(b.path)) {
      skipped++;
      continue;
    }
    seen.push(key);
    list.push(b);
    added++;
  }
  const res: BookmarkImportResult = { list: list, added: added, skipped: skipped, invalid: invalid };
  return res;
}
