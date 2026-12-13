import { fileIo } from '@kit.CoreFileKit';
import { display } from '@kit.ArkUI';
import { colorSpaceManager, hdrCapability } from '@kit.ArkGraphics2D';
import { media } from '@kit.MediaKit';
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export const UNKNOWN_DIAGNOSTIC_VALUE: string = 'unknown';

const SAFE_TECHNICAL_TOKEN: RegExp = /^[A-Za-z0-9][A-Za-z0-9_.:+()-]{0,79}$/;
const SAFE_INTEGER_TOKEN: RegExp = /^\d{1,7}$/;
const SAFE_MEDIA_INTEGER_TOKEN: RegExp = /^\d{1,12}$/;
const MEDIA_FILE_SUFFIX: RegExp = /\.(?:mp4|mkv|webm|mov|m4v|ts|ass|ssa|srt|vtt)$/i;

export interface MediaInputFacts {
  videoCodec: string;
  videoWidthPx: string;
  videoHeightPx: string;
  videoFrameRateHundredths: string;
  videoBitrateBps: string;
  videoProfile: string;
  videoBitDepth: string;
  videoPrimaries: string;
  videoTransfer: string;
  videoMatrix: string;
  hdrType: string;
  dolbyVisionProfile: string;
  audioCodec: string;
  audioProfile: string;
  audioChannelLayout: string;
  audioChannels: string;
  audioSampleRate: string;
}

export interface DeviceOutputFacts {
  displayHdrFormats: string;
  displayColorSpaces: string;
  windowColorSpace: string;
  activeSurfaceSignal: string;
}

export function safeDiagnosticToken(value: string | undefined): string {
  if (value === undefined) return UNKNOWN_DIAGNOSTIC_VALUE;
  const normalized: string = value.trim();
  if (normalized.length === 0 || MEDIA_FILE_SUFFIX.test(normalized) || !SAFE_TECHNICAL_TOKEN.test(normalized)) {
    return UNKNOWN_DIAGNOSTIC_VALUE;
  }
  return normalized;
}

export function safeDiagnosticTrackId(value: string | undefined): string {
  if (value === undefined) return UNKNOWN_DIAGNOSTIC_VALUE;
  const normalized: string = value.trim();
  if (normalized === 'auto' || normalized === 'no') return normalized;
  return SAFE_INTEGER_TOKEN.test(normalized) ? normalized : UNKNOWN_DIAGNOSTIC_VALUE;
}

function safeMime(value: Object | undefined, expectedType: string): string {
  if (typeof value !== 'string') return UNKNOWN_DIAGNOSTIC_VALUE;
  const normalized: string = value.trim().toLowerCase();
  const pattern: RegExp = expectedType === 'video'
    ? /^video\/[a-z0-9][a-z0-9._+-]{0,63}$/
    : /^audio\/[a-z0-9][a-z0-9._+-]{0,63}$/;
  if (!pattern.test(normalized)) return UNKNOWN_DIAGNOSTIC_VALUE;
  return normalized.replace('/', '-');
}

function safePositiveInteger(value: Object | undefined): string {
  if (typeof value === 'number' && Number.isFinite(value) && value > 0 && Math.floor(value) === value) {
    return `${value}`;
  }
  if (typeof value === 'string' && SAFE_MEDIA_INTEGER_TOKEN.test(value.trim()) && Number(value) > 0) {
    return value.trim();
  }
  return UNKNOWN_DIAGNOSTIC_VALUE;
}

function findTrackByMime(tracks: Array<media.MediaDescription> | undefined, mediaType: string): media.MediaDescription | undefined {
  if (tracks === undefined) return undefined;
  for (const track of tracks) {
    const codecMime: Object | undefined = track['codec_mime'];
    if (typeof codecMime === 'string' && codecMime.toLowerCase().startsWith(`${mediaType}/`)) return track;
  }
  return undefined;
}

function hdrTypeName(value: media.HdrType | undefined): string {
  if (value === media.HdrType.AV_HDR_TYPE_VIVID) return 'hdr-vivid';
  if (value === media.HdrType.AV_HDR_TYPE_NONE) return 'none';
  return UNKNOWN_DIAGNOSTIC_VALUE;
}

export function unknownMediaInputFacts(): MediaInputFacts {
  return {
    videoCodec: UNKNOWN_DIAGNOSTIC_VALUE,
    videoWidthPx: UNKNOWN_DIAGNOSTIC_VALUE,
    videoHeightPx: UNKNOWN_DIAGNOSTIC_VALUE,
    videoFrameRateHundredths: UNKNOWN_DIAGNOSTIC_VALUE,
    videoBitrateBps: UNKNOWN_DIAGNOSTIC_VALUE,
    videoProfile: UNKNOWN_DIAGNOSTIC_VALUE,
    videoBitDepth: UNKNOWN_DIAGNOSTIC_VALUE,
    videoPrimaries: UNKNOWN_DIAGNOSTIC_VALUE,
    videoTransfer: UNKNOWN_DIAGNOSTIC_VALUE,
    videoMatrix: UNKNOWN_DIAGNOSTIC_VALUE,
    hdrType: UNKNOWN_DIAGNOSTIC_VALUE,
    dolbyVisionProfile: UNKNOWN_DIAGNOSTIC_VALUE,
    audioCodec: UNKNOWN_DIAGNOSTIC_VALUE,
    audioProfile: UNKNOWN_DIAGNOSTIC_VALUE,
    audioChannelLayout: UNKNOWN_DIAGNOSTIC_VALUE,
    audioChannels: UNKNOWN_DIAGNOSTIC_VALUE,
    audioSampleRate: UNKNOWN_DIAGNOSTIC_VALUE
  };
}

/**
 * Reads only documented technical metadata from a separate, short-lived FD.
 * It deliberately ignores titles, names, locations, customInfo, and the URI.
 */
export async function collectMediaInputFacts(uri: string): Promise<MediaInputFacts> {
  const unknown: MediaInputFacts = unknownMediaInputFacts();
  let file: fileIo.File | undefined = undefined;
  let extractor: media.AVMetadataExtractor | undefined = undefined;
  try {
    file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    const size: number = fileIo.statSync(file.fd).size;
    if (!Number.isFinite(size) || size <= 0) return unknown;

    extractor = await media.createAVMetadataExtractor();
    extractor.fdSrc = { fd: file.fd, offset: 0, length: size };
    const metadata: media.AVMetadata = await extractor.fetchMetadata();
    const videoTrack: media.MediaDescription | undefined = findTrackByMime(metadata.tracks, 'video');
    const audioTrack: media.MediaDescription | undefined = findTrackByMime(metadata.tracks, 'audio');
    const audioRate: Object | undefined = audioTrack === undefined
      ? metadata.sampleRate
      : audioTrack['sample_rate'];

    return {
      videoCodec: videoTrack === undefined
        ? UNKNOWN_DIAGNOSTIC_VALUE
        : safeMime(videoTrack['codec_mime'], 'video'),
      videoWidthPx: videoTrack === undefined ? UNKNOWN_DIAGNOSTIC_VALUE : safePositiveInteger(videoTrack['width']),
      videoHeightPx: videoTrack === undefined ? UNKNOWN_DIAGNOSTIC_VALUE : safePositiveInteger(videoTrack['height']),
      videoFrameRateHundredths: videoTrack === undefined
        ? UNKNOWN_DIAGNOSTIC_VALUE : safePositiveInteger(videoTrack['frame_rate']),
      videoBitrateBps: videoTrack === undefined ? UNKNOWN_DIAGNOSTIC_VALUE : safePositiveInteger(videoTrack['bitrate']),
      videoProfile: UNKNOWN_DIAGNOSTIC_VALUE,
      videoBitDepth: UNKNOWN_DIAGNOSTIC_VALUE,
      videoPrimaries: UNKNOWN_DIAGNOSTIC_VALUE,
      videoTransfer: UNKNOWN_DIAGNOSTIC_VALUE,
      videoMatrix: UNKNOWN_DIAGNOSTIC_VALUE,
      hdrType: hdrTypeName(metadata.hdrType),
      dolbyVisionProfile: UNKNOWN_DIAGNOSTIC_VALUE,
      audioCodec: audioTrack === undefined
        ? UNKNOWN_DIAGNOSTIC_VALUE
        : safeMime(audioTrack['codec_mime'], 'audio'),
      audioProfile: UNKNOWN_DIAGNOSTIC_VALUE,
      audioChannelLayout: UNKNOWN_DIAGNOSTIC_VALUE,
      audioChannels: audioTrack === undefined
        ? UNKNOWN_DIAGNOSTIC_VALUE
        : safePositiveInteger(audioTrack['channel_count']),
      audioSampleRate: safePositiveInteger(audioRate)
    };
  } catch (_) {
    return unknown;
  } finally {
    if (extractor !== undefined) {
      try {
        await extractor.release();
      } catch (_) {
        // Keep the one-shot descriptor cleanup below even if extractor release fails.
      }
    }
    if (file !== undefined) {
      try {
        fileIo.closeSync(file);
      } catch (_) {
        // Metadata collection is diagnostic-only and must not affect playback.
      }
    }
  }
}

function hdrFormatName(value: hdrCapability.HDRFormat): string {
  if (value === hdrCapability.HDRFormat.NONE) return 'none';
  if (value === hdrCapability.HDRFormat.VIDEO_HLG) return 'video-hlg';
  if (value === hdrCapability.HDRFormat.VIDEO_HDR10) return 'video-hdr10';
  if (value === hdrCapability.HDRFormat.VIDEO_HDR_VIVID) return 'video-hdr-vivid';
  return UNKNOWN_DIAGNOSTIC_VALUE;
}

function colorSpaceName(value: colorSpaceManager.ColorSpace): string {
  if (value === colorSpaceManager.ColorSpace.UNKNOWN) return 'unknown';
  if (value === colorSpaceManager.ColorSpace.ADOBE_RGB_1998) return 'adobe-rgb-1998';
  if (value === colorSpaceManager.ColorSpace.DCI_P3) return 'dci-p3';
  if (value === colorSpaceManager.ColorSpace.DISPLAY_P3) return 'display-p3';
  if (value === colorSpaceManager.ColorSpace.SRGB) return 'srgb';
  if (value === colorSpaceManager.ColorSpace.BT709) return 'bt709';
  if (value === colorSpaceManager.ColorSpace.BT601_EBU) return 'bt601-ebu';
  if (value === colorSpaceManager.ColorSpace.BT601_SMPTE_C) return 'bt601-smpte-c';
  if (value === colorSpaceManager.ColorSpace.BT2020_HLG) return 'bt2020-hlg';
  if (value === colorSpaceManager.ColorSpace.BT2020_PQ) return 'bt2020-pq';
  if (value === colorSpaceManager.ColorSpace.P3_HLG) return 'p3-hlg';
  if (value === colorSpaceManager.ColorSpace.P3_PQ) return 'p3-pq';
  return UNKNOWN_DIAGNOSTIC_VALUE;
}

function joinCapabilityNames<T>(values: Array<T>, mapValue: (value: T) => string): string {
  if (values.length === 0) return 'none';
  const names: string[] = [];
  for (const value of values) {
    const name: string = mapValue(value);
    if (name !== UNKNOWN_DIAGNOSTIC_VALUE && !names.includes(name)) names.push(name);
  }
  return names.length > 0 ? names.join(',') : UNKNOWN_DIAGNOSTIC_VALUE;
}

/**
 * Display formats/color spaces are capability queries. The Window value is
 * only the app-window setting; active Surface/display signal remains unknown.
 */
export async function collectDeviceOutputFacts(context: common.UIAbilityContext): Promise<DeviceOutputFacts> {
  let displayHdrFormats: string = UNKNOWN_DIAGNOSTIC_VALUE;
  let displayColorSpaces: string = UNKNOWN_DIAGNOSTIC_VALUE;
  let windowColorSpace: string = UNKNOWN_DIAGNOSTIC_VALUE;
  try {
    const currentDisplay: display.Display = display.getDefaultDisplaySync();
    displayHdrFormats = joinCapabilityNames(currentDisplay.hdrFormats, hdrFormatName);
    displayColorSpaces = joinCapabilityNames(currentDisplay.colorSpaces, colorSpaceName);
  } catch (_) {
    // API availability is guarded at runtime; unavailable data stays unknown.
  }
  try {
    const appWindow: window.Window = await window.getLastWindow(context);
    const currentColorSpace: window.ColorSpace = appWindow.getWindowColorSpace();
    if (currentColorSpace === window.ColorSpace.DEFAULT) windowColorSpace = 'default';
    else if (currentColorSpace === window.ColorSpace.WIDE_GAMUT) windowColorSpace = 'wide-gamut';
  } catch (_) {
    // Window color space does not establish the active video Surface signal.
  }
  return {
    displayHdrFormats,
    displayColorSpaces,
    windowColorSpace,
    activeSurfaceSignal: UNKNOWN_DIAGNOSTIC_VALUE
  };
}

export function formatMediaInputFacts(facts: MediaInputFacts): string {
  return `videoCodec=${facts.videoCodec} videoWidthPx=${facts.videoWidthPx} videoHeightPx=${facts.videoHeightPx} ` +
    `videoFrameRateHundredths=${facts.videoFrameRateHundredths} videoBitrateBps=${facts.videoBitrateBps} ` +
    `videoProfile=${facts.videoProfile} videoBitDepth=${facts.videoBitDepth} ` +
    `primaries=${facts.videoPrimaries} transfer=${facts.videoTransfer} matrix=${facts.videoMatrix} ` +
    `hdrType=${facts.hdrType} dolbyVisionProfile=${facts.dolbyVisionProfile} ` +
    `audioCodec=${facts.audioCodec} audioProfile=${facts.audioProfile} ` +
    `audioChannelLayout=${facts.audioChannelLayout} audioChannels=${facts.audioChannels} ` +
    `audioSampleRate=${facts.audioSampleRate}`;
}

export function formatDeviceOutputFacts(facts: DeviceOutputFacts): string {
  return `displayHdrCapabilities=${facts.displayHdrFormats} displayColorSpaceCapabilities=${facts.displayColorSpaces} ` +
    `windowColorSpace=${facts.windowColorSpace} activeSurfaceSignal=${facts.activeSurfaceSignal}`;
}
