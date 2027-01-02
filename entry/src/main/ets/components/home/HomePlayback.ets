import { UIContext } from '@kit.ArkUI';
import { MediaItem } from '../../media/MediaItem';
import { PlayerEngineId } from '../../player/PlayerEngine';
import { ServerBrowser, ServerOpenResult } from '../../media/ServerBrowser';
import { WebDavPlaybackLeaseRegistry } from '../../media/WebDavPlaybackLease';
import { CredentialVault } from '../../data/CredentialVault';
import { MediaServerClient } from '../../media/MediaServerClient';
import { MediaServerError, MediaServerItem } from '../../media/MediaServerCore';
import { formatMediaServerContinueTitle } from '../../media/MediaServerBrowser';
import { MediaServerLeaseItem, MediaServerPlaybackLeaseRegistry } from '../../media/MediaServerPlaybackLease';
import type { MediaServerWatchWorkRef } from '../../data/WatchMarkSync';
import { VodLeaseHandle, VodPlaybackLeaseRegistry } from '../../media/VodPlaybackLease';
import { VodEpisodeEntry, VodPlayRoute, VodStreamCandidate, sanitizeVodStreamUrl } from '../../media/VodModel';
import { BtSourceService, StremioVodQueryResult } from '../../media/BtSourceService';
import { BtSourceCategory, BtSourceRule } from '../../media/BtSubscriptionModel';
import { BtSubscriptionService } from '../../media/BtSubscriptionService';
import { VodSourceService, VodWebSearchResult, isOnlineRuleHttpPlaintext, withDefaultReferer } from '../../media/VodSourceService';
import { LocalFolderRepository, resolvePickerPath, hasSupportedVideoSuffix } from '../../media/LocalFolderRepository';
import { BtDownloadManager, BtDownloadTaskDetail, BtDownloadTaskView } from '../../media/BtDownloadManager';
import { btExtra, btPlaybackTitle, compareBtFilePaths } from '../bt/BtFileOrder';
import type { TorrentFileInfo } from 'libxplayer_torrent.so';
import { buildFolderView, buildChildFolderViews, VideoEntry } from '../../media/FolderBrowseModel';
import { PlaybackHistoryRecord } from '../../data/PlaybackHistoryModel';
import { continueQueue, playlistFor, PlaylistSlice } from '../../data/HomeNavigationModel';
import { relativeServerView, resumePositionOf, toServerAbsolute, toServerRelative } from '../../data/HomePageModel';
import { folderKey } from '../../data/FolderTrackModel';
import { AppPreferences, BrowseLocation } from '../../data/PreferencesModel';
import { common } from '@kit.AbilityKit';
import { getServerProtocol, SavedServer } from '../../data/ServerModel';
import { NetworkProgressStore, NetworkResumeLocator } from '../../data/NetworkProgressStore';
import { btContinueMagnet, UnifiedContinueItem } from '../../data/UnifiedContinueModel';
import { DEFAULT_TRACKER_LIST_URL } from '../../media/TrackerListModel';
import { networkPlaylist, networkSubtitlePaths } from './HomeEntries';
import { BtResumePrebufferHint, BtStreamPlayback, BtStreamSession, formatBtErrorMessage, setBtPlayerPlayback, stopBtPlayerPlayback } from '../../media/BtStreamSession';

export interface PlayerRouteParams {
  media: MediaItem;
  engineId: PlayerEngineId;
  rememberPlaybackPosition: boolean;
  historyEntry: boolean;
  resumePositionMs?: number;
  playlist?: ReadonlyArray<MediaItem>;
  playlistIndex?: number;
  folderKey?: string;
}

export function pushPlayer(ui: UIContext, route: PlayerRouteParams, leaseId?: string): Promise<void> {
  return ui.getRouter().pushUrl({ url: 'pages/PlayerPage', params: route }).catch(async (): Promise<void> => {
    if (leaseId !== undefined) {
      if (MediaServerPlaybackLeaseRegistry.isLeaseUri(route.media.uri)) {
        await MediaServerPlaybackLeaseRegistry.close(leaseId);
      } else if (VodPlaybackLeaseRegistry.isLeaseUri(route.media.uri)) {
        await VodPlaybackLeaseRegistry.close(leaseId);
      } else {
        await WebDavPlaybackLeaseRegistry.close(leaseId);
      }
    } else await stopBtPlayerPlayback(route.media.uri);
  });
}

export function pushBtPlayback(ui: UIContext, playback: BtStreamPlayback, engine: PlayerEngineId,
  resumeMs: number = playback.resumePositionMs): Promise<void> {
  void stopBtPlayerPlayback().catch((): void => {});
  setBtPlayerPlayback(playback);
  return pushPlayer(ui, {
    media: { id: 'bt-stream', uri: playback.streamUrl, title: playback.title }, engineId: engine,
    rememberPlaybackPosition: false, historyEntry: false,
    resumePositionMs: resumeMs > 0 ? resumeMs : undefined
  });
}

export function localRoute(media: MediaItem, engine: PlayerEngineId, historyEntry: boolean, remember: boolean,
  r: PlaybackHistoryRecord | undefined, playlist?: ReadonlyArray<MediaItem>): PlayerRouteParams {
  const route: PlayerRouteParams = { media: media, engineId: engine, rememberPlaybackPosition: remember, historyEntry: historyEntry };
  if (r !== undefined && resumePositionOf(r.positionMs) !== undefined && !r.completed && remember) route.resumePositionMs = r.positionMs;
  const index: number = playlist?.findIndex((item: MediaItem): boolean => item.id === media.id) ?? -1;
  if (playlist !== undefined && index >= 0) {
    route.media = playlist[index];
    route.playlist = playlist;
    route.playlistIndex = index;
  }
  return route;
}

export function localPlaylistRoute(slice: PlaylistSlice, engine: PlayerEngineId, remember: boolean,
  recordFor: (id: string) => PlaybackHistoryRecord | undefined, mediaIdFor: (relativePath: string) => string,
  displayTitles?: ReadonlyArray<string | undefined>): PlayerRouteParams {
  const items: Array<MediaItem> = slice.items.map((v: VideoEntry, index: number): MediaItem => {
    const uri: string = mediaIdFor(v.relativePath);
    return { id: uri, uri: uri, title: v.name, displayTitle: displayTitles?.[index] };
  });
  return localRoute(items[slice.index], engine, false, remember, recordFor(items[slice.index].id), items);
}

export function btSavedPlaylist(detail: BtDownloadTaskDetail | undefined, uri: string): Array<MediaItem> {
  if (detail === undefined) return [];
  const videos: Array<MediaItem> = [];
  for (const saved of detail.savedFiles) {
    const file = detail.files.find((entry: TorrentFileInfo): boolean => entry.index === saved.fileIndex);
    const path = file?.path ?? saved.relativePath;
    if (file?.isVideo ?? hasSupportedVideoSuffix(path)) videos.push({ id: saved.uri, uri: saved.uri, title: path });
  }
  const selected = videos.find((item: MediaItem): boolean => item.uri === uri);
  if (selected === undefined) return [];
  const extra = btExtra(selected.title);
  return videos.filter((item: MediaItem): boolean => btExtra(item.title) === extra)
    .sort((a: MediaItem, b: MediaItem): number => compareBtFilePaths(a.title, b.title))
    .map((item: MediaItem): MediaItem => ({
      id: item.id, uri: item.uri, title: item.title.split(/[\\/]/).pop() ?? item.title, displayTitle: btPlaybackTitle(item.title)
    }));
}

export async function localContinueRoute(context: common.UIAbilityContext, folders: LocalFolderRepository,
  settings: AppPreferences, media: MediaItem, record: PlaybackHistoryRecord | undefined,
  cachedBase: string, cachedPaths: Array<string>, resolvedWorkTitle?: string): Promise<PlayerRouteParams> {
  const workTitle: string = resolvedWorkTitle !== undefined ? resolvedWorkTitle.trim() : '';
  const manager = BtDownloadManager.get(context);
  const task = manager.list().find((row: BtDownloadTaskView): boolean => row.savedLocalPaths.includes(media.uri));
  const detail = task === undefined ? undefined : manager.detail(task.taskId);
  if (detail !== undefined) {
    return localRoute(media, settings.defaultEngine, true, settings.rememberPlaybackPosition, record,
      btSavedPlaylist(detail, media.uri));
  }
  const path = resolvePickerPath(media.uri);
  for (const folder of settings.localFolders ?? []) {
    const base = resolvePickerPath(folder.uri)?.replace(/\/+$/, '');
    if (base === undefined || path === undefined || !path.startsWith(base + '/')) continue;
    const paths = base === cachedBase ? cachedPaths : (await folders.listVideoPaths(folder)).relativePaths;
    const relative = path.slice(base.length);
    const directory = relative.slice(0, relative.lastIndexOf('/'));
    const view = buildFolderView(paths, directory);
    const index = view.videos.findIndex((v: VideoEntry): boolean => v.relativePath === relative);
    if (index < 0) break;
    const parent = directory.slice(0, directory.lastIndexOf('/'));
    const parentView = buildFolderView(paths, parent);
    const queue = (directory === '' ? undefined : continueQueue({ kind: 'local', rootId: folder.uri, path: parent },
      parentView, relative, buildChildFolderViews(paths, parentView.folders))) ??
      continueQueue({ kind: 'local', rootId: folder.uri, path: directory }, view, relative);
    const slice = queue ?? playlistFor(view.videos, index);
    const titles: ReadonlyArray<string | undefined> | undefined = queue?.titles !== undefined && workTitle.length > 0
      ? queue.titles.map((entry: string): string => {
        const sep: number = entry.lastIndexOf(' · ');
        return sep >= 0 ? `${workTitle}${entry.slice(sep)}` : workTitle;
      })
      : (queue === undefined && workTitle.length > 0
        ? slice.items.map((_: VideoEntry, i: number): string | undefined => i === slice.index ? workTitle : undefined)
        : queue?.titles);
    const route = localPlaylistRoute(slice, settings.defaultEngine,
      settings.rememberPlaybackPosition, (): PlaybackHistoryRecord | undefined => record,
      (p: string): string => p === relative ? media.uri : folders.uriFor(base, p), titles);
    route.historyEntry = true;
    route.folderKey = folderKey('local', folder.uri, directory);
    return route;
  }
  return localRoute(workTitle.length > 0
    ? { id: media.id, uri: media.uri, title: media.title, durationMs: media.durationMs, displayTitle: workTitle }
    : media, settings.defaultEngine, true, settings.rememberPlaybackPosition, record);
}

function tryLease(browser: ServerBrowser, paths: ReadonlyArray<string>, subtitles: ReadonlyArray<ReadonlyArray<string>>): string | undefined {
  try {
    return browser.leaseForPaths(paths, subtitles);
  } catch (_) {
    return undefined; // NETWORK_SESSION_CLOSED: an earlier lease took the session
  }
}

// Undefined means no lease: failed, or superseded while reconnecting (isCurrent() false).
export async function leaseNetwork(browser: ServerBrowser, serverPrefix: string, dirPath: string, paths: ReadonlyArray<string>,
  subtitles: ReadonlyArray<ReadonlyArray<string>>, isCurrent: () => boolean): Promise<string | undefined> {
  if (!isCurrent()) return undefined;
  const leaseId: string | undefined = tryLease(browser, paths, subtitles);
  if (leaseId !== undefined) return leaseId;
  const connected: boolean = await browser.ensureSession(toServerAbsolute(serverPrefix, dirPath))
    .then((result): boolean => result === 'ok', (): boolean => false);
  return connected && isCurrent() ? tryLease(browser, paths, subtitles) : undefined;
}

export function networkRoute(items: ReadonlyArray<MediaItem>, index: number, engine: PlayerEngineId): PlayerRouteParams {
  return { media: items[index], engineId: engine, rememberPlaybackPosition: false, historyEntry: false, playlist: items, playlistIndex: index };
}

/** Shared by directory cards and the poster detail page. */
export async function pushNetworkPlaylist(ui: UIContext, browser: ServerBrowser, prefix: string, location: BrowseLocation,
  slice: PlaylistSlice, engine: PlayerEngineId, isCurrent: () => boolean, onBeforePush: () => void, resumeMs?: number,
  displayTitles?: ReadonlyArray<string | undefined>): Promise<void> {
  const paths: Array<string> = slice.items.map((video: VideoEntry): string => toServerAbsolute(prefix, video.relativePath));
  const leaseId: string | undefined = browser.ownsServer(location.rootId) ?
    await leaseNetwork(browser, prefix, location.path, paths, networkSubtitlePaths(slice.items), isCurrent) : undefined;
  if (!isCurrent()) {
    if (leaseId !== undefined) void WebDavPlaybackLeaseRegistry.close(leaseId);
    return;
  }
  if (leaseId === undefined) {
    ui.getPromptAction().showToast({ message: '连接服务器失败，请重试' });
    return;
  }
  const items: ReadonlyArray<MediaItem> = networkPlaylist(leaseId, slice.items);
  const route: PlayerRouteParams = networkRoute(displayTitles === undefined ? items : items.map((item: MediaItem, index: number): MediaItem => ({
    id: item.id, uri: item.uri, title: item.title, durationMs: item.durationMs, displayTitle: displayTitles[index]
  })), slice.index, engine);
  route.folderKey = folderKey(location.kind, location.rootId, location.path);
  if (resumeMs !== undefined) route.resumePositionMs = resumeMs;
  onBeforePush();
  await pushPlayer(ui, route, leaseId);
}

export async function openRemoteContinue(ui: UIContext, context: common.UIAbilityContext, item: UnifiedContinueItem,
  settings: AppPreferences, networkStore: NetworkProgressStore, isCurrent: () => boolean, onBeforePush: () => void,
  onRemove: () => void, onRetry: () => void, onOpenVodDetail?: (item: UnifiedContinueItem) => void,
  resolvedWorkTitle?: string): Promise<void> {
  if (item.sourceKind === 'bt') {
    const magnet: string | undefined = btContinueMagnet(item.btInfoHash ?? '', item.btTrackers);
    if (magnet === undefined || item.btFileIndex === undefined) return;
    const session: BtStreamSession = new BtStreamSession(context, (settings.btStreamCacheLimitMb ?? 2048) * 1024 * 1024);
    try {
      await session.prepare({ magnet }, settings.btTrackerListUrl ?? DEFAULT_TRACKER_LIST_URL);
      if (!isCurrent()) { await session.stop(); return; }
      const resumeHint: BtResumePrebufferHint | undefined = item.positionMs > 0 && item.durationMs > 0
        ? { positionMs: item.positionMs, durationMs: item.durationMs }
        : undefined;
      const playback: BtStreamPlayback = await session.start(item.btFileIndex,
        settings.rememberPlaybackPosition, settings.btPrebufferMb ?? 2, resumeHint);
      if (!isCurrent()) { await playback.stop(); return; }
      onBeforePush();
      await pushBtPlayback(ui, playback, settings.defaultEngine, item.positionMs);
    } catch (error) {
      await session.stop();
      if (isCurrent()) showContinueFailure(ui, formatBtErrorMessage(error as Error), onRetry, onRemove);
    }
    return;
  }

  if (item.sourceKind === 'jellyfin' || item.sourceKind === 'emby') {
    await openMediaServerContinue(ui, item, settings, isCurrent, onBeforePush, onRetry);
    return;
  }

  if (item.sourceKind === 'vod') {
    await openVodContinue(ui, context, item, settings, isCurrent, onBeforePush, onRemove, onRetry, onOpenVodDetail);
    return;
  }

  const server: SavedServer | undefined = settings.servers?.find((entry: SavedServer): boolean => entry.id === item.serverId);
  if (server === undefined) {
    ui.showAlertDialog({ message: '原服务器已移除', primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '移除播放记录', action: onRemove } });
    return;
  }
  if (item.networkKey === undefined) return;
  const browser: ServerBrowser = new ServerBrowser();
  browser.subtitleLanguagePriority = settings.subtitleLanguagePriority;
  let failure: string = '';
  try {
    const locator: NetworkResumeLocator | undefined = await networkStore.readLocator(item.networkKey);
    const path: string | undefined = locator === undefined ? undefined : toServerRelative(server.path, locator.path);
    if (!isCurrent()) return;
    if (locator === undefined || locator.serverId !== server.id || locator.sourceKind !== getServerProtocol(server) ||
      path === undefined || path === '/') {
      failure = '原播放路径已失效，请在服务器目录中重新打开视频。';
      return;
    }
    const directory: string = path.slice(0, path.lastIndexOf('/')) || '/';
    const absolute: string = toServerAbsolute(server.path, directory);
    const result: ServerOpenResult = await browser.open(server, absolute);
    if (result !== 'ok') {
      failure = result === 'needs-password' ? '无法验证身份，请在网络页编辑服务器并更新账号和密码。' :
        result === 'not-webdav' ? '当前地址未提供 WebDAV 服务，请在网络页检查服务器路径。' :
          '无法连接原目录，请检查网络和服务器地址。';
      return;
    }
    if (!isCurrent()) return;
    const view = relativeServerView(server.path, await browser.list(absolute));
    if (!isCurrent()) return;
    const index: number = view.videos.findIndex((video: VideoEntry): boolean => video.relativePath === path);
    if (index < 0) {
      failure = '原目录中未找到视频，请检查文件是否已移动或重命名。';
      return;
    }
    const location: BrowseLocation = { kind: 'server', rootId: server.id, path: directory };
    const queue = continueQueue(location, view, path);
    const slice = queue ?? playlistFor(view.videos, index);
    const workTitle: string = resolvedWorkTitle !== undefined ? resolvedWorkTitle.trim() : '';
    const titles: ReadonlyArray<string | undefined> | undefined = queue?.titles !== undefined && workTitle.length > 0
      ? queue.titles.map((entry: string): string => {
        const sep: number = entry.lastIndexOf(' · ');
        return sep >= 0 ? `${workTitle}${entry.slice(sep)}` : workTitle;
      })
      : (queue === undefined && workTitle.length > 0
        ? slice.items.map((_: VideoEntry, i: number): string | undefined => i === slice.index ? workTitle : undefined)
        : queue?.titles);
    await pushNetworkPlaylist(ui, browser, server.path, location, slice, settings.defaultEngine,
      isCurrent, onBeforePush, item.positionMs, titles);
  } catch (_) {
    failure = '无法读取原视频，请检查连接和目录访问权限。';
  } finally {
    await browser.close();
    if (failure !== '' && isCurrent()) showContinueFailure(ui, failure, onRetry, onRemove);
  }
}

async function openVodContinue(
  ui: UIContext,
  context: common.UIAbilityContext,
  item: UnifiedContinueItem,
  settings: AppPreferences,
  isCurrent: () => boolean,
  onBeforePush: () => void,
  onRemove: () => void,
  onRetry: () => void,
  onOpenVodDetail?: (item: UnifiedContinueItem) => void
): Promise<void> {
  if (item.vodSourceKind === 'web-selector') {
    if (isCurrent()) {
      if (onOpenVodDetail !== undefined) {
        onOpenVodDetail(item);
        return;
      }
      try {
        ui.getPromptAction().showToast({ message: '请从聚合详情页重新选线播放' });
      } catch (_) {}
    }
    return;
  }
  if (item.vodSourceKind === 'maccms') {
    await openMacCmsContinue(ui, context, item, settings, isCurrent, onBeforePush, onRemove, onRetry, onOpenVodDetail);
    return;
  }
  if (item.vodSourceKind !== 'stremio-http' || item.vodImdbId === undefined || item.vodImdbId.trim().length === 0) {
    if (isCurrent()) {
      showContinueFailure(ui, '该在线片源需在作品详情页重新选择线路起播。', onRetry, onRemove);
    }
    return;
  }
  try {
    const isEpisode: boolean = item.vodSeasonNumber !== undefined && item.vodEpisodeNumber !== undefined &&
      item.vodSeasonNumber > 0 && item.vodEpisodeNumber > 0;
    const result: StremioVodQueryResult = isEpisode
      ? await BtSourceService.queryStremioEpisodeStreams(
          item.vodImdbId, item.vodSeasonNumber ?? 1, item.vodEpisodeNumber ?? 1, context.cacheDir, true)
      : await BtSourceService.queryStremioMovieStreams(item.vodImdbId, context.cacheDir, true);
    if (!isCurrent()) return;
    if (result.streams.length === 0) {
      showContinueFailure(ui, '当前暂无可用的在线直链，请前往详情页重新选线。', onRetry, onRemove);
      return;
    }
    const preferred: VodStreamCandidate | undefined = result.streams.find(
      (candidate: VodStreamCandidate): boolean => candidate.sourceId === item.vodSourceId
    );
    const activeCandidate: VodStreamCandidate = preferred ?? result.streams[0];
    const rawTitle: string = item.vodRawTitle ?? item.title;
    const lease: VodLeaseHandle = VodPlaybackLeaseRegistry.create(
      [{
        title: item.title,
        episodeLabel: item.vodEpisodeLabel ?? '',
        seasonNumber: item.vodSeasonNumber,
        episodeNumber: item.vodEpisodeNumber,
        alternatives: result.streams,
        initialCandidateId: activeCandidate.id
      }],
      0,
      {
        workKey: item.vodWorkKey ?? item.id,
        sourceId: activeCandidate.sourceId,
        sourceName: activeCandidate.sourceName,
        sourceKind: activeCandidate.sourceKind,
        title: rawTitle,
        episodeLabel: item.vodEpisodeLabel ?? '',
        seasonNumber: item.vodSeasonNumber,
        episodeNumber: item.vodEpisodeNumber,
        imdbId: item.vodImdbId,
        mediaCategory: item.vodMediaCategory ?? (isEpisode ? 'tv' : 'movie')
      }
    );
    const route: PlayerRouteParams = {
      media: lease.playlist[0],
      engineId: settings.defaultEngine,
      rememberPlaybackPosition: false,
      historyEntry: false,
      resumePositionMs: item.positionMs > 0 ? item.positionMs : undefined
    };
    onBeforePush();
    await pushPlayer(ui, route, lease.leaseId);
  } catch (_) {
    if (isCurrent()) {
      showContinueFailure(ui, '在线流解析失败，请检查网络或前往详情页重新选线。', onRetry, onRemove);
    }
  }
}

async function openMacCmsContinue(
  ui: UIContext,
  context: common.UIAbilityContext,
  item: UnifiedContinueItem,
  settings: AppPreferences,
  isCurrent: () => boolean,
  onBeforePush: () => void,
  onRemove: () => void,
  onRetry: () => void,
  onOpenVodDetail?: (item: UnifiedContinueItem) => void
): Promise<void> {
  const openDetailFallback = (toastMsg: string): void => {
    if (!isCurrent()) return;
    if (onOpenVodDetail !== undefined) {
      onOpenVodDetail(item);
      return;
    }
    try {
      ui.getPromptAction().showToast({ message: toastMsg });
    } catch (_) {}
  };
  const rawTitle: string = (item.vodRawTitle ?? item.title).trim();
  const targetSourceId: string = (item.vodSourceId ?? '').trim();
  if (rawTitle.length === 0 || targetSourceId.length === 0) {
    openDetailFallback('请从聚合详情页重新选线播放');
    return;
  }
  try {
    const subService: BtSubscriptionService = BtSubscriptionService.forCache(context.cacheDir);
    const macRules: Array<BtSourceRule> = await subService.activeMacCmsRules();
    const rule: BtSourceRule | undefined = macRules.find((r: BtSourceRule): boolean => r.id === targetSourceId);
    if (!isCurrent()) return;
    if (rule === undefined || isOnlineRuleHttpPlaintext(rule)) {
      openDetailFallback('该资源站需在详情页确认或重新选线');
      return;
    }
    const category: BtSourceCategory = item.vodMediaCategory ?? 'other';
    const searchRes: VodWebSearchResult = await VodSourceService.searchWebWorks(
      rawTitle,
      category,
      context.cacheDir,
      [rawTitle],
      item.vodSeasonNumber
    );
    if (!isCurrent()) return;
    const group = searchRes.groups.find((g): boolean => g.rule.id === rule.id);
    if (group === undefined || group.candidates.length === 0) {
      openDetailFallback('暂未匹配到直链，请在详情页重新选线');
      return;
    }
    const routes: Array<VodPlayRoute> = await VodSourceService.loadWebWorkRoutes(rule, group.candidates[0], false, false);
    if (!isCurrent()) return;
    const targetEpNum: number | undefined = item.vodEpisodeNumber;
    const targetLabel: string = (item.vodEpisodeLabel ?? '').trim().toLowerCase();
    const directCandidates: Array<VodStreamCandidate> = [];
    const originMatch: RegExpExecArray | null = /^(https?:\/\/[^/?#]+)/i.exec(rule.searchUrl.trim());
    const ruleOrigin: string = originMatch !== null ? originMatch[1] : '';
    for (let i: number = 0; i < routes.length; i++) {
      const route: VodPlayRoute = routes[i];
      let matchedEp: VodEpisodeEntry | undefined = route.episodes.find((ep: VodEpisodeEntry): boolean => {
        if (targetEpNum !== undefined && targetEpNum > 0 && ep.episodeNumber === targetEpNum) return true;
        return targetLabel.length > 0 && ep.label.trim().toLowerCase() === targetLabel;
      });
      if (matchedEp === undefined && targetEpNum === undefined && targetLabel.length === 0 && route.episodes.length > 0) {
        matchedEp = route.episodes[0];
      }
      if (matchedEp === undefined) continue;
      for (let j: number = 0; j < matchedEp.streams.length; j++) {
        const st: VodStreamCandidate = matchedEp.streams[j];
        const rawStream: string = (st.streamUrl ?? '').trim();
        if (rawStream.length === 0) continue;
        const safeUrl: string | undefined = sanitizeVodStreamUrl(rawStream, false, false);
        if (safeUrl === undefined) continue;
        directCandidates.push({
          id: st.id,
          sourceId: st.sourceId,
          sourceName: st.sourceName,
          sourceKind: 'maccms',
          routeLabel: st.routeLabel,
          title: st.title,
          streamUrl: safeUrl,
          pageUrl: st.pageUrl,
          headers: ruleOrigin.length > 0 ? withDefaultReferer(st.headers, ruleOrigin) : st.headers,
          episodeNumber: st.episodeNumber,
          seasonNumber: st.seasonNumber,
          format: st.format
        });
      }
    }
    if (directCandidates.length === 0) {
      openDetailFallback('当前线路需在详情页嗅探解析');
      return;
    }
    const activeCandidate: VodStreamCandidate = directCandidates[0];
    const lease: VodLeaseHandle = VodPlaybackLeaseRegistry.create(
      [{
        title: item.title,
        episodeLabel: item.vodEpisodeLabel ?? '',
        seasonNumber: item.vodSeasonNumber,
        episodeNumber: item.vodEpisodeNumber,
        alternatives: directCandidates,
        initialCandidateId: activeCandidate.id
      }],
      0,
      {
        workKey: item.vodWorkKey ?? item.id,
        sourceId: rule.id,
        sourceName: rule.name,
        sourceKind: 'maccms',
        title: rawTitle,
        episodeLabel: item.vodEpisodeLabel ?? '',
        seasonNumber: item.vodSeasonNumber,
        episodeNumber: item.vodEpisodeNumber,
        imdbId: item.vodImdbId,
        mediaCategory: category
      }
    );
    const route: PlayerRouteParams = {
      media: lease.playlist[0],
      engineId: settings.defaultEngine,
      rememberPlaybackPosition: false,
      historyEntry: false,
      resumePositionMs: item.positionMs > 0 ? item.positionMs : undefined
    };
    onBeforePush();
    await pushPlayer(ui, route, lease.leaseId);
  } catch (_) {
    if (isCurrent()) {
      showContinueFailure(ui, '苹果CMS 线路解析失败，请检查网络或前往详情页重新选线。', onRetry, onRemove);
    }
  }
}

function showContinueFailure(ui: UIContext, message: string, onRetry: () => void, onRemove: () => void): void {
  ui.showAlertDialog({ title: '无法继续观看', message, buttons: [
    { value: '取消', action: (): void => {} },
    { value: '移除播放记录', action: onRemove },
    { value: '重试', action: onRetry }
  ] });
}

function showMediaServerContinueFailure(ui: UIContext, message: string, onRetry?: () => void): void {
  if (onRetry !== undefined) {
    ui.showAlertDialog({ title: '无法继续观看', message, buttons: [
      { value: '取消', action: (): void => {} },
      { value: '重试', action: onRetry }
    ] });
    return;
  }
  ui.showAlertDialog({ title: '无法继续观看', message, primaryButton: { value: '确定', action: (): void => {} } });
}

async function openMediaServerContinue(ui: UIContext, item: UnifiedContinueItem, settings: AppPreferences,
  isCurrent: () => boolean, onBeforePush: () => void, onRetry: () => void): Promise<void> {
  const server: SavedServer | undefined = settings.servers?.find((entry: SavedServer): boolean => entry.id === item.serverId);
  if (server === undefined) {
    showMediaServerContinueFailure(ui, '原服务器已移除');
    return;
  }
  const itemId: string | undefined = item.mediaServerItemId;
  if (itemId === undefined || itemId.trim().length === 0) return;

  const vault: CredentialVault = new CredentialVault();
  const token: string | undefined = await vault.load(server.id).catch((): undefined => undefined);
  if (!isCurrent()) return;
  if (token === undefined || token.trim().length === 0 || server.serverUserId === undefined || server.serverUserId.trim().length === 0) {
    showMediaServerContinueFailure(ui, '登录凭证已失效，请在网络页编辑服务器并重新登录。');
    return;
  }

  const client: MediaServerClient = new MediaServerClient();
  try {
    const detail: MediaServerItem = await client.getItem(server, token, itemId);
    if (!isCurrent()) return;
    let queue: ReadonlyArray<MediaServerItem> = [detail];
    let startIndex: number = 0;
    if (detail.type === 'Episode' && detail.seriesId !== undefined && detail.seasonId !== undefined) {
      const episodes: ReadonlyArray<MediaServerItem> = await client.listEpisodes(server, token, detail.seriesId, detail.seasonId)
        .catch((): ReadonlyArray<MediaServerItem> => []);
      if (!isCurrent()) return;
      const foundIndex: number = episodes.findIndex((ep: MediaServerItem): boolean => ep.id === detail.id);
      if (foundIndex >= 0) {
        queue = episodes;
        startIndex = foundIndex;
      }
    }
    const leaseItems: Array<MediaServerLeaseItem> = queue.map((entry: MediaServerItem): MediaServerLeaseItem => {
      let watchWork: MediaServerWatchWorkRef | undefined = undefined;
      if (entry.type === 'Movie') {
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
        displayTitle: formatMediaServerContinueTitle(entry),
        durationMs: entry.runTimeMs > 0 ? entry.runTimeMs : undefined,
        watchWork
      };
    });
    const leaseId: string = MediaServerPlaybackLeaseRegistry.create(server, token, leaseItems, settings.networkBufferMb);
    const playlist: Array<MediaItem> = MediaServerPlaybackLeaseRegistry.playlistFor(leaseId, leaseItems);
    const route: PlayerRouteParams = networkRoute(playlist, startIndex, settings.defaultEngine);
    route.rememberPlaybackPosition = settings.rememberPlaybackPosition;
    const resumeMs: number = detail.userData.playbackPositionMs > 0 && !detail.userData.played
      ? detail.userData.playbackPositionMs : item.positionMs;
    if (settings.rememberPlaybackPosition && resumeMs > 0) {
      route.resumePositionMs = resumeMs;
    }
    onBeforePush();
    await pushPlayer(ui, route, leaseId);
  } catch (error) {
    if (!isCurrent()) return;
    if (error instanceof MediaServerError && error.code === 'INVALID_CREDENTIALS') {
      showMediaServerContinueFailure(ui, '登录已过期，请在网络页编辑服务器并重新登录。');
    } else if (error instanceof MediaServerError && error.code === 'NOT_FOUND') {
      showMediaServerContinueFailure(ui, '媒体服务器上已找不到该视频。');
    } else {
      showMediaServerContinueFailure(ui, '无法连接媒体服务器，请检查网络后重试。', onRetry);
    }
  }
}
