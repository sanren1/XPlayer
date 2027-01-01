import { BusinessError } from '@kit.BasicServicesKit';
import { PlaybackHistoryStore } from '../data/PlaybackHistory';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs, fileUri, statfs } from '@kit.CoreFileKit';
import torrentNapi from 'libxplayer_torrent.so';
import type { TorrentFileInfo, TorrentMetadata, TorrentStatus } from 'libxplayer_torrent.so';
import { DEFAULT_TRACKER_LIST_URL } from './TrackerListModel';
import { TrackerListService } from './TrackerListService';
import { findMatchingSubtitleFiles, formatBtErrorMessage, sanitizeTorrentFileName } from './BtStreamModel';
import { LoopbackBtRangeProxy } from './LoopbackBtRangeProxy';
import { compareBtFilePaths } from '../components/bt/BtFileOrder';
import { BtProgressStore } from '../data/BtProgressStore';
import type { BtProgressEntry } from '../data/UnifiedContinueModel';
import { ActiveBtStreamAdapter, BtBufferProgressSnapshot, BtStreamPlayback, currentBtListenPort, registerExternalBtStream, unregisterExternalBtStream } from './BtStreamSession';
import { planBtSavePaths, splitBtRelativePath } from './BtFileTreeModel';
import { BtResourceLocation } from './BtRssModel';
import { MikanClient } from './MikanClient';
import { CopyNotifier } from './CopyNotifier';
import { RateMeter } from './CopyRate';
import { TransferSourceSnapshot, TransferTaskPhase } from './TransferNotificationModel';
import { LocalFolderRepository } from './LocalFolderRepository';
import { isBtTransferActive } from './TransferCenterModel';

type BtDownloadState = 'queued' | 'downloading' | 'copying' | 'paused' | 'completed' | 'error';

export interface BtDownloadInput {
  readonly magnet?: string;
  readonly torrentBytes?: ArrayBuffer;
  readonly alternativeLocations?: Array<BtResourceLocation>;
  readonly selectedFiles?: Array<TorrentFileInfo>;
  readonly infoHash?: string;
  readonly title: string;
  readonly fileIndices: Array<number>;
  readonly targetDirUri: string;
  readonly targetFolderName: string;
  readonly trackerUrl?: string;
  readonly keepRootFolder?: boolean;
}

export class BtMoveResult {
  moved: number = 0;
  skipped: number = 0;
  failed: Array<string> = [];
  pending: number = 0;
  remainingUris: Array<string> = [];
  cancelled: boolean = false;
  error: string = '';
}

export interface BtMoveProgress {
  readonly cancelling: boolean;
  readonly remainingSeconds: number;
  readonly name: string;
  readonly index: number;
  readonly count: number;
  readonly bytes: number;
  readonly total: number;
  readonly rate: string;
}

export interface BtDownloadTaskView {
  readonly move?: BtMoveProgress;
  readonly taskId: string;
  readonly title: string;
  readonly targetFolderName: string;
  readonly state: BtDownloadState;
  readonly progress: number;
  readonly checking?: boolean;
  readonly checkingProgress?: number;
  readonly downloadRate: number;
  readonly numPeers: number;
  readonly downloadedBytes?: number;
  readonly totalBytes?: number;
  readonly savedLocalPath?: string;
  readonly savedLocalPaths: Array<string>;
  readonly errorMessage?: string;
  readonly playableFileIndices: Array<number>;
  readonly videoCount: number;
}

export interface BtDownloadTaskDetail {
  readonly task: BtDownloadTaskView;
  readonly path: string;
  readonly targetDirUri: string;
  readonly fileBytes?: Array<number>;
  readonly canChangeTarget: boolean;
  readonly moving: boolean;
  readonly savedFiles: Array<BtSavedDownloadFile>;
  readonly savedBytes: number;
  readonly files: Array<TorrentFileInfo>;
  readonly infoHash: string;
  readonly downloadedBytes: number;
  readonly totalBytes: number;
  readonly uploadRate: number;
  readonly numSeeds: number;
  readonly numTrackers: number;
  readonly workingTrackers: number;
  readonly listenPort?: number;
  readonly hasIncoming?: boolean;
}

export interface BtSavedDownloadFile {
  readonly verified: boolean;
  readonly fileIndex: number;
  readonly uri: string;
  readonly path: string;
  readonly directoryPath: string;
  readonly relativePath: string;
}

interface PersistedDownloadJob {
  readonly taskId: string;
  readonly title: string;
  readonly targetDirUri: string;
  readonly targetFolderName: string;
  readonly targetPath: string;
  readonly state: BtDownloadState;
  readonly progress: number;
  readonly downloadedBytes: number;
  readonly totalBytes: number;
  readonly savedLocalPaths: Array<string>;
  readonly movedFileDirs?: Array<BtMovedFileDir>;
  readonly savedFiles?: Array<BtSavedFile>;
  readonly infoHash: string;
  readonly files: Array<TorrentFileInfo>;
  readonly fileIndices: Array<number>;
  readonly magnet?: string;
  readonly torrentFile?: string;
  readonly trackerUrl?: string;
  readonly keepRootFolder?: boolean;
  readonly errorMessage?: string;
  readonly cacheDirName?: string;
}

interface BtMovedFileDir {
  readonly uri: string;
  readonly folderUri: string;
}

interface BtSavedFile extends BtMovedFileDir {
  identity?: string;
  readonly torrentPath: string;
  readonly relativePath: string;
}

interface PublishedFile {
  path: string;
  identity: string;
}

interface MoveItem {
  file: BtSavedFile;
  parts: Array<string>;
  name: string;
  size: number;
}

class DownloadJob {
  move?: BtMoveProgress;
  readonly taskId: string;
  readonly title: string;
  targetDirUri: string;
  targetFolderName: string;
  input: BtDownloadInput | undefined;
  state: BtDownloadState = 'queued';
  progress: number = 0;
  downloadRate: number = 0;
  numPeers: number = 0;
  downloadedBytes: number = 0;
  totalBytes: number = 0;
  savedFiles: Array<BtSavedFile> = [];
  copyingBytes: number = 0;
  targetChange: Promise<boolean> | undefined;
  torrentFileCount: number = 0;
  nativeId: string = '';
  hasSlot: boolean = false;
  runPromise: Promise<void> | undefined;
  slotVersion: number = 0;
  wake: (() => void) | undefined;
  cancelled: boolean = false;
  errorMessage: string | undefined;
  targetPath: string = '';
  infoHash: string = '';
  files: Array<TorrentFileInfo> = [];
  fileIndices: Array<number> = [];
  magnet: string | undefined;
  torrentFile: string | undefined;
  trackerUrl: string | undefined;
  keepRootFolder: boolean = true;
  lastStatus: TorrentStatus | undefined;
  playableFileIndices: Array<number> = [];
  activeStreamCount: number = 0;
  pendingCleanup: boolean = false;
  pendingCleanupDeleteFiles: boolean = true;
  pendingCleanupRoot: string = '';
  cacheRoot: string = '';
  activeStreamStops: Set<() => Promise<void>> = new Set();

  get savedLocalPaths(): Array<string> {
    return this.savedFiles.map((file: BtSavedFile): string => file.uri);
  }

  get savedBytes(): number {
    const paths: Set<string> = new Set(this.savedFiles.map((file: BtSavedFile): string => file.torrentPath));
    return this.copyingBytes + this.files.reduce((sum: number, file: TorrentFileInfo): number =>
      sum + (paths.has(file.path) ? file.size : 0), 0);
  }

  constructor(input: BtDownloadInput, taskId?: string) {
    this.taskId = taskId ?? util.generateRandomUUID();
    this.input = input;
    this.title = input.title;
    this.targetDirUri = input.targetDirUri;
    this.targetFolderName = input.targetFolderName;
    this.infoHash = input.infoHash ?? '';
    this.files = input.selectedFiles ?? [];
    this.fileIndices = input.fileIndices.slice();
    this.magnet = input.magnet;
    this.trackerUrl = input.trackerUrl;
    this.keepRootFolder = input.keepRootFolder !== false;
    this.totalBytes = this.files.reduce((total: number, file: TorrentFileInfo): number => total + file.size, 0);
  }

  toPersisted(): PersistedDownloadJob {
    let cacheDirName: string | undefined = undefined;
    if (this.state !== 'completed' && this.cacheRoot.length > 0) {
      const slash: number = this.cacheRoot.lastIndexOf('/');
      const name: string = slash >= 0 ? this.cacheRoot.slice(slash + 1) : this.cacheRoot;
      if (name.length > 0 && name !== '.' && name !== '..' && /^[A-Za-z0-9._-]+$/.test(name)) {
        cacheDirName = name;
      }
    }
    return {
      taskId: this.taskId,
      title: this.title,
      targetDirUri: this.targetDirUri,
      targetFolderName: this.targetFolderName,
      targetPath: this.targetPath,
      state: this.state,
      progress: this.progress,
      downloadedBytes: this.downloadedBytes,
      totalBytes: this.totalBytes,
      savedLocalPaths: this.savedLocalPaths,
      savedFiles: this.savedFiles.slice(),
      infoHash: this.infoHash,
      files: this.files.slice(),
      fileIndices: this.fileIndices.slice(),
      magnet: this.magnet,
      torrentFile: this.torrentFile,
      trackerUrl: this.trackerUrl,
      keepRootFolder: this.keepRootFolder,
      errorMessage: this.errorMessage,
      cacheDirName
    };
  }

  view(): BtDownloadTaskView {
    const checking: boolean = this.state === 'downloading' && this.lastStatus?.state === 'checking';
    const checkingProgress: number | undefined = checking
      ? Math.max(0, Math.min(1, this.lastStatus?.progress ?? 0))
      : undefined;
    return {
      move: this.move,
      taskId: this.taskId, title: this.title, targetFolderName: this.targetFolderName,
      state: this.state, progress: this.progress, checking, checkingProgress, downloadRate: this.downloadRate, numPeers: this.numPeers,
      downloadedBytes: this.downloadedBytes, totalBytes: this.totalBytes,
      savedLocalPath: this.savedFiles[0]?.uri, savedLocalPaths: this.savedLocalPaths, errorMessage: this.errorMessage,
      playableFileIndices: this.playableFileIndices.slice(),
      videoCount: this.files.filter((file: TorrentFileInfo): boolean => file.isVideo).length
    };
  }
}

const PARALLEL_DOWNLOADS: number = 2;
const POLL_INTERVAL_MS: number = 500;
const METADATA_TIMEOUT_MS: number = 30_000;
const FILE_IDLE_TIMEOUT_MS: number = 60_000;
const COPY_CHUNK_BYTES: number = 1024 * 1024;
const MIB: number = 1024 * 1024;
const PERSIST_PROGRESS_MS: number = 3_000;
let startupCleanup: Promise<void> | undefined;

export function cleanBtDownloadCache(cacheDir: string): Promise<void> {
  if (startupCleanup === undefined) {
    const dir: string = cacheDir + '/bt-download';
    const keepFile: string = cacheDir + '/bt-download-keep.json';
    startupCleanup = fs.access(dir).then(async (exists: boolean): Promise<void> => {
      if (!exists) return;
      let keep: Set<string> = new Set();
      try {
        if (await fs.access(keepFile)) {
          const parsed: Array<string> = JSON.parse(await fs.readText(keepFile)) as Array<string>;
          if (Array.isArray(parsed)) {
            keep = new Set(parsed.filter((id: string): boolean => typeof id === 'string' && id.length > 0));
          }
        }
      } catch (_) {}
      if (keep.size === 0) {
        await fs.rmdir(dir);
        return;
      }
      const entries: Array<string> = await fs.listFile(dir).catch((): Array<string> => []);
      for (const name of entries) {
        if (!keep.has(name)) {
          await fs.rmdir(dir + '/' + name).catch((): void => {});
        }
      }
    }).catch((): void => {});
  }
  return startupCleanup;
}

class DownloadActiveStreamAdapter implements ActiveBtStreamAdapter {
  private readonly getStatus: () => TorrentStatus | undefined;
  private readonly getStatusAsync: () => Promise<TorrentStatus | undefined>;
  private readonly getBufferProgress: (positionMs: number, durationMs: number) => BtBufferProgressSnapshot | undefined;
  private readonly getBufferProgressAsync: (positionMs: number, durationMs: number) => Promise<BtBufferProgressSnapshot | undefined>;

  constructor(
    getStatus: () => TorrentStatus | undefined,
    getStatusAsync: () => Promise<TorrentStatus | undefined>,
    getBufferProgress: (positionMs: number, durationMs: number) => BtBufferProgressSnapshot | undefined,
    getBufferProgressAsync: (positionMs: number, durationMs: number) => Promise<BtBufferProgressSnapshot | undefined>
  ) {
    this.getStatus = getStatus;
    this.getStatusAsync = getStatusAsync;
    this.getBufferProgress = getBufferProgress;
    this.getBufferProgressAsync = getBufferProgressAsync;
  }

  status(): TorrentStatus | undefined {
    return this.getStatus();
  }

  statusAsync(): Promise<TorrentStatus | undefined> {
    return this.getStatusAsync();
  }

  bufferProgress(positionMs: number, durationMs: number): BtBufferProgressSnapshot | undefined {
    return this.getBufferProgress(positionMs, durationMs);
  }

  bufferProgressAsync(positionMs: number, durationMs: number): Promise<BtBufferProgressSnapshot | undefined> {
    return this.getBufferProgressAsync(positionMs, durationMs);
  }
}

export class BtDownloadManager {
  private static instance: BtDownloadManager | undefined;
  private readonly context: common.UIAbilityContext;
  private readonly notifier: CopyNotifier;
  private readonly folders: LocalFolderRepository = new LocalFolderRepository();
  private readonly jobs: Map<string, DownloadJob> = new Map();
  private readonly editingCompletedJobs: Set<string> = new Set();
  private readonly listeners: Set<() => void> = new Set();
  private running: number = 0;
  private concurrency: number = PARALLEL_DOWNLOADS;
  private notifying: boolean = false;
  private notificationTail: Promise<void> = Promise.resolve();
  private persistTail: Promise<void> = Promise.resolve();
  private lastPersistMs: number = 0;
  private didFail: boolean = false;

  static get(context: common.UIAbilityContext): BtDownloadManager {
    if (BtDownloadManager.instance === undefined) BtDownloadManager.instance = new BtDownloadManager(context);
    return BtDownloadManager.instance;
  }

  private constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.notifier = new CopyNotifier(context, (): void => {
      for (const job of Array.from(this.jobs.values())) {
        if (job.hasSlot) void this.cancel(job.taskId);
      }
    }, true);
    void this.restore();
  }

  private stateFilePath(): string | undefined {
    const dir: string | undefined = this.context.filesDir;
    return typeof dir === 'string' && dir.length > 0 ? dir + '/bt-downloads-state.json' : undefined;
  }

  private torrentFileDir(): string | undefined {
    const dir: string | undefined = this.context.filesDir;
    return typeof dir === 'string' && dir.length > 0 ? dir + '/bt-torrents' : undefined;
  }

  private async saveTorrentBytes(taskId: string, bytes: ArrayBuffer): Promise<string | undefined> {
    const dir: string | undefined = this.torrentFileDir();
    if (dir === undefined) return undefined;
    try {
      if (!(await fs.access(dir))) await fs.mkdir(dir);
      const path: string = dir + '/' + taskId + '.torrent';
      const file: fs.File = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, bytes);
      } finally {
        await fs.close(file);
      }
      return path;
    } catch (_) {
      return undefined;
    }
  }

  private async readTorrentBytes(path: string): Promise<ArrayBuffer | undefined> {
    try {
      const stat: fs.Stat = await fs.stat(path);
      if (stat.size <= 0 || stat.size > 8 * 1024 * 1024) return undefined;
      const file: fs.File = await fs.open(path, fs.OpenMode.READ_ONLY);
      try {
        const buffer: ArrayBuffer = new ArrayBuffer(stat.size);
        const count: number = await fs.read(file.fd, buffer);
        return count === stat.size ? buffer : undefined;
      } finally {
        await fs.close(file);
      }
    } catch (_) {
      return undefined;
    }
  }

  private deleteTorrentFile(path: string | undefined): void {
    if (path !== undefined && path.length > 0) void fs.unlink(path).catch((): void => {});
  }

  private schedulePersist(): Promise<void> {
    const statePath: string | undefined = this.stateFilePath();
    if (statePath === undefined) return Promise.resolve();
    const payload: string = JSON.stringify(Array.from(this.jobs.values()).map((job: DownloadJob): PersistedDownloadJob =>
      job.toPersisted()));
    const keepIdSet: Set<string> = new Set<string>();
    for (const job of this.jobs.values()) {
      if (job.state === 'completed') continue;
      keepIdSet.add(job.taskId);
      if (job.cacheRoot.length > 0) {
        const slash: number = job.cacheRoot.lastIndexOf('/');
        const dirName: string = slash >= 0 ? job.cacheRoot.slice(slash + 1) : job.cacheRoot;
        if (dirName.length > 0) keepIdSet.add(dirName);
      }
    }
    const keepIds: Array<string> = Array.from(keepIdSet);
    const keepPath: string = this.context.cacheDir + '/bt-download-keep.json';
    this.lastPersistMs = Date.now();
    const writeState: Promise<void> = this.persistTail.then(async (): Promise<void> => {
      const temp: string = statePath + '.tmp';
      const file: fs.File = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, payload);
      } finally {
        await fs.close(file);
      }
      await fs.rename(temp, statePath);
    });
    this.persistTail = writeState.catch((): void => {}).then(async (): Promise<void> => {
      try {
        const keepTemp: string = keepPath + '.tmp';
        const kf: fs.File = await fs.open(keepTemp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        try {
          await fs.write(kf.fd, JSON.stringify(keepIds));
        } finally {
          await fs.close(kf);
        }
        await fs.rename(keepTemp, keepPath);
      } catch (_) {}
    });
    return writeState;
  }

  private async restore(): Promise<void> {
    const statePath: string | undefined = this.stateFilePath();
    if (statePath === undefined) return;
    try {
      if (!(await fs.access(statePath))) return;
      const raw: Array<PersistedDownloadJob> = JSON.parse(await fs.readText(statePath)) as Array<PersistedDownloadJob>;
      if (!Array.isArray(raw)) return;
      let restored: boolean = false;
      for (const item of raw) {
        if (typeof item?.taskId !== 'string' || item.taskId.length === 0 || this.jobs.has(item.taskId)) continue;
        if (typeof item.title !== 'string' || typeof item.targetDirUri !== 'string' || typeof item.targetFolderName !== 'string') continue;
        const files: Array<TorrentFileInfo> = Array.isArray(item.files) ? item.files : [];
        const fileIndices: Array<number> = Array.isArray(item.fileIndices) ? item.fileIndices : [];
        const input: BtDownloadInput = {
          magnet: typeof item.magnet === 'string' ? item.magnet : undefined,
          title: item.title,
          fileIndices,
          selectedFiles: files,
          infoHash: typeof item.infoHash === 'string' ? item.infoHash : undefined,
          targetDirUri: item.targetDirUri,
          targetFolderName: item.targetFolderName,
          trackerUrl: typeof item.trackerUrl === 'string' ? item.trackerUrl : undefined,
          keepRootFolder: item.keepRootFolder !== false
        };
        const job: DownloadJob = new DownloadJob(input, item.taskId);
        job.targetPath = typeof item.targetPath === 'string' ? item.targetPath : '';
        job.progress = typeof item.progress === 'number' && Number.isFinite(item.progress) ? item.progress : 0;
        job.downloadedBytes = typeof item.downloadedBytes === 'number' && Number.isFinite(item.downloadedBytes) ? item.downloadedBytes : 0;
        job.totalBytes = typeof item.totalBytes === 'number' && Number.isFinite(item.totalBytes) ? item.totalBytes : job.totalBytes;
        job.savedFiles = this.restoreSavedFiles(item, files);
        job.torrentFile = typeof item.torrentFile === 'string' ? item.torrentFile : undefined;
        job.errorMessage = typeof item.errorMessage === 'string' ? item.errorMessage : undefined;
        if (item.state !== 'completed' && typeof item.cacheDirName === 'string' &&
          item.cacheDirName !== '.' && item.cacheDirName !== '..' && /^[A-Za-z0-9._-]+$/.test(item.cacheDirName)) {
          job.cacheRoot = this.context.cacheDir + '/bt-download/' + item.cacheDirName;
        }
        if (item.state === 'completed') {
          job.state = 'completed';
          job.progress = 1;
          job.input = undefined;
        } else if (item.state === 'error') {
          job.state = 'error';
        } else {
          // Previously active or paused tasks restore as paused so user can resume from partial files.
          job.state = 'paused';
        }
        this.jobs.set(job.taskId, job);
        restored = true;
      }
      if (restored) this.emit();
    } catch (_) {}
  }

  private restoreSavedFiles(item: PersistedDownloadJob, files: Array<TorrentFileInfo>): Array<BtSavedFile> {
    if (Array.isArray(item.savedFiles)) return item.savedFiles.filter((file: BtSavedFile): boolean =>
      typeof file?.uri === 'string' && typeof file.folderUri === 'string' &&
      typeof file.torrentPath === 'string' && typeof file.relativePath === 'string');
    const moved: Array<BtMovedFileDir> = Array.isArray(item.movedFileDirs) ? item.movedFileDirs : [];
    const uris: Array<string> = Array.isArray(item.savedLocalPaths) ? item.savedLocalPaths : [];
    return uris.filter((uri: string): boolean => typeof uri === 'string' && uri.length > 0)
      .map((uri: string, index: number): BtSavedFile => {
        const path: string = new fileUri.FileUri(uri).path;
        const name: string = path.slice(path.lastIndexOf('/') + 1);
        const folderUri: string = moved.find((entry: BtMovedFileDir): boolean =>
          entry?.uri === uri && typeof entry.folderUri === 'string')?.folderUri ?? item.targetDirUri;
        // Old incomplete jobs saved a prefix in file order. Completed lists may have had rows removed.
        const torrentPath: string = item.state === 'completed' ? files.find((file: TorrentFileInfo): boolean =>
          file.path.slice(file.path.lastIndexOf('/') + 1) === name)?.path ?? '' : files[index]?.path ?? '';
        return { uri, folderUri, relativePath: name, torrentPath };
      });
  }

  enqueue(input: BtDownloadInput): Promise<string> {
    const job: DownloadJob = new DownloadJob(input);
    if (input.torrentBytes !== undefined) {
      void this.saveTorrentBytes(job.taskId, input.torrentBytes).then((path: string | undefined): void => {
        if (path !== undefined && this.jobs.has(job.taskId) && job.state !== 'completed') {
          job.torrentFile = path;
          this.schedulePersist();
        } else {
          this.deleteTorrentFile(path);
        }
      });
    }
    this.jobs.set(job.taskId, job);
    this.pump();
    this.emit();
    this.schedulePersist();
    return Promise.resolve(job.taskId);
  }

  setConcurrency(limit: number): void {
    if (this.concurrency === limit) return;
    this.concurrency = limit;
    this.pump();
    this.emit();
  }

  pause(taskId: string): void {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    if (job === undefined || job.cancelled || (job.state !== 'queued' && job.state !== 'downloading')) return;
    job.state = 'paused';
    job.downloadRate = 0;
    job.playableFileIndices = [];
    if (job.nativeId.length > 0) torrentNapi.pauseTask(job.nativeId);
    this.releaseSlot(job);
    this.pump();
    this.emit();
    this.schedulePersist();
  }

  resume(taskId: string): void {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    if (job === undefined || job.state !== 'paused' || job.cancelled) return;
    job.state = 'queued';
    job.playableFileIndices = [];
    this.pump();
    this.emit();
    this.schedulePersist();
  }

  async retry(taskId: string): Promise<boolean> {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    if (job === undefined || job.state !== 'error' || job.cancelled || job.runPromise !== undefined ||
      job.activeStreamCount > 0) {
      return false;
    }
    if (!this.hasDownloadSource(job)) return false;
    if (job.pendingCleanup) {
      job.pendingCleanup = false;
      job.pendingCleanupRoot = '';
      job.pendingCleanupDeleteFiles = true;
      await this.releaseTorrent(job, false);
      if (job.cancelled || job.state !== 'error' || job.runPromise !== undefined || job.activeStreamCount > 0) {
        return false;
      }
    }
    job.state = 'queued';
    job.downloadRate = 0;
    job.numPeers = 0;
    job.lastStatus = undefined;
    job.playableFileIndices = [];
    job.errorMessage = undefined;
    this.pump();
    this.emit();
    this.schedulePersist();
    return true;
  }

  private canChangeTarget(job: DownloadJob): boolean {
    return !job.cancelled && (job.state === 'queued' || job.state === 'downloading' || job.state === 'paused' ||
      (job.state === 'error' && this.hasDownloadSource(job)));
  }

  private hasDownloadSource(job: DownloadJob): boolean {
    const input: BtDownloadInput | undefined = job.input;
    return input !== undefined && (input.magnet !== undefined || input.torrentBytes !== undefined || job.torrentFile !== undefined);
  }

  async changeTargetDirectory(taskId: string, targetDirUri: string, targetFolderName: string): Promise<boolean> {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    if (job === undefined || !this.canChangeTarget(job) || job.targetChange !== undefined) return false;
    const change: Promise<boolean> = this.updateTargetDirectory(job, targetDirUri, targetFolderName);
    job.targetChange = change;
    try {
      return await change;
    } finally {
      job.targetChange = undefined;
    }
  }

  private async updateTargetDirectory(job: DownloadJob, targetDirUri: string, targetFolderName: string): Promise<boolean> {
    const path: string = await this.folders.writablePath(targetDirUri);
    if (!this.canChangeTarget(job)) return false;
    const oldUri: string = job.targetDirUri;
    const oldName: string = job.targetFolderName;
    const oldPath: string = job.targetPath;
    job.targetDirUri = targetDirUri;
    job.targetFolderName = targetFolderName;
    job.targetPath = path;
    try {
      await this.schedulePersist();
    } catch (error) {
      job.targetDirUri = oldUri;
      job.targetFolderName = oldName;
      job.targetPath = oldPath;
      throw error as Error;
    }
    this.emit();
    return true;
  }

  async cancel(taskId: string, deleteFiles: boolean = false): Promise<void> {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    if (job === undefined || job.state === 'completed' || job.cancelled) return;
    job.cancelled = true;
    job.playableFileIndices = [];
    job.pendingCleanup = false;
    job.pendingCleanupDeleteFiles = true;
    job.pendingCleanupRoot = '';
    const stops: Array<() => Promise<void>> = Array.from(job.activeStreamStops);
    job.activeStreamStops.clear();
    if (stops.length > 0) {
      await Promise.all(stops.map((stopFn: () => Promise<void>): Promise<void> => stopFn().catch((): void => {})));
    }
    if (!deleteFiles) this.jobs.delete(taskId);
    const releasePromise: Promise<void> = job.state !== 'copying' ? this.releaseTorrent(job) : Promise.resolve();
    job.wake?.();
    this.emit();
    this.schedulePersist();
    await releasePromise;
    if (job.runPromise !== undefined) {
      await job.runPromise;
    } else {
      const cacheDir: string = job.cacheRoot.length > 0 ? job.cacheRoot : (this.context.cacheDir + '/bt-download/' + job.taskId);
      await fs.rmdir(cacheDir).catch((): void => {});
    }
    if (deleteFiles && job.savedFiles.length > 0) {
      try {
        while (job.savedFiles.length > 0) {
          const file: BtSavedFile = job.savedFiles[job.savedFiles.length - 1];
          await this.deleteSavedFile(file);
          job.savedFiles.pop();
          await this.clearFileHistory(file.uri);
        }
      } catch (error) {
        job.cancelled = false;
        job.state = 'error';
        job.errorMessage = '无法删除已保存文件，请检查目录权限';
        this.emit();
        this.schedulePersist();
        throw error as Error;
      }
    }
    this.deleteTorrentFile(job.torrentFile);
    if (deleteFiles) {
      this.jobs.delete(taskId);
      this.emit();
      this.schedulePersist();
    }
  }

  clearCompleted(taskId?: string): boolean {
    if (taskId === undefined ? this.editingCompletedJobs.size > 0 : this.editingCompletedJobs.has(taskId)) return false;
    for (const job of this.jobs.values()) {
      if (job.state === 'completed' && (taskId === undefined || job.taskId === taskId)) {
        this.deleteTorrentFile(job.torrentFile);
        this.jobs.delete(job.taskId);
      }
    }
    this.emit();
    this.schedulePersist();
    return true;
  }

  async confirmLegacyFile(taskId: string, uri: string): Promise<void> {
    const job = this.jobs.get(taskId);
    const file = job?.savedFiles.find((item: BtSavedFile): boolean => item.uri === uri);
    if (job?.state !== 'completed' || !file || file.identity !== undefined || this.editingCompletedJobs.has(taskId)) {
      throw new Error('BT_INVALID_FILE');
    }
    this.editingCompletedJobs.add(taskId);
    try {
      const expected = job.files.find((item: TorrentFileInfo): boolean => item.path === file.torrentPath);
      const stat = fs.lstatSync(await this.checkedSavedPath(file));
      if (!expected || stat.size !== expected.size) throw new Error('BT_FILE_CHANGED');
      file.identity = this.fileIdentity(stat);
      await this.schedulePersist();
    } catch (error) {
      file.identity = undefined;
      throw error as Error;
    } finally {
      this.editingCompletedJobs.delete(taskId);
      this.emit();
    }
  }

  private async deleteSavedFile(file: BtSavedFile): Promise<'deleted' | 'missing'> {
    try {
      await this.unlinkVerified(file);
      return 'deleted';
    } catch (error) {
      if ((error as BusinessError).code === 13900002) return 'missing';
      throw error as Error;
    }
  }

  private async clearFileHistory(uri: string): Promise<void> {
    const result = await new PlaybackHistoryStore(this.context).remove(uri);
    this.notifyLibrary();
    if (result.status === 'error') throw new Error('BT_HISTORY_FAILED');
  }

  async removeCompletedFile(taskId: string, fileUriStr: string, deleteLocalFile: boolean):
    Promise<'deleted' | 'missing' | 'record'> {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    const file: BtSavedFile | undefined = job?.savedFiles.find((item: BtSavedFile): boolean => item.uri === fileUriStr);
    if (job?.state !== 'completed' || file === undefined || this.editingCompletedJobs.has(taskId)) {
      throw new Error('BT_INVALID_FILE');
    }
    this.editingCompletedJobs.add(taskId);
    try {
      const result = deleteLocalFile ? await this.deleteSavedFile(file) : 'record';
      job.savedFiles = job.savedFiles.filter((item: BtSavedFile): boolean => item !== file);
      if (job.savedFiles.length === 0) {
        this.deleteTorrentFile(job.torrentFile);
        this.jobs.delete(taskId);
      }
      this.emit();
      await this.schedulePersist();
      if (deleteLocalFile) await this.clearFileHistory(file.uri);
      return result;
    } finally {
      this.editingCompletedJobs.delete(taskId);
      this.emit();
    }
  }

  async moveCompletedFile(taskId: string, fileUriStr: string, targetDirUri: string): Promise<string> {
    const paths: Array<string> = await this.moveSavedFiles(taskId, [fileUriStr], targetDirUri);
    return paths[0];
  }

  async moveCompletedFiles(taskId: string, fileUris: Array<string>, targetDirUri: string): Promise<void> {
    await this.moveSavedFiles(taskId, fileUris, targetDirUri);
  }

  cancelMove(taskId: string): void {
    const job = this.jobs.get(taskId);
    const progress = job?.move;
    if (job === undefined || progress === undefined || progress.cancelling) return;
    job.move = { name: progress.name, index: progress.index, count: progress.count, bytes: progress.bytes,
      total: progress.total, rate: progress.rate, remainingSeconds: progress.remainingSeconds, cancelling: true };
    this.emit();
  }

  async moveFilesWithResult(taskId: string, fileUris: Array<string>, targetDirUri: string): Promise<BtMoveResult> {
    const result = new BtMoveResult();
    try {
      await this.moveSavedFiles(taskId, fileUris, targetDirUri, result);
    } catch (error) {
      const message = (error as Error).message;
      if (message === 'BT_MOVE_CANCELLED') result.cancelled = true;
      else result.error = message || 'BT_MOVE_FAILED';
    }
    result.pending = result.remainingUris.length - result.failed.length;
    return result;
  }

  private async moveSavedFiles(taskId: string, fileUris: Array<string>, targetDirUri: string,
    result: BtMoveResult = new BtMoveResult()): Promise<Array<string>> {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    const uris: Array<string> = Array.from(new Set(fileUris));
    result.remainingUris = uris;
    const selected: Array<BtSavedFile> = job?.savedFiles.filter((file: BtSavedFile): boolean => uris.includes(file.uri)) ?? [];
    if (job?.state !== 'completed' || selected.length === 0 || selected.length !== uris.length ||
      this.editingCompletedJobs.has(taskId)) {
      throw new Error('BT_INVALID_FILE');
    }
    this.editingCompletedJobs.add(taskId);
    job.move = { name: '', index: 0, count: selected.length, bytes: 0, total: 0, rate: '',
      remainingSeconds: -1, cancelling: false };
    this.emit();
    const checkMove = (): void => {
      if (job.move?.cancelling) throw new Error('BT_MOVE_CANCELLED');
    };
    let current: BtSavedFile | undefined = undefined;
    const moved: Array<string> = [];
    let changed: boolean = false;
    try {
      const destDir: string = await this.folders.writablePath(targetDirUri);
      const plan: Array<MoveItem> = [];
      let total: number = 0;
      for (const file of selected) {
        checkMove();
        current = file;
        const sourcePath: string = await this.savedSourcePath(file);
        const parts: Array<string> = splitBtRelativePath(file.relativePath);
        const name: string = parts.pop() ?? '';
        const dir: string = [destDir.replace(/\/+$/, ''), ...this.destinationParts(destDir, parts)].join('/');
        if (sourcePath.slice(0, sourcePath.lastIndexOf('/')) === dir) {
          moved.push(file.uri);
          result.skipped++;
          uris.splice(uris.indexOf(file.uri), 1);
          continue;
        }
        const stat: fs.Stat = await fs.lstat(sourcePath);
        plan.push({ file, parts, name, size: stat.size });
        total += stat.size;
      }
      const meter = new RateMeter();
      const start = Date.now();
      let done: number = 0;
      for (let i = 0; i < plan.length; i++) {
        const item = plan[i];
        const file = item.file;
        checkMove();
        current = file;
        if (await statfs.getFreeSize(destDir) < item.size) throw new Error('BT_NO_SPACE');
        const sourcePath = await this.savedSourcePath(file);
        const dir = await this.checkedDirectory(destDir, item.parts, true);
        const report = (written: number): void => {
          checkMove();
          const bytes = done + written;
          const elapsed = Date.now() - start;
          job.move = { name: item.name, index: i + 1, count: plan.length, bytes, total,
            rate: meter.push(Date.now(), bytes), cancelling: false,
            remainingSeconds: bytes > 0 && elapsed >= 1000 ? Math.ceil((total - bytes) * elapsed / bytes / 1000) : -1 };
          this.emit();
        };
        report(0);
        const copy = await this.copyFile(sourcePath, dir, item.name, item.size, undefined, report, checkMove, file);
        const finalPath = copy.path;
        const index: number = job.savedFiles.indexOf(file);
        const newUri: string = fileUri.getUriFromPath(finalPath);
        const destination: BtSavedFile = { uri: newUri, folderUri: targetDirUri, torrentPath: file.torrentPath,
          relativePath: file.relativePath, identity: copy.identity };
        try {
          job.savedFiles[index] = destination;
          // Keep the original until the new location is durable.
          await this.schedulePersist();
          await this.unlinkVerified(file, destination);
          moved.push(newUri);
          done += item.size;
        } catch (error) {
          job.savedFiles[index] = file;
          // If recording the rollback fails, either persisted location must still exist.
          await this.schedulePersist();
          await this.unlinkVerified(destination);
          throw error as Error;
        }
        changed = true;
        result.moved++;
        uris.splice(uris.indexOf(file.uri), 1);
        current = undefined;
        const history = await new PlaybackHistoryStore(this.context).relocate(file.uri, job.savedFiles[index].uri,
          finalPath.slice(finalPath.lastIndexOf('/') + 1));
        if (history.status === 'error') throw new Error('BT_HISTORY_FAILED');
        this.emit();
      }
      return moved;
    } catch (error) {
      if (current !== undefined && (error as Error).message !== 'BT_MOVE_CANCELLED') {
        result.failed.push(current.relativePath);
      }
      throw error as Error;
    } finally {
      job.move = undefined;
      if (changed) this.notifyLibrary();
      this.editingCompletedJobs.delete(taskId);
      this.emit();
    }
  }

  private notifyLibrary(): void {
    AppStorage.setOrCreate('btDownloadCompletedRevision', (AppStorage.get<number>('btDownloadCompletedRevision') ?? 0) + 1);
  }

  private destinationParts(base: string, parts: Array<string>): Array<string> {
    const path = base.replace(/\/+$/, '');
    for (let count: number = parts.length; count > 0; count--) {
      if (path.endsWith('/' + parts.slice(0, count).join('/'))) return parts.slice(count);
    }
    return parts;
  }

  private async checkedDirectory(base: string, parts: Array<string>, create: boolean): Promise<string> {
    let path: string = base.replace(/\/+$/, '');
    if (create) parts = this.destinationParts(path, parts);
    for (const part of parts) {
      path += '/' + part;
      if (create && !(await fs.access(path))) {
        try {
          await fs.mkdir(path);
        } catch (error) {
          if (!(await fs.access(path))) throw error as Error;
        }
      }
      const stat: fs.Stat = await fs.lstat(path);
      if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('BT_INVALID_FILE');
    }
    return path;
  }

  private fileIdentity(stat: fs.Stat): string {
    if (!stat.isFile()) throw new Error('BT_FILE_CHANGED');
    return `${stat.ino}:${stat.size}:${stat.mtimeNs ?? stat.mtime}:${stat.ctimeNs ?? stat.ctime}`;
  }

  private verifyIdentity(file: BtSavedFile, stat: fs.Stat): void {
    if (file.identity === undefined) throw new Error('BT_FILE_UNVERIFIED');
    if (this.fileIdentity(stat) !== file.identity) throw new Error('BT_FILE_CHANGED');
  }

  private async unlinkVerified(file: BtSavedFile, destination?: BtSavedFile): Promise<void> {
    const path = await this.checkedSavedPath(file);
    if (destination) this.verifyIdentity(destination, fs.lstatSync(await this.checkedSavedPath(destination)));
    this.verifyIdentity(file, fs.lstatSync(path));
    fs.unlinkSync(path);
  }

  private async savedSourcePath(file: BtSavedFile): Promise<string> {
    const path = await this.checkedSavedPath(file);
    this.verifyIdentity(file, await fs.lstat(path));
    return path;
  }

  private async checkedSavedPath(file: BtSavedFile): Promise<string> {
    const base: string = (await this.folders.writablePath(file.folderUri)).replace(/\/+$/, '');
    const path: string = new fileUri.FileUri(file.uri).path;
    if (!path.startsWith(base + '/')) throw new Error('BT_INVALID_FILE');
    const parts: Array<string> = splitBtRelativePath(path.slice(base.length + 1));
    parts.pop();
    await this.checkedDirectory(base, parts, false);
    return path;
  }

  private async copyFile(sourcePath: string, destDir: string, name: string, size: number, job?: DownloadJob,
    reportMove?: (written: number) => void, checkMove?: () => void, movingFile?: BtSavedFile): Promise<PublishedFile> {
    const stat = await fs.lstat(sourcePath);
    if (!stat.isFile() || (reportMove !== undefined && stat.size !== size)) throw new Error('BT_INVALID_FILE');
    const alreadySaved: number = job?.savedBytes ?? 0;
    const part: string = destDir + '/.' + util.generateRandomUUID() + '.xplayer.part';
    const output: number = await torrentNapi.createDownloadPartAsync(part);
    let outputStat: fs.Stat | undefined;
    let saved: boolean = false;
    try {
      try {
        const source: fs.File = await fs.open(sourcePath, fs.OpenMode.READ_ONLY);
        try {
          if (movingFile) this.verifyIdentity(movingFile, fs.statSync(source.fd));
          const buffer: ArrayBuffer = new ArrayBuffer(COPY_CHUNK_BYTES);
          let lastReport: number = Date.now();
          for (let bytes: number = 0; bytes < size;) {
            if (job !== undefined) this.check(job);
            checkMove?.();
            const count: number = await fs.read(source.fd, buffer, { length: Math.min(buffer.byteLength, size - bytes) });
            if (count <= 0) throw new Error('BT_COPY_READ_FAILED');
            for (let written: number = 0; written < count;) {
              const result: number = await fs.write(output, buffer.slice(written, count));
              if (result <= 0) throw new Error('BT_COPY_WRITE_FAILED');
              written += result;
            }
            bytes += count;
            if (job !== undefined) {
              job.copyingBytes = bytes;
              job.progress = (alreadySaved + bytes) / job.totalBytes;
            }
            if (Date.now() - lastReport >= POLL_INTERVAL_MS || (reportMove !== undefined && bytes === size)) {
              lastReport = Date.now();
              if (reportMove !== undefined) reportMove(bytes);
              else {
                this.reportNotification();
                this.emit();
              }
            }
          }
          await fs.fsync(output);
          if (movingFile) this.verifyIdentity(movingFile, fs.statSync(source.fd));
        } finally {
          await fs.close(source);
        }
      } finally {
        try {
          outputStat = fs.statSync(output);
        } finally {
          await fs.close(output);
        }
      }
      if (outputStat.size !== size) throw new Error('BT_COPY_WRITE_FAILED');
      const dot: number = name.lastIndexOf('.');
      const stem: string = dot > 0 ? name.slice(0, dot) : name;
      const extension: string = dot > 0 ? name.slice(dot) : '';
      for (let i: number = 0;; i++) {
        if (job !== undefined) this.check(job);
        checkMove?.();
        const target: string = destDir + '/' + (i === 0 ? name : `${stem} (${i})${extension}`);
        if (this.fileIdentity(fs.lstatSync(part)) !== this.fileIdentity(outputStat)) throw new Error('BT_FILE_CHANGED');
        if (await torrentNapi.finishDownloadPartAsync(part, target)) {
          saved = true;
          const published = fs.lstatSync(target);
          if (published.ino !== outputStat.ino || published.size !== size) throw new Error('BT_FILE_CHANGED');
          return { path: target, identity: this.fileIdentity(published) };
        }
      }
    } finally {
      if (job !== undefined) job.copyingBytes = 0;
      if (!saved && outputStat !== undefined) {
        try {
          if (this.fileIdentity(fs.lstatSync(part)) === this.fileIdentity(outputStat)) fs.unlinkSync(part);
        } catch (error) {
          if ((error as BusinessError).code !== 13900002) throw error as Error;
        }
      }
    }
  }

  list(): Array<BtDownloadTaskView> {
    return Array.from(this.jobs.values()).map((job: DownloadJob): BtDownloadTaskView => job.view());
  }

  detail(taskId: string): BtDownloadTaskDetail | undefined {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    if (job === undefined) return undefined;
    const connected: boolean = job.state === 'downloading' && job.nativeId.length > 0;
    const status: TorrentStatus | undefined = job.lastStatus;
    const useStatusProgress: boolean = connected && status !== undefined &&
      ((status.state !== 'checking' && status.totalBytes > 0) || status.downloadedBytes >= job.downloadedBytes);
    const checking: boolean = connected && status !== undefined && status.state === 'checking';
    const checkingProgress: number | undefined = checking && status !== undefined
      ? Math.max(0, Math.min(1, status.progress))
      : undefined;
    const view: BtDownloadTaskView = connected && status !== undefined ? {
      taskId: job.taskId, title: job.title, targetFolderName: job.targetFolderName,
      state: job.state, progress: useStatusProgress ? status.progress : job.progress,
      checking, checkingProgress,
      downloadRate: status.downloadRate, numPeers: status.numPeers,
      downloadedBytes: useStatusProgress ? status.downloadedBytes : job.downloadedBytes,
      totalBytes: status.totalBytes > 0 ? status.totalBytes : job.totalBytes,
      savedLocalPath: job.savedFiles[0]?.uri, savedLocalPaths: job.savedLocalPaths, errorMessage: job.errorMessage,
      playableFileIndices: job.playableFileIndices.slice(),
      videoCount: job.files.filter((file: TorrentFileInfo): boolean => file.isVideo).length
    } : job.view();
    const savedFiles: Array<BtSavedDownloadFile> = job.savedFiles.map((file: BtSavedFile): BtSavedDownloadFile => {
      const path: string = new fileUri.FileUri(file.uri).path;
      const directoryPath: string = path.slice(0, path.lastIndexOf('/'));
      const fileIndex: number = job.files.find((item: TorrentFileInfo): boolean => item.path === file.torrentPath)?.index ?? -1;
      return { fileIndex, verified: file.identity !== undefined, uri: file.uri, path, directoryPath, relativePath: file.relativePath };
    });
    let path: string = job.targetPath;
    if (job.state === 'completed' && savedFiles.length > 0) {
      path = savedFiles[0].directoryPath;
      const folderUri: string = job.savedFiles[0].folderUri;
      for (let i: number = 1; i < savedFiles.length; i++) {
        if (job.savedFiles[i].folderUri !== folderUri) {
          path = '';
          break;
        }
        const file: BtSavedDownloadFile = savedFiles[i];
        while (path.length > 0 && file.directoryPath !== path && !file.directoryPath.startsWith(path + '/')) {
          path = path.slice(0, path.lastIndexOf('/'));
        }
      }
    }
    return { task: view, path, fileBytes: status?.fileBytes, targetDirUri: job.targetDirUri, canChangeTarget: this.canChangeTarget(job),
      moving: this.editingCompletedJobs.has(taskId), savedFiles, savedBytes: job.savedBytes,
      files: job.files.slice(), infoHash: job.infoHash,
      downloadedBytes: useStatusProgress && status !== undefined ? status.downloadedBytes : job.downloadedBytes,
      totalBytes: connected && status !== undefined && status.totalBytes > 0 ? status.totalBytes : job.totalBytes,
      uploadRate: connected ? status?.uploadRate ?? 0 : 0,
      numSeeds: connected ? status?.numSeeds ?? 0 : 0, numTrackers: status?.numTrackers ?? 0,
      workingTrackers: connected ? status?.workingTrackers ?? 0 : 0,
      listenPort: connected ? status?.listenPort : undefined,
      hasIncoming: connected ? status?.hasIncoming : undefined };
  }

  activeCount(): number {
    return Array.from(this.jobs.values()).filter((job: DownloadJob): boolean =>
      job.move !== undefined || isBtTransferActive(job.state)).length;
  }

  hasActiveStream(taskId: string): boolean {
    return (this.jobs.get(taskId)?.activeStreamCount ?? 0) > 0;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private emit(): void {
    AppStorage.setOrCreate('btActiveDownloads', this.activeCount());
    for (const listener of this.listeners) listener();
  }

  private jobNotificationPhase(job: DownloadJob): TransferTaskPhase {
    if (job.state === 'copying') return 'saving';
    const st: TorrentStatus | undefined = job.lastStatus;
    if (st?.state === 'checking') return 'checking';
    if (job.nativeId.length === 0 || st === undefined || st.state === 'metadata') return 'preparing';
    return 'downloading';
  }

  private jobNotificationBytes(job: DownloadJob): number {
    return job.state === 'copying' ? job.savedBytes : job.downloadedBytes;
  }

  private jobNotificationRate(job: DownloadJob): number {
    return job.state === 'downloading' ? Math.max(0, job.downloadRate) : 0;
  }

  private reportNotification(force: boolean = false): void {
    const running: Array<DownloadJob> = [];
    let queuedCount: number = 0;
    for (const job of this.jobs.values()) {
      if (job.hasSlot && !job.cancelled) {
        running.push(job);
      } else if (job.state === 'queued' && !job.cancelled) {
        queuedCount += 1;
      }
    }
    if (running.length === 0 && queuedCount === 0) return;
    if (running.length === 1) {
      const single: DownloadJob = running[0];
      const snapshot: TransferSourceSnapshot = {
        kind: 'bt',
        runningCount: 1,
        queuedCount,
        title: single.title,
        phase: this.jobNotificationPhase(single),
        bytes: this.jobNotificationBytes(single),
        total: single.totalBytes,
        rateBps: this.jobNotificationRate(single)
      };
      this.notifier.updateSnapshot(snapshot, force);
      return;
    }
    if (running.length === 0) {
      this.notifier.updateSnapshot({
        kind: 'bt',
        runningCount: 0,
        queuedCount,
        title: 'BT 下载',
        phase: 'preparing',
        bytes: 0,
        total: 0,
        rateBps: 0
      }, force);
      return;
    }
    let bytes: number = 0;
    let total: number = 0;
    let rateBps: number = 0;
    let allChecking: boolean = true;
    let allSaving: boolean = true;
    let allPreparing: boolean = true;
    for (const job of running) {
      bytes += this.jobNotificationBytes(job);
      total += job.totalBytes;
      rateBps += this.jobNotificationRate(job);
      const p: TransferTaskPhase = this.jobNotificationPhase(job);
      if (p !== 'checking') allChecking = false;
      if (p !== 'saving') allSaving = false;
      if (p !== 'preparing') allPreparing = false;
    }
    const phase: TransferTaskPhase = allChecking ? 'checking'
      : allSaving ? 'saving'
      : allPreparing ? 'preparing'
      : 'downloading';
    this.notifier.updateSnapshot({
      kind: 'bt',
      runningCount: running.length,
      queuedCount,
      title: 'BT 下载',
      phase,
      bytes,
      total,
      rateBps
    }, force);
  }

  private pump(): void {
    for (const job of this.jobs.values()) {
      if (this.running >= this.concurrency) break;
      if (job.state !== 'queued' || job.cancelled) continue;
      job.state = 'downloading';
      job.hasSlot = true;
      job.slotVersion += 1;
      this.running += 1;
      if (job.runPromise !== undefined) {
        if (job.nativeId.length > 0) void torrentNapi.resumeTaskAsync(job.nativeId).catch((): void => {});
        job.wake?.();
      } else {
        job.runPromise = this.run(job).finally((): void => {
          job.runPromise = undefined;
          this.releaseSlot(job);
          this.pump();
          this.emit();
        });
      }
    }
    this.notificationTail = this.notificationTail.then(async (): Promise<void> => {
      if (this.running > 0 && !this.notifying) {
        this.notifying = true;
        this.didFail = false;
        const firstRunning: DownloadJob | undefined = Array.from(this.jobs.values())
          .find((job: DownloadJob): boolean => job.hasSlot && !job.cancelled);
        await this.notifier.start(firstRunning?.title ?? 'BT 下载');
        if (this.running > 0) await this.notifier.keepAlive();
        this.reportNotification(true);
      } else if (this.running === 0 && this.notifying) {
        this.notifying = false;
        const paused: boolean = Array.from(this.jobs.values()).some((job: DownloadJob): boolean => job.state === 'paused');
        await this.notifier.finish(this.didFail ? '有下载未完成' : paused ? '下载已暂停' : '下载任务已结束');
      } else if (this.running > 0 && this.notifying) {
        this.reportNotification(true);
      }
    });
  }

  private async run(job: DownloadJob): Promise<void> {
    let input: BtDownloadInput | undefined = job.input;
    if (input === undefined) return;
    if (input.torrentBytes === undefined && input.magnet === undefined && job.torrentFile !== undefined) {
      const loaded: ArrayBuffer | undefined = await this.readTorrentBytes(job.torrentFile);
      if (loaded !== undefined) {
        input = {
          torrentBytes: loaded, title: input.title, fileIndices: input.fileIndices, alternativeLocations: input.alternativeLocations,
          selectedFiles: input.selectedFiles, infoHash: input.infoHash,
          targetDirUri: input.targetDirUri, targetFolderName: input.targetFolderName, trackerUrl: input.trackerUrl
        };
      }
    }
    const base: string = this.context.cacheDir + '/bt-download/';
    let root: string = job.cacheRoot.length > 0 ? job.cacheRoot : (base + job.taskId);
    job.cacheRoot = root;
    try {
      const initialUri: string = job.targetDirUri;
      const initialPath: string = await this.folders.writablePath(initialUri).catch((): string => '');
      if (job.targetDirUri === initialUri) job.targetPath = initialPath;
      await cleanBtDownloadCache(this.context.cacheDir);
      const trackers: Array<string> = await TrackerListService.forCache(this.context.cacheDir)
        .getTrackers(input.trackerUrl ?? DEFAULT_TRACKER_LIST_URL);
      await this.waitForSlot(job);
      torrentNapi.initSession(this.context.cacheDir, currentBtListenPort());
      let files: Array<TorrentFileInfo> = [];
      for (let attempt: number = 0; ; attempt++) {
        const alternate: BtResourceLocation | undefined = input.alternativeLocations?.[attempt - 1];
        try {
          files = await this.receive(job, input, root, trackers, alternate);
          break;
        } catch (error) {
          this.check(job);
          if (attempt >= (input.alternativeLocations?.length ?? 0)) throw error as Error;
          await this.releaseTorrent(job, false);
          if (job.downloadedBytes <= 0) {
            root = base + util.generateRandomUUID();
            job.cacheRoot = root;
            job.progress = 0;
            job.downloadedBytes = 0;
            job.totalBytes = 0;
            void this.schedulePersist();
          }
          job.downloadRate = 0;
          job.numPeers = 0;
          job.lastStatus = undefined;
          job.playableFileIndices = [];
          this.emit();
        }
      }
      do {
        await job.targetChange?.catch((): boolean => false);
        await this.waitForSlot(job);
      } while (job.targetChange !== undefined || !job.hasSlot);
      job.state = 'copying';
      job.downloadRate = 0;
      job.numPeers = 0;
      job.playableFileIndices = files.filter((file: TorrentFileInfo): boolean => file.isVideo && file.size > 0)
        .map((file: TorrentFileInfo): number => file.index);
      job.totalBytes = files.reduce((total: number, file: TorrentFileInfo): number => total + file.size, 0);
      job.progress = job.savedBytes / job.totalBytes;
      torrentNapi.pauseTask(job.nativeId);
      this.reportNotification(true);
      this.emit();
      const destination: string = await this.folders.writablePath(job.targetDirUri);
      job.targetPath = destination;
      const paths: Array<string> = planBtSavePaths(files.map((file: TorrentFileInfo): string => file.path),
        job.title, job.torrentFileCount, job.keepRootFolder);
      const savedPaths: Set<string> = new Set(job.savedFiles.map((file: BtSavedFile): string => file.torrentPath));
      for (let i: number = 0; i < files.length; i++) {
        const file: TorrentFileInfo = files[i];
        if (savedPaths.has(file.path)) continue;
        this.check(job);
        const parts: Array<string> = splitBtRelativePath(paths[i]);
        const name: string = parts.pop() ?? '';
        const dir: string = await this.checkedDirectory(destination, parts, true);
        const sourceParts: Array<string> = splitBtRelativePath(file.path);
        sourceParts.pop();
        await this.checkedDirectory(root, sourceParts, false);
        const copy = await this.copyFile(root + '/' + file.path, dir, name, file.size, job);
        job.savedFiles.push({ uri: fileUri.getUriFromPath(copy.path), folderUri: job.targetDirUri, torrentPath: file.path,
          relativePath: paths[i], identity: copy.identity });
        savedPaths.add(file.path);
        this.emit();
        await this.schedulePersist();
      }
      this.check(job);
      job.progress = 1;
      job.playableFileIndices = [];
      job.state = 'completed';
      this.notifyLibrary();
      job.input = undefined;
      this.deleteTorrentFile(job.torrentFile);
      job.torrentFile = undefined;
      this.schedulePersist();
    } catch (error) {
      if (!job.cancelled) {
        if (job.state === 'copying' && job.totalBytes > 0) job.progress = job.savedBytes / job.totalBytes;
        job.state = 'error';
        job.downloadRate = 0;
        job.playableFileIndices = [];
        job.errorMessage = formatBtErrorMessage(error as Error);
        this.didFail = true;
        this.schedulePersist();
      }
    } finally {
      const shouldDeleteCache: boolean = job.cancelled || job.state === 'completed';
      if (job.activeStreamCount > 0 && job.nativeId.length > 0) {
        job.pendingCleanup = true;
        job.pendingCleanupDeleteFiles = shouldDeleteCache;
        job.pendingCleanupRoot = shouldDeleteCache ? root : '';
      } else {
        await this.releaseTorrent(job, shouldDeleteCache);
        if (shouldDeleteCache) {
          await fs.rmdir(root).catch((): void => {});
        }
      }
    }
  }

  private async receive(job: DownloadJob, input: BtDownloadInput, root: string, trackers: Array<string>,
    alternate: BtResourceLocation | undefined): Promise<Array<TorrentFileInfo>> {
    await this.waitForSlot(job);
    const torrentBytes: ArrayBuffer | undefined = alternate === undefined ? input.torrentBytes :
      (alternate.torrent ? await MikanClient.downloadTorrent(alternate.url) : undefined);
    const magnet: string | undefined = alternate === undefined ? input.magnet : (alternate.torrent ? undefined : alternate.url);
    await this.waitForSlot(job);
    job.nativeId = await torrentNapi.addSourceAsync({ magnet, torrentBytes, saveDir: root, trackers, sequential: true });
    const metadata: TorrentMetadata = await this.waitForMetadata(job);
    await this.waitForSlot(job);
    const selectedFiles: Array<TorrentFileInfo> = input.selectedFiles ?? [];
    const files: Array<TorrentFileInfo> = selectedFiles.length > 0 ? selectedFiles.map((selected: TorrentFileInfo): TorrentFileInfo => {
      const match: TorrentFileInfo | undefined = metadata.files.find((file: TorrentFileInfo): boolean =>
        file.path === selected.path && file.size === selected.size && file.isVideo === selected.isVideo);
      if (match === undefined) throw new Error('BT_INVALID_FILE');
      return match;
    }) : metadata.files.filter((file: TorrentFileInfo): boolean =>
      file.isVideo && file.size > 0 && input.fileIndices.includes(file.index));
    if (files.length === 0) throw new Error('BT_INVALID_FILE');
    for (const file of files) splitBtRelativePath(file.path);
    job.infoHash = metadata.infoHash;
    job.files = files;
    job.torrentFileCount = metadata.files.length;
    await torrentNapi.selectFilesAsync(job.nativeId, files.map((file: TorrentFileInfo): number => file.index), true, true);
    await this.waitForFiles(job);
    return files;
  }

  private async waitForMetadata(job: DownloadJob): Promise<TorrentMetadata> {
    let version: number = 0;
    let deadline: number = 0;
    for (;;) {
      await this.waitForSlot(job);
      if (version !== job.slotVersion) {
        version = job.slotVersion;
        deadline = Date.now() + METADATA_TIMEOUT_MS;
      }
      const polledVersion = job.slotVersion;
      const status: TorrentStatus = await torrentNapi.getDownloadStatus(job.nativeId, false);
      this.check(job);
      if (!job.hasSlot || job.slotVersion !== polledVersion) continue;
      if (status === undefined || status.state === 'error') throw new Error('BT_DOWNLOAD_FAILED');
      job.lastStatus = status;
      this.reportNotification();
      if (status.state === 'checking') {
        this.emit();
      }
      if (status.state !== 'metadata' && status.state !== 'paused') {
        return torrentNapi.getMetadata(job.nativeId, METADATA_TIMEOUT_MS);
      }
      if (Date.now() >= deadline) throw new Error('BT_TIMEOUT');
      await this.delay();
    }
  }

  private async waitForFiles(job: DownloadJob): Promise<void> {
    let slotVersion: number = 0;
    let idleDeadline: number = 0;
    let midIdleRefreshed: boolean = false;
    for (;;) {
      await this.waitForSlot(job);
      const polledVersion = job.slotVersion;
      const status: TorrentStatus = await torrentNapi.getDownloadStatus(job.nativeId, true);
      this.check(job);
      if (!job.hasSlot || job.slotVersion !== polledVersion) continue;
      if (status === undefined || status.state === 'error') throw new Error('BT_DOWNLOAD_FAILED');
      const isChecking: boolean = status.state === 'checking';
      const waitingForCheck: boolean = isChecking || status.totalBytes <= 0;
      if (slotVersion !== job.slotVersion || waitingForCheck || status.downloadedBytes > job.downloadedBytes) {
        slotVersion = job.slotVersion;
        idleDeadline = Date.now() + FILE_IDLE_TIMEOUT_MS;
        midIdleRefreshed = false;
      } else if (status.numPeers === 0) {
        const remainingMs: number = idleDeadline - Date.now();
        if (!midIdleRefreshed && remainingMs <= FILE_IDLE_TIMEOUT_MS / 2) {
          midIdleRefreshed = true;
          try {
            torrentNapi.refreshPeers(job.nativeId);
          } catch (_) {
            // Best-effort peer refresh before declaring BT_NO_PEERS.
          }
        } else if (remainingMs <= 0) {
          throw new Error('BT_NO_PEERS');
        }
      }
      job.lastStatus = status;
      if (!waitingForCheck || status.downloadedBytes >= job.downloadedBytes) {
        job.progress = status.progress;
        job.downloadedBytes = status.downloadedBytes;
      }
      job.downloadRate = status.downloadRate;
      job.numPeers = status.numPeers;
      if (status.totalBytes > 0) {
        job.totalBytes = status.totalBytes;
      }
      job.playableFileIndices = Array.isArray(status.playableFileIndices) ? status.playableFileIndices.slice() : [];
      this.reportNotification();
      this.emit();
      if (Date.now() - this.lastPersistMs >= PERSIST_PROGRESS_MS) this.schedulePersist();
      if (status.state === 'seeding' && status.totalBytes > 0 && status.downloadedBytes >= status.totalBytes) return;
      await this.delay();
    }
  }

  private async waitForSlot(job: DownloadJob): Promise<void> {
    while (!job.hasSlot && !job.cancelled) {
      await new Promise<void>((resolve: () => void): void => { job.wake = resolve; });
      job.wake = undefined;
    }
    this.check(job);
  }

  private releaseSlot(job: DownloadJob): void {
    if (!job.hasSlot) return;
    job.hasSlot = false;
    this.running -= 1;
  }

  private delay(): Promise<void> {
    return new Promise<void>((resolve: () => void): void => { setTimeout(resolve, POLL_INTERVAL_MS); });
  }

  private check(job: DownloadJob): void {
    if (job.cancelled) throw new Error('BT_CANCELLED');
  }

  private extractMagnetTrackers(magnet?: string): Array<string> {
    if (magnet === undefined || magnet.length === 0) return [];
    const seen: Set<string> = new Set<string>();
    const regex: RegExp = /[?&]tr=([^&#]+)/gi;
    let match: RegExpExecArray | null = regex.exec(magnet);
    while (match !== null && seen.size < 20) {
      try {
        const decoded: string = decodeURIComponent(match[1]).trim();
        if (/^(?:https?|udp):\/\/[^\s\u0000-\u001f\u007f]+$/.test(decoded)) {
          seen.add(decoded);
        }
      } catch (_) {
        // Skip malformed percent-encoded tracker entry.
      }
      match = regex.exec(magnet);
    }
    return Array.from(seen);
  }

  async openStreamPlayback(taskId: string, preferredFileIndex?: number,
    rememberPosition?: boolean): Promise<BtStreamPlayback> {
    const job: DownloadJob | undefined = this.jobs.get(taskId);
    if (job === undefined || job.cancelled ||
      (job.state !== 'downloading' && job.state !== 'copying') || job.nativeId.length === 0) {
      throw new Error('BT_DOWNLOAD_NOT_PLAYABLE');
    }
    const playableSet: Set<number> = new Set<number>(job.playableFileIndices);
    const playableVideos: Array<TorrentFileInfo> = job.files
      .filter((file: TorrentFileInfo): boolean => file.isVideo && file.size > 0 && playableSet.has(file.index))
      .sort((a: TorrentFileInfo, b: TorrentFileInfo): number => compareBtFilePaths(a.path, b.path));
    if (playableVideos.length === 0) {
      throw new Error('BT_DOWNLOAD_NOT_PLAYABLE');
    }
    const target: TorrentFileInfo | undefined = preferredFileIndex !== undefined
      ? playableVideos.find((file: TorrentFileInfo): boolean => file.index === preferredFileIndex)
      : playableVideos[0];
    if (target === undefined) {
      throw new Error('BT_DOWNLOAD_NOT_PLAYABLE');
    }
    const nativeId: string = job.nativeId;
    const infoHash: string = job.infoHash;
    const cacheRoot: string = job.cacheRoot.length > 0 ? job.cacheRoot : (this.context.cacheDir + '/bt-download/' + job.taskId);
    const remember: boolean = rememberPosition === true;
    const progressStore: BtProgressStore = new BtProgressStore(this.context);
    let savedEntry: BtProgressEntry | undefined;
    let resumePositionMs: number = 0;
    if (remember && infoHash.length > 0) {
      savedEntry = await progressStore.readEntry(infoHash, target.index).catch((): undefined => undefined);
      resumePositionMs = savedEntry !== undefined && Number.isFinite(savedEntry.positionMs) && savedEntry.positionMs > 0
        ? savedEntry.positionMs
        : 0;
    }
    if (job.cancelled || job.nativeId !== nativeId) {
      throw new Error('BT_CANCELLED');
    }
    const resumeOffset: number = (resumePositionMs > 0 && savedEntry !== undefined &&
      Number.isFinite(savedEntry.positionMs) && savedEntry.positionMs > 5000 &&
      Number.isFinite(savedEntry.durationMs) && savedEntry.durationMs > 0)
      ? Math.floor(Math.max(0.01, Math.min(0.98, savedEntry.positionMs / savedEntry.durationMs)) * target.size)
      : 0;
    const startOffset: number = resumeOffset > 0 && resumeOffset < target.size ? resumeOffset : 0;
    const prebufferBytes: number = 2 * MIB;
    if (resumePositionMs > 0 && resumeOffset > 0 && job.state === 'downloading') {
      let contiguousEnd: number = resumeOffset;
      try {
        contiguousEnd = await torrentNapi.getContiguousEndOffsetAsync(nativeId, target.index, resumeOffset);
      } catch (_) {
        contiguousEnd = resumeOffset;
      }
      if (job.cancelled || job.nativeId !== nativeId) {
        throw new Error('BT_CANCELLED');
      }
      if (contiguousEnd - resumeOffset < prebufferBytes) {
        const prebufferLen: number = Math.min(prebufferBytes, Math.max(1, target.size - resumeOffset));
        try {
          torrentNapi.prioritizeRange(nativeId, target.index, resumeOffset, prebufferLen);
        } catch (_) {}
        let timerId: number | undefined;
        let cancelledErr: boolean = false;
        const readWork: Promise<void> = torrentNapi
          .readFileRange(nativeId, target.index, resumeOffset, prebufferLen, 6000)
          .then((): void => {}, (err: Error | string): void => {
            const msg: string = err instanceof Error ? err.message : (typeof err === 'string' ? err : '');
            if (msg.includes('BT_CANCELLED')) cancelledErr = true;
          });
        const capWork: Promise<void> = new Promise<void>((resolve: () => void): void => {
          timerId = setTimeout(resolve, 6000);
        });
        await Promise.race([readWork, capWork]);
        if (timerId !== undefined) clearTimeout(timerId);
        if (cancelledErr || job.cancelled || job.nativeId !== nativeId) {
          throw new Error('BT_CANCELLED');
        }
      }
    }
    if (job.cancelled || job.nativeId !== nativeId) {
      throw new Error('BT_CANCELLED');
    }
    if (job.state === 'downloading') {
      try {
        await torrentNapi.prioritizeAheadAsync(nativeId, target.index, startOffset);
      } catch (_) {
        // Best-effort readahead scheduling before proxy startup.
      }
    }
    if (job.cancelled || job.nativeId !== nativeId) {
      throw new Error('BT_CANCELLED');
    }
    const proxy: LoopbackBtRangeProxy = new LoopbackBtRangeProxy();
    const streamUrl: string = await proxy.start(nativeId, target.index, target.size, target.path);
    if (job.cancelled || job.nativeId !== nativeId) {
      await proxy.close().catch((): void => {});
      throw new Error('BT_CANCELLED');
    }
    const subtitleFiles: Array<string> = [];
    const matchingSubs: Array<TorrentFileInfo> = findMatchingSubtitleFiles(job.files, target.index);
    for (const sub of matchingSubs) {
      if (sub.size <= 0 || sub.size > 8 * MIB) continue;
      const subPath: string = cacheRoot + '/' + sub.path;
      try {
        if (await fs.access(subPath)) {
          const stat: fs.Stat = await fs.lstat(subPath);
          if (stat.isFile() && !stat.isSymbolicLink() && stat.size === sub.size) {
            subtitleFiles.push(subPath);
          }
        }
      } catch (_) {
        // Skip unavailable companion subtitle.
      }
    }
    if (job.cancelled || job.nativeId !== nativeId) {
      await proxy.close().catch((): void => {});
      throw new Error('BT_CANCELLED');
    }
    const title: string = sanitizeTorrentFileName(target.path) || job.title;
    const magnetTrackers: Array<string> = this.extractMagnetTrackers(job.magnet ?? job.input?.magnet);
    const persistedTrackers: ReadonlyArray<string> | undefined = magnetTrackers.length > 0
      ? magnetTrackers
      : (savedEntry?.trackers !== undefined && savedEntry.trackers.length > 0 ? savedEntry.trackers : undefined);
    const streamKey: string = 'download:' + job.taskId + ':' + util.generateRandomUUID();
    let closed: boolean = false;
    let lastPrioritizeAheadMs: number = 0;
    const adapter: ActiveBtStreamAdapter = new DownloadActiveStreamAdapter(
      (): TorrentStatus | undefined => {
        if (closed || job.nativeId !== nativeId) return undefined;
        try {
          return torrentNapi.getStatus(nativeId);
        } catch (_) {
          return undefined;
        }
      },
      async (): Promise<TorrentStatus | undefined> => {
        if (closed || job.nativeId !== nativeId) return undefined;
        try {
          return await torrentNapi.getStatusAsync(nativeId);
        } catch (_) {
          return undefined;
        }
      },
      (positionMs: number, durationMs: number): BtBufferProgressSnapshot | undefined => {
        if (closed || job.nativeId !== nativeId || target.size <= 0) return undefined;
        let st: TorrentStatus | undefined;
        try {
          st = torrentNapi.getStatus(nativeId);
        } catch (_) {
          st = undefined;
        }
        const fileSize: number = target.size;
        const safePositionMs: number = Number.isFinite(positionMs) && positionMs > 0 ? positionMs : 0;
        const safeDurationMs: number = Number.isFinite(durationMs) && durationMs > 0 ? durationMs : 0;
        let fromOffset: number = proxy.getLastReadOffset();
        if (fromOffset <= 0 && resumeOffset > 0) {
          fromOffset = resumeOffset;
        } else if (fromOffset <= 0 && safeDurationMs > 0 && safePositionMs > 0) {
          fromOffset = Math.floor((safePositionMs / safeDurationMs) * fileSize);
        }
        fromOffset = Math.min(fileSize - 1, Math.max(0, Math.floor(fromOffset)));
        const nowMs: number = Date.now();
        if (safeDurationMs <= 0) {
          if (job.state === 'downloading' && nowMs - lastPrioritizeAheadMs >= 5000) {
            lastPrioritizeAheadMs = nowMs;
            try {
              torrentNapi.prioritizeAhead(nativeId, target.index, fromOffset);
            } catch (_) {}
          }
          return {
            bufferedMs: 0,
            contiguousAheadBytes: 0,
            downloadRate: st?.downloadRate ?? 0,
            numPeers: st?.numPeers ?? 0
          };
        }
        let contiguousEnd: number = fromOffset;
        try {
          contiguousEnd = torrentNapi.getContiguousEndOffset(nativeId, target.index, fromOffset);
        } catch (_) {
          contiguousEnd = fromOffset;
        }
        const aheadBytes: number = Math.max(0, contiguousEnd - fromOffset);
        const bufferedMs: number = contiguousEnd >= fileSize
          ? safeDurationMs
          : Math.min(safeDurationMs, Math.max(safePositionMs, safePositionMs + Math.round((aheadBytes / fileSize) * safeDurationMs)));
        const targetAheadBytes: number = Math.min(96 * MIB, Math.max(32 * MIB, Math.floor(fileSize / 10)));
        if (job.state === 'downloading' && contiguousEnd < fileSize && aheadBytes < targetAheadBytes &&
          nowMs - lastPrioritizeAheadMs >= 5000) {
          lastPrioritizeAheadMs = nowMs;
          try {
            torrentNapi.prioritizeAhead(nativeId, target.index, fromOffset);
          } catch (_) {}
        }
        return {
          bufferedMs,
          contiguousAheadBytes: aheadBytes,
          downloadRate: st?.downloadRate ?? 0,
          numPeers: st?.numPeers ?? 0
        };
      },
      async (positionMs: number, durationMs: number): Promise<BtBufferProgressSnapshot | undefined> => {
        if (closed || job.nativeId !== nativeId || target.size <= 0) return undefined;
        let st: TorrentStatus | undefined;
        try {
          st = await torrentNapi.getStatusAsync(nativeId);
        } catch (_) {
          st = undefined;
        }
        if (closed || job.nativeId !== nativeId) return undefined;
        const fileSize: number = target.size;
        const safePositionMs: number = Number.isFinite(positionMs) && positionMs > 0 ? positionMs : 0;
        const safeDurationMs: number = Number.isFinite(durationMs) && durationMs > 0 ? durationMs : 0;
        let fromOffset: number = proxy.getLastReadOffset();
        if (fromOffset <= 0 && resumeOffset > 0) {
          fromOffset = resumeOffset;
        } else if (fromOffset <= 0 && safeDurationMs > 0 && safePositionMs > 0) {
          fromOffset = Math.floor((safePositionMs / safeDurationMs) * fileSize);
        }
        fromOffset = Math.min(fileSize - 1, Math.max(0, Math.floor(fromOffset)));
        const nowMs: number = Date.now();
        if (safeDurationMs <= 0) {
          if (job.state === 'downloading' && nowMs - lastPrioritizeAheadMs >= 5000) {
            lastPrioritizeAheadMs = nowMs;
            try {
              await torrentNapi.prioritizeAheadAsync(nativeId, target.index, fromOffset);
            } catch (_) {}
          }
          return {
            bufferedMs: 0,
            contiguousAheadBytes: 0,
            downloadRate: st?.downloadRate ?? 0,
            numPeers: st?.numPeers ?? 0
          };
        }
        let contiguousEnd: number = fromOffset;
        try {
          contiguousEnd = await torrentNapi.getContiguousEndOffsetAsync(nativeId, target.index, fromOffset);
        } catch (_) {
          contiguousEnd = fromOffset;
        }
        const aheadBytes: number = Math.max(0, contiguousEnd - fromOffset);
        const bufferedMs: number = contiguousEnd >= fileSize
          ? safeDurationMs
          : Math.min(safeDurationMs, Math.max(safePositionMs, safePositionMs + Math.round((aheadBytes / fileSize) * safeDurationMs)));
        const targetAheadBytes: number = Math.min(96 * MIB, Math.max(32 * MIB, Math.floor(fileSize / 10)));
        if (job.state === 'downloading' && contiguousEnd < fileSize && aheadBytes < targetAheadBytes &&
          nowMs - lastPrioritizeAheadMs >= 5000) {
          lastPrioritizeAheadMs = nowMs;
          try {
            await torrentNapi.prioritizeAheadAsync(nativeId, target.index, fromOffset);
          } catch (_) {}
        }
        return {
          bufferedMs,
          contiguousAheadBytes: aheadBytes,
          downloadRate: st?.downloadRate ?? 0,
          numPeers: st?.numPeers ?? 0
        };
      }
    );
    registerExternalBtStream(streamKey, adapter);
    let stopEntry: (() => Promise<void>) | undefined;
    const stopPlayback = async (positionMs?: number, durationMs?: number): Promise<void> => {
      if (closed) return;
      closed = true;
      if (stopEntry !== undefined) job.activeStreamStops.delete(stopEntry);
      unregisterExternalBtStream(streamKey);
      if (remember && infoHash.length > 0 && positionMs !== undefined && Number.isFinite(positionMs) && positionMs > 0) {
        const entry: BtProgressEntry = persistedTrackers !== undefined
          ? {
            infoHash,
            fileIndex: target.index,
            title,
            positionMs,
            durationMs: durationMs ?? 0,
            updatedAtMs: Date.now(),
            trackers: persistedTrackers
          }
          : {
            infoHash,
            fileIndex: target.index,
            title,
            positionMs,
            durationMs: durationMs ?? 0,
            updatedAtMs: Date.now()
          };
        await progressStore.write(entry).catch((): void => {});
      }
      await proxy.close().catch((): void => {});
      job.activeStreamCount = Math.max(0, job.activeStreamCount - 1);
      if (job.activeStreamCount === 0 && !job.pendingCleanup && job.nativeId === nativeId) {
        try {
          torrentNapi.clearPieceDeadlines(nativeId);
        } catch (_) {}
      }
      if (job.activeStreamCount === 0 && job.pendingCleanup) {
        const cleanupRoot: string = job.pendingCleanupRoot;
        const deleteCache: boolean = job.pendingCleanupDeleteFiles;
        job.pendingCleanup = false;
        job.pendingCleanupRoot = '';
        job.pendingCleanupDeleteFiles = true;
        await this.releaseTorrent(job, deleteCache);
        if (deleteCache && cleanupRoot.length > 0) {
          await fs.rmdir(cleanupRoot).catch((): void => {});
        }
      }
    };
    stopEntry = (): Promise<void> => stopPlayback();
    job.activeStreamCount += 1;
    job.activeStreamStops.add(stopEntry);
    const playback: BtStreamPlayback = {
      streamUrl,
      title,
      subtitleFiles,
      resumePositionMs,
      refreshPeers: (): void => {
        if (closed || job.nativeId !== nativeId) return;
        try {
          torrentNapi.refreshPeers(nativeId);
        } catch (_) {}
      },
      reconnect: async (): Promise<void> => {
        if (closed || job.nativeId !== nativeId) return;
        proxy.resetCache();
        try {
          torrentNapi.refreshPeers(nativeId);
        } catch (_) {}
      },
      stop: stopPlayback
    };
    return playback;
  }

  private async releaseTorrent(job: DownloadJob, deleteFiles: boolean = true): Promise<void> {
    const taskId: string = job.nativeId;
    job.nativeId = '';
    if (taskId.length > 0) {
      if (deleteFiles) {
        await torrentNapi.removeTaskAsync(taskId, true);
      } else {
        await torrentNapi.removeTaskAsync(taskId, false);
      }
    }
  }

}
