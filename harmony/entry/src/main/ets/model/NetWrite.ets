import fs from '@ohos.file.fs';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  smbMkdirAsync, smbUnlinkAsync, smbRenameAsync, smbWriteAsync,
  sftpMkdirAsync, sftpRemoveAsync, sftpRenameAsync, sftpWriteAsync
} from 'libmupdf_napi.so';

/**
 * B1: SMB/SFTP write operations.
 *
 * The native side exposes one-shot async jobs (connect, act, disconnect) that
 * reuse the read path's SmbConnect / SftpConnectAndAuth helpers; failures are
 * rejected as "SMB_AUTH|SMB_ERROR|SFTP_AUTH|SFTP_ERROR: detail". This module
 * maps them onto the same numeric code space DavWrite uses so the UI can
 * reuse dav_err_* strings.
 */
const TAG = 'NetWrite';
const MAX_UPLOAD_BYTES = 100 * 1024 * 1024;

export interface SmbTarget {
  server: string;
  share: string;
  user: string;
  domain: string;
  password: string;
}

export interface SftpTarget {
  host: string;
  port: number;
  user: string;
  password: string;
  keyPath: string;
  keyPass: string;
  trustAll: boolean;
  fingerprint: string;
}

export interface NetOutcome {
  /** HTTP-like code: 0 ok, 401 auth, 403 denied, 404 missing, 412 exists, 507 full, -1 other */
  code: number;
  /** raw native message (for logs / detail lines) */
  err: string;
}

function ok(): NetOutcome {
  const r: NetOutcome = { code: 0, err: '' };
  return r;
}

function mapErr(e: ESObject): NetOutcome {
  let msg: string = '';
  try {
    msg = e instanceof Error ? e.message : String(e);
  } catch (e2) {
    msg = '';
  }
  let code: number = -1;
  const up: string = msg.toUpperCase();
  /* D4: check the permission family FIRST — the native layer prefixes
   * permission failures with "SMB_AUTH", so an AUTH match would swallow
   * ACCESS_DENIED and misreport a rights problem as "wrong password" */
  if (up.indexOf('ACCESS_DENIED') >= 0 || up.indexOf('ACCESS DENIED') >= 0
    || up.indexOf('PERMISSION') >= 0 || up.indexOf('DENIED') >= 0
    || up.indexOf('EACCES') >= 0) {
    code = 403;
  } else if (up.indexOf('AUTH') >= 0 || up.indexOf('LOGON') >= 0) {
    code = 401;
  } else if (up.indexOf('COLLISION') >= 0 || up.indexOf('ALREADY_EXISTS') >= 0
    || up.indexOf('EEXIST') >= 0 || up.indexOf('EXISTS') >= 0) {
    /* D4: libsmb2 reports a name clash as STATUS_OBJECT_NAME_COLLISION */
    code = 412;
  } else if (up.indexOf('ENOENT') >= 0 || up.indexOf('NOT FOUND') >= 0
    || up.indexOf('NO_SUCH') >= 0 || up.indexOf('NO SUCH') >= 0) {
    code = 404;
  } else if (up.indexOf('ENOSPC') >= 0 || up.indexOf('NO SPACE') >= 0) {
    code = 507;
  }
  hilog.warn(0x0000, TAG, 'op failed: %{public}s', msg);
  const r: NetOutcome = { code: code, err: msg };
  return r;
}

/** Skip the share's protocol prefix quirks: SMB paths are relative + '/'-rooted. */
function smbRel(path: string): string {
  let p: string = path;
  while (p.length > 1 && p.charAt(0) === '/') {
    p = p.substring(1);
  }
  return p;
}

export async function smbMkdir(t: SmbTarget, path: string): Promise<NetOutcome> {
  try {
    await smbMkdirAsync(t.server, t.share, smbRel(path), t.user, t.domain, t.password);
    return ok();
  } catch (e) {
    return mapErr(e);
  }
}

export async function smbRemove(t: SmbTarget, path: string): Promise<NetOutcome> {
  try {
    await smbUnlinkAsync(t.server, t.share, smbRel(path), t.user, t.domain, t.password);
    return ok();
  } catch (e) {
    return mapErr(e);
  }
}

export async function smbRename(t: SmbTarget, from: string, to: string): Promise<NetOutcome> {
  try {
    await smbRenameAsync(t.server, t.share, smbRel(from), smbRel(to), t.user, t.domain, t.password);
    return ok();
  } catch (e) {
    return mapErr(e);
  }
}

export async function sftpMkdir(t: SftpTarget, path: string): Promise<NetOutcome> {
  try {
    await sftpMkdirAsync(t.host, t.port, t.user, t.password, t.keyPath, t.keyPass,
      t.trustAll, t.fingerprint, path);
    return ok();
  } catch (e) {
    return mapErr(e);
  }
}

export async function sftpRemove(t: SftpTarget, path: string, isDir: boolean): Promise<NetOutcome> {
  try {
    await sftpRemoveAsync(t.host, t.port, t.user, t.password, t.keyPath, t.keyPass,
      t.trustAll, t.fingerprint, path, isDir);
    return ok();
  } catch (e) {
    return mapErr(e);
  }
}

export async function sftpRename(t: SftpTarget, from: string, to: string): Promise<NetOutcome> {
  try {
    await sftpRenameAsync(t.host, t.port, t.user, t.password, t.keyPath, t.keyPass,
      t.trustAll, t.fingerprint, from, to);
    return ok();
  } catch (e) {
    return mapErr(e);
  }
}

function readWhole(path: string): ArrayBuffer {
  const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
  try {
    const st: fs.Stat = fs.statSync(f.fd);
    const buf: ArrayBuffer = new ArrayBuffer(st.size);
    if (st.size > 0) {
      fs.readSync(f.fd, buf);
    }
    return buf;
  } finally {
    fs.closeSync(f);
  }
}

export async function smbPutFile(t: SmbTarget, path: string, localPath: string,
  onProgress?: (pct: number) => void): Promise<NetOutcome> {
  try {
    const st: fs.Stat = fs.statSync(localPath);
    if (st.size > MAX_UPLOAD_BYTES) {
      const big: NetOutcome = { code: 413, err: 'file too large' };
      return big;
    }
    if (onProgress !== undefined) {
      onProgress(0);
    }
    const data: ArrayBuffer = readWhole(localPath);
    await smbWriteAsync(t.server, t.share, smbRel(path), t.user, t.domain, t.password, data);
    if (onProgress !== undefined) {
      onProgress(100);
    }
    return ok();
  } catch (e) {
    return mapErr(e);
  }
}

export async function sftpPutFile(t: SftpTarget, path: string, localPath: string,
  onProgress?: (pct: number) => void): Promise<NetOutcome> {
  try {
    const st: fs.Stat = fs.statSync(localPath);
    if (st.size > MAX_UPLOAD_BYTES) {
      const big: NetOutcome = { code: 413, err: 'file too large' };
      return big;
    }
    if (onProgress !== undefined) {
      onProgress(0);
    }
    const data: ArrayBuffer = readWhole(localPath);
    await sftpWriteAsync(t.host, t.port, t.user, t.password, t.keyPath, t.keyPass,
      t.trustAll, t.fingerprint, path, data);
    if (onProgress !== undefined) {
      onProgress(100);
    }
    return ok();
  } catch (e) {
    return mapErr(e);
  }
}

/** code -> app.string key (shares the WebDAV error vocabulary). */
export function netErrKey(code: number): string {
  if (code === 0) {
    return '';
  }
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
