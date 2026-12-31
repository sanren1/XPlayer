import { TouchFeedback } from '../TouchFeedback';
import { common } from '@kit.AbilityKit';
import pasteboard from '@ohos.pasteboard';
import type { TorrentFileInfo } from 'libxplayer_torrent.so';
import { formatSize } from '../../data/MediaInfoModel';
import { formatEta } from '../../media/CopyRate';
import { BtDownloadManager, BtDownloadTaskDetail, BtDownloadTaskView, BtMoveProgress } from '../../media/BtDownloadManager';
import { sanitizeTorrentFileName } from '../../media/BtStreamModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { ListRow } from '../ListRow';
import { SheetDialog } from '../SheetDialog';
import { SymbolButton } from '../SymbolButton';
import { compareBtFilePaths } from './BtFileOrder';

@Component
export struct BtMoveStatus {
  @Prop move: BtMoveProgress;
  onCancel: () => void = () => {};

  private estimate(seconds: number): string {
    if (seconds < 1) return '';
    if (seconds < 60) return '预计剩余 ' + seconds + ' 秒';
    return '预计剩余 ' + Math.ceil(seconds / 60) + ' 分钟';
  }

  build() {
    Column({ space: Tokens.space2 }) {
      Row({ space: Tokens.space2 }) {
        Text(this.move.index === 0 ? '正在准备移动' : '正在移动 ' + this.move.index + '/' + this.move.count)
          .fontColor(Tokens.text).fontSize(Tokens.fontBody)
        Text(this.move.name).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor(Tokens.textSecondary).fontSize(Tokens.fontCaption)
      }.width('100%')
      Progress({ value: this.move.bytes * 100 / Math.max(1, this.move.total), total: 100, type: ProgressType.Linear })
        .color(Tokens.accent).backgroundColor(Tokens.surface).height(6).width('100%')
      Row() {
        Text(Math.floor(this.move.bytes * 100 / Math.max(1, this.move.total)) + '% · ' +
          formatSize(this.move.bytes) + ' / ' + formatSize(this.move.total))
          .fontColor(Tokens.textSecondary).fontSize(Tokens.fontCaption).layoutWeight(1)
        Text(this.move.index === 0 ? '检查文件中' : this.move.bytes === this.move.total ? '正在完成' : this.move.rate || '测速中…')
          .fontColor(Tokens.accent).fontSize(Tokens.fontCaption)
      }.width('100%')
      Row() {
        Text(this.estimate(this.move.remainingSeconds)).fontColor(Tokens.textSecondary)
          .fontSize(Tokens.fontCaption).layoutWeight(1)
        Button(this.move.cancelling ? '正在取消' : '取消移动').height(44).fontColor(Tokens.accent)
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .backgroundColor(Color.Transparent).enabled(!this.move.cancelling).onClick(this.onCancel)
      }.width('100%')
    }.width('100%').padding(Tokens.space4)
  }
}

@CustomDialog
export struct BtTaskDetailDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  taskId: string = '';
  title: string = '';
  onChangeTarget: () => void = () => {};
  onMove: (uris: Array<string>) => void = () => {};
  onCancelMove: () => void = () => {};
  @State private snapshot: BtDownloadTaskDetail | undefined = undefined;
  private unsubscribe?: () => void;
  @State private showHash: boolean = false;

  aboutToAppear(): void {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const manager: BtDownloadManager = BtDownloadManager.get(context);
    this.refresh(manager);
    this.unsubscribe = manager.subscribe((): void => this.refresh(manager));
  }

  private refresh(manager: BtDownloadManager): void {
    this.snapshot = manager.detail(this.taskId);
  }

  private fileProgress(file: TorrentFileInfo): string {
    const detail = this.snapshot;
    if (detail?.task.state === 'completed') {
      return detail.savedFiles.some((saved) => saved.fileIndex === file.index) ? '已保存' : '已移除';
    }
    if (detail?.task.state === 'copying') return '100%';
    const bytes: number | undefined = detail?.fileBytes?.[file.index];
    if (bytes === undefined || file.size === 0) return '暂无进度';
    return Math.floor(bytes / file.size * 100) + '%';
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
  }

  private stateLabel(task: BtDownloadTaskView): string {
    if (task.state === 'queued') return '等待下载';
    if (task.state === 'paused') return '已暂停';
    if (task.state === 'copying') return '正在保存';
    if (task.state === 'completed') return '已完成';
    if (task.state === 'error') return task.errorMessage ?? '下载未完成';
    if (task.checking === true) {
      const pct: number = Math.min(99, Math.max(0, Math.floor((task.checkingProgress ?? 0) * 100)));
      return pct > 0 ? `正在校验数据 ${pct}%` : '正在校验数据';
    }
    return '下载中';
  }

  private etaLabel(): string {
    const detail: BtDownloadTaskDetail | undefined = this.snapshot;
    if (detail === undefined || detail.task.state !== 'downloading') return '--';
    const eta: string = detail.totalBytes > detail.downloadedBytes && detail.task.downloadRate > 0
      ? formatEta(detail.totalBytes - detail.downloadedBytes, detail.task.downloadRate)
      : '';
    return eta.length > 0 ? eta : '--';
  }

  private async copyValue(value: string | undefined): Promise<void> {
    if (value === undefined || value.length === 0) return;
    const prompt = this.getUIContext().getPromptAction();
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value);
      const property: pasteboard.PasteDataProperty = data.getProperty();
      property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
      data.setProperty(property);
      await pasteboard.getSystemPasteboard().setData(data);
      prompt.showToast({ message: '已复制' });
    } catch (_) {
      prompt.showToast({ message: '无法复制' });
    }
  }

  build() {
    SheetDialog({ title: '任务详情', panelMotion: true, onClose: (): void => this.controller.close() }) {
      if (this.snapshot === undefined) {
        Text('任务已移除').width('100%').fontColor(Tokens.textSecondary).padding(Tokens.space4)
      } else {
        Column({ space: Tokens.space3 }) {
          GroupCard() {
            if (this.title.length > 0) {
              Column({ space: Tokens.space1 }) {
                Text('资源名称').fontColor(Tokens.text).fontSize(Tokens.fontBody)
                Text(this.title).fontColor(Tokens.textSecondary).fontSize(Tokens.fontCaption)
                  .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.space4)
              RowDivider()
            }
            Row({ space: Tokens.space2 }) {
              Column({ space: Tokens.space1 }) {
                Text('保存目录').fontColor(Tokens.text).fontSize(Tokens.fontBody)
                Text(this.snapshot.path || (this.snapshot.task.state === 'completed' ? '多个目录' : this.snapshot.task.targetFolderName))
                  .fontColor(Tokens.textSecondary).fontSize(Tokens.fontCaption).wordBreak(WordBreak.BREAK_ALL)
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if (this.snapshot.path.length > 0) {
                SymbolButton({ symbol: $r('sys.symbol.square_on_square_fill'), a11yLabel: '复制保存路径',
                  onTap: (): void => { void this.copyValue(this.snapshot?.path); } })
              }
              if (this.snapshot.moving) {
                LoadingProgress().width(24).height(24).color(Tokens.accent).accessibilityText('正在移动文件')
              } else if (this.snapshot.canChangeTarget || this.snapshot.task.state === 'completed') {
                Button('修改').height(44).fontColor(Tokens.accent).backgroundColor(Color.Transparent)
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .accessibilityText('修改保存目录').onClick((): void => {
                    if (this.snapshot?.task.state === 'completed') this.onMove(this.snapshot.task.savedLocalPaths.slice());
                    else if (this.snapshot?.canChangeTarget) this.onChangeTarget();
                  })
              }
            }.width('100%').padding(Tokens.space4)
            if (this.snapshot.task.move !== undefined) {
              RowDivider()
              BtMoveStatus({ move: this.snapshot.task.move, onCancel: this.onCancelMove })
            }
            if (this.snapshot.infoHash.length > 0) {
              RowDivider()
              ListRow({ title: '种子信息', trailing: this.showHash ? '收起' : '展开',
                onTap: (): void => { this.showHash = !this.showHash; } })
              if (this.showHash) {
                ListRow({ title: 'InfoHash', detail: this.snapshot.infoHash.slice(0, 12) + '…', trailing: '复制',
                  onTap: (): void => { void this.copyValue(this.snapshot?.infoHash); } })
              }
            }
          }
          if (this.snapshot.task.state === 'completed' && this.snapshot.task.move === undefined) {
            GroupCard() {
              ListRow({ title: '已保存 ' + this.snapshot.savedFiles.length + ' 个文件',
                trailing: this.snapshot.savedBytes > 0 ? formatSize(this.snapshot.savedBytes) : '' })
            }
          } else if (this.snapshot.task.move === undefined) {
            GroupCard({ header: '传输状态' }) {
              ListRow({ title: this.stateLabel(this.snapshot.task), trailing: Math.floor(this.snapshot.task.progress * 100) + '%' })
              Column() {
                Progress({ value: this.snapshot.task.progress * 100, total: 100, type: ProgressType.Linear })
                  .color(this.snapshot.task.state === 'error' ? Tokens.danger :
                    this.snapshot.task.state === 'paused' ? Tokens.textSecondary : Tokens.accent)
                  .backgroundColor(Tokens.surface).height(6).width('100%')
              }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, bottom: Tokens.space3 })
              RowDivider()
              ListRow({ title: '已下载 / 总大小', trailing: formatSize(this.snapshot.downloadedBytes) + ' / ' +
                (this.snapshot.totalBytes > 0 ? formatSize(this.snapshot.totalBytes) : '未知') })
              if (this.snapshot.files.length > 0 || this.snapshot.savedFiles.length > 0) {
                RowDivider()
                ListRow({ title: '已保存文件', trailing: this.snapshot.savedFiles.length + ' / ' +
                  Math.max(this.snapshot.files.length, this.snapshot.savedFiles.length) })
              }
              if (this.snapshot.task.state === 'copying') {
                RowDivider()
                ListRow({ title: '保存进度', trailing: formatSize(this.snapshot.savedBytes) + ' / ' +
                  formatSize(this.snapshot.totalBytes) })
              }
              RowDivider()
              ListRow({ title: '下载速率', trailing: formatSize(this.snapshot.task.downloadRate) + '/s' })
              RowDivider()
              ListRow({ title: '预计剩余', trailing: this.etaLabel() })
              RowDivider()
              ListRow({ title: '上传速率', trailing: formatSize(this.snapshot.uploadRate) + '/s' })
            }
          }
          if (this.snapshot.task.state === 'downloading') {
            GroupCard({ header: '连接' }) {
            ListRow({ title: '已连接节点', trailing: String(this.snapshot.task.numPeers) })
            RowDivider()
            ListRow({ title: '做种节点', trailing: String(this.snapshot.numSeeds) })
            RowDivider()
            ListRow({ title: '有效 / 总 Tracker', trailing: this.snapshot.workingTrackers + ' / ' + this.snapshot.numTrackers })
            if (this.snapshot.listenPort !== undefined && this.snapshot.listenPort > 0) {
              RowDivider()
              ListRow({
                title: '监听端口',
                trailing: `${this.snapshot.listenPort}${this.snapshot.hasIncoming === true ? ' · 已接收连入' : ''}`
              })
            }
            }
          }
          if (this.snapshot.files.length > 0) {
            GroupCard({ header: this.snapshot.task.state === 'completed' ? '文件状态' : '文件下载进度' }) {
              ForEach(this.snapshot.files.slice().sort((a: TorrentFileInfo, b: TorrentFileInfo): number =>
                compareBtFilePaths(a.path, b.path)), (file: TorrentFileInfo, index: number) => {
                ListRow({ title: sanitizeTorrentFileName(file.path),
                  detail: [file.path.split(/[\\/]/).slice(0, -1).join(' / '), formatSize(file.size)].filter((value: string): boolean => value.length > 0).join(' · '),
                  trailing: this.fileProgress(file) })
                if (index < (this.snapshot?.files.length ?? 0) - 1) RowDivider()
              }, (file: TorrentFileInfo): string => String(file.index) + ':' + this.fileProgress(file))
            }
          }
        }.width('100%')
      }
    }
  }
}
