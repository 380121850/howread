import http from '@ohos.net.http';
import fs from '@ohos.file.fs';
import util from '@ohos.util';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * B2: WebDAV write operations for the remote browser.
 *
 * Sync.ets keeps its own davExec (fixed headers, sync-only semantics) and is
 * NOT reused here: MOVE needs a Destination header plus Overwrite control,
 * which davExec cannot send. This client accepts arbitrary methods and
 * headers; the custom-verb trick mirrors davExec (Record + JSON round-trip,
 * because ArkTS forbids `as unknown as` and the RequestMethod enum has no
 * MOVE/MKCOL members). PUT has a real enum member, so uploads build the
 * options object directly and keep the ArrayBuffer body intact (N-01).
 */
const TAG = 'DavWrite';

export interface DavAuth {
  /** server root, e.g. http://host:8765/ */
  url: string;
  user: string;
  password: string;
}

export interface DavResult {
  code: number;      /* -1 = transport failure */
  body: string;
}

export interface DavUploadOutcome {
  code: number;
  size: number;
}

const MAX_UPLOAD_BYTES = 100 * 1024 * 1024;

function toBytes(s: string): number[] {
  const out: number[] = [];
  for (let i = 0; i < s.length; i++) {
    out.push(s.charCodeAt(i) & 0xff);
  }
  return out;
}

function authHeader(a: DavAuth): string {
  if (a.user.length === 0) {
    return '';
  }
  return 'Basic ' + new util.Base64Helper().encodeToStringSync(
    new Uint8Array(toBytes(a.user + ':' + a.password)));
}

/** Generic request with optional custom headers (Destination/Overwrite/Depth). */
export async function davRequest(a: DavAuth, method: string, url: string,
  body?: string | ArrayBuffer, extra?: Record<string, string>,
  onSend?: (sent: number, total: number) => void): Promise<DavResult> {
  const client = http.createHttp();
  try {
    const header: Record<string, string> = {};
    const auth: string = authHeader(a);
    if (auth.length > 0) {
      header['Authorization'] = auth;
    }
    if (extra !== undefined) {
      const keys: string[] = Object.keys(extra);
      for (let i = 0; i < keys.length; i++) {
        header[keys[i]] = extra[keys[i]];
      }
    }
    if (method === 'PROPFIND' && header['Depth'] === undefined) {
      header['Depth'] = '1';
    }
    const rec: Record<string, Object> = {
      'method': method,
      'header': header,
      'connectTimeout': 10000,
      'readTimeout': 60000
    };
    if (body !== undefined) {
      rec['extraData'] = body;
    }
    if (onSend !== undefined) {
      client.on('dataSendProgress', (info: http.DataSendProgressInfo) => {
        onSend(info.sendSize, info.totalSize);
      });
    }
    const opts = JSON.parse(JSON.stringify(rec)) as http.HttpRequestOptions;
    const resp = await client.request(url, opts);
    let text = '';
    try {
      text = String(resp.result);
    } catch (e) {
      text = '';
    }
    const out: DavResult = { code: resp.responseCode, body: text };
    return out;
  } catch (e) {
    hilog.warn(0x0000, TAG, method + ' fail: %{public}s', String(e));
    const bad: DavResult = { code: -1, body: String(e) };
    return bad;
  } finally {
    client.destroy();
  }
}

/** MKCOL. 201 created; 301/405 = already exists; 409 = parent missing. */
export async function davMkdir(a: DavAuth, dirUrl: string, name: string): Promise<number> {
  const r = await davRequest(a, 'MKCOL', dirUrl + encodeURIComponent(name));
  return r.code;
}

/** MOVE (rename). 201/204 ok; 412 target exists; 409 parent missing. */
export async function davMove(a: DavAuth, srcUrl: string, dstUrl: string): Promise<number> {
  const extra: Record<string, string> = { 'Destination': dstUrl, 'Overwrite': 'F' };
  const r = await davRequest(a, 'MOVE', srcUrl, undefined, extra);
  return r.code;
}

/** DELETE. 200/204 ok; 404 already gone (idempotent). */
export async function davRemove(a: DavAuth, url: string): Promise<number> {
  const r = await davRequest(a, 'DELETE', url);
  return r.code;
}

/** PUT a local sandbox file (<=100MB). Progress via dataSendProgress.
 * N-01 (2026-12-06 review): this request must NOT go through the Record +
 * JSON round-trip used for custom methods - serializing an ArrayBuffer
 * yields `{}`, so the bytes never reached client.request() and the server
 * stored a 2-byte object while the UI reported success. RequestMethod.PUT
 * is a real enum member: build the options object directly. */
export async function davPutFile(a: DavAuth, url: string, localPath: string,
  onProgress?: (pct: number) => void): Promise<DavUploadOutcome> {
  const st = fs.statSync(localPath);
  if (st.size > MAX_UPLOAD_BYTES) {
    const tooBig: DavUploadOutcome = { code: 413, size: st.size };
    return tooBig;
  }
  const f = fs.openSync(localPath, fs.OpenMode.READ_ONLY);
  let buf: ArrayBuffer;
  let read: number = 0;
  try {
    buf = new ArrayBuffer(st.size);
    while (read < st.size) {
      const n: number = fs.readSync(f.fd, buf, { offset: read, length: st.size - read });
      if (n <= 0) {
        break;
      }
      read += n;
    }
  } finally {
    fs.closeSync(f);
  }
  if (read !== st.size) {
    hilog.warn(0x0000, TAG, 'PUT local read short: %{public}d/%{public}d', read, st.size);
    const badRead: DavUploadOutcome = { code: -1, size: st.size };
    return badRead;
  }
  const client = http.createHttp();
  try {
    const header: Record<string, string> = { 'Content-Type': 'application/octet-stream' };
    const auth: string = authHeader(a);
    if (auth.length > 0) {
      header['Authorization'] = auth;
    }
    if (onProgress !== undefined) {
      client.on('dataSendProgress', (info: http.DataSendProgressInfo) => {
        if (info.totalSize > 0) {
          onProgress(Math.min(99, Math.round(info.sendSize * 100 / info.totalSize)));
        }
      });
    }
    const opts: http.HttpRequestOptions = {
      method: http.RequestMethod.PUT,
      header: header,
      extraData: buf,
      connectTimeout: 10000,
      readTimeout: 60000
    };
    const resp = await client.request(url, opts);
    if (onProgress !== undefined && resp.responseCode >= 200 && resp.responseCode < 300) {
      onProgress(100);
    }
    const out: DavUploadOutcome = { code: resp.responseCode, size: st.size };
    return out;
  } catch (e) {
    hilog.warn(0x0000, TAG, 'PUT fail: %{public}s', String(e));
    const bad: DavUploadOutcome = { code: -1, size: st.size };
    return bad;
  } finally {
    client.destroy();
  }
}

/**
 * A3-P0: code -> app.string key. The UI resolves it through
 * localizedStringByName (runtime key names cannot be $r() literals).
 */
export function davErrorCodeKey(code: number): string {
  if (code === -1) {
    return 'dav_err_net';
  }
  if (code === 401) {
    return 'dav_err_401';
  }
  if (code === 403) {
    return 'dav_err_403';
  }
  if (code === 404) {
    return 'dav_err_404';
  }
  if (code === 405) {
    return 'dav_err_405';
  }
  if (code === 409) {
    return 'dav_err_409';
  }
  if (code === 412) {
    return 'dav_err_412';
  }
  if (code === 413) {
    return 'dav_err_413';
  }
  if (code === 423) {
    return 'dav_err_423';
  }
  if (code === 507) {
    return 'dav_err_507';
  }
  return 'dav_err_other';
}
