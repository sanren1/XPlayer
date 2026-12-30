import { TouchFeedback } from './TouchFeedback';
import { LengthMetrics } from '@kit.ArkUI';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';
import { DialogCloseButton, GlassSurface } from './GlassSurface';

export function dialogTransition(panel: boolean, compact: boolean = false): TransitionEffect {
  const enter: TransitionEffect = compact ? TransitionEffect.move(TransitionEdge.BOTTOM) :
    TransitionEffect.scale({ x: 0.96, y: 0.96 });
  const exit: TransitionEffect = compact ? TransitionEffect.translate({ y: 24 }) :
    TransitionEffect.scale({ x: 0.98, y: 0.98 });
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
      .combine(enter.animation({ curve: panel ? Motion.springPanel : Motion.springQuick })),
    TransitionEffect.OPACITY.combine(exit).animation({ duration: Motion.fadeFast, curve: Curve.EaseIn })
  );
}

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
  @Prop compact: boolean = false;
  @Prop maxPanelWidth: number = 460;
  onPrimary: () => void = () => {};
  onClose: () => void = () => {};
  private touchFeedback?: TouchFeedback;

  aboutToAppear(): void {
    this.touchFeedback = new TouchFeedback(this.getUIContext());
  }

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
            DialogCloseButton({ onClose: (): void => this.onClose() })
          }
          .width('100%')
          .constraintSize({ minHeight: Tokens.touchMin })
          .padding({ left: Tokens.space2 })
          .flexShrink(0)
          Scroll() {
            Column() {
              this.content()
            }.width('100%')
          }.width('100%').scrollBar(BarState.Auto).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) }).flexShrink(1)
          if (this.primaryLabel.length > 0) {
            if (this.actionHint.length > 0) {
              Text(this.actionHint).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).padding({ left: Tokens.space2 }).flexShrink(0)
            }
            Row({ space: Tokens.space2 }) {
              if (this.secondaryLabel.length > 0) {
                Button(this.secondaryLabel).layoutWeight(1).height(Tokens.touchMin).fontSize(Tokens.fontBody)
                  .attributeModifier(this.touchFeedback)
                  .backgroundColor(Tokens.accentSoft).fontColor(Tokens.accent)
                  .enabled(this.primaryEnabled).onClick((): void => this.onSecondary())
              }
              Button(this.primaryLabel).layoutWeight(1).height(Tokens.touchMin).fontSize(Tokens.fontBody)
                .attributeModifier(this.touchFeedback)
                .fontWeight(FontWeight.Medium).fontColor(Color.White)
                .backgroundColor(this.primaryTone === 'danger' ? Tokens.dangerFill : Tokens.accentFill)
                .enabled(this.primaryEnabled).onClick((): void => this.onPrimary())
            }.width('100%').flexShrink(0)
          }
        }.padding(Tokens.space4).width('100%').height('auto')
      }
    }
    .width('92%')
    .constraintSize({ maxWidth: this.maxPanelWidth, maxHeight: '80%' })
    .transition(dialogTransition(this.panelMotion, this.compact))
  }
}
