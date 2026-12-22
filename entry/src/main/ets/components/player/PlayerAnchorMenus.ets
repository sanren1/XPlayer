import { TouchFeedback } from '../TouchFeedback';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { MediaItem } from '../../media/MediaItem';
import {
  MEDIA_SERVER_QUALITY_PRESETS,
  MediaServerQuality,
  MediaServerQualityPreset,
  getMediaServerQualityPreset
} from '../../media/MediaServerCore';
import { GlassSurface } from '../GlassSurface';
import {
  ANIME4K_PRESETS,
  AUDIO_CHANNEL_MODES,
  AUDIO_EFFECT_PRESETS,
  DEBAND_MODES,
  DEINTERLACE_MODES,
  SUBTITLE_FONT_SIZE_DEFAULT,
  SUBTITLE_FONT_SIZE_MAX,
  SUBTITLE_FONT_SIZE_MIN,
  SUBTITLE_FONT_SIZE_STEP,
  VOLUME_BOOST_OPTIONS
} from '../../data/PreferencesModel';
import type {
  Anime4kPreset,
  AudioChannelMode,
  AudioEffectPreset,
  DebandMode,
  DecodeMode,
  DeinterlaceMode,
  InterpolationMode,
  ToneMappingMode
} from '../../data/PreferencesModel';
import { anime4kLabel } from '../../player/Anime4kShaderManager';
import {
  AUDIO_DELAY_MAX_MS,
  AUDIO_DELAY_MIN_MS,
  AUDIO_DELAY_STEP_MS,
  DEFAULT_CONTROL_SLIDER_PERCENT,
  DEFAULT_MPV_VIDEO_COLOR,
  EXTENDED_PLAYBACK_SPEEDS,
  isDefaultMpvVideoColor,
  MpvVideoColor,
  PlayerChapter,
  SLEEP_END_OF_EPISODE,
  VideoMirrorMode,
  VideoRotateDeg,
  aspectLabel,
  formatAudioCodecBadge,
  formatSpeed,
  playlistEpisodeLabel,
  PLAYBACK_SPEEDS,
  PlayerMenuSubPage,
  VideoAspectMode
} from '../../player/PlayerUiModel';
import { formatPlaybackTime } from '../../player/PlayerControlsModel';
import type { IntroOutro } from '../../data/IntroOutroModel';
import { PlayerDisplayOrientation } from '../../player/PlayerControlsPresenter';
import {
  SUBTITLE_DELAY_MAX_MS,
  SUBTITLE_DELAY_MIN_MS,
  SUBTITLE_DELAY_STEP_MS,
  SUBTITLE_SCALE_MAX_PERCENT,
  SUBTITLE_SCALE_MIN_PERCENT,
  SUBTITLE_SCALE_STEP_PERCENT,
  TrackDescriptor,
  TrackListState,
  TrackSubtitleSnapshot
} from '../../player/TrackSubtitleModel';

const MENU_WIDTH_VP: number = 320;
const SPEED_MENU_WIDTH_VP: number = 180;
const MENU_LIST_MAX_HEIGHT_VP: number = 360;
const MENU_HEADER_RESERVE_VP: number = 64;
const MENU_OPTION_HEIGHT: number = 38;
const MENU_OPTION_FONT: number = 13;

function menuMaxWidth(baseWidth: number, viewportWidthVp: number): number {
  if (viewportWidthVp <= 0) return baseWidth;
  return Math.min(baseWidth, Math.max(160, viewportWidthVp - 24));
}

function menuBodyMaxHeight(baseMax: number, viewportHeightVp: number): number {
  if (viewportHeightVp <= 0) return baseMax;
  const shellMax: number = Math.max(200, viewportHeightVp - 88);
  return Math.min(baseMax, Math.max(136, shellMax - MENU_HEADER_RESERVE_VP));
}
const ORIENTATION_OPTIONS: Array<PlayerDisplayOrientation> = ['automatic', 'landscape', 'portrait'];
const ASPECT_OPTIONS: Array<VideoAspectMode> = ['fit', 'fill', 'wide'];
const MIRROR_OPTIONS: Array<VideoMirrorMode> = ['none', 'horizontal', 'vertical'];
const TONE_MAPPING_ROW1: Array<ToneMappingMode> = ['auto', 'spline', 'bt.2446a'];
const TONE_MAPPING_ROW2: Array<ToneMappingMode> = ['bt.2390', 'reinhard'];
const SLEEP_OPTIONS_ROW1: Array<number> = [0, SLEEP_END_OF_EPISODE, 15];
const SLEEP_OPTIONS_ROW2: Array<number> = [30, 60];
const SUBTITLE_CODEPAGE_ROW1: Array<string> = ['auto', 'utf-8', 'gb18030'];
const SUBTITLE_CODEPAGE_ROW2: Array<string> = ['big5', 'shift_jis'];
const SPEED_OPTIONS_ROW1: Array<number> = EXTENDED_PLAYBACK_SPEEDS.slice(0, 3);
const SPEED_OPTIONS_ROW2: Array<number> = EXTENDED_PLAYBACK_SPEEDS.slice(3, 6);
const SPEED_OPTIONS_ROW3: Array<number> = EXTENDED_PLAYBACK_SPEEDS.slice(6);

function codepageLabel(cp: string): string {
  if (cp === 'auto') return '自动';
  if (cp === 'utf-8') return 'UTF-8';
  if (cp === 'gb18030') return 'GB18030';
  if (cp === 'big5') return 'Big5';
  return 'Shift-JIS';
}

function sleepOptionLabel(mins: number): string {
  if (mins === 0) return '关闭';
  if (mins === SLEEP_END_OF_EPISODE) return '本集';
  return `${mins}分`;
}

function debandLabel(mode: DebandMode): string {
  if (mode === 'high') return '强力';
  if (mode === 'low') return '轻度';
  return '关闭';
}

function toneMappingLabel(mode: ToneMappingMode): string {
  if (mode === 'spline') return 'Spline';
  if (mode === 'bt.2446a') return 'BT.2446a';
  if (mode === 'bt.2390') return 'BT.2390';
  if (mode === 'reinhard') return 'Reinhard';
  return '自动';
}

function deinterlaceLabel(mode: DeinterlaceMode): string {
  if (mode === 'yes') return '开启';
  if (mode === 'no') return '关闭';
  return '自动';
}

function mirrorLabel(mode: VideoMirrorMode): string {
  if (mode === 'horizontal') return '水平';
  if (mode === 'vertical') return '垂直';
  return '无';
}

function audioEffectLabel(preset: AudioEffectPreset): string {
  if (preset === 'vocal') return '人声';
  if (preset === 'cinema') return '影院';
  if (preset === 'bass') return '低音';
  return '原声';
}

function audioChannelLabel(mode: AudioChannelMode): string {
  return mode === 'stereo' ? '立体声' : '自动';
}

const MENU_TEXT: ResourceColor = Color.White;
const MENU_TEXT_SEC: ResourceColor = '#B8FFFFFF';
const MENU_DIVIDER: ResourceColor = '#24FFFFFF';
const MENU_PILL_BG: ResourceColor = '#22FFFFFF';
const MENU_ACTIVE_BG: ResourceColor = '#382F7BF5';

function subPageTransition(): TransitionEffect {
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
      .combine(TransitionEffect.translate({ x: 20 }).animation({ curve: Motion.springPanel })),
    TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseIn })
      .combine(TransitionEffect.translate({ x: 16 }).animation({ curve: Motion.springQuick }))
  );
}

function rootMenuTransition(): TransitionEffect {
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
      .combine(TransitionEffect.translate({ x: -16 }).animation({ curve: Motion.springPanel })),
    TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseIn })
      .combine(TransitionEffect.translate({ x: -12 }).animation({ curve: Motion.springQuick }))
  );
}

function orientationText(value: PlayerDisplayOrientation): string {
  if (value === 'landscape') return '横屏';
  if (value === 'portrait') return '竖屏';
  return '自动';
}

function trackDetail(track: TrackDescriptor): string {
  const parts: Array<string> = [];
  if (track.language.status === 'known') parts.push(track.language.value);
  const codec: string = track.codec.status === 'known' ? track.codec.value : '';
  const badge: string = track.kind === 'audio' ? formatAudioCodecBadge(codec,
    track.profile.status === 'known' ? track.profile.value : '') : '';
  if (badge !== '' || codec !== '') parts.push(badge || codec);
  if (track.source === 'external') parts.push('外挂');
  return parts.join(' · ');
}

@Builder
function menuHeader(title: string, showBack: boolean, onBack: () => void, ui: UIContext) {
  Row({ space: Tokens.space2 }) {
    if (showBack) {
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(18).fontColor([MENU_TEXT])
      }
      .width(Tokens.touchMin)
      .height(Tokens.touchMin)
      .padding(0)
      .backgroundColor(Color.Transparent)
      .accessibilityText('返回上一级')
      .stateEffect(false)
      .attributeModifier(new TouchFeedback(ui))
      .onClick(() => onBack())
    }
    Text(title)
      .fontSize(Tokens.fontTitle)
      .fontWeight(FontWeight.Medium)
      .fontColor(MENU_TEXT)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .layoutWeight(1)
  }
  .width('100%')
  .padding({ left: showBack ? Tokens.space2 : Tokens.space4, right: Tokens.space4, top: Tokens.space3, bottom: Tokens.space2 })
}

@Builder
function menuDivider() {
  Divider().strokeWidth(1).color(MENU_DIVIDER).margin({ left: Tokens.space4, right: Tokens.space4 })
}

@Builder
function subPageEntry(title: string, detail: string, onTap: () => void, ui: UIContext) {
  Row({ space: Tokens.space2 }) {
    Column({ space: 2 }) {
      Text(title).fontSize(Tokens.fontBody).fontColor(MENU_TEXT).maxLines(1)
      if (detail.length > 0) {
        Text(detail).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([MENU_TEXT_SEC])
  }
  .width('100%')
  .constraintSize({ minHeight: Tokens.touchMin })
  .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
  .borderRadius(Tokens.radiusM)
  .attributeModifier(new TouchFeedback(ui))
  .onClick(() => onTap())
}

@Builder
function toolRow(icon: Resource, title: string, onTap: () => void, ui: UIContext) {
  Row({ space: Tokens.space3 }) {
    SymbolGlyph(icon).fontSize(20).fontColor([MENU_TEXT])
    Text(title).fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
  }
  .width('100%')
  .constraintSize({ minHeight: Tokens.touchMin })
  .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
  .borderRadius(Tokens.radiusM)
  .attributeModifier(new TouchFeedback(ui))
  .onClick(() => onTap())
}

@Component
struct PlayerMenuShell {
  @Prop inSheet: boolean = false;
  @Prop popupWidth: number = MENU_WIDTH_VP;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @BuilderParam body: () => void;

  build() {
    if (this.inSheet) {
      Column() {
        this.body()
      }.width('100%')
    } else {
      Column() {
        GlassSurface({ radius: Tokens.radiusL, darkGlass: true, inPopup: true }) {
          this.body()
        }
      }.width(menuMaxWidth(this.popupWidth, this.viewportWidthVp))
    }
  }
}

@Component
export struct PlayerSubtitleMenu {
  @Prop inSheet: boolean = false;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop @Watch('onSubPageChanged') subPage: PlayerMenuSubPage = 'none';
  private hasNavigated: boolean = false;
  @Prop trackSnapshot: TrackSubtitleSnapshot | undefined = undefined;
  @Prop mpvCommandsEnabled: boolean = false;
  @Prop subtitleFontSize: number = SUBTITLE_FONT_SIZE_DEFAULT;
  @Prop subtitlePos: number = 100;
  @Prop subtitleAssOverride: boolean = false;
  @Prop subtitleCodepage: string = 'auto';
  @Prop subtitleFontName: string = '';
  @Prop secondarySubtitleTrackId: string | null = null;
  onSelectTrack: (trackId: string) => void = () => {};
  onDisableSubtitle: () => void = () => {};
  onSelectSecondaryTrack: (trackId: string | null) => void = () => {};
  onOpenSubPage: (page: PlayerMenuSubPage) => void = () => {};
  onStepBack: () => void = () => {};
  onPickExternal: () => void = () => {};
  onPickFont: () => void = () => {};
  onResetFont: () => void = () => {};
  onAdjustDelay: (delayMs: number) => void = () => {};
  onAdjustScale: (scalePercent: number) => void = () => {};
  onAdjustFontSize: (fontSize: number) => void = () => {};
  onAdjustSubPos: (pos: number) => void = () => {};
  onToggleAssOverride: (on: boolean) => void = () => {};
  onSelectCodepage: (codepage: string) => void = () => {};
  onSwitchToMpv: () => void = () => {};

  onSubPageChanged(): void {
    this.hasNavigated = true;
  }

  private subList(): TrackListState | undefined {
    return this.trackSnapshot?.subtitles;
  }

  private delayMs(): number {
    return this.trackSnapshot?.subtitleDelayMs ?? 0;
  }

  private secondaryLabel(): string {
    if (!this.mpvCommandsEnabled) return '仅 MPV 可用';
    if (this.secondarySubtitleTrackId === null) return '已关闭';
    const found: TrackDescriptor | undefined = this.subList()?.tracks.find(
      (t: TrackDescriptor): boolean => t.id === this.secondarySubtitleTrackId);
    return found?.displayLabel ?? '已开启';
  }

  build() {
    PlayerMenuShell({
      inSheet: this.inSheet,
      popupWidth: MENU_WIDTH_VP,
      viewportWidthVp: this.viewportWidthVp,
      viewportHeightVp: this.viewportHeightVp
    }) {
        if (this.subPage === 'subtitle-external') {
          Column({ space: Tokens.space2 }) {
            menuHeader('外挂字幕', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space3 }) {
                Text(this.trackSnapshot?.externalSubtitleMessage ?? '从系统文件选择器加载 SRT / ASS / SSA 字幕。')
                  .fontSize(Tokens.fontCaption)
                  .fontColor(MENU_TEXT_SEC)
                  .width('100%')
                Button('选择外挂字幕文件')
                  .type(ButtonType.Normal)
                  .width('100%')
                  .height(MENU_OPTION_HEIGHT)
                  .borderRadius(Tokens.radiusS)
                  .padding({ left: Tokens.space2, right: Tokens.space2 })
                  .fontSize(MENU_OPTION_FONT)
                  .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                  .enabled(this.mpvCommandsEnabled)
                  .backgroundColor(this.mpvCommandsEnabled ? Tokens.accentFill : MENU_PILL_BG)
                  .fontColor(this.mpvCommandsEnabled ? Color.White : MENU_TEXT_SEC)
                  .stateEffect(false)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onPickExternal())
              }
              .width('100%')
              .padding(Tokens.space4)
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%')
          .transition(subPageTransition())
        } else if (this.subPage === 'subtitle-style') {
          Column({ space: Tokens.space2 }) {
            menuHeader('字幕样式与延迟', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
            Column({ space: Tokens.space3 }) {
              Column({ space: Tokens.space2 }) {
                Row() {
                  Text('字幕延迟').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                  Text(`${this.delayMs()} ms`).fontSize(Tokens.fontBody).fontColor(Tokens.accentOnDark)
                }.width('100%')
                Row({ space: Tokens.space2 }) {
                  Button('-100ms')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvCommandsEnabled && this.delayMs() > SUBTITLE_DELAY_MIN_MS)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onAdjustDelay(Math.max(SUBTITLE_DELAY_MIN_MS, this.delayMs() - 100)))
                  Button('重置')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvCommandsEnabled && this.delayMs() !== 0)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onAdjustDelay(0))
                  Button('+100ms')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvCommandsEnabled && this.delayMs() < SUBTITLE_DELAY_MAX_MS)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onAdjustDelay(Math.min(SUBTITLE_DELAY_MAX_MS, this.delayMs() + 100)))
                }.width('100%')
                Row({ space: Tokens.space2 }) {
                  Button('-500ms')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvCommandsEnabled && this.delayMs() > SUBTITLE_DELAY_MIN_MS)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onAdjustDelay(Math.max(SUBTITLE_DELAY_MIN_MS, this.delayMs() - 500)))
                  Button('+500ms')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvCommandsEnabled && this.delayMs() < SUBTITLE_DELAY_MAX_MS)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onAdjustDelay(Math.min(SUBTITLE_DELAY_MAX_MS, this.delayMs() + 500)))
                  Blank().layoutWeight(1)
                }.width('100%')
              }.width('100%')

              Row() {
                Text('字体缩放').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                Text(`${this.trackSnapshot?.subtitleScalePercent ?? 100}%`).fontSize(Tokens.fontBody).fontColor(Tokens.accentOnDark)
              }.width('100%').padding({ top: Tokens.space2 })
              Row({ space: Tokens.space2 }) {
                Button('-')
                  .type(ButtonType.Normal)
                  .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                  .borderRadius(Tokens.radiusS)
                  .padding({ left: Tokens.space2, right: Tokens.space2 })
                  .fontSize(MENU_OPTION_FONT)
                  .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                  .enabled(this.mpvCommandsEnabled && (this.trackSnapshot?.subtitleScalePercent ?? 100) > SUBTITLE_SCALE_MIN_PERCENT)
                  .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                  .stateEffect(false)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onAdjustScale(Math.max(SUBTITLE_SCALE_MIN_PERCENT, (this.trackSnapshot?.subtitleScalePercent ?? 100) - SUBTITLE_SCALE_STEP_PERCENT)))
                Button('100%')
                  .type(ButtonType.Normal)
                  .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                  .borderRadius(Tokens.radiusS)
                  .padding({ left: Tokens.space2, right: Tokens.space2 })
                  .fontSize(MENU_OPTION_FONT)
                  .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                  .enabled(this.mpvCommandsEnabled && (this.trackSnapshot?.subtitleScalePercent ?? 100) !== 100)
                  .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                  .stateEffect(false)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onAdjustScale(100))
                Button('+')
                  .type(ButtonType.Normal)
                  .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                  .borderRadius(Tokens.radiusS)
                  .padding({ left: Tokens.space2, right: Tokens.space2 })
                  .fontSize(MENU_OPTION_FONT)
                  .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                  .enabled(this.mpvCommandsEnabled && (this.trackSnapshot?.subtitleScalePercent ?? 100) < SUBTITLE_SCALE_MAX_PERCENT)
                  .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                  .stateEffect(false)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onAdjustScale(Math.min(SUBTITLE_SCALE_MAX_PERCENT, (this.trackSnapshot?.subtitleScalePercent ?? 100) + SUBTITLE_SCALE_STEP_PERCENT)))
              }.width('100%')

              Row() {
                Text('字幕字号').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                Text(`${this.subtitleFontSize}`).fontSize(Tokens.fontBody).fontColor(Tokens.accentOnDark)
                if (this.subtitleFontSize !== SUBTITLE_FONT_SIZE_DEFAULT) {
                  Text('默认')
                    .fontSize(Tokens.fontCaption)
                    .fontColor(Tokens.accentOnDark)
                    .padding({ left: Tokens.space2 })
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => {
                      if (this.mpvCommandsEnabled) this.onAdjustFontSize(SUBTITLE_FONT_SIZE_DEFAULT);
                    })
                }
              }.width('100%').padding({ top: Tokens.space2 })
              Slider({
                value: this.subtitleFontSize,
                min: SUBTITLE_FONT_SIZE_MIN,
                max: SUBTITLE_FONT_SIZE_MAX,
                step: SUBTITLE_FONT_SIZE_STEP
              })
                .width('100%')
                .enabled(this.mpvCommandsEnabled)
                .trackColor('#3DFFFFFF')
                .selectedColor(Tokens.accentOnDark)
                .accessibilityText('字幕字号')
                .onChange((value: number, mode: SliderChangeMode): void => {
                  if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.Click || mode === SliderChangeMode.End) {
                    this.onAdjustFontSize(Math.round(value / SUBTITLE_FONT_SIZE_STEP) * SUBTITLE_FONT_SIZE_STEP);
                  }
                })
              Row() {
                Text('字幕位置').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                Text(`${this.subtitlePos}%`).fontSize(Tokens.fontBody).fontColor(Tokens.accentOnDark)
              }.width('100%').padding({ top: Tokens.space2 })
              Slider({ value: this.subtitlePos, min: 50, max: 100, step: 2 })
                .width('100%').enabled(this.mpvCommandsEnabled)
                .trackColor('#3DFFFFFF').selectedColor(Tokens.accentOnDark)
                .onChange((value: number): void => this.onAdjustSubPos(Math.round(value)))
              Row() {
                Text('覆盖 ASS 样式').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.subtitleAssOverride })
                  .enabled(this.mpvCommandsEnabled)
                  .onChange((on: boolean): void => this.onToggleAssOverride(on))
              }.width('100%').padding({ top: Tokens.space1 })
              Column({ space: Tokens.space2 }) {
                Row({ space: Tokens.space2 }) {
                  ForEach(SUBTITLE_CODEPAGE_ROW1, (cp: string) => {
                    Button(codepageLabel(cp))
                      .type(ButtonType.Normal)
                      .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                      .borderRadius(Tokens.radiusS)
                      .padding({ left: Tokens.space2, right: Tokens.space2 })
                      .fontSize(MENU_OPTION_FONT)
                      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                      .enabled(this.mpvCommandsEnabled)
                      .backgroundColor(this.subtitleCodepage === cp ? Tokens.accentFill : MENU_PILL_BG)
                      .fontColor(Color.White)
                      .stateEffect(false)
                      .attributeModifier(new TouchFeedback(this.getUIContext()))
                      .onClick((): void => this.onSelectCodepage(cp))
                  }, (cp: string) => cp)
                }.width('100%')
                Row({ space: Tokens.space2 }) {
                  ForEach(SUBTITLE_CODEPAGE_ROW2, (cp: string) => {
                    Button(codepageLabel(cp))
                      .type(ButtonType.Normal)
                      .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                      .borderRadius(Tokens.radiusS)
                      .padding({ left: Tokens.space2, right: Tokens.space2 })
                      .fontSize(MENU_OPTION_FONT)
                      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                      .enabled(this.mpvCommandsEnabled)
                      .backgroundColor(this.subtitleCodepage === cp ? Tokens.accentFill : MENU_PILL_BG)
                      .fontColor(Color.White)
                      .stateEffect(false)
                      .attributeModifier(new TouchFeedback(this.getUIContext()))
                      .onClick((): void => this.onSelectCodepage(cp))
                  }, (cp: string) => cp)
                  Blank().layoutWeight(1)
                }.width('100%')
              }.width('100%')

              Row() {
                Text('字幕字体').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                Text(this.subtitleFontName.length > 0 ? this.subtitleFontName : 'HarmonyOS Sans')
                  .fontSize(Tokens.fontCaption)
                  .fontColor(Tokens.accentOnDark)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: '58%' })
              }.width('100%').padding({ top: Tokens.space2 })
              Row({ space: Tokens.space2 }) {
                Button('导入字体')
                  .type(ButtonType.Normal)
                  .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                  .borderRadius(Tokens.radiusS)
                  .padding({ left: Tokens.space2, right: Tokens.space2 })
                  .fontSize(MENU_OPTION_FONT)
                  .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                  .enabled(this.mpvCommandsEnabled)
                  .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                  .stateEffect(false)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onPickFont())
                if (this.subtitleFontName.length > 0) {
                  Button('恢复默认')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvCommandsEnabled)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onResetFont())
                }
              }.width('100%')
            }
            .width('100%')
            .padding(Tokens.space4)
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(520, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%')
          .transition(subPageTransition())
        } else if (this.subPage === 'subtitle-secondary') {
          Column({ space: Tokens.space1 }) {
            menuHeader('副字幕（双字幕）', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space1 }) {
                Row() {
                  Text('关闭副字幕')
                    .fontSize(Tokens.fontBody)
                    .fontColor(this.secondarySubtitleTrackId === null ? Tokens.accentOnDark : MENU_TEXT)
                    .layoutWeight(1)
                  if (this.secondarySubtitleTrackId === null) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: Tokens.touchMin })
                .padding({ left: Tokens.space4, right: Tokens.space4 })
                .borderRadius(Tokens.radiusM)
                .backgroundColor(this.secondarySubtitleTrackId === null ? MENU_ACTIVE_BG : Color.Transparent)
                .enabled(this.mpvCommandsEnabled)
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .onClick(() => this.onSelectSecondaryTrack(null))

                if (this.subList() !== undefined && this.subList()!.tracks.length > 0) {
                  ForEach(this.subList()!.tracks.slice(), (track: TrackDescriptor) => {
                    Row() {
                      Column({ space: 2 }) {
                        Text(track.displayLabel)
                          .fontSize(Tokens.fontBody)
                          .fontColor(track.id === this.secondarySubtitleTrackId ? Tokens.accentOnDark : MENU_TEXT)
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                        if (trackDetail(track).length > 0) {
                          Text(trackDetail(track)).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).maxLines(1)
                        }
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                      if (track.id === this.secondarySubtitleTrackId) {
                        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                      }
                    }
                    .width('100%')
                    .constraintSize({ minHeight: Tokens.touchMin })
                    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
                    .borderRadius(Tokens.radiusM)
                    .backgroundColor(track.id === this.secondarySubtitleTrackId ? MENU_ACTIVE_BG : Color.Transparent)
                    .enabled(this.mpvCommandsEnabled)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSelectSecondaryTrack(track.id))
                  }, (track: TrackDescriptor) => `sec-${track.id}`)
                }
              }
              .width('100%')
              .padding({ top: Tokens.space1, bottom: Tokens.space2 })
            }
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Off)
          }
          .width('100%')
          .transition(subPageTransition())
        } else {
          Column({ space: Tokens.space1 }) {
            menuHeader('字幕', false, () => {}, this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space1 }) {
                Row() {
                  Text('关闭字幕')
                    .fontSize(Tokens.fontBody)
                    .fontColor(this.trackSnapshot?.selectedSubtitleTrackId === null ? Tokens.accentOnDark : MENU_TEXT)
                    .layoutWeight(1)
                  if (this.trackSnapshot?.selectedSubtitleTrackId === null) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: Tokens.touchMin })
                .padding({ left: Tokens.space4, right: Tokens.space4 })
                .borderRadius(Tokens.radiusM)
                .backgroundColor(this.trackSnapshot?.selectedSubtitleTrackId === null ? MENU_ACTIVE_BG : Color.Transparent)
                .enabled(this.mpvCommandsEnabled)
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .onClick(() => this.onDisableSubtitle())

                if (this.subList() !== undefined && this.subList()!.tracks.length > 0) {
                  ForEach(this.subList()!.tracks.slice(), (track: TrackDescriptor) => {
                    Row() {
                      Column({ space: 2 }) {
                        Text(track.displayLabel)
                          .fontSize(Tokens.fontBody)
                          .fontColor(track.id === this.trackSnapshot?.selectedSubtitleTrackId ? Tokens.accentOnDark : MENU_TEXT)
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                        if (trackDetail(track).length > 0) {
                          Text(trackDetail(track)).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).maxLines(1)
                        }
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                      if (track.id === this.trackSnapshot?.selectedSubtitleTrackId) {
                        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                      }
                    }
                    .width('100%')
                    .constraintSize({ minHeight: Tokens.touchMin })
                    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
                    .borderRadius(Tokens.radiusM)
                    .backgroundColor(track.id === this.trackSnapshot?.selectedSubtitleTrackId ? MENU_ACTIVE_BG : Color.Transparent)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSelectTrack(track.id))
                  }, (track: TrackDescriptor) => track.id)
                } else {
                  Text(this.subList()?.message ?? '暂无字幕轨')
                    .fontSize(Tokens.fontCaption)
                    .fontColor(MENU_TEXT_SEC)
                    .width('100%')
                    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
                }

                menuDivider()
                if (!this.mpvCommandsEnabled) {
                  Button('切换至 MPV 以启用完整字幕控制')
                    .type(ButtonType.Normal)
                    .width('100%').height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(Tokens.accentFill).fontColor(Color.White)
                    .margin({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space1, bottom: Tokens.space1 })
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSwitchToMpv())
                }
                subPageEntry('副字幕（双字幕）', this.secondaryLabel(),
                  () => this.onOpenSubPage('subtitle-secondary'), this.getUIContext())
                subPageEntry('外挂字幕', this.mpvCommandsEnabled ? '加载 SRT / ASS / SSA' : '仅 MPV 可用',
                  () => this.onOpenSubPage('subtitle-external'), this.getUIContext())
                subPageEntry('字幕样式与延迟', `字号 ${this.subtitleFontSize} · ${this.delayMs()} ms`,
                  () => this.onOpenSubPage('subtitle-style'), this.getUIContext())
              }
              .width('100%')
              .padding({ top: Tokens.space1, bottom: Tokens.space2 })
            }
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Off)
          }
          .width('100%')
          .transition(this.hasNavigated ? rootMenuTransition() : TransitionEffect.IDENTITY)
        }
    }
  }
}

@Component
export struct PlayerAudioMenu {
  @Prop inSheet: boolean = false;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop trackSnapshot: TrackSubtitleSnapshot | undefined = undefined;
  @Prop audioBadge: string = '';
  @Prop audioDelayMs: number = 0;
  @Prop mpvEnabled: boolean = false;
  @Prop nightMode: boolean = false;
  onSelectTrack: (trackId: string) => void = () => {};
  onSetAudioDelay: (delayMs: number) => void = () => {};
  onToggleNight: (on: boolean) => void = () => {};
  onSwitchToMpv: () => void = () => {};

  private audioList(): TrackListState | undefined {
    return this.trackSnapshot?.audio;
  }

  private audioDetail(track: TrackDescriptor): string {
    if (track.id !== this.trackSnapshot?.selectedAudioTrackId || this.audioBadge === '') return trackDetail(track);
    return track.language.status === 'known' ? track.language.value + ' · ' + this.audioBadge : this.audioBadge;
  }

  build() {
    PlayerMenuShell({
      inSheet: this.inSheet,
      popupWidth: MENU_WIDTH_VP,
      viewportWidthVp: this.viewportWidthVp,
      viewportHeightVp: this.viewportHeightVp
    }) {
        Column({ space: Tokens.space1 }) {
          menuHeader('音轨', false, () => {}, this.getUIContext())
          menuDivider()
          Scroll() {
            Column({ space: Tokens.space1 }) {
              if (this.audioList() !== undefined && this.audioList()!.tracks.length > 0) {
                ForEach(this.audioList()!.tracks.slice(), (track: TrackDescriptor) => {
                  Row() {
                    Column({ space: 2 }) {
                      Text(track.displayLabel)
                        .fontSize(Tokens.fontBody)
                        .fontColor(track.id === this.trackSnapshot?.selectedAudioTrackId ? Tokens.accentOnDark : MENU_TEXT)
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (this.audioDetail(track).length > 0) {
                        Text(this.audioDetail(track)).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).maxLines(1)
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    if (track.id === this.trackSnapshot?.selectedAudioTrackId) {
                      SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                    }
                  }
                  .width('100%')
                  .constraintSize({ minHeight: Tokens.touchMin })
                  .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
                  .borderRadius(Tokens.radiusM)
                  .backgroundColor(track.id === this.trackSnapshot?.selectedAudioTrackId ? MENU_ACTIVE_BG : Color.Transparent)
                  .accessibilityDescription(track.source === 'external' ? '外挂音轨' : '')
                  .enabled(this.trackSnapshot?.commandStatus !== 'pending')
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onSelectTrack(track.id))
                }, (track: TrackDescriptor) => track.id)
              } else {
                Text(this.audioList()?.message ?? '暂无音轨信息')
                  .fontSize(Tokens.fontCaption)
                  .fontColor(MENU_TEXT_SEC)
                  .width('100%')
                  .padding(Tokens.space4)
              }
              if (this.trackSnapshot?.commandStatus === 'pending' || this.trackSnapshot?.commandStatus === 'error') {
                Text(this.trackSnapshot?.commandStatus === 'pending' ? '正在切换音轨…' : '无法切换音轨')
                  .fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).padding({ left: Tokens.space4, right: Tokens.space4 })
              }
              menuDivider()
              Column({ space: Tokens.space3 }) {
                Row() {
                  Text('音频延迟').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                  Text(`${this.audioDelayMs} ms`).fontSize(Tokens.fontBody).fontColor(Tokens.accentOnDark)
                }.width('100%')
                Row({ space: Tokens.space2 }) {
                  Button(`-${AUDIO_DELAY_STEP_MS}ms`)
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvEnabled && this.audioDelayMs > AUDIO_DELAY_MIN_MS)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSetAudioDelay(Math.max(AUDIO_DELAY_MIN_MS, this.audioDelayMs - AUDIO_DELAY_STEP_MS)))
                  Button('重置')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvEnabled && this.audioDelayMs !== 0)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSetAudioDelay(0))
                  Button(`+${AUDIO_DELAY_STEP_MS}ms`)
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .enabled(this.mpvEnabled && this.audioDelayMs < AUDIO_DELAY_MAX_MS)
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSetAudioDelay(Math.min(AUDIO_DELAY_MAX_MS, this.audioDelayMs + AUDIO_DELAY_STEP_MS)))
                }.width('100%')
                if (this.mpvEnabled) {
                  Row() {
                    Text('音频夜间模式').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.nightMode })
                      .onChange((on: boolean): void => this.onToggleNight(on))
                  }.width('100%')
                }
                if (!this.mpvEnabled) {
                  Row({ space: Tokens.space2 }) {
                    Text('仅 MPV 引擎支持').fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).layoutWeight(1)
                    Text('切至 MPV')
                      .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.accentOnDark)
                      .padding({ left: Tokens.space3, right: Tokens.space3, top: 6, bottom: 6 })
                      .borderRadius(Tokens.radiusS).backgroundColor(MENU_PILL_BG)
                      .attributeModifier(new TouchFeedback(this.getUIContext()))
                      .onClick(() => this.onSwitchToMpv())
                  }.width('100%').alignItems(VerticalAlign.Center)
                }
              }.width('100%').padding(Tokens.space4)
            }
            .width('100%')
            .padding({ top: Tokens.space1, bottom: Tokens.space2 })
          }
          .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP + 160, this.viewportHeightVp) })
          .scrollBar(BarState.Auto)
        }
        .width('100%')
    }
  }
}

@Component
export struct PlayerEngineMenu {
  @Prop inSheet: boolean = false;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop engineId: string = '';
  @Prop switchable: boolean = true;
  @Prop decodeText: string = '';
  @Prop decodeMode: DecodeMode = 'auto';
  onSelect: (id: 'avplayer' | 'mpv') => void = () => {};
  onSelectDecodeMode: (mode: DecodeMode) => void = () => {};

  @Builder
  private engineRow(id: 'avplayer' | 'mpv', label: string) {
    Row() {
      Text(label)
        .fontSize(Tokens.fontBody)
        .fontColor(id === this.engineId ? Tokens.accentOnDark : MENU_TEXT)
        .layoutWeight(1)
      if (id === this.engineId) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: Tokens.touchMin })
    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
    .borderRadius(Tokens.radiusM)
    .backgroundColor(id === this.engineId ? MENU_ACTIVE_BG : Color.Transparent)
    .opacity(this.switchable ? 1 : 0.4)
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .onClick(() => {
      if (this.switchable) this.onSelect(id);
    })
  }

  @Builder
  private decodeRow(mode: DecodeMode, label: string) {
    Row() {
      Text(label)
        .fontSize(Tokens.fontBody)
        .fontColor(mode === this.decodeMode ? Tokens.accentOnDark : MENU_TEXT)
        .layoutWeight(1)
      if (mode === this.decodeMode) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: Tokens.touchMin })
    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
    .borderRadius(Tokens.radiusM)
    .backgroundColor(mode === this.decodeMode ? MENU_ACTIVE_BG : Color.Transparent)
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .onClick(() => this.onSelectDecodeMode(mode))
  }

  build() {
    PlayerMenuShell({
      inSheet: this.inSheet,
      popupWidth: SPEED_MENU_WIDTH_VP,
      viewportWidthVp: this.viewportWidthVp,
      viewportHeightVp: this.viewportHeightVp
    }) {
        Column({ space: Tokens.space1 }) {
          menuHeader('播放引擎', false, () => {}, this.getUIContext())
          menuDivider()
          Scroll() {
            Column({ space: Tokens.space1 }) {
              this.engineRow('avplayer', 'AVPlayer')
              this.engineRow('mpv', 'MPV')
              if (this.engineId === 'mpv') {
                menuDivider()
                Text('MPV 解码方式')
                  .fontSize(Tokens.fontCaption)
                  .fontColor(MENU_TEXT_SEC)
                  .width('100%')
                  .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space1 })
                this.decodeRow('auto', '自动硬解')
                this.decodeRow('hw', '强制硬解')
                this.decodeRow('sw', '软件解码')
              }
              Text(this.decodeText)
                .fontSize(Tokens.fontCaption)
                .fontColor(MENU_TEXT_SEC)
                .width('100%')
                .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space1 })
            }
            .width('100%')
            .padding({ top: Tokens.space1, bottom: Tokens.space2 })
          }
          .width('100%')
          .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
          .scrollBar(BarState.Auto)
        }
        .width('100%')
    }
  }
}

@Component
export struct PlayerSpeedMenu {
  @Prop inSheet: boolean = false;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop currentRate: number = 1;
  onSelectRate: (rate: number) => void = () => {};

  build() {
    PlayerMenuShell({
      inSheet: this.inSheet,
      popupWidth: SPEED_MENU_WIDTH_VP,
      viewportWidthVp: this.viewportWidthVp,
      viewportHeightVp: this.viewportHeightVp
    }) {
        Column({ space: Tokens.space1 }) {
          menuHeader('倍速', false, () => {}, this.getUIContext())
          menuDivider()
          Scroll() {
            Column({ space: Tokens.space1 }) {
              ForEach(EXTENDED_PLAYBACK_SPEEDS.slice(), (rate: number) => {
                Row() {
                  Text(formatSpeed(rate))
                    .fontSize(Tokens.fontBody)
                    .fontColor(Math.abs(this.currentRate - rate) < 0.01 ? Tokens.accentOnDark : MENU_TEXT)
                    .layoutWeight(1)
                  if (Math.abs(this.currentRate - rate) < 0.01) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: Tokens.touchMin })
                .padding({ left: Tokens.space4, right: Tokens.space4 })
                .borderRadius(Tokens.radiusM)
                .backgroundColor(Math.abs(this.currentRate - rate) < 0.01 ? MENU_ACTIVE_BG : Color.Transparent)
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .onClick(() => this.onSelectRate(rate))
              }, (rate: number) => String(rate))
            }.width('100%')
          }
          .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .padding({ bottom: Tokens.space2 })
    }
  }
}

@Component
export struct PlayerOrientationMenu {
  @Prop inSheet: boolean = false;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop currentOrientation: PlayerDisplayOrientation = 'automatic';
  onSelectOrientation: (orientation: PlayerDisplayOrientation) => void = () => {};

  build() {
    PlayerMenuShell({
      inSheet: this.inSheet,
      popupWidth: SPEED_MENU_WIDTH_VP,
      viewportWidthVp: this.viewportWidthVp,
      viewportHeightVp: this.viewportHeightVp
    }) {
        Column({ space: Tokens.space1 }) {
          menuHeader('画面方向', false, () => {}, this.getUIContext())
          menuDivider()
          Scroll() {
            Column({ space: Tokens.space1 }) {
              ForEach(ORIENTATION_OPTIONS, (opt: PlayerDisplayOrientation) => {
                Row() {
                  Text(orientationText(opt))
                    .fontSize(Tokens.fontBody)
                    .fontColor(this.currentOrientation === opt ? Tokens.accentOnDark : MENU_TEXT)
                    .layoutWeight(1)
                  if (this.currentOrientation === opt) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: Tokens.touchMin })
                .padding({ left: Tokens.space4, right: Tokens.space4 })
                .borderRadius(Tokens.radiusM)
                .backgroundColor(this.currentOrientation === opt ? MENU_ACTIVE_BG : Color.Transparent)
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .onClick(() => this.onSelectOrientation(opt))
              }, (opt: PlayerDisplayOrientation) => opt)
            }.width('100%')
          }
          .width('100%')
          .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
          .scrollBar(BarState.Auto)
        }
        .width('100%')
        .padding({ bottom: Tokens.space2 })
    }
  }
}

@Component
export struct PlayerPlaylistMenu {
  @Prop inSheet: boolean = false;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop items: ReadonlyArray<MediaItem> = [];
  @Prop currentIndex: number = -1;
  @Prop busy: boolean = false;
  onSelectIndex: (index: number) => void = () => {};

  @Builder
  private playlistRow(item: MediaItem, index: number) {
    Row({ space: Tokens.space2 }) {
      if (playlistEpisodeLabel(item.displayTitle) === undefined) {
        Text(String(index + 1).padStart(2, '0')).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC)
      }
      Text(playlistEpisodeLabel(item.displayTitle) ?? item.displayTitle ?? item.title).fontSize(Tokens.fontBody)
        .fontColor(index === this.currentIndex ? Tokens.accentOnDark : MENU_TEXT)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (index === this.currentIndex) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
      }
    }
    .width('100%').constraintSize({ minHeight: Tokens.touchMin })
    .padding({ left: Tokens.space4, right: Tokens.space4 })
    .borderRadius(Tokens.radiusM)
    .backgroundColor(index === this.currentIndex ? MENU_ACTIVE_BG : Color.Transparent)
    .accessibilitySelected(index === this.currentIndex)
    .enabled(!this.busy)
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .onClick(() => this.onSelectIndex(index))
  }

  build() {
    PlayerMenuShell({
      inSheet: this.inSheet,
      popupWidth: MENU_WIDTH_VP,
      viewportWidthVp: this.viewportWidthVp,
      viewportHeightVp: this.viewportHeightVp
    }) {
        Column({ space: Tokens.space1 }) {
          menuHeader('选集', false, () => {}, this.getUIContext())
          menuDivider()
          List({ initialIndex: Math.max(0, this.currentIndex) }) {
            ForEach(this.items.slice(), (item: MediaItem, index: number) => {
              ListItem() {
                this.playlistRow(item, index)
              }
            }, (item: MediaItem) => item.id)
          }
          .width('100%')
          .constraintSize({ maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
          .scrollBar(BarState.Auto)
        }
        .width('100%').padding({ bottom: Tokens.space2 })
    }
  }
}

@Component
struct EnhanceOption {
  label: string = '';
  @Prop selected: boolean = false;
  onSelect: () => void = () => {};

  build() {
    Button(this.label)
      .type(ButtonType.Normal)
      .layoutWeight(1)
      .height(MENU_OPTION_HEIGHT)
      .borderRadius(Tokens.radiusS)
      .padding({ left: Tokens.space2, right: Tokens.space2 })
      .fontSize(MENU_OPTION_FONT)
      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
      .backgroundColor(this.selected ? Tokens.accentFill : MENU_PILL_BG)
      .fontColor(Color.White)
      .accessibilitySelected(this.selected)
      .stateEffect(false)
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .onClick(() => this.onSelect())
  }
}

@Component
struct ColorSliderRow {
  label: string = '';
  @Prop value: number = 0;
  onValue: (next: number) => void = () => {};

  build() {
    Column({ space: Tokens.space1 }) {
      Row() {
        Text(this.label).fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
        Text(this.value > 0 ? `+${this.value}` : `${this.value}`)
          .fontSize(Tokens.fontCaption)
          .fontColor(this.value === 0 ? MENU_TEXT_SEC : Tokens.accentOnDark)
          .fontFeature("'tnum' 1")
      }.width('100%')
      Slider({ value: this.value, min: -50, max: 50, step: 1 })
        .width('100%')
        .trackColor('#3DFFFFFF')
        .selectedColor(Tokens.accentOnDark)
        .accessibilityText(this.label)
        .onChange((next: number, mode: SliderChangeMode): void => {
          if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.Click || mode === SliderChangeMode.End) {
            this.onValue(Math.round(next));
          }
        })
    }.width('100%')
  }
}

@Component
export struct PlayerEnhanceMenu {
  @Prop inSheet: boolean = false;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop showBack: boolean = false;
  @Prop mpvActive: boolean = false;
  @Prop anime4kPreset: Anime4kPreset = 'off';
  @Prop debandMode: DebandMode = 'off';
  @Prop interpolationMode: InterpolationMode = 'off';
  @Prop showStatsOverlay: boolean = false;
  onSelectAnime4k: (preset: Anime4kPreset) => void = () => {};
  onSelectDeband: (mode: DebandMode) => void = () => {};
  onSelectInterpolation: (mode: InterpolationMode) => void = () => {};
  onToggleStatsOverlay: (enabled: boolean) => void = () => {};
  onStepBack: () => void = () => {};

  build() {
    PlayerMenuShell({
      inSheet: this.inSheet,
      popupWidth: MENU_WIDTH_VP,
      viewportWidthVp: this.viewportWidthVp,
      viewportHeightVp: this.viewportHeightVp
    }) {
        Column({ space: Tokens.space2 }) {
          menuHeader('画质增强', this.showBack, () => this.onStepBack(), this.getUIContext())
          menuDivider()
          Scroll() {
          Column({ space: Tokens.space3 }) {
            if (this.mpvActive) {
              Column({ space: Tokens.space1 }) {
                Text('画质超分').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                Column({ space: Tokens.space2 }) {
                  Row({ space: Tokens.space2 }) {
                    ForEach(ANIME4K_PRESETS.slice(0, 2), (preset: Anime4kPreset) => {
                      EnhanceOption({
                        label: anime4kLabel(preset),
                        selected: this.anime4kPreset === preset,
                        onSelect: () => this.onSelectAnime4k(preset)
                      })
                    }, (preset: Anime4kPreset) => preset)
                  }.width('100%')
                  Row({ space: Tokens.space2 }) {
                    ForEach(ANIME4K_PRESETS.slice(2, 4), (preset: Anime4kPreset) => {
                      EnhanceOption({
                        label: anime4kLabel(preset),
                        selected: this.anime4kPreset === preset,
                        onSelect: () => this.onSelectAnime4k(preset)
                      })
                    }, (preset: Anime4kPreset) => preset)
                  }.width('100%')
                }.width('100%')
              }.width('100%')

              Column({ space: Tokens.space1 }) {
                Text('去色带').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                Row({ space: Tokens.space2 }) {
                  ForEach(DEBAND_MODES.slice(), (mode: DebandMode) => {
                    EnhanceOption({
                      label: debandLabel(mode),
                      selected: this.debandMode === mode,
                      onSelect: () => this.onSelectDeband(mode)
                    })
                  }, (mode: DebandMode) => mode)
                }.width('100%')
              }.width('100%')

              Column({ space: Tokens.space1 }) {
                Row() {
                  Text('补帧').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.interpolationMode === 'on' })
                    .selectedColor(Tokens.accentOnDark)
                    .onChange((on: boolean): void => this.onSelectInterpolation(on ? 'on' : 'off'))
                }.width('100%')
              }.width('100%')

            } else {
              Text('画质增强仅 MPV 可用').fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).width('100%')
            }
            Row() {
              Text('渲染性能浮层').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.showStatsOverlay })
                .selectedColor(Tokens.accentOnDark)
                .onChange((on: boolean): void => this.onToggleStatsOverlay(on))
            }.width('100%')
          }
          .width('100%').padding(Tokens.space4)
          }
          .width('100%')
          .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
          .scrollBar(BarState.Auto)
        }.width('100%')
    }
  }
}

@Component
export struct PlayerMoreMenu {
  @Prop inSheet: boolean = false;
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop @Watch('onSubPageChanged') subPage: PlayerMenuSubPage = 'none';
  private hasNavigated: boolean = false;
  @Prop brightnessPercent: number | undefined = undefined;
  @Prop volumePercent: number | undefined = undefined;
  @Prop volumeMaxPercent: number = 100;
  @Prop boostEnabled: boolean = false;
  @Prop boostPercent: number = 100;
  @Prop nightMode: boolean = false;
  @Prop audioEffectPreset: AudioEffectPreset = 'off';
  @Prop audioChannelMode: AudioChannelMode = 'auto';
  @Prop toneMappingMode: ToneMappingMode = 'auto';
  @Prop deinterlaceMode: DeinterlaceMode = 'auto';
  @Prop videoColor: MpvVideoColor = DEFAULT_MPV_VIDEO_COLOR;
  @Prop videoRotate: VideoRotateDeg = 0;
  @Prop videoMirror: VideoMirrorMode = 'none';
  @Prop screenshotIncludeSubtitles: boolean = false;
  onSelectBoost: (percent: number) => void = () => {};
  onToggleNight: (on: boolean) => void = () => {};
  onSelectAudioEffectPreset: (preset: AudioEffectPreset) => void = () => {};
  onSelectAudioChannelMode: (mode: AudioChannelMode) => void = () => {};
  onSelectToneMapping: (mode: ToneMappingMode) => void = () => {};
  onSelectDeinterlace: (mode: DeinterlaceMode) => void = () => {};
  onUpdateVideoColor: (color: MpvVideoColor) => void = () => {};
  onResetVideoColor: () => void = () => {};
  onRotateVideo: () => void = () => {};
  onSelectVideoMirror: (mode: VideoMirrorMode) => void = () => {};
  onToggleScreenshotIncludeSubtitles: (enabled: boolean) => void = () => {};
  @Prop orientation: PlayerDisplayOrientation = 'automatic';
  @Prop aspectMode: VideoAspectMode = 'fit';
  @Prop colorTag: string = '';
  @Prop chapters: ReadonlyArray<PlayerChapter> = [];
  @Prop activeChapter: number = -1;
  onSelectChapter: (index: number) => void = () => {};
  /** undefined hides the entry (no folder to remember it for). */
  @Prop introOutro: IntroOutro | undefined = undefined;
  onIntroOutro: (kind: 'intro' | 'outro', clear: boolean) => void = () => {};
  @Prop audioBadge: string = '';
  @Prop infoLine: string = '';
  @Prop volumeStatus: string = '';
  @Prop correlationId: string = '';
  @Prop showCompactControls: boolean = false;
  @Prop showEnhanceAction: boolean = false;
  @Prop showPipAction: boolean = false;
  @Prop engineLabel: string = '';
  @Prop mediaServerQuality: MediaServerQuality | undefined = undefined;
  onSelectMediaServerQuality: (quality: MediaServerQuality) => void = () => {};
  onOpenAudio: () => void = () => {};
  onOpenEngine: () => void = () => {};
  @Prop mpvToolsEnabled: boolean = false;
  @Prop zoomScale: number = 1;
  @Prop repeatOne: boolean = false;
  @Prop canRepeatOne: boolean = true;
  @Prop sleepMinutes: number = 0;
  onResetZoom: () => void = () => {};
  onToggleRepeatOne: (on: boolean) => void = () => {};
  onSelectSleepMinutes: (minutes: number) => void = () => {};
  onSetAbA: () => void = () => {};
  onSetAbB: () => void = () => {};
  onClearAb: () => void = () => {};
  onFrameStep: (forward: boolean) => void = () => {};
  onSeekSubtitleLine: (delta: -1 | 1) => void = () => {};
  onCaptureScreenshot: () => void = () => {};
  onStartPip: () => void = () => {};
  @Prop playbackRate: number = 1;
  onSelectRate: (rate: number) => void = () => {};
  onSetBrightness: (percent: number) => void = () => {};
  onSetVolume: (percent: number) => void = () => {};
  onSetOrientation: (orientation: PlayerDisplayOrientation) => void = () => {};
  onSetAspectMode: (mode: VideoAspectMode) => void = () => {};
  onOpenSubPage: (page: PlayerMenuSubPage) => void = () => {};
  onStepBack: () => void = () => {};

  onSubPageChanged(): void {
    this.hasNavigated = true;
  }

  private introOutroValue(kind: 'intro' | 'outro'): number | undefined {
    return kind === 'intro' ? this.introOutro?.introEndMs : this.introOutro?.outroMs;
  }

  private introOutroLabel(kind: 'intro' | 'outro'): string {
    const value: number | undefined = this.introOutroValue(kind);
    return value === undefined ? '未设置' : formatPlaybackTime(value);
  }

  @Builder
  private introOutroRow(kind: 'intro' | 'outro') {
    Column({ space: Tokens.space2 }) {
      Row() {
        Text(kind === 'intro' ? '片头' : '片尾').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
        Text(this.introOutroLabel(kind)).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC)
      }.width('100%')
      Row({ space: Tokens.space2 }) {
        Button('设为当前位置')
          .type(ButtonType.Normal)
          .layoutWeight(1).height(MENU_OPTION_HEIGHT)
          .borderRadius(Tokens.radiusS)
          .padding({ left: Tokens.space2, right: Tokens.space2 })
          .fontSize(MENU_OPTION_FONT)
          .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
          .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
          .stateEffect(false)
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .onClick(() => this.onIntroOutro(kind, false))
        Button('清除')
          .type(ButtonType.Normal)
          .layoutWeight(1).height(MENU_OPTION_HEIGHT)
          .borderRadius(Tokens.radiusS)
          .padding({ left: Tokens.space2, right: Tokens.space2 })
          .fontSize(MENU_OPTION_FONT)
          .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
          .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
          .enabled(this.introOutroValue(kind) !== undefined)
          .stateEffect(false)
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .onClick(() => this.onIntroOutro(kind, true))
      }.width('100%')
    }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
  }

  build() {
    PlayerMenuShell({
      inSheet: this.inSheet,
      popupWidth: MENU_WIDTH_VP,
      viewportWidthVp: this.viewportWidthVp,
      viewportHeightVp: this.viewportHeightVp
    }) {
        if (this.subPage === 'more-chapters') {
          Column({ space: Tokens.space1 }) {
            menuHeader('章节', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            List() {
              ForEach(this.chapters.slice(), (chapter: PlayerChapter) => {
                ListItem() {
                  Row({ space: Tokens.space2 }) {
                    Text(chapter.title).fontSize(Tokens.fontBody)
                      .fontColor(chapter.index === this.activeChapter ? Tokens.accentOnDark : MENU_TEXT)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                    Text(formatPlaybackTime(chapter.timeMs)).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC)
                    if (chapter.index === this.activeChapter) {
                      SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                    }
                  }
                  .width('100%').constraintSize({ minHeight: Tokens.touchMin })
                  .padding({ left: Tokens.space4, right: Tokens.space4 })
                  .borderRadius(Tokens.radiusM)
                  .backgroundColor(chapter.index === this.activeChapter ? MENU_ACTIVE_BG : Color.Transparent)
                  .accessibilitySelected(chapter.index === this.activeChapter)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onSelectChapter(chapter.index))
                }
              }, (chapter: PlayerChapter) => String(chapter.index))
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%').padding({ bottom: Tokens.space2 })
          .transition(subPageTransition())
        } else if (this.subPage === 'more-intro-outro') {
          Column({ space: Tokens.space1 }) {
            menuHeader('片头片尾', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space1 }) {
                this.introOutroRow('intro')
                this.introOutroRow('outro')
              }.width('100%')
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%').padding({ bottom: Tokens.space2 })
          .transition(subPageTransition())
        } else if (this.subPage === 'more-info') {
          Column({ space: Tokens.space2 }) {
            menuHeader('播放信息', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space2 }) {
                if (this.audioBadge !== '') {
                  Text(this.audioBadge).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT)
                }
                if (this.colorTag.length > 0) {
                  Row({ space: Tokens.space2 }) {
                    Text('动态范围 / 色域').fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC)
                    Text(this.colorTag).fontSize(Tokens.fontCaption).fontColor(Color.White)
                      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                      .backgroundColor(Tokens.accentFill).borderRadius(6)
                  }.width('100%')
                }
                Text(this.infoLine.length > 0 ? this.infoLine : '等待媒体信息…')
                  .fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                if (this.volumeStatus.length > 0) {
                  Text(this.volumeStatus).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).width('100%')
                }
                Text(`关联码：${this.correlationId}`)
                  .fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC).width('100%')
              }
              .width('100%')
              .padding(Tokens.space4)
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%')
          .transition(subPageTransition())

        } else if (this.subPage === 'more-sound') {
          Column({ space: Tokens.space1 }) {
            menuHeader('声音', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space1 }) {
                Column({ space: Tokens.space1 }) {
                  Row() {
                    Text('音量增强').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                    Text(this.boostPercent === 100 ? '关闭 (100%)' : `${this.boostPercent}%`)
                      .fontSize(Tokens.fontCaption)
                      .fontColor(Tokens.accentOnDark)
                      .fontFeature("'tnum' 1")
                  }.width('100%')
                  Slider({
                    value: this.boostPercent,
                    min: VOLUME_BOOST_OPTIONS[0],
                    max: VOLUME_BOOST_OPTIONS[VOLUME_BOOST_OPTIONS.length - 1],
                    step: 25,
                    style: SliderStyle.OutSet
                  })
                    .width('100%')
                    .trackColor('#3DFFFFFF')
                    .selectedColor(Tokens.accentOnDark)
                    .showSteps(true)
                    .accessibilityText('音量增强')
                    .onChange((v: number, mode: SliderChangeMode): void => {
                      if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.Click || mode === SliderChangeMode.End) {
                        const next: number = Math.max(
                          VOLUME_BOOST_OPTIONS[0],
                          Math.min(VOLUME_BOOST_OPTIONS[VOLUME_BOOST_OPTIONS.length - 1], Math.round(v / 25) * 25)
                        );
                        if (next !== this.boostPercent) this.onSelectBoost(next);
                      }
                    })
                }
                .width('100%')
                .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space1 })
                menuDivider()
                Row() {
                  Text('夜间模式').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.nightMode })
                    .selectedColor(Tokens.accentOnDark)
                    .accessibilityText('夜间模式')
                    .onChange((on: boolean): void => this.onToggleNight(on))
                }
                .width('100%').constraintSize({ minHeight: Tokens.touchMin })
                .padding({ left: Tokens.space4, right: Tokens.space4 })
                if (this.mpvToolsEnabled) {
                  menuDivider()
                  Column({ space: Tokens.space2 }) {
                    Text('音效模式').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                    Row({ space: Tokens.space2 }) {
                      ForEach(AUDIO_EFFECT_PRESETS.slice(0, 2), (preset: AudioEffectPreset) => {
                        Button(audioEffectLabel(preset))
                          .type(ButtonType.Normal)
                          .layoutWeight(1)
                          .height(MENU_OPTION_HEIGHT)
                          .borderRadius(Tokens.radiusS)
                          .padding({ left: Tokens.space2, right: Tokens.space2 })
                          .fontSize(MENU_OPTION_FONT)
                          .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                          .backgroundColor(this.audioEffectPreset === preset ? Tokens.accentFill : MENU_PILL_BG)
                          .fontColor(Color.White)
                          .accessibilitySelected(this.audioEffectPreset === preset)
                          .stateEffect(false)
                          .attributeModifier(new TouchFeedback(this.getUIContext()))
                          .onClick(() => this.onSelectAudioEffectPreset(preset))
                      }, (preset: AudioEffectPreset) => preset)
                    }.width('100%')
                    Row({ space: Tokens.space2 }) {
                      ForEach(AUDIO_EFFECT_PRESETS.slice(2), (preset: AudioEffectPreset) => {
                        Button(audioEffectLabel(preset))
                          .type(ButtonType.Normal)
                          .layoutWeight(1)
                          .height(MENU_OPTION_HEIGHT)
                          .borderRadius(Tokens.radiusS)
                          .padding({ left: Tokens.space2, right: Tokens.space2 })
                          .fontSize(MENU_OPTION_FONT)
                          .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                          .backgroundColor(this.audioEffectPreset === preset ? Tokens.accentFill : MENU_PILL_BG)
                          .fontColor(Color.White)
                          .accessibilitySelected(this.audioEffectPreset === preset)
                          .stateEffect(false)
                          .attributeModifier(new TouchFeedback(this.getUIContext()))
                          .onClick(() => this.onSelectAudioEffectPreset(preset))
                      }, (preset: AudioEffectPreset) => preset)
                    }.width('100%')
                  }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space1 })
                  Column({ space: Tokens.space1 }) {
                    Text('声道输出').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                    Row({ space: Tokens.space2 }) {
                      ForEach(AUDIO_CHANNEL_MODES.slice(), (mode: AudioChannelMode) => {
                        Button(audioChannelLabel(mode))
                          .type(ButtonType.Normal)
                          .layoutWeight(1)
                          .height(MENU_OPTION_HEIGHT)
                          .borderRadius(Tokens.radiusS)
                          .padding({ left: Tokens.space2, right: Tokens.space2 })
                          .fontSize(MENU_OPTION_FONT)
                          .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                          .backgroundColor(this.audioChannelMode === mode ? Tokens.accentFill : MENU_PILL_BG)
                          .fontColor(Color.White)
                          .accessibilitySelected(this.audioChannelMode === mode)
                          .stateEffect(false)
                          .attributeModifier(new TouchFeedback(this.getUIContext()))
                          .onClick(() => this.onSelectAudioChannelMode(mode))
                      }, (mode: AudioChannelMode) => mode)
                    }.width('100%')
                  }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space1, bottom: Tokens.space2 })
                }
              }.width('100%')
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%').padding({ bottom: Tokens.space2 })
          .transition(subPageTransition())
        } else if (this.subPage === 'more-color') {
          Column({ space: Tokens.space1 }) {
            menuHeader('色彩调节', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space3 }) {
                ColorSliderRow({
                  label: '亮度',
                  value: this.videoColor.brightness,
                  onValue: (next: number): void => {
                    this.onUpdateVideoColor({
                      brightness: next,
                      contrast: this.videoColor.contrast,
                      saturation: this.videoColor.saturation,
                      gamma: this.videoColor.gamma
                    });
                  }
                })
                ColorSliderRow({
                  label: '对比度',
                  value: this.videoColor.contrast,
                  onValue: (next: number): void => {
                    this.onUpdateVideoColor({
                      brightness: this.videoColor.brightness,
                      contrast: next,
                      saturation: this.videoColor.saturation,
                      gamma: this.videoColor.gamma
                    });
                  }
                })
                ColorSliderRow({
                  label: '饱和度',
                  value: this.videoColor.saturation,
                  onValue: (next: number): void => {
                    this.onUpdateVideoColor({
                      brightness: this.videoColor.brightness,
                      contrast: this.videoColor.contrast,
                      saturation: next,
                      gamma: this.videoColor.gamma
                    });
                  }
                })
                ColorSliderRow({
                  label: '伽马',
                  value: this.videoColor.gamma,
                  onValue: (next: number): void => {
                    this.onUpdateVideoColor({
                      brightness: this.videoColor.brightness,
                      contrast: this.videoColor.contrast,
                      saturation: this.videoColor.saturation,
                      gamma: next
                    });
                  }
                })
                Button('重置')
                  .type(ButtonType.Normal)
                  .width('100%')
                  .height(MENU_OPTION_HEIGHT)
                  .borderRadius(Tokens.radiusS)
                  .padding({ left: Tokens.space2, right: Tokens.space2 })
                  .fontSize(MENU_OPTION_FONT)
                  .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                  .enabled(!isDefaultMpvVideoColor(this.videoColor))
                  .backgroundColor(MENU_PILL_BG)
                  .fontColor(MENU_TEXT)
                  .stateEffect(false)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onResetVideoColor())
              }
              .width('100%')
              .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%').padding({ bottom: Tokens.space2 })
          .transition(subPageTransition())
        } else if (this.subPage === 'more-picture') {
          Column({ space: Tokens.space1 }) {
            menuHeader('画面', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
            Column({ space: Tokens.space3 }) {
              Column({ space: Tokens.space1 }) {
                Text('画面比例').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                Row({ space: Tokens.space2 }) {
                  ForEach(ASPECT_OPTIONS, (opt: VideoAspectMode) => {
                    Button(aspectLabel(opt))
                      .type(ButtonType.Normal)
                      .layoutWeight(1)
                      .height(MENU_OPTION_HEIGHT)
                      .borderRadius(Tokens.radiusS)
                      .padding({ left: Tokens.space2, right: Tokens.space2 })
                      .fontSize(MENU_OPTION_FONT)
                      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                      .backgroundColor(this.aspectMode === opt ? Tokens.accentFill : MENU_PILL_BG)
                      .fontColor(Color.White)
                      .stateEffect(false)
                      .attributeModifier(new TouchFeedback(this.getUIContext()))
                      .onClick(() => this.onSetAspectMode(opt))
                  }, (opt: VideoAspectMode) => opt)
                }.width('100%')
              }.width('100%')

              Column({ space: Tokens.space1 }) {
                Text('画面方向').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                Row({ space: Tokens.space2 }) {
                  ForEach(ORIENTATION_OPTIONS, (opt: PlayerDisplayOrientation) => {
                    Button(orientationText(opt))
                      .type(ButtonType.Normal)
                      .layoutWeight(1)
                      .height(MENU_OPTION_HEIGHT)
                      .borderRadius(Tokens.radiusS)
                      .padding({ left: Tokens.space2, right: Tokens.space2 })
                      .fontSize(MENU_OPTION_FONT)
                      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                      .backgroundColor(this.orientation === opt ? Tokens.accentFill : MENU_PILL_BG)
                      .fontColor(Color.White)
                      .stateEffect(false)
                      .attributeModifier(new TouchFeedback(this.getUIContext()))
                      .onClick(() => this.onSetOrientation(opt))
                  }, (opt: PlayerDisplayOrientation) => opt)
                }.width('100%')
              }.width('100%')

              if (this.showCompactControls) {
                Column({ space: Tokens.space2 }) {
                  Text('倍速').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                  Row({ space: Tokens.space2 }) {
                    ForEach(SPEED_OPTIONS_ROW1, (rate: number) => {
                      Button(formatSpeed(rate))
                        .type(ButtonType.Normal)
                        .layoutWeight(1)
                        .height(MENU_OPTION_HEIGHT)
                        .borderRadius(Tokens.radiusS)
                        .padding({ left: Tokens.space2, right: Tokens.space2 })
                        .fontSize(MENU_OPTION_FONT)
                        .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                        .backgroundColor(Math.abs(this.playbackRate - rate) < 0.01 ? Tokens.accentFill : MENU_PILL_BG)
                        .fontColor(Color.White)
                        .stateEffect(false)
                        .attributeModifier(new TouchFeedback(this.getUIContext()))
                        .onClick(() => this.onSelectRate(rate))
                    }, (rate: number) => String(rate))
                  }.width('100%')
                  Row({ space: Tokens.space2 }) {
                    ForEach(SPEED_OPTIONS_ROW2, (rate: number) => {
                      Button(formatSpeed(rate))
                        .type(ButtonType.Normal)
                        .layoutWeight(1)
                        .height(MENU_OPTION_HEIGHT)
                        .borderRadius(Tokens.radiusS)
                        .padding({ left: Tokens.space2, right: Tokens.space2 })
                        .fontSize(MENU_OPTION_FONT)
                        .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                        .backgroundColor(Math.abs(this.playbackRate - rate) < 0.01 ? Tokens.accentFill : MENU_PILL_BG)
                        .fontColor(Color.White)
                        .stateEffect(false)
                        .attributeModifier(new TouchFeedback(this.getUIContext()))
                        .onClick(() => this.onSelectRate(rate))
                    }, (rate: number) => String(rate))
                  }.width('100%')
                  Row({ space: Tokens.space2 }) {
                    ForEach(SPEED_OPTIONS_ROW3, (rate: number) => {
                      Button(formatSpeed(rate))
                        .type(ButtonType.Normal)
                        .layoutWeight(1)
                        .height(MENU_OPTION_HEIGHT)
                        .borderRadius(Tokens.radiusS)
                        .padding({ left: Tokens.space2, right: Tokens.space2 })
                        .fontSize(MENU_OPTION_FONT)
                        .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                        .backgroundColor(Math.abs(this.playbackRate - rate) < 0.01 ? Tokens.accentFill : MENU_PILL_BG)
                        .fontColor(Color.White)
                        .stateEffect(false)
                        .attributeModifier(new TouchFeedback(this.getUIContext()))
                        .onClick(() => this.onSelectRate(rate))
                    }, (rate: number) => String(rate))
                  }.width('100%')
                }.width('100%')
              }
              if (Math.abs(this.zoomScale - 1) > 0.01) {
                Button(`重置缩放（${this.zoomScale.toFixed(1)}×）`)
                  .type(ButtonType.Normal)
                  .width('100%').height(MENU_OPTION_HEIGHT)
                  .borderRadius(Tokens.radiusS)
                  .padding({ left: Tokens.space2, right: Tokens.space2 })
                  .fontSize(MENU_OPTION_FONT)
                  .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                  .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                  .stateEffect(false)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onResetZoom())
              }
              Column({ space: Tokens.space1 }) {
                Text('镜像').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                Row({ space: Tokens.space2 }) {
                  ForEach(MIRROR_OPTIONS, (mode: VideoMirrorMode) => {
                    Button(mirrorLabel(mode))
                      .type(ButtonType.Normal)
                      .layoutWeight(1)
                      .height(MENU_OPTION_HEIGHT)
                      .borderRadius(Tokens.radiusS)
                      .padding({ left: Tokens.space2, right: Tokens.space2 })
                      .fontSize(MENU_OPTION_FONT)
                      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                      .backgroundColor(this.videoMirror === mode ? Tokens.accentFill : MENU_PILL_BG)
                      .fontColor(Color.White)
                      .accessibilitySelected(this.videoMirror === mode)
                      .stateEffect(false)
                      .attributeModifier(new TouchFeedback(this.getUIContext()))
                      .onClick(() => this.onSelectVideoMirror(mode))
                  }, (mode: VideoMirrorMode) => mode)
                }.width('100%')
              }.width('100%')

              if (this.mpvToolsEnabled) {
                Column({ space: Tokens.space2 }) {
                  Text('色调映射').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                  Row({ space: Tokens.space2 }) {
                    ForEach(TONE_MAPPING_ROW1, (mode: ToneMappingMode) => {
                      Button(toneMappingLabel(mode))
                        .type(ButtonType.Normal)
                        .layoutWeight(1)
                        .height(MENU_OPTION_HEIGHT)
                        .borderRadius(Tokens.radiusS)
                        .padding({ left: Tokens.space2, right: Tokens.space2 })
                        .fontSize(MENU_OPTION_FONT)
                        .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                        .backgroundColor(this.toneMappingMode === mode ? Tokens.accentFill : MENU_PILL_BG)
                        .fontColor(Color.White)
                        .accessibilitySelected(this.toneMappingMode === mode)
                        .stateEffect(false)
                        .attributeModifier(new TouchFeedback(this.getUIContext()))
                        .onClick(() => this.onSelectToneMapping(mode))
                    }, (mode: ToneMappingMode) => mode)
                  }.width('100%')
                  Row({ space: Tokens.space2 }) {
                    ForEach(TONE_MAPPING_ROW2, (mode: ToneMappingMode) => {
                      Button(toneMappingLabel(mode))
                        .type(ButtonType.Normal)
                        .layoutWeight(1)
                        .height(MENU_OPTION_HEIGHT)
                        .borderRadius(Tokens.radiusS)
                        .padding({ left: Tokens.space2, right: Tokens.space2 })
                        .fontSize(MENU_OPTION_FONT)
                        .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                        .backgroundColor(this.toneMappingMode === mode ? Tokens.accentFill : MENU_PILL_BG)
                        .fontColor(Color.White)
                        .accessibilitySelected(this.toneMappingMode === mode)
                        .stateEffect(false)
                        .attributeModifier(new TouchFeedback(this.getUIContext()))
                        .onClick(() => this.onSelectToneMapping(mode))
                    }, (mode: ToneMappingMode) => mode)
                    Blank().layoutWeight(1)
                  }.width('100%')
                }.width('100%')

                Column({ space: Tokens.space1 }) {
                  Text('去交错').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                  Row({ space: Tokens.space2 }) {
                    ForEach(DEINTERLACE_MODES.slice(), (mode: DeinterlaceMode) => {
                      Button(deinterlaceLabel(mode))
                        .type(ButtonType.Normal)
                        .layoutWeight(1)
                        .height(MENU_OPTION_HEIGHT)
                        .borderRadius(Tokens.radiusS)
                        .padding({ left: Tokens.space2, right: Tokens.space2 })
                        .fontSize(MENU_OPTION_FONT)
                        .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                        .backgroundColor(this.deinterlaceMode === mode ? Tokens.accentFill : MENU_PILL_BG)
                        .fontColor(Color.White)
                        .accessibilitySelected(this.deinterlaceMode === mode)
                        .stateEffect(false)
                        .attributeModifier(new TouchFeedback(this.getUIContext()))
                        .onClick(() => this.onSelectDeinterlace(mode))
                    }, (mode: DeinterlaceMode) => mode)
                  }.width('100%')
                }.width('100%')

                Row({ space: Tokens.space2 }) {
                  Text('旋转').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                  Button(`${this.videoRotate}°`)
                    .type(ButtonType.Normal)
                    .height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .constraintSize({ minWidth: 88 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(this.videoRotate !== 0 ? Tokens.accentFill : MENU_PILL_BG)
                    .fontColor(Color.White)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onRotateVideo())
                }.width('100%')

                menuDivider()
                subPageEntry('色彩调节', isDefaultMpvVideoColor(this.videoColor) ? '' : '已调',
                  () => this.onOpenSubPage('more-color'), this.getUIContext())
              }
            }
            .width('100%')
            .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%')
          .transition(subPageTransition())
        } else if (this.subPage === 'more-quality') {
          Column({ space: Tokens.space1 }) {
            menuHeader('画质', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space1 }) {
                ForEach(MEDIA_SERVER_QUALITY_PRESETS.slice(), (preset: MediaServerQualityPreset) => {
                  Row({ space: Tokens.space2 }) {
                    Text(preset.label)
                      .fontSize(Tokens.fontBody)
                      .fontColor(this.mediaServerQuality === preset.id ? Tokens.accentOnDark : MENU_TEXT)
                      .layoutWeight(1)
                    if (this.mediaServerQuality === preset.id) {
                      SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([Tokens.accentOnDark])
                    }
                  }
                  .width('100%')
                  .constraintSize({ minHeight: Tokens.touchMin })
                  .padding({ left: Tokens.space4, right: Tokens.space4 })
                  .borderRadius(Tokens.radiusM)
                  .backgroundColor(this.mediaServerQuality === preset.id ? MENU_ACTIVE_BG : Color.Transparent)
                  .accessibilitySelected(this.mediaServerQuality === preset.id)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .onClick(() => this.onSelectMediaServerQuality(preset.id))
                }, (preset: MediaServerQualityPreset) => preset.id)
              }.width('100%')
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%').padding({ bottom: Tokens.space2 })
          .transition(subPageTransition())
        } else if (this.subPage === 'more-tools') {
          Column({ space: Tokens.space1 }) {
            menuHeader('工具', true, () => this.onStepBack(), this.getUIContext())
            menuDivider()
            Scroll() {
            Column({ space: Tokens.space1 }) {
            if (this.canRepeatOne) {
              Row() {
                Text('单集循环').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.repeatOne })
                  .accessibilityText('单集循环')
                  .onChange((on: boolean) => this.onToggleRepeatOne(on))
              }.width('100%').constraintSize({ minHeight: Tokens.touchMin })
                .padding({ left: Tokens.space4, right: Tokens.space4 })
            }
            Column({ space: Tokens.space2 }) {
              Text('定时关闭').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
              Row({ space: Tokens.space2 }) {
                ForEach(SLEEP_OPTIONS_ROW1, (mins: number) => {
                  Button(sleepOptionLabel(mins))
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(this.sleepMinutes === mins ? Tokens.accentFill : MENU_PILL_BG)
                    .fontColor(Color.White)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSelectSleepMinutes(mins))
                }, (mins: number) => String(mins))
              }.width('100%')
              Row({ space: Tokens.space2 }) {
                ForEach(SLEEP_OPTIONS_ROW2, (mins: number) => {
                  Button(sleepOptionLabel(mins))
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(this.sleepMinutes === mins ? Tokens.accentFill : MENU_PILL_BG)
                    .fontColor(Color.White)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSelectSleepMinutes(mins))
                }, (mins: number) => String(mins))
                Blank().layoutWeight(1)
              }.width('100%')
            }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space1, bottom: Tokens.space2 })
            if (this.mpvToolsEnabled) {
              Column({ space: Tokens.space2 }) {
                Text('A-B 循环').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                Row({ space: Tokens.space2 }) {
                  Button('设 A')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSetAbA())
                  Button('设 B')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSetAbB())
                  Button('清除')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onClearAb())
                }.width('100%')
              }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
              Column({ space: Tokens.space2 }) {
                Text('逐帧').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                Row({ space: Tokens.space2 }) {
                  Button('上一帧')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onFrameStep(false))
                  Button('下一帧')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onFrameStep(true))
                }.width('100%')
              }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
              Column({ space: Tokens.space2 }) {
                Text('字幕').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).width('100%')
                Row({ space: Tokens.space2 }) {
                  Button('上一句')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSeekSubtitleLine(-1))
                  Button('下一句')
                    .type(ButtonType.Normal)
                    .layoutWeight(1).height(MENU_OPTION_HEIGHT)
                    .borderRadius(Tokens.radiusS)
                    .padding({ left: Tokens.space2, right: Tokens.space2 })
                    .fontSize(MENU_OPTION_FONT)
                    .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                    .backgroundColor(MENU_PILL_BG).fontColor(MENU_TEXT)
                    .stateEffect(false)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => this.onSeekSubtitleLine(1))
                }.width('100%')
              }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
              Row() {
                Text('截图含字幕').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.screenshotIncludeSubtitles })
                  .selectedColor(Tokens.accentOnDark)
                  .accessibilityText('截图含字幕')
                  .onChange((on: boolean): void => this.onToggleScreenshotIncludeSubtitles(on))
              }.width('100%').constraintSize({ minHeight: Tokens.touchMin })
                .padding({ left: Tokens.space4, right: Tokens.space4 })
              toolRow($r('sys.symbol.camera_fill'), '截图', () => this.onCaptureScreenshot(), this.getUIContext())
            }
            }.width('100%')
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%').padding({ bottom: Tokens.space2 })
          .transition(subPageTransition())
        } else {
          Column({ space: Tokens.space2 }) {
            menuHeader('更多', false, () => {}, this.getUIContext())
            menuDivider()
            Scroll() {
              Column({ space: Tokens.space1 }) {
                Column({ space: Tokens.space3 }) {
                  Column({ space: Tokens.space1 }) {
                    Row() {
                      Text('亮度').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                      Text(this.brightnessPercent === undefined ? '系统默认' : `${Math.round(this.brightnessPercent)}%`).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC)
                    }.width('100%')
                    Slider({ value: this.brightnessPercent ?? DEFAULT_CONTROL_SLIDER_PERCENT, min: 0, max: 100, step: 1 })
                      .trackColor('#3DFFFFFF')
                      .selectedColor(Tokens.accentOnDark)
                      .onChange((value: number, mode: SliderChangeMode): void => {
                        if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.Click || mode === SliderChangeMode.End) this.onSetBrightness(Math.round(value));
                      })
                  }.width('100%')

                  Column({ space: Tokens.space1 }) {
                    Row() {
                      Text('音量').fontSize(Tokens.fontBody).fontColor(MENU_TEXT).layoutWeight(1)
                      Text(this.volumePercent === undefined ? '—' : `${Math.round(this.volumePercent)}%`).fontSize(Tokens.fontCaption).fontColor(MENU_TEXT_SEC)
                    }.width('100%')
                    Slider({ value: this.volumePercent ?? DEFAULT_CONTROL_SLIDER_PERCENT, min: 0, max: this.volumeMaxPercent, step: 1 })
                      .trackColor('#3DFFFFFF')
                      .selectedColor(Tokens.accentOnDark)
                      .accessibilityText('音量')
                      .onChange((value: number, mode: SliderChangeMode): void => {
                        if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.Click || mode === SliderChangeMode.End) this.onSetVolume(Math.round(value));
                      })
                  }.width('100%')
                }
                .width('100%')
                .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space1 })

                menuDivider()
                if (this.mediaServerQuality !== undefined) {
                  subPageEntry('画质', getMediaServerQualityPreset(this.mediaServerQuality).label,
                    () => this.onOpenSubPage('more-quality'), this.getUIContext())
                }
                if (this.showCompactControls) {
                  subPageEntry('音轨', this.audioBadge, () => this.onOpenAudio(), this.getUIContext())
                  subPageEntry('播放引擎', this.engineLabel, () => this.onOpenEngine(), this.getUIContext())
                }
                if (this.boostEnabled) {
                  subPageEntry('声音', '', () => this.onOpenSubPage('more-sound'), this.getUIContext())
                }
                subPageEntry('画面', '', () => this.onOpenSubPage('more-picture'), this.getUIContext())
                subPageEntry('工具', this.sleepMinutes === SLEEP_END_OF_EPISODE ? '播完本集' : (this.sleepMinutes > 0 ? `${this.sleepMinutes} 分` : (this.repeatOne ? '循环' : '')), () => this.onOpenSubPage('more-tools'), this.getUIContext())
                if (this.showEnhanceAction) {
                  subPageEntry('画质增强', '', () => this.onOpenSubPage('more-enhance'), this.getUIContext())
                }
                if (this.showPipAction) {
                  subPageEntry('画中画', '', () => this.onStartPip(), this.getUIContext())
                }
                if (this.chapters.length > 0) {
                  subPageEntry('章节', `${this.chapters.length} 章`, () => this.onOpenSubPage('more-chapters'), this.getUIContext())
                }
                if (this.introOutro !== undefined) {
                  subPageEntry('片头片尾', '', () => this.onOpenSubPage('more-intro-outro'), this.getUIContext())
                }
                subPageEntry('播放信息与色域', this.colorTag.length > 0 ? this.colorTag : this.infoLine,
                  () => this.onOpenSubPage('more-info'), this.getUIContext())
              }.width('100%')
            }
            .width('100%')
            .constraintSize(this.inSheet ? {} : { maxHeight: menuBodyMaxHeight(MENU_LIST_MAX_HEIGHT_VP, this.viewportHeightVp) })
            .scrollBar(BarState.Auto)
          }
          .width('100%')
          .padding({ bottom: Tokens.space2 })
          .transition(this.hasNavigated ? rootMenuTransition() : TransitionEffect.IDENTITY)
        }
    }
  }
}
