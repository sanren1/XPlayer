import { seriesIdentityKey, titleHints, withoutTitleHints } from './TitleHintModel.ts';
import type { TitleHints } from './TitleHintModel.ts';
/** Pure TMDB logic: title parsing, result picking, URLs, match records. No I/O, nothing here is ever logged. */

import { cacheKey } from '../data/MediaInfoModel.ts';
import type { HomeLayout } from '../data/PreferencesModel.ts';
import { parseAnitomy } from './AnitomyParser.ts';
import type { AnitomyElements } from './AnitomyParser.ts';
import { extractEpisodeKey, locateEpisode, tokenizeTitle } from './LocalSubtitleDiscovery.ts';

export type TmdbKind = 'movie' | 'tv';
export type TmdbDiscoverSortBy = 'popularity.desc' | 'vote_average.desc';
export type PosterSource = 'tmdb' | 'bangumi' | 'anilist';
export type TmdbImageSize = 'w154' | 'w300' | 'w342' | 'w500' | 'w780' | 'w1280';
export type TmdbErrorCategory = 'timeout' | 'dns' | 'tls' | 'http';
export type TmdbTestResult = 'ok' | 'invalid-key' | 'unreachable';

export const DEFAULT_TMDB_API_BASE: string = 'https://api.themoviedb.org';
export const FALLBACK_TMDB_API_BASE: string = 'https://api.tmdb.org';
export const DEFAULT_TMDB_IMAGE_BASE: string = 'https://image.tmdb.org';

export interface ParsedTitle {
  readonly query: string;
  readonly year?: number;
  readonly isEpisode: boolean;
  readonly hints?: TitleHints;
  readonly identityKey?: string;
  readonly qualifiedRoot?: string;
}

export interface PosterMatch {
  readonly id: number;
  readonly kind: TmdbKind;
  readonly source?: PosterSource;
  /** TMDB image path such as `/abc.jpg`, or empty when using `externalPosterUrl`. */
  readonly posterPath: string;
  readonly externalPosterUrl?: string;
  readonly titleChecked?: boolean;
  readonly ambiguous?: boolean;
  readonly ambiguitySeen?: boolean;
  /** Release / first-air year from TMDB, used for release-year sorting on the poster wall. */
  readonly year?: number;
  /** TMDB's own title per `posterLanguage`; lives in the match record only, never in preferences. */
  readonly titles?: Record<string, string>;
}

/** A stored match, or 'none' when the user chose not to match. */
export type StoredMatch = PosterMatch | 'none';

export interface TmdbResult {
  readonly id: number;
  readonly title?: string;
  readonly name?: string;
  readonly original_title?: string;
  readonly original_name?: string;
  readonly poster_path?: string | null;
  readonly release_date?: string;
  readonly first_air_date?: string;
  readonly origin_country?: ReadonlyArray<string>;
  readonly original_language?: string;
  readonly genre_ids?: ReadonlyArray<number>;
}

export interface TmdbAuth {
  readonly apiKey?: string;
  readonly bearer?: string;
}

export const MATCH_LIMIT: number = 2000;
const QUERY_MAX: number = 100;
export const MATCH_THRESHOLD: number = 0.4;
const SIMILARITY_FLOOR: number = 0.25;
const YEAR_BONUS: number = 0.15;
const EXACT_YEAR_BONUS: number = 0.27;
const COUNTRY_WEIGHT: number = 0.25;
const VARIANT_WEIGHT: number = 0.2;
const YEAR_CONFLICT_PENALTY: number = 0.8;
const LANGUAGE_BONUS: number = 0.1;
const ANIMATION_BONUS: number = 0.1;
export const AMBIGUITY_GAP: number = 0.08;
const SUBTITLE_WEIGHT: number = 0.2;
const KIND_BONUS: number = 0.1;
const CANDIDATES: number = 5;
export const MAX_SEARCH_REQUESTS: number = 4;
export const NEGATIVE_TTL_MS: number = 24 * 60 * 60 * 1000;
const MISS_LIMIT: number = 2000;
export const POSTER_CACHE_LIMIT: number = 300 * 1024 * 1024;
const ACCESS_LIMIT: number = 5000;
const TITLE_MAX: number = 200;
const LANGUAGE_TAG: RegExp = /^[a-z]{2}-[A-Z]{2}$/;
const CACHE_FILE: RegExp = /^[A-Za-z0-9_-]+\.(?:jpg|png)$/;
const POSTER_PATH: RegExp = /^\/[A-Za-z0-9_-]+\.(?:jpg|png)$/;
const HTTPS_BASE: RegExp = /^https:\/\/([a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*)(?::(\d{1,5}))?(?:\/.*|\?.*|#.*)?$/i;
const TLS_ERROR_CODES: ReadonlyArray<number> = [2300035, 2300058, 2300059, 2300060, 2300077, 2300083, 2300090, 2300091];
export const CREDIT_BONUS_TAG: RegExp =
  /[\[(]\s*(?:ncop|nced|op|ed|pv|cm|menu|creditless)(?:[\s_-]*\d{1,3}[a-z]?)?\s*[\])]|[\[(]\s*iv[\s_-]*\d{1,3}[a-z]?\s*[\])]|(?:^|[\s._\-[(])(?:ncop|nced|creditless)(?:[\s_-]*\d{1,3}[a-z]?)?(?![a-z0-9])|(?:(?:^|\s)-\s*|_)(?:op|ed|pv|cm|menu)(?:[\s_-]*\d{1,3}[a-z]?)?(?![a-z0-9])|(?:(?:^|\s)-\s*|_)iv[\s_-]*\d{1,3}[a-z]?(?![a-z0-9])|(?:^|[\s._-])(?:op|ed|pv|cm)(?:[\s_-]*\d{1,3}[a-z]?)?(?=\.[a-z0-9]{2,5}$|[\s._-]*\[)|映像特典|特典映像|実写パート|ノンテロップ|予告|番宣/i;
export const SPECIAL_EPISODE_TAG: RegExp =
  /[\[(]\s*(?:ova|oad|special|ncop|nced|op|ed|pv|cm|menu|creditless)(?:[\s_-]*\d{1,3}[a-z]?)?\s*[\])]|[\[(]\s*iv[\s_-]*\d{1,3}[a-z]?\s*[\])]|(?:^|[\s._\-[(])(?:ncop|nced|creditless)(?:[\s_-]*\d{1,3}[a-z]?)?(?![a-z0-9])|(?:(?:^|\s)-\s*|_)(?:ova|oad|op|ed|pv|cm|menu)(?:[\s_-]*\d{1,3}[a-z]?)?(?![a-z0-9])|(?:(?:^|\s)-\s*|_)iv[\s_-]*\d{1,3}[a-z]?(?![a-z0-9])|(?:^|[\s._-])(?:ova|oad|op|ed|pv|cm)(?:[\s_-]*\d{1,3}[a-z]?)?(?=\.[a-z0-9]{2,5}$|[\s._-]*\[)|映像特典|特典映像|実写パート|ノンテロップ|予告|番宣/i;
const SEASON_TAG: RegExp = /(?:^|[^a-z0-9])s\d{1,2}(?![a-z0-9])|(?:^|[^a-z0-9])season\s*\d|第\s*[一二三四五六七八九十\d]{1,3}\s*季/i;
const PART_COUR_TAG: RegExp = /(?<![a-z0-9])(?:part|cour)\s*\d{1,2}(?![a-z0-9])/gi;

const TRAILING_SHORT_SUBTITLE: RegExp = /[:：]\s*([一-鿿a-z])(?![a-z0-9一-鿿])/i;

function filterTitleTokens(raw: string): Array<string> {
  const tokens: Array<string> = tokenizeTitle(`${raw.replace(PART_COUR_TAG, ' ')}.`)
    .filter((t: string): boolean => !/^(?:s\d{1,2}|part\d+|cour\d+|vol\d+|volume\d+)$/.test(t) &&
      t !== 'season' && t !== 'tv' && t !== 'vol' && t !== 'volume');
  if (tokens.length > 0) {
    const subMatch: RegExpExecArray | null = TRAILING_SHORT_SUBTITLE.exec(raw);
    if (subMatch !== null) {
      const sub: string = subMatch[1].toLowerCase();
      if (!tokens.includes(sub)) tokens.push(sub);
    }
  }
  return tokens;
}

/** Only the portion preceding the episode marker identifies the series. */
export function seriesStem(fileName: string): string {
  return parseMediaTitle(fileName, false).query;
}

/** `isFolder` keeps dots in a folder name from being read as an extension. */
export function parseMediaTitle(name: string, isFolder: boolean): ParsedTitle {
  const anitomy: AnitomyElements = parseAnitomy(name, isFolder);
  const dot: number = name.lastIndexOf('.');
  const stem: string = !isFolder && dot > 0 && name.length - dot <= 5 ? name.slice(0, dot) : name;
  const specialIndex: number = isFolder ? -1 : name.search(SPECIAL_EPISODE_TAG);
  const episodeIndex: number | undefined = specialIndex >= 0 ? specialIndex :
    isFolder ? undefined : locateEpisode(`${stem}.`)?.index;
  const isEpisode: boolean = anitomy.episode !== undefined || anitomy.season !== undefined ||
    (!isFolder && anitomy.isSpecial) || episodeIndex !== undefined ||
    (isFolder && extractEpisodeKey(`${stem}.`) !== undefined) || SEASON_TAG.test(stem);
  const year: number | undefined = anitomy.year;
  const hints: TitleHints = titleHints(name, [], isFolder);
  const rawTitle: string = withoutTitleHints(anitomy.title);
  const tokens: Array<string> = filterTitleTokens(rawTitle);
  if (tokens.length > 0) {
    const query: string = tokens.join(' ').slice(0, QUERY_MAX);
    return hints.country === undefined && hints.variant === undefined && hints.languageHint === undefined && hints.isAnime !== true
      ? { query, year, isEpisode } : { query, year, isEpisode, hints };
  }
  const shortTitle: string = rawTitle.replace(/^[. _-]+|[. _-]+$/g, '').toLowerCase();
  const query: string = /^[a-z一-鿿][a-z0-9一-鿿]?$/.test(shortTitle) ? shortTitle : '';
  return { query: query.slice(0, QUERY_MAX), year, isEpisode };
}

function normalized(text: string): string {
  return text.toLowerCase().replace(/[^a-z0-9一-鿿]/g, '');
}

/** Dice coefficient over character bigrams; works for Latin and CJK titles alike. */
function similarity(a: string, b: string): number {
  if (a.length === 0 || b.length === 0) return 0;
  if (a === b) return 1;
  if (a.length < 2 || b.length < 2) return 0;
  const grams: Map<string, number> = new Map<string, number>();
  for (let i: number = 0; i < a.length - 1; i++) grams.set(a.slice(i, i + 2), (grams.get(a.slice(i, i + 2)) ?? 0) + 1);
  let shared: number = 0;
  for (let i: number = 0; i < b.length - 1; i++) {
    const g: string = b.slice(i, i + 2);
    const left: number = grams.get(g) ?? 0;
    if (left > 0) {
      shared++;
      grams.set(g, left - 1);
    }
  }
  return (2 * shared) / (a.length + b.length - 2);
}

export function requiresExactPosterTitle(query: string): boolean {
  return /^[一-鿿]{1,3}$/.test(normalized(query));
}

export interface PickContext {
  readonly year?: number;
  readonly isEpisode?: boolean;
  readonly hints?: TitleHints;
  /** When set, the match records the chosen result's title under this language. */
  readonly language?: string;
}

export interface SearchStep {
  readonly kind: TmdbKind;
  readonly query: string;
  readonly year?: number;
}

function resultTitle(result: TmdbResult, kind: TmdbKind): string | undefined {
  const text: string | undefined = kind === 'movie' ? (result.title ?? result.original_title) : (result.name ?? result.original_name);
  return typeof text === 'string' && text.trim().length > 0 ? text.trim() : undefined;
}

function resultYear(result: TmdbResult, kind: TmdbKind): number | undefined {
  const date: string | undefined = kind === 'movie' ? result.release_date : result.first_air_date;
  const year: number = typeof date === 'string' ? Number(date.slice(0, 4)) : Number.NaN;
  return Number.isInteger(year) && year > 0 ? year : undefined;
}

function scoreAlias(wanted: string, alias: string): number {
  const norm: string = normalized(alias);
  if (norm.length === 0) return 0;
  if (norm === wanted) return 1;
  if (wanted.length >= 4 && norm.startsWith(wanted)) return 0.9;
  const sim: number = similarity(wanted, norm);
  return sim >= 0.7 ? sim : 0;
}

function colonSubtitle(text: string): string {
  const cut: number = text.search(/[:：]/);
  if (cut < 0) return '';
  return normalized(text.slice(cut + 1));
}

function queryTrailingShortSubtitle(query: string): string | undefined {
  const tokens: Array<string> = query.trim().toLowerCase().split(/\s+/);
  if (tokens.length < 2) return undefined;
  const last: string = tokens[tokens.length - 1];
  return /^[一-鿿a-z]$/.test(last) ? last : undefined;
}

/** Title similarity plus small bonuses for a year within 1 and for a kind that fits the file name; 0 when not eligible. */
function scoreCandidate(query: string, result: TmdbResult, kind: TmdbKind, aliases: ReadonlyArray<string>, ctx: PickContext): number {
  const wanted: string = normalized(query);
  if (wanted.length === 0 || typeof result.poster_path !== 'string' || !POSTER_PATH.test(result.poster_path)) return 0;
  const titles: Array<string | undefined> = [result.title, result.name, result.original_title, result.original_name];
  if (requiresExactPosterTitle(query) && !titles.some((t: string | undefined): boolean => normalized(withoutTitleHints(t ?? '')) === wanted)) return 0;
  let similar: number = Math.max(...titles.map((t: string | undefined): number => similarity(wanted, normalized(withoutTitleHints(t ?? '')))));
  for (const alias of aliases) {
    const aliasScore: number = scoreAlias(wanted, alias);
    if (aliasScore > similar) similar = aliasScore;
  }
  if (similar < SIMILARITY_FLOOR) return 0;
  const found: number | undefined = resultYear(result, kind);
  const yearOk: boolean = ctx.year !== undefined && found !== undefined && Math.abs(found - ctx.year) <= 1;
  const kindOk: boolean = ctx.isEpisode !== undefined && (kind === 'tv') === ctx.isEpisode;
  const hints: TitleHints | undefined = ctx.hints;
  const origin: ReadonlyArray<string> = result.origin_country ?? [];
  const country: number = hints?.country === undefined || origin.length === 0 ? 0 :
    origin.includes(hints.country) ? COUNTRY_WEIGHT : -COUNTRY_WEIGHT;
  const language: string | undefined = hints?.languageHint ?? (hints?.isAnime ? 'ja' : undefined);
  const variant: number = hints?.variant === undefined ? 0 :
    titles.some((t: string | undefined): boolean => titleHints(t ?? '', [], true).variant === hints.variant) ||
    aliases.some((t: string): boolean => titleHints(t, [], true).variant === hints.variant) ? VARIANT_WEIGHT : -VARIANT_WEIGHT;
  const wantedSub: string | undefined = queryTrailingShortSubtitle(query);
  let subtitleAdj: number = 0;
  if (wantedSub !== undefined) {
    const candidateSubs: Array<string> = titles
      .map((t: string | undefined): string => t === undefined ? '' : colonSubtitle(t))
      .filter((s: string): boolean => s.length > 0);
    if (candidateSubs.some((s: string): boolean => s === wantedSub || s.endsWith(wantedSub))) {
      subtitleAdj = SUBTITLE_WEIGHT;
    } else if (candidateSubs.length > 0) {
      subtitleAdj = -SUBTITLE_WEIGHT;
    }
  }
  return similar + (yearOk ? (found === ctx.year ? EXACT_YEAR_BONUS : YEAR_BONUS) :
    ctx.year !== undefined && found !== undefined ? -YEAR_CONFLICT_PENALTY : 0) +
    (kindOk ? KIND_BONUS : 0) + country + variant + subtitleAdj +
    (language !== undefined && language === result.original_language ? LANGUAGE_BONUS : 0) +
    (hints?.isAnime && result.genre_ids?.includes(16) ? ANIMATION_BONUS : 0);
}

export interface ScoredPosterMatch {
  readonly match: PosterMatch;
  readonly score: number;
}

export function scoredPosterMatches(query: string, results: ReadonlyArray<TmdbResult>, kind: TmdbKind,
  alternativeTitles: ReadonlyArray<string>, ctx: PickContext): Array<ScoredPosterMatch> {
  const scored: Array<ScoredPosterMatch> = [];
  const limit: number = Math.min(CANDIDATES, results.length);
  for (let i: number = 0; i < limit; i++) {
    const result: TmdbResult = results[i];
    const score: number = scoreCandidate(query, result, kind, i === 0 ? alternativeTitles : [], ctx);
    if (score < MATCH_THRESHOLD || typeof result.poster_path !== 'string') continue;
    const year: number | undefined = resultYear(result, kind);
    const match: PosterMatch = year === undefined
      ? { id: result.id, kind, posterPath: result.poster_path }
      : { id: result.id, kind, posterPath: result.poster_path, year };
    const title: string | undefined = resultTitle(result, kind);
    scored.push({ score, match: title === undefined || ctx.language === undefined ? match : withTitle(match, ctx.language, title) });
  }
  return scored.sort((a: ScoredPosterMatch, b: ScoredPosterMatch): number => b.score - a.score);
}

export function pickResult(query: string, results: ReadonlyArray<TmdbResult>, kind: TmdbKind,
  alternativeTitles: ReadonlyArray<string> = [], ctx: PickContext = {}): PosterMatch | undefined {
  return scoredPosterMatches(query, results, kind, alternativeTitles, ctx)[0]?.match;
}

export function parsedIdentity(parsed: ParsedTitle): string {
  return parsed.identityKey ?? `${parsed.isEpisode ? 'tv' : 'movie'}|${seriesIdentityKey(parsed.query, parsed.year, parsed.hints, parsed.qualifiedRoot)}`;
}

export interface PosterEvidence {
  readonly year?: number;
  readonly numberOfSeasons?: number;
  readonly numberOfEpisodes?: number;
}

const COUNT_MATCH_WEIGHT: number = 0.12;

export async function resolvePosterMatch(entries: ReadonlyArray<ScoredPosterMatch>, ctx: PickContext,
  detail: (match: PosterMatch) => Promise<PosterEvidence | undefined>): Promise<PosterMatch | undefined> {
  const first: ScoredPosterMatch | undefined = entries[0];
  if (first === undefined) return undefined;
  if (entries.length < 2 || first.score - entries[1].score >= AMBIGUITY_GAP) return first.match;
  const comparisons: Array<ScoredPosterMatch> = await Promise.all(entries.slice(0, 3).map(
    async (entry: ScoredPosterMatch): Promise<ScoredPosterMatch> => {
      const info: PosterEvidence | undefined = await detail(entry.match);
      let score: number = entry.score;
      const localEpisodes: number | undefined = ctx.hints?.localEpisodes;
      const localSeasons: number | undefined = ctx.hints?.localSeasons;
      if (info !== undefined) {
        if (ctx.year !== undefined && ctx.year === info.year) score += COUNT_MATCH_WEIGHT;
        if (localEpisodes !== undefined && info.numberOfEpisodes !== undefined) {
          if (localEpisodes === info.numberOfEpisodes) score += COUNT_MATCH_WEIGHT;
          if (localEpisodes > info.numberOfEpisodes + 2) score -= 2 * COUNT_MATCH_WEIGHT;
        }
        if (localSeasons !== undefined && info.numberOfSeasons !== undefined) {
          if (localSeasons === info.numberOfSeasons) score += COUNT_MATCH_WEIGHT;
          if (localSeasons > info.numberOfSeasons) score -= COUNT_MATCH_WEIGHT;
        }
      }
      return { match: entry.match, score };
    }));
  comparisons.sort((a: ScoredPosterMatch, b: ScoredPosterMatch): number => b.score - a.score);
  const match: PosterMatch = comparisons[0].match;
  return comparisons[0].score - comparisons[1].score < AMBIGUITY_GAP ? { ...match, ambiguous: true } : match;
}

/** A search result the user can pick in the rematch dialog. */
export interface TmdbCandidate {
  readonly id: number;
  readonly kind: TmdbKind;
  readonly title: string;
  readonly year?: number;
  readonly posterPath: string;
}

export const MAX_CANDIDATES: number = 8;

/** Results of every searched kind merged, scored like pickResult, best first; duplicates and results without a poster are dropped. */
export function rankCandidates(query: string, batches: ReadonlyArray<{ kind: TmdbKind; results: ReadonlyArray<TmdbResult> }>,
  ctx: PickContext): Array<TmdbCandidate> {
  const scored: Array<{ score: number; candidate: TmdbCandidate }> = [];
  const seen: Set<string> = new Set<string>();
  const allowFallback: boolean = normalized(query).length >= 3 && !requiresExactPosterTitle(query);
  for (const batch of batches) {
    for (let rank: number = 0; rank < batch.results.length; rank++) {
      const result: TmdbResult = batch.results[rank];
      const id: string = `${batch.kind}|${result.id}`;
      if (seen.has(id)) continue;
      const title: string | undefined = resultTitle(result, batch.kind);
      if (title === undefined || typeof result.poster_path !== 'string' || !POSTER_PATH.test(result.poster_path)) continue;
      let score: number = scoreCandidate(query, result, batch.kind, [], ctx);
      if (score <= 0 && allowFallback) {
        score = 0.1 / (rank + 1);
      }
      if (score <= 0) continue;
      seen.add(id);
      scored.push({ score, candidate: { id: result.id, kind: batch.kind, title, year: resultYear(result, batch.kind), posterPath: result.poster_path } });
    }
  }
  scored.sort((a: { score: number }, b: { score: number }): number => b.score - a.score); // stable: ties keep TMDB order
  return scored.slice(0, MAX_CANDIDATES).map((s: { candidate: TmdbCandidate }): TmdbCandidate => s.candidate);
}

/** Text after `:`, ` - ` or `之` is a subtitle; a head under two characters is not worth searching. */
export function stripSubtitle(query: string): string {
  const cut: number = query.search(/[:：–—]| - |(?<=[一-鿿]{2})之/);
  const head: string = cut > 0 ? query.slice(0, cut).trim() : query;
  return head.length >= 2 ? head : query;
}

/** `中文名 english name` becomes the Chinese part and the Latin part; empty unless both exist. */
export function splitBilingual(query: string): Array<string> {
  const tokens: Array<string> = query.split(' ').filter((t: string): boolean => t.length > 0);
  const trailingSingleLatin: boolean = tokens.length >= 2 && /^[a-z]$/i.test(tokens[tokens.length - 1]) &&
    /[一-鿿]/.test(tokens[tokens.length - 2]);
  const cjkTokens: Array<string> = tokens.filter((t: string, idx: number): boolean =>
    /[一-鿿]/.test(t) || (trailingSingleLatin && idx === tokens.length - 1));
  const latinTokens: Array<string> = tokens.filter((t: string, idx: number): boolean =>
    !/[一-鿿]/.test(t) && !(trailingSingleLatin && idx === tokens.length - 1));
  const cjk: string = cjkTokens.join(' ');
  const latin: string = latinTokens.join(' ');
  return cjk.length > 0 && latin.length > 0 ? [cjk, latin] : [];
}

const RELEASE_PREFIX: RegExp = /^(?:(?:gekijouban|movie)\s+|(?:剧场版|劇場版)\s*)/i;

/** Strips leading Japanese/Chinese theatrical release prefixes like `gekijouban `, `movie `, `剧场版 `. */
export function stripReleasePrefix(query: string): string {
  const stripped: string = query.replace(RELEASE_PREFIX, '').trim();
  return stripped.length >= 2 ? stripped : query;
}

/** At most MAX_SEARCH_REQUESTS requests per work: with year, without year, split names, without subtitle or release prefix; each for every candidate kind. */
export function searchSequence(parsed: ParsedTitle): Array<SearchStep> {
  const query: string = parsed.query;
  if (query.length === 0) return [];
  const variants: Array<SearchStep> = [{ kind: 'tv', query, year: parsed.year }];
  if (parsed.year !== undefined) variants.push({ kind: 'tv', query, year: undefined });
  splitBilingual(query).forEach((part: string): void => { variants.push({ kind: 'tv', query: part, year: undefined }); });
  const stripped: string = stripSubtitle(query);
  if (stripped !== query) variants.push({ kind: 'tv', query: stripped, year: undefined });
  const withoutPrefix: string = stripReleasePrefix(query);
  if (withoutPrefix !== query) variants.push({ kind: 'tv', query: withoutPrefix, year: undefined });
  const kinds: Array<TmdbKind> = parsed.isEpisode ? ['tv'] : ['movie', 'tv'];
  const steps: Array<SearchStep> = [];
  const seen: Set<string> = new Set<string>();
  for (const variant of variants) {
    const id: string = `${variant.query}|${variant.year ?? ''}`;
    if (seen.has(id)) continue;
    seen.add(id);
    for (const kind of kinds) steps.push({ kind, query: variant.query, year: variant.year });
  }
  return steps.slice(0, MAX_SEARCH_REQUESTS);
}

/** v3 keys are 32 hex characters (query parameter); anything else token-shaped is a v4 bearer token. */
export function authOf(key: string): TmdbAuth | undefined {
  const text: string = key.trim();
  if (/^[0-9a-f]{32}$/i.test(text)) return { apiKey: text };
  return /^[A-Za-z0-9._-]{20,}$/.test(text) ? { bearer: text } : undefined;
}

/** Normalizes an HTTPS origin (stripping path, query, and hash); rejects plaintext or malformed inputs. */
export function normalizeHttpsBase(raw: string): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed: string = raw.trim();
  const match: RegExpMatchArray | null = trimmed.match(HTTPS_BASE);
  if (match === null) return undefined;
  const host: string = match[1].toLowerCase();
  const portText: string | undefined = match[2];
  if (portText !== undefined) {
    const port: number = Number(portText);
    if (!Number.isInteger(port) || port < 1 || port > 65535 || String(port) !== portText) return undefined;
    return `https://${host}:${port}`;
  }
  return `https://${host}`;
}

function resolveBase(base: string | undefined, fallback: string): string {
  return base !== undefined ? (normalizeHttpsBase(base) ?? fallback) : fallback;
}

export function configurationUrl(apiBase: string, apiKey: string | undefined): string {
  const base: string = resolveBase(apiBase, DEFAULT_TMDB_API_BASE);
  return apiKey !== undefined ? `${base}/3/configuration?api_key=${encodeURIComponent(apiKey)}` : `${base}/3/configuration`;
}

/** Sends only query, year, language and (v3) the key. */
export function searchUrl(kind: TmdbKind, query: string, year: number | undefined, language: string,
  apiKey: string | undefined, apiBase?: string): string {
  const base: string = resolveBase(apiBase, DEFAULT_TMDB_API_BASE);
  let url: string = `${base}/3/search/${kind}?query=${encodeURIComponent(query)}`;
  if (year !== undefined) url += `&${kind === 'tv' ? 'first_air_date_year' : 'year'}=${year}`;
  url += `&language=${encodeURIComponent(language)}`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  return url;
}

export function imageUrl(posterPath: string, imageBase?: string, size: TmdbImageSize = 'w500'): string | undefined {
  if (!POSTER_PATH.test(posterPath)) return undefined;
  const base: string = resolveBase(imageBase, DEFAULT_TMDB_IMAGE_BASE);
  const resolvedSize: TmdbImageSize = size === 'w154' || size === 'w300' || size === 'w342' || size === 'w500' || size === 'w780' || size === 'w1280' ? size : 'w500';
  return `${base}/t/p/${resolvedSize}${posterPath}`;
}

export function classifyTmdbFailure(status: number, errorCode?: number, errorMessage?: string): TmdbErrorCategory {
  if (status > 0) return 'http';
  if (errorCode === 2300028) return 'timeout';
  if (errorCode === 2300005 || errorCode === 2300006) return 'dns';
  if (errorCode !== undefined && TLS_ERROR_CODES.indexOf(errorCode) >= 0) return 'tls';
  if (typeof errorMessage === 'string') {
    if (/timeout|timed\s*out/i.test(errorMessage)) return 'timeout';
    if (/dns|resolve/i.test(errorMessage)) return 'dns';
    if (/ssl|tls|cert|certificate|handshake/i.test(errorMessage)) return 'tls';
  }
  return 'http';
}

export function posterFileName(posterPath: string): string {
  return posterPath.slice(1);
}

const EXTERNAL_POSTER_URL_RE: RegExp = /^https:\/\/(lain\.bgm\.tv|s4\.anilist\.co|mikanime\.tv|mikanani\.me)\/[^\s\u0000-\u001f]+$/i;

/** Allows only HTTPS poster URLs from whitelisted fallback image hosts. */
export function sanitizeExternalPosterUrl(raw: string | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed: string = raw.trim();
  if (trimmed.length === 0 || trimmed.length > 512) return undefined;
  return EXTERNAL_POSTER_URL_RE.test(trimmed) ? trimmed : undefined;
}

/** Deterministic cache filename (matching CACHE_FILE) for non-TMDB fallback posters. */
export function externalPosterFileName(source: 'bangumi' | 'anilist', id: number, url: string): string {
  const prefix: string = source === 'bangumi' ? 'bgm' : 'ani';
  const ext: string = /\.png(?:[?#]|$)/i.test(url) ? 'png' : 'jpg';
  return `${prefix}_${Math.max(0, Math.trunc(id))}.${ext}`;
}

export function matchSource(match: PosterMatch | undefined): PosterSource {
  return match?.source ?? 'tmdb';
}

/** Builds TMDB v3 `/3/find/{imdbId}` URL carrying only external_source, language, and optional api_key. */
export function findByImdbUrl(imdbId: string, language: string, apiKey: string | undefined, apiBase?: string): string {
  const base: string = resolveBase(apiBase, DEFAULT_TMDB_API_BASE);
  let url: string = `${base}/3/find/${encodeURIComponent(imdbId)}?external_source=imdb_id&language=${encodeURIComponent(language)}`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  return url;
}

/** Hash key for a folder or file entry; same scheme as folderKey, separate namespace. */
export function matchKey(sourceKind: 'local' | 'server', rootId: string, entryPath: string): string {
  return cacheKey(`poster|${sourceKind}|${rootId}|${entryPath}`, 0, 0);
}

export function encodeMatches(matches: ReadonlyMap<string, StoredMatch>): string {
  return JSON.stringify(Array.from(matches.entries()).slice(-MATCH_LIMIT));
}

function decodeTitles(raw: Object | undefined): Record<string, string> | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
  const titles: Record<string, string> = {};
  let count: number = 0;
  for (const lang of Object.keys(raw)) {
    const text: Object = (raw as Record<string, Object>)[lang];
    if (!LANGUAGE_TAG.test(lang) || typeof text !== 'string' || text.trim().length === 0 || text.length > TITLE_MAX || count >= 4) continue;
    titles[lang] = text.trim();
    count++;
  }
  return count > 0 ? titles : undefined;
}

/** TMDB's title for `language`, when this record has one. */
export function matchTitle(match: StoredMatch | undefined, language: string): string | undefined {
  return match === undefined || match === 'none' ? undefined : match.titles?.[language];
}

/** True for a match that lacks a title in `language`: old records, or a language switched to later. */
export function needsTitle(match: StoredMatch | undefined, language: string): boolean {
  return match !== undefined && match !== 'none' && matchTitle(match, language) === undefined;
}

/** A copy of `match` with a title for `language`; empty text leaves the record as it was. */
export function withTitle(match: PosterMatch, language: string, title: string): PosterMatch {
  const text: string = title.trim();
  if (text.length === 0 || text.length > TITLE_MAX) return match;
  const titles: Record<string, string> = { ...(match.titles ?? {}) };
  titles[language] = text;
  return { ...match, titles };
}

/** A copy of `match` with its TMDB release / first-air year attached. */
export function withYear(match: PosterMatch, year: number | undefined): PosterMatch {
  if (year === undefined || !Number.isInteger(year) || year < 1880 || year > 2200 || match.year === year) return match;
  return { ...match, year };
}

/** Invalid input yields an empty map, never an exception; oversized input keeps the newest entries. */
export function decodeMatches(raw: string): Map<string, StoredMatch> {
  const out: Map<string, StoredMatch> = new Map<string, StoredMatch>();
  try {
    const rows: Array<Array<Object>> = JSON.parse(raw) as Array<Array<Object>>;
    for (const row of rows) {
      const key: Object = row[0];
      const value: Object = row[1];
      if (typeof key !== 'string' || key.length === 0 || key.length > 32) continue;
      if (value === 'none') {
        out.set(key, 'none');
        continue;
      }
      const m: PosterMatch = value as PosterMatch;
      if (typeof m === 'object' && m !== null && Number.isInteger(m.id) && m.id > 0 && (m.kind === 'movie' || m.kind === 'tv')) {
        const src: PosterSource = m.source === 'bangumi' || m.source === 'anilist' ? m.source : 'tmdb';
        const titles: Record<string, string> | undefined = decodeTitles(m.titles);
        const year: number | undefined = typeof m.year === 'number' && Number.isInteger(m.year) && m.year >= 1880 && m.year <= 2200
          ? m.year : undefined;
        if (src === 'tmdb') {
          if (typeof m.posterPath === 'string' && POSTER_PATH.test(m.posterPath)) {
            const base: PosterMatch = m.titleChecked === true ?
              { id: m.id, kind: m.kind, posterPath: m.posterPath, titleChecked: true } : { id: m.id, kind: m.kind, posterPath: m.posterPath };
            const withY: PosterMatch = year === undefined ? base : { ...base, year };
            const match: PosterMatch = titles === undefined ? withY : { ...withY, titles };
            out.set(key, m.ambiguous !== true ? match : m.ambiguitySeen === true ?
              { ...match, ambiguous: true, ambiguitySeen: true } : { ...match, ambiguous: true });
          }
        } else {
          const extUrl: string | undefined = sanitizeExternalPosterUrl(m.externalPosterUrl);
          if (extUrl !== undefined) {
            const base: PosterMatch = m.titleChecked === true
              ? { id: m.id, kind: m.kind, source: src, posterPath: '', externalPosterUrl: extUrl, titleChecked: true }
              : { id: m.id, kind: m.kind, source: src, posterPath: '', externalPosterUrl: extUrl };
            const withY: PosterMatch = year === undefined ? base : { ...base, year };
            const match: PosterMatch = titles === undefined ? withY : { ...withY, titles };
            out.set(key, match);
          }
        }
      }
    }
  } catch (_) {
    return new Map<string, StoredMatch>();
  }
  return new Map<string, StoredMatch>(Array.from(out.entries()).slice(-MATCH_LIMIT));
}

/** Runs at most `max` tasks at once; a failing task still frees its slot. */
export class AsyncLimiter {
  private active: number = 0;
  private readonly waiting: Array<() => void> = [];
  private readonly max: number;

  constructor(max: number) {
    this.max = max;
  }

  async run<T>(task: () => Promise<T>): Promise<T> {
    if (this.active >= this.max) {
      await new Promise<void>((resolve: () => void): void => { this.waiting.push(resolve); });
    }
    this.active++;
    try {
      return await task();
    } finally {
      this.active--;
      const next: (() => void) | undefined = this.waiting.shift();
      if (next !== undefined) next();
    }
  }
}

/** The poster layout is offered only when the feature is on and a key is stored. */
export function posterLayoutAvailable(enabled: boolean, hasKey: boolean): boolean {
  return enabled && hasKey;
}

/** What to draw: an unavailable poster layout shows as compact; the stored preference is left alone. */
export function shownLayout(layout: HomeLayout, available: boolean): HomeLayout {
  return layout === 'poster' && !available ? 'compact' : layout;
}

/** `第 N 集` badge for an episode file name, undefined when no episode number is recognised. */
export function episodeLabel(name: string): string | undefined {
  const episode: number | undefined = extractEpisodeKey(name)?.episode;
  return episode === undefined ? undefined : `第 ${episode} 集`;
}

/** A fresh miss is not retried; a timestamp from the future is not trusted. */
export function isMissFresh(atMs: number, nowMs: number): boolean {
  return Number.isFinite(atMs) && atMs <= nowMs && nowMs - atMs < NEGATIVE_TTL_MS;
}

export function encodeMisses(misses: ReadonlyMap<string, number>): string {
  return JSON.stringify(Array.from(misses.entries()).slice(-MISS_LIMIT));
}

/** Expired or malformed rows are dropped; invalid input yields an empty map. */
export function decodeMisses(raw: string, nowMs: number): Map<string, number> {
  const out: Map<string, number> = new Map<string, number>();
  try {
    for (const row of JSON.parse(raw) as Array<Array<Object>>) {
      const key: Object = row[0];
      const at: Object = row[1];
      if (typeof key === 'string' && key.length > 0 && key.length <= 32 && typeof at === 'number' && isMissFresh(at, nowMs)) out.set(key, at);
    }
  } catch (_) {
    return new Map<string, number>();
  }
  return new Map<string, number>(Array.from(out.entries()).slice(-MISS_LIMIT));
}

export interface CachedImage {
  readonly name: string;
  readonly size: number;
  readonly accessMs: number;
}

/** Names to delete, least recently used first, until the rest fits `limit` bytes. */
export function planEviction(files: ReadonlyArray<CachedImage>, limit: number): Array<string> {
  let total: number = files.reduce((sum: number, f: CachedImage): number => sum + f.size, 0);
  const order: Array<CachedImage> = files.slice().sort((a: CachedImage, b: CachedImage): number =>
    a.accessMs !== b.accessMs ? a.accessMs - b.accessMs : (a.name < b.name ? -1 : 1));
  const doomed: Array<string> = [];
  for (const f of order) {
    if (total <= limit) break;
    doomed.push(f.name);
    total -= f.size;
  }
  return doomed;
}

export function encodeAccess(times: ReadonlyMap<string, number>): string {
  return JSON.stringify(Array.from(times.entries()).slice(-ACCESS_LIMIT));
}

/** Only plain image file names with finite times survive; invalid input yields an empty map. */
export function decodeAccess(raw: string): Map<string, number> {
  const out: Map<string, number> = new Map<string, number>();
  try {
    for (const row of JSON.parse(raw) as Array<Array<Object>>) {
      const name: Object = row[0];
      const at: Object = row[1];
      if (typeof name === 'string' && CACHE_FILE.test(name) && typeof at === 'number' && Number.isFinite(at)) out.set(name, at);
    }
  } catch (_) {
    return new Map<string, number>();
  }
  return out;
}

export function isCacheImage(name: string): boolean {
  return CACHE_FILE.test(name);
}

/** `126 MB`; below one megabyte `<1 MB`. */
export function formatCacheSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 MB';
  return bytes < 1024 * 1024 ? '<1 MB' : `${Math.round(bytes / (1024 * 1024))} MB`;
}

export interface DiscoveryGenreOption {
  readonly id: number;
  readonly label: string;
}

export const TMDB_MOVIE_GENRE_OPTIONS: ReadonlyArray<DiscoveryGenreOption> = [
  { id: 28, label: '动作' },
  { id: 878, label: '科幻' },
  { id: 18, label: '剧情' },
  { id: 35, label: '喜剧' },
  { id: 9648, label: '悬疑' },
  { id: 53, label: '惊悚' },
  { id: 80, label: '犯罪' },
  { id: 16, label: '动画' },
  { id: 12, label: '冒险' },
  { id: 14, label: '奇幻' },
  { id: 10749, label: '爱情' },
  { id: 99, label: '纪录' },
  { id: 10752, label: '战争' },
  { id: 27, label: '恐怖' }
];

export const TMDB_TV_GENRE_OPTIONS: ReadonlyArray<DiscoveryGenreOption> = [
  { id: 18, label: '剧情' },
  { id: 35, label: '喜剧' },
  { id: 10765, label: '科幻奇幻' },
  { id: 80, label: '犯罪' },
  { id: 9648, label: '悬疑' },
  { id: 10759, label: '动作冒险' },
  { id: 16, label: '动画' },
  { id: 99, label: '纪录' },
  { id: 10751, label: '家庭' },
  { id: 10764, label: '真人秀' }
];

export interface TmdbDiscoveryItem {
  readonly kind: TmdbKind;
  readonly id: number;
  readonly title: string;
  readonly originalTitle: string;
  readonly year?: number;
  readonly posterPath?: string;
  readonly rating?: number;
  readonly overview?: string;
  readonly releaseDate?: string;
  readonly genreIds?: ReadonlyArray<number>;
}

interface RawTmdbDiscoveryEntry {
  readonly id?: number;
  readonly title?: string;
  readonly name?: string;
  readonly original_title?: string;
  readonly original_name?: string;
  readonly poster_path?: string | null;
  readonly release_date?: string;
  readonly first_air_date?: string;
  readonly vote_average?: number;
  readonly overview?: string;
  readonly genre_ids?: ReadonlyArray<number>;
}

/** Parses TMDB discovery / search list responses (`{ results: [...] }`) into normalized items. */
export function parseTmdbDiscoveryList(kind: TmdbKind, rawJson: string): Array<TmdbDiscoveryItem> {
  let results: Array<Object> | undefined = undefined;
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return [];
    const rawResults: Object | undefined = (parsed as Record<string, Object>)['results'];
    if (!Array.isArray(rawResults)) return [];
    results = rawResults as Array<Object>;
  } catch (_) {
    return [];
  }
  const out: Array<TmdbDiscoveryItem> = [];
  const seen: Set<number> = new Set<number>();
  for (let i: number = 0; i < results.length; i++) {
    const row: Object = results[i];
    if (row === null || typeof row !== 'object' || Array.isArray(row)) continue;
    const entry: RawTmdbDiscoveryEntry = row as RawTmdbDiscoveryEntry;
    const id: number = typeof entry.id === 'number' && Number.isInteger(entry.id) && entry.id > 0 ? entry.id : 0;
    if (id <= 0 || seen.has(id)) continue;
    const primaryTitle: string | undefined = kind === 'movie' ? entry.title : entry.name;
    const origRaw: string | undefined = kind === 'movie' ? entry.original_title : entry.original_name;
    const titleText: string = typeof primaryTitle === 'string' && primaryTitle.trim().length > 0
      ? primaryTitle.trim()
      : (typeof origRaw === 'string' ? origRaw.trim() : '');
    if (titleText.length === 0) continue;
    const originalTitle: string = typeof origRaw === 'string' && origRaw.trim().length > 0
      ? origRaw.trim()
      : titleText;
    const dateRaw: string | undefined = kind === 'movie' ? entry.release_date : entry.first_air_date;
    const releaseDate: string | undefined = typeof dateRaw === 'string' && dateRaw.trim().length > 0
      ? dateRaw.trim()
      : undefined;
    let year: number | undefined = undefined;
    if (releaseDate !== undefined && /^\d{4}/.test(releaseDate)) {
      const parsedYear: number = Number(releaseDate.slice(0, 4));
      if (Number.isInteger(parsedYear) && parsedYear >= 1880 && parsedYear <= 2200) {
        year = parsedYear;
      }
    }
    const posterPath: string | undefined = typeof entry.poster_path === 'string' && POSTER_PATH.test(entry.poster_path)
      ? entry.poster_path
      : undefined;
    const rawVote: number | undefined = entry.vote_average;
    const rating: number | undefined = typeof rawVote === 'number' && Number.isFinite(rawVote) && rawVote > 0 && rawVote <= 10
      ? Math.round(rawVote * 10) / 10
      : undefined;
    const overview: string | undefined = typeof entry.overview === 'string' && entry.overview.trim().length > 0
      ? entry.overview.trim()
      : undefined;
    let genreIds: Array<number> | undefined = undefined;
    if (Array.isArray(entry.genre_ids)) {
      const collected: Array<number> = [];
      const seenGenres: Set<number> = new Set<number>();
      for (let g: number = 0; g < entry.genre_ids.length; g++) {
        const gid: number = entry.genre_ids[g];
        if (typeof gid === 'number' && Number.isInteger(gid) && gid > 0 && !seenGenres.has(gid)) {
          seenGenres.add(gid);
          collected.push(gid);
        }
      }
      if (collected.length > 0) {
        genreIds = collected;
      }
    }
    seen.add(id);
    out.push({
      kind,
      id,
      title: titleText,
      originalTitle,
      year,
      posterPath,
      rating,
      overview,
      releaseDate,
      genreIds
    });
  }
  return out;
}

/** Builds TMDB v3 `/3/trending/{kind}/week` URL. */
export function discoveryTrendingUrl(kind: TmdbKind, language: string, apiKey: string | undefined, apiBase?: string, page: number = 1): string {
  const base: string = resolveBase(apiBase, DEFAULT_TMDB_API_BASE);
  const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
  let url: string = `${base}/3/trending/${kind}/week?language=${encodeURIComponent(language)}`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  if (safePage > 1) url += `&page=${safePage}`;
  return url;
}

/** Builds TMDB v3 `/3/tv/on_the_air` URL. */
export function discoveryOnTheAirUrl(language: string, apiKey: string | undefined, apiBase?: string, page: number = 1): string {
  const base: string = resolveBase(apiBase, DEFAULT_TMDB_API_BASE);
  const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
  let url: string = `${base}/3/tv/on_the_air?language=${encodeURIComponent(language)}`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  if (safePage > 1) url += `&page=${safePage}`;
  return url;
}

/** Builds TMDB v3 `/3/movie/now_playing` URL. */
export function discoveryNowPlayingUrl(language: string, apiKey: string | undefined, apiBase?: string, page: number = 1): string {
  const base: string = resolveBase(apiBase, DEFAULT_TMDB_API_BASE);
  const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
  let url: string = `${base}/3/movie/now_playing?language=${encodeURIComponent(language)}`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  if (safePage > 1) url += `&page=${safePage}`;
  return url;
}

/** Builds TMDB v3 `/3/discover/{kind}` URL sorted by popularity (vote_count.gte=50) or rating (vote_count.gte=200). */
export function discoveryDiscoverUrl(
  kind: TmdbKind,
  language: string,
  apiKey: string | undefined,
  apiBase?: string,
  page: number = 1,
  genreId?: number,
  sortBy: TmdbDiscoverSortBy = 'popularity.desc'
): string {
  const base: string = resolveBase(apiBase, DEFAULT_TMDB_API_BASE);
  const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
  const resolvedSort: TmdbDiscoverSortBy = sortBy === 'vote_average.desc' ? 'vote_average.desc' : 'popularity.desc';
  const minVotes: number = resolvedSort === 'vote_average.desc' ? 200 : 50;
  let url: string = `${base}/3/discover/${kind}?sort_by=${resolvedSort}&vote_count.gte=${minVotes}&page=${safePage}&language=${encodeURIComponent(language)}`;
  if (genreId !== undefined && Number.isInteger(genreId) && genreId > 0) {
    url += `&with_genres=${genreId}`;
  }
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  return url;
}

/** Builds TMDB v3 `/3/{kind}/top_rated?page={page}` URL. */
export function discoveryTopRatedUrl(
  kind: TmdbKind,
  language: string,
  apiKey: string | undefined,
  apiBase?: string,
  page: number = 1
): string {
  const base: string = resolveBase(apiBase, DEFAULT_TMDB_API_BASE);
  const safePage: number = Number.isInteger(page) && page >= 1 ? page : 1;
  let url: string = `${base}/3/${kind}/top_rated?page=${safePage}&language=${encodeURIComponent(language)}`;
  if (apiKey !== undefined) url += `&api_key=${encodeURIComponent(apiKey)}`;
  return url;
}
