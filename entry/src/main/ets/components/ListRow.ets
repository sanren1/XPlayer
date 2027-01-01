import { fileUri } from '@kit.CoreFileKit';
import { FormatBadge } from './FormatBadge';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';
import { serverReachabilityLabel } from '../media/ServerStatusModel';
import type { ServerReachability } from '../media/ServerStatusModel';

const ROW_INSETS: Padding = { left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 };

@Component
export struct ListRow {
  @Prop symbol?: Resource;
  @Prop title: string = '';
  @Prop detail?: string;
  @Prop trailing?: string;
  @Prop status?: ServerReachability;
  @Prop thumbPath?: string;
  @Prop thumbWidth: number = 48;
  @Prop progress: number = 0;
  @Prop badge: string = '';
  @Prop selected: boolean = false;
  @Prop selecting: boolean = false;
  @Prop checked: boolean = false;
  @Prop inset: boolean = true;
  @BuilderParam label: () => void = this.defaultLabel;
  @State private tapping: boolean = false;
  @State private hovered: boolean = false;
  onTap: () => void = () => {};

  @Builder
  private defaultLabel() {
    Text(this.title)
      .fontSize(Tokens.fontTitle)
      .fontColor(this.selected ? Tokens.accent : Tokens.text)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
    if (this.detail !== undefined || this.badge !== '') {
      Row({ space: Tokens.space2 }) {
        if (this.badge !== '') FormatBadge({ tag: this.badge, onLight: true })
        Text(this.detail ?? '')
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }.width('100%')
    }
  }

  build() {
    Row({ space: Tokens.space3 }) {
      if (this.thumbPath !== undefined) {
        Stack({ alignContent: Alignment.BottomStart }) {
          Image(fileUri.getUriFromPath(this.thumbPath))
            .sourceSize({ width: this.thumbWidth * 2, height: Math.round(this.thumbWidth * 1.16) })
            .width('100%').height('100%').objectFit(ImageFit.Cover)
          if (this.progress > 0) Row().width(Math.min(1, this.progress) * 100 + '%').height(2).backgroundColor(Tokens.accent)
        }.width(this.thumbWidth).height(Math.round(this.thumbWidth * 0.58)).borderRadius(Tokens.radiusS).clip(true)
      } else if (this.symbol !== undefined) {
        SymbolGlyph(this.symbol)
          .fontSize(20)
          .fontColor([this.selected ? Tokens.accent : Tokens.textSecondary])
      }
      Column({ space: 2 }) {
        this.label()
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.status === 'online' || this.status === 'offline' || this.status === 'checking') {
        Row()
          .width(7)
          .height(7)
          .borderRadius(3.5)
          .backgroundColor(this.status === 'online' ? '#22C55E' : (this.status === 'offline' ? Tokens.danger : Tokens.textSecondary))
          .opacity(this.status === 'checking' ? 0.45 : 1)
          .accessibilityText(serverReachabilityLabel(this.status))
      }
      if (this.trailing !== undefined) {
        Text(this.trailing)
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '40%' })
      }
      if (this.selecting || this.checked) {
        SymbolGlyph(this.checked ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
          .accessibilityText(this.checked ? '已选择' : '未选择')
          .fontSize(20)
          .fontColor([Tokens.accent])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: Tokens.touchMin })
    .padding(this.inset ? ROW_INSETS : 0)
    .borderRadius(Tokens.radiusM)
    .backgroundColor(this.selected ? Tokens.accentSoft : (this.hovered ? Tokens.separator : Color.Transparent))
    .animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
    .scale({ x: this.tapping ? 0.97 : 1, y: this.tapping ? 0.97 : 1 })
    .animation({ curve: Motion.springQuick })
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) this.tapping = true;
      else if (e.type === TouchType.Up || e.type === TouchType.Cancel) this.tapping = false;
    })
    .focusable(true)
    .onClick(() => this.onTap())
  }
}
