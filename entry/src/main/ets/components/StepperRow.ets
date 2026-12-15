import { TouchFeedback } from './TouchFeedback';
import { Tokens } from '../theme/Tokens';

@Component
export struct StepperRow {
  title: string = '';
  @Link value: number;
  min: number = 0;
  max: number = 100;
  step: number = 1;
  unit: string = '';

  private canDecrease(): boolean {
    return this.value > this.min;
  }

  private canIncrease(): boolean {
    return this.value < this.max;
  }

  build() {
    Row({ space: Tokens.space3 }) {
      Text(this.title)
        .fontSize(Tokens.fontTitle)
        .fontColor(Tokens.text)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: Tokens.space2 }) {
        Stack({ alignContent: Alignment.Center }) {
          Text('−')
            .fontSize(22)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.text)
        }
        .width(38)
        .height(38)
        .backgroundColor(Tokens.accentSoft)
        .borderRadius(Tokens.radiusS)
        .enabled(this.canDecrease())
        .opacity(this.canDecrease() ? 1 : 0.35)
        .accessibilityText('减少')
        .attributeModifier(new TouchFeedback(this.getUIContext()))
        .onClick(() => {
          this.value = Math.max(this.min, this.value - this.step);
        })
        Text(`${this.value}${this.unit}`)
          .fontSize(Tokens.fontBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(Tokens.text)
          .constraintSize({ minWidth: 44 })
          .textAlign(TextAlign.Center)
        Stack({ alignContent: Alignment.Center }) {
          Text('+')
            .fontSize(22)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.text)
        }
        .width(38)
        .height(38)
        .backgroundColor(Tokens.accentSoft)
        .borderRadius(Tokens.radiusS)
        .enabled(this.canIncrease())
        .opacity(this.canIncrease() ? 1 : 0.35)
        .accessibilityText('增加')
        .attributeModifier(new TouchFeedback(this.getUIContext()))
        .onClick(() => {
          this.value = Math.min(this.max, this.value + this.step);
        })
      }
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .constraintSize({ minHeight: Tokens.touchMin })
    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
  }
}
