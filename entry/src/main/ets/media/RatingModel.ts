/** Pure multi-source rating data model and display builder. No I/O. */

export type RatingSource = 'tmdb' | 'imdb' | 'bangumi' | 'anilist';

export interface RatingEntry {
  readonly source: RatingSource;
  readonly label: string;
  readonly score: number;
  readonly display: string;
  readonly color: string;
}

export interface MediaRatings {
  readonly imdbId?: string;
  readonly imdb?: number;
  readonly imdbSeasons?: Record<string, number>;
  readonly bangumiId?: number;
  readonly bangumi?: number;
  readonly anilistId?: number;
  readonly anilist?: number;
}

const COLOR_TMDB: string = '#F5C518';
const COLOR_IMDB: string = '#F5C518';
const COLOR_BGM: string = '#F09199';
const COLOR_ANILIST: string = '#3DB4F2';

function validTenPoint(score: number | undefined): number | undefined {
  if (score === undefined || !Number.isFinite(score) || score <= 0 || score > 10) return undefined;
  return Math.round(score * 10) / 10;
}

/** Builds ordered rating chips: TMDB -> IMDb -> BGM -> AniList. Uses season scores for TMDB & IMDb when available. */
export function buildRatingEntries(
  tmdbScore: number | undefined,
  seasonTmdbScore: number | undefined,
  ratings: MediaRatings | undefined,
  activeSeason: number | undefined
): Array<RatingEntry> {
  const out: Array<RatingEntry> = [];

  const tmdb: number | undefined = validTenPoint(seasonTmdbScore) ?? validTenPoint(tmdbScore);
  if (tmdb !== undefined) {
    out.push({ source: 'tmdb', label: 'TMDB', score: tmdb, display: tmdb.toFixed(1), color: COLOR_TMDB });
  }

  const seasonKey: string | undefined = activeSeason !== undefined && Number.isInteger(activeSeason) && activeSeason >= 0
    ? String(activeSeason)
    : undefined;
  const imdbSeason: number | undefined = seasonKey !== undefined && ratings?.imdbSeasons !== undefined
    ? validTenPoint(ratings.imdbSeasons[seasonKey])
    : undefined;
  const imdb: number | undefined = imdbSeason ?? validTenPoint(ratings?.imdb);
  if (imdb !== undefined) {
    out.push({ source: 'imdb', label: 'IMDb', score: imdb, display: imdb.toFixed(1), color: COLOR_IMDB });
  }

  const bgm: number | undefined = validTenPoint(ratings?.bangumi);
  if (bgm !== undefined) {
    out.push({ source: 'bangumi', label: 'BGM', score: bgm, display: bgm.toFixed(1), color: COLOR_BGM });
  }

  const rawAni: number | undefined = ratings?.anilist;
  const aniTen: number | undefined = rawAni !== undefined && Number.isFinite(rawAni) && rawAni > 0 && rawAni <= 100
    ? Math.round((rawAni / 10) * 10) / 10
    : undefined;
  if (aniTen !== undefined) {
    out.push({ source: 'anilist', label: 'AniList', score: aniTen, display: aniTen.toFixed(1), color: COLOR_ANILIST });
  }

  return out;
}
