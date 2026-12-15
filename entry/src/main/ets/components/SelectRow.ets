import { TouchFeedback } from './TouchFeedback';
import type { MaterialLevelOption } from '../data/PreferencesModel';
import { Tokens } from '../theme/Tokens';
import { immersiveMenuMaterial } from './GlassSurface';

@Component
export struct SelectRow {
  title: string = '';
  options: string[] = [];
  @Link selectedIndex: number;
  @State private menuOpen: boolean = false;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;

  @Builder
  private optionMenu() {
    Menu() {
      ForEach(this.options, (option: string, index: number) => {
        MenuItem({ content: option })
          .selected(index === this.selectedIndex)
          .selectIcon(true)
          .onClick(() => {
            this.selectedIndex = index;
            this.menuOpen = false;
          })
      }, (option: string) => option)
    }
  }

  private currentLabel(): string {
    return this.options[this.selectedIndex] ?? '';
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: Tokens.space3 }) {
        Text(this.title)
          .fontSize(Tokens.fontTitle)
          .fontColor(Tokens.text)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: Tokens.space1 }) {
          Text(this.currentLabel())
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(14)
            .fontColor([Tokens.textSecondary])
        }
        .alignItems(VerticalAlign.Center)
        .constraintSize({ maxWidth: '48%' })
        .padding({ left: Tokens.space2, right: Tokens.space1, top: Tokens.space1, bottom: Tokens.space1 })
        .borderRadius(Tokens.radiusS)
        .bindMenu(this.menuOpen, this.optionMenu, {
          placement: Placement.BottomRight,
          systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
          onDisappear: () => {
            this.menuOpen = false;
          }
        })
      }
      .width('100%')
      .constraintSize({ minHeight: Tokens.touchMin })
      .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
    }
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .width('100%').height('auto').padding(0)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.title + ' ' + this.currentLabel())
    .onClick(() => {
      this.menuOpen = true;
    })
  }
}
