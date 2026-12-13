/** Pure IMDb / Cinemeta rating URL/query builders and response parsers. No I/O. */

import type { TmdbKind } from './TmdbModel.ts';

export const IMDB_GRAPHQL_URL: string = 'https://api.graphql.imdb.com/';
const CINEMETA_META_BASE: string = 'https://v3-cinemeta.strem.io/meta';

export interface ImdbRatingsResult {
  readonly imdb?: number;
  readonly imdbSeasons?: Record<string, number>;
}

const IMDB_TITLE_RATING_QUERY: string =
  'query ($id: ID!) { title(id: $id) { id ratingsSummary { aggregateRating } } }';

const IMDB_SEASON_EPISODES_QUERY: string =
  'query ($id: ID!, $season: String!) { title(id: $id) { episodes { episodes(first: 100, filter: { includeSeasons: [$season] }) { ' +
  'edges { node { ratingsSummary { aggregateRating } } } } } } }';

export function cinemetaMetaUrl(kind: TmdbKind, imdbId: string): string {
  const segment: string = kind === 'movie' ? 'movie' : 'series';
  return `${CINEMETA_META_BASE}/${segment}/${encodeURIComponent(imdbId.trim())}.json`;
}

/** Parses Cinemeta meta JSON for overall IMDb rating and per-season episode average ratings in one pass. */
export function parseCinemetaImdbRatings(rawJson: string): ImdbRatingsResult | undefined {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
    const meta: Object | undefined = (parsed as Record<string, Object>)['meta'];
    if (meta === null || typeof meta !== 'object' || Array.isArray(meta)) return undefined;
    const m: Record<string, Object> = meta as Record<string, Object>;

    let imdb: number | undefined = undefined;
    const rawRating: Object | undefined = m['imdbRating'];
    const numRating: number = typeof rawRating === 'number' ? rawRating : (typeof rawRating === 'string' ? Number(rawRating.trim()) : NaN);
    if (Number.isFinite(numRating) && numRating > 0 && numRating <= 10) {
      imdb = Math.round(numRating * 10) / 10;
    }

    const sums: Map<number, number> = new Map<number, number>();
    const counts: Map<number, number> = new Map<number, number>();
    const videos: Object | undefined = m['videos'];
    if (Array.isArray(videos)) {
      for (const item of videos as Array<Object>) {
        if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
        const row: Record<string, Object> = item as Record<string, Object>;
        const rawSeason: Object | undefined = row['season'];
        const season: number = typeof rawSeason === 'number' ? rawSeason : Number(rawSeason);
        if (!Number.isInteger(season) || season < 0) continue;
        const rawEpRating: Object | undefined = row['rating'];
        const epRating: number = typeof rawEpRating === 'number'
          ? rawEpRating
          : (typeof rawEpRating === 'string' ? Number(rawEpRating.trim()) : NaN);
        if (!Number.isFinite(epRating) || epRating <= 0 || epRating > 10) continue;
        sums.set(season, (sums.get(season) ?? 0) + epRating);
        counts.set(season, (counts.get(season) ?? 0) + 1);
      }
    }

    let imdbSeasons: Record<string, number> | undefined = undefined;
    if (counts.size > 0) {
      const rec: Record<string, number> = {};
      counts.forEach((cnt: number, season: number): void => {
        const sum: number = sums.get(season) ?? 0;
        if (cnt > 0) rec[String(season)] = Math.round((sum / cnt) * 10) / 10;
      });
      imdbSeasons = rec;
    }

    if (imdb === undefined && imdbSeasons === undefined) return undefined;
    return { imdb, imdbSeasons };
  } catch (_) {
    return undefined;
  }
}

export function buildImdbRatingBody(imdbId: string): string {
  return JSON.stringify({
    query: IMDB_TITLE_RATING_QUERY,
    variables: { id: imdbId.trim() }
  });
}

export function buildImdbSeasonEpisodesBody(imdbId: string, seasonNumber: number): string {
  return JSON.stringify({
    query: IMDB_SEASON_EPISODES_QUERY,
    variables: { id: imdbId.trim(), season: String(Math.max(0, Math.trunc(seasonNumber))) }
  });
}

/** Parses title-level aggregateRating (0–10, rounded to 1 decimal); returns undefined when missing or <= 0. */
export function parseImdbAggregateRating(rawJson: string): number | undefined {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
    const data: Object | undefined = (parsed as Record<string, Object>)['data'];
    if (data === null || typeof data !== 'object' || Array.isArray(data)) return undefined;
    const title: Object | undefined = (data as Record<string, Object>)['title'];
    if (title === null || typeof title !== 'object' || Array.isArray(title)) return undefined;
    const summary: Object | undefined = (title as Record<string, Object>)['ratingsSummary'];
    if (summary === null || typeof summary !== 'object' || Array.isArray(summary)) return undefined;
    const rating: Object | undefined = (summary as Record<string, Object>)['aggregateRating'];
    if (typeof rating !== 'number' || !Number.isFinite(rating) || rating <= 0 || rating > 10) return undefined;
    return Math.round(rating * 10) / 10;
  } catch (_) {
    return undefined;
  }
}

/** Arithmetic mean of episodes in the season that have a positive aggregateRating (rounded to 1 decimal). */
export function parseImdbSeasonAverage(rawJson: string): number | undefined {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
    const data: Object | undefined = (parsed as Record<string, Object>)['data'];
    if (data === null || typeof data !== 'object' || Array.isArray(data)) return undefined;
    const title: Object | undefined = (data as Record<string, Object>)['title'];
    if (title === null || typeof title !== 'object' || Array.isArray(title)) return undefined;
    const episodesOuter: Object | undefined = (title as Record<string, Object>)['episodes'];
    if (episodesOuter === null || typeof episodesOuter !== 'object' || Array.isArray(episodesOuter)) return undefined;
    const episodesInner: Object | undefined = (episodesOuter as Record<string, Object>)['episodes'];
    if (episodesInner === null || typeof episodesInner !== 'object' || Array.isArray(episodesInner)) return undefined;
    const edges: Object | undefined = (episodesInner as Record<string, Object>)['edges'];
    if (!Array.isArray(edges)) return undefined;

    let sum: number = 0;
    let count: number = 0;
    for (const edge of edges as Array<Object>) {
      if (edge === null || typeof edge !== 'object' || Array.isArray(edge)) continue;
      const node: Object | undefined = (edge as Record<string, Object>)['node'];
      if (node === null || typeof node !== 'object' || Array.isArray(node)) continue;
      const summary: Object | undefined = (node as Record<string, Object>)['ratingsSummary'];
      if (summary === null || typeof summary !== 'object' || Array.isArray(summary)) continue;
      const rating: Object | undefined = (summary as Record<string, Object>)['aggregateRating'];
      if (typeof rating === 'number' && Number.isFinite(rating) && rating > 0 && rating <= 10) {
        sum += rating;
        count += 1;
      }
    }
    return count > 0 ? Math.round((sum / count) * 10) / 10 : undefined;
  } catch (_) {
    return undefined;
  }
}
