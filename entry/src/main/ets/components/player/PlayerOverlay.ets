import { TouchFeedback } from '../TouchFeedback';
import uiMaterial from '@ohos.arkui.uiMaterial';
import { LengthMetrics } from '@kit.ArkUI';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { FormatBadge } from '../FormatBadge';
import {
  immersiveMaterial,
  ImmersivePressSurface,
  canUseMaterial
} from '../GlassSurface';
import { MediaItem } from '../../media/MediaItem';
import { OnlineSubtitleItem, OnlineSubtitleLangFilter } from '../../media/OnlineSubtitleModel';
import type { MediaServerQuality } from '../../media/MediaServerCore';
import type { VodStreamCandidate } from '../../media/VodModel';
import type {
  Anime4kPreset,
  AudioChannelMode,
  AudioEffectPreset,
  DebandMode,
  SdrToHdrMode,
  DecodeMode,
  DeinterlaceMode,
  InterpolationMode,
  MaterialLevelOption,
  MpvGpuBackend,
  ToneMappingMode
} from '../../data/PreferencesModel';
import { anime4kLabel } from '../../player/Anime4kShaderManager';
import { AUTO_NEXT_SECONDS, formatPlaybackTime } from '../../player/PlayerControlsModel';
import { PlayerControlsSnapshot, PlayerDisplayOrientation } from '../../player/PlayerControlsPresenter';
import { abLoopRange, activeChapterIndex, DEFAULT_MPV_VIDEO_COLOR, formatSystemPerfCpuLine, formatSystemPerfMemLine, MpvRenderStats, MpvVideoColor, PlaybackTapFeedback, PlayerChapter, PlayerMenuRoot, PlayerMenuSubPage, SystemPerfStats, VideoAspectMode, VideoMirrorMode, VideoRotateDeg, compactBottomBar, formatSpeed, showsEnhanceButton, showsLoading } from '../../player/PlayerUiModel';
import { boostedSliderValue, DEFAULT_MPV_PLAYBACK_AUDIO, MpvPlaybackAudio } from '../../player/PlayerUiModel';
import { TrackSubtitleSnapshot } from '../../player/TrackSubtitleModel';
import type { IntroOutro } from '../../data/IntroOutroModel';
import { PlayerAudioMenu, PlayerEngineMenu, PlayerEnhanceMenu, PlayerMoreMenu, PlayerOrientationMenu, PlayerPlaylistMenu, PlayerSpeedMenu, PlayerSubtitleMenu } from './PlayerAnchorMenus';
import { initialWidthVp } from '../home/HomeEntries';

@Observed
export class PlaybackClockState {
  positionMs: number = 0;
  bufferedMs: number = 0;
  durationMs: number = 0;
  previewPositionMs: number = -1;
  isSeeking: boolean = false;
}

const SCRIM_TOP_EDGE: ResourceColor = '#AD06090F';
const SCRIM_TOP_MID: ResourceColor = '#7306090F';
const SCRIM_TOP_SOFT: ResourceColor = '#2906090F';
const SCRIM_BOT_EDGE: ResourceColor = '#BA06090F';
const SCRIM_BOT_MID: ResourceColor = '#7D06090F';
const SCRIM_BOT_SOFT: ResourceColor = '#2E06090F';
const SCRIM_CLEAR: ResourceColor = '#0006090F';
const SCRIM_FADE_VP: number = 68;
const CONTROL_TARGET_VP: number = 48;

@Component
struct PlayerHudSurface {
  radius: number = Tokens.radiusL;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  private cachedMatKey: string = '';
  private cachedMat: SystemUiMaterial | undefined = undefined;

  @Builder
  private emptyContent() {}

  @BuilderParam content: () => void = this.emptyContent;

  private material(): SystemUiMaterial | undefined {
    const key: string = `${this.materialEnabled ? 1 : 0}:${this.materialLevel}`;
    if (key !== this.cachedMatKey) {
      this.cachedMatKey = key;
      this.cachedMat = canUseMaterial(this.materialEnabled, this.materialLevel)
        ? immersiveMaterial(uiMaterial.ImmersiveStyle.THICK, '#CC141A24')
        : undefined;
    }
    return this.cachedMat;
  }

  build() {
    Column() {
      this.content()
    }
    .borderRadius(this.radius)
    .backgroundColor(this.material() === undefined ? '#141A24' : Color.Transparent)
    .systemMaterial(this.material())
  }
}

@Component
struct OverlayIconButton {
  symbol: Resource = $r('sys.symbol.circle');
  a11yLabel: string = '';
  @Prop active: boolean = false;
  @Prop isEnabled: boolean = true;
  @Prop buttonSize: number = CONTROL_TARGET_VP;
  @Prop iconSize: number = 0;
  @State private hovered: boolean = false;
  action: () => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(this.symbol)
        .fontSize(this.iconSize > 0 ? this.iconSize : (this.buttonSize <= 42 ? 22 : 26))
        .fontWeight(FontWeight.Bold)
        .symbolEffect(new BounceSymbolEffect(EffectScope.WHOLE), this.active ? 1 : -1)
        .fontColor([!this.isEnabled ? '#4DFFFFFF' : (this.active ? Tokens.accentOnDark : Color.White)])
    }
    .width(this.buttonSize)
    .height(this.buttonSize)
    .borderRadius(this.buttonSize / 2)
    .backgroundColor(this.hovered && this.isEnabled ? '#26FFFFFF' : Color.Transparent)
    .focusable(this.isEnabled)
    .enabled(this.isEnabled)
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .accessibilityText(this.a11yLabel)
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .onClick(() => this.action())
  }
}

// Shows the previous state's glyph first, then swaps to the new one so the replace effect morphs between them.
@Component
struct TapMorphGlyph {
  @Prop @Watch('restart') feedback: PlaybackTapFeedback = '';
  @State morphed: boolean = false;
  @State trigger: number = 0;
  private timer: number = -1;

  aboutToAppear(): void { this.restart(); }

  aboutToDisappear(): void { clearTimeout(this.timer); }

  restart(): void {
    clearTimeout(this.timer);
    this.morphed = false;
    this.timer = setTimeout((): void => {
      this.morphed = true;
      this.trigger++;
    }, 16);
  }

  build() {
    // 'pause' feedback = now paused, so it was playing: play_fill -> pause_fill (and the reverse).
    SymbolGlyph(($r(this.morphed === (this.feedback === 'play') ? 'sys.symbol.play_fill' : 'sys.symbol.pause_fill')))
      .fontSize(36)
      .fontColor([Color.White])
      .margin({ left: this.morphed === (this.feedback === 'play') ? 3 : 0 })
      .symbolEffect(new ReplaceSymbolEffect(EffectScope.WHOLE), this.trigger)
  }
}

// Native HarmonyOS LoadingProgress ring keeps turning smoothly on the render service.
@Component
struct PlayerLoadingRing {
  @Prop compact: boolean = false;

  build() {
    Stack({ alignContent: Alignment.Center }) {
      LoadingProgress()
        .width(this.compact ? 26 : 44)
        .height(this.compact ? 26 : 44)
        .color(Color.White)
        .enableLoading(true)
    }
    .width(this.compact ? 28 : 48)
    .height(this.compact ? 28 : 48)
  }
}

@Component
export struct PlayerOverlay {
  @Prop snapshot: PlayerControlsSnapshot | undefined = undefined;
  @Prop infoLine: string = '';
  @Prop colorTag: string = '';
  @Prop audioBadge: string = '';
  @Prop chapters: ReadonlyArray<PlayerChapter> = [];
  @Prop @Watch('onSnappedChapterChanged') snappedChapterIndex: number = -1;
  onSelectChapter: (index: number) => void = () => {};
  @Prop introOutro: IntroOutro | undefined = undefined;
  onIntroOutro: (kind: 'intro' | 'outro', clear: boolean) => void = () => {};
  @Prop aspectMode: VideoAspectMode = 'fit';
  @Prop activeMenuRoot: PlayerMenuRoot = 'none';
  @Prop menuSubPage: PlayerMenuSubPage = 'none';
  @Prop trackSnapshot: TrackSubtitleSnapshot | undefined = undefined;
  @Prop mpvCommandsEnabled: boolean = false;
  @Prop audioDelayMs: number = 0;
  @Prop mpvToolsEnabled: boolean = false;
  @Prop mpvAudio: MpvPlaybackAudio = DEFAULT_MPV_PLAYBACK_AUDIO;
  onSelectBoost: (percent: number) => void = () => {};
  onToggleNight: (on: boolean) => void = () => {};
  onSelectAudioEffectPreset: (preset: AudioEffectPreset) => void = () => {};
  onSelectAudioChannelMode: (mode: AudioChannelMode) => void = () => {};
  @Prop abLoopA: number = -1;
  @Prop abLoopB: number = -1;
  @Prop repeatOne: boolean = false;
  @Prop canRepeatOne: boolean = true;
  @Prop sleepMinutes: number = 0;
  @Prop @Watch('onZoomChanged') zoomScale: number = 1;
  @Prop @Watch('onZoomChanged') freeRotateDeg: number = 0;
  @Prop liveSystemVolumePercent: number | undefined = undefined;
  @State private zoomHudVisible: boolean = false;
  private zoomHudTimer: number = -1;
  private zoomHudHideAtMs: number = 0;
  @ObjectLink clock: PlaybackClockState;
  @Prop canPrev: boolean = false;
  @Prop canNext: boolean = false;
  @Prop pipSupported: boolean = false;
  @Prop playlist: ReadonlyArray<MediaItem> = [];
  @Prop playlistIndex: number = -1;
  @Prop topInsetVp: number = 0;
  @Prop bottomInsetVp: number = 0;
  @Prop leftInsetVp: number = 0;
  @Prop rightInsetVp: number = 0;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop osdText: string = '';
  @Prop osdMeterKind: '' | 'brightness' | 'volume' = '';
  @Prop osdMeterPercent: number = 0;
  @Prop osdMeterMax: number = 100;
  @Prop speedBoost: boolean = false;
  @Prop notice: string = '';
  @Prop noticeActionLabel: string = '';
  onNoticeAction: () => void = () => {};
  @Prop playbackTapFeedback: PlaybackTapFeedback = '';
  @Prop correlationId: string = '';
  @Prop phase: string = 'idle';
  @Prop openingBoot: boolean = false;
  @Prop bufferedMs: number = 0;
  @Prop bufferSpeedText: string = '';
  @Prop decodeText: string = '';
  @Prop decodeMode: DecodeMode = 'auto';
  @Prop mpvGpuBackend: MpvGpuBackend = 'opengl';
  @Prop mediaServerQuality: MediaServerQuality | undefined = undefined;
  @Prop vodAlternatives: ReadonlyArray<VodStreamCandidate> = [];
  @Prop vodActiveCandidateId: string = '';
  @Prop anime4kPreset: Anime4kPreset = 'off';
  @Prop debandMode: DebandMode = 'off';
  @Prop sdrToHdrMode: SdrToHdrMode = 'off';
  @Prop sourceIsHdr: boolean = false;
  @Prop toneMappingMode: ToneMappingMode = 'auto';
  @Prop deinterlaceMode: DeinterlaceMode = 'auto';
  @Prop videoColor: MpvVideoColor = DEFAULT_MPV_VIDEO_COLOR;
  @Prop videoRotate: VideoRotateDeg = 0;
  @Prop videoMirror: VideoMirrorMode = 'none';
  @Prop screenshotIncludeSubtitles: boolean = false;
  @Prop interpolationMode: InterpolationMode = 'off';
  @Prop showStatsOverlay: boolean = false;
  @Prop renderStats: MpvRenderStats | undefined = undefined;
  @Prop systemPerf: SystemPerfStats | undefined = undefined;
  @Prop subtitleFontSize: number = 48;
  @Prop subtitlePos: number = 100;
  @Prop subtitleAssOverride: boolean = false;
  @Prop secondarySubtitleTrackId: string | null = null;
  @Prop onlineSubQuery: string = '';
  @Prop onlineSubLangFilter: OnlineSubtitleLangFilter = 'all';
  @Prop onlineSubItems: Array<OnlineSubtitleItem> = [];
  @Prop onlineSubLoading: boolean = false;
  @Prop onlineSubError: string = '';
  @Prop onlineSubLoadingId: string = '';
  @Prop onlineSubAppliedIds: Array<string> = [];
  @Prop onlineSubSuggestions: Array<string> = [];
  @Prop onlineSubUnusedCount: number = 0;
  @Prop @Watch('syncAutoNext') ended: boolean = false;
  @Prop @Watch('syncAutoNext') autoNext: boolean = false;
  @State private autoNextLeft: number = 0;
  private autoNextTimer: number = -1;
  @State private boostOpacity: number = 1;
  @State private osdSnapScale: number = 1;
  private osdSnapTimer: number = -1;
  @State private widthVp: number = initialWidthVp();
  @State private heightVp: number = 0;
  @State private sliderWidthVp: number = 0;
  @State private magnetPullVp: number = 0;
  @State private thumbSnapAnimating: boolean = false;
  private touchDownX: number = 0;
  private touchMoved: boolean = false;
  private activeTouchId: number | undefined = undefined;
  private thumbAnimTimer: number = -1;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';

  onBack: () => void = () => {};
  onStartPip: () => void = () => {};
  onReplay: () => void = () => {};
  onCancelAutoNext: () => void = () => {};
  onTogglePlay: () => void = () => {};
  onPrev: () => void = () => {};
  onNext: () => void = () => {};
  onSelectPlaylistIndex: (index: number) => void = () => {};
  onSliderChange: (value: number, mode: SliderChangeMode, trackWidthVp?: number) => void = () => {};
  onSliderCancel: () => void = () => {};
  onToggleMenu: (root: PlayerMenuRoot) => void = () => {};
  onCloseMenu: () => void = () => {};
  onSelectEngine: (id: 'avplayer' | 'mpv') => void = () => {};
  onSelectDecodeMode: (mode: DecodeMode) => void = () => {};
  onSelectMpvGpuBackend: (backend: MpvGpuBackend) => void = () => {};
  onSelectMediaServerQuality: (quality: MediaServerQuality) => void = () => {};
  onSelectVodCandidate: (candidateId: string) => void = () => {};
  onSelectAnime4k: (preset: Anime4kPreset) => void = () => {};
  onSelectDeband: (mode: DebandMode) => void = () => {};
  onSelectSdrToHdr: (mode: SdrToHdrMode) => void = () => {};
  onSelectToneMapping: (mode: ToneMappingMode) => void = () => {};
  onSelectDeinterlace: (mode: DeinterlaceMode) => void = () => {};
  onUpdateVideoColor: (color: MpvVideoColor) => void = () => {};
  onResetVideoColor: () => void = () => {};
  onRotateVideo: () => void = () => {};
  onSelectVideoMirror: (mode: VideoMirrorMode) => void = () => {};
  onToggleScreenshotIncludeSubtitles: (enabled: boolean) => void = () => {};
  onSelectInterpolation: (mode: InterpolationMode) => void = () => {};
  onToggleStatsOverlay: (enabled: boolean) => void = () => {};
  onOpenSubPage: (page: PlayerMenuSubPage) => void = () => {};
  onStepBackMenu: () => void = () => {};
  onCycleAspectMode: () => void = () => {};
  onToggleLock: () => void = () => {};
  onSelectAudio: (id: string) => void = () => {};
  onSetAudioDelay: (delayMs: number) => void = () => {};
  onSetAbA: () => void = () => {};
  onSetAbB: () => void = () => {};
  onFrameStep: (forward: boolean) => void = () => {};
  onSeekSubtitleLine: (delta: -1 | 1) => void = () => {};
  onCaptureScreenshot: () => void = () => {};
  onClearAb: () => void = () => {};
  onResetZoom: () => void = () => {};
  onToggleRepeatOne: (on: boolean) => void = () => {};
  onSelectSleepMinutes: (minutes: number) => void = () => {};
  onSelectSubtitle: (id: string) => void = () => {};
  onDisableSubtitle: () => void = () => {};
  onSelectSecondarySubtitle: (id: string | null) => void = () => {};
  onPickExternalSubtitle: () => void = () => {};
  onOpenOnlineSubSearch: () => void = () => {};
  onUpdateOnlineSubQuery: (q: string) => void = () => {};
  onSubmitOnlineSubSearch: () => void = () => {};
  onSelectOnlineSubLangFilter: (f: OnlineSubtitleLangFilter) => void = () => {};
  onPickOnlineSub: (item: OnlineSubtitleItem) => void = () => {};
  onPruneUnusedOnlineSubs: () => void = () => {};
  onClearOnlineSubs: () => void = () => {};
  onRemoveExternalSubtitle: (trackId: string) => void = () => {};
  onClearExternalSubtitles: () => void = () => {};
  onAdjustSubtitleDelay: (delayMs: number) => void = () => {};
  onAdjustSubtitleScale: (scalePercent: number) => void = () => {};
  onAdjustSubtitleFontSize: (fontSize: number) => void = () => {};
  onAdjustSubtitlePos: (pos: number) => void = () => {};
  onToggleSubtitleAssOverride: (on: boolean) => void = () => {};
  onSelectRate: (rate: number) => void = () => {};
  onSetBrightness: (percent: number) => void = () => {};
  onSetVolume: (percent: number) => void = () => {};
  onSetOrientation: (orientation: PlayerDisplayOrientation) => void = () => {};
  onSetAspectMode: (mode: VideoAspectMode) => void = () => {};

  private isPlaying(): boolean {
    return this.snapshot?.phase === 'playing';
  }

  private effectiveWidthVp(): number {
    return this.widthVp > 0 ? this.widthVp : this.viewportWidthVp;
  }

  private effectiveHeightVp(): number {
    return this.heightVp > 0 ? this.heightVp : this.viewportHeightVp;
  }

  private isNarrowPhone(): boolean {
    const w: number = this.effectiveWidthVp();
    return w > 0 && w < 500;
  }

  private isTightLandscape(): boolean {
    const w: number = this.effectiveWidthVp();
    return !compactBottomBar(w) && (w - this.leftInsetVp - this.rightInsetVp) < 700;
  }

  private isLocked(): boolean {
    return this.snapshot?.locked === true;
  }

  private isVisible(): boolean {
    return this.snapshot?.controlsVisible === true;
  }

  private currentPositionMs(): number {
    if (this.clock.previewPositionMs >= 0) return this.clock.previewPositionMs;
    if (this.clock.positionMs > 0 || this.clock.durationMs > 0) return this.clock.positionMs;
    if (this.snapshot === undefined) return 0;
    return this.snapshot.previewPositionMs ?? this.snapshot.positionMs;
  }

  private rateText(): string {
    return formatSpeed(this.snapshot?.playbackRate ?? 1);
  }


  private isChapterSnapped(chapter: PlayerChapter): boolean {
    return this.snappedChapterIndex === chapter.index;
  }

  private isChapterHighlighted(chapter: PlayerChapter): boolean {
    if (this.snapshot?.isSeeking !== true) return false;
    const pos: number = this.currentPositionMs();
    return pos === chapter.timeMs || activeChapterIndex(this.chapters, pos) === chapter.index;
  }

  private isThumbSeeking(): boolean {
    return this.snapshot?.isSeeking === true;
  }

  private isThumbSnapped(): boolean {
    return this.snappedChapterIndex >= 0;
  }

  private thumbWidthVp(): number {
    if (this.isThumbSnapped()) return 17;
    return this.isThumbSeeking() ? 22 : 14;
  }

  private thumbHeightVp(): number {
    return this.isThumbSnapped() ? 17 : 14;
  }

  private thumbBgColor(): ResourceColor {
    if (this.isThumbSnapped()) return '#F0FFFFFF';
    return this.isThumbSeeking() ? '#E0FFFFFF' : '#FFFFFF';
  }

  private thumbBorder(): BorderOptions {
    if (this.isThumbSnapped()) return { width: 0.5, color: '#66FFFFFF' };
    if (this.isThumbSeeking()) return { width: 0.5, color: '#4DFFFFFF' };
    return { width: 0, color: Color.Transparent };
  }

  private thumbShadow(): ShadowOptions {
    if (this.isThumbSnapped()) {
      return { radius: 10, color: '#665CA8FF', offsetX: 0, offsetY: 0 };
    }
    if (this.isThumbSeeking()) {
      return { radius: 6, color: '#3D000000', offsetX: 0, offsetY: 1 };
    }
    return { radius: 5, color: '#38000000', offsetX: 0, offsetY: 1 };
  }

  /** Clean, bold, bare icon-only player control button (no circular backdrop). */
  @Builder
  private iconAction(symbol: Resource, a11yLabel: string, active: boolean, enabled: boolean, action: () => void) {
    OverlayIconButton({
      symbol: symbol,
      a11yLabel: a11yLabel,
      active: active,
      isEnabled: enabled,
      action: action
    })
  }

  /** Bare play/pause icon without forced circular backdrop. */
  @Builder
  private playPauseButton() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.isPlaying()) {
        SymbolGlyph($r('sys.symbol.pause_fill'))
          .fontSize(this.isNarrowPhone() ? 30 : 34)
          .fontWeight(FontWeight.Bold)
          .fontColor([Color.White])
      } else {
        SymbolGlyph($r('sys.symbol.play_fill'))
          .fontSize(this.isNarrowPhone() ? 30 : 34)
          .fontWeight(FontWeight.Bold)
          .fontColor([Color.White])
          .margin({ left: 3 })
      }
    }
    .width(this.isNarrowPhone() ? 48 : 56)
    .height(this.isNarrowPhone() ? 48 : 56)
    .borderRadius(this.isNarrowPhone() ? 24 : 28)
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.isPlaying() ? '暂停' : '播放')
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .onClick(() => this.onTogglePlay())
  }

  private supportsSideSubmenu(): boolean {
    return !this.usesBottomSheet() && this.effectiveWidthVp() >= 680;
  }

  private audioSupportsSideSubmenu(): boolean {
    return this.supportsSideSubmenu() && (this.trackSnapshot?.audio.tracks.length ?? 0) > 3;
  }

  @Builder
  private subtitlePopupBuilder() {
    PlayerSubtitleMenu({
      inSheet: this.usesBottomSheet(),
      viewportWidthVp: this.effectiveWidthVp(),
      viewportHeightVp: this.effectiveHeightVp(),
      subPage: this.menuSubPage,
      trackSnapshot: this.trackSnapshot,
      mpvCommandsEnabled: this.mpvCommandsEnabled,
      subtitleFontSize: this.subtitleFontSize,
      subtitlePos: this.subtitlePos,
      subtitleAssOverride: this.subtitleAssOverride,
      secondarySubtitleTrackId: this.secondarySubtitleTrackId,
      onlineSubQuery: this.onlineSubQuery,
      onlineSubLangFilter: this.onlineSubLangFilter,
      onlineSubItems: this.onlineSubItems,
      onlineSubLoading: this.onlineSubLoading,
      onlineSubError: this.onlineSubError,
      onlineSubLoadingId: this.onlineSubLoadingId,
      onlineSubAppliedIds: this.onlineSubAppliedIds,
      onlineSubSuggestions: this.onlineSubSuggestions,
      onlineSubUnusedCount: this.onlineSubUnusedCount,
      videoDurationMs: this.snapshot?.durationMs ?? 0,
      onSelectTrack: (id: string) => this.onSelectSubtitle(id),
      onDisableSubtitle: () => this.onDisableSubtitle(),
      onSelectSecondaryTrack: (id: string | null) => this.onSelectSecondarySubtitle(id),
      onOpenSubPage: (p: PlayerMenuSubPage) => this.onOpenSubPage(p),
      onStepBack: () => this.onStepBackMenu(),
      onPickExternal: () => this.onPickExternalSubtitle(),
      onOpenOnlineSubSearch: () => this.onOpenOnlineSubSearch(),
      onUpdateOnlineSubQuery: (q: string) => this.onUpdateOnlineSubQuery(q),
      onSubmitOnlineSubSearch: () => this.onSubmitOnlineSubSearch(),
      onSelectOnlineSubLangFilter: (f: OnlineSubtitleLangFilter) => this.onSelectOnlineSubLangFilter(f),
      onPickOnlineSub: (item: OnlineSubtitleItem) => this.onPickOnlineSub(item),
      onPruneUnusedOnlineSubs: () => this.onPruneUnusedOnlineSubs(),
      onClearOnlineSubs: () => this.onClearOnlineSubs(),
      onRemoveExternalSubtitle: (trackId: string) => this.onRemoveExternalSubtitle(trackId),
      onClearExternalSubtitles: () => this.onClearExternalSubtitles(),
      onAdjustDelay: (ms: number) => this.onAdjustSubtitleDelay(ms),
      onAdjustScale: (pct: number) => this.onAdjustSubtitleScale(pct),
      onAdjustFontSize: (size: number) => this.onAdjustSubtitleFontSize(size),
      onAdjustSubPos: (pos: number) => this.onAdjustSubtitlePos(pos),
      onToggleAssOverride: (on: boolean) => this.onToggleSubtitleAssOverride(on),
      onSwitchToMpv: () => this.onSelectEngine('mpv'),
      onCloseMenu: () => this.onCloseMenu()
    })
  }

  @Builder
  private audioPopupBuilder() {
    PlayerAudioMenu({
      inSheet: this.usesBottomSheet(),
      viewportWidthVp: this.effectiveWidthVp(),
      viewportHeightVp: this.effectiveHeightVp(),
      subPage: this.menuSubPage,
      trackSnapshot: this.trackSnapshot,
      audioBadge: this.audioBadge,
      audioDelayMs: this.audioDelayMs,
      mpvEnabled: this.mpvCommandsEnabled,
      nightMode: this.mpvAudio.nightMode,
      onSetAudioDelay: (ms: number) => this.onSetAudioDelay(ms),
      onToggleNight: (on: boolean) => this.onToggleNight(on),
      onSelectTrack: (id: string) => this.onSelectAudio(id),
      onSwitchToMpv: () => this.onSelectEngine('mpv'),
      onOpenSubPage: (sub: PlayerMenuSubPage) => this.onOpenSubPage(sub),
      onStepBack: () => this.onStepBackMenu(),
      onCloseMenu: () => this.onCloseMenu()
    })
  }

  @Builder
  private enginePopupBuilder() {
    PlayerEngineMenu({
      inSheet: this.usesBottomSheet(),
      standaloneCard: !this.usesBottomSheet(),
      viewportWidthVp: this.effectiveWidthVp(),
      viewportHeightVp: this.effectiveHeightVp(),
      engineId: this.snapshot?.engineId ?? '',
      switchable: this.phase !== 'error' && this.phase !== 'ended' && this.snapshot?.previewOnly !== true,
      decodeText: this.decodeText,
      decodeMode: this.decodeMode,
      mpvGpuBackend: this.mpvGpuBackend,
      onSelect: (id: 'avplayer' | 'mpv') => this.onSelectEngine(id),
      onSelectDecodeMode: (mode: DecodeMode) => this.onSelectDecodeMode(mode),
      onSelectMpvGpuBackend: (backend: MpvGpuBackend): void => this.onSelectMpvGpuBackend(backend)
    })
  }

  @Builder
  private speedPopupBuilder() {
    PlayerSpeedMenu({
      inSheet: this.usesBottomSheet(),
      standaloneCard: !this.usesBottomSheet(),
      viewportWidthVp: this.effectiveWidthVp(),
      viewportHeightVp: this.effectiveHeightVp(),
      currentRate: this.snapshot?.playbackRate ?? 1,
      onSelectRate: (r: number) => this.onSelectRate(r)
    })
  }

  @Builder
  private orientationPopupBuilder() {
    PlayerOrientationMenu({
      inSheet: this.usesBottomSheet(),
      standaloneCard: !this.usesBottomSheet(),
      viewportWidthVp: this.effectiveWidthVp(),
      viewportHeightVp: this.effectiveHeightVp(),
      currentOrientation: this.snapshot?.orientation ?? 'automatic',
      onSelectOrientation: (o: PlayerDisplayOrientation) => {
        this.onSetOrientation(o);
        this.onCloseMenu();
      }
    })
  }

  @Builder
  private playlistPopupBuilder() {
    PlayerPlaylistMenu({
      inSheet: this.usesBottomSheet(),
      standaloneCard: !this.usesBottomSheet(),
      viewportWidthVp: this.effectiveWidthVp(),
      viewportHeightVp: this.effectiveHeightVp(),
      items: this.playlist,
      currentIndex: this.playlistIndex,
      busy: !this.canPrev && !this.canNext,
      onSelectIndex: (index: number) => this.onSelectPlaylistIndex(index)
    })
  }

  @Builder
  private enhancePopupBuilder() {
    PlayerEnhanceMenu({
      inSheet: this.usesBottomSheet(),
      standaloneCard: !this.usesBottomSheet(),
      viewportWidthVp: this.effectiveWidthVp(),
      viewportHeightVp: this.effectiveHeightVp(),
      showBack: this.activeMenuRoot === 'more' && !this.supportsSideSubmenu(),
      mpvActive: this.snapshot?.engineId === 'mpv',
      anime4kPreset: this.anime4kPreset,
      debandMode: this.debandMode,
      sdrToHdrMode: this.sdrToHdrMode,
      sourceIsHdr: this.sourceIsHdr,
      interpolationMode: this.interpolationMode,
      showStatsOverlay: this.showStatsOverlay,
      onSelectAnime4k: (p: Anime4kPreset) => this.onSelectAnime4k(p),
      onSelectDeband: (m: DebandMode) => this.onSelectDeband(m),
      onSelectSdrToHdr: (m: SdrToHdrMode) => this.onSelectSdrToHdr(m),
      onSelectInterpolation: (mode: InterpolationMode) => this.onSelectInterpolation(mode),
      onToggleStatsOverlay: (on: boolean) => this.onToggleStatsOverlay(on),
      onStepBack: () => this.onStepBackMenu()
    })
  }

  @Builder
  private morePopupBuilder() {
    this.moreMenu()
  }

  private engineBadgeText(): string {
    return this.snapshot?.engineId === 'mpv' ? 'MPV' : (this.snapshot?.engineId === 'avplayer' ? 'AV' : '');
  }

  @Builder
  private moreMenu() {
    PlayerMoreMenu({
      inSheet: this.usesBottomSheet(),
      viewportWidthVp: this.effectiveWidthVp(),
      viewportHeightVp: this.effectiveHeightVp(),
      subPage: this.menuSubPage,
      brightnessPercent: this.snapshot?.brightnessPercent,
      volumePercent: boostedSliderValue(this.liveSystemVolumePercent ?? this.snapshot?.volumePercent, this.mpvToolsEnabled ? this.mpvAudio.gainPercent : 100),
      volumeMaxPercent: this.mpvToolsEnabled ? this.mpvAudio.boostPercent : 100,
      boostEnabled: this.mpvToolsEnabled,
      boostPercent: this.mpvAudio.boostPercent,
      nightMode: this.mpvAudio.nightMode,
      audioEffectPreset: this.mpvAudio.effectPreset,
      audioChannelMode: this.mpvAudio.channelMode,
      toneMappingMode: this.toneMappingMode,
      deinterlaceMode: this.deinterlaceMode,
      videoColor: this.videoColor,
      videoRotate: this.videoRotate,
      videoMirror: this.videoMirror,
      screenshotIncludeSubtitles: this.screenshotIncludeSubtitles,
      onSelectBoost: (p: number) => this.onSelectBoost(p),
      onToggleNight: (on: boolean) => this.onToggleNight(on),
      onSelectAudioEffectPreset: (preset: AudioEffectPreset) => this.onSelectAudioEffectPreset(preset),
      onSelectAudioChannelMode: (mode: AudioChannelMode) => this.onSelectAudioChannelMode(mode),
      onSelectToneMapping: (mode: ToneMappingMode) => this.onSelectToneMapping(mode),
      onSelectDeinterlace: (mode: DeinterlaceMode) => this.onSelectDeinterlace(mode),
      onUpdateVideoColor: (color: MpvVideoColor) => this.onUpdateVideoColor(color),
      onResetVideoColor: () => this.onResetVideoColor(),
      onRotateVideo: () => this.onRotateVideo(),
      onSelectVideoMirror: (mode: VideoMirrorMode) => this.onSelectVideoMirror(mode),
      onToggleScreenshotIncludeSubtitles: (enabled: boolean) => this.onToggleScreenshotIncludeSubtitles(enabled),
      orientation: this.snapshot?.orientation ?? 'automatic',
      aspectMode: this.aspectMode,
      colorTag: this.colorTag,
      audioBadge: this.audioBadge,
      chapters: this.chapters,
      activeChapter: activeChapterIndex(this.chapters, this.currentPositionMs()),
      onSelectChapter: (index: number) => this.onSelectChapter(index),
      introOutro: this.introOutro,
      onIntroOutro: (kind: 'intro' | 'outro', clear: boolean) => this.onIntroOutro(kind, clear),
      infoLine: this.infoLine,
      volumeStatus: this.snapshot?.volumeStatus ?? '',
      correlationId: this.correlationId,
      showCompactControls: compactBottomBar(this.widthVp),
      showEnhanceAction: !showsEnhanceButton(this.widthVp, this.pipSupported),
      anime4kPreset: this.anime4kPreset,
      debandMode: this.debandMode,
      sdrToHdrMode: this.sdrToHdrMode,
      sourceIsHdr: this.sourceIsHdr,
      interpolationMode: this.interpolationMode,
      showStatsOverlay: this.showStatsOverlay,
      onSelectAnime4k: (p: Anime4kPreset) => this.onSelectAnime4k(p),
      onSelectDeband: (m: DebandMode) => this.onSelectDeband(m),
      onSelectSdrToHdr: (m: SdrToHdrMode) => this.onSelectSdrToHdr(m),
      onSelectInterpolation: (mode: InterpolationMode) => this.onSelectInterpolation(mode),
      onToggleStatsOverlay: (on: boolean) => this.onToggleStatsOverlay(on),
      showPipAction: this.pipSupported && compactBottomBar(this.widthVp),
      engineLabel: this.snapshot?.engineId === 'mpv' ? 'MPV' : (this.snapshot?.engineId === 'avplayer' ? 'AVPlayer' : ''),
      mediaServerQuality: this.mediaServerQuality,
      onSelectMediaServerQuality: (q: MediaServerQuality) => this.onSelectMediaServerQuality(q),
      vodAlternatives: this.vodAlternatives,
      vodActiveCandidateId: this.vodActiveCandidateId,
      onSelectVodCandidate: (candidateId: string) => this.onSelectVodCandidate(candidateId),
      onOpenAudio: () => this.onToggleMenu('audio'),
      onOpenEngine: () => this.onToggleMenu('engine'),
      mpvToolsEnabled: this.mpvToolsEnabled,
      zoomScale: this.zoomScale,
      repeatOne: this.repeatOne,
      canRepeatOne: this.canRepeatOne,
      sleepMinutes: this.sleepMinutes,
      onResetZoom: () => this.onResetZoom(),
      onToggleRepeatOne: (on: boolean) => this.onToggleRepeatOne(on),
      onSelectSleepMinutes: (m: number) => this.onSelectSleepMinutes(m),
      onSetAbA: () => this.onSetAbA(),
      onSetAbB: () => this.onSetAbB(),
      onClearAb: () => this.onClearAb(),
      onFrameStep: (forward: boolean) => this.onFrameStep(forward),
      onSeekSubtitleLine: (delta: -1 | 1) => this.onSeekSubtitleLine(delta),
      onCaptureScreenshot: () => this.onCaptureScreenshot(),
      onStartPip: () => this.onStartPip(),
      playbackRate: this.snapshot?.playbackRate ?? 1,
      onSelectRate: (r: number) => this.onSelectRate(r),
      onSetBrightness: (v: number) => this.onSetBrightness(v),
      onSetVolume: (v: number) => this.onSetVolume(v),
      onSetOrientation: (o: PlayerDisplayOrientation) => this.onSetOrientation(o),
      onSetAspectMode: (m: VideoAspectMode) => this.onSetAspectMode(m),
      onOpenSubPage: (p: PlayerMenuSubPage) => this.onOpenSubPage(p),
      onStepBack: () => this.onStepBackMenu(),
      onCloseMenu: () => this.onCloseMenu()
    })
  }

  @Builder
  private narrowMenu() {
    if (this.activeMenuRoot === 'playlist') {
      Column() {
        this.playlistPopupBuilder()
      }.width('100%').padding({ bottom: this.bottomInsetVp })
    } else {
      Scroll() {
        Column() {
          if (this.activeMenuRoot === 'audio') this.audioPopupBuilder()
          else if (this.activeMenuRoot === 'subtitle') this.subtitlePopupBuilder()
          else if (this.activeMenuRoot === 'engine') this.enginePopupBuilder()
          else if (this.activeMenuRoot === 'speed') this.speedPopupBuilder()
          else if (this.activeMenuRoot === 'more') this.morePopupBuilder()
          else if (this.activeMenuRoot === 'enhance') this.enhancePopupBuilder()
        }.width('100%').padding({ bottom: this.bottomInsetVp })
      }.width('100%').scrollBar(BarState.Auto)
    }
  }

  // Visible while the scale changes (pinch) and for 1.5 s after the last change.
  onZoomChanged(): void {
    this.zoomHudHideAtMs = Date.now() + 1500;
    if (!this.zoomHudVisible) this.zoomHudVisible = true;
    if (this.zoomHudTimer === -1) {
      this.zoomHudTimer = setTimeout((): void => {
        const left: number = this.zoomHudHideAtMs - Date.now();
        if (left > 40) {
          this.scheduleZoomHudHide(left);
          return;
        }
        this.zoomHudTimer = -1;
        this.getUIContext().animateTo({ duration: Motion.fadeNormal }, (): void => { this.zoomHudVisible = false; });
      }, 1500);
    }
  }

  private scheduleZoomHudHide(delayMs: number): void {
    this.zoomHudTimer = setTimeout((): void => {
      const left: number = this.zoomHudHideAtMs - Date.now();
      if (left > 40) {
        this.scheduleZoomHudHide(left);
        return;
      }
      this.zoomHudTimer = -1;
      this.getUIContext().animateTo({ duration: Motion.fadeNormal }, (): void => { this.zoomHudVisible = false; });
    }, Math.max(50, delayMs));
  }

  // Every cancel path (back, prev/next, replay, seek, play/pause, page hide, engine switch) drops ended or autoNext.
  syncAutoNext(): void {
    clearInterval(this.autoNextTimer);
    this.autoNextLeft = 0;
    if (!this.ended || !this.autoNext) return;
    this.autoNextLeft = AUTO_NEXT_SECONDS;
    this.autoNextTimer = setInterval((): void => {
      this.autoNextLeft--;
      if (this.autoNextLeft > 0) return;
      clearInterval(this.autoNextTimer);
      this.onNext();
    }, 1000);
  }

  onSnappedChapterChanged(): void {
    clearTimeout(this.osdSnapTimer);
    clearTimeout(this.thumbAnimTimer);
    this.thumbSnapAnimating = true;
    this.thumbAnimTimer = setTimeout((): void => {
      this.thumbSnapAnimating = false;
    }, 180);
    if (this.snappedChapterIndex >= 0) {
      this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
        this.osdSnapScale = 1.07;
      });
      this.osdSnapTimer = setTimeout((): void => {
        this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
          this.osdSnapScale = 1;
        });
      }, 120);
    } else {
      this.magnetPullVp = 0;
      this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
        this.osdSnapScale = 1;
      });
    }
  }

  aboutToDisappear(): void { clearTimeout(this.zoomHudTimer); clearTimeout(this.osdSnapTimer); clearTimeout(this.thumbAnimTimer); clearInterval(this.autoNextTimer); }

  private popupBgColor(): ResourceColor {
    return canUseMaterial(this.materialEnabled, this.materialLevel) ? Color.Transparent : '#141A24';
  }

  private popupTransition(fromTop: boolean): TransitionEffect {
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
        .combine(TransitionEffect.scale({ x: 0.95, y: 0.95 }).animation({ curve: Motion.springQuick }))
        .combine(TransitionEffect.translate({ y: fromTop ? -6 : 6 }).animation({ curve: Motion.springQuick })),
      TransitionEffect.OPACITY.animation({ duration: 110, curve: Curve.EaseIn })
        .combine(TransitionEffect.scale({ x: 0.97, y: 0.97 }).animation({ duration: 110, curve: Curve.EaseIn }))
        .combine(TransitionEffect.translate({ y: fromTop ? -4 : 4 }).animation({ duration: 110, curve: Curve.EaseIn }))
    );
  }

  private isBufferComplete(): boolean {
    return this.bufferSpeedText.startsWith('已全部缓存');
  }

  private bufferSpeedPrimary(): string {
    const idx: number = this.bufferSpeedText.indexOf(' · ');
    return idx >= 0 ? this.bufferSpeedText.slice(0, idx) : this.bufferSpeedText;
  }

  private bufferSpeedSecondary(): string {
    const idx: number = this.bufferSpeedText.indexOf(' · ');
    return idx >= 0 ? this.bufferSpeedText.slice(idx) : '';
  }

  private usesBottomSheet(): boolean {
    return compactBottomBar(this.widthVp) &&
      ['audio', 'subtitle', 'engine', 'speed', 'more', 'playlist', 'enhance'].includes(this.activeMenuRoot);
  }

  private capsuleTop(): number {
    return this.topInsetVp + (this.isVisible() ? 68 : 16);
  }

  private bottomHudTop(): number {
    const bottomControls: number = this.isVisible() ? 108 : 0;
    return this.heightVp - this.bottomInsetVp - bottomControls;
  }

  private centerHudHalfHeight(): number {
    if (this.ended) return CONTROL_TARGET_VP / 2;
    if (!this.isLocked() && this.playbackTapFeedback !== '') return 36;
    if (this.osdText.length > 0 && !this.speedBoost) return Tokens.fontTitle + Tokens.space3;
    return showsLoading(this.phase) ? 24 : 0;
  }

  private hasHudActions(): boolean {
    return this.abLoopA >= 0 || ((this.zoomScale !== 1 || Math.abs(this.freeRotateDeg) >= 0.5) && this.zoomHudVisible);
  }

  private centerHudOffset(): number {
    const halfHeight: number = this.centerHudHalfHeight();
    if (this.ended || halfHeight === 0 || !this.hasHudActions()) return 0;
    const center: number = this.heightVp / 2;
    const needed: number = this.capsuleTop() + CONTROL_TARGET_VP + Tokens.space1 + halfHeight - center;
    const available: number = this.bottomHudTop() - halfHeight - center;
    return Math.max(0, Math.min(needed, available));
  }

  private prioritizeHudActions(): boolean {
    const halfHeight: number = this.centerHudHalfHeight();
    const rowBottom: number = this.capsuleTop() + CONTROL_TARGET_VP;
    const centerTop: number = this.heightVp / 2 + this.centerHudOffset() - halfHeight - Tokens.space1;
    return !this.ended && halfHeight > 0 && this.hasHudActions() &&
      this.bottomHudTop() >= rowBottom && centerTop < rowBottom;
  }

  private hudHeight(top: number): number {
    const halfHeight: number = this.centerHudHalfHeight();
    const centerEdge: number = halfHeight === 0 || this.prioritizeHudActions() ? this.bottomHudTop() :
      this.heightVp / 2 + this.centerHudOffset() - halfHeight - Tokens.space1;
    return Math.max(0, Math.min(centerEdge, this.bottomHudTop()) - top);
  }

  @Builder
  private introHud() {
    if (this.notice !== '' && !this.ended) {
      Row() {
        PlayerHudSurface({ radius: Tokens.radiusXL }) {
          Row({ space: Tokens.space2 }) {
            Text(this.notice).fontSize(Tokens.fontBody).fontColor(Color.White).maxLines(1)
            if (this.noticeActionLabel !== '') {
              Text(this.noticeActionLabel)
                .fontSize(Tokens.fontCaption)
                .fontWeight(FontWeight.Medium)
                .fontColor(Tokens.accentOnDark)
                .padding({ left: Tokens.space2, right: Tokens.space2, top: 4, bottom: 4 })
                .borderRadius(Tokens.radiusS)
                .backgroundColor('#28FFFFFF')
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .onClick(() => this.onNoticeAction())
            }
          }
          .alignItems(VerticalAlign.Center)
          .padding({ left: Tokens.space5, right: this.noticeActionLabel !== '' ? Tokens.space3 : Tokens.space5, top: Tokens.space2, bottom: Tokens.space2 })
        }
      }
      .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal }))
      .hitTestBehavior(this.noticeActionLabel !== '' ? HitTestMode.Default : HitTestMode.None)
    }
  }

  @Builder
  private topHudCapsules(short: boolean) {
    Flex({
      direction: short ? FlexDirection.Row : FlexDirection.Column,
      wrap: short ? FlexWrap.Wrap : FlexWrap.NoWrap,
      justifyContent: short ? FlexAlign.Center : FlexAlign.Start,
      alignItems: ItemAlign.Center,
      alignContent: FlexAlign.Start,
      space: { main: LengthMetrics.vp(Tokens.space2), cross: LengthMetrics.vp(Tokens.space2) }
    }) {
      if (!short) {
        this.introHud()
      }
      if (!this.isLocked() && this.abLoopA >= 0) {
        Row() {
          PlayerHudSurface() {
            Row({ space: Tokens.space2 }) {
              Text(`A ${formatPlaybackTime(this.abLoopA)}${this.abLoopB >= 0 ? ` – B ${formatPlaybackTime(this.abLoopB)}` : ''}`)
                .fontSize(Tokens.fontCaption).fontColor(Color.White)
              if (this.abLoopB < 0) {
                Text('设 B')
                  .fontSize(Tokens.fontCaption)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Tokens.accentOnDark)
                  .padding({ left: Tokens.space2, right: Tokens.space2, top: 4, bottom: 4 })
                  .borderRadius(Tokens.radiusS)
                  .backgroundColor('#28FFFFFF')
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onSetAbB())
              }
              OverlayIconButton({ symbol: $r('sys.symbol.xmark_circle_fill'), a11yLabel: '清除 A-B', action: () => this.onClearAb() })
            }
            .padding({ left: Tokens.space3, right: Tokens.space2 })
          }
        }
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
          .combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }).animation({ curve: Motion.springQuick })))
      }
      if (!this.isLocked() && (this.zoomScale !== 1 || Math.abs(this.freeRotateDeg) >= 0.5) && (this.zoomHudVisible || this.isVisible())) {
        Row() {
          PlayerHudSurface() {
            Row({ space: Tokens.space2 }) {
              Text(Math.abs(this.freeRotateDeg) >= 0.5
                ? `${this.zoomScale.toFixed(1)}× · ${Math.round(this.freeRotateDeg)}°`
                : `${this.zoomScale.toFixed(1)}×`)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .fontFeature("'tnum' 1")
              OverlayIconButton({ symbol: $r('sys.symbol.arrow_counterclockwise'), a11yLabel: '还原缩放', buttonSize: 32, iconSize: 16, action: () => this.onResetZoom() })
            }
            .padding({ left: Tokens.space3, right: Tokens.space2 })
          }
        }
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal }))
      }
      if (showsLoading(this.phase) && this.prioritizeHudActions()) {
        PlayerLoadingRing({ compact: true })
          .accessibilityText('正在加载')
          .hitTestBehavior(HitTestMode.None)
      }
      if (short) {
        this.introHud()
      }
      if (!this.ended && this.speedBoost && this.osdText.length > 0) {
        Row() {
          PlayerHudSurface({ radius: Tokens.radiusXL }) {
            Text(this.osdText)
              .fontSize(Tokens.fontBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .padding({ left: Tokens.space5, right: Tokens.space5, top: Tokens.space2, bottom: Tokens.space2 })
              .opacity(this.boostOpacity)
              .onAppear(() => {
                this.boostOpacity = 1;
                this.getUIContext().animateTo({ duration: Motion.fadeNormal * 4, iterations: -1,
                  playMode: PlayMode.Alternate, curve: Curve.EaseInOut }, () => { this.boostOpacity = 0.68; });
              })
          }
        }
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
          .combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }).animation({ curve: Motion.springQuick })))
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  private renderStatsHud() {
    Column() {
      PlayerHudSurface({ radius: Tokens.radiusS }) {
        Column({ space: 2 }) {
          if (this.snapshot?.engineId === 'mpv') {
            Text(`MPV · ${this.renderStats?.hwdecCurrent ?? '--'}${this.renderStats?.gpuBackend !== undefined && this.renderStats.gpuBackend.length > 0 ? ` · ${this.renderStats.gpuBackend}` : ''}  ·  ${this.renderStats?.sourceRes ?? '--'} → ${this.renderStats?.outputRes ?? '--'}`)
              .fontSize(11)
              .lineHeight(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(`帧率  源 ${this.renderStats?.sourceFps ?? '--'} · 输出 ${this.renderStats?.filterFps ?? '--'}  ·  显示  屏 ${this.renderStats?.displayFps ?? '--'} · 估 ${this.renderStats?.estimatedDisplayFps ?? '--'}`)
              .fontSize(10.5)
              .lineHeight(13)
              .fontColor('#EBFFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(`视 ${this.renderStats?.videoBitrate ?? '--'} · 音 ${this.renderStats?.audioBitrate ?? '--'} · 丢 ${this.renderStats?.droppedFrames ?? 0}  ·  A4K ${anime4kLabel(this.anime4kPreset)}(${this.renderStats?.activeShaderCount ?? 0}) · 补帧${this.renderStats?.interpolationActive ? '已激活' : (this.interpolationMode !== 'off' ? '已开启' : '关闭')}`)
              .fontSize(10.5)
              .lineHeight(13)
              .fontColor('#D9FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          } else {
            Text(`${this.snapshot?.engineId === 'avplayer' ? 'AVPlayer' : '引擎'} · ${this.decodeText}`)
              .fontSize(11)
              .lineHeight(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text('性能统计仅 MPV 引擎提供')
              .fontSize(10.5)
              .lineHeight(13)
              .fontColor('#D9FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (this.systemPerf !== undefined) {
            Row({ space: 8 }) {
              Text(formatSystemPerfCpuLine(this.systemPerf))
                .fontSize(10)
                .lineHeight(13)
                .fontColor('#EBFFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(formatSystemPerfMemLine(this.systemPerf))
                .fontSize(10)
                .lineHeight(13)
                .fontColor('#EBFFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .padding({ top: 3 })
            .margin({ top: 1 })
            .border({ width: { top: 0.5 }, color: '#29FFFFFF' })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(Tokens.radiusS)
        .backgroundColor('#AD0B0F17')
      }
    }
    .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
      .combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }).animation({ curve: Motion.springQuick })))
    .flexShrink(1)
    .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Stack() {
      Column().width(1).height(1)
        .bindSheet(this.usesBottomSheet(), this.narrowMenu(), {
          height: '62%', preferType: SheetType.BOTTOM, dragBar: true, showClose: false,
          backgroundColor: this.popupBgColor(),
          blurStyle: canUseMaterial(this.materialEnabled, this.materialLevel) ? BlurStyle.Thick : BlurStyle.NONE,
          onDisappear: () => { if (this.usesBottomSheet()) this.onCloseMenu(); }
        })
      if (this.hudHeight(this.capsuleTop()) > 0) {
        Column() {
          Scroll() {
            Column() {
              this.topHudCapsules(this.prioritizeHudActions() ||
                this.hudHeight(this.capsuleTop()) < 2 * CONTROL_TARGET_VP + Tokens.space2)
              if (compactBottomBar(this.widthVp) && this.showStatsOverlay && !this.ended) {
                Row() {
                  this.renderStatsHud()
                }
                .width('100%')
                .hitTestBehavior(HitTestMode.None)
              }
            }
          }
          .width('100%')
          .constraintSize({ maxHeight: this.hudHeight(this.capsuleTop()) })
          .scrollBar(BarState.Auto)
          .clip(true)
          .hitTestBehavior(this.hasHudActions() ? HitTestMode.Transparent : HitTestMode.None)
        }
        .width(compactBottomBar(this.widthVp) ?
          Math.min(320, Math.max(0, this.widthVp - this.leftInsetVp - this.rightInsetVp)) : '50%')
        .position({ left: '50%', top: this.capsuleTop() })
        .translate({ x: '-50%' })
        .hitTestBehavior(HitTestMode.Transparent)
      }
      // Compact layouts put stats below the capsules so the two HUDs can use the same width.
      if (!compactBottomBar(this.widthVp) && this.showStatsOverlay && !this.ended &&
        this.hudHeight(this.capsuleTop()) > 0) {
        Row() {
          this.renderStatsHud()
        }
        .constraintSize({ maxWidth: '38%', maxHeight: this.hudHeight(this.capsuleTop()) })
        .padding({ left: this.leftInsetVp + Tokens.space4, right: Tokens.space2 })
        .position({ left: 0, top: this.capsuleTop() })
        .clip(true)
        .hitTestBehavior(HitTestMode.None)
      }

      // Gesture OSD pill
      if (!this.ended && this.osdText.length > 0 && !this.speedBoost && !this.prioritizeHudActions()) {
        Row() {
          PlayerHudSurface({ radius: Tokens.radiusXL }) {
            if (this.osdMeterKind !== '') {
              Row({ space: Tokens.space3 }) {
                SymbolGlyph(this.osdMeterKind === 'brightness'
                  ? $r('sys.symbol.sun_max_fill')
                  : (this.osdMeterPercent <= 0 ? $r('sys.symbol.speaker_slash_fill') : $r('sys.symbol.speaker_wave_2_fill')))
                  .fontSize(20)
                  .fontColor([this.osdMeterKind === 'volume' && this.osdMeterPercent > 100 ? '#F59E0B' : Color.White])
                Stack({ alignContent: Alignment.Start }) {
                  Row().width('100%').height(4).borderRadius(2).backgroundColor('#4DFFFFFF')
                  Row()
                    .width(`${Math.max(0, Math.min(100, (this.osdMeterPercent / Math.max(100, this.osdMeterMax)) * 100))}%`)
                    .height(4)
                    .borderRadius(2)
                    .backgroundColor(this.osdMeterKind === 'volume' && this.osdMeterPercent > 100 ? '#F59E0B' : Tokens.accentOnDark)
                }
                .width(108)
                .height(8)
                Text(this.osdText)
                  .fontSize(Tokens.fontBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .fontFeature("'tnum' 1")
                  .maxLines(1)
              }
              .alignItems(VerticalAlign.Center)
              .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space3, bottom: Tokens.space3 })
            } else {
              Text(this.osdText)
                .fontSize(Tokens.fontTitle)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .fontFeature("'tnum' 1")
                .padding({ left: Tokens.space5, right: Tokens.space5, top: Tokens.space3, bottom: Tokens.space3 })
            }
          }
        }
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }))
          .animation({ curve: Motion.springQuick }))
        .scale({ x: this.osdSnapScale, y: this.osdSnapScale })
        .translate({ y: this.centerHudOffset() })
        .hitTestBehavior(HitTestMode.None)
      }

      // Locked state unlock icon
      if (this.isLocked()) {
        Column() {
          ImmersivePressSurface({
            bgColor: '#99080B10',
            radius: CONTROL_TARGET_VP / 2,
            fixedWidth: CONTROL_TARGET_VP,
            fixedHeight: CONTROL_TARGET_VP,
            a11yLabel: '解锁屏幕',
            onTap: (): void => this.onToggleLock()
          }) {
            SymbolGlyph($r('sys.symbol.lock_fill')).fontSize(26).fontWeight(FontWeight.Bold).fontColor([Color.White])
          }
        }
        .position({ left: Math.max(Tokens.space5, this.leftInsetVp + Tokens.space3), top: '50%' })
        .translate({ y: '-50%' })
        .enabled(this.isVisible())
        .opacity(this.isVisible() ? 1 : 0)
        .animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut })
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
          .combine(TransitionEffect.scale({ x: 0.9, y: 0.9 }).animation({ curve: Motion.springQuick })))
        .hitTestBehavior(this.isVisible() ? HitTestMode.Default : HitTestMode.None)
      }

      // Center: end screen, loading spinner, or tap feedback (end screen buttons guarded while locked)
      if (this.ended && !this.isLocked()) {
        Row({ space: Tokens.space6 }) {
          if (this.autoNextLeft > 0) {
            ImmersivePressSurface({
              bgColor: Tokens.accentFill,
              radius: Tokens.touchMin / 2,
              a11yLabel: '下一集',
              onTap: (): void => this.onNext()
            }) {
              Text('下一集 · ' + this.autoNextLeft + ' 秒后播放')
                .fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                .padding({ left: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6, right: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6 })
            }
            ImmersivePressSurface({
              bgColor: '#44FFFFFF',
              radius: Tokens.touchMin / 2,
              a11yLabel: '取消',
              onTap: (): void => this.onCancelAutoNext()
            }) {
              Text('取消').fontSize(Tokens.fontBody).fontColor(Color.White)
                .padding({ left: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6, right: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6 })
            }
          } else {
            ImmersivePressSurface({
              bgColor: Tokens.accentFill,
              radius: Tokens.touchMin / 2,
              a11yLabel: '重播',
              onTap: (): void => this.onReplay()
            }) {
              Text('重播').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                .padding({ left: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6, right: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6 })
            }
            if (this.canNext) {
              ImmersivePressSurface({
                bgColor: '#44FFFFFF',
                radius: Tokens.touchMin / 2,
                a11yLabel: '下一集',
                onTap: (): void => this.onNext()
              }) {
                Text('下一集').fontSize(Tokens.fontBody).fontColor(Color.White)
                  .padding({ left: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6, right: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6 })
              }
            }
            ImmersivePressSurface({
              bgColor: '#44FFFFFF',
              radius: Tokens.touchMin / 2,
              a11yLabel: '返回',
              onTap: (): void => this.onBack()
            }) {
              Text('返回').fontSize(Tokens.fontBody).fontColor(Color.White)
                .padding({ left: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6, right: this.isNarrowPhone() ? Tokens.space4 : Tokens.space6 })
            }
          }
        }
        .position({ left: '50%', top: '50%' })
        .translate({ x: '-50%', y: '-50%' })
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut })
          .combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }).animation({ curve: Motion.springPanel })))
      } else if ((showsLoading(this.phase) || this.openingBoot) && !this.prioritizeHudActions()) {
        Stack({ alignContent: Alignment.Center }) {
          PlayerLoadingRing()
            .translate({ y: this.centerHudOffset() })
          Text(this.phase === 'buffering'
            ? (this.bufferSpeedText.length > 0 ? `缓冲中 · ${this.bufferSpeedText}` : '缓冲中…')
            : (this.bufferSpeedText.length > 0 ? `加载中 · ${this.bufferSpeedText}` : '加载中…'))
            .fontSize(Tokens.fontCaption)
            .fontColor('#E6FFFFFF')
            .maxLines(1)
            .translate({ y: this.centerHudOffset() + 36 })
        }
        .width('100%').height('100%')
        .accessibilityText('正在加载')
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut }))
        .hitTestBehavior(HitTestMode.None)
      } else if (!this.isLocked() && this.playbackTapFeedback !== '' && !this.prioritizeHudActions()) {
        Stack({ alignContent: Alignment.Center }) {
          TapMorphGlyph({ feedback: this.playbackTapFeedback })
        }
          .width(72)
          .height(72)
          .translate({ y: this.centerHudOffset() })
          .borderRadius(36)
          .backgroundColor('#CC141A24')
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.82, y: 0.82 }))
            .animation({ duration: 170, curve: Curve.EaseOut }))
          .accessibilityLevel('no-hide-descendants')
          .hitTestBehavior(HitTestMode.None)
      }

      if (!this.isLocked()) {
        // Top gradient bar
        Column() {
          Row({ space: this.isNarrowPhone() ? Tokens.space1 : Tokens.space2 }) {
            this.iconAction($r('sys.symbol.chevron_left'), '返回', false, true, () => this.onBack())

            Column({ space: 3 }) {
              Row({ space: Tokens.space2 }) {
                Text(this.snapshot?.mediaTitle ?? '')
                  .fontSize(Tokens.fontTitle)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: (this.snapshot?.mediaFileName && !this.isNarrowPhone()) ? '72%' : '100%' })
                if (this.snapshot?.mediaFileName && !this.isNarrowPhone()) {
                  Text(this.snapshot.mediaFileName)
                    .fontSize(Tokens.fontCaption)
                    .fontColor('#CCFFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              Row({ space: Tokens.space2 }) {
                if (this.colorTag.length > 0) {
                  FormatBadge({ tag: this.colorTag })
                }
                if (this.audioBadge !== '') {
                  FormatBadge({ tag: this.audioBadge })
                }
                if (this.infoLine.length > 0) {
                  Text(this.infoLine)
                    .fontSize(Tokens.fontCaption)
                    .fontColor('#CCFFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row({ space: this.isNarrowPhone() ? 0 : Tokens.space2 }) {
              Column() {
                this.iconAction($r('sys.symbol.text_dot_rectangle_fill'), '字幕', this.activeMenuRoot === 'subtitle', true,
                  () => this.onToggleMenu('subtitle'))
              }
              .id('player-subtitle-panel-open')
              .bindPopup(!compactBottomBar(this.widthVp) && this.activeMenuRoot === 'subtitle', {
                builder: this.subtitlePopupBuilder,
                placement: Placement.BottomRight,
                enableArrow: false,
                autoCancel: true,
                targetSpace: 6,
                transition: this.popupTransition(true),
                popupColor: Color.Transparent,
                backgroundBlurStyle: BlurStyle.NONE,
                backgroundEffect: undefined,
                radius: Tokens.radiusL,
                shadow: { radius: 0, color: Color.Transparent },
                onStateChange: (event: PopupStateChangeParam): void => {
                  if (!event.isVisible && this.activeMenuRoot === 'subtitle') this.onCloseMenu();
                }
              })

              if (!compactBottomBar(this.widthVp)) {
                Column() {
                  this.iconAction($r('sys.symbol.headphones_fill'), '音轨', this.activeMenuRoot === 'audio', true,
                    () => this.onToggleMenu('audio'))
                }
                .id('player-audio-panel-open')
                .bindPopup(!compactBottomBar(this.widthVp) && this.activeMenuRoot === 'audio', {
                  builder: this.audioPopupBuilder,
                  placement: Placement.BottomRight,
                  enableArrow: false,
                  autoCancel: true,
                  targetSpace: 6,
                  transition: this.popupTransition(true),
                  popupColor: Color.Transparent,
                  backgroundBlurStyle: BlurStyle.NONE,
                  backgroundEffect: undefined,
                  radius: Tokens.radiusL,
                  shadow: { radius: 0, color: Color.Transparent },
                  onStateChange: (event: PopupStateChangeParam): void => {
                    if (!event.isVisible && this.activeMenuRoot === 'audio') this.onCloseMenu();
                  }
                })

                Column() {
                  Stack({ alignContent: Alignment.BottomEnd }) {
                    this.iconAction($r('sys.symbol.square_stack_3d_fill'), '播放引擎', this.activeMenuRoot === 'engine', true,
                      () => this.onToggleMenu('engine'))
                    if (this.engineBadgeText() !== '') {
                      Text(this.engineBadgeText())
                        .fontSize(9).fontWeight(FontWeight.Bold).fontColor(Color.White)
                        .padding({ left: 3, right: 3, top: 1, bottom: 1 })
                        .backgroundColor('#B3000000').borderRadius(4)
                        .margin({ right: 2, bottom: 2 })
                        .hitTestBehavior(HitTestMode.None)
                    }
                  }
                }
                .bindPopup(!compactBottomBar(this.widthVp) && this.activeMenuRoot === 'engine', {
                  builder: this.enginePopupBuilder,
                  placement: Placement.BottomRight,
                  enableArrow: false,
                  autoCancel: true,
                  targetSpace: 6,
                  transition: this.popupTransition(true),
                  popupColor: Color.Transparent,
                  backgroundBlurStyle: BlurStyle.NONE,
                  backgroundEffect: undefined,
                  radius: Tokens.radiusL,
                  shadow: { radius: 0, color: Color.Transparent },
                  onStateChange: (event: PopupStateChangeParam): void => {
                    if (!event.isVisible && this.activeMenuRoot === 'engine') this.onCloseMenu();
                  }
                })
              }

              Column() {
                this.iconAction($r('sys.symbol.ellipsis_circle'), '更多', this.activeMenuRoot === 'more', true,
                  () => this.onToggleMenu('more'))
              }
              .bindPopup(!compactBottomBar(this.widthVp) && this.activeMenuRoot === 'more', {
                builder: this.morePopupBuilder,
                placement: Placement.BottomRight,
                enableArrow: false,
                autoCancel: true,
                targetSpace: 6,
                transition: this.popupTransition(true),
                popupColor: Color.Transparent,
                backgroundBlurStyle: BlurStyle.NONE,
                backgroundEffect: undefined,
                radius: Tokens.radiusL,
                shadow: { radius: 0, color: Color.Transparent },
                onStateChange: (event: PopupStateChangeParam): void => {
                  if (!event.isVisible && this.activeMenuRoot === 'more') this.onCloseMenu();
                }
              })
            }
          }
          .width('100%')
          .padding({
            left: Math.max(this.isNarrowPhone() ? Tokens.space2 : Tokens.space4, this.leftInsetVp + Tokens.space2),
            right: Math.max(this.isNarrowPhone() ? Tokens.space2 : Tokens.space4, this.rightInsetVp + Tokens.space2),
            top: Math.max(Tokens.space3, this.topInsetVp),
            bottom: Tokens.space2
          })
          .onTouch((): void => {})
          .hitTestBehavior(this.isVisible() ? HitTestMode.Default : HitTestMode.None)

          Blank()
            .width('100%')
            .height(SCRIM_FADE_VP)
            .hitTestBehavior(HitTestMode.None)
        }
        .width('100%')
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [[SCRIM_TOP_EDGE, 0], [SCRIM_TOP_MID, 0.42], [SCRIM_TOP_SOFT, 0.74], [SCRIM_CLEAR, 1]]
        })
        .position({ left: 0, right: 0, top: 0 })
        .enabled(this.isVisible())
        .opacity(this.isVisible() ? 1 : 0)
        .translate({ y: this.isVisible() ? 0 : -16 })
        .renderGroup(true)
        .animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut })
        .hitTestBehavior(this.isVisible() ? HitTestMode.Transparent : HitTestMode.None)

        // Bottom gradient bar with centered transport
        Column() {
          Blank()
            .width('100%')
            .height(SCRIM_FADE_VP)
            .hitTestBehavior(HitTestMode.None)

          Column({ space: Tokens.space2 }) {
            if ((this.phase === 'playing' || this.phase === 'paused') && this.bufferSpeedText.length > 0) {
              Row() {
                Row({ space: 6 }) {
                  Circle().width(5).height(5)
                    .fill(this.isBufferComplete() ? '#86EFAC' : '#8CC2FF')
                  Text() {
                    Span(this.bufferSpeedPrimary())
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#F2FFFFFF')
                    if (this.bufferSpeedSecondary().length > 0) {
                      Span(this.bufferSpeedSecondary())
                        .fontSize(11)
                        .fontColor('#99FFFFFF')
                    }
                  }
                  .fontFeature("'tnum' 1")
                  .maxLines(1)
                }
                .alignItems(VerticalAlign.Center)
                .backgroundColor('#5C0D121A')
                .borderRadius(12)
                .padding({ left: 9, right: 10, top: 3, bottom: 3 })
              }
              .width('100%')
              .justifyContent(FlexAlign.End)
              .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
              .hitTestBehavior(HitTestMode.None)
            }
            PlayerSeekBarRow({
              clock: this.clock,
              narrowPhone: this.isNarrowPhone(),
              abLoopA: this.abLoopA,
              abLoopB: this.abLoopB,
              chapters: this.chapters,
              snappedChapterIndex: this.snappedChapterIndex,
              thumbSnapAnimating: this.thumbSnapAnimating,
              onSliderChange: this.onSliderChange,
              onSliderCancel: this.onSliderCancel
            })

            Row() {
              // Left tools: Speed (always visible) + Orientation (wide) + Playlist
              Row({ space: this.isNarrowPhone() ? 2 : (this.isTightLandscape() ? Tokens.space1 : (compactBottomBar(this.widthVp) ? Tokens.space1 : Tokens.space3)) }) {
                Stack({ alignContent: Alignment.Center }) {
                  Text(this.rateText())
                    .fontSize(this.isNarrowPhone() ? 13 : 15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.activeMenuRoot === 'speed' ? Tokens.accentOnDark : Color.White)
                }
                .constraintSize({
                  minWidth: this.isNarrowPhone() ? 40 : CONTROL_TARGET_VP,
                  minHeight: this.isNarrowPhone() ? 40 : CONTROL_TARGET_VP
                })
                .padding({
                  left: this.isNarrowPhone() ? 2 : (compactBottomBar(this.widthVp) ? Tokens.space1 : Tokens.space2),
                  right: this.isNarrowPhone() ? 2 : (compactBottomBar(this.widthVp) ? Tokens.space1 : Tokens.space2)
                })
                .borderRadius(CONTROL_TARGET_VP / 2)
                .focusable(true)
                .hoverEffect(HoverEffect.Highlight)
                .accessibilityText('倍速')
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .onClick(() => this.onToggleMenu('speed'))
                .bindPopup(!compactBottomBar(this.widthVp) && this.activeMenuRoot === 'speed', {
                  builder: this.speedPopupBuilder,
                  placement: Placement.TopLeft,
                  enableArrow: false,
                  autoCancel: true,
                  targetSpace: 6,
                  transition: this.popupTransition(false),
                  popupColor: Color.Transparent,
                  backgroundBlurStyle: BlurStyle.NONE,
                  backgroundEffect: undefined,
                  radius: Tokens.radiusL,
                  shadow: { radius: 0, color: Color.Transparent },
                  onStateChange: (event: PopupStateChangeParam): void => {
                    if (!event.isVisible && this.activeMenuRoot === 'speed') this.onCloseMenu();
                  }
                })

                if (!compactBottomBar(this.widthVp)) {
                Column() {
                  this.iconAction($r('sys.symbol.screen_rotation_2_fill'), '画面方向',
                    this.activeMenuRoot === 'orientation' || (this.snapshot?.orientation ?? 'automatic') !== 'automatic',
                    true, () => this.onToggleMenu('orientation'))
                }
                .bindPopup(this.activeMenuRoot === 'orientation', {
                  builder: this.orientationPopupBuilder,
                  placement: Placement.TopLeft,
                  enableArrow: false,
                  autoCancel: true,
                  targetSpace: 6,
                  transition: this.popupTransition(false),
                  popupColor: Color.Transparent,
                  backgroundBlurStyle: BlurStyle.NONE,
                  backgroundEffect: undefined,
                  radius: Tokens.radiusL,
                  shadow: { radius: 0, color: Color.Transparent },
                  onStateChange: (event: PopupStateChangeParam): void => {
                    if (!event.isVisible && this.activeMenuRoot === 'orientation') this.onCloseMenu();
                  }
                })
                }
                if (this.playlist.length > 1) {
                  Column() {
                    OverlayIconButton({
                      symbol: $r('sys.symbol.list_bullet'),
                      a11yLabel: '选集',
                      active: this.activeMenuRoot === 'playlist',
                      isEnabled: this.playlist.length > 1,
                      buttonSize: this.isNarrowPhone() ? 40 : CONTROL_TARGET_VP,
                      action: () => this.onToggleMenu('playlist')
                    })
                  }
                  .bindPopup(!compactBottomBar(this.widthVp) && this.activeMenuRoot === 'playlist', {
                    builder: this.playlistPopupBuilder, placement: Placement.TopLeft, enableArrow: false,
                    autoCancel: true, targetSpace: 6, transition: this.popupTransition(false),
                    popupColor: Color.Transparent, backgroundBlurStyle: BlurStyle.NONE,
                    backgroundEffect: undefined, radius: Tokens.radiusL, shadow: { radius: 0, color: Color.Transparent },
                    onStateChange: (event: PopupStateChangeParam): void => {
                      if (!event.isVisible && this.activeMenuRoot === 'playlist') this.onCloseMenu();
                    }
                  })
                }
              }
              .layoutWeight(1)
              .justifyContent(FlexAlign.Start)
              .alignItems(VerticalAlign.Center)

              // Center transport: Prev / Play-Pause / Next (hide dead Prev/Next on single videos)
              Row({ space: this.isNarrowPhone() ? Tokens.space1 : Tokens.space4 }) {
                if (this.playlist.length > 1) {
                  OverlayIconButton({
                    symbol: $r('sys.symbol.backward_end_fill'),
                    a11yLabel: '上一集',
                    active: false,
                    isEnabled: this.canPrev,
                    buttonSize: this.isNarrowPhone() ? 42 : CONTROL_TARGET_VP,
                    action: () => this.onPrev()
                  })
                }
                this.playPauseButton()
                if (this.playlist.length > 1) {
                  OverlayIconButton({
                    symbol: $r('sys.symbol.forward_end_fill'),
                    a11yLabel: '下一集',
                    active: false,
                    isEnabled: this.canNext,
                    buttonSize: this.isNarrowPhone() ? 42 : CONTROL_TARGET_VP,
                    action: () => this.onNext()
                  })
                }
              }
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)

              Row({ space: this.isTightLandscape() ? Tokens.space1 : Tokens.space3 }) {
                if (showsEnhanceButton(this.widthVp, this.pipSupported)) {
                  Column() {
                    OverlayIconButton({
                      symbol: $r('sys.symbol.wand_and_stars_fill'),
                      a11yLabel: '画质增强',
                      active: this.activeMenuRoot === 'enhance',
                      action: () => this.onToggleMenu('enhance')
                    })
                  }
                  .bindPopup(!compactBottomBar(this.widthVp) && this.activeMenuRoot === 'enhance', {
                    builder: this.enhancePopupBuilder, placement: Placement.Top, enableArrow: false,
                    autoCancel: true, targetSpace: 6, transition: this.popupTransition(false),
                    popupColor: Color.Transparent, backgroundBlurStyle: BlurStyle.NONE,
                    backgroundEffect: undefined, radius: Tokens.radiusL, shadow: { radius: 0, color: Color.Transparent },
                    onStateChange: (event: PopupStateChangeParam): void => {
                      if (!event.isVisible && this.activeMenuRoot === 'enhance') this.onCloseMenu();
                    }
                  })
                }
                if (this.pipSupported && !compactBottomBar(this.widthVp)) {
                  OverlayIconButton({
                    symbol: $r('sys.symbol.rectangle_on_rectangle_fill'),
                    a11yLabel: '画中画',
                    active: false,
                    isEnabled: true,
                    action: () => this.onStartPip()
                  })
                }
                if (!compactBottomBar(this.widthVp)) {
                  this.iconAction($r('sys.symbol.aspect_ratio'), '画面比例',
                    this.aspectMode !== 'fit', true, () => this.onCycleAspectMode())
                }
                OverlayIconButton({
                  symbol: $r('sys.symbol.lock_open_fill'),
                  a11yLabel: '锁定',
                  active: false,
                  isEnabled: true,
                  buttonSize: this.isNarrowPhone() ? 42 : CONTROL_TARGET_VP,
                  action: () => this.onToggleLock()
                })
              }
              .layoutWeight(1)
              .justifyContent(FlexAlign.End)
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .padding({
            left: Math.max(this.isNarrowPhone() ? Tokens.space2 : Tokens.space4, this.leftInsetVp + Tokens.space2),
            right: Math.max(this.isNarrowPhone() ? Tokens.space2 : Tokens.space4, this.rightInsetVp + Tokens.space2),
            top: Tokens.space1,
            bottom: Math.max(Tokens.space3, this.bottomInsetVp)
          })
          .onTouch((): void => {})
          .onClick((): void => {})
          .hitTestBehavior(this.isVisible() ? HitTestMode.Default : HitTestMode.None)
        }
        .width('100%')
        .linearGradient({
          direction: GradientDirection.Top,
          colors: [[SCRIM_BOT_EDGE, 0], [SCRIM_BOT_MID, 0.46], [SCRIM_BOT_SOFT, 0.76], [SCRIM_CLEAR, 1]]
        })
        .position({ left: 0, right: 0, bottom: 0 })
        .enabled(this.isVisible())
        .opacity(this.isVisible() ? 1 : 0)
        .translate({ y: this.isVisible() ? 0 : 16 })
        .animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut })
        .hitTestBehavior(this.isVisible() ? HitTestMode.Transparent : HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_old: Area, area: Area) => {
      const width: number = Number(area.width);
      // Close menus whose anchor or entry disappears at the breakpoint.
      if (!compactBottomBar(this.widthVp) && compactBottomBar(width) && this.activeMenuRoot === 'orientation') {
        this.onCloseMenu();
      }
      if (!showsEnhanceButton(width, this.pipSupported) && this.activeMenuRoot === 'enhance') {
        this.onCloseMenu();
      } else if (showsEnhanceButton(width, this.pipSupported) && this.menuSubPage === 'more-enhance') {
        this.onStepBackMenu();
      }
      this.widthVp = width;
      this.heightVp = Number(area.height);
    })
    .hitTestBehavior(HitTestMode.Transparent)
  }
}

@Component
struct PlayerSeekBarRow {
  @ObjectLink clock: PlaybackClockState;
  @Prop narrowPhone: boolean = false;
  @Prop abLoopA: number = -1;
  @Prop abLoopB: number = -1;
  @Prop chapters: ReadonlyArray<PlayerChapter> = [];
  @Prop snappedChapterIndex: number = -1;
  @Prop thumbSnapAnimating: boolean = false;
  onSliderChange: (positionMs: number, mode: SliderChangeMode, trackWidthVp: number) => void = () => {};
  onSliderCancel: () => void = () => {};
  private sliderWidthVp: number = 0;
  private activeTouchId: number | undefined = undefined;
  private touchDownX: number = 0;
  private touchMoved: boolean = false;
  @State private magnetPullVp: number = 0;

  private currentPosMs(): number {
    return this.clock.previewPositionMs >= 0 ? this.clock.previewPositionMs : this.clock.positionMs;
  }

  private durMs(): number {
    return this.clock.durationMs;
  }

  private displayRatio(): number {
    const dur: number = this.durMs();
    if (dur <= 0) return 0;
    return Math.max(0, Math.min(1, this.currentPosMs() / dur));
  }

  private isChapterSnapped(chapter: PlayerChapter): boolean {
    return this.snappedChapterIndex === chapter.index;
  }

  private isChapterHighlighted(chapter: PlayerChapter): boolean {
    if (!this.clock.isSeeking) return false;
    const pos: number = this.currentPosMs();
    return pos === chapter.timeMs || activeChapterIndex(this.chapters, pos) === chapter.index;
  }

  private isThumbSnapped(): boolean {
    return this.snappedChapterIndex >= 0;
  }

  private thumbWidthVp(): number {
    if (this.isThumbSnapped()) return 17;
    return this.clock.isSeeking ? 22 : 14;
  }

  private thumbHeightVp(): number {
    return this.isThumbSnapped() ? 17 : 14;
  }

  private thumbBgColor(): ResourceColor {
    if (this.isThumbSnapped()) return '#F0FFFFFF';
    return this.clock.isSeeking ? '#E0FFFFFF' : '#FFFFFF';
  }

  private thumbBorder(): BorderOptions {
    if (this.isThumbSnapped()) return { width: 0.5, color: '#66FFFFFF' };
    if (this.clock.isSeeking) return { width: 0.5, color: '#4DFFFFFF' };
    return { width: 0, color: Color.Transparent };
  }

  private thumbShadow(): ShadowOptions {
    if (this.isThumbSnapped()) {
      return { radius: 10, color: '#665CA8FF', offsetX: 0, offsetY: 0 };
    }
    if (this.clock.isSeeking) {
      return { radius: 6, color: '#3D000000', offsetX: 0, offsetY: 1 };
    }
    return { radius: 5, color: '#38000000', offsetX: 0, offsetY: 1 };
  }

  build() {
    Row({ space: this.narrowPhone ? Tokens.space2 : Tokens.space3 }) {
      Text(formatPlaybackTime(this.currentPosMs()))
        .fontSize(Tokens.fontCaption)
        .fontColor(Color.White)
        .fontFeature("'tnum' 1")
        .maxLines(1)
        .constraintSize({ minWidth: this.narrowPhone ? 42 : 56 })
      Stack({ alignContent: Alignment.Center }) {
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(this.clock.isSeeking ? 6 : 4)
            .borderRadius(3)
            .backgroundColor('#33FFFFFF')
          if (this.durMs() > 0 && this.clock.bufferedMs > this.currentPosMs()) {
            Row()
              .height(this.clock.isSeeking ? 6 : 4)
              .borderRadius(3)
              .backgroundColor('#85D4E6FF')
              .width(`${Math.min(100, (this.clock.bufferedMs / this.durMs()) * 100)}%`)
          }
          Row()
            .width(`${this.displayRatio() * 100}%`)
            .height(this.clock.isSeeking ? 6 : 4)
            .borderRadius(3)
            .backgroundColor(Tokens.accentOnDark)
            .animation(this.thumbSnapAnimating ? { curve: Motion.springQuick } : { duration: 0 })
        }
        .width('100%')
        .height(16)
        .padding({ left: 8, right: 8 })
        .hitTestBehavior(HitTestMode.None)
        if (this.durMs() > 0 && this.abLoopA >= 0 && this.abLoopB >= 0) {
          Stack({ alignContent: Alignment.Start }) {
            Row()
              .height(5)
              .borderRadius(2.5)
              .backgroundColor('#F8CC62')
              .width(`${Math.max(0.5, ((abLoopRange(this.abLoopA, this.abLoopB)?.bMs ?? this.abLoopA) - (abLoopRange(this.abLoopA, this.abLoopB)?.aMs ?? this.abLoopA)) / this.durMs() * 100)}%`)
              .position({
                left: `${(abLoopRange(this.abLoopA, this.abLoopB)?.aMs ?? this.abLoopA) / this.durMs() * 100}%`,
                top: '50%'
              })
              .translate({ y: -2.5 })
          }
          .width('100%')
          .height(16)
          .padding({ left: 8, right: 8 })
          .hitTestBehavior(HitTestMode.None)
        }
        if (this.durMs() > 0 && this.chapters.length > 0) {
          Stack({ alignContent: Alignment.Start }) {
            ForEach(this.chapters as Array<PlayerChapter>, (chapter: PlayerChapter) => {
              if (chapter.timeMs > 0 && chapter.timeMs < this.durMs()) {
                Column()
                  .width(this.isChapterHighlighted(chapter) ? 3 : 2)
                  .height(this.isChapterHighlighted(chapter) ? 12 : 8)
                  .borderRadius(1.5)
                  .backgroundColor(this.isChapterSnapped(chapter) || this.isChapterHighlighted(chapter) ? Tokens.accentOnDark : '#DDFFFFFF')
                  .scale({
                    x: this.isChapterSnapped(chapter) ? 1.5 : 1,
                    y: this.isChapterSnapped(chapter) ? 1.6 : 1
                  })
                  .animation({ curve: Motion.springQuick })
                  .position({ left: `${(chapter.timeMs / this.durMs()) * 100}%`, top: '50%' })
                  .translate({
                    x: this.isChapterHighlighted(chapter) ? -1.5 : -1,
                    y: this.isChapterHighlighted(chapter) ? -6 : -4
                  })
              }
            }, (chapter: PlayerChapter) => `tick-${chapter.index}-${chapter.timeMs}`)
          }
          .width('100%')
          .height(16)
          .padding({ left: 8, right: 8 })
          .hitTestBehavior(HitTestMode.None)
        }
        Stack({ alignContent: Alignment.Start }) {
          Stack({ alignContent: Alignment.Center }) {
            Row()
              .width(this.thumbWidthVp())
              .height(this.thumbHeightVp())
              .borderRadius(this.thumbHeightVp() / 2)
              .backgroundColor(this.thumbBgColor())
              .border(this.thumbBorder())
              .shadow(this.thumbShadow())
              .animation({ curve: Motion.springQuick })
          }
          .width(24)
          .height(24)
          .position({ left: `${this.displayRatio() * 100}%`, top: '50%' })
          .translate({ x: -12 + this.magnetPullVp, y: -12 })
          .animation(this.thumbSnapAnimating ? { curve: Motion.springQuick } : { duration: 0 })
        }
        .width('100%')
        .height(16)
        .padding({ left: 8, right: 8 })
        .hitTestBehavior(HitTestMode.None)
      }
      .layoutWeight(1)
      .height(32)
      .onAreaChange((_old: Area, next: Area): void => {
        const w: number = Number(next.width);
        if (Number.isFinite(w) && w > 0) this.sliderWidthVp = w;
      })
      .onTouch((event: TouchEvent): void => {
        const durationMs: number = this.durMs();
        if (event.type === TouchType.Down) {
          if (this.activeTouchId !== undefined) return;
          if (durationMs <= 0 || this.sliderWidthVp <= 16) return;
          const touch: TouchObject | undefined = event.changedTouches.length > 0
            ? event.changedTouches[0]
            : (event.touches.length > 0 ? event.touches[0] : undefined);
          if (touch === undefined) return;
          event.stopPropagation();
          this.activeTouchId = touch.id;
          this.touchDownX = touch.x;
          this.touchMoved = false;
          const effectiveWidth: number = Math.max(1, this.sliderWidthVp - 16);
          const localX: number = Math.max(0, Math.min(effectiveWidth, touch.x - 8));
          const rawMs: number = (localX / effectiveWidth) * durationMs;
          this.onSliderChange(rawMs, SliderChangeMode.Begin, this.sliderWidthVp);
        } else if (event.type === TouchType.Move) {
          if (this.activeTouchId === undefined) return;
          const touch: TouchObject | undefined = event.touches.find((t: TouchObject): boolean => t.id === this.activeTouchId);
          if (touch === undefined) return;
          if (durationMs <= 0 || this.sliderWidthVp <= 16) return;
          event.stopPropagation();
          const effectiveWidth: number = Math.max(1, this.sliderWidthVp - 16);
          const localX: number = Math.max(0, Math.min(effectiveWidth, touch.x - 8));
          const rawMs: number = (localX / effectiveWidth) * durationMs;
          if (Math.abs(touch.x - this.touchDownX) >= 4) {
            this.touchMoved = true;
          }
          this.onSliderChange(rawMs, SliderChangeMode.Moving, this.sliderWidthVp);
          if (this.snappedChapterIndex >= 0) {
            const snappedX: number = (this.currentPosMs() / durationMs) * effectiveWidth;
            this.magnetPullVp = Math.max(-3.5, Math.min(3.5, (localX - snappedX) * 0.16));
          } else {
            this.magnetPullVp = 0;
          }
        } else if (event.type === TouchType.Up) {
          if (this.activeTouchId === undefined) return;
          const touch: TouchObject | undefined = event.changedTouches.find((t: TouchObject): boolean => t.id === this.activeTouchId);
          if (touch === undefined) return;
          event.stopPropagation();
          this.activeTouchId = undefined;
          this.magnetPullVp = 0;
          if (durationMs <= 0 || this.sliderWidthVp <= 16) {
            this.onSliderCancel();
            return;
          }
          const effectiveWidth: number = Math.max(1, this.sliderWidthVp - 16);
          const localX: number = Math.max(0, Math.min(effectiveWidth, touch.x - 8));
          const rawMs: number = (localX / effectiveWidth) * durationMs;
          this.onSliderChange(rawMs, this.touchMoved ? SliderChangeMode.End : SliderChangeMode.Click, this.sliderWidthVp);
        } else if (event.type === TouchType.Cancel) {
          if (this.activeTouchId === undefined) return;
          const matchesActive: boolean = event.changedTouches.length === 0 ||
            event.changedTouches.some((t: TouchObject): boolean => t.id === this.activeTouchId);
          if (!matchesActive) return;
          event.stopPropagation();
          this.activeTouchId = undefined;
          this.magnetPullVp = 0;
          this.onSliderCancel();
        }
      })
      .onClick((): void => {})
      Text(this.durMs() > 0 ? formatPlaybackTime(this.durMs()) : '--:--')
        .fontSize(Tokens.fontCaption)
        .fontColor(Color.White)
        .fontFeature("'tnum' 1")
        .maxLines(1)
        .constraintSize({ minWidth: this.narrowPhone ? 42 : 56 })
        .textAlign(TextAlign.End)
    }
    .width('100%')
  }
}
