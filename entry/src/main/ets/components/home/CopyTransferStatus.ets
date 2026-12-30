import { TouchFeedback } from '../TouchFeedback';
import { NetworkCopyManager } from '../../media/NetworkCopyManager';
import { copyProgressText, CopyTransferView, EMPTY_COPY_TRANSFER } from '../../media/TransferCenterModel';
import { Tokens } from '../../theme/Tokens';
import { GlassSurface, ImmersivePressSurface } from '../GlassSurface';

@Component
export struct CopyTransferStatus {
  @StorageProp('networkCopyTransfer') private transfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  @Prop darkGlass: boolean = false;
  @Prop cardStyle: boolean = false;

  build() {
    if (this.cardStyle) {
      Column({ space: Tokens.space2 }) {
        Row({ space: Tokens.space2 }) {
          Column({ space: Tokens.space1 }) {
            Text(this.transfer.name)
              .fontSize(Tokens.fontBody)
              .fontColor(Tokens.text)
              .fontWeight(FontWeight.Medium)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(copyProgressText(this.transfer))
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Row({ space: 0 }) {
            if (this.transfer.paused !== true && this.transfer.taskId !== undefined && this.transfer.taskId.length > 0) {
              ImmersivePressSurface({
                radius: Tokens.touchMin / 2,
                fixedWidth: Tokens.touchMin,
                fixedHeight: Tokens.touchMin,
                minWidth: Tokens.touchMin,
                minHeight: Tokens.touchMin,
                bgColor: Color.Transparent,
                isEnabled: !this.transfer.cancelling,
                a11yLabel: '暂停复制',
                onTap: (): void => NetworkCopyManager.pauseActive()
              }) {
                SymbolGlyph($r('sys.symbol.pause_fill')).fontSize(19).fontColor([Tokens.text])
              }
            }
            ImmersivePressSurface({
              radius: Tokens.touchMin / 2,
              fixedWidth: Tokens.touchMin,
              fixedHeight: Tokens.touchMin,
              minWidth: Tokens.touchMin,
              minHeight: Tokens.touchMin,
              bgColor: Color.Transparent,
              isEnabled: !this.transfer.cancelling,
              a11yLabel: '取消复制',
              onTap: (): void => NetworkCopyManager.cancelActive()
            }) {
              SymbolGlyph($r('sys.symbol.xmark_circle_fill')).fontSize(19).fontColor([Tokens.text])
            }
          }
        }.width('100%').alignItems(VerticalAlign.Center)
        Progress({
          value: this.transfer.total > 0 ? Math.min(100, (this.transfer.bytes / this.transfer.total) * 100) : 0,
          total: 100,
          type: ProgressType.Linear
        })
          .width('100%')
          .height(4)
          .color(Tokens.accent)
          .backgroundColor(Tokens.separator)
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
      .backgroundColor(Tokens.surface)
      .borderRadius(Tokens.radiusL)
      .clip(true)
    } else {
      Row({ space: Tokens.space2 }) {
        Column({ space: Tokens.space1 }) {
          Text(this.transfer.name).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontSize(Tokens.fontBody).fontColor(this.darkGlass ? Color.White : Tokens.text)
          if (this.transfer.total > 0) {
            Progress({ value: this.transfer.bytes, total: this.transfer.total })
          }
          Text(copyProgressText(this.transfer)).fontSize(Tokens.fontCaption)
            .fontColor(this.darkGlass ? Color.White : Tokens.textSecondary)
        }.layoutWeight(1)
        Row({ space: 0 }) {
          if (this.transfer.paused !== true && this.transfer.taskId !== undefined && this.transfer.taskId.length > 0) {
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.pause_fill')).fontSize(20)
                .fontColor([this.darkGlass ? Color.White : Tokens.textSecondary])
            }.width(Tokens.touchMin).height(Tokens.touchMin).padding(0).backgroundColor(Color.Transparent)
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .enabled(!this.transfer.cancelling)
              .accessibilityText('暂停复制').onClick((): void => NetworkCopyManager.pauseActive())
          }
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark_circle_fill')).fontSize(24)
              .fontColor([this.darkGlass ? Color.White : Tokens.textSecondary])
          }.width(Tokens.touchMin).height(Tokens.touchMin).padding(0).backgroundColor(Color.Transparent)
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .enabled(!this.transfer.cancelling)
            .accessibilityText('取消复制').onClick((): void => NetworkCopyManager.cancelActive())
        }
      }.width('100%').padding({ left: Tokens.space3, right: Tokens.space1, top: Tokens.space1, bottom: Tokens.space1 })
    }
  }
}

@Component
export struct CopyTransferCapsule {
  @StorageProp('networkCopyTransfer') private transfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  @Prop bottomInset: number = 0;
  @Prop darkGlass: boolean = false;

  build() {
    if (this.transfer.active) {
      Column() {
        GlassSurface({ radius: Tokens.radiusL, darkGlass: this.darkGlass }) {
          CopyTransferStatus({ darkGlass: this.darkGlass })
        }
      }.width('90%').constraintSize({ maxWidth: 340 })
        .margin({ bottom: this.bottomInset + Tokens.space3 })
    }
  }
}
