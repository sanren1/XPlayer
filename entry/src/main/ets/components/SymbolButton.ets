import { Tokens } from '../theme/Tokens';
import { ImmersivePressSurface } from './GlassSurface';

@Component
export struct SymbolButton {
  @Prop symbol: Resource = $r('sys.symbol.circle');
  @Prop label?: string;
  @Prop a11yLabel: string = '';
  @Prop selected: boolean = false;
  onTap: () => void = () => {};

  build() {
    ImmersivePressSurface({
      selected: this.selected,
      bgColor: this.selected ? Tokens.accentSoft : Color.Transparent,
      radius: Tokens.radiusM,
      a11yLabel: this.a11yLabel || this.label || '',
      onTap: (): void => this.onTap()
    }) {
      Column({ space: Tokens.space1 }) {
        SymbolGlyph(this.symbol)
          .accessibilityLevel('no')
          .fontSize(22)
          .fontColor([this.selected ? Tokens.accent : Tokens.text])
        if (this.label !== undefined) {
          Text(this.label)
            .fontSize(Tokens.fontCaption)
            .fontColor(this.selected ? Tokens.accent : Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .padding(this.label !== undefined ? { left: Tokens.space2, right: Tokens.space2 } : 0)
    }
  }
}
