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
  private readonly detailCache: Map<string, MediaServerItem> = new Map<string, MediaServerItem>();
  private readonly seasonsCache: Map<string, ReadonlyArray<MediaServerItem>> =
    new Map<string, ReadonlyArray<MediaServerItem>>();
  private readonly episodesCache: Map<string, ReadonlyArray<MediaServerItem>> =
    new Map<string, ReadonlyArray<MediaServerItem>>();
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
    this.clearSessionState();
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
    try {
      const libs: ReadonlyArray<MediaServerLibrary> = await this.client.listLibraries(server, token);
      if (this.currentServer?.id === server.id) {
        this.librariesCache = libs;
      }
      return libs;
    } catch (error) {
      this.handleAuthFailure(error as Object);
      throw error instanceof Error ? error : new Error('MEDIA_SERVER_ERROR');
    }
  }

  async listItems(parentId: string, options: MediaServerListItemsOptions): Promise<MediaServerListItemsResult> {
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
    try {
      const page: MediaServerItemsPage = await this.client.listItems(server, token, query);
      return { items: page.items, totalCount: page.totalCount };
    } catch (error) {
      this.handleAuthFailure(error as Object);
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
    destinationDirPath: string
  ): Promise<void> {
    const server: SavedServer = this.requireServer('copyItemsToLocal');
    const token: string = this.currentToken;
    try {
      await copyMediaServerItemsToLocal(context, server, token, items, destinationDirPath, this.client);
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

  close(): void {
    this.cancelSearch();
    this.generation += 1;
    this.clearSessionState();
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
