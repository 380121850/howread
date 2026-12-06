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
  /* D5: AI-note + chapter-anchor fields round-trip (B5 acceptance §5.4) */
  isAiNote?: boolean;
  aiAnswer?: string;
  sec?: number;
  sr?: number;
  st?: string;
}

export interface BookmarkImportResult {
  list: Bookmark[];
  added: number;
  skipped: number;
  invalid: number;
}

function num(v: ESObject, def: number): number {
  /* N-06: JSON `1e999` parses to Infinity; reject non-finite values so a
   * malformed import cannot create an Infinity page index. */
  return typeof v === 'number' && Number.isFinite(v as number) ? v as number : def;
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
    /* D6: no locator at all -> keep page = -1; mergeBookmarks counts the
     * row as invalid instead of silently pinning it to the first page */
    const t: number = num(r.t, 0);
    const date: string = t > 0 ? new Date(t).toISOString() : new Date().toISOString();
    const bm: Bookmark = {
      path: path,
      page: page,
      label: str(r.text, ''),
      date: date,
      pgs: pgs
    };
    /* D5: AI-note and chapter-anchor fields round-trip when present */
    if (r.isAiNote === true) {
      bm.isAiNote = true;
    }
    const answer: string = str(r.aiAnswer, '');
    if (answer.length > 0) {
      bm.aiAnswer = answer;
    }
    const sec: number = num(r.sec, -1);
    if (sec >= 0) {
      bm.sec = sec;
    }
    const sr: number = num(r.sr, -1);
    if (sr >= 0) {
      bm.sr = sr;
    }
    const stTxt: string = str(r.st, '');
    if (stTxt.length > 0) {
      bm.st = stTxt;
    }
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
    /* D5: keep AI-note and chapter-anchor fields in the export */
    if (b.isAiNote === true) {
      r.isAiNote = true;
    }
    if (b.aiAnswer !== undefined && b.aiAnswer.length > 0) {
      r.aiAnswer = b.aiAnswer;
    }
    if (b.sec !== undefined) {
      r.sec = b.sec;
    }
    if (b.sr !== undefined) {
      r.sr = b.sr;
    }
    if (b.st !== undefined && b.st.length > 0) {
      r.st = b.st;
    }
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
