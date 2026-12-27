import { Tokens } from '../theme/Tokens';

// Page-coloured gradients over the top and bottom screen edges, so content scrolling under the system bars fades out.
@Component
export struct EdgeFades {
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @Prop showTop: boolean = true; // false where the folder view draws its own fade beneath its header capsules
  @Prop showBottom: boolean = true; // false where something else owns the bottom edge

  build() {
    Column() {
      if (this.showTop) {
        Column().width('100%').height(this.topInset + Tokens.space6)
          .linearGradient({ direction: GradientDirection.Bottom, colors: [[Tokens.bg, 0.0], [Tokens.bgClear, 1.0]] }).hitTestBehavior(HitTestMode.Transparent)
      }
      Blank().hitTestBehavior(HitTestMode.Transparent)
      if (this.showBottom) {
        Column().width('100%').height((this.bottomInset + Tokens.fadeEdge) / 2)
          .linearGradient({ direction: GradientDirection.Top, colors: [[Tokens.bg, 0.0], [Tokens.bgClear, 1.0]] }).hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
