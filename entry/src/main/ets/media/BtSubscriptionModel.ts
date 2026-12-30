import { sanitizeBtTrackerUrl } from './TrackerListModel.ts';
import type { MacCmsParsedSubscription } from './MacCmsModel.ts';
import { macCmsCanonicalKey, normalizeMacCmsApiUrl, parseMacCmsSubscriptionJson } from './MacCmsModel.ts';
import type { WebSelectorRuleConfig } from './WebSelectorModel.ts';
import { normalizeWebSelectorRule } from './WebSelectorModel.ts';

export const DEFAULT_XPLAYER_SUBSCRIPTION_URL: string =
  'https://raw.githubusercontent.com/sanren1/XPlayer-Sources/main/dist/sources.json';
export const XPLAYER_SUBSCRIPTION_MIRRORS: ReadonlyArray<string> = [
  'https://fastly.jsdelivr.net/gh/sanren1/XPlayer-Sources@main/dist/sources.json'
];
export const DEFAULT_XPLAYER_SUBSCRIPTION_NAME: string = 'XPlayer 官方订阅源';
export const CUSTOM_SITE_SUBSCRIPTION_ID: string = '__custom_sites__';
export const LOCAL_SUBSCRIPTION_URL_PREFIX: string = 'local://import/';
export const MAX_BT_SUBSCRIPTION_BYTES: number = 1024 * 1024;

export function utf8ByteLength(raw: string): number {
  let bytes: number = 0;
  for (let i: number = 0; i < raw.length; i++) {
    const code: number = raw.charCodeAt(i);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xd800 && code <= 0xdbff) {
      if (i + 1 < raw.length) {
        const next: number = raw.charCodeAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          bytes += 4;
          i += 1;
          continue;
        }
      }
      bytes += 3;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

export function isLocalSubscriptionUrl(url: string): boolean {
  return url.startsWith(LOCAL_SUBSCRIPTION_URL_PREFIX);
}

export const MOVIE_TV_JSON_SEED_VERSION: number = 6;

export interface BtJsonMapping {
  readonly itemsPath?: string;
  readonly title: string;
  readonly infoHash?: string;
  readonly magnet?: string;
  readonly torrentUrl?: string;
  readonly detailUrl?: string;
  readonly sizeBytes?: string;
  readonly seeders?: string;
  readonly pubDate?: string;
  readonly imdbSearchUrl?: string;
}

const JSON_PATH_RE: RegExp = /^[A-Za-z0-9_.\-]+$/;

function cleanMappingPath(raw: Object | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed: string = raw.trim();
  if (trimmed.length === 0 || trimmed.length > 128) return undefined;
  return JSON_PATH_RE.test(trimmed) ? trimmed : undefined;
}

function cleanMappingImdbUrl(raw: Object | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed: string = raw.trim();
  if (trimmed.length === 0) return undefined;
  const probe: string = trimmed.replace(/\{imdbId\}/g, 'tt0000001').replace(/\{imdbDigits\}/g, '0000001');
  return buildRssSearchUrl(probe, '') !== undefined ? trimmed : undefined;
}

export function normalizeBtJsonMapping(raw: Object | undefined | null): BtJsonMapping | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
  const rec: Record<string, Object> = raw as Record<string, Object>;
  const title: string | undefined = cleanMappingPath(rec['title']);
  if (title === undefined) return undefined;
  return {
    itemsPath: cleanMappingPath(rec['itemsPath']),
    title,
    infoHash: cleanMappingPath(rec['infoHash']),
    magnet: cleanMappingPath(rec['magnet']),
    torrentUrl: cleanMappingPath(rec['torrentUrl']),
    detailUrl: cleanMappingPath(rec['detailUrl']),
    sizeBytes: cleanMappingPath(rec['sizeBytes']),
    seeders: cleanMappingPath(rec['seeders']),
    pubDate: cleanMappingPath(rec['pubDate']),
    imdbSearchUrl: cleanMappingImdbUrl(rec['imdbSearchUrl'])
  };
}

export const DEFAULT_MOVIE_TV_JSON_RULES: ReadonlyArray<BtSourceRule> = [
  {
    id: 'preset:yts-movies',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'YTS 电影',
    description: 'YTS 公开电影 JSON 源',
    factoryId: 'json',
    jsonAdapter: 'yts',
    categories: ['movie'],
    searchUrl: 'https://yts.bz/api/v2/list_movies.json?query_term={keyword}&limit=30',
    latestUrl: 'https://yts.bz/api/v2/list_movies.json?sort_by=date_added&limit=30',
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  },
  {
    id: 'preset:apibay-movies',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'APIBay 电影',
    description: 'APIBay (TPB) 公开电影 JSON 源',
    factoryId: 'json',
    jsonAdapter: 'apibay',
    categories: ['movie'],
    searchUrl: 'https://apibay.org/q.php?q={keyword}&cat=201',
    latestUrl: 'https://apibay.org/precompiled/data_top100_201.json',
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  },
  {
    id: 'preset:apibay-tv',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'APIBay 剧集',
    description: 'APIBay (TPB) 公开剧集 JSON 源',
    factoryId: 'json',
    jsonAdapter: 'apibay',
    categories: ['tv'],
    searchUrl: 'https://apibay.org/q.php?q={keyword}&cat=205',
    latestUrl: 'https://apibay.org/precompiled/data_top100_205.json',
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  },
  {
    id: 'preset:eztv-tv',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'EZTV 剧集',
    description: 'EZTV 公开剧集 JSON 源',
    factoryId: 'json',
    jsonAdapter: 'eztv',
    categories: ['tv'],
    searchUrl: 'https://eztvx.to/api/get-torrents?limit=50&page={page}',
    latestUrl: 'https://eztvx.to/api/get-torrents?limit=50&page=1',
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  },
  {
    id: 'preset:apibay-other',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'APIBay 综合',
    description: 'APIBay (TPB) 公开综合视频 JSON 源',
    factoryId: 'json',
    jsonAdapter: 'apibay',
    categories: ['other'],
    searchUrl: 'https://apibay.org/q.php?q={keyword}&cat=200',
    latestUrl: 'https://apibay.org/precompiled/data_top100_200.json',
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  },
  {
    id: 'preset:knaben-all',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'Knaben 聚合',
    description: 'Knaben 多站聚合 JSON 源（按做种排序）',
    factoryId: 'json',
    jsonAdapter: 'knaben',
    categories: ['movie', 'tv', 'anime', 'other'],
    searchUrl: 'https://api.knaben.org/v1',
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  },
  {
    id: 'preset:torrentio',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'Torrentio',
    description: 'Torrentio Stremio 聚合流源（按 IMDb 精准匹配）',
    factoryId: 'stremio',
    categories: ['movie', 'tv'],
    searchUrl: 'https://torrentio.strem.fun',
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  },
  {
    id: 'preset:solidtorrents-video',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'BitSearch (SolidTorrents)',
    description: 'BitSearch / SolidTorrents 公开视频 JSON 源',
    factoryId: 'json',
    jsonAdapter: 'generic',
    categories: ['movie', 'tv', 'other'],
    searchUrl: 'https://bitsearch.eu/api/v1/search?q={keyword}&category=Video&sort=seeders',
    jsonMapping: {
      itemsPath: 'results',
      title: 'title',
      infoHash: 'infohash',
      sizeBytes: 'size',
      seeders: 'seeders',
      pubDate: 'updatedAt'
    },
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  },
  {
    id: 'preset:torrents-csv',
    subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
    name: 'Torrents-CSV',
    description: 'Torrents-CSV 公开 JSON 源',
    factoryId: 'json',
    jsonAdapter: 'generic',
    categories: ['movie', 'tv', 'other'],
    searchUrl: 'https://torrents-csv.com/service/search?q={keyword}&size=40',
    jsonMapping: {
      itemsPath: 'torrents',
      title: 'name',
      infoHash: 'infohash',
      sizeBytes: 'size_bytes',
      seeders: 'seeders',
      pubDate: 'created_unix'
    },
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true
  }
];

export interface ParsedBtSubscription {
  readonly name?: string;
  readonly rules: Array<BtSourceRule>;
  readonly notice?: string;
}

export interface CustomRssSiteUrls {
  readonly searchUrl: string;
  readonly latestUrl?: string;
}

export interface BtSubscriptionRecord {
  readonly id: string;
  readonly name: string;
  readonly url: string;
  readonly updatedMs: number;
  readonly rssCount: number;
  readonly webCount: number;
  readonly onlineCount?: number;
  readonly btCount?: number;
  readonly enabled?: boolean;
}

export function isSubscriptionEnabled(record?: BtSubscriptionRecord): boolean {
  return record === undefined || record.enabled !== false;
}

export type BtSourceCategory = 'anime' | 'tv' | 'movie' | 'other';
export const BT_SOURCE_CATEGORIES: ReadonlyArray<BtSourceCategory> = ['anime', 'tv', 'movie', 'other'];
export type BtJsonAdapterKind = 'generic' | 'yts' | 'eztv' | 'knaben' | 'apibay';
export const BT_JSON_ADAPTERS: ReadonlyArray<BtJsonAdapterKind> = ['generic', 'yts', 'eztv', 'knaben', 'apibay'];

export function isBtSourceCategory(value: string | undefined): boolean {
  return value === 'anime' || value === 'tv' || value === 'movie' || value === 'other';
}

export function isBtJsonAdapterKind(value: string | undefined): boolean {
  return value === 'generic' || value === 'yts' || value === 'eztv' || value === 'knaben' || value === 'apibay';
}

export function isStremioHttpCapableRule(rule: BtSourceRule): boolean {
  if (rule.factoryId !== 'stremio') return false;
  if (rule.id === 'preset:torrentio') return false;
  const base: string = rule.searchUrl
    .trim()
    .replace(/\/+$/, '')
    .replace(/\/manifest\.json$/i, '')
    .replace(/\/+$/, '')
    .toLowerCase();
  return base !== 'https://torrentio.strem.fun';
}

export function isOnlineVodRule(rule: BtSourceRule): boolean {
  return rule.factoryId === 'web-selector' || rule.factoryId === 'maccms' || isStremioHttpCapableRule(rule);
}

export function inferDefaultBtSourceCategories(id: string, name: string): Array<BtSourceCategory> {
  const lowerId: string = id.toLowerCase();
  const lowerName: string = name.toLowerCase();
  if (lowerId.includes('dmhy') || lowerId.includes('mikan') || lowerId.includes('acgnx') ||
    lowerId.includes('animegarden') || lowerId.includes('nyaa') || lowerId.includes('acgrip') ||
    lowerId.includes('acg-rip') || lowerId.includes('bangumi') || lowerId.includes('comicat') ||
    lowerId.includes('miobt') || name.includes('动漫') || name.includes('蜜柑') || name.includes('番组') ||
    lowerName.includes('nyaa') || lowerName.includes('anime')) {
    return ['anime'];
  }
  if (lowerId.includes('torrentio') || lowerId.includes('stremio') || lowerName.includes('torrentio')) {
    return ['movie', 'tv'];
  }
  if (lowerId.includes('solidtorrents') || lowerId.includes('torrents-csv')) {
    return ['movie', 'tv', 'other'];
  }
  if (lowerId.includes('yts') || name.includes('电影')) {
    return ['movie'];
  }
  if (lowerId.includes('eztv') || name.includes('剧集')) {
    return ['tv'];
  }
  return ['other'];
}

export function normalizeBtSourceCategories(raw: ReadonlyArray<string> | undefined | null): Array<BtSourceCategory> {
  if (!Array.isArray(raw)) return [];
  const result: Array<BtSourceCategory> = [];
  const seen: Set<string> = new Set();
  for (const item of raw) {
    if (typeof item !== 'string') continue;
    const normalized: string = item.trim().toLowerCase();
    if (!isBtSourceCategory(normalized) || seen.has(normalized)) continue;
    seen.add(normalized);
    result.push(normalized as BtSourceCategory);
  }
  return result;
}

export function effectiveBtSourceCategories(
  rule: BtSourceRule,
  overrides?: Record<string, Array<BtSourceCategory>>
): Array<BtSourceCategory> {
  if (overrides !== undefined && Object.keys(overrides).includes(rule.id)) {
    const overridden: Array<BtSourceCategory> = normalizeBtSourceCategories(overrides[rule.id]);
    if (overridden.length > 0) return overridden;
  }
  const own: Array<BtSourceCategory> = normalizeBtSourceCategories(rule.categories);
  if (own.length > 0) return own;
  const localId: string = rule.subscriptionId.length > 0 && rule.id.startsWith(rule.subscriptionId + ':')
    ? rule.id.slice(rule.subscriptionId.length + 1)
    : rule.id;
  return inferDefaultBtSourceCategories(localId, rule.name);
}

export function ruleMatchesCategory(
  rule: BtSourceRule,
  category: BtSourceCategory,
  overrides?: Record<string, Array<BtSourceCategory>>
): boolean {
  return effectiveBtSourceCategories(rule, overrides).includes(category);
}

export interface CustomBtSiteOptions {
  readonly factoryId?: 'rss' | 'json' | 'stremio' | 'web-selector' | 'maccms';
  readonly jsonAdapter?: BtJsonAdapterKind;
  readonly jsonMapping?: BtJsonMapping;
  readonly webRule?: WebSelectorRuleConfig;
  readonly categories?: Array<BtSourceCategory>;
}

export interface BtSourceRule {
  readonly id: string;
  readonly subscriptionId: string;
  readonly name: string;
  readonly description: string;
  readonly factoryId: 'rss' | 'json' | 'stremio' | 'web-selector' | 'maccms';
  readonly searchUrl: string;
  readonly latestUrl?: string;
  readonly tier: number;
  readonly nsfw: boolean;
  readonly enabled: boolean;
  readonly supported: boolean;
  readonly deprecated?: boolean;
  readonly categories?: Array<BtSourceCategory>;
  readonly jsonAdapter?: BtJsonAdapterKind;
  readonly jsonMapping?: BtJsonMapping;
  readonly webRule?: WebSelectorRuleConfig;
}

export interface BtSubscriptionState {
  subscriptions: Array<BtSubscriptionRecord>;
  rules: Array<BtSourceRule>;
  builtInEnabled: Record<string, boolean>;
  defaultSeeded?: boolean;
  movieTvJsonSeeded?: boolean;
  movieTvJsonSeedVersion?: number;
  categoryOverrides?: Record<string, Array<BtSourceCategory>>;
}

function cleanStremioBaseUrl(rawUrl: string): string {
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0 || !/^https:\/\//i.test(trimmed)) return '';
  const stripped: string = trimmed.replace(/\/manifest\.json$/i, '').replace(/\/+$/, '');
  const clean: string = sanitizeBtTrackerUrl(stripped, '');
  if (clean.length === 0) return '';
  return clean.replace(/\/manifest\.json$/i, '').replace(/\/+$/, '');
}

function normalizeRule(rule: BtSourceRule): BtSourceRule {
  const categories: Array<BtSourceCategory> = normalizeBtSourceCategories(rule.categories);
  const jsonMapping: BtJsonMapping | undefined = rule.factoryId === 'json'
    ? normalizeBtJsonMapping(rule.jsonMapping as Object | undefined) : undefined;
  let jsonAdapter: BtJsonAdapterKind | undefined = rule.factoryId === 'json' && isBtJsonAdapterKind(rule.jsonAdapter)
    ? rule.jsonAdapter : undefined;
  if (rule.factoryId === 'json' && jsonAdapter === undefined && jsonMapping !== undefined) {
    jsonAdapter = 'generic';
  }
  const webRule: WebSelectorRuleConfig | undefined = rule.factoryId === 'web-selector'
    ? normalizeWebSelectorRule(rule.webRule as Object | undefined) : undefined;
  const searchUrl: string = rule.factoryId === 'stremio'
    ? (cleanStremioBaseUrl(rule.searchUrl) || rule.searchUrl)
    : rule.searchUrl;
  if (categories.length === 0 && jsonAdapter === rule.jsonAdapter &&
    jsonMapping === rule.jsonMapping && webRule === rule.webRule && searchUrl === rule.searchUrl) {
    return rule;
  }
  const result: BtSourceRule = {
    id: rule.id,
    subscriptionId: rule.subscriptionId,
    name: rule.name,
    description: rule.description,
    factoryId: rule.factoryId,
    searchUrl,
    latestUrl: rule.latestUrl,
    tier: rule.tier,
    nsfw: rule.nsfw,
    enabled: rule.enabled,
    supported: rule.supported,
    deprecated: rule.deprecated === true ? true : undefined,
    categories: categories.length > 0 ? categories : undefined,
    jsonAdapter,
    jsonMapping,
    webRule
  };
  return result;
}

export function decodeBtSubscriptionState(text: string): BtSubscriptionState {
  const state: BtSubscriptionState = {
    subscriptions: [],
    rules: [],
    builtInEnabled: {},
    defaultSeeded: false,
    movieTvJsonSeeded: false,
    movieTvJsonSeedVersion: 0,
    categoryOverrides: {}
  };
  let stored: BtSubscriptionState | null;
  try {
    stored = JSON.parse(text) as BtSubscriptionState | null;
  } catch (_) {
    return state;
  }
  if (typeof stored?.defaultSeeded === 'boolean') {
    state.defaultSeeded = stored.defaultSeeded;
  }
  if (typeof stored?.movieTvJsonSeeded === 'boolean') {
    state.movieTvJsonSeeded = stored.movieTvJsonSeeded;
  }
  if (typeof stored?.movieTvJsonSeedVersion === 'number' &&
    Number.isSafeInteger(stored.movieTvJsonSeedVersion) && stored.movieTvJsonSeedVersion >= 0) {
    state.movieTvJsonSeedVersion = stored.movieTvJsonSeedVersion;
  } else if (state.movieTvJsonSeeded === true) {
    state.movieTvJsonSeedVersion = 1;
  }
  if (Array.isArray(stored?.subscriptions)) {
    state.subscriptions = stored.subscriptions.filter((record: BtSubscriptionRecord): boolean =>
      typeof record?.id === 'string' && typeof record.name === 'string' && typeof record.url === 'string' &&
      (sanitizeBtTrackerUrl(record.url, '').length > 0 || isLocalSubscriptionUrl(record.url)) &&
      Number.isFinite(record.updatedMs) &&
      Number.isSafeInteger(record.rssCount) && Number.isSafeInteger(record.webCount) &&
      (record.onlineCount === undefined || (Number.isSafeInteger(record.onlineCount) && record.onlineCount >= 0)) &&
      (record.btCount === undefined || (Number.isSafeInteger(record.btCount) && record.btCount >= 0)) &&
      (record.enabled === undefined || typeof record.enabled === 'boolean'));
  }
  if (Array.isArray(stored?.rules)) {
    const ids: Set<string> = new Set(state.subscriptions.map((record: BtSubscriptionRecord): string => record.id));
    state.rules = stored.rules.filter((rule: BtSourceRule): boolean => {
      if (typeof rule?.id !== 'string' ||
        !(ids.has(rule.subscriptionId) || rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID) ||
        typeof rule.name !== 'string' ||
        typeof rule.description !== 'string' ||
        (rule.factoryId !== 'rss' && rule.factoryId !== 'json' &&
          rule.factoryId !== 'stremio' && rule.factoryId !== 'web-selector' && rule.factoryId !== 'maccms') ||
        typeof rule.searchUrl !== 'string' ||
        (rule.latestUrl !== undefined && typeof rule.latestUrl !== 'string') ||
        !Number.isSafeInteger(rule.tier) ||
        typeof rule.nsfw !== 'boolean' ||
        typeof rule.supported !== 'boolean' ||
        typeof rule.enabled !== 'boolean') {
        return false;
      }
      if (!rule.supported) return true;
      if (rule.factoryId === 'rss') return buildRssSearchUrl(rule.searchUrl, '') !== undefined;
      if (rule.factoryId === 'stremio') return cleanStremioBaseUrl(rule.searchUrl).length > 0;
      if (rule.factoryId === 'web-selector') return normalizeWebSelectorRule(rule.webRule as Object | undefined) !== undefined;
      if (rule.factoryId === 'maccms') return normalizeMacCmsApiUrl(rule.searchUrl) !== undefined;
      if (rule.factoryId === 'json') {
        if (buildRssSearchUrl(rule.searchUrl, '') === undefined) return false;
        const mapping: BtJsonMapping | undefined = normalizeBtJsonMapping(rule.jsonMapping as Object | undefined);
        if (rule.jsonAdapter === 'generic') return mapping !== undefined;
        if (rule.jsonAdapter === undefined) return mapping !== undefined;
        return isBtJsonAdapterKind(rule.jsonAdapter);
      }
      return false;
    }).map((rule: BtSourceRule): BtSourceRule => normalizeRule(rule));
  }
  for (const id of ['mikan', 'dmhy']) {
    const enabled: boolean | undefined = stored?.builtInEnabled?.[id];
    if (typeof enabled === 'boolean') state.builtInEnabled[id] = enabled;
  }
  const rawOverrides: Record<string, Array<BtSourceCategory>> | undefined = stored?.categoryOverrides;
  if (rawOverrides !== undefined && rawOverrides !== null && typeof rawOverrides === 'object' && !Array.isArray(rawOverrides)) {
    const overrides: Record<string, Array<BtSourceCategory>> = {};
    for (const key of Object.keys(rawOverrides)) {
      const normalized: Array<BtSourceCategory> = normalizeBtSourceCategories(rawOverrides[key]);
      if (normalized.length > 0) overrides[key] = normalized;
    }
    state.categoryOverrides = overrides;
  }
  return state;
}

interface AnimekoSearch {
  readonly searchUrl?: string;
  readonly latestUrl?: string;
}

interface AnimekoArguments {
  readonly name?: string;
  readonly description?: string;
  readonly tier?: number;
  readonly searchConfig?: AnimekoSearch;
}

interface AnimekoSource {
  readonly factoryId?: string;
  readonly arguments?: AnimekoArguments;
}

interface AnimekoList {
  readonly mediaSources?: Array<AnimekoSource>;
}

interface AnimekoExport extends AnimekoList {
  readonly exportedMediaSourceDataList?: AnimekoList;
}

interface XPlayerSourceItem {
  readonly id?: string;
  readonly name?: string;
  readonly description?: string;
  readonly type?: string;
  readonly adapter?: string;
  readonly mapping?: Object;
  readonly webRule?: Object;
  readonly categories?: Array<string>;
  readonly searchUrl?: string;
  readonly latestUrl?: string;
  readonly tier?: number;
  readonly nsfw?: boolean;
  readonly deprecated?: boolean;
  readonly enabledByDefault?: boolean;
}

interface XPlayerSourcesManifest {
  readonly schemaVersion?: number;
  readonly name?: string;
  readonly description?: string;
  readonly updatedAt?: string;
  readonly sources?: Array<XPlayerSourceItem>;
}

export function buildRssSearchUrl(template: string, keyword: string): string | undefined {
  const authority: string | undefined = /^https:\/\/[^/?#]+/i.exec(template)?.[0];
  if (authority === undefined || /[{}]/.test(authority)) return undefined;
  try {
    const url: string = template.replace(/\{keyword\}/g, encodeURIComponent(keyword))
      .replace(/\{page\}/g, '1').replace(/[^\x00-\x7f]+/gu, (chunk: string): string => encodeURIComponent(chunk));
    if (/[{}]/.test(url)) return undefined;
    return sanitizeBtTrackerUrl(url, '').length > 0 ? url : undefined;
  } catch (_) {
    return undefined;
  }
}

export function normalizeCustomRssSiteUrl(rawUrl: string): CustomRssSiteUrls | undefined {
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0) return undefined;
  if (trimmed.includes('{keyword}') || trimmed.includes('{page}')) {
    const latest: string | undefined = buildRssSearchUrl(trimmed, '');
    return latest !== undefined ? { searchUrl: trimmed, latestUrl: latest } : undefined;
  }
  const clean: string = sanitizeBtTrackerUrl(trimmed, '');
  if (clean.length === 0) return undefined;
  const host: string = (/^https:\/\/([^/?#:]+)/i.exec(clean)?.[1] ?? '').toLowerCase();
  const isNyaaHost: boolean = host === 'nyaa.si' || host.endsWith('.nyaa.si') ||
    host === 'nyaa.land' || host.endsWith('.nyaa.land');
  if (isNyaaHost) {
    const hasQuery: boolean = clean.includes('?');
    const base: string = !hasQuery && /^https:\/\/[^/?#]+$/i.test(clean) ? clean + '/' : clean;
    const latestUrl: string = /(?:^|[?&])page=rss(?:&|$)/i.test(base) ? base :
      base + (hasQuery ? '&page=rss' : '?page=rss');
    const searchUrl: string = /(?:^|[?&])q=/i.test(latestUrl) ? latestUrl : latestUrl + '&q={keyword}';
    return { searchUrl, latestUrl };
  }
  return { searchUrl: clean, latestUrl: clean };
}

function parseXPlayerSourcesV1(manifest: XPlayerSourcesManifest, subscriptionId: string): ParsedBtSubscription {
  const list: Array<XPlayerSourceItem> = manifest.sources ?? [];
  const rules: Map<string, BtSourceRule> = new Map();
  for (const source of list) {
    if (typeof source?.name !== 'string' || !source.name.trim()) continue;
    const name: string = source.name.trim();
    const description: string = typeof source.description === 'string' ? source.description : '';
    const isRss: boolean = source.type === 'rss';
    const isJson: boolean = source.type === 'json';
    const isStremio: boolean = source.type === 'stremio';
    const isMacCms: boolean = source.type === 'maccms';
    const hasExplicitWebType: boolean = source.type === 'web-selector';
    const hasMissingType: boolean = source.type === undefined ||
      (typeof source.type === 'string' && source.type.trim().length === 0);
    const candidateWebRule: WebSelectorRuleConfig | undefined = (hasExplicitWebType || hasMissingType)
      ? normalizeWebSelectorRule(source as Object) : undefined;
    const isWebSelector: boolean = hasExplicitWebType || (hasMissingType && candidateWebRule !== undefined);
    if (!isRss && !isJson && !isStremio && !isWebSelector && !isMacCms) continue;
    const factoryId: 'rss' | 'json' | 'stremio' | 'web-selector' | 'maccms' = isRss
      ? 'rss' : isJson ? 'json' : isStremio ? 'stremio' : isMacCms ? 'maccms' : 'web-selector';
    const rawAdapter: string | undefined = typeof source.adapter === 'string' ? source.adapter.trim().toLowerCase() : undefined;
    const jsonMapping: BtJsonMapping | undefined = isJson ? normalizeBtJsonMapping(source.mapping) : undefined;
    let jsonAdapter: BtJsonAdapterKind | undefined = isJson && isBtJsonAdapterKind(rawAdapter)
      ? (rawAdapter as BtJsonAdapterKind) : undefined;
    if (isJson && jsonAdapter === undefined && jsonMapping !== undefined) {
      jsonAdapter = 'generic';
    }
    const webRule: WebSelectorRuleConfig | undefined = isWebSelector ? candidateWebRule : undefined;
    const rawSearchUrl: string = typeof source.searchUrl === 'string' ? source.searchUrl.trim() : '';
    const cleanedStremioUrl: string = isStremio ? cleanStremioBaseUrl(rawSearchUrl) : '';
    const normalizedMacCmsUrl: string | undefined = isMacCms ? normalizeMacCmsApiUrl(rawSearchUrl) : undefined;
    const searchUrl: string = isStremio && cleanedStremioUrl.length > 0
      ? cleanedStremioUrl
      : isMacCms && normalizedMacCmsUrl !== undefined
        ? normalizedMacCmsUrl
        : (isWebSelector && webRule !== undefined && rawSearchUrl.length === 0 ? webRule.searchUrl : rawSearchUrl);
    const rawLatest: string | undefined = source.latestUrl;
    const latestUrl: string | undefined = isMacCms
      ? normalizedMacCmsUrl
      : (typeof rawLatest === 'string' ? buildRssSearchUrl(rawLatest.trim(), '') : undefined);
    const tier: number = typeof source.tier === 'number' && Number.isSafeInteger(source.tier) ? source.tier : 0;
    const nsfw: boolean = typeof source.nsfw === 'boolean' ? source.nsfw :
      /nsfw|里站|里番|sukebei|nyaa\[h\]/i.test(name + ' ' + description + ' ' + searchUrl);
    const urlValid: boolean = buildRssSearchUrl(searchUrl, '') !== undefined;
    const supported: boolean = isRss
      ? urlValid
      : isStremio
        ? cleanedStremioUrl.length > 0
        : isMacCms
          ? normalizedMacCmsUrl !== undefined
          : isJson
            ? (urlValid && jsonAdapter !== undefined && (jsonAdapter !== 'generic' || jsonMapping !== undefined))
            : webRule !== undefined;
    const deprecated: boolean = source.deprecated === true;
    const enabled: boolean = supported && !deprecated &&
      (typeof source.enabledByDefault === 'boolean' ? source.enabledByDefault : !nsfw);
    const parsedCategories: Array<BtSourceCategory> = normalizeBtSourceCategories(source.categories);
    const rawId: string = typeof source.id === 'string' ? source.id.trim() : '';
    const id: string = rawId.length > 0
      ? subscriptionId + ':' + rawId
      : (isMacCms && normalizedMacCmsUrl !== undefined
        ? subscriptionId + ':maccms:' + macCmsCanonicalKey(normalizedMacCmsUrl)
        : JSON.stringify([subscriptionId, factoryId, name, searchUrl]));
    const categories: Array<BtSourceCategory> = parsedCategories.length > 0
      ? parsedCategories
      : (isMacCms ? ['anime', 'tv', 'movie'] : inferDefaultBtSourceCategories(rawId, name));
    const rule: BtSourceRule = {
      id,
      subscriptionId,
      name,
      description,
      factoryId,
      searchUrl,
      latestUrl,
      tier,
      nsfw,
      supported,
      enabled,
      deprecated: deprecated ? true : undefined,
      categories,
      jsonAdapter,
      jsonMapping,
      webRule
    };
    rules.set(id, rule);
  }
  const manifestName: string | undefined = typeof manifest.name === 'string' && manifest.name.trim().length > 0 ?
    manifest.name.trim() : undefined;
  return { name: manifestName, rules: Array.from(rules.values()) };
}

function parseAnimekoRules(raw: AnimekoExport | Array<AnimekoSource> | null, subscriptionId: string): Array<BtSourceRule> {
  const list: Array<AnimekoSource> | undefined = Array.isArray(raw) ? raw :
    raw?.exportedMediaSourceDataList?.mediaSources ?? raw?.mediaSources;
  if (!Array.isArray(list)) return [];
  const rules: Map<string, BtSourceRule> = new Map();
  for (const source of list) {
    const kind: string | undefined = source?.factoryId;
    const args: AnimekoArguments | undefined = source?.arguments;
    if ((kind !== 'rss' && kind !== 'web-selector') || typeof args?.name !== 'string' || !args.name.trim()) continue;
    const name: string = args.name.trim();
    const description: string = typeof args.description === 'string' ? args.description : '';
    const searchUrl: string = typeof args.searchConfig?.searchUrl === 'string' ? args.searchConfig.searchUrl.trim() : '';
    const rawLatest: string | undefined = args.searchConfig?.latestUrl;
    const latestUrl: string | undefined = typeof rawLatest === 'string' ? buildRssSearchUrl(rawLatest.trim(), '') : undefined;
    const tier: number = typeof args.tier === 'number' && Number.isSafeInteger(args.tier) ? args.tier : 0;
    const nsfw: boolean = /nsfw|里站|里番|sukebei|nyaa\[h\]/i.test(name + ' ' + description + ' ' + searchUrl);
    const supported: boolean = kind === 'rss' && buildRssSearchUrl(searchUrl, '') !== undefined;
    const id: string = JSON.stringify([subscriptionId, kind, name, searchUrl]);
    rules.set(id, { id, subscriptionId, name, description, factoryId: kind, searchUrl, latestUrl, tier,
      nsfw, supported, enabled: supported && !nsfw, categories: inferDefaultBtSourceCategories('', name) });
  }
  return Array.from(rules.values());
}

export interface KazumiIndexEntry {
  readonly name: string;
  readonly ruleUrl: string;
  readonly version?: string;
  readonly author?: string;
  readonly type?: string;
  readonly description?: string;
  readonly baseUrl?: string;
}

const GITHUB_SEGMENT_RE: RegExp = /^[A-Za-z0-9._\-]+$/;

function pushUniqueUrl(list: Array<string>, url: string): void {
  if (url.length > 0 && list.indexOf(url) < 0) {
    list.push(url);
  }
}

function safeSubPath(raw: string): string | undefined {
  const trimmed: string = raw.replace(/^\/+|\/+$/g, '');
  if (trimmed.length === 0) return '';
  const parts: Array<string> = trimmed.split('/');
  const encoded: Array<string> = [];
  for (const part of parts) {
    if (part.length === 0 || part === '.' || part === '..' || /[\\\x00-\x1f\x7f]/.test(part)) {
      return undefined;
    }
    encoded.push(part);
  }
  return encoded.join('/');
}

export function normalizeKazumiRepoSubscriptionUrls(rawUrl: string): Array<string> {
  const clean: string = sanitizeBtTrackerUrl(rawUrl, '');
  if (clean.length === 0) return [];
  const rawNoQuery: string = rawUrl.trim().split(/[?#]/)[0];
  const hadTrailingSlash: boolean = rawNoQuery.endsWith('/');
  const noQuery: string = clean.split(/[?#]/)[0];
  const candidates: Array<string> = [];

  const ghBlobMatch: RegExpExecArray | null =
    /^https:\/\/github\.com\/([^/]+)\/([^/]+)\/blob\/([^/]+)\/(?:(.+)\/)?index\.json$/i.exec(noQuery);
  if (ghBlobMatch !== null) {
    const owner: string = ghBlobMatch[1];
    const repo: string = ghBlobMatch[2].replace(/\.git$/i, '');
    const branch: string = ghBlobMatch[3];
    const sub: string | undefined = ghBlobMatch[4] !== undefined ? safeSubPath(ghBlobMatch[4]) : '';
    if (GITHUB_SEGMENT_RE.test(owner) && GITHUB_SEGMENT_RE.test(repo) &&
      GITHUB_SEGMENT_RE.test(branch) && sub !== undefined) {
      const prefix: string = sub.length > 0 ? sub + '/' : '';
      pushUniqueUrl(candidates, `https://raw.githubusercontent.com/${owner}/${repo}/${branch}/${prefix}index.json`);
      pushUniqueUrl(candidates, `https://fastly.jsdelivr.net/gh/${owner}/${repo}@${branch}/${prefix}index.json`);
      return candidates;
    }
  }

  const ghTreeMatch: RegExpExecArray | null =
    /^https:\/\/github\.com\/([^/]+)\/([^/]+)\/tree\/([^/]+)(?:\/(.*))?$/i.exec(noQuery);
  if (ghTreeMatch !== null) {
    const owner: string = ghTreeMatch[1];
    const repo: string = ghTreeMatch[2].replace(/\.git$/i, '');
    const branch: string = ghTreeMatch[3];
    const sub: string | undefined = ghTreeMatch[4] !== undefined ? safeSubPath(ghTreeMatch[4]) : '';
    if (GITHUB_SEGMENT_RE.test(owner) && GITHUB_SEGMENT_RE.test(repo) &&
      GITHUB_SEGMENT_RE.test(branch) && sub !== undefined) {
      const prefix: string = sub.length > 0 ? sub + '/' : '';
      pushUniqueUrl(candidates, `https://raw.githubusercontent.com/${owner}/${repo}/${branch}/${prefix}index.json`);
      pushUniqueUrl(candidates, `https://fastly.jsdelivr.net/gh/${owner}/${repo}@${branch}/${prefix}index.json`);
      return candidates;
    }
  }

  const ghRepoMatch: RegExpExecArray | null =
    /^https:\/\/github\.com\/([^/]+)\/([^/]+?)(?:\.git)?\/?$/i.exec(noQuery);
  if (ghRepoMatch !== null) {
    const owner: string = ghRepoMatch[1];
    const repo: string = ghRepoMatch[2];
    if (GITHUB_SEGMENT_RE.test(owner) && GITHUB_SEGMENT_RE.test(repo)) {
      pushUniqueUrl(candidates, `https://raw.githubusercontent.com/${owner}/${repo}/main/index.json`);
      pushUniqueUrl(candidates, `https://fastly.jsdelivr.net/gh/${owner}/${repo}@main/index.json`);
      pushUniqueUrl(candidates, `https://raw.githubusercontent.com/${owner}/${repo}/master/index.json`);
      pushUniqueUrl(candidates, `https://fastly.jsdelivr.net/gh/${owner}/${repo}@master/index.json`);
      return candidates;
    }
  }

  const ghRawMatch: RegExpExecArray | null =
    /^https:\/\/raw\.githubusercontent\.com\/([^/]+)\/([^/]+)\/([^/]+)(?:\/(.*))?$/i.exec(noQuery);
  if (ghRawMatch !== null) {
    const owner: string = ghRawMatch[1];
    const repo: string = ghRawMatch[2];
    const branch: string = ghRawMatch[3];
    const rest: string = (ghRawMatch[4] ?? '').replace(/^\/+/, '');
    if (GITHUB_SEGMENT_RE.test(owner) && GITHUB_SEGMENT_RE.test(repo) && GITHUB_SEGMENT_RE.test(branch)) {
      const isIndex: boolean = /(?:^|\/)index\.json$/i.test(rest);
      const isDir: boolean = rest.length === 0 || rest.endsWith('/');
      if (isIndex || isDir) {
        const rawDir: string = isIndex ? rest.replace(/(?:^|\/)index\.json$/i, '') : rest;
        const sub: string | undefined = safeSubPath(rawDir);
        if (sub !== undefined) {
          const prefix: string = sub.length > 0 ? sub + '/' : '';
          pushUniqueUrl(candidates, `https://raw.githubusercontent.com/${owner}/${repo}/${branch}/${prefix}index.json`);
          pushUniqueUrl(candidates, `https://fastly.jsdelivr.net/gh/${owner}/${repo}@${branch}/${prefix}index.json`);
          return candidates;
        }
      }
    }
  }

  if (/\/index\.json$/i.test(noQuery)) {
    pushUniqueUrl(candidates, clean);
    return candidates;
  }

  if ((noQuery.endsWith('/') || hadTrailingSlash) && !clean.includes('?') && !clean.includes('#')) {
    pushUniqueUrl(candidates, noQuery.replace(/\/+$/, '') + '/index.json');
    return candidates;
  }

  return [];
}

export function normalizeGithubJsonSubscriptionUrls(rawUrl: string): Array<string> {
  const clean: string = sanitizeBtTrackerUrl(rawUrl, '');
  if (clean.length === 0) return [];
  const noQuery: string = clean.split(/[?#]/)[0];
  const candidates: Array<string> = [];

  const ghBlobMatch: RegExpExecArray | null =
    /^https:\/\/github\.com\/([^/]+)\/([^/]+)\/blob\/([^/]+)\/(.+\.json)$/i.exec(noQuery);
  if (ghBlobMatch !== null) {
    const owner: string = ghBlobMatch[1];
    const repo: string = ghBlobMatch[2].replace(/\.git$/i, '');
    const branch: string = ghBlobMatch[3];
    const sub: string | undefined = safeSubPath(ghBlobMatch[4]);
    if (GITHUB_SEGMENT_RE.test(owner) && GITHUB_SEGMENT_RE.test(repo) &&
      GITHUB_SEGMENT_RE.test(branch) && sub !== undefined && sub.length > 0) {
      pushUniqueUrl(candidates, `https://raw.githubusercontent.com/${owner}/${repo}/${branch}/${sub}`);
      pushUniqueUrl(candidates, `https://fastly.jsdelivr.net/gh/${owner}/${repo}@${branch}/${sub}`);
      return candidates;
    }
  }

  const ghRawMatch: RegExpExecArray | null =
    /^https:\/\/raw\.githubusercontent\.com\/([^/]+)\/([^/]+)\/([^/]+)\/(.+\.json)$/i.exec(noQuery);
  if (ghRawMatch !== null) {
    const owner: string = ghRawMatch[1];
    const repo: string = ghRawMatch[2];
    const branch: string = ghRawMatch[3];
    const sub: string | undefined = safeSubPath(ghRawMatch[4]);
    if (GITHUB_SEGMENT_RE.test(owner) && GITHUB_SEGMENT_RE.test(repo) &&
      GITHUB_SEGMENT_RE.test(branch) && sub !== undefined && sub.length > 0) {
      pushUniqueUrl(candidates, `https://raw.githubusercontent.com/${owner}/${repo}/${branch}/${sub}`);
      pushUniqueUrl(candidates, `https://fastly.jsdelivr.net/gh/${owner}/${repo}@${branch}/${sub}`);
      return candidates;
    }
  }

  return [];
}

function resolveKazumiIndexRuleUrl(rec: Record<string, Object>, name: string, baseDir: string): string | undefined {
  const rawUrl: Object | undefined = rec['url'];
  if (typeof rawUrl === 'string' && rawUrl.trim().length > 0) {
    const cleanUrl: string = sanitizeBtTrackerUrl(rawUrl.trim(), '');
    if (cleanUrl.length > 0) return cleanUrl;
  }
  const relKeys: ReadonlyArray<string> = ['fileName', 'file', 'path'];
  for (const key of relKeys) {
    const rawRel: Object | undefined = rec[key];
    if (typeof rawRel === 'string' && rawRel.trim().length > 0) {
      let rel: string = rawRel.trim();
      if (rel.startsWith('/') || rel.includes('\\') || /[\x00-\x1f\x7f]/.test(rel)) {
        return undefined;
      }
      if (rel.startsWith('./')) rel = rel.slice(2);
      const segments: Array<string> = rel.split('/');
      const encoded: Array<string> = [];
      for (const seg of segments) {
        if (seg.length === 0 || seg === '.') continue;
        if (seg === '..') return undefined;
        encoded.push(encodeURIComponent(seg));
      }
      if (encoded.length === 0) return undefined;
      const candidate: string = baseDir + encoded.join('/');
      return sanitizeBtTrackerUrl(candidate, '').length > 0 ? candidate : undefined;
    }
  }
  const fallback: string = baseDir + encodeURIComponent(name) + '.json';
  return sanitizeBtTrackerUrl(fallback, '').length > 0 ? fallback : undefined;
}

export function parseKazumiIndexManifest(rawText: string, indexUrl: string): Array<KazumiIndexEntry> {
  if (utf8ByteLength(rawText) > MAX_BT_SUBSCRIPTION_BYTES) return [];
  const cleanIndexUrl: string = sanitizeBtTrackerUrl(indexUrl, '');
  if (cleanIndexUrl.length === 0) return [];
  const noQuery: string = cleanIndexUrl.split(/[?#]/)[0];
  const lastSlash: number = noQuery.lastIndexOf('/');
  if (lastSlash < 0) return [];
  const baseDir: string = noQuery.slice(0, lastSlash + 1);
  if (!/^https:\/\/[^/?#]+\//i.test(baseDir)) return [];

  let parsed: Object | null = null;
  try {
    parsed = JSON.parse(rawText) as Object | null;
  } catch (_) {
    return [];
  }
  if (parsed === null || parsed === undefined) return [];

  let rawItems: Array<Object> | undefined = undefined;
  if (Array.isArray(parsed)) {
    rawItems = parsed as Array<Object>;
  } else if (typeof parsed === 'object') {
    const rec: Record<string, Object> = parsed as Record<string, Object>;
    if (rec['schemaVersion'] === 1 && Array.isArray(rec['sources'])) {
      return [];
    }
    if (Array.isArray(rec['rules'])) {
      rawItems = rec['rules'] as Array<Object>;
    } else if (Array.isArray(rec['plugins'])) {
      rawItems = rec['plugins'] as Array<Object>;
    } else if (Array.isArray(rec['items'])) {
      rawItems = rec['items'] as Array<Object>;
    }
  }
  if (rawItems === undefined || rawItems.length === 0) return [];

  const result: Array<KazumiIndexEntry> = [];
  const seenUrls: Set<string> = new Set<string>();
  for (const entry of rawItems) {
    if (entry === null || entry === undefined || typeof entry !== 'object' || Array.isArray(entry)) continue;
    const item: Record<string, Object> = entry as Record<string, Object>;
    const rawName: Object | undefined = item['name'];
    if (typeof rawName !== 'string' || rawName.trim().length === 0) continue;
    const hasInlineSearchList: boolean = typeof item['searchList'] === 'string' && item['searchList'].trim().length > 0;
    const hasInlineChapterRoads: boolean = typeof item['chapterRoads'] === 'string' && item['chapterRoads'].trim().length > 0;
    if (hasInlineSearchList || hasInlineChapterRoads) continue;
    const name: string = rawName.trim();
    const ruleUrl: string | undefined = resolveKazumiIndexRuleUrl(item, name, baseDir);
    if (ruleUrl === undefined) continue;
    const dedupeKey: string = ruleUrl.toLowerCase();
    if (seenUrls.has(dedupeKey)) continue;
    seenUrls.add(dedupeKey);
    const version: string | undefined = typeof item['version'] === 'string' && item['version'].trim().length > 0
      ? item['version'].trim()
      : (typeof item['api'] === 'string' && item['api'].trim().length > 0 ? item['api'].trim() : undefined);
    const author: string | undefined = typeof item['author'] === 'string' && item['author'].trim().length > 0
      ? item['author'].trim() : undefined;
    const type: string | undefined = typeof item['type'] === 'string' && item['type'].trim().length > 0
      ? item['type'].trim() : undefined;
    const description: string | undefined = typeof item['description'] === 'string' && item['description'].trim().length > 0
      ? item['description'].trim() : undefined;
    const rawBaseUrl: Object | undefined = item['baseUrl'] ?? item['baseURL'];
    const baseUrl: string | undefined = typeof rawBaseUrl === 'string' && rawBaseUrl.trim().length > 0
      ? rawBaseUrl.trim() : undefined;
    result.push({ name, ruleUrl, version, author, type, description, baseUrl });
  }
  return result;
}

export function parseKazumiRuleObject(raw: Object, subscriptionId: string, indexMeta?: KazumiIndexEntry): BtSourceRule | undefined {
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
  const rec: Record<string, Object> = raw as Record<string, Object>;
  const rawSearchMode: Object | undefined = rec['searchMode'];
  const rawChapterMode: Object | undefined = rec['chapterMode'];
  if (typeof rawSearchMode === 'string' && rawSearchMode.trim().length > 0 && rawSearchMode.trim().toLowerCase() !== 'xpath') {
    return undefined;
  }
  if (typeof rawChapterMode === 'string' && rawChapterMode.trim().length > 0 && rawChapterMode.trim().toLowerCase() !== 'xpath') {
    return undefined;
  }
  const webRule: WebSelectorRuleConfig | undefined = normalizeWebSelectorRule(raw);
  if (webRule === undefined) return undefined;
  const rawName: Object | undefined = rec['name'];
  const name: string = typeof rawName === 'string' && rawName.trim().length > 0
    ? rawName.trim()
    : (indexMeta !== undefined && indexMeta.name.trim().length > 0
      ? indexMeta.name.trim()
      : (webRule.baseUrl.match(/^https?:\/\/([^/?#:]+)/i)?.[1] ?? '网页规则源'));
  const rawDesc: Object | undefined = rec['description'];
  const description: string = typeof rawDesc === 'string' && rawDesc.trim().length > 0
    ? rawDesc.trim()
    : (indexMeta?.description !== undefined && indexMeta.description.trim().length > 0
      ? indexMeta.description.trim()
      : 'Kazumi 兼容网页规则');
  const rawCategories: Object | undefined = rec['categories'];
  const parsedCategories: Array<BtSourceCategory> = Array.isArray(rawCategories)
    ? normalizeBtSourceCategories(rawCategories as Array<string>)
    : [];
  const rawType: string = typeof rec['type'] === 'string' && rec['type'].trim().length > 0
    ? rec['type'].trim().toLowerCase()
    : (indexMeta?.type !== undefined ? indexMeta.type.trim().toLowerCase() : '');
  const typeCategories: Array<BtSourceCategory> = rawType === 'anime'
    ? ['anime']
    : rawType === 'movie'
      ? ['movie']
      : rawType === 'tv' ? ['tv'] : [];
  const inferred: Array<BtSourceCategory> = inferDefaultBtSourceCategories('', name);
  const categories: Array<BtSourceCategory> = parsedCategories.length > 0
    ? parsedCategories
    : (typeCategories.length > 0
      ? typeCategories
      : (inferred.length > 0 && !(inferred.length === 1 && inferred[0] === 'other') ? inferred : ['anime']));
  const rawNsfw: Object | undefined = rec['nsfw'];
  const nsfw: boolean = typeof rawNsfw === 'boolean'
    ? rawNsfw
    : /nsfw|里站|里番|sukebei|nyaa\[h\]/i.test(name + ' ' + description + ' ' + webRule.baseUrl);
  const deprecated: boolean = rec['deprecated'] === true;
  const id: string = JSON.stringify([subscriptionId, 'web-selector', name, webRule.searchUrl]);
  return {
    id,
    subscriptionId,
    name,
    description,
    factoryId: 'web-selector',
    searchUrl: webRule.searchUrl,
    tier: 0,
    nsfw,
    enabled: !nsfw && !deprecated,
    supported: true,
    deprecated: deprecated ? true : undefined,
    categories,
    webRule
  };
}

export function parseImportedSubscriptionPayload(
  rawText: string,
  subscriptionId: string,
  fallbackName?: string
): ParsedBtSubscription {
  if (utf8ByteLength(rawText) > MAX_BT_SUBSCRIPTION_BYTES) return { rules: [] };
  let parsed: Object | null = null;
  try {
    parsed = JSON.parse(rawText) as Object | null;
  } catch (_) {
    return { rules: [] };
  }
  if (parsed === null || parsed === undefined) return { rules: [] };

  if (!Array.isArray(parsed) && typeof parsed === 'object') {
    const manifest: XPlayerSourcesManifest = parsed as XPlayerSourcesManifest;
    if (manifest.schemaVersion === 1 && Array.isArray(manifest.sources)) {
      const result: ParsedBtSubscription = parseXPlayerSourcesV1(manifest, subscriptionId);
      return { name: result.name ?? fallbackName, rules: result.rules };
    }
    const rec: Record<string, Object> = parsed as Record<string, Object>;
    const wrappedRules: Object | undefined = rec['rules'];
    if (Array.isArray(wrappedRules)) {
      const kazumiRules: Array<BtSourceRule> = [];
      for (const entry of wrappedRules as Array<Object>) {
        const rule: BtSourceRule | undefined = parseKazumiRuleObject(entry, subscriptionId);
        if (rule !== undefined) kazumiRules.push(rule);
      }
      if (kazumiRules.length > 0) {
        const rawListName: Object | undefined = rec['name'];
        const listName: string | undefined = typeof rawListName === 'string' && rawListName.trim().length > 0
          ? rawListName.trim() : fallbackName;
        return { name: listName, rules: kazumiRules };
      }
    }
    const singleRule: BtSourceRule | undefined = parseKazumiRuleObject(parsed, subscriptionId);
    if (singleRule !== undefined) {
      return { name: fallbackName ?? singleRule.name, rules: [singleRule] };
    }
    const macCms: MacCmsParsedSubscription = parseMacCmsSubscriptionJson(parsed, subscriptionId, fallbackName);
    if (macCms.rules.length > 0) {
      return { name: macCms.name ?? fallbackName, rules: macCms.rules, notice: macCms.notice };
    }
    return {
      name: fallbackName,
      rules: parseAnimekoRules(parsed as AnimekoExport, subscriptionId)
    };
  }

  if (Array.isArray(parsed)) {
    const kazumiRules: Array<BtSourceRule> = [];
    for (const entry of parsed as Array<Object>) {
      const rule: BtSourceRule | undefined = parseKazumiRuleObject(entry, subscriptionId);
      if (rule !== undefined) kazumiRules.push(rule);
    }
    if (kazumiRules.length > 0) {
      return { name: fallbackName ?? 'Kazumi 规则导入', rules: kazumiRules };
    }
    return {
      name: fallbackName,
      rules: parseAnimekoRules(parsed as Array<AnimekoSource>, subscriptionId)
    };
  }

  return { rules: [] };
}

export function parseBtSubscription(rawText: string, subscriptionId: string): ParsedBtSubscription {
  return parseImportedSubscriptionPayload(rawText, subscriptionId);
}

export function parseAnimekoSubscription(rawJson: string, subscriptionId: string): Array<BtSourceRule> {
  return parseBtSubscription(rawJson, subscriptionId).rules;
}

function builtInDuplicateKey(rule: BtSourceRule): string | undefined {
  if (rule.subscriptionId.length === 0) return rule.id;
  if (rule.factoryId !== 'rss') return undefined;
  const host: string = (/^https:\/\/([^/?#:]+)/i.exec(rule.searchUrl)?.[1] ?? '').toLowerCase();
  const name: string = rule.name.trim().toLowerCase();
  if (host === 'mikanani.me' || host.endsWith('.mikanani.me') || host === 'mikanime.tv' || host.endsWith('.mikanime.tv') ||
    name === '蜜柑计划' || name === 'mikan' || name === 'mikanani') {
    return 'mikan';
  }
  if (host === 'dmhy.org' || host.endsWith('.dmhy.org') || name === '动漫花园' || name === 'dmhy') {
    return 'dmhy';
  }
  return undefined;
}

export function dedupeBtSourceRules(builtIn: ReadonlyArray<BtSourceRule>,
  subscriptionRules: ReadonlyArray<BtSourceRule>): Array<BtSourceRule> {
  const result: Array<BtSourceRule> = [];
  const seenBuiltIn: Set<string> = new Set();
  const seenUrl: Set<string> = new Set();
  const seenName: Set<string> = new Set();
  for (const rule of builtIn) {
    result.push(rule);
    seenBuiltIn.add(rule.id);
    seenName.add(rule.factoryId + ':' + rule.name.trim().toLowerCase());
  }
  for (const rule of subscriptionRules) {
    const builtInKey: string | undefined = builtInDuplicateKey(rule);
    if (builtInKey !== undefined && seenBuiltIn.has(builtInKey)) continue;
    const urlKey: string = rule.searchUrl.trim().toLowerCase();
    const nameKey: string = rule.factoryId + ':' + rule.name.trim().toLowerCase();
    if ((urlKey.length > 0 && seenUrl.has(urlKey)) || seenName.has(nameKey)) continue;
    if (urlKey.length > 0) seenUrl.add(urlKey);
    seenName.add(nameKey);
    result.push(rule);
  }
  return result;
}
