import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { TouchFeedback } from '../TouchFeedback';
import { BtSubscriptionService } from '../../media/BtSubscriptionService';
import {
  BtSubscriptionRecord,
  MAX_BT_SUBSCRIPTION_BYTES,
  isLocalSubscriptionUrl,
  parseImportedSubscriptionPayload
} from '../../media/BtSubscriptionModel';
import { sanitizeBtTrackerUrl } from '../../media/TrackerListModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

type ImportMode = 'url' | 'file' | 'paste';

@CustomDialog
export struct BtSubscriptionDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  cacheDir: string = '';
  editing: BtSubscriptionRecord | undefined = undefined;
  onAdded: () => void = () => {};
  onDelete: () => void = () => {};
  @State private mode: ImportMode = 'url';
  @State private input: string = '';
  @State private pasteName: string = '';
  @State private pasteText: string = '';
  @State private pickedFileName: string = '';
  @State private pickedFileText: string = '';
  @State private picking: boolean = false;
  @State private saving: boolean = false;
  @State private message: string = '';
  private alive: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
    if (this.editing !== undefined) this.input = this.editing.url;
  }

  aboutToDisappear(): void { this.alive = false; }

  private isEditingLocal(): boolean {
    return this.editing !== undefined && isLocalSubscriptionUrl(this.editing.url);
  }

  private primaryLabel(): string {
    if (this.editing !== undefined) {
      if (this.isEditingLocal()) return '完成';
      return sanitizeBtTrackerUrl(this.input, '') === this.editing.url ? '刷新订阅' : '保存并刷新';
    }
    if (this.mode === 'file') return '导入';
    if (this.mode === 'paste') return '导入';
    return '添加';
  }

  private primaryEnabled(): boolean {
    if (this.saving || this.picking) return false;
    if (this.editing !== undefined) {
      if (this.isEditingLocal()) return true;
      return sanitizeBtTrackerUrl(this.input, '').length > 0;
    }
    if (this.mode === 'file') return this.pickedFileText.trim().length > 0;
    if (this.mode === 'paste') return this.pasteText.trim().length > 0;
    return sanitizeBtTrackerUrl(this.input, '').length > 0;
  }

  private async pickJsonFile(): Promise<void> {
    if (this.picking || this.saving) return;
    this.picking = true;
    this.message = '';
    try {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.json', '.txt'];
      const uris: Array<string> = await docPicker.select(options);
      if (!this.alive || uris.length === 0) return;
      const uri: string = uris[0];
      const file: fs.File = await fs.open(uri, fs.OpenMode.READ_ONLY);
      let text: string = '';
      try {
        const stat: fs.Stat = await fs.stat(file.fd);
        if (stat.size > MAX_BT_SUBSCRIPTION_BYTES) {
          this.message = '文件超过 1MB 上限';
          this.pickedFileName = '';
          this.pickedFileText = '';
          return;
        }
        const buf: ArrayBuffer = new ArrayBuffer(stat.size);
        const readLen: number = await fs.read(file.fd, buf);
        const bytes: Uint8Array = new Uint8Array(buf, 0, readLen);
        const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
        text = decoder.decodeToString(bytes);
      } finally {
        await fs.close(file);
      }
      const parsed = parseImportedSubscriptionPayload(text, 'preview');
      if (!parsed.rules.some((rule): boolean => rule.supported)) {
        this.message = '未找到可用的订阅、苹果CMS 或 Kazumi 规则';
        this.pickedFileName = '';
        this.pickedFileText = '';
        return;
      }
      const slashIdx: number = uri.lastIndexOf('/');
      const rawName: string = slashIdx >= 0 ? uri.slice(slashIdx + 1) : uri;
      let decodedName: string = rawName;
      try {
        decodedName = decodeURIComponent(rawName);
      } catch (_) {
        decodedName = rawName;
      }
      this.pickedFileName = decodedName;
      this.pickedFileText = text;
    } catch (_) {
      if (this.alive) this.message = '无法读取所选文件，请重试';
    } finally {
      if (this.alive) this.picking = false;
    }
  }

  private async save(): Promise<void> {
    if (this.saving || this.picking) return;
    if (this.isEditingLocal()) {
      this.controller.close();
      return;
    }
    this.saving = true;
    this.message = '';
    try {
      const service: BtSubscriptionService = BtSubscriptionService.forCache(this.cacheDir);
      if (this.editing !== undefined) {
        const url: string = sanitizeBtTrackerUrl(this.input, '');
        if (url.length === 0) return;
        await service.updateSubscription(this.editing.id, url);
      } else if (this.mode === 'file') {
        await service.importSubscriptionFromText(
          this.pickedFileText,
          this.pasteName || this.pickedFileName.replace(/\.(?:json|txt)$/i, ''),
          'file'
        );
      } else if (this.mode === 'paste') {
        const preview = parseImportedSubscriptionPayload(this.pasteText, 'preview');
        if (!preview.rules.some((rule): boolean => rule.supported)) {
          this.message = '未找到可用的订阅、苹果CMS 或 Kazumi 规则';
          return;
        }
        await service.importSubscriptionFromText(this.pasteText, this.pasteName, 'paste');
      } else {
        const url: string = sanitizeBtTrackerUrl(this.input, '');
        if (url.length === 0) return;
        await service.addSubscription(url);
      }
      const notice: string = service.consumeLastNotice();
      if (this.alive) {
        if (notice.length > 0) {
          this.getUIContext().getPromptAction().showToast({ message: notice });
        }
        this.onAdded();
        this.controller.close();
      }
    } catch (error) {
      if (this.alive) {
        const code: string = (error as Error).message;
        this.message = code === 'BT_SUBSCRIPTION_EXISTS' ? '此订阅源已添加' :
          code === 'BT_SUBSCRIPTION_TOO_LARGE' ? '内容超过 1MB 上限' :
            code === 'BT_SUBSCRIPTION_INVALID' ? '未找到可识别的数据源、苹果CMS 或 Kazumi 规则' :
              '无法读取订阅，请检查地址和网络';
      }
    } finally {
      if (this.alive) this.saving = false;
    }
  }

  @Builder private modeCapsule(label: string, target: ImportMode) {
    Button(label, { type: ButtonType.Capsule, stateEffect: false })
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .height(34)
      .layoutWeight(1)
      .fontSize(Tokens.fontCaption)
      .fontWeight(this.mode === target ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.mode === target ? Color.White : Tokens.textSecondary)
      .backgroundColor(this.mode === target ? Tokens.accentFill : Tokens.card)
      .enabled(!this.saving && !this.picking)
      .onClick((): void => {
        if (this.mode !== target) {
          this.pasteName = '';
        }
        this.mode = target;
        this.message = '';
      })
  }

  build() {
    SheetDialog({ title: this.editing !== undefined ? '管理订阅源' : '添加订阅源', panelMotion: true,
      primaryLabel: this.primaryLabel(),
      primaryEnabled: this.primaryEnabled(),
      onPrimary: (): void => { void this.save(); },
      onClose: (): void => this.controller.close()
    }) {
      if (this.editing === undefined) {
        Row({ space: Tokens.space2 }) {
          this.modeCapsule('订阅链接', 'url')
          this.modeCapsule('本地 JSON', 'file')
          this.modeCapsule('粘贴 JSON', 'paste')
        }
        .width('100%')
        .margin({ bottom: Tokens.space2 })
      }

      GroupCard() {
        if (this.editing !== undefined) {
          Column({ space: 2 }) {
            Text(this.editing.name)
              .fontSize(Tokens.fontTitle).fontColor(Tokens.text).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.editing.rssCount + ' 个可用源' + (this.isEditingLocal() ? ' · 本地导入' : ''))
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').alignItems(HorizontalAlign.Start)
            .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
          if (!this.isEditingLocal()) {
            RowDivider()
            TextInput({ placeholder: 'https://（订阅清单、index.json 或 GitHub 规则仓库）', text: this.input })
              .type(InputType.URL).maxLength(500).height(Tokens.touchMin)
              .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
              .accessibilityText('订阅 HTTPS 地址')
              .enabled(!this.saving).onChange((value: string): void => { this.input = value; this.message = ''; })
          }
        } else if (this.mode === 'url') {
          TextInput({ placeholder: 'https://（订阅清单、index.json 或 GitHub 规则仓库）', text: this.input })
            .type(InputType.URL).maxLength(500).height(Tokens.touchMin)
            .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
            .accessibilityText('订阅 HTTPS 地址')
            .enabled(!this.saving).onChange((value: string): void => { this.input = value; this.message = ''; })
        } else if (this.mode === 'file') {
          Column({ space: Tokens.space2 }) {
            TextInput({ placeholder: '显示名称（可选，留空取文件名或清单名）', text: this.pasteName })
              .maxLength(80).height(Tokens.touchMin)
              .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
              .enabled(!this.saving && !this.picking)
              .onChange((value: string): void => { this.pasteName = value; this.message = ''; })
            RowDivider()
            Row({ space: Tokens.space2 }) {
              Text(this.pickedFileName.length > 0 ? this.pickedFileName : '未选择文件（支持 ≤ 1MB）')
                .fontSize(Tokens.fontBody)
                .fontColor(this.pickedFileName.length > 0 ? Tokens.text : Tokens.textSecondary)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Button(this.picking ? '读取中…' : '选择文件', { type: ButtonType.Capsule, stateEffect: false })
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .height(34)
                .padding({ left: 14, right: 14 })
                .fontSize(Tokens.fontCaption)
                .fontColor(Tokens.accent)
                .backgroundColor(Tokens.accentSoft)
                .enabled(!this.saving && !this.picking)
                .onClick((): void => { void this.pickJsonFile(); })
            }
            .width('100%')
            .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
            .alignItems(VerticalAlign.Center)
          }.width('100%')
        } else {
          Column({ space: 0 }) {
            TextInput({ placeholder: '显示名称（可选）', text: this.pasteName })
              .maxLength(80).height(Tokens.touchMin)
              .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
              .enabled(!this.saving)
              .onChange((value: string): void => { this.pasteName = value; this.message = ''; })
            RowDivider()
            TextArea({
              placeholder: '粘贴 XPlayer Sources v1 清单、单条 Kazumi JSON 规则或规则数组…',
              text: this.pasteText
            })
              .height(140)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.text)
              .backgroundColor(Color.Transparent)
              .enabled(!this.saving)
              .onChange((value: string): void => { this.pasteText = value; this.message = ''; })
          }.width('100%')
        }
      }
      if (this.editing === undefined) {
        Text(this.mode === 'url'
          ? '支持 XPlayer Sources v1（schemaVersion: 1，含 {keyword}）、苹果CMS / TVBox JSON、Kazumi 仓库及 RSS HTTPS 链接'
          : '支持 XPlayer Sources v1（schemaVersion: 1，含 {keyword}）、苹果CMS / TVBox JSON 及 Kazumi JSON，仅存本机')
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .width('100%')
          .padding({ left: Tokens.space2, right: Tokens.space2, top: Tokens.space2 })
      }
      if (this.saving || this.message.length > 0) {
        Row({ space: Tokens.space2 }) {
          if (this.saving) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(Tokens.accent)
          }
          Text(this.saving ? (this.editing !== undefined ? '正在刷新订阅…' : '正在导入订阅…') : this.message)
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
