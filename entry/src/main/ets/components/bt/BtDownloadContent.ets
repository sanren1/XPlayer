import { TouchFeedback } from '../TouchFeedback';
import type { MaterialLevelOption } from '../../data/PreferencesModel';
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
import { formatEta } from '../../media/CopyRate';
import { DEFAULT_TRACKER_LIST_URL } from '../../media/TrackerListModel';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { EdgeFades } from '../EdgeFades';
import { EmptyState } from '../EmptyState';
import { GlassSurface, ImmersivePressSurface, immersiveMenuMaterial, TouchLightButton } from '../GlassSurface';
import { GroupCard } from '../GroupCard';
import { ListRow } from '../ListRow';
import { SheetDialog } from '../SheetDialog';
import { LocalTargetSheet } from '../home/LocalTargetSheet';
import { btSavedPlaylist } from '../home/HomePlayback';
import { CopyTransferStatus } from '../home/CopyTransferStatus';
import { CopyTransferView, EMPTY_COPY_TRANSFER } from '../../media/TransferCenterModel';
import { NetworkCopyQueue } from '../../media/NetworkCopyQueue';
import type { ResumableCopyTaskView } from '../../media/ResumableCopyModel';
import { BtSourceInput, BtStreamPlayback, BtStreamSession, formatBtErrorMessage } from '../../media/BtStreamSession';
import { BtAddLinkDialog, BtManualAction, BtManualSource } from './BtAddLinkDialog';
import { BtBufferDialog } from './BtBufferDialog';
import { BtFilePickerDialog, BtPickMode } from './BtFilePickerDialog';
import { BtMoveStatus, BtTaskDetailDialog } from './BtTaskDetailDialog';
import { compareBtFilePaths } from './BtFileOrder';

const HEADER_VP: number = 52;
const rememberedFileVisibility: Map<string, boolean> = new Map<string, boolean>();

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

interface ActiveStreamVideoItem {
  readonly index: number;
  readonly name: string;
  readonly playable: boolean;
  readonly progressText: string;
}

@Component
struct ActiveStreamVideoRow {
  @Prop item: ActiveStreamVideoItem = { index: 0, name: '', playable: false, progressText: '' };
  @Prop showDivider: boolean = false;
  @Prop disabled: boolean = false;
  onPlay: () => void = () => {};

  build() {
    Column() {
      if (this.showDivider) {
        Divider().strokeWidth(0.5).color(Tokens.separator).margin({ left: Tokens.space3, right: Tokens.space3 })
      }
      Row({ space: Tokens.space2 }) {
        SymbolGlyph($r('sys.symbol.play_fill'))
          .fontSize(14)
          .fontColor([this.item.playable ? Tokens.accent : Tokens.textSecondary])
        Text(this.item.name)
          .fontSize(Tokens.fontCaption)
          .fontColor(this.item.playable ? Tokens.text : Tokens.textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.item.progressText)
          .fontSize(Tokens.fontCaption)
          .fontColor(this.item.playable ? Tokens.accent : Tokens.textSecondary)
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: Tokens.space3, right: Tokens.space3 })
      .opacity(this.item.playable ? 1 : 0.45)
      .enabled(this.item.playable && !this.disabled)
      .accessibilityText(this.item.playable ? ('播放 ' + this.item.name) : (this.item.name + '，' + this.item.progressText))
      .onClick((): void => {
        if (this.item.playable) {
          this.onPlay();
        }
      })
    }.width('100%')
  }
}

type BtDownloadSection = 'active' | 'completed';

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
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @Prop showBack: boolean = false;
  @Prop showSidebarButton: boolean = false;
  @Prop narrow: boolean = false;
  @Prop tabBarInset: number = 0;
  @Prop folders: Array<SavedLocalFolder> = [];
  @StorageProp('networkCopyQueue') private copyQueue: Array<ResumableCopyTaskView> = [];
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
  @State private activeVideoVisibility: Map<string, boolean> = new Map<string, boolean>();
  @State private activeSectionExpanded: boolean = true;
  @State private completedSectionExpanded: boolean = true;
  @State private openingStreamTaskId: string = '';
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
  private manualKeepRootFolder: boolean = true;
  private manualTitle: string = '';
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();
  private unsubscribe: (() => void) | undefined;
  private alive: boolean = false;
  private touchFeedback?: TouchFeedback;
  private rowById: Map<string, BtDownloadTaskView> = new Map<string, BtDownloadTaskView>();
  private cachedActiveRows: Array<BtDownloadTaskView> = [];
  private cachedCompletedRows: Array<BtDownloadTaskView> = [];
  private cachedMoveRows: Array<BtDownloadTaskView> = [];
  private cachedCompletedQuery: string = '';
  private cachedRowsRef: Array<BtDownloadTaskView> | undefined = undefined;
  private localFilesCache: Map<string, CachedLocalFiles> = new Map<string, CachedLocalFiles>();

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private updateRows(next: Array<BtDownloadTaskView>): void {
    this.rows = next;
    this.rebuildRowCaches();
  }

  private rebuildRowCaches(): void {
    const byId: Map<string, BtDownloadTaskView> = new Map<string, BtDownloadTaskView>();
    const active: Array<BtDownloadTaskView> = [];
    const completed: Array<BtDownloadTaskView> = [];
    const moves: Array<BtDownloadTaskView> = [];
    const q: string = this.query.trim().toLowerCase();
    for (const row of this.rows) {
      byId.set(row.taskId, row);
      if (row.move !== undefined) moves.push(row);
      if (row.state !== 'completed') {
        active.push(row);
      } else if (!row.move && (q.length === 0 || row.title.toLowerCase().includes(q))) {
        completed.push(row);
      }
    }
    this.rowById = byId;
    this.cachedActiveRows = active;
    this.cachedCompletedRows = completed;
    this.cachedMoveRows = moves;
    this.cachedCompletedQuery = q;
    this.cachedRowsRef = this.rows;
  }

  aboutToAppear(): void {
    this.alive = true;
    this.touchFeedback = new TouchFeedback(this.getUIContext());
    this.fileVisibility = new Map<string, boolean>(rememberedFileVisibility);
    this.barHeight = this.topInset + Tokens.space3 + HEADER_VP;
    const context: common.UIAbilityContext = this.context();
    this.manager = BtDownloadManager.get(context);
    void NetworkCopyQueue.get(context).ensureLoaded();
    this.observeRows(true);
  }

  private observeRows(visible: boolean): void {
    if (!visible) {
      this.unsubscribe?.();
      this.unsubscribe = undefined;
      return;
    }
    const manager: BtDownloadManager | undefined = this.manager;
    if (!this.alive || manager === undefined || this.unsubscribe !== undefined) return;
    this.rows = manager.list();
    this.rebuildRowCaches?.();
    this.unsubscribe = manager.subscribe((): void => {
      if (this.alive) {
        this.rows = manager.list();
        this.rebuildRowCaches?.();
      }
    });
  }

  private persistFileVisibility(): void {
    this.fileVisibility.forEach((visible: boolean, taskId: string): void => {
      rememberedFileVisibility.set(taskId, visible);
    });
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.persistFileVisibility();
    this.detailDialog?.close();
    this.confirmDialog?.close();
    this.targetDialog?.close();
    this.addLinkDialog?.close();
    this.pickerDialog?.close();
    this.bufferDialog?.close();
    this.cancelManual();
    this.observeRows(false);
  }

  private cancelManual(): void {
    const active: BtStreamSession | undefined = this.session;
    this.session = undefined;
    this.manualSource = undefined;
    this.manualMetadata = undefined;
    this.manualIndices = [];
    this.manualKeepRootFolder = true;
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
        onPickDownload: (indices: Array<number>, useDefault: boolean, keepRootFolder?: boolean): void => {
          this.manualIndices = indices;
          this.manualKeepRootFolder = keepRootFolder !== false;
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
    const keepRootFolder: boolean = this.manualKeepRootFolder;
    const title: string = this.manualTitle || this.manualMetadata?.name.trim() ||
      (selectedFiles[0] !== undefined ? sanitizeTorrentFileName(selectedFiles[0].path) : '') || 'BT 下载任务';
    this.cancelManual();
    try {
      await BtDownloadManager.get(context).enqueue({
        magnet: source.magnet, torrentBytes: source.torrentBytes, title, fileIndices,
        selectedFiles, infoHash, targetDirUri: folder.uri, targetFolderName: folder.title, trackerUrl: this.trackerUrl, keepRootFolder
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
    const current: BtDownloadTaskView = this.latestRow(row);
    const label: string = current.state === 'error' ? '移除任务' : '取消下载';
    const savedCount: number = current.savedLocalPaths.length;
    const message: string = savedCount > 0
      ? `「${current.title}」将从下载列表移除，未完成的本地缓存会自动清理。`
      : `「${current.title}」将从下载列表移除，已下载的本地缓存会自动清理。`;
    this.openConfirmation(label + '？', message, label,
      (deleteLocal: boolean): void => { void this.cancelDownloadTask(current.taskId, deleteLocal); }, savedCount);
  }

  private async cancelDownloadTask(taskId: string, deleteLocal: boolean): Promise<void> {
    try {
      await this.manager?.cancel(taskId, deleteLocal);
    } catch (error) {
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: formatBtErrorMessage(error as Error) });
      }
    }
  }

  private confirmClearCompleted(row?: BtDownloadTaskView): void {
    if (row !== undefined) {
      const current: BtDownloadTaskView = this.latestRow(row);
      this.openConfirmation('删除整个任务？', `「${current.title}」`, '删除任务', (deleteLocal: boolean): void => {
        if (deleteLocal) {
          void this.deleteTaskFiles(current);
          return;
        }
        if (this.manager?.clearCompleted(current.taskId) === false) {
          this.getUIContext().getPromptAction().showToast({ message: '正在处理文件，请稍后再试' });
        }
      }, current.savedLocalPaths.length);
      return;
    }
    const completed: Array<BtDownloadTaskView> = this.rows.filter(
      (item: BtDownloadTaskView): boolean => item.state === 'completed');
    const totalFiles: number = completed.reduce(
      (sum: number, item: BtDownloadTaskView): number => sum + item.savedLocalPaths.length, 0);
    this.openConfirmation(
      '清除已完成记录？',
      totalFiles > 0 ? '将清除全部已完成下载记录。' : '已保存的本地文件会保留。',
      '清除记录',
      (deleteLocal: boolean): void => {
      if (deleteLocal && totalFiles > 0) {
        void this.deleteCompletedTasksFiles(completed);
        return;
      }
      if (this.manager?.clearCompleted() === false) {
        this.getUIContext().getPromptAction().showToast({ message: '正在处理文件，请稍后再试' });
      }
    }, totalFiles);
  }

  private async deleteCompletedTasksFiles(rows: Array<BtDownloadTaskView>): Promise<void> {
    const manager = this.manager;
    if (manager === undefined || this.deletingTask) return;
    const total: number = rows.reduce(
      (sum: number, item: BtDownloadTaskView): number => sum + item.savedLocalPaths.length, 0);
    let deleted = 0;
    let missing = 0;
    let failed = 0;
    let historyFailures = 0;
    let reason = '';
    try {
      for (const row of rows) {
        if (row.savedLocalPaths.length === 0) {
          manager.clearCompleted(row.taskId);
          continue;
        }
        this.deletingTask = row.taskId;
        for (const uri of row.savedLocalPaths) {
          this.deletionProgress = '正在删除 ' + (deleted + missing + failed + historyFailures + 1) + '/' + total;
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
    if (this.manager?.hasActiveStream(taskId) === true) {
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: '正在边下边播，请先退出播放再重试' });
      }
      return;
    }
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
        const rawPath: string = new fileUri.FileUri(folder.uri).path.replace(/\/+$/, '');
        const readablePath: string = rawPath.startsWith('/storage/Users/currentUser/')
          ? '我的平板 / ' + rawPath.slice('/storage/Users/currentUser/'.length).split('/').join(' / ')
          : (rawPath === '/storage/Users/currentUser' ? '我的平板' : rawPath);
        this.openConfirmation('确认移动文件？', `目标目录：${readablePath}\n\n保留子目录结构，跳过已在目标位置的文件，同名文件自动改名。`,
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

  private ensureRowCaches(): void {
    const currentRows: Array<BtDownloadTaskView> = this.rows;
    const q: string = this.query.trim().toLowerCase();
    if (this.cachedRowsRef !== currentRows || this.cachedCompletedQuery !== q) {
      this.rebuildRowCaches();
    }
  }

  private activeRows(): Array<BtDownloadTaskView> {
    this.ensureRowCaches();
    return this.cachedActiveRows;
  }

  private completedRows(): Array<BtDownloadTaskView> {
    this.ensureRowCaches();
    return this.cachedCompletedRows;
  }

  private moveRows(): Array<BtDownloadTaskView> {
    this.ensureRowCaches();
    return this.cachedMoveRows;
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
    const size: string = this.sizeProgress(row);
    if (row.state === 'paused') return `已暂停 · ${pct}% · ${size}`;
    if (row.state === 'queued') return `等待下载 · ${size}`;
    if (row.state === 'copying') return `正在保存到本地目录… · ${size}`;
    if (row.state === 'error') return row.errorMessage ?? '下载未完成';
    if (row.checking === true) {
      const checkPct: number = Math.min(99, Math.max(0, Math.floor((row.checkingProgress ?? 0) * 100)));
      const hasSize: boolean = (row.totalBytes ?? 0) > 0 || (row.downloadedBytes ?? 0) > 0;
      const prefix: string = checkPct > 0 ? `正在校验数据 ${checkPct}%` : '正在校验数据…';
      return hasSize ? `${prefix} · ${size}` : prefix;
    }
    const eta: string = row.state === 'downloading' && row.totalBytes !== undefined &&
      row.downloadedBytes !== undefined && row.totalBytes > row.downloadedBytes && row.downloadRate > 0
      ? formatEta(row.totalBytes - row.downloadedBytes, row.downloadRate)
      : '';
    return eta.length > 0
      ? `${pct}% · ${size} · ${formatSize(row.downloadRate)}/s · ${eta} · ${row.numPeers} 节点`
      : `${pct}% · ${size} · ${formatSize(row.downloadRate)}/s · ${row.numPeers} 节点`;
  }

  private sizeProgress(row: BtDownloadTaskView): string {
    const downloaded: number = Math.max(0, row.downloadedBytes ?? 0);
    const total: number = Math.max(0, row.totalBytes ?? 0);
    return `${formatSize(downloaded)} / ${total > 0 ? formatSize(total) : '未知'}`;
  }

  private fileName(uri: string): string {
    try {
      return sanitizeTorrentFileName(decodeURIComponent(uri));
    } catch (_) {
      return sanitizeTorrentFileName(uri);
    }
  }

  private localFiles(taskId: string): Array<BtLocalFile> {
    const currentRows: Array<BtDownloadTaskView> = this.rows;
    if (this.cachedRowsRef !== currentRows) {
      this.rebuildRowCaches();
    }
    const detail: BtDownloadTaskDetail | undefined = this.manager?.detail(taskId);
    const savedList: Array<BtSavedDownloadFile> = detail?.savedFiles ?? [];
    const signature: string = savedList.map((s: BtSavedDownloadFile): string => `${s.fileIndex}:${s.uri}:${s.relativePath}`).join('\n');
    const cached: CachedLocalFiles | undefined = this.localFilesCache.get(taskId);
    if (cached !== undefined && cached.signature === signature) {
      return cached.files;
    }
    const files: Array<BtLocalFile> = savedList.map((saved: BtSavedDownloadFile): BtLocalFile => {
      const file: TorrentFileInfo | undefined = detail?.files.find((entry: TorrentFileInfo): boolean => entry.index === saved.fileIndex);
      const name: string = file === undefined ? this.fileName(saved.uri) : (file.path.split(/[\\/]/).pop() ?? '');
      return { uri: saved.uri, name, sourcePath: file?.path ?? saved.relativePath,
        isVideo: file?.isVideo ?? hasSupportedVideoSuffix(name) };
    }).sort((a: BtLocalFile, b: BtLocalFile): number => compareBtFilePaths(a.sourcePath, b.sourcePath));
    this.localFilesCache.set(taskId, { signature, files });
    return files;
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
        TouchLightButton({
          fixedWidth: HEADER_VP, fixedHeight: HEADER_VP,
          a11yLabel: this.showBack ? '返回 BT 搜索' : '显示侧栏',
          onTap: (): void => { if (this.showBack) this.onBack(); else this.onShowSidebar(); }
        }) {
          SymbolGlyph(this.showBack ? $r('sys.symbol.chevron_left') : $r('sys.symbol.line_3_horizontal'))
            .fontSize(22).fontWeight(FontWeight.Bold).fontColor([Tokens.text])
        }
      }
      Row() {
        GlassSurface({ radius: HEADER_VP / 2, fillHeight: true, translucent: true, fitWidth: true, interactive: true }) {
          Row() {
            Text('下载管理').fontSize(Tokens.fontTitle).fontColor(Tokens.text).fontWeight(FontWeight.Medium).maxLines(1)
          }.constraintSize({ minWidth: 108 }).height('100%').justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
            .padding({ left: Tokens.space4, right: Tokens.space4 })
        }
      }.height(HEADER_VP)
      Blank()
      if (this.completedRows().length > 0) {
        TouchLightButton({
          fixedWidth: HEADER_VP, fixedHeight: HEADER_VP, a11yLabel: '清除已完成记录',
          isEnabled: this.pendingTarget === undefined && !this.deletingTask && !this.query,
          onTap: (): void => this.confirmClearCompleted()
        }) {
          SymbolGlyph($r('sys.symbol.clean')).fontSize(22).fontWeight(FontWeight.Bold).fontColor([Tokens.text])
        }
      }
      TouchLightButton({
        fixedWidth: HEADER_VP, fixedHeight: HEADER_VP, a11yLabel: '添加 BT 链接或种子',
        onTap: (): void => this.openAddLink()
      }) {
        SymbolGlyph($r('sys.symbol.plus')).fontSize(22).fontWeight(FontWeight.Bold).fontColor([Tokens.text])
      }
    }
    .width('100%').padding({ left: Tokens.space3, right: Tokens.space3, top: this.topInset + Tokens.space3 })
    .onAreaChange((_old: Area, area: Area): void => { this.barHeight = Number(area.height); })
    .zIndex(2)
  }

  @Builder private fileToggle(task: RepeatItem<BtDownloadTaskView>, _compact: boolean) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r('sys.symbol.chevron_down'))
        .fontSize(18).fontWeight(FontWeight.Medium).fontColor([Tokens.text])
        .rotate({ angle: this.filesVisible(this.latestRow(task.item)) ? 180 : 0 })
    }
    .attributeModifier(this.touchFeedback)
    .width(Tokens.touchMin).height(Tokens.touchMin).padding(0).backgroundColor(Color.Transparent)
    .accessibilityText((this.filesVisible(this.latestRow(task.item)) ? '收起文件 ' : '展开文件 ') + this.latestRow(task.item).title)
    .onClick((): void => {
      this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
        this.toggleFiles(this.latestRow(task.item));
        this.persistFileVisibility();
      });
    })
  }

  private sectionTitle(section: BtDownloadSection): string {
    return section === 'active' ? '进行中' : '已完成';
  }

  private sectionCount(section: BtDownloadSection): number {
    return section === 'active' ? this.activeRows().length : this.completedRows().length;
  }

  private sectionExpanded(section: BtDownloadSection): boolean {
    return section === 'active' ? this.activeSectionExpanded : this.completedSectionExpanded;
  }

  private toggleSection(section: BtDownloadSection): void {
    if (section === 'active') {
      this.activeSectionExpanded = !this.activeSectionExpanded;
    } else {
      this.completedSectionExpanded = !this.completedSectionExpanded;
    }
  }

  @Builder private sectionHeader(section: BtDownloadSection) {
    Row({ space: Tokens.space2 }) {
      Text(`${this.sectionTitle(section)} · ${this.sectionCount(section)}`)
        .fontSize(Tokens.fontCaption)
        .fontWeight(FontWeight.Medium)
        .fontColor(Tokens.textSecondary)
      Blank()
      SymbolGlyph($r('sys.symbol.chevron_down'))
        .fontSize(14)
        .fontColor([Tokens.textSecondary])
        .rotate({ angle: this.sectionExpanded(section) ? 0 : -90 })
    }
    .width('100%')
    .height(36)
    .padding({ left: Tokens.space2, right: Tokens.space2 })
    .alignItems(VerticalAlign.Center)
    .accessibilityText(`${this.sectionExpanded(section) ? '收起' : '展开'}${this.sectionTitle(section)}，共 ${this.sectionCount(section)} 项`)
    .onClick((): void => {
      this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
        this.toggleSection(section);
      });
    })
  }

  @Builder private taskList() {
    Column({ space: Tokens.space3 }) {
      Repeat<BtDownloadTaskView>(this.activeRows())
        .each((task: RepeatItem<BtDownloadTaskView>) => {
          this.taskRow(task)
        })
        .key((row: BtDownloadTaskView): string => row.taskId)
    }
    .width('100%')
  }

  private latestRow(fallback: BtDownloadTaskView): BtDownloadTaskView {
    const currentRows: Array<BtDownloadTaskView> = this.rows;
    if (this.cachedRowsRef !== currentRows) {
      this.rebuildRowCaches();
    }
    return this.rowById.get(fallback.taskId) ?? fallback;
  }

  private latestCopyItem(fallback: ResumableCopyTaskView): ResumableCopyTaskView {
    const queue: Array<ResumableCopyTaskView> = this.copyQueue;
    return queue.find((item: ResumableCopyTaskView): boolean => item.taskId === fallback.taskId) ?? fallback;
  }

  @Builder private taskRow(task: RepeatItem<BtDownloadTaskView>) {
    Column() {
      Column({ space: Tokens.space2 }) {
        Row({ space: Tokens.space2 }) {
          Column() {
            ListRow({ inset: false, onTap: (): void => this.showDetail(this.latestRow(task.item)) }) {
              Text(this.latestRow(task.item).title)
                .fontSize(Tokens.fontBody)
                .fontColor(Tokens.text)
                .fontWeight(FontWeight.Medium)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: Tokens.space2 }) {
                Text(this.status(this.latestRow(task.item)))
                  .fontSize(Tokens.fontCaption)
                  .fontColor(this.latestRow(task.item).state === 'error' ? Tokens.danger : Tokens.textSecondary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Row({ space: Tokens.space1 }) {
                  SymbolGlyph($r('sys.symbol.folder_fill')).fontSize(12).fontColor([Tokens.textSecondary])
                  Text(this.latestRow(task.item).targetFolderName)
                    .fontSize(Tokens.fontCaption)
                    .fontColor(Tokens.textSecondary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .flexShrink(1)
                }.constraintSize({ maxWidth: '40%' })
              }.width('100%')
            }
          }
          .layoutWeight(1)
          .accessibilityText('详情：' + this.latestRow(task.item).title + '，' + this.status(this.latestRow(task.item)) + '，' + this.latestRow(task.item).targetFolderName)
          Row({ space: 0 }) {
            if (this.latestRow(task.item).videoCount > 0 && this.latestRow(task.item).state !== 'error') {
              ImmersivePressSurface({
                radius: Tokens.touchMin / 2,
                fixedWidth: Tokens.touchMin,
                fixedHeight: Tokens.touchMin,
                minWidth: Tokens.touchMin,
                minHeight: Tokens.touchMin,
                bgColor: Color.Transparent,
                isEnabled: this.isTaskPlayable(this.latestRow(task.item)),
                a11yLabel: '边下边播',
                onTap: (): void => { void this.playDownloadingTask(this.latestRow(task.item).taskId); }
              }) {
                SymbolGlyph($r('sys.symbol.play_round_rectangle_fill'))
                  .fontSize(20)
                  .fontColor([this.isTaskPlayable(this.latestRow(task.item)) ? Tokens.accent : Tokens.textSecondary])
                  .opacity(this.isTaskPlayable(this.latestRow(task.item)) ? 1 : 0.32)
              }
            }
            if (this.latestRow(task.item).state === 'paused') {
              ImmersivePressSurface({
                radius: Tokens.touchMin / 2,
                fixedWidth: Tokens.touchMin,
                fixedHeight: Tokens.touchMin,
                minWidth: Tokens.touchMin,
                minHeight: Tokens.touchMin,
                bgColor: Color.Transparent,
                a11yLabel: '继续下载',
                onTap: (): void => this.manager?.resume(this.latestRow(task.item).taskId)
              }) {
                SymbolGlyph($r('sys.symbol.play_fill')).fontSize(19).fontColor([Tokens.text])
              }
            } else if (this.latestRow(task.item).state === 'downloading' || this.latestRow(task.item).state === 'queued') {
              ImmersivePressSurface({
                radius: Tokens.touchMin / 2,
                fixedWidth: Tokens.touchMin,
                fixedHeight: Tokens.touchMin,
                minWidth: Tokens.touchMin,
                minHeight: Tokens.touchMin,
                bgColor: Color.Transparent,
                a11yLabel: '暂停下载',
                onTap: (): void => this.manager?.pause(this.latestRow(task.item).taskId)
              }) {
                SymbolGlyph($r('sys.symbol.pause_fill')).fontSize(19).fontColor([Tokens.text])
              }
            } else if (this.latestRow(task.item).state === 'error') {
              ImmersivePressSurface({
                radius: Tokens.touchMin / 2,
                fixedWidth: Tokens.touchMin,
                fixedHeight: Tokens.touchMin,
                minWidth: Tokens.touchMin,
                minHeight: Tokens.touchMin,
                bgColor: Color.Transparent,
                a11yLabel: '重试下载',
                onTap: (): void => { void this.retryDownload(this.latestRow(task.item).taskId); }
              }) {
                SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                  .fontSize(19)
                  .fontWeight(FontWeight.Bolder)
                  .fontColor([Tokens.text])
              }
            }
            ImmersivePressSurface({
              radius: Tokens.touchMin / 2,
              fixedWidth: Tokens.touchMin,
              fixedHeight: Tokens.touchMin,
              minWidth: Tokens.touchMin,
              minHeight: Tokens.touchMin,
              bgColor: Color.Transparent,
              a11yLabel: this.latestRow(task.item).state === 'error' ? '移除任务' : '取消下载',
              onTap: (): void => this.confirmCancel(task.item)
            }) {
              SymbolGlyph($r('sys.symbol.trash_fill')).fontSize(19).fontColor([Tokens.text])
            }
          }
        }.width('100%').alignItems(VerticalAlign.Center)
        if (this.latestRow(task.item).state !== 'error') {
          Progress({ value: this.latestRow(task.item).progress * 100, total: 100, type: ProgressType.Linear })
            .width('100%').height(4)
            .color(this.latestRow(task.item).state === 'paused' ? Tokens.textSecondary : Tokens.accent)
            .backgroundColor(Tokens.separator)
        }
        if ((this.latestRow(task.item).state === 'downloading' || this.latestRow(task.item).state === 'copying') &&
          this.latestRow(task.item).videoCount > 1 && this.latestRow(task.item).savedLocalPaths.length === 0) {
          Row({ space: Tokens.space1 }) {
            Text(`视频列表（${this.latestRow(task.item).videoCount} 集）`)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(14)
              .fontColor([Tokens.textSecondary])
              .rotate({ angle: this.activeVideosExpanded(this.latestRow(task.item)) ? 180 : 0 })
          }
          .width('100%')
          .height(34)
          .padding({ left: Tokens.space1, right: Tokens.space1 })
          .alignItems(VerticalAlign.Center)
          .accessibilityText((this.activeVideosExpanded(this.latestRow(task.item)) ? '收起视频列表 ' : '展开视频列表 ') + this.latestRow(task.item).title)
          .onClick((): void => {
            this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
              this.toggleActiveVideos(this.latestRow(task.item));
            });
          })
        }
        if (this.latestRow(task.item).savedLocalPaths.length > 0) {
          Row() {
            Text(`已保存文件（${this.latestRow(task.item).savedLocalPaths.length} 个）`)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .layoutWeight(1)
            this.fileToggle(task, false)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: Tokens.space1 })
        }
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
      if ((this.latestRow(task.item).state === 'downloading' || this.latestRow(task.item).state === 'copying') &&
        this.latestRow(task.item).videoCount > 1 && this.latestRow(task.item).savedLocalPaths.length === 0 &&
        this.activeVideosExpanded(this.latestRow(task.item))) {
        Column() {
          Column() {
            ForEach(this.activeStreamVideos(this.latestRow(task.item)), (item: ActiveStreamVideoItem, index: number) => {
              ActiveStreamVideoRow({
                item,
                showDivider: index > 0,
                disabled: this.openingStreamTaskId === task.item.taskId,
                onPlay: (): void => {
                  void this.playDownloadingTask(this.latestRow(task.item).taskId, item.index);
                }
              })
            }, (item: ActiveStreamVideoItem): string => `${item.index}:${item.playable ? '1' : '0'}:${item.progressText}:${this.openingStreamTaskId === task.item.taskId ? '1' : '0'}`)
          }
          .width('100%')
          .backgroundColor(Tokens.card)
          .borderRadius(Tokens.radiusM)
          .clip(true)
        }
        .width('100%')
        .padding({ left: Tokens.space3, right: Tokens.space3, bottom: Tokens.space3 })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -6 })))
      }
      if (this.filesVisible(this.latestRow(task.item)) && this.latestRow(task.item).savedLocalPaths.length > 0) {
        Column() {
          Column() {
            ForEach(this.localFiles(task.item.taskId), (file: BtLocalFile, index: number) => {
              Column() {
                if (index > 0) {
                  Divider().strokeWidth(0.5).color(Tokens.separator).margin({ left: Tokens.space3, right: Tokens.space3 })
                }
                ListRow({
                  title: file.name,
                  symbol: file.isVideo ? $r('sys.symbol.play_fill') : undefined,
                  detail: file.isVideo ? undefined : '附件',
                  onTap: (): void => { if (file.isVideo) this.playLocalFile(task.item.taskId, file.uri); }
                })
              }.width('100%')
            }, (file: BtLocalFile): string => file.uri)
          }
          .width('100%')
          .backgroundColor(Tokens.card)
          .borderRadius(Tokens.radiusM)
          .clip(true)
        }
        .width('100%')
        .padding({ left: Tokens.space3, right: Tokens.space3, bottom: Tokens.space3 })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -8 })))
      }
    }
    .width('100%')
    .backgroundColor(Tokens.surface)
    .borderRadius(Tokens.radiusL)
    .clip(true)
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

  private isTaskPlayable(row: BtDownloadTaskView): boolean {
    return (row.state === 'downloading' || row.state === 'copying') &&
      row.playableFileIndices.length > 0 &&
      this.openingStreamTaskId !== row.taskId;
  }

  private async playDownloadingTask(taskId: string, preferredFileIndex?: number): Promise<void> {
    const manager: BtDownloadManager | undefined = this.manager;
    if (manager === undefined || this.openingStreamTaskId.length > 0) return;
    this.openingStreamTaskId = taskId;
    try {
      const playback: BtStreamPlayback = await manager.openStreamPlayback(taskId, preferredFileIndex, this.rememberPosition);
      if (!this.alive) {
        void playback.stop();
        return;
      }
      this.onPlay(playback);
    } catch (error) {
      if (this.alive) {
        const code: string = (error as Error).message;
        const msg: string = code === 'BT_DOWNLOAD_NOT_PLAYABLE'
          ? '首尾文件块尚未就绪，暂无法播放'
          : formatBtErrorMessage(error as Error);
        this.getUIContext().getPromptAction().showToast({ message: msg });
      }
    } finally {
      if (this.alive && this.openingStreamTaskId === taskId) {
        this.openingStreamTaskId = '';
      }
    }
  }

  private activeStreamVideos(row: BtDownloadTaskView): Array<ActiveStreamVideoItem> {
    const detail: BtDownloadTaskDetail | undefined = this.manager?.detail(row.taskId);
    if (detail === undefined) return [];
    const playableSet: Set<number> = new Set<number>(row.playableFileIndices);
    const fileBytes: Array<number> | undefined = detail.fileBytes;
    const videos: Array<TorrentFileInfo> = detail.files
      .filter((file: TorrentFileInfo): boolean => file.isVideo && file.size > 0)
      .sort((a: TorrentFileInfo, b: TorrentFileInfo): number => compareBtFilePaths(a.path, b.path));
    const items: Array<ActiveStreamVideoItem> = [];
    for (const file of videos) {
      const name: string = sanitizeTorrentFileName(file.path) || (file.path.split(/[\\/]/).pop() ?? file.path);
      const playable: boolean = playableSet.has(file.index);
      let progressText: string = '缓冲中';
      if (playable) {
        progressText = '可播放';
      } else if (fileBytes !== undefined && file.index >= 0 && file.index < fileBytes.length) {
        const bytes: number = Math.max(0, fileBytes[file.index]);
        const pct: number = Math.min(99, Math.floor((bytes / file.size) * 100));
        progressText = `${pct}% · 缓冲中`;
      }
      items.push({ index: file.index, name, playable, progressText });
    }
    return items;
  }

  private activeVideosExpanded(row: BtDownloadTaskView): boolean {
    return this.activeVideoVisibility.get(row.taskId) === true;
  }

  private toggleActiveVideos(row: BtDownloadTaskView): void {
    this.activeVideoVisibility.set(row.taskId, !this.activeVideosExpanded(row));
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
        .attributeModifier(this.touchFeedback)
        .width(Tokens.touchMin).height(Tokens.touchMin).padding(0).backgroundColor(Color.Transparent)
        .margin({ right: Tokens.space2 }).accessibilityText('文件操作').enabled(this.pendingTarget === undefined)
        .bindMenu(this.completedFileMenu(taskId, file), {
          placement: Placement.BottomRight,
          systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel)
        })
      }
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  @Builder private floatingToggleAction() {
    if (this.hasToggleableTasks()) {
      Column() {
        TouchLightButton({
          fixedHeight: 48, horizontalPadding: Tokens.space5,
          a11yLabel: this.hasRunningTasks() ? '全部暂停' : '全部继续',
          onTap: (): void => this.toggleAllDownloads()
        }) {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph(this.hasRunningTasks() ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
              .fontSize(16)
              .fontColor([Tokens.accent])
            Text(this.hasRunningTasks() ? '全部暂停' : '全部继续')
              .fontSize(Tokens.fontBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
          }
          .alignItems(VerticalAlign.Center)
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

  private confirmCancelCopy(item: ResumableCopyTaskView): void {
    if (item.cancelling === true) return;
    const label: string = item.state === 'error' ? '移除任务' : '取消复制';
    this.openConfirmation(
      label + '？',
      `将取消「${item.title}」并删除未完成的临时文件。`,
      label,
      (): void => { void NetworkCopyQueue.get(this.context()).cancel(item.taskId); }
    );
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.Top }) {
        Scroll() {
            Column({ space: Tokens.space4 }) {
              if (this.copyQueue.length > 0) {
                Column({ space: Tokens.space2 }) {
                  Row() {
                    Text(`服务器复制 · ${this.copyQueue.length}`)
                      .fontSize(Tokens.fontCaption)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Tokens.textSecondary)
                  }
                  .width('100%')
                  .height(36)
                  .padding({ left: Tokens.space2, right: Tokens.space2 })
                  .alignItems(VerticalAlign.Center)
                  Column({ space: Tokens.space3 }) {
                    Repeat<ResumableCopyTaskView>(this.copyQueue)
                      .each((entry: RepeatItem<ResumableCopyTaskView>) => {
                        CopyQueueTaskCard({
                          item: this.latestCopyItem(entry.item),
                          onResume: (taskId: string): void => {
                            const view: ResumableCopyTaskView = this.copyQueue.find((q: ResumableCopyTaskView): boolean => q.taskId === taskId) ?? entry.item;
                            NetworkCopyQueue.get(this.context()).resume(view.taskId);
                          },
                          onPause: (taskId: string): void => {
                            const view: ResumableCopyTaskView = this.copyQueue.find((q: ResumableCopyTaskView): boolean => q.taskId === taskId) ?? entry.item;
                            NetworkCopyQueue.get(this.context()).pause(view.taskId);
                          },
                          onRetry: (taskId: string): void => {
                            const view: ResumableCopyTaskView = this.copyQueue.find((q: ResumableCopyTaskView): boolean => q.taskId === taskId) ?? entry.item;
                            NetworkCopyQueue.get(this.context()).retry(view.taskId);
                          },
                          onCancel: (view: ResumableCopyTaskView): void => this.confirmCancelCopy(view)
                        })
                      })
                      .key((item: ResumableCopyTaskView): string => item.taskId)
                  }.width('100%')
                }.width('100%')
              } else {
                FallbackCopyOrEmptySection({
                  rows: this.rows,
                  copyQueue: this.copyQueue,
                  onSearch: (): void => this.onBack()
                })
              }
              Repeat<BtDownloadTaskView>(this.moveRows())
                .each((task: RepeatItem<BtDownloadTaskView>) => {
                  GroupCard({ header: '文件移动' }) {
                    if (this.latestRow(task.item).move !== undefined) {
                      BtMoveStatus({ move: this.latestRow(task.item).move!, onCancel: (): void => { this.manager?.cancelMove(task.item.taskId); } })
                    }
                  }
                })
                .key((row: BtDownloadTaskView): string => row.taskId)
              if (this.activeRows().length > 0) {
                Column({ space: Tokens.space1 }) {
                  this.sectionHeader('active')
                  if (this.activeSectionExpanded) {
                    Column() {
                      this.taskList()
                    }
                    .width('100%')
                    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -6 })))
                  }
                }.width('100%')
              }
              if (this.completedRows().length > 0 || this.query.length > 0) {
                Column({ space: Tokens.space2 }) {
                  this.sectionHeader('completed')
                  if (this.completedSectionExpanded) {
                    if (this.query.length > 0 || this.completedRows().length >= 8) {
                      Search({ value: this.query, placeholder: '搜索已完成任务' })
                        .attributeModifier(this.touchFeedback)
                        .onChange((value: string): void => { this.query = value; })
                      if (this.completedRows().length === 0) {
                        Text('没有匹配的已完成任务').fontColor(Tokens.textSecondary)
                      }
                    }
                    if (this.completedRows().length > 0) {
                      Column({ space: Tokens.space3 }) {
                        Repeat<BtDownloadTaskView>(this.completedRows())
                          .each((task: RepeatItem<BtDownloadTaskView>) => {
                            Column() {
                              Row() {
                                Column() {
                                  ListRow({ title: this.latestRow(task.item).title, detail: this.deletingTask === task.item.taskId ?
                                    this.deletionProgress : this.completedSummary(this.latestRow(task.item)),
                                    onTap: (): void => this.showDetail(this.latestRow(task.item)) })
                                }.layoutWeight(1)
                                if (this.latestRow(task.item).savedLocalPaths.length > 0) {
                                  this.fileToggle(task, true)
                                }
                                Button({ type: ButtonType.Circle }) {
                                  SymbolGlyph($r('sys.symbol.more_fill')).fontSize(18).fontColor([Tokens.text])
                                }.width(Tokens.touchMin).height(Tokens.touchMin).padding(0).margin({ right: Tokens.space2 })
                                  .attributeModifier(this.touchFeedback)
                                  .backgroundColor(Color.Transparent).accessibilityText('任务操作：' + this.latestRow(task.item).title)
                                  .bindMenu(this.completedMenu(this.latestRow(task.item)), { placement: Placement.BottomRight,
                                    systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
                              }.width('100%').enabled(!this.deletingTask)
                              if (this.deletingTask !== task.item.taskId && this.filesVisible(this.latestRow(task.item)) && this.latestRow(task.item).savedLocalPaths.length > 0) {
                                Column() {
                                  Column() {
                                    ForEach(this.localFiles(task.item.taskId), (file: BtLocalFile, index: number) => {
                                      Column() {
                                        if (index > 0) {
                                          Divider().strokeWidth(0.5).color(Tokens.separator).margin({ left: Tokens.space3, right: Tokens.space3 })
                                        }
                                        this.completedFileRow(task.item.taskId, file)
                                      }.width('100%')
                                    }, (file: BtLocalFile): string => file.uri)
                                  }
                                  .width('100%')
                                  .backgroundColor(Tokens.card)
                                  .borderRadius(Tokens.radiusM)
                                  .clip(true)
                                }
                                .width('100%')
                                .padding({ left: Tokens.space3, right: Tokens.space3, bottom: Tokens.space3 })
                                .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -8 })))
                              }
                            }
                            .width('100%')
                            .backgroundColor(Tokens.surface)
                            .borderRadius(Tokens.radiusL)
                            .clip(true)
                          })
                          .key((row: BtDownloadTaskView): string => row.taskId)
                      }.width('100%')
                    }
                  }
                }.width('100%')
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
    .onVisibleAreaChange([0.0, 0.01], (visible: boolean, ratio: number): void => this.observeRows(visible || ratio > 0))
  }
}

interface CachedLocalFiles {
  readonly signature: string;
  readonly files: Array<BtLocalFile>;
}

function formatCopyQueueStatusText(item: ResumableCopyTaskView): string {
  const pct: number = Math.floor(item.progress * 100);
  const size: string = item.total > 0
    ? `${formatSize(Math.max(0, item.bytes))} / ${formatSize(item.total)}`
    : (item.bytes > 0 ? formatSize(item.bytes) : '未知');
  const files: string = item.fileCount > 1 ? ` · ${item.fileIndex}/${item.fileCount}` : '';
  if (item.state === 'paused') return `已暂停 · ${pct}% · ${size}${files}`;
  if (item.state === 'queued') return `等待复制 · ${size}${files}`;
  if (item.state === 'error') return item.errorMessage ?? '复制未完成';
  const parts: Array<string> = [`${pct}%`, size];
  if (item.fileCount > 1) parts.push(`${item.fileIndex}/${item.fileCount}`);
  if (item.rateText.length > 0) parts.push(item.rateText);
  if (item.etaText.length > 0) parts.push(item.etaText);
  return parts.join(' · ');
}

@Component
struct FallbackCopyOrEmptySection {
  @Prop rows: Array<BtDownloadTaskView> = [];
  @Prop copyQueue: Array<ResumableCopyTaskView> = [];
  @StorageProp('networkCopyTransfer') private copyTransfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  onSearch: () => void = () => {};

  build() {
    Column({ space: Tokens.space4 }) {
      if (this.copyTransfer.active) {
        Column({ space: Tokens.space2 }) {
          Row() {
            Text('服务器复制')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.textSecondary)
          }
          .width('100%')
          .height(36)
          .padding({ left: Tokens.space2, right: Tokens.space2 })
          .alignItems(VerticalAlign.Center)
          CopyTransferStatus({ cardStyle: true })
        }.width('100%')
      } else if (this.rows.length === 0 && !this.copyTransfer.active && this.copyQueue.length === 0) {
        EmptyState({ symbol: $r('sys.symbol.arrow_down_to_line_circle_fill'), title: '暂无传输任务',
          actionLabel: '去搜索资源', onAction: (): void => this.onSearch() })
      }
    }.width('100%')
  }
}

@Component
struct CopyQueueTaskCard {
  @Prop item: ResumableCopyTaskView = {
    taskId: '',
    kind: 'webdav',
    title: '',
    targetFolderName: '',
    state: 'queued',
    progress: 0,
    bytes: 0,
    total: 0,
    fileIndex: 0,
    fileCount: 0,
    rateText: '',
    etaText: ''
  };
  onResume: (taskId: string) => void = () => {};
  onPause: (taskId: string) => void = () => {};
  onRetry: (taskId: string) => void = () => {};
  onCancel: (view: ResumableCopyTaskView) => void = () => {};

  build() {
    if (this.item.state === 'copying') {
      ActiveCopyQueueTaskCard({
        item: this.item,
        onResume: this.onResume,
        onPause: this.onPause,
        onRetry: this.onRetry,
        onCancel: this.onCancel
      })
    } else {
      CopyQueueTaskCardBody({
        view: this.item,
        onResume: this.onResume,
        onPause: this.onPause,
        onRetry: this.onRetry,
        onCancel: this.onCancel
      })
    }
  }
}

@Component
struct ActiveCopyQueueTaskCard {
  @Prop item: ResumableCopyTaskView = {
    taskId: '',
    kind: 'webdav',
    title: '',
    targetFolderName: '',
    state: 'copying',
    progress: 0,
    bytes: 0,
    total: 0,
    fileIndex: 0,
    fileCount: 0,
    rateText: '',
    etaText: ''
  };
  @StorageProp('networkCopyTransfer') private copyTransfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  onResume: (taskId: string) => void = () => {};
  onPause: (taskId: string) => void = () => {};
  onRetry: (taskId: string) => void = () => {};
  onCancel: (view: ResumableCopyTaskView) => void = () => {};

  private mergedView(): ResumableCopyTaskView {
    const base: ResumableCopyTaskView = this.item;
    if (this.copyTransfer.active && this.copyTransfer.taskId === base.taskId) {
      const total: number = this.copyTransfer.total > 0 ? this.copyTransfer.total : base.total;
      const bytes: number = this.copyTransfer.bytes > base.bytes ? this.copyTransfer.bytes : base.bytes;
      const progress: number = total > 0 ? Math.min(1, Math.max(0, bytes / total)) : base.progress;
      const fileIndex: number = this.copyTransfer.index > 0 ? this.copyTransfer.index : base.fileIndex;
      return {
        taskId: base.taskId,
        kind: base.kind,
        title: base.title,
        targetFolderName: base.targetFolderName,
        state: base.state,
        progress,
        bytes,
        total,
        fileIndex,
        fileCount: base.fileCount,
        rateText: this.copyTransfer.rateText,
        etaText: this.copyTransfer.etaText ?? '',
        errorMessage: base.errorMessage,
        ownerKey: base.ownerKey,
        cancelling: base.cancelling === true || this.copyTransfer.cancelling === true
      };
    }
    return base;
  }

  build() {
    CopyQueueTaskCardBody({
      view: this.mergedView(),
      onResume: this.onResume,
      onPause: this.onPause,
      onRetry: this.onRetry,
      onCancel: this.onCancel
    })
  }
}

@Component
struct CopyQueueTaskCardBody {
  @Prop view: ResumableCopyTaskView = {
    taskId: '',
    kind: 'webdav',
    title: '',
    targetFolderName: '',
    state: 'queued',
    progress: 0,
    bytes: 0,
    total: 0,
    fileIndex: 0,
    fileCount: 0,
    rateText: '',
    etaText: ''
  };
  onResume: (taskId: string) => void = () => {};
  onPause: (taskId: string) => void = () => {};
  onRetry: (taskId: string) => void = () => {};
  onCancel: (view: ResumableCopyTaskView) => void = () => {};

  build() {
    Column({ space: Tokens.space2 }) {
      Row({ space: Tokens.space2 }) {
        Column({ space: Tokens.space1 }) {
          Text(this.view.title)
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.text)
            .fontWeight(FontWeight.Medium)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Row({ space: Tokens.space2 }) {
            Text(formatCopyQueueStatusText(this.view))
              .fontSize(Tokens.fontCaption)
              .fontColor(this.view.state === 'error' ? Tokens.danger : Tokens.textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Row({ space: Tokens.space1 }) {
              SymbolGlyph($r('sys.symbol.folder_fill')).fontSize(12).fontColor([Tokens.textSecondary])
              Text(this.view.targetFolderName)
                .fontSize(Tokens.fontCaption)
                .fontColor(Tokens.textSecondary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .flexShrink(1)
            }.constraintSize({ maxWidth: '40%' })
          }.width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Row({ space: 0 }) {
          if (this.view.state === 'paused') {
            ImmersivePressSurface({
              radius: Tokens.touchMin / 2,
              fixedWidth: Tokens.touchMin,
              fixedHeight: Tokens.touchMin,
              minWidth: Tokens.touchMin,
              minHeight: Tokens.touchMin,
              bgColor: Color.Transparent,
              isEnabled: this.view.cancelling !== true,
              a11yLabel: '继续复制',
              onTap: (): void => this.onResume(this.view.taskId)
            }) {
              SymbolGlyph($r('sys.symbol.play_fill')).fontSize(19).fontColor([Tokens.text])
                .opacity(this.view.cancelling === true ? 0.35 : 1)
            }
          } else if (this.view.state === 'copying' || this.view.state === 'queued') {
            ImmersivePressSurface({
              radius: Tokens.touchMin / 2,
              fixedWidth: Tokens.touchMin,
              fixedHeight: Tokens.touchMin,
              minWidth: Tokens.touchMin,
              minHeight: Tokens.touchMin,
              bgColor: Color.Transparent,
              isEnabled: this.view.cancelling !== true,
              a11yLabel: '暂停复制',
              onTap: (): void => this.onPause(this.view.taskId)
            }) {
              SymbolGlyph($r('sys.symbol.pause_fill')).fontSize(19).fontColor([Tokens.text])
                .opacity(this.view.cancelling === true ? 0.35 : 1)
            }
          } else if (this.view.state === 'error') {
            ImmersivePressSurface({
              radius: Tokens.touchMin / 2,
              fixedWidth: Tokens.touchMin,
              fixedHeight: Tokens.touchMin,
              minWidth: Tokens.touchMin,
              minHeight: Tokens.touchMin,
              bgColor: Color.Transparent,
              isEnabled: this.view.cancelling !== true,
              a11yLabel: '重试复制',
              onTap: (): void => this.onRetry(this.view.taskId)
            }) {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(19)
                .fontWeight(FontWeight.Bolder)
                .fontColor([Tokens.text])
                .opacity(this.view.cancelling === true ? 0.35 : 1)
            }
          }
          ImmersivePressSurface({
            radius: Tokens.touchMin / 2,
            fixedWidth: Tokens.touchMin,
            fixedHeight: Tokens.touchMin,
            minWidth: Tokens.touchMin,
            minHeight: Tokens.touchMin,
            bgColor: Color.Transparent,
            isEnabled: this.view.cancelling !== true,
            a11yLabel: this.view.state === 'error' ? '移除复制任务' : '取消复制',
            onTap: (): void => this.onCancel(this.view)
          }) {
            SymbolGlyph($r('sys.symbol.trash_fill')).fontSize(19).fontColor([Tokens.text])
              .opacity(this.view.cancelling === true ? 0.35 : 1)
          }
        }
      }.width('100%').alignItems(VerticalAlign.Center)
      if (this.view.state !== 'error') {
        Progress({ value: this.view.progress * 100, total: 100, type: ProgressType.Linear })
          .width('100%').height(4)
          .color(this.view.state === 'paused' ? Tokens.textSecondary : Tokens.accent)
          .backgroundColor(Tokens.separator)
      }
    }
    .width('100%')
    .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
    .backgroundColor(Tokens.surface)
    .borderRadius(Tokens.radiusL)
    .clip(true)
  }
}
