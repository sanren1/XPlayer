import { Player } from '@mpv-ohos/mpv-arkts';
import { hasDolbyVisionTag } from '../data/MediaInfoModel';
import { collectMediaInputFacts, MediaInputFacts } from '../diagnostics/PlaybackDiagnostics';
import {
  createUnknownMediaPlaybackInfo,
  MediaPlaybackInfo,
  PlaybackOutputInfo
} from './PlayerState';

function positiveNumber(value: string): number | 'unknown' {
  const parsed: number = Number(value);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : 'unknown';
}

/** Converts only documented, sanitized metadata facts into the P1 input model. */
export function toMediaPlaybackInfo(facts: MediaInputFacts): MediaPlaybackInfo {
  const unknown: MediaPlaybackInfo = createUnknownMediaPlaybackInfo();
  return {
    videoCodec: facts.videoCodec,
    videoWidthPx: positiveNumber(facts.videoWidthPx),
    videoHeightPx: positiveNumber(facts.videoHeightPx),
    videoFrameRateHundredths: positiveNumber(facts.videoFrameRateHundredths),
    videoBitrateBps: positiveNumber(facts.videoBitrateBps),
    videoProfile: unknown.videoProfile,
    videoBitDepth: unknown.videoBitDepth,
    videoPrimaries: unknown.videoPrimaries,
    videoTransfer: unknown.videoTransfer,
    videoMatrix: unknown.videoMatrix,
    // hdrType=none is not evidence of SDR or Dolby absence.
    hdrType: facts.hdrType === 'hdr-vivid' ? 'hdr-vivid' : 'unknown',
    dolbyVisionProfile: unknown.dolbyVisionProfile,
    audioCodec: facts.audioCodec,
    audioProfile: unknown.audioProfile,
    audioChannelLayout: facts.audioChannelLayout,
    audioChannels: positiveNumber(facts.audioChannels),
    audioSampleRateHz: positiveNumber(facts.audioSampleRate)
  };
}

export async function readMediaPlaybackInfo(uri: string): Promise<MediaPlaybackInfo> {
  try {
    return toMediaPlaybackInfo(await collectMediaInputFacts(uri));
  } catch (_) {
    return createUnknownMediaPlaybackInfo();
  }
}

/** Supplements missing metadata (e.g. MKV video bitrate / fps / dimensions) from live MPV properties. */
export function enrichWithMpvFacts(facts: MediaPlaybackInfo, player: Player): MediaPlaybackInfo {
  let bitrate: number | 'unknown' = facts.videoBitrateBps;
  if (bitrate === 'unknown') {
    bitrate = positiveNumber(property(player, 'video-bitrate'));
  }
  if (bitrate === 'unknown') {
    const fileSize: number | 'unknown' = positiveNumber(property(player, 'file-size'));
    const durationSec: number | 'unknown' = positiveNumber(property(player, 'duration'));
    if (typeof fileSize === 'number' && typeof durationSec === 'number' && durationSec > 0) {
      bitrate = Math.round((fileSize * 8) / durationSec);
    }
  }
  let width: number | 'unknown' = facts.videoWidthPx;
  let height: number | 'unknown' = facts.videoHeightPx;
  if (width === 'unknown') width = positiveNumber(property(player, 'video-params/w'));
  if (height === 'unknown') height = positiveNumber(property(player, 'video-params/h'));
  let fps: number | 'unknown' = facts.videoFrameRateHundredths;
  if (fps === 'unknown') {
    const rawFps: number | 'unknown' = positiveNumber(property(player, 'container-fps'));
    if (typeof rawFps === 'number') fps = Math.round(rawFps * 100);
  }
  const matrix: string = property(player, 'video-params/colormatrix');
  const outputMatrix: string = property(player, 'video-out-params/colormatrix');
  const profile: string = property(player, 'current-tracks/video/dolby-vision-profile');
  const dolbyProfile: string = /^[1-9]\d*$/.test(profile) ? profile : facts.dolbyVisionProfile;
  const dolbyVision: boolean = matrix.toLowerCase() === 'dolbyvision' || outputMatrix.toLowerCase() === 'dolbyvision' ||
    dolbyProfile !== 'unknown' || hasDolbyVisionTag(property(player, 'video-codec'));
  const codecName: string = property(player, 'audio-codec-name');
  const audioCodec: string = codecName === 'unknown' ? property(player, 'current-tracks/audio/codec') : codecName;
  const audioDescription: string = property(player, 'audio-codec');
  const audioProfile: string = property(player, 'current-tracks/audio/codec-profile');
  const atmos: boolean = /\b(?:atmos|joc)\b/i.test(audioProfile + ' ' + audioDescription);
  return {
    videoCodec: facts.videoCodec,
    videoWidthPx: width,
    videoHeightPx: height,
    videoFrameRateHundredths: fps,
    videoBitrateBps: bitrate,
    videoProfile: facts.videoProfile,
    videoBitDepth: facts.videoBitDepth,
    videoPrimaries: property(player, 'video-params/primaries'),
    videoTransfer: property(player, 'video-params/gamma'),
    videoMatrix: matrix,
    hdrType: dolbyVision ? 'dolby-vision' : facts.hdrType,
    dolbyVisionProfile: dolbyProfile,
    audioCodec: audioCodec === 'unknown' ? facts.audioCodec : audioCodec,
    audioProfile: atmos ? 'Dolby Atmos' : audioProfile,
    audioChannelLayout: facts.audioChannelLayout,
    audioChannels: facts.audioChannels,
    audioSampleRateHz: facts.audioSampleRateHz
  };
}

function property(player: Player, name: string): string {
  try {
    const value: string = player.native.getPropertyString(name);
    return value.trim().length > 0 ? value.trim() : 'unknown';
  } catch (_) {
    return 'unknown';
  }
}

function known(value: string): string | 'unknown' {
  return value === 'unknown' ? 'unknown' : value;
}

/** MPV output facts are read from current public properties only. */
export function readMpvOutputInfo(player: Player): PlaybackOutputInfo {
  const hwdecCurrent: string = property(player, 'hwdec-current');
  let hardwareDecodeEnabled: boolean | 'unknown' = 'unknown';
  if (hwdecCurrent === 'no') hardwareDecodeEnabled = false;
  else if (hwdecCurrent !== 'unknown') hardwareDecodeEnabled = true;
  return {
    videoDecoder: known(property(player, 'video-decoder')),
    hardwareDecodeEnabled,
    videoOutputPixelFormat: known(property(player, 'video-out-params/pixelformat')),
    videoOutputPrimaries: known(property(player, 'video-out-params/primaries')),
    videoOutputTransfer: known(property(player, 'video-out-params/gamma')),
    videoOutputMatrix: known(property(player, 'video-out-params/colormatrix')),
    videoMappingMode: 'unknown',
    audioDecoder: known(property(player, 'audio-decoder')),
    audioOutputFormat: known(property(player, 'audio-out-params/format')),
    audioOutputChannelLayout: known(property(player, 'audio-out-params/channels')),
    audioOutputSampleRateHz: positiveNumber(property(player, 'audio-out-params/samplerate')),
    audioPassthrough: 'unknown',
    atmosObjectRendering: 'unknown'
  };
}
