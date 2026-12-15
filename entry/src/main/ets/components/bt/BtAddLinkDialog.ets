import { TouchFeedback } from '../TouchFeedback';
import pasteboard from '@ohos.pasteboard';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { sanitizeBtTrackerUrl } from '../../media/TrackerListModel';
import { normalizeBtMagnet } from '../../media/BtStreamModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

interface ParsedBtManualLink {
  readonly url: string;
  readonly torrent: boolean;
}

function parseBtManualLink(raw: string): ParsedBtManualLink | undefined {
  const value: string = raw.trim();
  const magnet: string | undefined = normalizeBtMagnet(value);
  if (magnet !== undefined) return { url: magnet, torrent: false };
  if (value.length === 0 || value.length > 4096 || /[\s\u0000-\u001f\u007f]/.test(value)) return undefined;
  if (/^(?:[0-9a-f]{40}|[a-z2-7]{32})$/i.test(value)) {
    return { url: 'magnet:?xt=urn:btih:' + value.toLowerCase(), torrent: false };
  }
  const httpsUrl: string = sanitizeBtTrackerUrl(value, '');
  if (httpsUrl.length > 0) {
    return { url: httpsUrl, torrent: true };
  }
  return undefined;
}

export type BtManualAction = 'stream' | 'download';

export interface BtManualSource {
  readonly url?: string;
  readonly torrent: boolean;
  readonly torrentBytes?: ArrayBuffer;
  readonly title: string;
}

@CustomDialog
export struct BtAddLinkDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  onSubmit: (source: BtManualSource, action: BtManualAction) => void = () => {};
  @State private torrentName: string = '';
  @State private choosing: boolean = false;
  private torrentBytes: ArrayBuffer | undefined;
  private alive: boolean = false;
  @State private input: string = '';
  @State private pasteHint: string = '';

  private parsed(): ParsedBtManualLink | undefined {
    return parseBtManualLink(this.input);
  }

  aboutToAppear(): void { this.alive = true; }
  aboutToDisappear(): void { this.alive = false; }

  private async pickTorrent(): Promise<void> {
    this.choosing = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['BT 种子|.torrent'];
      const selected: Array<string> = await new picker.DocumentViewPicker(context).select(options);
      if (selected.length === 0 || !this.alive) return;
      const name: string = new fileUri.FileUri(selected[0]).name;
      if (!/\.torrent$/i.test(name)) throw new Error('BT_INVALID_SOURCE');
      const file: fs.File = await fs.open(selected[0], fs.OpenMode.READ_ONLY);
      try {
        const size: number = (await fs.stat(file.fd)).size;
        if (size <= 0 || size > 8 * 1024 * 1024) throw new Error('BT_INVALID_SOURCE');
        const bytes: Uint8Array = new Uint8Array(size);
        for (let offset: number = 0; offset < size;) {
          const chunk: ArrayBuffer = new ArrayBuffer(Math.min(size - offset, 64 * 1024));
          const count: number = await fs.read(file.fd, chunk, { offset, length: chunk.byteLength });
          if (count <= 0) throw new Error('BT_INVALID_SOURCE');
          bytes.set(new Uint8Array(chunk, 0, count), offset);
          offset += count;
        }
        if (!this.alive) return;
        this.torrentBytes = bytes.buffer as ArrayBuffer;
        this.torrentName = name;
        this.input = '';
        this.pasteHint = '';
      } finally {
        await fs.close(file);
      }
    } catch (_) {
      if (this.alive) this.pasteHint = '无法读取种子文件，请重新选择';
    } finally {
      if (this.alive) this.choosing = false;
    }
  }

  private submit(action: BtManualAction): void {
    const link: ParsedBtManualLink | undefined = this.parsed();
    const source: BtManualSource | undefined = this.torrentBytes !== undefined
      ? { torrent: true, torrentBytes: this.torrentBytes, title: this.torrentName }
      : link === undefined ? undefined : { url: link.url, torrent: link.torrent, title: 'BT 下载任务' };
    if (source === undefined) return;
    this.controller.close();
    this.onSubmit(source, action);
  }

  private async pasteFromClipboard(): Promise<void> {
    try {
      const data: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
      const text: string = data.getPrimaryText()?.trim() ?? '';
      if (text.length > 0) {
        this.input = text;
        this.torrentBytes = undefined;
        this.torrentName = '';
        this.pasteHint = '';
      } else {
        this.pasteHint = '剪贴板中没有文本链接';
      }
    } catch (_) {
      this.pasteHint = '无法读取剪贴板，请直接粘贴到输入框';
    }
  }

  build() {
    SheetDialog({
      title: '添加 BT 资源',
      panelMotion: true,
      onClose: (): void => this.controller.close(),
    }) {
      Column({ space: Tokens.space2 }) {
        GroupCard() {
          Row({ space: Tokens.space2 }) {
            Text('BT 链接').fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1)
            PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Capsule })
              .height(36)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.accent)
              .iconColor(Tokens.accent)
              .backgroundColor(Tokens.accentSoft)
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult): void => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  void this.pasteFromClipboard();
                } else {
                  this.pasteHint = '无法读取剪贴板，请直接粘贴到输入框';
                }
              })
          }
          .width('100%')
          .constraintSize({ minHeight: Tokens.touchMin })
          .padding({ left: Tokens.space4, right: Tokens.space3 })
          .alignItems(VerticalAlign.Center)
          RowDivider()
          TextArea({ placeholder: '粘贴 magnet:? 磁力链接、InfoHash 或 HTTPS 种子地址', text: this.input })
            .width('100%')
            .constraintSize({ minHeight: 96, maxHeight: 160 })
            .maxLength(4096)
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.text)
            .placeholderColor(Tokens.textSecondary)
            .backgroundColor(Color.Transparent)
            .padding(Tokens.space3)
            .accessibilityText('BT 链接输入框')
            .onChange((value: string): void => {
              this.input = value;
              this.torrentBytes = undefined;
              this.torrentName = '';
              this.pasteHint = '';
            })
        }
        Button(this.torrentName !== '' ? this.torrentName : '打开 .torrent 文件', { type: ButtonType.Capsule })
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .width('100%').height(Tokens.touchMin).backgroundColor(Tokens.accentSoft).fontColor(Tokens.accentFill)
          .enabled(!this.choosing).accessibilityText('打开 .torrent 文件').onClick((): void => { void this.pickTorrent(); })
        if (this.pasteHint.length > 0) {
          Text(this.pasteHint).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).padding({ left: Tokens.space2 })
        } else if (this.input.trim().length > 0 && this.parsed() === undefined) {
          Text('请输入有效的磁力链接（magnet:?）、InfoHash 或 HTTPS 种子地址')
            .fontSize(Tokens.fontCaption).fontColor(Tokens.danger).padding({ left: Tokens.space2 })
        }
        Row({ space: Tokens.space2 }) {
          Button('在线播放', { type: ButtonType.Capsule })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .layoutWeight(1).height(Tokens.touchMin).fontColor(Color.White).backgroundColor(Tokens.accentFill)
            .enabled(!this.choosing && (this.torrentName !== '' || this.parsed() !== undefined))
            .onClick((): void => this.submit('stream'))
          Button('下载到本地', { type: ButtonType.Capsule })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .layoutWeight(1).height(Tokens.touchMin).fontColor(Color.White).backgroundColor(Tokens.accentFill)
            .enabled(!this.choosing && (this.torrentName !== '' || this.parsed() !== undefined))
            .onClick((): void => this.submit('download'))
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }
}
