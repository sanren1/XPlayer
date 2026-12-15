import { TouchFeedback } from '../TouchFeedback';
import { NetworkCopyManager } from '../../media/NetworkCopyManager';
import { copyProgressText, CopyTransferView, EMPTY_COPY_TRANSFER } from '../../media/TransferCenterModel';
import { Tokens } from '../../theme/Tokens';
import { GlassSurface } from '../GlassSurface';

@Component
export struct CopyTransferStatus {
  @StorageProp('networkCopyTransfer') private transfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  @Prop darkGlass: boolean = false;

  build() {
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
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.xmark_circle_fill')).fontSize(24)
          .fontColor([this.darkGlass ? Color.White : Tokens.textSecondary])
      }.width(Tokens.touchMin).height(Tokens.touchMin).padding(0).backgroundColor(Color.Transparent)
        .attributeModifier(new TouchFeedback(this.getUIContext()))
        .enabled(!this.transfer.cancelling)
        .accessibilityText('取消复制').onClick((): void => NetworkCopyManager.cancelActive())
    }.width('100%').padding({ left: Tokens.space3, right: Tokens.space1, top: Tokens.space1, bottom: Tokens.space1 })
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
        Column() {
          GlassSurface({ radius: Tokens.radiusL, darkGlass: this.darkGlass }) {
            CopyTransferStatus({ darkGlass: this.darkGlass })
          }
        }.width('90%').constraintSize({ maxWidth: 340 })
      }.width('100%').height('100%').justifyContent(FlexAlign.End).alignItems(HorizontalAlign.Center)
        .padding({ bottom: this.bottomInset + Tokens.space3 }).hitTestBehavior(HitTestMode.Transparent)
    }
  }
}
