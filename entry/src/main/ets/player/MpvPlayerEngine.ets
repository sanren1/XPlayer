import {
  EventObserver,
  Media,
  MpvEvent,
  MpvLogLevel,
  Player,
  PlayerConfig
} from '@mpv-ohos/mpv-arkts';
import { OpenedMediaSource } from '../media/OpenedMediaSourceContract';
import { enrichWithMpvFacts, readMediaPlaybackInfo, readMpvOutputInfo } from './EngineFacts';
import {
  createUnknownMediaPlaybackInfo,
  createUnknownPlaybackOutputInfo,
  MediaPlaybackInfo,
  PlaybackOutputInfo,
  PlayerError
} from './PlayerState';
import { EngineStateUpdate, PlayerEngine } from './PlayerEngine';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';

interface EngineUpdatePatch {
  readonly phase?: 'opening' | 'ready' | 'playing' | 'paused' | 'buffering' | 'stopped' | 'ended' | 'error';
  readonly positionMs?: number;
  readonly durationMs?: number;
  readonly mediaPlaybackInfo?: MediaPlaybackInfo;
  readonly outputInfo?: PlaybackOutputInfo;
  readonly error?: PlayerError;
}

/**
 * A file that ends more than this far short of its reported duration is treated
 * as having ended prematurely. Same tolerance as the historical NextPlayer_ohos
 * MPV engine (plan.md 23.17).
 */
const END_OF_FILE_TOLERANCE_MS: number = 1500;

class SurfaceAwareMpvPlayer extends Player {
  private nativeSurfaceAttached: boolean = false;
  private surfaceAttachedListener: (() => void) | undefined = undefined;
  private detachResolver: ((detached: boolean) => void) | undefined = undefined;
  private detachTimeoutId: number = -1;

  override onSurfaceCreated(surfaceId: string): void {
    super.onSurfaceCreated(surfaceId);
    this.nativeSurfaceAttached = true;
    recordDiagnostic({ level: 'debug', category: 'surface', eventCode: 'SURFACE_CREATE', engine: 'mpv' });
    this.surfaceAttachedListener?.();
  }

  override onSurfaceDestroyed(surfaceId: string): void {
    super.onSurfaceDestroyed(surfaceId);
    this.nativeSurfaceAttached = false;
    recordDiagnostic({ level: 'debug', category: 'surface', eventCode: 'SURFACE_DESTROY', engine: 'mpv' });
    this.resolveDetach(true);
  }

  hasNativeSurfaceAttached(): boolean {
    return this.nativeSurfaceAttached;
  }

  setSurfaceAttachedListener(listener: (() => void) | undefined): void {
    this.surfaceAttachedListener = listener;
  }

  async waitForNativeSurfaceDetach(timeoutMs: number): Promise<boolean> {
    if (!this.nativeSurfaceAttached) return true;
    return new Promise<boolean>((resolve: (detached: boolean) => void): void => {
      this.detachResolver = resolve;
      this.detachTimeoutId = setTimeout((): void => {
        if (this.detachResolver === resolve) {
          this.detachResolver = undefined;
          resolve(!this.nativeSurfaceAttached);
        }
      }, timeoutMs);
    });
  }

  private resolveDetach(detached: boolean): void {
    const resolver: ((detached: boolean) => void) | undefined = this.detachResolver;
    this.detachResolver = undefined;
    if (this.detachTimeoutId >= 0) {
      clearTimeout(this.detachTimeoutId);
      this.detachTimeoutId = -1;
    }
    if (resolver !== undefined) resolver(detached);
  }
}

export type MpvSurfaceControllerSink = (controller: Player | undefined) => void;

let activeMpvEngine: MpvPlayerEngine | undefined = undefined;
let pendingInitialStartUri: string = '';
let pendingInitialStartMs: number = 0;

export function setPendingMpvInitialStartPosition(uri: string, positionMs: number): void {
  if (uri.length === 0 || !Number.isFinite(positionMs) || positionMs <= 0) {
    pendingInitialStartUri = '';
    pendingInitialStartMs = 0;
    return;
  }
  pendingInitialStartUri = uri;
  pendingInitialStartMs = Math.round(positionMs);
}

export function clearPendingMpvInitialStartPosition(uri?: string): void {
  if (uri === undefined || pendingInitialStartUri === uri) {
    pendingInitialStartUri = '';
    pendingInitialStartMs = 0;
  }
}

export function readActiveMpvBufferedMs(positionMs: number, durationMs: number): number {
  if (activeMpvEngine === undefined) return 0;
  return activeMpvEngine.readBufferedPositionMs(positionMs, durationMs);
}

export function readActiveMpvCacheSpeed(): number {
  return activeMpvEngine?.readCacheSpeedBytesPerSec() ?? 0;
}

/**
 * Adapter over the verified mpv-arkts public API. The UI may bind an
 * XComponent controller to getSurfaceController(); this file does not create
 * or select a page entry and never falls back to a native stack.
 */
export class MpvPlayerEngine implements PlayerEngine {
  private readonly player: SurfaceAwareMpvPlayer;
  private readonly eventObserver: EventObserver;
  private source: OpenedMediaSource | undefined = undefined;
  private retiringSource: OpenedMediaSource | undefined = undefined;
  private awaitingNewStartFile: boolean = false;
  private lastPosPublishAt: number = 0;
  private lastPosMs: number = -1;
  private hasSteadyPos: boolean = false;
  private lastSteadyPosMs: number = 0;
  private lastStreamErrorAtMs: number = 0;
  private subscribers: Array<(update: EngineStateUpdate) => void> = [];
  private inputFacts: MediaPlaybackInfo = createUnknownMediaPlaybackInfo();
  private currentUpdate: EngineStateUpdate = { phase: 'opening' };
  private pendingOpenResolve: (() => void) | undefined = undefined;
  private pendingOpenReject: ((error: Error) => void) | undefined = undefined;
  private sessionGeneration: number = 0;
  private released: boolean = false;
  private mpvReady: boolean = false;
  private mediaOpenRequested: boolean = false;
  private surfaceControllerSink: MpvSurfaceControllerSink | undefined = undefined;
  /**
   * Playback intent owned by this adapter. mpv's `pause` property and the
   * `playing` stream only report *changes*, so after a fresh load neither is
   * guaranteed to fire again. The intent flag plus `player.state` (pull-based)
   * is what lets file-loaded / playback-restart derive the real phase instead of
   * staying on 'ready' while the picture is already moving. Pattern migrated
   * from the historical NextPlayer_ohos MPV engine (plan.md 23.17).
   */
  private playIntent: boolean = true;
  private fileLoaded: boolean = false;
  private activeFileInMpv: boolean = false;
  private seekInProgress: boolean = false;
  private pendingReopenStartSec: number = 0;
  private pendingInitialStartMs: number = 0;
  private pendingStartFromOpen: boolean = false;
  private initialStartAppliedMs: number = -1;
  /** Phase of the last mpv error log that was recorded; see the stream.error listener. */
  private lastMpvErrorPhase: string | undefined = undefined;
  private readonly onRelease: (() => void) | undefined;
  private networkBufferMb: number | undefined = undefined;
  private readonly gpuContext: 'ohos' | 'ohosvk';
  private backgroundAudioOnly: boolean;
  private pendingRestoreVideo: boolean = false;
  private hasCustomHttpHeaders: boolean = false;

  constructor(surfaceControllerSink?: MpvSurfaceControllerSink, onRelease?: () => void, networkBufferMb?: number,
    gpuContext: 'ohos' | 'ohosvk' = 'ohos', initialBackgroundAudioOnly: boolean = false, configDir?: string) {
    this.surfaceControllerSink = surfaceControllerSink;
    this.onRelease = onRelease;
    this.networkBufferMb = networkBufferMb;
    this.gpuContext = gpuContext;
    this.backgroundAudioOnly = initialBackgroundAudioOnly;
    const config: PlayerConfig = (configDir !== undefined && configDir.length > 0)
      ? new PlayerConfig({
        configDir,
        vo: 'gpu-next',
        gpuContext: this.gpuContext,
        hwdec: true,
        logLevel: MpvLogLevel.Error,
        onReady: (): void => this.markMpvReady()
      })
      : new PlayerConfig({
        vo: 'gpu-next',
        gpuContext: this.gpuContext,
        hwdec: true,
        logLevel: MpvLogLevel.Error,
        onReady: (): void => this.markMpvReady()
      });
    this.player = new SurfaceAwareMpvPlayer(config);
    this.player.setSurfaceAttachedListener((): void => {
      if (!this.backgroundAudioOnly && this.pendingRestoreVideo) {
        this.restoreVideoOutput();
      }
      this.tryOpen();
    });
    this.notifySurfaceController(this.player);
    if (this.backgroundAudioOnly) {
      this.markMpvReady();
    }
    this.eventObserver = {
      onPropertyChanged: (_property: string, _value?: number | boolean | string): void => {},
      onEvent: (id: number, _name: string): void => this.onNativeEvent(id)
    };
    this.player.native.addEventObserver(this.eventObserver);
    this.player.stream.playing.listen((playing: boolean): void => {
      if (this.released || !this.fileLoaded || playing !== this.playIntent) return;
      if (this.seekInProgress) return;
      this.publish({ phase: playing ? 'playing' : 'paused' });
    });
    this.player.stream.position.listen((position: number): void => {
      if (this.released || !this.fileLoaded) return;
      if (Number.isFinite(position) && position >= 0) {
        const now: number = Date.now();
        const posMs: number = Math.round(position * 1000);
        if (now - this.lastPosPublishAt >= 250 || this.lastPosMs < 0 || Math.abs(posMs - this.lastPosMs) >= 1500) {
          this.lastPosPublishAt = now;
          this.lastPosMs = posMs;
          const knownDurationMs: number = this.currentUpdate.durationMs ?? 0;
          if (!this.hasSteadyPos) {
            if (knownDurationMs <= 0 || posMs + END_OF_FILE_TOLERANCE_MS < knownDurationMs) {
              this.lastSteadyPosMs = posMs;
              this.hasSteadyPos = true;
            }
          } else if (Math.abs(posMs - this.lastSteadyPosMs) <= 15_000) {
            this.lastSteadyPosMs = posMs;
          }
          this.publish({ positionMs: posMs });
        }
      }
    });
    this.player.stream.duration.listen((duration: number): void => {
      if (this.released || !this.mediaOpenRequested || this.awaitingNewStartFile) return;
      if (Number.isFinite(duration) && duration >= 0) {
        this.publish({ durationMs: Math.round(duration * 1000) });
      }
    });
    this.player.stream.buffering.listen((buffering: boolean): void => {
      if (this.released || !this.fileLoaded) return;
      if (this.seekInProgress) {
        this.publish({ phase: 'buffering' });
        return;
      }
      if (buffering && this.playIntent) this.publish({ phase: 'buffering' });
      else this.publish({ phase: this.playIntent ? 'playing' : 'paused' });
    });
    this.player.stream.eof.listen((eof: boolean): void => {
      if (this.released || !this.fileLoaded) return;
      if (!eof) return;
      if (this.isShortPositionEnd()) {
        this.fileLoaded = false;
        this.activeFileInMpv = false;
        this.publish({
          phase: 'error',
          error: { code: 'MPV_STREAM_INTERRUPTED', message: '视频流中断，请重试', operation: 'play' }
        });
        return;
      }
      if (!this.isPrematureEndOfFile()) this.publish({ phase: 'ended' });
    });
    // `stream.error` is NOT a fatal-state channel. mpv-arkts mirrors *every* mpv
    // log line whose level is "error" into it (Player.onLogMessage ends with
    // `if (level == "error") this.stream.error.add(msg)`), so it carries
    // recoverable peripheral failures as well as real ones. Treating it as fatal
    // tore the whole session down for any error-level log -- including an
    // external subtitle mpv could not open -- and reached the user as the page
    // text "playback engine-event failed"; that is how the P4-B external-subtitle
    // runs were recorded as playback failures. Load failure is detected from
    // MPV_EVENT_END_FILE instead, and no session is failed from a log line.
    // Policy migrated from the historical NextPlayer_ohos MPV engine, which never
    // subscribes to this stream (plan.md 23.17). The message text stays unused on
    // purpose: the diagnostic model is payload-free so no path or file name can
    // leak into the ring buffer.
    this.player.stream.error.listen((_message: string): void => {
      if (this.released) return;
      this.lastStreamErrorAtMs = Date.now();
      // Bounded on purpose. mpv can emit error-level logs in a tight loop, and the
      // diagnostic ring holds only 128 entries, so one record per phase keeps the
      // fact ("mpv logged an error while in phase X") without letting a log storm
      // evict the rest of the timeline that is being used to diagnose it.
      if (this.lastMpvErrorPhase === this.currentUpdate.phase) return;
      this.lastMpvErrorPhase = this.currentUpdate.phase;
      recordDiagnostic({ level: 'warn', category: 'engine', eventCode: 'ENGINE_ERROR',
        engine: 'mpv', state: this.currentUpdate.phase, controllerGeneration: this.sessionGeneration });
    });
  }

  getSurfaceController(): Player {
    return this.player;
  }

  getGpuContext(): 'ohos' | 'ohosvk' {
    return this.gpuContext;
  }

  canReuseForOpen(): boolean {
    return !this.released && this.backgroundAudioOnly && this.mpvReady;
  }

  setBackgroundAudioOnly(enabled: boolean): void {
    if (this.released) return;
    if (enabled) {
      this.backgroundAudioOnly = true;
      this.pendingRestoreVideo = false;
      if (!this.mpvReady) {
        this.markMpvReady();
        return;
      }
      this.applyVideoTrackMode(false);
      if (!this.mediaOpenRequested) this.tryOpen();
      return;
    }
    this.backgroundAudioOnly = false;
    if (this.mpvReady && this.player.hasNativeSurfaceAttached()) {
      this.restoreVideoOutput();
    } else {
      this.pendingRestoreVideo = true;
    }
  }

  private markMpvReady(): void {
    if (this.mpvReady || this.released) return;
    this.mpvReady = true;
    activeMpvEngine = this;
    if (this.networkBufferMb !== undefined) this.applyNetworkBuffer(this.networkBufferMb);
    if (this.backgroundAudioOnly) this.applyVideoTrackMode(false);
    recordDiagnostic({ level: 'debug', category: 'engine', eventCode: 'ENGINE_EVENT',
      engine: 'mpv', state: 'opening', controllerGeneration: this.sessionGeneration,
      reasonCode: 'mpv-ready' });
    this.tryOpen();
  }

  readBufferedPositionMs(positionMs: number, durationMs: number): number {
    if (!this.mpvReady || this.released || this.player === undefined || durationMs <= 0) return 0;
    try {
      const cacheTime: number = this.player.native.getProperty('demuxer-cache-time');
      if (Number.isFinite(cacheTime) && cacheTime > 0) {
        return Math.max(0, Math.min(durationMs, Math.round(cacheTime * 1000)));
      }
    } catch (_) {
      // Fall through to demuxer-cache-duration.
    }
    try {
      const cacheDuration: number = this.player.native.getProperty('demuxer-cache-duration');
      if (Number.isFinite(cacheDuration) && cacheDuration > 0) {
        const basePos: number = Number.isFinite(positionMs) && positionMs > 0 ? positionMs : 0;
        return Math.max(0, Math.min(durationMs, basePos + Math.round(cacheDuration * 1000)));
      }
    } catch (_) {
      // Property unavailable during opening/teardown.
    }
    return 0;
  }

  readCacheSpeedBytesPerSec(): number {
    if (!this.mpvReady || this.released || this.player === undefined) return 0;
    try {
      const speed: number = this.player.native.getProperty('cache-speed');
      if (Number.isFinite(speed) && speed > 0) {
        return Math.round(speed);
      }
    } catch (_) {
      // Property unavailable during opening/teardown.
    }
    return 0;
  }

  private applyVideoTrackMode(enabled: boolean): void {
    this.setMpvProperty('vid', enabled ? 'auto' : 'no');
  }

  private restoreVideoOutput(): void {
    this.pendingRestoreVideo = false;
    if (this.released || !this.mpvReady) return;
    this.applyVideoTrackMode(true);
  }

  setNetworkBufferMb(mb: number): void {
    this.networkBufferMb = mb;
    if (this.mpvReady && !this.released) this.applyNetworkBuffer(mb);
  }

  private applyNetworkBuffer(mb: number): void {
    if (this.released || !this.mpvReady) return;
    if (this.source !== undefined && this.source.fd === undefined && /^https?:\/\//i.test(this.source.media.uri)) {
      if (/^http:\/\/127\.0\.0\.1:/i.test(this.source.media.uri)) {
        this.applyLoopbackBuffer(mb);
      } else {
        this.applyRemoteHttpBuffer(mb);
      }
      return;
    }
    const safeMb: number = Number.isFinite(mb) ? Math.floor(mb) : 0;
    if (safeMb <= 0) {
      this.setMpvProperty('cache', 'auto');
      this.setMpvProperty('demuxer-max-bytes', '8MiB');
      this.setMpvProperty('demuxer-max-back-bytes', '2MiB');
      this.setMpvProperty('demuxer-readahead-secs', '5');
      return;
    }
    const backMb: number = Math.max(4, Math.floor(safeMb / 4));
    const readaheadSecs: number = Math.max(10, safeMb);
    this.setMpvProperty('cache', 'yes');
    this.setMpvProperty('demuxer-max-bytes', `${safeMb}MiB`);
    this.setMpvProperty('demuxer-max-back-bytes', `${backMb}MiB`);
    this.setMpvProperty('demuxer-readahead-secs', `${readaheadSecs}`);
  }

  private applyRemoteHttpBuffer(mb?: number): void {
    if (this.released || !this.mpvReady) return;
    const userMb: number = mb !== undefined && Number.isFinite(mb) ? Math.floor(mb) : 0;
    const maxMb: number = Math.max(32, userMb);
    const backMb: number = Math.max(8, Math.floor(maxMb / 4));
    const readaheadSecs: number = Math.max(30, maxMb);
    this.setMpvProperty('cache', 'yes');
    this.setMpvProperty('demuxer-max-bytes', `${maxMb}MiB`);
    this.setMpvProperty('demuxer-max-back-bytes', `${backMb}MiB`);
    this.setMpvProperty('demuxer-readahead-secs', `${readaheadSecs}`);
    this.setMpvProperty('cache-secs', '30');
    this.setMpvProperty('cache-pause-initial', 'yes');
    this.setMpvProperty('cache-pause-wait', '3');
    this.setMpvProperty('network-timeout', '15');
  }

  private applyLoopbackBuffer(mb?: number): void {
    if (this.released || !this.mpvReady) return;
    const userMb: number = mb !== undefined && Number.isFinite(mb) ? Math.floor(mb) : 0;
    const maxMb: number = Math.max(32, userMb);
    const backMb: number = Math.max(8, Math.floor(maxMb / 4));
    const readaheadSecs: number = Math.max(45, maxMb);
    this.setMpvProperty('cache', 'yes');
    this.setMpvProperty('demuxer-max-bytes', `${maxMb}MiB`);
    this.setMpvProperty('demuxer-max-back-bytes', `${backMb}MiB`);
    this.setMpvProperty('demuxer-readahead-secs', `${readaheadSecs}`);
    this.setMpvProperty('cache-secs', '45');
    this.setMpvProperty('cache-pause-initial', 'no');
    this.setMpvProperty('cache-pause-wait', '1');
    this.setMpvProperty('network-timeout', '0');
  }

  private lastMpvProps: Map<string, string> = new Map<string, string>();

  private setMpvProperty(name: string, value: string): void {
    if (this.lastMpvProps.get(name) === value) return;
    try {
      this.player.native.setProperty(name, value);
      this.lastMpvProps.set(name, value);
    } catch (_) {
      // Unsupported or not-yet-writable property must never interrupt playback.
    }
  }

  setInitialStartPosition(positionMs: number): void {
    this.pendingInitialStartMs = Number.isFinite(positionMs) && positionMs > 0 ? Math.round(positionMs) : 0;
  }

  async open(source: OpenedMediaSource): Promise<void> {
    if (this.released) throw new Error('MPV engine has been released');
    const isReopen: boolean = this.source !== undefined;
    if (isReopen) {
      this.closeRetiringSource();
      this.retiringSource = this.source;
      this.source = source;
      this.awaitingNewStartFile = this.activeFileInMpv;
    } else {
      this.source = source;
      this.awaitingNewStartFile = false;
    }
    this.sessionGeneration += 1;
    recordDiagnostic({ level: 'info', category: 'engine', eventCode: 'ENGINE_OPEN',
      engine: 'mpv', state: 'opening', controllerGeneration: this.sessionGeneration });
    this.mediaOpenRequested = false;
    this.fileLoaded = false;
    this.seekInProgress = false;
    let initialStartMs: number = this.pendingInitialStartMs;
    this.pendingInitialStartMs = 0;
    if (source.fd === undefined && /^https?:\/\//i.test(source.media.uri)) {
      const pendingIsLease: boolean = /^(vod|webdav|mediaserver)-lease:\/\//i.test(pendingInitialStartUri);
      if (initialStartMs <= 0 && (pendingInitialStartUri === source.media.uri || pendingIsLease) && pendingInitialStartMs > 0) {
        initialStartMs = pendingInitialStartMs;
      }
    } else {
      initialStartMs = 0;
    }
    clearPendingMpvInitialStartPosition();
    this.pendingReopenStartSec = initialStartMs > 0 ? initialStartMs / 1000 : 0;
    this.pendingStartFromOpen = initialStartMs > 0;
    this.initialStartAppliedMs = -1;
    this.lastMpvErrorPhase = undefined;
    // The page expects a freshly opened local file to start playing; a resume
    // session that must stay paused issues an explicit pause() afterwards.
    this.playIntent = true;
    this.lastPosMs = -1;
    this.lastPosPublishAt = 0;
    this.hasSteadyPos = false;
    this.lastSteadyPosMs = 0;
    this.lastStreamErrorAtMs = 0;
    this.inputFacts = createUnknownMediaPlaybackInfo();
    if (isReopen) {
      this.currentUpdate = {
        phase: 'opening',
        positionMs: 0,
        durationMs: undefined,
        mediaPlaybackInfo: createUnknownMediaPlaybackInfo(),
        outputInfo: undefined,
        error: undefined
      };
    }
    this.publish({ phase: 'opening' });
    await new Promise<void>((resolve: () => void, reject: (error: Error) => void): void => {
      this.pendingOpenResolve = resolve;
      this.pendingOpenReject = reject;
      this.tryOpen();
    });
    if (!/^https?:\/\//i.test(source.media.uri)) {
      void this.refreshInputFacts(source.media.uri, this.sessionGeneration);
    }
  }

  async play(): Promise<void> {
    this.requireUsable();
    if ((!this.fileLoaded || !this.activeFileInMpv) &&
      this.source !== undefined && !this.released && this.pendingOpenResolve === undefined) {
      const resumeMs: number = Math.max(0, this.currentUpdate.positionMs ?? 0);
      this.playIntent = true;
      this.mediaOpenRequested = false;
      this.fileLoaded = false;
      this.activeFileInMpv = false;
      this.pendingReopenStartSec = resumeMs > 0 ? resumeMs / 1000 : 0;
      this.publish({ phase: 'opening' });
      await new Promise<void>((resolve: () => void, reject: (error: Error) => void): void => {
        this.pendingOpenResolve = resolve;
        this.pendingOpenReject = reject;
        this.tryOpen();
      });
      return;
    }
    try {
      this.player.play();
    } catch (_) {
      this.fail('MPV_PLAY_FAILED', 'play');
      throw new Error('MPV_PLAY_FAILED');
    }
    if (this.seekInProgress) {
      this.playIntent = true;
      if (this.fileLoaded) this.publish({ phase: 'buffering' });
      return;
    }
    this.playIntent = true;
    if (this.fileLoaded) this.publish({ phase: 'playing' });
  }

  async pause(): Promise<void> {
    this.requireUsable();
    try {
      this.player.pause();
    } catch (_) {
      this.fail('MPV_PAUSE_FAILED', 'pause');
      throw new Error('MPV_PAUSE_FAILED');
    }
    if (this.seekInProgress) {
      this.playIntent = false;
      if (this.fileLoaded) this.publish({ phase: 'buffering' });
      return;
    }
    this.playIntent = false;
    if (this.fileLoaded) this.publish({ phase: 'paused' });
  }

  async seek(positionMs: number): Promise<void> {
    this.requireUsable();
    if (this.initialStartAppliedMs >= 0) {
      const appliedMs: number = this.initialStartAppliedMs;
      this.initialStartAppliedMs = -1;
      if (Math.abs(positionMs - appliedMs) <= 2000) {
        this.lastSteadyPosMs = Math.max(0, positionMs);
        this.hasSteadyPos = true;
        return;
      }
    }
    try {
      this.player.seek(positionMs / 1000);
      this.lastSteadyPosMs = Math.max(0, positionMs);
      this.hasSteadyPos = true;
      const isNetwork: boolean = this.source !== undefined && this.source.fd === undefined &&
        /^https?:\/\//i.test(this.source.media.uri);
      if (this.fileLoaded && isNetwork) {
        this.seekInProgress = true;
        this.publish({ phase: 'buffering' });
      }
    } catch (_) {
      this.fail('MPV_SEEK_FAILED', 'seek');
      throw new Error('MPV_SEEK_FAILED');
    }
  }

  async setSpeed(rate: number): Promise<void> {
    this.requireUsable();
    try {
      this.player.setSpeed(rate);
    } catch (_) {
      this.fail('MPV_SPEED_FAILED', 'setSpeed');
      throw new Error('MPV_SPEED_FAILED');
    }
  }

  async stop(): Promise<void> {
    this.requireUsable();
    try {
      this.player.stop();
      this.activeFileInMpv = false;
      this.fileLoaded = false;
      this.seekInProgress = false;
      this.pendingInitialStartMs = 0;
      this.pendingStartFromOpen = false;
      this.initialStartAppliedMs = -1;
      this.publish({ phase: 'stopped', positionMs: 0 });
    } catch (_) {
      this.fail('MPV_STOP_FAILED', 'stop');
      throw new Error('MPV_STOP_FAILED');
    }
  }

  subscribe(listener: (update: EngineStateUpdate) => void): () => void {
    this.subscribers.push(listener);
    try {
      listener(this.currentUpdate);
    } catch (_) {
      // An observer cannot break the engine lifecycle.
    }
    return (): void => {
      const index: number = this.subscribers.indexOf(listener);
      if (index >= 0) this.subscribers.splice(index, 1);
    };
  }

  async release(): Promise<void> {
    if (this.released) return;
    this.released = true;
    if (activeMpvEngine === this) activeMpvEngine = undefined;
    recordDiagnostic({ level: 'info', category: 'engine', eventCode: 'ENGINE_RELEASE',
      engine: 'mpv', state: 'released', controllerGeneration: this.sessionGeneration });
    this.mpvReady = false;
    this.activeFileInMpv = false;
    this.fileLoaded = false;
    this.seekInProgress = false;
    this.pendingInitialStartMs = 0;
    this.pendingStartFromOpen = false;
    this.initialStartAppliedMs = -1;
    this.sessionGeneration += 1;
    this.rejectPendingOpen(new Error('MPV_RELEASED'));
    this.player.setSurfaceAttachedListener(undefined);
    this.notifySurfaceController(undefined);
    this.lastMpvProps.clear();
    this.hasCustomHttpHeaders = false;
    try {
      this.player.stop();
    } catch (_) {
      // Continue through observer and surface cleanup.
    }
    try {
      this.player.native.removeEventObserver(this.eventObserver);
    } catch (_) {
      // Continue through surface and native cleanup.
    }
    try {
      await this.player.waitForNativeSurfaceDetach(400);
    } catch (_) {
      // A missing Surface is not allowed to skip destroy or source cleanup.
    }
    try {
      this.player.destroy();
    } catch (_) {
      // Keep release idempotent.
    }
    this.onRelease?.();
    this.closeRetiringSource();
    this.closeOwnedSource();
    this.publish({ phase: 'stopped' });
  }

  private tryOpen(): void {
    if (!this.mpvReady || this.player === undefined || this.released ||
      this.source === undefined || this.pendingOpenResolve === undefined || this.mediaOpenRequested) return;
    const surfaceReady: boolean = this.player.hasNativeSurfaceAttached() || this.backgroundAudioOnly;
    if (!surfaceReady) return;
    this.mediaOpenRequested = true;
    recordDiagnostic({ level: 'debug', category: 'engine', eventCode: 'ENGINE_EVENT',
      engine: 'mpv', state: 'opening', controllerGeneration: this.sessionGeneration,
      reasonCode: 'mpv-open-submitted' });
    try {
      activeMpvEngine = this;
      const uri: string = this.source.fd === undefined ? this.source.media.uri : this.toMpvFdUri(this.source);
      const isLocalSource: boolean = this.source.fd !== undefined || !/^https?:\/\//i.test(uri);
      this.setMpvProperty('hr-seek', isLocalSource ? 'yes' : 'no');
      if (!isLocalSource) {
        const isLoopback: boolean = /^http:\/\/127\.0\.0\.1:/i.test(uri);
        this.setMpvProperty('stream-lavf-o', isLoopback
          ? 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_on_http_error=%15%429,502,503,504,reconnect_delay_max=3'
          : 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_on_http_error=%15%429,502,503,504,reconnect_delay_max=3,http_persistent=1,multiple_requests=1');
        if (isLoopback) {
          this.setMpvProperty('demuxer-lavf-o', 'allowed_extensions=ALL,extension_picky=0');
          this.applyLoopbackBuffer(this.networkBufferMb);
        } else {
          this.setMpvProperty('demuxer-lavf-o', 'allowed_extensions=ALL,extension_picky=0,http_persistent=1,multiple_requests=1');
          this.applyRemoteHttpBuffer(this.networkBufferMb);
        }
      } else {
        this.setMpvProperty('demuxer-lavf-o', '');
        this.setMpvProperty('stream-lavf-o', '');
        this.setMpvProperty('cache', 'auto');
        this.setMpvProperty('cache-pause-initial', 'no');
        this.setMpvProperty('network-timeout', '0');
      }
      const startSec: number = this.pendingReopenStartSec;
      const fromOpen: boolean = this.pendingStartFromOpen;
      this.pendingReopenStartSec = 0;
      this.pendingStartFromOpen = false;
      let userAgent: string = '';
      let referrer: string = '';
      let httpHeaders: Map<string, string> | undefined = undefined;
      if (this.source.httpHeaders !== undefined) {
        const headerKeys: Array<string> = Object.keys(this.source.httpHeaders);
        for (let i: number = 0; i < headerKeys.length; i++) {
          const key: string = headerKeys[i];
          const value: string = this.source.httpHeaders[key];
          const lowerKey: string = key.toLowerCase();
          if (lowerKey === 'user-agent') {
            userAgent = value;
          } else if (lowerKey === 'referer') {
            referrer = value;
          } else if (!value.includes(',')) {
            if (httpHeaders === undefined) {
              httpHeaders = new Map<string, string>();
            }
            httpHeaders.set(key, value);
          } else {
            recordDiagnostic({
              level: 'warn',
              category: 'engine',
              eventCode: 'ENGINE_EVENT',
              engine: 'mpv',
              state: 'opening',
              controllerGeneration: this.sessionGeneration,
              reasonCode: 'http'
            });
          }
        }
      }
      if (this.source.httpHeaders !== undefined || this.hasCustomHttpHeaders) {
        this.setMpvProperty('user-agent', userAgent);
        this.setMpvProperty('referrer', referrer);
        if (httpHeaders === undefined) {
          this.setMpvProperty('http-header-fields', '');
        }
        this.hasCustomHttpHeaders = this.source.httpHeaders !== undefined;
      }
      if (startSec > 0) {
        this.lastSteadyPosMs = Math.round(startSec * 1000);
        this.hasSteadyPos = true;
        this.initialStartAppliedMs = fromOpen ? Math.round(startSec * 1000) : -1;
        if (httpHeaders !== undefined) {
          this.player.open(new Media(uri, { start: startSec, httpHeaders }), false);
        } else {
          this.player.open(new Media(uri, { start: startSec }), false);
        }
      } else if (httpHeaders !== undefined) {
        this.initialStartAppliedMs = -1;
        this.player.open(new Media(uri, { httpHeaders }), false);
      } else {
        this.initialStartAppliedMs = -1;
        this.player.open(new Media(uri), false);
      }
    } catch (_) {
      this.fail('MPV_OPEN_FAILED', 'open');
    }
  }

  private onNativeEvent(id: number): void {
    if (this.released) return;
    if (id === MpvEvent.MPV_EVENT_START_FILE) {
      this.activeFileInMpv = true;
      this.awaitingNewStartFile = false;
      this.closeRetiringSource();
      recordDiagnostic({ level: 'debug', category: 'engine', eventCode: 'ENGINE_EVENT',
        engine: 'mpv', state: this.currentUpdate.phase, controllerGeneration: this.sessionGeneration,
        reasonCode: 'mpv-start-file' });
      return;
    }
    if (id === MpvEvent.MPV_EVENT_FILE_LOADED) {
      const playerDuration: number = this.player.state.duration;
      const durationMs: number | undefined = (Number.isFinite(playerDuration) && playerDuration > 0)
        ? Math.round(playerDuration * 1000)
        : this.currentUpdate.durationMs;
      this.activeFileInMpv = true;
      this.fileLoaded = true;
      this.seekInProgress = false;
      this.publish({ phase: 'ready', durationMs, outputInfo: readMpvOutputInfo(this.player),
        mediaPlaybackInfo: enrichWithMpvFacts(this.inputFacts, this.player) });
      const resolveOpen: (() => void) | undefined = this.pendingOpenResolve;
      this.pendingOpenResolve = undefined;
      this.pendingOpenReject = undefined;
      if (resolveOpen !== undefined) resolveOpen();
      return;
    }
    if (id === MpvEvent.MPV_EVENT_PLAYBACK_RESTART) {
      // Authoritative "picture is moving again" signal. `stream.playing` is
      // edge-triggered and `pause` does not change again after a fresh load, so
      // this event is what keeps the phase out of a permanent 'ready'.
      this.seekInProgress = false;
      this.syncPlaybackPhase();
      return;
    }
    if (id === MpvEvent.MPV_EVENT_VIDEO_RECONFIG || id === MpvEvent.MPV_EVENT_AUDIO_RECONFIG) {
      this.publish({ outputInfo: readMpvOutputInfo(this.player),
        mediaPlaybackInfo: enrichWithMpvFacts(this.inputFacts, this.player) });
      this.syncPlaybackPhase();
    }
    if (id === MpvEvent.MPV_EVENT_END_FILE) {
      // mpv may emit end-file while the new player is still initializing, before
      // tryOpen has submitted this media. Only an end-file after submission can
      // reject the pending open; earlier events are initialization noise.
      if (this.pendingOpenReject !== undefined) {
        recordDiagnostic({ level: 'debug', category: 'engine', eventCode: 'ENGINE_EVENT',
          engine: 'mpv', state: this.currentUpdate.phase, controllerGeneration: this.sessionGeneration,
          reasonCode: this.mediaOpenRequested ? 'mpv-end-file-after-open' : !this.mpvReady
            ? 'mpv-end-file-not-ready' : !this.player.hasNativeSurfaceAttached()
              ? 'mpv-end-file-no-surface' : 'mpv-end-file-open-unsubmitted' });
      }
      if (this.awaitingNewStartFile) {
        this.awaitingNewStartFile = false;
        this.closeRetiringSource();
        return;
      }
      const prematureEnd: boolean = this.isPrematureEndOfFile();
      this.activeFileInMpv = false;
      this.fileLoaded = false;
      this.seekInProgress = false;
      if (this.pendingOpenReject !== undefined && this.mediaOpenRequested) {
        this.fail('MPV_OPEN_FAILED', 'open');
        return;
      }
      // After a successful load, an end-file that is provably premature is
      // recorded but deliberately NOT fatal: the position/duration discriminator
      // is unverified on hardware, and a false fatal error is precisely the defect
      // this batch removes. A device run showing no false hits here is the
      // precondition for promoting this branch to a fatal MPV_END_FILE failure.
      if (prematureEnd) {
        recordDiagnostic({ level: 'warn', category: 'engine', eventCode: 'ENGINE_EVENT',
          engine: 'mpv', state: this.currentUpdate.phase, controllerGeneration: this.sessionGeneration });
      }
    }
  }

  /**
   * True when the file ended well short of its reported duration, i.e. it did not
   * reach a natural end of stream. Without a known duration the end cannot be
   * proven premature, so it is not reported.
   */
  private isPrematureEndOfFile(): boolean {
    if (!this.fileLoaded) return false;
    if (this.player.state.eof) return false;
    const durationMs: number = this.currentUpdate.durationMs ?? 0;
    if (durationMs <= 0) return false;
    const positionMs: number = this.currentUpdate.positionMs ?? 0;
    return positionMs + END_OF_FILE_TOLERANCE_MS < durationMs;
  }

  private isShortPositionEnd(): boolean {
    if (!this.fileLoaded) return false;
    const durationMs: number = this.currentUpdate.durationMs ?? 0;
    const isHttpStream: boolean = this.source !== undefined && this.source.fd === undefined &&
      /^https?:\/\//i.test(this.source.media.uri);
    if (durationMs <= 0) return isHttpStream;
    const recentStreamError: boolean = this.lastStreamErrorAtMs > 0 && Date.now() - this.lastStreamErrorAtMs <= 30_000;
    if (isHttpStream && recentStreamError && (durationMs <= 30_000 || !this.hasSteadyPos)) return true;
    if (durationMs <= 10_000) return false;
    const currentPosMs: number = this.currentUpdate.positionMs ?? 0;
    const effectivePosMs: number = this.hasSteadyPos && currentPosMs - this.lastSteadyPosMs > 15_000
      ? this.lastSteadyPosMs
      : currentPosMs;
    return effectivePosMs + END_OF_FILE_TOLERANCE_MS < durationMs;
  }

  /** Reads mpv's pull-based state instead of waiting for an edge-only stream. */
  private syncPlaybackPhase(): void {
    if (this.released || this.source === undefined || !this.fileLoaded) return;
    const state = this.player.state;
    if (state.eof) {
      if (this.isShortPositionEnd()) {
        this.fileLoaded = false;
        this.activeFileInMpv = false;
        this.publish({
          phase: 'error',
          error: { code: 'MPV_STREAM_INTERRUPTED', message: '视频流中断，请重试', operation: 'play' }
        });
        return;
      }
      this.publish({ phase: 'ended' });
      return;
    }
    if (this.seekInProgress) {
      this.publish({ phase: 'buffering' });
      return;
    }
    if (state.buffering) {
      if (this.playIntent) this.publish({ phase: 'buffering' });
      else this.publish({ phase: 'paused' });
      return;
    }
    if (state.playing !== this.playIntent) return;
    this.publish({ phase: state.playing ? 'playing' : 'paused' });
  }

  private async refreshInputFacts(uri: string, generation: number): Promise<void> {
    const base: MediaPlaybackInfo = await readMediaPlaybackInfo(uri);
    if (generation !== this.sessionGeneration || this.released) return;
    this.inputFacts = base;
    const facts: MediaPlaybackInfo = enrichWithMpvFacts(base, this.player);
    this.publish({ mediaPlaybackInfo: facts });
  }

  private fail(code: string, operation: string): void {
    this.seekInProgress = false;
    const error: PlayerError = { code, message: `MPV ${operation} failed`, operation };
    this.publish({ phase: 'error', error });
    this.rejectPendingOpen(new Error(code));
  }

  private rejectPendingOpen(error: Error): void {
    const reject: ((error: Error) => void) | undefined = this.pendingOpenReject;
    this.pendingOpenResolve = undefined;
    this.pendingOpenReject = undefined;
    if (reject !== undefined) reject(error);
  }

  private requireUsable(): void {
    if (this.released || this.source === undefined) throw new Error('MPV_NOT_READY');
  }

  private publish(update: EngineUpdatePatch): void {
    const previousPhase: string = this.currentUpdate.phase;
    this.currentUpdate = {
      phase: update.phase ?? this.currentUpdate.phase,
      positionMs: update.positionMs ?? this.currentUpdate.positionMs,
      durationMs: update.durationMs ?? this.currentUpdate.durationMs,
      mediaPlaybackInfo: update.mediaPlaybackInfo ?? this.currentUpdate.mediaPlaybackInfo ?? createUnknownMediaPlaybackInfo(),
      outputInfo: update.outputInfo ?? this.currentUpdate.outputInfo ?? createUnknownPlaybackOutputInfo(),
      error: update.error
    };
    if (update.phase !== undefined && update.phase !== previousPhase) {
      recordDiagnostic({
        level: update.phase === 'error' ? 'warn' : 'debug', category: 'engine',
        eventCode: update.phase === 'ready' ? 'ENGINE_READY' : update.phase === 'error' ? 'ENGINE_ERROR' : 'ENGINE_EVENT',
        engine: 'mpv', state: update.phase, controllerGeneration: this.sessionGeneration
      });
    }
    for (const listener of this.subscribers) {
      try {
        listener(this.currentUpdate);
      } catch (_) {
        // Observers are isolated from the engine.
      }
    }
  }

  private closeRetiringSource(): void {
    const source: OpenedMediaSource | undefined = this.retiringSource;
    this.retiringSource = undefined;
    if (source !== undefined && source.closeFd && source.close !== undefined) source.close();
  }

  private closeOwnedSource(): void {
    const source: OpenedMediaSource | undefined = this.source;
    this.source = undefined;
    if (source !== undefined && source.closeFd && source.close !== undefined) source.close();
  }

  private notifySurfaceController(controller: Player | undefined): void {
    const sink: MpvSurfaceControllerSink | undefined = this.surfaceControllerSink;
    if (sink === undefined) return;
    try {
      sink(controller);
    } catch (_) {
      // A host binding must not break engine creation or release.
    }
    if (controller === undefined) this.surfaceControllerSink = undefined;
  }

  private toMpvFdUri(source: OpenedMediaSource): string {
    if (source.fd === undefined) return source.media.uri;
    const fdUri: string = `fd://${source.fd}`;
    const offset: number = source.offset ?? 0;
    const length: number = source.length ?? 0;
    if (length > 0) return `slice://${offset}-+${length}@${fdUri}`;
    if (offset > 0) return `slice://${offset}@${fdUri}`;
    return fdUri;
  }
}
