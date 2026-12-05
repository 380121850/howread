import media from '@ohos.multimedia.media';
import fs from '@ohos.file.fs';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * C1: AVPlayer wrapper for audiobooks.
 *
 * The file is passed as an FD source (sandbox paths are not reliably accepted
 * as file:// URLs); the fd stays open for the player's lifetime. State and
 * time callbacks are plain function fields so the Index page can drive the UI
 * without a state-management framework.
 */
const TAG = 'AudioPlayer';

export class AudioPlayer {
  private player: media.AVPlayer | undefined = undefined;
  private state: string = '';
  private durationMs: number = 0;
  private fdFile: fs.File | undefined = undefined;
  private startAt: number = 0;
  private opened: boolean = false;
  private pendingPlay: boolean = false;   /* D7: play only after the restore seek lands */

  onState: (state: string) => void = (_s: string): void => {};
  onTime: (ms: number, dur: number) => void = (_m: number, _d: number): void => {};
  onEnd: () => void = (): void => {};

  isOpen(): boolean {
    return this.player !== undefined && this.opened;
  }

  getState(): string {
    return this.state;
  }

  getDuration(): number {
    return this.durationMs;
  }

  async open(path: string, startMs: number): Promise<boolean> {
    await this.close();
    try {
      const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const st: fs.Stat = fs.statSync(f.fd);
      this.fdFile = f;
      this.startAt = startMs > 0 ? startMs : 0;
      const p: media.AVPlayer = await media.createAVPlayer();
      this.player = p;
      p.on('stateChange', (state: string, _reason: media.StateChangeReason) => {
        this.state = state;
        this.onState(state);
        this.handleState(p, state);
      });
      p.on('timeUpdate', (t: number) => {
        this.onTime(t, p.duration > 0 ? p.duration : this.durationMs);
      });
      p.on('error', (err: Error) => {
        hilog.warn(0x0000, TAG, 'player error: %{public}s', err.message);
        this.state = 'error';
        this.onState('error');
      });
      /* D7: a restore-seek must complete before playback starts */
      p.on('seekDone', () => {
        if (this.pendingPlay) {
          this.pendingPlay = false;
          p.play();
        }
      });
      p.fdSrc = { fd: f.fd, offset: 0, length: st.size };
      return true;
    } catch (e) {
      hilog.warn(0x0000, TAG, 'open failed: %{public}s', String(e));
      await this.close();
      return false;
    }
  }

  private handleState(p: media.AVPlayer, state: string): void {
    if (state === 'initialized') {
      p.prepare().catch((e: Error) => {
        hilog.warn(0x0000, TAG, 'prepare failed: %{public}s', e.message);
      });
    } else if (state === 'prepared') {
      this.durationMs = p.duration > 0 ? p.duration : 0;
      this.opened = true;
      if (this.startAt > 0) {
        /* D7: wait for seekDone before playing so the book really resumes
         * from the saved position instead of racing the seek */
        this.pendingPlay = true;
        try {
          p.seek(this.startAt);
        } catch (e) {
          this.pendingPlay = false;
          hilog.warn(0x0000, TAG, 'seek failed: %{public}s', String(e));
          p.play();
        }
        this.startAt = 0;
      } else {
        p.play();
      }
    } else if (state === 'completed') {
      this.onEnd();
    }
  }

  async play(): Promise<void> {
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      if (this.state === 'completed' || this.state === 'paused') {
        await p.play();
      }
    } catch (e) {
      hilog.warn(0x0000, TAG, 'play failed: %{public}s', String(e));
    }
  }

  async pause(): Promise<void> {
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      if (this.state === 'playing') {
        await p.pause();
      }
    } catch (e) {
      hilog.warn(0x0000, TAG, 'pause failed: %{public}s', String(e));
    }
  }

  async seek(ms: number, thenPlay: boolean = false): Promise<void> {
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      p.seek(Math.max(0, Math.round(ms)));
      if (thenPlay) {
        p.play();
      }
    } catch (e) {
      hilog.warn(0x0000, TAG, 'seek failed: %{public}s', String(e));
    }
  }

  /** 0.5..3.0 continuous rate (setPlaybackRate is API 20; setSpeed only has presets). */
  async setSpeed(x: number): Promise<void> {
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      p.setPlaybackRate(Math.min(4, Math.max(0.125, x)));
    } catch (e) {
      /* D10: fall back to the NEAREST preset — dropping to 1.0x would make
       * the UI rate label lie about what is actually playing */
      const vals: number[] = [0.75, 1.0, 1.25, 1.75, 2.0];
      const presets: media.PlaybackSpeed[] = [media.PlaybackSpeed.SPEED_FORWARD_0_75_X,
        media.PlaybackSpeed.SPEED_FORWARD_1_00_X, media.PlaybackSpeed.SPEED_FORWARD_1_25_X,
        media.PlaybackSpeed.SPEED_FORWARD_1_75_X, media.PlaybackSpeed.SPEED_FORWARD_2_00_X];
      let bi: number = 1;
      let bd: number = 1e9;
      for (let i = 0; i < vals.length; i++) {
        const d: number = Math.abs(vals[i] - x);
        if (d < bd) {
          bd = d;
          bi = i;
        }
      }
      try {
        p.setSpeed(presets[bi]);
      } catch (e2) { /* ignore */ }
    }
  }

  async close(): Promise<void> {
    const p = this.player;
    this.player = undefined;
    this.opened = false;
    this.state = '';
    this.durationMs = 0;
    this.pendingPlay = false;
    if (p !== undefined) {
      try {
        await p.release();
      } catch (e) { /* ignore */ }
    }
    const f = this.fdFile;
    this.fdFile = undefined;
    if (f !== undefined) {
      try {
        fs.closeSync(f);
      } catch (e) { /* ignore */ }
    }
  }
}
