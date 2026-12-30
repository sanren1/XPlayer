import { NetworkProgressStore } from '../data/NetworkProgressStore';
import { NetworkProgressRecord } from '../data/NetworkProgressModel';
import type { SubtitleLanguagePreference } from '../data/PreferencesModel';
import { getServerProtocol, SavedServer, ServerProtocol } from '../data/ServerModel';
import { CredentialVault } from '../data/CredentialVault';
import { relativeServerView, toServerAbsolute } from '../data/HomePageModel';
import { FolderEntry, FolderView, VideoEntry, MAX_POSTER_SCAN_DEPTH, MAX_POSTER_SCAN_ENTRIES, MAX_POSTER_SCAN_LISTS, MAX_SCAN_LISTS_PER_SECOND, ListRateGate, isHiddenServerFolder, naturalCompare } from './FolderBrowseModel';
import { AsyncLimiter } from './TmdbModel';
import { hasSupportedVideoSuffix } from './LocalFolderRepository';
import { NetworkCredentialSession, ReadOnlyNetworkError, ReadOnlyNetworkSession } from './ReadOnlyNetworkSource';
import type { ReadOnlyNetworkEndpoint, ReadOnlyNetworkEntry, ReadOnlyNetworkSource } from './ReadOnlyNetworkSource';
import { parseWebDavAddress, WebDavCoreError } from './WebDavCore';
import { SmbNetworkSource } from './SmbNetworkSource';
import { createSystemFtpSource } from './SystemFtpSocketTransport';
import { createSystemWebDavSource } from './SystemWebDavHttpTransport';
import { WebDavPlaybackLeaseRegistry } from './WebDavPlaybackLease';
import { NetworkCopyItem, NetworkCopyManager } from './NetworkCopyManager';
import { findMatchingSubtitleNames, MAX_SIBLING_SUBTITLES, pairedSubName, subtitleFolderNames } from './LocalSubtitleDiscovery';

// .sub is listed only so a VobSub .idx can find its pair.
const SUBTITLE_FILE: RegExp = /\.(?:srt|ass|ssa|vtt|sup|idx|sub)$/i;
const SOFTWARE_FILE_RE: RegExp = /\.(?:exe|dll|msi|msp|cab|pak|uasset|so|sys|pdb|bin)$/i;
const SOFTWARE_DIR_RE: RegExp = /^(?:engine|steam|d3d12|_crack|_extras|_original files|.*_data|redist|_commonredist|binaries|node_modules)$/i;
const DIR_CACHE_TTL_MS: number = 5 * 60 * 1000;
const MAX_CACHED_SERVERS: number = 8;

interface CachedFolderView {
  readonly view: FolderView;
  readonly at: number;
}

export type ServerTestResult = 'ok' | 'auth-failed' | 'unreachable' | 'not-webdav' | 'share-not-found';
export type ServerOpenResult = 'ok' | 'needs-password' | 'unreachable' | 'not-webdav';

export const NOT_WEBDAV_MESSAGE: string = '这不是 WebDAV 地址，OpenList/AList 请在地址后加 /dav';

function notWebDav(error: Object): boolean {
  return error instanceof WebDavCoreError && error.code === 'NOT_WEBDAV';
}

function trimSlash(path: string): string {
  return path.length > 1 && path.endsWith('/') ? path.slice(0, -1) : path;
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

function deniedCredentials(error: Object): boolean {
  return (error instanceof WebDavCoreError && error.code === 'INVALID_CREDENTIALS') ||
    (error instanceof ReadOnlyNetworkError && error.code === 'INVALID_CREDENTIALS');
}

/** One-shot connection test with a typed password (nothing is stored). */
export async function testServer(server: SavedServer, password: string): Promise<ServerTestResult> {
  const source: ReadOnlyNetworkSource | undefined = sourceOf(server);
  if (source === undefined) return 'unreachable';
  let credentials: NetworkCredentialSession;
  try {
    credentials = new NetworkCredentialSession(server.username, password);
  } catch (_) {
    return 'auth-failed';
  }
  let session: ReadOnlyNetworkSession | undefined = undefined;
  try {
    session = await source.openSession(endpointOf(server), credentials);
    await source.list(session, server.path);
    return 'ok';
  } catch (error) {
    return deniedCredentials(error) ? 'auth-failed' : notWebDav(error) ? 'not-webdav' :
      error instanceof ReadOnlyNetworkError && error.code === 'SHARE_NOT_FOUND' ? 'share-not-found' : 'unreachable';
  } finally {
    try {
      if (session !== undefined) await source.close(session);
    } catch (_) {
      // a failed close must not keep the typed password alive
    } finally {
      credentials.clear();
    }
  }
}

/** Opens one saved server as a read-only folder tree. No host, user or password is ever logged here. */
export class ServerBrowser {
  progressStore?: NetworkProgressStore;
  subtitleLanguagePriority?: Array<SubtitleLanguagePreference>;
  private server: SavedServer | undefined = undefined;
  private source: ReadOnlyNetworkSource | undefined = undefined;
  private session: ReadOnlyNetworkSession | undefined = undefined;
  private credentials: NetworkCredentialSession | undefined = undefined;
  private generation: number = 0;
  private connecting: Promise<ServerOpenResult> | undefined = undefined;
  // Per-server directory caches survive close(); LRU-bounded by server count.
  private readonly dirCaches: Map<string, Map<string, CachedFolderView>> = new Map<string, Map<string, CachedFolderView>>();

  private cacheFor(serverId: string): Map<string, CachedFolderView> {
    let cache: Map<string, CachedFolderView> | undefined = this.dirCaches.get(serverId);
    if (cache === undefined) {
      cache = new Map<string, CachedFolderView>();
    } else {
      this.dirCaches.delete(serverId);
    }
    this.dirCaches.set(serverId, cache);
    while (this.dirCaches.size > MAX_CACHED_SERVERS) {
      const oldest: string | undefined = this.dirCaches.keys().next().value;
      if (oldest === undefined) break;
      this.dirCaches.delete(oldest);
    }
    return cache;
  }

  invalidateServer(serverId: string): void {
    this.dirCaches.delete(serverId);
  }

  ownsServer(id: string): boolean { return this.server?.id === id; }

  activeServer(): SavedServer | undefined { return this.server; }

  /** Adopts the server without connecting (cache-served views); the next list/lease connects lazily. */
  select(server: SavedServer): void {
    if (this.ownsServer(server.id)) return;
    void this.close();
    this.server = server;
  }

  open(server: SavedServer, probePath: string = server.path): Promise<ServerOpenResult> {
    if (this.ownsServer(server.id)) return this.ensureSession(probePath);
    const closing: Promise<void> = this.close();
    this.server = server;
    return this.ensureSession(probePath, closing);
  }

  ensureSession(path: string, closing: Promise<void> = Promise.resolve()): Promise<ServerOpenResult> {
    if (this.session !== undefined) return Promise.resolve('ok');
    if (this.connecting !== undefined) return this.connecting;
    const server: SavedServer | undefined = this.server;
    if (server === undefined) return Promise.resolve('unreachable');
    const generation: number = this.generation;
    this.connecting = closing.then((): Promise<ServerOpenResult> =>
      generation === this.generation ? this.connect(server, path, generation) : Promise.resolve('unreachable'))
      .finally((): void => { if (generation === this.generation) this.connecting = undefined; });
    return this.connecting;
  }

  peekCached(path: string): FolderView | undefined {
    const server: SavedServer | undefined = this.server;
    if (server === undefined) return undefined;
    const cache: Map<string, CachedFolderView> = this.cacheFor(server.id);
    const key: string = trimSlash(path);
    const cached: CachedFolderView | undefined = cache.get(key);
    if (cached === undefined) return undefined;
    if (Date.now() - cached.at > DIR_CACHE_TTL_MS) {
      cache.delete(key);
      return undefined;
    }
    return cached.view;
  }

  async list(path: string, maxEntries?: number, forceRefresh: boolean = false): Promise<FolderView> {
    const server: SavedServer | undefined = this.server;
    if (server === undefined) return { folders: [], videos: [], exists: false };
    if (!forceRefresh) {
      const cached: FolderView | undefined = this.peekCached(path);
      if (cached !== undefined) {
        return maxEntries !== undefined && cached.folders.length + cached.videos.length > maxEntries
          ? { folders: [], videos: [], exists: false }
          : cached;
      }
    }
    const generation: number = this.generation;
    if ((await this.ensureSession(path)) !== 'ok' || generation !== this.generation) throw new Error('NETWORK_UNREACHABLE');
    const view: FolderView = await this.read(path, maxEntries);
    if (generation !== this.generation) throw new Error('NETWORK_UNREACHABLE');
    if (view.exists) this.cacheFor(server.id).set(trimSlash(path), { view, at: Date.now() });
    return view;
  }

  private readonly posterScanLimiter: AsyncLimiter = new AsyncLimiter(2);
  private readonly scanRateGate: ListRateGate = new ListRateGate(MAX_SCAN_LISTS_PER_SECOND);

  async listChildrenOneLevel(
    prefix: string,
    folders: ReadonlyArray<FolderEntry>,
    isCurrent: () => boolean,
    onBatch: (views: Map<string, FolderView>) => void
  ): Promise<Map<string, FolderView>> {
    const result: Map<string, FolderView> = new Map<string, FolderView>();
    const generation: number = this.generation;
    if (folders.length === 0 || !isCurrent()) return result;
    let completed: number = 0;
    const visited: Set<string> = new Set<string>();
    let frontier: Array<FolderEntry> = [];
    for (const folder of folders) {
      if (!visited.has(folder.path)) {
        visited.add(folder.path);
        frontier.push(folder);
      }
    }
    let listed: number = 0;
    for (let depth: number = 1; depth <= MAX_POSTER_SCAN_DEPTH && frontier.length > 0 && isCurrent(); depth += 1) {
      const nextFrontier: Array<FolderEntry> = [];
      const tasks: Array<Promise<void>> = frontier.slice(0, MAX_POSTER_SCAN_LISTS - listed).map((folder: FolderEntry): Promise<void> =>
        this.posterScanLimiter.run(async (): Promise<void> => {
          // shortcut: unscanned or oversized subtrees stay ordinary folder cards.
          if (!isCurrent() || generation !== this.generation || listed >= MAX_POSTER_SCAN_LISTS) return;
          await this.scanRateGate.wait();
          if (!isCurrent() || generation !== this.generation) return;
          listed++;
          try {
            const childView: FolderView = await this.list(toServerAbsolute(prefix, folder.path), MAX_POSTER_SCAN_ENTRIES);
            if (!isCurrent() || generation !== this.generation) return;
            const relView: FolderView = relativeServerView(prefix, childView);
            if (!relView.exists) return;
            result.set(folder.path, relView);
            if (depth < MAX_POSTER_SCAN_DEPTH) {
              for (const sub of relView.folders) {
                if (!visited.has(sub.path)) {
                  visited.add(sub.path);
                  nextFrontier.push(sub);
                }
              }
            }
          } catch (_) {
            // An unavailable subtree stays a folder card.
          } finally {
            if (isCurrent()) {
              completed++;
              if (completed % 12 === 0) onBatch(new Map<string, FolderView>(result));
            }
          }
        })
      );
      await Promise.all(tasks);
      frontier = nextFrontier;
    }
    return result;
  }

  /** The lease owns the session afterwards; the next list() reconnects transparently. */
  leaseFor(path: string): string {
    return this.leaseForPaths([path]);
  }

  leaseForPaths(paths: ReadonlyArray<string>, subtitlePaths: ReadonlyArray<ReadonlyArray<string>> = []): string {
    const source: ReadOnlyNetworkSource | undefined = this.source;
    const session: ReadOnlyNetworkSession | undefined = this.session;
    if (source === undefined || session === undefined) throw new Error('NETWORK_SESSION_CLOSED');
    const id: string = WebDavPlaybackLeaseRegistry.create(source, session, paths, this.server?.id ?? '', subtitlePaths);
    this.source = undefined;
    this.session = undefined;
    this.credentials = undefined;
    return id;
  }

  async deleteEntry(path: string, isDirectory: boolean): Promise<void> {
    const server: SavedServer | undefined = this.server;
    if (server === undefined) throw new Error('NETWORK_SESSION_CLOSED');
    if ((await this.ensureSession(server.path)) !== 'ok' || this.server !== server) {
      throw new Error('NETWORK_SESSION_CLOSED');
    }
    const source: ReadOnlyNetworkSource | undefined = this.source;
    const session: ReadOnlyNetworkSession | undefined = this.session;
    if (source?.deleteEntry === undefined || session === undefined) throw new Error('NETWORK_DELETE_UNAVAILABLE');
    await source.deleteEntry(session, path, isDirectory);
    this.invalidateServer(server.id);
  }

  async copyEntry(path: string, name: string, isDirectory: boolean, destination: string, copy: NetworkCopyManager): Promise<void> {
    const server: SavedServer | undefined = this.server;
    if (server === undefined) throw new Error('NETWORK_SESSION_CLOSED');
    const source: ReadOnlyNetworkSource | undefined = sourceOf(server);
    if (source === undefined) throw new Error('NETWORK_SESSION_CLOSED');
    const password: string | undefined = server.username === '' ? '' : await new CredentialVault().load(server.id);
    if (password === undefined) throw new Error('NETWORK_INVALID_CREDENTIALS');
    const credentials: NetworkCredentialSession = new NetworkCredentialSession(server.username, password);
    let session: ReadOnlyNetworkSession | undefined;
    try {
      session = await source.openSession(endpointOf(server), credentials);
      await copy.run(source, session, path, name, isDirectory, destination);
    } finally {
      credentials.clear();
      if (session !== undefined) await source.close(session);
    }
  }

  async copyItems(items: ReadonlyArray<NetworkCopyItem>, destination: string, copy: NetworkCopyManager): Promise<void> {
    const server: SavedServer | undefined = this.server;
    if (server === undefined) throw new Error('NETWORK_SESSION_CLOSED');
    const source: ReadOnlyNetworkSource | undefined = sourceOf(server);
    if (source === undefined) throw new Error('NETWORK_SESSION_CLOSED');
    const password: string | undefined = server.username === '' ? '' : await new CredentialVault().load(server.id);
    if (password === undefined) throw new Error('NETWORK_INVALID_CREDENTIALS');
    const credentials: NetworkCredentialSession = new NetworkCredentialSession(server.username, password);
    let session: ReadOnlyNetworkSession | undefined;
    try {
      session = await source.openSession(endpointOf(server), credentials);
      await copy.runFiles(source, session, items, destination);
    } finally {
      credentials.clear();
      if (session !== undefined) await source.close(session);
    }
  }

  async close(): Promise<void> {
    this.generation += 1; // invalidates any connect() still in flight
    this.connecting = undefined;
    const source: ReadOnlyNetworkSource | undefined = this.source;
    const session: ReadOnlyNetworkSession | undefined = this.session;
    const credentials: NetworkCredentialSession | undefined = this.credentials;
    if (credentials !== undefined) credentials.clear();
    this.source = undefined;
    this.session = undefined;
    this.credentials = undefined;
    this.server = undefined;
    if (source !== undefined && session !== undefined) await source.close(session);
  }

  private async connect(server: SavedServer, probePath: string, generation: number): Promise<ServerOpenResult> {
    const source: ReadOnlyNetworkSource | undefined = sourceOf(server);
    if (source === undefined) return 'unreachable';
    let password: string = '';
    if (server.username.length > 0) {
      const saved: string | undefined = await new CredentialVault().load(server.id);
      if (saved === undefined || generation !== this.generation) return saved === undefined ? 'needs-password' : 'unreachable';
      password = saved;
    }
    let credentials: NetworkCredentialSession;
    try {
      credentials = new NetworkCredentialSession(server.username, password);
    } catch (_) {
      return 'needs-password';
    }
    let session: ReadOnlyNetworkSession | undefined = undefined;
    try {
      session = await source.openSession(endpointOf(server), credentials);
      await source.list(session, probePath);
    } catch (error) {
      if (session !== undefined) await source.close(session);
      credentials.clear();
      return deniedCredentials(error) ? 'needs-password' : notWebDav(error) ? 'not-webdav' : 'unreachable';
    }
    // Stale, or another connect already installed a session: keep the existing one.
    if (generation !== this.generation || this.session !== undefined) {
      await source.close(session);
      credentials.clear();
      return 'unreachable';
    }
    this.source = source;
    this.session = session;
    this.credentials = credentials;
    return 'ok';
  }

  private async read(path: string, maxEntries?: number): Promise<FolderView> {
    const source: ReadOnlyNetworkSource | undefined = this.source;
    const session: ReadOnlyNetworkSession | undefined = this.session;
    if (source === undefined || session === undefined) throw new Error('NETWORK_SESSION_CLOSED');
    const entries: ReadonlyArray<ReadOnlyNetworkEntry> = await source.list(session, path);
    if (maxEntries !== undefined && entries.length > maxEntries) return { folders: [], videos: [], exists: false };
    const self: string = trimSlash(path);
    const subtitles: Map<string, string> = new Map<string, string>();
    const folderEntries: Array<ReadOnlyNetworkEntry> = [];
    let videoCount: number = 0;
    let hasSoftwareMarker: boolean = false;
    for (const entry of entries) {
      if (trimSlash(entry.path) === self) continue;
      if (entry.isDirectory) {
        folderEntries.push(entry);
        if (SOFTWARE_DIR_RE.test(entry.name)) hasSoftwareMarker = true;
      } else if (SUBTITLE_FILE.test(entry.name)) {
        subtitles.set(entry.name, entry.path);
      } else if (hasSupportedVideoSuffix(entry.name)) {
        videoCount += 1;
      } else if (SOFTWARE_FILE_RE.test(entry.name)) {
        hasSoftwareMarker = true;
      }
    }
    if (videoCount === 0 && hasSoftwareMarker && self !== trimSlash(this.server?.path ?? '')) {
      return { folders: [], videos: [], exists: true };
    }
    const progressStore: NetworkProgressStore | undefined = this.progressStore;
    const recent: ReadonlyArray<NetworkProgressRecord> = await progressStore?.loadAll().catch((): ReadonlyArray<NetworkProgressRecord> => []) ?? [];
    const serverId: string = this.server?.id ?? '';
    const progressByKey: Map<string, NetworkProgressRecord> = new Map<string, NetworkProgressRecord>();
    for (const record of recent) progressByKey.set(record.key, record);
    const folders: Array<FolderEntry> = [];
    const videos: Array<VideoEntry> = [];
    const folderFiles: Map<string, Array<ReadOnlyNetworkEntry>> = new Map<string, Array<ReadOnlyNetworkEntry>>();
    for (const entry of entries) {
      if (trimSlash(entry.path) === self) continue;
      if (entry.isDirectory) {
        if (!isHiddenServerFolder(entry.name)) folders.push({ name: entry.name, path: entry.path, videoCount: -1 });
      }
      else if (hasSupportedVideoSuffix(entry.name)) {
        const candidates: Map<string, string> = new Map<string, string>(subtitles);
        for (const dir of subtitleFolderNames(entry.name, folderEntries.map((item: ReadOnlyNetworkEntry): string => item.name))) {
          const folder: ReadOnlyNetworkEntry | undefined = folderEntries.find((item: ReadOnlyNetworkEntry): boolean => item.name === dir);
          if (folder === undefined) continue;
          if (!folderFiles.has(folder.path)) {
            folderFiles.set(folder.path, (await source.list(session, folder.path).catch((): ReadonlyArray<ReadOnlyNetworkEntry> => []))
              .filter((item: ReadOnlyNetworkEntry): boolean => !item.isDirectory && SUBTITLE_FILE.test(item.name)));
          }
          for (const item of folderFiles.get(folder.path) ?? []) candidates.set(`${dir}/${item.name}`, item.path);
        }
        const known: Array<string> = Array.from(candidates.keys());
        const names: Array<string> = findMatchingSubtitleNames(entry.name, known, this.subtitleLanguagePriority ?? [], MAX_SIBLING_SUBTITLES,
          { folderName: self.slice(self.lastIndexOf('/') + 1), onlyVideo: videoCount === 1 });
        const subtitlePaths: Array<string> = [];
        for (const name of names) {
          subtitlePaths.push(candidates.get(name) ?? '');
          // A VobSub .idx travels with its .sub (adjacent in the list); the lease caches them under one stem.
          const pair: string | undefined = name.toLowerCase().endsWith('.idx') ? pairedSubName(name, known) : undefined;
          if (pair !== undefined) subtitlePaths.push(candidates.get(pair) ?? '');
        }
        const key: string | undefined = progressByKey.size > 0 ? await progressStore?.key(serverId, entry.path).catch((): undefined => undefined) : undefined;
        videos.push({ name: entry.name, relativePath: entry.path, size: entry.size, networkProgress: key === undefined ? undefined : progressByKey.get(key),
          subtitlePaths: subtitlePaths.filter((item: string): boolean => item.length > 0) });
      }
    }
    folders.sort((a: FolderEntry, b: FolderEntry): number => naturalCompare(a.name, b.name));
    videos.sort((a: VideoEntry, b: VideoEntry): number => naturalCompare(a.name, b.name));
    return { folders, videos, exists: true };
  }
}
