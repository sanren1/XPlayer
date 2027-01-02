import { common } from '@kit.AbilityKit';
import { UIContext } from '@kit.ArkUI';
import { PosterEpisode, PosterGroup } from '../../media/PosterAggregateModel';
import { DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE, PosterMatch } from '../../media/TmdbModel';
import { EpisodeProgress } from '../../media/TmdbDetailModel';
import { TmdbEndpoints } from '../../media/TmdbClient';
import { VideoEntry } from '../../media/FolderBrowseModel';
import { MediaItem } from '../../media/MediaItem';
import { MediaServerItem, MediaServerQuality } from '../../media/MediaServerCore';
import { MediaServerBrowser } from '../../media/MediaServerBrowser';
import { MediaServerLeaseItem, MediaServerPlaybackLeaseRegistry } from '../../media/MediaServerPlaybackLease';
import type { MediaServerWatchWorkRef } from '../../data/WatchMarkSync';
import { ServerBrowser } from '../../media/ServerBrowser';
import { AppPreferences, BrowseLocation } from '../../data/PreferencesModel';
import { MediaFacts } from '../../data/MediaInfoModel';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { SavedServer } from '../../data/ServerModel';
import { PlaybackHistoryRecord } from '../../data/PlaybackHistoryModel';
import { NetworkProgressRecord } from '../../data/NetworkProgressModel';
import { NetworkProgressStore } from '../../data/NetworkProgressStore';
import { folderKey } from '../../data/FolderTrackModel';
import { PlaylistSlice } from '../../data/HomeNavigationModel';
import { toServerAbsolute } from '../../data/HomePageModel';
import { localPlaylistRoute, networkRoute, PlayerRouteParams, pushNetworkPlaylist, pushPlayer } from './HomePlayback';

export interface MediaServerDetailAdapter {
  readonly server: SavedServer;
  readonly rootItem: MediaServerItem;
  readonly loadDetail: () => Promise<MediaServerItem>;
  readonly loadSeasons: () => Promise<ReadonlyArray<MediaServerItem>>;
  readonly loadEpisodes: (seasonId: string) => Promise<ReadonlyArray<MediaServerItem>>;
  readonly resolveImage: (itemId: string, kind: 'Primary' | 'Backdrop' | 'Thumb', maxWidth: number, tag?: string) => Promise<string | undefined>;
  readonly onPlayItems: (items: ReadonlyArray<MediaServerItem>, index: number, engine: 'avplayer' | 'mpv', resumePositionMs?: number, quality?: MediaServerQuality) => Promise<void>;
  readonly onCopyItems?: (items: ReadonlyArray<MediaServerItem>, destinationDirPath: string) => Promise<void>;
  readonly onTogglePlayed: (itemId: string, played: boolean) => Promise<void>;
  readonly onNeedsReauth: () => void;
}

export interface MediaServerDetailOpenOptions {
  readonly ui: UIContext;
  readonly server: SavedServer;
  readonly browser: MediaServerBrowser;
  readonly item: MediaServerItem;
  readonly posterFile?: string;
  readonly backdropMode: 'still' | 'poster';
  readonly defaultEngine: 'avplayer' | 'mpv';
  readonly rememberPlaybackPosition: boolean;
  readonly bufferMb?: number;
  readonly localTargets?: ReadonlyArray<SavedLocalFolder>;
  readonly onNeedsReauth: () => void;
}

export interface DetailFileFacts {
  readonly sizeBytes?: number;
  readonly durationMs?: number;
}

export interface PosterDetailPayload {
  readonly group: PosterGroup;
  readonly posterFile?: string;
  match?: PosterMatch;
  readonly isNetwork: boolean;
  readonly language: string;
  readonly backdropMode: 'still' | 'poster';
  readonly endpoints: TmdbEndpoints;
  readonly thumbOf: (relativePath: string) => string | undefined;
  readonly fileFactsOf: (relativePath: string) => DetailFileFacts | undefined;
  readonly progressOf: (relativePath: string) => EpisodeProgress | undefined;
  readonly refreshProgress: () => Promise<void>;
  readonly onPlaySeason: (episodes: ReadonlyArray<PosterEpisode>, index: number, isActive: () => boolean,
    displayTitles: ReadonlyArray<string>) => Promise<void>;
  readonly onPlaySeasonWith?: (episodes: ReadonlyArray<PosterEpisode>, index: number, engine: 'avplayer' | 'mpv',
    isActive: () => boolean, displayTitles: ReadonlyArray<string>) => Promise<void>;
  readonly onPlayMovie: (video: VideoEntry, isActive: () => boolean, displayTitle: string) => Promise<void>;
  readonly onPlayMovieWith?: (video: VideoEntry, engine: 'avplayer' | 'mpv', isActive: () => boolean, displayTitle: string) => Promise<void>;
  readonly onToggleWatched?: (relativePath: string, watched: boolean) => Promise<void>;
  readonly browser?: ServerBrowser;
  readonly serverPrefix?: string;
  readonly localTargets?: ReadonlyArray<SavedLocalFolder>;
  readonly mediaServer?: MediaServerDetailAdapter;
  readonly defaultEngine?: 'avplayer' | 'mpv';
  readonly rememberPlaybackPosition?: boolean;
}

export interface PosterDetailRouteParams {
  readonly token: string;
}

export interface SeasonPlaybackContext {
  readonly ui: UIContext;
  readonly location: BrowseLocation;
  readonly engine: 'avplayer' | 'mpv';
  readonly rememberPlaybackPosition: boolean;
  readonly browser: ServerBrowser;
  readonly serverPrefix: string;
  readonly recordFor: (id: string) => PlaybackHistoryRecord | undefined;
  readonly mediaIdFor: (relativePath: string) => string;
  readonly isCurrent: () => boolean;
  readonly onBeforePush: () => void;
  readonly beginNetworkOpening: (path: string) => boolean;
  readonly endNetworkOpening: () => void;
}

export interface PosterDetailOpenOptions {
  readonly group: PosterGroup;
  readonly posterFile?: string;
  readonly match?: PosterMatch;
  readonly settings: AppPreferences;
  readonly backdropMode: 'still' | 'poster';
  readonly playback: SeasonPlaybackContext;
  readonly fileFactsOf: (relativePath: string) => MediaFacts | undefined;
  readonly browseVideos: ReadonlyArray<VideoEntry>;
  readonly refreshLocalHistory: () => Promise<void>;
  readonly onToggleWatched?: (relativePath: string, watched: boolean) => Promise<void>;
  readonly localTargets?: ReadonlyArray<SavedLocalFolder>;
}

const payloads: Map<string, PosterDetailPayload> = new Map<string, PosterDetailPayload>();
let nextTokenSeq: number = 0;

export function episodeProgressFromHistory(
  record: PlaybackHistoryRecord | undefined,
  netProgress: NetworkProgressRecord | undefined
): EpisodeProgress | undefined {
  if (record !== undefined) {
    return {
      positionMs: record.positionMs,
      durationMs: record.durationMs,
      completed: record.completed,
      updatedAtMs: record.lastPlayedAtMs
    };
  }
  if (netProgress !== undefined) {
    return {
      positionMs: netProgress.positionMs,
      durationMs: netProgress.durationMs > 0 ? netProgress.durationMs : undefined,
      completed: netProgress.completed,
      updatedAtMs: netProgress.updatedAt
    };
  }
  return undefined;
}

export async function playDetailVideos(
  ctx: SeasonPlaybackContext,
  videos: ReadonlyArray<VideoEntry>,
  index: number,
  isActive: () => boolean,
  engineOverride?: 'avplayer' | 'mpv',
  displayTitles?: ReadonlyArray<string>
): Promise<void> {
  if (videos.length === 0 || index < 0 || index >= videos.length) return;
  const engine: 'avplayer' | 'mpv' = engineOverride ?? ctx.engine;
  const network: boolean = ctx.location.kind === 'server';
  const isCurrent = (): boolean => isActive() && ctx.isCurrent();
  if (!isCurrent() || (network && !ctx.beginNetworkOpening(videos[index].relativePath))) return;
  try {
    const slice: PlaylistSlice = { items: videos, index };
    const fKey: string = folderKey(ctx.location.kind, ctx.location.rootId, ctx.location.path);
    if (ctx.location.kind === 'local') {
      const route: PlayerRouteParams = localPlaylistRoute(
        slice,
        engine,
        ctx.rememberPlaybackPosition,
        ctx.recordFor,
        ctx.mediaIdFor,
        displayTitles
      );
      route.folderKey = fKey;
      ctx.onBeforePush();
      void pushPlayer(ctx.ui, route);
      return;
    }
    await pushNetworkPlaylist(ctx.ui, ctx.browser, ctx.serverPrefix, ctx.location, slice, engine, isCurrent, ctx.onBeforePush,
      undefined, displayTitles);
  } finally {
    if (network) ctx.endNetworkOpening();
  }
}

export async function playSeasonEpisodes(
  ctx: SeasonPlaybackContext,
  episodes: ReadonlyArray<PosterEpisode>,
  index: number,
  isActive: () => boolean,
  engineOverride?: 'avplayer' | 'mpv',
  displayTitles?: ReadonlyArray<string>
): Promise<void> {
  const videos: Array<VideoEntry> = episodes.map((ep: PosterEpisode): VideoEntry => ep.video);
  await playDetailVideos(ctx, videos, index, isActive, engineOverride, displayTitles);
}

export function buildPosterDetailPayload(opts: PosterDetailOpenOptions): PosterDetailPayload {
  const isNetwork: boolean = opts.playback.location.kind === 'server';
  const allVideos: Array<VideoEntry> = [];
  if (opts.group.video !== undefined) {
    allVideos.push(opts.group.video);
  }
  for (const season of opts.group.seasons) {
    for (const ep of season.episodes) {
      allVideos.push(ep.video);
    }
  }
  if (opts.group.movies !== undefined) {
    for (const movie of opts.group.movies) {
      if (movie.video !== undefined) {
        allVideos.push(movie.video);
      }
    }
  }
  const netProgress: Map<string, NetworkProgressRecord> = new Map<string, NetworkProgressRecord>();
  for (const v of allVideos) {
    if (v.networkProgress !== undefined) {
      netProgress.set(v.relativePath, v.networkProgress);
    }
  }
  const endpoints: TmdbEndpoints = { apiBase: opts.settings.tmdbApiBaseUrl ?? DEFAULT_TMDB_API_BASE,
    imageBase: opts.settings.tmdbImageBaseUrl ?? DEFAULT_TMDB_IMAGE_BASE };
  return {
    group: opts.group,
    posterFile: opts.posterFile,
    match: opts.match,
    isNetwork,
    language: opts.settings.posterLanguage ?? 'zh-CN',
    backdropMode: opts.backdropMode,
    endpoints,
    thumbOf: (p: string): string | undefined => isNetwork ? undefined : opts.fileFactsOf(p)?.thumbPath,
    fileFactsOf: (p: string): DetailFileFacts | undefined => {
      if (!isNetwork) {
        const facts: MediaFacts | undefined = opts.fileFactsOf(p);
        return facts === undefined ? undefined : { sizeBytes: facts.sizeBytes, durationMs: facts.durationMs };
      }
      const video: VideoEntry | undefined = opts.group.video?.relativePath === p ? opts.group.video :
        opts.browseVideos.find((entry: VideoEntry): boolean => entry.relativePath === p);
      return video?.size === undefined ? undefined : { sizeBytes: video.size };
    },
    progressOf: (relativePath: string): EpisodeProgress | undefined => {
      if (!isNetwork) {
        return episodeProgressFromHistory(opts.playback.recordFor(opts.playback.mediaIdFor(relativePath)), undefined);
      }
      return episodeProgressFromHistory(undefined, netProgress.get(relativePath));
    },
    refreshProgress: async (): Promise<void> => {
      if (!isNetwork) {
        await opts.refreshLocalHistory();
        return;
      }
      const store: NetworkProgressStore | undefined = opts.playback.browser.progressStore;
      if (store === undefined) return;
      let records: ReadonlyArray<NetworkProgressRecord>;
      try {
        records = await store.loadAll();
      } catch (_) {
        return;
      }
      const byKey: Map<string, NetworkProgressRecord> = new Map<string, NetworkProgressRecord>();
      for (const rec of records) byKey.set(rec.key, rec);
      for (const v of allVideos) {
        const absPath: string = toServerAbsolute(opts.playback.serverPrefix, v.relativePath);
        const key: string | undefined = await store.key(opts.playback.location.rootId, absPath).catch((): undefined => undefined);
        if (key === undefined) continue;
        const found: NetworkProgressRecord | undefined = byKey.get(key);
        if (found !== undefined) netProgress.set(v.relativePath, found);
        else netProgress.delete(v.relativePath);
      }
    },
    onPlaySeason: (episodes: ReadonlyArray<PosterEpisode>, index: number, isActive: () => boolean,
      displayTitles: ReadonlyArray<string>): Promise<void> => playSeasonEpisodes(opts.playback, episodes, index, isActive, undefined, displayTitles),
    onPlaySeasonWith: (episodes: ReadonlyArray<PosterEpisode>, index: number, engine: 'avplayer' | 'mpv', isActive: () => boolean,
      displayTitles: ReadonlyArray<string>): Promise<void> => playSeasonEpisodes(opts.playback, episodes, index, isActive, engine, displayTitles),
    onPlayMovie: (video: VideoEntry, isActive: () => boolean, displayTitle: string): Promise<void> =>
      playDetailVideos(opts.playback, [video], 0, isActive, undefined, [displayTitle]),
    onPlayMovieWith: (video: VideoEntry, engine: 'avplayer' | 'mpv', isActive: () => boolean, displayTitle: string): Promise<void> =>
      playDetailVideos(opts.playback, [video], 0, isActive, engine, [displayTitle]),
    onToggleWatched: opts.onToggleWatched,
    browser: opts.playback.browser,
    serverPrefix: opts.playback.serverPrefix,
    localTargets: opts.localTargets
  };
}

export function openPosterDetail(ui: UIContext, payload: PosterDetailPayload): void {
  nextTokenSeq += 1;
  const token: string = `poster-detail-${nextTokenSeq}-${Date.now()}`;
  payloads.set(token, payload);
  const params: PosterDetailRouteParams = { token };
  void ui.getRouter().pushUrl({ url: 'pages/PosterDetailPage', params }).catch((): void => {
    releasePosterDetailPayload(token);
  });
}

export function getPosterDetailPayload(token: string): PosterDetailPayload | undefined {
  return payloads.get(token);
}

export function releasePosterDetailPayload(token: string): void {
  payloads.delete(token);
}

export function formatEpisodeDisplayTitle(entry: MediaServerItem, fallbackSeriesName?: string): string {
  if (entry.type !== 'Episode') return entry.name;
  const show: string = (entry.seriesName ?? fallbackSeriesName ?? '').trim();
  const parts: Array<string> = [];
  if (show.length > 0) parts.push(show);
  if (entry.parentIndexNumber !== undefined && entry.indexNumber !== undefined) {
    const s: string = String(entry.parentIndexNumber).padStart(2, '0');
    const e: string = String(entry.indexNumber).padStart(2, '0');
    parts.push(`S${s}E${e}`);
  } else if (entry.indexNumber !== undefined) {
    parts.push(`E${String(entry.indexNumber).padStart(2, '0')}`);
  }
  if (entry.name.trim().length > 0) parts.push(entry.name.trim());
  return parts.join(' ');
}

export function openMediaServerDetail(opts: MediaServerDetailOpenOptions): void {
  const kind: 'tv' | 'movie' = opts.item.type === 'Series' ? 'tv' : 'movie';
  const group: PosterGroup = {
    id: `ms-${opts.server.id}-${opts.item.id}`,
    matchKey: `ms-${opts.server.id}-${opts.item.id}`,
    kind,
    title: opts.item.name,
    parsed: { query: opts.item.name, year: opts.item.productionYear, isEpisode: kind === 'tv' },
    seasons: []
  };
  const adapter: MediaServerDetailAdapter = {
    server: opts.server,
    rootItem: opts.item,
    loadDetail: (): Promise<MediaServerItem> => opts.browser.getItem(opts.item.id, true),
    loadSeasons: (): Promise<ReadonlyArray<MediaServerItem>> => opts.browser.listSeasons(opts.item.id, true),
    loadEpisodes: (seasonId: string): Promise<ReadonlyArray<MediaServerItem>> =>
      opts.browser.listEpisodes(opts.item.id, seasonId, true),
    resolveImage: (
      itemId: string,
      imageKind: 'Primary' | 'Backdrop' | 'Thumb',
      maxWidth: number,
      tag?: string
    ): Promise<string | undefined> => opts.browser.resolveImage(itemId, imageKind, maxWidth, tag),
    onPlayItems: async (
      items: ReadonlyArray<MediaServerItem>,
      index: number,
      engine: 'avplayer' | 'mpv',
      resumePositionMs?: number,
      quality?: MediaServerQuality
    ): Promise<void> => {
      if (items.length === 0 || index < 0 || index >= items.length) return;
      const leaseItems: Array<MediaServerLeaseItem> = items.map((entry: MediaServerItem): MediaServerLeaseItem => {
        let watchWork: MediaServerWatchWorkRef | undefined = undefined;
        if (entry.type === 'Movie' || opts.item.type === 'Movie') {
          watchWork = {
            tmdbId: entry.tmdbId ?? opts.item.tmdbId,
            itemType: 'Movie',
            title: entry.name.trim().length > 0 ? entry.name : opts.item.name,
            originalTitle: entry.originalTitle ?? opts.item.originalTitle,
            year: entry.productionYear ?? opts.item.productionYear
          };
        } else if (entry.type === 'Episode') {
          const isSeriesRoot: boolean = opts.item.type === 'Series';
          watchWork = {
            tmdbId: isSeriesRoot ? opts.item.tmdbId : undefined,
            itemType: 'Episode',
            seriesId: entry.seriesId ?? (isSeriesRoot ? opts.item.id : undefined),
            title: isSeriesRoot ? opts.item.name : (entry.seriesName ?? entry.name),
            originalTitle: isSeriesRoot ? opts.item.originalTitle : undefined,
            year: isSeriesRoot ? opts.item.productionYear : undefined
          };
        }
        return {
          itemId: entry.id,
          title: entry.name,
          displayTitle: formatEpisodeDisplayTitle(entry, opts.item.name),
          durationMs: entry.runTimeMs > 0 ? entry.runTimeMs : undefined,
          watchWork
        };
      });
      const leaseId: string = opts.browser.createLease(leaseItems, opts.bufferMb, quality);
      const playlist: Array<MediaItem> = MediaServerPlaybackLeaseRegistry.playlistFor(leaseId, leaseItems);
      const route: PlayerRouteParams = networkRoute(playlist, index, engine);
      route.rememberPlaybackPosition = opts.rememberPlaybackPosition;
      if (opts.rememberPlaybackPosition && resumePositionMs !== undefined && resumePositionMs > 0) {
        route.resumePositionMs = resumePositionMs;
      }
      await pushPlayer(opts.ui, route);
    },
    onCopyItems: async (items: ReadonlyArray<MediaServerItem>, destinationDirPath: string): Promise<void> => {
      const host: common.Context | undefined = opts.ui.getHostContext();
      if (host === undefined) return;
      await opts.browser.copyItemsToLocal(
        host as common.UIAbilityContext,
        items,
        destinationDirPath,
        `ms:${opts.server.id}:${opts.item.id}`
      );
    },
    onTogglePlayed: (itemId: string, played: boolean): Promise<void> => opts.browser.setPlayed(itemId, played),
    onNeedsReauth: opts.onNeedsReauth
  };
  const payload: PosterDetailPayload = {
    group,
    posterFile: opts.posterFile,
    isNetwork: true,
    language: 'zh-CN',
    backdropMode: opts.backdropMode,
    endpoints: { apiBase: DEFAULT_TMDB_API_BASE, imageBase: DEFAULT_TMDB_IMAGE_BASE },
    thumbOf: (): string | undefined => undefined,
    fileFactsOf: (): DetailFileFacts | undefined => undefined,
    progressOf: (): EpisodeProgress | undefined => undefined,
    refreshProgress: async (): Promise<void> => {},
    onPlaySeason: async (): Promise<void> => {},
    onPlayMovie: async (): Promise<void> => {},
    mediaServer: adapter,
    localTargets: opts.localTargets,
    defaultEngine: opts.defaultEngine,
    rememberPlaybackPosition: opts.rememberPlaybackPosition
  };
  openPosterDetail(opts.ui, payload);
}
