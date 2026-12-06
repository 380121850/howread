import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@ohos.base';
import util from '@ohos.util';

/**
 * FIX-5 (2026-12-03 recheck): local secret storage backed by the system
 * Asset Store (hardware-protected, per-app, not readable from preferences
 * files). AI API keys and network-source passwords are kept here; callers
 * persist only an empty placeholder in their JSON/preferences records.
 *
 * If the Asset Store is unavailable (some restricted images) every helper
 * fails soft - securePut() returns false and callers fall back to the old
 * plaintext field, so functionality never regresses.
 */

/** Result of reading one alias: ok distinguishes "absent" from "store failed"
 * so bulk callers never wipe a whole secret map after a transient error. */
export interface SecretRead {
  ok: boolean;
  found: boolean;
  value: string;
}

function strToBytes(s: string): Uint8Array {
  const enc = new util.TextEncoder();
  return enc.encodeInto(s);
}

function bytesToStr(b: Uint8Array): string {
  const dec = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  return dec.decodeToString(b);
}

function aliasQuery(alias: string): asset.AssetMap {
  const m: asset.AssetMap = new Map<asset.Tag, asset.Value>();
  m.set(asset.Tag.ALIAS, strToBytes(alias));
  return m;
}

/** Store (add or update) one secret. false = store unavailable. */
export async function securePut(alias: string, secret: string): Promise<boolean> {
  try {
    const attr: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    attr.set(asset.Tag.ALIAS, strToBytes(alias));
    attr.set(asset.Tag.SECRET, strToBytes(secret));
    attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(attr);
    } catch (e) {
      if ((e as BusinessError).code !== asset.ErrorCode.DUPLICATED) {
        throw new Error('asset add failed: ' + String((e as BusinessError).code));
      }
      /* alias already exists: replace the secret in place */
      const upd: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      upd.set(asset.Tag.SECRET, strToBytes(secret));
      await asset.update(aliasQuery(alias), upd);
    }
    return true;
  } catch (e) {
    console.warn('[SecureStore] put failed: ' + String((e as BusinessError).code));
    return false;
  }
}

/** Read one secret with an explicit "store unavailable" state. */
export async function secureRead(alias: string): Promise<SecretRead> {
  try {
    const q: asset.AssetMap = aliasQuery(alias);
    q.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    const rows: asset.AssetMap[] = await asset.query(q);
    if (rows.length === 0) {
      return { ok: true, found: false, value: '' };
    }
    const v = rows[0].get(asset.Tag.SECRET);
    if (v instanceof Uint8Array) {
      return { ok: true, found: true, value: bytesToStr(v as Uint8Array) };
    }
    return { ok: true, found: false, value: '' };
  } catch (e) {
    /* query() throws NOT_FOUND when the alias does not exist yet - that is
     * the normal first-run case, not a store failure (FIX-5 probe catch). */
    if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) {
      return { ok: true, found: false, value: '' };
    }
    return { ok: false, found: false, value: '' };
  }
}

/** Read one secret; undefined when absent or the store is unavailable. */
export async function secureGet(alias: string): Promise<string | undefined> {
  const r = await secureRead(alias);
  return r.found ? r.value : undefined;
}

/** Remove one secret. Returns false only when the store itself failed
 * (a missing alias still counts as success), so callers can tell "secret
 * gone" from "secret still there" (V-24 review). */
export async function secureDelete(alias: string): Promise<boolean> {
  try {
    await asset.remove(aliasQuery(alias));
    return true;
  } catch (e) {
    if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) {
      return true;
    }
    console.warn('[SecureStore] delete failed: ' + String((e as BusinessError).code));
    return false;
  }
}
