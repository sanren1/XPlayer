import { MediaItem } from '../media/MediaItem';
import { OpenedMediaSource } from '../media/OpenedMediaSourceContract';
import {
  EngineStateUpdate,
  PlayerEngine,
  PlayerEngineFactory,
  PlayerEngineId,
  PlayerSourceResolver
} from './PlayerEngine';
import {
  createUnknownMediaPlaybackInfo,
  createUnknownPlaybackOutputInfo,
  MediaPlaybackInfo,
  PlaybackOutputInfo,
  PlayerError,
  PlayerPhase,
  PlayerState
} from './PlayerState';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';

interface SwitchResumeState {
  readonly positionMs: number;
  readonly phase: PlayerPhase;
  readonly playbackRate: number;
}

/**
 * Engine-neutral, page-independent lifecycle coordinator. Every public
 * command is serialized; no concrete engine or platform playback API is used.
 */
export class PlayerController {
  private readonly engineFactory: PlayerEngineFactory;
  private readonly sourceResolver: PlayerSourceResolver;
  private state: PlayerState;
  private commandTail: Promise<void> = Promise.resolve();
  private subscribers: Array<(state: PlayerState) => void> = [];
  private activeEngine: PlayerEngine | undefined = undefined;
  private activeSource: OpenedMediaSource | undefined = undefined;
  private unsubscribeEngine: (() => void) | undefined = undefined;
  private releasePromise: Promise<void> | undefined = undefined;
  private volumePercent: number | undefined = undefined;
  private closed: boolean = false;

  constructor(engineFactory: PlayerEngineFactory, sourceResolver: PlayerSourceResolver) {
    this.engineFactory = engineFactory;
    this.sourceResolver = sourceResolver;
    this.state = {
      phase: 'idle',
      generation: 0,
      media: undefined,
      engineId: undefined,
      positionMs: 0,
      durationMs: undefined,
      playbackRate: 1,
      mediaPlaybackInfo: createUnknownMediaPlaybackInfo(),
      outputInfo: createUnknownPlaybackOutputInfo(),
      error: undefined
    };
  }

  getState(): PlayerState {
    return this.state;
  }

  subscribe(listener: (state: PlayerState) => void): () => void {
    this.subscribers.push(listener);
    try {
      listener(this.state);
    } catch (_) {
      // A UI observer cannot break controller initialization.
    }
    return (): void => {
      const index: number = this.subscribers.indexOf(listener);
      if (index >= 0) this.subscribers.splice(index, 1);
    };
  }

  open(media: MediaItem, engineId: PlayerEngineId, initialPositionMs?: number): Promise<void> {
    if (initialPositionMs !== undefined && (!this.isFiniteNonNegative(initialPositionMs) ||
      (media.durationMs !== undefined && initialPositionMs > media.durationMs))) {
      return Promise.reject(new Error('Initial position must be within the media duration'));
    }
    recordDiagnostic({ level: 'info', category: 'controller', eventCode: 'CONTROLLER_COMMAND',
      engine: engineId === 'mpv' ? 'mpv' : 'avplayer', state: 'opening' });
    return this.enqueue(async (): Promise<void> => {
      this.ensureNotReleased();
      await this.openResolvedMedia(media, engineId, undefined, initialPositionMs);
    });
  }

  /** Explicit switch only. It always resolves a new source/FD for the target. */
  switchEngine(engineId: PlayerEngineId): Promise<void> {
    recordDiagnostic({ level: 'info', category: 'controller', eventCode: 'CONTROLLER_COMMAND',
      engine: engineId === 'mpv' ? 'mpv' : 'avplayer', state: 'opening',
      controllerGeneration: this.state.generation });
    return this.enqueue(async (): Promise<void> => {
      this.ensureNotReleased();
      const previous: PlayerState = this.state;
      if (previous.media === undefined || previous.engineId === undefined) {
        this.fail('switch', 'NO_ACTIVE_MEDIA');
      }
      if (previous.engineId === engineId && this.activeEngine !== undefined) return;
      const resume: SwitchResumeState = {
        positionMs: previous.positionMs,
        phase: previous.phase,
        playbackRate: previous.playbackRate
      };
      await this.openResolvedMedia(previous.media, engineId, resume);
    });
  }

  /** Reloads the current engine in place (e.g. after changing MPV GPU backend), keeping position, phase, and speed. */
  async reloadActiveEngine(): Promise<void> {
    recordDiagnostic({ level: 'info', category: 'controller', eventCode: 'CONTROLLER_COMMAND',
      engine: this.state.engineId === 'mpv' ? 'mpv' : 'avplayer', state: 'opening',
      controllerGeneration: this.state.generation });
    return this.enqueue(async (): Promise<void> => {
      this.ensureNotReleased();
      const previous: PlayerState = this.state;
      if (this.activeEngine === undefined || previous.media === undefined || previous.engineId === undefined ||
        previous.phase === 'error' || previous.phase === 'ended' || previous.phase === 'idle') {
        return;
      }
      const resume: SwitchResumeState = {
        positionMs: previous.positionMs,
        phase: previous.phase,
        playbackRate: previous.playbackRate
      };
      await this.openResolvedMedia(previous.media, previous.engineId, resume);
    });
  }

  play(): Promise<void> {
    return this.runEngineCommand('play', async (engine: PlayerEngine): Promise<void> => {
      await engine.play();
      this.setPhaseUnlessError('playing');
    });
  }

  pause(): Promise<void> {
    return this.runEngineCommand('pause', async (engine: PlayerEngine): Promise<void> => {
      await engine.pause();
      this.setPhaseUnlessError('paused');
    });
  }

  seek(positionMs: number): Promise<void> {
    if (!this.isFiniteNonNegative(positionMs)) return Promise.reject(new Error('Seek position must be a finite non-negative millisecond value'));
    return this.runEngineCommand('seek', async (engine: PlayerEngine): Promise<void> => {
      const durationMs: number | undefined = this.state.durationMs;
      const boundedPosition: number = durationMs !== undefined && positionMs > durationMs ? durationMs : positionMs;
      await engine.seek(boundedPosition);
      if (this.state.phase !== 'error') {
        this.publishCurrent(this.state.phase, this.state.generation, boundedPosition, this.state.durationMs,
          this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo, undefined);
      }
    });
  }

  setSpeed(rate: number): Promise<void> {
    if (!Number.isFinite(rate) || rate <= 0) return Promise.reject(new Error('Playback rate must be a positive finite multiplier'));
    return this.runEngineCommand('setSpeed', async (engine: PlayerEngine): Promise<void> => {
      await engine.setSpeed(rate);
      if (this.state.phase !== 'error') {
        this.publishCurrent(this.state.phase, this.state.generation, this.state.positionMs, this.state.durationMs,
          rate, this.state.mediaPlaybackInfo, this.state.outputInfo, undefined);
      }
    });
  }

  setVolume(percent: number): void {
    if (!Number.isFinite(percent)) return;
    const bounded: number = Math.max(0, Math.min(100, Math.round(percent)));
    this.volumePercent = bounded;
    this.activeEngine?.setVolume?.(bounded);
  }

  setBackgroundAudioOnly(enabled: boolean): void {
    this.activeEngine?.setBackgroundAudioOnly?.(enabled);
  }

  stop(): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      this.ensureNotReleased();
      const engine: PlayerEngine = this.requireEngine('stop');
      const generation: number = this.nextGeneration();
      this.detachEngineSubscription();
      this.publishCurrent(this.state.phase, generation, this.state.positionMs, this.state.durationMs,
        this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo, this.state.error);
      try {
        await engine.stop();
        this.publishCurrent('stopped', generation, 0, this.state.durationMs,
          this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo, undefined);
        this.attachEngineSubscription(engine, generation);
      } catch (_) {
        this.publishFailure('stop', 'STOP_FAILED');
        throw new Error('Player stop failed');
      }
    });
  }

  /** Repeated calls return the same completion and never call engine.release twice. */
  release(): Promise<void> {
    if (this.releasePromise !== undefined) return this.releasePromise;
    this.releasePromise = this.enqueue(async (): Promise<void> => {
      this.closed = true;
      const generation: number = this.nextGeneration();
      this.detachEngineSubscription();
      this.publishCurrent(this.state.phase, generation, this.state.positionMs, this.state.durationMs,
        this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo, this.state.error);
      try {
        await this.disposeCurrentSession();
        this.publishCurrent('released', generation, this.state.positionMs, this.state.durationMs,
          this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo, undefined);
      } catch (_) {
        const error: PlayerError = this.makeError('release', 'RELEASE_FAILED');
        this.publishCurrent('released', generation, this.state.positionMs, this.state.durationMs,
          this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo, error);
        throw new Error('Player release failed');
      }
    });
    return this.releasePromise;
  }

  private enqueue<T>(operation: () => Promise<T>): Promise<T> {
    const result: Promise<T> = this.commandTail.then(operation, operation);
    this.commandTail = result.then((): void => {}, (): void => {});
    return result;
  }

  private async openResolvedMedia(media: MediaItem, engineId: PlayerEngineId,
    resume: SwitchResumeState | undefined, initialPositionMs?: number): Promise<void> {
    const generation: number = this.nextGeneration();
    const openedPositionMs: number = resume === undefined ? (initialPositionMs ?? 0) : resume.positionMs;
    const previousEngineId: PlayerEngineId | undefined = this.state.engineId;
    const canReuse: boolean = resume === undefined && previousEngineId === engineId &&
      this.activeEngine !== undefined && this.activeEngine.canReuseForOpen?.() === true;
    let previousSource: OpenedMediaSource | undefined = undefined;
    let previousSourceReleased: boolean = false;
    this.detachEngineSubscription();
    this.publish({
      phase: 'opening',
      generation,
      media,
      engineId,
      positionMs: openedPositionMs,
      durationMs: media.durationMs,
      playbackRate: resume === undefined ? 1 : resume.playbackRate,
      mediaPlaybackInfo: createUnknownMediaPlaybackInfo(),
      outputInfo: createUnknownPlaybackOutputInfo(),
      error: undefined
    });
    try {
      let engine: PlayerEngine;
      if (canReuse && this.activeEngine !== undefined) {
        engine = this.activeEngine;
        previousSource = this.activeSource;
        const source: OpenedMediaSource = await this.sourceResolver.resolve(media, engineId);
        this.activeSource = source;
        // Ownership of closeFd=true transfers at this call, including rejection.
        await engine.open(source);
        if (previousSource !== undefined && previousSource !== source && !previousSource.closeFd) {
          previousSourceReleased = true;
          try {
            await this.sourceResolver.release(previousSource);
          } catch (_) {
            // Releasing the superseded source must not disrupt the reopened session.
          }
        }
      } else {
        engine = await this.openFreshEngine(media, engineId);
      }
      if (this.volumePercent !== undefined) engine.setVolume?.(this.volumePercent);
      // Seek once after open and before the engine can publish ready to the page.
      if (resume === undefined && openedPositionMs > 0) await engine.seek(openedPositionMs);
      this.attachEngineSubscription(engine, generation);
      if (resume !== undefined) {
        if (resume.positionMs > 0) await engine.seek(resume.positionMs);
        if (resume.playbackRate !== 1) await engine.setSpeed(resume.playbackRate);
        // Only an explicit pause stays paused; error/ready/opening resume playing (mpv opens paused).
        if (resume.phase === 'paused') await engine.pause();
        else await engine.play();
      }
      if (this.state.generation === generation && this.state.phase !== 'error') {
        const requestedPhase: PlayerPhase = resume === undefined ? 'ready' : (resume.phase === 'paused' ? 'paused' : 'playing');
        // The engine may already have observed real playback by now: mpv reports
        // playback-restart while this await is still pending. Never downgrade a
        // live phase back to 'ready', otherwise the UI and the control auto-hide
        // policy stall on 'ready' while the picture is already moving.
        const enginePhase: PlayerPhase = this.state.phase;
        const livePhase: boolean = enginePhase === 'playing' || enginePhase === 'buffering';
        const phase: PlayerPhase = livePhase ? enginePhase : requestedPhase;
        this.publishCurrent(phase, generation, openedPositionMs, this.state.durationMs,
          this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo, undefined);
      }
    } catch (_) {
      const sourceBeforeDispose: OpenedMediaSource | undefined = this.activeSource;
      try {
        await this.disposeCurrentSession();
      } catch (_) {
        // Preserve the original open/switch failure in public state.
      }
      if (previousSource !== undefined && !previousSourceReleased &&
        previousSource !== sourceBeforeDispose && !previousSource.closeFd) {
        try {
          await this.sourceResolver.release(previousSource);
        } catch (_) {
          // Preserve the original open/switch failure in public state.
        }
      }
      const operation: string = resume === undefined ? 'open' : 'switch';
      const code: string = resume === undefined ? 'OPEN_FAILED' : 'SWITCH_FAILED';
      this.publishFailure(operation, code, this.state.engineId);
      throw new Error(resume === undefined ? 'Player open failed' : 'Player engine switch failed');
    }
  }

  private async openFreshEngine(media: MediaItem, engineId: PlayerEngineId): Promise<PlayerEngine> {
    await this.disposeCurrentSession();
    const engine: PlayerEngine = this.engineFactory.create(engineId);
    this.activeEngine = engine;
    const source: OpenedMediaSource = await this.sourceResolver.resolve(media, engineId);
    this.activeSource = source;
    // Ownership of closeFd=true transfers at this call, including rejection.
    await engine.open(source);
    return engine;
  }

  private async disposeCurrentSession(): Promise<void> {
    this.detachEngineSubscription();
    const engine: PlayerEngine | undefined = this.activeEngine;
    const source: OpenedMediaSource | undefined = this.activeSource;
    this.activeEngine = undefined;
    this.activeSource = undefined;
    let cleanupError: Error | undefined = undefined;
    try {
      if (engine !== undefined) {
        await engine.release();
      }
    } catch (_) {
      cleanupError = new Error('ENGINE_RELEASE_FAILED');
    } finally {
      if (source !== undefined && !source.closeFd) {
        try {
          await this.sourceResolver.release(source);
        } catch (_) {
          if (cleanupError === undefined) cleanupError = new Error('SOURCE_RELEASE_FAILED');
        }
      }
    }
    if (cleanupError !== undefined) throw cleanupError;
  }

  private runEngineCommand(operation: string, action: (engine: PlayerEngine) => Promise<void>): Promise<void> {
    recordDiagnostic({ level: 'debug', category: 'controller', eventCode: 'CONTROLLER_COMMAND',
      engine: this.state.engineId === 'mpv' ? 'mpv' : 'avplayer',
      state: operation === 'seek' ? 'pending' : this.state.phase,
      controllerGeneration: this.state.generation });
    return this.enqueue(async (): Promise<void> => {
      this.ensureNotReleased();
      const engine: PlayerEngine = this.requireEngine(operation);
      try {
        await action(engine);
      } catch (_) {
        this.publishFailure(operation, `${operation.toUpperCase()}_FAILED`);
        throw new Error(`Player ${operation} failed`);
      }
    });
  }

  private requireEngine(operation: string): PlayerEngine {
    if (this.activeEngine === undefined) this.fail(operation, 'NO_ACTIVE_ENGINE');
    return this.activeEngine;
  }

  private attachEngineSubscription(engine: PlayerEngine, generation: number): void {
    this.detachEngineSubscription();
    this.unsubscribeEngine = engine.subscribe((update: EngineStateUpdate): void => {
      this.acceptEngineUpdate(generation, update);
    });
  }

  private detachEngineSubscription(): void {
    const unsubscribe: (() => void) | undefined = this.unsubscribeEngine;
    this.unsubscribeEngine = undefined;
    if (unsubscribe !== undefined) {
      try {
        unsubscribe();
      } catch (_) {
        // Cleanup continues even if an observer token is already invalid.
      }
    }
  }

  private acceptEngineUpdate(generation: number, update: EngineStateUpdate): void {
    if (generation !== this.state.generation || this.state.phase === 'error' || this.state.phase === 'released') return;
    const phase: PlayerPhase = update.phase;
    let positionMs: number = this.state.positionMs;
    const incomingPositionMs: number | undefined = update.positionMs;
    if (incomingPositionMs !== undefined && Number.isFinite(incomingPositionMs) && incomingPositionMs >= 0) {
      positionMs = incomingPositionMs;
    }
    let durationMs: number | undefined = this.state.durationMs;
    const incomingDurationMs: number | undefined = update.durationMs;
    if (incomingDurationMs !== undefined && Number.isFinite(incomingDurationMs) && incomingDurationMs >= 0) {
      durationMs = incomingDurationMs;
    }
    const error: PlayerError | undefined = phase === 'error' ? this.normalizeEngineError(update.error) : undefined;
    const mediaPlaybackInfo: MediaPlaybackInfo = update.mediaPlaybackInfo === undefined
      ? this.state.mediaPlaybackInfo : update.mediaPlaybackInfo;
    const outputInfo: PlaybackOutputInfo = update.outputInfo === undefined
      ? this.state.outputInfo : update.outputInfo;
    this.publishCurrent(phase, generation, positionMs, durationMs, this.state.playbackRate,
      mediaPlaybackInfo, outputInfo, error);
  }

  private setPhaseUnlessError(phase: PlayerPhase): void {
    if (this.state.phase !== 'error') {
      this.publishCurrent(phase, this.state.generation, this.state.positionMs, this.state.durationMs,
        this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo, undefined);
    }
  }

  private publishFailure(operation: string, code: string, engineId?: string): void {
    this.publishCurrent('error', this.state.generation, this.state.positionMs, this.state.durationMs,
      this.state.playbackRate, this.state.mediaPlaybackInfo, this.state.outputInfo,
      this.makeError(operation, code, engineId));
  }

  private makeError(operation: string, code: string, engineId?: string): PlayerError {
    if (engineId === 'avplayer') {
      return {
        code,
        message: '系统播放器无法播放此文件，可选择“使用 MPV 重试”',
        operation,
        recoveryAction: 'use-mpv-retry',
        recoveryEngineId: 'mpv'
      };
    }
    return { code, message: `Playback ${operation} failed`, operation };
  }

  private normalizeEngineError(error: PlayerError | undefined): PlayerError {
    let code: string = 'ENGINE_REPORTED_ERROR';
    if (error !== undefined && /^[A-Z][A-Z0-9_]{0,39}$/.test(error.code)) code = error.code;
    if (error?.recoveryAction === 'use-mpv-retry') {
      return {
        code,
        message: error.message,
        operation: 'engine-event',
        recoveryAction: 'use-mpv-retry',
        recoveryEngineId: error.recoveryEngineId === 'mpv' ? 'mpv' : undefined
      };
    }
    return this.makeError('engine-event', code, this.state.engineId);
  }

  private publish(state: PlayerState): void {
    const previous: PlayerState = this.state;
    this.state = state;
    if (previous.phase !== state.phase || previous.generation !== state.generation || state.error !== undefined) {
      recordDiagnostic({
        level: state.error === undefined ? 'debug' : 'warn',
        category: state.error === undefined ? 'controller' : 'controller',
        eventCode: state.error === undefined ? 'CONTROLLER_STATE' : 'CONTROLLER_ERROR',
        engine: state.engineId === 'mpv' ? 'mpv' : state.engineId === 'avplayer' ? 'avplayer' : undefined,
        state: state.phase,
        controllerGeneration: state.generation
      });
    }
    const snapshot: PlayerState = this.state;
    for (const listener of this.subscribers) {
      try {
        listener(snapshot);
      } catch (_) {
        // A UI observer cannot break command serialization or engine cleanup.
      }
    }
  }

  private publishCurrent(phase: PlayerPhase, generation: number, positionMs: number, durationMs: number | undefined,
    playbackRate: number, mediaPlaybackInfo: MediaPlaybackInfo, outputInfo: PlaybackOutputInfo,
    error: PlayerError | undefined): void {
    const snapshot: PlayerState = {
      phase,
      generation,
      media: this.state.media,
      engineId: this.state.engineId,
      positionMs,
      durationMs,
      playbackRate,
      mediaPlaybackInfo,
      outputInfo,
      error
    };
    this.publish(snapshot);
  }

  private nextGeneration(): number {
    return this.state.generation + 1;
  }

  private ensureNotReleased(): void {
    if (this.closed || this.state.phase === 'released') throw new Error('Player controller has been released');
  }

  private fail(operation: string, code: string): never {
    this.publishFailure(operation, code);
    throw new Error(`Player ${operation} failed: ${code}`);
  }

  private isFiniteNonNegative(value: number): boolean {
    return Number.isFinite(value) && value >= 0;
  }
}
