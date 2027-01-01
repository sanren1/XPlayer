import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { folderTileSummary } from '../../data/HomePageModel';
import { serverReachabilityLabel } from '../../media/ServerStatusModel';
import type { ServerReachability } from '../../media/ServerStatusModel';

@Component
export struct FolderTile {
  @Prop name: string = '';
  @Prop symbol: Resource = $r('sys.symbol.folder_fill');
  @Prop videoCount: number = 0;
  @Prop folderCount: number = 0;
  @Prop summary: string = ''; // overrides the count text (saved roots: 需要重新授权, protocol)
  @Prop status?: ServerReachability;
  @State private tapping: boolean = false;
  onTap: () => void = () => {};

  private caption(): string {
    return this.summary !== '' ? this.summary : folderTileSummary(this.folderCount, this.videoCount);
  }

  private tileA11y(): string {
    const label: string = serverReachabilityLabel(this.status);
    return label !== '' ? `${this.name}，${this.caption()}，${label}` : `${this.name}，${this.caption()}`;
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
      Row({ space: Tokens.space1 }) {
        if (this.status === 'online' || this.status === 'offline' || this.status === 'checking') {
          Row()
            .width(6)
            .height(6)
            .borderRadius(3)
            .backgroundColor(this.status === 'online' ? '#22C55E' : (this.status === 'offline' ? Tokens.danger : Tokens.textSecondary))
            .opacity(this.status === 'checking' ? 0.45 : 1)
            .accessibilityText(serverReachabilityLabel(this.status))
        }
        Text(this.caption())
          .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }
      .width('100%')
      .height(Tokens.fontCaption + 4)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .accessibilityText(this.tileA11y())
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
