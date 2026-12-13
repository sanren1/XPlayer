import { LengthMetrics } from '@kit.ArkUI';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';
import { GlassSurface, ImmersivePressSurface } from './GlassSurface';

// Panel for @CustomDialog bodies (open the controller with customStyle: true): title row with close, content, optional primary pill.
@Component
export struct SheetDialog {
  @Prop title: string = '';
  @Prop actionHint: string = '';
  @Prop secondaryLabel: string = '';
  onSecondary: () => void = () => {};
  @Prop primaryLabel: string = '';
  @Prop primaryTone: 'accent' | 'danger' = 'accent';
  @Prop primaryEnabled: boolean = true;
  @Prop panelMotion: boolean = false;
  onPrimary: () => void = () => {};
  onClose: () => void = () => {};

  @Builder
  private emptyContent() {
  }

  @BuilderParam content: () => void = this.emptyContent;

  build() {
    Column() {
      GlassSurface({ radius: Tokens.radiusL, dialogPanel: true }) {
        Flex({ direction: FlexDirection.Column, space: { main: LengthMetrics.vp(Tokens.space3) } }) {
          Row({ space: Tokens.space2 }) {
            Text(this.title)
              .fontSize(Tokens.fontHeadline)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.text)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            ImmersivePressSurface({
              bgColor: Tokens.accentSoft,
              radius: Tokens.touchMin / 2,
              fixedWidth: Tokens.touchMin,
              fixedHeight: Tokens.touchMin,
              a11yLabel: '关闭',
              onTap: (): void => this.onClose()
            }) {
              SymbolGlyph($r('sys.symbol.xmark_circle_fill')).fontSize(18).fontColor([Tokens.text])
            }
          }.width('100%').constraintSize({ minHeight: Tokens.touchMin }).padding({ left: Tokens.space2 }).flexShrink(0)
          Scroll() {
            Column() {
              this.content()
            }.width('100%')
          }.width('100%').scrollBar(BarState.Auto).flexShrink(1)
          if (this.primaryLabel.length > 0) {
            if (this.actionHint.length > 0) {
              Text(this.actionHint).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).padding({ left: Tokens.space2 }).flexShrink(0)
            }
            Row({ space: Tokens.space2 }) {
              if (this.secondaryLabel.length > 0) {
                Button(this.secondaryLabel).layoutWeight(1).height(Tokens.touchMin).fontSize(Tokens.fontBody)
                  .backgroundColor(Tokens.accentSoft).fontColor(Tokens.accent)
                  .enabled(this.primaryEnabled).onClick((): void => this.onSecondary())
              }
              Row() {
                ImmersivePressSurface({
                  bgColor: this.primaryTone === 'danger' ? Tokens.dangerFill : Tokens.accentFill,
                  radius: Tokens.touchMin / 2,
                  fillWidth: true,
                  fixedHeight: Tokens.touchMin,
                  isEnabled: this.primaryEnabled,
                  a11yLabel: this.primaryLabel,
                  onTap: (): void => this.onPrimary()
                }) {
                  Text(this.primaryLabel)
                    .fontSize(Tokens.fontBody)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Color.White)
                }
              }.layoutWeight(1)
            }.width('100%').flexShrink(0)
          }
        }.padding(Tokens.space4).width('100%').height('auto')
      }
    }
    .width('92%')
    .constraintSize({ maxWidth: 460, maxHeight: '80%' })
    .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
      .combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }).animation({
        curve: this.panelMotion ? Motion.springPanel : Motion.springQuick
      })))
  }
}
