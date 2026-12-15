import { TouchFeedback } from './TouchFeedback';
import { Tokens } from '../theme/Tokens';

function colorNameForA11y(hex: string): string {
  const upper: string = hex.toUpperCase();
  if (upper === '#FFFFFF') return '白色';
  if (upper === '#FFE066') return '黄色';
  if (upper === '#7DD3FC') return '天蓝色';
  if (upper === '#86EFAC') return '浅绿色';
  if (upper === '#FDA4AF') return '粉色';
  if (upper === '#000000') return '黑色';
  if (upper === '#1E293B') return '深蓝灰色';
  return hex;
}

@Component
export struct ColorRow {
  title: string = '';
  colors: string[] = [];
  @Link selectedColor: string;

  build() {
    Row({ space: Tokens.space2 }) {
      Text(this.title)
        .fontSize(Tokens.fontBody)
        .fontColor(Tokens.text)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End, alignItems: ItemAlign.Center }) {
        ForEach(this.colors, (hex: string) => {
          Stack({ alignContent: Alignment.Center }) {
            Stack({ alignContent: Alignment.Center }) {
              Column()
                .width(24)
                .height(24)
                .borderRadius(12)
                .backgroundColor(hex)
                .border({
                  width: 1,
                  color: '#44888888'
                })
            }
            .width(32)
            .height(32)
            .borderRadius(16)
            .border({
              width: this.selectedColor === hex ? 2 : 0,
              color: Tokens.accent
            })
          }
          .width(Tokens.touchMin)
          .height(Tokens.touchMin)
          .accessibilityText(`${this.title} ${colorNameForA11y(hex)}`)
          .accessibilitySelected(this.selectedColor === hex)
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .onClick(() => {
            this.selectedColor = hex;
          })
        }, (hex: string) => hex)
      }
      .constraintSize({ maxWidth: '68%' })
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 16, right: 16, top: 6, bottom: 6 })
  }
}
