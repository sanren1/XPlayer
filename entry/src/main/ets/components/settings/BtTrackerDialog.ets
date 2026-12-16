import { TouchFeedback } from '../TouchFeedback';
import { TrackerListSource, sanitizeBtTrackerUrl } from '../../media/TrackerListModel';
import { TrackerListService } from '../../media/TrackerListService';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

@CustomDialog
export struct BtTrackerDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  cacheDir: string = '';
  editing: TrackerListSource | undefined = undefined;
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
      this.urlInput = this.editing.url;
    }
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private isBuiltIn(): boolean {
    return this.editing?.builtIn === true;
  }

  private normalizedUrl(): string {
    return sanitizeBtTrackerUrl(this.urlInput, '');
  }

  private async save(): Promise<void> {
    if (this.isBuiltIn() || this.saving) return;
    const url: string = this.normalizedUrl();
    if (url.length === 0) {
      this.message = '请输入有效的 HTTPS 地址';
      return;
    }
    this.saving = true;
    this.message = '';
    try {
      const service: TrackerListService = TrackerListService.forCache(this.cacheDir);
      if (this.editing !== undefined) {
        await service.updateSource(this.editing.id, this.nameInput, url);
      } else {
        await service.addSource(this.nameInput, url);
      }
      this.onSaved();
      if (this.alive) this.controller.close();
    } catch (error) {
      if (this.alive) {
        const code: string = (error as Error).message;
        this.message = code === 'TRACKER_EXISTS' ? '此 Tracker 列表已添加' : '请输入有效的 HTTPS 地址';
      }
    } finally {
      if (this.alive) this.saving = false;
    }
  }

  build() {
    SheetDialog({
      title: this.isBuiltIn() ? '默认 Tracker 列表' :
        (this.editing !== undefined ? '编辑 Tracker 列表' : '添加 Tracker 列表'),
      panelMotion: true,
      primaryLabel: this.isBuiltIn() ? '' : (this.editing !== undefined ? '保存' : '添加'),
      primaryEnabled: !this.saving && this.normalizedUrl().length > 0,
      onPrimary: (): void => { void this.save(); },
      onClose: (): void => this.controller.close()
    }) {
      if (this.isBuiltIn() && this.editing !== undefined) {
        GroupCard() {
          Column({ space: 6 }) {
            Text(this.editing.name)
              .fontSize(Tokens.fontTitle)
              .fontColor(Tokens.text)
              .width('100%')
            Text(this.editing.url)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space3, bottom: Tokens.space3 })
        }
        Text('默认列表来自 XIU2/TrackersListCollection，支持多镜像自动回退，不可删除但可在列表中关闭。')
          .width('100%')
          .padding({ left: Tokens.space2, right: Tokens.space2, top: Tokens.space2 })
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
      } else {
        GroupCard() {
          TextInput({ placeholder: '列表名称（留空自动取域名）', text: this.nameInput })
            .maxLength(80)
            .height(Tokens.touchMin)
            .fontColor(Tokens.text)
            .fontSize(Tokens.fontBody)
            .backgroundColor(Color.Transparent)
            .accessibilityText('Tracker 列表名称')
            .enabled(!this.saving)
            .onChange((value: string): void => {
              this.nameInput = value;
              this.message = '';
            })
          RowDivider()
          TextInput({ placeholder: 'https://example.com/trackers.txt', text: this.urlInput })
            .type(InputType.URL)
            .maxLength(500)
            .height(Tokens.touchMin)
            .fontColor(Tokens.text)
            .fontSize(Tokens.fontBody)
            .backgroundColor(Color.Transparent)
            .accessibilityText('Tracker 列表 HTTPS 地址')
            .enabled(!this.saving)
            .onChange((value: string): void => {
              this.urlInput = value;
              this.message = '';
            })
        }
        if (this.message.length > 0) {
          Text(this.message)
            .width('100%')
            .padding(Tokens.space2)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.danger)
        } else if (this.urlInput.trim().length > 0 && this.normalizedUrl().length === 0) {
          Text('请输入有效的 HTTPS 地址')
            .width('100%')
            .padding(Tokens.space2)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.danger)
        } else {
          Text('支持纯文本 HTTPS 列表，每行一条 http / https / udp Tracker 地址。')
            .width('100%')
            .padding(Tokens.space2)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
        }
        if (this.editing !== undefined) {
          Button('删除 Tracker 列表', { type: ButtonType.Capsule, stateEffect: false })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .width('100%')
            .height(Tokens.touchMin)
            .margin({ top: Tokens.space2 })
            .backgroundColor(Tokens.card)
            .fontColor(Tokens.danger)
            .enabled(!this.saving)
            .onClick((): void => {
              this.controller.close();
              this.onDelete();
            })
        }
      }
    }
  }
}
