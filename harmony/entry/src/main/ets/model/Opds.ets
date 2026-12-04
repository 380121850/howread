import http from '@ohos.net.http';
import util from '@ohos.util';
import cryptoFramework from '@ohos.security.cryptoFramework';
import { loadProxy, proxyOpt } from './HttpUtil';

/**
 * 0.9.76 P2: OPDS catalog client v2 (Android OPDS.java parity).
 *
 * - Atom parsing with entry metadata (author/content/language/category/id/
 *   updated/cover) and feed-level rel=search / rel=next;
 * - Basic and Digest authentication with a 401 challenge flow;
 * - HTTP failures are typed so the UI can show the right Chinese message.
 *
 * Parsing stays string based (tolerant of slightly malformed feeds, like the
 * previous client) but the tag helpers now understand attributes, CDATA and
 * numeric entities.
 */

export interface OpdsEntry {
  title: string;
  author: string;
  href: string;
  type: string;
  rel: string;
  summary: string;
  content: string;
  language: string;
  category: string;
  updated: string;
  id: string;
  /** cover/thumbnail URL (rel=http://opds-spec.org/image or /thumbnail) */
  imageHref: string;
  /** true = sub-catalog (navigate), false = book acquisition */
  isSub: boolean;
}

export interface OpdsFeed {
  title: string;
  entries: OpdsEntry[];
  /** feed rel=search href template; '' = server search unsupported */
  searchHref: string;
  /** feed rel=next href; '' = no next page */
  nextHref: string;
}

export interface OpdsAuth {
  user: string;
  password: string;
}

export class OpdsAuthRequiredError extends Error {
  url: string = '';
  challenge: string = '';
  /** true = credentials were sent and rejected (UI: 认证失败) */
  failed: boolean = false;
  constructor(url: string, challenge: string, failed: boolean) {
    super('OPDS_AUTH_REQUIRED');
    this.url = url;
    this.challenge = challenge;
    this.failed = failed;
  }
}

export class OpdsHttpError extends Error {
  status: number = 0;
  constructor(status: number) {
    super('OPDS_HTTP_' + status);
    this.status = status;
  }
}

/** Built-in catalog presets (2026-09-19: Project Gutenberg only). */
export const OPDS_PRESETS: OpdsEntry[] = [
  {
    title: 'Project Gutenberg',
    author: '',
    href: 'https://www.gutenberg.org/opds/',
    type: 'application/atom+xml;profile=opds-catalog',
    rel: '',
    summary: '5 万+ 公版电子书（英文为主）',
    content: '',
    language: '',
    category: '',
    updated: '',
    id: '',
    imageHref: '',
    isSub: true
  }
];

const UA: string = 'Mozilla/5.0 (Linux; Android 12; HowRead) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Version/4.0 Chrome/114.0.0.0 Mobile Safari/537.36';

function decodeEntities(text: string): string {
  let s = text;
  s = s.replace(/&#x([0-9a-fA-F]+);/g, (m: string, hex: string): string => {
    try {
      return String.fromCharCode(parseInt(hex, 16));
    } catch (e) {
      return '';
    }
  });
  s = s.replace(/&#(\d+);/g, (m: string, dec: string): string => {
    try {
      return String.fromCharCode(parseInt(dec, 10));
    } catch (e) {
      return '';
    }
  });
  s = s.replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'");
  return s;
}

function stripCdata(text: string): string {
  let s = text.trim();
  if (s.startsWith('<![CDATA[')) {
    s = s.substring(9);
    if (s.endsWith(']]>')) {
      s = s.substring(0, s.length - 3);
    }
  }
  return s;
}

/** Strip markup but keep <br/> as a newline, decode entities/CDATA. */
function cleanHtml(text: string): string {
  let s = stripCdata(text);
  s = s.replace(/<br\s*\/?>/gi, '\n');
  s = s.replace(/<\/(p|div|li)>/gi, '\n');
  s = s.replace(/<[^>]*>/g, '');
  s = decodeEntities(s);
  return s.replace(/\n{3,}/g, '\n\n').trim();
}

/** Extract the text of the first <tag ...>...</tag> block. */
function extractTag(xml: string, tag: string): string {
  const open = new RegExp('<' + tag + '(?:\\s[^>]*)?>', 'i').exec(xml);
  if (open === null) {
    return '';
  }
  const start: number = open.index + open[0].length;
  const close: number = xml.toLowerCase().indexOf('</' + tag.toLowerCase() + '>', start);
  if (close < 0) {
    return '';
  }
  return xml.substring(start, close);
}

function extractAttr(tag: string, name: string): string {
  const m = new RegExp(name + '\\s*=\\s*"([^"]*)"', 'i').exec(tag);
  return m !== null && m[1] !== undefined ? decodeEntities(m[1]) : '';
}

/** Resolve a possibly-relative OPDS link (./ ../ //host /path). */
export function resolveHref(base: string, href: string): string {
  let h: string = href.trim();
  if (h.length === 0) {
    return '';
  }
  if (h.startsWith('http://') || h.startsWith('https://')) {
    return h;
  }
  let origin = '';
  const scheme = base.indexOf('://');
  if (scheme > 0) {
    const slash = base.indexOf('/', scheme + 3);
    origin = slash > 0 ? base.substring(0, slash) : base;
  }
  if (h.startsWith('//')) {
    return (base.startsWith('https://') ? 'https:' : 'http:') + h;
  }
  if (h.startsWith('/')) {
    return origin + h;
  }
  let dir: string = base;
  const q: number = dir.indexOf('?');
  if (q >= 0) {
    dir = dir.substring(0, q);
  }
  const hash: number = dir.indexOf('#');
  if (hash >= 0) {
    dir = dir.substring(0, hash);
  }
  if (!dir.endsWith('/')) {
    dir = dir.substring(0, dir.lastIndexOf('/') + 1);
  }
  while (h.startsWith('../')) {
    h = h.substring(3);
    const up = dir.substring(0, dir.length - 1).lastIndexOf('/');
    if (up > scheme + 2) {
      dir = dir.substring(0, up + 1);
    }
  }
  if (h.startsWith('./')) {
    h = h.substring(2);
  }
  return dir + h;
}

async function md5Hex(text: string): Promise<string> {
  const md = cryptoFramework.createMd('MD5');
  const enc = new util.TextEncoder();
  await md.update({ data: enc.encodeInto(text) });
  const digest = await md.digest();
  let out = '';
  const bytes: Uint8Array = digest.data;
  for (let i = 0; i < bytes.length; i++) {
    const v: number = bytes[i];
    out += (v < 16 ? '0' : '') + v.toString(16);
  }
  return out;
}

function base64(s: string): string {
  const enc = new util.TextEncoder();
  return new util.Base64Helper().encodeToStringSync(enc.encodeInto(s));
}

function randomHex(n: number): string {
  let s = '';
  for (let i = 0; i < n; i++) {
    s += Math.floor(Math.random() * 16).toString(16);
  }
  return s;
}

interface DigestParams {
  realm: string;
  nonce: string;
  qop: string;
  opaque: string;
  algorithm: string;
}

function parseDigestChallenge(challenge: string): DigestParams {
  const out: DigestParams = { realm: '', nonce: '', qop: '', opaque: '', algorithm: 'MD5' };
  const body: string = challenge.replace(/^\s*Digest\s+/i, '');
  const re = /([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|([^,\s]+))/g;
  let m: RegExpExecArray | null = re.exec(body);
  while (m !== null) {
    const key: string = m[1].toLowerCase();
    const val: string = m[2] !== undefined ? m[2] : (m[3] !== undefined ? m[3] : '');
    if (key === 'realm') {
      out.realm = val;
    } else if (key === 'nonce') {
      out.nonce = val;
    } else if (key === 'qop') {
      out.qop = val;
    } else if (key === 'opaque') {
      out.opaque = val;
    } else if (key === 'algorithm') {
      out.algorithm = val.length > 0 ? val : 'MD5';
    }
    m = re.exec(body);
  }
  return out;
}

function isDigestChallenge(challenge: string): boolean {
  return /^\s*Digest\s+/i.test(challenge);
}

/** Build the Authorization header for the challenge (Basic or Digest). */
async function buildAuthorization(challenge: string, method: string,
  uri: string, auth: OpdsAuth): Promise<string> {
  if (!isDigestChallenge(challenge)) {
    return 'Basic ' + base64(auth.user + ':' + auth.password);
  }
  const p: DigestParams = parseDigestChallenge(challenge);
  if (p.nonce.length === 0) {
    return 'Basic ' + base64(auth.user + ':' + auth.password);
  }
  const algo: string = p.algorithm.toUpperCase();
  if (algo !== 'MD5' && algo !== 'MD5-SESS') {
    throw new Error('OPDS_DIGEST_UNSUPPORTED');
  }
  const uriPart: string = stripScheme(uri);
  let ha1: string = await md5Hex(auth.user + ':' + p.realm + ':' + auth.password);
  const cnonce: string = randomHex(16);
  if (algo === 'MD5-SESS') {
    ha1 = await md5Hex(ha1 + ':' + p.nonce + ':' + cnonce);
  }
  const ha2: string = await md5Hex(method + ':' + uriPart);
  const nc: string = '00000001';
  let response: string;
  if (p.qop.length > 0) {
    response = await md5Hex(ha1 + ':' + p.nonce + ':' + nc + ':' + cnonce + ':auth:' + ha2);
  } else {
    response = await md5Hex(ha1 + ':' + p.nonce + ':' + ha2);
  }
  let h: string = 'Digest username="' + auth.user + '", realm="' + p.realm +
    '", nonce="' + p.nonce + '", uri="' + uriPart + '", response="' + response + '"';
  if (p.qop.length > 0) {
    h += ', qop=auth, nc=' + nc + ', cnonce="' + cnonce + '"';
  }
  if (p.opaque.length > 0) {
    h += ', opaque="' + p.opaque + '"';
  }
  if (p.algorithm.length > 0) {
    h += ', algorithm=' + p.algorithm;
  }
  return h;
}

function stripScheme(url: string): string {
  const i: number = url.indexOf('://');
  if (i < 0) {
    return url;
  }
  const slash: number = url.indexOf('/', i + 3);
  return slash >= 0 ? url.substring(slash) : '/';
}

interface RawResponse {
  status: number;
  text: string;
  data: ArrayBuffer;
  headers: Record<string, string>;
}

async function requestOnce(url: string, timeoutMs: number, ctx: Context | undefined,
  authHeader: string, trusted: boolean, accept: string): Promise<RawResponse | null> {
  const req = http.createHttp();
  try {
    const proxy = proxyOpt(await loadProxy(ctx));
    const header: Record<string, string> = {
      'User-Agent': UA,
      'Accept': accept
    };
    if (authHeader.length > 0) {
      header['Authorization'] = authHeader;
    }
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: timeoutMs,
      readTimeout: timeoutMs,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      usingProxy: proxy
    };
    if (trusted) {
      options.remoteValidation = 'skip';
    }
    const resp = await req.request(url, options);
    const data: ArrayBuffer = resp.result as ArrayBuffer;
    const hdrs: Record<string, string> = {};
    try {
      const raw = resp.header as Record<string, Object>;
      const keys: string[] = Object.keys(raw);
      for (let i = 0; i < keys.length; i++) {
        hdrs[keys[i].toLowerCase()] = String(raw[keys[i]]);
      }
    } catch (e) { /* no headers */ }
    let text = '';
    try {
      const dec = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      text = dec.decodeToString(new Uint8Array(data));
    } catch (e) {
      text = '';
    }
    return { status: resp.responseCode, text: text, data: data, headers: hdrs };
  } finally {
    req.destroy();
  }
}

/** 401 challenge from a response header (case-insensitive). */
function challengeOf(resp: RawResponse): string {
  const v = resp.headers['www-authenticate'];
  return typeof v === 'string' ? v : '';
}

async function requestAuth(url: string, timeoutMs: number, ctx: Context | undefined,
  auth: OpdsAuth | undefined, trusted: boolean, accept: string): Promise<RawResponse> {
  const anon = await requestOnce(url, timeoutMs, ctx, '', trusted, accept);
  if (anon === null) {
    throw new Error('OPDS_NETWORK');
  }
  if (anon.status !== 401) {
    return anon;
  }
  if (auth === undefined || auth.user.length === 0) {
    throw new OpdsAuthRequiredError(url, challengeOf(anon), false);
  }
  const header: string = await buildAuthorization(challengeOf(anon), 'GET', url, auth);
  const second = await requestOnce(url, timeoutMs, ctx, header, trusted, accept);
  if (second === null) {
    throw new Error('OPDS_NETWORK');
  }
  if (second.status === 401) {
    throw new OpdsAuthRequiredError(url, challengeOf(second), true);
  }
  return second;
}

function parseFeed(url: string, xml: string): OpdsFeed {
  const feed: OpdsFeed = { title: '', entries: [], searchHref: '', nextHref: '' };
  const firstEntry: number = xml.search(/<entry[\s>]/i);
  const head: string = firstEntry > 0 ? xml.substring(0, firstEntry) : xml;
  feed.title = cleanHtml(extractTag(head, 'title'));
  let lp = 0;
  while (true) {
    const ls = head.indexOf('<link', lp);
    if (ls < 0) {
      break;
    }
    const le = head.indexOf('>', ls);
    if (le < 0) {
      break;
    }
    const tag = head.substring(ls, le + 1);
    lp = le + 1;
    const rel = extractAttr(tag, 'rel').toLowerCase();
    const type = extractAttr(tag, 'type').toLowerCase();
    const href = extractAttr(tag, 'href');
    if (href.length === 0) {
      continue;
    }
    if (rel === 'search' && (type.startsWith('application/atom+xml') || type.length === 0)) {
      feed.searchHref = resolveHref(url, href);
    } else if (rel === 'next') {
      feed.nextHref = resolveHref(url, href);
    }
  }
  const subs: OpdsEntry[] = [];
  const books: OpdsEntry[] = [];
  let pos = 0;
  while (true) {
    const start = xml.search(/<entry[\s>]/i);
    if (start < 0) {
      break;
    }
    const startTagEnd = xml.indexOf('>', start);
    const end = xml.toLowerCase().indexOf('</entry>', startTagEnd);
    if (startTagEnd < 0 || end < 0) {
      break;
    }
    const block = xml.substring(startTagEnd + 1, end);
    pos = end + 8;
    let titleRaw: string = extractTag(block, 'title');
    if (titleRaw.length === 0) {
      const alt = /<dc:title[^>]*>([\s\S]*?)<\/dc:title>/i.exec(block);
      titleRaw = alt !== null ? alt[1] : '';
    }
    const title: string = cleanHtml(titleRaw);
    if (title.length === 0) {
      xml.substring(pos);
      /* advance the scan window past this entry */
      const rest = xml.substring(pos);
      xml = rest;
      continue;
    }
    const authorBlock: string = extractTag(block, 'author');
    let author = cleanHtml(extractTag(authorBlock, 'name'));
    if (author.length === 0) {
      author = cleanHtml(extractTag(block, 'dc:creator'));
    }
    const summary = cleanHtml(extractTag(block, 'summary'));
    const content = cleanHtml(extractTag(block, 'content'));
    const language = cleanHtml(extractTag(block, 'dc:language'));
    const updated = cleanHtml(extractTag(block, 'updated'));
    const id = cleanHtml(extractTag(block, 'id'));
    let category = '';
    const catM = /<category[^>]*label="([^"]*)"/i.exec(block);
    if (catM !== null) {
      category = decodeEntities(catM[1]);
    } else {
      category = cleanHtml(extractTag(block, 'dc:subject'));
    }
    let href = '';
    let type = '';
    let rel = '';
    let imageHref = '';
    let sub = false;
    let lp2 = 0;
    while (true) {
      const ls = block.indexOf('<link', lp2);
      if (ls < 0) {
        break;
      }
      const le = block.indexOf('>', ls);
      if (le < 0) {
        break;
      }
      const tag = block.substring(ls, le + 1);
      lp2 = le + 1;
      const h = extractAttr(tag, 'href');
      const t = extractAttr(tag, 'type');
      const r = extractAttr(tag, 'rel');
      const rl = r.toLowerCase();
      if (h.length === 0) {
        continue;
      }
      if (rl.indexOf('http://opds-spec.org/image') >= 0) {
        imageHref = resolveHref(url, h);
        continue;
      }
      if (rl.indexOf('subsection') >= 0) {
        sub = true;
        href = h;
        type = t;
        rel = r;
      } else if (rl.indexOf('acquisition') >= 0 && (href.length === 0 || !sub)) {
        href = h;
        type = t;
        rel = r;
      } else if (href.length === 0) {
        href = h;
        type = t;
        rel = r;
      }
    }
    if (href.length === 0) {
      const rest2 = xml.substring(pos);
      xml = rest2;
      continue;
    }
    const entry: OpdsEntry = {
      title: title, author: author, href: resolveHref(url, href), type: type,
      rel: rel, summary: summary.length > 0 ? summary : content, content: content,
      language: language, category: category, updated: updated, id: id,
      imageHref: imageHref, isSub: sub
    };
    if (sub) {
      subs.push(entry);
    } else {
      books.push(entry);
    }
    xml = xml.substring(pos);
    pos = 0;
  }
  feed.entries = subs.concat(books);
  return feed;
}

/** Fetch + parse one OPDS feed; throws OpdsAuthRequiredError / OpdsHttpError. */
export async function fetchOpdsFeed(url: string, timeoutMs: number, ctx?: Context,
  auth?: OpdsAuth, trusted: boolean = false): Promise<OpdsFeed> {
  const resp = await requestAuth(url, timeoutMs, ctx, auth, trusted,
    'application/atom+xml, application/xml, text/xml, */*');
  if (resp.status !== 200) {
    throw new OpdsHttpError(resp.status);
  }
  const feed: OpdsFeed = parseFeed(url, resp.text);
  console.info(`[Opds] ${url}: ${feed.entries.length} entries search='${feed.searchHref}' next='${feed.nextHref}'`);
  return feed;
}

/** Thin compatibility wrapper: entries only ('' feed on HTTP failure). */
export async function fetchOpds(url: string, timeoutMs: number, ctx?: Context): Promise<OpdsEntry[]> {
  try {
    const feed = await fetchOpdsFeed(url, timeoutMs, ctx);
    return feed.entries;
  } catch (e) {
    console.warn('[Opds] fetch failed: ' + url);
    return [];
  }
}

export interface OpdsDownloadResult {
  status: number;
  data: ArrayBuffer;
  /** Content-Disposition header value ('' when absent) */
  disposition: string;
  contentType: string;
}

/** Download an acquisition file with the same auth flow (401 -> retry). */
export async function fetchOpdsFile(url: string, timeoutMs: number, ctx?: Context,
  auth?: OpdsAuth, trusted: boolean = false): Promise<OpdsDownloadResult> {
  const resp = await requestAuth(url, timeoutMs, ctx, auth, trusted, '*/*');
  return {
    status: resp.status,
    data: resp.data,
    disposition: resp.headers['content-disposition'] !== undefined
      ? resp.headers['content-disposition'] : '',
    contentType: resp.headers['content-type'] !== undefined
      ? resp.headers['content-type'] : ''
  };
}
