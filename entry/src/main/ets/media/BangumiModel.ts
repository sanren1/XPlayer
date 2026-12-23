/** Pure Bangumi search response parsing, title normalization, and conservative matching. No I/O. */

import { sanitizeExternalPosterUrl } from './TmdbModel.ts';

const SPINOFF_MARKER_RE: RegExp = /外[传傳]|ソード・オラトリア|sword\s+oratoria|\bova\b|\boad\b|剧场版|劇場版|总集篇|総集編/i;
const TRAILING_SEASON_RE: RegExp = /(?:\s*(?:第\s*[一二三四五六七八九十\d]{1,2}\s*[季期部]|[ⅡⅢⅣⅤⅥ])|(?:\s+|(?<![a-z0-9]))(?:season\s*\d{1,2}|s\d{1,2}|part\.?\s*\d{1,2}|cour\s*\d{1,2})|\s+(?:II|III|IV|V))+\s*$/i;
const PUNCT_SPACE_RE: RegExp = /[\s\u3000\-_.:：·•・,，!！?？'"“”‘’()（）\[\]【】~～/\\]+/g;

export const BANGUMI_API_ORIGINS: ReadonlyArray<string> = [
  'https://api.bgm.tv',
  'https://api.bangumi.lol',
  'https://api.bgm.lat'
];

export const BANGUMI_IMAGE_ORIGINS: ReadonlyArray<string> = [
  'https://lain.bgm.tv',
  'https://lain.bangumi.lol',
  'https://lain.bgm.lat'
];

export interface BangumiEpisodeItem {
  readonly id: number;
  readonly ep: number;
  readonly sort: number;
  readonly name: string;
  readonly nameCn: string;
  readonly airDate: string;
}

export interface BangumiSubjectResult {
  readonly id: number;
  readonly name: string;
  readonly nameCn: string;
  readonly year?: number;
  readonly score?: number;
  readonly posterUrl?: string;
}

export interface BangumiCalendarEntry {
  readonly id: number;
  readonly name: string;
  readonly nameCn: string;
  readonly airDate: string;
  readonly weekday: number;
  readonly posterUrl?: string;
  readonly rating?: number;
}

export interface BangumiCalendarDay {
  readonly weekday: number;
  readonly items: Array<BangumiCalendarEntry>;
}

export interface BangumiSubjectDetail {
  readonly id: number;
  readonly name: string;
  readonly nameCn: string;
  readonly summary: string;
  readonly airDate: string;
  readonly posterUrl?: string;
  readonly rating?: number;
  readonly aliases: Array<string>;
}

interface RawBangumiImages {
  readonly large?: string;
  readonly common?: string;
  readonly medium?: string;
}

interface RawBangumiSubject {
  readonly id?: number;
  readonly name?: string;
  readonly name_cn?: string;
  readonly date?: string;
  readonly air_date?: string;
  readonly summary?: string;
  readonly rating?: { readonly score?: number; readonly rank?: number };
  readonly images?: RawBangumiImages;
}

/** Normalizes a media title by lowercasing, stripping trailing season/part markers, and removing punctuation/spaces. */
export function normalizeMediaTitle(raw: string): string {
  const stripped: string = raw.trim().replace(TRAILING_SEASON_RE, '').trim();
  return stripped.toLowerCase().replace(PUNCT_SPACE_RE, '');
}

function parseYear(date: string | undefined): number | undefined {
  if (typeof date !== 'string' || date.length < 4) return undefined;
  const year: number = Number(date.slice(0, 4));
  return Number.isInteger(year) && year >= 1900 && year <= 2100 ? year : undefined;
}

function isSpinoff(item: RawBangumiSubject): boolean {
  const name: string = typeof item.name === 'string' ? item.name : '';
  const nameCn: string = typeof item.name_cn === 'string' ? item.name_cn : '';
  return SPINOFF_MARKER_RE.test(name) || SPINOFF_MARKER_RE.test(nameCn);
}

function parseItems(rawJson: string): Array<RawBangumiSubject> {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return [];
    const data: Object | undefined = (parsed as Record<string, Object>)['data'];
    if (!Array.isArray(data)) return [];
    const out: Array<RawBangumiSubject> = [];
    for (const row of data as Array<Object>) {
      if (row !== null && typeof row === 'object' && !Array.isArray(row)) {
        out.push(row as RawBangumiSubject);
      }
    }
    return out;
  } catch (_) {
    return [];
  }
}

function toResult(item: RawBangumiSubject): BangumiSubjectResult | undefined {
  const id: number = typeof item.id === 'number' && Number.isInteger(item.id) && item.id > 0 ? item.id : 0;
  const name: string = typeof item.name === 'string' ? item.name.trim() : '';
  const nameCn: string = typeof item.name_cn === 'string' ? item.name_cn.trim() : '';
  if (name.length === 0 && nameCn.length === 0) return undefined;
  const year: number | undefined = parseYear(item.date);
  const rawScore: number | undefined = item.rating?.score;
  const score: number | undefined = typeof rawScore === 'number' && Number.isFinite(rawScore) && rawScore > 0 && rawScore <= 10
    ? Math.round(rawScore * 10) / 10
    : undefined;
  const posterUrl: string | undefined = extractPosterUrl(item.images);
  return { id, name, nameCn, year, score, posterUrl };
}

function readRank(item: RawBangumiSubject): number {
  const rank: number | undefined = item.rating?.rank;
  return typeof rank === 'number' && Number.isInteger(rank) && rank > 0 ? rank : Number.MAX_SAFE_INTEGER;
}

function readDate(item: RawBangumiSubject): string {
  return typeof item.date === 'string' && /^\d{4}-\d{2}-\d{2}/.test(item.date) ? item.date.slice(0, 10) : '9999-99-99';
}

/** Picks the best Bangumi subject for title bridging / fallback cover, rejecting year conflicts (> 1 year) and zero-overlap subjects. */
export function pickBangumiHint(rawJson: string, query: string, year?: number): BangumiSubjectResult | undefined {
  const valid: Array<RawBangumiSubject> = parseItems(rawJson).filter((item: RawBangumiSubject): boolean => {
    const name: string = typeof item.name === 'string' ? item.name.trim() : '';
    const nameCn: string = typeof item.name_cn === 'string' ? item.name_cn.trim() : '';
    return name.length > 0 || nameCn.length > 0;
  });
  if (valid.length === 0) return undefined;
  const primary: Array<RawBangumiSubject> = valid.filter((item: RawBangumiSubject): boolean => !isSpinoff(item));
  const pool: Array<RawBangumiSubject> = primary.length > 0 ? primary : valid;
  const wantedNorm: string = normalizeMediaTitle(query);
  let best: RawBangumiSubject | undefined = undefined;
  let bestScore: number = -1;
  let bestDate: string = '9999-99-99';
  let bestRank: number = Number.MAX_SAFE_INTEGER;

  for (let i: number = 0; i < pool.length; i++) {
    const cur: RawBangumiSubject = pool[i];
    const curYear: number | undefined = parseYear(cur.date);
    if (year !== undefined && curYear !== undefined && Math.abs(curYear - year) > 1) {
      continue;
    }
    let titleScore: number = 0;
    if (wantedNorm.length > 0) {
      const n1: string = normalizeMediaTitle(typeof cur.name === 'string' ? cur.name : '');
      const n2: string = normalizeMediaTitle(typeof cur.name_cn === 'string' ? cur.name_cn : '');
      if (n1 === wantedNorm || n2 === wantedNorm) titleScore = 3;
      else if ((n1.length >= 2 && (n1.includes(wantedNorm) || wantedNorm.includes(n1))) ||
        (n2.length >= 2 && (n2.includes(wantedNorm) || wantedNorm.includes(n2)))) {
        titleScore = 1;
      }
      // For Latin/romaji queries where Bangumi returns CJK/JP titles, allow top-ranked Bangumi hit only when no year conflict exists and query is ASCII romaji-like.
      const isLatinQuery: boolean = /^[a-z0-9]+$/.test(wantedNorm);
      if (titleScore === 0 && !isLatinQuery) continue;
      if (titleScore === 0 && isLatinQuery) {
        const hasCjkName: boolean = /[\u3040-\u30ff\u4e00-\u9fff]/.test(`${cur.name ?? ''}${cur.name_cn ?? ''}`);
        if (!hasCjkName) continue;
      }
    }
    let score: number = titleScore;
    if (year !== undefined && curYear !== undefined) {
      const diff: number = Math.abs(curYear - year);
      if (diff === 0) score += 4;
      else if (diff === 1) score += 2;
    }
    const curDate: string = readDate(cur);
    const curRank: number = readRank(cur);
    if (best === undefined || score > bestScore || (score === bestScore && (curDate < bestDate || (curDate === bestDate && curRank < bestRank)))) {
      best = cur;
      bestScore = score;
      bestDate = curDate;
      bestRank = curRank;
    }
  }
  return best === undefined ? undefined : toResult(best);
}

/** Conservative series-level rating match: requires normalized title match, year diff <= 1 (when year known), non-spinoff, unique match, score > 0. */
export function pickBangumiStrictRating(
  rawJson: string,
  titles: ReadonlyArray<string>,
  year?: number
): BangumiSubjectResult | undefined {
  const wanted: Set<string> = new Set<string>();
  for (const t of titles) {
    const norm: string = normalizeMediaTitle(t);
    if (norm.length > 0) wanted.add(norm);
  }
  if (wanted.size === 0) return undefined;

  const matched: Array<BangumiSubjectResult> = [];
  for (const item of parseItems(rawJson)) {
    if (isSpinoff(item)) continue;
    const res: BangumiSubjectResult | undefined = toResult(item);
    if (res === undefined || res.score === undefined || res.score <= 0) continue;
    if (year !== undefined) {
      if (res.year === undefined || Math.abs(res.year - year) > 1) continue;
    }
    const n1: string = normalizeMediaTitle(res.name);
    const n2: string = normalizeMediaTitle(res.nameCn);
    if ((n1.length > 0 && wanted.has(n1)) || (n2.length > 0 && wanted.has(n2))) {
      matched.push(res);
    }
  }
  if (matched.length === 1) return matched[0];
  if (matched.length > 1 && year !== undefined) {
    const exactYear: Array<BangumiSubjectResult> = matched.filter((m: BangumiSubjectResult): boolean => m.year === year);
    if (exactYear.length === 1) return exactYear[0];
  }
  return undefined;
}

function normalizeRating(raw: number | undefined): number | undefined {
  return typeof raw === 'number' && Number.isFinite(raw) && raw > 0 && raw <= 10
    ? Math.round(raw * 10) / 10
    : undefined;
}

function upgradeBangumiHttpUrl(raw: string): string {
  const trimmed: string = raw.trim();
  if (/^http:\/\/lain\.bgm\.tv\//i.test(trimmed)) {
    return `https://lain.bgm.tv/${trimmed.slice('http://lain.bgm.tv/'.length)}`;
  }
  return trimmed;
}

function normalizeBangumiPosterUrl(raw: string | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  return sanitizeExternalPosterUrl(upgradeBangumiHttpUrl(raw));
}

function extractPosterUrl(images: RawBangumiImages | undefined): string | undefined {
  return normalizeBangumiPosterUrl(images?.large)
    ?? normalizeBangumiPosterUrl(images?.common)
    ?? normalizeBangumiPosterUrl(images?.medium);
}

/** Rewrites a whitelisted Bangumi API or cover image URL to another whitelisted mirror origin. */
export function rewriteBangumiHost(url: string, mirrorOrigin: string): string {
  const upgraded: string = upgradeBangumiHttpUrl(url);
  const targetOrigin: string = mirrorOrigin.trim().replace(/\/+$/, '').toLowerCase();
  const lowerUrl: string = upgraded.toLowerCase();
  for (let i: number = 0; i < BANGUMI_API_ORIGINS.length; i++) {
    const origin: string = BANGUMI_API_ORIGINS[i];
    if (lowerUrl === origin || lowerUrl.startsWith(`${origin}/`) || lowerUrl.startsWith(`${origin}?`)) {
      return BANGUMI_API_ORIGINS.includes(targetOrigin)
        ? `${targetOrigin}${upgraded.slice(origin.length)}`
        : upgraded;
    }
  }
  for (let i: number = 0; i < BANGUMI_IMAGE_ORIGINS.length; i++) {
    const origin: string = BANGUMI_IMAGE_ORIGINS[i];
    if (lowerUrl === origin || lowerUrl.startsWith(`${origin}/`) || lowerUrl.startsWith(`${origin}?`)) {
      return BANGUMI_IMAGE_ORIGINS.includes(targetOrigin)
        ? `${targetOrigin}${upgraded.slice(origin.length)}`
        : upgraded;
    }
  }
  return url;
}

function toCalendarEntry(item: RawBangumiSubject, weekday: number): BangumiCalendarEntry | undefined {
  const id: number = typeof item.id === 'number' && Number.isInteger(item.id) && item.id > 0 ? item.id : 0;
  const name: string = typeof item.name === 'string' ? item.name.trim() : '';
  const nameCn: string = typeof item.name_cn === 'string' ? item.name_cn.trim() : '';
  if (id <= 0 || (name.length === 0 && nameCn.length === 0)) return undefined;
  const rawDate: string | undefined = typeof item.air_date === 'string' && item.air_date.trim().length > 0
    ? item.air_date.trim()
    : (typeof item.date === 'string' ? item.date.trim() : '');
  return {
    id,
    name,
    nameCn,
    airDate: rawDate ?? '',
    weekday,
    posterUrl: extractPosterUrl(item.images),
    rating: normalizeRating(item.rating?.score)
  };
}

/** Parses `GET /calendar` response into weekday groups (1=Mon .. 7=Sun). */
export function parseBangumiCalendar(rawJson: string): Array<BangumiCalendarDay> {
  let rows: Array<Object> | undefined = undefined;
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (!Array.isArray(parsed)) return [];
    rows = parsed as Array<Object>;
  } catch (_) {
    return [];
  }
  const byWeekday: Map<number, Array<BangumiCalendarEntry>> = new Map<number, Array<BangumiCalendarEntry>>();
  for (let i: number = 0; i < rows.length; i++) {
    const row: Object = rows[i];
    if (row === null || typeof row !== 'object' || Array.isArray(row)) continue;
    const obj: Record<string, Object> = row as Record<string, Object>;
    const wdObj: Object | undefined = obj['weekday'];
    if (wdObj === null || typeof wdObj !== 'object' || Array.isArray(wdObj)) continue;
    const wdId: Object | undefined = (wdObj as Record<string, Object>)['id'];
    const weekday: number = typeof wdId === 'number' && Number.isInteger(wdId) ? wdId : 0;
    if (weekday < 1 || weekday > 7) continue;
    const rawItems: Object | undefined = obj['items'];
    if (!Array.isArray(rawItems)) continue;
    const entries: Array<BangumiCalendarEntry> = byWeekday.get(weekday) ?? [];
    for (let j: number = 0; j < (rawItems as Array<Object>).length; j++) {
      const entryObj: Object = (rawItems as Array<Object>)[j];
      if (entryObj === null || typeof entryObj !== 'object' || Array.isArray(entryObj)) continue;
      const entry: BangumiCalendarEntry | undefined = toCalendarEntry(entryObj as RawBangumiSubject, weekday);
      if (entry !== undefined) entries.push(entry);
    }
    byWeekday.set(weekday, entries);
  }
  const weekdays: Array<number> = Array.from(byWeekday.keys()).sort((a: number, b: number): number => a - b);
  const out: Array<BangumiCalendarDay> = [];
  for (let i: number = 0; i < weekdays.length; i++) {
    const wd: number = weekdays[i];
    out.push({ weekday: wd, items: byWeekday.get(wd) ?? [] });
  }
  return out;
}

/** Parses `POST /v0/search/subjects` response into discovery entries. */
export function parseBangumiSearchSubjects(rawJson: string): Array<BangumiCalendarEntry> {
  const items: Array<RawBangumiSubject> = parseItems(rawJson);
  const out: Array<BangumiCalendarEntry> = [];
  const seen: Set<number> = new Set<number>();
  for (let i: number = 0; i < items.length; i++) {
    const entry: BangumiCalendarEntry | undefined = toCalendarEntry(items[i], 0);
    if (entry === undefined || seen.has(entry.id)) continue;
    seen.add(entry.id);
    out.push(entry);
  }
  return out;
}

function extractInfoboxAliases(rawInfobox: Object | undefined, primaryName: string, primaryNameCn: string): Array<string> {
  if (!Array.isArray(rawInfobox)) return [];
  const seen: Set<string> = new Set<string>();
  const p1: string = primaryName.trim().toLowerCase();
  const p2: string = primaryNameCn.trim().toLowerCase();
  if (p1.length > 0) seen.add(p1);
  if (p2.length > 0) seen.add(p2);
  const out: Array<string> = [];
  const pushAlias = (raw: string): void => {
    const trimmed: string = raw.trim();
    const lower: string = trimmed.toLowerCase();
    if (trimmed.length === 0 || seen.has(lower)) return;
    seen.add(lower);
    out.push(trimmed);
  };
  for (let i: number = 0; i < (rawInfobox as Array<Object>).length; i++) {
    const row: Object = (rawInfobox as Array<Object>)[i];
    if (row === null || typeof row !== 'object' || Array.isArray(row)) continue;
    const obj: Record<string, Object> = row as Record<string, Object>;
    if (obj['key'] !== '别名') continue;
    const value: Object | undefined = obj['value'];
    if (typeof value === 'string') {
      pushAlias(value);
    } else if (Array.isArray(value)) {
      for (let j: number = 0; j < (value as Array<Object>).length; j++) {
        const item: Object = (value as Array<Object>)[j];
        if (item !== null && typeof item === 'object' && !Array.isArray(item)) {
          const v: Object | undefined = (item as Record<string, Object>)['v'];
          if (typeof v === 'string') pushAlias(v);
        } else if (typeof item === 'string') {
          pushAlias(item);
        }
      }
    }
  }
  return out;
}

/** Parses `GET /v0/subjects/{id}` detail response including summary and aliases from infobox. */
export function parseBangumiSubjectDetail(rawJson: string): BangumiSubjectDetail | undefined {
  let obj: Record<string, Object> | undefined = undefined;
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
    obj = parsed as Record<string, Object>;
  } catch (_) {
    return undefined;
  }
  const raw: RawBangumiSubject = obj as RawBangumiSubject;
  const id: number = typeof raw.id === 'number' && Number.isInteger(raw.id) && raw.id > 0 ? raw.id : 0;
  const name: string = typeof raw.name === 'string' ? raw.name.trim() : '';
  const nameCn: string = typeof raw.name_cn === 'string' ? raw.name_cn.trim() : '';
  if (id <= 0 || (name.length === 0 && nameCn.length === 0)) return undefined;
  const summary: string = typeof raw.summary === 'string' ? raw.summary.trim() : '';
  const airDate: string = typeof raw.date === 'string' ? raw.date.trim() : '';
  return {
    id,
    name,
    nameCn,
    summary,
    airDate,
    posterUrl: extractPosterUrl(raw.images),
    rating: normalizeRating(raw.rating?.score),
    aliases: extractInfoboxAliases(obj['infobox'], name, nameCn)
  };
}

interface RawBangumiEpisode {
  readonly id?: number;
  readonly ep?: number;
  readonly sort?: number;
  readonly name?: string;
  readonly name_cn?: string;
  readonly airdate?: string;
}

/** Parses `GET /v0/episodes?subject_id={id}&type=0&limit=100` into sorted, deduplicated episodes. */
export function parseBangumiEpisodes(rawJson: string): Array<BangumiEpisodeItem> {
  let data: Array<Object> | undefined = undefined;
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return [];
    const rawData: Object | undefined = (parsed as Record<string, Object>)['data'];
    if (!Array.isArray(rawData)) return [];
    data = rawData as Array<Object>;
  } catch (_) {
    return [];
  }
  const seen: Set<number> = new Set<number>();
  const out: Array<BangumiEpisodeItem> = [];
  for (let i: number = 0; i < data.length; i++) {
    const row: Object = data[i];
    if (row === null || typeof row !== 'object' || Array.isArray(row)) continue;
    const raw: RawBangumiEpisode = row as RawBangumiEpisode;
    const id: number = typeof raw.id === 'number' && Number.isInteger(raw.id) && raw.id > 0 ? raw.id : 0;
    if (id <= 0 || seen.has(id)) continue;
    seen.add(id);
    const hasSort: boolean = typeof raw.sort === 'number' && Number.isFinite(raw.sort);
    const hasEp: boolean = typeof raw.ep === 'number' && Number.isFinite(raw.ep);
    const sort: number = hasSort ? raw.sort as number : (hasEp ? raw.ep as number : 0);
    const ep: number = hasEp ? raw.ep as number : (hasSort ? raw.sort as number : 0);
    const name: string = typeof raw.name === 'string' ? raw.name.trim() : '';
    const nameCn: string = typeof raw.name_cn === 'string' ? raw.name_cn.trim() : '';
    const airDate: string = typeof raw.airdate === 'string' ? raw.airdate.trim() : '';
    out.push({ id, ep, sort, name, nameCn, airDate });
  }
  out.sort((a: BangumiEpisodeItem, b: BangumiEpisodeItem): number => {
    if (a.sort !== b.sort) return a.sort - b.sort;
    if (a.ep !== b.ep) return a.ep - b.ep;
    return a.id - b.id;
  });
  return out;
}
