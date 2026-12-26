import { sanitizeBtTrackerUrl } from './TrackerListModel.ts';

export const DEFAULT_XPLAYER_SUBSCRIPTION_URL: string =
  'https://raw.githubusercontent.com/sanren1/XPlayer-Sources/main/dist/sources.json';
export const XPLAYER_SUBSCRIPTION_MIRRORS: ReadonlyArray<string> = [
  'https://fastly.jsdelivr.net/gh/sanren1/XPlayer-Sources@main/dist/sources.json'
];
export const DEFAULT_XPLAYER_SUBSCRIPTION_NAME: string = 'XPlayer 官方订阅源';
export const CUSTOM_SITE_SUBSCRIPTION_ID: string = '__custom_sites__';
export const MAX_BT_SUBSCRIPTION_BYTES: number = 1024 * 1024;

export const MOVIE_TV_JSON_SEED_VERSION: number = 5;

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
    latestUrl: 'https://torrents-csv.com/service/new',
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
  readonly factoryId?: 'rss' | 'json' | 'stremio';
  readonly jsonAdapter?: BtJsonAdapterKind;
  readonly jsonMapping?: BtJsonMapping;
  readonly categories?: Array<BtSourceCategory>;
}

export interface BtSourceRule {
  readonly id: string;
  readonly subscriptionId: string;
  readonly name: string;
  readonly description: string;
  readonly factoryId: 'rss' | 'json' | 'stremio' | 'web-selector';
  readonly searchUrl: string;
  readonly latestUrl?: string;
  readonly tier: number;
  readonly nsfw: boolean;
  readonly enabled: boolean;
  readonly supported: boolean;
  readonly categories?: Array<BtSourceCategory>;
  readonly jsonAdapter?: BtJsonAdapterKind;
  readonly jsonMapping?: BtJsonMapping;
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
  const searchUrl: string = rule.factoryId === 'stremio'
    ? (cleanStremioBaseUrl(rule.searchUrl) || rule.searchUrl)
    : rule.searchUrl;
  if (categories.length === 0 && jsonAdapter === rule.jsonAdapter &&
    jsonMapping === rule.jsonMapping && searchUrl === rule.searchUrl) {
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
    categories: categories.length > 0 ? categories : undefined,
    jsonAdapter,
    jsonMapping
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
      sanitizeBtTrackerUrl(record.url, '').length > 0 && Number.isFinite(record.updatedMs) &&
      Number.isSafeInteger(record.rssCount) && Number.isSafeInteger(record.webCount));
  }
  if (Array.isArray(stored?.rules)) {
    const ids: Set<string> = new Set(state.subscriptions.map((record: BtSubscriptionRecord): string => record.id));
    state.rules = stored.rules.filter((rule: BtSourceRule): boolean => {
      if (typeof rule?.id !== 'string' ||
        !(ids.has(rule.subscriptionId) || rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID) ||
        typeof rule.name !== 'string' ||
        typeof rule.description !== 'string' ||
        (rule.factoryId !== 'rss' && rule.factoryId !== 'json' &&
          rule.factoryId !== 'stremio' && rule.factoryId !== 'web-selector') ||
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
  readonly categories?: Array<string>;
  readonly searchUrl?: string;
  readonly latestUrl?: string;
  readonly tier?: number;
  readonly nsfw?: boolean;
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
    const factoryId: 'rss' | 'json' | 'stremio' | 'web-selector' = isRss
      ? 'rss' : isJson ? 'json' : isStremio ? 'stremio' : 'web-selector';
    const rawAdapter: string | undefined = typeof source.adapter === 'string' ? source.adapter.trim().toLowerCase() : undefined;
    const jsonMapping: BtJsonMapping | undefined = isJson ? normalizeBtJsonMapping(source.mapping) : undefined;
    let jsonAdapter: BtJsonAdapterKind | undefined = isJson && isBtJsonAdapterKind(rawAdapter)
      ? (rawAdapter as BtJsonAdapterKind) : undefined;
    if (isJson && jsonAdapter === undefined && jsonMapping !== undefined) {
      jsonAdapter = 'generic';
    }
    const rawSearchUrl: string = typeof source.searchUrl === 'string' ? source.searchUrl.trim() : '';
    const cleanedStremioUrl: string = isStremio ? cleanStremioBaseUrl(rawSearchUrl) : '';
    const searchUrl: string = isStremio && cleanedStremioUrl.length > 0 ? cleanedStremioUrl : rawSearchUrl;
    const rawLatest: string | undefined = source.latestUrl;
    const latestUrl: string | undefined = typeof rawLatest === 'string' ? buildRssSearchUrl(rawLatest.trim(), '') : undefined;
    const tier: number = typeof source.tier === 'number' && Number.isSafeInteger(source.tier) ? source.tier : 0;
    const nsfw: boolean = typeof source.nsfw === 'boolean' ? source.nsfw :
      /nsfw|里站|里番|sukebei|nyaa\[h\]/i.test(name + ' ' + description + ' ' + searchUrl);
    const urlValid: boolean = buildRssSearchUrl(searchUrl, '') !== undefined;
    const supported: boolean = isRss
      ? urlValid
      : isStremio
        ? cleanedStremioUrl.length > 0
        : isJson
          ? (urlValid && jsonAdapter !== undefined && (jsonAdapter !== 'generic' || jsonMapping !== undefined))
          : false;
    const enabled: boolean = supported && (typeof source.enabledByDefault === 'boolean' ? source.enabledByDefault : !nsfw);
    const parsedCategories: Array<BtSourceCategory> = normalizeBtSourceCategories(source.categories);
    const rawId: string = typeof source.id === 'string' ? source.id.trim() : '';
    const id: string = rawId.length > 0 ?
      subscriptionId + ':' + rawId :
      JSON.stringify([subscriptionId, factoryId, name, searchUrl]);
    const categories: Array<BtSourceCategory> = parsedCategories.length > 0
      ? parsedCategories
      : inferDefaultBtSourceCategories(rawId, name);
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
      categories,
      jsonAdapter,
      jsonMapping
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

export function parseBtSubscription(rawText: string, subscriptionId: string): ParsedBtSubscription {
  if (rawText.length > MAX_BT_SUBSCRIPTION_BYTES) return { rules: [] };
  try {
    const parsed: XPlayerSourcesManifest | AnimekoExport | Array<AnimekoSource> | null =
      JSON.parse(rawText) as XPlayerSourcesManifest | AnimekoExport | Array<AnimekoSource> | null;
    if (parsed !== null && !Array.isArray(parsed)) {
      const manifest: XPlayerSourcesManifest = parsed as XPlayerSourcesManifest;
      if (manifest.schemaVersion === 1 && Array.isArray(manifest.sources)) {
        return parseXPlayerSourcesV1(manifest, subscriptionId);
      }
    }
    return { rules: parseAnimekoRules(parsed as AnimekoExport | Array<AnimekoSource> | null, subscriptionId) };
  } catch (_) {
    return { rules: [] };
  }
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
