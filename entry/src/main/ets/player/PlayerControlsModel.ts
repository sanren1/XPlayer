/** Pure playback-control rules shared by ArkUI and Node contract checks. */

export interface PlayerStateLike {
  readonly phase: string;
  readonly positionMs: number;
  readonly durationMs: number | undefined;
  readonly playbackRate: number;
  readonly error?: { readonly message: string } | undefined;
}

export type PlayerControlStatus = 'idle' | 'ready' | 'playing' | 'paused' | 'ended' | 'error' | 'other';

export interface MappedPlayerControlStatus {
  readonly status: PlayerControlStatus;
  readonly label: string;
  readonly hasError: boolean;
}

export function mapPlayerStateToControlsStatus(state: PlayerStateLike): MappedPlayerControlStatus {
  if (state.phase === 'playing' || state.phase === 'buffering') {
    return { status: 'playing', label: state.phase === 'buffering' ? '缓冲中' : '播放状态', hasError: false };
  }
  if (state.phase === 'paused' || state.phase === 'stopped') {
    return { status: 'paused', label: '暂停状态', hasError: false };
  }
  if (state.phase === 'ended') {
    return { status: 'ended', label: '播放结束', hasError: false };
  }
  if (state.phase === 'ready' || state.phase === 'opening') {
    return { status: 'ready', label: state.phase === 'opening' ? '打开中' : '已就绪', hasError: false };
  }
  if (state.phase === 'error' || state.error !== undefined) {
    return { status: 'error', label: '播放器错误', hasError: true };
  }
  if (state.phase === 'idle' || state.phase === 'released') {
    return { status: 'idle', label: '未连接播放器', hasError: false };
  }
  return { status: 'other', label: '播放器状态', hasError: false };
}

export function clampSeekPosition(positionMs: number, durationMs: number | undefined): number {
  const safePosition: number = Number.isFinite(positionMs) ? positionMs : 0;
  const lowerBounded: number = Math.max(0, safePosition);
  if (durationMs === undefined || !Number.isFinite(durationMs) || durationMs < 0) return lowerBounded;
  return Math.min(durationMs, lowerBounded);
}

export function adjustSeekPosition(positionMs: number, deltaMs: number, durationMs: number | undefined): number {
  const safeDelta: number = Number.isFinite(deltaMs) ? deltaMs : 0;
  return clampSeekPosition(positionMs + safeDelta, durationMs);
}

export const AUTO_NEXT_SECONDS: number = 3;

export function autoNextState(enabled: boolean, hasNext: boolean): 'countdown' | 'end' {
  return enabled && hasNext ? 'countdown' : 'end';
}

export function stepPlaylistIndex(index: number, delta: number, length: number): number | undefined {
  const nextIndex: number = index + delta;
  return nextIndex < 0 || nextIndex >= length ? undefined : nextIndex;
}

/** Gesture preview only. The caller submits the returned target once on release. */
export function gestureSeekPosition(startPositionMs: number, offsetVp: number,
  durationMs: number | undefined, millisecondsPerVp: number = 250): number {
  const safeOffset: number = Number.isFinite(offsetVp) ? offsetVp : 0;
  const scale: number = Number.isFinite(millisecondsPerVp) && millisecondsPerVp > 0 ? millisecondsPerVp : 250;
  return clampSeekPosition(startPositionMs + safeOffset * scale, durationMs);
}

/**
 * Coalesces Slider Click/End callbacks and drag completion into one seek
 * command. Moving callbacks update preview only and never produce a commit.
 */
export class SeekCommitCoordinator {
  private active: boolean = false;
  private previewPositionMs: number | undefined = undefined;
  private lastSubmittedPositionMs: number | undefined = undefined;

  isActive(): boolean {
    return this.active;
  }

  getPreviewPositionMs(): number | undefined {
    return this.previewPositionMs;
  }

  begin(currentPositionMs: number): void {
    this.active = true;
    this.previewPositionMs = currentPositionMs;
    this.lastSubmittedPositionMs = undefined;
  }

  preview(positionMs: number, durationMs: number | undefined, currentPositionMs: number): number {
    if (!this.active) this.begin(currentPositionMs);
    this.previewPositionMs = clampSeekPosition(positionMs, durationMs);
    return this.previewPositionMs;
  }

  complete(positionMs: number, durationMs: number | undefined, currentPositionMs: number): number | undefined {
    const boundedPositionMs: number = clampSeekPosition(positionMs, durationMs);
    if (!this.active && boundedPositionMs === this.lastSubmittedPositionMs) return undefined;
    this.active = false;
    this.previewPositionMs = undefined;
    if (boundedPositionMs === currentPositionMs) return undefined;
    this.lastSubmittedPositionMs = boundedPositionMs;
    return boundedPositionMs;
  }

  cancel(): void {
    this.active = false;
    this.previewPositionMs = undefined;
    this.lastSubmittedPositionMs = undefined;
  }
}

export interface AutoHideBlockers {
  readonly playing: boolean;
  readonly seeking: boolean;
  readonly menuOpen: boolean;
  readonly error: boolean;
  readonly accessibilityFocused: boolean;
  readonly locked: boolean;
}

export interface TimeoutDriver {
  schedule(callback: () => void, delayMs: number): number;
  cancel(handle: number): void;
}

export function canAutoHideControls(blockers: AutoHideBlockers): boolean {
  return blockers.playing && !blockers.seeking && !blockers.menuOpen && !blockers.error &&
    !blockers.accessibilityFocused && !blockers.locked;
}

/** Error recovery remains visible even when the user hid normal playback controls. */
export function shouldRevealControlsForError(phase: string, controlsVisible: boolean): boolean {
  return phase === 'error' && !controlsVisible;
}

/** One owned timer. Generation checks reject callbacks already queued at cancel time. */
export class ControlsAutoHideMachine {
  private readonly timeoutDriver: TimeoutDriver;
  private readonly onHide: () => void;
  private timerHandle: number | undefined = undefined;
  private generation: number = 0;
  private disposed: boolean = false;

  constructor(timeoutDriver: TimeoutDriver, onHide: () => void) {
    this.timeoutDriver = timeoutDriver;
    this.onHide = onHide;
  }

  showAndSchedule(blockers: AutoHideBlockers, delayMs: number): void {
    if (this.disposed) return;
    this.clearTimer();
    if (!canAutoHideControls(blockers)) return;
    const scheduledGeneration: number = this.generation;
    this.timerHandle = this.timeoutDriver.schedule((): void => {
      if (this.disposed || scheduledGeneration !== this.generation) return;
      this.timerHandle = undefined;
      this.onHide();
    }, delayMs);
  }

  cancel(): void {
    if (this.disposed) return;
    this.clearTimer();
  }

  dispose(): void {
    if (this.disposed) return;
    this.clearTimer();
    this.disposed = true;
  }

  private clearTimer(): void {
    this.generation += 1;
    if (this.timerHandle !== undefined) {
      this.timeoutDriver.cancel(this.timerHandle);
      this.timerHandle = undefined;
    }
  }
}

export type PlayerControlCommand = 'playback' | 'system-control' | 'unlock' | 'navigation';

/** Lock state is checked at the single Presenter boundary, not just by the UI. */
export class PlayerControlCommandGate {
  private locked: boolean = false;

  isLocked(): boolean {
    return this.locked;
  }

  setLocked(locked: boolean): void {
    this.locked = locked;
  }

  allows(command: PlayerControlCommand): boolean {
    if (!this.locked) return true;
    return command === 'unlock' || command === 'navigation';
  }
}

export function formatPlaybackTime(milliseconds: number): string {
  const safeMs: number = Number.isFinite(milliseconds) && milliseconds > 0 ? milliseconds : 0;
  const totalSeconds: number = Math.floor(safeMs / 1000);
  const hours: number = Math.floor(totalSeconds / 3600);
  const minutes: number = Math.floor((totalSeconds % 3600) / 60);
  const seconds: number = totalSeconds % 60;
  const minuteText: string = hours > 0 ? String(minutes).padStart(2, '0') : String(minutes);
  return hours > 0 ? `${hours}:${minuteText}:${String(seconds).padStart(2, '0')}` :
    `${minuteText}:${String(seconds).padStart(2, '0')}`;
}
