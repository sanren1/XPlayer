import { common } from '@kit.AbilityKit';
import {
  IndexedDirEntrySummary,
  IndexedMediaServerListSummary,
  IndexedPosterLayoutSummary,
  MediaLibraryIndex
} from '../data/MediaLibraryIndex';
import { decodeFolderViewEntries } from '../data/MediaLibraryIndexModel';
import { PosterMatchStore } from '../data/PosterMatchStore';
import { PreferencesStore } from '../data/Preferences';
import { SavedLocalFolder } from '../data/LocalFolderModel';
import { SavedServer, getServerProtocol, isMediaServerProtocol } from '../data/ServerModel';
import { CredentialVault } from '../data/CredentialVault';
import { PosterMatch, StoredMatch, matchSource } from './TmdbModel';
import { PosterGroup } from './PosterAggregateModel';
import { FolderView } from './FolderBrowseModel';
import { MediaServerItem } from './MediaServerCore';
import { MediaServerClient } from './MediaServerClient';
import {
  AggregateMatchCandidate,
  DiscoveryWorkItem,
  OwnedBadgeKind,
  OwnedEpisodeFile,
  OwnedMediaMatch,
  OwnedSourceKind,
  computeOwnedBadge,
  extractEpisodeNumberFromText,
  matchWorkAgainstCandidate
} from './AggregateDiscoveryModel';

const SERVER_SEARCH_TIMEOUT_MS: number = 5000;
const SERVER_SEARCH_LIMIT: number = 10;
const DEFAULT_FILE_SEARCH_LIMIT: number = 30;
const SNAPSHOT_YIELD_BATCH: number = 20;

async function yieldToEventLoop(): Promise<void> {
  await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
}

interface IndexedOwnedWork {
  readonly candidate: AggregateMatchCandidate;
  readonly match: OwnedMediaMatch;
}

interface IndexedOwnedFile {
  readonly lowerName: string;
  readonly match: OwnedMediaMatch;
}

/** In-memory snapshot of locally indexed folders and cached media-server entries for fast zero-network matching. */
export class OwnedLibrarySnapshot {
  private readonly works: Array<IndexedOwnedWork>;
  private readonly files: Array<IndexedOwnedFile>;

  constructor(works: Array<IndexedOwnedWork>, files: Array<IndexedOwnedFile>) {
    this.works = works;
    this.files = files;
  }

  matchesForWork(work: DiscoveryWorkItem): Array<OwnedMediaMatch> {
    const out: Array<OwnedMediaMatch> = [];
    const seen: Set<string> = new Set<string>();
    for (let i: number = 0; i < this.works.length; i++) {
      const entry: IndexedOwnedWork = this.works[i];
      if (seen.has(entry.match.id)) continue;
      if (matchWorkAgainstCandidate(work, entry.candidate)) {
        seen.add(entry.match.id);
        out.push(entry.match);
      }
    }
    return out;
  }

  badgeForWork(work: DiscoveryWorkItem): OwnedBadgeKind {
    return computeOwnedBadge(this.matchesForWork(work));
  }

  searchFiles(keyword: string, limit: number = DEFAULT_FILE_SEARCH_LIMIT): Array<OwnedMediaMatch> {
    const needle: string = keyword.trim().toLowerCase();
    if (needle.length === 0) return [];
    const out: Array<OwnedMediaMatch> = [];
    const seen: Set<string> = new Set<string>();
    for (let i: number = 0; i < this.files.length; i++) {
      const entry: IndexedOwnedFile = this.files[i];
      if (seen.has(entry.match.id)) continue;
      if (entry.lowerName.includes(needle)) {
        seen.add(entry.match.id);
        out.push(entry.match);
        if (out.length >= limit) break;
      }
    }
    return out;
  }
}

function resolveSourceKind(sourceKind: 'local' | 'server', server: SavedServer | undefined): OwnedSourceKind {
  if (sourceKind === 'local') return 'local';
  if (server === undefined) return 'webdav';
  return getServerProtocol(server);
}

function resolveSourceName(
  sourceKind: 'local' | 'server',
  rootId: string,
  folderMap: ReadonlyMap<string, SavedLocalFolder>,
  serverMap: ReadonlyMap<string, SavedServer>
): string {
  if (sourceKind === 'local') {
    return folderMap.get(rootId)?.title ?? '本地文件夹';
  }
  return serverMap.get(rootId)?.name ?? '服务器';
}

function firstTitleFromMatch(stored: StoredMatch | undefined): string | undefined {
  if (stored === undefined || stored === 'none' || stored.titles === undefined) return undefined;
  const keys: Array<string> = Object.keys(stored.titles);
  if (keys.length === 0) return undefined;
  const text: string = stored.titles[keys[0]];
  return text.length > 0 ? text : undefined;
}

function buildPosterGroupSubtitle(group: PosterGroup): string {
  if (group.kind === 'tv') {
    if (group.badge !== undefined && group.badge.trim().length > 0) {
      return group.badge.trim();
    }
    let total: number = 0;
    for (let i: number = 0; i < group.seasons.length; i++) {
      total += group.seasons[i].episodes.length;
    }
    return total > 0 ? `共 ${total} 集` : '剧集';
  }
  return group.parsed.year !== undefined ? `${group.parsed.year} · 电影` : '电影';
}

interface EpisodePathInfo {
  readonly path?: string;
  readonly name?: string;
}

function firstEpisodePath(group: PosterGroup): EpisodePathInfo {
  if (group.kind === 'movie' && group.video !== undefined) {
    return { path: group.video.relativePath, name: group.video.name };
  }
  for (let i: number = 0; i < group.seasons.length; i++) {
    const eps = group.seasons[i].episodes;
    if (eps.length > 0) {
      return { path: eps[0].video.relativePath, name: eps[0].video.name };
    }
  }
  return {};
}

function mediaServerItemToMatch(server: SavedServer, item: MediaServerItem): OwnedMediaMatch {
  const sourceKind: OwnedSourceKind = getServerProtocol(server) === 'emby' ? 'emby' : 'jellyfin';
  const typeLabel: string = item.type === 'Series' ? '剧集' : (item.type === 'Episode' ? '剧集' : '电影');
  const subtitle: string = item.productionYear !== undefined ? `${item.productionYear} · ${typeLabel}` : typeLabel;
  return {
    id: `ms|${server.id}|${item.id}`,
    sourceKind,
    sourceName: server.name,
    title: item.name,
    subtitle,
    tmdbId: item.tmdbId,
    serverId: server.id,
    mediaItemId: item.id,
    mediaItemType: item.type
  };
}

function parsePosterGroups(json: string): Array<PosterGroup> {
  try {
    const parsed: Object = JSON.parse(json) as Object;
    return Array.isArray(parsed) ? parsed as Array<PosterGroup> : [];
  } catch (_) {
    return [];
  }
}

function parseTitlesMap(json: string): Record<string, string> {
  try {
    const parsed: Object = JSON.parse(json) as Object;
    if (parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return parsed as Record<string, string>;
    }
    return {};
  } catch (_) {
    return {};
  }
}

function parseMediaServerItems(json: string): Array<MediaServerItem> {
  try {
    const parsed: Object = JSON.parse(json) as Object;
    return Array.isArray(parsed) ? parsed as Array<MediaServerItem> : [];
  } catch (_) {
    return [];
  }
}

/**
 * Loads a local-only snapshot from SQLite (`xplayer_library.db`) and PosterMatchStore.
 * Never performs network requests, so poster-wall badging stays fast and never wakes sleeping NAS servers.
 */
export async function buildOwnedSnapshot(context: common.UIAbilityContext): Promise<OwnedLibrarySnapshot> {
  const index: MediaLibraryIndex = MediaLibraryIndex.shared();
  await index.init(context, context.cacheDir);

  const prefsResult = await new PreferencesStore(context).load();
  const storedMatches: Map<string, StoredMatch> = await new PosterMatchStore(context).load();
  const layoutSummaries: Array<IndexedPosterLayoutSummary> = await index.listAllPosterLayoutSummaries();
  const dirSummaries: Array<IndexedDirEntrySummary> = await index.listAllDirEntrySummaries();
  const msSummaries: Array<IndexedMediaServerListSummary> = await index.listAllMediaServerListSummaries();

  const folderMap: Map<string, SavedLocalFolder> = new Map<string, SavedLocalFolder>();
  const folders: Array<SavedLocalFolder> = prefsResult.settings.localFolders ?? [];
  for (let i: number = 0; i < folders.length; i++) {
    folderMap.set(folders[i].uri, folders[i]);
  }
  const serverMap: Map<string, SavedServer> = new Map<string, SavedServer>();
  const servers: Array<SavedServer> = prefsResult.settings.servers ?? [];
  for (let i: number = 0; i < servers.length; i++) {
    serverMap.set(servers[i].id, servers[i]);
  }

  const works: Array<IndexedOwnedWork> = [];
  const seenWorkIds: Set<string> = new Set<string>();
  const files: Array<IndexedOwnedFile> = [];
  const seenFileIds: Set<string> = new Set<string>();
  let parsedRows: number = 0;

  for (let i: number = 0; i < layoutSummaries.length; i++) {
    const row: IndexedPosterLayoutSummary = layoutSummaries[i];
    const groups: Array<PosterGroup> = parsePosterGroups(row.groupsJson);
    const titles: Record<string, string> = parseTitlesMap(row.titlesJson);
    const server: SavedServer | undefined = row.sourceKind === 'server' ? serverMap.get(row.rootId) : undefined;
    const sourceKind: OwnedSourceKind = resolveSourceKind(row.sourceKind, server);
    const sourceName: string = resolveSourceName(row.sourceKind, row.rootId, folderMap, serverMap);

    for (let j: number = 0; j < groups.length; j++) {
      const group: PosterGroup = groups[j];
      if (group.kind !== 'tv' && group.kind !== 'movie') continue;
      const id: string = `layout|${row.sourceKind}|${row.rootId}|${group.matchKey}`;
      if (seenWorkIds.has(id)) continue;
      seenWorkIds.add(id);

      const stored: StoredMatch | undefined = storedMatches.get(group.matchKey);
      const matchObj: PosterMatch | undefined = stored !== undefined && stored !== 'none' ? stored : undefined;
      const tmdbId: number | undefined = matchObj !== undefined && matchSource(matchObj) === 'tmdb' ? matchObj.id : undefined;
      const tmdbTitle: string | undefined = titles[group.matchKey] ?? firstTitleFromMatch(stored);
      const displayTitle: string = tmdbTitle !== undefined && tmdbTitle.trim().length > 0 ? tmdbTitle.trim() : group.title;
      const originalTitle: string | undefined = group.title !== displayTitle
        ? group.title
        : (group.parsed.query.length > 0 ? group.parsed.query : undefined);
      const year: number | undefined = matchObj?.year ?? group.parsed.year;
      const playInfo: EpisodePathInfo = firstEpisodePath(group);

      works.push({
        candidate: { title: displayTitle, originalTitle, year, tmdbId },
        match: {
          id,
          sourceKind,
          sourceName,
          title: displayTitle,
          subtitle: buildPosterGroupSubtitle(group),
          tmdbId,
          rootId: row.rootId,
          dirPath: row.dirPath,
          groupId: group.id,
          videoPath: playInfo.path,
          videoName: playInfo.name
        }
      });
    }
    parsedRows += 1;
    if (parsedRows % SNAPSHOT_YIELD_BATCH === 0) {
      await yieldToEventLoop();
    }
  }

  for (let i: number = 0; i < msSummaries.length; i++) {
    const row: IndexedMediaServerListSummary = msSummaries[i];
    const server: SavedServer | undefined = serverMap.get(row.serverId);
    if (server === undefined || !isMediaServerProtocol(getServerProtocol(server))) continue;
    const items: Array<MediaServerItem> = parseMediaServerItems(row.itemsJson);
    for (let j: number = 0; j < items.length; j++) {
      const item: MediaServerItem = items[j];
      const match: OwnedMediaMatch = mediaServerItemToMatch(server, item);
      if (item.type === 'Movie' || item.type === 'Series') {
        if (!seenWorkIds.has(match.id)) {
          seenWorkIds.add(match.id);
          works.push({
            candidate: {
              title: item.name,
              originalTitle: item.originalTitle,
              year: item.productionYear,
              tmdbId: item.tmdbId
            },
            match
          });
        }
      }
      if ((item.type === 'Movie' || item.type === 'Episode' || item.type === 'Video') && !seenFileIds.has(match.id)) {
        seenFileIds.add(match.id);
        files.push({
          lowerName: item.name.toLowerCase(),
          match
        });
      }
    }
    parsedRows += 1;
    if (parsedRows % SNAPSHOT_YIELD_BATCH === 0) {
      await yieldToEventLoop();
    }
  }

  for (let i: number = 0; i < dirSummaries.length; i++) {
    const row: IndexedDirEntrySummary = dirSummaries[i];
    const view: FolderView | undefined = decodeFolderViewEntries('[]', row.videosJson);
    if (view === undefined || view.videos.length === 0) continue;
    const server: SavedServer | undefined = row.sourceKind === 'server' ? serverMap.get(row.rootId) : undefined;
    const sourceKind: OwnedSourceKind = resolveSourceKind(row.sourceKind, server);
    const sourceName: string = resolveSourceName(row.sourceKind, row.rootId, folderMap, serverMap);

    for (let j: number = 0; j < view.videos.length; j++) {
      const video = view.videos[j];
      const id: string = `file|${row.sourceKind}|${row.rootId}|${video.relativePath}`;
      if (seenFileIds.has(id)) continue;
      seenFileIds.add(id);
      files.push({
        lowerName: video.name.toLowerCase(),
        match: {
          id,
          sourceKind,
          sourceName,
          title: video.name,
          subtitle: row.dirPath.length > 0 ? row.dirPath : sourceName,
          rootId: row.rootId,
          dirPath: row.dirPath,
          videoPath: video.relativePath,
          videoName: video.name
        }
      });
    }
    parsedRows += 1;
    if (parsedRows % SNAPSHOT_YIELD_BATCH === 0) {
      await yieldToEventLoop();
    }
  }

  return new OwnedLibrarySnapshot(works, files);
}

/**
 * Matches a work against the local SQLite snapshot, then concurrently queries connected Jellyfin/Emby
 * servers (5s timeout, isolated failures) so uncached server items can still appear on the detail page.
 */
export async function matchWorkDetailed(
  context: common.UIAbilityContext,
  work: DiscoveryWorkItem,
  snapshot?: OwnedLibrarySnapshot
): Promise<Array<OwnedMediaMatch>> {
  const snap: OwnedLibrarySnapshot = snapshot ?? await buildOwnedSnapshot(context);
  const merged: Array<OwnedMediaMatch> = [];
  const seen: Set<string> = new Set<string>();
  const localHits: Array<OwnedMediaMatch> = snap.matchesForWork(work);
  for (let i: number = 0; i < localHits.length; i++) {
    if (!seen.has(localHits[i].id)) {
      seen.add(localHits[i].id);
      merged.push(localHits[i]);
    }
  }

  const prefsResult = await new PreferencesStore(context).load();
  const servers: Array<SavedServer> = (prefsResult.settings.servers ?? []).filter((s: SavedServer): boolean =>
    isMediaServerProtocol(getServerProtocol(s)) && s.serverUserId !== undefined && s.serverUserId.trim().length > 0);
  if (servers.length === 0) return merged;

  const terms: Array<string> = [];
  const primaryTerm: string = work.title.trim();
  if (primaryTerm.length > 0) terms.push(primaryTerm);
  const origTerm: string = work.originalTitle !== undefined ? work.originalTitle.trim() : '';
  if (origTerm.length > 0 && origTerm.toLowerCase() !== primaryTerm.toLowerCase()) {
    terms.push(origTerm);
  }
  if (terms.length === 0) return merged;

  const includeItemTypes: string = work.category === 'movie' ? 'Movie' : 'Series,Movie';
  const client: MediaServerClient = new MediaServerClient();
  const vault: CredentialVault = new CredentialVault();

  const perServerResults: Array<Array<OwnedMediaMatch>> = await Promise.all(
    servers.map(async (server: SavedServer): Promise<Array<OwnedMediaMatch>> => {
      const hits: Array<OwnedMediaMatch> = [];
      try {
        const token: string | undefined = await vault.load(server.id);
        if (token === undefined || token.trim().length === 0) return hits;
        for (let t: number = 0; t < terms.length; t++) {
          const page = await client.listItems(server, token, {
            recursive: true,
            includeItemTypes,
            searchTerm: terms[t],
            limit: SERVER_SEARCH_LIMIT,
            timeoutMs: SERVER_SEARCH_TIMEOUT_MS
          });
          for (let k: number = 0; k < page.items.length; k++) {
            const item: MediaServerItem = page.items[k];
            if (matchWorkAgainstCandidate(work, {
              title: item.name,
              originalTitle: item.originalTitle,
              year: item.productionYear,
              tmdbId: item.tmdbId
            })) {
              hits.push(mediaServerItemToMatch(server, item));
            }
          }
          if (hits.length > 0) break;
        }
      } catch (_) {
        // Isolate per-server failure so other sources still return normally.
      }
      return hits;
    })
  );

  for (let i: number = 0; i < perServerResults.length; i++) {
    const serverHits: Array<OwnedMediaMatch> = perServerResults[i];
    for (let j: number = 0; j < serverHits.length; j++) {
      const match: OwnedMediaMatch = serverHits[j];
      if (!seen.has(match.id)) {
        seen.add(match.id);
        merged.push(match);
      }
    }
  }
  return merged;
}

/** Case-insensitive substring search against indexed local and cached server video files. */
export async function searchOwnedFiles(
  context: common.UIAbilityContext,
  keyword: string,
  snapshot?: OwnedLibrarySnapshot
): Promise<Array<OwnedMediaMatch>> {
  const cleaned: string = keyword.trim();
  if (cleaned.length === 0) return [];
  const snap: OwnedLibrarySnapshot = snapshot ?? await buildOwnedSnapshot(context);
  return snap.searchFiles(cleaned);
}

/**
 * Loads playable episode/file entries for matched local/NAS folders and Jellyfin/Emby items.
 * Local/SMB/WebDAV/FTP entries come strictly from SQLite; Jellyfin/Emby series fall back to MediaServerClient if uncached.
 */
export async function loadOwnedEpisodeFiles(
  context: common.UIAbilityContext,
  matches: ReadonlyArray<OwnedMediaMatch>
): Promise<Array<OwnedEpisodeFile>> {
  if (matches.length === 0) return [];
  const index: MediaLibraryIndex = MediaLibraryIndex.shared();
  await index.init(context, context.cacheDir);

  const out: Array<OwnedEpisodeFile> = [];
  const seenIds: Set<string> = new Set<string>();
  const pushFile = (file: OwnedEpisodeFile): void => {
    if (seenIds.has(file.id)) return;
    seenIds.add(file.id);
    out.push(file);
  };

  let cachedMsItems: Array<MediaServerItem> | undefined = undefined;
  let serverMap: Map<string, SavedServer> | undefined = undefined;
  const ensureServerMap = async (): Promise<Map<string, SavedServer>> => {
    if (serverMap !== undefined) return serverMap;
    const prefsResult = await new PreferencesStore(context).load();
    const map: Map<string, SavedServer> = new Map<string, SavedServer>();
    const servers: Array<SavedServer> = prefsResult.settings.servers ?? [];
    for (let i: number = 0; i < servers.length; i++) {
      map.set(servers[i].id, servers[i]);
    }
    serverMap = map;
    return map;
  };
  const ensureCachedMsItems = async (): Promise<Array<MediaServerItem>> => {
    if (cachedMsItems !== undefined) return cachedMsItems;
    const summaries: Array<IndexedMediaServerListSummary> = await index.listAllMediaServerListSummaries();
    const all: Array<MediaServerItem> = [];
    for (let i: number = 0; i < summaries.length; i++) {
      const items: Array<MediaServerItem> = parseMediaServerItems(summaries[i].itemsJson);
      for (let j: number = 0; j < items.length; j++) {
        all.push(items[j]);
      }
    }
    cachedMsItems = all;
    return all;
  };

  const client: MediaServerClient = new MediaServerClient();
  const vault: CredentialVault = new CredentialVault();

  for (let i: number = 0; i < matches.length; i++) {
    const match: OwnedMediaMatch = matches[i];
    if (match.serverId !== undefined && match.mediaItemId !== undefined) {
      const itemType: string = match.mediaItemType ?? '';
      if (itemType === 'Movie' || itemType === 'Video') {
        pushFile({
          id: `ms-ep|${match.serverId}|${match.mediaItemId}`,
          sourceKind: match.sourceKind,
          sourceName: match.sourceName,
          title: match.title,
          subtitle: match.subtitle,
          serverId: match.serverId,
          mediaItemId: match.mediaItemId,
          mediaItemType: itemType
        });
        continue;
      }
      if (itemType === 'Episode') {
        pushFile({
          id: `ms-ep|${match.serverId}|${match.mediaItemId}`,
          sourceKind: match.sourceKind,
          sourceName: match.sourceName,
          episodeNumber: extractEpisodeNumberFromText(match.title),
          title: match.title,
          subtitle: match.subtitle,
          serverId: match.serverId,
          mediaItemId: match.mediaItemId,
          mediaItemType: 'Episode'
        });
        continue;
      }
      // Series: try cached Episode items first, then query MediaServerClient
      const cached: Array<MediaServerItem> = await ensureCachedMsItems();
      const seriesCached: Array<MediaServerItem> = cached.filter((item: MediaServerItem): boolean =>
        item.type === 'Episode' && item.seriesId === match.mediaItemId);
      if (seriesCached.length > 0) {
        for (let k: number = 0; k < seriesCached.length; k++) {
          const ep: MediaServerItem = seriesCached[k];
          const epNum: number | undefined = ep.indexNumber !== undefined && ep.indexNumber > 0
            ? ep.indexNumber
            : extractEpisodeNumberFromText(ep.name);
          const seasonPrefix: string = ep.parentIndexNumber !== undefined && ep.parentIndexNumber > 0
            ? ` · 第 ${ep.parentIndexNumber} 季`
            : '';
          pushFile({
            id: `ms-ep|${match.serverId}|${ep.id}`,
            sourceKind: match.sourceKind,
            sourceName: match.sourceName,
            episodeNumber: epNum,
            seasonNumber: ep.parentIndexNumber,
            title: ep.name,
            subtitle: `${match.sourceName}${seasonPrefix}`,
            serverId: match.serverId,
            mediaItemId: ep.id,
            mediaItemType: 'Episode'
          });
        }
        continue;
      }
      try {
        const sMap: Map<string, SavedServer> = await ensureServerMap();
        const server: SavedServer | undefined = sMap.get(match.serverId);
        if (server === undefined) continue;
        const token: string | undefined = await vault.load(server.id);
        if (token === undefined || token.trim().length === 0) continue;
        const seasons: ReadonlyArray<MediaServerItem> = await client.listSeasons(server, token, match.mediaItemId);
        for (let s: number = 0; s < seasons.length; s++) {
          const season: MediaServerItem = seasons[s];
          const episodes: ReadonlyArray<MediaServerItem> = await client.listEpisodes(server, token, match.mediaItemId, season.id);
          for (let e: number = 0; e < episodes.length; e++) {
            const ep: MediaServerItem = episodes[e];
            const epNum: number | undefined = ep.indexNumber !== undefined && ep.indexNumber > 0
              ? ep.indexNumber
              : extractEpisodeNumberFromText(ep.name);
            const seasonNum: number | undefined = ep.parentIndexNumber ?? season.indexNumber;
            const seasonPrefix: string = seasonNum !== undefined && seasonNum > 0 ? ` · 第 ${seasonNum} 季` : '';
            pushFile({
              id: `ms-ep|${match.serverId}|${ep.id}`,
              sourceKind: match.sourceKind,
              sourceName: match.sourceName,
              episodeNumber: epNum,
              seasonNumber: seasonNum,
              title: ep.name,
              subtitle: `${match.sourceName}${seasonPrefix}`,
              serverId: match.serverId,
              mediaItemId: ep.id,
              mediaItemType: 'Episode'
            });
          }
        }
      } catch (_) {
        // Isolate server failures so local/other server episodes still load.
      }
      continue;
    }

    if (match.rootId !== undefined && match.dirPath !== undefined) {
      const dbKind: 'local' | 'server' = match.sourceKind === 'local' ? 'local' : 'server';
      let foundCount: number = 0;
      try {
        const snapshot = await index.loadPosterLayout(dbKind, match.rootId, match.dirPath, context.cacheDir);
        if (snapshot !== undefined && match.groupId !== undefined) {
          let targetGroup: PosterGroup | undefined = undefined;
          for (let g: number = 0; g < snapshot.groups.length; g++) {
            if (snapshot.groups[g].id === match.groupId) {
              targetGroup = snapshot.groups[g];
              break;
            }
          }
          if (targetGroup !== undefined) {
            if (targetGroup.kind === 'tv') {
              for (let s: number = 0; s < targetGroup.seasons.length; s++) {
                const season = targetGroup.seasons[s];
                for (let e: number = 0; e < season.episodes.length; e++) {
                  const ep = season.episodes[e];
                  const seasonPrefix: string = season.season > 0 ? ` · 第 ${season.season} 季` : '';
                  const epNum: number | undefined = ep.episode > 0 ? ep.episode : extractEpisodeNumberFromText(ep.video.name);
                  pushFile({
                    id: `ep|${dbKind}|${match.rootId}|${ep.video.relativePath}`,
                    sourceKind: match.sourceKind,
                    sourceName: match.sourceName,
                    episodeNumber: epNum,
                    seasonNumber: season.season > 0 ? season.season : undefined,
                    title: ep.video.name,
                    subtitle: `${match.sourceName}${seasonPrefix}`,
                    videoPath: ep.video.relativePath,
                    videoName: ep.video.name,
                    rootId: match.rootId,
                    dirPath: ep.folderPath
                  });
                  foundCount += 1;
                }
              }
            } else if (targetGroup.kind === 'movie' && targetGroup.video !== undefined) {
              pushFile({
                id: `ep|${dbKind}|${match.rootId}|${targetGroup.video.relativePath}`,
                sourceKind: match.sourceKind,
                sourceName: match.sourceName,
                title: targetGroup.video.name,
                subtitle: match.sourceName,
                videoPath: targetGroup.video.relativePath,
                videoName: targetGroup.video.name,
                rootId: match.rootId,
                dirPath: match.dirPath
              });
              foundCount += 1;
            }
          }
        }
      } catch (_) {
        // Fall through to directory index.
      }

      if (foundCount === 0) {
        try {
          const dirRecord = await index.loadDirectory(dbKind, match.rootId, match.dirPath);
          if (dirRecord !== undefined && dirRecord.view.videos.length > 0) {
            for (let v: number = 0; v < dirRecord.view.videos.length; v++) {
              const video = dirRecord.view.videos[v];
              pushFile({
                id: `ep|${dbKind}|${match.rootId}|${video.relativePath}`,
                sourceKind: match.sourceKind,
                sourceName: match.sourceName,
                episodeNumber: extractEpisodeNumberFromText(video.name),
                title: video.name,
                subtitle: match.sourceName,
                videoPath: video.relativePath,
                videoName: video.name,
                rootId: match.rootId,
                dirPath: match.dirPath
              });
              foundCount += 1;
            }
          }
        } catch (_) {
          // Fall through to match fallback.
        }
      }

      if (foundCount === 0 && match.videoPath !== undefined) {
        pushFile({
          id: `ep|${dbKind}|${match.rootId}|${match.videoPath}`,
          sourceKind: match.sourceKind,
          sourceName: match.sourceName,
          episodeNumber: extractEpisodeNumberFromText(match.videoName ?? match.title),
          title: match.videoName ?? match.title,
          subtitle: match.sourceName,
          videoPath: match.videoPath,
          videoName: match.videoName,
          rootId: match.rootId,
          dirPath: match.dirPath
        });
      }
    }
  }

  out.sort((a: OwnedEpisodeFile, b: OwnedEpisodeFile): number => {
    const sa: number = a.seasonNumber ?? Number.MAX_SAFE_INTEGER;
    const sb: number = b.seasonNumber ?? Number.MAX_SAFE_INTEGER;
    if (sa !== sb) return sa - sb;
    const ea: number = a.episodeNumber ?? Number.MAX_SAFE_INTEGER;
    const eb: number = b.episodeNumber ?? Number.MAX_SAFE_INTEGER;
    if (ea !== eb) return ea - eb;
    return a.title.localeCompare(b.title);
  });
  return out;
}
