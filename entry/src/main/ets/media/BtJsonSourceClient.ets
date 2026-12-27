import { http } from '@kit.NetworkKit';
import { fetchBtHttp, fetchBtHttpPost } from './BtHttp';
import {
  MAX_BT_JSON_BYTES,
  YTS_API_ORIGINS,
  buildEztvImdbUrl,
  buildYtsImdbUrl,
  ensureEztvMinLimit,
  filterBtItemsByKeyword,
  knabenCategoriesForBtCategory,
  parseBtGenericJsonResponse,
  parseBtJsonResponse,
  rewriteYtsOrigin
} from './BtJsonModel';
import { BtResourceItem } from './BtRssModel';
import { BtSourceRule, buildRssSearchUrl } from './BtSubscriptionModel';

export interface BtJsonQueryContext {
  readonly imdbId?: string;
  readonly category?: string;
}

interface KnabenQueryBody {
  readonly query?: string;
  readonly size: number;
  readonly order_by: string;
  readonly order_direction: string;
  readonly categories?: Array<number>;
}

const KNABEN_POST_URL_RE: RegExp = /^https:\/\/api\.knaben\.org\/v1(?:\/|\?|$)/i;
const YTS_MIRROR_URL_RE: RegExp = /^https:\/\/(?:yts\.mx|yts\.lt|yts\.bz|yts\.am|movies-api\.accel\.li)(?=\/|\?|$)/i;
const ENGLISH_ONLY_GENERIC_HOST_RE: RegExp = /^https:\/\/(?:[^/?#]*\.)?(?:bitsearch\.eu|solidtorrents\.to|torrents-csv\.com)(?=\/|\?|$)/i;
const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/i;
let preferredYtsOriginIndex: number = 0;

function orderedYtsIndices(): Array<number> {
  const count: number = YTS_API_ORIGINS.length;
  const start: number = preferredYtsOriginIndex >= 0 && preferredYtsOriginIndex < count ? preferredYtsOriginIndex : 0;
  const order: Array<number> = [start];
  for (let i: number = 0; i < count; i++) {
    if (i !== start) order.push(i);
  }
  return order;
}

async function fetchYtsWithFallback(url: string): Promise<string> {
  if (!YTS_MIRROR_URL_RE.test(url)) {
    const data: string | ArrayBuffer = await fetchBtHttp(url, http.HttpDataType.STRING, MAX_BT_JSON_BYTES);
    if (typeof data !== 'string') throw new Error('BT_JSON_FAILED');
    return data;
  }
  const order: Array<number> = orderedYtsIndices();
  let lastError: Error | undefined = undefined;
  for (let i: number = 0; i < order.length; i++) {
    const idx: number = order[i];
    const targetUrl: string = rewriteYtsOrigin(url, YTS_API_ORIGINS[idx]);
    try {
      const data: string | ArrayBuffer = await fetchBtHttp(targetUrl, http.HttpDataType.STRING, MAX_BT_JSON_BYTES);
      if (typeof data !== 'string') throw new Error('BT_JSON_FAILED');
      preferredYtsOriginIndex = idx;
      return data;
    } catch (error) {
      lastError = error instanceof Error ? error : new Error('BT_JSON_FAILED');
    }
  }
  throw lastError ?? new Error('BT_JSON_FAILED');
}

export function isSearchOnlyGenericJsonRule(rule: BtSourceRule): boolean {
  if (rule.factoryId !== 'json' || rule.jsonAdapter !== 'generic' || !rule.searchUrl.includes('{keyword}')) {
    return false;
  }
  return rule.latestUrl === undefined || rule.latestUrl === buildRssSearchUrl(rule.searchUrl, '');
}

export class BtJsonSourceClient {
  static async query(rule: BtSourceRule, keyword: string, context?: BtJsonQueryContext): Promise<Array<BtResourceItem>> {
    if (rule.jsonAdapter === undefined) throw new Error('BT_INVALID_SOURCE');
    const trimmedKeyword: string = keyword.trim();
    const imdbId: string = (context?.imdbId ?? '').trim().toLowerCase();
    const hasValidImdbId: boolean = IMDB_ID_RE.test(imdbId);
    const nonLatinOnlyKeyword: boolean = trimmedKeyword.length > 0 && !/[A-Za-z]/.test(trimmedKeyword);
    if (nonLatinOnlyKeyword) {
      if (rule.jsonAdapter === 'apibay') {
        return [];
      }
      if (rule.jsonAdapter === 'generic' && ENGLISH_ONLY_GENERIC_HOST_RE.test(rule.searchUrl)) {
        if (rule.jsonMapping?.imdbSearchUrl === undefined || !hasValidImdbId) {
          return [];
        }
      }
      if (!hasValidImdbId && (rule.jsonAdapter === 'yts' || rule.jsonAdapter === 'eztv')) {
        return [];
      }
    }
    const isKnabenPost: boolean = rule.jsonAdapter === 'knaben' &&
      KNABEN_POST_URL_RE.test(rule.searchUrl) &&
      !rule.searchUrl.includes('{keyword}');
    if (isKnabenPost) {
      const orderBy: string = trimmedKeyword.length > 0 ? 'seeders' : 'date';
      const categories: Array<number> | undefined = knabenCategoriesForBtCategory(context?.category);
      let payload: KnabenQueryBody;
      if (trimmedKeyword.length > 0) {
        payload = categories !== undefined
          ? { query: trimmedKeyword, size: 50, order_by: orderBy, order_direction: 'desc', categories }
          : { query: trimmedKeyword, size: 50, order_by: orderBy, order_direction: 'desc' };
      } else {
        payload = categories !== undefined
          ? { size: 50, order_by: orderBy, order_direction: 'desc', categories }
          : { size: 50, order_by: orderBy, order_direction: 'desc' };
      }
      const data: string = await fetchBtHttpPost(rule.searchUrl, JSON.stringify(payload), MAX_BT_JSON_BYTES);
      return parseBtJsonResponse(rule.jsonAdapter, data, rule.id, rule.name);
    }
    if (rule.jsonAdapter === 'generic') {
      if (rule.jsonMapping === undefined) throw new Error('BT_INVALID_SOURCE');
      if (hasValidImdbId && rule.jsonMapping.imdbSearchUrl !== undefined) {
        const replaced: string = rule.jsonMapping.imdbSearchUrl
          .replace(/\{imdbId\}/g, imdbId)
          .replace(/\{imdbDigits\}/g, imdbId.slice(2));
        const imdbUrl: string | undefined = buildRssSearchUrl(replaced, trimmedKeyword);
        if (imdbUrl !== undefined) {
          const data: string | ArrayBuffer = await fetchBtHttp(imdbUrl, http.HttpDataType.STRING, MAX_BT_JSON_BYTES);
          if (typeof data !== 'string') throw new Error('BT_JSON_FAILED');
          return parseBtGenericJsonResponse(data, rule.jsonMapping, rule.id, rule.name, true);
        }
      }
      if (trimmedKeyword.length === 0 && rule.latestUrl === undefined && rule.searchUrl.includes('{keyword}')) {
        return [];
      }
      if (trimmedKeyword.length === 0 && isSearchOnlyGenericJsonRule(rule)) {
        return [];
      }
      const genericUrl: string | undefined = (trimmedKeyword.length === 0 ? rule.latestUrl : undefined) ??
        buildRssSearchUrl(rule.searchUrl, trimmedKeyword);
      if (genericUrl === undefined) throw new Error('BT_INVALID_URL');
      const data: string | ArrayBuffer = await fetchBtHttp(genericUrl, http.HttpDataType.STRING, MAX_BT_JSON_BYTES);
      if (typeof data !== 'string') throw new Error('BT_JSON_FAILED');
      return parseBtGenericJsonResponse(data, rule.jsonMapping, rule.id, rule.name);
    }
    if (rule.jsonAdapter === 'yts' && context?.imdbId !== undefined) {
      const imdbUrl: string | undefined = buildYtsImdbUrl(rule.searchUrl, context.imdbId);
      if (imdbUrl !== undefined) {
        const data: string = await fetchYtsWithFallback(imdbUrl);
        return parseBtJsonResponse(rule.jsonAdapter, data, rule.id, rule.name, undefined, true);
      }
    }
    if (rule.jsonAdapter === 'eztv' && context?.imdbId !== undefined) {
      const imdbUrl: string | undefined = buildEztvImdbUrl(rule.searchUrl, context.imdbId);
      if (imdbUrl !== undefined) {
        const data: string | ArrayBuffer = await fetchBtHttp(imdbUrl, http.HttpDataType.STRING, MAX_BT_JSON_BYTES);
        if (typeof data !== 'string') throw new Error('BT_JSON_FAILED');
        return parseBtJsonResponse(rule.jsonAdapter, data, rule.id, rule.name, undefined, true);
      }
    }
    const rawUrl: string | undefined = (trimmedKeyword.length === 0 ? rule.latestUrl : undefined) ??
      buildRssSearchUrl(rule.searchUrl, trimmedKeyword);
    if (rawUrl === undefined) throw new Error('BT_INVALID_URL');
    if (rule.jsonAdapter === 'yts') {
      const data: string = await fetchYtsWithFallback(rawUrl);
      return parseBtJsonResponse(rule.jsonAdapter, data, rule.id, rule.name);
    }
    const url: string = rule.jsonAdapter === 'eztv' && trimmedKeyword.length > 0
      ? ensureEztvMinLimit(rawUrl, 100)
      : rawUrl;
    const data: string | ArrayBuffer = await fetchBtHttp(url, http.HttpDataType.STRING, MAX_BT_JSON_BYTES);
    if (typeof data !== 'string') throw new Error('BT_JSON_FAILED');
    const items: Array<BtResourceItem> = parseBtJsonResponse(rule.jsonAdapter, data, rule.id, rule.name);
    if (rule.jsonAdapter === 'eztv' && trimmedKeyword.length > 0) {
      return filterBtItemsByKeyword(items, trimmedKeyword);
    }
    return items;
  }
}
