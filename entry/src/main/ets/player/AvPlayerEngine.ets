import { BusinessError } from '@kit.BasicServicesKit';
import { media } from '@kit.MediaKit';
import { OpenedMediaSource } from '../media/OpenedMediaSourceContract';
import { readMediaPlaybackInfo } from './EngineFacts';
import {
  createUnknownMediaPlaybackInfo,
  createUnknownPlaybackOutputInfo,
  MediaPlaybackInfo,
  PlaybackOutputInfo,
  PlayerError
} from './PlayerState';
import { EngineStateUpdate, PlayerEngine } from './PlayerEngine';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';

interface AvPlayerListeners {
  readonly stateChange: (state: string) => void;
  readonly timeUpdate: (positionMs: number) => void;
  readonly durationUpdate: (durationMs: number) => void;
  readonly bufferingUpdate: (infoType: media.BufferingInfoType, value: number) => void;
  readonly error: (error: BusinessError) => void;
}

let activeAvEngine: AvPlayerEngine | undefined = undefined;

export function readActiveAvBufferedMs(positionMs: number, durationMs: number): number {
  if (activeAvEngine === undefined) return 0;
  return activeAvEngine.readBufferedPositionMs(positionMs, durationMs);
}

interface EngineUpdatePatch {
  readonly phase?: 'opening' | 'ready' | 'playing' | 'paused' | 'buffering' | 'stopped' | 'ended' | 'error';
  readonly positionMs?: number;
  readonly durationMs?: number;
  readonly mediaPlaybackInfo?: MediaPlaybackInfo;
  readonly outputInfo?: PlaybackOutputInfo;
  readonly error?: PlayerError;
}

/**
 * MediaKit adapter. It owns only the AVPlayer instance; resolver-owned FD
 * leases remain with the resolver unless a source explicitly supplies a
 * close callback and sets closeFd=true.
 */
export class AvPlayerEngine implements PlayerEngine {
  private player: media.AVPlayer | undefined = undefined;
  private source: OpenedMediaSource | undefined = undefined;
  private listeners: AvPlayerListeners | undefined = undefined;
  private subscribers: Array<(update: EngineStateUpdate) => void> = [];
  private currentUpdate: EngineStateUpdate = { phase: 'opening' };
  private pendingOpenResolve: (() => void) | undefined = undefined;
  private pendingOpenReject: ((error: Error) => void) | undefined = undefined;
  private openGeneration: number = 0;
  private released: boolean = false;
  private surfaceId: string = '';
  private volumeRatio: number = 1;
  private cachedDurationMs: number = 0;
  private lastTimePublishMs: number = 0;

  constructor(surfaceId?: string) {
    if (surfaceId !== undefined) this.surfaceId = surfaceId;
  }

  readBufferedPositionMs(positionMs: number, durationMs: number): number {
    if (this.released || this.player === undefined || durationMs <= 0 || this.cachedDurationMs <= 0) return 0;
    const basePos: number = Number.isFinite(positionMs) && positionMs > 0 ? positionMs : 0;
    return Math.min(durationMs, Math.max(0, basePos + this.cachedDurationMs));
  }

  setSurfaceId(surfaceId: string): void {
    this.surfaceId = surfaceId;
    if (this.player !== undefined && surfaceId.length > 0) this.player.surfaceId = surfaceId;
  }

  getSurfaceId(): string {
    return this.surfaceId;
  }

  async open(source: OpenedMediaSource): Promise<void> {
    if (this.released) throw new Error('AVPlayer engine has been released');
    if (this.player !== undefined) throw new Error('AVPlayer engine already has an open session');
    this.source = source;
    this.cachedDurationMs = 0;
    this.lastTimePublishMs = 0;
    const generation: number = ++this.openGeneration;
    recordDiagnostic({ level: 'info', category: 'engine', eventCode: 'ENGINE_OPEN',
      engine: 'avplayer', state: 'opening', controllerGeneration: generation });
    this.publish({ phase: 'opening' });
    try {
      const player: media.AVPlayer = await media.createAVPlayer();
      if (generation !== this.openGeneration || this.released) {
        await player.release();
        throw new Error('AVPLAYER_OPEN_STALE');
      }
      this.player = player;
      activeAvEngine = this;
      const listeners: AvPlayerListeners = {
        stateChange: (state: string): void => {
          if (state === 'paused' || state === 'completed' || state === 'prepared' || state === 'stopped') {
            this.lastTimePublishMs = 0;
          }
          this.onStateChange(player, generation, state);
        },
        timeUpdate: (positionMs: number): void => {
          if (!this.isCurrent(player, generation)) return;
          const phase = this.phaseFor(player.state);
          const now: number = Date.now();
          if (this.lastTimePublishMs !== 0 && phase === 'playing' && now - this.lastTimePublishMs < 250) {
            return;
          }
          this.lastTimePublishMs = now;
          this.publish({ phase, positionMs });
        },
        durationUpdate: (durationMs: number): void => {
          if (this.isCurrent(player, generation)) this.publish({ phase: this.phaseFor(player.state), durationMs });
        },
        bufferingUpdate: (infoType: media.BufferingInfoType, value: number): void => {
          if (!this.isCurrent(player, generation)) return;
          if (infoType === media.BufferingInfoType.CACHED_DURATION && Number.isFinite(value) && value >= 0) {
            this.cachedDurationMs = Math.round(value);
          }
        },
        error: (_error: BusinessError): void => this.failOpenOrReport(generation, 'AVPLAYER_USE_MPV_RETRY')
      };
      this.listeners = listeners;
      player.on('stateChange', listeners.stateChange);
      player.on('timeUpdate', listeners.timeUpdate);
      player.on('durationUpdate', listeners.durationUpdate);
      player.on('bufferingUpdate', listeners.bufferingUpdate);
      player.on('error', listeners.error);
      const openPromise: Promise<void> = new Promise<void>((resolve: () => void, reject: (error: Error) => void): void => {
        this.pendingOpenResolve = resolve;
        this.pendingOpenReject = reject;
        if (player.state === 'initialized') this.prepare(player, generation);
      });
      if (source.fd !== undefined) {
        player.fdSrc = {
          fd: source.fd,
          offset: source.offset ?? 0,
          length: source.length ?? 0
        };
      } else if (source.httpHeaders !== undefined && Object.keys(source.httpHeaders).length > 0) {
        const mediaSource: media.MediaSource = media.createMediaSourceWithUrl(source.media.uri, source.httpHeaders);
        openPromise.catch((): void => {});
        await player.setMediaSource(mediaSource);
      } else {
        player.url = source.media.uri;
      }
      await openPromise;
      if (!/^https?:\/\//i.test(source.media.uri)) {
        void this.refreshInputFacts(source.media.uri, generation);
      }
    } catch (error) {
      this.cachedDurationMs = 0;
      if (activeAvEngine === this) activeAvEngine = undefined;
      this.rejectPendingOpen(error);
      throw error instanceof Error ? error : new Error('AVPLAYER_OPEN_FAILED');
    }
  }

  async play(): Promise<void> {
    const player: media.AVPlayer = this.requirePlayer();
    try {
      await player.play();
    } catch (_) {
      this.reportFailure('play');
      throw new Error('AVPLAYER_PLAY_FAILED');
    }
  }

  async pause(): Promise<void> {
    const player: media.AVPlayer = this.requirePlayer();
    try {
      await player.pause();
    } catch (_) {
      this.reportFailure('pause');
      throw new Error('AVPLAYER_PAUSE_FAILED');
    }
  }

  async seek(positionMs: number): Promise<void> {
    const player: media.AVPlayer = this.requirePlayer();
    this.lastTimePublishMs = 0;
    try {
      await player.seek(positionMs);
    } catch (_) {
      this.reportFailure('seek');
      throw new Error('AVPLAYER_SEEK_FAILED');
    }
  }

  async setSpeed(rate: number): Promise<void> {
    const player: media.AVPlayer = this.requirePlayer();
    try {
      player.setPlaybackRate(rate);
    } catch (_) {
      this.reportFailure('setSpeed');
      throw new Error('AVPLAYER_SPEED_FAILED');
    }
  }

  setVolume(percent: number): void {
    const ratio: number = Math.max(0, Math.min(1, percent / 100));
    this.volumeRatio = ratio;
    const player: media.AVPlayer | undefined = this.player;
    if (player === undefined || this.released) return;
    if (player.state === 'prepared' || player.state === 'playing' || player.state === 'paused' || player.state === 'completed') {
      try {
        player.setVolume(ratio);
      } catch (_) {
        // Ignore transient state rejections; prepared state reapplies volumeRatio.
      }
    }
  }

  async stop(): Promise<void> {
    const player: media.AVPlayer = this.requirePlayer();
    try {
      await player.stop();
    } catch (_) {
      this.reportFailure('stop');
      throw new Error('AVPLAYER_STOP_FAILED');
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
    this.cachedDurationMs = 0;
    if (activeAvEngine === this) activeAvEngine = undefined;
    recordDiagnostic({ level: 'info', category: 'engine', eventCode: 'ENGINE_RELEASE',
      engine: 'avplayer', state: 'released', controllerGeneration: this.openGeneration });
    this.openGeneration += 1;
    this.rejectPendingOpen(new Error('AVPLAYER_RELEASED'));
    const player: media.AVPlayer | undefined = this.player;
    const listeners: AvPlayerListeners | undefined = this.listeners;
    this.player = undefined;
    this.listeners = undefined;
    if (player !== undefined && listeners !== undefined) {
      player.off('stateChange', listeners.stateChange);
      player.off('timeUpdate', listeners.timeUpdate);
      player.off('durationUpdate', listeners.durationUpdate);
      player.off('bufferingUpdate', listeners.bufferingUpdate);
      player.off('error', listeners.error);
      try {
        if (player.state !== 'idle' && player.state !== 'released') {
          this.cachedDurationMs = 0;
          await player.reset();
        }
      } catch (_) {
        // Release remains best-effort; the state boundary is still closed.
      }
      try {
        await player.release();
      } catch (_) {
        // Do not turn an idempotent cleanup path into a second failure.
      }
    }
    this.closeOwnedSource();
    this.publish({ phase: 'stopped' });
  }

  private prepare(player: media.AVPlayer, generation: number): void {
    if (!this.isCurrent(player, generation)) return;
    if (this.surfaceId.length > 0) player.surfaceId = this.surfaceId;
    player.prepare().catch((): void => this.failOpenOrReport(generation, 'AVPLAYER_USE_MPV_RETRY'));
  }

  private onStateChange(player: media.AVPlayer, generation: number, state: string): void {
    if (!this.isCurrent(player, generation)) return;
    if (state === 'initialized') {
      this.prepare(player, generation);
      return;
    }
    if (state === 'prepared') {
      if (this.volumeRatio < 1) {
        try {
          player.setVolume(this.volumeRatio);
        } catch (_) {
          // Best-effort initial volume sync.
        }
      }
      const durationMs: number = Number.isFinite(player.duration) ? Math.max(0, player.duration) : 0;
      this.publish({ phase: 'ready', durationMs });
      const resolveOpen: (() => void) | undefined = this.pendingOpenResolve;
      this.pendingOpenResolve = undefined;
      this.pendingOpenReject = undefined;
      if (resolveOpen !== undefined) resolveOpen();
      return;
    }
    if (state === 'playing' || state === 'paused' || state === 'stopped' || state === 'completed') {
      this.publish({ phase: state === 'completed' ? 'ended' : state as 'playing' | 'paused' | 'stopped' });
      return;
    }
    if (state === 'error') this.failOpenOrReport(generation, 'AVPLAYER_USE_MPV_RETRY');
  }

  private async refreshInputFacts(uri: string, generation: number): Promise<void> {
    const facts: MediaPlaybackInfo = await readMediaPlaybackInfo(uri);
    if (generation === this.openGeneration && !this.released) this.publish({ mediaPlaybackInfo: facts });
  }

  private failOpenOrReport(generation: number, code: string): void {
    if (generation !== this.openGeneration || this.released) return;
    const error: PlayerError = {
      code,
      message: '系统播放器无法播放此文件，可选择“使用 MPV 重试”',
      operation: 'open',
      recoveryAction: 'use-mpv-retry',
      recoveryEngineId: 'mpv'
    };
    this.publish({ phase: 'error', error });
    this.rejectPendingOpen(new Error(code));
  }

  private reportFailure(operation: string): void {
    this.publish({
      phase: 'error',
      error: {
        code: 'AVPLAYER_USE_MPV_RETRY',
        message: '系统播放器操作失败，可选择“使用 MPV 重试”',
        operation,
        recoveryAction: 'use-mpv-retry',
        recoveryEngineId: 'mpv'
      }
    });
  }

  private rejectPendingOpen(error: Error): void {
    const reject: ((error: Error) => void) | undefined = this.pendingOpenReject;
    this.pendingOpenResolve = undefined;
    this.pendingOpenReject = undefined;
    if (reject !== undefined) reject(error);
  }

  private requirePlayer(): media.AVPlayer {
    if (this.player === undefined || this.released) throw new Error('AVPLAYER_NOT_READY');
    return this.player;
  }

  private isCurrent(player: media.AVPlayer, generation: number): boolean {
    return this.player === player && generation === this.openGeneration && !this.released;
  }

  private phaseFor(state: string): 'opening' | 'ready' | 'playing' | 'paused' | 'stopped' | 'ended' | 'error' {
    if (state === 'playing' || state === 'paused' || state === 'stopped' || state === 'error') return state as
      'playing' | 'paused' | 'stopped' | 'error';
    if (state === 'completed') return 'ended';
    if (state === 'prepared') return 'ready';
    return 'opening';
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
        engine: 'avplayer', state: update.phase, controllerGeneration: this.openGeneration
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

  private closeOwnedSource(): void {
    const source: OpenedMediaSource | undefined = this.source;
    this.source = undefined;
    if (source !== undefined && source.closeFd && source.close !== undefined) source.close();
  }
}
