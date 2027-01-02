import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import type { SavedServer } from '../data/ServerModel';
import type { MediaServerWatchWorkRef } from '../data/WatchMarkSync';
import type { MediaItem } from './MediaItem';
import type { OpenedMediaSource } from './OpenedMediaSourceContract';
import type { ReadOnlyNetworkRange } from './ReadOnlyNetworkSource';
import type { ReadOnlyRangeProxyFile, ReadOnlyRangeProxyOptions } from './ReadOnlyRangeProxyCore';
import type { SiblingAudioFile } from './LocalSubtitleDiscovery';
import { LoopbackWebDavRangeProxy } from './LoopbackWebDavRangeProxy';
import { LoopbackHlsProxy } from './LoopbackHlsProxy';
import { MediaServerClient } from './MediaServerClient';
import {
  MediaServerMediaSource,
  MediaServerPlaybackInfo,
  MediaServerQuality,
  MediaServerSubtitleStream,
  buildDirectStreamUrl,
  buildExternalSubtitleUrl,
  buildMediaServerBaseUrl,
  formatMediaServerSubtitleName,
  resolveMediaServerUrl,
  selectDirectPlaySource
} from './MediaServerCore';

const LEASE_URI_PREFIX: string = 'mediaserver-lease://';
const LEASE_URI_PATTERN: RegExp = /^mediaserver-lease:\/\/(ms-lease-\d+)(?:\/(\d+))?$/;
const MEDIA_SERVER_SUBTITLE_MAX_BYTES: number = 5 * 1024 * 1024;
const SUPPORTED_SUBTITLE_FORMAT: RegExp = /^(srt|ass|ssa|vtt|sup)$/;
const DEFAULT_BUFFER_MB: number = 16;

export interface MediaServerLeaseItem {
  readonly itemId: string;
  readonly title: string;
  readonly displayTitle?: string;
  readonly durationMs?: number;
  readonly watchWork?: MediaServerWatchWorkRef;
}

export interface MediaServerSyncContext {
  readonly server: SavedServer;
  readonly token: string;
  readonly itemId: string;
  readonly mediaSourceId: string;
  readonly playSessionId: string;
  readonly playMethod: 'DirectPlay' | 'Transcode';
  readonly watchWork?: MediaServerWatchWorkRef;
}

interface ParsedLeaseUri {
  readonly leaseId: string;
  readonly index: number;
}

interface ResolvedItemPlayback {
  readonly syncContext: MediaServerSyncContext;
  readonly externalSubtitles: ReadonlyArray<MediaServerSubtitleStream>;
}

function parseLeaseUri(uri: string): ParsedLeaseUri | undefined {
  const match: RegExpExecArray | null = LEASE_URI_PATTERN.exec(uri);
  if (match === null) return undefined;
  const leaseId: string = match[1];
  const rawIndex: string | undefined = match[2];
  const index: number = rawIndex === undefined ? 0 : Number(rawIndex);
  if (!Number.isSafeInteger(index) || index < 0) return undefined;
  return { leaseId, index };
}

class MediaServerPlaybackLease {
  private readonly server: SavedServer;
  private token: string;
  private readonly items: ReadonlyArray<MediaServerLeaseItem>;
  private readonly bufferMb: number | undefined;
  private quality: MediaServerQuality;
  private readonly client: MediaServerClient;
  private readonly resolvedByIndex: Map<number, ResolvedItemPlayback> = new Map<number, ResolvedItemPlayback>();
  private readonly subtitleCachePaths: Set<string> = new Set<string>();
  private readonly proxies: Map<OpenedMediaSource, LoopbackWebDavRangeProxy> =
    new Map<OpenedMediaSource, LoopbackWebDavRangeProxy>();
  private readonly hlsProxies: Map<OpenedMediaSource, LoopbackHlsProxy> =
    new Map<OpenedMediaSource, LoopbackHlsProxy>();
  private readonly transcodeSessions: Map<OpenedMediaSource, string> =
    new Map<OpenedMediaSource, string>();
  private activeTranscodeSessionId: string = '';
  private lastErrorCode: string | undefined = undefined;
  private subtitleRevision: number = 0;
  private closed: boolean = false;

  constructor(
    server: SavedServer,
    token: string,
    items: ReadonlyArray<MediaServerLeaseItem>,
    bufferMb?: number,
    quality?: MediaServerQuality,
    client?: MediaServerClient
  ) {
    this.server = server;
    this.token = token;
    this.items = items.slice();
    this.bufferMb = bufferMb;
    this.quality = quality ?? 'original';
    this.client = client ?? new MediaServerClient();
  }

  get serverId(): string {
    return this.server.id;
  }

  getQuality(): MediaServerQuality {
    return this.quality;
  }

  setQuality(quality: MediaServerQuality): void {
    this.quality = quality;
    this.lastErrorCode = undefined;
  }

  isTranscoding(): boolean {
    return this.quality !== 'original';
  }

  getLastErrorCode(): string | undefined {
    return this.lastErrorCode;
  }

  itemAt(index: number): MediaServerLeaseItem | undefined {
    return this.items[index];
  }

  syncContextAt(index: number): MediaServerSyncContext | undefined {
    if (this.closed) return undefined;
    return this.resolvedByIndex.get(index)?.syncContext;
  }

  private selectTranscodeSource(sources: ReadonlyArray<MediaServerMediaSource>): MediaServerMediaSource | undefined {
    const preferred: MediaServerMediaSource | undefined = selectDirectPlaySource(sources);
    if (preferred !== undefined && preferred.transcodingUrl !== undefined && preferred.transcodingUrl.trim().length > 0) {
      return preferred;
    }
    for (let i: number = 0; i < sources.length; i++) {
      const candidate: MediaServerMediaSource = sources[i];
      if (candidate.transcodingUrl !== undefined && candidate.transcodingUrl.trim().length > 0) {
        return candidate;
      }
    }
    return undefined;
  }

  private collectExternalSubtitles(source: MediaServerMediaSource): Array<MediaServerSubtitleStream> {
    const externalSubtitles: Array<MediaServerSubtitleStream> = [];
    for (let i: number = 0; i < source.subtitleStreams.length; i++) {
      const stream: MediaServerSubtitleStream = source.subtitleStreams[i];
      if (stream.isExternal) {
        externalSubtitles.push(stream);
      }
    }
    return externalSubtitles;
  }

  async open(media: MediaItem, index: number): Promise<OpenedMediaSource> {
    if (this.closed) throw new Error('MEDIA_SERVER_LEASE_CLOSED');
    const item: MediaServerLeaseItem | undefined = this.items[index];
    if (item === undefined) throw new Error('MEDIA_SERVER_LEASE_INVALID');

    this.lastErrorCode = undefined;
    const token: string = this.token;
    const activeQuality: MediaServerQuality = this.quality;
    const info: MediaServerPlaybackInfo = await this.client.getPlaybackInfo(this.server, token, item.itemId, activeQuality);
    if (this.closed) throw new Error('MEDIA_SERVER_LEASE_CLOSED');

    const baseUrl: string = buildMediaServerBaseUrl(this.server);
    if (activeQuality !== 'original') {
      const source: MediaServerMediaSource | undefined = this.selectTranscodeSource(info.mediaSources);
      const masterUrl: string | undefined =
        source !== undefined && source.transcodingUrl !== undefined
          ? resolveMediaServerUrl(baseUrl, source.transcodingUrl)
          : undefined;
      if (source === undefined || masterUrl === undefined) {
        this.lastErrorCode = 'MEDIA_SERVER_TRANSCODE_UNAVAILABLE';
        if (info.playSessionId.trim().length > 0) {
          void this.client.stopActiveEncoding(this.server, token, info.playSessionId);
        }
        throw new Error('MEDIA_SERVER_TRANSCODE_UNAVAILABLE');
      }

      const syncContext: MediaServerSyncContext = {
        server: this.server,
        token: token,
        itemId: item.itemId,
        mediaSourceId: source.id,
        playSessionId: info.playSessionId,
        playMethod: 'Transcode',
        watchWork: item.watchWork
      };
      this.resolvedByIndex.set(index, {
        syncContext,
        externalSubtitles: this.collectExternalSubtitles(source)
      });
      this.activeTranscodeSessionId = info.playSessionId;

      const hlsProxy: LoopbackHlsProxy = new LoopbackHlsProxy();
      try {
        const loopbackUrl: string = await hlsProxy.start(this.server, token, masterUrl, this.client);
        if (this.closed) {
          await hlsProxy.close();
          if (info.playSessionId.trim().length > 0) {
            void this.client.stopActiveEncoding(this.server, token, info.playSessionId);
          }
          throw new Error('MEDIA_SERVER_LEASE_CLOSED');
        }
        const opened: OpenedMediaSource = {
          media: { id: media.id, uri: loopbackUrl, title: media.title },
          closeFd: false
        };
        this.hlsProxies.set(opened, hlsProxy);
        if (info.playSessionId.trim().length > 0) {
          this.transcodeSessions.set(opened, info.playSessionId);
        }
        return opened;
      } catch (_) {
        await hlsProxy.close().catch((): void => undefined);
        if (info.playSessionId.trim().length > 0) {
          if (this.activeTranscodeSessionId === info.playSessionId) {
            this.activeTranscodeSessionId = '';
          }
          void this.client.stopActiveEncoding(this.server, token, info.playSessionId);
        }
        throw new Error('MEDIA_SERVER_PROXY_START_FAILED');
      }
    }

    const source: MediaServerMediaSource | undefined = selectDirectPlaySource(info.mediaSources);
    if (source === undefined) throw new Error('MEDIA_SERVER_STREAM_UNAVAILABLE');

    const streamUrl: string = buildDirectStreamUrl(baseUrl, item.itemId, source.id, source.container);

    let fileSize: number = source.size;
    if (!Number.isSafeInteger(fileSize) || fileSize <= 0) {
      try {
        fileSize = await this.client.headContentLength(this.server, token, streamUrl);
      } catch (_) {
        fileSize = 0;
      }
      if (this.closed) throw new Error('MEDIA_SERVER_LEASE_CLOSED');
    }
    if (!Number.isSafeInteger(fileSize) || fileSize <= 0) {
      throw new Error('MEDIA_SERVER_STREAM_UNAVAILABLE');
    }

    const syncContext: MediaServerSyncContext = {
      server: this.server,
      token: token,
      itemId: item.itemId,
      mediaSourceId: source.id,
      playSessionId: info.playSessionId,
      playMethod: 'DirectPlay',
      watchWork: item.watchWork
    };
    this.resolvedByIndex.set(index, {
      syncContext,
      externalSubtitles: this.collectExternalSubtitles(source)
    });

    const proxyFile: ReadOnlyRangeProxyFile = {
      size: fileSize,
      readAt: (range: ReadOnlyNetworkRange): Promise<ArrayBuffer> => {
        if (this.closed) return Promise.reject(new Error('MEDIA_SERVER_LEASE_CLOSED'));
        return this.client.readRange(this.server, this.token, streamUrl, range.offset, range.length);
      },
      close: (): Promise<void> => Promise.resolve()
    };

    const effectiveBufferMb: number = this.bufferMb ?? MediaServerPlaybackLeaseRegistry.getDefaultBufferMb();
    const bufferBytes: number = Number.isFinite(effectiveBufferMb) && effectiveBufferMb > 0
      ? Math.floor(effectiveBufferMb * 1024 * 1024)
      : 0;
    const proxyOptions: ReadOnlyRangeProxyOptions = { bufferBytes };
    const proxy: LoopbackWebDavRangeProxy = new LoopbackWebDavRangeProxy();
    try {
      const loopbackUrl: string = await proxy.startFile(proxyFile, proxyOptions);
      if (this.closed) {
        await proxy.close();
        throw new Error('MEDIA_SERVER_LEASE_CLOSED');
      }
      const opened: OpenedMediaSource = {
        media: { id: media.id, uri: loopbackUrl, title: media.title },
        closeFd: false
      };
      this.proxies.set(opened, proxy);
      return opened;
    } catch (_) {
      await proxy.close().catch((): void => undefined);
      throw new Error('MEDIA_SERVER_PROXY_START_FAILED');
    }
  }

  async cacheSubtitles(index: number, cacheDir: string): Promise<ReadonlyArray<SiblingAudioFile>> {
    if (this.closed) return [];
    const resolved: ResolvedItemPlayback | undefined = this.resolvedByIndex.get(index);
    if (resolved === undefined || resolved.externalSubtitles.length === 0) return [];

    const revision: number = this.subtitleRevision;
    const directory: string = `${cacheDir}/net-subs`;
    if (!fileIo.accessSync(directory)) {
      try {
        fileIo.mkdirSync(directory);
      } catch (_) {
        if (!fileIo.accessSync(directory)) return [];
      }
    }

    const baseUrl: string = buildMediaServerBaseUrl(this.server);
    const result: Array<SiblingAudioFile> = [];
    for (let i: number = 0; i < resolved.externalSubtitles.length; i++) {
      if (this.closed || revision !== this.subtitleRevision) return [];
      const stream: MediaServerSubtitleStream = resolved.externalSubtitles[i];
      const format: string = stream.format.trim().toLowerCase();
      if (!SUPPORTED_SUBTITLE_FORMAT.test(format)) continue;

      const subtitleUrl: string = buildExternalSubtitleUrl(
        baseUrl,
        resolved.syncContext.itemId,
        resolved.syncContext.mediaSourceId,
        stream
      );
      const target: string = `${directory}/${util.generateRandomUUID()}.${format}`;
      let ownsTarget: boolean = false;
      try {
        const bytes: ArrayBuffer = await this.client.downloadBinary(
          this.server,
          this.token,
          subtitleUrl,
          MEDIA_SERVER_SUBTITLE_MAX_BYTES
        );
        if (bytes.byteLength <= 0 || bytes.byteLength > MEDIA_SERVER_SUBTITLE_MAX_BYTES ||
          this.closed || revision !== this.subtitleRevision) {
          continue;
        }
        const output: fileIo.File = await fileIo.open(target, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
        ownsTarget = true;
        try {
          const written: number = await fileIo.write(output.fd, bytes);
          if (written !== bytes.byteLength) {
            throw new Error('MEDIA_SERVER_SUBTITLE_WRITE_FAILED');
          }
        } finally {
          await fileIo.close(output);
        }
        if (this.closed || revision !== this.subtitleRevision) continue;
        this.subtitleCachePaths.add(target);
        result.push({ name: formatMediaServerSubtitleName(stream), location: target });
        ownsTarget = false;
      } catch (_) {
        // An unavailable external subtitle must never interrupt playback or other subtitles.
      } finally {
        if (ownsTarget) {
          await fileIo.unlink(target).catch((): void => undefined);
        }
      }
    }
    return result;
  }

  clearCachedSubtitles(): void {
    this.subtitleRevision += 1;
    for (const path of this.subtitleCachePaths) {
      try {
        fileIo.unlinkSync(path);
      } catch (_) {
        // Ignore already-removed temporary subtitle files.
      }
    }
    this.subtitleCachePaths.clear();
  }

  async releaseSource(opened: OpenedMediaSource): Promise<boolean> {
    const proxy: LoopbackWebDavRangeProxy | undefined = this.proxies.get(opened);
    if (proxy !== undefined) {
      this.proxies.delete(opened);
      await proxy.close();
      return true;
    }
    const hlsProxy: LoopbackHlsProxy | undefined = this.hlsProxies.get(opened);
    if (hlsProxy === undefined) return false;
    this.hlsProxies.delete(opened);
    const sessionId: string | undefined = this.transcodeSessions.get(opened);
    this.transcodeSessions.delete(opened);
    if (sessionId !== undefined && sessionId.trim().length > 0) {
      if (this.activeTranscodeSessionId === sessionId) {
        this.activeTranscodeSessionId = '';
      }
      if (this.token.length > 0) {
        void this.client.stopActiveEncoding(this.server, this.token, sessionId);
      }
    }
    await hlsProxy.close();
    return true;
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    const tokenSnapshot: string = this.token;
    const active: Array<OpenedMediaSource> = Array.from(this.proxies.keys()).concat(Array.from(this.hlsProxies.keys()));
    try {
      await Promise.all(active.map((opened: OpenedMediaSource): Promise<boolean> => this.releaseSource(opened)));
      if (this.activeTranscodeSessionId.trim().length > 0 && tokenSnapshot.length > 0) {
        const leftover: string = this.activeTranscodeSessionId;
        this.activeTranscodeSessionId = '';
        void this.client.stopActiveEncoding(this.server, tokenSnapshot, leftover);
      }
    } finally {
      this.clearCachedSubtitles();
      this.resolvedByIndex.clear();
      this.transcodeSessions.clear();
      this.activeTranscodeSessionId = '';
      this.token = '';
    }
  }
}

/** Process-local handoff for Jellyfin/Emby direct-play sessions; keeps AccessToken out of route state and loopback URLs. */
export class MediaServerPlaybackLeaseRegistry {
  private static readonly leases: Map<string, MediaServerPlaybackLease> = new Map<string, MediaServerPlaybackLease>();
  private static readonly sourceOwners: Map<OpenedMediaSource, MediaServerPlaybackLease> =
    new Map<OpenedMediaSource, MediaServerPlaybackLease>();
  private static nextId: number = 1;
  private static defaultBufferMb: number = DEFAULT_BUFFER_MB;

  static setDefaultBufferMb(mb: number): void {
    MediaServerPlaybackLeaseRegistry.defaultBufferMb = Number.isFinite(mb) && mb >= 0 ? mb : DEFAULT_BUFFER_MB;
  }

  static getDefaultBufferMb(): number {
    return MediaServerPlaybackLeaseRegistry.defaultBufferMb;
  }

  static isLeaseUri(uri: string): boolean {
    return LEASE_URI_PATTERN.test(uri);
  }

  static leaseIdOf(uri: string): string | undefined {
    return parseLeaseUri(uri)?.leaseId;
  }

  static itemIdOf(uri: string): string | undefined {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(uri);
    if (parsed === undefined) return undefined;
    return MediaServerPlaybackLeaseRegistry.leases.get(parsed.leaseId)?.itemAt(parsed.index)?.itemId;
  }

  static serverIdOf(uri: string): string | undefined {
    const leaseId: string | undefined = MediaServerPlaybackLeaseRegistry.leaseIdOf(uri);
    if (leaseId === undefined) return undefined;
    return MediaServerPlaybackLeaseRegistry.leases.get(leaseId)?.serverId;
  }

  static qualityOf(uri: string): MediaServerQuality {
    const leaseId: string | undefined = MediaServerPlaybackLeaseRegistry.leaseIdOf(uri);
    if (leaseId === undefined) return 'original';
    return MediaServerPlaybackLeaseRegistry.leases.get(leaseId)?.getQuality() ?? 'original';
  }

  static setQuality(uri: string, quality: MediaServerQuality): boolean {
    const leaseId: string | undefined = MediaServerPlaybackLeaseRegistry.leaseIdOf(uri);
    if (leaseId === undefined) return false;
    const lease: MediaServerPlaybackLease | undefined = MediaServerPlaybackLeaseRegistry.leases.get(leaseId);
    if (lease === undefined) return false;
    lease.setQuality(quality);
    return true;
  }

  static isTranscoding(uri: string): boolean {
    const leaseId: string | undefined = MediaServerPlaybackLeaseRegistry.leaseIdOf(uri);
    if (leaseId === undefined) return false;
    return MediaServerPlaybackLeaseRegistry.leases.get(leaseId)?.isTranscoding() === true;
  }

  static lastErrorOf(uri: string): string | undefined {
    const leaseId: string | undefined = MediaServerPlaybackLeaseRegistry.leaseIdOf(uri);
    if (leaseId === undefined) return undefined;
    return MediaServerPlaybackLeaseRegistry.leases.get(leaseId)?.getLastErrorCode();
  }

  static create(
    server: SavedServer,
    token: string,
    items: ReadonlyArray<MediaServerLeaseItem>,
    bufferMb?: number,
    quality?: MediaServerQuality
  ): string {
    const id: string = `ms-lease-${MediaServerPlaybackLeaseRegistry.nextId}`;
    MediaServerPlaybackLeaseRegistry.nextId += 1;
    MediaServerPlaybackLeaseRegistry.leases.set(id, new MediaServerPlaybackLease(server, token, items, bufferMb, quality));
    return id;
  }

  static itemUri(leaseId: string, index: number): string {
    return `${LEASE_URI_PREFIX}${leaseId}/${index}`;
  }

  static playlistFor(leaseId: string, items: ReadonlyArray<MediaServerLeaseItem>): Array<MediaItem> {
    const result: Array<MediaItem> = [];
    for (let i: number = 0; i < items.length; i++) {
      const item: MediaServerLeaseItem = items[i];
      const title: string = item.title.trim().length > 0 ? item.title : item.itemId;
      const displayTitle: string | undefined =
        item.displayTitle !== undefined && item.displayTitle.trim().length > 0 ? item.displayTitle : undefined;
      const durationMs: number | undefined =
        item.durationMs !== undefined && Number.isFinite(item.durationMs) && item.durationMs >= 0
          ? item.durationMs
          : undefined;
      const mediaItem: MediaItem = {
        id: `mediaserver:${leaseId}:${i}`,
        uri: MediaServerPlaybackLeaseRegistry.itemUri(leaseId, i),
        title,
        displayTitle,
        durationMs
      };
      result.push(mediaItem);
    }
    return result;
  }

  static async resolve(media: MediaItem): Promise<OpenedMediaSource> {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(media.uri);
    if (parsed === undefined) throw new Error('MEDIA_SERVER_LEASE_INVALID');
    const lease: MediaServerPlaybackLease | undefined = MediaServerPlaybackLeaseRegistry.leases.get(parsed.leaseId);
    if (lease === undefined) throw new Error('MEDIA_SERVER_LEASE_EXPIRED');

    const opened: OpenedMediaSource = await lease.open(media, parsed.index);
    if (MediaServerPlaybackLeaseRegistry.leases.get(parsed.leaseId) !== lease) {
      await lease.releaseSource(opened);
      throw new Error('MEDIA_SERVER_LEASE_CLOSED');
    }
    MediaServerPlaybackLeaseRegistry.sourceOwners.set(opened, lease);
    return opened;
  }

  static async releaseSource(source: OpenedMediaSource): Promise<boolean> {
    const lease: MediaServerPlaybackLease | undefined = MediaServerPlaybackLeaseRegistry.sourceOwners.get(source);
    if (lease === undefined) return false;
    MediaServerPlaybackLeaseRegistry.sourceOwners.delete(source);
    await lease.releaseSource(source);
    return true;
  }

  static syncContextOf(uri: string): MediaServerSyncContext | undefined {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(uri);
    if (parsed === undefined) return undefined;
    return MediaServerPlaybackLeaseRegistry.leases.get(parsed.leaseId)?.syncContextAt(parsed.index);
  }

  static async cacheSubtitles(uri: string, cacheDir: string): Promise<ReadonlyArray<SiblingAudioFile>> {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(uri);
    if (parsed === undefined) return [];
    const lease: MediaServerPlaybackLease | undefined = MediaServerPlaybackLeaseRegistry.leases.get(parsed.leaseId);
    if (lease === undefined) return [];
    return lease.cacheSubtitles(parsed.index, cacheDir);
  }

  static clearCachedSubtitles(uri: string): void {
    const leaseId: string | undefined = MediaServerPlaybackLeaseRegistry.leaseIdOf(uri);
    if (leaseId !== undefined) {
      MediaServerPlaybackLeaseRegistry.leases.get(leaseId)?.clearCachedSubtitles();
    }
  }

  static async close(leaseId: string): Promise<void> {
    const lease: MediaServerPlaybackLease | undefined = MediaServerPlaybackLeaseRegistry.leases.get(leaseId);
    if (lease === undefined) return;
    MediaServerPlaybackLeaseRegistry.leases.delete(leaseId);
    for (const opened of MediaServerPlaybackLeaseRegistry.sourceOwners.keys()) {
      if (MediaServerPlaybackLeaseRegistry.sourceOwners.get(opened) === lease) {
        MediaServerPlaybackLeaseRegistry.sourceOwners.delete(opened);
      }
    }
    await lease.close();
  }
}
