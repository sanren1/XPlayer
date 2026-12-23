import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import torrentNapi from 'libxplayer_torrent.so';
import type { AddTorrentOptions, TorrentFileInfo, TorrentMetadata, TorrentStatus } from 'libxplayer_torrent.so';
import { BtProgressStore } from '../data/BtProgressStore';
import type { AppPreferences, PreferencesPatch } from '../data/PreferencesModel';
import { BtDownloadManager, cleanBtDownloadCache } from './BtDownloadManager';
import { TrackerListService } from './TrackerListService';
import { FALLBACK_TRACKERS } from './TrackerListModel';
import { LoopbackBtRangeProxy } from './LoopbackBtRangeProxy';
import {
  BT_STREAM_CACHE_LIMIT_BYTES, BtCacheDirectory, findMatchingSubtitleFiles, planBtCacheEviction, sanitizeTorrentFileName
} from './BtStreamModel';

const MIB: number = 1024 * 1024;
const BUFFER_TIMEOUT_MS: number = 60_000;
const TRACKER_FETCH_TIMEOUT_MS: number = 3_500;
const TAIL_TIMEOUT_MS: number = 12_000;
const SUBTITLE_TIMEOUT_MS: number = 8_000;

function withTimeout<T>(promise: Promise<T>, timeoutMs: number, fallback: () => T): Promise<T> {
  return new Promise<T>((resolve: (value: T) => void): void => {
    let settled: boolean = false;
    const timer: number = setTimeout((): void => {
      if (!settled) {
        settled = true;
        resolve(fallback());
      }
    }, timeoutMs);
    promise.then(
      (value: T): void => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          resolve(value);
        }
      },
      (): void => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          resolve(fallback());
        }
      }
    );
  });
}
export { formatBtErrorMessage } from './BtStreamModel';
const activeStreams: Map<string, BtStreamSession> = new Map();
let cacheMaintenance: Promise<void> = Promise.resolve();

export function applyBtNetworkPreferences(context: common.UIAbilityContext | undefined, settings: AppPreferences,
  patch?: PreferencesPatch): void {
  if (context === undefined) return;
  if (patch !== undefined && patch.btMaxConcurrentDownloads === undefined && patch.btUploadLimitKbps === undefined &&
    patch.btDownloadLimitKbps === undefined && patch.btEnableDht === undefined && patch.btEnableLsd === undefined &&
    patch.btUseSystemProxy === undefined) return;
  const uploadLimitBytes: number = (settings.btUploadLimitKbps ?? 512) * 1024;
  const downloadLimitBytes: number = (settings.btDownloadLimitKbps ?? 0) * 1024;
  const enableDht: boolean = settings.btEnableDht ?? true;
  const enableLsd: boolean = settings.btEnableLsd ?? true;
  torrentNapi.updateSettings({ uploadLimitBytes, downloadLimitBytes, enableDht, enableLsd,
    allowSystemProxy: settings.btUseSystemProxy ?? false });
  BtDownloadManager.get(context).setConcurrency(settings.btMaxConcurrentDownloads ?? 2);
}

export interface BtSourceInput {
  readonly magnet?: string;
  readonly torrentBytes?: ArrayBuffer;
}

export interface BtStreamPlayback {
  readonly streamUrl: string;
  readonly title: string;
  readonly subtitleFiles: Array<string>;
  readonly resumePositionMs: number;
  readonly stop: (positionMs?: number, durationMs?: number) => Promise<void>;
}

let playerPlayback: BtStreamPlayback | undefined;
let playerPositionMs: number | undefined;
let playerDurationMs: number | undefined;
let pendingPlayerStop: Promise<void> = Promise.resolve();

export function setBtPlayerPlayback(playback: BtStreamPlayback): void {
  playerPlayback = playback;
  playerPositionMs = undefined;
  playerDurationMs = undefined;
}

export function btPlayerPlayback(uri: string): BtStreamPlayback | undefined {
  return playerPlayback?.streamUrl === uri ? playerPlayback : undefined;
}

export function noteBtPlayerPosition(uri: string, positionMs: number, durationMs?: number): void {
  if (btPlayerPlayback(uri) === undefined || !Number.isFinite(positionMs) || positionMs < 0) return;
  playerPositionMs = positionMs;
  if (durationMs !== undefined && Number.isFinite(durationMs) && durationMs > 0) playerDurationMs = durationMs;
}

export function stopBtPlayerPlayback(uri: string = playerPlayback?.streamUrl ?? '', positionMs?: number): Promise<void> {
  const playback: BtStreamPlayback | undefined = btPlayerPlayback(uri);
  if (playback === undefined) return pendingPlayerStop;
  const position: number | undefined = positionMs ?? playerPositionMs;
  playerPlayback = undefined;
  playerPositionMs = undefined;
  pendingPlayerStop = playback.stop(position, playerDurationMs);
  return pendingPlayerStop;
}

async function cacheEntries(cacheDir: string): Promise<Array<BtCacheDirectory>> {
  const root: string = cacheDir + '/bt-stream';
  if (!(await fs.access(root))) return [];
  const entries: Array<BtCacheDirectory> = [];
  for (const name of await fs.listFile(root)) {
    if (!/^(?:[0-9a-f]{40}|[0-9a-f]{64})$/.test(name)) continue;
    const path: string = root + '/' + name;
    const stat: fs.Stat | undefined = await fs.lstat(path).catch((): undefined => undefined);
    if (stat === undefined || !stat.isDirectory() || stat.isSymbolicLink()) continue;
    let sizeBytes: number = 0;
    for (const child of await fs.listFile(path, { recursion: true }).catch((): Array<string> => [])) {
      sizeBytes += torrentNapi.allocatedFileSize(child.startsWith('/') ? path + child : path + '/' + child);
    }
    entries.push({ name, sizeBytes, accessMs: stat.mtime * 1000 });
  }
  return entries;
}

export async function btStreamCacheBytes(cacheDir: string): Promise<number> {
  return (await cacheEntries(cacheDir)).reduce((total: number, entry: BtCacheDirectory): number => total + entry.sizeBytes, 0);
}

export function trimBtStreamCache(cacheDir: string, limitBytes: number = BT_STREAM_CACHE_LIMIT_BYTES): Promise<void> {
  const next: Promise<void> = cacheMaintenance.then(async (): Promise<void> => {
    const entries: Array<BtCacheDirectory> = await cacheEntries(cacheDir);
    const evict: Array<string> = limitBytes === 0 ? entries.map((dir: BtCacheDirectory): string => dir.name)
      : planBtCacheEviction(entries, limitBytes, Array.from(activeStreams.keys()));
    for (const name of evict) {
      if (!activeStreams.has(name)) await fs.rmdir(cacheDir + '/bt-stream/' + name);
    }
  });
  cacheMaintenance = next.catch((): void => {});
  return next;
}

export class BtStreamSession {
  private readonly context: common.UIAbilityContext;
  private readonly progressStore: BtProgressStore;
  private readonly cacheLimitBytes: number;
  private readonly downloadPickerRoot: string;
  private readonly proxy: LoopbackBtRangeProxy = new LoopbackBtRangeProxy();
  private taskId: string = '';
  private metadata: TorrentMetadata | undefined;
  private closed: boolean = false;

  constructor(context: common.UIAbilityContext, cacheLimitBytes: number = BT_STREAM_CACHE_LIMIT_BYTES,
    downloadPicker: boolean = false) {
    this.context = context;
    this.progressStore = new BtProgressStore(context);
    this.cacheLimitBytes = cacheLimitBytes;
    this.downloadPickerRoot = downloadPicker ? context.cacheDir + '/bt-download/' + util.generateRandomUUID() : '';
  }

  status(): TorrentStatus | undefined {
    return this.taskId.length === 0 ? undefined : torrentNapi.getStatus(this.taskId);
  }

  async prepare(source: BtSourceInput, trackerUrl: string): Promise<TorrentMetadata> {
    try {
      const trackers: Array<string> = await withTimeout<Array<string>>(
        TrackerListService.forCache(this.context.cacheDir).getTrackers(trackerUrl),
        TRACKER_FETCH_TIMEOUT_MS,
        (): Array<string> => Array.from(FALLBACK_TRACKERS)
      );
      if (this.downloadPickerRoot.length > 0) await cleanBtDownloadCache(this.context.cacheDir);
      else await cacheMaintenance;
      this.checkOpen();
      const root: string = this.downloadPickerRoot || this.context.cacheDir + '/bt-stream';
      torrentNapi.initSession(this.context.cacheDir);
      const options: AddTorrentOptions = {
        magnet: source.magnet, torrentBytes: source.torrentBytes, saveDir: root, trackers, sequential: true
      };
      this.taskId = torrentNapi.addSource(options);
      if (this.downloadPickerRoot.length === 0) activeStreams.set(this.taskId, this);
      const metadata: TorrentMetadata = await torrentNapi.getMetadata(this.taskId, BUFFER_TIMEOUT_MS);
      this.checkOpen();
      this.metadata = metadata;
      return metadata;
    } catch (error) {
      await this.stop();
      throw error as Error;
    }
  }

  async start(fileIndex: number, remember: boolean, prebufferMb: number = 2): Promise<BtStreamPlayback> {
    try {
      this.checkOpen();
      const metadata: TorrentMetadata | undefined = this.metadata;
      const file: TorrentFileInfo | undefined = metadata?.files.find((item: TorrentFileInfo): boolean => item.index === fileIndex);
      if (metadata === undefined || file === undefined || !file.isVideo || file.size <= 0) throw new Error('BT_INVALID_FILE');
      const subtitles: Array<TorrentFileInfo> = findMatchingSubtitleFiles(metadata.files, fileIndex)
        .filter((item: TorrentFileInfo): boolean => item.size > 0 && item.size <= 8 * MIB);
      const selected: Array<number> = [fileIndex, ...subtitles.map((item: TorrentFileInfo): number => item.index)];
      torrentNapi.selectFiles(this.taskId, selected, true);
      const headBytes: number = Math.min(file.size, prebufferMb * MIB);
      const tailBytes: number = Math.min(file.size - headBytes, 512 * 1024);
      torrentNapi.prioritizeRange(this.taskId, fileIndex, 0, headBytes);
      const headPromise: Promise<ArrayBuffer> =
        torrentNapi.readFileRange(this.taskId, fileIndex, 0, headBytes, BUFFER_TIMEOUT_MS);
      const tailPromise: Promise<void> = tailBytes > 0 ? ((): Promise<void> => {
        torrentNapi.prioritizeRange(this.taskId, fileIndex, file.size - tailBytes, tailBytes);
        return torrentNapi.readFileRange(this.taskId, fileIndex, file.size - tailBytes, tailBytes, TAIL_TIMEOUT_MS)
          .then((): void => {}, (): void => {});
      })() : Promise.resolve();
      const subtitlePromise: Promise<Array<string>> = subtitles.length > 0
        ? Promise.all(subtitles.map((subtitle: TorrentFileInfo): Promise<string> =>
          torrentNapi.readFileRange(this.taskId, subtitle.index, 0, subtitle.size, SUBTITLE_TIMEOUT_MS)
            .then(
              (): string => this.context.cacheDir + '/bt-stream/' + this.taskId + '/' + subtitle.path,
              (): string => ''
            )
        )).then((paths: Array<string>): Array<string> => paths.filter((p: string): boolean => p.length > 0))
        : Promise.resolve([]);
      await Promise.all([headPromise, tailPromise]);
      this.checkOpen();
      const subtitleFiles: Array<string> = await subtitlePromise;
      this.checkOpen();
      const resumePositionMs: number = remember ? await this.progressStore.read(metadata.infoHash, fileIndex).catch((): number => 0) : 0;
      this.checkOpen();
      const streamUrl: string = await this.proxy.start(this.taskId, fileIndex, file.size);
      this.checkOpen();
      const title: string = sanitizeTorrentFileName(file.path);
      const playback: BtStreamPlayback = {
        streamUrl, title, subtitleFiles, resumePositionMs,
        stop: async (positionMs?: number, durationMs?: number): Promise<void> => {
          if (!this.closed && remember && positionMs !== undefined) {
            await this.progressStore.write({ infoHash: metadata.infoHash, fileIndex, title, positionMs,
              durationMs: durationMs ?? 0, updatedAtMs: Date.now() }).catch((): void => {});
          }
          await this.stop();
        }
      };
      return playback;
    } catch (error) {
      await this.stop();
      throw error as Error;
    }
  }

  async stop(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    const taskId: string = this.taskId;
    if (this.downloadPickerRoot.length > 0) {
      if (taskId.length > 0) {
        torrentNapi.removeTask(taskId, true);
        await fs.rmdir(this.downloadPickerRoot).catch((): void => {});
      }
      return;
    }
    if (taskId.length > 0) torrentNapi.removeTask(taskId, false);
    await this.proxy.close();
    if (taskId.length === 0) return;
    if (activeStreams.get(taskId) === this) activeStreams.delete(taskId);
    const dir: string = this.context.cacheDir + '/bt-stream/' + taskId;
    try {
      if (await fs.access(dir)) fs.utimes(dir, Date.now());
      await trimBtStreamCache(this.context.cacheDir, this.cacheLimitBytes);
    } catch (_) {
      // Disk maintenance can run again from settings or on the next stop.
    }
  }

  private checkOpen(): void {
    if (this.closed) throw new Error('BT_CANCELLED');
  }
}
