import { common } from '@kit.AbilityKit';
import { getServerProtocol, isMediaServerProtocol, SavedServer } from '../data/ServerModel';
import { CredentialVault } from '../data/CredentialVault';
import type { MediaServerContinueEntry } from '../data/UnifiedContinueModel';
import {
  MediaServerError,
  MediaServerItem,
  MediaServerItemsPage,
  MediaServerLibrary,
  MediaServerQuality
} from './MediaServerCore';
import { MediaServerClient, MediaServerItemsQuery } from './MediaServerClient';
import { copyMediaServerItemsToLocal } from './MediaServerCopy';
import { MediaServerImageCache } from './MediaServerImageCache';
import { MediaServerLeaseItem, MediaServerPlaybackLeaseRegistry } from './MediaServerPlaybackLease';
import { MediaLibraryIndex } from '../data/MediaLibraryIndex';
import {
  CachedMediaServerList,
  MEDIA_SERVER_LIST_FRESH_TTL_MS,
  isFreshTimestamp,
  mediaServerListCacheKey
} from '../data/MediaLibraryIndexModel';

const MAX_RETAINED_SERVER_SESSIONS: number = 6;

interface MediaServerSessionCache {
  server: SavedServer;
  token: string;
  libraries: ReadonlyArray<MediaServerLibrary> | undefined;
  detail: Map<string, MediaServerItem>;
  seasons: Map<string, ReadonlyArray<MediaServerItem>>;
  episodes: Map<string, ReadonlyArray<MediaServerItem>>;
}

function parseCachedItems(json: string): Array<MediaServerItem> | undefined {
  try {
    const parsed: Object = JSON.parse(json) as Object;
    return Array.isArray(parsed) ? parsed as Array<MediaServerItem> : undefined;
  } catch (_) {
    return undefined;
  }
}

function parseCachedLibraries(json: string): Array<MediaServerLibrary> | undefined {
  try {
    const parsed: Object = JSON.parse(json) as Object;
    return Array.isArray(parsed) ? parsed as Array<MediaServerLibrary> : undefined;
  } catch (_) {
    return undefined;
  }
}

export type MediaServerSortOption = 'name' | 'dateAdded' | 'premiereDate' | 'rating';

export type MediaServerOpenResult = 'ok' | 'needs-password' | 'unreachable';

export interface MediaServerStackLevel {
  readonly kind: 'library' | 'container';
  readonly id: string;
  readonly title: string;
  readonly collectionType?: string;
}

export interface MediaServerListItemsOptions {
  readonly startIndex: number;
  readonly limit: number;
  readonly searchTerm?: string;
  readonly sort?: MediaServerSortOption;
  readonly ascending?: boolean;
  readonly recursive?: boolean;
  /** Called with fresh data when a stale cached first page was returned and background revalidation succeeded. */
  readonly onRevalidated?: (result: MediaServerListItemsResult) => void;
}

export interface MediaServerListItemsResult {
  readonly items: ReadonlyArray<MediaServerItem>;
  readonly totalCount: number;
}

export function defaultMediaServerSortAscending(sort: MediaServerSortOption): boolean {
  return sort === 'name';
}

export function isMediaServerAuthError(error: Object | undefined): boolean {
  return error instanceof MediaServerError && error.code === 'INVALID_CREDENTIALS';
}

function sortByFor(sort: MediaServerSortOption): string {
  if (sort === 'dateAdded') return 'DateCreated,SortName';
  if (sort === 'premiereDate') return 'PremiereDate,ProductionYear,SortName';
  if (sort === 'rating') return 'CommunityRating,SortName';
  return 'SortName';
}

/**
 * Stateful session manager for browsing a Jellyfin / Emby server.
 * Holds the AccessToken in memory only, caches libraries/metadata per session,
 * resolves artwork through MediaServerImageCache, and creates playback leases.
 */
export class MediaServerBrowser {
  private readonly client: MediaServerClient;
  private readonly vault: CredentialVault;
  private imageCache: MediaServerImageCache | undefined;
  private currentServer: SavedServer | undefined;
  private currentToken: string = '';
  private generation: number = 0;
  private librariesCache: ReadonlyArray<MediaServerLibrary> | undefined;
  private detailCache: Map<string, MediaServerItem> = new Map<string, MediaServerItem>();
  private seasonsCache: Map<string, ReadonlyArray<MediaServerItem>> =
    new Map<string, ReadonlyArray<MediaServerItem>>();
  private episodesCache: Map<string, ReadonlyArray<MediaServerItem>> =
    new Map<string, ReadonlyArray<MediaServerItem>>();
  private readonly sessions: Map<string, MediaServerSessionCache> = new Map<string, MediaServerSessionCache>();
  private searchTimer: number = -1;

  constructor(cacheDir?: string, client?: MediaServerClient, vault?: CredentialVault) {
    this.client = client ?? new MediaServerClient();
    this.vault = vault ?? new CredentialVault();
    if (cacheDir !== undefined && cacheDir.length > 0) {
      this.imageCache = new MediaServerImageCache(cacheDir, this.client);
    }
  }

  setCacheDir(cacheDir: string): void {
    if (cacheDir.length > 0) {
      this.imageCache = new MediaServerImageCache(cacheDir, this.client);
    }
  }

  activeServer(): SavedServer | undefined {
    return this.currentServer;
  }

  ownsServer(serverId: string): boolean {
    return this.currentServer?.id === serverId && this.currentToken.length > 0;
  }

  async open(server: SavedServer): Promise<MediaServerOpenResult> {
    const gen: number = ++this.generation;
    this.stashCurrentSession();
    const retained: MediaServerSessionCache | undefined = this.sessions.get(server.id);
    if (retained !== undefined) {
      this.sessions.delete(server.id);
      if (JSON.stringify(retained.server) === JSON.stringify(server) && retained.token.length > 0) {
        this.currentServer = retained.server;
        this.currentToken = retained.token;
        this.librariesCache = retained.libraries;
        this.detailCache = retained.detail;
        this.seasonsCache = retained.seasons;
        this.episodesCache = retained.episodes;
        return 'ok';
      }
    }
    const userId: string | undefined = server.serverUserId;
    if (userId === undefined || userId.trim().length === 0) {
      return 'needs-password';
    }
    const token: string | undefined = await this.vault.load(server.id);
    if (gen !== this.generation) {
      return 'unreachable';
    }
    if (token === undefined || token.trim().length === 0) {
      return 'needs-password';
    }
    try {
      const libraries: ReadonlyArray<MediaServerLibrary> = await this.client.listLibraries(server, token);
      if (gen !== this.generation) {
        return 'unreachable';
      }
      this.currentServer = server;
      this.currentToken = token;
      this.librariesCache = libraries;
      void this.saveCachedList(server.id, 'libraries', '', '', '', JSON.stringify(libraries), libraries.length);
      return 'ok';
    } catch (error) {
      if (gen !== this.generation) {
        return 'unreachable';
      }
      if (isMediaServerAuthError(error as Object)) {
        return 'needs-password';
      }
      return 'unreachable';
    }
  }

  async listLibraries(forceRefresh: boolean = false): Promise<ReadonlyArray<MediaServerLibrary>> {
    const server: SavedServer = this.requireServer('listLibraries');
    const token: string = this.currentToken;
    if (!forceRefresh && this.librariesCache !== undefined) {
      return this.librariesCache;
    }
    if (!forceRefresh) {
      const cached: CachedMediaServerList | undefined = await this.loadCachedList(server.id, 'libraries', '', '', '');
      const libs: Array<MediaServerLibrary> | undefined =
        cached !== undefined ? parseCachedLibraries(cached.itemsJson) : undefined;
      if (cached !== undefined && libs !== undefined && this.currentServer?.id === server.id) {
        this.librariesCache = libs;
        if (!isFreshTimestamp(cached.updatedAt, MEDIA_SERVER_LIST_FRESH_TTL_MS)) {
          void this.fetchLibraries(server, token, false).catch((): void => {});
        }
        return libs;
      }
    }
    return this.fetchLibraries(server, token, true);
  }

  private async fetchLibraries(server: SavedServer, token: string, rethrow: boolean): Promise<ReadonlyArray<MediaServerLibrary>> {
    try {
      const libs: ReadonlyArray<MediaServerLibrary> = await this.client.listLibraries(server, token);
      if (this.currentServer?.id === server.id) {
        this.librariesCache = libs;
      }
      void this.saveCachedList(server.id, 'libraries', '', '', '', JSON.stringify(libs), libs.length);
      return libs;
    } catch (error) {
      this.handleAuthFailure(error as Object);
      if (rethrow) {
        throw error instanceof Error ? error : new Error('MEDIA_SERVER_ERROR');
      }
      return [];
    }
  }

  private async loadCachedList(
    serverId: string, kind: string, parentId: string, sortKey: string, queryKey: string
  ): Promise<CachedMediaServerList | undefined> {
    try {
      return await MediaLibraryIndex.shared().loadMediaServerList(
        mediaServerListCacheKey(serverId, kind, parentId, sortKey, queryKey));
    } catch (_) {
      return undefined;
    }
  }

  private async saveCachedList(
    serverId: string, kind: string, parentId: string, sortKey: string, queryKey: string,
    itemsJson: string, totalCount: number
  ): Promise<void> {
    try {
      await MediaLibraryIndex.shared().saveMediaServerList({
        cacheKey: mediaServerListCacheKey(serverId, kind, parentId, sortKey, queryKey),
        serverId: serverId,
        kind: kind,
        parentId: parentId,
        sortKey: sortKey,
        queryKey: queryKey,
        itemsJson: itemsJson,
        totalCount: totalCount,
        updatedAt: Date.now()
      });
    } catch (_) {
      // Cache is best-effort.
    }
  }

  async listItems(
    parentId: string,
    options: MediaServerListItemsOptions,
    forceRefresh: boolean = false
  ): Promise<MediaServerListItemsResult> {
    const server: SavedServer = this.requireServer('listItems');
    const token: string = this.currentToken;
    const sort: MediaServerSortOption = options.sort ?? 'name';
    const ascending: boolean = options.ascending ?? defaultMediaServerSortAscending(sort);
    const trimmedSearch: string | undefined =
      options.searchTerm !== undefined && options.searchTerm.trim().length > 0 ? options.searchTerm.trim() : undefined;
    const query: MediaServerItemsQuery = {
      parentId: parentId,
      startIndex: options.startIndex,
      limit: options.limit,
      searchTerm: trimmedSearch,
      sortBy: sortByFor(sort),
      sortOrder: ascending ? 'Ascending' : 'Descending',
      recursive: options.recursive ?? (trimmedSearch !== undefined ? true : undefined)
    };
    const cacheable: boolean = options.startIndex === 0 && trimmedSearch === undefined;
    const sortKey: string = `${sort}|${ascending ? 1 : 0}|${options.recursive === undefined ? '' : (options.recursive ? 1 : 0)}|${options.limit}`;
    if (cacheable && !forceRefresh) {
      const cached: CachedMediaServerList | undefined = await this.loadCachedList(server.id, 'items', parentId, sortKey, '');
      const cachedItems: Array<MediaServerItem> | undefined =
        cached !== undefined ? parseCachedItems(cached.itemsJson) : undefined;
      if (cached !== undefined && cachedItems !== undefined && this.currentServer?.id === server.id) {
        if (!isFreshTimestamp(cached.updatedAt, MEDIA_SERVER_LIST_FRESH_TTL_MS)) {
          const onRevalidated: ((result: MediaServerListItemsResult) => void) | undefined = options.onRevalidated;
          void this.fetchItemsPage(server, token, query, parentId, sortKey, true).then(
            (fresh: MediaServerListItemsResult | undefined): void => {
              if (fresh !== undefined && onRevalidated !== undefined) {
                onRevalidated(fresh);
              }
            });
        }
        return { items: cachedItems, totalCount: cached.totalCount };
      }
    }
    const page: MediaServerListItemsResult | undefined =
      await this.fetchItemsPage(server, token, query, parentId, sortKey, !cacheable ? undefined : false);
    return page as MediaServerListItemsResult;
  }

  /** save: true/false = persist first page, undefined = no caching. Throws unless swallow is true (background). */
  private async fetchItemsPage(
    server: SavedServer,
    token: string,
    query: MediaServerItemsQuery,
    parentId: string,
    sortKey: string,
    background: boolean | undefined
  ): Promise<MediaServerListItemsResult | undefined> {
    try {
      const page: MediaServerItemsPage = await this.client.listItems(server, token, query);
      if (background !== undefined) {
        void this.saveCachedList(server.id, 'items', parentId, sortKey, '', JSON.stringify(page.items), page.totalCount);
      }
      return { items: page.items, totalCount: page.totalCount };
    } catch (error) {
      this.handleAuthFailure(error as Object);
      if (background === true) {
        return undefined;
      }
      throw error instanceof Error ? error : new Error('MEDIA_SERVER_ERROR');
    }
  }

  async getItem(itemId: string, forceRefresh: boolean = false): Promise<MediaServerItem> {
    const server: SavedServer = this.requireServer('getItem');
    const token: string = this.currentToken;
    if (!forceRefresh) {
      const cached: MediaServerItem | undefined = this.detailCache.get(itemId);
      if (cached !== undefined) {
        return cached;
      }
    }
    try {
      const item: MediaServerItem = await this.client.getItem(server, token, itemId);
      if (this.currentServer?.id === server.id) {
        this.detailCache.set(itemId, item);
      }
      return item;
    } catch (error) {
      this.handleAuthFailure(error as Object);
      throw error instanceof Error ? error : new Error('MEDIA_SERVER_ERROR');
    }
  }

  async listSeasons(seriesId: string, forceRefresh: boolean = false): Promise<ReadonlyArray<MediaServerItem>> {
    const server: SavedServer = this.requireServer('listSeasons');
    const token: string = this.currentToken;
    if (!forceRefresh) {
      const cached: ReadonlyArray<MediaServerItem> | undefined = this.seasonsCache.get(seriesId);
      if (cached !== undefined) {
        return cached;
      }
    }
    try {
      const seasons: ReadonlyArray<MediaServerItem> = await this.client.listSeasons(server, token, seriesId);
      if (this.currentServer?.id === server.id) {
        this.seasonsCache.set(seriesId, seasons);
      }
      return seasons;
    } catch (error) {
      this.handleAuthFailure(error as Object);
      throw error instanceof Error ? error : new Error('MEDIA_SERVER_ERROR');
    }
  }

  async listEpisodes(
    seriesId: string,
    seasonId: string,
    forceRefresh: boolean = false
  ): Promise<ReadonlyArray<MediaServerItem>> {
    const server: SavedServer = this.requireServer('listEpisodes');
    const token: string = this.currentToken;
    const key: string = `${seriesId}|${seasonId}`;
    if (!forceRefresh) {
      const cached: ReadonlyArray<MediaServerItem> | undefined = this.episodesCache.get(key);
      if (cached !== undefined) {
        return cached;
      }
    }
    try {
      const episodes: ReadonlyArray<MediaServerItem> = await this.client.listEpisodes(server, token, seriesId, seasonId);
      if (this.currentServer?.id === server.id) {
        this.episodesCache.set(key, episodes);
      }
      return episodes;
    } catch (error) {
      this.handleAuthFailure(error as Object);
      throw error instanceof Error ? error : new Error('MEDIA_SERVER_ERROR');
    }
  }

  async setPlayed(itemId: string, played: boolean): Promise<void> {
    const server: SavedServer = this.requireServer('setPlayed');
    const token: string = this.currentToken;
    try {
      await this.client.setPlayed(server, token, itemId, played);
      this.detailCache.delete(itemId);
      this.seasonsCache.clear();
      this.episodesCache.clear();
    } catch (error) {
      this.handleAuthFailure(error as Object);
      throw error instanceof Error ? error : new Error('MEDIA_SERVER_ERROR');
    }
  }

  peekImagePath(
    itemId: string,
    kind: 'Primary' | 'Backdrop' | 'Thumb',
    maxWidth: number,
    tag?: string,
    serverId?: string
  ): string | undefined {
    const targetServerId: string | undefined = serverId !== undefined && serverId.length > 0
      ? serverId
      : this.currentServer?.id;
    const cache: MediaServerImageCache | undefined = this.imageCache;
    if (targetServerId === undefined || cache === undefined) {
      return undefined;
    }
    return cache.peek(targetServerId, itemId, kind, maxWidth, tag);
  }

  async resolveImage(
    itemId: string,
    kind: 'Primary' | 'Backdrop' | 'Thumb',
    maxWidth: number,
    tag?: string
  ): Promise<string | undefined> {
    const server: SavedServer | undefined = this.currentServer;
    const cache: MediaServerImageCache | undefined = this.imageCache;
    if (server === undefined || this.currentToken.length === 0 || cache === undefined) {
      return undefined;
    }
    return cache.resolve(server, this.currentToken, itemId, kind, maxWidth, tag);
  }

  createLease(items: ReadonlyArray<MediaServerLeaseItem>, bufferMb?: number, quality?: MediaServerQuality): string {
    const server: SavedServer = this.requireServer('createLease');
    return MediaServerPlaybackLeaseRegistry.create(server, this.currentToken, items, bufferMb, quality);
  }

  async copyItemsToLocal(
    context: common.UIAbilityContext,
    items: ReadonlyArray<MediaServerItem>,
    destinationDirPath: string,
    ownerKey?: string
  ): Promise<void> {
    const server: SavedServer = this.requireServer('copyItemsToLocal');
    const token: string = this.currentToken;
    try {
      await copyMediaServerItemsToLocal(context, server, token, items, destinationDirPath, this.client, ownerKey);
    } catch (error) {
      this.handleAuthFailure(error as Object);
      throw error instanceof Error ? error : new Error('MEDIA_SERVER_COPY_FAILED');
    }
  }

  scheduleSearch(delayMs: number, callback: () => void): void {
    this.cancelSearch();
    this.searchTimer = setTimeout((): void => {
      this.searchTimer = -1;
      callback();
    }, delayMs);
  }

  cancelSearch(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  /** Releases the active session but retains its caches (LRU, max 6 servers) for fast re-entry. */
  close(): void {
    this.cancelSearch();
    this.generation += 1;
    this.stashCurrentSession();
  }

  /** Drops all retained state for a server (call on server edit/delete or forced re-login). */
  invalidateServer(serverId: string): void {
    this.sessions.delete(serverId);
    if (this.currentServer?.id === serverId) {
      this.generation += 1;
      this.clearSessionState();
    }
    this.imageCache?.clear();
    try {
      MediaLibraryIndex.shared().clearMediaServerViewState(serverId);
    } catch (_) {
      // Best-effort.
    }
  }

  private stashCurrentSession(): void {
    const server: SavedServer | undefined = this.currentServer;
    if (server !== undefined && this.currentToken.length > 0) {
      this.sessions.delete(server.id);
      this.sessions.set(server.id, {
        server: server,
        token: this.currentToken,
        libraries: this.librariesCache,
        detail: this.detailCache,
        seasons: this.seasonsCache,
        episodes: this.episodesCache
      });
      while (this.sessions.size > MAX_RETAINED_SERVER_SESSIONS) {
        const keys: Array<string> = Array.from(this.sessions.keys());
        if (keys.length === 0) break;
        this.sessions.delete(keys[0]);
      }
    }
    this.currentServer = undefined;
    this.currentToken = '';
    this.librariesCache = undefined;
    this.detailCache = new Map<string, MediaServerItem>();
    this.seasonsCache = new Map<string, ReadonlyArray<MediaServerItem>>();
    this.episodesCache = new Map<string, ReadonlyArray<MediaServerItem>>();
  }

  private clearSessionState(): void {
    this.currentServer = undefined;
    this.currentToken = '';
    this.librariesCache = undefined;
    this.detailCache.clear();
    this.seasonsCache.clear();
    this.episodesCache.clear();
  }

  private requireServer(operation: string): SavedServer {
    if (this.currentServer === undefined || this.currentToken.length === 0) {
      throw new MediaServerError('INVALID_CREDENTIALS', operation);
    }
    return this.currentServer;
  }

  private handleAuthFailure(error: Object | undefined): void {
    if (isMediaServerAuthError(error)) {
      if (this.currentServer !== undefined) {
        this.sessions.delete(this.currentServer.id);
      }
      this.currentToken = '';
    }
  }
}

const RESUME_TIMEOUT_MS: number = 3000;
const RESUME_LIMIT: number = 12;
const RESUME_THUMB_WIDTH: number = 480;

export function formatMediaServerContinueTitle(item: MediaServerItem): string {
  if (item.type !== 'Episode') return item.name;
  const parts: Array<string> = [];
  if (item.seriesName !== undefined && item.seriesName.trim().length > 0) {
    parts.push(item.seriesName.trim());
  }
  if (item.parentIndexNumber !== undefined && item.indexNumber !== undefined) {
    const s: string = String(item.parentIndexNumber).padStart(2, '0');
    const e: string = String(item.indexNumber).padStart(2, '0');
    parts.push(`S${s}E${e}`);
  } else if (item.indexNumber !== undefined) {
    parts.push(`E${String(item.indexNumber).padStart(2, '0')}`);
  }
  if (item.name.trim().length > 0) {
    parts.push(item.name.trim());
  }
  return parts.length > 0 ? parts.join(' ') : item.name;
}

interface MediaServerResumeThumbTarget {
  readonly server: SavedServer;
  readonly token: string;
  readonly item: MediaServerItem;
}

/** Silently loads /Items/Resume from all configured Jellyfin/Emby servers in parallel (3s per-server timeout). */
export async function loadMediaServerContinueEntries(
  cacheDir: string,
  servers: ReadonlyArray<SavedServer>,
  isCurrent: () => boolean,
  onEntries: (entries: Array<MediaServerContinueEntry>) => void
): Promise<void> {
  const mediaServers: Array<SavedServer> = servers.filter((s: SavedServer): boolean =>
    isMediaServerProtocol(getServerProtocol(s)) && s.serverUserId !== undefined && s.serverUserId.trim().length > 0);
  if (mediaServers.length === 0) return;

  const client: MediaServerClient = new MediaServerClient();
  const vault: CredentialVault = new CredentialVault();
  const thumbTargets: Array<MediaServerResumeThumbTarget> = [];
  const entries: Array<MediaServerContinueEntry> = [];

  await Promise.all(mediaServers.map(async (server: SavedServer): Promise<void> => {
    try {
      const token: string | undefined = await vault.load(server.id);
      if (token === undefined || token.trim().length === 0 || !isCurrent()) return;
      const items: ReadonlyArray<MediaServerItem> =
        await client.listResume(server, token, RESUME_LIMIT, RESUME_TIMEOUT_MS);
      if (!isCurrent()) return;
      const sourceKind: 'jellyfin' | 'emby' = getServerProtocol(server) === 'emby' ? 'emby' : 'jellyfin';
      const now: number = Date.now();
      for (let i: number = 0; i < items.length; i++) {
        const item: MediaServerItem = items[i];
        entries.push({
          sourceKind,
          serverId: server.id,
          itemId: item.id,
          title: formatMediaServerContinueTitle(item),
          subtitle: item.type === 'Episode' ? item.name : undefined,
          positionMs: item.userData.playbackPositionMs,
          durationMs: item.runTimeMs,
          updatedAtMs: item.userData.lastPlayedAtMs ?? (now - i),
          completed: item.userData.played
        });
        if (item.primaryImageTag !== undefined || item.backdropImageTag !== undefined) {
          thumbTargets.push({ server, token, item });
        }
      }
    } catch (_) {
      // Silent per-server failure: never block or toast on Home.
    }
  }));

  if (!isCurrent() || entries.length === 0) return;
  onEntries(entries.slice());

  if (cacheDir.length === 0 || thumbTargets.length === 0) return;
  const imageCache: MediaServerImageCache = new MediaServerImageCache(cacheDir, client);
  const thumbMap: Map<string, string> = new Map<string, string>();
  await Promise.all(thumbTargets.map(async (target: MediaServerResumeThumbTarget): Promise<void> => {
    if (!isCurrent()) return;
    const item: MediaServerItem = target.item;
    const preferPrimary: boolean = item.type === 'Episode' && item.primaryImageTag !== undefined;
    const kind: 'Primary' | 'Backdrop' = preferPrimary
      ? 'Primary'
      : (item.backdropImageTag !== undefined ? 'Backdrop' : 'Primary');
    const tag: string | undefined = kind === 'Primary' ? item.primaryImageTag : item.backdropImageTag;
    const path: string | undefined = await imageCache.resolve(target.server, target.token, item.id, kind, RESUME_THUMB_WIDTH, tag)
      .catch((): undefined => undefined);
    if (path !== undefined && isCurrent()) {
      thumbMap.set(`${target.server.id}:${item.id}`, path);
    }
  }));

  if (!isCurrent() || thumbMap.size === 0) return;
  const withThumbs: Array<MediaServerContinueEntry> = entries.map((entry: MediaServerContinueEntry): MediaServerContinueEntry => {
    const thumbPath: string | undefined = thumbMap.get(`${entry.serverId}:${entry.itemId}`);
    if (thumbPath === undefined) return entry;
    return {
      sourceKind: entry.sourceKind,
      serverId: entry.serverId,
      itemId: entry.itemId,
      title: entry.title,
      subtitle: entry.subtitle,
      thumbPath,
      positionMs: entry.positionMs,
      durationMs: entry.durationMs,
      updatedAtMs: entry.updatedAtMs,
      completed: entry.completed
    };
  });
  onEntries(withThumbs);
}
