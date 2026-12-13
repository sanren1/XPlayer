/** Pure Wikidata API URL builders and conservative external ID extraction. No I/O. */

import { normalizeMediaTitle } from './BangumiModel.ts';
import type { TmdbKind } from './TmdbModel.ts';

const WIKIDATA_API_BASE: string = 'https://www.wikidata.org/w/api.php';
const QID_RE: RegExp = /^Q\d+$/;
const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/;
const MOVIE_TYPES: ReadonlySet<string> = new Set<string>(['Q11424']);
const TV_TYPES: ReadonlySet<string> = new Set<string>(['Q5398426', 'Q1259759', 'Q117467246']);

export interface WikidataExternalIds {
  readonly qid: string;
  readonly imdbId?: string;
  readonly tmdbMovieId?: number;
  readonly tmdbTvId?: number;
}

function searchLanguageFor(query: string): string {
  if (/[\u3040-\u30ff]/.test(query)) return 'ja';
  if (/[A-Za-z]/.test(query) && !/[\u4e00-\u9fff]/.test(query)) return 'en';
  return 'zh';
}

export function wikidataSearchUrl(query: string): string {
  const lang: string = searchLanguageFor(query);
  return `${WIKIDATA_API_BASE}?action=wbsearchentities&format=json&type=item&limit=8&language=${lang}&uselang=${lang}&search=${encodeURIComponent(query.trim())}`;
}

export function wikidataEntitiesUrl(qids: ReadonlyArray<string>): string {
  const safe: Array<string> = qids.filter((id: string): boolean => QID_RE.test(id)).slice(0, 10);
  return `${WIKIDATA_API_BASE}?action=wbgetentities&format=json&props=labels%7Caliases%7Cclaims&languages=zh%7Czh-cn%7Czh-hans%7Czh-hant%7Cja%7Cen&ids=${encodeURIComponent(safe.join('|'))}`;
}

export function parseWikidataSearchIds(rawJson: string): Array<string> {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return [];
    const list: Object | undefined = (parsed as Record<string, Object>)['search'];
    if (!Array.isArray(list)) return [];
    const out: Array<string> = [];
    for (const item of list as Array<Object>) {
      if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
      const id: Object | undefined = (item as Record<string, Object>)['id'];
      if (typeof id === 'string' && QID_RE.test(id) && out.indexOf(id) < 0) out.push(id);
    }
    return out.slice(0, 8);
  } catch (_) {
    return [];
  }
}

function readClaimValues(claims: Record<string, Object>, prop: string): Array<Object> {
  const rows: Object | undefined = claims[prop];
  if (!Array.isArray(rows)) return [];
  const out: Array<Object> = [];
  for (const row of rows as Array<Object>) {
    if (row === null || typeof row !== 'object' || Array.isArray(row)) continue;
    const mainsnak: Object | undefined = (row as Record<string, Object>)['mainsnak'];
    if (mainsnak === null || typeof mainsnak !== 'object' || Array.isArray(mainsnak)) continue;
    const datavalue: Object | undefined = (mainsnak as Record<string, Object>)['datavalue'];
    if (datavalue === null || typeof datavalue !== 'object' || Array.isArray(datavalue)) continue;
    const val: Object | undefined = (datavalue as Record<string, Object>)['value'];
    if (val !== undefined && val !== null) out.push(val);
  }
  return out;
}

function readFirstStringClaim(claims: Record<string, Object>, prop: string): string | undefined {
  for (const val of readClaimValues(claims, prop)) {
    if (typeof val === 'string' && val.trim().length > 0) return val.trim();
  }
  return undefined;
}

function readPositiveIntClaim(claims: Record<string, Object>, prop: string): number | undefined {
  const raw: string | undefined = readFirstStringClaim(claims, prop);
  if (raw === undefined || !/^\d+$/.test(raw)) return undefined;
  const num: number = Number(raw);
  return Number.isSafeInteger(num) && num > 0 ? num : undefined;
}

function hasAllowedType(claims: Record<string, Object>, kind: TmdbKind): boolean {
  const allowed: ReadonlySet<string> = kind === 'movie' ? MOVIE_TYPES : TV_TYPES;
  for (const val of readClaimValues(claims, 'P31')) {
    if (typeof val === 'object' && !Array.isArray(val)) {
      const id: Object | undefined = (val as Record<string, Object>)['id'];
      if (typeof id === 'string' && allowed.has(id)) return true;
    }
  }
  return false;
}

function readEntityYear(claims: Record<string, Object>): number | undefined {
  let earliest: number | undefined = undefined;
  for (const val of readClaimValues(claims, 'P577')) {
    if (typeof val === 'object' && !Array.isArray(val)) {
      const time: Object | undefined = (val as Record<string, Object>)['time'];
      if (typeof time === 'string') {
        const m: RegExpExecArray | null = /^[+-]?(\d{4})-/.exec(time);
        if (m !== null) {
          const y: number = Number(m[1]);
          if (Number.isInteger(y) && y >= 1900 && y <= 2100) {
            if (earliest === undefined || y < earliest) earliest = y;
          }
        }
      }
    }
  }
  return earliest;
}

function collectEntityNames(entity: Record<string, Object>): Array<string> {
  const names: Array<string> = [];
  const labels: Object | undefined = entity['labels'];
  if (labels !== null && typeof labels === 'object' && !Array.isArray(labels)) {
    for (const lang of Object.keys(labels)) {
      const entry: Object | undefined = (labels as Record<string, Object>)[lang];
      if (entry !== null && typeof entry === 'object' && !Array.isArray(entry)) {
        const val: Object | undefined = (entry as Record<string, Object>)['value'];
        if (typeof val === 'string' && val.trim().length > 0) names.push(val.trim());
      }
    }
  }
  const aliases: Object | undefined = entity['aliases'];
  if (aliases !== null && typeof aliases === 'object' && !Array.isArray(aliases)) {
    for (const lang of Object.keys(aliases)) {
      const list: Object | undefined = (aliases as Record<string, Object>)[lang];
      if (!Array.isArray(list)) continue;
      for (const entry of list as Array<Object>) {
        if (entry !== null && typeof entry === 'object' && !Array.isArray(entry)) {
          const val: Object | undefined = (entry as Record<string, Object>)['value'];
          if (typeof val === 'string' && val.trim().length > 0) names.push(val.trim());
        }
      }
    }
  }
  return names;
}

/** Extracts stable IMDb/TMDB IDs only when a unique Wikidata entity matches media type, normalized title, and year (diff <= 1). */
export function pickWikidataExternalIds(
  rawJson: string,
  query: string,
  kind: TmdbKind,
  year?: number
): WikidataExternalIds | undefined {
  const wantedNorm: string = normalizeMediaTitle(query);
  if (wantedNorm.length === 0) return undefined;
  let entities: Record<string, Object>;
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
    const rawEntities: Object | undefined = (parsed as Record<string, Object>)['entities'];
    if (rawEntities === null || typeof rawEntities !== 'object' || Array.isArray(rawEntities)) return undefined;
    entities = rawEntities as Record<string, Object>;
  } catch (_) {
    return undefined;
  }

  const matched: Array<WikidataExternalIds> = [];
  for (const qid of Object.keys(entities)) {
    if (!QID_RE.test(qid)) continue;
    const rawEntity: Object | undefined = entities[qid];
    if (rawEntity === null || typeof rawEntity !== 'object' || Array.isArray(rawEntity)) continue;
    const entity: Record<string, Object> = rawEntity as Record<string, Object>;
    const rawClaims: Object | undefined = entity['claims'];
    if (rawClaims === null || typeof rawClaims !== 'object' || Array.isArray(rawClaims)) continue;
    const claims: Record<string, Object> = rawClaims as Record<string, Object>;
    if (!hasAllowedType(claims, kind)) continue;

    if (year !== undefined) {
      const entityYear: number | undefined = readEntityYear(claims);
      if (entityYear === undefined || Math.abs(entityYear - year) > 1) continue;
    }

    const names: Array<string> = collectEntityNames(entity);
    let titleHit: boolean = false;
    for (const name of names) {
      if (normalizeMediaTitle(name) === wantedNorm) {
        titleHit = true;
        break;
      }
    }
    if (!titleHit) continue;

    const rawImdb: string | undefined = readFirstStringClaim(claims, 'P345');
    const imdbId: string | undefined = rawImdb !== undefined && IMDB_ID_RE.test(rawImdb) ? rawImdb : undefined;
    const tmdbMovieId: number | undefined = readPositiveIntClaim(claims, 'P4947');
    const tmdbTvId: number | undefined = readPositiveIntClaim(claims, 'P4983');
    if (imdbId === undefined && tmdbMovieId === undefined && tmdbTvId === undefined) continue;

    matched.push({
      qid,
      ...(imdbId !== undefined ? { imdbId } : {}),
      ...(tmdbMovieId !== undefined ? { tmdbMovieId } : {}),
      ...(tmdbTvId !== undefined ? { tmdbTvId } : {})
    });
  }

  return matched.length === 1 ? matched[0] : undefined;
}
