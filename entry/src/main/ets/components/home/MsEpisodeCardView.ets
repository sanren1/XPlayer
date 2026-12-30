import { fileUri } from '@kit.CoreFileKit';
import type { MaterialLevelOption } from '../../data/PreferencesModel';
import { Tokens } from '../../theme/Tokens';
import { immersiveMenuMaterial } from '../GlassSurface';
import { TouchFeedback } from '../TouchFeedback';

const DETAIL_TEXT: ResourceColor = '#F3F6FA';
const DETAIL_TEXT_SECONDARY: ResourceColor = '#C2CBD6';
const DETAIL_SURFACE: ResourceColor = '#141B25';
const DETAIL_PROGRESS_TRACK: ResourceColor = '#4DFFFFFF';
const EPISODE_CARD_WIDTH: number = 220;

@Component
export struct MsEpisodeCardView {
  @Prop epId: string = '';
  @Prop epName: string = '';
  @Prop episodeCode: string = '';
  @Prop durationText: string = '';
  @Prop played: boolean = false;
  @Prop progressRatio: number = 0;
  @Prop thumbPath: string = '';
  @Prop selectMode: boolean = false;
  @Prop selected: boolean = false;
  @Prop isLocated: boolean = false;
  @Prop isOpening: boolean = false;
  @Prop immersiveMaterialEnabled: boolean = true;
  @Prop materialLevel: MaterialLevelOption = 'adaptive';
  @State private pressed: boolean = false;
  private touchFeedback?: TouchFeedback;
  onAreaReady: () => void = () => {};
  onTap: () => void = () => {};
  @Builder private emptyMenu() {}
  @BuilderParam menuBuilder: () => void = this.emptyMenu;

  aboutToAppear(): void {
    this.touchFeedback = new TouchFeedback(this.getUIContext());
  }

  build() {
    Column({ space: Tokens.space2 }) {
      Stack({ alignContent: Alignment.BottomStart }) {
        if (this.thumbPath.length > 0) {
          Image(fileUri.getUriFromPath(this.thumbPath))
            .sourceSize({ width: 440, height: 248 })
            .draggable(false)
            .interpolation(ImageInterpolation.High)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        } else {
          Column() {
            SymbolGlyph($r('sys.symbol.video_fill'))
              .fontSize(28)
              .fontColor([DETAIL_TEXT_SECONDARY])
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }

        if (this.selectMode) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(this.selected ? '#4D2563EB' : '#26000000')
          Row() {
            SymbolGlyph(this.selected
              ? $r('sys.symbol.checkmark_circle_fill')
              : $r('sys.symbol.circle'))
              .fontSize(24)
              .fontColor([this.selected ? Tokens.accentOnDark : '#CCFFFFFF'])
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.End)
          .alignItems(VerticalAlign.Top)
          .padding(Tokens.space2)
        } else if (this.played) {
          Row() {
            SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
              .fontSize(22)
              .fontColor([Tokens.accentOnDark])
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Start)
          .alignItems(VerticalAlign.Top)
          .padding(Tokens.space2)
          .hitTestBehavior(HitTestMode.None)
        } else if (this.progressRatio > 0) {
          Stack({ alignContent: Alignment.Start }) {
            Row().width('100%').height(3).backgroundColor(DETAIL_PROGRESS_TRACK)
            Row()
              .width(`${Math.round(this.progressRatio * 100)}%`)
              .height(3)
              .backgroundColor(Tokens.accentOnDark)
          }
          .width('100%')
          .height(3)
          .hitTestBehavior(HitTestMode.None)
        }

        if (!this.selectMode && this.durationText.length > 0) {
          Row() {
            Text(this.durationText)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor('#AA000000')
          }
          .width('100%')
          .justifyContent(FlexAlign.End)
          .padding({ right: Tokens.space2, bottom: this.progressRatio > 0 ? 7 : Tokens.space2 })
          .hitTestBehavior(HitTestMode.None)
        }

        if (!this.selectMode) {
          Stack({ alignContent: Alignment.Center }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.dot_grid_1x2')).fontSize(15).fontColor([Color.White])
            }
            .width(30).height(30).borderRadius(15)
            .backgroundColor('#80000000')
          }
          .width(Tokens.touchMin).height(Tokens.touchMin)
          .position({ right: 0, top: 0 })
          .accessibilityText('更多操作')
          .attributeModifier(this.touchFeedback)
          .bindMenu(this.menuBuilder, { systemMaterial: immersiveMenuMaterial(this.immersiveMaterialEnabled, this.materialLevel) })
        }
      }
      .width(EPISODE_CARD_WIDTH)
      .aspectRatio(16 / 9)
      .backgroundColor(DETAIL_SURFACE)
      .borderRadius(Tokens.radiusM)
      .clip(true)

      Text(this.episodeCode)
        .fontSize(Tokens.fontCaption)
        .fontWeight(FontWeight.Medium)
        .fontColor(DETAIL_TEXT_SECONDARY)
        .maxLines(1)
        .width(EPISODE_CARD_WIDTH)

      Text(this.epName)
        .fontSize(Tokens.fontBody)
        .fontColor(this.isLocated ? Tokens.accentOnDark : DETAIL_TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(EPISODE_CARD_WIDTH)
    }
    .width(EPISODE_CARD_WIDTH)
    .alignItems(HorizontalAlign.Start)
    .onAreaChange((): void => { this.onAreaReady(); })
    .opacity(this.isOpening ? 0.55 : 1)
    .scale({ x: this.pressed ? 0.96 : 1, y: this.pressed ? 0.96 : 1 })
    .animation({ duration: 120, curve: Curve.EaseOut })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) this.pressed = true;
      else if (event.type === TouchType.Up || event.type === TouchType.Cancel) this.pressed = false;
    })
    .onClick((): void => { this.onTap(); })
  }
}
