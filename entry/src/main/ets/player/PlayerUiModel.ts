
import type { AudioChannelMode, AudioEffectPreset } from '../data/PreferencesModel.ts';

export const DEFAULT_CONTROL_SLIDER_PERCENT: number = 50;

export function supportsBackgroundPlayback(engineId: string | undefined): boolean {
  return engineId === 'avplayer' || engineId === 'mpv';
}

export function clampZoomScale(scale: number): number {
  return Math.max(0.5, Math.min(4, scale));
}

// Release-only: gently snaps zoom near 1x (0.97..1.03) back to 1x while allowing shrunk 0.5..0.96 to stay.
export function snapZoomScale(scale: number): number {
  if (!Number.isFinite(scale)) return 1;
  const clamped: number = clampZoomScale(scale);
  return clamped >= 0.97 && clamped <= 1.03 ? 1 : clamped;
}

// overflow = viewport size * (scale - 1); pan is limited to half of it each way.
export function clampPan(offset: number, overflow: number): number {
  const limit: number = Math.max(0, overflow / 2);
  return Math.max(-limit, Math.min(limit, offset));
}

// Free pan bounds: keeps enlarged video covering the canvas edge, and lets shrunk video move within the canvas.
export function clampFreePan(offset: number, canvasSize: number, scale: number): number {
  if (!Number.isFinite(offset) || !Number.isFinite(canvasSize) || canvasSize <= 0) return 0;
  const safeScale: number = Number.isFinite(scale) ? clampZoomScale(scale) : 1;
  const limit: number = safeScale > 1
    ? canvasSize * (safeScale - 1) / 2
    : Math.max(canvasSize * (1 - safeScale) / 2, canvasSize * 0.35);
  return Math.max(-limit, Math.min(limit, offset));
}

// New pan after zooming fromScale -> toScale so the point under `anchor` stays put (scale about `center`).
export function zoomAnchorPan(pan: number, anchor: number, center: number, fromScale: number, toScale: number): number {
  const d: number = anchor - center;
  return d - (d - pan) * toScale / fromScale;
}

export const AUDIO_DELAY_MIN_MS: number = -5000;
export const AUDIO_DELAY_MAX_MS: number = 5000;
export const AUDIO_DELAY_STEP_MS: number = 50;

export function clampAudioDelayMs(delayMs: number): number {
  return Math.max(AUDIO_DELAY_MIN_MS, Math.min(AUDIO_DELAY_MAX_MS, Math.round(delayMs / AUDIO_DELAY_STEP_MS) * AUDIO_DELAY_STEP_MS));
}

export function audioDelaySeconds(delayMs: number): number {
  return clampAudioDelayMs(delayMs) / 1000;
}

export type VideoMirrorMode = 'none' | 'horizontal' | 'vertical';
export type VideoRotateDeg = 0 | 90 | 180 | 270;

export interface MpvVideoColor {
  readonly brightness: number;
  readonly contrast: number;
  readonly saturation: number;
  readonly gamma: number;
}

export const DEFAULT_MPV_VIDEO_COLOR: MpvVideoColor = {
  brightness: 0,
  contrast: 0,
  saturation: 0,
  gamma: 0
};

export function isDefaultMpvVideoColor(c: MpvVideoColor): boolean {
  return c.brightness === 0 && c.contrast === 0 && c.saturation === 0 && c.gamma === 0;
}

export interface MpvPlaybackAudio {
  readonly boostPercent: number;
  readonly gainPercent: number;
  readonly nightMode: boolean;
  readonly effectPreset: AudioEffectPreset;
  readonly channelMode: AudioChannelMode;
  readonly pitchCorrection: boolean;
}

export const DEFAULT_MPV_PLAYBACK_AUDIO: MpvPlaybackAudio = {
  boostPercent: 100,
  gainPercent: 100,
  nightMode: false,
  effectPreset: 'off',
  channelMode: 'auto',
  pitchCorrection: true
};

/** The app volume handles 0..100; MPV applies software gain above 100. */
export function mpvVolumeGain(sliderPercent: number, maxPercent: number): number {
  return Math.max(100, Math.min(maxPercent, Math.round(sliderPercent)));
}

export function boostedSliderValue(appPercent: number | undefined, gainPercent: number): number | undefined {
  return appPercent === undefined ? undefined : (appPercent >= 100 ? gainPercent : appPercent);
}

export function abLoopRange(firstMs: number, secondMs: number): { aMs: number; bMs: number } {
  return { aMs: Math.min(firstMs, secondMs), bMs: Math.max(firstMs, secondMs) };
}

export function formatMpvFps(fps: number): string {
  return Number.isFinite(fps) && fps > 0 ? `${fps.toFixed(3).replace(/\.?0+$/, '')} fps` : '--';
}

export type PlaybackTapFeedback = '' | 'play' | 'pause';

export function doubleTapPlaybackFeedback(previousPhase: string, phase: string): PlaybackTapFeedback {
  const wasPlaying: boolean = previousPhase === 'playing' || previousPhase === 'buffering';
  if (wasPlaying && phase === 'paused') return 'pause';
  return !wasPlaying && phase === 'playing' ? 'play' : '';
}

export function formatScreenRefreshRate(currentHz: number, maxHz: number): string {
  if (currentHz <= 0) return '--';
  return currentHz === maxHz ? `${currentHz}Hz` : `${currentHz}/${maxHz}Hz`;
}

export interface PlayerInfoMediaLike {
  readonly videoCodec: string;
  readonly videoWidthPx: number | 'unknown';
  readonly videoHeightPx: number | 'unknown';
  readonly videoFrameRateHundredths?: number | 'unknown';
  readonly videoBitrateBps?: number | 'unknown';
  readonly videoPrimaries?: string;
  readonly videoTransfer?: string;
  readonly videoMatrix?: string;
  readonly hdrType: string;
  readonly dolbyVisionProfile?: string;
  readonly audioCodec?: string;
  readonly audioProfile?: string;
}

export interface PlayerInfoOutputLike {
  readonly hardwareDecodeEnabled: boolean | 'unknown';
  readonly videoDecoder: string;
  readonly videoOutputPrimaries?: string;
  readonly videoOutputTransfer?: string;
  readonly videoOutputMatrix?: string;
}

export type VideoAspectMode = 'fit' | 'fill' | 'wide';

export const PLAYBACK_SPEEDS: ReadonlyArray<number> = [0.5, 0.75, 1, 1.25, 1.5, 2];
export const EXTENDED_PLAYBACK_SPEEDS: ReadonlyArray<number> = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3];
export const SLEEP_END_OF_EPISODE: number = -1;

export function playlistEpisodeLabel(displayTitle?: string): string | undefined {
  if (!displayTitle) return undefined;
  const match = /(?:^| · )((?:S\d+|特别篇 )?E\d+(?: · .+)?$)/.exec(displayTitle);
  return match?.[1];
}

export function formatSpeed(rate: number): string {
  return `${rate}×`;
}

export function aspectLabel(mode: VideoAspectMode): string {
  if (mode === 'fill') return '填充';
  if (mode === 'wide') return '放大';
  return '适应';
}

export function showsLoading(phase: string): boolean {
  return phase === 'opening' || phase === 'buffering';
}

export function canSeekByGesture(durationMs: number): boolean {
  return Number.isFinite(durationMs) && durationMs > 0;
}

export function compactBottomBar(widthVp: number): boolean {
  return widthVp < 600;
}

export function showsEnhanceButton(widthVp: number, pipSupported: boolean): boolean {
  // With PiP, the four 48vp buttons and three 12vp gaps require 228vp on each
  // side of the 184vp transport controls, plus 32vp of outer padding.
  return pipSupported ? widthVp >= 672 : !compactBottomBar(widthVp);
}

export type PlayerErrorKind = 'use-mpv' | 'network' | 'other';

export function errorSummary(kind: PlayerErrorKind): string {
  if (kind === 'use-mpv') return 'AVPlayer 无法播放这个视频';
  if (kind === 'network') return '网络连接中断';
  return '无法播放这个视频';
}

export function formatBitrate(bps: number | 'unknown' | undefined): string {
  if (typeof bps !== 'number' || !Number.isFinite(bps) || bps <= 0) return '';
  if (bps >= 1000000) return `${(bps / 1000000).toFixed(1).replace(/\.0$/, '')} Mbps`;
  if (bps >= 1000) return `${Math.round(bps / 1000)} kbps`;
  return `${Math.round(bps)} bps`;
}

export function formatFrameRate(hundredths: number | 'unknown' | undefined): string {
  if (typeof hundredths !== 'number' || !Number.isFinite(hundredths) || hundredths <= 0) return '';
  return `${(hundredths / 100).toFixed(2).replace(/0+$/, '').replace(/\.$/, '')} fps`;
}

export function formatGamutName(primaries: string | undefined): string {
  if (primaries === undefined || primaries === 'unknown') return '';
  const p: string = primaries.toLowerCase();
  if (p.includes('2020')) return 'BT.2020';
  if (p.includes('709')) return 'BT.709';
  if (p.includes('p3')) return 'Display P3';
  if (p.includes('601')) return 'BT.601';
  return primaries.toUpperCase();
}

function resolveDynamicRangeTag(state: PlayerInfoStateLike): string {
  const input = state.mediaPlaybackInfo;
  const output = state.outputInfo;
  const inputTransfer: string = (input.videoTransfer ?? 'unknown').toLowerCase();
  const outputTransfer: string = (output.videoOutputTransfer ?? 'unknown').toLowerCase();
  const transfer: string = inputTransfer.length > 0 && inputTransfer !== 'unknown'
    ? inputTransfer
    : outputTransfer;
  if (input.hdrType === 'dolby-vision' ||
    input.videoMatrix?.toLowerCase() === 'dolbyvision' ||
    output.videoOutputMatrix?.toLowerCase() === 'dolbyvision' ||
    (input.dolbyVisionProfile !== undefined && input.dolbyVisionProfile !== '' && input.dolbyVisionProfile !== 'unknown')) {
    return 'Dolby Vision';
  }
  if (input.hdrType === 'hdr-vivid') return 'HDR Vivid';
  if (transfer === 'pq' || transfer === 'smpte2084') return 'HDR10';
  if (transfer === 'hlg' || transfer === 'arib-std-b67') return 'HLG';
  if (transfer === 'bt.1886' || transfer === 'srgb' || transfer === 'gamma2.2' ||
    transfer === 'gamma2.4' || transfer === 'linear') {
    return 'SDR';
  }
  return '';
}

/** True when the video source is confirmed as HDR (Dolby Vision / HDR Vivid / PQ / HLG). */
export function isHdrVideoSource(state?: PlayerInfoStateLike): boolean {
  if (state === undefined) return false;
  const range: string = resolveDynamicRangeTag(state);
  return range === 'Dolby Vision' || range === 'HDR Vivid' || range === 'HDR10' || range === 'HLG';
}

/** Derives a verified dynamic-range & color-gamut tag (e.g. "HDR10 · BT.2020", "HLG · BT.2020", "SDR · BT.709"). */
export function formatColorGamutTag(state: PlayerInfoStateLike): string {
  const input = state.mediaPlaybackInfo;
  const output = state.outputInfo;
  const inputGamut: string = formatGamutName(input.videoPrimaries);
  const gamut: string = inputGamut.length > 0 ? inputGamut : formatGamutName(output.videoOutputPrimaries);
  const range: string = resolveDynamicRangeTag(state);
  const parts: Array<string> = [];
  if (range.length > 0) parts.push(range);
  if (gamut.length > 0) parts.push(gamut);
  return parts.join(' · ');
}

export function formatAudioCodecBadge(codec: string = '', profile: string = ''): string {
  if (/\b(?:atmos|joc)\b/i.test(codec + ' ' + profile)) return 'Dolby Atmos';
  switch (codec.trim().toLowerCase()) {
    case 'truehd': return 'TrueHD';
    case 'eac3': case 'e-ac-3': return 'Dolby Digital+';
    case 'ac3': case 'ac-3': return 'Dolby Digital';
    case 'dts': return 'DTS';
    default: return '';
  }
}

export function formatAudioBadge(state: PlayerInfoStateLike): string {
  return formatAudioCodecBadge(state.mediaPlaybackInfo.audioCodec, state.mediaPlaybackInfo.audioProfile);
}

/** PiP transfers the whole surface, so keep letterboxing in the surrounding Stack. */
export function fittedSurface(videoW: number | 'unknown', videoH: number | 'unknown',
  viewW: number, viewH: number): { width: number; height: number } {
  if (typeof videoW !== 'number' || typeof videoH !== 'number' || videoW <= 0 || videoH <= 0) {
    return { width: viewW, height: viewH };
  }
  return { width: Math.min(viewW, viewH * videoW / videoH), height: Math.min(viewH, viewW * videoH / videoW) };
}

/** Scale factor for VideoAspectMode. 'fill' covers the screen using known video/container aspect ratios. */
export function videoScaleForMode(mode: VideoAspectMode, videoW: number | 'unknown', videoH: number | 'unknown',
  viewW: number, viewH: number): number {
  if (mode === 'fit') return 1;
  if (mode === 'wide') return 1.15;
  if (typeof videoW === 'number' && typeof videoH === 'number' && videoW > 0 && videoH > 0 && viewW > 0 && viewH > 0) {
    const videoRatio: number = videoW / videoH;
    const viewRatio: number = viewW / viewH;
    const cover: number = videoRatio > viewRatio ? videoRatio / viewRatio : viewRatio / videoRatio;
    return Math.max(1, Math.min(2.5, Number(cover.toFixed(3))));
  }
  return 1.25;
}

/** Content size for the PiP window: the video's known size, else 16:9. */
export function pipContentSize(videoW: number | 'unknown', videoH: number | 'unknown'): { width: number; height: number } {
  if (typeof videoW === 'number' && typeof videoH === 'number' && videoW > 0 && videoH > 0) return { width: videoW, height: videoH };
  return { width: 1920, height: 1080 };
}

export interface PlayerInfoStateLike {
  readonly engineId: string | undefined;
  readonly mediaPlaybackInfo: PlayerInfoMediaLike;
  readonly outputInfo: PlayerInfoOutputLike;
}

export type PlayerMenuRoot = 'none' | 'subtitle' | 'audio' | 'engine' | 'speed' | 'orientation' | 'playlist' | 'enhance' | 'more';

export function decodeLabel(hw: boolean | 'unknown'): string {
  if (hw === 'unknown') return '未知';
  return hw ? '硬解' : '软解';
}
export type PlayerMenuSubPage = 'none' | 'subtitle-tracks' | 'audio-tracks' | 'subtitle-external' | 'subtitle-online' | 'subtitle-style' | 'subtitle-secondary' | 'more-info' | 'more-enhance' | 'more-chapters' | 'more-intro-outro' | 'more-sound' | 'more-picture' | 'more-color' | 'more-tools' | 'more-quality' | 'more-vod-route';

export interface PlayerChapter {
  readonly index: number;
  readonly title: string;
  readonly timeMs: number;
}

export function activeChapterIndex(chapters: ReadonlyArray<PlayerChapter>, positionMs: number): number {
  for (let i: number = chapters.length - 1; i >= 0; i--) {
    if (positionMs >= chapters[i].timeMs) return chapters[i].index;
  }
  return -1;
}

export interface ChapterSnapResult {
  readonly timeMs: number;
  readonly snappedChapter?: PlayerChapter;
}

export function snapSeekToChapter(
  targetMs: number,
  durationMs: number,
  chapters: ReadonlyArray<PlayerChapter>,
  trackWidthVp: number,
  thresholdVp: number = 10,
  currentSnappedIndex: number = -1,
  exitThresholdVp: number = 16
): ChapterSnapResult {
  if (durationMs <= 0 || chapters.length === 0) {
    return { timeMs: Math.max(0, Math.min(durationMs, targetMs)) };
  }
  const thresholdMs: number = trackWidthVp > 0
    ? (thresholdVp / trackWidthVp) * durationMs
    : Math.min(15000, Math.max(2000, durationMs * 0.015));
  const exitThresholdMs: number = trackWidthVp > 0
    ? (exitThresholdVp / trackWidthVp) * durationMs
    : thresholdMs * 1.6;
  if (currentSnappedIndex >= 0) {
    const currentChapter: PlayerChapter | undefined = chapters.find(
      (chapter: PlayerChapter): boolean =>
        chapter.index === currentSnappedIndex && chapter.timeMs >= 0 && chapter.timeMs < durationMs
    );
    if (currentChapter !== undefined && Math.abs(currentChapter.timeMs - targetMs) <= exitThresholdMs) {
      return { timeMs: currentChapter.timeMs, snappedChapter: currentChapter };
    }
  }
  let best: PlayerChapter | undefined = undefined;
  let bestDist: number = Number.POSITIVE_INFINITY;
  for (let i: number = 0; i < chapters.length; i++) {
    const chapter: PlayerChapter = chapters[i];
    if (chapter.timeMs < 0 || chapter.timeMs >= durationMs) continue;
    const dist: number = Math.abs(chapter.timeMs - targetMs);
    if (dist <= thresholdMs && dist < bestDist) {
      bestDist = dist;
      best = chapter;
    }
  }
  if (best !== undefined) {
    return { timeMs: best.timeMs, snappedChapter: best };
  }
  return { timeMs: targetMs };
}

export interface MpvRenderStats {
  readonly sourceRes: string;
  readonly outputRes: string;
  readonly sourceFps: string;
  readonly filterFps: string;
  readonly displayFps: string;
  readonly estimatedDisplayFps: string;
  readonly videoBitrate: string;
  readonly audioBitrate: string;
  readonly droppedFrames: number;
  readonly hwdecCurrent: string;
  readonly activeShaderCount: number;
  readonly interpolationActive: boolean;
  readonly gpuBackend?: string;
}

export interface SystemPerfStats {
  readonly appCpuPercent: number;
  readonly systemCpuPercent: number;
  readonly gpuMemoryMb: number;
  readonly rssMemoryMb: number;
}

function formatPerfMetric(value: number, unit: string): string {
  return Number.isFinite(value) && value >= 0 ? `${Math.round(value)}${unit}` : '--';
}

export function formatSystemPerfCpuLine(perf: SystemPerfStats | undefined): string {
  if (perf === undefined) return 'CPU 应用 -- · 系统 --';
  return `CPU 应用 ${formatPerfMetric(perf.appCpuPercent, '%')} · 系统 ${formatPerfMetric(perf.systemCpuPercent, '%')}`;
}

export function formatSystemPerfMemLine(perf: SystemPerfStats | undefined): string {
  if (perf === undefined) return '显存 -- · 内存 --';
  return `显存 ${formatPerfMetric(perf.gpuMemoryMb, ' MB')} · 内存 ${formatPerfMetric(perf.rssMemoryMb, ' MB')}`;
}

export interface PlayerMenuState {
  readonly root: PlayerMenuRoot;
  readonly subPage: PlayerMenuSubPage;
}

export interface MenuBackResult {
  readonly next: PlayerMenuState;
  readonly consumed: boolean;
}

export const CLOSED_MENU: PlayerMenuState = { root: 'none', subPage: 'none' };

export function toggleMenuRoot(current: PlayerMenuState, target: PlayerMenuRoot): PlayerMenuState {
  if (target === 'none' || current.root === target) return CLOSED_MENU;
  return { root: target, subPage: 'none' };
}

export function openMenuSubPage(current: PlayerMenuState, subPage: PlayerMenuSubPage): PlayerMenuState {
  if (current.root === 'none') return CLOSED_MENU;
  return { root: current.root, subPage };
}

export function stepBackMenu(current: PlayerMenuState): MenuBackResult {
  if (current.subPage === 'more-color') {
    return { next: { root: current.root, subPage: 'more-picture' }, consumed: true };
  }
  if (current.subPage === 'subtitle-online') {
    return { next: { root: 'subtitle', subPage: 'subtitle-external' }, consumed: true };
  }
  if (current.subPage === 'subtitle-tracks') {
    return { next: { root: 'subtitle', subPage: 'none' }, consumed: true };
  }
  if (current.subPage === 'audio-tracks') {
    return { next: { root: 'audio', subPage: 'none' }, consumed: true };
  }
  if (current.subPage !== 'none') {
    return { next: { root: current.root, subPage: 'none' }, consumed: true };
  }
  if (current.root !== 'none') {
    return { next: CLOSED_MENU, consumed: true };
  }
  return { next: CLOSED_MENU, consumed: false };
}

/** Concise one-line playback info shown under the title: engine · resolution · fps · codec · bitrate · decode mode (no duplicate color tag). */
export function formatPlayerInfoLine(state: PlayerInfoStateLike): string {
  const parts: Array<string> = [];
  if (state.engineId === 'mpv') parts.push('MPV');
  else if (state.engineId === 'avplayer') parts.push('AVPlayer');
  const input = state.mediaPlaybackInfo;
  const output = state.outputInfo;
  if (input.videoWidthPx !== 'unknown' && input.videoHeightPx !== 'unknown') {
    parts.push(`${input.videoWidthPx}×${input.videoHeightPx}`);
  }
  const fps: string = formatFrameRate(input.videoFrameRateHundredths);
  if (fps.length > 0) parts.push(fps);
  if (input.videoCodec !== 'unknown') {
    parts.push(input.videoCodec.replace('video-', '').toUpperCase());
  }
  const bitrate: string = formatBitrate(input.videoBitrateBps);
  if (bitrate.length > 0) parts.push(bitrate);
  if (output.hardwareDecodeEnabled === true) {
    parts.push(output.videoDecoder === 'unknown' ? '硬解' : `硬解 ${output.videoDecoder}`);
  } else if (output.hardwareDecodeEnabled === false) {
    parts.push('软解');
  }
  return parts.join(' · ');
}

export type TapZone = 'left' | 'center' | 'right';

export function classifyTapZone(xVp: number, widthVp: number): TapZone {
  if (widthVp <= 0) return 'center';
  const ratio: number = xVp / widthVp;
  if (ratio < 1 / 3) return 'left';
  if (ratio > 2 / 3) return 'right';
  return 'center';
}

export const SYSTEM_EDGE_GUARD_VP: number = 24;

/** True when a touch starts inside the system back/multitask edge strip and must not be captured by player gestures. */
export function isSystemEdgeGuard(xVp: number, yVp: number, widthVp: number, heightVp: number,
  edgeVp: number = SYSTEM_EDGE_GUARD_VP, topEdgeVp?: number, bottomEdgeVp?: number,
  leftEdgeVp?: number, rightEdgeVp?: number): boolean {
  if (widthVp <= 0 || heightVp <= 0) return true;
  const topGuard: number = Math.max(edgeVp, topEdgeVp ?? edgeVp);
  const bottomGuard: number = Math.max(edgeVp, bottomEdgeVp ?? edgeVp);
  const leftGuard: number = Math.max(edgeVp, leftEdgeVp ?? edgeVp);
  const rightGuard: number = Math.max(edgeVp, rightEdgeVp ?? edgeVp);
  return xVp < leftGuard || xVp > widthVp - rightGuard || yVp < topGuard || yVp > heightVp - bottomGuard;
}

/** Maps a vertical drag (negative deltaY = upward = increase) to an integer percentage clamped to [0, maxPercent]. */
export function verticalSlidePercent(startPercent: number, deltaYVp: number, heightVp: number, maxPercent: number = 100): number {
  const safeHeight: number = heightVp > 0 ? heightVp : 400;
  // Dragging across 60% of the screen height changes the value by 100 percentage points.
  const deltaPercent: number = (-deltaYVp / (safeHeight * 0.6)) * 100;
  return Math.max(0, Math.min(maxPercent, Math.round(startPercent + deltaPercent)));
}

/** Maps a horizontal drag across the player width to a signed seek offset in milliseconds. */
export function horizontalSeekOffsetMs(deltaXVp: number, widthVp: number, durationMs: number): number {
  if (widthVp <= 0 || durationMs <= 0) return 0;
  // Full-width drag spans at most 120s (or the whole video if shorter).
  const spanMs: number = Math.min(durationMs, 120000);
  return Math.round((deltaXVp / widthVp) * spanMs);
}
