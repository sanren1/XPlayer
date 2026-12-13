/** Pure Bangumi search response parsing, title normalization, and conservative matching. No I/O. */

import { sanitizeExternalPosterUrl } from './TmdbModel.ts';

const SPINOFF_MARKER_RE: RegExp = /外[传傳]|ソード・オラトリア|sword\s+oratoria|\bova\b|\boad\b|剧场版|劇場版|总集篇|総集編/i;
const TRAILING_SEASON_RE: RegExp = /(?:\s*(?:第\s*[一二三四五六七八九十\d]{1,2}\s*[季期部]|[ⅡⅢⅣⅤⅥ])|(?:\s+|(?<![a-z0-9]))(?:season\s*\d{1,2}|s\d{1,2}|part\.?\s*\d{1,2}|cour\s*\d{1,2})|\s+(?:II|III|IV|V))+\s*$/i;
const PUNCT_SPACE_RE: RegExp = /[\s\u3000\-_.:：·•・,，!！?？'"“”‘’()（）\[\]【】~～/\\]+/g;

export interface BangumiSubjectResult {
  readonly id: number;
  readonly name: string;
  readonly nameCn: string;
  readonly year?: number;
  readonly score?: number;
  readonly posterUrl?: string;
}

interface RawBangumiSubject {
  readonly id?: number;
  readonly name?: string;
  readonly name_cn?: string;
  readonly date?: string;
  readonly rating?: { readonly score?: number; readonly rank?: number };
  readonly images?: { readonly large?: string; readonly common?: string; readonly medium?: string };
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
  const posterUrl: string | undefined = sanitizeExternalPosterUrl(item.images?.large)
    ?? sanitizeExternalPosterUrl(item.images?.common)
    ?? sanitizeExternalPosterUrl(item.images?.medium);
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
