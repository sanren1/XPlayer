import { TouchFeedback } from '../TouchFeedback';
import type { TorrentFileInfo, TorrentMetadata } from 'libxplayer_torrent.so';
import { formatSize } from '../../data/MediaInfoModel';
import { formatBtErrorMessage, sanitizeTorrentFileName } from '../../media/BtStreamModel';
import { btCommonRootFolder, displayTorrentPath, expandSelectionWithCompanionSubs, planBtSavePaths, totalSelectedBytes } from '../../media/BtFileTreeModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { ListRow } from '../ListRow';
import { SheetDialog } from '../SheetDialog';
import { compareBtFilePaths } from './BtFileOrder';

export type BtPickMode = 'play' | 'download';

@CustomDialog
export struct BtFilePickerDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  mode: BtPickMode = 'play';
  preferredFileIndex?: number = undefined;
  taskTitle: string = '';
  defaultDirName: string = '';
  @State private previewOpen: boolean = false;
  load: () => Promise<TorrentMetadata> = () => Promise.reject(new Error('BT_METADATA_MISSING'));
  peerCount: () => number = () => 0;
  onPickPlay: (index: number, title: string) => void = () => {};
  onPickDownload: (indices: Array<number>, useDefault: boolean, keepRootFolder?: boolean) => void = () => {};
  onCancel: () => void = () => {};
  private allFiles: Array<TorrentFileInfo> = [];
  @State private files: Array<TorrentFileInfo> = [];
  @State private selection: Set<number> = new Set<number>();
  @State private peers: number = 0;
  @State private loading: boolean = true;
  @State private message: string = '';
  @State private retryable: boolean = false;
  @State private savePreview: Array<string> = [];
  @State private previewError: string = '';
  @State private commonRootFolder: string = '';
  @State private keepRootFolder: boolean = true;
  private saveIndices: Array<number> = [];
  @State private selectedBytes: number = 0;
  private torrentTitle: string = '';
  private alive: boolean = false;
  private timer: number = -1;

  aboutToAppear(): void {
    this.alive = true;
    void this.readFiles();
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.stopTimer();
  }

  private stopTimer(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private async readFiles(): Promise<void> {
    this.loading = true;
    this.retryable = false;
    this.message = '';
    this.peers = 0;
    this.timer = setInterval((): void => { if (this.alive) this.peers = this.peerCount(); }, 500);
    try {
      const metadata: TorrentMetadata = await this.load();
      if (!this.alive) return;
      this.allFiles = metadata.files;
      this.torrentTitle = metadata.name.trim();
      const files: Array<TorrentFileInfo> = metadata.files.filter((file: TorrentFileInfo): boolean =>
        file.isVideo && file.size > 0 && sanitizeTorrentFileName(file.path).length > 0)
        .sort((a: TorrentFileInfo, b: TorrentFileInfo): number => compareBtFilePaths(a.path, b.path));
      if (this.mode === 'play' && this.preferredFileIndex !== undefined) {
        const matched: TorrentFileInfo | undefined = files.find((f: TorrentFileInfo): boolean =>
          f.index === this.preferredFileIndex && f.size > 0);
        if (matched !== undefined) {
          this.stopTimer();
          this.controller.close();
          this.onPickPlay(matched.index, sanitizeTorrentFileName(matched.path));
          return;
        }
      }
      if (files.length === 1 && this.mode === 'play') {
        this.stopTimer();
        this.controller.close();
        this.onPickPlay(files[0].index, sanitizeTorrentFileName(files[0].path));
        return;
      }
      this.files = files;
      if (this.mode === 'download') this.updateSelection(files.map((file: TorrentFileInfo): number => file.index));
      if (files.length === 0) this.message = '种子中没有可播放的视频';
    } catch (error) {
      if (this.alive) {
        this.message = formatBtErrorMessage(error as Error);
        this.retryable = true;
      }
    } finally {
      if (this.alive) {
        this.loading = false;
        this.stopTimer();
      }
    }
  }

  private refreshSavePreview(): void {
    this.previewError = '';
    const selected = new Set<number>(this.saveIndices);
    const files: Array<TorrentFileInfo> = this.allFiles.filter((file: TorrentFileInfo): boolean => selected.has(file.index));
    const paths: Array<string> = files.map((file: TorrentFileInfo): string => file.path);
    this.commonRootFolder = btCommonRootFolder(paths, this.allFiles.length) ?? '';
    const title: string = this.taskTitle || this.torrentTitle ||
      (files[0] === undefined ? '' : sanitizeTorrentFileName(files[0].path)) || 'BT 下载任务';
    try {
      this.savePreview = planBtSavePaths(paths, title, this.allFiles.length, this.keepRootFolder);
      if (this.previewOpen) this.savePreview.sort(compareBtFilePaths);
    } catch (error) {
      this.savePreview = [];
      this.previewError = formatBtErrorMessage(error as Error);
    }
  }

  private updateSelection(indices: Array<number>): void {
    this.saveIndices = expandSelectionWithCompanionSubs(this.allFiles, indices);
    this.selectedBytes = totalSelectedBytes(this.allFiles, this.saveIndices);
    this.selection = new Set<number>(indices);
    this.refreshSavePreview();
  }

  private select(file: TorrentFileInfo): void {
    if (this.mode === 'play') {
      this.controller.close();
      this.onPickPlay(file.index, sanitizeTorrentFileName(file.path));
    } else {
      this.updateSelection(this.selection.has(file.index)
        ? Array.from(this.selection).filter((index: number): boolean => index !== file.index) : Array.from(this.selection).concat([file.index]));
    }
  }

  private finishDownload(useDefault: boolean): void {
    if (!this.selection.size || this.previewError || (useDefault && !this.defaultDirName)) return;
    this.controller.close();
    this.onPickDownload(this.saveIndices, useDefault, this.keepRootFolder);
  }

  @Builder
  private downloadRow(file: TorrentFileInfo) {
    Row({ space: Tokens.space3 }) {
      SymbolGlyph(this.selection.has(file.index) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle_fill'))
        .fontSize(20).fontColor([this.selection.has(file.index) ? Tokens.accent : Tokens.separator])
      Text(displayTorrentPath(file.path)).layoutWeight(1).fontColor(Tokens.text)
        .fontSize(Tokens.fontBody).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(formatSize(file.size)).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
    }
    .width('100%').constraintSize({ minHeight: Tokens.touchMin }).padding({ left: Tokens.space3, right: Tokens.space3,
      top: Tokens.space2, bottom: Tokens.space2 })
    .accessibilityGroup(true)
    .accessibilityText((this.selection.has(file.index) ? '已选，' : '未选，') + displayTorrentPath(file.path) + '，' + formatSize(file.size))
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .onClick((): void => this.select(file))
  }

  private hasDownloads(): boolean {
    return this.mode === 'download' && this.files.length > 0;
  }

  build() {
    SheetDialog({
      title: this.mode === 'play' ? '选择播放文件' : '选择下载文件',
      panelMotion: true,
      primaryLabel: this.retryable ? '重试' : (this.hasDownloads() ? (this.defaultDirName ? '直接下载' : '选择目录') : ''),
      secondaryLabel: this.hasDownloads() && this.defaultDirName ? '选择目录' : '',
      primaryEnabled: this.retryable || (this.selection.size > 0 && this.previewError === ''),
      actionHint: this.hasDownloads() ? (this.defaultDirName ? '默认目录 · ' + this.defaultDirName : '未设置默认目录，请先选择目录') : '',
      onClose: (): void => { this.controller.close(); this.onCancel(); },
      onPrimary: (): void => {
        if (this.retryable) void this.readFiles();
        else this.finishDownload(this.defaultDirName !== '');
      },
      onSecondary: (): void => this.finishDownload(false)
    }) {
      if (this.mode === 'download' && this.files.length > 0) {
        Row() {
          Text('已选 ' + this.selection.size + '/' + this.files.length + ' 个视频 · ' + formatSize(this.selectedBytes))
            .layoutWeight(1).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
          if (this.files.length > 1) {
            Button(this.selection.size === this.files.length ? '取消全选' : '全选')
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .height(Tokens.touchMin).backgroundColor(Color.Transparent).fontColor(Tokens.accent)
              .onClick((): void => this.updateSelection(this.selection.size === this.files.length
                ? [] : this.files.map((file: TorrentFileInfo): number => file.index)))
          }
        }.width('100%').padding({ left: Tokens.space2 }).constraintSize({ minHeight: Tokens.touchMin })
      }
      GroupCard() {
        if (this.loading) {
          Row({ space: Tokens.space3 }) {
            LoadingProgress().width(24).height(24).color(Tokens.accent)
            Text('正在获取文件列表 · ' + this.peers + ' 个节点').fontSize(Tokens.fontBody).fontColor(Tokens.text)
          }.width('100%').padding(Tokens.space4)
        } else if (this.message.length > 0) {
          Text(this.message).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary).padding(Tokens.space4)
        } else {
          ForEach(this.files, (file: TorrentFileInfo, index: number) => {
            if (this.mode === 'download') {
              this.downloadRow(file)
            } else {
              ListRow({
                symbol: $r('sys.symbol.play_fill'), title: displayTorrentPath(file.path), trailing: formatSize(file.size),
                onTap: (): void => this.select(file)
              })
            }
            if (index < this.files.length - 1) RowDivider()
          }, (file: TorrentFileInfo): string => String(file.index))
        }
      }
      if (this.mode === 'download' && this.commonRootFolder !== '') {
        Row({ space: Tokens.space2 }) {
          Checkbox().select(this.keepRootFolder).selectedColor(Tokens.accent)
            .accessibilityText('保留根文件夹 ' + this.commonRootFolder)
            .onChange((checked: boolean): void => {
              this.keepRootFolder = checked;
              this.refreshSavePreview();
            })
          Text('保留根文件夹「' + this.commonRootFolder + '」')
            .fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%').constraintSize({ minHeight: Tokens.touchMin })
        .padding({ left: Tokens.space2, right: Tokens.space2 })
        .onClick((): void => {
          this.keepRootFolder = !this.keepRootFolder;
          this.refreshSavePreview();
        })
      }
      if (this.previewError !== '') {
        Text(this.previewError).fontSize(Tokens.fontCaption).fontColor(Tokens.danger).padding(Tokens.space3)
      } else if (this.savePreview.length > 0) {
        Row({ space: Tokens.space2 }) {
          Text(this.previewOpen ? '收起保存路径' : '查看保存路径').fontColor(Tokens.accent).fontSize(Tokens.fontCaption)
          if (this.savePreview.length > this.selection.size) {
            Text('含 ' + (this.savePreview.length - this.selection.size) + ' 个附带文件')
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
          }
        }.width('100%').height(Tokens.touchMin).padding({ left: Tokens.space2 })
        .attributeModifier(new TouchFeedback(this.getUIContext()))
        .onClick((): void => { this.previewOpen = !this.previewOpen; if (this.previewOpen) this.savePreview.sort(compareBtFilePaths); })
        if (this.previewOpen) {
          ForEach(this.savePreview, (path: string) => {
            Text(path).width('100%').wordBreak(WordBreak.BREAK_ALL)
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).padding(Tokens.space3)
          }, (path: string, index: number): string => path + ':' + index)
        }
      }
    }
  }
}
