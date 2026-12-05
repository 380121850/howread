import router from '@ohos.router';
import picker from '@ohos.file.picker';
import fs from '@ohos.file.fs';
import promptAction from '@ohos.promptAction';
import { tlog } from '../model/TestLog';
import { AudioBook, loadAudioBooks, upsertAudioBook, updateAudioProgress, removeAudioBook,
  importAudioUri, audioExtOk, fmtAudioTime } from '../model/AudioBooks';
import { AudioPlayer } from '../model/AudioPlayer';
import { localizedString } from '../model/Lang';
import { initAudioSession, updateAudioMetadata, updateAudioPlayback, destroyAudioSession } from '../service/AvSession';
import { startTtsBackgroundTask, stopTtsBackgroundTask } from '../service/TtsService';

/**
 * C1: audiobook library + player page.
 * Entry: drawer "有声书". Playback uses AVPlayer (fd source), persists the
 * position per book, keeps a continuous AUDIO_PLAYBACK task while playing and
 * mirrors state to the HowRead-Audio AVSession (media card / headset keys).
 */
const AUDIO_CMD_KEY = 'audioCmd';
const SPEEDS: number[] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0];
const SLEEPS: number[] = [0, 5, 15, 30, 60, 120];

@Entry
@Component
struct AudioPlayerPage {
  @State books: AudioBook[] = [];
  @State currentPath: string = '';
  @State currentTitle: string = '';
  @State playing: boolean = false;
  @State positionMs: number = 0;
  @State durationMs: number = 0;
  @State speedIdx: number = 2;
  @State sleepMin: number = 0;
  @State sleepLeft: number = 0;
  @State status: string = '';
  @State busy: boolean = false;

  private player: AudioPlayer = new AudioPlayer();
  private cmdTimer: number = -1;
  private sleepTimer: number = -1;
  private lastCmd: string = '';
  private lastSave: number = 0;

  private L(r: Resource): string {
    return localizedString(getContext(this).resourceManager, r);
  }

  /* D14: human-readable playback state instead of the raw AVPlayer enum */
  private statusLabel(s: string): string {
    if (s === 'playing') {
      return this.L($r('app.string.audio_st_playing'));
    }
    if (s === 'paused') {
      return this.L($r('app.string.audio_st_paused'));
    }
    if (s === 'completed') {
      return this.L($r('app.string.audio_st_completed'));
    }
    if (s === 'initialized' || s === 'prepared') {
      return this.L($r('app.string.audio_st_preparing'));
    }
    return '';
  }

  aboutToAppear(): void {
    /* D1: swallow commands written before this page existed — a stale
     * "pause#T" from an earlier TTS panel must not kill fresh playback */
    this.lastCmd = AppStorage.get<string>(AUDIO_CMD_KEY) ?? '';
    const params = router.getParams() as Record<string, string>;
    const want: string = params !== null && params !== undefined && params['path'] !== undefined
      ? String(params['path']) : '';
    this.reload().then(() => {
      if (want.length > 0) {
        for (let i = 0; i < this.books.length; i++) {
          if (this.books[i].path === want) {
            this.openBook(this.books[i]);
            break;
          }
        }
      }
    });
    this.player.onState = (s: string): void => {
      this.status = this.statusLabel(s);
      this.playing = s === 'playing';
      if (s === 'playing') {
        tlog('audio_play_started', this.currentTitle);
        startTtsBackgroundTask(getContext(this));
        updateAudioPlayback(true, false, this.positionMs);
      } else if (s === 'paused') {
        tlog('audio_paused', this.currentTitle);
        updateAudioPlayback(false, true, this.positionMs);
        this.savePos();
      } else if (s === 'completed') {
        this.playing = false;
        this.positionMs = this.durationMs;
        this.savePos();
        stopTtsBackgroundTask(getContext(this));
        updateAudioPlayback(false, false, this.positionMs);
      } else if (s === 'error') {
        this.playing = false;
        promptAction.showToast({ message: this.L($r('app.string.audio_play_fail')) });
      }
    };
    this.player.onTime = (ms: number, dur: number): void => {
      this.positionMs = ms;
      if (dur > 0) {
        this.durationMs = dur;
      }
      if (ms - this.lastSave > 5000 || ms < this.lastSave) {
        this.lastSave = ms;
        this.savePos();
        updateAudioPlayback(this.playing, !this.playing, ms);
      }
    };
    this.player.onEnd = (): void => {
      this.playing = false;
      this.savePos();
    };
    this.cmdTimer = setInterval((): void => {
      this.consumeCmd();
    }, 400);
    this.sleepTimer = setInterval((): void => {
      /* D9: hold the countdown while paused — pausing must not burn the
       * sleep window and an over-paused timer must not expire silently */
      if (!this.playing || this.sleepLeft <= 0) {
        return;
      }
      this.sleepLeft--;
      if (this.sleepLeft <= 0) {
        this.sleepMin = 0;
        this.player.pause();
        this.savePos();
        tlog('audio_sleep_fire', '');
      }
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.cmdTimer >= 0) {
      clearInterval(this.cmdTimer);
      this.cmdTimer = -1;
    }
    if (this.sleepTimer >= 0) {
      clearInterval(this.sleepTimer);
      this.sleepTimer = -1;
    }
    this.savePos();
    this.player.close();
    stopTtsBackgroundTask(getContext(this));
    destroyAudioSession();
    AppStorage.setOrCreate(AUDIO_CMD_KEY, '');   /* D1: no stale cmds for the next open */
  }

  private consumeCmd(): void {
    const v = AppStorage.get<string>(AUDIO_CMD_KEY);
    if (v === undefined || v.length === 0 || v === this.lastCmd) {
      return;
    }
    this.lastCmd = v;
    const cut: number = v.indexOf('#');
    const cmd: string = cut >= 0 ? v.substring(0, cut) : v;
    if (cmd === 'play') {
      this.player.play();
    } else if (cmd === 'pause') {
      this.player.pause();
    } else if (cmd === 'stop') {
      this.player.pause();
      this.savePos();
    } else if (cmd === 'next') {
      this.seekBy(30000);
    } else if (cmd === 'prev') {
      this.seekBy(-30000);
    }
  }

  private async reload(): Promise<void> {
    this.books = await loadAudioBooks(getContext(this));
    if (this.currentPath.length === 0 && this.books.length > 0) {
      this.status = '';
    }
  }

  private savePos(): void {
    if (this.currentPath.length === 0) {
      return;
    }
    updateAudioProgress(getContext(this), this.currentPath, this.positionMs, this.durationMs);
    /* D8: mirror the progress into the list rows so the visible times
     * refresh without waiting for a reload */
    let hit: boolean = false;
    for (let i = 0; i < this.books.length; i++) {
      if (this.books[i].path === this.currentPath) {
        this.books[i].positionMs = this.positionMs;
        if (this.durationMs > 0) {
          this.books[i].durationMs = this.durationMs;
        }
        hit = true;
        break;
      }
    }
    if (hit) {
      this.books = this.books.slice();
    }
  }

  private async openBook(b: AudioBook): Promise<void> {
    if (this.busy) {
      return;
    }
    this.savePos();
    this.busy = true;
    this.currentPath = b.path;
    this.currentTitle = b.title;
    this.durationMs = b.durationMs;
    this.positionMs = b.positionMs;
    this.status = '';
    await initAudioSession(getContext(this));
    await updateAudioMetadata(b.title, b.author, b.durationMs);
    const ok: boolean = await this.player.open(b.path, b.positionMs);
    if (!ok) {
      promptAction.showToast({ message: this.L($r('app.string.audio_play_fail')) });
      this.currentPath = '';
    } else {
      await this.player.setSpeed(SPEEDS[this.speedIdx]);
      /* C1 mutual exclusion: stop any running TTS through its command channel */
      AppStorage.setOrCreate('ttsCmd', 'stop#' + Date.now().toString());
      tlog('audio_open', b.title);
    }
    this.busy = false;
  }

  private seekBy(delta: number): void {
    const to: number = Math.max(0, Math.min(this.durationMs > 0 ? this.durationMs : 0, this.positionMs + delta));
    this.player.seek(to);
    this.positionMs = to;
    this.savePos();
  }

  private togglePlay(): void {
    if (this.currentPath.length === 0) {
      return;
    }
    if (this.playing) {
      this.player.pause();
    } else {
      this.player.play();
    }
  }

  private cycleSpeed(): void {
    this.speedIdx = (this.speedIdx + 1) % SPEEDS.length;
    this.player.setSpeed(SPEEDS[this.speedIdx]);
  }

  private cycleSleep(): void {
    const i: number = SLEEPS.indexOf(this.sleepMin);
    this.sleepMin = SLEEPS[(i + 1) % SLEEPS.length];
    this.sleepLeft = this.sleepMin * 60;
    tlog('audio_sleep_set', String(this.sleepMin));
  }

  private async doImport(): Promise<void> {
    try {
      const dv = new picker.DocumentViewPicker(getContext(this));
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['.mp3', '.m4a', '.m4b', '.aac', '.flac', '.ogg', '.wav'];
      const sel: string[] = await dv.select(opts);
      if (sel === undefined || sel.length === 0) {
        return;
      }
      const uri: string = sel[0];
      let name: string = uri.substring(uri.lastIndexOf('/') + 1);
      try {
        name = decodeURIComponent(name);
      } catch (e) { /* keep raw */ }
      const ext: string = name.indexOf('.') >= 0 ? name.substring(name.lastIndexOf('.') + 1).toLowerCase() : '';
      if (!audioExtOk(ext)) {
        promptAction.showToast({ message: this.L($r('app.string.audio_import_fail')) });
        return;
      }
      const path: string = await importAudioUri(getContext(this), uri, name);
      const b: AudioBook = {
        path: path,
        title: name,
        author: '',
        durationMs: 0,
        positionMs: 0,
        lastPlayed: new Date().toISOString(),
        chapters: []
      };
      await upsertAudioBook(getContext(this), b);
      await this.reload();
      promptAction.showToast({ message: this.L($r('app.string.audio_imported')).replace('%s', name) });
      tlog('audio_import', name);
    } catch (e) {
      promptAction.showToast({ message: this.L($r('app.string.audio_import_fail')) });
    }
  }

  private async deleteBook(b: AudioBook): Promise<void> {
    if (this.currentPath === b.path) {
      this.player.pause();
      this.player.close();
      this.currentPath = '';
      this.playing = false;
    }
    await removeAudioBook(getContext(this), b.path);
    await this.reload();
    promptAction.showToast({ message: this.L($r('app.string.audio_deleted')) });
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Text('\u2039').fontSize(26).fontColor('#3949AB')
          .onClick(() => { router.back(); })
        Text($r('app.string.audio_title')).fontSize(18).fontWeight(FontWeight.Bold).layoutWeight(1)
        Text($r('app.string.audio_import')).fontSize(13).fontColor('#2a7').id('audio_import')
          .onClick(() => { this.doImport(); })
      }
      .width('92%').padding({ top: 10 })

      if (this.currentPath.length > 0) {
        Column({ space: 8 }) {
          Text(this.currentTitle).fontSize(15).fontWeight(FontWeight.Medium).maxLines(2)
          Text(fmtAudioTime(this.positionMs) + ' / ' + fmtAudioTime(this.durationMs))
            .fontSize(11).fontColor('#777')
          Slider({ value: this.positionMs, min: 0, max: this.durationMs > 0 ? this.durationMs : 1, step: 1000 })
            .width('100%')
            .onChange((v: number, mode: SliderChangeMode) => {
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                this.positionMs = Math.round(v);
                this.player.seek(this.positionMs);
              }
            })
          Row({ space: 14 }) {
            Button('-15s').fontSize(12).height(36).backgroundColor('#e0e0e0').fontColor('#333')
              .onClick(() => { this.seekBy(-15000); })
            Button(this.playing ? '\u23F8' : '\u25B6').fontSize(18).height(44).width(64)
              .backgroundColor('#3949AB').fontColor(Color.White)
              .onClick(() => { this.togglePlay(); })
            Button('+15s').fontSize(12).height(36).backgroundColor('#e0e0e0').fontColor('#333')
              .onClick(() => { this.seekBy(15000); })
            Text(SPEEDS[this.speedIdx].toFixed(2) + 'x').fontSize(13).fontColor('#1a6aa8')
              .onClick(() => { this.cycleSpeed(); })
            Text(this.sleepMin <= 0 ? $r('app.string.tts_sleep_off')
              : (this.sleepLeft > 0 ? fmtAudioTime(this.sleepLeft * 1000) : this.sleepMin + ' min'))
              .fontSize(13).fontColor('#e91e63')
              .onClick(() => { this.cycleSleep(); })
          }
          if (this.status.length > 0) {
            Text(this.status).fontSize(10).fontColor('#999')
          }
        }
        .width('92%').padding(12).backgroundColor('#f5f6fa').borderRadius(10)
      }

      List() {
        ForEach(this.books, (b: AudioBook) => {
          ListItem() {
            Row({ space: 10 }) {
              Text('\u{1F3A7}').fontSize(18)
              Column({ space: 2 }) {
                Text(b.title).fontSize(13).fontColor(this.currentPath === b.path ? '#3949AB' : '#333').maxLines(1)
                Text(fmtAudioTime(b.positionMs) + ' / ' + fmtAudioTime(b.durationMs))
                  .fontSize(10).fontColor('#999')
              }
              .layoutWeight(1).alignItems(HorizontalAlign.Start)
              Text($r('app.string.common_delete')).fontSize(11).fontColor('#e57373')
                .onClick(() => { this.deleteBook(b); })
            }
            .width('92%').padding({ top: 8, bottom: 8 })
            .onClick(() => { this.openBook(b); })
          }
        }, (b: AudioBook) => b.path + '_' + b.positionMs)
      }
      .width('100%').layoutWeight(1)

      if (this.books.length === 0) {
        Text($r('app.string.audio_empty')).fontSize(12).fontColor('#999')
          .width('92%').textAlign(TextAlign.Center).margin({ bottom: 20 })
      }
    }
    .width('100%').height('100%').backgroundColor(Color.White)
  }
}
