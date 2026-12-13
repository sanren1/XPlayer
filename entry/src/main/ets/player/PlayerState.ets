import { MediaItem } from '../media/MediaItem';

/** The literal sentinel means the reporting API did not establish a value. */
export type KnownOrUnknown<T> = T | 'unknown';

/** Facts read from the input media or its tracks, not from the output path. */
export interface MediaPlaybackInfo {
  readonly videoCodec: KnownOrUnknown<string>;
  readonly videoWidthPx: KnownOrUnknown<number>;
  readonly videoHeightPx: KnownOrUnknown<number>;
  /** MediaDescription.frame_rate is measured in frames per 100 seconds. */
  readonly videoFrameRateHundredths: KnownOrUnknown<number>;
  /** Bit rate of the selected video track, in bits per second. */
  readonly videoBitrateBps: KnownOrUnknown<number>;
  readonly videoProfile: KnownOrUnknown<string>;
  readonly videoBitDepth: KnownOrUnknown<number>;
  readonly videoPrimaries: KnownOrUnknown<string>;
  readonly videoTransfer: KnownOrUnknown<string>;
  readonly videoMatrix: KnownOrUnknown<string>;
  readonly hdrType: KnownOrUnknown<string>;
  readonly dolbyVisionProfile: KnownOrUnknown<string>;
  readonly audioCodec: KnownOrUnknown<string>;
  readonly audioProfile: KnownOrUnknown<string>;
  readonly audioChannelLayout: KnownOrUnknown<string>;
  readonly audioChannels: KnownOrUnknown<number>;
  readonly audioSampleRateHz: KnownOrUnknown<number>;
}

/** Facts reported by the active engine/output path, not inferred from input. */
export interface PlaybackOutputInfo {
  readonly videoDecoder: KnownOrUnknown<string>;
  readonly hardwareDecodeEnabled: KnownOrUnknown<boolean>;
  readonly videoOutputPixelFormat: KnownOrUnknown<string>;
  readonly videoOutputPrimaries: KnownOrUnknown<string>;
  readonly videoOutputTransfer: KnownOrUnknown<string>;
  readonly videoOutputMatrix: KnownOrUnknown<string>;
  readonly videoMappingMode: KnownOrUnknown<string>;
  readonly audioDecoder: KnownOrUnknown<string>;
  readonly audioOutputFormat: KnownOrUnknown<string>;
  readonly audioOutputChannelLayout: KnownOrUnknown<string>;
  readonly audioOutputSampleRateHz: KnownOrUnknown<number>;
  readonly audioPassthrough: KnownOrUnknown<boolean>;
  readonly atmosObjectRendering: KnownOrUnknown<boolean>;
}

export type PlayerPhase = 'idle' | 'opening' | 'ready' | 'playing' | 'paused' |
  'buffering' | 'stopped' | 'ended' | 'error' | 'released';

export interface PlayerError {
  readonly code: string;
  readonly message: string;
  readonly operation: string;
  /** A user-visible recovery affordance; never means an automatic fallback. */
  readonly recoveryAction?: 'use-mpv-retry';
  readonly recoveryEngineId?: string;
}

/** Immutable snapshot owned and replaced by PlayerController. Times are ms. */
export interface PlayerState {
  readonly phase: PlayerPhase;
  readonly generation: number;
  readonly media: MediaItem | undefined;
  readonly engineId: string | undefined;
  readonly positionMs: number;
  readonly durationMs: number | undefined;
  /** Playback rate multiplier; 1.0 is normal speed. */
  readonly playbackRate: number;
  readonly mediaPlaybackInfo: MediaPlaybackInfo;
  readonly outputInfo: PlaybackOutputInfo;
  readonly error: PlayerError | undefined;
}

export function createUnknownMediaPlaybackInfo(): MediaPlaybackInfo {
  return {
    videoCodec: 'unknown',
    videoWidthPx: 'unknown',
    videoHeightPx: 'unknown',
    videoFrameRateHundredths: 'unknown',
    videoBitrateBps: 'unknown',
    videoProfile: 'unknown',
    videoBitDepth: 'unknown',
    videoPrimaries: 'unknown',
    videoTransfer: 'unknown',
    videoMatrix: 'unknown',
    hdrType: 'unknown',
    dolbyVisionProfile: 'unknown',
    audioCodec: 'unknown',
    audioProfile: 'unknown',
    audioChannelLayout: 'unknown',
    audioChannels: 'unknown',
    audioSampleRateHz: 'unknown'
  };
}

export function createUnknownPlaybackOutputInfo(): PlaybackOutputInfo {
  return {
    videoDecoder: 'unknown',
    hardwareDecodeEnabled: 'unknown',
    videoOutputPixelFormat: 'unknown',
    videoOutputPrimaries: 'unknown',
    videoOutputTransfer: 'unknown',
    videoOutputMatrix: 'unknown',
    videoMappingMode: 'unknown',
    audioDecoder: 'unknown',
    audioOutputFormat: 'unknown',
    audioOutputChannelLayout: 'unknown',
    audioOutputSampleRateHz: 'unknown',
    audioPassthrough: 'unknown',
    atmosObjectRendering: 'unknown'
  };
}
