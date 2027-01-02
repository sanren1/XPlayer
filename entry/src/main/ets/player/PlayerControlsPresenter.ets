import { PlayerController } from './PlayerController';
import { PlayerPhase, PlayerState } from './PlayerState';
import { PlayerEngineId } from './PlayerEngine';
import {
  adjustSeekPosition,
  clampSeekPosition,
  mapPlayerStateToControlsStatus,
  PlayerControlCommandGate,
  PlayerStateLike
} from './PlayerControlsModel';

export type PlayerDisplayOrientation = 'automatic' | 'landscape' | 'portrait';

export interface SystemControlLevels {
  readonly brightnessPercent?: number;
  readonly volumePercent?: number;
}

export interface SystemControlResult {
  readonly available: boolean;
  readonly status: string;
}

/** Platform calls stay replaceable and outside the page and playback controller. */
export interface SystemControls {
  setKeepScreenOn?(enabled: boolean): void;
  readCurrentLevels?(): Promise<SystemControlLevels>;
  setVolume(percent: number): Promise<SystemControlResult>;
  setBrightness(percent: number): Promise<SystemControlResult>;
  setOrientation(orientation: PlayerDisplayOrientation): Promise<SystemControlResult>;
  setFullscreen(enabled: boolean): Promise<SystemControlResult>;
  /**
   * Show or hide the status and navigation bars without touching the window layout.
   * The player canvas has to stay full-window, so this is deliberately separate from
   * setFullscreen(): the bars follow the control layer's visibility while the canvas
   * keeps its full-window layout either way.
   */
  setSystemBarsVisible(visible: boolean): Promise<SystemControlResult>;
  restore(): Promise<SystemControlResult>;
}

/** No device APIs, permissions, settings, windows, or audio state are touched. */
export class PreviewSystemControls implements SystemControls {
  private unavailableStatus: string = '设备调用不可用（开发预览）';

  async setVolume(_percent: number): Promise<SystemControlResult> {
    return { available: false, status: this.unavailableStatus };
  }

  async setBrightness(_percent: number): Promise<SystemControlResult> {
    return { available: false, status: this.unavailableStatus };
  }

  async setOrientation(_orientation: PlayerDisplayOrientation): Promise<SystemControlResult> {
    return { available: false, status: this.unavailableStatus };
  }

  async setFullscreen(_enabled: boolean): Promise<SystemControlResult> {
    return { available: false, status: this.unavailableStatus };
  }

  async setSystemBarsVisible(_visible: boolean): Promise<SystemControlResult> {
    return { available: false, status: this.unavailableStatus };
  }

  async restore(): Promise<SystemControlResult> {
    return { available: false, status: this.unavailableStatus };
  }
}

/** Fallback used only if the Ability-owned LocalStorage injection is absent. */
export class UnavailableSystemControls implements SystemControls {
  async setVolume(_percent: number): Promise<SystemControlResult> {
    return { available: false, status: '系统音量不可用：窗口能力未注入。' };
  }

  async setBrightness(_percent: number): Promise<SystemControlResult> {
    return { available: false, status: '窗口亮度不可用：窗口能力未注入。' };
  }

  async setOrientation(_orientation: PlayerDisplayOrientation): Promise<SystemControlResult> {
    return { available: false, status: '窗口方向不可用：窗口能力未注入。' };
  }

  async setFullscreen(_enabled: boolean): Promise<SystemControlResult> {
    return { available: false, status: '全屏不可用：窗口能力未注入。' };
  }

  async setSystemBarsVisible(_visible: boolean): Promise<SystemControlResult> {
    return { available: false, status: '系统栏显隐不可用：窗口能力未注入。' };
  }

  async restore(): Promise<SystemControlResult> {
    return { available: false, status: '窗口状态未恢复：窗口能力未注入。' };
  }
}

export interface PlayerControlsSnapshot {
  readonly phase: PlayerPhase;
  readonly engineId: PlayerEngineId | undefined;
  readonly positionMs: number;
  readonly durationMs: number;
  readonly previewPositionMs: number | undefined;
  readonly isSeeking: boolean;
  readonly playbackRate: number;
  readonly previewOnly: boolean;
  readonly mediaTitle: string;
  readonly mediaFileName: string;
  readonly locked: boolean;
  readonly controlsVisible: boolean;
  readonly volumePercent: number | undefined;
  readonly brightnessPercent: number | undefined;
  readonly orientation: PlayerDisplayOrientation;
  readonly fullscreen: boolean;
  readonly volumeStatus: string;
  readonly brightnessStatus: string;
  readonly displayStatus: string;
  readonly errorMessage: string;
  readonly canRetryWithMpv: boolean;
}

export interface PlayerControlsPresenter {
  getSnapshot(): PlayerControlsSnapshot;
  subscribe(listener: (snapshot: PlayerControlsSnapshot) => void): () => void;
  togglePlayback(): Promise<void>;
  beginSeekPreview(): void;
  updateSeekPreview(positionMs: number): void;
  cancelSeekPreview(): void;
  commitSeek(positionMs: number): Promise<void>;
  skipBy(deltaMs: number): Promise<void>;
  setPlaybackRate(rate: number): Promise<void>;
  setVolume(percent: number): Promise<void>;
  setBrightness(percent: number): Promise<void>;
  setOrientation(orientation: PlayerDisplayOrientation): Promise<void>;
  setFullscreen(enabled: boolean): Promise<void>;
  restoreSystemControls(): Promise<void>;
  setLocked(locked: boolean): void;
  setControlsVisible(visible: boolean): void;
  retryWithMpv(): Promise<void>;
  switchEngineTo(engineId: PlayerEngineId): Promise<void>;
  reloadEngine(): Promise<void>;
  dispose(): void;
}

function initialControlsSnapshot(previewOnly: boolean): PlayerControlsSnapshot {
  return {
    phase: 'idle',
    engineId: undefined,
    positionMs: 0,
    durationMs: 0,
    previewPositionMs: undefined,
    isSeeking: false,
    playbackRate: 1,
    previewOnly,
    mediaTitle: previewOnly ? '开发预览样片' : '未打开媒体',
    mediaFileName: '',
    locked: false,
    controlsVisible: true,
    volumePercent: undefined,
    brightnessPercent: undefined,
    orientation: 'automatic',
    fullscreen: false,
    volumeStatus: '',
    brightnessStatus: '窗口级亮度控制已接入；0% 为最低亮度，离页恢复进入页面前的亮度。',
    displayStatus: '窗口方向和全屏控制已接入；退出播放器恢复应用默认非沉浸布局并显示 status/navigation。',
    errorMessage: '',
    canRetryWithMpv: false
  };
}

export function createEmptyPlayerControlsSnapshot(): PlayerControlsSnapshot {
  return initialControlsSnapshot(false);
}

export function isClockOnlySnapshotDiff(prev: PlayerControlsSnapshot, next: PlayerControlsSnapshot): boolean {
  return prev.phase === next.phase &&
    prev.engineId === next.engineId &&
    prev.playbackRate === next.playbackRate &&
    prev.previewOnly === next.previewOnly &&
    prev.mediaTitle === next.mediaTitle &&
    prev.mediaFileName === next.mediaFileName &&
    prev.locked === next.locked &&
    prev.controlsVisible === next.controlsVisible &&
    prev.volumePercent === next.volumePercent &&
    prev.brightnessPercent === next.brightnessPercent &&
    prev.orientation === next.orientation &&
    prev.fullscreen === next.fullscreen &&
    prev.volumeStatus === next.volumeStatus &&
    prev.brightnessStatus === next.brightnessStatus &&
    prev.displayStatus === next.displayStatus &&
    prev.errorMessage === next.errorMessage &&
    prev.canRetryWithMpv === next.canRetryWithMpv;
}

function patchControlsSnapshot(snapshot: PlayerControlsSnapshot, patch: Partial<PlayerControlsSnapshot>,
  clearPreview: boolean = false): PlayerControlsSnapshot {
  return {
    phase: patch.phase === undefined ? snapshot.phase : patch.phase,
    engineId: patch.engineId === undefined ? snapshot.engineId : patch.engineId,
    positionMs: patch.positionMs === undefined ? snapshot.positionMs : patch.positionMs,
    durationMs: patch.durationMs === undefined ? snapshot.durationMs : patch.durationMs,
    previewPositionMs: clearPreview ? undefined :
      (patch.previewPositionMs === undefined ? snapshot.previewPositionMs : patch.previewPositionMs),
    isSeeking: patch.isSeeking === undefined ? snapshot.isSeeking : patch.isSeeking,
    playbackRate: patch.playbackRate === undefined ? snapshot.playbackRate : patch.playbackRate,
    previewOnly: patch.previewOnly === undefined ? snapshot.previewOnly : patch.previewOnly,
    mediaTitle: patch.mediaTitle === undefined ? snapshot.mediaTitle : patch.mediaTitle,
    mediaFileName: patch.mediaFileName === undefined ? snapshot.mediaFileName : patch.mediaFileName,
    locked: patch.locked === undefined ? snapshot.locked : patch.locked,
    controlsVisible: patch.controlsVisible === undefined ? snapshot.controlsVisible : patch.controlsVisible,
    volumePercent: patch.volumePercent === undefined ? snapshot.volumePercent : patch.volumePercent,
    brightnessPercent: patch.brightnessPercent === undefined ? snapshot.brightnessPercent : patch.brightnessPercent,
    orientation: patch.orientation === undefined ? snapshot.orientation : patch.orientation,
    fullscreen: patch.fullscreen === undefined ? snapshot.fullscreen : patch.fullscreen,
    volumeStatus: patch.volumeStatus === undefined ? snapshot.volumeStatus : patch.volumeStatus,
    brightnessStatus: patch.brightnessStatus === undefined ? snapshot.brightnessStatus : patch.brightnessStatus,
    displayStatus: patch.displayStatus === undefined ? snapshot.displayStatus : patch.displayStatus,
    errorMessage: patch.errorMessage === undefined ? snapshot.errorMessage : patch.errorMessage,
    canRetryWithMpv: patch.canRetryWithMpv === undefined ? snapshot.canRetryWithMpv : patch.canRetryWithMpv
  };
}

/**
 * Safe default for PlayerPage. It changes only local presentation state and
 * never creates, attaches, or commands a media engine.
 */
export class PreviewPlayerPresenter implements PlayerControlsPresenter {
  private readonly systemControls: SystemControls;
  private readonly commandGate: PlayerControlCommandGate = new PlayerControlCommandGate();
  private snapshot: PlayerControlsSnapshot;
  private subscribers: Array<(snapshot: PlayerControlsSnapshot) => void> = [];

  constructor(systemControls: SystemControls) {
    this.systemControls = systemControls;
    this.snapshot = patchControlsSnapshot(initialControlsSnapshot(true), {
      phase: 'paused',
      positionMs: 756000,
      durationMs: 1420000
    });
  }

  getSnapshot(): PlayerControlsSnapshot {
    return this.snapshot;
  }

  subscribe(listener: (snapshot: PlayerControlsSnapshot) => void): () => void {
    this.subscribers.push(listener);
    listener(this.snapshot);
    return (): void => {
      const index: number = this.subscribers.indexOf(listener);
      if (index >= 0) this.subscribers.splice(index, 1);
    };
  }

  async togglePlayback(): Promise<void> {
    if (!this.commandGate.allows('playback')) return;
    const phase: PlayerPhase = this.snapshot.phase === 'playing' ? 'paused' : 'playing';
    this.publish(patchControlsSnapshot(this.snapshot, { phase, errorMessage: '' }));
  }

  beginSeekPreview(): void {
    if (!this.commandGate.allows('playback')) return;
    this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: true, previewPositionMs: this.snapshot.positionMs }));
  }

  updateSeekPreview(positionMs: number): void {
    if (!this.commandGate.allows('playback')) return;
    const bounded: number = clampSeekPosition(positionMs, this.snapshot.durationMs);
    this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: true, previewPositionMs: bounded }));
  }

  cancelSeekPreview(): void {
    this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: false }, true));
  }

  async commitSeek(positionMs: number): Promise<void> {
    if (!this.commandGate.allows('playback')) {
      this.cancelSeekPreview();
      return;
    }
    const bounded: number = clampSeekPosition(positionMs, this.snapshot.durationMs);
    const sameAsCurrent: boolean = bounded === this.snapshot.positionMs;
    this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: false }, true));
    if (sameAsCurrent) return;
    this.publish(patchControlsSnapshot(this.snapshot, { positionMs: bounded, errorMessage: '' }));
  }

  async skipBy(deltaMs: number): Promise<void> {
    if (!this.commandGate.allows('playback')) return;
    await this.commitSeek(adjustSeekPosition(this.snapshot.positionMs, deltaMs, this.snapshot.durationMs));
  }

  async setPlaybackRate(rate: number): Promise<void> {
    if (!this.commandGate.allows('playback') || !Number.isFinite(rate) || rate <= 0) return;
    this.publish(patchControlsSnapshot(this.snapshot, { playbackRate: rate }));
  }

  async setVolume(percent: number): Promise<void> {
    if (!this.commandGate.allows('system-control')) return;
    const bounded: number = Math.max(0, Math.min(100, percent));
    const result: SystemControlResult = await this.systemControls.setVolume(bounded);
    this.publish(patchControlsSnapshot(this.snapshot, { volumePercent: bounded, volumeStatus: result.status }));
  }

  async setBrightness(percent: number): Promise<void> {
    if (!this.commandGate.allows('system-control')) return;
    const bounded: number = Math.max(0, Math.min(100, percent));
    const result: SystemControlResult = await this.systemControls.setBrightness(bounded);
    this.publish(patchControlsSnapshot(this.snapshot, { brightnessPercent: bounded, brightnessStatus: result.status }));
  }

  async setOrientation(orientation: PlayerDisplayOrientation): Promise<void> {
    if (!this.commandGate.allows('system-control')) return;
    const result: SystemControlResult = await this.systemControls.setOrientation(orientation);
    const selectedOrientation: PlayerDisplayOrientation = result.available || this.snapshot.previewOnly ? orientation :
      this.snapshot.orientation;
    this.publish(patchControlsSnapshot(this.snapshot, { orientation: selectedOrientation, displayStatus: result.status }));
  }

  async setFullscreen(enabled: boolean): Promise<void> {
    if (enabled && !this.commandGate.allows('system-control')) return;
    const result: SystemControlResult = await this.systemControls.setFullscreen(enabled);
    const fullscreenState: boolean = result.available || this.snapshot.previewOnly ? enabled : this.snapshot.fullscreen;
    this.publish(patchControlsSnapshot(this.snapshot, { fullscreen: fullscreenState, displayStatus: result.status }));
  }

  async restoreSystemControls(): Promise<void> {
    const result: SystemControlResult = await this.systemControls.restore();
    this.publish(patchControlsSnapshot(this.snapshot, { displayStatus: result.status }));
  }

  setLocked(locked: boolean): void {
    if (locked && !this.commandGate.allows('playback')) return;
    this.commandGate.setLocked(locked);
    this.publish(patchControlsSnapshot(this.snapshot, { locked, controlsVisible: true, isSeeking: false }, true));
  }

  setControlsVisible(visible: boolean): void {
    this.publish(patchControlsSnapshot(this.snapshot, { controlsVisible: visible }));
  }

  async retryWithMpv(): Promise<void> {
    return;
  }

  async switchEngineTo(engineId: PlayerEngineId): Promise<void> {
    return;
  }

  async reloadEngine(): Promise<void> {
    return;
  }

  dispose(): void {
  }

  private publish(snapshot: PlayerControlsSnapshot): void {
    this.snapshot = snapshot;
    for (const listener of this.subscribers.slice()) {
      try {
        listener(snapshot);
      } catch (_) {
        // A view observer cannot break preview command handling.
      }
    }
  }
}

/**
 * Replaceable adapter for a future verified PlayerController session. The P3
 * route does not construct this class or provide an Engine/Resolver.
 */
export class ControllerPlayerPresenter implements PlayerControlsPresenter {
  private readonly controller: PlayerController;
  private readonly systemControls: SystemControls;
  private readonly commandGate: PlayerControlCommandGate = new PlayerControlCommandGate();
  private snapshot: PlayerControlsSnapshot;
  private subscribers: Array<(snapshot: PlayerControlsSnapshot) => void> = [];
  private unsubscribeController: (() => void) | undefined = undefined;
  private seekRequestId: number = 0;
  private pendingSeekPositionMs: number | undefined = undefined;

  constructor(controller: PlayerController, systemControls: SystemControls) {
    this.controller = controller;
    this.systemControls = systemControls;
    this.snapshot = initialControlsSnapshot(false);
    this.unsubscribeController = this.controller.subscribe((state: PlayerState): void => {
      this.applyPlayerState(state);
    });
  }

  getSnapshot(): PlayerControlsSnapshot {
    return this.snapshot;
  }

  subscribe(listener: (snapshot: PlayerControlsSnapshot) => void): () => void {
    this.subscribers.push(listener);
    listener(this.snapshot);
    return (): void => {
      const index: number = this.subscribers.indexOf(listener);
      if (index >= 0) this.subscribers.splice(index, 1);
    };
  }

  async togglePlayback(): Promise<void> {
    if (!this.commandGate.allows('playback')) return;
    const status = mapPlayerStateToControlsStatus(this.snapshot as PlayerStateLike);
    if (status.status === 'playing') await this.controller.pause();
    else await this.controller.play();
  }

  beginSeekPreview(): void {
    if (!this.commandGate.allows('playback')) return;
    this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: true, previewPositionMs: this.snapshot.positionMs }));
  }

  updateSeekPreview(positionMs: number): void {
    if (!this.commandGate.allows('playback')) return;
    const bounded: number = clampSeekPosition(positionMs, this.snapshot.durationMs);
    this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: true, previewPositionMs: bounded }));
  }

  cancelSeekPreview(): void {
    this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: false }, true));
  }

  async commitSeek(positionMs: number): Promise<void> {
    if (!this.commandGate.allows('playback')) {
      this.cancelSeekPreview();
      return;
    }
    const bounded: number = clampSeekPosition(positionMs, this.snapshot.durationMs);
    const sameAsCurrent: boolean = bounded === this.snapshot.positionMs;
    const duplicateRequest: boolean = bounded === this.pendingSeekPositionMs;
    if (sameAsCurrent || duplicateRequest) {
      this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: false }, true));
      return;
    }
    const requestId: number = ++this.seekRequestId;
    this.pendingSeekPositionMs = bounded;
    this.publish(patchControlsSnapshot(this.snapshot, { isSeeking: false, positionMs: bounded }, true));
    try {
      await this.controller.seek(bounded);
    } finally {
      if (requestId === this.seekRequestId) this.pendingSeekPositionMs = undefined;
    }
  }

  async skipBy(deltaMs: number): Promise<void> {
    if (!this.commandGate.allows('playback')) return;
    const basePositionMs: number = this.pendingSeekPositionMs === undefined ? this.snapshot.positionMs :
      this.pendingSeekPositionMs;
    await this.commitSeek(adjustSeekPosition(basePositionMs, deltaMs, this.snapshot.durationMs));
  }

  async setPlaybackRate(rate: number): Promise<void> {
    if (!this.commandGate.allows('playback') || !Number.isFinite(rate) || rate <= 0) return;
    await this.controller.setSpeed(rate);
  }

  syncInitialSystemLevels(brightnessPercent?: number, volumePercent?: number): void {
    this.publish(patchControlsSnapshot(this.snapshot, {
      brightnessPercent: this.snapshot.brightnessPercent ?? brightnessPercent,
      volumePercent: this.snapshot.volumePercent ?? volumePercent
    }));
  }

  async setVolume(percent: number): Promise<void> {
    if (!this.commandGate.allows('system-control')) return;
    const bounded: number = Math.max(0, Math.min(100, percent));
    const result: SystemControlResult = await this.systemControls.setVolume(bounded);
    this.publish(patchControlsSnapshot(this.snapshot, { volumePercent: bounded, volumeStatus: result.status }));
  }

  async setBrightness(percent: number): Promise<void> {
    if (!this.commandGate.allows('system-control')) return;
    const bounded: number = Math.max(0, Math.min(100, percent));
    const result: SystemControlResult = await this.systemControls.setBrightness(bounded);
    this.publish(patchControlsSnapshot(this.snapshot, { brightnessPercent: bounded, brightnessStatus: result.status }));
  }

  async setOrientation(orientation: PlayerDisplayOrientation): Promise<void> {
    if (!this.commandGate.allows('system-control')) return;
    const result: SystemControlResult = await this.systemControls.setOrientation(orientation);
    const selectedOrientation: PlayerDisplayOrientation = result.available || this.snapshot.previewOnly ? orientation :
      this.snapshot.orientation;
    this.publish(patchControlsSnapshot(this.snapshot, { orientation: selectedOrientation, displayStatus: result.status }));
  }

  async setFullscreen(enabled: boolean): Promise<void> {
    if (enabled && !this.commandGate.allows('system-control')) return;
    const result: SystemControlResult = await this.systemControls.setFullscreen(enabled);
    const fullscreenState: boolean = result.available || this.snapshot.previewOnly ? enabled : this.snapshot.fullscreen;
    this.publish(patchControlsSnapshot(this.snapshot, { fullscreen: fullscreenState, displayStatus: result.status }));
  }

  async restoreSystemControls(): Promise<void> {
    const result: SystemControlResult = await this.systemControls.restore();
    this.publish(patchControlsSnapshot(this.snapshot, { displayStatus: result.status }));
  }

  setLocked(locked: boolean): void {
    if (locked && !this.commandGate.allows('playback')) return;
    this.commandGate.setLocked(locked);
    this.publish(patchControlsSnapshot(this.snapshot, { locked, controlsVisible: true, isSeeking: false }, true));
  }

  setControlsVisible(visible: boolean): void {
    this.publish(patchControlsSnapshot(this.snapshot, { controlsVisible: visible }));
  }

  async retryWithMpv(): Promise<void> {
    if (!this.commandGate.allows('playback') || !this.snapshot.canRetryWithMpv) return;
    await this.controller.switchEngine('mpv');
  }

  async switchEngineTo(engineId: PlayerEngineId): Promise<void> {
    const current: PlayerEngineId | undefined = this.snapshot.engineId;
    if (!this.commandGate.allows('playback') || current === undefined || current === engineId) return;
    if (this.snapshot.phase === 'error' || this.snapshot.phase === 'ended') return;
    await this.controller.switchEngine(engineId);
  }

  async reloadEngine(): Promise<void> {
    if (!this.commandGate.allows('playback')) return;
    const state: PlayerState = this.controller.getState();
    if (state.media === undefined || state.engineId === undefined ||
      state.phase === 'error' || state.phase === 'ended' || state.phase === 'idle') {
      return;
    }
    await this.controller.reloadActiveEngine();
  }

  dispose(): void {
    const unsubscribe: (() => void) | undefined = this.unsubscribeController;
    this.unsubscribeController = undefined;
    if (unsubscribe !== undefined) unsubscribe();
    this.subscribers = [];
  }

  private applyPlayerState(state: PlayerState): void {
    const mapped = mapPlayerStateToControlsStatus(state as PlayerStateLike);
    const next: PlayerControlsSnapshot = {
      phase: state.phase,
      engineId: state.engineId,
      positionMs: state.phase === 'error' ? state.positionMs : (this.pendingSeekPositionMs ?? state.positionMs),
      durationMs: state.durationMs === undefined ? 0 : state.durationMs,
      previewPositionMs: this.snapshot.previewPositionMs,
      isSeeking: this.snapshot.isSeeking,
      playbackRate: state.playbackRate,
      previewOnly: false,
      mediaTitle: state.media?.displayTitle ?? state.media?.title ?? '未打开媒体',
      mediaFileName: state.media !== undefined && state.media.displayTitle !== undefined &&
        state.media.displayTitle !== state.media.title ? state.media.title : '',
      locked: this.snapshot.locked,
      controlsVisible: this.snapshot.controlsVisible,
      volumePercent: this.snapshot.volumePercent,
      brightnessPercent: this.snapshot.brightnessPercent,
      orientation: this.snapshot.orientation,
      fullscreen: this.snapshot.fullscreen,
      volumeStatus: this.snapshot.volumeStatus,
      brightnessStatus: this.snapshot.brightnessStatus,
      displayStatus: this.snapshot.displayStatus,
      errorMessage: state.error?.message ?? (mapped.hasError ? '播放器报告错误。' : ''),
      canRetryWithMpv: state.engineId === 'avplayer' && state.error?.recoveryAction === 'use-mpv-retry'
    };
    const prev: PlayerControlsSnapshot = this.snapshot;
    const onlyPositionMoved: boolean =
      prev.phase === next.phase &&
      prev.engineId === next.engineId &&
      prev.durationMs === next.durationMs &&
      prev.playbackRate === next.playbackRate &&
      prev.mediaTitle === next.mediaTitle &&
      prev.mediaFileName === next.mediaFileName &&
      prev.errorMessage === next.errorMessage &&
      prev.canRetryWithMpv === next.canRetryWithMpv;
    if (onlyPositionMoved && !prev.controlsVisible && !prev.isSeeking &&
      Math.abs(next.positionMs - prev.positionMs) < 1000) {
      this.snapshot = next;
      return;
    }
    this.publish(next);
  }

  private publish(snapshot: PlayerControlsSnapshot): void {
    this.snapshot = snapshot;
    for (const listener of this.subscribers.slice()) {
      try {
        listener(snapshot);
      } catch (_) {
        // A view observer cannot break controller command handling.
      }
    }
  }
}
