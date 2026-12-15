import { TouchFeedback } from '../TouchFeedback';
import { BtSourceRule, CustomRssSiteUrls, normalizeCustomRssSiteUrl } from '../../media/BtSubscriptionModel';
import { BtSubscriptionService } from '../../media/BtSubscriptionService';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

@CustomDialog
export struct BtCustomSiteDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  cacheDir: string = '';
  editing: BtSourceRule | undefined = undefined;
  onSaved: () => void = () => {};
  onDelete: () => void = () => {};
  @State private nameInput: string = '';
  @State private urlInput: string = '';
  @State private saving: boolean = false;
  @State private message: string = '';
  private alive: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
    if (this.editing !== undefined) {
      this.nameInput = this.editing.name;
      this.urlInput = this.editing.searchUrl;
    }
  }

  aboutToDisappear(): void { this.alive = false; }

  private normalized(): CustomRssSiteUrls | undefined {
    return normalizeCustomRssSiteUrl(this.urlInput);
  }

  private async save(): Promise<void> {
    if (this.normalized() === undefined || this.saving) return;
    this.saving = true;
    this.message = '';
    try {
      const service: BtSubscriptionService = BtSubscriptionService.forCache(this.cacheDir);
      if (this.editing !== undefined) {
        await service.updateCustomSite(this.editing.id, this.nameInput, this.urlInput);
      } else {
        await service.addCustomSite(this.nameInput, this.urlInput);
      }
      this.onSaved();
      if (this.alive) this.controller.close();
    } catch (error) {
      if (this.alive) {
        const code: string = (error as Error).message;
        this.message = code === 'BT_SITE_EXISTS' ? '此站点已添加' : '请输入有效的 HTTPS 地址';
      }
    } finally {
      if (this.alive) this.saving = false;
    }
  }

  build() {
    SheetDialog({
      title: this.editing !== undefined ? '编辑自定义站点' : '手动添加站点',
      panelMotion: true,
      primaryLabel: this.editing !== undefined ? '保存' : '添加',
      primaryEnabled: !this.saving && this.normalized() !== undefined,
      onPrimary: (): void => { void this.save(); },
      onClose: (): void => this.controller.close()
    }) {
      GroupCard() {
        TextInput({ placeholder: '站点名称（留空自动取域名）', text: this.nameInput })
          .maxLength(80).height(Tokens.touchMin)
          .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
          .accessibilityText('站点名称')
          .enabled(!this.saving).onChange((value: string): void => { this.nameInput = value; this.message = ''; })
        RowDivider()
        TextInput({ placeholder: 'https://example.com/?page=rss&q={keyword}', text: this.urlInput })
          .type(InputType.URL).maxLength(500).height(Tokens.touchMin)
          .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
          .accessibilityText('站点 HTTPS 地址')
          .enabled(!this.saving).onChange((value: string): void => { this.urlInput = value; this.message = ''; })
      }
      if (this.message.length > 0) {
        Text(this.message).width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.danger)
      } else if (this.normalized() !== undefined && this.normalized()!.searchUrl !== this.urlInput.trim()) {
        Text('将保存为：' + this.normalized()!.searchUrl).width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.accent)
      } else {
        Text('支持标准 HTTPS RSS 搜索模板（用 {keyword} 表示搜索词）；Nyaa / Sukebei 可直接粘贴首页域名自动补全')
          .width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
      }
      if (this.editing !== undefined) {
        Button('删除站点', { type: ButtonType.Capsule })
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
