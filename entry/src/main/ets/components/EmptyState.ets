import { Tokens } from '../theme/Tokens';
import { ImmersivePressSurface } from './GlassSurface';

@Component
export struct EmptyState {
  @Prop symbol: Resource = $r('sys.symbol.circle');
  @Prop title: string = '';
  @Prop actionLabel: string = '';
  @Prop secondaryLabel?: string;
  onAction: () => void = () => {};
  onSecondary: () => void = () => {};

  build() {
    Column({ space: Tokens.space4 }) {
      SymbolGlyph(this.symbol).fontSize(48).fontColor([Tokens.textSecondary])
      Text(this.title)
        .fontSize(Tokens.fontTitle)
        .fontColor(Tokens.text)
        .textAlign(TextAlign.Center)
      if (this.actionLabel !== '') {
        ImmersivePressSurface({
          bgColor: Tokens.accentSoft,
          radius: Tokens.touchMin / 2,
          a11yLabel: this.actionLabel,
          onTap: (): void => this.onAction()
        }) {
          Text(this.actionLabel)
            .fontSize(Tokens.fontBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.accent)
            .padding({ left: Tokens.space5, right: Tokens.space5 })
        }
      }
      if (this.secondaryLabel !== undefined) {
        ImmersivePressSurface({
          bgColor: Color.Transparent,
          radius: Tokens.touchMin / 2,
          a11yLabel: this.secondaryLabel,
          onTap: (): void => this.onSecondary()
        }) {
          Text(this.secondaryLabel)
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.textSecondary)
            .padding({ left: Tokens.space4, right: Tokens.space4 })
        }
      }
    }
    .width('100%')
    .padding({ left: Tokens.space6, right: Tokens.space6 })
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
  }
}
