import { Tokens } from '../theme/Tokens';

@Component
export struct SwitchRow {
  title: string = '';
  detail?: string;
  @Link on: boolean;

  build() {
    Row({ space: Tokens.space3 }) {
      Column({ space: 2 }) {
        Text(this.title).fontSize(Tokens.fontTitle).fontColor(Tokens.text).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.detail !== undefined) {
          Text(this.detail).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: this.on })
        .selectedColor(Tokens.accentFill)
        .onChange((isOn: boolean) => {
          this.on = isOn;
        })
    }
    .width('100%')
    .constraintSize({ minHeight: Tokens.touchMin })
    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
  }
}
