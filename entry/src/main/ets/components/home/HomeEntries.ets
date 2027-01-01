import { PlaybackHistoryLoadResult, PlaybackHistoryStore } from '../../data/PlaybackHistory';
import { display, promptAction, UIContext } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { LocalFolderRepository, PickedLocalFolder } from '../../media/LocalFolderRepository';
import { SidebarEntry } from './FloatingSidebar';
import { VideoTileInfo } from './FolderContent';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { SavedServer, serverProtocolLabel } from '../../data/ServerModel';
import { PlaybackHistoryRecord } from '../../data/PlaybackHistoryModel';
import { AppPreferences, BrowseLocation } from '../../data/PreferencesModel';
import { buildChildFolderViews, ChildFolderSnapshotEntry, defaultAscending, FolderView, sortVideos, VideoEntry } from '../../media/FolderBrowseModel';
import { MediaItem } from '../../media/MediaItem';
import { WebDavPlaybackLeaseRegistry } from '../../media/WebDavPlaybackLease';
import { baseName, formatTileDuration, tileAudioBadge, tileBadge, tileMetaCaption } from '../../data/HomePageModel';
import { buildPosterContinueTitleLookup, EMPTY_POSTER_TITLE_LOOKUP, formatContinueEntryCaption, PosterContinueTitleLookup, resolveContinuePosterTitle } from '../../data/ContinueTitleModel';
import { MediaFacts } from '../../data/MediaInfoModel';
import { BtProgressStore } from '../../data/BtProgressStore';
import { VodProgressStore } from '../../data/VodProgressStore';
import { NetworkProgressStore } from '../../data/NetworkProgressStore';
import { BtProgressEntry, MediaServerContinueEntry, mergeContinueWatching, NetworkProgressEntry, UnifiedContinueItem, VodProgressRecord } from '../../data/UnifiedContinueModel';
import { loadMediaServerContinueEntries } from '../../media/MediaServerBrowser';
import { IndexedPosterLayoutSummary, MediaLibraryIndex } from '../../data/MediaLibraryIndex';
import { CachedDirRecord, folderViewFingerprint, isFreshTimestamp, SERVER_DIR_FRESH_TTL_MS } from '../../data/MediaLibraryIndexModel';
import { PosterLayoutSnapshot } from '../../data/PosterLayoutCache';
import type { ServerReachability } from '../../media/ServerStatusModel';
export { canUseMaterial, immersiveMenuMaterial } from '../GlassSurface';
export { checkAutoAppUpdate } from '../../media/AppUpdateService';
export { createServerStatusMonitor } from '../../media/ServerStatusProbe';
export { ServerStatusTracker } from '../../media/ServerStatusModel';

export interface HomeFolderEntries {
  readonly view: FolderView;
  readonly childViews: Map<string, FolderView>;
  readonly tiles: Array<VideoTileInfo>;
}

export function homeFolderEntries(raw: FolderView, location: BrowseLocation | undefined, paths: Array<string>,
  settings: AppPreferences, recordFor: (path: string) => PlaybackHistoryRecord | undefined,
  facts: Map<string, MediaFacts>, mediaIdFor: (path: string) => string): HomeFolderEntries {
  const local: boolean = location?.kind === 'local';
  const field: 'name' | 'recent' = local && settings.sortField === 'recent' ? 'recent' : 'name';
  const videos: Array<VideoEntry> = sortVideos(raw.videos, field, settings.sortAscending ?? defaultAscending(field),
    (path: string): number | undefined => recordFor(path)?.lastPlayedAtMs);
  const wantsPosterChildren: boolean = local && settings.homeLayout === 'poster' && (settings.posterWallEnabled ?? false);
  const childMap: Map<string, FolderView> = wantsPosterChildren ? buildChildFolderViews(paths, raw.folders) : new Map<string, FolderView>();
  const localChildEntries: Array<ChildFolderSnapshotEntry> | undefined = wantsPosterChildren ? [] : undefined;
  if (localChildEntries !== undefined) {
    childMap.forEach((childView: FolderView, childPath: string): void => {
      localChildEntries.push({ path: childPath, view: childView });
    });
  }
  return {
    view: {
      folders: raw.folders,
      videos,
      exists: raw.exists,
      dirPath: local ? (location?.path ?? '') : undefined,
      localChildEntries
    },
    childViews: childMap,
    tiles: buildTiles(videos, recordFor, local ? facts : undefined, mediaIdFor)
  };
}

let cachedPosterTitleFingerprint: string = '';
let cachedPosterTitleLookup: PosterContinueTitleLookup | undefined = undefined;

// Display data for the sidebar, the narrow lists and the tiles, built from the page's state.
export async function loadHomeHistory(context: common.UIAbilityContext, history: PlaybackHistoryStore,
  network: NetworkProgressStore, servers?: ReadonlyArray<SavedServer>): Promise<HomeHistory> {
  const local: Promise<PlaybackHistoryLoadResult> = history.load();
  const remote: Promise<Array<NetworkProgressEntry>> = network.loadContinueEntries().catch((): Array<NetworkProgressEntry> => []);
  const bt: Promise<Array<BtProgressEntry>> = new BtProgressStore(context).loadAll().catch((): Array<BtProgressEntry> => []);
  const vod: Promise<Array<VodProgressRecord>> = new VodProgressStore(context).loadAll().catch((): Array<VodProgressRecord> => []);
  const records: Array<PlaybackHistoryRecord> = ((await local).records ?? []).slice();
  const remoteEntries: Array<NetworkProgressEntry> = await remote;
  const btEntries: Array<BtProgressEntry> = await bt;
  const vodEntries: Array<VodProgressRecord> = await vod;
  let baseLookup: PosterContinueTitleLookup = EMPTY_POSTER_TITLE_LOOKUP;
  if (records.length > 0 || remoteEntries.length > 0) {
    const layouts: Array<IndexedPosterLayoutSummary> = await ensureLibraryIndexReady()
      .then((): Promise<Array<IndexedPosterLayoutSummary>> => MediaLibraryIndex.shared().listAllPosterLayoutSummaries())
      .catch((): Array<IndexedPosterLayoutSummary> => []);
    const fingerprint: string = layouts.map((s: IndexedPosterLayoutSummary): string =>
      `${s.rootId}|${s.groupsJson.length}|${s.titlesJson.length}`).join(';');
    if (cachedPosterTitleLookup !== undefined && fingerprint === cachedPosterTitleFingerprint) {
      baseLookup = cachedPosterTitleLookup;
    } else {
      baseLookup = buildPosterContinueTitleLookup(layouts);
      cachedPosterTitleFingerprint = fingerprint;
      cachedPosterTitleLookup = baseLookup;
    }
  }
  const networkPaths: Map<string, string> = new Map<string, string>();
  for (const entry of remoteEntries) {
    if (entry.remotePath !== undefined && entry.remotePath.length > 0) networkPaths.set(entry.key, entry.remotePath);
  }
  const serverPrefixes: Map<string, string> = new Map<string, string>();
  if (servers !== undefined) {
    for (const server of servers) {
      if (server.path.length > 0) serverPrefixes.set(server.id, server.path);
    }
  }
  const posterTitles: PosterContinueTitleLookup = networkPaths.size > 0 || serverPrefixes.size > 0
    ? { byKey: baseLookup.byKey, networkPaths, serverPrefixes }
    : baseLookup;
  return {
    records,
    network: remoteEntries,
    bt: btEntries,
    vod: vodEntries,
    posterTitles,
    items: mergeContinueWatching(records, remoteEntries, btEntries, undefined, undefined, vodEntries)
  };
}

export interface HomeHistory {
  readonly records: Array<PlaybackHistoryRecord>;
  readonly network: Array<NetworkProgressEntry>;
  readonly bt: Array<BtProgressEntry>;
  readonly vod?: Array<VodProgressRecord>;
  readonly posterTitles: PosterContinueTitleLookup;
  readonly items: Array<UnifiedContinueItem>;
}

export function loadMediaServerHistory(cacheDir: string, servers: ReadonlyArray<SavedServer>, base: HomeHistory,
  isCurrent: () => boolean, onMerged: (items: Array<UnifiedContinueItem>) => void): Promise<void> {
  return loadMediaServerContinueEntries(cacheDir, servers, isCurrent, (entries: Array<MediaServerContinueEntry>): void => {
    if (isCurrent()) onMerged(mergeContinueWatching(base.records, base.network, base.bt, undefined, entries, base.vod));
  });
}

function isMediaServerContinue(item: UnifiedContinueItem): boolean {
  return item.sourceKind === 'jellyfin' || item.sourceKind === 'emby';
}

export async function removeContinueItem(item: UnifiedContinueItem, context: common.UIAbilityContext,
  history: PlaybackHistoryStore, network: NetworkProgressStore): Promise<void> {
  if (isMediaServerContinue(item)) return;
  if (item.networkKey !== undefined) await network.remove(item.networkKey);
  else if (item.btInfoHash !== undefined && item.btFileIndex !== undefined) {
    await new BtProgressStore(context).remove(item.btInfoHash, item.btFileIndex);
  } else if (item.sourceKind === 'vod' && item.vodWorkKey !== undefined) {
    await new VodProgressStore(context).remove(item.vodWorkKey, item.vodEpisodeLabel ?? '', item.vodSeasonNumber);
  } else if ((await history.remove(item.id)).status !== 'saved') throw new Error('HISTORY_REMOVE_FAILED');
}

export async function clearContinueItems(items: ReadonlyArray<UnifiedContinueItem>, context: common.UIAbilityContext,
  history: PlaybackHistoryStore, network: NetworkProgressStore): Promise<void> {
  for (const item of items) {
    if (isMediaServerContinue(item)) continue;
    await removeContinueItem(item, context, history, network);
  }
}

export function continueEntries(records: ReadonlyArray<UnifiedContinueItem>, facts: ReadonlyMap<string, MediaFacts>,
  frames: ReadonlyMap<string, string>, posterTitles?: PosterContinueTitleLookup): Array<SidebarEntry> {
  return records.map((item: UnifiedContinueItem): SidebarEntry => {
    const uri: string | undefined = item.localUri;
    const badge: string = item.sourceKind === 'local' ? '' :
      item.sourceKind === 'webdav' ? 'WebDAV' :
      item.sourceKind === 'jellyfin' ? 'Jellyfin' :
      item.sourceKind === 'emby' ? 'Emby' :
      item.sourceKind === 'vod' ? '在线' : item.sourceKind.toUpperCase();
    const caption = formatContinueEntryCaption(item, resolveContinuePosterTitle(posterTitles, item));
    const entry: SidebarEntry = { id: item.id, title: caption.title, badge, detail: caption.detail, removable: !isMediaServerContinue(item),
      thumbPath: uri === undefined ? undefined : frames.get(uri) ?? facts.get(uri)?.thumbPath, progress: item.progress };
    if (entry.thumbPath === undefined && item.thumbPath !== undefined) entry.thumbPath = item.thumbPath;
    return entry;
  });
}

export function folderEntries(folders: ReadonlyArray<SavedLocalFolder>, counts: ReadonlyMap<string, number>): Array<SidebarEntry> {
  return folders.map((f: SavedLocalFolder): SidebarEntry =>
    ({ id: f.uri, title: f.title, needsReauth: f.status === 'authorization-lost', count: counts.get(f.uri) }));
}

export function serverEntries(servers: ReadonlyArray<SavedServer>,
  statuses?: ReadonlyMap<string, ServerReachability>): Array<SidebarEntry> {
  return servers.map((s: SavedServer): SidebarEntry => ({
    id: s.id,
    title: s.name,
    detail: serverProtocolLabel(s),
    status: statuses?.get(s.id)
  }));
}

export class SidebarEntriesCache {
  private lastRecent: ReadonlyArray<UnifiedContinueItem> | undefined = undefined;
  private lastFactsSize: number = -1;
  private lastFramesSize: number = -1;
  private lastPosterTitles: PosterContinueTitleLookup | undefined = undefined;
  private cachedContinue: Array<SidebarEntry> = [];
  private lastFolders: ReadonlyArray<SavedLocalFolder> | undefined = undefined;
  private lastCounts: ReadonlyMap<string, number> | undefined = undefined;
  private cachedFolders: Array<SidebarEntry> = [];
  private lastServers: ReadonlyArray<SavedServer> | undefined = undefined;
  private lastStatuses: ReadonlyMap<string, ServerReachability> | undefined = undefined;
  private lastStatusRevision: number = -1;
  private cachedServers: Array<SidebarEntry> = [];

  continueItems(records: ReadonlyArray<UnifiedContinueItem>, facts: ReadonlyMap<string, MediaFacts>,
    frames: ReadonlyMap<string, string>, posterTitles?: PosterContinueTitleLookup): Array<SidebarEntry> {
    if (records.length === 0 && this.cachedContinue.length === 0 && this.lastRecent !== undefined) {
      return this.cachedContinue;
    }
    if (records === this.lastRecent && facts.size === this.lastFactsSize && frames.size === this.lastFramesSize &&
      posterTitles === this.lastPosterTitles) {
      return this.cachedContinue;
    }
    this.lastRecent = records;
    this.lastFactsSize = facts.size;
    this.lastFramesSize = frames.size;
    this.lastPosterTitles = posterTitles;
    this.cachedContinue = continueEntries(records, facts, frames, posterTitles);
    return this.cachedContinue;
  }

  folders(saved: ReadonlyArray<SavedLocalFolder>, counts: ReadonlyMap<string, number>): Array<SidebarEntry> {
    if (saved === this.lastFolders && counts === this.lastCounts) return this.cachedFolders;
    this.lastFolders = saved;
    this.lastCounts = counts;
    this.cachedFolders = folderEntries(saved, counts);
    return this.cachedFolders;
  }

  servers(saved: ReadonlyArray<SavedServer>, statuses?: ReadonlyMap<string, ServerReachability>,
    statusRevision?: number): Array<SidebarEntry> {
    const rev: number = statusRevision ?? -1;
    if (saved === this.lastServers && rev === this.lastStatusRevision &&
      (rev >= 0 || statuses === this.lastStatuses)) {
      return this.cachedServers;
    }
    this.lastServers = saved;
    this.lastStatuses = statuses;
    this.lastStatusRevision = rev;
    this.cachedServers = serverEntries(saved, statuses);
    return this.cachedServers;
  }
}

export function rootTitle(loc: BrowseLocation | undefined, folders: ReadonlyArray<SavedLocalFolder>,
  servers: ReadonlyArray<SavedServer>): string {
  if (loc === undefined) return '';
  const s: SavedServer | undefined = servers.find((x: SavedServer): boolean => x.id === loc.rootId);
  const f: SavedLocalFolder | undefined = folders.find((x: SavedLocalFolder): boolean => x.uri === loc.rootId);
  return loc.kind === 'server' ? (s?.name ?? '') : (f?.title ?? '');
}

/** Route entries contain only a process-local lease URI and the file's final path segment. */
export function networkPlaylist(leaseId: string, videos: ReadonlyArray<VideoEntry>): Array<MediaItem> {
  return videos.map((video: VideoEntry, index: number): MediaItem => {
    const uri: string = WebDavPlaybackLeaseRegistry.itemUri(leaseId, index);
    return { id: uri, uri, title: baseName(video.relativePath) };
  });
}

export async function removeDeletedHistory(paths: ReadonlyArray<string>, path: string, directory: boolean,
  uriOf: (path: string) => string, store: PlaybackHistoryStore | undefined, local: boolean): Promise<void> {
  if (!local || store === undefined) return;
  const affected: Array<string> = paths.filter((item: string): boolean =>
    item === path || (directory && item.startsWith(path + '/'))).map(uriOf);
  for (const uri of affected) await store.remove(uri);
}

export function networkSubtitlePaths(videos: ReadonlyArray<VideoEntry>): Array<ReadonlyArray<string>> {
  return videos.map((video: VideoEntry): ReadonlyArray<string> => video.subtitlePaths ?? []);
}

/** Network listings carry a size only; nothing is probed. */
export function sizeFacts(v: VideoEntry): MediaFacts | undefined {
  return v.size === undefined ? undefined : { sizeBytes: v.size, hdrVivid: false };
}

/** Facts for the info dialog: probed ones for local media, the listing size for network media. */
export function infoFacts(videos: ReadonlyArray<VideoEntry>, relativePath: string, local: boolean,
  probed: ReadonlyMap<string, MediaFacts>, uriOf: (relativePath: string) => string): MediaFacts | undefined {
  if (local) return probed.get(uriOf(relativePath));
  const v: VideoEntry | undefined = videos.find((x: VideoEntry): boolean => x.relativePath === relativePath);
  return v === undefined ? undefined : sizeFacts(v);
}

export function buildTiles(videos: ReadonlyArray<VideoEntry>,
  recordOf: (relativePath: string) => PlaybackHistoryRecord | undefined,
  probed: ReadonlyMap<string, MediaFacts> | undefined, uriOf: (relativePath: string) => string): Array<VideoTileInfo> {
  return videos.map((v: VideoEntry): VideoTileInfo => {
    const r: PlaybackHistoryRecord | undefined = recordOf(v.relativePath);
    const f: MediaFacts | undefined = probed === undefined ? sizeFacts(v) : probed.get(uriOf(v.relativePath));
    const badge: string = tileBadge(f, v.name);
    const audioBadge: string = tileAudioBadge(v.name);
    const subtitle: string = tileMetaCaption(v.name, f);
    const totalMs: number | undefined = f?.durationMs ?? r?.durationMs ?? v.networkProgress?.durationMs;
    const positionMs: number = r?.positionMs ?? v.networkProgress?.positionMs ?? 0;
    const completed: boolean = r?.completed ?? v.networkProgress?.completed ?? false;
    const tile: VideoTileInfo = {
      relativePath: v.relativePath,
      subtitle,
      badge: badge !== '' ? badge : undefined,
      audioBadge: audioBadge !== '' ? audioBadge : undefined,
      completed,
      lastPlayedAtMs: r?.lastPlayedAtMs ?? v.networkProgress?.updatedAt,
      durationText: formatTileDuration(totalMs, positionMs, completed)
    };
    if (f !== undefined) {
      tile.thumbPath = f.thumbPath;
    }
    if (completed) {
      tile.progress = 1;
    } else if (totalMs !== undefined && totalMs > 0 && positionMs > 0) {
      tile.progress = Math.min(1, positionMs / totalMs);
    }
    return tile;
  });
}

/** Replaces only the tile of the video whose probe result just arrived. */
export function patchTile(tiles: Array<VideoTileInfo>, videos: ReadonlyArray<VideoEntry>, uri: string,
  recordOf: (relativePath: string) => PlaybackHistoryRecord | undefined, probed: ReadonlyMap<string, MediaFacts>,
  uriOf: (relativePath: string) => string): void {
  const i: number = videos.findIndex((v: VideoEntry): boolean => uriOf(v.relativePath) === uri);
  if (i >= 0 && i < tiles.length) tiles[i] = buildTiles([videos[i]], recordOf, probed, uriOf)[0];
}

// Window size in vp at first build, so a wide device never shows one narrow frame.
function initialSizeVp(width: boolean): number {
  // A first-frame guess only; onAreaChange corrects it, so a failure falls back to 0 (narrow).
  try {
    const d: display.Display = display.getDefaultDisplaySync();
    return d.densityPixels > 0 ? (width ? d.width : d.height) / d.densityPixels : 0;
  } catch (_) {
    return 0;
  }
}

export function initialWidthVp(): number { return initialSizeVp(true); }

export function initialHeightVp(): number { return initialSizeVp(false); }

// Best effort: the target may be collapsed or absent (narrow).
export function focusEntry(ui: UIContext, id: string): void {
  try {
    ui.getFocusController().requestFocus(id);
  } catch (_) {
  }
}

export async function pickLocalFolder(folders: LocalFolderRepository, context: common.UIAbilityContext): Promise<PickedLocalFolder | undefined> {
  return folders.pickFolder(context).catch((): undefined => {
    promptAction.showToast({ message: '无法添加此文件夹，请重试' });
    return undefined;
  });
}

export interface FolderPermissionStatus {
  readonly uri: string;
  readonly status: 'ready' | 'authorization-lost';
}

export async function verifyFolderPermissions(folders: LocalFolderRepository,
  saved: ReadonlyArray<SavedLocalFolder>): Promise<Array<FolderPermissionStatus>> {
  return Promise.all(saved.map(async (folder: SavedLocalFolder): Promise<FolderPermissionStatus> => ({
    uri: folder.uri,
    status: (await folders.hasActiveReadPermission(folder)) ? 'ready' : 'authorization-lost'
  })));
}

let libraryIndexReady: Promise<void> | undefined = undefined;

export function initLibraryIndex(context: common.UIAbilityContext): Promise<void> {
  libraryIndexReady = MediaLibraryIndex.shared().init(context, context.cacheDir).catch((): void => {});
  return libraryIndexReady;
}

export function ensureLibraryIndexReady(): Promise<void> {
  return libraryIndexReady ?? Promise.resolve();
}

/** Auto-descend target remembered from a previous sidebar open; applies only to a plain sidebar open of the server root. */
export function effectiveServerRoot(loc: BrowseLocation, fromSidebar: boolean, forceRefresh: boolean): BrowseLocation {
  if (loc.kind !== 'server' || loc.path !== '/' || !fromSidebar || forceRefresh) return loc;
  const resolved: string | undefined = MediaLibraryIndex.shared().peekResolvedRootPath('server', loc.rootId);
  return resolved === undefined || resolved === '' ? loc : { kind: loc.kind, rootId: loc.rootId, path: resolved };
}

export async function loadEffectiveServerRoot(loc: BrowseLocation, fromSidebar: boolean, forceRefresh: boolean): Promise<BrowseLocation> {
  if (loc.kind !== 'server' || loc.path !== '/' || !fromSidebar || forceRefresh) return loc;
  const resolved: string | undefined = await MediaLibraryIndex.shared().loadResolvedRootPath('server', loc.rootId).catch((): undefined => undefined);
  return resolved === undefined || resolved === '' ? loc : { kind: loc.kind, rootId: loc.rootId, path: resolved };
}

export function peekCachedPoster(kind: 'local' | 'server', rootId: string, path: string, wantsPoster: boolean): PosterLayoutSnapshot | undefined {
  return wantsPoster ? MediaLibraryIndex.shared().peekPosterLayout(kind, rootId, path) : undefined;
}

export interface CachedOpen {
  readonly snap: PosterLayoutSnapshot | undefined;
  readonly dir: CachedDirRecord | undefined;
  readonly fresh: boolean;
}

/** L1 synchronous peek first; only an L1 miss awaits SQLite, so a warm open never flashes a skeleton. */
export async function cachedServerOpen(rootId: string, path: string, wantsPoster: boolean, cacheDir: string): Promise<CachedOpen> {
  await ensureLibraryIndexReady();
  const index: MediaLibraryIndex = MediaLibraryIndex.shared();
  let snap: PosterLayoutSnapshot | undefined = wantsPoster ? index.peekPosterLayout('server', rootId, path) : undefined;
  let dir: CachedDirRecord | undefined = index.peekDirectory('server', rootId, path);
  if (wantsPoster && snap === undefined) {
    snap = await index.loadPosterLayout('server', rootId, path, cacheDir).catch((): undefined => undefined);
  }
  if (dir === undefined) {
    dir = await index.loadDirectory('server', rootId, path).catch((): undefined => undefined);
  }
  return { snap, dir, fresh: dir !== undefined && isFreshTimestamp(dir.updatedAt, SERVER_DIR_FRESH_TTL_MS) };
}

/** Persists a live server listing (only when it differs from the cached one) and the auto-descend target. */
export function persistServerOpen(rootId: string, path: string, view: FolderView, cached: CachedDirRecord | undefined, resolved: string | undefined): void {
  const index: MediaLibraryIndex = MediaLibraryIndex.shared();
  if (view.exists && (cached === undefined || cached.fingerprint !== folderViewFingerprint(view))) index.saveDirectory('server', rootId, path, view).catch((): void => {});
  if (resolved !== undefined) index.saveResolvedRootPath('server', rootId, resolved).catch((): void => {});
}
