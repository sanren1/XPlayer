import { Tokens } from '../theme/Tokens';
import { immersiveMenuMaterial } from './GlassSurface';

@Component
export struct SelectRow {
  title: string = '';
  options: string[] = [];
  @Link selectedIndex: number;
  @State private menuOpen: boolean = false;
  @State private active: boolean = false;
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
        systemMaterial: immersiveMenuMaterial(this.materialEnabled),
        onDisappear: () => {
          this.menuOpen = false;
        }
      })
    }
    .width('100%')
    .constraintSize({ minHeight: Tokens.touchMin })
    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
    .backgroundColor(this.active ? Tokens.separator : Color.Transparent)
    .onHover((isHover: boolean): void => { this.active = isHover; })
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) this.active = true;
      else if (e.type === TouchType.Up || e.type === TouchType.Cancel) this.active = false;
    })
    .onClick(() => {
      this.menuOpen = true;
    })
  }
}
