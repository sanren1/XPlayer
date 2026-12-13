import { fileUri } from '@kit.CoreFileKit';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { FormatBadge } from '../FormatBadge';
import { tileA11y } from '../../data/HomePageModel';

@Component
export struct VideoTile {
  @Prop title: string = '';
  @Prop durationText: string | undefined = undefined;
  @Prop progress: number | undefined = undefined;
  @Prop showProgressBar: boolean = false;
  @Prop completed: boolean = false;
  @Prop subtitle: string = '';
  @Prop badge: string = '';
  @Prop audioBadge: string = '';
  @Prop thumbPath: string | undefined = undefined;
  @Prop opening: boolean = false;
  @State private tapping: boolean = false;
  onTap: () => void = () => {};

  build() {
    Column({ space: Tokens.space2 }) {
      Stack({ alignContent: Alignment.BottomStart }) {
        if (this.thumbPath !== undefined) {
          // A cleaned-up cache file just renders blank; Image never throws on a missing file.
          Image(fileUri.getUriFromPath(this.thumbPath)).sourceSize({ width: 640, height: 360 })
            .draggable(false)
            .interpolation(ImageInterpolation.High)
            .width('100%').height('100%').objectFit(ImageFit.Cover)
        } else {
          Column() {
            SymbolGlyph($r('sys.symbol.video_fill')).fontSize(32).fontColor([Tokens.textSecondary])
          }.width('100%').height('100%').justifyContent(FlexAlign.Center)
        }
        Row({ space: Tokens.space1 }) {
          // Stacked so several badges never push the duration out of the thumbnail.
          Column({ space: Tokens.space1 }) {
            if (this.badge !== '') {
              FormatBadge({ tag: this.badge })
            }
            if (this.audioBadge !== '') {
              FormatBadge({ tag: this.audioBadge })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .flexShrink(1)
          Blank()
          if (this.durationText !== undefined && this.durationText !== '') {
            Text(this.durationText)
              .fontSize(Tokens.fontCaption)
              .fontColor(Color.White)
              .flexShrink(0)
              .padding({ left: Tokens.space2, right: Tokens.space2, top: Tokens.space1, bottom: Tokens.space1 })
              .backgroundColor(Tokens.scrim)
              .borderRadius(Tokens.radiusS)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)
        .padding(Tokens.space2)
        .hitTestBehavior(HitTestMode.None)
        if (this.showProgressBar && this.completed) {
          SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(20).fontColor([Tokens.accent])
            .position({ left: Tokens.space2, top: Tokens.space2 }).hitTestBehavior(HitTestMode.None)
        } else if (this.showProgressBar && (this.progress ?? 0) > 0) {
          Stack({ alignContent: Alignment.Start }) {
            Row().width(Math.min(1, this.progress ?? 0) * 100 + '%').height('100%').backgroundColor(Tokens.accent)
          }.width('100%').height(3).backgroundColor('#66000000').hitTestBehavior(HitTestMode.None)
        }
        if (this.opening) {
          Stack({ alignContent: Alignment.Center }) {
            LoadingProgress().width(26).height(26).color(Color.White).accessibilityText('正在打开')
          }
          .width('100%').height('100%').backgroundColor(Tokens.scrim)
          .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .aspectRatio(16 / 9)
      .backgroundColor(Tokens.surface)
      .borderRadius(Tokens.radiusM)
      .clip(true)
      .draggable(false)
      .accessibilityText(tileA11y(this.title, this.durationText, this.progress, this.completed))

      Column({ space: Tokens.space2 }) {
        Text(this.title)
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.text)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.subtitle).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%').height(Tokens.fontCaption + 4)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .draggable(false)
    .scale({ x: this.tapping ? 0.97 : 1, y: this.tapping ? 0.97 : 1 })
    .animation({ curve: Motion.springQuick })
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) this.tapping = true;
      else if (e.type === TouchType.Up || e.type === TouchType.Cancel) this.tapping = false;
    })
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => this.onTap())
  }
}
