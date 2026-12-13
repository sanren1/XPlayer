import type { MediaItem } from './MediaItem';
import type { OpenedMediaSource } from './OpenedMediaSourceContract';
import { NetworkCredentialSession, ReadOnlyNetworkSession, ReadOnlyNetworkSource } from './ReadOnlyNetworkSource';
import { LoopbackWebDavRangeProxy } from './LoopbackWebDavRangeProxy';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { siblingAudioFiles, SiblingAudioFile } from './LocalSubtitleDiscovery';
import type { NetworkResumeLocator } from '../data/NetworkProgressStore';

const LEASE_URI_PREFIX: string = 'webdav-lease://';
const LEASE_ITEM: RegExp = /^webdav-lease:\/\/(lease-\d+)(?:\/\d+)?$/;
const NETWORK_SUBTITLE_MAX_BYTES: number = 5 * 1024 * 1024;
const NETWORK_SUBTITLE_CHUNK_BYTES: number = 256 * 1024;

class WebDavPlaybackLease {
  private readonly source: ReadOnlyNetworkSource;
  private readonly session: ReadOnlyNetworkSession;
  private readonly paths: ReadonlyArray<string>;
  readonly serverId: string;
  private readonly subtitlePaths: ReadonlyArray<ReadonlyArray<string>>;
  private readonly bufferMb: number | undefined;
  private readonly subtitleCachePaths: Set<string> = new Set<string>();
  private readonly proxies: Map<OpenedMediaSource, LoopbackWebDavRangeProxy> =
    new Map<OpenedMediaSource, LoopbackWebDavRangeProxy>();
  private closed: boolean = false;

  constructor(source: ReadOnlyNetworkSource, session: ReadOnlyNetworkSession, paths: ReadonlyArray<string>, serverId: string,
    subtitlePaths: ReadonlyArray<ReadonlyArray<string>>, bufferMb?: number) {
    this.source = source;
    this.session = session;
    this.paths = paths;
    this.serverId = serverId;
    this.subtitlePaths = subtitlePaths;
    this.bufferMb = bufferMb;
  }

  pathAt(index: number): string | undefined { return this.paths[index]; }
  protocol(): 'smb' | 'ftp' | 'webdav' {
    const scheme = this.session.endpoint.scheme;
    return scheme === 'smb' || scheme === 'ftp' ? scheme : 'webdav';
  }

  async listAudioSiblings(path: string, videoName: string): Promise<Array<SiblingAudioFile>> {
    const prefix: string = path.slice(0, path.lastIndexOf('/') + 1);
    const files: Map<string, string> = new Map<string, string>();
    for (const entry of await this.source.list(this.session, prefix)) {
      if (!entry.isDirectory && entry.path.startsWith(prefix) && !entry.path.slice(prefix.length).includes('/')) {
        files.set(entry.name, entry.path);
      }
    }
    return siblingAudioFiles(videoName, Array.from(files.keys())).map((name: string): SiblingAudioFile =>
      ({ name, location: files.get(name)! }));
  }

  async leaseAudio(path: string): Promise<string> {
    const credentials: NetworkCredentialSession = this.session.useCredentials((user: string, password: string): NetworkCredentialSession =>
      new NetworkCredentialSession(user, password));
    try {
      const session: ReadOnlyNetworkSession = await this.source.openSession(this.session.endpoint, credentials);
      return WebDavPlaybackLeaseRegistry.create(this.source, session, path);
    } catch (_) {
      credentials.clear();
      throw new Error('NETWORK_AUDIO_SESSION_FAILED');
    }
  }

  private subtitleRevision: number = 0;

  async cacheSubtitles(index: number, cacheDir: string): Promise<ReadonlyArray<SiblingAudioFile>> {
    const revision: number = this.subtitleRevision;
    const directory: string = cacheDir + '/net-subs';
    if (!fileIo.accessSync(directory)) {
      try { fileIo.mkdirSync(directory); } catch (_) { if (!fileIo.accessSync(directory)) return []; }
    }
    const paths: ReadonlyArray<string> = this.subtitlePaths[index] ?? [];
    const result: Array<SiblingAudioFile> = [];
    const stems: Map<string, string> = new Map<string, string>();
    for (let i: number = 0; i < paths.length; i++) {
      if (this.closed || revision !== this.subtitleRevision) return [];
      const path: string = paths[i];
      const suffix: string = path.slice(path.lastIndexOf('.') + 1).toLowerCase();
      if (!/^(srt|ass|ssa|vtt|sup|idx|sub)$/.test(suffix)) continue;
      // A VobSub .idx and its .sub share one cached stem so mpv finds the pair; only the .idx is returned.
      const stem: string = path.slice(0, path.lastIndexOf('.')).toLowerCase();
      if (!stems.has(stem)) stems.set(stem, util.generateRandomUUID());
      const target: string = directory + '/' + stems.get(stem) + '.' + suffix;
      let ownsTarget: boolean = false;
      try {
        const file = await this.source.open(this.session, path);
        try {
          if (file.size <= 0 || file.size > NETWORK_SUBTITLE_MAX_BYTES || this.closed || revision !== this.subtitleRevision) continue;
          const output: fileIo.File = await fileIo.open(target, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
          ownsTarget = true;
          try {
            for (let offset: number = 0; offset < file.size;) {
              if (this.closed || revision !== this.subtitleRevision) break;
              const length: number = Math.min(NETWORK_SUBTITLE_CHUNK_BYTES, file.size - offset);
              const bytes: ArrayBuffer = await this.source.readAt(file, { offset, length });
              if (bytes.byteLength !== length || await fileIo.write(output.fd, bytes) !== length) {
                throw new Error('NETWORK_SUBTITLE_COPY_FAILED');
              }
              offset += length;
            }
          } finally { await fileIo.close(output); }
        } finally { await this.source.close(file); }
        if (this.closed || revision !== this.subtitleRevision) continue;
        this.subtitleCachePaths.add(target);
        // name is the server file name, so mpv can list the cached copy by it.
        if (suffix !== 'sub') result.push({ name: path.slice(path.lastIndexOf('/') + 1), location: target });
        ownsTarget = false;
      } catch (_) {
        // An unavailable sidecar must not interrupt the video or other subtitles.
      } finally {
        if (ownsTarget) await fileIo.unlink(target).catch((): void => {});
      }
    }
    return result;
  }

  clearCachedSubtitles(): void {
    this.subtitleRevision++;
    for (const path of this.subtitleCachePaths) { try { fileIo.unlinkSync(path); } catch (_) {} }
    this.subtitleCachePaths.clear();
  }

  async open(media: MediaItem, index: number, bufferMb?: number): Promise<OpenedMediaSource> {
    if (this.closed) throw new Error('NETWORK_LEASE_CLOSED');
    const path: string | undefined = this.paths[index];
    if (path === undefined) throw new Error('NETWORK_LEASE_INVALID');
    const file = await this.source.open(this.session, path);
    if (this.closed) {
      await this.source.close(file);
      throw new Error('NETWORK_LEASE_CLOSED');
    }
    const proxy: LoopbackWebDavRangeProxy = new LoopbackWebDavRangeProxy();
    try {
      const effectiveBufferMb: number = bufferMb ?? this.bufferMb ?? WebDavPlaybackLeaseRegistry.getDefaultBufferMb();
      const url: string = await proxy.start(this.source, file, effectiveBufferMb);
      if (this.closed) {
        await proxy.close();
        throw new Error('NETWORK_LEASE_CLOSED');
      }
      const opened: OpenedMediaSource = {
        media: { id: media.id, uri: url, title: media.title },
        closeFd: false
      };
      this.proxies.set(opened, proxy);
      return opened;
    } catch (_) {
      throw new Error('NETWORK_PROXY_START_FAILED');
    }
  }

  async releaseSource(opened: OpenedMediaSource): Promise<boolean> {
    const proxy: LoopbackWebDavRangeProxy | undefined = this.proxies.get(opened);
    if (proxy === undefined) return false;
    this.proxies.delete(opened);
    await proxy.close();
    return true;
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    const active: Array<OpenedMediaSource> = Array.from(this.proxies.keys());
    try {
      await Promise.all(active.map((opened: OpenedMediaSource): Promise<boolean> => this.releaseSource(opened)));
    } finally {
      this.clearCachedSubtitles();
      await this.source.close(this.session);
    }
  }
}

/** Process-local handoff for a network playlist; it stores no URL in route state. */
export class WebDavPlaybackLeaseRegistry {
  private static readonly leases: Map<string, WebDavPlaybackLease> = new Map<string, WebDavPlaybackLease>();
  private static readonly sourceOwners: Map<OpenedMediaSource, WebDavPlaybackLease> =
    new Map<OpenedMediaSource, WebDavPlaybackLease>();
  private static nextId: number = 1;
  private static defaultBufferMb: number = 16;

  static setDefaultBufferMb(bufferMb: number): void {
    WebDavPlaybackLeaseRegistry.defaultBufferMb = Number.isFinite(bufferMb) && bufferMb >= 0 ? bufferMb : 16;
  }

  static getDefaultBufferMb(): number {
    return WebDavPlaybackLeaseRegistry.defaultBufferMb;
  }

  static create(source: ReadOnlyNetworkSource, session: ReadOnlyNetworkSession, pathOrPaths: string | ReadonlyArray<string>,
    serverId: string = '', subtitlePaths: ReadonlyArray<ReadonlyArray<string>> = [], bufferMb?: number): string {
    const id: string = `lease-${WebDavPlaybackLeaseRegistry.nextId}`;
    WebDavPlaybackLeaseRegistry.nextId += 1;
    const paths: ReadonlyArray<string> = typeof pathOrPaths === 'string' ? [pathOrPaths] : pathOrPaths.slice();
    WebDavPlaybackLeaseRegistry.leases.set(id, new WebDavPlaybackLease(source, session, paths, serverId, subtitlePaths, bufferMb));
    return id;
  }

  static itemUri(leaseId: string, index?: number): string {
    return index === undefined ? `${LEASE_URI_PREFIX}${leaseId}` : `${LEASE_URI_PREFIX}${leaseId}/${index}`;
  }

  static leaseIdOf(uri: string): string | undefined {
    return LEASE_ITEM.exec(uri)?.[1];
  }

  static isLeaseUri(uri: string): boolean {
    return uri.startsWith(LEASE_URI_PREFIX);
  }

  static async listAudioSiblings(media: MediaItem): Promise<Array<SiblingAudioFile>> {
    const id: string | undefined = WebDavPlaybackLeaseRegistry.leaseIdOf(media.uri);
    const identity: NetworkResumeLocator | undefined = WebDavPlaybackLeaseRegistry.progressIdentity(media.uri);
    if (id === undefined || identity === undefined) return [];
    return await WebDavPlaybackLeaseRegistry.leases.get(id)?.listAudioSiblings(identity.path, media.title) ?? [];
  }

  static async leaseAudio(videoUri: string, path: string): Promise<string> {
    const id: string | undefined = WebDavPlaybackLeaseRegistry.leaseIdOf(videoUri);
    const lease: WebDavPlaybackLease | undefined = id === undefined ? undefined : WebDavPlaybackLeaseRegistry.leases.get(id);
    if (lease === undefined) throw new Error('NETWORK_LEASE_EXPIRED');
    return lease.leaseAudio(path);
  }

  static progressIdentity(uri: string): NetworkResumeLocator | undefined {
    const id: string | undefined = WebDavPlaybackLeaseRegistry.leaseIdOf(uri);
    if (id === undefined) return undefined;
    const lease: WebDavPlaybackLease | undefined = WebDavPlaybackLeaseRegistry.leases.get(id);
    if (lease === undefined) return undefined;
    const offset: number = LEASE_URI_PREFIX.length + id.length;
    const index: number = uri.length === offset ? 0 : Number(uri.substring(offset + 1));
    const path: string | undefined = lease.pathAt(index);
    if (path === undefined) return undefined;
    const identity: NetworkResumeLocator = { serverId: lease.serverId, sourceKind: lease.protocol(), path };
    return identity;
  }

  static async cacheSubtitles(uri: string, cacheDir: string): Promise<ReadonlyArray<SiblingAudioFile>> {
    const id: string | undefined = WebDavPlaybackLeaseRegistry.leaseIdOf(uri);
    if (id === undefined) return [];
    const lease: WebDavPlaybackLease | undefined = WebDavPlaybackLeaseRegistry.leases.get(id);
    if (lease === undefined) return [];
    const offset: number = LEASE_URI_PREFIX.length + id.length;
    const index: number = uri.length === offset ? 0 : Number(uri.substring(offset + 1));
    return lease.cacheSubtitles(index, cacheDir);
  }

  static clearCachedSubtitles(uri: string): void {
    const id: string | undefined = WebDavPlaybackLeaseRegistry.leaseIdOf(uri);
    if (id !== undefined) WebDavPlaybackLeaseRegistry.leases.get(id)?.clearCachedSubtitles();
  }

  static async resolve(media: MediaItem, bufferMb?: number): Promise<OpenedMediaSource> {
    const id: string | undefined = WebDavPlaybackLeaseRegistry.leaseIdOf(media.uri);
    if (id === undefined) throw new Error('NETWORK_LEASE_INVALID');
    const lease: WebDavPlaybackLease | undefined = WebDavPlaybackLeaseRegistry.leases.get(id);
    if (lease === undefined) throw new Error('NETWORK_LEASE_EXPIRED');
    const indexOffset: number = LEASE_URI_PREFIX.length + id.length;
    const index: number = media.uri.length === indexOffset ? 0 : Number(media.uri.substring(indexOffset + 1));
    const opened: OpenedMediaSource = await lease.open(media, index, bufferMb);
    if (WebDavPlaybackLeaseRegistry.leases.get(id) !== lease) {
      await lease.releaseSource(opened);
      throw new Error('NETWORK_LEASE_CLOSED');
    }
    WebDavPlaybackLeaseRegistry.sourceOwners.set(opened, lease);
    return opened;
  }

  static async releaseSource(opened: OpenedMediaSource): Promise<boolean> {
    const lease: WebDavPlaybackLease | undefined = WebDavPlaybackLeaseRegistry.sourceOwners.get(opened);
    if (lease === undefined) return false;
    WebDavPlaybackLeaseRegistry.sourceOwners.delete(opened);
    await lease.releaseSource(opened);
    return true;
  }

  static async close(id: string): Promise<void> {
    const lease: WebDavPlaybackLease | undefined = WebDavPlaybackLeaseRegistry.leases.get(id);
    if (lease === undefined) return;
    WebDavPlaybackLeaseRegistry.leases.delete(id);
    for (const opened of WebDavPlaybackLeaseRegistry.sourceOwners.keys()) {
      if (WebDavPlaybackLeaseRegistry.sourceOwners.get(opened) === lease) WebDavPlaybackLeaseRegistry.sourceOwners.delete(opened);
    }
    await lease.close();
  }
}
