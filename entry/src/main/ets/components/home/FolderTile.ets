import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { folderTileSummary } from '../../data/HomePageModel';

@Component
export struct FolderTile {
  @Prop name: string = '';
  @Prop symbol: Resource = $r('sys.symbol.folder_fill');
  @Prop videoCount: number = 0;
  @Prop folderCount: number = 0;
  @Prop summary: string = ''; // overrides the count text (saved roots: 需要重新授权, protocol)
  @State private tapping: boolean = false;
  onTap: () => void = () => {};

  private caption(): string {
    return this.summary !== '' ? this.summary : folderTileSummary(this.folderCount, this.videoCount);
  }

  build() {
    Column({ space: Tokens.space2 }) {
      Column() {
        SymbolGlyph(this.symbol).fontSize(48).fontColor([Tokens.accent])
      }
      .width('100%')
      .aspectRatio(16 / 9)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(Tokens.surface)
      .borderRadius(Tokens.radiusM)

      Text(this.name)
        .fontSize(Tokens.fontBody)
        .fontColor(Tokens.text)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(this.caption())
        .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').height(Tokens.fontCaption + 4)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .accessibilityText(`${this.name}，${this.caption()}`)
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
