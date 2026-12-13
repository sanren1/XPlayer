import { RatingCache } from '../data/RatingCache';
import { AsyncLimiter, PosterSource, TmdbKind } from './TmdbModel';
import { MediaRatings } from './RatingModel';
import { BangumiSubjectResult } from './BangumiModel';
import { fetchBangumiRating } from './BangumiClient';
import { AniListMatchResult } from './AniListModel';
import { searchAniList } from './AniListClient';
import { WikidataExternalIds } from './WikidataModel';
import { lookupWikidataExternalIds } from './WikidataClient';
import { ImdbRatingsResult } from './ImdbModel';
import { fetchImdbRatings, fetchImdbSeasonRating, isImdbCircuitOpen } from './ImdbClient';

const MAX_RATING_CONCURRENT: number = 2;
const CJK_RE: RegExp = /[\u3040-\u30ff\u4e00-\u9fff]/;

export interface RatingLookupInput {
  readonly cacheKey: string;
  readonly kind: TmdbKind;
  readonly source: PosterSource;
  readonly id: number;
  readonly titles: ReadonlyArray<string>;
  readonly year?: number;
  readonly imdbId?: string;
  readonly isAnimation?: boolean;
  readonly originCountries?: ReadonlyArray<string>;
}

function shouldQueryBangumi(input: RatingLookupInput): boolean {
  if (input.source === 'bangumi' || input.isAnimation === true) return true;
  const countries: ReadonlyArray<string> = input.originCountries ?? [];
  const isEastAsia: boolean = countries.length === 0 || countries.indexOf('JP') >= 0 || countries.indexOf('CN') >= 0 ||
    countries.indexOf('TW') >= 0 || countries.indexOf('HK') >= 0;
  if (!isEastAsia) return false;
  for (const t of input.titles) {
    if (CJK_RE.test(t)) return true;
  }
  return false;
}

function shouldQueryAniList(input: RatingLookupInput): boolean {
  return input.source === 'anilist' || input.isAnimation === true;
}

/** On-demand multi-source rating orchestrator with 7-day disk cache and concurrency limiting. */
export class RatingService {
  private readonly cache: RatingCache;
  private readonly limiter: AsyncLimiter = new AsyncLimiter(MAX_RATING_CONCURRENT);
  private readonly inFlight: Map<string, Promise<MediaRatings | undefined>> = new Map<string, Promise<MediaRatings | undefined>>();
  private readonly inFlightSeason: Map<string, Promise<MediaRatings | undefined>> = new Map<string, Promise<MediaRatings | undefined>>();
  private cacheWriteTail: Promise<void> = Promise.resolve();

  constructor(cacheDir: string) {
    this.cache = new RatingCache(cacheDir);
  }

  loadRatings(input: RatingLookupInput): Promise<MediaRatings | undefined> {
    let pending: Promise<MediaRatings | undefined> | undefined = this.inFlight.get(input.cacheKey);
    if (pending === undefined) {
      pending = this.fetchSeriesRatings(input).finally((): void => {
        this.inFlight.delete(input.cacheKey);
      });
      this.inFlight.set(input.cacheKey, pending);
    }
    return pending;
  }

  loadImdbSeasonRating(cacheKey: string, imdbId: string, seasonNumber: number): Promise<MediaRatings | undefined> {
    const key: string = `${cacheKey}|s${seasonNumber}`;
    let pending: Promise<MediaRatings | undefined> | undefined = this.inFlightSeason.get(key);
    if (pending === undefined) {
      pending = this.fetchSeasonImdb(cacheKey, imdbId, seasonNumber).finally((): void => {
        this.inFlightSeason.delete(key);
      });
      this.inFlightSeason.set(key, pending);
    }
    return pending;
  }

  async invalidate(cacheKey: string): Promise<void> {
    await this.cache.delete(cacheKey);
  }

  private async fetchSeriesRatings(input: RatingLookupInput): Promise<MediaRatings | undefined> {
    const cached: MediaRatings | undefined = await this.cache.get(input.cacheKey);
    let imdbId: string | undefined = input.imdbId ?? cached?.imdbId;

    if (cached !== undefined && (cached.imdb !== undefined || imdbId === undefined)) {
      return cached;
    }

    if (imdbId === undefined && input.titles.length > 0) {
      const wd: WikidataExternalIds | undefined = await this.limiter.run((): Promise<WikidataExternalIds | undefined> =>
        lookupWikidataExternalIds(input.titles[0], input.kind, input.year));
      if (wd?.imdbId !== undefined) imdbId = wd.imdbId;
    }

    const imdbTask: Promise<ImdbRatingsResult | undefined> = imdbId !== undefined
      ? this.limiter.run((): Promise<ImdbRatingsResult | undefined> => fetchImdbRatings(input.kind, imdbId as string))
      : Promise.resolve(undefined);

    const bgmTask: Promise<BangumiSubjectResult | undefined> = cached?.bangumi === undefined && shouldQueryBangumi(input)
      ? this.limiter.run((): Promise<BangumiSubjectResult | undefined> =>
        fetchBangumiRating(input.titles, input.year, input.isAnimation !== true))
      : Promise.resolve(undefined);

    const aniTask: Promise<AniListMatchResult | undefined> = cached?.anilist === undefined && shouldQueryAniList(input)
      ? this.limiter.run((): Promise<AniListMatchResult | undefined> =>
        searchAniList(input.titles, input.year, true))
      : Promise.resolve(undefined);

    const results: [ImdbRatingsResult | undefined, BangumiSubjectResult | undefined, AniListMatchResult | undefined] =
      await Promise.all([imdbTask, bgmTask, aniTask]);

    const imdbRes: ImdbRatingsResult | undefined = results[0];
    const bgmRes: BangumiSubjectResult | undefined = results[1];
    const aniRes: AniListMatchResult | undefined = results[2];

    const mergedSeasons: Record<string, number> | undefined = imdbRes?.imdbSeasons ?? cached?.imdbSeasons;
    const ratings: MediaRatings = {
      imdbId,
      imdb: imdbRes?.imdb ?? cached?.imdb,
      imdbSeasons: mergedSeasons,
      bangumiId: bgmRes?.id ?? cached?.bangumiId,
      bangumi: bgmRes?.score ?? cached?.bangumi,
      anilistId: aniRes?.id ?? cached?.anilistId,
      anilist: aniRes?.score ?? cached?.anilist
    };
    if (ratings.imdb !== undefined || ratings.bangumi !== undefined || ratings.anilist !== undefined) {
      await this.cache.put(input.cacheKey, ratings);
    }
    return ratings;
  }

  private async fetchSeasonImdb(cacheKey: string, imdbId: string, seasonNumber: number): Promise<MediaRatings | undefined> {
    const existing: MediaRatings | undefined = await this.cache.get(cacheKey);
    const seasonKey: string = String(Math.max(0, Math.trunc(seasonNumber)));
    if (existing?.imdbSeasons !== undefined && existing.imdbSeasons[seasonKey] !== undefined) {
      return existing;
    }
    if (isImdbCircuitOpen()) return existing;
    const seasonScore: number | undefined = await this.limiter.run((): Promise<number | undefined> =>
      fetchImdbSeasonRating(imdbId, seasonNumber));
    if (seasonScore === undefined) return existing;
    let mergedResult: MediaRatings | undefined = undefined;
    const writeOp: Promise<void> = this.cacheWriteTail.then(async (): Promise<void> => {
      const latest: MediaRatings | undefined = await this.cache.get(cacheKey);
      const nextSeasons: Record<string, number> = {};
      if (latest?.imdbSeasons !== undefined) {
        for (const k of Object.keys(latest.imdbSeasons)) {
          nextSeasons[k] = latest.imdbSeasons[k];
        }
      }
      nextSeasons[seasonKey] = seasonScore;
      mergedResult = {
        imdbId: latest?.imdbId ?? imdbId,
        imdb: latest?.imdb,
        imdbSeasons: nextSeasons,
        bangumiId: latest?.bangumiId,
        bangumi: latest?.bangumi,
        anilistId: latest?.anilistId,
        anilist: latest?.anilist
      };
      await this.cache.put(cacheKey, mergedResult);
    });
    this.cacheWriteTail = writeOp.catch((): void => {});
    await writeOp;
    return mergedResult;
  }
}
