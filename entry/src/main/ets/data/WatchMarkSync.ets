import { common } from '@kit.AbilityKit';
import type { DiscoveryWorkItem } from '../media/AggregateDiscoveryModel';
import { MediaServerClient } from '../media/MediaServerClient';
import type { MediaServerItem } from '../media/MediaServerCore';
import type { PosterEpisode, PosterGroup, PosterSeason } from '../media/PosterAggregateModel';
import type { PosterMatch, StoredMatch } from '../media/TmdbModel';
import { WatchMarkRecord, watchMarkRecordToWorkItem } from '../media/WatchMarkModel';
import { formatPosterGroupTitle } from './ContinueTitleModel';
import { toServerAbsolute } from './HomePageModel';
import { IndexedPosterLayoutSummary, MediaLibraryIndex } from './MediaLibraryIndex';
import type { NetworkProgressRecord } from './NetworkProgressModel';
import { NetworkProgressStore } from './NetworkProgressStore';
import { PlaybackHistoryLoadResult, PlaybackHistoryStore } from './PlaybackHistory';
import type { PlaybackHistoryRecord } from './PlaybackHistoryModel';
import { PosterMatchStore } from './PosterMatchStore';
import { PreferencesLoadResult, PreferencesStore } from './Preferences';
import type { SavedServer } from './ServerModel';
import {
  WatchMarkIdentity,
  WatchMarkSyncDecision,
  areAllEpisodesCompleted,
  resolveWatchMarkKeyFromMatch,
  shouldSyncAggregateWatched
} from './WatchCompletionModel';
import { ensureWatchMarksLoaded, peekAllWatchMarkRecords, setWatchMark } from './WatchMarkStore';

/** Lightweight work metadata captured when opening a Jellyfin/Emby playback lease. */
export interface MediaServerWatchWorkRef {
  readonly tmdbId?: number;
  readonly itemType: 'Movie' | 'Episode' | 'Video';
  readonly seriesId?: string;
  readonly title: string;
  readonly originalTitle?: string;
  readonly year?: number;
  readonly posterUrl?: string;
}

interface MatchedPosterGroupTarget {
  readonly rootId: string;
  readonly group: PosterGroup;
  readonly matchKey: string;
  readonly title: string;
  readonly isTv: boolean;
  readonly matchedRelPath: string;
}

function safeDecodeUriComponent(raw: string): string {
  try {
    return decodeURIComponent(raw);
  } catch (_) {
    return raw;
  }
}

function normalizeRelPath(raw: string): string {
  const decoded: string = safeDecodeUriComponent(raw).replace(/\\/g, '/');
  const parts: Array<string> = decoded.split('/');
  const out: Array<string> = [];
  for (let i: number = 0; i < parts.length; i++) {
    if (parts[i].length > 0) out.push(parts[i]);
  }
  return out.join('/');
}

function normalizeUriPath(uri: string): string {
  let body: string = uri;
  if (body.startsWith('file://docs/')) body = '/' + body.slice('file://docs/'.length);
  else if (body.startsWith('file://')) body = body.slice('file://'.length);
  return safeDecodeUriComponent(body).replace(/\\/g, '/').replace(/\/+$/, '');
}

function parseJsonGroups(rawJson: string): Array<PosterGroup> {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    return Array.isArray(parsed) ? parsed as Array<PosterGroup> : [];
  } catch (_) {
    return [];
  }
}

function parseJsonTitles(rawJson: string): Record<string, string> {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return {};
    const record: Record<string, Object> = parsed as Record<string, Object>;
    const out: Record<string, string> = {};
    const keys: Array<string> = Object.keys(record);
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      const v: Object = record[k];
      if (typeof v === 'string') out[k] = v;
    }
    return out;
  } catch (_) {
    return {};
  }
}

function collectMainEpisodes(group: PosterGroup): Array<PosterEpisode> {
  const seasons: ReadonlyArray<PosterSeason> = Array.isArray(group.seasons) ? group.seasons : [];
  const mainEpisodes: Array<PosterEpisode> = [];
  const allEpisodes: Array<PosterEpisode> = [];
  for (let i: number = 0; i < seasons.length; i++) {
    const season: PosterSeason = seasons[i];
    if (season === null || typeof season !== 'object' || !Array.isArray(season.episodes)) continue;
    for (let j: number = 0; j < season.episodes.length; j++) {
      const ep: PosterEpisode = season.episodes[j];
      if (ep === null || typeof ep !== 'object' || ep.video === undefined || typeof ep.video.relativePath !== 'string') {
        continue;
      }
      allEpisodes.push(ep);
      if (season.season > 0) mainEpisodes.push(ep);
    }
  }
  return mainEpisodes.length > 0 ? mainEpisodes : allEpisodes;
}

function findTargetInSummary(
  summary: IndexedPosterLayoutSummary,
  targetNormRel: string,
  allowSuffixFallback: boolean
): MatchedPosterGroupTarget | undefined {
  const groups: Array<PosterGroup> = parseJsonGroups(summary.groupsJson);
  const titles: Record<string, string> = parseJsonTitles(summary.titlesJson);

  for (let i: number = 0; i < groups.length; i++) {
    const group: PosterGroup = groups[i];
    if (group === null || typeof group !== 'object') continue;
    if (group.kind !== 'tv' && group.kind !== 'movie') continue;

    if (group.kind === 'movie') {
      if (group.video !== undefined && typeof group.video.relativePath === 'string') {
        const relNorm: string = normalizeRelPath(group.video.relativePath);
        if (relNorm.length > 0 && pathMatches(targetNormRel, relNorm, allowSuffixFallback)) {
          return {
            rootId: summary.rootId,
            group,
            matchKey: group.matchKey,
            title: formatPosterGroupTitle(group.title, titles[group.matchKey], group.titleQualifier),
            isTv: false,
            matchedRelPath: relNorm
          };
        }
      }
      continue;
    }

    const movies: ReadonlyArray<PosterGroup> = Array.isArray(group.movies) ? group.movies : [];
    for (let m: number = 0; m < movies.length; m++) {
      const movie: PosterGroup = movies[m];
      if (movie === null || typeof movie !== 'object' || movie.video === undefined || typeof movie.video.relativePath !== 'string') {
        continue;
      }
      const relNorm: string = normalizeRelPath(movie.video.relativePath);
      if (relNorm.length > 0 && pathMatches(targetNormRel, relNorm, allowSuffixFallback)) {
        return {
          rootId: summary.rootId,
          group: movie,
          matchKey: movie.matchKey,
          title: formatPosterGroupTitle(movie.title, titles[movie.matchKey], movie.titleQualifier),
          isTv: false,
          matchedRelPath: relNorm
        };
      }
    }

    const seasons: ReadonlyArray<PosterSeason> = Array.isArray(group.seasons) ? group.seasons : [];
    for (let s: number = 0; s < seasons.length; s++) {
      const season: PosterSeason = seasons[s];
      if (season === null || typeof season !== 'object' || !Array.isArray(season.episodes)) continue;
      for (let e: number = 0; e < season.episodes.length; e++) {
        const ep: PosterEpisode = season.episodes[e];
        if (ep === null || typeof ep !== 'object' || ep.video === undefined || typeof ep.video.relativePath !== 'string') {
          continue;
        }
        const relNorm: string = normalizeRelPath(ep.video.relativePath);
        if (relNorm.length > 0 && pathMatches(targetNormRel, relNorm, allowSuffixFallback)) {
          return {
            rootId: summary.rootId,
            group,
            matchKey: group.matchKey,
            title: formatPosterGroupTitle(group.title, titles[group.matchKey], group.titleQualifier),
            isTv: true,
            matchedRelPath: relNorm
          };
        }
      }
    }
  }
  return undefined;
}

function pathMatches(targetNormRel: string, entryNormRel: string, allowSuffixFallback: boolean): boolean {
  if (targetNormRel === entryNormRel) return true;
  if (!allowSuffixFallback) return false;
  const segments: Array<string> = targetNormRel.split('/');
  for (let start: number = 1; start <= segments.length - 2; start++) {
    if (segments.slice(start).join('/') === entryNormRel) return true;
  }
  return false;
}

function buildWorkItemFromMatch(
  identity: WatchMarkIdentity,
  title: string,
  match: PosterMatch,
  fallbackYear?: number
): DiscoveryWorkItem {
  const isBangumi: boolean = match.source === 'bangumi';
  const tmdbPosterPath: string | undefined = !isBangumi && match.posterPath.startsWith('/')
    ? match.posterPath
    : undefined;
  const posterUrl: string | undefined = match.externalPosterUrl !== undefined && match.externalPosterUrl.trim().length > 0
    ? match.externalPosterUrl.trim()
    : undefined;
  return {
    key: identity.key,
    category: identity.category,
    title,
    year: match.year ?? fallbackYear,
    tmdbPosterPath,
    posterUrl,
    tmdbId: identity.tmdbId,
    bangumiId: identity.bangumiId
  };
}

async function applyWatchedSync(
  context: common.UIAbilityContext,
  identity: WatchMarkIdentity,
  workBuilder: () => DiscoveryWorkItem
): Promise<boolean> {
  await ensureWatchMarksLoaded(context);
  const existing: Array<WatchMarkRecord> = peekAllWatchMarkRecords();
  const decision: WatchMarkSyncDecision = shouldSyncAggregateWatched(
    existing,
    identity.key,
    identity.tmdbId,
    identity.bangumiId
  );
  if (decision.action === 'skip') return false;

  const existingToUpgrade: WatchMarkRecord | undefined = existing.find(
    (rec: WatchMarkRecord): boolean => rec.key === decision.targetKey
  );
  const work: DiscoveryWorkItem = existingToUpgrade !== undefined
    ? watchMarkRecordToWorkItem(existingToUpgrade)
    : workBuilder();
  await setWatchMark(context, work, 'watched');
  return true;
}

/** One-way sync: local completed movie (or fully completed TV series) -> aggregate WatchMarkStore 'watched'. */
export async function syncLocalCompletedToWatchMark(
  context: common.UIAbilityContext,
  localUri: string
): Promise<boolean> {
  if (localUri.length === 0) return false;
  try {
    const index: MediaLibraryIndex = MediaLibraryIndex.shared();
    await index.init(context, context.cacheDir);
    const summaries: Array<IndexedPosterLayoutSummary> = await index.listAllPosterLayoutSummaries();
    const localSummaries: Array<IndexedPosterLayoutSummary> = summaries
      .filter((s: IndexedPosterLayoutSummary): boolean => s.sourceKind === 'local' && s.rootId.length > 0)
      .sort((a: IndexedPosterLayoutSummary, b: IndexedPosterLayoutSummary): number =>
        normalizeUriPath(b.rootId).length - normalizeUriPath(a.rootId).length);

    const localNormPath: string = normalizeUriPath(localUri);
    let target: MatchedPosterGroupTarget | undefined = undefined;
    let matchedRootNormPath: string = '';

    for (let i: number = 0; i < localSummaries.length; i++) {
      const summary: IndexedPosterLayoutSummary = localSummaries[i];
      const rootNormPath: string = normalizeUriPath(summary.rootId);
      if (rootNormPath.length === 0) continue;
      let rel: string | undefined = undefined;
      if (localNormPath.startsWith(rootNormPath + '/')) {
        rel = localNormPath.slice(rootNormPath.length + 1);
      } else if (localUri.startsWith(summary.rootId + '/')) {
        rel = localUri.slice(summary.rootId.length + 1);
      }
      if (rel === undefined) continue;
      const relNorm: string = normalizeRelPath(rel);
      if (relNorm.length === 0) continue;
      const found: MatchedPosterGroupTarget | undefined = findTargetInSummary(summary, relNorm, false);
      if (found !== undefined) {
        target = found;
        matchedRootNormPath = rootNormPath;
        break;
      }
    }

    if (target === undefined) return false;
    const matches: Map<string, StoredMatch> = await new PosterMatchStore(context).load();
    const stored: StoredMatch | undefined = matches.get(target.matchKey);
    const identity: WatchMarkIdentity | undefined = resolveWatchMarkKeyFromMatch(stored);
    if (identity === undefined || stored === undefined || stored === 'none') return false;

    if (target.isTv) {
      const episodes: Array<PosterEpisode> = collectMainEpisodes(target.group);
      const episodeKeys: Array<string> = [];
      for (let i: number = 0; i < episodes.length; i++) {
        const relNorm: string = normalizeRelPath(episodes[i].video.relativePath);
        if (relNorm.length > 0) episodeKeys.push(relNorm);
      }
      const loaded: PlaybackHistoryLoadResult = await new PlaybackHistoryStore(context).load();
      const completedKeys: Set<string> = new Set<string>();
      const records: ReadonlyArray<PlaybackHistoryRecord> = loaded.status === 'available' && loaded.records !== undefined
        ? loaded.records
        : [];
      for (let i: number = 0; i < records.length; i++) {
        const rec: PlaybackHistoryRecord = records[i];
        if (!rec.completed) continue;
        const recNorm: string = normalizeUriPath(rec.uri);
        if (recNorm.startsWith(matchedRootNormPath + '/')) {
          const recRel: string = normalizeRelPath(recNorm.slice(matchedRootNormPath.length + 1));
          if (recRel.length > 0) completedKeys.add(recRel);
        } else if (rec.uri.startsWith(target.rootId + '/')) {
          const recRel: string = normalizeRelPath(rec.uri.slice(target.rootId.length + 1));
          if (recRel.length > 0) completedKeys.add(recRel);
        }
      }
      if (!areAllEpisodesCompleted(episodeKeys, completedKeys, target.matchedRelPath)) {
        return false;
      }
    }

    const fallbackYear: number | undefined = target.group.parsed?.year;
    return await applyWatchedSync(context, identity, (): DiscoveryWorkItem =>
      buildWorkItemFromMatch(identity, target!.title, stored, fallbackYear));
  } catch (_) {
    return false;
  }
}

/** One-way sync: SMB/WebDAV/FTP completed movie (or fully completed TV series) -> aggregate WatchMarkStore 'watched'. */
export async function syncNetworkCompletedToWatchMark(
  context: common.UIAbilityContext,
  serverId: string,
  remotePath: string,
  serverPrefix?: string
): Promise<boolean> {
  if (serverId.length === 0 || remotePath.length === 0) return false;
  try {
    const index: MediaLibraryIndex = MediaLibraryIndex.shared();
    await index.init(context, context.cacheDir);
    const summaries: Array<IndexedPosterLayoutSummary> = await index.listAllPosterLayoutSummaries();
    const serverSummaries: Array<IndexedPosterLayoutSummary> = summaries.filter(
      (s: IndexedPosterLayoutSummary): boolean => s.sourceKind === 'server' && s.rootId === serverId
    );
    if (serverSummaries.length === 0) return false;

    let effectivePrefix: string = serverPrefix ?? '';
    if (effectivePrefix.length === 0) {
      const prefsRes: PreferencesLoadResult = await new PreferencesStore(context).load();
      const matchedServer: SavedServer | undefined = (prefsRes.settings.servers ?? []).find(
        (s: SavedServer): boolean => s.id === serverId
      );
      effectivePrefix = matchedServer?.path ?? '';
    }

    const candidates: Array<string> = [];
    const normFull: string = normalizeRelPath(remotePath);
    if (effectivePrefix.length > 0) {
      const normPrefix: string = normalizeRelPath(effectivePrefix);
      if (normPrefix.length > 0 && normFull.startsWith(normPrefix + '/')) {
        candidates.push(normFull.slice(normPrefix.length + 1));
      }
    }
    if (normFull.length > 0 && !candidates.includes(normFull)) {
      candidates.push(normFull);
    }

    let target: MatchedPosterGroupTarget | undefined = undefined;
    for (let i: number = 0; i < serverSummaries.length && target === undefined; i++) {
      const summary: IndexedPosterLayoutSummary = serverSummaries[i];
      for (let c: number = 0; c < candidates.length && target === undefined; c++) {
        const allowSuffix: boolean = c === candidates.length - 1;
        target = findTargetInSummary(summary, candidates[c], allowSuffix);
      }
    }
    if (target === undefined) return false;

    const matches: Map<string, StoredMatch> = await new PosterMatchStore(context).load();
    const stored: StoredMatch | undefined = matches.get(target.matchKey);
    const identity: WatchMarkIdentity | undefined = resolveWatchMarkKeyFromMatch(stored);
    if (identity === undefined || stored === undefined || stored === 'none') return false;

    if (target.isTv) {
      const episodes: Array<PosterEpisode> = collectMainEpisodes(target.group);
      if (episodes.length === 0) return false;
      const store: NetworkProgressStore = new NetworkProgressStore(context);
      const allRecords: ReadonlyArray<NetworkProgressRecord> = await store.loadAll();
      const completedKeys: Set<string> = new Set<string>();
      for (let i: number = 0; i < allRecords.length; i++) {
        if (allRecords[i].completed) completedKeys.add(allRecords[i].key);
      }
      const justCompletedKey: string = await store.key(serverId, remotePath);
      const episodeKeys: Array<string> = [];
      for (let i: number = 0; i < episodes.length; i++) {
        const epPath: string = toServerAbsolute(effectivePrefix, episodes[i].video.relativePath);
        episodeKeys.push(await store.key(serverId, epPath));
      }
      if (!areAllEpisodesCompleted(episodeKeys, completedKeys, justCompletedKey)) {
        return false;
      }
    }

    const fallbackYear: number | undefined = target.group.parsed?.year;
    return await applyWatchedSync(context, identity, (): DiscoveryWorkItem =>
      buildWorkItemFromMatch(identity, target!.title, stored, fallbackYear));
  } catch (_) {
    return false;
  }
}

/** One-way sync: Jellyfin/Emby completed movie (or fully played parent series) -> aggregate WatchMarkStore 'watched'. */
export async function syncMediaServerCompletedToWatchMark(
  context: common.UIAbilityContext,
  server: SavedServer,
  token: string,
  workRef: MediaServerWatchWorkRef
): Promise<boolean> {
  try {
    if (workRef.itemType === 'Movie') {
      if (workRef.tmdbId === undefined || !Number.isInteger(workRef.tmdbId) || workRef.tmdbId <= 0) {
        return false;
      }
      const tmdbId: number = workRef.tmdbId;
      const identity: WatchMarkIdentity = { key: `tmdb:movie:${tmdbId}`, category: 'movie', tmdbId };
      return await applyWatchedSync(context, identity, (): DiscoveryWorkItem => ({
        key: identity.key,
        category: 'movie',
        tmdbId,
        title: workRef.title,
        originalTitle: workRef.originalTitle,
        year: workRef.year,
        posterUrl: workRef.posterUrl
      }));
    }

    if (workRef.itemType === 'Episode' && workRef.seriesId !== undefined && workRef.seriesId.trim().length > 0) {
      const series: MediaServerItem = await new MediaServerClient().getItem(server, token, workRef.seriesId);
      const allPlayed: boolean = series.userData.played === true || series.userData.unplayedItemCount === 0;
      if (!allPlayed) return false;
      const effectiveTmdbId: number | undefined = series.tmdbId !== undefined && Number.isInteger(series.tmdbId) && series.tmdbId > 0
        ? series.tmdbId
        : (workRef.tmdbId !== undefined && Number.isInteger(workRef.tmdbId) && workRef.tmdbId > 0 ? workRef.tmdbId : undefined);
      if (effectiveTmdbId === undefined) return false;
      const identity: WatchMarkIdentity = { key: `tmdb:tv:${effectiveTmdbId}`, category: 'tv', tmdbId: effectiveTmdbId };
      const seriesTitle: string = series.name.trim().length > 0 ? series.name : workRef.title;
      return await applyWatchedSync(context, identity, (): DiscoveryWorkItem => ({
        key: identity.key,
        category: 'tv',
        tmdbId: effectiveTmdbId,
        title: seriesTitle,
        originalTitle: series.originalTitle ?? workRef.originalTitle,
        year: series.productionYear ?? workRef.year,
        posterUrl: workRef.posterUrl
      }));
    }

    return false;
  } catch (_) {
    return false;
  }
}
