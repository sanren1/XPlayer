import { Tokens } from '../theme/Tokens';

// Put between rows inside a GroupCard.
@Component
export struct RowDivider {
  build() {
    Divider().strokeWidth(1).color(Tokens.separator).margin({ left: Tokens.space4 })
  }
}

@Component
export struct GroupCard {
  @Prop header?: string;

  @Builder
  private emptyContent() {
  }

  @BuilderParam content: () => void = this.emptyContent;

  build() {
    Column({ space: Tokens.space2 }) {
      if (this.header !== undefined) {
        Text(this.header)
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .padding({ left: Tokens.space4 })
      }
      Column() {
        this.content()
      }
      .width('100%')
      .backgroundColor(Tokens.surface)
      .borderRadius(Tokens.radiusL)
      .clip(true)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
