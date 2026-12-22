import { OpenedMediaSource } from '../media/OpenedMediaSourceContract';
import { MediaItem } from '../media/MediaItem';
import { MediaPlaybackInfo, PlaybackOutputInfo, PlayerError } from './PlayerState';

export type EngineReportedPhase = 'opening' | 'ready' | 'playing' | 'paused' |
  'buffering' | 'stopped' | 'ended' | 'error';

/** Times are milliseconds; position and duration are optional until reported. */
export interface EngineStateUpdate {
  readonly phase: EngineReportedPhase;
  readonly positionMs?: number;
  readonly durationMs?: number;
  readonly mediaPlaybackInfo?: MediaPlaybackInfo;
  readonly outputInfo?: PlaybackOutputInfo;
  readonly error?: PlayerError;
}

/**
 * Minimal engine lifecycle used by the controller skeleton. open must not
 * start playback. subscribe must emit the current engine state on subscription.
 */
export interface PlayerEngine {
  open(source: OpenedMediaSource): Promise<void>;
  play(): Promise<void>;
  pause(): Promise<void>;
  /** Position is in milliseconds. */
  seek(positionMs: number): Promise<void>;
  /** Rate is a positive multiplier; 1.0 is normal speed. */
  setSpeed(rate: number): Promise<void>;
  /** Volume percentage (0..100 for AVPlayer); optional per engine. */
  setVolume?(percent: number): void;
  /** Optional background audio-only mode (e.g. MPV vid=no when no surface is attached). */
  setBackgroundAudioOnly?(enabled: boolean): void;
  /** Optional check whether this engine instance can be reused for a fresh open. */
  canReuseForOpen?(): boolean;
  stop(): Promise<void>;
  subscribe(listener: (update: EngineStateUpdate) => void): () => void;
  /** Must be idempotent and clean any fd for which source.closeFd is true. */
  release(): Promise<void>;
}

export type PlayerEngineId = string;

/**
 * Injection boundary: create only the explicitly requested engine. The
 * controller never selects a fallback after an error.
 */
export interface PlayerEngineFactory {
  create(engineId: PlayerEngineId): PlayerEngine;
}

/**
 * Resolve a fresh source lease for every open and engine switch. Resolve must
 * clean partial resources if it rejects. Release is for resolver-owned sources
 * (closeFd=false) and must be idempotent.
 */
export interface PlayerSourceResolver {
  resolve(media: MediaItem, engineId: PlayerEngineId): Promise<OpenedMediaSource>;
  release(source: OpenedMediaSource): Promise<void>;
}
