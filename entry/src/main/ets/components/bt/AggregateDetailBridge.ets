import { common } from '@kit.AbilityKit';
import { UIContext } from '@kit.ArkUI';
import { DiscoveryWorkItem, OwnedEpisodeFile, OwnedMediaMatch } from '../../media/AggregateDiscoveryModel';
import { OwnedLibrarySnapshot } from '../../media/AggregateLibraryMatcher';
import { AppPreferences, BrowseLocation } from '../../data/PreferencesModel';
import { PreferencesStore } from '../../data/Preferences';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { SavedServer, getServerProtocol, isMediaServerProtocol } from '../../data/ServerModel';
import { notifyPlaybackHistoryChanged, PlaybackHistoryStore } from '../../data/PlaybackHistory';
import { PlaybackHistoryRecord } from '../../data/PlaybackHistoryModel';
import { MediaLibraryIndex } from '../../data/MediaLibraryIndex';
import { FolderView, VideoEntry } from '../../media/FolderBrowseModel';
import { PosterGroup } from '../../media/PosterAggregateModel';
import { LocalFolderRepository, resolvePickerPath } from '../../media/LocalFolderRepository';
import { ServerBrowser, ServerOpenResult } from '../../media/ServerBrowser';
import { MediaServerBrowser, MediaServerOpenResult } from '../../media/MediaServerBrowser';
import { MediaServerClient } from '../../media/MediaServerClient';
import { MediaServerItem, pickMediaServerPrimaryEpisodeIndex } from '../../media/MediaServerCore';
import { MediaServerLeaseItem, MediaServerPlaybackLeaseRegistry } from '../../media/MediaServerPlaybackLease';
import type { MediaServerWatchWorkRef } from '../../data/WatchMarkSync';
import { CredentialVault } from '../../data/CredentialVault';
import { MediaItem } from '../../media/MediaItem';
import { relativeServerView, toServerAbsolute } from '../../data/HomePageModel';
import { localRoute, networkRoute, pushNetworkPlaylist, pushPlayer, PlayerRouteParams } from '../home/HomePlayback';
import { buildPosterDetailPayload, formatEpisodeDisplayTitle, openMediaServerDetail, openPosterDetail } from '../home/PosterDetailBridge';
import { MediaFacts } from '../../data/MediaInfoModel';
import { BtStreamPlayback } from '../../media/BtStreamSession';
import { BtSourceCategory } from '../../media/BtSubscriptionModel';
import type { UnifiedContinueItem } from '../../data/UnifiedContinueModel';

export interface AggregateDetailPayload {
  readonly work: DiscoveryWorkItem;
  readonly snapshot?: OwnedLibrarySnapshot;
  readonly settings: AppPreferences;
  readonly onPlayBt?: (playback: BtStreamPlayback) => void;
  readonly vodCategory?: BtSourceCategory;
  readonly initialDetailMode?: 'online' | 'bt';
  readonly initialWebSourceId?: string;
  readonly initialWebDetailUrl?: string;
  readonly initialSeason?: number;
  readonly initialPosterFile?: string;
}

export interface AggregateDetailRouteParams {
  readonly token: string;
}

const payloads: Map<string, AggregateDetailPayload> = new Map<string, AggregateDetailPayload>();
let nextTokenSeq: number = 0;

export function openAggregateDetail(ui: UIContext, payload: AggregateDetailPayload): void {
  nextTokenSeq += 1;
  const token: string = `aggregate-detail-${nextTokenSeq}-${Date.now()}`;
  payloads.set(token, payload);
  const params: AggregateDetailRouteParams = { token };
  void ui.getRouter().pushUrl({ url: 'pages/AggregateDetailPage', params }).catch((): void => {
    releaseAggregateDetailPayload(token);
  });
}

export function getAggregateDetailPayload(token: string): AggregateDetailPayload | undefined {
  return payloads.get(token);
}

export function releaseAggregateDetailPayload(token: string): void {
  payloads.delete(token);
}

export function openVodContinueAggregateDetail(ui: UIContext, item: UnifiedContinueItem, settings: AppPreferences): void {
  const workKey: string = item.vodWorkKey ?? item.id;
  const rawTitle: string = (item.vodRawTitle ?? item.title).trim();
  const vodCategory: BtSourceCategory = item.vodMediaCategory === 'movie' || item.vodMediaCategory === 'anime' ||
    item.vodMediaCategory === 'tv' || item.vodMediaCategory === 'other' ? item.vodMediaCategory : 'tv';
  const tmdbMatch: RegExpMatchArray | null = workKey.match(/^tmdb:(tv|movie):(\d+)$/);
  const bangumiMatch: RegExpMatchArray | null = workKey.match(/^(?:bgm|bangumi):(\d+)$/);
  const workCategory: 'anime' | 'tv' | 'movie' = tmdbMatch !== null && tmdbMatch[1] === 'movie'
    ? 'movie'
    : (vodCategory === 'movie' ? 'movie' : (vodCategory === 'anime' ? 'anime' : 'tv'));
  const work: DiscoveryWorkItem = {
    key: workKey,
    category: workCategory,
    title: rawTitle,
    aliases: rawTitle.length > 0 ? [rawTitle] : undefined,
    posterUrl: item.vodPosterUrl,
    tmdbPosterPath: item.vodTmdbPosterPath,
    imdbId: item.vodImdbId,
    tmdbId: tmdbMatch !== null ? Number(tmdbMatch[2]) : undefined,
    bangumiId: bangumiMatch !== null ? Number(bangumiMatch[1]) : undefined
  };
  openAggregateDetail(ui, {
    work,
    settings,
    vodCategory,
    initialDetailMode: 'online',
    initialSeason: item.vodSeasonNumber !== undefined && item.vodSeasonNumber > 0 ? item.vodSeasonNumber : undefined,
    initialPosterFile: item.thumbPath
  });
  notifyPlaybackHistoryChanged();
}

async function loadLatestSettings(context: common.UIAbilityContext, fallback?: AppPreferences): Promise<AppPreferences> {
  try {
    const res = await new PreferencesStore(context).load();
    return res.settings;
  } catch (_) {
    if (fallback !== undefined) return fallback;
    throw new Error('PREFS_UNAVAILABLE');
  }
}

async function loadLocalHistoryMap(context: common.UIAbilityContext): Promise<Map<string, PlaybackHistoryRecord>> {
  const map: Map<string, PlaybackHistoryRecord> = new Map<string, PlaybackHistoryRecord>();
  try {
    const res = await new PlaybackHistoryStore(context).load();
    if (res.status === 'available' && res.records !== undefined) {
      for (let i: number = 0; i < res.records.length; i++) {
        map.set(res.records[i].mediaId, res.records[i]);
      }
    }
  } catch (_) {
    // non-fatal
  }
  return map;
}

function showToast(ui: UIContext, message: string): void {
  ui.getPromptAction().showToast({ message });
}

async function findIndexedPosterGroup(
  context: common.UIAbilityContext,
  sourceKind: 'local' | 'server',
  rootId: string,
  dirPath: string,
  groupId: string
): Promise<PosterGroup | undefined> {
  const index: MediaLibraryIndex = MediaLibraryIndex.shared();
  await index.init(context, context.cacheDir);
  const summaries = await index.listAllPosterLayoutSummaries();
  for (let i: number = 0; i < summaries.length; i++) {
    const row = summaries[i];
    if (row.sourceKind !== sourceKind || row.rootId !== rootId || row.dirPath !== dirPath) continue;
    try {
      const parsed: Object = JSON.parse(row.groupsJson) as Object;
      if (!Array.isArray(parsed)) continue;
      const groups: Array<PosterGroup> = parsed as Array<PosterGroup>;
      for (let j: number = 0; j < groups.length; j++) {
        if (groups[j].id === groupId) return groups[j];
      }
    } catch (_) {
      return undefined;
    }
  }
  return undefined;
}

/**
 * Directly plays a matched local folder file, SMB/WebDAV/FTP file, or Jellyfin/Emby movie/series.
 */
export async function playOwnedMediaMatch(
  ui: UIContext,
  context: common.UIAbilityContext,
  match: OwnedMediaMatch,
  fallbackSettings?: AppPreferences
): Promise<void> {
  const settings: AppPreferences = await loadLatestSettings(context, fallbackSettings);

  if (match.sourceKind === 'local') {
    if (match.rootId === undefined || match.videoPath === undefined || match.videoPath.length === 0) {
      showToast(ui, '缺少本地文件路径');
      return;
    }
    const folder: SavedLocalFolder | undefined = (settings.localFolders ?? []).find(
      (f: SavedLocalFolder): boolean => f.uri === match.rootId
    );
    if (folder === undefined) {
      showToast(ui, '原本地文件夹已移除');
      return;
    }
    const base: string | undefined = resolvePickerPath(folder.uri)?.replace(/\/+$/, '');
    if (base === undefined || base.length === 0) {
      showToast(ui, '无法访问本地文件夹，请重新授权');
      return;
    }
    const repo: LocalFolderRepository = new LocalFolderRepository();
    const uri: string = repo.uriFor(base, match.videoPath);
    const historyMap: Map<string, PlaybackHistoryRecord> = await loadLocalHistoryMap(context);
    const record: PlaybackHistoryRecord | undefined = historyMap.get(uri);
    const route: PlayerRouteParams = localRoute(
      { id: uri, uri, title: match.videoName ?? match.title },
      settings.defaultEngine,
      true,
      settings.rememberPlaybackPosition,
      record
    );
    notifyPlaybackHistoryChanged();
    await pushPlayer(ui, route);
    return;
  }

  if (match.sourceKind === 'jellyfin' || match.sourceKind === 'emby') {
    const serverId: string | undefined = match.serverId ?? match.rootId;
    const itemId: string | undefined = match.mediaItemId;
    if (serverId === undefined || itemId === undefined) {
      showToast(ui, '缺少服务器条目信息');
      return;
    }
    const server: SavedServer | undefined = (settings.servers ?? []).find(
      (s: SavedServer): boolean => s.id === serverId && isMediaServerProtocol(getServerProtocol(s))
    );
    if (server === undefined) {
      showToast(ui, '原媒体服务器已移除');
      return;
    }
    const token: string | undefined = await new CredentialVault().load(server.id).catch((): undefined => undefined);
    if (token === undefined || token.trim().length === 0 || server.serverUserId === undefined || server.serverUserId.trim().length === 0) {
      showToast(ui, '登录已失效，请在网络页重新登录');
      return;
    }
    const client: MediaServerClient = new MediaServerClient();
    try {
      const detail: MediaServerItem = await client.getItem(server, token, itemId);
      let queue: ReadonlyArray<MediaServerItem> = [detail];
      let startIndex: number = 0;
      if (detail.type === 'Series') {
        const seasons: ReadonlyArray<MediaServerItem> = await client.listSeasons(server, token, detail.id);
        if (seasons.length > 0) {
          const episodes: ReadonlyArray<MediaServerItem> = await client.listEpisodes(server, token, detail.id, seasons[0].id);
          if (episodes.length > 0) {
            queue = episodes;
            const pick: number = pickMediaServerPrimaryEpisodeIndex(episodes);
            startIndex = pick >= 0 ? pick : 0;
          }
        }
      }
      if (queue.length === 0 || queue[0].type === 'Series') {
        showToast(ui, '未找到可播放剧集');
        return;
      }
      const leaseItems: Array<MediaServerLeaseItem> = queue.map((entry: MediaServerItem): MediaServerLeaseItem => {
        let watchWork: MediaServerWatchWorkRef | undefined = undefined;
        if (detail.type === 'Series') {
          watchWork = {
            tmdbId: detail.tmdbId,
            itemType: 'Episode',
            seriesId: detail.id,
            title: detail.name,
            originalTitle: detail.originalTitle,
            year: detail.productionYear
          };
        } else if (entry.type === 'Movie') {
          watchWork = {
            tmdbId: entry.tmdbId,
            itemType: 'Movie',
            title: entry.name,
            originalTitle: entry.originalTitle,
            year: entry.productionYear
          };
        } else if (entry.type === 'Episode' && entry.seriesId !== undefined && entry.seriesId.trim().length > 0) {
          watchWork = {
            itemType: 'Episode',
            seriesId: entry.seriesId,
            title: entry.seriesName ?? entry.name
          };
        }
        return {
          itemId: entry.id,
          title: entry.name,
          displayTitle: entry.type === 'Episode'
            ? formatEpisodeDisplayTitle(entry, detail.type === 'Series' ? detail.name : undefined)
            : entry.name,
          durationMs: entry.runTimeMs > 0 ? entry.runTimeMs : undefined,
          watchWork
        };
      });
      const leaseId: string = MediaServerPlaybackLeaseRegistry.create(server, token, leaseItems, settings.networkBufferMb);
      const playlist: Array<MediaItem> = MediaServerPlaybackLeaseRegistry.playlistFor(leaseId, leaseItems);
      const route: PlayerRouteParams = networkRoute(playlist, startIndex, settings.defaultEngine);
      route.rememberPlaybackPosition = settings.rememberPlaybackPosition;
      const picked: MediaServerItem = queue[startIndex];
      if (settings.rememberPlaybackPosition && picked.userData.playbackPositionMs > 0 && !picked.userData.played) {
        route.resumePositionMs = picked.userData.playbackPositionMs;
      }
      notifyPlaybackHistoryChanged();
      await pushPlayer(ui, route, leaseId);
    } catch (_) {
      showToast(ui, '连接媒体服务器失败');
    }
    return;
  }

  // WebDAV / SMB / FTP
  if (match.rootId === undefined || match.videoPath === undefined || match.videoPath.length === 0) {
    showToast(ui, '缺少服务器文件路径');
    return;
  }
  const server: SavedServer | undefined = (settings.servers ?? []).find(
    (s: SavedServer): boolean => s.id === match.rootId
  );
  if (server === undefined) {
    showToast(ui, '原服务器已移除');
    return;
  }
  const dirPath: string = match.dirPath ?? (match.videoPath.lastIndexOf('/') > 0
    ? match.videoPath.slice(0, match.videoPath.lastIndexOf('/'))
    : '');
  const browser: ServerBrowser = new ServerBrowser();
  browser.subtitleLanguagePriority = settings.subtitleLanguagePriority;
  const absDir: string = toServerAbsolute(server.path, dirPath);
  try {
    const openResult: ServerOpenResult = await browser.open(server, absDir);
    if (openResult !== 'ok') {
      await browser.close();
      showToast(ui, openResult === 'needs-password' ? '请先在网络页更新服务器密码' : '无法连接服务器');
      return;
    }
    const view: FolderView = relativeServerView(server.path, await browser.list(absDir));
    const idx: number = view.videos.findIndex((v: VideoEntry): boolean => v.relativePath === match.videoPath);
    if (idx < 0) {
      await browser.close();
      showToast(ui, '原目录中未找到该视频');
      return;
    }
    const location: BrowseLocation = { kind: 'server', rootId: server.id, path: dirPath };
    await pushNetworkPlaylist(
      ui,
      browser,
      server.path,
      location,
      { items: view.videos, index: idx },
      settings.defaultEngine,
      (): boolean => true,
      (): void => { notifyPlaybackHistoryChanged(); }
    );
  } catch (_) {
    await browser.close();
    showToast(ui, '打开服务器视频失败');
  }
}

/**
 * Directly plays a selected episode file (local, SMB, WebDAV, FTP, Jellyfin, or Emby) into PlayerPage.
 */
export async function playOwnedEpisodeFile(
  ui: UIContext,
  file: OwnedEpisodeFile,
  context: common.UIAbilityContext,
  onPlay?: () => void
): Promise<void> {
  const match: OwnedMediaMatch = {
    id: file.id,
    sourceKind: file.sourceKind,
    sourceName: file.sourceName,
    title: file.title,
    subtitle: file.subtitle,
    rootId: file.rootId,
    dirPath: file.dirPath,
    serverId: file.serverId,
    mediaItemId: file.mediaItemId,
    mediaItemType: file.mediaItemType,
    videoPath: file.videoPath,
    videoName: file.videoName
  };
  await playOwnedMediaMatch(ui, context, match);
  if (onPlay !== undefined) onPlay();
}

/**
 * Opens the existing PosterDetailPage for a matched local, WebDAV/SMB/FTP, or Jellyfin/Emby entry.
 */
export async function openOwnedMediaDetail(
  ui: UIContext,
  context: common.UIAbilityContext,
  match: OwnedMediaMatch,
  fallbackSettings?: AppPreferences
): Promise<void> {
  const settings: AppPreferences = await loadLatestSettings(context, fallbackSettings);

  if (match.sourceKind === 'jellyfin' || match.sourceKind === 'emby') {
    const serverId: string | undefined = match.serverId ?? match.rootId;
    const itemId: string | undefined = match.mediaItemId;
    if (serverId === undefined || itemId === undefined) return;
    const server: SavedServer | undefined = (settings.servers ?? []).find(
      (s: SavedServer): boolean => s.id === serverId && isMediaServerProtocol(getServerProtocol(s))
    );
    if (server === undefined) {
      showToast(ui, '原媒体服务器已移除');
      return;
    }
    const browser: MediaServerBrowser = new MediaServerBrowser(context.cacheDir);
    try {
      const openResult: MediaServerOpenResult = await browser.open(server);
      if (openResult !== 'ok') {
        showToast(ui, openResult === 'needs-password' ? '请先在网络页重新登录服务器' : '无法连接媒体服务器');
        return;
      }
      const item: MediaServerItem = await browser.getItem(itemId, true);
      openMediaServerDetail({
        ui,
        server,
        browser,
        item,
        backdropMode: settings.posterDetailBackdrop ?? 'still',
        defaultEngine: settings.defaultEngine,
        rememberPlaybackPosition: settings.rememberPlaybackPosition,
        bufferMb: settings.networkBufferMb,
        localTargets: settings.localFolders ?? [],
        onNeedsReauth: (): void => { showToast(ui, '登录已过期，请在网络页重新登录'); }
      });
    } catch (_) {
      showToast(ui, '无法打开服务器详情页');
    }
    return;
  }

  if (match.rootId === undefined || match.groupId === undefined) {
    await playOwnedMediaMatch(ui, context, match, settings);
    return;
  }
  const sourceKind: 'local' | 'server' = match.sourceKind === 'local' ? 'local' : 'server';
  const dirPath: string = match.dirPath ?? '';
  const group: PosterGroup | undefined = await findIndexedPosterGroup(context, sourceKind, match.rootId, dirPath, match.groupId);
  if (group === undefined) {
    await playOwnedMediaMatch(ui, context, match, settings);
    return;
  }

  if (sourceKind === 'local') {
    const folder: SavedLocalFolder | undefined = (settings.localFolders ?? []).find(
      (f: SavedLocalFolder): boolean => f.uri === match.rootId
    );
    if (folder === undefined) {
      showToast(ui, '原本地文件夹已移除');
      return;
    }
    const base: string | undefined = resolvePickerPath(folder.uri)?.replace(/\/+$/, '');
    if (base === undefined || base.length === 0) {
      showToast(ui, '无法访问本地文件夹，请重新授权');
      return;
    }
    const repo: LocalFolderRepository = new LocalFolderRepository();
    const historyMap: Map<string, PlaybackHistoryRecord> = await loadLocalHistoryMap(context);
    const mediaIdFor = (rel: string): string => repo.uriFor(base, rel);
    const location: BrowseLocation = { kind: 'local', rootId: folder.uri, path: dirPath };
    openPosterDetail(ui, buildPosterDetailPayload({
      group,
      settings,
      browseVideos: [],
      backdropMode: settings.posterDetailBackdrop ?? 'still',
      playback: {
        ui,
        location,
        engine: settings.defaultEngine,
        rememberPlaybackPosition: settings.rememberPlaybackPosition,
        browser: new ServerBrowser(),
        serverPrefix: '',
        recordFor: (id: string): PlaybackHistoryRecord | undefined => historyMap.get(id),
        mediaIdFor,
        isCurrent: (): boolean => true,
        onBeforePush: (): void => { notifyPlaybackHistoryChanged(); },
        beginNetworkOpening: (): boolean => true,
        endNetworkOpening: (): void => {}
      },
      fileFactsOf: (): MediaFacts | undefined => undefined,
      refreshLocalHistory: async (): Promise<void> => {
        const refreshed = await loadLocalHistoryMap(context);
        historyMap.clear();
        refreshed.forEach((value: PlaybackHistoryRecord, key: string): void => { historyMap.set(key, value); });
      },
      localTargets: settings.localFolders ?? []
    }));
    return;
  }

  const server: SavedServer | undefined = (settings.servers ?? []).find(
    (s: SavedServer): boolean => s.id === match.rootId
  );
  if (server === undefined) {
    showToast(ui, '原服务器已移除');
    return;
  }
  const browser: ServerBrowser = new ServerBrowser();
  browser.subtitleLanguagePriority = settings.subtitleLanguagePriority;
  const openResult: ServerOpenResult = await browser.open(server, toServerAbsolute(server.path, dirPath));
  if (openResult !== 'ok') {
    await browser.close();
    showToast(ui, openResult === 'needs-password' ? '请先在网络页更新服务器密码' : '无法连接服务器');
    return;
  }
  const location: BrowseLocation = { kind: 'server', rootId: server.id, path: dirPath };
  openPosterDetail(ui, buildPosterDetailPayload({
    group,
    settings,
    browseVideos: [],
    backdropMode: settings.posterDetailBackdrop ?? 'still',
    playback: {
      ui,
      location,
      engine: settings.defaultEngine,
      rememberPlaybackPosition: settings.rememberPlaybackPosition,
      browser,
      serverPrefix: server.path,
      recordFor: (): undefined => undefined,
      mediaIdFor: (rel: string): string => rel,
      isCurrent: (): boolean => true,
      onBeforePush: (): void => { notifyPlaybackHistoryChanged(); },
      beginNetworkOpening: (): boolean => true,
      endNetworkOpening: (): void => {}
    },
    fileFactsOf: (): MediaFacts | undefined => undefined,
    refreshLocalHistory: async (): Promise<void> => {},
    localTargets: settings.localFolders ?? []
  }));
}
