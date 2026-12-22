import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { AvSessionPlayState, mapPhaseToAvSessionState, safeAvSessionTitle, sanitizeAvSessionAssetId } from './AvSessionModel';

let abilityBackground: boolean = false;
let currentAdapter: PlayerAvSessionAdapter | undefined;

export function setPlayerAbilityBackground(background: boolean): void {
  if (abilityBackground === background) return;
  abilityBackground = background;
  currentAdapter?.syncBackground();
  currentAdapter?.notifyAbilityBackgroundChange(background);
}

export function isPlayerAbilityBackground(): boolean { return abilityBackground; }

export interface AvSessionControlHandlers {
  onPlay: () => void;
  onPause: () => void;
  onPlayNext: () => void;
  onPlayPrevious: () => void;
  onSeek: (positionMs: number) => void;
  onAbilityBackgroundChange?: (background: boolean) => void;
}

function playbackState(mode: AvSessionPlayState): avSession.PlaybackState {
  switch (mode) {
    case 'prepare': return avSession.PlaybackState.PLAYBACK_STATE_PREPARE;
    case 'play': return avSession.PlaybackState.PLAYBACK_STATE_PLAY;
    case 'pause': return avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
    case 'buffering': return avSession.PlaybackState.PLAYBACK_STATE_BUFFERING;
    case 'stop': return avSession.PlaybackState.PLAYBACK_STATE_STOP;
    case 'error': return avSession.PlaybackState.PLAYBACK_STATE_ERROR;
    default: return avSession.PlaybackState.PLAYBACK_STATE_INITIAL;
  }
}

export class PlayerAvSessionAdapter {
  private session: avSession.AVSession | undefined = undefined;
  private starting: Promise<void> | undefined = undefined;
  private writing: Promise<void> | undefined = undefined;
  private released: boolean = false;
  private metadata: avSession.AVMetadata | undefined = undefined;
  private playback: avSession.AVPlaybackState | undefined = undefined;
  private metadataDirty: boolean = false;
  private playbackDirty: boolean = false;
  private context: common.UIAbilityContext | undefined = undefined;
  private backgroundDirty: boolean = false;
  private backgroundAllowed: boolean = false;
  private backgroundPlaying: boolean = false;
  private backgroundModeEnabled: boolean = false;
  private backgroundTaskId: number | undefined = undefined;
  private backgroundReopen: WantAgent | undefined = undefined;
  private onAbilityBackgroundChange: ((background: boolean) => void) | undefined = undefined;

  async start(context: common.UIAbilityContext, handlers: AvSessionControlHandlers): Promise<void> {
    if (this.released || this.starting !== undefined) return;
    this.context = context;
    this.onAbilityBackgroundChange = handlers.onAbilityBackgroundChange;
    currentAdapter = this;
    this.starting = this.createSession(context, handlers);
    await this.starting;
  }

  private async createSession(context: common.UIAbilityContext, handlers: AvSessionControlHandlers): Promise<void> {
    let candidate: avSession.AVSession | undefined = undefined;
    try {
      candidate = await avSession.createAVSession(context, 'XPlayer', 'video');
      if (this.released) return;
      candidate.on('play', handlers.onPlay);
      candidate.on('pause', handlers.onPause);
      candidate.on('playNext', handlers.onPlayNext);
      candidate.on('playPrevious', handlers.onPlayPrevious);
      candidate.on('seek', handlers.onSeek);
      await candidate.activate();
      if (this.released) return;
      this.session = candidate;
      this.flush();
    } catch (_) {
      // System controls are optional and must not affect the engine.
    } finally {
      if (candidate !== undefined && candidate !== this.session) await this.destroy(candidate);
    }
  }

  updateMetadata(mediaId: string, title: string, durationMs: number | undefined): void {
    if (this.released) return;
    const assetId: string = sanitizeAvSessionAssetId(mediaId);
    const label: string = safeAvSessionTitle(title);
    if (this.metadata?.assetId === assetId && this.metadata?.duration === durationMs && this.metadata?.title === label) return;
    this.metadata = { assetId, title: label, duration: durationMs };
    this.metadataDirty = true;
    this.flush();
  }

  updateBackgroundPlayback(allowed: boolean, phase: string): void {
    const playing: boolean = phase === 'playing' || phase === 'buffering';
    if (this.backgroundAllowed === allowed && this.backgroundPlaying === playing) return;
    this.backgroundAllowed = allowed;
    this.backgroundPlaying = playing;
    this.syncBackground();
  }

  syncBackground(): void {
    if (!this.backgroundAllowed && !this.backgroundModeEnabled && this.backgroundTaskId === undefined) return;
    this.backgroundDirty = true;
    this.flush();
  }

  notifyAbilityBackgroundChange(background: boolean): void {
    if (this.released) return;
    this.onAbilityBackgroundChange?.(background);
  }

  updatePlaybackState(phase: string, positionMs: number, speed: number): void {
    if (this.released) return;
    const mode: AvSessionPlayState = mapPhaseToAvSessionState(phase);
    const state: avSession.PlaybackState = playbackState(mode);
    const now: number = Date.now();
    const previous: avSession.PlaybackPosition | undefined = this.playback?.position;
    if (!this.metadataDirty && this.playback?.state === state && this.playback?.speed === speed && previous !== undefined) {
      if (mode === 'play' && now - previous.updateTime < 1000 && positionMs >= previous.elapsedTime) return;
      if (mode !== 'play' && positionMs === previous.elapsedTime) return;
    }
    this.playback = { state, speed, position: { elapsedTime: positionMs, updateTime: now } };
    this.playbackDirty = true;
    this.flush();
  }

  private flush(): void {
    const session: avSession.AVSession | undefined = this.session;
    if (this.released || session === undefined || this.writing !== undefined) return;
    this.writing = this.writePending(session).finally((): void => {
      this.writing = undefined;
      if (this.metadataDirty || this.playbackDirty || this.backgroundDirty) this.flush();
    });
  }

  private async writePending(session: avSession.AVSession): Promise<void> {
    while (!this.released && (this.metadataDirty || this.playbackDirty || this.backgroundDirty)) {
      const metadata: avSession.AVMetadata | undefined = this.metadataDirty ? this.metadata : undefined;
      const playback: avSession.AVPlaybackState | undefined = this.playbackDirty ? this.playback : undefined;
      this.metadataDirty = false;
      this.playbackDirty = false;
      if (metadata !== undefined) {
        try { await session.setAVMetadata(metadata); } catch (_) { /* Optional system UI. */ }
      }
      if (!this.released && playback !== undefined) {
        try { await session.setAVPlaybackState(playback); } catch (_) { /* Optional system UI. */ }
      }
      if (!this.released && this.backgroundDirty) {
        this.backgroundDirty = false;
        await this.writeBackgroundPlayback(session);
      }
    }
  }

  private async writeBackgroundPlayback(session: avSession.AVSession): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) return;
    try {
      const allowed: boolean = this.backgroundAllowed;
      if (allowed !== this.backgroundModeEnabled) {
        await session.setBackgroundPlayMode(allowed ? avSession.BackgroundPlayMode.ENABLE_BACKGROUND_PLAY :
          avSession.BackgroundPlayMode.DISABLE_BACKGROUND_PLAY);
        this.backgroundModeEnabled = allowed;
      }
      if (allowed && this.backgroundReopen === undefined) {
        this.backgroundReopen = await wantAgent.getWantAgent({
          wants: [{ bundleName: 'dev.xplayer.ohos', abilityName: 'EntryAbility' }],
          operationType: wantAgent.OperationType.START_ABILITY,
          requestCode: 2,
          wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        });
      }
      if (this.released) return;
      if (this.backgroundAllowed && this.backgroundModeEnabled && abilityBackground && this.backgroundPlaying) {
        if (this.backgroundTaskId !== undefined || this.backgroundReopen === undefined) return;
        this.backgroundTaskId = (await backgroundTaskManager.startBackgroundRunning(context, ['audioPlayback'], this.backgroundReopen)).continuousTaskId;
        recordDiagnostic({ level: 'info', category: 'page', eventCode: 'BACKGROUND_PLAYBACK_START',
          state: this.backgroundTaskId === undefined ? 'error' : 'success' });
      } else {
        await this.stopBackgroundTask();
      }
    } catch (error) {
      recordDiagnostic({ level: 'warn', category: 'page', eventCode: 'BACKGROUND_PLAYBACK_START',
        state: 'error', platformCode: (error as BusinessError).code });
    }
  }

  private async stopBackgroundTask(): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    const taskId: number | undefined = this.backgroundTaskId;
    this.backgroundTaskId = undefined;
    if (context === undefined || taskId === undefined) return;
    try {
      await backgroundTaskManager.stopBackgroundRunning(context, taskId);
      recordDiagnostic({ level: 'info', category: 'page', eventCode: 'BACKGROUND_PLAYBACK_STOP', state: 'success' });
    } catch (error) {
      recordDiagnostic({ level: 'warn', category: 'page', eventCode: 'BACKGROUND_PLAYBACK_STOP',
        state: 'error', platformCode: (error as BusinessError).code });
    }
  }

  async release(): Promise<void> {
    if (this.released) return;
    this.released = true;
    this.onAbilityBackgroundChange = undefined;
    if (currentAdapter === this) currentAdapter = undefined;
    await this.starting;
    await this.writing;
    await this.stopBackgroundTask();
    const session: avSession.AVSession | undefined = this.session;
    this.session = undefined;
    if (session !== undefined) await this.destroy(session);
  }

  private async destroy(session: avSession.AVSession): Promise<void> {
    try {
      session.off('play');
      session.off('pause');
      session.off('playNext');
      session.off('playPrevious');
      session.off('seek');
    } catch (_) { /* Destroy also removes listeners. */ }
    try { await session.deactivate(); } catch (_) { /* It might never have activated. */ }
    try { await session.destroy(); } catch (_) { /* System session is no longer in use. */ }
  }
}
