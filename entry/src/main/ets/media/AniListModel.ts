/** Pure AniList GraphQL request building and conservative anime matching. No I/O. */

import { normalizeMediaTitle } from './BangumiModel.ts';
import { sanitizeExternalPosterUrl } from './TmdbModel.ts';

export const ANILIST_GRAPHQL_URL: string = 'https://graphql.anilist.co';

const ANILIST_QUERY: string =
  'query ($search: String) { Page(perPage: 10) { media(search: $search, type: ANIME, sort: SEARCH_MATCH) { ' +
  'id title { romaji english native } synonyms startDate { year } averageScore coverImage { extraLarge large } } } }';

export interface AniListMatchResult {
  readonly id: number;
  readonly title: string;
  readonly aliases: ReadonlyArray<string>;
  readonly year?: number;
  readonly score?: number;
  readonly posterUrl?: string;
}

interface RawAniListMedia {
  readonly id?: number;
  readonly title?: { readonly romaji?: string; readonly english?: string; readonly native?: string };
  readonly synonyms?: ReadonlyArray<string>;
  readonly startDate?: { readonly year?: number };
  readonly averageScore?: number;
  readonly coverImage?: { readonly extraLarge?: string; readonly large?: string };
}

export function buildAniListSearchBody(keyword: string): string {
  return JSON.stringify({
    query: ANILIST_QUERY,
    variables: { search: keyword.trim() }
  });
}

function collectNames(media: RawAniListMedia): Array<string> {
  const raw: Array<string | undefined> = [
    media.title?.english,
    media.title?.romaji,
    media.title?.native
  ];
  if (Array.isArray(media.synonyms)) {
    for (const s of media.synonyms) raw.push(s);
  }
  const seen: Set<string> = new Set<string>();
  const out: Array<string> = [];
  for (const name of raw) {
    if (typeof name !== 'string') continue;
    const trimmed: string = name.trim();
    if (trimmed.length === 0) continue;
    const key: string = trimmed.toLowerCase();
    if (!seen.has(key)) {
      seen.add(key);
      out.push(trimmed);
    }
  }
  return out;
}

function parseMediaList(rawJson: string): Array<RawAniListMedia> {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return [];
    const data: Object | undefined = (parsed as Record<string, Object>)['data'];
    if (data === null || typeof data !== 'object' || Array.isArray(data)) return [];
    const page: Object | undefined = (data as Record<string, Object>)['Page'];
    if (page === null || typeof page !== 'object' || Array.isArray(page)) return [];
    const list: Object | undefined = (page as Record<string, Object>)['media'];
    if (!Array.isArray(list)) return [];
    const out: Array<RawAniListMedia> = [];
    for (const item of list as Array<Object>) {
      if (item !== null && typeof item === 'object' && !Array.isArray(item)) {
        out.push(item as RawAniListMedia);
      }
    }
    return out;
  } catch (_) {
    return [];
  }
}

function toResult(media: RawAniListMedia, names: Array<string>): AniListMatchResult | undefined {
  const id: number = typeof media.id === 'number' && Number.isInteger(media.id) && media.id > 0 ? media.id : 0;
  if (id <= 0 || names.length === 0) return undefined;
  const rawYear: number | undefined = media.startDate?.year;
  const year: number | undefined = typeof rawYear === 'number' && Number.isInteger(rawYear) && rawYear >= 1900 && rawYear <= 2100
    ? rawYear
    : undefined;
  const rawScore: number | undefined = media.averageScore;
  const score: number | undefined = typeof rawScore === 'number' && Number.isFinite(rawScore) && rawScore > 0 && rawScore <= 100
    ? rawScore
    : undefined;
  const posterUrl: string | undefined = sanitizeExternalPosterUrl(media.coverImage?.extraLarge)
    ?? sanitizeExternalPosterUrl(media.coverImage?.large);
  return { id, title: names[0], aliases: names, year, score, posterUrl };
}

/** Matches AniList media conservatively against candidate titles and optional year (diff <= 1). */
export function pickAniListMatch(
  rawJson: string,
  titles: ReadonlyArray<string>,
  year?: number,
  strict: boolean = false
): AniListMatchResult | undefined {
  const wanted: Set<string> = new Set<string>();
  for (const t of titles) {
    const norm: string = normalizeMediaTitle(t);
    if (norm.length > 0) wanted.add(norm);
  }
  if (wanted.size === 0) return undefined;

  const exact: Array<AniListMatchResult> = [];
  for (const media of parseMediaList(rawJson)) {
    const names: Array<string> = collectNames(media);
    const res: AniListMatchResult | undefined = toResult(media, names);
    if (res === undefined) continue;
    if (year !== undefined) {
      if (res.year === undefined || Math.abs(res.year - year) > 1) continue;
    }
    let matched: boolean = false;
    for (const name of names) {
      const norm: string = normalizeMediaTitle(name);
      if (norm.length > 0 && wanted.has(norm)) {
        matched = true;
        break;
      }
    }
    if (matched) exact.push(res);
  }

  if (exact.length === 1) return exact[0];
  if (exact.length > 1) {
    if (year !== undefined) {
      const sameYear: Array<AniListMatchResult> = exact.filter((m: AniListMatchResult): boolean => m.year === year);
      if (sameYear.length === 1) return sameYear[0];
    }
    return strict ? undefined : exact[0];
  }
  return undefined;
}
