import { TouchFeedback } from '../TouchFeedback';
import { BtSubscriptionService } from '../../media/BtSubscriptionService';
import { BtSubscriptionRecord } from '../../media/BtSubscriptionModel';
import { sanitizeBtTrackerUrl } from '../../media/TrackerListModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

@CustomDialog
export struct BtSubscriptionDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  cacheDir: string = '';
  editing: BtSubscriptionRecord | undefined = undefined;
  onAdded: () => void = () => {};
  onDelete: () => void = () => {};
  @State private input: string = '';
  @State private saving: boolean = false;
  @State private message: string = '';
  private alive: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
    if (this.editing !== undefined) this.input = this.editing.url;
  }

  aboutToDisappear(): void { this.alive = false; }

  private primaryLabel(): string {
    if (this.editing === undefined) return '添加';
    return sanitizeBtTrackerUrl(this.input, '') === this.editing.url ? '刷新订阅' : '保存并刷新';
  }

  private async save(): Promise<void> {
    const url: string = sanitizeBtTrackerUrl(this.input, '');
    if (url.length === 0 || this.saving) return;
    this.saving = true;
    this.message = '';
    try {
      const service: BtSubscriptionService = BtSubscriptionService.forCache(this.cacheDir);
      if (this.editing !== undefined) {
        await service.updateSubscription(this.editing.id, url);
      } else {
        await service.addSubscription(url);
      }
      this.onAdded();
      if (this.alive) this.controller.close();
    } catch (error) {
      if (this.alive) {
        const code: string = (error as Error).message;
        this.message = code === 'BT_SUBSCRIPTION_EXISTS' ? '此订阅源已添加' :
          code === 'BT_SUBSCRIPTION_INVALID' ? '未找到可识别的数据源' : '无法读取订阅，请检查地址和网络';
      }
    } finally {
      if (this.alive) this.saving = false;
    }
  }

  build() {
    SheetDialog({ title: this.editing !== undefined ? '管理订阅源' : '添加订阅源', panelMotion: true,
      primaryLabel: this.primaryLabel(),
      primaryEnabled: !this.saving && sanitizeBtTrackerUrl(this.input, '').length > 0,
      onPrimary: (): void => { void this.save(); },
      onClose: (): void => this.controller.close()
    }) {
      GroupCard() {
        if (this.editing !== undefined) {
          Column({ space: 2 }) {
            Text(this.editing.name)
              .fontSize(Tokens.fontTitle).fontColor(Tokens.text).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.editing.rssCount + ' 个可用 RSS 源')
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').alignItems(HorizontalAlign.Start)
            .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
          RowDivider()
        }
        TextInput({ placeholder: 'https://', text: this.input })
          .type(InputType.URL).maxLength(500).height(Tokens.touchMin)
          .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
          .accessibilityText('订阅 HTTPS 地址')
          .enabled(!this.saving).onChange((value: string): void => { this.input = value; this.message = ''; })
      }
      if (this.editing === undefined) {
        Column({ space: 6 }) {
          Text('订阅源是托管 BT RSS 检索规则的 HTTPS JSON 链接，支持 XPlayer Sources v1 规范（兼容 Animeko RSS JSON）。')
            .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).width('100%')
          Text('最小格式：顶层包含 schemaVersion: 1 与 sources 数组，每项含 name 和带 {keyword} 占位符的 HTTPS searchUrl。')
            .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).width('100%')
        }
        .width('100%')
        .padding({ left: Tokens.space3, right: Tokens.space3, top: Tokens.space3, bottom: Tokens.space3 })
        .margin({ top: Tokens.space2 })
        .borderRadius(Tokens.radiusM)
        .backgroundColor(Tokens.card)
        .alignItems(HorizontalAlign.Start)
      }
      if (this.saving || this.message.length > 0) {
        Row({ space: Tokens.space2 }) {
          if (this.saving) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(Tokens.accent)
          }
          Text(this.saving ? (this.editing !== undefined ? '正在刷新订阅…' : '正在读取订阅…') : this.message)
            .fontSize(Tokens.fontCaption).fontColor(this.saving ? Tokens.textSecondary : Tokens.danger)
            .layoutWeight(1)
        }
        .width('100%')
        .padding(Tokens.space2)
        .alignItems(VerticalAlign.Center)
      }
      if (this.editing !== undefined) {
        Button('删除订阅源', { type: ButtonType.Capsule, stateEffect: false })
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .width('100%').height(Tokens.touchMin).margin({ top: Tokens.space2 })
          .backgroundColor(Tokens.card).fontColor(Tokens.danger)
          .enabled(!this.saving)
          .onClick((): void => {
            this.controller.close();
            this.onDelete();
          })
      }
    }
  }
}
