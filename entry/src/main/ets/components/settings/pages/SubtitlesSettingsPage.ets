import { common } from '@kit.AbilityKit';
import { LengthMetrics, promptAction } from '@kit.ArkUI';
import { fileIo } from '@kit.CoreFileKit';
import { Tokens } from '../../../theme/Tokens';
import { OnlineSubtitleService } from '../../../media/OnlineSubtitleService';
import { formatCacheSize } from '../../../media/TmdbModel';
import { getSubtitleFontsDir, ImportedSubtitleFont, listImportedSubtitleFonts } from '../../../player/SubtitleFontFiles';
import { TouchFeedback } from '../../TouchFeedback';
import { immersiveMenuMaterial } from '../../GlassSurface';
import {
  ListRow,
  mpvEngineNotice,
  mpvEngineNoticeContent,
  SelectRow,
  SettingsChoice,
  SliderRow,
  SwitchRow,
  settingsGroupHeader
} from '../rows/NativeSettingsRows';
import {
  MaterialLevelOption,
  SUBTITLE_FONT_SIZE_MIN,
  SUBTITLE_FONT_SIZE_MAX,
  SUBTITLE_FONT_SIZE_STEP,
  SUBTITLE_COLORS,
  SUBTITLE_BORDER_COLORS,
  SUBTITLE_LANGUAGES
} from '../../../data/PreferencesModel';
import { ColorRow } from '../../ColorRow';

const SUB_COLOR_OPTIONS: string[] = SUBTITLE_COLORS.slice();
const SUB_BORDER_COLOR_OPTIONS: string[] = SUBTITLE_BORDER_COLORS.slice();
const SUB_LANG_LABELS: string[] = ['不自动选', '简中', '繁中', '英语', '日语', '关闭字幕'];
const SUB_FALLBACK_LABELS: string[] = ['不设置', '简中', '繁中', '英语', '日语', '关闭字幕'];
const SUB_CODEPAGE_LABELS: string[] = ['自动', 'UTF-8', 'GB18030', 'Big5', 'Shift-JIS'];
const SUBTITLES_OFF: number = SUBTITLE_LANGUAGES.indexOf('off');

@Component
export struct SubtitlesSettingsPage {
  @Prop isAvPlayer: boolean = false;
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  @Link autoLoadSubtitles: boolean;
  @Link subCodepageIndex: number;
  @Link subFontSize: number;
  @Link subBold: boolean;
  @Link subAssOverride: boolean;
  @Link subColor: string;
  @Link subBorderSize: number;
  @Link subBorderColor: string;
  @Link subShadowOffset: number;
  @Link @Watch('onFontChanged') subFontName: string;
  @Link @Watch('onFontChanged') subCustomFontFile: string;
  @Link subLang0: number;
  @Link subLang1: number;
  @Link subLang2: number;
  @Prop subsection: string = '';
  @State private previewFontFamily: string = '';
  @State private importedFonts: Array<ImportedSubtitleFont> = [];
  @State private fontMenuOpen: boolean = false;
  @State private onlineSubCacheText: string = '';
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  private previewFontSeq: number = 0;
  private importedFontsSeq: number = 0;
  private onlineSubCacheSeq: number = 0;
  private touchFeedback: TouchFeedback | undefined = undefined;
  onChoice: (choice: SettingsChoice) => void = () => {};
  onSection: (section: string) => void = () => {};
  onPickFont: () => void = () => {};
  onSelectFont: (fileName: string, familyName: string) => void = () => {};
  confirmResetStyle: () => void = () => {};
  onSwitchToMpv: () => void = () => {};

  aboutToAppear(): void {
    this.touchFeedback = new TouchFeedback(this.getUIContext());
    this.refreshPreviewFont();
    void this.refreshImportedFonts();
    void this.refreshOnlineSubCacheSize();
  }

  private async refreshOnlineSubCacheSize(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const seq: number = ++this.onlineSubCacheSeq;
    const bytes: number = await OnlineSubtitleService.cacheUsageBytes((host as common.UIAbilityContext).cacheDir);
    if (seq === this.onlineSubCacheSeq) {
      this.onlineSubCacheText = formatCacheSize(bytes);
    }
  }

  private async clearOnlineSubtitleCache(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    await OnlineSubtitleService.clearCache((host as common.UIAbilityContext).cacheDir);
    void this.refreshOnlineSubCacheSize();
    promptAction.showToast({ message: '已清除在线字幕缓存' });
  }

  private ensureTouchFeedback(): TouchFeedback {
    if (this.touchFeedback === undefined) {
      this.touchFeedback = new TouchFeedback(this.getUIContext());
    }
    return this.touchFeedback;
  }

  private onFontChanged(): void {
    this.refreshPreviewFont();
    void this.refreshImportedFonts();
  }

  private async refreshImportedFonts(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const seq: number = ++this.importedFontsSeq;
    const fonts: Array<ImportedSubtitleFont> = await listImportedSubtitleFonts((host as common.UIAbilityContext).filesDir);
    if (seq === this.importedFontsSeq) {
      this.importedFonts = fonts;
    }
  }

  private refreshPreviewFont(): void {
    const fileName: string = this.subCustomFontFile;
    if (fileName.length === 0 || fileName.indexOf('/') >= 0 || fileName.indexOf('\\') >= 0 ||
      fileName === '.' || fileName === '..') {
      this.previewFontFamily = '';
      return;
    }
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const fontsDir: string = getSubtitleFontsDir((host as common.UIAbilityContext).filesDir);
    if (fontsDir.length === 0) {
      this.previewFontFamily = '';
      return;
    }
    const fullPath: string = `${fontsDir}/${fileName}`;
    try {
      if (!fullPath.startsWith('/') || !fileIo.accessSync(fullPath)) {
        this.previewFontFamily = '';
        return;
      }
      const dynamicName: string = `XPlayerSubPreview_${++this.previewFontSeq}`;
      this.getUIContext().getFont().registerFont({
        familyName: dynamicName,
        familySrc: 'file://' + fullPath
      });
      this.previewFontFamily = dynamicName;
    } catch (_) {
      this.previewFontFamily = '';
    }
  }

  private subtitlePrioritySummary(): string {
    if (this.subLang0 === SUBTITLES_OFF) return SUB_LANG_LABELS[SUBTITLES_OFF];
    const levels: number[] = this.subLang1 === SUBTITLES_OFF
      ? [this.subLang0, this.subLang1] : [this.subLang0, this.subLang1, this.subLang2];
    const picked: Array<string> = levels
      .filter((i: number, index: number, all: number[]): boolean => i > 0 && all.indexOf(i) === index)
      .map((i: number): string => SUB_LANG_LABELS[i] ?? '');
    return picked.length > 0 ? picked.join(' > ') : '不自动选';
  }

  private styleSummary(): string {
    const sizeText: string = `${this.subFontSize} pt${this.subBold ? ' · 粗体' : ''}`;
    return this.subFontName.length > 0 ? `${this.subFontName} · ${sizeText}` : sizeText;
  }

  private fontSummary(): string {
    return this.subFontName.length > 0 ? this.subFontName : '系统默认';
  }

  @Builder
  private subtitlePreview() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#1B2335', 0], ['#0F1521', 0.6], ['#0A0D14', 1]]
        })
      Text('字幕样式预览')
        .fontSize(Tokens.fontCaption)
        .fontColor('#88FFFFFF')
        .position({ left: Tokens.space3, top: Tokens.space2 })
      Column({ space: 2 }) {
        this.previewSubtitleLine('中文字幕效果预览')
        this.previewSubtitleLine('Subtitle Style Preview')
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4, bottom: Tokens.space4 })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height(136)
    .borderRadius(Tokens.radiusL)
    .clip(true)
  }

  private previewShadows(): Array<ShadowOptions> {
    const out: Array<ShadowOptions> = [];
    if (this.subBorderSize > 0) {
      const r: number = this.subBorderSize * 1.4;
      const d: number = this.subBorderSize * 0.6;
      out.push({ radius: r, color: this.subBorderColor, offsetX: -d, offsetY: 0 });
      out.push({ radius: r, color: this.subBorderColor, offsetX: d, offsetY: 0 });
      out.push({ radius: r, color: this.subBorderColor, offsetX: 0, offsetY: -d });
      out.push({ radius: r, color: this.subBorderColor, offsetX: 0, offsetY: d });
    }
    if (this.subShadowOffset > 0) {
      out.push({ radius: this.subShadowOffset * 2, color: '#CC000000', offsetX: this.subShadowOffset, offsetY: this.subShadowOffset });
    }
    return out;
  }

  @Builder
  private previewSubtitleLine(text: string) {
    Text(text)
      .fontSize(Math.max(12, Math.round(this.subFontSize * 0.42)))
      .fontWeight(this.subBold ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.subColor)
      .fontFamily(this.previewFontFamily.length > 0 ? this.previewFontFamily : 'HarmonyOS Sans')
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .textShadow(this.previewShadows())
  }

  @Builder
  private fontPickerMenu() {
    Menu() {
      MenuItemGroup() {
        MenuItem({ content: '系统默认' })
          .selected(this.subCustomFontFile.length === 0)
          .selectIcon(true)
          .onClick((): void => {
            this.fontMenuOpen = false;
            this.onSelectFont('', '');
          })
        ForEach(this.importedFonts, (item: ImportedSubtitleFont) => {
          MenuItem({ content: item.familyName })
            .selected(item.fileName === this.subCustomFontFile)
            .selectIcon(true)
            .onClick((): void => {
              this.fontMenuOpen = false;
              this.onSelectFont(item.fileName, item.familyName);
            })
        }, (item: ImportedSubtitleFont): string => item.fileName)
      }
      MenuItemGroup() {
        MenuItem({ content: '导入新字体…' })
          .contentFontColor(Tokens.accent)
          .onClick((): void => {
            this.fontMenuOpen = false;
            this.onPickFont();
          })
      }
    }
  }

  @Builder
  private fontPickerRow() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        Text('字幕字体')
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.text)
          .layoutWeight(1)
        Row({ space: 6 }) {
          Text(this.fontSummary())
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(14)
            .fontColor([Tokens.textSecondary])
        }
        .alignItems(VerticalAlign.Center)
        .constraintSize({ maxWidth: '50%' })
        .bindMenu(this.fontMenuOpen, this.fontPickerMenu, {
          placement: Placement.BottomRight,
          systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
          onDisappear: (): void => { this.fontMenuOpen = false; }
        })
      }
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    }
    .attributeModifier(this.ensureTouchFeedback())
    .width('100%').height('auto').padding(0)
    .backgroundColor(Color.Transparent)
    .opacity(this.isAvPlayer ? 0.45 : 1)
    .accessibilityText('字幕字体 ' + this.fontSummary())
    .enabled(!this.isAvPlayer)
    .onClick((): void => {
      void this.refreshImportedFonts();
      this.fontMenuOpen = true;
    })
  }

  @Builder
  private stylePage() {
    Column({ space: 0 }) {
      if (this.isAvPlayer) {
        Column() {
          mpvEngineNoticeContent(this.getUIContext(), () => this.onSwitchToMpv())
        }.width('100%').padding({ left: 16, right: 16 })
      }
      Column() {
        this.subtitlePreview()
      }.width('100%').padding({ top: 8, bottom: 8, left: 16, right: 16 })
      .opacity(this.isAvPlayer ? 0.45 : 1)
      List({ space: 0 }) {
        settingsGroupHeader('字幕样式（MPV）')
        ListItemGroup() {
          ListItem() { SwitchRow({ title: '覆盖字幕样式', on: this.subAssOverride, isEnabled: !this.isAvPlayer }) }
          ListItem() { this.fontPickerRow() }
          ListItem() { SliderRow({ title: '字体大小', unit: 'pt', value: this.subFontSize, min: SUBTITLE_FONT_SIZE_MIN, max: SUBTITLE_FONT_SIZE_MAX, step: SUBTITLE_FONT_SIZE_STEP, isEnabled: !this.isAvPlayer }) }
          ListItem() { SwitchRow({ title: '粗体显示', on: this.subBold, isEnabled: !this.isAvPlayer }) }
          ListItem() { ColorRow({ title: '字体颜色', colors: SUB_COLOR_OPTIONS, selectedColor: this.subColor }) }
            .opacity(this.isAvPlayer ? 0.45 : 1).enabled(!this.isAvPlayer)
          ListItem() { SliderRow({ title: '描边粗细', unit: 'px', value: this.subBorderSize, min: 0, max: 6, step: 1, isEnabled: !this.isAvPlayer }) }
          ListItem() { ColorRow({ title: '描边颜色', colors: SUB_BORDER_COLOR_OPTIONS, selectedColor: this.subBorderColor }) }
            .opacity(this.isAvPlayer ? 0.45 : 1).enabled(!this.isAvPlayer)
          ListItem() { SliderRow({ title: '阴影深度', unit: 'px', value: this.subShadowOffset, min: 0, max: 6, step: 1, isEnabled: !this.isAvPlayer }) }
          ListItem() { ListRow({ title: '恢复默认样式', action: true, isEnabled: !this.isAvPlayer, onTap: (): void => this.confirmResetStyle() }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      }.width('100%').layoutWeight(1).padding({ left: 16, right: 16 }).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
    }.width('100%').height('100%').padding({ top: this.topClearance })
  }

  @Builder
  private subtitleSettings() {
    List({ space: 0 }) {
      if (this.isAvPlayer) {
        mpvEngineNotice(this.getUIContext(), () => this.onSwitchToMpv())
      }
      if (this.subsection === 'subtitles') {
        settingsGroupHeader('首选字幕（MPV）')
        ListItemGroup() {
          ListItem() { SelectRow({ title: '第一优先', options: SUB_LANG_LABELS, selectedIndex: this.subLang0, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          if (this.subLang0 !== SUBTITLES_OFF) {
            ListItem() { SelectRow({ title: '第二优先', options: SUB_FALLBACK_LABELS, selectedIndex: this.subLang1, isEnabled: !this.isAvPlayer && this.subLang0 > 0,
              excludedIndices: [this.subLang0].filter((index: number): boolean => index > 0), onChoice: this.onChoice }) }
            if (this.subLang1 !== SUBTITLES_OFF) {
              ListItem() { SelectRow({ title: '第三优先', options: SUB_FALLBACK_LABELS, selectedIndex: this.subLang2, isEnabled: !this.isAvPlayer && this.subLang0 > 0,
                excludedIndices: [this.subLang0, this.subLang1].filter((index: number): boolean => index > 0), onChoice: this.onChoice }) }
            }
          }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      } else {
        settingsGroupHeader('语言与加载（MPV）')
        ListItemGroup() {
          ListItem() { ListRow({ title: '首选字幕', trailing: this.subtitlePrioritySummary(), chevron: true, isEnabled: !this.isAvPlayer, onTap: (): void => this.onSection('subtitles') }) }
          ListItem() { SwitchRow({ title: '自动加载外挂字幕', on: this.autoLoadSubtitles, isEnabled: !this.isAvPlayer }) }
          ListItem() { SelectRow({ title: '字幕编码', options: SUB_CODEPAGE_LABELS, selectedIndex: this.subCodepageIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)

        settingsGroupHeader('外观（MPV）')
        ListItemGroup() {
          ListItem() { ListRow({ title: '字幕样式', trailing: this.styleSummary(), chevron: true, isEnabled: !this.isAvPlayer, onTap: (): void => this.onSection('subtitle-style') }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)

        settingsGroupHeader('缓存')
        ListItemGroup() {
          ListItem() {
            ListRow({
              title: '清除在线字幕缓存',
              trailing: this.onlineSubCacheText,
              action: true,
              onTap: (): void => { void this.clearOnlineSubtitleCache(); }
            })
          }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentStartOffset(this.topClearance).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }

  build() {
    if (this.subsection === 'subtitle-style') {
      this.stylePage()
    } else {
      this.subtitleSettings()
    }
  }
}
