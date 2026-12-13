import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import type { TorrentFileInfo, TorrentMetadata } from 'libxplayer_torrent.so';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { BtDownloadManager, BtDownloadTaskDetail, BtDownloadTaskView, BtSavedDownloadFile } from '../../media/BtDownloadManager';
import type { MediaItem } from '../../media/MediaItem';
import { MikanClient } from '../../media/MikanClient';
import { matchBtSelectedFiles, sanitizeTorrentFileName } from '../../media/BtStreamModel';
import { displayNameFromUri, hasSupportedVideoSuffix, LocalFolderRepository, PickedLocalFolder } from '../../media/LocalFolderRepository';
import { formatSize } from '../../data/MediaInfoModel';
import { DEFAULT_TRACKER_LIST_URL } from '../../media/TrackerListModel';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { EdgeFades } from '../EdgeFades';
import { EmptyState } from '../EmptyState';
import { GlassSurface, immersiveMenuMaterial } from '../GlassSurface';
import { GroupCard, RowDivider } from '../GroupCard';
import { ListRow } from '../ListRow';
import { SheetDialog } from '../SheetDialog';
import { SymbolButton } from '../SymbolButton';
import { LocalTargetSheet } from '../home/LocalTargetSheet';
import { btSavedPlaylist } from '../home/HomePlayback';
import { CopyTransferStatus } from '../home/CopyTransferStatus';
import { CopyTransferView, EMPTY_COPY_TRANSFER } from '../../media/TransferCenterModel';
import { BtSourceInput, BtStreamPlayback, BtStreamSession, formatBtErrorMessage } from '../../media/BtStreamSession';
import { BtAddLinkDialog, BtManualAction, BtManualSource } from './BtAddLinkDialog';
import { BtBufferDialog } from './BtBufferDialog';
import { BtFilePickerDialog, BtPickMode } from './BtFilePickerDialog';
import { BtMoveStatus, BtTaskDetailDialog } from './BtTaskDetailDialog';
import { compareBtFilePaths } from './BtFileOrder';

const HEADER_VP: number = 52;

interface BtTargetChange {
  readonly taskId: string;
  readonly fileUris?: Array<string>;
}

interface BtLocalFile {
  readonly uri: string;
  readonly name: string;
  readonly sourcePath: string;
  readonly isVideo: boolean;
}

@CustomDialog
struct BtDownloadConfirmDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  title: string = '';
  message: string = '';
  actionLabel: string = '';
  fileCount: number = 0;
  danger: boolean = true;
  @State private deleteLocal: boolean = false;
  onConfirm: (deleteLocal: boolean) => void = () => {};

  build() {
    SheetDialog({
      title: this.title,
      panelMotion: true,
      primaryLabel: this.deleteLocal ? '删除任务和文件' : this.actionLabel,
      primaryTone: this.danger ? 'danger' : 'accent',
      onClose: (): void => this.controller.close(),
      onPrimary: (): void => {
        this.controller.close();
        this.onConfirm(this.deleteLocal);
      }
    }) {
      Text(this.message)
        .fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary).padding(Tokens.space2)
      if (this.fileCount > 0) {
        Row({ space: Tokens.space2 }) {
          Checkbox().select(this.deleteLocal).selectedColor(Tokens.danger)
            .accessibilityText('同时删除本地文件，共' + this.fileCount + '个')
            .onChange((checked: boolean): void => { this.deleteLocal = checked; })
          Text('同时删除本地文件（' + this.fileCount + ' 个）')
            .fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .onClick((): void => { this.deleteLocal = !this.deleteLocal; })
        }.width('100%')
        Text(this.deleteLocal ? '文件将永久删除，无法撤销。' : '仅移除下载记录，保留本地文件。')
          .fontSize(Tokens.fontCaption).fontColor(this.deleteLocal ? Tokens.danger : Tokens.textSecondary)
          .padding({ left: Tokens.space2, right: Tokens.space2 })
      }
    }
  }
}

@Component
export struct BtDownloadContent {
  @StorageProp('homeTopInsetVp') private topInset: number = 0;
  @StorageProp('homeBottomInsetVp') private bottomInset: number = 0;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @Prop showBack: boolean = false;
  @Prop showSidebarButton: boolean = false;
  @Prop tabBarInset: number = 0;
  @Prop folders: Array<SavedLocalFolder> = [];
  @StorageProp('networkCopyTransfer') private copyTransfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  @Prop defaultDownloadDirUri: string = '';
  @Prop trackerUrl: string = DEFAULT_TRACKER_LIST_URL;
  @Prop cacheLimitMb: number = 2048;
  @Prop rememberPosition: boolean = true;
  @Prop prebufferMb: number = 2;
  onPlay: (playback: BtStreamPlayback) => void = (playback: BtStreamPlayback): void => { void playback.stop(); };
  onBack: () => void = () => {};
  onShowSidebar: () => void = () => {};
  onPlayLocalFile: (uri: string, title: string, playlist: ReadonlyArray<MediaItem>) => void = () => {};
  @State private rows: Array<BtDownloadTaskView> = [];
  @State private fileVisibility: Map<string, boolean> = new Map<string, boolean>();
  @State private deletingTask: string = '';
  @State private deletionProgress: string = '';
  @State private query: string = '';
  @State private barHeight: number = 0;
  @State private pendingTarget: BtTargetChange | undefined = undefined;
  private manager: BtDownloadManager | undefined;
  private detailDialog: CustomDialogController | undefined;
  private confirmDialog: CustomDialogController | undefined;
  private targetDialog: CustomDialogController | undefined;
  private addLinkDialog: CustomDialogController | undefined;
  private pickerDialog: CustomDialogController | undefined;
  private bufferDialog: CustomDialogController | undefined;
  private session: BtStreamSession | undefined;
  private manualSource: BtSourceInput | undefined;
  private manualMetadata: TorrentMetadata | undefined;
  private manualIndices: Array<number> = [];
  private manualTitle: string = '';
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();
  private unsubscribe: (() => void) | undefined;
  private alive: boolean = false;

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.alive = true;
    this.barHeight = this.topInset + Tokens.space3 + HEADER_VP;
    const context: common.UIAbilityContext = this.context();
    const manager: BtDownloadManager = BtDownloadManager.get(context);
    this.manager = manager;
    this.rows = manager.list();
    this.unsubscribe = manager.subscribe((): void => { if (this.alive) this.rows = manager.list(); });
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.detailDialog?.close();
    this.confirmDialog?.close();
    this.targetDialog?.close();
    this.addLinkDialog?.close();
    this.pickerDialog?.close();
    this.bufferDialog?.close();
    this.cancelManual();
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  private cancelManual(): void {
    const active: BtStreamSession | undefined = this.session;
    this.session = undefined;
    this.manualSource = undefined;
    this.manualMetadata = undefined;
    this.manualIndices = [];
    this.manualTitle = '';
    if (active !== undefined) void active.stop();
  }

  private openAddLink(): void {
    this.addLinkDialog = new CustomDialogController({
      builder: BtAddLinkDialog({
        onSubmit: (source: BtManualSource, action: BtManualAction): void => this.pickManual(source, action)
      }),
      customStyle: true,
      alignment: DialogAlignment.Center
    });
    this.addLinkDialog.open();
  }

  private pickManual(source: BtManualSource, action: BtManualAction): void {
    this.cancelManual();
    this.manualTitle = source.title;
    const mode: BtPickMode = action === 'stream' ? 'play' : 'download';
    this.pickerDialog = new CustomDialogController({
      builder: BtFilePickerDialog({
        mode, defaultDirName: this.defaultDownloadDirUri ? displayNameFromUri(this.defaultDownloadDirUri) : '',
        taskTitle: source.title,
        load: async (): Promise<TorrentMetadata> => {
          const session: BtStreamSession = new BtStreamSession(this.context(), this.cacheLimitMb * 1024 * 1024, mode === 'download');
          this.session = session;
          try {
            const input: BtSourceInput = source.torrentBytes !== undefined ? { torrentBytes: source.torrentBytes } :
              (source.torrent && source.url !== undefined ? { torrentBytes: await MikanClient.downloadTorrent(source.url) }
                : { magnet: source.url });
            if (this.session !== session || !this.alive) throw new Error('BT_CANCELLED');
            const metadata: TorrentMetadata = await session.prepare(input, this.trackerUrl);
            if (this.session !== session || !this.alive) throw new Error('BT_CANCELLED');
            this.manualSource = input;
            this.manualMetadata = metadata;
            return metadata;
          } catch (error) {
            await session.stop();
            if (this.session === session) this.session = undefined;
            throw error as Error;
          }
        },
        peerCount: (): number => this.session?.status()?.numPeers ?? 0,
        onPickPlay: (index: number, title: string): void => this.startManualStream(index, title),
        onPickDownload: (indices: Array<number>, useDefault: boolean): void => {
          this.manualIndices = indices;
          const session: BtStreamSession | undefined = this.session;
          this.session = undefined;
          void session?.stop();
          void this.chooseManualTarget(useDefault);
        },
        onCancel: (): void => this.cancelManual()
      }),
      customStyle: true,
      alignment: DialogAlignment.Center,
      onWillDismiss: (dismissAction: DismissDialogAction): void => { this.cancelManual(); dismissAction.dismiss(); }
    });
    this.pickerDialog.open();
  }

  private startManualStream(index: number, title: string): void {
    const source: BtSourceInput | undefined = this.manualSource;
    const selected: TorrentFileInfo | undefined = this.manualMetadata?.files.find((file: TorrentFileInfo): boolean => file.index === index);
    if (source === undefined || selected === undefined) return;
    this.bufferDialog = new CustomDialogController({
      builder: BtBufferDialog({
        title,
        prebufferTargetBytes: this.prebufferMb * 1024 * 1024,
        start: async (): Promise<BtStreamPlayback> => {
          const current: BtStreamSession | undefined = this.session;
          const session: BtStreamSession = current ?? new BtStreamSession(this.context(), this.cacheLimitMb * 1024 * 1024);
          this.session = session;
          try {
            if (current === undefined) {
              const metadata: TorrentMetadata = await session.prepare(source, this.trackerUrl);
              if (this.session !== session || !this.alive) throw new Error('BT_CANCELLED');
              index = matchBtSelectedFiles([selected], metadata.files)[0].index;
            }
            return await session.start(index, this.rememberPosition, this.prebufferMb);
          } catch (error) {
            await session.stop();
            if (this.session === session) this.session = undefined;
            throw error as Error;
          }
        },
        status: () => this.session?.status(),
        onCancel: (): void => this.cancelManual(),
        onPlay: (playback: BtStreamPlayback): void => {
          this.session = undefined;
          this.manualSource = undefined;
          this.manualMetadata = undefined;
          this.onPlay(playback);
        }
      }),
      customStyle: true,
      alignment: DialogAlignment.Center,
      onWillDismiss: (dismissAction: DismissDialogAction): void => { this.cancelManual(); dismissAction.dismiss(); }
    });
    this.bufferDialog.open();
  }

  private async chooseManualTarget(useDefault: boolean): Promise<void> {
    if (!this.alive) return;
    if (useDefault && this.defaultDownloadDirUri !== '') {
      await this.enqueueManual(this.defaultDownloadDirUri);
      return;
    }
    this.targetDialog = new CustomDialogController({
      builder: LocalTargetSheet({
        title: '选择保存位置',
        folders: this.folders,
        onClose: (): void => this.cancelManual(),
        onSelect: (uri?: string): void => { void this.enqueueManual(uri); }
      }),
      customStyle: true,
      alignment: DialogAlignment.Center,
      onWillDismiss: (dismissAction: DismissDialogAction): void => { this.cancelManual(); dismissAction.dismiss(); }
    });
    this.targetDialog.open();
  }

  private async enqueueManual(selectedUri?: string): Promise<void> {
    const source: BtSourceInput | undefined = this.manualSource;
    const fileIndices: Array<number> = this.manualIndices;
    if (source === undefined || fileIndices.length === 0) return;
    const context: common.UIAbilityContext = this.context();
    let folder: PickedLocalFolder | undefined;
    try {
      if (selectedUri === undefined) {
        folder = await this.localFolders.pickWritableFolder(context);
      } else {
        await this.localFolders.writablePath(selectedUri);
        folder = { uri: selectedUri, title: this.folders.find((entry: SavedLocalFolder): boolean =>
          entry.uri === selectedUri)?.title ?? displayNameFromUri(selectedUri) };
      }
    } catch (error) {
      if (this.alive && this.manualSource === source) {
        const message = (error as Error).message === 'FOLDER_PERMISSION_FAILED' ?
          '目录不可写，请重新选择并授权' : '无法访问所选目录，请重新选择';
        this.getUIContext().getPromptAction().showToast({ message });
        void this.chooseManualTarget(false);
      }
      return;
    }
    if (!(this.alive && this.manualSource === source)) return;
    if (folder === undefined) {
      void this.chooseManualTarget(false);
      return;
    }
    const selected = new Set<number>(fileIndices);
    const selectedFiles: Array<TorrentFileInfo> = this.manualMetadata?.files.filter(
      (file: TorrentFileInfo): boolean => selected.has(file.index)) ?? [];
    const infoHash: string | undefined = this.manualMetadata?.infoHash;
    const title: string = this.manualTitle || this.manualMetadata?.name.trim() ||
      (selectedFiles[0] !== undefined ? sanitizeTorrentFileName(selectedFiles[0].path) : '') || 'BT 下载任务';
    this.cancelManual();
    try {
      await BtDownloadManager.get(context).enqueue({
        magnet: source.magnet, torrentBytes: source.torrentBytes, title, fileIndices,
        selectedFiles, infoHash, targetDirUri: folder.uri, targetFolderName: folder.title, trackerUrl: this.trackerUrl
      });
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '已加入下载队列' });
    } catch (error) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: formatBtErrorMessage(error as Error) });
    }
  }

  private openTaskTarget(taskId: string, fileUris?: Array<string>): void {
    if (this.pendingTarget !== undefined) return;
    const detail = this.manager?.detail(taskId);
    if (detail && fileUris && detail.savedFiles.some((file: BtSavedDownloadFile): boolean =>
      !file.verified && fileUris.includes(file.uri))) {
      this.reviewLegacy(detail.task, fileUris);
      return;
    }
    const target: BtTargetChange = { taskId, fileUris };
    this.targetDialog = new CustomDialogController({
      builder: LocalTargetSheet({
        title: fileUris === undefined ? '更改保存目录' : '移动到其他目录',
        currentPath: fileUris?.length === 1 ?
          detail?.savedFiles.find((file: BtSavedDownloadFile): boolean => file.uri === fileUris[0])?.directoryPath ?? '' :
          detail?.path ?? '',
        folders: this.folders,
        onSelect: (destUri?: string): void => { void this.applyTaskTarget(target, destUri); }
      }),
      customStyle: true,
      alignment: DialogAlignment.Center
    });
    this.targetDialog.open();
  }

  private openConfirmation(title: string, message: string, actionLabel: string,
    onConfirm: (deleteLocal: boolean) => void, fileCount: number = 0, danger: boolean = true): void {
    this.confirmDialog = new CustomDialogController({
      builder: BtDownloadConfirmDialog({ title, message, actionLabel, onConfirm, fileCount, danger }),
      customStyle: true,
      alignment: DialogAlignment.Center
    });
    this.confirmDialog.open();
  }

  private confirmDeleteFile(taskId: string, uri: string): void {
    this.openConfirmation('删除本地文件？', `将永久删除「${this.fileName(uri)}」，此操作无法撤销。`, '删除',
      (): void => { void this.deleteCompletedFile(taskId, uri, true); });
  }

  private confirmCancel(row: BtDownloadTaskView): void {
    const label: string = row.state === 'error' ? '移除任务' : '取消下载';
    this.openConfirmation(label + '？', `「${row.title}」将从下载列表移除，已保存的本地文件会保留。`, label,
      (): void => { void this.manager?.cancel(row.taskId); });
  }

  private confirmClearCompleted(row?: BtDownloadTaskView): void {
    const title: string = row ? '删除整个任务？' : '清除已完成记录？';
    const message: string = row ? `「${row.title}」` : '已保存的本地文件会保留。';
    this.openConfirmation(title, message, row ? '删除任务' : '清除记录', (deleteLocal: boolean): void => {
      if (row !== undefined && deleteLocal) {
        void this.deleteTaskFiles(row);
        return;
      }
      if (this.manager?.clearCompleted(row?.taskId) === false) {
        this.getUIContext().getPromptAction().showToast({ message: '正在处理文件，请稍后再试' });
      }
    }, row?.savedLocalPaths.length ?? 0);
  }

  private async deleteTaskFiles(row: BtDownloadTaskView): Promise<void> {
    const manager = this.manager;
    if (manager === undefined || this.deletingTask) return;
    this.deletingTask = row.taskId;
    let deleted = 0;
    let missing = 0;
    let failed = 0;
    let historyFailures = 0;
    let reason = '';
    try {
      for (const uri of row.savedLocalPaths) {
        this.deletionProgress = '正在删除 ' + (deleted + missing + failed + historyFailures + 1) + '/' + row.savedLocalPaths.length;
        try {
          const result = await manager.removeCompletedFile(row.taskId, uri, true);
          if (result === 'missing') missing++;
          else deleted++;
        } catch (error) {
          if ((error as Error).message === 'BT_HISTORY_FAILED') {
            historyFailures++;
            continue;
          }
          failed++;
          if (!reason) reason = formatBtErrorMessage(error as Error);
        }
      }
      if (!this.alive) return;
      const summary = `已删除 ${deleted} 个文件` + (missing ? `，${missing} 个已不存在` : '') +
        (historyFailures ? `，另有 ${historyFailures} 个文件已处理但观看记录清理失败` : '');
      if (failed) {
        this.getUIContext().showAlertDialog({ title: '部分文件未删除',
          message: summary + `，保留 ${failed} 条记录。\n` + reason, confirm: { value: '知道了', action: () => {} } });
      } else this.getUIContext().getPromptAction().showToast({ message: summary });
    } finally {
      this.deletingTask = '';
      this.deletionProgress = '';
    }
  }

  private async retryDownload(taskId: string): Promise<void> {
    if (await this.manager?.retry(taskId) === false && this.alive) {
      this.getUIContext().getPromptAction().showToast({ message: '暂时无法重试，请重新添加资源' });
    }
  }

  private async deleteCompletedFile(taskId: string, uri: string, deleteLocal: boolean): Promise<void> {
    try {
      const result = await this.manager?.removeCompletedFile(taskId, uri, deleteLocal);
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: result === 'missing' ? '文件已不存在，已清理记录' :
          deleteLocal ? '已删除本地文件' : '已移除下载记录' });
      }
    } catch (error) {
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: formatBtErrorMessage(error as Error) });
      }
    }
  }

  private async applyTaskTarget(target: BtTargetChange, selectedUri?: string): Promise<void> {
    const manager: BtDownloadManager | undefined = this.manager;
    if (manager === undefined || this.pendingTarget !== undefined) return;
    const context: common.UIAbilityContext = this.context();
    this.pendingTarget = target;
    try {
      const folder = selectedUri === undefined ? await this.localFolders.pickWritableFolder(context) :
        this.folders.find((entry: SavedLocalFolder): boolean => entry.uri === selectedUri);
      if (folder === undefined || !this.alive) return;
      let message: string;
      if (target.fileUris === undefined) {
        const changed: boolean = await manager.changeTargetDirectory(target.taskId, folder.uri, folder.title);
        message = changed ? '保存目录已更新' : '任务状态已变化，无法更改保存目录';
      } else {
        const uris: Array<string> = target.fileUris;
        this.openConfirmation('确认移动文件？', `目标目录\n${new fileUri.FileUri(folder.uri).path}\n\n保留子目录结构，跳过已在目标位置的文件，同名文件自动改名。`,
          '移动', (): void => { void this.moveFiles(manager, target.taskId, uris, folder.uri); }, 0, false);
        return;
      }
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message });
    } catch (error) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: formatBtErrorMessage(error as Error) });
    } finally {
      this.pendingTarget = undefined;
    }
  }

  private async moveFiles(manager: BtDownloadManager, taskId: string, uris: Array<string>, destination: string): Promise<void> {
    this.pendingTarget = { taskId, fileUris: uris };
    try {
      const result = await manager.moveFilesWithResult(taskId, uris, destination);
      if (!this.alive) return;
      const summary = `已移动 ${result.moved} 个` + (result.skipped ? `，已跳过 ${result.skipped} 个` : '');
      if (result.cancelled) {
        this.getUIContext().getPromptAction().showToast({ message: '移动已取消，' + summary });
      } else if (result.error && result.remainingUris.length > 0) {
        const reauthorize = result.error === 'FOLDER_PERMISSION_FAILED' || result.error === 'BT_NO_SPACE';
        const failure = result.failed.length ? '\n' + result.failed[0] : '';
        this.openConfirmation('移动未完成', summary + `，未移动 ${result.remainingUris.length} 个。` + failure + '\n' + formatBtErrorMessage(result.error),
          reauthorize ? '重新选择目录' : '重试未移动项', (): void => {
            if (reauthorize) this.openTaskTarget(taskId, result.remainingUris);
            else void this.moveFiles(manager, taskId, result.remainingUris, destination);
          }, 0, false);
      } else {
        this.getUIContext().getPromptAction().showToast({ message: result.error ? formatBtErrorMessage(result.error) :
          result.moved === 0 ? '文件已在目标位置' : summary });
      }
    } catch (error) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: formatBtErrorMessage(error as Error) });
    } finally {
      this.pendingTarget = undefined;
    }
  }

  private showDetail(row: BtDownloadTaskView): void {
    this.detailDialog = new CustomDialogController({
      builder: BtTaskDetailDialog({
        taskId: row.taskId, title: row.title,
        onCancelMove: (): void => { this.manager?.cancelMove(row.taskId); },
        onChangeTarget: (): void => this.openTaskTarget(row.taskId),
        onMove: (uris: Array<string>): void => this.openTaskTarget(row.taskId, uris)
      }),
      customStyle: true, alignment: DialogAlignment.Center
    });
    this.detailDialog.open();
  }

  private activeRows(waiting: boolean = false): Array<BtDownloadTaskView> {
    return this.rows.filter((row: BtDownloadTaskView): boolean => row.state !== 'completed' &&
      (row.state === 'paused' || row.state === 'error' || row.state === 'queued') === waiting);
  }

  private completedRows(): Array<BtDownloadTaskView> {
    return this.rows.filter((row: BtDownloadTaskView): boolean => row.state === 'completed' && !row.move &&
      row.title.toLowerCase().includes(this.query.trim().toLowerCase()));
  }

  private hasRunningTasks(): boolean {
    return this.rows.some((row: BtDownloadTaskView): boolean => row.state === 'queued' || row.state === 'downloading');
  }

  private hasToggleableTasks(): boolean {
    return this.hasRunningTasks() || this.rows.some((row: BtDownloadTaskView): boolean => row.state === 'paused');
  }

  private toggleAllDownloads(): void {
    if (this.hasRunningTasks()) {
      for (const row of this.rows) this.manager?.pause(row.taskId);
    } else {
      for (const row of this.rows) this.manager?.resume(row.taskId);
    }
  }

  private status(row: BtDownloadTaskView): string {
    const pct: number = Math.floor(row.progress * 100);
    if (row.state === 'paused') return `已暂停 · ${pct}%`;
    if (row.state === 'queued') return '等待下载';
    if (row.state === 'copying') return '正在保存到本地目录…';
    if (row.state === 'error') return row.errorMessage ?? '下载未完成';
    return `${pct}% · ${formatSize(row.downloadRate)}/s · ${row.numPeers} 节点`;
  }

  private fileName(uri: string): string {
    try {
      return sanitizeTorrentFileName(decodeURIComponent(uri));
    } catch (_) {
      return sanitizeTorrentFileName(uri);
    }
  }

  private localFiles(taskId: string): Array<BtLocalFile> {
    const detail: BtDownloadTaskDetail | undefined = this.manager?.detail(taskId);
    return (detail?.savedFiles ?? []).map((saved: BtSavedDownloadFile): BtLocalFile => {
      const file: TorrentFileInfo | undefined = detail?.files.find((entry: TorrentFileInfo): boolean => entry.index === saved.fileIndex);
      const name: string = file === undefined ? this.fileName(saved.uri) : (file.path.split(/[\\/]/).pop() ?? '');
      return { uri: saved.uri, name, sourcePath: file?.path ?? saved.relativePath,
        isVideo: file?.isVideo ?? hasSupportedVideoSuffix(name) };
    }).sort((a: BtLocalFile, b: BtLocalFile): number => compareBtFilePaths(a.sourcePath, b.sourcePath));
  }

  private playLocalFile(taskId: string, uri: string): void {
    const playlist: Array<MediaItem> = btSavedPlaylist(this.manager?.detail(taskId), uri);
    const selected: MediaItem | undefined = playlist.find((file: MediaItem): boolean => file.uri === uri);
    if (selected !== undefined) this.onPlayLocalFile(uri, selected.title, playlist);
  }

  private movingFile(uri: string): boolean {
    return this.pendingTarget?.fileUris?.includes(uri) === true;
  }

  @Builder private header() {
    Row({ space: Tokens.space3 }) {
      if (this.showBack || this.showSidebarButton) {
        Row() {
          GlassSurface({ radius: HEADER_VP / 2, interactive: true, translucent: true, fillHeight: true }) {
            Row() {
              SymbolGlyph(this.showBack ? $r('sys.symbol.arrowshape_left_fill') : $r('sys.symbol.list_bullet_square_fill'))
                .fontSize(20).fontColor([Tokens.text])
            }
            .width('100%').height('100%').justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
            .accessibilityText(this.showBack ? '返回 BT 搜索' : '显示侧栏')
            .onClick((): void => { if (this.showBack) this.onBack(); else this.onShowSidebar(); })
          }
        }
        .width(HEADER_VP).height(HEADER_VP).flexShrink(0)
          .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
            .combine(TransitionEffect.scale({ x: 0.85, y: 0.85 }).animation({ curve: Motion.springPanel })))
      }
      GlassSurface({ radius: HEADER_VP / 2, interactive: true, translucent: true, fitWidth: true }) {
        Row() {
          Text('下载管理').fontSize(Tokens.fontTitle).fontColor(Tokens.text).fontWeight(FontWeight.Medium)
        }.height(HEADER_VP).padding({ left: Tokens.space4, right: Tokens.space4 })
      }
      Blank()
      if (this.completedRows().length > 0) {
        GlassSurface({ radius: HEADER_VP / 2, interactive: true, translucent: true, fitWidth: true }) {
          Button('清除已完成记录', { type: ButtonType.Capsule })
            .fontSize(Tokens.fontCaption).fontColor(Tokens.accent).height(HEADER_VP)
            .backgroundColor(Color.Transparent).enabled(this.pendingTarget === undefined && !this.deletingTask && !this.query)
            .onClick((): void => this.confirmClearCompleted())
        }
      }
      Row() {
        GlassSurface({ radius: HEADER_VP / 2, interactive: true, translucent: true, fillHeight: true }) {
          Row() {
            SymbolGlyph($r('sys.symbol.plus_square_fill')).fontSize(22).fontColor([Tokens.text])
          }
          .width('100%').height('100%').justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
          .accessibilityText('添加 BT 链接或种子')
          .onClick((): void => this.openAddLink())
        }
      }
      .width(HEADER_VP).height(HEADER_VP).flexShrink(0)
    }
    .width('100%').padding({ left: Tokens.space3, right: Tokens.space3, top: this.topInset + Tokens.space3 })
    .onAreaChange((_old: Area, area: Area): void => { this.barHeight = Number(area.height); })
    .zIndex(2)
  }

  @Builder private taskRow(row: BtDownloadTaskView) {
    Column({ space: 10 }) {
      Row({ space: Tokens.space2 }) {
        Text(row.title)
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.text)
          .fontWeight(FontWeight.Medium)
          .lineHeight(20)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .constraintSize({ minHeight: Tokens.touchMin })
          .accessibilityText('详情：' + row.title).onClick((): void => this.showDetail(row))
        Row({ space: Tokens.space1 }) {
          if (row.state === 'paused') {
            SymbolButton({ symbol: $r('sys.symbol.play_fill'), a11yLabel: '继续下载', onTap: (): void => this.manager?.resume(row.taskId) })
          } else if (row.state === 'downloading' || row.state === 'queued') {
            SymbolButton({ symbol: $r('sys.symbol.pause_fill'), a11yLabel: '暂停下载', onTap: (): void => this.manager?.pause(row.taskId) })
          } else if (row.state === 'error') {
            SymbolButton({ symbol: $r('sys.symbol.arrow_clockwise_circle_fill'), a11yLabel: '重试下载',
              onTap: (): void => { void this.retryDownload(row.taskId); } })
          }
          SymbolButton({
            symbol: $r('sys.symbol.xmark_circle_fill'),
            a11yLabel: row.state === 'error' ? '移除任务' : '取消下载',
            onTap: (): void => this.confirmCancel(row)
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column({ space: 10 }) {
        if (row.state !== 'error') {
          Progress({ value: row.progress * 100, total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(6)
            .color(row.state === 'paused' ? Tokens.textSecondary : Tokens.accent)
            .backgroundColor(Tokens.surface)
        }

        Row({ space: Tokens.space2 }) {
          Text(this.status(row))
            .fontSize(Tokens.fontCaption)
            .fontColor(row.state === 'error' ? Tokens.danger : Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.folder_fill'))
              .fontSize(12)
              .fontColor([Tokens.textSecondary])
            Text(row.targetFolderName)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .constraintSize({ maxWidth: 160 })
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .onClick((): void => this.showDetail(row))

      if (row.savedLocalPaths.length > 0) {
        Button(this.filesVisible(row) ? '收起文件' : '展开 ' + row.savedLocalPaths.length + ' 个文件')
          .height(44).fontColor(Tokens.accent).backgroundColor(Color.Transparent)
          .onClick((): void => this.toggleFiles(row))
      }
      if (this.filesVisible(row)) {
        Column({ space: 2 }) {
          ForEach(this.localFiles(row.taskId), (file: BtLocalFile) => {
            ListRow({
              title: file.name,
              symbol: file.isVideo ? $r('sys.symbol.play_fill') : undefined,
              detail: file.isVideo ? undefined : '附件',
              onTap: (): void => { if (file.isVideo) this.playLocalFile(row.taskId, file.uri); }
            })
          }, (file: BtLocalFile): string => file.uri)
        }
        .width('100%')
        .padding({ top: 4 })
      }
    }
    .width('100%')
    .padding({ left: Tokens.space4, right: Tokens.space4, top: 14, bottom: 14 })
  }

  private filesVisible(row: BtDownloadTaskView): boolean {
    return this.fileVisibility.get(row.taskId) ?? row.savedLocalPaths.length === 1;
  }

  private toggleFiles(row: BtDownloadTaskView): void {
    this.fileVisibility.set(row.taskId, !this.filesVisible(row));
  }

  private completedSummary(row: BtDownloadTaskView): string {
    const detail = this.manager?.detail(row.taskId);
    const size = detail && detail.savedBytes > 0 ? ' · ' + formatSize(detail.savedBytes) : '';
    const folder = detail?.path.split('/').pop() || '多个目录';
    return row.savedLocalPaths.length + ' 个文件' + size + ' · ' + folder;
  }

  private reviewLegacy(row: BtDownloadTaskView, pendingMove?: Array<string>): void {
    const manager = this.manager;
    if (!manager) return;
    const files = manager.detail(row.taskId)?.savedFiles.filter((file: BtSavedDownloadFile): boolean =>
      !file.verified && (!pendingMove || pendingMove.includes(file.uri))) ?? [];
    const paths = files.map((file: BtSavedDownloadFile): string => file.path).join('\n');
    this.openConfirmation('核对旧任务文件', '请核对下列路径。仅当确认仍是原下载文件时才关联，关联后可移动或删除。\n\n' + paths,
      '确认关联 ' + files.length + ' 个文件', (): void => { void this.linkFiles(manager, row.taskId, files, pendingMove); }, 0, false);
  }

  private async linkFiles(manager: BtDownloadManager, taskId: string, files: Array<BtSavedDownloadFile>,
    pendingMove?: Array<string>): Promise<void> {
    let linked = 0;
    let reason = '';
    for (const file of files) {
      try {
        await manager.confirmLegacyFile(taskId, file.uri);
        linked++;
      } catch (error) {
        reason = formatBtErrorMessage(error as Error);
      }
    }
    if (!this.alive) return;
    if (pendingMove && linked === files.length) this.openTaskTarget(taskId, pendingMove);
    else this.getUIContext().getPromptAction().showToast({ message: `已关联 ${linked}/${files.length} 个文件。 ` + reason });
  }

  @Builder private completedMenu(row: BtDownloadTaskView) {
    Menu() {
      MenuItem({ content: '任务详情' }).onClick((): void => this.showDetail(row))
      MenuItem({ content: '修改保存目录' }).onClick((): void => this.openTaskTarget(row.taskId, row.savedLocalPaths))
      if (this.manager?.detail(row.taskId)?.savedFiles.some((file: BtSavedDownloadFile): boolean => !file.verified)) {
        MenuItem({ content: '核对旧任务文件' }).onClick((): void => this.reviewLegacy(row))
      }
      MenuItem({ content: '删除任务' }).contentFontColor(Tokens.danger)
        .onClick((): void => this.confirmClearCompleted(row))
    }
  }

  @Builder private completedFileMenu(taskId: string, file: BtLocalFile) {
    Menu() {
      if (file.isVideo) MenuItem({ content: '播放' }).onClick((): void => this.playLocalFile(taskId, file.uri))
      MenuItem({ content: '移动到…' }).onClick((): void => this.openTaskTarget(taskId, [file.uri]))
      MenuItem({ content: '移除记录' }).onClick((): void => {
        this.openConfirmation('移除文件记录？', '本地文件会保留。', '移除记录',
          (): void => { void this.deleteCompletedFile(taskId, file.uri, false); }, 0, false);
      })
      MenuItem({ content: '删除本地文件' }).contentFontColor(Tokens.danger)
        .onClick((): void => this.confirmDeleteFile(taskId, file.uri))
    }
  }

  @Builder private completedFileRow(taskId: string, file: BtLocalFile) {
    Row({ space: Tokens.space1 }) {
      Column() {
        ListRow({
          title: file.name,
          symbol: file.isVideo ? $r('sys.symbol.play_fill') : undefined,
          detail: file.sourcePath.split(/[\\/]/).slice(0, -1).join(' / ') || (file.isVideo ? undefined : '附件'),
          onTap: (): void => { if (file.isVideo) this.playLocalFile(taskId, file.uri); }
        })
      }.layoutWeight(1)
      if (this.movingFile(file.uri)) {
        Row() {
          LoadingProgress().width(18).height(18).color(Tokens.accent)
        }.width(Tokens.touchMin).height(Tokens.touchMin).margin({ right: Tokens.space2 })
          .justifyContent(FlexAlign.Center).accessibilityText('正在移动文件')
      } else {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.more_fill')).fontSize(18).fontColor([Tokens.textSecondary])
        }
        .width(Tokens.touchMin).height(Tokens.touchMin).backgroundColor(Color.Transparent)
        .margin({ right: Tokens.space2 }).accessibilityText('文件操作').enabled(this.pendingTarget === undefined)
        .bindMenu(this.completedFileMenu(taskId, file), {
          placement: Placement.BottomRight,
          systemMaterial: immersiveMenuMaterial(this.materialEnabled)
        })
      }
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  @Builder private floatingToggleAction() {
    if (this.hasToggleableTasks()) {
      Column() {
        GlassSurface({ radius: 24, interactive: true, translucent: true, fitWidth: true }) {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph(this.hasRunningTasks() ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
              .fontSize(16)
              .fontColor([Tokens.accent])
            Text(this.hasRunningTasks() ? '全部暂停' : '全部继续')
              .fontSize(Tokens.fontBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
          }
          .height(48)
          .padding({ left: Tokens.space5, right: Tokens.space5 })
          .alignItems(VerticalAlign.Center)
          .accessibilityText(this.hasRunningTasks() ? '全部暂停' : '全部继续')
          .onClick((): void => this.toggleAllDownloads())
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .alignItems(HorizontalAlign.Center)
      .padding({ bottom: this.bottomInset + this.tabBarInset + Tokens.space4 })
      .hitTestBehavior(HitTestMode.Transparent)
      .zIndex(2)
      .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
        .combine(TransitionEffect.translate({ y: 16 }).animation({ curve: Motion.springPanel })))
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.Top }) {
        Scroll() {
            Column({ space: Tokens.space4 }) {
              if (this.copyTransfer.active) {
                GroupCard({ header: '局域网复制' }) {
                  CopyTransferStatus()
                }
              }
              if (this.rows.length === 0 && !this.copyTransfer.active) {
                EmptyState({ symbol: $r('sys.symbol.arrow_down_to_line_circle_fill'), title: '暂无传输任务',
                  actionLabel: '去搜索资源', onAction: (): void => this.onBack() })
              }
              ForEach(this.rows.filter((row: BtDownloadTaskView): boolean => row.move !== undefined),
                (row: BtDownloadTaskView) => {
                  if (row.move !== undefined) {
                    GroupCard({ header: '文件移动' }) {
                      BtMoveStatus({ move: row.move, onCancel: (): void => { this.manager?.cancelMove(row.taskId); } })
                    }
                  }
                }, (row: BtDownloadTaskView): string => row.taskId + JSON.stringify(row.move))
              if (this.activeRows().length > 0) {
                GroupCard({ header: '进行中' }) {
                  ForEach(this.activeRows(),
                    (row: BtDownloadTaskView, index: number) => {
                      this.taskRow(row);
                      if (index < this.activeRows().length - 1) RowDivider();
                    },
                    (row: BtDownloadTaskView): string =>
                      `${row.taskId}|${row.state}|${Math.round(row.progress * 1000)}|${row.downloadRate}|${row.numPeers}|${row.savedLocalPaths.length}`)
                }
              }
              if (this.activeRows(true).length > 0) {
                GroupCard({ header: '等待与异常' }) {
                  ForEach(this.activeRows(true), (row: BtDownloadTaskView, index: number) => {
                    this.taskRow(row)
                    if (index < this.activeRows(true).length - 1) RowDivider()
                  }, (row: BtDownloadTaskView): string => row.taskId + row.state + row.targetFolderName + row.errorMessage)
                }
              }
              if (this.query.length > 0 || this.completedRows().length >= 8) {
                Search({ value: this.query, placeholder: '搜索已完成任务' })
                  .onChange((value: string): void => { this.query = value; })
                if (this.completedRows().length === 0) {
                  Text('没有匹配的已完成任务').fontColor(Tokens.textSecondary)
                }
              }
              if (this.completedRows().length > 0) {
                GroupCard({ header: '已完成' }) {
                  ForEach(this.completedRows(),
                    (row: BtDownloadTaskView, rowIndex: number) => {
                      Row() {
                        Column() {
                          ListRow({ title: row.title, detail: this.deletingTask === row.taskId ?
                            this.deletionProgress : this.completedSummary(row),
                            onTap: (): void => this.showDetail(row) })
                        }.layoutWeight(1)
                        if (row.savedLocalPaths.length > 0) {
                          Button(this.filesVisible(row) ? '收起' : '展开')
                            .height(44).fontColor(Tokens.accent).backgroundColor(Color.Transparent)
                            .onClick((): void => this.toggleFiles(row))
                        }
                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.more_fill')).fontSize(18).fontColor([Tokens.text])
                        }.width(Tokens.touchMin).height(Tokens.touchMin).margin({ right: Tokens.space2 })
                          .backgroundColor(Color.Transparent).accessibilityText('任务操作：' + row.title)
                          .bindMenu(this.completedMenu(row), { placement: Placement.BottomRight,
                            systemMaterial: immersiveMenuMaterial(this.materialEnabled) })
                      }.width('100%').enabled(!this.deletingTask)
                      if (this.deletingTask !== row.taskId && this.filesVisible(row)) {
                        ForEach(this.localFiles(row.taskId), (file: BtLocalFile) => {
                          RowDivider()
                          this.completedFileRow(row.taskId, file)
                        }, (file: BtLocalFile): string => file.uri)
                      }
                      if (rowIndex < this.completedRows().length - 1) RowDivider()
                    }, (row: BtDownloadTaskView): string => row.taskId + ':' + row.savedLocalPaths.join('|') + ':' +
                      row.targetFolderName)
                }
              }
            }
            .width('100%')
            .padding({ left: Tokens.space4, right: Tokens.space4, top: this.barHeight + Tokens.space2,
              bottom: this.bottomInset + this.tabBarInset + Tokens.space4 + (this.hasToggleableTasks() ? 68 : 0) })
          }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
            .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
              .combine(TransitionEffect.translate({ y: 12 }).animation({ curve: Motion.springPanel })))
        EdgeFades({ topInset: this.topInset, bottomInset: this.bottomInset + this.tabBarInset })
      }.width('100%').height('100%')
      this.header()
      this.floatingToggleAction()
    }.width('100%').height('100%').backgroundColor(Tokens.bg)
  }
}
