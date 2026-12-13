import { sanitizeBtTrackerUrl } from './TrackerListModel.ts';

export const DEFAULT_ANIMEKO_SUBSCRIPTION_URL: string =
  'https://raw.githubusercontent.com/MajoSissi/animeko-source/main/dist/all.json';
export const CUSTOM_SITE_SUBSCRIPTION_ID: string = '__custom_sites__';
export const MAX_BT_SUBSCRIPTION_BYTES: number = 1024 * 1024;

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

export interface BtSourceRule {
  readonly id: string;
  readonly subscriptionId: string;
  readonly name: string;
  readonly description: string;
  readonly factoryId: 'rss' | 'web-selector';
  readonly searchUrl: string;
  readonly latestUrl?: string;
  readonly tier: number;
  readonly nsfw: boolean;
  readonly enabled: boolean;
  readonly supported: boolean;
}

export interface BtSubscriptionState {
  subscriptions: Array<BtSubscriptionRecord>;
  rules: Array<BtSourceRule>;
  builtInEnabled: Record<string, boolean>;
}

export function decodeBtSubscriptionState(text: string): BtSubscriptionState {
  const state: BtSubscriptionState = { subscriptions: [], rules: [], builtInEnabled: {} };
  let stored: BtSubscriptionState | null;
  try {
    stored = JSON.parse(text) as BtSubscriptionState | null;
  } catch (_) {
    return state;
  }
  if (Array.isArray(stored?.subscriptions)) {
    state.subscriptions = stored.subscriptions.filter((record: BtSubscriptionRecord): boolean =>
      typeof record?.id === 'string' && typeof record.name === 'string' && typeof record.url === 'string' &&
      sanitizeBtTrackerUrl(record.url, '').length > 0 && Number.isFinite(record.updatedMs) &&
      Number.isSafeInteger(record.rssCount) && Number.isSafeInteger(record.webCount));
  }
  if (Array.isArray(stored?.rules)) {
    const ids: Set<string> = new Set(state.subscriptions.map((record: BtSubscriptionRecord): string => record.id));
    state.rules = stored.rules.filter((rule: BtSourceRule): boolean =>
      typeof rule?.id === 'string' && (ids.has(rule.subscriptionId) || rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID) &&
      typeof rule.name === 'string' &&
      typeof rule.description === 'string' && (rule.factoryId === 'rss' || rule.factoryId === 'web-selector') &&
      typeof rule.searchUrl === 'string' && (rule.latestUrl === undefined || typeof rule.latestUrl === 'string') &&
      Number.isSafeInteger(rule.tier) && typeof rule.nsfw === 'boolean' && typeof rule.supported === 'boolean' &&
      typeof rule.enabled === 'boolean' && (!rule.supported ||
        (rule.factoryId === 'rss' && buildRssSearchUrl(rule.searchUrl, '') !== undefined)));
  }
  for (const id of ['mikan', 'dmhy']) {
    const enabled: boolean | undefined = stored?.builtInEnabled?.[id];
    if (typeof enabled === 'boolean') state.builtInEnabled[id] = enabled;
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

export function parseAnimekoSubscription(rawJson: string, subscriptionId: string): Array<BtSourceRule> {
  if (rawJson.length > MAX_BT_SUBSCRIPTION_BYTES) return [];
  try {
    const raw: AnimekoExport | Array<AnimekoSource> | null = JSON.parse(rawJson) as AnimekoExport | Array<AnimekoSource> | null;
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
        nsfw, supported, enabled: supported && !nsfw });
    }
    return Array.from(rules.values());
  } catch (_) {
    return [];
  }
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
