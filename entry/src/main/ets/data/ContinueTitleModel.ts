/** Pure continue-watching title & caption resolution using cached poster layouts. Node-testable; no I/O or kit imports. */

import { continueCaption, formatTime, toServerRelative } from './HomePageModel.ts';
import type { ContinueCaption } from './HomePageModel.ts';
import { playbackEpisodeCode } from '../media/TmdbDetailModel.ts';
import type { PosterGroup } from '../media/PosterAggregateModel.ts';
import type { UnifiedContinueItem } from './UnifiedContinueModel.ts';

export interface PosterLayoutSummaryInput {
  readonly rootId: string;
  readonly groupsJson: string;
  readonly titlesJson: string;
  readonly sourceKind?: 'local' | 'server';
}

export interface ResolvedPosterTitle {
  readonly workTitle: string;
  readonly episodeCode?: string;
  readonly isTv: boolean;
}

export interface PosterContinueTitleLookup {
  readonly byKey: ReadonlyMap<string, ResolvedPosterTitle>;
  readonly networkPaths?: ReadonlyMap<string, string>;
  readonly serverPrefixes?: ReadonlyMap<string, string>;
}

export interface LocalRootResolution {
  readonly rootId: string;
  readonly relativePath: string;
}

export const EMPTY_POSTER_TITLE_LOOKUP: PosterContinueTitleLookup = {
  byKey: new Map<string, ResolvedPosterTitle>()
};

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
  for (const part of parts) {
    if (part.length > 0) out.push(part);
  }
  return out.join('/');
}

function normalizeUriPath(uri: string): string {
  let body: string = uri;
  if (body.startsWith('file://docs/')) body = '/' + body.slice('file://docs/'.length);
  else if (body.startsWith('file://')) body = body.slice('file://'.length);
  const decoded: string = safeDecodeUriComponent(body).replace(/\\/g, '/');
  return decoded.replace(/\/+$/, '');
}

function lookupKey(rootId: string, relativePath: string): string {
  return `${rootId}\n${normalizeRelPath(relativePath)}`;
}

function remainingTimeText(positionMs: number, durationMs: number): string {
  return durationMs > positionMs
    ? `剩余 ${formatTime(durationMs - positionMs)}`
    : `已看 ${formatTime(positionMs)}`;
}

/** Matches PosterWallView.ets title resolution: localized TMDB title (+ qualifier if not included), else group title. */
export function formatPosterGroupTitle(groupTitle: string, tmdbTitle?: string, titleQualifier?: string): string {
  const localized: string | undefined = tmdbTitle !== undefined && tmdbTitle.trim().length > 0 ? tmdbTitle.trim() : undefined;
  if (localized !== undefined) {
    const qualifier: string | undefined = titleQualifier !== undefined && titleQualifier.trim().length > 0
      ? titleQualifier.trim() : undefined;
    return qualifier !== undefined && !localized.toLowerCase().includes(qualifier.toLowerCase())
      ? `${localized}（${qualifier}）` : localized;
  }
  return groupTitle;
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
    for (const key of Object.keys(record)) {
      const value: Object = record[key];
      if (typeof value === 'string') out[key] = value;
    }
    return out;
  } catch (_) {
    return {};
  }
}

function registerEntry(
  byKey: Map<string, ResolvedPosterTitle>,
  localizedKeys: Set<string>,
  rootId: string,
  relativePath: string,
  entry: ResolvedPosterTitle,
  hasLocalized: boolean
): void {
  const norm: string = normalizeRelPath(relativePath);
  if (norm.length === 0) return;
  const key: string = `${rootId}\n${norm}`;
  if (!byKey.has(key) || (hasLocalized && !localizedKeys.has(key))) {
    byKey.set(key, entry);
    if (hasLocalized) localizedKeys.add(key);
  }
}

/** Builds a pure key->title lookup map from cached `poster_layouts` rows, skipping malformed entries. */
export function buildPosterContinueTitleLookup(
  summaries: ReadonlyArray<PosterLayoutSummaryInput>
): PosterContinueTitleLookup {
  const byKey: Map<string, ResolvedPosterTitle> = new Map<string, ResolvedPosterTitle>();
  const localizedKeys: Set<string> = new Set<string>();

  for (const summary of summaries) {
    if (summary.rootId.length === 0) continue;
    const groups: Array<PosterGroup> = parseJsonGroups(summary.groupsJson);
    const titles: Record<string, string> = parseJsonTitles(summary.titlesJson);

    for (const group of groups) {
      if (group === null || typeof group !== 'object') continue;
      if (group.kind !== 'tv' && group.kind !== 'movie') continue;
      const tmdbTitle: string | undefined = titles[group.matchKey];
      const hasLocalized: boolean = tmdbTitle !== undefined && tmdbTitle.trim().length > 0;
      const workTitle: string = formatPosterGroupTitle(group.title, tmdbTitle, group.titleQualifier);

      if (group.kind === 'tv') {
        const seasons = Array.isArray(group.seasons) ? group.seasons : [];
        for (const season of seasons) {
          if (season === null || typeof season !== 'object' || !Array.isArray(season.episodes)) continue;
          for (const ep of season.episodes) {
            if (ep === null || typeof ep !== 'object' || ep.video === undefined || typeof ep.video.relativePath !== 'string') continue;
            const code: string = playbackEpisodeCode(ep).trim();
            registerEntry(
              byKey,
              localizedKeys,
              summary.rootId,
              ep.video.relativePath,
              code.length > 0 ? { workTitle, episodeCode: code, isTv: true } : { workTitle, isTv: true },
              hasLocalized
            );
          }
        }
        const movies = Array.isArray(group.movies) ? group.movies : [];
        for (const movie of movies) {
          if (movie === null || typeof movie !== 'object' || movie.video === undefined || typeof movie.video.relativePath !== 'string') continue;
          const movieTmdbTitle: string | undefined = titles[movie.matchKey];
          const movieLocalized: boolean = movieTmdbTitle !== undefined && movieTmdbTitle.trim().length > 0;
          const movieWorkTitle: string = formatPosterGroupTitle(movie.title, movieTmdbTitle, movie.titleQualifier);
          registerEntry(
            byKey,
            localizedKeys,
            summary.rootId,
            movie.video.relativePath,
            { workTitle: movieWorkTitle, isTv: false },
            movieLocalized
          );
        }
      } else if (group.video !== undefined && typeof group.video.relativePath === 'string') {
        registerEntry(
          byKey,
          localizedKeys,
          summary.rootId,
          group.video.relativePath,
          { workTitle, isTv: false },
          hasLocalized
        );
      }
    }
  }

  return { byKey };
}

function collectRoots(byKey: ReadonlyMap<string, ResolvedPosterTitle>): Array<string> {
  const seen: Set<string> = new Set<string>();
  const out: Array<string> = [];
  byKey.forEach((_value: ResolvedPosterTitle, key: string): void => {
    const sep: number = key.indexOf('\n');
    if (sep <= 0) return;
    const rootId: string = key.slice(0, sep);
    if (!seen.has(rootId)) {
      seen.add(rootId);
      out.push(rootId);
    }
  });
  return out;
}

/** Resolves a unified continue-watching item against cached poster layout titles. */
export function resolveContinuePosterTitle(
  lookup: PosterContinueTitleLookup | undefined,
  item: UnifiedContinueItem,
  localRootResolver?: (localUri: string) => LocalRootResolution | undefined
): ResolvedPosterTitle | undefined {
  if (lookup === undefined || lookup.byKey.size === 0) return undefined;

  if (item.sourceKind === 'local' && item.localUri !== undefined && item.localUri.length > 0) {
    if (localRootResolver !== undefined) {
      const explicit: LocalRootResolution | undefined = localRootResolver(item.localUri);
      if (explicit !== undefined) {
        const hit: ResolvedPosterTitle | undefined = lookup.byKey.get(lookupKey(explicit.rootId, explicit.relativePath));
        if (hit !== undefined) return hit;
      }
    }
    const localNormPath: string = normalizeUriPath(item.localUri);
    const roots: Array<string> = collectRoots(lookup.byKey)
      .sort((a: string, b: string): number => normalizeUriPath(b).length - normalizeUriPath(a).length);
    for (const rootId of roots) {
      const rootNormPath: string = normalizeUriPath(rootId);
      if (rootNormPath.length === 0) continue;
      if (localNormPath.startsWith(rootNormPath + '/')) {
        const rel: string = localNormPath.slice(rootNormPath.length + 1);
        const hit: ResolvedPosterTitle | undefined = lookup.byKey.get(lookupKey(rootId, rel));
        if (hit !== undefined) return hit;
      } else if (item.localUri.startsWith(rootId + '/')) {
        const rel: string = item.localUri.slice(rootId.length + 1);
        const hit: ResolvedPosterTitle | undefined = lookup.byKey.get(lookupKey(rootId, rel));
        if (hit !== undefined) return hit;
      }
    }
    return undefined;
  }

  if (item.sourceKind === 'smb' || item.sourceKind === 'webdav' || item.sourceKind === 'ftp') {
    const serverId: string | undefined = item.serverId;
    const rawPath: string | undefined = item.networkPath ??
      (item.networkKey !== undefined ? lookup.networkPaths?.get(item.networkKey) : undefined);
    if (serverId === undefined || serverId.length === 0 || rawPath === undefined || rawPath.length === 0) {
      return undefined;
    }
    const normPath: string = normalizeRelPath(rawPath);
    if (normPath.length === 0) return undefined;

    const exact: ResolvedPosterTitle | undefined = lookup.byKey.get(`${serverId}\n${normPath}`);
    if (exact !== undefined) return exact;

    const prefix: string | undefined = lookup.serverPrefixes?.get(serverId);
    if (prefix !== undefined && prefix.length > 0) {
      const rel: string | undefined = toServerRelative(prefix, rawPath);
      if (rel !== undefined && rel !== '/') {
        const prefixedHit: ResolvedPosterTitle | undefined = lookup.byKey.get(lookupKey(serverId, rel));
        if (prefixedHit !== undefined) return prefixedHit;
      }
      const decodedRel: string | undefined = toServerRelative(safeDecodeUriComponent(prefix), safeDecodeUriComponent(rawPath));
      if (decodedRel !== undefined && decodedRel !== '/') {
        const decodedHit: ResolvedPosterTitle | undefined = lookup.byKey.get(lookupKey(serverId, decodedRel));
        if (decodedHit !== undefined) return decodedHit;
      }
    }

    // Fallback for server.path prefix differences: longest segment-boundary suffix with at least folder + filename.
    const segments: Array<string> = normPath.split('/');
    for (let start: number = 1; start <= segments.length - 2; start++) {
      const suffix: string = segments.slice(start).join('/');
      const suffixHit: ResolvedPosterTitle | undefined = lookup.byKey.get(`${serverId}\n${suffix}`);
      if (suffixHit !== undefined) return suffixHit;
    }
  }

  return undefined;
}

/** Formats title & detail for continue-watching cards without re-parsing MediaServer/VOD titles. */
export function formatContinueEntryCaption(item: UnifiedContinueItem, resolved?: ResolvedPosterTitle): ContinueCaption {
  if (resolved !== undefined) {
    const time: string = remainingTimeText(item.positionMs, item.durationMs);
    const code: string = resolved.episodeCode !== undefined ? resolved.episodeCode.trim() : '';
    const detail: string = resolved.isTv && code.length > 0 ? `${code} · ${time}` : time;
    return { title: resolved.workTitle, detail };
  }

  if (item.sourceKind === 'jellyfin' || item.sourceKind === 'emby') {
    const time: string = remainingTimeText(item.positionMs, item.durationMs);
    const sub: string = item.mediaServerSubtitle !== undefined ? item.mediaServerSubtitle.trim() : '';
    const includeSub: boolean = sub.length > 0 && !item.title.toLowerCase().includes(sub.toLowerCase());
    return { title: item.title, detail: includeSub ? `${sub} · ${time}` : time };
  }

  if (item.sourceKind === 'vod') {
    const time: string = remainingTimeText(item.positionMs, item.durationMs);
    const rawTitle: string = item.vodRawTitle !== undefined && item.vodRawTitle.trim().length > 0
      ? item.vodRawTitle.trim() : item.title;
    const epLabel: string = item.vodEpisodeLabel !== undefined ? item.vodEpisodeLabel.trim() : '';
    const detail: string = epLabel.length > 0 ? `${epLabel} · ${time}` : time;
    return { title: rawTitle, detail };
  }

  return continueCaption(item.title, item.positionMs, item.durationMs);
}
