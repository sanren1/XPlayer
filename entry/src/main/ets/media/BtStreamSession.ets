import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import torrentNapi from 'libxplayer_torrent.so';
import type { AddTorrentOptions, TorrentFileInfo, TorrentMetadata, TorrentStatus } from 'libxplayer_torrent.so';
import { BtProgressStore } from '../data/BtProgressStore';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import type { BtProgressEntry } from '../data/UnifiedContinueModel';
import { AppPreferences, DEFAULT_BT_LISTEN_PORT, PreferencesPatch, normalizeBtListenPort } from '../data/PreferencesModel';
import { BtDownloadManager, cleanBtDownloadCache } from './BtDownloadManager';
import { TrackerListService } from './TrackerListService';
import { FALLBACK_TRACKERS } from './TrackerListModel';
import { LoopbackBtRangeProxy } from './LoopbackBtRangeProxy';
import {
  BT_STREAM_CACHE_LIMIT_BYTES, BtCacheDirectory, findMatchingSubtitleFiles, planBtCacheEviction, sanitizeTorrentFileName
} from './BtStreamModel';

const MIB: number = 1024 * 1024;
const BUFFER_TIMEOUT_MS: number = 60_000;
const TRACKER_FETCH_TIMEOUT_MS: number = 5_000;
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
export interface ActiveBtStreamAdapter {
  status(): TorrentStatus | undefined;
  statusAsync?(): Promise<TorrentStatus | undefined>;
  bufferProgress(positionMs: number, durationMs: number): BtBufferProgressSnapshot | undefined;
  bufferProgressAsync?(positionMs: number, durationMs: number): Promise<BtBufferProgressSnapshot | undefined>;
}

const activeStreams: Map<string, BtStreamSession> = new Map();
const externalActiveStreams: Map<string, ActiveBtStreamAdapter> = new Map();

export function registerExternalBtStream(key: string, adapter: ActiveBtStreamAdapter): void {
  externalActiveStreams.delete(key);
  externalActiveStreams.set(key, adapter);
}

export function unregisterExternalBtStream(key: string): void {
  externalActiveStreams.delete(key);
}
let cacheMaintenance: Promise<void> = Promise.resolve();
let configuredListenPort: number = DEFAULT_BT_LISTEN_PORT;

export function currentBtListenPort(): number {
  return configuredListenPort;
}

export function applyBtNetworkPreferences(context: common.UIAbilityContext | undefined, settings: AppPreferences,
  patch?: PreferencesPatch): void {
  if (context === undefined) return;
  if (patch !== undefined && patch.btMaxConcurrentDownloads === undefined && patch.btUploadLimitKbps === undefined &&
    patch.btDownloadLimitKbps === undefined && patch.btEnableDht === undefined && patch.btEnableLsd === undefined &&
    patch.btUseSystemProxy === undefined && patch.btListenPort === undefined) return;
  const uploadLimitBytes: number = (settings.btUploadLimitKbps ?? 512) * 1024;
  const downloadLimitBytes: number = (settings.btDownloadLimitKbps ?? 0) * 1024;
  const enableDht: boolean = settings.btEnableDht ?? true;
  const enableLsd: boolean = settings.btEnableLsd ?? true;
  configuredListenPort = normalizeBtListenPort(settings.btListenPort);
  torrentNapi.updateSettings({ uploadLimitBytes, downloadLimitBytes, enableDht, enableLsd,
    allowSystemProxy: settings.btUseSystemProxy ?? false, listenPort: configuredListenPort });
  BtDownloadManager.get(context).setConcurrency(settings.btMaxConcurrentDownloads ?? 2);
}

export interface BtSourceInput {
  readonly magnet?: string;
  readonly torrentBytes?: ArrayBuffer;
}

export interface BtResumePrebufferHint {
  readonly positionMs: number;
  readonly durationMs: number;
}

export interface BtStreamPlayback {
  readonly streamUrl: string;
  readonly title: string;
  readonly subtitleFiles: Array<string>;
  readonly resumePositionMs: number;
  readonly refreshPeers?: () => void;
  readonly reconnect?: (positionMs?: number, durationMs?: number) => Promise<void>;
  readonly stop: (positionMs?: number, durationMs?: number) => Promise<void>;
}

export interface BtBufferProgressSnapshot {
  readonly bufferedMs: number;
  readonly contiguousAheadBytes: number;
  readonly downloadRate: number;
  readonly numPeers: number;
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
      sizeBytes += await torrentNapi.allocatedFileSizeAsync(child.startsWith('/') ? path + child : path + '/' + child);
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

function extractMagnetTrackers(magnet?: string): Array<string> {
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

export class BtStreamSession {
  private readonly context: common.UIAbilityContext;
  private readonly progressStore: BtProgressStore;
  private readonly cacheLimitBytes: number;
  private readonly downloadPickerRoot: string;
  private proxy: LoopbackBtRangeProxy = new LoopbackBtRangeProxy();
  private taskId: string = '';
  private metadata: TorrentMetadata | undefined;
  private sourceTrackers: Array<string> = [];
  private activeFileIndex: number = -1;
  private activeFileSize: number = 0;
  private resumeOffset: number = 0;
  private lastPrioritizeAheadMs: number = 0;
  private lastContiguousEnd: number = -1;
  private closed: boolean = false;

  static activeStatus(): TorrentStatus | undefined {
    for (const session of activeStreams.values()) {
      const st: TorrentStatus | undefined = session.status();
      if (st !== undefined) return st;
    }
    const externals: Array<ActiveBtStreamAdapter> = Array.from(externalActiveStreams.values());
    for (let i: number = externals.length - 1; i >= 0; i--) {
      const st: TorrentStatus | undefined = externals[i].status();
      if (st !== undefined) return st;
    }
    return undefined;
  }

  static async activeStatusAsync(): Promise<TorrentStatus | undefined> {
    for (const session of activeStreams.values()) {
      const st: TorrentStatus | undefined = await session.statusAsync();
      if (st !== undefined) return st;
    }
    const externals: Array<ActiveBtStreamAdapter> = Array.from(externalActiveStreams.values());
    for (let i: number = externals.length - 1; i >= 0; i--) {
      const ext: ActiveBtStreamAdapter = externals[i];
      const st: TorrentStatus | undefined = ext.statusAsync !== undefined
        ? await ext.statusAsync()
        : ext.status();
      if (st !== undefined) return st;
    }
    return undefined;
  }

  static activeBufferProgress(positionMs: number, durationMs: number): BtBufferProgressSnapshot | undefined {
    for (const session of activeStreams.values()) {
      if (session.closed || session.taskId.length === 0 || session.activeFileIndex < 0 || session.activeFileSize <= 0) {
        continue;
      }
      const st: TorrentStatus | undefined = session.status();
      const fileSize: number = session.activeFileSize;
      const safePositionMs: number = Number.isFinite(positionMs) && positionMs > 0 ? positionMs : 0;
      const safeDurationMs: number = Number.isFinite(durationMs) && durationMs > 0 ? durationMs : 0;
      let fromOffset: number = session.proxy.getLastReadOffset();
      if (fromOffset <= 0 && session.resumeOffset > 0) {
        fromOffset = session.resumeOffset;
      } else if (fromOffset <= 0 && safeDurationMs > 0 && safePositionMs > 0) {
        fromOffset = Math.floor((safePositionMs / safeDurationMs) * fileSize);
      }
      fromOffset = Math.min(fileSize - 1, Math.max(0, Math.floor(fromOffset)));
      const nowMs: number = Date.now();
      if (safeDurationMs <= 0) {
        if (nowMs - session.lastPrioritizeAheadMs >= 5000) {
          session.lastPrioritizeAheadMs = nowMs;
          try {
            torrentNapi.prioritizeAhead(session.taskId, session.activeFileIndex, fromOffset);
          } catch (_) {
            // Ignore transient native errors during periodic background readahead sampling.
          }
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
        contiguousEnd = torrentNapi.getContiguousEndOffset(session.taskId, session.activeFileIndex, fromOffset);
      } catch (_) {
        contiguousEnd = fromOffset;
      }
      const aheadBytes: number = Math.max(0, contiguousEnd - fromOffset);
      const bufferedMs: number = contiguousEnd >= fileSize
        ? safeDurationMs
        : Math.min(safeDurationMs, Math.max(safePositionMs, safePositionMs + Math.round((aheadBytes / fileSize) * safeDurationMs)));
      const targetAheadBytes: number = Math.min(96 * MIB, Math.max(32 * MIB, Math.floor(fileSize / 10)));
      if (contiguousEnd < fileSize && aheadBytes < targetAheadBytes &&
        nowMs - session.lastPrioritizeAheadMs >= 5000) {
        session.lastPrioritizeAheadMs = nowMs;
        session.lastContiguousEnd = contiguousEnd;
        try {
          torrentNapi.prioritizeAhead(session.taskId, session.activeFileIndex, fromOffset);
        } catch (_) {
          // Ignore transient native errors during periodic background readahead sampling.
        }
      }
      return {
        bufferedMs,
        contiguousAheadBytes: aheadBytes,
        downloadRate: st?.downloadRate ?? 0,
        numPeers: st?.numPeers ?? 0
      };
    }
    const externals: Array<ActiveBtStreamAdapter> = Array.from(externalActiveStreams.values());
    for (let i: number = externals.length - 1; i >= 0; i--) {
      const snap: BtBufferProgressSnapshot | undefined = externals[i].bufferProgress(positionMs, durationMs);
      if (snap !== undefined) return snap;
    }
    return undefined;
  }

  static async activeBufferProgressAsync(positionMs: number, durationMs: number): Promise<BtBufferProgressSnapshot | undefined> {
    for (const session of activeStreams.values()) {
      if (session.closed || session.taskId.length === 0 || session.activeFileIndex < 0 || session.activeFileSize <= 0) {
        continue;
      }
      const st: TorrentStatus | undefined = await session.statusAsync();
      if (session.closed || session.taskId.length === 0 || session.activeFileIndex < 0 || session.activeFileSize <= 0) {
        continue;
      }
      const fileSize: number = session.activeFileSize;
      const safePositionMs: number = Number.isFinite(positionMs) && positionMs > 0 ? positionMs : 0;
      const safeDurationMs: number = Number.isFinite(durationMs) && durationMs > 0 ? durationMs : 0;
      let fromOffset: number = session.proxy.getLastReadOffset();
      if (fromOffset <= 0 && session.resumeOffset > 0) {
        fromOffset = session.resumeOffset;
      } else if (fromOffset <= 0 && safeDurationMs > 0 && safePositionMs > 0) {
        fromOffset = Math.floor((safePositionMs / safeDurationMs) * fileSize);
      }
      fromOffset = Math.min(fileSize - 1, Math.max(0, Math.floor(fromOffset)));
      const nowMs: number = Date.now();
      if (safeDurationMs <= 0) {
        if (nowMs - session.lastPrioritizeAheadMs >= 5000) {
          session.lastPrioritizeAheadMs = nowMs;
          try {
            await torrentNapi.prioritizeAheadAsync(session.taskId, session.activeFileIndex, fromOffset);
          } catch (_) {
            // Ignore transient native errors during periodic background readahead sampling.
          }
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
        contiguousEnd = await torrentNapi.getContiguousEndOffsetAsync(session.taskId, session.activeFileIndex, fromOffset);
      } catch (_) {
        contiguousEnd = fromOffset;
      }
      const aheadBytes: number = Math.max(0, contiguousEnd - fromOffset);
      const bufferedMs: number = contiguousEnd >= fileSize
        ? safeDurationMs
        : Math.min(safeDurationMs, Math.max(safePositionMs, safePositionMs + Math.round((aheadBytes / fileSize) * safeDurationMs)));
      const targetAheadBytes: number = Math.min(96 * MIB, Math.max(32 * MIB, Math.floor(fileSize / 10)));
      if (contiguousEnd < fileSize && aheadBytes < targetAheadBytes &&
        nowMs - session.lastPrioritizeAheadMs >= 5000) {
        session.lastPrioritizeAheadMs = nowMs;
        session.lastContiguousEnd = contiguousEnd;
        try {
          await torrentNapi.prioritizeAheadAsync(session.taskId, session.activeFileIndex, fromOffset);
        } catch (_) {
          // Ignore transient native errors during periodic background readahead sampling.
        }
      }
      return {
        bufferedMs,
        contiguousAheadBytes: aheadBytes,
        downloadRate: st?.downloadRate ?? 0,
        numPeers: st?.numPeers ?? 0
      };
    }
    const externals: Array<ActiveBtStreamAdapter> = Array.from(externalActiveStreams.values());
    for (let i: number = externals.length - 1; i >= 0; i--) {
      const ext: ActiveBtStreamAdapter = externals[i];
      const snap: BtBufferProgressSnapshot | undefined = ext.bufferProgressAsync !== undefined
        ? await ext.bufferProgressAsync(positionMs, durationMs)
        : ext.bufferProgress(positionMs, durationMs);
      if (snap !== undefined) return snap;
    }
    return undefined;
  }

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

  async statusAsync(): Promise<TorrentStatus | undefined> {
    if (this.closed || this.taskId.length === 0) return undefined;
    try {
      return await torrentNapi.getStatusAsync(this.taskId);
    } catch (_) {
      return undefined;
    }
  }

  refreshPeers(): void {
    if (this.closed || this.taskId.length === 0) return;
    try {
      torrentNapi.refreshPeers(this.taskId);
    } catch (_) {
      // Best-effort lightweight peer refresh without clearing existing peers.
    }
  }

  async prepare(source: BtSourceInput, trackerUrl: string): Promise<TorrentMetadata> {
    try {
      this.sourceTrackers = extractMagnetTrackers(source.magnet);
      const trackers: Array<string> = await withTimeout<Array<string>>(
        TrackerListService.forCache(this.context.cacheDir).getTrackers(trackerUrl),
        TRACKER_FETCH_TIMEOUT_MS,
        (): Array<string> => Array.from(FALLBACK_TRACKERS)
      );
      if (this.downloadPickerRoot.length > 0) await cleanBtDownloadCache(this.context.cacheDir);
      else await trimBtStreamCache(this.context.cacheDir, 0);
      this.checkOpen();
      const root: string = this.downloadPickerRoot || this.context.cacheDir + '/bt-stream';
      torrentNapi.initSession(this.context.cacheDir, currentBtListenPort());
      const options: AddTorrentOptions = {
        magnet: source.magnet, torrentBytes: source.torrentBytes, saveDir: root, trackers, sequential: true
      };
      this.taskId = await torrentNapi.addSourceAsync(options);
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

  async start(fileIndex: number, remember: boolean, prebufferMb: number = 2,
    resumeHint?: BtResumePrebufferHint): Promise<BtStreamPlayback> {
    try {
      this.checkOpen();
      const metadata: TorrentMetadata | undefined = this.metadata;
      const file: TorrentFileInfo | undefined = metadata?.files.find((item: TorrentFileInfo): boolean => item.index === fileIndex);
      if (metadata === undefined || file === undefined || !file.isVideo || file.size <= 0) throw new Error('BT_INVALID_FILE');
      this.activeFileIndex = fileIndex;
      this.activeFileSize = file.size;
      const savedEntry: BtProgressEntry | undefined = remember
        ? await this.progressStore.readEntry(metadata.infoHash, fileIndex).catch((): undefined => undefined)
        : undefined;
      this.checkOpen();
      const subtitles: Array<TorrentFileInfo> = findMatchingSubtitleFiles(metadata.files, fileIndex)
        .filter((item: TorrentFileInfo): boolean => item.size > 0 && item.size <= 8 * MIB);
      const selected: Array<number> = [fileIndex, ...subtitles.map((item: TorrentFileInfo): number => item.index)];
      await torrentNapi.selectFilesAsync(this.taskId, selected, true);
      const checkDeadline: number = Date.now() + 90_000;
      while ((await this.statusAsync())?.state === 'checking' && Date.now() < checkDeadline) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 300); });
        this.checkOpen();
      }
      const isLargeFile: boolean = file.size >= 2 * 1024 * MIB;
      const headBytes: number = isLargeFile
        ? Math.min(file.size, Math.max(prebufferMb * MIB, 6 * MIB))
        : Math.min(file.size, prebufferMb * MIB);
      const tailBytes: number = isLargeFile
        ? Math.min(file.size - headBytes, 2 * 1024 * 1024)
        : Math.min(file.size - headBytes, 1024 * 1024);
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
      let effectivePosMs: number = 0;
      let effectiveDurMs: number = 0;
      if (resumeHint !== undefined &&
        Number.isFinite(resumeHint.positionMs) && resumeHint.positionMs > 5000 &&
        Number.isFinite(resumeHint.durationMs) && resumeHint.durationMs > 0) {
        effectivePosMs = resumeHint.positionMs;
        effectiveDurMs = resumeHint.durationMs;
      } else if (savedEntry !== undefined &&
        Number.isFinite(savedEntry.positionMs) && savedEntry.positionMs > 5000 &&
        Number.isFinite(savedEntry.durationMs) && savedEntry.durationMs > 0) {
        effectivePosMs = savedEntry.positionMs;
        effectiveDurMs = savedEntry.durationMs;
      }
      let hasResumePrebuffer: boolean = false;
      let resumeOffset: number = 0;
      this.resumeOffset = 0;
      if (effectivePosMs > 5000 && effectiveDurMs > 0) {
        const ratio: number = Math.max(0.01, Math.min(0.98, effectivePosMs / effectiveDurMs));
        resumeOffset = Math.floor(ratio * file.size);
        if (resumeOffset >= headBytes && resumeOffset < file.size - tailBytes) {
          this.resumeOffset = resumeOffset;
          hasResumePrebuffer = true;
          const resumeLen: number = Math.min(4 * MIB, file.size - resumeOffset);
          torrentNapi.prioritizeRange(this.taskId, fileIndex, resumeOffset, resumeLen);
          await torrentNapi.readFileRange(this.taskId, fileIndex, resumeOffset, resumeLen, BUFFER_TIMEOUT_MS);
          this.checkOpen();
        }
      }
      const resumePositionMs: number = savedEntry !== undefined
        ? savedEntry.positionMs
        : (remember ? await this.progressStore.read(metadata.infoHash, fileIndex).catch((): number => 0) : 0);
      this.checkOpen();
      try {
        await torrentNapi.prioritizeAheadAsync(this.taskId, fileIndex, hasResumePrebuffer ? resumeOffset : 0);
      } catch (_) {
        // Best-effort readahead scheduling before proxy startup.
      }
      let contiguousEnd: number = 0;
      try {
        contiguousEnd = await torrentNapi.getContiguousEndOffsetAsync(this.taskId, fileIndex, hasResumePrebuffer ? resumeOffset : 0);
      } catch (_) {
        contiguousEnd = 0;
      }
      const initialSt: TorrentStatus | undefined = await this.statusAsync();
      if (contiguousEnd < file.size &&
        ((initialSt?.numPeers ?? 0) === 0 || ((initialSt?.numPeers ?? 0) <= 1 && (initialSt?.downloadRate ?? 0) < 4096))) {
        const waitStart: number = Date.now();
        const waitDeadline: number = waitStart + 8_000;
        let refreshedInWindow: boolean = false;
        while (Date.now() < waitDeadline) {
          await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 500); });
          this.checkOpen();
          const cur: TorrentStatus | undefined = await this.statusAsync();
          if ((cur?.numPeers ?? 0) >= 2 || (cur?.downloadRate ?? 0) >= 4096) break;
          if (!refreshedInWindow && (cur?.numPeers ?? 0) === 0 && Date.now() - waitStart >= 2_500) {
            refreshedInWindow = true;
            this.refreshPeers();
          }
        }
      }
      const streamUrl: string = await this.proxy.start(this.taskId, fileIndex, file.size);
      this.checkOpen();
      const title: string = sanitizeTorrentFileName(file.path);
      const persistedTrackers: ReadonlyArray<string> | undefined = this.sourceTrackers.length > 0
        ? this.sourceTrackers.slice(0, 20)
        : (savedEntry?.trackers !== undefined && savedEntry.trackers.length > 0 ? savedEntry.trackers : undefined);
      const playback: BtStreamPlayback = {
        streamUrl, title, subtitleFiles, resumePositionMs,
        refreshPeers: (): void => this.refreshPeers(),
        reconnect: (positionMs?: number, durationMs?: number): Promise<void> => this.reconnect(positionMs, durationMs),
        stop: async (positionMs?: number, durationMs?: number): Promise<void> => {
          if (!this.closed && remember && positionMs !== undefined) {
            const entry: BtProgressEntry = persistedTrackers !== undefined
              ? { infoHash: metadata.infoHash, fileIndex, title, positionMs,
                durationMs: durationMs ?? 0, updatedAtMs: Date.now(), trackers: persistedTrackers }
              : { infoHash: metadata.infoHash, fileIndex, title, positionMs,
                durationMs: durationMs ?? 0, updatedAtMs: Date.now() };
            await this.progressStore.write(entry).catch((): void => {});
          }
          await this.stop();
        }
      };
      const st: TorrentStatus | undefined = await this.statusAsync();
      recordDiagnostic({
        level: 'info',
        category: 'network',
        eventCode: 'NETWORK_RESULT',
        protocol: 'bt',
        state: 'success',
        platformCode: st?.numSeeds ?? -1,
        quantity: st?.numPeers ?? -1,
        secondaryQuantity: st !== undefined ? Math.round(st.downloadRate / 1024) : -1
      });
      recordDiagnostic({
        level: 'info',
        category: 'network',
        eventCode: 'NETWORK_RESULT',
        protocol: 'bt',
        state: 'pending',
        platformCode: st?.listPeers ?? -1,
        quantity: st?.listSeeds ?? -1,
        secondaryQuantity: st?.connectCandidates ?? -1
      });
      return playback;
    } catch (error) {
      const code: string | undefined = typeof error === 'string' ? error : (error as Error)?.message;
      if (code === 'BT_CANCELLED') {
        await this.stop();
      } else {
        await this.proxy.close().catch((): void => {});
        this.proxy = new LoopbackBtRangeProxy();
      }
      throw error as Error;
    }
  }

  async reconnect(positionMs?: number, durationMs?: number): Promise<void> {
    this.checkOpen();
    if (this.taskId.length === 0 || this.activeFileIndex < 0 || this.activeFileSize <= 0) return;
    this.proxy.resetCache();
    torrentNapi.reconnectTask(this.taskId);
    let targetOffset: number = 0;
    if (positionMs !== undefined && durationMs !== undefined &&
      Number.isFinite(positionMs) && positionMs > 5000 &&
      Number.isFinite(durationMs) && durationMs > 0) {
      targetOffset = Math.floor(Math.max(0.01, Math.min(0.98, positionMs / durationMs)) * this.activeFileSize);
    }
    this.resumeOffset = targetOffset;
    const prebufLen: number = Math.min(2 * MIB, Math.max(1, this.activeFileSize - targetOffset));
    torrentNapi.prioritizeRange(this.taskId, this.activeFileIndex, targetOffset, prebufLen);
    await torrentNapi.prioritizeAheadAsync(this.taskId, this.activeFileIndex, targetOffset).catch((): boolean => false);
    let contiguousEnd: number = 0;
    try {
      contiguousEnd = await torrentNapi.getContiguousEndOffsetAsync(this.taskId, this.activeFileIndex, targetOffset);
    } catch (_) {
      contiguousEnd = 0;
    }
    if (contiguousEnd < this.activeFileSize) {
      const waitDeadline: number = Date.now() + 8_000;
      while (Date.now() < waitDeadline) {
        const st: TorrentStatus | undefined = await this.statusAsync();
        if ((st?.numPeers ?? 0) >= 2 || (st?.downloadRate ?? 0) >= 4096) break;
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 400); });
        this.checkOpen();
      }
    }
    await withTimeout<boolean>(
      torrentNapi.readFileRange(this.taskId, this.activeFileIndex, targetOffset, prebufLen, 15_000)
        .then((): boolean => true, (): boolean => false),
      15_000,
      (): boolean => false
    );
    this.checkOpen();
  }

  async stop(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    const taskId: string = this.taskId;
    if (this.downloadPickerRoot.length > 0) {
      if (taskId.length > 0) {
        await torrentNapi.removeTaskAsync(taskId, true);
        await fs.rmdir(this.downloadPickerRoot).catch((): void => {});
      }
      return;
    }
    if (taskId.length > 0) await torrentNapi.removeTaskAsync(taskId, true);
    await this.proxy.close();
    if (taskId.length === 0) return;
    if (activeStreams.get(taskId) === this) activeStreams.delete(taskId);
    const dir: string = this.context.cacheDir + '/bt-stream/' + taskId;
    try {
      if (await fs.access(dir)) await fs.rmdir(dir);
      await trimBtStreamCache(this.context.cacheDir, 0);
    } catch (_) {
      // Disk maintenance can run again from settings or on the next prepare/stop.
    }
  }

  private checkOpen(): void {
    if (this.closed) throw new Error('BT_CANCELLED');
  }
}
