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
/* C1: a second session for the audiobook player (separate command key so the
 * two players never consume each other's media-button presses). */
export const KEY_AUDIO_CMD = 'audioCmd';
const AUDIO_TAG = 'HowRead-Audio';
const AUDIO_ASSET_ID = 'howread:audio:current';

let audioSession: avSession.AVSession | undefined = undefined;
let audioCreating: Promise<void> | undefined = undefined;

function pushAudioCmd(cmd: string): void {
  AppStorage.setOrCreate(KEY_AUDIO_CMD, cmd + '#' + Date.now().toString());
  tlog('avsession_audio_cmd', cmd);
  hilog.info(0x0000, TAG, 'audio cmd -> %{public}s', cmd);
}

function launchAgentAudio(): Promise<WantAgent> {
  const info: wantAgent.WantAgentInfo = {
    wants: [{
      bundleName: selfBundleName(),
      abilityName: 'EntryAbility',
      parameters: { audio_cmd: 'open' }
    }],
    operationType: wantAgent.OperationType.START_ABILITY,
    requestCode: 2
  };
  return wantAgent.getWantAgent(info);
}

export function audioSessionReady(): boolean {
  return audioSession !== undefined;
}

async function createAudioSession(ctx: Context): Promise<void> {
  try {
    const s = await avSession.createAVSession(ctx, AUDIO_TAG, 'audio');
    try {
      await s.setLaunchAbility(await launchAgentAudio());
    } catch (e) {
      hilog.warn(0x0000, TAG, 'audio setLaunchAbility failed: %{public}s', String(e));
    }
    s.on('play', () => pushAudioCmd('play'));
    s.on('pause', () => pushAudioCmd('pause'));
    s.on('stop', () => pushAudioCmd('stop'));
    s.on('playNext', () => pushAudioCmd('next'));
    s.on('playPrevious', () => pushAudioCmd('prev'));
    await s.activate();
    audioSession = s;
    tlog('avsession_audio_ready', 'tag=' + AUDIO_TAG);
  } catch (e) {
    tlog('avsession_audio_fail', String(e).substring(0, 120));
    audioSession = undefined;
  }
}

export async function initAudioSession(ctx: Context): Promise<void> {
  if (audioSession !== undefined) {
    return;
  }
  if (audioCreating !== undefined) {
    await audioCreating;
    return;
  }
  audioCreating = createAudioSession(ctx);
  try {
    await audioCreating;
  } finally {
    audioCreating = undefined;
  }
}

export async function updateAudioMetadata(title: string, artist: string, durationMs: number): Promise<void> {
  if (audioSession === undefined) {
    return;
  }
  try {
    const md: avSession.AVMetadata = {
      assetId: AUDIO_ASSET_ID,
      title: title.length > 0 ? title : 'HowRead',
      artist: artist.length > 0 ? artist : 'HowRead Audio',
      album: 'Audio'
    };
    if (durationMs > 0) {
      md.duration = durationMs;
    }
    await audioSession.setAVMetadata(md);
  } catch (e) {
    hilog.warn(0x0000, TAG, 'audio setAVMetadata failed: %{public}s', String(e));
  }
}

export async function updateAudioPlayback(playing: boolean, paused: boolean, elapsedMs: number): Promise<void> {
  if (audioSession === undefined) {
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
    await audioSession.setAVPlaybackState(st);
  } catch (e) {
    hilog.warn(0x0000, TAG, 'audio setAVPlaybackState failed: %{public}s', String(e));
  }
}

export async function destroyAudioSession(): Promise<void> {
  if (audioSession === undefined) {
    return;
  }
  const s = audioSession;
  audioSession = undefined;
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
  } catch (e) {
    hilog.warn(0x0000, TAG, 'audio destroy failed: %{public}s', String(e));
  }
}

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
