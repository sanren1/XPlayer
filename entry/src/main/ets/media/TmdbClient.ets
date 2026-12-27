import { parsedIdentity, scoredPosterMatches, resolvePosterMatch } from './TmdbModel';
import http from '@ohos.net.http';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { PosterCache } from '../data/PosterCache';
import { TmdbDetailCache } from '../data/TmdbDetailCache';
import {
  TmdbDetailInfo, TmdbEpisodeInfo, TmdbSeasonData, detailUrl, parseTmdbDetail, parseTmdbSeason,
  parseTmdbSeasonBackdrop, parseTmdbSeasonPoster, parseTmdbSeasonVoteAverage, seasonDetailUrl, seasonImagesUrl
} from './TmdbDetailModel';
import {
  AsyncLimiter, DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE, FALLBACK_TMDB_API_BASE, ParsedTitle, PosterMatch,
  PickContext, SearchStep, TmdbAuth, TmdbDiscoverSortBy, TmdbDiscoveryItem, TmdbErrorCategory, TmdbImageSize, TmdbKind, TmdbResult, TmdbTestResult,
  authOf, classifyTmdbFailure, discoveryDiscoverUrl, discoveryNowPlayingUrl, discoveryOnTheAirUrl, discoveryTopRatedUrl, discoveryTrendingUrl,
  externalPosterFileName, findByImdbUrl, matchSource, parseTmdbDiscoveryList, rankCandidates, TmdbCandidate,
  configurationUrl, imageUrl, normalizeHttpsBase, pickResult, posterFileName, requiresExactPosterTitle,
  sanitizeExternalPosterUrl, searchSequence, searchUrl, withTitle, withYear
} from './TmdbModel';
import { BangumiSubjectResult, normalizeMediaTitle } from './BangumiModel';
import { searchBangumiBridge } from './BangumiClient';
import { AniListMatchResult } from './AniListModel';
import { searchAniList } from './AniListClient';
import { WikidataExternalIds } from './WikidataModel';
import { lookupWikidataExternalIds } from './WikidataClient';

const MAX_CONCURRENT: number = 2;
const MAX_IMAGE_CONCURRENT: number = 2;
const TIMEOUT_MS: number = 10000;
const FALLBACK_LANGUAGE: string = 'en-US'; // detail, season, and Latin-query search fallback
const DISCOVERY_CACHE_TTL_MS: number = 6 * 60 * 60 * 1000;
let preferredApiBase: string = DEFAULT_TMDB_API_BASE;

interface CachedDiscoveryEnvelope {
  readonly savedAtMs: number;
  readonly language: string;
  readonly raw: string;
}

export interface TmdbEndpoints {
  readonly apiBase: string;
  readonly imageBase: string;
}

interface TmdbResultBatch {
  readonly kind: TmdbKind;
  readonly results: Array<TmdbResult>;
}

export interface TmdbMatchOutcome {
  readonly match: PosterMatch | undefined;
  readonly networkFailed: boolean;
}

interface TmdbAlternativeTitle {
  readonly title: string;
}

interface TmdbSeasonImages {
  readonly ok: boolean;
  readonly backdropPath: string | undefined;
}

interface RawHttpResponse {
  readonly status: number;
  readonly body: string | ArrayBuffer | undefined;
  readonly errorCategory?: TmdbErrorCategory;
}

function report(status: number, errorCategory?: TmdbErrorCategory): void {
  if (errorCategory === undefined) {
    recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_RESULT', state: 'success', platformCode: status });
    return;
  }
  recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_RESULT', state: 'error', platformCode: status, reasonCode: errorCategory });
}

function readErrorCode(error: Object | undefined | null): number | undefined {
  if (error === undefined || error === null || typeof error !== 'object') return undefined;
  const code: number = Number((error as BusinessError).code);
  return Number.isSafeInteger(code) ? code : undefined;
}

function readErrorMessage(error: Object | undefined | null): string | undefined {
  if (error === undefined || error === null || typeof error !== 'object') return undefined;
  if (error instanceof Error) return error.message;
  const raw: Object | undefined = (error as Record<string, Object>)['message'];
  return typeof raw === 'string' ? raw : undefined;
}

function mergeDetailFallback(primary: TmdbDetailInfo, fallback: TmdbDetailInfo): TmdbDetailInfo {
  return {
    id: primary.id,
    kind: primary.kind,
    title: primary.title,
    originalTitle: primary.originalTitle ?? fallback.originalTitle,
    year: primary.year ?? fallback.year,
    genres: primary.genres.length > 0 ? primary.genres : fallback.genres,
    originCountries: primary.originCountries ?? fallback.originCountries,
    isAnimation: primary.isAnimation ?? fallback.isAnimation,
    imdbId: primary.imdbId ?? fallback.imdbId,
    hasExternalIds: primary.hasExternalIds ?? fallback.hasExternalIds,
    voteAverage: primary.voteAverage ?? fallback.voteAverage,
    numberOfSeasons: primary.numberOfSeasons ?? fallback.numberOfSeasons,
    numberOfEpisodes: primary.numberOfEpisodes ?? fallback.numberOfEpisodes,
    overview: primary.overview.length > 0 ? primary.overview : fallback.overview,
    backdropPath: primary.backdropPath ?? fallback.backdropPath,
    posterPath: primary.posterPath ?? fallback.posterPath
  };
}

function hasEpisodeNames(episodes: ReadonlyMap<number, TmdbEpisodeInfo>): boolean {
  for (const ep of episodes.values()) {
    if (ep.name.trim().length > 0) return true;
  }
  return false;
}

function mergeSeasonFallback(
  primary: ReadonlyMap<number, TmdbEpisodeInfo>,
  fallback: ReadonlyMap<number, TmdbEpisodeInfo>
): Map<number, TmdbEpisodeInfo> {
  const merged: Map<number, TmdbEpisodeInfo> = new Map<number, TmdbEpisodeInfo>();
  for (const ep of primary.values()) {
    const fb: TmdbEpisodeInfo | undefined = fallback.get(ep.episodeNumber);
    merged.set(ep.episodeNumber, fb === undefined ? ep : {
      episodeNumber: ep.episodeNumber,
      name: ep.name.trim().length > 0 ? ep.name : fb.name,
      stillPath: ep.stillPath ?? fb.stillPath
    });
  }
  for (const fb of fallback.values()) {
    if (!merged.has(fb.episodeNumber)) {
      merged.set(fb.episodeNumber, fb);
    }
  }
  return merged;
}

/** Look-ups and poster downloads for one browse session. Failures stay failed (no retries); the key is held in memory only. */
export class TmdbClient {
  private readonly auth: TmdbAuth | undefined;
  private readonly language: string;
  private readonly postersDir: string;
  private readonly apiBase: string;
  private readonly imageBase: string;
  private readonly detailCache: TmdbDetailCache;
  private readonly limiter: AsyncLimiter = new AsyncLimiter(MAX_CONCURRENT);
  private readonly imageLimiter: AsyncLimiter = new AsyncLimiter(MAX_IMAGE_CONCURRENT); // downloads never wait behind searches
  private readonly matches: Map<string, Promise<TmdbMatchOutcome>> = new Map<string, Promise<TmdbMatchOutcome>>();
  private readonly posters: Map<string, Promise<string | undefined>> = new Map<string, Promise<string | undefined>>();
  private readonly inFlightDetails: Map<string, Promise<TmdbDetailInfo | undefined>> = new Map<string, Promise<TmdbDetailInfo | undefined>>();
  private readonly inFlightSeasons: Map<string, Promise<TmdbSeasonData | undefined>> = new Map<string, Promise<TmdbSeasonData | undefined>>();

  constructor(cacheDir: string, apiKey: string, language: string, endpoints?: TmdbEndpoints) {
    this.auth = authOf(apiKey);
    this.language = language;
    this.postersDir = `${cacheDir}/posters`;
    this.detailCache = new TmdbDetailCache(cacheDir);
    this.apiBase = endpoints !== undefined ? (normalizeHttpsBase(endpoints.apiBase) ?? DEFAULT_TMDB_API_BASE) : DEFAULT_TMDB_API_BASE;
    this.imageBase = endpoints !== undefined ? (normalizeHttpsBase(endpoints.imageBase) ?? DEFAULT_TMDB_IMAGE_BASE) : DEFAULT_TMDB_IMAGE_BASE;
  }

  /** Verifies reachability and credential validity against `/3/configuration`. */
  async testConnection(): Promise<TmdbTestResult> {
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return 'invalid-key';
    const url: string = configurationUrl(this.apiBase, auth.apiKey);
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status === 200) return 'ok';
    if (reply.status === 401 || reply.status === 403) return 'invalid-key';
    return 'unreachable';
  }

  /** At most four search requests (see searchSequence); movie before tv, episodes go straight to tv. Deduplicated per query and reports network failures. */
  matchWithStatus(parsed: ParsedTitle): Promise<TmdbMatchOutcome> {
    const id: string = parsedIdentity(parsed);
    let pending: Promise<TmdbMatchOutcome> | undefined = this.matches.get(id);
    if (pending === undefined) {
      pending = this.lookup(parsed);
      this.matches.set(id, pending);
    }
    return pending;
  }

  /** Movie first, then tv; episodes go straight to tv. Deduplicated per query. */
  async match(parsed: ParsedTitle): Promise<PosterMatch | undefined> {
    const outcome: TmdbMatchOutcome = await this.matchWithStatus(parsed);
    return outcome.match;
  }

  /** Local file path of a cached TMDB image at `size`, downloading it when missing. */
  image(imagePath: string, size: TmdbImageSize = 'w500'): Promise<string | undefined> {
    const key: string = `${size}|${imagePath}`;
    let pending: Promise<string | undefined> | undefined = this.posters.get(key);
    if (pending === undefined) {
      pending = this.download(imagePath, size);
      this.posters.set(key, pending);
    }
    return pending;
  }

  /** Local file path of the cached poster (`w500`), downloading it when missing. */
  poster(posterPath: string): Promise<string | undefined> { return this.image(posterPath, 'w500'); }

  /** Resolves the local cached poster file for either a TMDB match or a whitelisted external fallback match. */
  posterForMatch(match: PosterMatch): Promise<string | undefined> {
    const src = matchSource(match);
    if (src === 'tmdb') return this.poster(match.posterPath);
    const extUrl: string | undefined = sanitizeExternalPosterUrl(match.externalPosterUrl);
    if (extUrl === undefined) return Promise.resolve(undefined);
    const key: string = `ext|${src}|${match.id}`;
    let pending: Promise<string | undefined> | undefined = this.posters.get(key);
    if (pending === undefined) {
      pending = this.downloadExternal(src, match.id, extUrl);
      this.posters.set(key, pending);
    }
    return pending;
  }

  /** Fetches TMDB movie or TV detail using the 7-day disk cache first. */
  detail(kind: TmdbKind, id: number): Promise<TmdbDetailInfo | undefined> {
    const key: string = `${kind}|${id}`;
    let pending: Promise<TmdbDetailInfo | undefined> | undefined = this.inFlightDetails.get(key);
    if (pending === undefined) {
      pending = this.fetchDetail(kind, id).finally((): void => {
        this.inFlightDetails.delete(key);
      });
      this.inFlightDetails.set(key, pending);
    }
    return pending;
  }

  /** Fetches the English (`en-US`) title using the 7-day detail cache first. */
  async englishTitle(kind: TmdbKind, id: number): Promise<string | undefined> {
    if (!Number.isInteger(id) || id <= 0) return undefined;
    const cached: TmdbDetailInfo | undefined = await this.detailCache.getDetail(kind, id, FALLBACK_LANGUAGE);
    if (cached !== undefined) {
      const cachedTitle: string = cached.title.trim();
      return cachedTitle.length > 0 && /[A-Za-z0-9\u00c0-\u024f\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]/.test(cachedTitle)
        ? cachedTitle
        : undefined;
    }
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return undefined;
    const fresh: TmdbDetailInfo | undefined = await this.requestDetail(kind, id, FALLBACK_LANGUAGE, auth);
    if (fresh === undefined) return undefined;
    await this.detailCache.putDetail(kind, id, FALLBACK_LANGUAGE, fresh);
    const freshTitle: string = fresh.title.trim();
    return freshTitle.length > 0 && /[A-Za-z0-9\u00c0-\u024f\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]/.test(freshTitle)
      ? freshTitle
      : undefined;
  }

  /** Fetches TMDB TV season episode info using the 7-day disk cache first. */
  season(tvId: number, seasonNumber: number): Promise<Map<number, TmdbEpisodeInfo> | undefined> {
    return this.seasonData(tvId, seasonNumber).then((data: TmdbSeasonData | undefined): Map<number, TmdbEpisodeInfo> | undefined =>
      data?.episodes);
  }

  /** Episodes plus season poster and backdrop, from the 7-day disk cache first. */
  seasonData(tvId: number, seasonNumber: number): Promise<TmdbSeasonData | undefined> {
    const key: string = `${tvId}|${seasonNumber}`;
    let pending: Promise<TmdbSeasonData | undefined> | undefined = this.inFlightSeasons.get(key);
    if (pending === undefined) {
      pending = this.fetchSeason(tvId, seasonNumber).finally((): void => {
        this.inFlightSeasons.delete(key);
      });
      this.inFlightSeasons.set(key, pending);
    }
    return pending;
  }

  /** Fetches TMDB weekly trending list (`/3/trending/{kind}/week`). Page 1 uses a 6-hour disk cache; later pages fetch live. */
  async trending(kind: TmdbKind, cacheDir: string, page: number = 1): Promise<Array<TmdbDiscoveryItem>> {
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return [];
    const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
    const url: string = discoveryTrendingUrl(kind, this.language, auth.apiKey, this.apiBase, safePage);
    if (safePage === 1) {
      return this.fetchDiscoveryList(kind, url, cacheDir, `aggregate-tmdb-trending-${kind}.json`);
    }
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return [];
    return parseTmdbDiscoveryList(kind, reply.body);
  }

  /** Fetches TMDB TV shows currently on the air (`/3/tv/on_the_air`). Page 1 uses a 6-hour disk cache; later pages fetch live. */
  async onTheAir(cacheDir: string, page: number = 1): Promise<Array<TmdbDiscoveryItem>> {
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return [];
    const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
    const url: string = discoveryOnTheAirUrl(this.language, auth.apiKey, this.apiBase, safePage);
    if (safePage === 1) {
      return this.fetchDiscoveryList('tv', url, cacheDir, 'aggregate-tmdb-on-the-air.json');
    }
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return [];
    return parseTmdbDiscoveryList('tv', reply.body);
  }

  /** Fetches TMDB movies currently playing in theaters (`/3/movie/now_playing`). Page 1 uses a 6-hour disk cache; later pages fetch live. */
  async nowPlaying(cacheDir: string, page: number = 1): Promise<Array<TmdbDiscoveryItem>> {
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return [];
    const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
    const url: string = discoveryNowPlayingUrl(this.language, auth.apiKey, this.apiBase, safePage);
    if (safePage === 1) {
      return this.fetchDiscoveryList('movie', url, cacheDir, 'aggregate-tmdb-now-playing.json');
    }
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return [];
    return parseTmdbDiscoveryList('movie', reply.body);
  }

  /** Fetches TMDB discovery list (`/3/discover/{kind}`). Page 1 uses a 6-hour disk cache; later pages fetch live. */
  async discoverPopular(
    kind: TmdbKind,
    cacheDir: string,
    page: number = 1,
    genreId?: number,
    sortBy: TmdbDiscoverSortBy = 'popularity.desc'
  ): Promise<Array<TmdbDiscoveryItem>> {
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return [];
    const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
    const safeGenreId: number | undefined = genreId !== undefined && Number.isInteger(genreId) && genreId > 0
      ? genreId
      : undefined;
    const safeSortBy: TmdbDiscoverSortBy = sortBy === 'vote_average.desc' ? 'vote_average.desc' : 'popularity.desc';
    const url: string = discoveryDiscoverUrl(kind, this.language, auth.apiKey, this.apiBase, safePage, safeGenreId, safeSortBy);
    if (safePage === 1) {
      const sortSuffix: string = safeSortBy === 'vote_average.desc' ? '-sr' : '';
      const cacheName: string = safeGenreId !== undefined
        ? `aggregate-tmdb-discover-${kind}-g${safeGenreId}${sortSuffix}.json`
        : `aggregate-tmdb-discover-${kind}${sortSuffix}.json`;
      return this.fetchDiscoveryList(kind, url, cacheDir, cacheName);
    }
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return [];
    return parseTmdbDiscoveryList(kind, reply.body);
  }

  /** Fetches TMDB top-rated list (`/3/{kind}/top_rated`). Page 1 uses a 6-hour disk cache; later pages fetch live. */
  async topRated(kind: TmdbKind, cacheDir: string, page: number = 1): Promise<Array<TmdbDiscoveryItem>> {
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return [];
    const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
    const url: string = discoveryTopRatedUrl(kind, this.language, auth.apiKey, this.apiBase, safePage);
    if (safePage === 1) {
      return this.fetchDiscoveryList(kind, url, cacheDir, `aggregate-tmdb-top-rated-${kind}.json`);
    }
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return [];
    return parseTmdbDiscoveryList(kind, reply.body);
  }

  /** Searches TMDB TV shows or movies (`/3/search/{kind}`) for the aggregate discovery page. */
  async searchMedia(kind: TmdbKind, query: string): Promise<Array<TmdbDiscoveryItem>> {
    const auth: TmdbAuth | undefined = this.auth;
    const cleaned: string = query.trim();
    if (auth === undefined || cleaned.length === 0) return [];
    const url: string = searchUrl(kind, cleaned, undefined, this.language, auth.apiKey, this.apiBase);
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return [];
    return parseTmdbDiscoveryList(kind, reply.body);
  }

  private async fetchDiscoveryList(
    kind: TmdbKind,
    url: string,
    cacheDir: string,
    fileName: string
  ): Promise<Array<TmdbDiscoveryItem>> {
    const cached: Array<TmdbDiscoveryItem> | undefined = await this.readDiscoveryCache(cacheDir, fileName, kind);
    if (cached !== undefined) return cached;
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return [];
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return [];
    const items: Array<TmdbDiscoveryItem> = parseTmdbDiscoveryList(kind, reply.body);
    if (items.length > 0 && cacheDir.length > 0) {
      await this.writeDiscoveryCache(cacheDir, fileName, reply.body);
    }
    return items;
  }

  private async readDiscoveryCache(
    cacheDir: string,
    fileName: string,
    kind: TmdbKind
  ): Promise<Array<TmdbDiscoveryItem> | undefined> {
    if (cacheDir.length === 0) return undefined;
    const target: string = `${cacheDir}/${fileName}`;
    try {
      if (!(await fs.access(target))) return undefined;
      const text: string = await fs.readText(target);
      const parsed: Object = JSON.parse(text) as Object;
      if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
      const env: Record<string, Object> = parsed as Record<string, Object>;
      const savedAtMs: Object | undefined = env['savedAtMs'];
      const language: Object | undefined = env['language'];
      const raw: Object | undefined = env['raw'];
      if (typeof savedAtMs !== 'number' || language !== this.language || typeof raw !== 'string') return undefined;
      const age: number = Date.now() - savedAtMs;
      if (!Number.isFinite(age) || age < 0 || age >= DISCOVERY_CACHE_TTL_MS) return undefined;
      const items: Array<TmdbDiscoveryItem> = parseTmdbDiscoveryList(kind, raw);
      return items.length > 0 ? items : undefined;
    } catch (_) {
      return undefined;
    }
  }

  private async writeDiscoveryCache(cacheDir: string, fileName: string, raw: string): Promise<void> {
    const target: string = `${cacheDir}/${fileName}`;
    const part: string = `${target}.part`;
    const envelope: CachedDiscoveryEnvelope = {
      savedAtMs: Date.now(),
      language: this.language,
      raw
    };
    try {
      try {
        await fs.mkdir(cacheDir);
      } catch (_) {
        // already exists
      }
      const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, JSON.stringify(envelope));
      } finally {
        await fs.close(file);
      }
      await fs.rename(part, target);
    } catch (_) {
      try {
        await fs.unlink(part);
      } catch (_) {
        // best-effort cleanup
      }
    }
  }

  private async requestDetail(
    kind: TmdbKind,
    id: number,
    language: string,
    auth: TmdbAuth
  ): Promise<TmdbDetailInfo | undefined> {
    const url: string = detailUrl(kind, id, language, auth.apiKey, this.apiBase);
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') {
      return undefined;
    }
    return parseTmdbDetail(kind, reply.body);
  }

  private async detailEvidence(match: PosterMatch): Promise<TmdbDetailInfo | undefined> {
    const cached: TmdbDetailInfo | undefined = await this.detailCache.getDetail(match.kind, match.id, this.language);
    if (cached !== undefined && (match.kind === 'movie' || cached.numberOfEpisodes !== undefined)) return cached;
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return cached;
    const info: TmdbDetailInfo | undefined = await this.requestDetail(match.kind, match.id, this.language, auth);
    if (info !== undefined) await this.detailCache.putDetail(match.kind, match.id, this.language, info);
    return info ?? cached;
  }

  private async fetchDetail(kind: TmdbKind, id: number): Promise<TmdbDetailInfo | undefined> {
    if (!Number.isInteger(id) || id <= 0) return undefined;
    const cached: TmdbDetailInfo | undefined = await this.detailCache.getDetail(kind, id, this.language);
    if (cached !== undefined && cached.hasExternalIds === true &&
      (cached.overview.length > 0 || this.language === FALLBACK_LANGUAGE)) {
      return cached;
    }
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return cached;
    const fresh: TmdbDetailInfo | undefined = await this.requestDetail(kind, id, this.language, auth);
    let info: TmdbDetailInfo | undefined = fresh ?? cached;
    if (this.language !== FALLBACK_LANGUAGE) {
      if (info === undefined) {
        info = await this.requestDetail(kind, id, FALLBACK_LANGUAGE, auth);
      } else if (info.overview.length === 0) {
        const fallback: TmdbDetailInfo | undefined = await this.requestDetail(kind, id, FALLBACK_LANGUAGE, auth);
        if (fallback !== undefined) {
          info = mergeDetailFallback(info, fallback);
        }
      }
    }
    if (info !== undefined && (fresh !== undefined || cached === undefined || info !== cached)) {
      await this.detailCache.putDetail(kind, id, this.language, info);
    }
    return info;
  }

  private async requestSeason(
    tvId: number,
    seasonNumber: number,
    language: string,
    auth: TmdbAuth
  ): Promise<TmdbSeasonData | undefined> {
    const url: string = seasonDetailUrl(tvId, seasonNumber, language, auth.apiKey, this.apiBase);
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') {
      return undefined;
    }
    try {
      const raw: Object = JSON.parse(reply.body) as Object;
      if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
        return undefined;
      }
    } catch (_) {
      return undefined;
    }
    return {
      episodes: parseTmdbSeason(reply.body),
      posterPath: parseTmdbSeasonPoster(reply.body),
      voteAverage: parseTmdbSeasonVoteAverage(reply.body)
    };
  }

  /** Season-level backdrop; `ok` is false when the request failed, so the result is not cached. */
  private async requestSeasonBackdrop(tvId: number, seasonNumber: number, auth: TmdbAuth): Promise<TmdbSeasonImages> {
    const url: string = seasonImagesUrl(tvId, seasonNumber, auth.apiKey, this.apiBase);
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return { ok: false, backdropPath: undefined };
    return { ok: true, backdropPath: parseTmdbSeasonBackdrop(reply.body) };
  }

  private async fetchSeason(tvId: number, seasonNumber: number): Promise<TmdbSeasonData | undefined> {
    if (!Number.isInteger(tvId) || tvId <= 0 || !Number.isInteger(seasonNumber) || seasonNumber < 0) {
      return undefined;
    }
    const cached: TmdbSeasonData | undefined = await this.detailCache.getSeason(tvId, seasonNumber, this.language);
    if (cached !== undefined) return cached;
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return undefined;
    let info: TmdbSeasonData | undefined = await this.requestSeason(tvId, seasonNumber, this.language, auth);
    if (this.language !== FALLBACK_LANGUAGE && (info === undefined || !hasEpisodeNames(info.episodes))) {
      const fallback: TmdbSeasonData | undefined = await this.requestSeason(tvId, seasonNumber, FALLBACK_LANGUAGE, auth);
      if (fallback !== undefined) {
        info = info === undefined ? fallback : {
          episodes: mergeSeasonFallback(info.episodes, fallback.episodes),
          posterPath: info.posterPath ?? fallback.posterPath,
          voteAverage: info.voteAverage ?? fallback.voteAverage
        };
      }
    }
    if (info === undefined) return undefined;
    const images: TmdbSeasonImages = await this.requestSeasonBackdrop(tvId, seasonNumber, auth);
    const data: TmdbSeasonData = {
      episodes: info.episodes,
      posterPath: info.posterPath,
      backdropPath: images.backdropPath,
      voteAverage: info.voteAverage
    };
    if (images.ok) {
      await this.detailCache.putSeason(tvId, seasonNumber, this.language, data);
    }
    return data;
  }

  private async alternateTvTitles(id: number, auth: TmdbAuth): Promise<Array<string>> {
    const path: string = `${this.apiBase}/3/tv/${id}/alternative_titles`;
    const url: string = auth.apiKey === undefined ? path : `${path}?api_key=${encodeURIComponent(auth.apiKey)}`;
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return [];
    const body: Record<string, Array<TmdbAlternativeTitle>> = JSON.parse(reply.body) as Record<string, Array<TmdbAlternativeTitle>>;
    return (body['results'] ?? []).map((entry: TmdbAlternativeTitle): string => entry.title)
      .filter((title: string): boolean => typeof title === 'string');
  }

  /** Candidates for the rematch dialog: the searchSequence requests (at most four), merged and scored; failed requests add nothing. */
  async candidates(query: string, year: number | undefined, kind?: TmdbKind): Promise<Array<TmdbCandidate>> {
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return [];
    const steps: Array<SearchStep> = searchSequence({ query, year, isEpisode: kind === 'tv' })
      .filter((step: SearchStep): boolean => kind === undefined || step.kind === kind);
    const batches: Array<TmdbResultBatch> = await Promise.all(steps.map(async (step: SearchStep): Promise<TmdbResultBatch> => {
      const url: string = searchUrl(step.kind, step.query, step.year, this.language, auth.apiKey, this.apiBase);
      const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
        this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
      if (reply.status !== 200 || typeof reply.body !== 'string') return { kind: step.kind, results: [] };
      try {
        const body: Record<string, Array<TmdbResult>> = JSON.parse(reply.body) as Record<string, Array<TmdbResult>>;
        return { kind: step.kind, results: body['results'] ?? [] };
      } catch (_) {
        return { kind: step.kind, results: [] };
      }
    }));
    return rankCandidates(query, batches, { year, language: this.language });
  }

  private async lookup(parsed: ParsedTitle): Promise<TmdbMatchOutcome> {
    const auth: TmdbAuth | undefined = this.auth;
    if (auth === undefined) return { match: undefined, networkFailed: false };
    let aliasesTried: boolean = false;
    const steps: Array<SearchStep> = searchSequence(parsed);
    for (const step of steps) {
      const url: string = searchUrl(step.kind, step.query, step.year, this.language, auth.apiKey, this.apiBase);
      const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
        this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
      if (reply.status !== 200) return { match: undefined, networkFailed: true };
      if (typeof reply.body !== 'string') return { match: undefined, networkFailed: false };
      try {
        const body: Record<string, Array<TmdbResult>> = JSON.parse(reply.body) as Record<string, Array<TmdbResult>>;
        const results: Array<TmdbResult> = body['results'] ?? [];
        const ctx: PickContext = { year: parsed.year, isEpisode: parsed.isEpisode, hints: parsed.hints, language: this.language };
        let found: PosterMatch | undefined = pickResult(step.query, results, step.kind, [], ctx);
        const first: TmdbResult | undefined = results[0];
        // One alternative-titles look-up (by TMDB id) per work, for a tv first result that scored too low.
        if (found === undefined && !aliasesTried && step.kind === 'tv' && !requiresExactPosterTitle(step.query) &&
          first !== undefined && Number.isSafeInteger(first.id) && first.id > 0 && typeof first.poster_path === 'string') {
          aliasesTried = true;
          found = pickResult(step.query, results, step.kind, await this.alternateTvTitles(first.id, auth), ctx);
        }
        if (found !== undefined) {
          const ranked = scoredPosterMatches(step.query, results, step.kind, [], ctx);
          const selected: PosterMatch | undefined = await resolvePosterMatch(ranked, ctx,
            (match: PosterMatch): Promise<TmdbDetailInfo | undefined> => this.detailEvidence(match));
          return { match: selected ?? found, networkFailed: false };
        }
      } catch (_) {
        return { match: undefined, networkFailed: false };
      }
    }
    if (this.language !== FALLBACK_LANGUAGE && /[a-z]{3,}/i.test(parsed.query)) {
      const fallbackSteps: Array<SearchStep> = steps.slice(0, 2);
      for (const step of fallbackSteps) {
        const url: string = searchUrl(step.kind, step.query, step.year, FALLBACK_LANGUAGE, auth.apiKey, this.apiBase);
        const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
          this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
        if (reply.status !== 200 || typeof reply.body !== 'string') continue;
        try {
          const body: Record<string, Array<TmdbResult>> = JSON.parse(reply.body) as Record<string, Array<TmdbResult>>;
          const results: Array<TmdbResult> = body['results'] ?? [];
          const ctx: PickContext = { year: parsed.year, isEpisode: parsed.isEpisode, hints: parsed.hints, language: FALLBACK_LANGUAGE };
          const found: PosterMatch | undefined = pickResult(step.query, results, step.kind, [], ctx);
          if (found !== undefined) {
          const ranked = scoredPosterMatches(step.query, results, step.kind, [], ctx);
          const selected: PosterMatch | undefined = await resolvePosterMatch(ranked, ctx,
            (match: PosterMatch): Promise<TmdbDetailInfo | undefined> => this.detailEvidence(match));
          return { match: selected ?? found, networkFailed: false };
        }
        } catch (_) {
          // try next fallback step
        }
      }
    }
    if (parsed.query.length >= 2) {
      const includeRealLife: boolean = parsed.hints?.isAnime !== true;
      const bgmHit: BangumiSubjectResult | undefined = await this.limiter.run((): Promise<BangumiSubjectResult | undefined> =>
        searchBangumiBridge(parsed.query, parsed.year, includeRealLife));
      if (bgmHit !== undefined) {
        const bgmTitles: Array<string> = [];
        if (bgmHit.nameCn.length > 0) bgmTitles.push(bgmHit.nameCn);
        if (bgmHit.name.length > 0 && bgmTitles.indexOf(bgmHit.name) < 0) bgmTitles.push(bgmHit.name);
        const bridged: PosterMatch | undefined = await this.lookupAliasTitles(parsed, bgmTitles, parsed.year ?? bgmHit.year, auth, parsed.hints?.isAnime === true);
        if (bridged !== undefined) return { match: bridged, networkFailed: false };
      }

      const tryAniList: boolean = parsed.hints?.isAnime === true || bgmHit !== undefined ||
        /[\u3040-\u30ff]/.test(parsed.query) || parsed.hints?.languageHint === 'ja';
      let aniHit: AniListMatchResult | undefined = undefined;
      if (tryAniList) {
        const aniQueries: Array<string> = [parsed.query];
        if (bgmHit !== undefined && bgmHit.name.length > 0 && aniQueries.indexOf(bgmHit.name) < 0) {
          aniQueries.push(bgmHit.name);
        }
        aniHit = await this.limiter.run((): Promise<AniListMatchResult | undefined> =>
          searchAniList(aniQueries, parsed.year, true));
        if (aniHit !== undefined) {
          const bridged: PosterMatch | undefined = await this.lookupAliasTitles(parsed, aniHit.aliases, parsed.year ?? aniHit.year, auth, true);
          if (bridged !== undefined) return { match: bridged, networkFailed: false };
        }
      }

      const wdKinds: Array<TmdbKind> = parsed.isEpisode ? ['tv'] : ['movie', 'tv'];
      for (const wdKind of wdKinds) {
        const wd: WikidataExternalIds | undefined = await this.limiter.run((): Promise<WikidataExternalIds | undefined> =>
          lookupWikidataExternalIds(parsed.query, wdKind, parsed.year));
        if (wd === undefined) continue;
        const tmdbId: number | undefined = wdKind === 'movie' ? wd.tmdbMovieId : wd.tmdbTvId;
        if (tmdbId !== undefined) {
          const info: TmdbDetailInfo | undefined = await this.requestDetail(wdKind, tmdbId, this.language, auth);
          if (info !== undefined && info.posterPath !== undefined) {
            return { match: withYear(withTitle({ id: info.id, kind: wdKind, posterPath: info.posterPath }, this.language, info.title), info.year), networkFailed: false };
          }
        }
        if (wd.imdbId !== undefined) {
          const byImdb: PosterMatch | undefined = await this.lookupByImdbId(wd.imdbId, wdKind, auth);
          if (byImdb !== undefined) return { match: byImdb, networkFailed: false };
        }
      }

      const fallbackKind: TmdbKind = parsed.isEpisode ? 'tv' : 'movie';
      const wantedNorm: string = normalizeMediaTitle(parsed.query);
      const bgmExactTitle: boolean = bgmHit !== undefined && wantedNorm.length > 0 &&
        (normalizeMediaTitle(bgmHit.name) === wantedNorm || normalizeMediaTitle(bgmHit.nameCn) === wantedNorm);
      if (bgmHit !== undefined && bgmExactTitle && bgmHit.id > 0 && bgmHit.posterUrl !== undefined) {
        const label: string = this.language.startsWith('zh') && bgmHit.nameCn.length > 0 ? bgmHit.nameCn : (bgmHit.name.length > 0 ? bgmHit.name : bgmHit.nameCn);
        const match: PosterMatch = withYear(withTitle(
          { id: bgmHit.id, kind: fallbackKind, source: 'bangumi', posterPath: '', externalPosterUrl: bgmHit.posterUrl },
          this.language, label
        ), bgmHit.year);
        return { match, networkFailed: false };
      }
      if (aniHit !== undefined && aniHit.id > 0 && aniHit.posterUrl !== undefined) {
        const match: PosterMatch = withYear(withTitle(
          { id: aniHit.id, kind: fallbackKind, source: 'anilist', posterPath: '', externalPosterUrl: aniHit.posterUrl },
          this.language, aniHit.title
        ), aniHit.year);
        return { match, networkFailed: false };
      }
    }
    return { match: undefined, networkFailed: false };
  }

  private async lookupAliasTitles(
    parsed: ParsedTitle,
    rawTitles: ReadonlyArray<string>,
    year: number | undefined,
    auth: TmdbAuth,
    isAnime: boolean
  ): Promise<PosterMatch | undefined> {
    const queryLower: string = parsed.query.toLowerCase();
    const titles: Array<string> = [];
    for (const t of rawTitles) {
      const cleaned: string = t.trim();
      if (cleaned.length >= 2 && cleaned.toLowerCase() !== queryLower && titles.indexOf(cleaned) < 0) {
        titles.push(cleaned);
      }
      if (titles.length >= 3) break;
    }
    if (titles.length === 0) return undefined;
    const kinds: Array<TmdbKind> = parsed.isEpisode ? ['tv'] : ['movie', 'tv'];
    const ctx: PickContext = {
      year,
      isEpisode: parsed.isEpisode,
      language: this.language,
      hints: {
        year,
        isAnime,
        country: parsed.hints?.country,
        variant: parsed.hints?.variant,
        languageHint: parsed.hints?.languageHint ?? (isAnime ? 'ja' : undefined)
      }
    };
    for (const title of titles) {
      for (const kind of kinds) {
        const url: string = searchUrl(kind, title, year, this.language, auth.apiKey, this.apiBase);
        const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
          this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
        if (reply.status !== 200 || typeof reply.body !== 'string') continue;
        try {
          const body: Record<string, Array<TmdbResult>> = JSON.parse(reply.body) as Record<string, Array<TmdbResult>>;
          const results: Array<TmdbResult> = body['results'] ?? [];
          const found: PosterMatch | undefined = pickResult(title, results, kind, [], ctx);
          if (found !== undefined) return found;
        } catch (_) {
          // try next alias title or kind
        }
      }
    }
    return undefined;
  }

  private async lookupByImdbId(imdbId: string, preferredKind: TmdbKind, auth: TmdbAuth): Promise<PosterMatch | undefined> {
    const url: string = findByImdbUrl(imdbId, this.language, auth.apiKey, this.apiBase);
    const reply: RawHttpResponse = await this.limiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, auth.bearer, http.HttpDataType.STRING));
    if (reply.status !== 200 || typeof reply.body !== 'string') return undefined;
    try {
      const body: Record<string, Array<TmdbResult>> = JSON.parse(reply.body) as Record<string, Array<TmdbResult>>;
      const primaryKey: string = preferredKind === 'movie' ? 'movie_results' : 'tv_results';
      const secondaryKey: string = preferredKind === 'movie' ? 'tv_results' : 'movie_results';
      const secondaryKind: TmdbKind = preferredKind === 'movie' ? 'tv' : 'movie';
      const pairs: Array<[TmdbKind, Array<TmdbResult>]> = [
        [preferredKind, body[primaryKey] ?? []],
        [secondaryKind, body[secondaryKey] ?? []]
      ];
      for (const pair of pairs) {
        const kind: TmdbKind = pair[0];
        const list: Array<TmdbResult> = pair[1];
        for (const item of list) {
          if (item === null || typeof item !== 'object') continue;
          if (Number.isSafeInteger(item.id) && item.id > 0 && typeof item.poster_path === 'string' &&
            /^\/[A-Za-z0-9_-]+\.(?:jpg|png)$/.test(item.poster_path)) {
            const title: string = (kind === 'movie' ? item.title : item.name) ?? '';
            const date: string | undefined = kind === 'movie' ? item.release_date : item.first_air_date;
            const yearMatch: RegExpMatchArray | null = typeof date === 'string' ? date.match(/^(\d{4})/) : null;
            const year: number | undefined = yearMatch !== null ? Number(yearMatch[1]) : undefined;
            return withYear(withTitle({ id: item.id, kind, posterPath: item.poster_path }, this.language, title), year);
          }
        }
      }
    } catch (_) {
      return undefined;
    }
    return undefined;
  }

  private async downloadExternal(source: 'bangumi' | 'anilist', id: number, url: string): Promise<string | undefined> {
    const fileName: string = externalPosterFileName(source, id, url);
    const target: string = `${this.postersDir}/${fileName}`;
    const cache: PosterCache = PosterCache.of(this.postersDir);
    cache.touch(fileName);
    try {
      if (await fs.access(target)) return target;
    } catch (_) {
      // not cached yet
    }
    const reply: RawHttpResponse = await this.imageLimiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, undefined, http.HttpDataType.ARRAY_BUFFER));
    if (!(reply.body instanceof ArrayBuffer)) return undefined;
    const bytes: ArrayBuffer = reply.body;
    if (bytes.byteLength <= 0) return undefined;
    const part: string = `${target}.part`;
    try {
      try {
        await fs.mkdir(this.postersDir);
      } catch (_) {
        // already exists
      }
      const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, bytes);
      } finally {
        await fs.close(file);
      }
      await fs.rename(part, target);
      cache.scheduleEvict();
      return target;
    } catch (_) {
      try {
        await fs.unlink(part);
      } catch (_) {
        // best-effort cleanup
      }
      return undefined;
    }
  }

  private async download(imagePath: string, size: TmdbImageSize): Promise<string | undefined> {
    const url: string | undefined = imageUrl(imagePath, this.imageBase, size);
    if (url === undefined) return undefined;
    const baseName: string = posterFileName(imagePath);
    const fileName: string = size === 'w342' ? baseName : `${size}_${baseName}`;
    const target: string = `${this.postersDir}/${fileName}`;
    const cache: PosterCache = PosterCache.of(this.postersDir);
    cache.touch(fileName); // memory only: marks this poster as recently used
    try {
      if (await fs.access(target)) return target;
    } catch (_) {
      // not cached yet
    }
    const reply: RawHttpResponse = await this.imageLimiter.run((): Promise<RawHttpResponse> =>
      this.requestRaw(url, undefined, http.HttpDataType.ARRAY_BUFFER));
    if (!(reply.body instanceof ArrayBuffer)) return undefined;
    const bytes: ArrayBuffer = reply.body;
    if (bytes.byteLength <= 0) return undefined;
    const part: string = `${target}.part`;
    try {
      try {
        await fs.mkdir(this.postersDir);
      } catch (_) {
        // already exists
      }
      const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, bytes);
      } finally {
        await fs.close(file);
      }
      await fs.rename(part, target);
      cache.scheduleEvict();
      return target;
    } catch (_) {
      try {
        await fs.unlink(part);
      } catch (_) {
        // best-effort cleanup
      }
      return undefined;
    }
  }

  private resolveApiRequestUrl(url: string): string {
    if (this.apiBase === DEFAULT_TMDB_API_BASE && preferredApiBase !== DEFAULT_TMDB_API_BASE &&
      url.startsWith(`${DEFAULT_TMDB_API_BASE}/`)) {
      return `${preferredApiBase}${url.slice(DEFAULT_TMDB_API_BASE.length)}`;
    }
    return url;
  }

  private async requestRaw(url: string, bearer: string | undefined, expected: http.HttpDataType): Promise<RawHttpResponse> {
    const primaryUrl: string = this.resolveApiRequestUrl(url);
    const first: RawHttpResponse = await this.executeRawHttp(primaryUrl, bearer, expected);
    if (first.status === 0 && this.apiBase === DEFAULT_TMDB_API_BASE &&
      primaryUrl.startsWith(`${DEFAULT_TMDB_API_BASE}/`)) {
      const fallbackUrl: string = `${FALLBACK_TMDB_API_BASE}${primaryUrl.slice(DEFAULT_TMDB_API_BASE.length)}`;
      const retry: RawHttpResponse = await this.executeRawHttp(fallbackUrl, bearer, expected);
      if (retry.status === 200) {
        preferredApiBase = FALLBACK_TMDB_API_BASE;
      }
      return retry;
    }
    return first;
  }

  private async executeRawHttp(url: string, bearer: string | undefined, expected: http.HttpDataType): Promise<RawHttpResponse> {
    const task: http.HttpRequest = http.createHttp();
    try {
      const headers: Record<string, string> = {};
      if (bearer !== undefined) headers['Authorization'] = `Bearer ${bearer}`;
      const response: http.HttpResponse = await task.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: expected,
        header: headers as Object,
        usingCache: false,
        connectTimeout: TIMEOUT_MS,
        readTimeout: TIMEOUT_MS,
        maxRedirects: 0
      });
      const rawStatus: number = Number(response.responseCode);
      const status: number = Number.isSafeInteger(rawStatus) && rawStatus > 0 ? rawStatus : 0;
      if (status === 200) {
        report(status);
        return { status, body: response.result as string | ArrayBuffer };
      }
      const category: TmdbErrorCategory = classifyTmdbFailure(status);
      report(status, category);
      return { status, body: undefined, errorCategory: category };
    } catch (error) {
      const errObj: Object = error as Object;
      const errCode: number | undefined = readErrorCode(errObj);
      const errMsg: string | undefined = readErrorMessage(errObj);
      const category: TmdbErrorCategory = classifyTmdbFailure(0, errCode, errMsg);
      report(errCode ?? 0, category);
      return { status: 0, body: undefined, errorCategory: category };
    } finally {
      task.destroy();
    }
  }
}
