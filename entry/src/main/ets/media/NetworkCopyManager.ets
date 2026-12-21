import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { cleanupCopyJob } from './CopyCleanup';
import { CopyNotifier } from './CopyNotifier';
import { formatEta, RateMeter } from './CopyRate';
import { CopyTransferView, EMPTY_COPY_TRANSFER } from './TransferCenterModel';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { setTransferKeepScreenOn } from '../player/WindowSystemControls';
import { networkDeletePlan, ReadOnlyNetworkEntry, ReadOnlyNetworkError, ReadOnlyNetworkSession, ReadOnlyNetworkSource } from './ReadOnlyNetworkSource';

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
  private static transfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  private cancelled: boolean = false;
  private ready: Promise<boolean> = Promise.resolve(true);
  private stage: number = COPY_STAGE_PLAN;
  // Paths this job created (never pattern-matched): unfinished .part files and directories.
  private temporaries: string[] = [];
  private directories: string[] = [];
  private readonly report: (progress: NetworkCopyProgress) => void;

  constructor(report: (progress: NetworkCopyProgress) => void) { this.report = report; }
  cancel(): void { this.cancelled = true; }
  isCancelled(): boolean { return this.cancelled; }
  reportProgress(progress: NetworkCopyProgress): void { this.report(progress); }
  async awaitReady(): Promise<void> {
    await this.ready;
    this.check();
  }

  static hasActive(): boolean { return NetworkCopyManager.active !== undefined; }

  static cancelActive(): void {
    if (NetworkCopyManager.active === undefined) return;
    NetworkCopyManager.active.cancel();
    const t: CopyTransferView = NetworkCopyManager.transfer;
    NetworkCopyManager.publish({ active: t.active, name: t.name, index: t.index, count: t.count, bytes: t.bytes, total: t.total, rateText: t.rateText, etaText: t.etaText, cancelling: true });
  }

  private static publish(transfer: CopyTransferView): void {
    NetworkCopyManager.transfer = transfer;
    AppStorage.setOrCreate('networkCopyTransfer', transfer);
  }

  static async runTracked(context: common.UIAbilityContext, name: string,
    execute: (task: NetworkCopyManager) => Promise<void>): Promise<void> {
    if (NetworkCopyManager.hasActive()) throw new Error('NETWORK_COPY_BUSY');
    if (NetworkCopyManager.notifier === undefined) {
      NetworkCopyManager.notifier = new CopyNotifier(context, () => NetworkCopyManager.cancelActive());
    }
    const notifier: CopyNotifier = NetworkCopyManager.notifier;
    const rate: RateMeter = new RateMeter();
    let lastUpdate: number = 0;
    const task: NetworkCopyManager = new NetworkCopyManager((progress: NetworkCopyProgress): void => {
      const now: number = Date.now();
      if (now - lastUpdate >= 500 || progress.index !== NetworkCopyManager.transfer.index) {
        lastUpdate = now;
        const rateText: string = rate.push(now, progress.bytes);
        const etaText: string = progress.total > progress.bytes ? formatEta(progress.total - progress.bytes, rate.lastBps()) : '';
        NetworkCopyManager.publish({ active: true, name: progress.name, index: progress.index, count: progress.count,
          bytes: progress.bytes, total: progress.total, rateText, etaText, cancelling: task.cancelled });
      }
      notifier.update(progress);
    });
    NetworkCopyManager.active = task;
    NetworkCopyManager.publish({ active: true, name, index: 0, count: 0, bytes: 0, total: 0, rateText: '', etaText: '', cancelling: false });
    setTransferKeepScreenOn(true);
    task.ready = notifier.start(name).then((): Promise<boolean> => notifier.keepAlive());
    let result: string = '复制未完成';
    try {
      // Acquire the independent server session before a notification prompt can change the browse location.
      await execute(task);
      result = '复制完成';
    } catch (error) {
      if ((error as Error).message === 'NETWORK_COPY_CANCELLED') result = '已取消';
      throw error as Error;
    } finally {
      setTransferKeepScreenOn(false);
      await task.ready;
      await notifier.finish(result);
      NetworkCopyManager.active = undefined;
      NetworkCopyManager.publish(EMPTY_COPY_TRANSFER);
    }
  }

  private check(): void {
    if (this.cancelled) throw new Error('NETWORK_COPY_CANCELLED');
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
