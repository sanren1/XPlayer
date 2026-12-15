import { TouchFeedback } from './TouchFeedback';
import { Tokens } from '../theme/Tokens';

@Component
export struct SegmentRow {
  title: string = '';
  options: string[] = [];
  @Link selectedIndex: number;

  build() {
    Row({ space: Tokens.space3 }) {
      Text(this.title).fontSize(Tokens.fontTitle).fontColor(Tokens.text).layoutWeight(1).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row() {
        ForEach(this.options, (option: string, index: number) => {
          Text(option)
            .constraintSize({ minHeight: Tokens.touchMin })
            .textAlign(TextAlign.Center)
            .align(Alignment.Center)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontSize(Tokens.fontBody)
            .fontColor(index === this.selectedIndex ? Tokens.accent : Tokens.textSecondary)
            .padding({ left: Tokens.space3, right: Tokens.space3, top: Tokens.space1, bottom: Tokens.space1 })
            .borderRadius(Tokens.radiusS)
            .backgroundColor(index === this.selectedIndex ? Tokens.accentSoft : Color.Transparent)
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .onClick(() => {
              this.selectedIndex = index;
            })
        }, (option: string) => option)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: Tokens.touchMin })
    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
  }
}
