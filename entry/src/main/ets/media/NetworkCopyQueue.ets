import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { CredentialVault } from '../data/CredentialVault';
import { PreferencesLoadResult, PreferencesStore } from '../data/Preferences';
import { SavedServer, ServerProtocol, getServerProtocol, isMediaServerProtocol } from '../data/ServerModel';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { LocalFolderRepository } from './LocalFolderRepository';
import { MediaServerClient } from './MediaServerClient';
import {
  MediaServerError,
  MediaServerItem,
  MediaServerMediaSource,
  MediaServerPlaybackInfo,
  buildDownloadUrl,
  buildMediaServerBaseUrl,
  sanitizeDownloadFileName,
  selectDirectPlaySource
} from './MediaServerCore';
import { downloadExternalSubtitlesBestEffort } from './MediaServerCopy';
import { NetworkCopyItem, NetworkCopyManager } from './NetworkCopyManager';
import {
  NetworkCredentialSession,
  ReadOnlyNetworkEndpoint,
  ReadOnlyNetworkEntry,
  ReadOnlyNetworkError,
  ReadOnlyNetworkSession,
  ReadOnlyNetworkSource,
  ReadOnlyNetworkStat,
  networkDeletePlan
} from './ReadOnlyNetworkSource';
import {
  ResumableCopyDecodeResult,
  ResumableCopyFileItem,
  ResumableCopyJobRecord,
  ResumableCopyProtocol,
  ResumableCopyState,
  ResumableCopyTaskView,
  computeFileCompletedBytes,
  computeJobCompletedBytes,
  decodeResumableCopyQueueWithStatus,
  deterministicCopyPartName,
  encodeResumableCopyQueue,
  isSafeRelativeCopyPath,
  markFileChunkCompleted
} from './ResumableCopyModel';
import { SmbNetworkSource } from './SmbNetworkSource';
import { createSystemFtpSource } from './SystemFtpSocketTransport';
import { createSystemWebDavSource } from './SystemWebDavHttpTransport';
import { CopyTransferView } from './TransferCenterModel';
import { WebDavCoreError, parseWebDavAddress } from './WebDavCore';

const STATE_FILE_NAME: string = 'network-copy-state.json';
const PERSIST_THROTTLE_MS: number = 1500;
const COPY_QUEUE_DIAG_CORRUPT: number = 9001;

interface CompletedCountCacheEntry {
  readonly files: ReadonlyArray<ResumableCopyFileItem>;
  readonly count: number;
}
const MAX_ETAG_LENGTH: number = 256;

interface StatWithEtag extends ReadOnlyNetworkStat {
  readonly etag?: string;
}

interface MediaServerSourceWithEtag extends MediaServerMediaSource {
  readonly eTag?: string;
  readonly etag?: string;
}

function readCleanEtag(raw: Object | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed: string = raw.trim();
  if (trimmed.length === 0 || trimmed.length > MAX_ETAG_LENGTH || /[\u0000-\u001f\u007f]/.test(trimmed)) {
    return undefined;
  }
  return trimmed;
}

function readCleanModifiedTimeMs(raw: number | undefined): number | undefined {
  if (raw === undefined || !Number.isFinite(raw) || raw < 0) return undefined;
  return Math.floor(raw);
}

function safeDecodeComponent(segment: string): string {
  try {
    return decodeURIComponent(segment);
  } catch (_) {
    return segment;
  }
}

async function resetPartFile(partPath: string): Promise<void> {
  try {
    if (await fs.access(partPath)) {
      const opened: fs.File = await fs.open(partPath, fs.OpenMode.WRITE_ONLY);
      try {
        await fs.truncate(opened.fd, 0);
      } finally {
        await fs.close(opened);
      }
    }
  } catch (_) {
    await fs.unlink(partPath).catch((): void => {});
  }
}

function computeJobTotalBytes(files: ReadonlyArray<ResumableCopyFileItem>): number {
  let sum: number = 0;
  for (let i: number = 0; i < files.length; i++) {
    const sz: number = files[i].expectedSize;
    if (Number.isFinite(sz) && sz > 0) {
      sum += Math.floor(sz);
    }
  }
  return sum;
}

function sourceOf(server: SavedServer): ReadOnlyNetworkSource | undefined {
  switch (getServerProtocol(server)) {
    case 'ftp': return createSystemFtpSource();
    case 'smb': return new SmbNetworkSource(server.share, server.domain ?? '');
    case 'webdav': return createSystemWebDavSource(server.authType);
    default: return undefined;
  }
}

function endpointOf(server: SavedServer): ReadOnlyNetworkEndpoint {
  const protocol: ServerProtocol = getServerProtocol(server);
  if (protocol === 'ftp' || protocol === 'smb') {
    return { scheme: protocol, host: server.host, port: server.port, path: server.path };
  }
  const port: string = server.port === undefined ? '' : `:${server.port}`;
  return parseWebDavAddress(`${server.scheme}://${server.host}${port}${server.path}`);
}

function protocolOf(server: SavedServer): ResumableCopyProtocol {
  return getServerProtocol(server);
}

function safeBaseName(raw: string, fallback: string): string {
  const cleaned: string = raw.replace(/[/\\\u0000-\u001f\u007f]/g, '_').trim();
  if (cleaned.length === 0 || cleaned === '.' || cleaned === '..') {
    return fallback;
  }
  return cleaned;
}

function parentDirOf(fullPath: string): string {
  const slash: number = fullPath.lastIndexOf('/');
  return slash >= 0 ? fullPath.slice(0, slash + 1) : '';
}

function sanitizeRelativeSuffix(raw: string): string {
  const rawParts: Array<string> = raw.split('/');
  const safeParts: Array<string> = [];
  for (let i: number = 0; i < rawParts.length; i++) {
    const part: string = safeDecodeComponent(rawParts[i]).replace(/[/\\\u0000-\u001f\u007f]/g, '_');
    if (part.length > 0 && part !== '.' && part !== '..') {
      safeParts.push(part);
    }
  }
  return safeParts.join('/');
}

async function resolveUniqueName(destination: string, name: string, isDirectory: boolean, reserved: Set<string>): Promise<string> {
  const dot: number = isDirectory ? -1 : name.lastIndexOf('.');
  const stem: string = dot > 0 ? name.slice(0, dot) : name;
  const extension: string = dot > 0 ? name.slice(dot) : '';
  let candidate: string = name;
  for (let suffix: number = 1; reserved.has(candidate) || await fs.access(`${destination}/${candidate}`); suffix++) {
    candidate = `${stem} (${suffix})${extension}`;
  }
  reserved.add(candidate);
  return candidate;
}

async function ensureDirExists(path: string): Promise<void> {
  if (path.length === 0) return;
  try {
    if (await fs.access(path)) return;
  } catch (_) {}
  const parts: Array<string> = path.split('/').filter((p: string): boolean => p.length > 0);
  let current: string = path.startsWith('/') ? '' : '.';
  for (let i: number = 0; i < parts.length; i++) {
    current = current === '' ? `/${parts[i]}` : `${current}/${parts[i]}`;
    try {
      if (!(await fs.access(current))) {
        await fs.mkdir(current);
      }
    } catch (_) {
      // Concurrent or pre-existing directory is fine.
    }
  }
}

function friendlyCopyError(error: Object): string {
  if (error instanceof MediaServerError && error.code === 'INVALID_CREDENTIALS') {
    return '登录已失效，请重新登录';
  }
  if ((error instanceof WebDavCoreError && error.code === 'INVALID_CREDENTIALS') ||
    (error instanceof ReadOnlyNetworkError && error.code === 'INVALID_CREDENTIALS')) {
    return '认证已失效，请重新输入密码';
  }
  const msg: string = error instanceof Error ? error.message : '';
  if (msg === 'NETWORK_INVALID_CREDENTIALS') return '认证已失效，请重新输入密码';
  if (msg === 'FOLDER_PERMISSION_FAILED') return '目标目录授权失效，请重新授权';
  if (msg === 'FOLDER_WRITE_BLOCKED') return '系统拒绝写入，请稍后重试或选择其他目录';
  if (msg === 'MEDIA_SERVER_FILE_EXISTS' || msg === 'NETWORK_COPY_TARGET_EXISTS') return '目标文件夹已存在同名文件';
  if (msg === 'NETWORK_COPY_SERVER_MISSING') return '服务器已删除';
  if (msg === 'NETWORK_COPY_RANGE') return '远端文件大小已变化，请重试';
  return '复制未完成，请重试';
}

function replaceRecordFile(
  record: ResumableCopyJobRecord,
  fileIndex: number,
  nextFile: ResumableCopyFileItem,
  updatedAtMs: number,
  recomputeTotal: boolean = false
): ResumableCopyJobRecord {
  const files: Array<ResumableCopyFileItem> = record.files.slice();
  files[fileIndex] = nextFile;
  const total: number = recomputeTotal ? computeJobTotalBytes(files) : record.total;
  const bytes: number = computeJobCompletedBytes(files);
  return {
    taskId: record.taskId,
    kind: record.kind,
    serverId: record.serverId,
    title: record.title,
    targetDirUri: record.targetDirUri,
    targetFolderName: record.targetFolderName,
    ownerKey: record.ownerKey,
    state: record.state,
    bytes: total > 0 ? Math.min(total, bytes) : bytes,
    total,
    errorMessage: record.errorMessage,
    updatedAtMs,
    rootPath: record.rootPath,
    rootName: record.rootName,
    rootIsDirectory: record.rootIsDirectory,
    rootFolderName: record.rootFolderName,
    planned: record.planned,
    directories: record.directories,
    files
  };
}

interface CopyRecordPatch {
  state?: ResumableCopyState;
  bytes?: number;
  total?: number;
  errorMessage?: string;
  clearError?: boolean;
  updatedAtMs?: number;
  rootFolderName?: string;
  planned?: boolean;
  directories?: ReadonlyArray<string>;
  files?: ReadonlyArray<ResumableCopyFileItem>;
}

function copyRecordWith(record: ResumableCopyJobRecord, patch: CopyRecordPatch): ResumableCopyJobRecord {
  return {
    taskId: record.taskId,
    kind: record.kind,
    serverId: record.serverId,
    title: record.title,
    targetDirUri: record.targetDirUri,
    targetFolderName: record.targetFolderName,
    ownerKey: record.ownerKey,
    state: patch.state !== undefined ? patch.state : record.state,
    bytes: patch.bytes !== undefined ? patch.bytes : record.bytes,
    total: patch.total !== undefined ? patch.total : record.total,
    errorMessage: patch.clearError === true
      ? undefined
      : (patch.errorMessage !== undefined ? patch.errorMessage : record.errorMessage),
    updatedAtMs: patch.updatedAtMs !== undefined ? patch.updatedAtMs : record.updatedAtMs,
    rootPath: record.rootPath,
    rootName: record.rootName,
    rootIsDirectory: record.rootIsDirectory,
    rootFolderName: patch.rootFolderName !== undefined ? patch.rootFolderName : record.rootFolderName,
    planned: patch.planned !== undefined ? patch.planned : record.planned,
    directories: patch.directories !== undefined ? patch.directories : record.directories,
    files: patch.files !== undefined ? patch.files : record.files
  };
}

/**
 * Persistent resumable copy queue backed by filesDir/network-copy-state.json (migrating legacy cacheDir).
 * Never persists passwords, tokens, hosts, or media URLs; credentials are loaded from CredentialVault on run.
 */
export class NetworkCopyQueue {
  private static instance: NetworkCopyQueue | undefined;
  private readonly context: common.UIAbilityContext;
  private readonly statePath: string;
  private readonly legacyStatePath: string;
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();
  private readonly vault: CredentialVault = new CredentialVault();
  private readonly prefsStore: PreferencesStore;
  private readonly mediaClient: MediaServerClient = new MediaServerClient();
  private records: Array<ResumableCopyJobRecord> = [];
  private loadPromise: Promise<void> | undefined;
  private loaded: boolean = false;
  private writeTail: Promise<void> = Promise.resolve();
  private persistTimer: number = -1;
  private activeTaskId: string | undefined;
  private activeRunPromise: Promise<void> | undefined;
  private runVersion: number = 0;
  private fallbackResetTaskId: string | undefined;
  private fallbackStaleBytes: number = 0;
  private pumping: boolean = false;
  private readonly cancelledIds: Set<string> = new Set<string>();
  private readonly cancellingIds: Set<string> = new Set<string>();
  private readonly completedCountCache: Map<string, CompletedCountCacheEntry> = new Map<string, CompletedCountCacheEntry>();

  private constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.statePath = `${context.filesDir}/${STATE_FILE_NAME}`;
    this.legacyStatePath = `${context.cacheDir}/${STATE_FILE_NAME}`;
    this.prefsStore = new PreferencesStore(context);
    NetworkCopyManager.setTransferListener((): void => {
      this.publishViews();
    });
    NetworkCopyManager.setQueuedCountProvider((): number => this.queuedCount());
    NetworkCopyManager.setNotificationCancelListener((taskId?: string): void => {
      if (taskId === undefined || taskId.length === 0) return;
      this.cancelledIds.add(taskId);
      this.cancellingIds.add(taskId);
      void this.cancel(taskId);
    });
  }

  private queuedCount(): number {
    let count: number = 0;
    for (let i: number = 0; i < this.records.length; i++) {
      const r: ResumableCopyJobRecord = this.records[i];
      if (r.state === 'queued' && !this.cancelledIds.has(r.taskId) && !this.cancellingIds.has(r.taskId)) {
        count += 1;
      }
    }
    return count;
  }

  static get(context: common.UIAbilityContext): NetworkCopyQueue {
    if (NetworkCopyQueue.instance === undefined) {
      NetworkCopyQueue.instance = new NetworkCopyQueue(context);
    }
    return NetworkCopyQueue.instance;
  }

  ensureLoaded(): Promise<void> {
    if (this.loadPromise === undefined) {
      this.loadPromise = this.loadFromDisk();
    }
    return this.loadPromise;
  }

  private recordCorruptState(): void {
    recordDiagnostic({
      level: 'warn',
      category: 'network',
      eventCode: 'NETWORK_ERROR',
      state: 'error',
      quantity: COPY_QUEUE_DIAG_CORRUPT
    });
  }

  private async backupCorruptFile(sourcePath: string): Promise<void> {
    const corruptPath: string = `${this.statePath}.corrupt`;
    try {
      await fs.unlink(corruptPath).catch((): void => {});
      await fs.rename(sourcePath, corruptPath);
    } catch (_) {
      // Leave original file untouched if backup rename fails.
    }
  }

  private async writeSnapshotToStatePath(snapshot: string): Promise<void> {
    const tmpPath: string = `${this.statePath}.tmp`;
    let opened: boolean = false;
    try {
      const file: fs.File = await fs.open(tmpPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      opened = true;
      try {
        await fs.write(file.fd, snapshot);
        await fs.fsync(file.fd);
      } finally {
        await fs.close(file);
      }
      await fs.rename(tmpPath, this.statePath);
    } catch (error) {
      if (opened) {
        await fs.unlink(tmpPath).catch((): void => {});
      }
      throw error as Error;
    }
  }

  private async loadFromDisk(): Promise<void> {
    try {
      if (await fs.access(this.statePath)) {
        const raw: string = await fs.readText(this.statePath);
        const decoded: ResumableCopyDecodeResult = decodeResumableCopyQueueWithStatus(raw);
        if (decoded.ok) {
          this.records = decoded.records;
        } else {
          this.recordCorruptState();
          await this.backupCorruptFile(this.statePath);
          this.records = [];
        }
      } else if (await fs.access(this.legacyStatePath)) {
        const raw: string = await fs.readText(this.legacyStatePath);
        const decoded: ResumableCopyDecodeResult = decodeResumableCopyQueueWithStatus(raw);
        if (decoded.ok) {
          this.records = decoded.records;
          try {
            await this.writeSnapshotToStatePath(encodeResumableCopyQueue(this.records));
            await fs.unlink(this.legacyStatePath).catch((): void => {});
          } catch (_) {
            // Keep in-memory records even if migration write fails; next persist retries.
          }
        } else {
          this.recordCorruptState();
          await this.backupCorruptFile(this.legacyStatePath);
          this.records = [];
        }
      } else {
        this.records = [];
      }
    } catch (_) {
      this.records = [];
    }
    this.loaded = true;
    this.publishViews();
  }

  private publishViews(): void {
    AppStorage.setOrCreate('networkCopyQueue', this.listViews());
    NetworkCopyManager.notifyQueueStateChanged();
  }

  private completedFileCount(rec: ResumableCopyJobRecord): number {
    const cached: CompletedCountCacheEntry | undefined = this.completedCountCache.get(rec.taskId);
    if (cached !== undefined && cached.files === rec.files) {
      return cached.count;
    }
    let count: number = 0;
    for (let i: number = 0; i < rec.files.length; i++) {
      if (rec.files[i].completed) count += 1;
    }
    this.completedCountCache.set(rec.taskId, { files: rec.files, count });
    return count;
  }

  listViews(): Array<ResumableCopyTaskView> {
    const activeId: string | undefined = this.activeTaskId;
    const live: CopyTransferView = NetworkCopyManager.activeTransfer();
    const views: Array<ResumableCopyTaskView> = [];
    for (let i: number = 0; i < this.records.length; i++) {
      const rec: ResumableCopyJobRecord = this.records[i];
      if (rec.state === 'completed') continue;
      const isActive: boolean = activeId !== undefined && rec.taskId === activeId && live.active && live.taskId === rec.taskId;
      const fileCount: number = rec.files.length;
      const completedCount: number = this.completedFileCount(rec);
      const fileIndex: number = isActive && live.index > 0
        ? live.index
        : (fileCount > 0 ? Math.min(fileCount, completedCount + 1) : 0);
      const total: number = isActive && live.total > 0 ? live.total : rec.total;
      let bytes: number = rec.bytes;
      if (isActive && rec.state === 'copying') {
        if (this.fallbackResetTaskId === rec.taskId) {
          if (live.bytes <= rec.bytes || live.bytes < this.fallbackStaleBytes) {
            this.fallbackResetTaskId = undefined;
            this.fallbackStaleBytes = 0;
            bytes = live.bytes > rec.bytes ? live.bytes : rec.bytes;
          } else {
            bytes = rec.bytes;
          }
        } else {
          bytes = live.bytes > rec.bytes ? live.bytes : rec.bytes;
        }
      }
      const progress: number = total > 0 ? Math.min(1, Math.max(0, bytes / total)) : 0;
      const cancelling: boolean = this.cancellingIds.has(rec.taskId) || (isActive && live.cancelling === true);
      views.push({
        taskId: rec.taskId,
        kind: rec.kind,
        title: rec.title,
        targetFolderName: rec.targetFolderName,
        state: rec.state,
        progress,
        bytes,
        total,
        fileIndex,
        fileCount,
        rateText: isActive && rec.state === 'copying' ? live.rateText : '',
        etaText: isActive && rec.state === 'copying' ? (live.etaText ?? '') : '',
        errorMessage: rec.errorMessage,
        ownerKey: rec.ownerKey,
        cancelling
      });
    }
    return views;
  }

  private schedulePersist(): void {
    if (this.persistTimer !== -1) {
      return;
    }
    this.persistTimer = setTimeout((): void => {
      this.persistTimer = -1;
      void this.persistNow();
    }, PERSIST_THROTTLE_MS);
  }

  private clearPersistTimer(): void {
    if (this.persistTimer !== -1) {
      clearTimeout(this.persistTimer);
      this.persistTimer = -1;
    }
  }

  private persistNow(): Promise<void> {
    this.clearPersistTimer();
    const snapshot: string = encodeResumableCopyQueue(this.records);
    const op: Promise<void> = this.writeTail.then(async (): Promise<void> => {
      try {
        await this.writeSnapshotToStatePath(snapshot);
      } catch (_) {
        // Persistence errors must not crash active transfers.
      }
    });
    this.writeTail = op.then((): void => {}, (): void => {});
    return op;
  }

  private indexOf(taskId: string): number {
    return this.records.findIndex((r: ResumableCopyJobRecord): boolean => r.taskId === taskId);
  }

  private updateRecord(taskId: string, updater: (rec: ResumableCopyJobRecord) => ResumableCopyJobRecord, immediate: boolean): void {
    const idx: number = this.indexOf(taskId);
    if (idx < 0) return;
    this.records[idx] = updater(this.records[idx]);
    if (immediate || this.activeTaskId !== taskId) {
      this.publishViews();
    }
    if (immediate) {
      void this.persistNow();
    } else {
      this.schedulePersist();
    }
  }

  async enqueueNetworkEntry(
    serverId: string,
    serverProtocol: ResumableCopyProtocol,
    path: string,
    name: string,
    isDirectory: boolean,
    targetDirUri: string,
    targetFolderName: string,
    ownerKey?: string
  ): Promise<string> {
    await this.ensureLoaded();
    const taskId: string = util.generateRandomUUID();
    const record: ResumableCopyJobRecord = {
      taskId,
      kind: serverProtocol,
      serverId,
      title: name,
      targetDirUri,
      targetFolderName,
      ownerKey,
      state: 'queued',
      bytes: 0,
      total: 0,
      updatedAtMs: Date.now(),
      rootPath: path,
      rootName: name,
      rootIsDirectory: isDirectory,
      planned: false,
      files: []
    };
    this.records.push(record);
    this.publishViews();
    await this.persistNow();
    void this.pump();
    return taskId;
  }

  async enqueueNetworkItems(
    serverId: string,
    serverProtocol: ResumableCopyProtocol,
    items: ReadonlyArray<NetworkCopyItem>,
    title: string,
    targetDirUri: string,
    targetFolderName: string,
    ownerKey?: string
  ): Promise<string> {
    await this.ensureLoaded();
    const taskId: string = util.generateRandomUUID();
    const files: Array<ResumableCopyFileItem> = [];
    let total: number = 0;
    for (let i: number = 0; i < items.length; i++) {
      const item: NetworkCopyItem = items[i];
      const expectedSize: number = item.size !== undefined && Number.isFinite(item.size) && item.size > 0
        ? Math.floor(item.size)
        : 0;
      total += expectedSize;
      files.push({
        remotePath: item.path,
        name: item.name,
        relativeTargetPath: safeBaseName(item.name, `file_${i}`),
        partFileName: deterministicCopyPartName(taskId, i),
        expectedSize,
        completed: false,
        completedChunks: [],
        sequentialBytes: 0
      });
    }
    const record: ResumableCopyJobRecord = {
      taskId,
      kind: serverProtocol,
      serverId,
      title,
      targetDirUri,
      targetFolderName,
      ownerKey,
      state: 'queued',
      bytes: 0,
      total,
      updatedAtMs: Date.now(),
      planned: false,
      files
    };
    this.records.push(record);
    this.publishViews();
    await this.persistNow();
    void this.pump();
    return taskId;
  }

  async enqueueMediaServerItems(
    serverId: string,
    serverProtocol: ResumableCopyProtocol,
    items: ReadonlyArray<MediaServerItem>,
    title: string,
    targetDirUri: string,
    targetFolderName: string,
    ownerKey?: string
  ): Promise<string> {
    await this.ensureLoaded();
    const taskId: string = util.generateRandomUUID();
    const files: Array<ResumableCopyFileItem> = [];
    for (let i: number = 0; i < items.length; i++) {
      const item: MediaServerItem = items[i];
      files.push({
        remotePath: item.id,
        name: item.name,
        relativeTargetPath: safeBaseName(item.name, `video_${i}`),
        partFileName: deterministicCopyPartName(taskId, i),
        expectedSize: 0,
        completed: false,
        completedChunks: [],
        sequentialBytes: 0
      });
    }
    const record: ResumableCopyJobRecord = {
      taskId,
      kind: serverProtocol,
      serverId,
      title,
      targetDirUri,
      targetFolderName,
      ownerKey,
      state: 'queued',
      bytes: 0,
      total: 0,
      updatedAtMs: Date.now(),
      planned: false,
      files
    };
    this.records.push(record);
    this.publishViews();
    await this.persistNow();
    void this.pump();
    return taskId;
  }

  pause(taskId: string): void {
    if (!this.loaded) {
      void this.pauseAsync(taskId);
      return;
    }
    this.applyPause(taskId);
  }

  private async pauseAsync(taskId: string): Promise<void> {
    await this.ensureLoaded();
    this.applyPause(taskId);
  }

  private applyPause(taskId: string): void {
    if (this.cancelledIds.has(taskId) || this.cancellingIds.has(taskId)) return;
    const idx: number = this.indexOf(taskId);
    if (idx < 0) return;
    if (this.activeTaskId === taskId) {
      this.runVersion += 1;
      const confirmedBytes: number = this.records[idx].planned && this.records[idx].files.length > 0
        ? computeJobCompletedBytes(this.records[idx].files)
        : this.records[idx].bytes;
      const nextBytes: number = this.records[idx].total > 0
        ? Math.min(this.records[idx].total, confirmedBytes)
        : confirmedBytes;
      NetworkCopyManager.pauseActive();
      this.records[idx] = copyRecordWith(this.records[idx], {
        state: 'paused',
        bytes: nextBytes,
        updatedAtMs: Date.now()
      });
      this.publishViews();
      void this.persistNow();
      return;
    }
    if (this.records[idx].state === 'queued') {
      this.records[idx] = copyRecordWith(this.records[idx], { state: 'paused', updatedAtMs: Date.now() });
      this.publishViews();
      void this.persistNow();
    }
  }

  resume(taskId: string): void {
    if (!this.loaded) {
      void this.resumeAsync(taskId);
      return;
    }
    this.applyResume(taskId);
  }

  private async resumeAsync(taskId: string): Promise<void> {
    await this.ensureLoaded();
    this.applyResume(taskId);
  }

  private applyResume(taskId: string): void {
    if (this.cancelledIds.has(taskId) || this.cancellingIds.has(taskId)) return;
    const idx: number = this.indexOf(taskId);
    if (idx < 0) return;
    const state: ResumableCopyState = this.records[idx].state;
    if (state !== 'paused' && state !== 'error') return;
    this.records[idx] = copyRecordWith(this.records[idx], {
      state: 'queued',
      clearError: true,
      updatedAtMs: Date.now()
    });
    this.publishViews();
    void this.persistNow();
    if (this.activeTaskId !== taskId) {
      void this.pump();
    }
  }

  retry(taskId: string): void {
    this.resume(taskId);
  }

  async cancel(taskId: string): Promise<void> {
    await this.ensureLoaded();
    const idx: number = this.indexOf(taskId);
    if (idx < 0) return;
    const record: ResumableCopyJobRecord = this.records[idx];
    this.cancelledIds.add(taskId);
    this.cancellingIds.add(taskId);
    let waitForRun: Promise<void> | undefined = undefined;
    if (this.activeTaskId === taskId) {
      this.runVersion += 1;
      NetworkCopyManager.cancelActive();
      waitForRun = this.activeRunPromise;
    }
    this.publishViews();
    if (waitForRun !== undefined) {
      await waitForRun.catch((): void => {});
    }
    const removeIdx: number = this.indexOf(taskId);
    const toClean: ResumableCopyJobRecord = removeIdx >= 0 ? this.records[removeIdx] : record;
    if (removeIdx >= 0) {
      this.records.splice(removeIdx, 1);
    }
    this.cancellingIds.delete(taskId);
    this.cancelledIds.delete(taskId);
    this.publishViews();
    await this.persistNow();
    await this.cleanupRecordParts(toClean);
  }

  private async cleanupRecordParts(record: ResumableCopyJobRecord): Promise<void> {
    if (record.files.length === 0) return;
    let destination: string;
    try {
      destination = await this.localFolders.writablePath(record.targetDirUri);
    } catch (_) {
      return;
    }
    for (let i: number = 0; i < record.files.length; i++) {
      const file: ResumableCopyFileItem = record.files[i];
      if (file.completed) continue;
      const targetPath: string = `${destination}/${file.relativeTargetPath}`;
      const partPath: string = `${parentDirOf(targetPath)}${file.partFileName}`;
      await fs.unlink(partPath).catch((): void => {});
    }
  }

  private async pump(): Promise<void> {
    if (this.pumping || NetworkCopyManager.hasActive()) {
      return;
    }
    const nextIdx: number = this.records.findIndex((r: ResumableCopyJobRecord): boolean =>
      r.state === 'queued' && !this.cancelledIds.has(r.taskId) && !this.cancellingIds.has(r.taskId));
    if (nextIdx < 0) {
      await NetworkCopyManager.releaseIdleNotification();
      return;
    }
    this.pumping = true;
    const taskId: string = this.records[nextIdx].taskId;
    const version: number = ++this.runVersion;
    this.activeTaskId = taskId;
    this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
      copyRecordWith(rec, { state: 'copying', clearError: true, updatedAtMs: Date.now() }), true);
    const runPromise: Promise<void> = this.runJob(taskId, version);
    this.activeRunPromise = runPromise;
    try {
      await runPromise;
      if (this.cancelledIds.has(taskId) || this.cancellingIds.has(taskId)) {
        return;
      }
      if (this.runVersion !== version) {
        this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
          const confirmedBytes: number = rec.planned && rec.files.length > 0
            ? computeJobCompletedBytes(rec.files)
            : rec.bytes;
          const nextBytes: number = rec.total > 0 ? Math.min(rec.total, confirmedBytes) : confirmedBytes;
          if (rec.state === 'queued') {
            return copyRecordWith(rec, { bytes: nextBytes, clearError: true, updatedAtMs: Date.now() });
          }
          return copyRecordWith(rec, { state: 'paused', bytes: nextBytes, clearError: true, updatedAtMs: Date.now() });
        }, true);
        return;
      }
      // Remove completed job from active queue only after confirming every file finished.
      const doneIdx: number = this.indexOf(taskId);
      if (doneIdx >= 0) {
        const doneRec: ResumableCopyJobRecord = this.records[doneIdx];
        const allCompleted: boolean = doneRec.planned === true &&
          doneRec.files.length > 0 &&
          doneRec.files.every((f: ResumableCopyFileItem): boolean => f.completed);
        if (allCompleted) {
          this.records.splice(doneIdx, 1);
          this.publishViews();
          await this.persistNow();
          AppStorage.setOrCreate(
            'btDownloadCompletedRevision',
            (AppStorage.get<number>('btDownloadCompletedRevision') ?? 0) + 1
          );
        } else {
          this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
            copyRecordWith(rec, { state: 'error', errorMessage: '复制未完成，请重试', updatedAtMs: Date.now() }), true);
        }
      }
    } catch (error) {
      const message: string = error instanceof Error ? error.message : '';
      if (this.cancelledIds.has(taskId) || this.cancellingIds.has(taskId)) {
        // cancel() owns record removal and .part cleanup after activeRunPromise settles.
      } else if (message === 'NETWORK_COPY_CANCELLED') {
        this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
          copyRecordWith(rec, { state: 'error', errorMessage: '传输中断，请点击重试', updatedAtMs: Date.now() }), true);
      } else if (message === 'NETWORK_COPY_PAUSED' || this.runVersion !== version) {
        this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
          const confirmedBytes: number = rec.planned && rec.files.length > 0
            ? computeJobCompletedBytes(rec.files)
            : rec.bytes;
          const nextBytes: number = rec.total > 0 ? Math.min(rec.total, confirmedBytes) : confirmedBytes;
          if (rec.state === 'queued') {
            return copyRecordWith(rec, { bytes: nextBytes, clearError: true, updatedAtMs: Date.now() });
          }
          return copyRecordWith(rec, { state: 'paused', bytes: nextBytes, clearError: true, updatedAtMs: Date.now() });
        }, true);
      } else {
        this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
          copyRecordWith(rec, { state: 'error', errorMessage: friendlyCopyError(error as Object), updatedAtMs: Date.now() }), true);
      }
    } finally {
      if (this.fallbackResetTaskId === taskId) {
        this.fallbackResetTaskId = undefined;
        this.fallbackStaleBytes = 0;
      }
      this.activeRunPromise = undefined;
      this.activeTaskId = undefined;
      this.pumping = false;
      this.publishViews();
      await this.persistNow();
      if (this.records.some((r: ResumableCopyJobRecord): boolean =>
        r.state === 'queued' && !this.cancelledIds.has(r.taskId) && !this.cancellingIds.has(r.taskId))) {
        void this.pump();
      } else {
        await NetworkCopyManager.releaseIdleNotification();
      }
    }
  }

  private markRangeFallbackReset(taskId: string): void {
    const live: CopyTransferView = NetworkCopyManager.activeTransfer();
    const staleBytes: number = live.active && live.taskId === taskId ? live.bytes : 0;
    if (staleBytes > 0) {
      this.fallbackResetTaskId = taskId;
      this.fallbackStaleBytes = staleBytes;
    } else {
      this.fallbackResetTaskId = undefined;
      this.fallbackStaleBytes = 0;
    }
  }

  private async resolveServer(serverId: string): Promise<SavedServer> {
    const loaded: PreferencesLoadResult = await this.prefsStore.load();
    const servers: ReadonlyArray<SavedServer> = loaded.settings.servers ?? [];
    const found: SavedServer | undefined = servers.find((s: SavedServer): boolean => s.id === serverId);
    if (found === undefined) {
      throw new Error('NETWORK_COPY_SERVER_MISSING');
    }
    return found;
  }

  private async runJob(taskId: string, version: number): Promise<void> {
    const idx: number = this.indexOf(taskId);
    if (idx < 0) return;
    const record: ResumableCopyJobRecord = this.records[idx];
    const server: SavedServer = await this.resolveServer(record.serverId);
    if (this.cancelledIds.has(taskId) || this.indexOf(taskId) < 0) throw new Error('NETWORK_COPY_CANCELLED');
    if (this.runVersion !== version || this.records[this.indexOf(taskId)].state === 'paused') {
      throw new Error('NETWORK_COPY_PAUSED');
    }
    const destination: string = await this.localFolders.writablePath(record.targetDirUri);
    if (this.cancelledIds.has(taskId) || this.indexOf(taskId) < 0) throw new Error('NETWORK_COPY_CANCELLED');
    if (this.runVersion !== version || this.records[this.indexOf(taskId)].state === 'paused') {
      throw new Error('NETWORK_COPY_PAUSED');
    }
    await NetworkCopyManager.runTracked(
      this.context,
      record.title,
      async (task: NetworkCopyManager): Promise<void> => {
        NetworkCopyManager.setActiveTaskId(taskId);
        if (this.cancelledIds.has(taskId) || this.indexOf(taskId) < 0) throw new Error('NETWORK_COPY_CANCELLED');
        if (this.runVersion !== version || this.records[this.indexOf(taskId)].state === 'paused') {
          throw new Error('NETWORK_COPY_PAUSED');
        }
        if (isMediaServerProtocol(getServerProtocol(server))) {
          await this.executeMediaServerJob(taskId, server, destination, task);
        } else {
          await this.executeNetworkJob(taskId, server, destination, task);
        }
      },
      record.ownerKey
    );
  }

  private async executeNetworkJob(
    taskId: string,
    server: SavedServer,
    destination: string,
    task: NetworkCopyManager
  ): Promise<void> {
    const source: ReadOnlyNetworkSource | undefined = sourceOf(server);
    if (source === undefined) throw new Error('NETWORK_COPY_SERVER_MISSING');
    const password: string | undefined = server.username === '' ? '' : await this.vault.load(server.id);
    if (password === undefined) throw new Error('NETWORK_INVALID_CREDENTIALS');
    const credentials: NetworkCredentialSession = new NetworkCredentialSession(server.username, password);
    let session: ReadOnlyNetworkSession | undefined;
    try {
      session = await source.openSession(endpointOf(server), credentials);
      await task.awaitReady();

      let current: ResumableCopyJobRecord | undefined = this.records[this.indexOf(taskId)];
      if (current === undefined) throw new Error('NETWORK_COPY_CANCELLED');
      const wasPlannedBeforeRun: boolean = current.planned;

      if (!current.planned) {
        current = await this.planNetworkJob(taskId, current, source, session, destination, task);
      }

      if (current.directories !== undefined) {
        for (let i: number = 0; i < current.directories.length; i++) {
          if (task.isStopped()) {
            throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
          }
          await ensureDirExists(`${destination}/${current.directories[i]}`);
        }
      }

      const supportsChunkResume: boolean = protocolOf(server) === 'webdav';
      for (let i: number = 0; i < current.files.length; i++) {
        const recIdx: number = this.indexOf(taskId);
        if (recIdx < 0) throw new Error('NETWORK_COPY_CANCELLED');
        current = this.records[recIdx];
        let file: ResumableCopyFileItem = current.files[i];
        if (file.completed) continue;
        if (task.isStopped()) {
          throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
        }
        const targetPath: string = `${destination}/${file.relativeTargetPath}`;
        await ensureDirExists(parentDirOf(targetPath));
        const partPath: string = `${parentDirOf(targetPath)}${file.partFileName}`;
        const fileIndex: number = i;
        if (wasPlannedBeforeRun) {
          const liveStat: StatWithEtag = await source.stat(session, file.remotePath) as StatWithEtag;
          if (task.isStopped()) {
            throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
          }
          const liveSize: number = liveStat.size !== undefined && Number.isFinite(liveStat.size) && liveStat.size > 0
            ? Math.floor(liveStat.size)
            : 0;
          const liveMtime: number | undefined = readCleanModifiedTimeMs(liveStat.modifiedTimeMs);
          const liveEtag: string | undefined = readCleanEtag(liveStat.etag);
          const sizeChanged: boolean = file.expectedSize > 0 && liveSize > 0 && liveSize !== file.expectedSize;
          const mtimeChanged: boolean = file.modifiedTimeMs !== undefined && liveMtime !== undefined &&
            liveMtime !== file.modifiedTimeMs;
          const etagChanged: boolean = file.etag !== undefined && liveEtag !== undefined &&
            liveEtag !== file.etag;
          if (sizeChanged || mtimeChanged || etagChanged) {
            await resetPartFile(partPath);
            const resetFile: ResumableCopyFileItem = {
              remotePath: file.remotePath,
              name: file.name,
              relativeTargetPath: file.relativeTargetPath,
              partFileName: file.partFileName,
              expectedSize: liveSize > 0 ? liveSize : file.expectedSize,
              completed: false,
              completedChunks: [],
              sequentialBytes: 0,
              etag: liveEtag,
              modifiedTimeMs: liveMtime
            };
            file = resetFile;
            this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
              replaceRecordFile(rec, fileIndex, resetFile, Date.now(), true), true);
            const updatedIdx: number = this.indexOf(taskId);
            if (updatedIdx >= 0) current = this.records[updatedIdx];
          } else if ((file.expectedSize === 0 && liveSize > 0) ||
            (file.modifiedTimeMs === undefined && liveMtime !== undefined) ||
            (file.etag === undefined && liveEtag !== undefined)) {
            const enrichedFile: ResumableCopyFileItem = {
              remotePath: file.remotePath,
              name: file.name,
              relativeTargetPath: file.relativeTargetPath,
              partFileName: file.partFileName,
              expectedSize: liveSize > 0 ? liveSize : file.expectedSize,
              completed: file.completed,
              completedChunks: file.completedChunks,
              sequentialBytes: file.sequentialBytes,
              etag: file.etag !== undefined ? file.etag : liveEtag,
              modifiedTimeMs: file.modifiedTimeMs !== undefined ? file.modifiedTimeMs : liveMtime
            };
            file = enrichedFile;
            this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
              replaceRecordFile(rec, fileIndex, enrichedFile, Date.now(), liveSize > 0), true);
            const updatedIdx: number = this.indexOf(taskId);
            if (updatedIdx >= 0) current = this.records[updatedIdx];
          }
        }
        const initialFileBytes: number = computeFileCompletedBytes(file);
        let otherFilesBytes: number = 0;
        for (let j: number = 0; j < current.files.length; j++) {
          if (j !== i) {
            otherFilesBytes += computeFileCompletedBytes(current.files[j]);
          }
        }
        const completedChunksSet: ReadonlySet<number> = new Set<number>(file.completedChunks);
        await task.copyFileResumable({
          source,
          session,
          remotePath: file.remotePath,
          displayName: file.name,
          targetPath,
          partPath,
          expectedSize: file.expectedSize > 0 ? file.expectedSize : undefined,
          index: i + 1,
          count: current.files.length,
          otherFilesBytes,
          initialFileBytes,
          total: current.total,
          supportsChunkResume,
          completedChunks: completedChunksSet,
          onChunkCompleted: (chunkIndex: number, _chunkBytes: number): void => {
            this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
              const targetFile: ResumableCopyFileItem = rec.files[fileIndex];
              if (targetFile === undefined) return rec;
              return replaceRecordFile(rec, fileIndex, markFileChunkCompleted(targetFile, chunkIndex), Date.now());
            }, false);
          },
          onRangeFallbackReset: (): void => {
            this.markRangeFallbackReset(taskId);
            this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
              const targetFile: ResumableCopyFileItem = rec.files[fileIndex];
              if (targetFile === undefined) return rec;
              return replaceRecordFile(rec, fileIndex, {
                remotePath: targetFile.remotePath,
                name: targetFile.name,
                relativeTargetPath: targetFile.relativeTargetPath,
                partFileName: targetFile.partFileName,
                expectedSize: targetFile.expectedSize,
                completed: false,
                completedChunks: [],
                sequentialBytes: 0,
                etag: targetFile.etag,
                modifiedTimeMs: targetFile.modifiedTimeMs
              }, Date.now());
            }, true);
          },
          onSequentialProgress: (writtenBytes: number, flush?: boolean): void => {
            this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
              const targetFile: ResumableCopyFileItem = rec.files[fileIndex];
              if (targetFile === undefined) return rec;
              return replaceRecordFile(rec, fileIndex, {
                remotePath: targetFile.remotePath,
                name: targetFile.name,
                relativeTargetPath: targetFile.relativeTargetPath,
                partFileName: targetFile.partFileName,
                expectedSize: targetFile.expectedSize,
                completed: false,
                completedChunks: targetFile.completedChunks,
                sequentialBytes: writtenBytes,
                etag: targetFile.etag,
                modifiedTimeMs: targetFile.modifiedTimeMs
              }, Date.now());
            }, flush === true);
          }
        });
        this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
          const targetFile: ResumableCopyFileItem = rec.files[fileIndex];
          if (targetFile === undefined) return rec;
          return replaceRecordFile(rec, fileIndex, {
            remotePath: targetFile.remotePath,
            name: targetFile.name,
            relativeTargetPath: targetFile.relativeTargetPath,
            partFileName: targetFile.partFileName,
            expectedSize: targetFile.expectedSize,
            completed: true,
            completedChunks: targetFile.completedChunks,
            sequentialBytes: targetFile.expectedSize > 0 ? targetFile.expectedSize : targetFile.sequentialBytes,
            etag: targetFile.etag,
            modifiedTimeMs: targetFile.modifiedTimeMs
          }, Date.now());
        }, true);
      }
    } finally {
      credentials.clear();
      if (session !== undefined) {
        await source.close(session);
      }
    }
  }

  private async planNetworkJob(
    taskId: string,
    record: ResumableCopyJobRecord,
    source: ReadOnlyNetworkSource,
    session: ReadOnlyNetworkSession,
    destination: string,
    task: NetworkCopyManager
  ): Promise<ResumableCopyJobRecord> {
    const reserved: Set<string> = new Set<string>();
    const files: Array<ResumableCopyFileItem> = [];
    const directories: Array<string> = [];
    let rootFolderName: string | undefined = undefined;
    let total: number = 0;

    if (record.rootPath !== undefined && record.rootName !== undefined) {
      const rootName: string = record.rootName;
      if (!rootName || rootName === '.' || rootName === '..' || /[/\\\x00]/.test(rootName)) {
        throw new Error('NETWORK_COPY_INVALID');
      }
      const isDir: boolean = record.rootIsDirectory === true;
      const plan: Array<ReadOnlyNetworkEntry> = Array.from(
        await networkDeletePlan(source, session, record.rootPath, isDir)
      ).reverse();
      if (task.isStopped()) {
        throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
      }
      const resolvedRoot: string = await resolveUniqueName(destination, rootName, isDir, reserved);
      if (isDir) {
        rootFolderName = resolvedRoot;
      }
      let fileIdx: number = 0;
      for (let i: number = 0; i < plan.length; i++) {
        if (task.isStopped()) {
          throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
        }
        const entry: ReadOnlyNetworkEntry = plan[i];
        const decodedSuffix: string = sanitizeRelativeSuffix(entry.path.slice(record.rootPath.length));
        const relativePath: string = decodedSuffix.length > 0 ? `${resolvedRoot}/${decodedSuffix}` : resolvedRoot;
        if (!isSafeRelativeCopyPath(relativePath)) {
          throw new Error('NETWORK_COPY_INVALID');
        }
        if (entry.isDirectory) {
          directories.push(relativePath);
        } else {
          let statSize: number | undefined = entry.size;
          let modifiedTimeMs: number | undefined = readCleanModifiedTimeMs(entry.modifiedTimeMs);
          let etag: string | undefined = undefined;
          if (statSize === undefined || modifiedTimeMs === undefined) {
            const st: StatWithEtag = await source.stat(session, entry.path) as StatWithEtag;
            if (statSize === undefined) statSize = st.size;
            if (modifiedTimeMs === undefined) modifiedTimeMs = readCleanModifiedTimeMs(st.modifiedTimeMs);
            etag = readCleanEtag(st.etag);
          }
          const expectedSize: number = statSize !== undefined && Number.isFinite(statSize) && statSize > 0
            ? Math.floor(statSize)
            : 0;
          total += expectedSize;
          files.push({
            remotePath: entry.path,
            name: entry.name || rootName,
            relativeTargetPath: relativePath,
            partFileName: deterministicCopyPartName(taskId, fileIdx),
            expectedSize,
            completed: false,
            completedChunks: [],
            sequentialBytes: 0,
            etag,
            modifiedTimeMs
          });
          fileIdx += 1;
        }
      }
    } else {
      for (let i: number = 0; i < record.files.length; i++) {
        if (task.isStopped()) {
          throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
        }
        const item: ResumableCopyFileItem = record.files[i];
        const resolvedName: string = await resolveUniqueName(destination, safeBaseName(item.name, `file_${i}`), false, reserved);
        const st: StatWithEtag = await source.stat(session, item.remotePath) as StatWithEtag;
        const statSize: number | undefined = item.expectedSize > 0 ? item.expectedSize : st.size;
        const expectedSize: number = statSize !== undefined && Number.isFinite(statSize) && statSize > 0
          ? Math.floor(statSize)
          : 0;
        const modifiedTimeMs: number | undefined = readCleanModifiedTimeMs(st.modifiedTimeMs);
        const etag: string | undefined = readCleanEtag(st.etag);
        total += expectedSize;
        files.push({
          remotePath: item.remotePath,
          name: item.name,
          relativeTargetPath: resolvedName,
          partFileName: item.partFileName,
          expectedSize,
          completed: false,
          completedChunks: [],
          sequentialBytes: 0,
          etag,
          modifiedTimeMs
        });
      }
    }

    const updated: ResumableCopyJobRecord = copyRecordWith(record, {
      planned: true,
      rootFolderName,
      directories: directories.length > 0 ? directories : undefined,
      files,
      total,
      bytes: 0,
      updatedAtMs: Date.now()
    });
    const recIdx: number = this.indexOf(taskId);
    if (recIdx >= 0) {
      this.records[recIdx] = updated;
      this.publishViews();
      await this.persistNow();
    }
    return updated;
  }

  private async executeMediaServerJob(
    taskId: string,
    server: SavedServer,
    destination: string,
    task: NetworkCopyManager
  ): Promise<void> {
    const token: string | undefined = await this.vault.load(server.id);
    if (token === undefined || token.trim().length === 0) {
      throw new MediaServerError('INVALID_CREDENTIALS', 'copyQueue');
    }
    const baseUrl: string = buildMediaServerBaseUrl(server);
    await task.awaitReady();

    let current: ResumableCopyJobRecord | undefined = this.records[this.indexOf(taskId)];
    if (current === undefined) throw new Error('NETWORK_COPY_CANCELLED');

    const sourceCache: Map<string, MediaServerMediaSource | undefined> = new Map<string, MediaServerMediaSource | undefined>();
    const itemCache: Map<string, MediaServerItem> = new Map<string, MediaServerItem>();

    if (!current.planned) {
      const files: Array<ResumableCopyFileItem> = [];
      let total: number = 0;
      for (let i: number = 0; i < current.files.length; i++) {
        if (task.isStopped()) {
          throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
        }
        const rawFile: ResumableCopyFileItem = current.files[i];
        const info: MediaServerPlaybackInfo = await this.mediaClient.getPlaybackInfo(server, token, rawFile.remotePath, 'original');
        if (task.isStopped()) {
          throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
        }
        const src: MediaServerMediaSource | undefined = selectDirectPlaySource(info.mediaSources);
        const item: MediaServerItem = {
          id: rawFile.remotePath,
          name: rawFile.name,
          type: 'Movie',
          genres: [],
          runTimeMs: 0,
          userData: { played: false, playbackPositionMs: 0 },
          mediaSources: []
        };
        const fileName: string = sanitizeDownloadFileName(item, src);
        const expectedSize: number = src !== undefined && Number.isFinite(src.size) && src.size > 0
          ? Math.floor(src.size)
          : 0;
        const srcEtag: string | undefined = src !== undefined
          ? readCleanEtag((src as MediaServerSourceWithEtag).eTag ?? (src as MediaServerSourceWithEtag).etag)
          : undefined;
        total += expectedSize;
        sourceCache.set(rawFile.remotePath, src);
        itemCache.set(rawFile.remotePath, item);
        files.push({
          remotePath: rawFile.remotePath,
          name: fileName,
          relativeTargetPath: fileName,
          partFileName: rawFile.partFileName,
          expectedSize,
          completed: false,
          completedChunks: [],
          sequentialBytes: 0,
          etag: srcEtag
        });
      }
      const updated: ResumableCopyJobRecord = copyRecordWith(current, {
        planned: true,
        files,
        total,
        bytes: 0,
        updatedAtMs: Date.now()
      });
      const recIdx: number = this.indexOf(taskId);
      if (recIdx >= 0) {
        this.records[recIdx] = updated;
        this.publishViews();
        await this.persistNow();
      }
      current = updated;
    }

    for (let i: number = 0; i < current.files.length; i++) {
      const recIdx: number = this.indexOf(taskId);
      if (recIdx < 0) throw new Error('NETWORK_COPY_CANCELLED');
      current = this.records[recIdx];
      let file: ResumableCopyFileItem = current.files[i];
      if (file.completed) continue;
      if (task.isStopped()) {
        throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
      }
      const fileIndex: number = i;
      let targetPath: string = `${destination}/${file.relativeTargetPath}`;
      if (await fs.access(targetPath)) {
        if (current.files.length === 1) {
          throw new Error('MEDIA_SERVER_FILE_EXISTS');
        }
        const reserved: Set<string> = new Set<string>();
        for (let j: number = 0; j < current.files.length; j++) {
          if (j !== i) reserved.add(current.files[j].relativeTargetPath);
        }
        const uniqueName: string = await resolveUniqueName(destination, file.relativeTargetPath, false, reserved);
        const renamedFile: ResumableCopyFileItem = {
          remotePath: file.remotePath,
          name: uniqueName,
          relativeTargetPath: uniqueName,
          partFileName: file.partFileName,
          expectedSize: file.expectedSize,
          completed: false,
          completedChunks: file.completedChunks,
          sequentialBytes: file.sequentialBytes,
          etag: file.etag,
          modifiedTimeMs: file.modifiedTimeMs
        };
        file = renamedFile;
        targetPath = `${destination}/${uniqueName}`;
        this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
          replaceRecordFile(rec, fileIndex, renamedFile, Date.now()), true);
        const updatedIdx: number = this.indexOf(taskId);
        if (updatedIdx >= 0) current = this.records[updatedIdx];
      }

      const partPath: string = `${parentDirOf(targetPath)}${file.partFileName}`;
      let src: MediaServerMediaSource | undefined = sourceCache.get(file.remotePath);
      if (src === undefined && !sourceCache.has(file.remotePath)) {
        const info: MediaServerPlaybackInfo = await this.mediaClient.getPlaybackInfo(server, token, file.remotePath, 'original');
        if (task.isStopped()) {
          throw new Error(task.isCancelled() ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
        }
        src = selectDirectPlaySource(info.mediaSources);
        sourceCache.set(file.remotePath, src);
        const liveSize: number = src !== undefined && Number.isFinite(src.size) && src.size > 0
          ? Math.floor(src.size)
          : 0;
        const liveEtag: string | undefined = src !== undefined
          ? readCleanEtag((src as MediaServerSourceWithEtag).eTag ?? (src as MediaServerSourceWithEtag).etag)
          : undefined;
        const sizeChanged: boolean = liveSize > 0 && file.expectedSize > 0 && liveSize !== file.expectedSize;
        const etagChanged: boolean = file.etag !== undefined && liveEtag !== undefined && liveEtag !== file.etag;
        if (sizeChanged || etagChanged) {
          await resetPartFile(partPath);
          const resetFile: ResumableCopyFileItem = {
            remotePath: file.remotePath,
            name: file.name,
            relativeTargetPath: file.relativeTargetPath,
            partFileName: file.partFileName,
            expectedSize: liveSize > 0 ? liveSize : file.expectedSize,
            completed: false,
            completedChunks: [],
            sequentialBytes: 0,
            etag: liveEtag,
            modifiedTimeMs: file.modifiedTimeMs
          };
          file = resetFile;
          this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
            replaceRecordFile(rec, fileIndex, resetFile, Date.now(), true), true);
          const updatedIdx: number = this.indexOf(taskId);
          if (updatedIdx >= 0) current = this.records[updatedIdx];
        } else if ((file.expectedSize === 0 && liveSize > 0) ||
          (file.etag === undefined && liveEtag !== undefined)) {
          const enrichedFile: ResumableCopyFileItem = {
            remotePath: file.remotePath,
            name: file.name,
            relativeTargetPath: file.relativeTargetPath,
            partFileName: file.partFileName,
            expectedSize: liveSize > 0 ? liveSize : file.expectedSize,
            completed: file.completed,
            completedChunks: file.completedChunks,
            sequentialBytes: file.sequentialBytes,
            etag: file.etag !== undefined ? file.etag : liveEtag,
            modifiedTimeMs: file.modifiedTimeMs
          };
          file = enrichedFile;
          this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord =>
            replaceRecordFile(rec, fileIndex, enrichedFile, Date.now(), liveSize > 0), true);
          const updatedIdx: number = this.indexOf(taskId);
          if (updatedIdx >= 0) current = this.records[updatedIdx];
        }
      }

      const downloadUrl: string = buildDownloadUrl(baseUrl, file.remotePath);
      const initialFileBytes: number = computeFileCompletedBytes(file);
      let otherFilesBytes: number = 0;
      for (let j: number = 0; j < current.files.length; j++) {
        if (j !== i) {
          otherFilesBytes += computeFileCompletedBytes(current.files[j]);
        }
      }
      const completedChunksSet: ReadonlySet<number> = new Set<number>(file.completedChunks);

      await task.copyStreamResumable({
        displayName: file.name,
        targetPath,
        partPath,
        expectedSize: file.expectedSize > 0 ? file.expectedSize : undefined,
        index: i + 1,
        count: current.files.length,
        otherFilesBytes,
        initialFileBytes,
        total: current.total,
        completedChunks: completedChunksSet,
        onChunkCompleted: (chunkIndex: number, _chunkBytes: number): void => {
          this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
            const targetFile: ResumableCopyFileItem = rec.files[fileIndex];
            if (targetFile === undefined) return rec;
            return replaceRecordFile(rec, fileIndex, markFileChunkCompleted(targetFile, chunkIndex), Date.now());
          }, false);
        },
        onRangeFallbackReset: (): void => {
          this.markRangeFallbackReset(taskId);
          this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
            const targetFile: ResumableCopyFileItem = rec.files[fileIndex];
            if (targetFile === undefined) return rec;
            return replaceRecordFile(rec, fileIndex, {
              remotePath: targetFile.remotePath,
              name: targetFile.name,
              relativeTargetPath: targetFile.relativeTargetPath,
              partFileName: targetFile.partFileName,
              expectedSize: targetFile.expectedSize,
              completed: false,
              completedChunks: [],
              sequentialBytes: 0,
              etag: targetFile.etag,
              modifiedTimeMs: targetFile.modifiedTimeMs
            }, Date.now());
          }, true);
        },
        download: (
          fd: number,
          onProgress: (deltaBytes: number) => void,
          isCancelled: () => boolean,
          expectedSize: number | undefined,
          completedChunks: ReadonlySet<number>,
          onChunkCompleted: ((chunkIndex: number, chunkBytes: number) => void) | undefined,
          onRangeFallbackReset: (() => void) | undefined
        ): Promise<number> =>
          this.mediaClient.downloadToFd(
            server,
            token,
            downloadUrl,
            fd,
            onProgress,
            isCancelled,
            expectedSize,
            completedChunks,
            onChunkCompleted,
            onRangeFallbackReset
          )
      });

      this.updateRecord(taskId, (rec: ResumableCopyJobRecord): ResumableCopyJobRecord => {
        const targetFile: ResumableCopyFileItem = rec.files[fileIndex];
        if (targetFile === undefined) return rec;
        return replaceRecordFile(rec, fileIndex, {
          remotePath: targetFile.remotePath,
          name: targetFile.name,
          relativeTargetPath: targetFile.relativeTargetPath,
          partFileName: targetFile.partFileName,
          expectedSize: targetFile.expectedSize,
          completed: true,
          completedChunks: targetFile.completedChunks,
          sequentialBytes: targetFile.expectedSize > 0 ? targetFile.expectedSize : targetFile.sequentialBytes,
          etag: targetFile.etag,
          modifiedTimeMs: targetFile.modifiedTimeMs
        }, Date.now());
      }, true);

      const itemObj: MediaServerItem = itemCache.get(file.remotePath) ?? {
        id: file.remotePath,
        name: file.name,
        type: 'Movie',
        genres: [],
        runTimeMs: 0,
        userData: { played: false, playbackPositionMs: 0 },
        mediaSources: []
      };
      await downloadExternalSubtitlesBestEffort(
        server,
        token,
        baseUrl,
        itemObj,
        src,
        file.name,
        destination,
        this.mediaClient,
        task
      );
    }
  }
}
