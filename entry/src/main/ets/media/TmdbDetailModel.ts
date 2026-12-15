/** Pure TMDB detail & season parsing, URL building, resume picking, and cache TTL logic. No I/O or logging. */

import { DEFAULT_TMDB_API_BASE, normalizeHttpsBase } from './TmdbModel.ts';
import type { TmdbKind } from './TmdbModel.ts';
import type { PosterEpisode, PosterSeason } from './PosterAggregateModel.ts';

export const DETAIL_CACHE_TTL_MS: number = 7 * 24 * 60 * 60 * 1000;

const IMAGE_PATH_RE: RegExp = /^\/[A-Za-z0-9_-]+\.(?:jpg|png)$/;
const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/;

export interface TmdbDetailInfo {
  readonly id: number;
  readonly kind: TmdbKind;
  readonly title: string;
  readonly originalTitle?: string;
  readonly year?: number;
  readonly genres: ReadonlyArray<string>;
  readonly originCountries?: ReadonlyArray<string>;
  readonly isAnimation?: boolean;
  readonly imdbId?: string;
  readonly hasExternalIds?: boolean;
  readonly voteAverage?: number;
  readonly numberOfSeasons?: number;
  readonly numberOfEpisodes?: number;
  readonly overview: string;
  readonly backdropPath?: string;
  readonly posterPath?: string;
}

export interface TmdbEpisodeInfo {
  readonly episodeNumber: number;
  readonly name: string;
  readonly stillPath?: string;
}

export interface EpisodeProgress {
  readonly positionMs: number;
  readonly durationMs?: number;
  readonly completed: boolean;
  readonly updatedAtMs?: number;
}

export interface PrimaryPlayAction {
  readonly seasonIndex: number;
  readonly episodeIndex: number;
  readonly season: number;
  readonly episode: number;
  readonly resume: boolean;
  readonly label: string;
}

interface FlatEpisodeItem {
  readonly flatIndex: number;
  readonly seasonIndex: number;
  readonly episodeIndex: number;
  readonly season: number;
  readonly episode: number;
  readonly code: string;
  readonly progress: EpisodeProgress | undefined;
}

function resolveApiBase(apiBase: string | undefined): string {
  return apiBase !== undefined ? (normalizeHttpsBase(apiBase) ?? DEFAULT_TMDB_API_BASE) : DEFAULT_TMDB_API_BASE;
}

function sanitizeImagePath(raw: Object | undefined): string | undefined {
  return typeof raw === 'string' && IMAGE_PATH_RE.test(raw) ? raw : undefined;
}

function parseYear(raw: Object | undefined): number | undefined {
  if (typeof raw !== 'string') return undefined;
  const match: RegExpExecArray | null = /^(\d{4})(?:-|$)/.exec(raw.trim());
  if (match === null) return undefined;
  const year: number = Number(match[1]);
  return Number.isInteger(year) && year > 0 ? year : undefined;
}

function parseGenres(raw: Object | undefined): Array<string> {
  const genres: Array<string> = [];
  if (!Array.isArray(raw)) return genres;
  for (const item of raw as Array<Object>) {
    if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
    const nameVal: Object | undefined = (item as Record<string, Object>)['name'];
    if (typeof nameVal === 'string' && nameVal.trim().length > 0) {
      genres.push(nameVal.trim());
    }
  }
  return genres;
}

function validTimestamp(ts: number | undefined): number {
  return ts !== undefined && Number.isFinite(ts) && ts > 0 ? ts : 0;
}

function makePlayAction(item: FlatEpisodeItem, resume: boolean): PrimaryPlayAction {
  const label: string = resume ? '继续播放' : '播放';
  return {
    seasonIndex: item.seasonIndex,
    episodeIndex: item.episodeIndex,
    season: item.season,
    episode: item.episode,
    resume,
    label: item.code.length === 0 ? label : `${label} ${item.code}`
  };
}

/** Builds TMDB v3 detail URL carrying id, language, external_ids append, and optional api_key. */
export function detailUrl(
  kind: TmdbKind,
  id: number,
  language: string,
  apiKey: string | undefined,
  apiBase?: string
): string {
  const base: string = resolveApiBase(apiBase);
  let url: string = `${base}/3/${kind}/${encodeURIComponent(String(id))}?language=${encodeURIComponent(language)}&append_to_response=external_ids`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  return url;
}

/** Builds TMDB v3 TV season detail URL carrying only tvId, seasonNumber, language, and optional api_key. */
export function seasonDetailUrl(
  tvId: number,
  seasonNumber: number,
  language: string,
  apiKey: string | undefined,
  apiBase?: string
): string {
  const base: string = resolveApiBase(apiBase);
  let url: string = `${base}/3/tv/${encodeURIComponent(String(tvId))}/season/${encodeURIComponent(String(seasonNumber))}?language=${encodeURIComponent(language)}`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  return url;
}

/** Builds the season images URL: only include_image_language and optional api_key (ids stay in the path). */
export function seasonImagesUrl(
  tvId: number,
  seasonNumber: number,
  apiKey: string | undefined,
  apiBase?: string
): string {
  const base: string = resolveApiBase(apiBase);
  let url: string = `${base}/3/tv/${encodeURIComponent(String(tvId))}/season/${encodeURIComponent(String(seasonNumber))}/images?include_image_language=zh,en,null`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  return url;
}

function parseObject(rawJson: string): Record<string, Object> | undefined {
  try {
    const raw: Object = JSON.parse(rawJson) as Object;
    return raw === null || typeof raw !== 'object' || Array.isArray(raw) ? undefined : raw as Record<string, Object>;
  } catch (_) {
    return undefined;
  }
}

/** The season's own poster_path from `tv/{id}/season/{n}`. */
export function parseTmdbSeasonPoster(rawJson: string): string | undefined {
  const data: Record<string, Object> | undefined = parseObject(rawJson);
  return data === undefined ? undefined : sanitizeImagePath(data['poster_path']);
}

/** Season-level vote_average, falling back to the arithmetic mean of rated episodes. */
export function parseTmdbSeasonVoteAverage(rawJson: string): number | undefined {
  const data: Record<string, Object> | undefined = parseObject(rawJson);
  if (data === undefined) return undefined;
  const topVote: Object | undefined = data['vote_average'];
  if (typeof topVote === 'number' && Number.isFinite(topVote) && topVote > 0 && topVote <= 10) {
    return Math.round(topVote * 10) / 10;
  }
  const rawEpisodes: Object | undefined = data['episodes'];
  if (!Array.isArray(rawEpisodes)) return undefined;
  let sum: number = 0;
  let count: number = 0;
  for (const item of rawEpisodes as Array<Object>) {
    if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
    const vote: Object | undefined = (item as Record<string, Object>)['vote_average'];
    if (typeof vote === 'number' && Number.isFinite(vote) && vote > 0 && vote <= 10) {
      sum += vote;
      count += 1;
    }
  }
  return count > 0 ? Math.round((sum / count) * 10) / 10 : undefined;
}

/** First valid backdrop file_path from `tv/{id}/season/{n}/images` (TMDB lists the best first). */
export function parseTmdbSeasonBackdrop(rawJson: string): string | undefined {
  const data: Record<string, Object> | undefined = parseObject(rawJson);
  const list: Object | undefined = data === undefined ? undefined : data['backdrops'];
  if (!Array.isArray(list)) return undefined;
  for (const item of list as Array<Object>) {
    if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
    const path: string | undefined = sanitizeImagePath((item as Record<string, Object>)['file_path']);
    if (path !== undefined) return path;
  }
  return undefined;
}

/** Still of the lowest-numbered episode that has one. */
export function firstEpisodeStill(episodes: ReadonlyMap<number, TmdbEpisodeInfo>): string | undefined {
  let best: TmdbEpisodeInfo | undefined = undefined;
  for (const ep of episodes.values()) {
    if (ep.stillPath !== undefined && (best === undefined || ep.episodeNumber < best.episodeNumber)) best = ep;
  }
  return best?.stillPath;
}

/** Still of the preferred episode when available, else the lowest-numbered episode that has one. */
export function episodeStillFor(
  episodes: ReadonlyMap<number, TmdbEpisodeInfo>,
  preferredEpisode: number | undefined
): string | undefined {
  if (preferredEpisode !== undefined) {
    const preferred: string | undefined = episodes.get(preferredEpisode)?.stillPath;
    if (preferred !== undefined) return preferred;
  }
  return firstEpisodeStill(episodes);
}

export interface TmdbSeasonArt {
  readonly posterPath?: string;
  readonly backdropPath?: string;
  readonly stillPath?: string;
  readonly activeStillPath?: string;
}

/** One season: episodes, its own poster, backdrop, and optional season rating (cached together for 7 days). */
export interface TmdbSeasonData {
  readonly episodes: Map<number, TmdbEpisodeInfo>;
  readonly posterPath?: string;
  readonly backdropPath?: string;
  readonly voteAverage?: number;
}

export interface SeasonArtPick {
  readonly posterPath: string | undefined;
  readonly backdropPath: string | undefined;
  readonly backdropBlurred: boolean; // true when backdropPath is an episode still
}

/** Poster: season, else show. Backdrop: poster (blurred) when backdropMode === 'poster', else active episode still (blurred), else season image, else fallback episode still (blurred), else show. */
export function pickSeasonArt(
  show: { readonly posterPath?: string; readonly backdropPath?: string },
  season: TmdbSeasonArt | undefined,
  backdropMode: 'still' | 'poster' = 'still'
): SeasonArtPick {
  const posterPath: string | undefined = season?.posterPath ?? show.posterPath;
  if (backdropMode === 'poster' && posterPath !== undefined) {
    return { posterPath, backdropPath: posterPath, backdropBlurred: true };
  }
  if (season?.activeStillPath !== undefined) return { posterPath, backdropPath: season.activeStillPath, backdropBlurred: true };
  if (season?.backdropPath !== undefined) return { posterPath, backdropPath: season.backdropPath, backdropBlurred: false };
  if (season?.stillPath !== undefined) return { posterPath, backdropPath: season.stillPath, backdropBlurred: true };
  return { posterPath, backdropPath: show.backdropPath, backdropBlurred: false };
}

/** Parses TMDB movie or TV detail JSON; discards invalid image paths and returns undefined on malformed input. */
export function parseTmdbDetail(kind: TmdbKind, rawJson: string): TmdbDetailInfo | undefined {
  try {
    const raw: Object = JSON.parse(rawJson) as Object;
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
    const data: Record<string, Object> = raw as Record<string, Object>;
    const rawId: Object | undefined = data['id'];
    if (typeof rawId !== 'number' || !Number.isInteger(rawId) || rawId <= 0) return undefined;

    const primaryTitle: Object | undefined = kind === 'movie' ? data['title'] : data['name'];
    const fallbackTitle: Object | undefined = kind === 'movie' ? data['original_title'] : data['original_name'];
    const title: string = typeof primaryTitle === 'string' && primaryTitle.trim().length > 0
      ? primaryTitle.trim()
      : (typeof fallbackTitle === 'string' && fallbackTitle.trim().length > 0 ? fallbackTitle.trim() : '');
    if (title.length === 0) return undefined;

    const dateField: Object | undefined = kind === 'movie' ? data['release_date'] : data['first_air_date'];
    const year: number | undefined = parseYear(dateField);
    const genres: Array<string> = parseGenres(data['genres']);
    const originalTitle: string | undefined = typeof fallbackTitle === 'string' &&
      fallbackTitle.trim().length > 0 && fallbackTitle.trim() !== title
      ? fallbackTitle.trim()
      : undefined;
    let isAnimation: boolean = false;
    if (Array.isArray(data['genres'])) {
      for (const item of data['genres'] as Array<Object>) {
        if (item !== null && typeof item === 'object' && !Array.isArray(item) &&
          (item as Record<string, Object>)['id'] === 16) {
          isAnimation = true;
          break;
        }
      }
    }
    const rawCountries: Object | undefined = data['origin_country'];
    const originCountries: Array<string> = [];
    if (Array.isArray(rawCountries)) {
      for (const c of rawCountries as Array<Object>) {
        if (typeof c === 'string' && c.trim().length > 0) originCountries.push(c.trim().toUpperCase());
      }
    }
    const rawExt: Object | undefined = data['external_ids'];
    const hasExternalIds: boolean = rawExt !== null && typeof rawExt === 'object' && !Array.isArray(rawExt);
    let imdbId: string | undefined = undefined;
    if (hasExternalIds) {
      const rawImdb: Object | undefined = (rawExt as Record<string, Object>)['imdb_id'];
      if (typeof rawImdb === 'string' && IMDB_ID_RE.test(rawImdb.trim())) imdbId = rawImdb.trim();
    } else if (typeof data['imdb_id'] === 'string' && IMDB_ID_RE.test((data['imdb_id'] as string).trim())) {
      imdbId = (data['imdb_id'] as string).trim();
    }
    const rawVote: Object | undefined = data['vote_average'];
    const voteAverage: number | undefined = typeof rawVote === 'number' && Number.isFinite(rawVote) && rawVote >= 0
      ? rawVote
      : undefined;
    const rawOverview: Object | undefined = data['overview'];
    const overview: string = typeof rawOverview === 'string' ? rawOverview.trim() : '';
    const backdropPath: string | undefined = sanitizeImagePath(data['backdrop_path']);
    const posterPath: string | undefined = sanitizeImagePath(data['poster_path']);

    const seasonCount: Object | undefined = data['number_of_seasons'];
    const episodeCount: Object | undefined = data['number_of_episodes'];
    return {
      id: rawId,
      kind,
      title,
      ...(originalTitle !== undefined ? { originalTitle } : {}),
      year,
      genres,
      ...(originCountries.length > 0 ? { originCountries } : {}),
      ...(isAnimation ? { isAnimation: true } : {}),
      ...(imdbId !== undefined ? { imdbId } : {}),
      ...(hasExternalIds ? { hasExternalIds: true } : {}),
      voteAverage,
      ...(typeof seasonCount === 'number' && Number.isSafeInteger(seasonCount) ? { numberOfSeasons: seasonCount } : {}),
      ...(typeof episodeCount === 'number' && Number.isSafeInteger(episodeCount) ? { numberOfEpisodes: episodeCount } : {}),
      overview,
      backdropPath,
      posterPath
    };
  } catch (_) {
    return undefined;
  }
}

/** Parses TMDB season detail JSON into a map keyed by episodeNumber. */
export function parseTmdbSeason(rawJson: string): Map<number, TmdbEpisodeInfo> {
  const out: Map<number, TmdbEpisodeInfo> = new Map<number, TmdbEpisodeInfo>();
  try {
    const raw: Object = JSON.parse(rawJson) as Object;
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return out;
    const data: Record<string, Object> = raw as Record<string, Object>;
    const rawEpisodes: Object | undefined = data['episodes'];
    if (!Array.isArray(rawEpisodes)) return out;
    for (const item of rawEpisodes as Array<Object>) {
      if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
      const row: Record<string, Object> = item as Record<string, Object>;
      const epNum: Object | undefined = row['episode_number'];
      if (typeof epNum !== 'number' || !Number.isInteger(epNum) || epNum < 0) continue;
      const rawName: Object | undefined = row['name'];
      const name: string = typeof rawName === 'string' ? rawName.trim() : '';
      const stillPath: string | undefined = sanitizeImagePath(row['still_path']);
      out.set(epNum, {
        episodeNumber: epNum,
        name,
        stillPath
      });
    }
  } catch (_) {
    return new Map<number, TmdbEpisodeInfo>();
  }
  return out;
}

/** Formats season and episode numbers as `SxxExx` (zero-padded to at least 2 digits). */
export function formatEpisodeCode(season: number, episode: number): string {
  const s: string = String(Math.max(0, Math.trunc(season))).padStart(2, '0');
  const e: string = String(Math.max(0, Math.trunc(episode))).padStart(2, '0');
  return `S${s}E${e}`;
}

export function playbackEpisodeCode(ep: PosterEpisode): string {
  const episode: string = ep.episodeKnown === false ? '' : `E${String(ep.episode).padStart(2, '0')}`;
  if (ep.season === 0) return episode.length === 0 ? '特别篇' : `特别篇 ${episode}`;
  if (ep.seasonKnown === false) return episode;
  return episode.length === 0 ? `第 ${ep.season} 季` : formatEpisodeCode(ep.season, ep.episode);
}

export function episodePlaybackTitle(workTitle: string, ep: PosterEpisode, episodeName?: string): string {
  return [workTitle.trim(), playbackEpisodeCode(ep), episodeName?.trim() ?? ''].filter((part: string): boolean => part.length > 0).join(' · ')
    || ep.video.name;
}

export const EPISODE_PAGE_SIZE: number = 24;

export function episodePageStarts(season: PosterSeason): Array<number> {
  const starts: Array<number> = [];
  for (let start = 0; start < season.episodes.length; start += EPISODE_PAGE_SIZE) starts.push(start);
  return starts;
}

export function episodePageLabel(season: PosterSeason, start: number): string {
  const end = Math.min(start + EPISODE_PAGE_SIZE, season.episodes.length);
  const first = season.episodes[start];
  const last = season.episodes[end - 1];
  if (first.episodeKnown === false || last.episodeKnown === false) return '序号 ' + (start + 1) + '–' + end;
  return first.episode === last.episode ? '第 ' + first.episode + ' 集' : first.episode + '–' + last.episode + ' 集';
}

export function episodeQueueFor(seasons: ReadonlyArray<PosterSeason>, target: PosterEpisode): Array<PosterEpisode> {
  const queue: Array<PosterEpisode> = [];
  for (const season of seasons) {
    if ((season.season === 0) === (target.season === 0)) queue.push(...season.episodes);
  }
  return queue;
}

/** Formats TMDB vote_average with one decimal place, or undefined when missing or <= 0. */
export function formatRating(voteAverage: number | undefined): string | undefined {
  if (voteAverage === undefined || !Number.isFinite(voteAverage) || voteAverage <= 0) {
    return undefined;
  }
  return voteAverage.toFixed(1);
}

/** Formats a file size in bytes (e.g. '4.2 GB', '850 MB'), or undefined when missing or <= 0. */
export function formatFileSize(bytes: number | undefined): string | undefined {
  if (bytes === undefined || !Number.isFinite(bytes) || bytes <= 0) {
    return undefined;
  }
  if (bytes < 1024) {
    return `${Math.round(bytes)} B`;
  }
  const units: ReadonlyArray<string> = ['KB', 'MB', 'GB', 'TB'];
  let value: number = bytes / 1024;
  let unitIndex: number = 0;
  while (Math.round(value * 10) / 10 >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex += 1;
  }
  return `${value.toFixed(1).replace(/\.0$/, '')} ${units[unitIndex]}`;
}

/** Picks the primary play/resume episode across ordered seasons based on per-file playback progress. */
export function pickPrimaryEpisode(
  seasons: ReadonlyArray<PosterSeason>,
  progressOf: (relativePath: string) => EpisodeProgress | undefined
): PrimaryPlayAction | undefined {
  const flat: Array<FlatEpisodeItem> = [];
  for (let sIdx: number = 0; sIdx < seasons.length; sIdx++) {
    const seasonItem: PosterSeason = seasons[sIdx];
    for (let eIdx: number = 0; eIdx < seasonItem.episodes.length; eIdx++) {
      const ep: PosterEpisode = seasonItem.episodes[eIdx];
      flat.push({
        flatIndex: flat.length,
        seasonIndex: sIdx,
        episodeIndex: eIdx,
        season: seasonItem.season,
        episode: ep.episode,
        code: playbackEpisodeCode(ep),
        progress: progressOf(ep.video.relativePath)
      });
    }
  }
  if (flat.length === 0) return undefined;

  const regular: Array<FlatEpisodeItem> = flat.filter((item: FlatEpisodeItem): boolean => item.season > 0);
  const queue: Array<FlatEpisodeItem> = regular.length > 0 ? regular : flat;

  let latestInProgressIdx: number = -1;
  let latestInProgressTime: number = -1;
  let latestCompletedIdx: number = -1;
  let latestCompletedTime: number = -1;
  let furthestCompletedIdx: number = -1;

  for (let i: number = 0; i < queue.length; i++) {
    const progress: EpisodeProgress | undefined = queue[i].progress;
    if (progress === undefined) continue;
    const ts: number = validTimestamp(progress.updatedAtMs);
    if (progress.completed) {
      furthestCompletedIdx = i;
      if (latestCompletedIdx < 0 || ts > latestCompletedTime || (ts === latestCompletedTime && i > latestCompletedIdx)) {
        latestCompletedIdx = i;
        latestCompletedTime = ts;
      }
    } else if (progress.positionMs > 0) {
      if (latestInProgressIdx < 0 || ts > latestInProgressTime || (ts === latestInProgressTime && i > latestInProgressIdx)) {
        latestInProgressIdx = i;
        latestInProgressTime = ts;
      }
    }
  }

  let completedAnchorIdx: number = -1;
  if (latestInProgressIdx >= 0) {
    if (latestCompletedIdx >= 0) {
      if (latestCompletedTime > 0 && latestInProgressTime > 0) {
        if (latestCompletedTime > latestInProgressTime) {
          completedAnchorIdx = latestCompletedIdx;
        } else if (latestCompletedTime === latestInProgressTime && furthestCompletedIdx > latestInProgressIdx) {
          completedAnchorIdx = furthestCompletedIdx;
        }
      } else if (furthestCompletedIdx > latestInProgressIdx) {
        completedAnchorIdx = furthestCompletedIdx;
      }
    }
    if (completedAnchorIdx < 0) {
      return makePlayAction(queue[latestInProgressIdx], true);
    }
  } else if (latestCompletedIdx >= 0) {
    completedAnchorIdx = latestCompletedIdx;
  }

  if (completedAnchorIdx >= 0) {
    for (let i: number = completedAnchorIdx + 1; i < queue.length; i++) {
      const progress: EpisodeProgress | undefined = queue[i].progress;
      if (progress === undefined || !progress.completed) {
        return makePlayAction(queue[i], progress !== undefined && progress.positionMs > 0);
      }
    }
    if (latestInProgressIdx >= 0) {
      return makePlayAction(queue[latestInProgressIdx], true);
    }
    for (let i: number = 0; i < queue.length; i++) {
      const progress: EpisodeProgress | undefined = queue[i].progress;
      if (progress === undefined || !progress.completed) {
        return makePlayAction(queue[i], false);
      }
    }
    return makePlayAction(queue[0], false);
  }

  return makePlayAction(queue[0], false);
}

/** Returns true when savedAtMs is within the 7-day detail cache TTL relative to nowMs. */
export function isCacheFresh(savedAtMs: number, nowMs: number): boolean {
  if (!Number.isFinite(savedAtMs) || !Number.isFinite(nowMs) || savedAtMs < 0 || nowMs < savedAtMs) {
    return false;
  }
  return nowMs - savedAtMs <= DETAIL_CACHE_TTL_MS;
}
