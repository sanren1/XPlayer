import { display } from '@kit.ArkUI';
import { fileIo } from '@kit.CoreFileKit';
import { AudioTrack, Player, SubtitleTrack, VideoTrack } from '@mpv-ohos/mpv-arkts';
import {
  AppPreferences, AudioChannelMode, AudioEffectPreset, DebandMode, DecodeMode, DeinterlaceMode,
  InterpolationMode, MpvGpuBackend, mpvHwdecValue, resolveSdrToHdrProfile, SdrToHdrMode, SdrToHdrProfile,
  SUBTITLE_FONT_SIZE_DEFAULT, ToneMappingMode, withPreferences
} from '../data/PreferencesModel';
import {
  audioDelaySeconds, clampAudioDelayMs, DEFAULT_MPV_VIDEO_COLOR, formatBitrate, formatMpvFps,
  formatScreenRefreshRate, MpvRenderStats, MpvVideoColor, PlayerChapter, VideoAspectMode, VideoRotateDeg
} from './PlayerUiModel';
import { DEFAULT_MPV_PLAYBACK_AUDIO, MpvPlaybackAudio, mpvVolumeGain } from './PlayerUiModel';
import {
  TrackDescriptor,
  TrackSubtitleCommandContext,
  TrackSubtitleCommandPort,
  TrackSubtitleCommandResult
} from './TrackSubtitleModel';
import { mapMpvTracks, mpvOpaqueTrackId, MpvTrackLike, MpvTrackMapping } from './MpvTrackSubtitleModel';
import { MpvExternalAudio } from './MpvExternalAudio';
import { MediaItem } from '../media/MediaItem';
import { SubtitleLanguagePreference } from '../data/PreferencesModel';
import { preferredSidecar, SiblingAudioFile, subtitleLangCode } from '../media/LocalSubtitleDiscovery';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';

const DISPLAY_FPS_OVERRIDE: string = 'options/display-fps-override';

interface ScreenRefreshRates {
  readonly currentHz: number;
  readonly maxHz: number;
}

export interface MpvTrackSnapshot {
  readonly hasDiscoveredTracks: boolean;
  readonly audio: ReadonlyArray<TrackDescriptor>;
  readonly externalAudio: ReadonlyArray<TrackDescriptor>;
  readonly subtitles: ReadonlyArray<TrackDescriptor>;
}

export type MpvTrackSnapshotListener = (snapshot: MpvTrackSnapshot | undefined) => void;

export function buildAudioFilterChain(nightMode: boolean, effectPreset: AudioEffectPreset): string {
  const parts: Array<string> = [];
  if (nightMode) parts.push('dynaudnorm');
  if (effectPreset === 'vocal') {
    parts.push('lavfi=[equalizer=f=300:t=q:w=1:g=-2,equalizer=f=1200:t=q:w=1.2:g=4,equalizer=f=3200:t=q:w=1.2:g=3]');
  } else if (effectPreset === 'cinema') {
    parts.push('lavfi=[equalizer=f=80:t=q:w=1:g=3,equalizer=f=1200:t=q:w=1.2:g=2,equalizer=f=8000:t=q:w=1:g=2]');
  } else if (effectPreset === 'bass') {
    parts.push('lavfi=[equalizer=f=70:t=q:w=1:g=5,equalizer=f=150:t=q:w=1:g=3]');
  }
  return parts.join(',');
}

function clampVideoColorValue(value: number): number {
  return Math.max(-50, Math.min(50, Math.round(value)));
}

/**
 * Adapter for the verified mpv-arkts track API. The page sees opaque IDs and
 * never receives the Player object or calls the engine directly.
 */
export class MpvTrackSubtitlePort implements TrackSubtitleCommandPort {
  private player: Player | undefined = undefined;
  private commandContext: TrackSubtitleCommandContext | undefined = undefined;
  private listener: MpvTrackSnapshotListener | undefined = undefined;
  private readonly externalAudio: MpvExternalAudio = new MpvExternalAudio();
  private chapterListener: (() => void) | undefined = undefined;
  private audioById: Map<string, AudioTrack> = new Map<string, AudioTrack>();
  private subtitleById: Map<string, SubtitleTrack> = new Map<string, SubtitleTrack>();
  /** Held until mpv has been replaced or the owning PlayerPage releases. */
  private externalSubtitleFiles: Array<fileIo.File> = [];
  private externalSubtitleFileByRawId: Map<string, fileIo.File> = new Map<string, fileIo.File>();
  private externalSubtitleRawIds: Set<string> = new Set<string>();
  private secondarySubtitleRawId: string = '';
  private videoName: string = '';
  private autoSubtitleFiles: Array<fileIo.File> = [];
  private preferredDecodeMode: DecodeMode = 'auto';
  private gpuBackendLabel: string = 'OpenGL';
  private subtitleStylePrefs: AppPreferences | undefined = undefined;
  private subtitleFontsDir: string = '';
  private pendingSubPos: number = 100;
  private pendingSubAssOverride: 'no' | 'yes' | 'force' = 'no';
  private pendingSubCodepage: string = 'auto';
  private pendingShaderPaths: Array<string> = [];
  private pendingInterpolation: InterpolationMode = 'off';
  private pendingDeband: DebandMode = 'off';
  private pendingSdrToHdr: SdrToHdrMode = 'off';
  private sourceIsHdr: boolean = false;
  private sdrToHdrActiveInMpv: boolean = false;
  private pendingToneMapping: ToneMappingMode = 'auto';
  private pendingDeinterlace: DeinterlaceMode = 'auto';
  private videoColor: MpvVideoColor = DEFAULT_MPV_VIDEO_COLOR;
  private videoRotate: VideoRotateDeg = 0;
  private pendingAspectMode: VideoAspectMode = 'fit';
  private pendingZoomScale: number = 1;
  private pendingPanXNorm: number = 0;
  private pendingPanYNorm: number = 0;
  private playbackAudio: MpvPlaybackAudio = DEFAULT_MPV_PLAYBACK_AUDIO;
  private displayListening: boolean = false;
  private readonly onDisplayChange: Callback<number> = (_id: number): void => this.applyDisplayFpsOverride();

  setGpuBackend(backend: MpvGpuBackend | undefined): void {
    this.gpuBackendLabel = backend === 'vulkan' ? 'Vulkan' : 'OpenGL';
  }

  setPreferredDecodeMode(mode: DecodeMode): void {
    this.preferredDecodeMode = mode;
  }

  setGlslShaders(paths: ReadonlyArray<string>): boolean {
    this.pendingShaderPaths = paths.slice();
    const player: Player | undefined = this.player;
    if (player === undefined) return false;
    try {
      player.native.command(['change-list', 'glsl-shaders', 'clr', '']);
      for (const path of paths) {
        if (path.length > 0) player.native.command(['change-list', 'glsl-shaders', 'append', path]);
      }
      return true;
    } catch (_) {
      try {
        player.native.setProperty('glsl-shaders', paths.join(':'));
        return true;
      } catch (_) {
        return false;
      }
    }
  }

  resetPlaybackAudio(prefs: AppPreferences): MpvPlaybackAudio {
    this.playbackAudio = {
      boostPercent: prefs.volumeBoostPercent ?? 100,
      gainPercent: 100,
      nightMode: prefs.nightMode ?? false,
      effectPreset: prefs.audioEffectPreset ?? 'off',
      channelMode: prefs.audioChannelMode ?? 'auto',
      pitchCorrection: prefs.audioPitchCorrection ?? true
    };
    this.applyPlaybackAudio();
    return this.playbackAudio;
  }

  setVolumeBoost(boostPercent: number): MpvPlaybackAudio {
    this.playbackAudio = {
      boostPercent,
      gainPercent: mpvVolumeGain(this.playbackAudio.gainPercent, boostPercent),
      nightMode: this.playbackAudio.nightMode,
      effectPreset: this.playbackAudio.effectPreset,
      channelMode: this.playbackAudio.channelMode,
      pitchCorrection: this.playbackAudio.pitchCorrection
    };
    this.applyVolumeGain(true);
    return this.playbackAudio;
  }

  setVolumeGain(sliderPercent: number): MpvPlaybackAudio {
    const gainPercent: number = mpvVolumeGain(sliderPercent, this.playbackAudio.boostPercent);
    if (gainPercent === this.playbackAudio.gainPercent) return this.playbackAudio;
    this.playbackAudio = {
      boostPercent: this.playbackAudio.boostPercent,
      gainPercent,
      nightMode: this.playbackAudio.nightMode,
      effectPreset: this.playbackAudio.effectPreset,
      channelMode: this.playbackAudio.channelMode,
      pitchCorrection: this.playbackAudio.pitchCorrection
    };
    this.applyVolumeGain(false);
    return this.playbackAudio;
  }

  setNightMode(nightMode: boolean): MpvPlaybackAudio {
    this.playbackAudio = {
      boostPercent: this.playbackAudio.boostPercent,
      gainPercent: this.playbackAudio.gainPercent,
      nightMode,
      effectPreset: this.playbackAudio.effectPreset,
      channelMode: this.playbackAudio.channelMode,
      pitchCorrection: this.playbackAudio.pitchCorrection
    };
    this.applyAudioFilters();
    return this.playbackAudio;
  }

  setAudioEffectPreset(preset: AudioEffectPreset): MpvPlaybackAudio {
    this.playbackAudio = {
      boostPercent: this.playbackAudio.boostPercent,
      gainPercent: this.playbackAudio.gainPercent,
      nightMode: this.playbackAudio.nightMode,
      effectPreset: preset,
      channelMode: this.playbackAudio.channelMode,
      pitchCorrection: this.playbackAudio.pitchCorrection
    };
    this.applyAudioFilters();
    return this.playbackAudio;
  }

  setAudioChannelMode(mode: AudioChannelMode): MpvPlaybackAudio {
    this.playbackAudio = {
      boostPercent: this.playbackAudio.boostPercent,
      gainPercent: this.playbackAudio.gainPercent,
      nightMode: this.playbackAudio.nightMode,
      effectPreset: this.playbackAudio.effectPreset,
      channelMode: mode,
      pitchCorrection: this.playbackAudio.pitchCorrection
    };
    this.applyAudioChannels();
    return this.playbackAudio;
  }

  setAudioPitchCorrection(enabled: boolean): MpvPlaybackAudio {
    this.playbackAudio = {
      boostPercent: this.playbackAudio.boostPercent,
      gainPercent: this.playbackAudio.gainPercent,
      nightMode: this.playbackAudio.nightMode,
      effectPreset: this.playbackAudio.effectPreset,
      channelMode: this.playbackAudio.channelMode,
      pitchCorrection: enabled
    };
    this.applyAudioPitchCorrection();
    return this.playbackAudio;
  }

  private applyVolumeGain(applyCeiling: boolean): void {
    const player: Player | undefined = this.player;
    if (player === undefined) return;
    try {
      if (applyCeiling) player.native.setProperty('volume-max', this.playbackAudio.boostPercent);
      player.native.setProperty('volume', this.playbackAudio.gainPercent);
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  private applyAudioFilters(): void {
    try {
      this.player?.native.setProperty('af', buildAudioFilterChain(this.playbackAudio.nightMode, this.playbackAudio.effectPreset));
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  private applyAudioChannels(): void {
    const player: Player | undefined = this.player;
    if (player === undefined) return;
    const stereo: boolean = this.playbackAudio.channelMode === 'stereo';
    try {
      player.native.setProperty('audio-channels', stereo ? 'stereo' : 'auto-safe');
      player.native.setProperty('audio-normalize-downmix', stereo ? 'yes' : 'no');
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  private applyAudioPitchCorrection(): void {
    try {
      this.player?.native.setProperty('audio-pitch-correction', this.playbackAudio.pitchCorrection ? 'yes' : 'no');
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  private applyPlaybackAudio(): void {
    this.applyVolumeGain(true);
    this.applyAudioFilters();
    this.applyAudioChannels();
    this.applyAudioPitchCorrection();
  }

  setDeband(mode: DebandMode): void {
    this.pendingDeband = mode;
    this.applyDeband();
  }

  private applyDeband(): void {
    const player: Player | undefined = this.player;
    if (player === undefined) return;
    try {
      if (this.pendingDeband === 'off') {
        player.native.setProperty('deband', 'no');
        return;
      }
      const high: boolean = this.pendingDeband === 'high';
      player.native.setProperty('deband', 'yes');
      player.native.setProperty('deband-iterations', high ? 2 : 1);
      player.native.setProperty('deband-threshold', high ? 48 : 32);
      player.native.setProperty('deband-range', 16);
      player.native.setProperty('deband-grain', high ? 24 : 16);
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  setSdrToHdr(mode: SdrToHdrMode, sourceIsHdr?: boolean): boolean {
    this.pendingSdrToHdr = mode;
    if (sourceIsHdr !== undefined) this.sourceIsHdr = sourceIsHdr;
    return this.applySdrToHdr();
  }

  setSourceIsHdr(isHdr: boolean): void {
    if (this.sourceIsHdr === isHdr) return;
    this.sourceIsHdr = isHdr;
    if (this.pendingSdrToHdr !== 'off' || this.sdrToHdrActiveInMpv) {
      this.applySdrToHdr();
    }
  }

  refreshPausedSdrToHdrFrame(): void {
    if (this.player !== undefined && this.player.state.playing === false) {
      this.applyVideoColor();
    }
  }

  private applySdrToHdr(): boolean {
    const player: Player | undefined = this.player;
    if (player === undefined) return false;
    const profile: SdrToHdrProfile | undefined = !this.sourceIsHdr
      ? resolveSdrToHdrProfile(this.pendingSdrToHdr)
      : undefined;
    try {
      if (profile !== undefined) {
        if (!this.sdrToHdrActiveInMpv) {
          player.native.setProperty('hdr-compute-peak', 'no');
          player.native.setProperty('allow-delayed-peak-detect', 'no');
          player.native.setProperty('tone-mapping', 'spline');
          player.native.setProperty('gamut-mapping-mode', 'perceptual');
          player.native.setProperty('hdr-contrast-smoothness', profile.contrastSmoothness);
          player.native.setProperty('hdr-contrast-recovery', profile.contrastRecovery);
          player.native.setProperty('inverse-tone-mapping', 'yes');
          player.native.setProperty('target-peak', profile.targetPeakNits);
          player.native.setProperty('target-prim', 'bt.2020');
          player.native.setProperty('target-trc', 'pq');
          player.native.setProperty('target-colorspace-hint', 'yes');
        } else {
          player.native.setProperty('hdr-contrast-recovery', profile.contrastRecovery);
          player.native.setProperty('target-peak', profile.targetPeakNits);
        }
        this.sdrToHdrActiveInMpv = true;
        this.applyVideoColor();
      } else if (this.sdrToHdrActiveInMpv) {
        player.native.setProperty('target-colorspace-hint', 'no');
        player.native.setProperty('inverse-tone-mapping', 'no');
        player.native.setProperty('hdr-contrast-recovery', 0);
        player.native.setProperty('gamut-mapping-mode', 'auto');
        player.native.setProperty('hdr-compute-peak', 'auto');
        player.native.setProperty('allow-delayed-peak-detect', 'yes');
        player.native.setProperty('target-prim', 'auto');
        player.native.setProperty('target-trc', 'auto');
        player.native.setProperty('target-peak', 'auto');
        this.sdrToHdrActiveInMpv = false;
        this.applyToneMapping();
        this.applyVideoColor();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  setToneMapping(mode: ToneMappingMode): void {
    this.pendingToneMapping = mode;
    this.applyToneMapping();
  }

  private applyToneMapping(): void {
    if (this.sdrToHdrActiveInMpv) return;
    try {
      this.player?.native.setProperty('tone-mapping', this.pendingToneMapping);
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  setDeinterlace(mode: DeinterlaceMode): void {
    this.pendingDeinterlace = mode;
    this.applyDeinterlace();
  }

  private applyDeinterlace(): void {
    try {
      this.player?.native.setProperty('deinterlace', this.pendingDeinterlace);
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  setVideoColor(color: MpvVideoColor): void {
    this.videoColor = {
      brightness: clampVideoColorValue(color.brightness),
      contrast: clampVideoColorValue(color.contrast),
      saturation: clampVideoColorValue(color.saturation),
      gamma: clampVideoColorValue(color.gamma)
    };
    this.applyVideoColor();
  }

  resetVideoColor(): MpvVideoColor {
    this.videoColor = DEFAULT_MPV_VIDEO_COLOR;
    this.applyVideoColor();
    return this.videoColor;
  }

  private applyVideoColor(): void {
    const player: Player | undefined = this.player;
    if (player === undefined) return;
    const profile: SdrToHdrProfile | undefined = this.sdrToHdrActiveInMpv
      ? resolveSdrToHdrProfile(this.pendingSdrToHdr)
      : undefined;
    try {
      player.native.setProperty('brightness', this.videoColor.brightness);
      player.native.setProperty('contrast', Math.max(-100, Math.min(100, Math.round(this.videoColor.contrast + (profile?.contrastOffset ?? 0)))));
      player.native.setProperty('saturation', Math.max(-100, Math.min(100, Math.round(this.videoColor.saturation + (profile?.saturationOffset ?? 0)))));
      player.native.setProperty('gamma', Math.max(-100, Math.min(100, Math.round(this.videoColor.gamma + (profile?.gammaOffset ?? 0)))));
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  setVideoRotate(deg: VideoRotateDeg): void {
    this.videoRotate = deg;
    this.applyVideoRotate();
  }

  private applyVideoRotate(): void {
    try {
      this.player?.native.setProperty('video-rotate', this.videoRotate);
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  setVideoAspectMode(mode: VideoAspectMode): void {
    this.pendingAspectMode = mode;
    this.applyVideoAspectMode();
  }

  private applyVideoAspectMode(): void {
    const player: Player | undefined = this.player;
    if (player === undefined) return;
    const panscan: number = this.pendingAspectMode === 'fill' ? 1 : (this.pendingAspectMode === 'wide' ? 0.5 : 0);
    try {
      player.native.setProperty('video-aspect-override', -1);
      player.native.setProperty('panscan', panscan);
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  setVideoZoomPan(zoomScale: number, panXNorm: number, panYNorm: number): void {
    const safeZoom: number = Number.isFinite(zoomScale) ? Math.max(0.5, Math.min(4, zoomScale)) : 1;
    const safePanX: number = Number.isFinite(panXNorm) ? Math.max(-1, Math.min(1, panXNorm)) : 0;
    const safePanY: number = Number.isFinite(panYNorm) ? Math.max(-1, Math.min(1, panYNorm)) : 0;
    this.pendingZoomScale = safeZoom;
    this.pendingPanXNorm = safePanX;
    this.pendingPanYNorm = safePanY;
    this.applyVideoZoomPan();
  }

  private applyVideoZoomPan(): void {
    const player: Player | undefined = this.player;
    if (player === undefined) return;
    try {
      player.native.setProperty('video-zoom', Math.log2(this.pendingZoomScale));
      player.native.setProperty('video-pan-x', this.pendingPanXNorm);
      player.native.setProperty('video-pan-y', this.pendingPanYNorm);
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  resetVideoZoomPan(): void {
    this.pendingZoomScale = 1;
    this.pendingPanXNorm = 0;
    this.pendingPanYNorm = 0;
    this.applyVideoZoomPan();
  }

  setTemporaryViewportReset(reset: boolean): void {
    if (reset) {
      const player: Player | undefined = this.player;
      if (player === undefined) return;
      try {
        player.native.setProperty('panscan', 0);
        player.native.setProperty('video-zoom', 0);
        player.native.setProperty('video-pan-x', 0);
        player.native.setProperty('video-pan-y', 0);
      } catch (_) {
        // MPV can reject writes during attachment; exiting PiP reapplies transforms.
      }
      return;
    }
    this.applyVideoAspectMode();
    this.applyVideoZoomPan();
  }

  resetSessionVideoTransforms(): void {
    this.videoRotate = 0;
    this.videoColor = DEFAULT_MPV_VIDEO_COLOR;
    this.pendingAspectMode = 'fit';
    this.pendingZoomScale = 1;
    this.pendingPanXNorm = 0;
    this.pendingPanYNorm = 0;
    this.applyVideoTransforms();
  }

  private applyVideoTransforms(): void {
    this.applyVideoColor();
    this.applyVideoRotate();
    this.applyVideoAspectMode();
    this.applyVideoZoomPan();
  }

  reapplyEnhancements(): void {
    this.applyPlaybackAudio();
    if (this.subtitleStylePrefs !== undefined) this.applySubtitleStyle(this.subtitleStylePrefs);
    this.applyPendingSubtitleOptions();
    if (this.pendingShaderPaths.length > 0) this.setGlslShaders(this.pendingShaderPaths);
    if (this.pendingInterpolation !== 'off') this.setInterpolation(this.pendingInterpolation);
    this.applyDeband();
    this.applyToneMapping();
    if (this.pendingSdrToHdr !== 'off' || this.sdrToHdrActiveInMpv) {
      this.applySdrToHdr();
    }
    this.applyDeinterlace();
    this.applyVideoTransforms();
  }

  private screenRefreshRates(): ScreenRefreshRates {
    try {
      const screen: display.Display = display.getDefaultDisplaySync();
      const currentHz: number = screen.refreshRate;
      let maxHz: number = currentHz;
      for (const rate of screen.supportedRefreshRates ?? []) maxHz = Math.max(maxHz, rate);
      return { currentHz, maxHz };
    } catch (_) {
      return { currentHz: 0, maxHz: 0 };
    }
  }

  setInterpolation(mode: InterpolationMode): boolean {
    this.pendingInterpolation = mode;
    const player: Player | undefined = this.player;
    if (player === undefined) return false;
    try {
      this.setDisplayListener(mode !== 'off');
      if (mode !== 'off') {
        this.applyDisplayFpsOverride();
        player.native.setProperty('video-sync', 'display-resample');
        player.native.setProperty('interpolation', 'yes');
        player.native.setProperty('tscale', 'oversample');
      } else {
        player.native.setProperty('interpolation', 'no');
        player.native.setProperty('video-sync', 'audio');
        player.native.setProperty(DISPLAY_FPS_OVERRIDE, 0);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /** mpv's display-resample needs a display rate; it cannot measure one here, so feed it the panel's current rate. */
  private applyDisplayFpsOverride(): void {
    const player: Player | undefined = this.player;
    if (player === undefined || this.pendingInterpolation === 'off') return;
    const hz: number = this.screenRefreshRates().currentHz;
    if (!(hz > 0) || hz === this.numProp(player, DISPLAY_FPS_OVERRIDE)) return;
    try {
      player.native.setProperty(DISPLAY_FPS_OVERRIDE, hz);
      recordDiagnostic({ level: 'info', category: 'engine', eventCode: 'ENGINE_EVENT', reasonCode: 'display-fps', quantity: Math.round(hz) });
    } catch (_) {
      // mpv may not accept runtime writes yet; the next display change retries.
    }
  }

  private setDisplayListener(on: boolean): void {
    if (on === this.displayListening) return;
    this.displayListening = on;
    try {
      if (on) display.on('change', this.onDisplayChange);
      else display.off('change', this.onDisplayChange);
    } catch (_) {
      this.displayListening = false;
    }
  }

  private numProp(player: Player, name: string): number {
    try {
      const v: number = player.native.getProperty(name);
      return Number.isFinite(v) && v > 0 ? v : 0;
    } catch (_) {
      return 0;
    }
  }

  private strProp(player: Player, name: string): string {
    try {
      return player.native.getPropertyString(name).trim();
    } catch (_) {
      return '';
    }
  }

  readRenderStats(): MpvRenderStats | undefined {
    const player: Player | undefined = this.player;
    if (player === undefined) return undefined;
    const srcW: number = Math.round(this.numProp(player, 'video-params/w'));
    const srcH: number = Math.round(this.numProp(player, 'video-params/h'));
    let outW: number = Math.round(this.numProp(player, 'osd-width'));
    let outH: number = Math.round(this.numProp(player, 'osd-height'));
    if (outW <= 0 || outH <= 0) {
      outW = Math.round(this.numProp(player, 'video-out-params/dw'));
      outH = Math.round(this.numProp(player, 'video-out-params/dh'));
    }
    const screen: ScreenRefreshRates = this.screenRefreshRates();
    const dropped: number = Math.round(this.numProp(player, 'frame-drop-count')) +
      Math.round(this.numProp(player, 'decoder-frame-drop-count'));
    const rawHw: string = this.strProp(player, 'hwdec-current');
    const hwdec: string = rawHw.length > 0 && rawHw !== 'no' ? rawHw : 'sw';
    const rawShaders: string = this.strProp(player, 'glsl-shaders');
    const shaderCount: number = rawShaders.length === 0 ? 0 :
      rawShaders.split(/[:;,]/).filter((s: string): boolean => s.trim().length > 0).length;
    let interpActive: boolean = false;
    try {
      interpActive = player.native.getPropertyBool('interpolation-active');
    } catch (_) {
      // Keep the status inactive until MPV reports otherwise.
    }
    return {
      sourceRes: srcW > 0 && srcH > 0 ? `${srcW}×${srcH}` : '--',
      outputRes: outW > 0 && outH > 0 ? `${outW}×${outH}` : '--',
      sourceFps: formatMpvFps(this.numProp(player, 'container-fps')),
      filterFps: formatMpvFps(this.numProp(player, 'estimated-vf-fps')),
      displayFps: formatScreenRefreshRate(screen.currentHz, screen.maxHz),
      estimatedDisplayFps: formatMpvFps(this.numProp(player, 'estimated-display-fps')),
      videoBitrate: formatBitrate(this.numProp(player, 'video-bitrate')) || '--',
      audioBitrate: formatBitrate(this.numProp(player, 'audio-bitrate')) || '--',
      droppedFrames: dropped,
      hwdecCurrent: hwdec,
      activeShaderCount: shaderCount,
      interpolationActive: interpActive,
      gpuBackend: this.gpuBackendLabel
    };
  }

  setDecodeMode(mode: DecodeMode): boolean {
    this.preferredDecodeMode = mode;
    const player: Player | undefined = this.player;
    if (player === undefined) return false;
    const targetHwdec: string = mpvHwdecValue(mode);
    let mediaLoaded: boolean = this.numProp(player, 'duration') > 0;
    if (!mediaLoaded) {
      try {
        const pos: number = player.native.getProperty('time-pos');
        mediaLoaded = Number.isFinite(pos) && pos >= 0;
      } catch (_) {
        mediaLoaded = false;
      }
    }
    const currentHwdec: string = this.strProp(player, 'hwdec');
    if (!mediaLoaded || currentHwdec === targetHwdec) {
      try {
        player.native.setProperty('hwdec', targetHwdec);
        return true;
      } catch (_) {
        return false;
      }
    }
    let wasPaused: boolean = false;
    try {
      wasPaused = player.native.getPropertyBool('pause');
    } catch (_) {
      // Keep false so finally resumes playback if state read failed.
    }
    try {
      if (!wasPaused) {
        player.native.setProperty('pause', 'yes');
      }
      player.native.setProperty('hwdec', targetHwdec);
      try {
        player.native.command(['seek', '0', 'relative+keyframes']);
      } catch (_) {
        // Ignore if mpv is not yet ready to seek.
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      if (!wasPaused) {
        try {
          player.native.setProperty('pause', 'no');
        } catch (_) {
          // Ignore if player detached during the switch.
        }
      }
    }
  }

  setSubtitleFontsDir(dir: string): void {
    this.subtitleFontsDir = dir;
  }

  applySubtitleStyle(prefs: AppPreferences): void {
    this.subtitleStylePrefs = prefs;
    const assOverride: 'no' | 'force' = prefs.subtitleAssOverride === true ? 'force' : 'no';
    this.pendingSubAssOverride = assOverride;
    this.pendingSubCodepage = prefs.subtitleCodepage ?? 'auto';
    const player: Player | undefined = this.player;
    if (player === undefined) return;
    try {
      player.native.setProperty('sub-codepage', this.pendingSubCodepage);
      player.native.setProperty('sub-ass-override', assOverride);
      player.native.setProperty('sub-font-size', prefs.subtitleFontSize ?? SUBTITLE_FONT_SIZE_DEFAULT);
      player.native.setProperty('sub-bold', prefs.subtitleBold === true ? 'yes' : 'no');
      player.native.setProperty('sub-color', prefs.subtitleColor ?? '#FFFFFF');
      player.native.setProperty('sub-border-size', prefs.subtitleBorderSize ?? 2);
      player.native.setProperty('sub-border-color', prefs.subtitleBorderColor ?? '#000000');
      player.native.setProperty('sub-shadow-offset', prefs.subtitleShadowOffset ?? 1);
      const customFile: string = prefs.subtitleCustomFontFile ?? '';
      const customName: string = prefs.subtitleFontName ?? '';
      if (customFile.length > 0 && this.subtitleFontsDir.length > 0) {
        const fallbackName: string = customFile.replace(/\.(ttf|otf|ttc)$/i, '');
        player.native.setProperty('sub-fonts-dir', this.subtitleFontsDir);
        player.native.setProperty('sub-font', customName.length > 0 ? customName : (fallbackName.length > 0 ? fallbackName : 'HarmonyOS Sans'));
      } else {
        player.native.setProperty('sub-fonts-dir', '');
        player.native.setProperty('sub-font', 'HarmonyOS Sans');
      }
    } catch (_) {
      // Ignore if mpv is not yet accepting runtime property writes.
    }
  }

  setSubtitleFontSize(fontSize: number): boolean {
    if (this.player === undefined) return false;
    try {
      this.player.native.setProperty('sub-font-size', fontSize);
      return true;
    } catch (_) {
      return false;
    }
  }

  private applyPendingSubtitleOptions(): void {
    const player: Player | undefined = this.player;
    if (player === undefined) return;
    try {
      player.native.setProperty('sub-use-margins', 'yes');
      player.native.setProperty('sub-ass-force-margins', this.pendingSubPos > 100 ? 'yes' : 'no');
      player.native.setProperty('sub-pos', this.pendingSubPos);
      player.native.setProperty('sub-ass-override', this.pendingSubAssOverride);
      player.native.setProperty('sub-codepage', this.pendingSubCodepage);
    } catch (_) {
      // MPV can reject writes during attachment; file-ready reapplies these settings.
    }
  }

  setSubtitlePos(pos: number): boolean {
    const clamped: number = Number.isFinite(pos) ? Math.max(50, Math.min(150, Math.round(pos))) : 100;
    this.pendingSubPos = clamped;
    if (this.player === undefined) return false;
    try {
      this.player.native.setProperty('sub-use-margins', 'yes');
      this.player.native.setProperty('sub-ass-force-margins', this.pendingSubPos > 100 ? 'yes' : 'no');
      this.player.native.setProperty('sub-pos', this.pendingSubPos);
      return true;
    } catch (_) {
      return false;
    }
  }

  setSubtitleAssOverride(mode: 'no' | 'yes' | 'force'): boolean {
    this.pendingSubAssOverride = mode;
    if (this.subtitleStylePrefs !== undefined) {
      this.subtitleStylePrefs = withPreferences(this.subtitleStylePrefs, { subtitleAssOverride: mode !== 'no' });
    }
    if (this.player === undefined) return false;
    try {
      this.player.native.setProperty('sub-ass-override', mode);
      return true;
    } catch (_) {
      return false;
    }
  }

  setSubtitleCodepage(codepage: string): boolean {
    this.pendingSubCodepage = codepage;
    if (this.player === undefined) return false;
    try {
      this.player.native.setProperty('sub-codepage', codepage);
      return true;
    } catch (_) {
      return false;
    }
  }

  setSecondarySubtitleTrack(trackId: string | null): boolean {
    if (this.player === undefined) return false;
    try {
      if (trackId === null) {
        this.player.native.setProperty('secondary-sid', 'no');
        this.secondarySubtitleRawId = '';
        return true;
      }
      const track: SubtitleTrack | undefined = this.subtitleById.get(trackId);
      if (track === undefined) return false;
      this.player.native.setProperty('secondary-sid', track.id);
      this.secondarySubtitleRawId = track.id;
      return true;
    } catch (_) {
      return false;
    }
  }

  loadAutoSubtitles(files: ReadonlyArray<SiblingAudioFile>, priority?: ReadonlyArray<SubtitleLanguagePreference>): number {
    this.closeAutoSubtitleFiles();
    if (this.player === undefined || files.length === 0) return 0;
    const hasSubtitles = this.player.state.tracks.subs.some((track: SubtitleTrack): boolean => /^\d+$/.test(track.id));
    const preferred = hasSubtitles ? undefined : preferredSidecar(files, priority);
    let loaded: number = 0;
    for (const file of files) {
      const mode: string = file === preferred ? 'select' : 'auto';
      const uri: string = file.location;
      // Title and language let mpv list the sidecar by its real name instead of fd:// or a cache name.
      const lang: string = subtitleLangCode(file.name);
      if (/\.idx$/i.test(uri)) {
        // VobSub: mpv has to open the .idx by path to find the .sub beside it, so no fd here.
        try {
          this.player.native.command(['sub-add', uri.startsWith('file://docs/') ? decodeURIComponent(uri.slice('file://docs'.length)) : uri, mode, file.name, lang]);
          loaded += 1;
        } catch (_) {
          // An unusable sidecar must not interrupt playback.
        }
        continue;
      }
      let opened: fileIo.File | undefined = undefined;
      try {
        opened = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
        recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_OPEN', protocol: 'local' });
        this.player.native.command(['sub-add', `fd://${opened.fd}`, mode, file.name, lang]);
        this.autoSubtitleFiles.push(opened);
        opened = undefined;
        loaded += 1;
      } catch (_) {
        if (opened !== undefined) {
          try {
            fileIo.closeSync(opened);
          } catch (_) {
            // Best-effort cleanup.
          }
        }
      }
    }
    return loaded;
  }

  setListener(listener: MpvTrackSnapshotListener | undefined): void {
    this.listener = listener;
  }

  setCommandContext(context: TrackSubtitleCommandContext | undefined): void {
    this.externalAudio.cancel();
    this.commandContext = context;
    if (context === undefined) {
      this.audioById.clear();
      this.subtitleById.clear();
    }
  }

  attachPlayer(player: Player | undefined): void {
    if (player === undefined) {
      this.setDisplayListener(false);
      this.externalAudio.cancel();
    }
    if (player !== undefined && this.player !== player) {
      this.closeExternalSubtitleFiles();
      this.closeAutoSubtitleFiles();
      this.secondarySubtitleRawId = '';
      this.sdrToHdrActiveInMpv = false;
      this.sourceIsHdr = false;
    } else if (this.player !== player) {
      this.secondarySubtitleRawId = '';
      this.sdrToHdrActiveInMpv = false;
      this.sourceIsHdr = false;
    }
    this.player = player;
    this.audioById.clear();
    this.subtitleById.clear();
    if (player === undefined) {
      this.listener?.(undefined);
      return;
    }
    const attached: Player = player;
    this.applyToneMapping();
    for (const option of ['hdr-compute-peak', 'audio-spdif']) {
      try {
        attached.native.setProperty(option, option === 'audio-spdif' ? '' : 'auto');
      } catch (_) {
        // An unavailable option should not prevent configuring the others.
      }
    }
    try {
      attached.native.setProperty('hwdec', mpvHwdecValue(this.preferredDecodeMode));
    } catch (_) {
      // Ignore if mpv is not yet accepting runtime property writes.
    }
    if (this.subtitleStylePrefs !== undefined) {
      this.applySubtitleStyle(this.subtitleStylePrefs);
    }
    this.applyPendingSubtitleOptions();
    if (this.pendingShaderPaths.length > 0) {
      this.setGlslShaders(this.pendingShaderPaths);
    }
    if (this.pendingInterpolation !== 'off') {
      this.setInterpolation(this.pendingInterpolation);
    }
    this.applyDeband();
    if (this.pendingSdrToHdr !== 'off') {
      this.applySdrToHdr();
    }
    this.applyDeinterlace();
    this.applyVideoTransforms();
    this.applyPlaybackAudio();
    attached.stream.tracks.listen((): void => {
      if (this.player === attached) {
        this.externalAudio.tracksChanged();
        this.publish(attached);
      }
    });
    attached.stream.track.listen((): void => {
      if (this.player === attached) this.publish(attached);
    });
    attached.stream.chapters.listen((): void => {
      if (this.player === attached) this.chapterListener?.();
    });
    this.publish(attached);
  }

  setChapterListener(listener: (() => void) | undefined): void {
    this.chapterListener = listener;
  }

  readChapters(): Array<PlayerChapter> {
    const chapters: Array<PlayerChapter> = [];
    this.player?.state.chapters.forEach((chapter, index: number): void => {
      if (!Number.isFinite(chapter.time) || chapter.time < 0) return;
      chapters.push({ index, title: chapter.title?.trim() || `第 ${index + 1} 章`, timeMs: Math.round(chapter.time * 1000) });
    });
    return chapters;
  }

  refresh(): void {
    if (this.player !== undefined) this.publish(this.player);
  }

  async discoverExternalAudio(media: MediaItem): Promise<void> {
    if (this.player === undefined || this.commandContext?.engineId !== 'mpv') return;
    this.videoName = media.title;
    await this.externalAudio.discover(media);
    this.refresh();
  }

  cancelExternalAudioLoad(): void { this.externalAudio.cancel(); }

  releaseExternalAudio(): void { this.externalAudio.release(); }

  async selectAudioTrack(context: TrackSubtitleCommandContext, trackId: string): Promise<TrackSubtitleCommandResult> {
    if (!this.isMpvContext(context) || this.player === undefined) return { status: 'failed' };
    if (this.externalAudio.has(trackId)) {
      const applied: boolean = await this.externalAudio.select(this.player, trackId);
      this.refresh();
      return { status: applied ? 'applied' : 'failed' };
    }
    const track: AudioTrack | undefined = this.audioById.get(trackId);
    if (track === undefined) return { status: 'failed' };
    try {
      this.player.setAudioTrack(track);
      return { status: 'applied' };
    } catch (_) {
      return { status: 'failed' };
    }
  }

  async setSubtitleTrack(context: TrackSubtitleCommandContext, trackId: string | null): Promise<TrackSubtitleCommandResult> {
    if (!this.isMpvContext(context) || this.player === undefined) return { status: 'failed' };
    try {
      if (trackId === null) {
        this.player.disableSubtitleTrack();
        return { status: 'applied' };
      }
      const track: SubtitleTrack | undefined = this.subtitleById.get(trackId);
      if (track === undefined) return { status: 'failed' };
      this.player.setSubtitleTrack(track);
      return { status: 'applied' };
    } catch (_) {
      return { status: 'failed' };
    }
  }

  async requestAddExternalSubtitle(context: TrackSubtitleCommandContext,
    temporaryUri: string, fileName: string = ''): Promise<TrackSubtitleCommandResult> {
    if (!this.isMpvContext(context)) return { status: 'failed' };
    const player: Player | undefined = this.player;
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(temporaryUri, fileIo.OpenMode.READ_ONLY);
      recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_OPEN', protocol: 'local' });
      const fdUri: string = `fd://${opened.fd}`;
      const beforeIds: Set<string> = player !== undefined ? this.readSubtitleRawIds(player) : new Set<string>();
      this.player?.loadExternalSubtitleTrack(fdUri, fileName, subtitleLangCode(fileName));
      const rawId: string | undefined = player !== undefined ? this.findAddedSubtitleRawId(player, beforeIds, fdUri) : undefined;
      this.externalSubtitleFiles.push(opened);
      if (rawId !== undefined) {
        this.externalSubtitleFileByRawId.set(rawId, opened);
        this.externalSubtitleRawIds.add(rawId);
      }
      opened = undefined;
      this.refresh();
      return { status: 'applied' };
    } catch (_) {
      recordDiagnostic({ level: 'warn', category: 'fd', eventCode: 'FD_ERROR', protocol: 'local' });
      this.closeSingleExternalSubtitleFile(opened);
      return { status: 'failed' };
    }
  }

  /**
   * Mounts a local subtitle file (e.g. from online subtitle cache) and selects it.
   * Returns its opaque track id when detectable, '' if mounted without a resolved raw id,
   * or undefined on failure.
   */
  addLocalSubtitleTrack(filePath: string, displayName: string, lang?: string): string | undefined {
    const player: Player | undefined = this.player;
    if (player === undefined || filePath.trim().length === 0) return undefined;
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(filePath, fileIo.OpenMode.READ_ONLY);
      recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_OPEN', protocol: 'local' });
      const safeName: string = displayName.trim().length > 0 ? displayName.trim() : '在线字幕';
      const safeLang: string = lang !== undefined && lang.trim().length > 0 ? lang.trim() : 'und';
      const fdUri: string = `fd://${opened.fd}`;
      const beforeIds: Set<string> = this.readSubtitleRawIds(player);
      player.native.command(['sub-add', fdUri, 'select', safeName, safeLang]);
      const rawId: string | undefined = this.findAddedSubtitleRawId(player, beforeIds, fdUri);
      this.externalSubtitleFiles.push(opened);
      if (rawId !== undefined) {
        this.externalSubtitleFileByRawId.set(rawId, opened);
        this.externalSubtitleRawIds.add(rawId);
      }
      opened = undefined;
      this.refresh();
      return rawId !== undefined ? mpvOpaqueTrackId('subtitle', rawId) : '';
    } catch (_) {
      recordDiagnostic({ level: 'warn', category: 'fd', eventCode: 'FD_ERROR', protocol: 'local' });
      this.closeSingleExternalSubtitleFile(opened);
      return undefined;
    }
  }

  /**
   * Mounts a local subtitle file (e.g. from online subtitle cache) and selects it.
   * Keeps previously opened external subtitle FDs alive for switching and secondary dual subtitles.
   */
  addLocalSubtitleFile(filePath: string, displayName: string, lang?: string): boolean {
    return this.addLocalSubtitleTrack(filePath, displayName, lang) !== undefined;
  }

  /** Checks whether the given opaque track id or raw id belongs to session-loaded external subtitles. */
  hasExternalSubtitleTrack(trackIdOrRawId: string): boolean {
    const rawId: string | undefined = this.resolveSubtitleRawId(trackIdOrRawId);
    return rawId !== undefined && this.externalSubtitleRawIds.has(rawId);
  }

  /** Removes a single external subtitle track from MPV and closes its owning FD. */
  removeExternalSubtitleTrack(trackIdOrRawId: string): boolean {
    const removed: boolean = this.removeExternalSubtitleTrackInternal(trackIdOrRawId);
    if (removed) this.refresh();
    return removed;
  }

  /** Removes multiple external subtitle tracks and publishes a single refresh if any changed. */
  removeExternalSubtitleTracks(ids: ReadonlyArray<string>): number {
    let removed: number = 0;
    for (const id of ids) {
      if (this.removeExternalSubtitleTrackInternal(id)) removed += 1;
    }
    if (removed > 0) this.refresh();
    return removed;
  }

  /** Removes all session-loaded external subtitle tracks and cleans up any unbound residual FDs. */
  removeAllExternalSubtitleTracks(): number {
    const ids: Array<string> = Array.from(this.externalSubtitleRawIds);
    let removed: number = 0;
    for (const id of ids) {
      if (this.removeExternalSubtitleTrackInternal(id)) removed += 1;
    }
    this.closeUnboundExternalSubtitleFiles();
    if (removed > 0) this.refresh();
    return removed;
  }

  /** Closes external and auto-loaded sidecar subtitle FDs for the current session. */
  clearSessionExternalSubtitles(): void {
    this.closeExternalSubtitleFiles();
    this.closeAutoSubtitleFiles();
    this.secondarySubtitleRawId = '';
  }

  /** Called after PlayerController.release() has destroyed the native Player. */
  release(): void {
    this.externalAudio.release();
    this.setDisplayListener(false);
    this.closeExternalSubtitleFiles();
    this.closeAutoSubtitleFiles();
    this.secondarySubtitleRawId = '';
    this.sdrToHdrActiveInMpv = false;
    this.sourceIsHdr = false;
    this.player = undefined;
    this.audioById.clear();
    this.subtitleById.clear();
  }

  private closeAutoSubtitleFiles(): void {
    const files: Array<fileIo.File> = this.autoSubtitleFiles;
    this.autoSubtitleFiles = [];
    for (const file of files) {
      try {
        fileIo.closeSync(file);
        recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_CLOSE', protocol: 'local' });
      } catch (_) {
        // Best-effort cleanup.
      }
    }
  }

  async setSubtitleDelay(context: TrackSubtitleCommandContext, delayMs: number): Promise<TrackSubtitleCommandResult> {
    if (!this.isMpvContext(context)) return { status: 'failed' };
    try {
      this.player?.native.setProperty('sub-delay', delayMs / 1000);
      return { status: 'applied' };
    } catch (_) {
      return { status: 'failed' };
    }
  }

  async setSubtitleScale(context: TrackSubtitleCommandContext, scalePercent: number): Promise<TrackSubtitleCommandResult> {
    if (!this.isMpvContext(context)) return { status: 'failed' };
    try {
      this.player?.native.setProperty('sub-scale', scalePercent / 100);
      return { status: 'applied' };
    } catch (_) {
      return { status: 'failed' };
    }
  }

  setAudioDelayMs(delayMs: number): boolean {
    if (this.player === undefined) return false;
    try {
      this.player.native.setProperty('audio-delay', audioDelaySeconds(clampAudioDelayMs(delayMs)));
      return true;
    } catch (_) { return false; }
  }

  frameStep(forward: boolean): boolean {
    if (this.player === undefined) return false;
    try {
      this.player.native.command([forward ? 'frame-step' : 'frame-back-step']);
      return true;
    } catch (_) { return false; }
  }

  seekSubtitleLine(delta: -1 | 1): boolean {
    if (this.player === undefined) return false;
    try {
      this.player.native.command(['sub-seek', String(delta)]);
      return true;
    } catch (_) { return false; }
  }

  captureScreenshot(tempPath: string, includeSubtitles: boolean = false): boolean {
    if (this.player === undefined) return false;
    try { this.player.native.command(['screenshot-to-file', tempPath, includeSubtitles ? 'subtitles' : 'video']); return true; }
    catch (_) { return false; }
  }

  setAbLoopA(positionMs: number): boolean { return this.setAbLoopPoint('ab-loop-a', positionMs); }
  setAbLoopB(positionMs: number): boolean { return this.setAbLoopPoint('ab-loop-b', positionMs); }

  clearAbLoop(): boolean {
    if (this.player === undefined) return false;
    try {
      this.player.native.setProperty('ab-loop-a', 'no');
      this.player.native.setProperty('ab-loop-b', 'no');
      return true;
    } catch (_) { return false; }
  }

  private setAbLoopPoint(property: string, positionMs: number): boolean {
    if (this.player === undefined || !Number.isFinite(positionMs) || positionMs < 0) return false;
    try { this.player.native.setProperty(property, positionMs / 1000); return true; }
    catch (_) { return false; }
  }

  private isMpvContext(context: TrackSubtitleCommandContext): boolean {
    return context.engineId === 'mpv' && this.player !== undefined &&
      this.commandContext?.sessionId === context.sessionId &&
      this.commandContext?.generation === context.generation &&
      this.commandContext?.engineId === context.engineId;
  }

  private readSubtitleRawIds(player: Player): Set<string> {
    const ids: Set<string> = new Set<string>();
    try {
      const count: number = player.native.getProperty('track-list/count');
      if (Number.isFinite(count) && count > 0) {
        for (let index: number = 0; index < count; index++) {
          const track: string = `track-list/${index}`;
          if (player.native.getPropertyString(`${track}/type`) !== 'sub') continue;
          const idVal: string = `${player.native.getProperty(`${track}/id`)}`.trim();
          if (/^\d+$/.test(idVal)) ids.add(idVal);
        }
        return ids;
      }
    } catch (_) {
      // Fallback to cached player track state below.
    }
    for (const track of player.state.tracks.subs) {
      if (/^\d+$/.test(track.id)) ids.add(track.id);
    }
    return ids;
  }

  private readActiveSid(player: Player): string | undefined {
    try {
      const sidStr: string = player.native.getPropertyString('sid').trim();
      if (/^\d+$/.test(sidStr)) return sidStr;
    } catch (_) {
      // Fallback to numeric getProperty or cached state below.
    }
    try {
      const sidNum: number = player.native.getProperty('sid');
      if (Number.isInteger(sidNum) && sidNum > 0) return `${sidNum}`;
    } catch (_) {
      // Ignore if sid is 'no' or unavailable.
    }
    const cached: string = player.state.track.subs.id.trim();
    return /^\d+$/.test(cached) ? cached : undefined;
  }

  private findAddedSubtitleRawId(
    player: Player,
    beforeIds: ReadonlySet<string>,
    fdUri?: string
  ): string | undefined {
    const activeSid: string | undefined = this.readActiveSid(player);
    const addedFromNative: Array<string> = [];
    try {
      const count: number = player.native.getProperty('track-list/count');
      if (Number.isFinite(count) && count > 0) {
        for (let index: number = 0; index < count; index++) {
          const track: string = `track-list/${index}`;
          if (player.native.getPropertyString(`${track}/type`) !== 'sub') continue;
          const idVal: string = `${player.native.getProperty(`${track}/id`)}`.trim();
          if (!/^\d+$/.test(idVal)) continue;
          if (
            fdUri !== undefined &&
            player.native.getPropertyBool(`${track}/external`) &&
            player.native.getPropertyString(`${track}/external-filename`) === fdUri
          ) {
            return idVal;
          }
          if (!beforeIds.has(idVal)) addedFromNative.push(idVal);
        }
      }
    } catch (_) {
      // Fallback to cached tracks and sid below.
    }

    if (addedFromNative.length > 0) {
      if (activeSid !== undefined && addedFromNative.includes(activeSid)) return activeSid;
      let maxId: number = -1;
      let maxRaw: string | undefined = undefined;
      for (const candidate of addedFromNative) {
        const parsed: number = Number(candidate);
        if (parsed > maxId) {
          maxId = parsed;
          maxRaw = candidate;
        }
      }
      return maxRaw;
    }

    const addedFromState: Array<string> = [];
    for (const track of player.state.tracks.subs) {
      if (/^\d+$/.test(track.id) && !beforeIds.has(track.id)) {
        addedFromState.push(track.id);
      }
    }
    if (addedFromState.length > 0) {
      if (activeSid !== undefined && addedFromState.includes(activeSid)) return activeSid;
      let maxId: number = -1;
      let maxRaw: string | undefined = undefined;
      for (const candidate of addedFromState) {
        const parsed: number = Number(candidate);
        if (parsed > maxId) {
          maxId = parsed;
          maxRaw = candidate;
        }
      }
      return maxRaw;
    }

    if (activeSid !== undefined && !beforeIds.has(activeSid)) return activeSid;
    return undefined;
  }

  private resolveSubtitleRawId(trackIdOrRawId: string): string | undefined {
    const trimmed: string = trackIdOrRawId.trim();
    if (trimmed.length === 0) return undefined;
    const mapped: SubtitleTrack | undefined = this.subtitleById.get(trimmed);
    if (mapped !== undefined && /^\d+$/.test(mapped.id)) return mapped.id;
    const fullPrefixMatch: RegExpExecArray | null = /^mpv:subtitle:(\d+)$/.exec(trimmed);
    if (fullPrefixMatch !== null) return fullPrefixMatch[1];
    const shortPrefixMatch: RegExpExecArray | null = /^mpv:sub:(\d+)$/.exec(trimmed);
    if (shortPrefixMatch !== null) return shortPrefixMatch[1];
    if (/^\d+$/.test(trimmed)) return trimmed;
    return undefined;
  }

  private removeExternalSubtitleTrackInternal(trackIdOrRawId: string): boolean {
    const player: Player | undefined = this.player;
    const rawId: string | undefined = this.resolveSubtitleRawId(trackIdOrRawId);
    if (player === undefined || rawId === undefined) return false;
    try {
      if (this.secondarySubtitleRawId === rawId) {
        try {
          player.native.setProperty('secondary-sid', 'no');
        } catch (_) {
          // Best-effort clear before removing the track.
        }
        this.secondarySubtitleRawId = '';
      }
      player.native.command(['sub-remove', rawId]);
    } catch (_) {
      return false;
    }
    const file: fileIo.File | undefined = this.externalSubtitleFileByRawId.get(rawId);
    if (file !== undefined) {
      this.externalSubtitleFileByRawId.delete(rawId);
      const idx: number = this.externalSubtitleFiles.indexOf(file);
      if (idx >= 0) this.externalSubtitleFiles.splice(idx, 1);
      this.closeSingleExternalSubtitleFile(file);
    }
    this.externalSubtitleRawIds.delete(rawId);
    return true;
  }

  private closeSingleExternalSubtitleFile(file: fileIo.File | undefined): void {
    if (file === undefined) return;
    try {
      fileIo.closeSync(file);
      recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_CLOSE', protocol: 'local' });
    } catch (_) {
      // The owning player/session is already being released; cleanup remains idempotent.
    }
  }

  private closeUnboundExternalSubtitleFiles(): void {
    const bound: Set<fileIo.File> = new Set<fileIo.File>();
    for (const file of this.externalSubtitleFileByRawId.values()) {
      bound.add(file);
    }
    const kept: Array<fileIo.File> = [];
    for (const file of this.externalSubtitleFiles) {
      if (bound.has(file)) {
        kept.push(file);
      } else {
        this.closeSingleExternalSubtitleFile(file);
      }
    }
    this.externalSubtitleFiles = kept;
  }

  private closeExternalSubtitleFiles(): void {
    const files: Array<fileIo.File> = this.externalSubtitleFiles;
    this.externalSubtitleFiles = [];
    if (this.externalSubtitleRawIds.has(this.secondarySubtitleRawId)) {
      this.secondarySubtitleRawId = '';
    }
    this.externalSubtitleFileByRawId.clear();
    this.externalSubtitleRawIds.clear();
    for (const file of files) {
      this.closeSingleExternalSubtitleFile(file);
    }
  }

  private publish(player: Player): void {
    const tracks = player.state.tracks;
    const selected = player.state.track;
    const externalIds: Array<string> = tracks.audio.some((track: AudioTrack): boolean => /^\d+$/.test(track.id)) ?
      this.externalAudio.externalRawIds(player) : [];
    const audioMappings: MpvTrackMapping[] = mapMpvTracks('audio', tracks.audio as ReadonlyArray<MpvTrackLike>, selected.audio.id, this.videoName)
      .filter((mapping: MpvTrackMapping): boolean => !externalIds.includes(mapping.rawId));
    const subtitleMappings: MpvTrackMapping[] = mapMpvTracks('subtitle', tracks.subs as ReadonlyArray<MpvTrackLike>, selected.subs.id, this.videoName, this.externalSubtitleRawIds);
    this.audioById.clear();
    this.subtitleById.clear();
    for (const mapping of audioMappings) {
      const raw: MpvTrackLike = tracks.audio.find((item: AudioTrack): boolean => item.id === mapping.rawId) as MpvTrackLike;
      this.audioById.set(mapping.descriptor.id, raw as AudioTrack);
    }
    for (const mapping of subtitleMappings) {
      const raw: MpvTrackLike = tracks.subs.find((item: SubtitleTrack): boolean => item.id === mapping.rawId) as MpvTrackLike;
      this.subtitleById.set(mapping.descriptor.id, raw as SubtitleTrack);
    }
    this.listener?.({
      hasDiscoveredTracks: tracks.video.some((track: VideoTrack): boolean => /^\d+$/.test(track.id)) ||
        audioMappings.some((track: MpvTrackMapping): boolean => /^\d+$/.test(track.rawId)) ||
        subtitleMappings.some((track: MpvTrackMapping): boolean => /^\d+$/.test(track.rawId)),
      audio: audioMappings.map((mapping: MpvTrackMapping): TrackDescriptor => mapping.descriptor),
      externalAudio: this.externalAudio.descriptors(selected.audio.id),
      subtitles: subtitleMappings.map((mapping: MpvTrackMapping): TrackDescriptor => mapping.descriptor)
    });
  }
}
