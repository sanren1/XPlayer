import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { cleanupCopyJob } from './CopyCleanup';
import { CopyNotifier } from './CopyNotifier';
import { formatEta, RateMeter } from './CopyRate';
import { TransferTaskPhase } from './TransferNotificationModel';
import { HTTP_PARALLEL_MIN_BYTES } from './HttpParallelDownload';
import { CopyTransferView, EMPTY_COPY_TRANSFER } from './TransferCenterModel';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { setTransferKeepScreenOn } from '../player/WindowSystemControls';
import { networkDeletePlan, NetworkDownloadOptions, ReadOnlyNetworkEntry, ReadOnlyNetworkError, ReadOnlyNetworkSession, ReadOnlyNetworkSource } from './ReadOnlyNetworkSource';

interface ResumableDownloadOptions extends NetworkDownloadOptions {
  readonly isPaused?: () => boolean;
}

const SEQUENTIAL_FLUSH_INTERVAL_BYTES: number = 16 * 1024 * 1024;

export interface NetworkCopyProgress {
  readonly name: string;
  readonly index: number;
  readonly count: number;
  readonly bytes: number;
  readonly total: number;
}

export interface NetworkCopyItem {
  readonly path: string;
  readonly name: string;
  readonly size?: number;
}

export interface ResumableFileCopyParams {
  readonly source: ReadOnlyNetworkSource;
  readonly session: ReadOnlyNetworkSession;
  readonly remotePath: string;
  readonly displayName: string;
  readonly targetPath: string;
  readonly partPath: string;
  readonly expectedSize: number | undefined;
  readonly index: number;
  readonly count: number;
  readonly otherFilesBytes: number;
  readonly initialFileBytes: number;
  readonly total: number;
  readonly supportsChunkResume: boolean;
  readonly completedChunks: ReadonlySet<number>;
  readonly onChunkCompleted?: (chunkIndex: number, chunkBytes: number) => void;
  readonly onRangeFallbackReset?: () => void;
  readonly onSequentialProgress?: (writtenBytes: number, flush?: boolean) => void;
}

export interface ResumableStreamCopyParams {
  readonly displayName: string;
  readonly targetPath: string;
  readonly partPath: string;
  readonly expectedSize: number | undefined;
  readonly index: number;
  readonly count: number;
  readonly otherFilesBytes: number;
  readonly initialFileBytes: number;
  readonly total: number;
  readonly completedChunks: ReadonlySet<number>;
  readonly onChunkCompleted?: (chunkIndex: number, chunkBytes: number) => void;
  readonly onRangeFallbackReset?: () => void;
  readonly download: (
    fd: number,
    onProgress: (deltaBytes: number) => void,
    isCancelled: () => boolean,
    expectedSize: number | undefined,
    completedChunks: ReadonlySet<number>,
    onChunkCompleted: ((chunkIndex: number, chunkBytes: number) => void) | undefined,
    onRangeFallbackReset: (() => void) | undefined
  ) => Promise<number>;
}

// Failure stages recorded as a number only (never paths, hosts or names).
export const COPY_STAGE_PERMISSION: number = 0;
const COPY_STAGE_PLAN: number = 1;
const COPY_STAGE_STAT: number = 2;
const COPY_STAGE_OPEN_SRC: number = 3;
const COPY_STAGE_OPEN_DST: number = 4;
const COPY_STAGE_READ: number = 5;
const COPY_STAGE_WRITE: number = 6;
const COPY_STAGE_RENAME: number = 7;

export function recordCopyFailure(stage: number, error: Object): void {
  const code: number = error instanceof ReadOnlyNetworkError ? (error.platformCode ?? 0) : (error as BusinessError).code;
  recordDiagnostic({ level: 'warn', category: 'network', eventCode: 'NETWORK_ERROR', state: 'error',
    quantity: stage, platformCode: Number.isSafeInteger(code) ? code : undefined });
}

export class NetworkCopyManager {
  private static active: NetworkCopyManager | undefined;
  private static notifier: CopyNotifier | undefined;
  private static notifierHolding: boolean = false;
  private static transfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  private static transferListener: (() => void) | undefined;
  private static queuedCountProvider: (() => number) | undefined;
  private static notificationCancelListener: ((taskId?: string) => void) | undefined;
  private static lastRateBps: number = 0;
  private static lastQueuedCount: number = -1;
  private cancelled: boolean = false;
  private paused: boolean = false;
  private ready: Promise<boolean> = Promise.resolve(true);
  private stage: number = COPY_STAGE_PLAN;
  // Paths this job created (never pattern-matched): unfinished .part files and directories.
  private temporaries: string[] = [];
  private directories: string[] = [];
  private readonly report: (progress: NetworkCopyProgress) => void;

  constructor(report: (progress: NetworkCopyProgress) => void) { this.report = report; }
  cancel(): void { this.cancelled = true; }
  pause(): void { this.paused = true; }
  isCancelled(): boolean { return this.cancelled; }
  isPaused(): boolean { return this.paused; }
  isStopped(): boolean { return this.cancelled || this.paused; }
  reportProgress(progress: NetworkCopyProgress): void { this.report(progress); }
  async awaitReady(): Promise<void> {
    await this.ready;
    this.check();
  }

  static hasActive(): boolean { return NetworkCopyManager.active !== undefined; }

  static activeTaskId(): string | undefined { return NetworkCopyManager.transfer.taskId; }

  static activeTransfer(): CopyTransferView { return NetworkCopyManager.transfer; }

  static setTransferListener(listener?: () => void): void {
    NetworkCopyManager.transferListener = listener;
  }

  static setQueuedCountProvider(provider?: () => number): void {
    NetworkCopyManager.queuedCountProvider = provider;
  }

  static setNotificationCancelListener(listener?: (taskId?: string) => void): void {
    NetworkCopyManager.notificationCancelListener = listener;
  }

  private static queuedCount(): number {
    if (NetworkCopyManager.queuedCountProvider === undefined) return 0;
    try {
      const count: number = NetworkCopyManager.queuedCountProvider();
      return Number.isFinite(count) && count > 0 ? Math.floor(count) : 0;
    } catch (_) {
      return 0;
    }
  }

  static notifyQueueStateChanged(): void {
    if (NetworkCopyManager.notifier === undefined) return;
    if (NetworkCopyManager.active === undefined) return;
    const queued: number = NetworkCopyManager.queuedCount();
    if (queued === NetworkCopyManager.lastQueuedCount) return;
    NetworkCopyManager.lastQueuedCount = queued;
    const t: CopyTransferView = NetworkCopyManager.transfer;
    const phase: TransferTaskPhase = t.total > 0 ? 'copying' : 'preparing';
    NetworkCopyManager.notifier.updateSnapshot({
      kind: 'copy',
      runningCount: 1,
      queuedCount: queued,
      title: t.name,
      phase,
      bytes: t.bytes,
      total: t.total,
      rateBps: NetworkCopyManager.lastRateBps,
      index: t.index,
      count: t.count
    }, true);
  }

  static async releaseIdleNotification(text: string = '复制任务已结束'): Promise<void> {
    if (!NetworkCopyManager.notifierHolding || NetworkCopyManager.active !== undefined) return;
    if (NetworkCopyManager.notifier === undefined) {
      NetworkCopyManager.notifierHolding = false;
      return;
    }
    NetworkCopyManager.notifierHolding = false;
    await NetworkCopyManager.notifier.finish(text, false);
  }

  static cancelActiveFromNotification(): void {
    if (NetworkCopyManager.active === undefined) return;
    const taskId: string | undefined = NetworkCopyManager.transfer.taskId;
    // Notify the queue synchronously before flagging active.cancelled so it classifies this as user cancel.
    if (NetworkCopyManager.notificationCancelListener !== undefined) {
      try {
        NetworkCopyManager.notificationCancelListener(taskId);
      } catch (_) {}
    }
    NetworkCopyManager.cancelActive();
  }

  static cancelActive(): void {
    if (NetworkCopyManager.active === undefined) return;
    NetworkCopyManager.active.cancel();
    const t: CopyTransferView = NetworkCopyManager.transfer;
    NetworkCopyManager.publish({ active: t.active, name: t.name, index: t.index, count: t.count, bytes: t.bytes, total: t.total, rateText: t.rateText, etaText: t.etaText, cancelling: true, paused: false, taskId: t.taskId, ownerKey: t.ownerKey });
  }

  static pauseActive(): void {
    if (NetworkCopyManager.active === undefined) return;
    NetworkCopyManager.active.pause();
    NetworkCopyManager.lastRateBps = 0;
    const t: CopyTransferView = NetworkCopyManager.transfer;
    NetworkCopyManager.publish({ active: t.active, name: t.name, index: t.index, count: t.count, bytes: t.bytes, total: t.total, rateText: '', etaText: '', cancelling: false, paused: true, taskId: t.taskId, ownerKey: t.ownerKey });
  }

  private static publish(transfer: CopyTransferView): void {
    NetworkCopyManager.transfer = transfer;
    AppStorage.setOrCreate('networkCopyTransfer', transfer);
    if (NetworkCopyManager.transferListener !== undefined) {
      try {
        NetworkCopyManager.transferListener();
      } catch (_) {}
    }
  }

  static setActiveTaskId(taskId?: string): void {
    if (NetworkCopyManager.active === undefined) return;
    const t: CopyTransferView = NetworkCopyManager.transfer;
    NetworkCopyManager.publish({ active: t.active, name: t.name, index: t.index, count: t.count, bytes: t.bytes, total: t.total, rateText: t.rateText, etaText: t.etaText, cancelling: t.cancelling, paused: t.paused, taskId, ownerKey: t.ownerKey });
  }

  static async runTracked(context: common.UIAbilityContext, name: string,
    execute: (task: NetworkCopyManager) => Promise<void>, ownerKey?: string): Promise<void> {
    if (NetworkCopyManager.hasActive()) throw new Error('NETWORK_COPY_BUSY');
    if (NetworkCopyManager.notifier === undefined) {
      NetworkCopyManager.notifier = new CopyNotifier(context, () => NetworkCopyManager.cancelActiveFromNotification());
    }
    const notifier: CopyNotifier = NetworkCopyManager.notifier;
    NetworkCopyManager.notifierHolding = false;
    const rate: RateMeter = new RateMeter();
    let lastUpdate: number = 0;
    const task: NetworkCopyManager = new NetworkCopyManager((progress: NetworkCopyProgress): void => {
      const now: number = Date.now();
      if (now - lastUpdate >= 500 || progress.index !== NetworkCopyManager.transfer.index) {
        lastUpdate = now;
        const rateText: string = task.paused ? '' : rate.push(now, progress.bytes);
        const etaText: string = !task.paused && progress.total > progress.bytes ? formatEta(progress.total - progress.bytes, rate.lastBps()) : '';
        NetworkCopyManager.publish({ active: true, name: progress.name, index: progress.index, count: progress.count,
          bytes: progress.bytes, total: progress.total, rateText, etaText, cancelling: task.cancelled, paused: task.paused, taskId: NetworkCopyManager.transfer.taskId, ownerKey });
      }
      const rateBps: number = task.paused ? 0 : rate.lastBps();
      const queued: number = NetworkCopyManager.queuedCount();
      NetworkCopyManager.lastRateBps = rateBps;
      NetworkCopyManager.lastQueuedCount = queued;
      notifier.updateSnapshot({
        kind: 'copy',
        runningCount: 1,
        queuedCount: queued,
        title: progress.name,
        phase: progress.total > 0 ? 'copying' : 'preparing',
        bytes: progress.bytes,
        total: progress.total,
        rateBps,
        index: progress.index,
        count: progress.count
      });
    });
    NetworkCopyManager.active = task;
    NetworkCopyManager.lastRateBps = 0;
    NetworkCopyManager.lastQueuedCount = NetworkCopyManager.queuedCount();
    NetworkCopyManager.publish({ active: true, name, index: 0, count: 0, bytes: 0, total: 0, rateText: '', etaText: '', cancelling: false, paused: false, ownerKey });
    setTransferKeepScreenOn(true);
    task.ready = notifier.start(name).then(async (): Promise<boolean> => {
      const queued: number = NetworkCopyManager.queuedCount();
      NetworkCopyManager.lastQueuedCount = queued;
      notifier.updateSnapshot({
        kind: 'copy',
        runningCount: 1,
        queuedCount: queued,
        title: name,
        phase: 'preparing',
        bytes: 0,
        total: 0,
        rateBps: 0
      }, true);
      return notifier.keepAlive();
    });
    let result: string = '复制未完成';
    try {
      // Acquire the independent server session before a notification prompt can change the browse location.
      await execute(task);
      result = '复制完成';
    } catch (error) {
      const message: string = (error as Error).message;
      if (message === 'NETWORK_COPY_CANCELLED') result = '已取消';
      else if (message === 'NETWORK_COPY_PAUSED') result = '已暂停';
      throw error as Error;
    } finally {
      setTransferKeepScreenOn(false);
      await task.ready;
      const hasMore: boolean = NetworkCopyManager.queuedCount() > 0;
      NetworkCopyManager.notifierHolding = hasMore;
      await notifier.finish(result, hasMore);
      NetworkCopyManager.active = undefined;
      NetworkCopyManager.lastRateBps = 0;
      NetworkCopyManager.lastQueuedCount = -1;
      NetworkCopyManager.publish(EMPTY_COPY_TRANSFER);
    }
  }

  private check(): void {
    if (this.cancelled) throw new Error('NETWORK_COPY_CANCELLED');
    if (this.paused) throw new Error('NETWORK_COPY_PAUSED');
  }

  private mapStopError(_error: Object): Error | undefined {
    if (this.cancelled) {
      return new Error('NETWORK_COPY_CANCELLED');
    }
    if (this.paused) {
      return new Error('NETWORK_COPY_PAUSED');
    }
    return undefined;
  }

  async copyFileResumable(params: ResumableFileCopyParams): Promise<number> {
    await this.ready;
    this.check();
    let currentBytes: number = params.otherFilesBytes + params.initialFileBytes;
    let fileWrittenBytes: number = params.initialFileBytes;
    let lastFlushBytes: number = params.initialFileBytes;
    let lastSeqReportMs: number = 0;
    this.stage = COPY_STAGE_OPEN_DST;
    let output: fs.File;
    try {
      output = await fs.open(params.partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
    } catch (error) {
      const stopped: Error | undefined = this.mapStopError(error as Object);
      if (stopped !== undefined) throw stopped;
      recordCopyFailure(this.stage, error as Object);
      if ((error as BusinessError).code === 13900001) {
        throw new Error('FOLDER_WRITE_BLOCKED');
      }
      throw error as Error;
    }
    let existingSize: number = 0;
    try {
      const stat: fs.Stat = await fs.stat(params.partPath);
      if (Number.isFinite(stat.size) && stat.size > 0) {
        existingSize = Math.floor(stat.size);
      }
    } catch (_) {
      existingSize = 0;
    }
    if (params.expectedSize !== undefined && params.expectedSize > 0 && existingSize > params.expectedSize) {
      await fs.truncate(output.fd, 0).catch((): void => {});
      existingSize = 0;
    }
    let shouldClose: boolean = true;
    try {
      this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
      let streamed: number | undefined;
      const isParallelHttp: boolean = params.supportsChunkResume &&
        params.expectedSize !== undefined && params.expectedSize >= HTTP_PARALLEL_MIN_BYTES;
      let effectiveCompletedChunks: ReadonlySet<number> = params.completedChunks;
      if (isParallelHttp && effectiveCompletedChunks.size > 0 && existingSize === 0) {
        effectiveCompletedChunks = new Set<number>();
        currentBytes = params.otherFilesBytes;
        params.onRangeFallbackReset?.();
      }
      const useNativeDownload: boolean = params.source.downloadToFd !== undefined &&
        (params.supportsChunkResume || existingSize === 0);
      if (useNativeDownload && params.source.downloadToFd !== undefined) {
        if (params.supportsChunkResume && !isParallelHttp && existingSize > 0) {
          await fs.truncate(output.fd, 0).catch((): void => {});
          existingSize = 0;
          currentBytes = params.otherFilesBytes;
          fileWrittenBytes = 0;
        } else if (!params.supportsChunkResume && existingSize === 0) {
          currentBytes = params.otherFilesBytes;
          fileWrittenBytes = 0;
        }
        this.stage = COPY_STAGE_READ;
        try {
          const downloadOptions: ResumableDownloadOptions = {
            onProgress: (deltaBytes: number): void => {
              currentBytes += deltaBytes;
              if (!params.supportsChunkResume) {
                fileWrittenBytes += deltaBytes;
                const shouldFlush: boolean = fileWrittenBytes - lastFlushBytes >= SEQUENTIAL_FLUSH_INTERVAL_BYTES;
                const now: number = Date.now();
                if (shouldFlush || now - lastSeqReportMs >= 500) {
                  lastSeqReportMs = now;
                  if (shouldFlush) {
                    lastFlushBytes = fileWrittenBytes;
                  }
                  params.onSequentialProgress?.(fileWrittenBytes, shouldFlush);
                }
              }
              this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
            },
            isCancelled: (): boolean => this.isStopped(),
            isPaused: (): boolean => !this.cancelled && this.paused,
            expectedSize: params.expectedSize,
            completedChunks: isParallelHttp ? effectiveCompletedChunks : undefined,
            onChunkCompleted: isParallelHttp ? params.onChunkCompleted : undefined,
            onRangeFallbackReset: isParallelHttp ? (): void => {
              currentBytes = params.otherFilesBytes;
              params.onRangeFallbackReset?.();
              this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
            } : undefined,
            resumeOffset: !params.supportsChunkResume && existingSize > 0 ? existingSize : undefined,
            sequentialOnly: !params.supportsChunkResume ? true : undefined
          };
          streamed = await params.source.downloadToFd(params.session, params.remotePath, output.fd, downloadOptions);
        } catch (error) {
          const stopped: Error | undefined = this.mapStopError(error as Object);
          if (stopped !== undefined) throw stopped;
          throw error as Error;
        }
        if (streamed !== undefined) {
          if (streamed < 0 || (params.expectedSize !== undefined && streamed !== params.expectedSize)) {
            throw new Error('NETWORK_COPY_RANGE');
          }
          currentBytes = params.otherFilesBytes + streamed;
          fileWrittenBytes = streamed;
          this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
        }
      }
      if (streamed === undefined) {
        this.stage = COPY_STAGE_OPEN_SRC;
        const file = await params.source.open(params.session, params.remotePath);
        try {
          let startOffset: number = Math.min(existingSize, Math.max(0, Math.floor(params.initialFileBytes)));
          if (file.size > 0 && startOffset > file.size) {
            await fs.truncate(output.fd, 0).catch((): void => {});
            startOffset = 0;
          } else if (existingSize > startOffset) {
            await fs.truncate(output.fd, startOffset);
          }
          fileWrittenBytes = startOffset;
          if (!isParallelHttp) {
            currentBytes = params.otherFilesBytes + startOffset;
            this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
          }
          const chunkSize: number = 1024 * 1024;
          let nextOffset: number = startOffset;
          let writeOffset: number = startOffset;
          let lastFlushOffset: number = startOffset;
          let lastReadSeqReportMs: number = 0;
          let pendingRead: Promise<ArrayBuffer> | undefined;
          let pendingLength: number = 0;
          if (nextOffset < file.size) {
            pendingLength = Math.min(chunkSize, file.size - nextOffset);
            this.stage = COPY_STAGE_READ;
            pendingRead = params.source.readAt(file, { offset: nextOffset, length: pendingLength });
            nextOffset += pendingLength;
          }
          while (pendingRead !== undefined) {
            if (this.isStopped()) {
              await pendingRead.catch((): void => {});
              throw new Error(this.cancelled ? 'NETWORK_COPY_CANCELLED' : 'NETWORK_COPY_PAUSED');
            }
            this.stage = COPY_STAGE_READ;
            const length: number = pendingLength;
            const buffer: ArrayBuffer = await pendingRead;
            if (buffer.byteLength !== length) throw new Error('NETWORK_COPY_RANGE');
            if (nextOffset < file.size && !this.isStopped()) {
              pendingLength = Math.min(chunkSize, file.size - nextOffset);
              pendingRead = params.source.readAt(file, { offset: nextOffset, length: pendingLength });
              nextOffset += pendingLength;
            } else {
              pendingRead = undefined;
              pendingLength = 0;
            }
            try {
              for (let written: number = 0; written < length;) {
                this.stage = COPY_STAGE_WRITE;
                const slice: ArrayBuffer = written === 0 ? buffer : buffer.slice(written);
                const n: number = await fs.write(output.fd, slice, { offset: writeOffset + written });
                if (n <= 0) throw new Error('NETWORK_COPY_WRITE');
                written += n;
              }
            } catch (writeError) {
              if (pendingRead !== undefined) {
                await pendingRead.catch((): void => {});
              }
              throw writeError as Error;
            }
            writeOffset += length;
            fileWrittenBytes = writeOffset;
            currentBytes = params.otherFilesBytes + writeOffset;
            if (!params.supportsChunkResume) {
              let shouldFlush: boolean = false;
              if (writeOffset - lastFlushOffset >= SEQUENTIAL_FLUSH_INTERVAL_BYTES) {
                lastFlushOffset = writeOffset;
                shouldFlush = true;
              }
              const now: number = Date.now();
              if (shouldFlush || now - lastReadSeqReportMs >= 500) {
                lastReadSeqReportMs = now;
                params.onSequentialProgress?.(writeOffset, shouldFlush);
              }
            }
            this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
          }
          if (file.size > 0 && writeOffset !== file.size) {
            throw new Error('NETWORK_COPY_RANGE');
          }
          if (file.size === 0 || writeOffset === file.size) {
            currentBytes = params.otherFilesBytes + file.size;
          }
        } finally {
          await params.source.close(file);
        }
      }
      await fs.close(output);
      shouldClose = false;
      this.check();
      if (await fs.access(params.targetPath)) {
        throw new Error('NETWORK_COPY_TARGET_EXISTS');
      }
      this.stage = COPY_STAGE_RENAME;
      await fs.rename(params.partPath, params.targetPath);
      return currentBytes;
    } catch (error) {
      if (shouldClose) {
        await fs.close(output).catch((): void => {});
      }
      const stopped: Error | undefined = this.mapStopError(error as Object);
      if (stopped !== undefined) {
        if (stopped.message === 'NETWORK_COPY_CANCELLED') {
          await fs.unlink(params.partPath).catch((): void => {});
        } else if (!params.supportsChunkResume) {
          try {
            const partStat: fs.Stat = await fs.stat(params.partPath);
            const statSize: number = Number.isFinite(partStat.size) && partStat.size > 0 ? Math.floor(partStat.size) : 0;
            params.onSequentialProgress?.(Math.min(statSize, fileWrittenBytes), true);
          } catch (_) {}
        }
        throw stopped;
      }
      // Keep the .part file on transient errors so the user can retry from the saved offset/bitmap.
      if (!params.supportsChunkResume) {
        try {
          const partStat: fs.Stat = await fs.stat(params.partPath);
          const statSize: number = Number.isFinite(partStat.size) && partStat.size > 0 ? Math.floor(partStat.size) : 0;
          params.onSequentialProgress?.(Math.min(statSize, fileWrittenBytes), true);
        } catch (_) {}
      }
      const message: string = error instanceof Error ? error.message : '';
      if (message !== 'NETWORK_COPY_TARGET_EXISTS') {
        recordCopyFailure(this.stage, error as Object);
      }
      if (this.stage === COPY_STAGE_OPEN_DST && (error as BusinessError).code === 13900001) {
        throw new Error('FOLDER_WRITE_BLOCKED');
      }
      throw error as Error;
    }
  }

  async copyStreamResumable(params: ResumableStreamCopyParams): Promise<number> {
    await this.ready;
    this.check();
    let currentBytes: number = params.otherFilesBytes + params.initialFileBytes;
    let fileWrittenBytes: number = params.initialFileBytes;
    let lastFlushBytes: number = params.initialFileBytes;
    let lastSeqReportMs: number = 0;
    this.stage = COPY_STAGE_OPEN_DST;
    let output: fs.File;
    try {
      output = await fs.open(params.partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
    } catch (error) {
      const stopped: Error | undefined = this.mapStopError(error as Object);
      if (stopped !== undefined) throw stopped;
      recordCopyFailure(this.stage, error as Object);
      if ((error as BusinessError).code === 13900001) {
        throw new Error('FOLDER_WRITE_BLOCKED');
      }
      throw error as Error;
    }
    const isParallelHttp: boolean = params.expectedSize !== undefined && params.expectedSize >= HTTP_PARALLEL_MIN_BYTES;
    let existingSize: number = 0;
    try {
      const stat: fs.Stat = await fs.stat(params.partPath);
      if (Number.isFinite(stat.size) && stat.size > 0) {
        existingSize = Math.floor(stat.size);
      }
    } catch (_) {
      existingSize = 0;
    }
    if (!isParallelHttp && existingSize > 0) {
      await fs.truncate(output.fd, 0).catch((): void => {});
      existingSize = 0;
      currentBytes = params.otherFilesBytes;
    } else if (params.expectedSize !== undefined && params.expectedSize > 0 && existingSize > params.expectedSize) {
      await fs.truncate(output.fd, 0).catch((): void => {});
      existingSize = 0;
      currentBytes = params.otherFilesBytes;
    }
    let effectiveCompletedChunks: ReadonlySet<number> = params.completedChunks;
    if (isParallelHttp && effectiveCompletedChunks.size > 0 && existingSize === 0) {
      effectiveCompletedChunks = new Set<number>();
      currentBytes = params.otherFilesBytes;
      params.onRangeFallbackReset?.();
    }
    let shouldClose: boolean = true;
    try {
      this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
      this.stage = COPY_STAGE_READ;
      const streamed: number = await params.download(
        output.fd,
        (deltaBytes: number): void => {
          currentBytes += deltaBytes;
          this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
        },
        (): boolean => this.isStopped(),
        params.expectedSize,
        effectiveCompletedChunks,
        isParallelHttp ? params.onChunkCompleted : undefined,
        isParallelHttp ? (): void => {
          currentBytes = params.otherFilesBytes;
          params.onRangeFallbackReset?.();
          this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
        } : undefined
      );
      if (params.expectedSize !== undefined && params.expectedSize > 0 && streamed !== params.expectedSize) {
        throw new Error('NETWORK_COPY_RANGE');
      }
      if (streamed >= 0) {
        currentBytes = params.otherFilesBytes + streamed;
        this.report({ name: params.displayName, index: params.index, count: params.count, bytes: currentBytes, total: params.total });
      }
      await fs.close(output);
      shouldClose = false;
      this.check();
      if (await fs.access(params.targetPath)) {
        throw new Error('MEDIA_SERVER_FILE_EXISTS');
      }
      this.stage = COPY_STAGE_RENAME;
      await fs.rename(params.partPath, params.targetPath);
      return currentBytes;
    } catch (error) {
      if (shouldClose) {
        await fs.close(output).catch((): void => {});
      }
      const stopped: Error | undefined = this.mapStopError(error as Object);
      if (stopped !== undefined) {
        if (stopped.message === 'NETWORK_COPY_CANCELLED') {
          await fs.unlink(params.partPath).catch((): void => {});
        }
        throw stopped;
      }
      const message: string = error instanceof Error ? error.message : '';
      if (message !== 'MEDIA_SERVER_FILE_EXISTS') {
        recordCopyFailure(this.stage, error as Object);
      }
      if (this.stage === COPY_STAGE_OPEN_DST && (error as BusinessError).code === 13900001) {
        throw new Error('FOLDER_WRITE_BLOCKED');
      }
      throw error as Error;
    }
  }

  async run(source: ReadOnlyNetworkSource, session: ReadOnlyNetworkSession, path: string, name: string,
    isDirectory: boolean, destination: string): Promise<void> {
    await this.ready;
    this.check();
    this.temporaries = [];
    this.directories = [];
    try {
      await this.execute(source, session, path, name, isDirectory, destination);
    } catch (error) {
      await cleanupCopyJob(this.temporaries, this.directories,
        (p: string): Promise<boolean> => fs.access(p), (p: string): Promise<void> => fs.unlink(p),
        (p: string): Promise<string[]> => fs.listFile(p), (p: string): Promise<void> => fs.rmdir(p));
      if ((error as Error).message !== 'NETWORK_COPY_CANCELLED') recordCopyFailure(this.stage, error as Object);
      if (this.stage === COPY_STAGE_OPEN_DST && (error as BusinessError).code === 13900001) {
        throw new Error('FOLDER_WRITE_BLOCKED');
      }
      throw error as Error;
    }
  }

  async runFiles(source: ReadOnlyNetworkSource, session: ReadOnlyNetworkSession,
    items: ReadonlyArray<NetworkCopyItem>, destination: string): Promise<void> {
    await this.ready;
    this.check();
    this.temporaries = [];
    this.directories = [];
    try {
      await this.executeFiles(source, session, items, destination);
    } catch (error) {
      await cleanupCopyJob(this.temporaries, this.directories,
        (p: string): Promise<boolean> => fs.access(p), (p: string): Promise<void> => fs.unlink(p),
        (p: string): Promise<string[]> => fs.listFile(p), (p: string): Promise<void> => fs.rmdir(p));
      if ((error as Error).message !== 'NETWORK_COPY_CANCELLED') recordCopyFailure(this.stage, error as Object);
      if (this.stage === COPY_STAGE_OPEN_DST && (error as BusinessError).code === 13900001) {
        throw new Error('FOLDER_WRITE_BLOCKED');
      }
      throw error as Error;
    }
  }

  private async resolveUniqueTarget(destination: string, name: string, isDirectory: boolean): Promise<string> {
    let target: string = destination + '/' + name;
    const dot: number = isDirectory ? -1 : name.lastIndexOf('.');
    const stem: string = dot > 0 ? name.slice(0, dot) : name;
    const extension: string = dot > 0 ? name.slice(dot) : '';
    for (let suffix: number = 1; await fs.access(target); suffix++) {
      target = destination + '/' + stem + ' (' + suffix + ')' + extension;
    }
    return target;
  }

  private async copySingleFile(
    source: ReadOnlyNetworkSource,
    session: ReadOnlyNetworkSession,
    remotePath: string,
    displayName: string,
    target: string,
    expectedSize: number | undefined,
    index: number,
    count: number,
    startBytes: number,
    total: number
  ): Promise<number> {
    let bytes: number = startBytes;
    const temporary: string = target.slice(0, target.lastIndexOf('/') + 1) + '.' +
      util.generateRandomUUID().replace(/-/g, '').slice(0, 8) + '.xplayer.part';
    this.temporaries.push(temporary);
    this.stage = COPY_STAGE_OPEN_DST;
    const output: fs.File = await fs.open(temporary, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
    try {
      this.report({ name: displayName, index, count, bytes, total });
      let streamed: number | undefined;
      if (source.downloadToFd !== undefined) {
        this.stage = COPY_STAGE_READ;
        const baseBytes: number = bytes;
        try {
          streamed = await source.downloadToFd(session, remotePath, output.fd, {
            onProgress: (deltaBytes: number): void => {
              bytes += deltaBytes;
              this.report({ name: displayName, index, count, bytes, total });
            },
            isCancelled: (): boolean => this.cancelled,
            expectedSize
          });
        } catch (error) {
          if (this.cancelled || (error instanceof Error && error.message === 'NETWORK_CANCELLED')) {
            throw new Error('NETWORK_COPY_CANCELLED');
          }
          throw error as Error;
        }
        if (streamed !== undefined) {
          if (streamed < 0 || (expectedSize !== undefined && streamed !== expectedSize)) {
            throw new Error('NETWORK_COPY_RANGE');
          }
          bytes = baseBytes + streamed;
          this.report({ name: displayName, index, count, bytes, total });
        }
      }
      if (streamed === undefined) {
        this.stage = COPY_STAGE_OPEN_SRC;
        const file = await source.open(session, remotePath);
        try {
          const chunkSize: number = 1024 * 1024;
          let nextOffset: number = 0;
          let pendingRead: Promise<ArrayBuffer> | undefined;
          let pendingLength: number = 0;
          if (file.size > 0) {
            pendingLength = Math.min(chunkSize, file.size);
            this.stage = COPY_STAGE_READ;
            pendingRead = source.readAt(file, { offset: 0, length: pendingLength });
            nextOffset = pendingLength;
          }
          while (pendingRead !== undefined) {
            if (this.cancelled) {
              await pendingRead.catch((): void => {});
              throw new Error('NETWORK_COPY_CANCELLED');
            }
            this.stage = COPY_STAGE_READ;
            const length: number = pendingLength;
            const buffer: ArrayBuffer = await pendingRead;
            if (buffer.byteLength !== length) throw new Error('NETWORK_COPY_RANGE');
            if (nextOffset < file.size && !this.cancelled) {
              pendingLength = Math.min(chunkSize, file.size - nextOffset);
              pendingRead = source.readAt(file, { offset: nextOffset, length: pendingLength });
              nextOffset += pendingLength;
            } else {
              pendingRead = undefined;
              pendingLength = 0;
            }
            try {
              for (let written: number = 0; written < length;) {
                this.stage = COPY_STAGE_WRITE;
                const slice: ArrayBuffer = written === 0 ? buffer : buffer.slice(written);
                const n: number = await fs.write(output.fd, slice);
                if (n <= 0) throw new Error('NETWORK_COPY_WRITE');
                written += n;
              }
            } catch (writeError) {
              if (pendingRead !== undefined) {
                await pendingRead.catch((): void => {});
              }
              throw writeError as Error;
            }
            bytes += length;
            this.report({ name: displayName, index, count, bytes, total });
          }
        } finally {
          await source.close(file);
        }
      }
    } finally {
      await fs.close(output);
    }
    this.check();
    this.stage = COPY_STAGE_RENAME;
    await fs.rename(temporary, target);
    this.temporaries.pop();
    return bytes;
  }

  private async executeFiles(source: ReadOnlyNetworkSource, session: ReadOnlyNetworkSession,
    items: ReadonlyArray<NetworkCopyItem>, destination: string): Promise<void> {
    this.stage = COPY_STAGE_PLAN;
    if (items.length === 0) return;
    for (const item of items) {
      if (!item.name || item.name === '.' || item.name === '..' || /[/\\\x00]/.test(item.name)) {
        throw new Error('NETWORK_COPY_INVALID');
      }
    }
    this.stage = COPY_STAGE_STAT;
    const fileSizes: Map<string, number> = new Map<string, number>();
    let total: number = 0;
    for (const item of items) {
      this.check();
      const size: number | undefined = item.size ?? (await source.stat(session, item.path)).size;
      if (size !== undefined) fileSizes.set(item.path, size);
      total += size ?? 0;
    }
    let bytes: number = 0;
    for (let i: number = 0; i < items.length; i++) {
      this.check();
      const item: NetworkCopyItem = items[i];
      const target: string = await this.resolveUniqueTarget(destination, item.name, false);
      bytes = await this.copySingleFile(
        source, session, item.path, item.name, target, fileSizes.get(item.path), i + 1, items.length, bytes, total
      );
    }
  }

  private async execute(source: ReadOnlyNetworkSource, session: ReadOnlyNetworkSession, path: string, name: string,
    isDirectory: boolean, destination: string): Promise<void> {
    this.stage = COPY_STAGE_PLAN;
    if (!name || name === '.' || name === '..' || /[/\\\x00]/.test(name)) throw new Error('NETWORK_COPY_INVALID');
    const plan: Array<ReadOnlyNetworkEntry> = Array.from(await networkDeletePlan(source, session, path, isDirectory)).reverse();
    this.check();
    let root: string = destination + '/' + name;
    const dot: number = isDirectory ? -1 : name.lastIndexOf('.');
    const stem: string = dot > 0 ? name.slice(0, dot) : name;
    const extension: string = dot > 0 ? name.slice(dot) : '';
    for (let suffix: number = 1; await fs.access(root); suffix++) {
      root = destination + '/' + stem + ' (' + suffix + ')' + extension;
    }
    this.stage = COPY_STAGE_STAT;
    const files: Array<ReadOnlyNetworkEntry> = plan.filter((item: ReadOnlyNetworkEntry): boolean => !item.isDirectory);
    const fileSizes: Map<string, number> = new Map<string, number>();
    let total: number = 0;
    for (const item of files) {
      this.check();
      const size: number | undefined = item.size ?? (await source.stat(session, item.path)).size;
      if (size !== undefined) fileSizes.set(item.path, size);
      total += size ?? 0;
    }
    let index: number = 0;
    let bytes: number = 0;
    for (const item of plan) {
      this.check();
      const target: string = root + decodeURIComponent(item.path.slice(path.length));
      if (item.isDirectory) {
        this.stage = COPY_STAGE_OPEN_DST;
        await fs.mkdir(target);
        this.directories.push(target);
        continue;
      }
      // Short same-directory name: stays under the 255-byte limit and renames atomically.
      const temporary: string = target.slice(0, target.lastIndexOf('/') + 1) + '.' +
        util.generateRandomUUID().replace(/-/g, '').slice(0, 8) + '.xplayer.part';
      this.temporaries.push(temporary);
      this.stage = COPY_STAGE_OPEN_DST;
      const output: fs.File = await fs.open(temporary, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      try {
        index++;
        const displayName: string = item.name || name;
        const expectedSize: number | undefined = fileSizes.get(item.path);
        this.report({ name: displayName, index, count: files.length, bytes, total });
        let streamed: number | undefined;
        if (source.downloadToFd !== undefined) {
          this.stage = COPY_STAGE_READ;
          const baseBytes: number = bytes;
          try {
            streamed = await source.downloadToFd(session, item.path, output.fd, {
              onProgress: (deltaBytes: number): void => {
                bytes += deltaBytes;
                this.report({ name: displayName, index, count: files.length, bytes, total });
              },
              isCancelled: (): boolean => this.cancelled,
              expectedSize
            });
          } catch (error) {
            if (this.cancelled || (error instanceof Error && error.message === 'NETWORK_CANCELLED')) {
              throw new Error('NETWORK_COPY_CANCELLED');
            }
            throw error as Error;
          }
          if (streamed !== undefined) {
            if (streamed < 0 || (expectedSize !== undefined && streamed !== expectedSize)) {
              throw new Error('NETWORK_COPY_RANGE');
            }
            bytes = baseBytes + streamed;
            this.report({ name: displayName, index, count: files.length, bytes, total });
          }
        }
        if (streamed === undefined) {
          this.stage = COPY_STAGE_OPEN_SRC;
          const file = await source.open(session, item.path);
          try {
            const chunkSize: number = 1024 * 1024;
            let nextOffset: number = 0;
            let pendingRead: Promise<ArrayBuffer> | undefined;
            let pendingLength: number = 0;
            if (file.size > 0) {
              pendingLength = Math.min(chunkSize, file.size);
              this.stage = COPY_STAGE_READ;
              pendingRead = source.readAt(file, { offset: 0, length: pendingLength });
              nextOffset = pendingLength;
            }
            while (pendingRead !== undefined) {
              if (this.cancelled) {
                await pendingRead.catch((): void => {});
                throw new Error('NETWORK_COPY_CANCELLED');
              }
              this.stage = COPY_STAGE_READ;
              const length: number = pendingLength;
              const buffer: ArrayBuffer = await pendingRead;
              if (buffer.byteLength !== length) throw new Error('NETWORK_COPY_RANGE');
              if (nextOffset < file.size && !this.cancelled) {
                pendingLength = Math.min(chunkSize, file.size - nextOffset);
                pendingRead = source.readAt(file, { offset: nextOffset, length: pendingLength });
                nextOffset += pendingLength;
              } else {
                pendingRead = undefined;
                pendingLength = 0;
              }
              try {
                for (let written: number = 0; written < length;) {
                  this.stage = COPY_STAGE_WRITE;
                  const slice: ArrayBuffer = written === 0 ? buffer : buffer.slice(written);
                  const n: number = await fs.write(output.fd, slice);
                  if (n <= 0) throw new Error('NETWORK_COPY_WRITE');
                  written += n;
                }
              } catch (writeError) {
                if (pendingRead !== undefined) {
                  await pendingRead.catch((): void => {});
                }
                throw writeError as Error;
              }
              bytes += length;
              this.report({ name: displayName, index, count: files.length, bytes, total });
            }
          } finally {
            await source.close(file);
          }
        }
      } finally {
        await fs.close(output);
      }
      this.check();
      this.stage = COPY_STAGE_RENAME;
      await fs.rename(temporary, target);
      this.temporaries.pop();
    }
  }
}
