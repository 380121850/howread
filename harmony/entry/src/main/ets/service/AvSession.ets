import { avSession } from '@kit.AVSessionKit';
import wantAgent, { WantAgent } from '@ohos.app.ability.wantAgent';
import bundleManager from '@ohos.bundle.bundleManager';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { tlog } from '../model/TestLog';

/**
 * B1: TTS media session (Android MediaSessionCompat + MediaButtonReceiver parity).
 * - The TTS engine lives in the Reader's hidden WebView, so this module only
 *   owns the system session and forwards every command through the existing
 *   AppStorage('ttsCmd') channel that the notification buttons already use.
 * - Media card: title = book title, artist = author or "HowRead TTS".
 * - Commands: play -> resume, pause -> pause, stop -> stop, next/prev -> one
 *   sentence forward/backward (the reader is sentence-granular, unlike the
 *   Android page-granular mapping).
 * - Degrades silently: any create/update failure leaves the ongoing
 *   notification path untouched.
 */
const TAG = 'AvSession';
export const KEY_TTS_CMD = 'ttsCmd';
const SESSION_TAG = 'HowRead-TTS';
const ASSET_ID = 'howread:tts:current';

let session: avSession.AVSession | undefined = undefined;
let creating: Promise<void> | undefined = undefined;
let cachedBundle = '';

function selfBundleName(): string {
  if (cachedBundle.length > 0) {
    return cachedBundle;
  }
  try {
    cachedBundle = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).name;
  } catch (e) {
    hilog.warn(0x0000, TAG, 'bundle resolve failed: %{public}s', String(e));
  }
  return cachedBundle;
}

/** Push a command through the notification channel the Reader already polls. */
function pushCmd(cmd: string): void {
  AppStorage.setOrCreate(KEY_TTS_CMD, cmd + '#' + Date.now().toString());
  tlog('avsession_cmd', cmd);
  hilog.info(0x0000, TAG, 'cmd -> %{public}s', cmd);
}

function launchAgent(): Promise<WantAgent> {
  const info: wantAgent.WantAgentInfo = {
    wants: [{
      bundleName: selfBundleName(),
      abilityName: 'EntryAbility',
      parameters: { tts_cmd: 'open' }
    }],
    operationType: wantAgent.OperationType.START_ABILITY,
    requestCode: 1
  };
  return wantAgent.getWantAgent(info);
}

export function ttsSessionReady(): boolean {
  return session !== undefined;
}

async function createSession(ctx: Context): Promise<void> {
  try {
    const s = await avSession.createAVSession(ctx, SESSION_TAG, 'audio');
    try {
      await s.setLaunchAbility(await launchAgent());
    } catch (e) {
      hilog.warn(0x0000, TAG, 'setLaunchAbility failed: %{public}s', String(e));
    }
    s.on('play', () => pushCmd('resume'));
    s.on('pause', () => pushCmd('pause'));
    s.on('stop', () => pushCmd('stop'));
    s.on('playNext', () => pushCmd('next'));
    s.on('playPrevious', () => pushCmd('prev'));
    await s.activate();
    session = s;
    tlog('avsession_ready', 'tag=' + SESSION_TAG);
    hilog.info(0x0000, TAG, 'session activated');
  } catch (e) {
    /* degrade silently: the ongoing notification keeps working */
    tlog('avsession_fail', String(e).substring(0, 120));
    hilog.warn(0x0000, TAG, 'createAVSession failed: %{public}s', String(e));
    session = undefined;
  }
}

/** Create + activate the session once; safe to call on every panel open. */
export async function initTtsSession(ctx: Context): Promise<void> {
  if (session !== undefined) {
    return;
  }
  if (creating !== undefined) {
    await creating;
    return;
  }
  creating = createSession(ctx);
  try {
    await creating;
  } finally {
    creating = undefined;
  }
}

export async function updateTtsMetadata(title: string, author: string, durationMs: number): Promise<void> {
  if (session === undefined) {
    return;
  }
  try {
    const md: avSession.AVMetadata = {
      assetId: ASSET_ID,
      title: title.length > 0 ? title : 'HowRead',
      artist: author.length > 0 ? author : 'HowRead TTS',
      album: 'TTS'
    };
    if (durationMs > 0) {
      md.duration = durationMs;
    }
    await session.setAVMetadata(md);
  } catch (e) {
    hilog.warn(0x0000, TAG, 'setAVMetadata failed: %{public}s', String(e));
  }
}

/** playing=false + paused=true -> PAUSE; playing=false + paused=false -> STOP. */
export async function updateTtsPlayback(playing: boolean, paused: boolean, elapsedMs: number): Promise<void> {
  if (session === undefined) {
    return;
  }
  try {
    const st: avSession.AVPlaybackState = {
      state: playing ? avSession.PlaybackState.PLAYBACK_STATE_PLAY
        : (paused ? avSession.PlaybackState.PLAYBACK_STATE_PAUSE
          : avSession.PlaybackState.PLAYBACK_STATE_STOP),
      speed: playing ? 1.0 : 0.0,
      position: {
        elapsedTime: elapsedMs > 0 ? Math.round(elapsedMs) : 0,
        updateTime: Date.now()
      }
    };
    await session.setAVPlaybackState(st);
  } catch (e) {
    hilog.warn(0x0000, TAG, 'setAVPlaybackState failed: %{public}s', String(e));
  }
}

/** Destroy on panel close (Android stopMediaSession + release parity). */
export async function destroyTtsSession(): Promise<void> {
  if (session === undefined) {
    return;
  }
  const s = session;
  session = undefined;
  try {
    await s.setAVPlaybackState({ state: avSession.PlaybackState.PLAYBACK_STATE_STOP });
  } catch (e) { /* best effort */ }
  try {
    s.off('play');
    s.off('pause');
    s.off('stop');
    s.off('playNext');
    s.off('playPrevious');
    await s.deactivate();
    await s.destroy();
    hilog.info(0x0000, TAG, 'session destroyed');
  } catch (e) {
    hilog.warn(0x0000, TAG, 'destroy failed: %{public}s', String(e));
  }
}
