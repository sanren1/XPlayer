import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { fetchBtHttp } from './BtHttp';
import { normalizeStremioAddonUrl } from './BtStremioModel';
import {
  BtJsonAdapterKind, BtJsonMapping, BtSourceCategory, BtSourceRule, BtSubscriptionRecord, BtSubscriptionState,
  CUSTOM_SITE_SUBSCRIPTION_ID, CustomBtSiteOptions, CustomRssSiteUrls,
  DEFAULT_MOVIE_TV_JSON_RULES, DEFAULT_XPLAYER_SUBSCRIPTION_NAME, DEFAULT_XPLAYER_SUBSCRIPTION_URL,
  KazumiIndexEntry, LOCAL_SUBSCRIPTION_URL_PREFIX, MAX_BT_SUBSCRIPTION_BYTES, MOVIE_TV_JSON_SEED_VERSION,
  ParsedBtSubscription, XPLAYER_SUBSCRIPTION_MIRRORS, buildRssSearchUrl,
  decodeBtSubscriptionState, dedupeBtSourceRules, effectiveBtSourceCategories, isBtJsonAdapterKind,
  isLocalSubscriptionUrl, normalizeBtJsonMapping, normalizeBtSourceCategories, normalizeCustomRssSiteUrl,
  normalizeGithubJsonSubscriptionUrls, normalizeKazumiRepoSubscriptionUrls, parseBtSubscription,
  parseImportedSubscriptionPayload, parseKazumiIndexManifest, parseKazumiRuleObject, ruleMatchesCategory
} from './BtSubscriptionModel';
import { resolveRelativeHttpUrl } from './HtmlXPathCore';
import { normalizeMacCmsApiUrl } from './MacCmsModel';
import { sanitizeBtTrackerUrl } from './TrackerListModel';
import { isPrivateOrLoopbackHost } from './VodModel';
import { WebSelectorRuleConfig, normalizeWebSelectorRule } from './WebSelectorModel';

interface ResolvedCustomSiteConfig {
  readonly urls: CustomRssSiteUrls;
  readonly factoryId: 'rss' | 'json' | 'stremio' | 'web-selector' | 'maccms';
  readonly jsonAdapter?: BtJsonAdapterKind;
  readonly jsonMapping?: BtJsonMapping;
  readonly webRule?: WebSelectorRuleConfig;
  readonly categories?: Array<BtSourceCategory>;
}

function utf8ByteLengthLocal(raw: string): number {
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

function isStremioHttpCapableLocal(rule: BtSourceRule): boolean {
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

function countOnlineAndBtRules(rules: ReadonlyArray<BtSourceRule>): Array<number> {
  let onlineCount: number = 0;
  let btCount: number = 0;
  for (let i: number = 0; i < rules.length; i++) {
    const rule: BtSourceRule = rules[i];
    if (!rule.supported) continue;
    if (rule.factoryId === 'web-selector' || isStremioHttpCapableLocal(rule) || rule.factoryId === 'maccms') {
      onlineCount += 1;
    }
    if (rule.factoryId === 'rss' || rule.factoryId === 'json' || rule.factoryId === 'stremio') {
      btCount += 1;
    }
  }
  return [onlineCount, btCount];
}

const SUBSCRIPTION_FETCH_TIMEOUT_MS: number = 15000;
const SUBSCRIPTION_MAX_REDIRECTS: number = 3;

function readRedirectLocation(rawHeader: Object | undefined): string | undefined {
  if (rawHeader === undefined || rawHeader === null || typeof rawHeader !== 'object') return undefined;
  const rec: Record<string, Object> = rawHeader as Record<string, Object>;
  const keys: Array<string> = Object.keys(rec);
  for (let i: number = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() === 'location') {
      const val: Object = rec[keys[i]];
      if (typeof val === 'string') return val.trim();
      if (Array.isArray(val) && val.length > 0 && typeof val[0] === 'string') {
        return (val[0] as string).trim();
      }
    }
  }
  return undefined;
}

export interface SubscriptionRefreshAllResult {
  readonly total: number;
  readonly succeeded: number;
  readonly failed: number;
}

export class BtSubscriptionService {
  private static readonly services: Map<string, BtSubscriptionService> = new Map();
  private readonly path: string;
  private writeTail: Promise<void> = Promise.resolve();
  private seedPending: Promise<void> | undefined = undefined;
  private lastNotice: string = '';

  private constructor(cacheDir: string) {
    this.path = cacheDir + '/bt-subscriptions.json';
  }

  static forCache(cacheDir: string): BtSubscriptionService {
    const existing: BtSubscriptionService | undefined = BtSubscriptionService.services.get(cacheDir);
    if (existing !== undefined) return existing;
    const service: BtSubscriptionService = new BtSubscriptionService(cacheDir);
    BtSubscriptionService.services.set(cacheDir, service);
    return service;
  }

  consumeLastNotice(): string {
    const msg: string = this.lastNotice;
    this.lastNotice = '';
    return msg;
  }

  async listSubscriptions(): Promise<Array<BtSubscriptionRecord>> {
    await this.ensureDefaultSubscription();
    const state: BtSubscriptionState = await this.read();
    return state.subscriptions.map((sub: BtSubscriptionRecord): BtSubscriptionRecord => {
      if (sub.onlineCount !== undefined && sub.btCount !== undefined) {
        return sub;
      }
      const subRules: Array<BtSourceRule> = state.rules.filter(
        (rule: BtSourceRule): boolean => rule.subscriptionId === sub.id
      );
      if (subRules.length === 0) {
        return sub;
      }
      const counts: Array<number> = countOnlineAndBtRules(subRules);
      return {
        id: sub.id,
        name: sub.name,
        url: sub.url,
        updatedMs: sub.updatedMs,
        rssCount: sub.rssCount,
        webCount: sub.webCount,
        onlineCount: counts[0],
        btCount: counts[1],
        enabled: sub.enabled
      };
    });
  }

  private disabledSubscriptionIds(state: BtSubscriptionState): Set<string> {
    const disabled: Set<string> = new Set<string>();
    for (const sub of state.subscriptions) {
      if (sub.enabled === false) disabled.add(sub.id);
    }
    return disabled;
  }

  private buildListedRules(state: BtSubscriptionState): Array<BtSourceRule> {
    const custom: Array<BtSourceRule> = state.rules
      .filter((rule: BtSourceRule): boolean => rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID)
      .map((rule: BtSourceRule): BtSourceRule => this.withCategories(rule, effectiveBtSourceCategories(rule, state.categoryOverrides)));
    const subscribed: Array<BtSourceRule> = state.rules
      .filter((rule: BtSourceRule): boolean => rule.subscriptionId !== CUSTOM_SITE_SUBSCRIPTION_ID)
      .map((rule: BtSourceRule): BtSourceRule => this.withCategories(rule, effectiveBtSourceCategories(rule, state.categoryOverrides)));
    return dedupeBtSourceRules([], custom.concat(subscribed));
  }

  async listRules(): Promise<Array<BtSourceRule>> {
    await this.ensureDefaultSubscription();
    const state: BtSubscriptionState = await this.read();
    return this.buildListedRules(state);
  }

  ensureDefaultSubscription(): Promise<void> {
    if (this.seedPending !== undefined) return this.seedPending;
    const task: Promise<void> = this.runDefaultSeed()
      .then(async (): Promise<void> => {
        await this.ensureMovieTvJsonPresets();
      })
      .finally((): void => {
        if (this.seedPending === task) this.seedPending = undefined;
      });
    this.seedPending = task;
    return task;
  }

  private async ensureMovieTvJsonPresets(): Promise<void> {
    let initial: BtSubscriptionState;
    try {
      initial = await this.read();
    } catch (_) {
      return;
    }
    const initialVersion: number = initial.movieTvJsonSeedVersion ?? (initial.movieTvJsonSeeded === true ? 1 : 0);
    if (initialVersion >= MOVIE_TV_JSON_SEED_VERSION) return;
    try {
      await this.update((state: BtSubscriptionState): void => {
        const version: number = state.movieTvJsonSeedVersion ?? (state.movieTvJsonSeeded === true ? 1 : 0);
        if (version >= MOVIE_TV_JSON_SEED_VERSION) return;
        const existingIds: Set<string> = new Set(state.rules.map((rule: BtSourceRule): string => rule.id));
        if (version < 1) {
          for (const preset of DEFAULT_MOVIE_TV_JSON_RULES) {
            if (!existingIds.has(preset.id)) {
              state.rules.push(preset);
              existingIds.add(preset.id);
            }
          }
        } else {
          for (let i: number = 0; i < state.rules.length; i++) {
            const rule: BtSourceRule = state.rules[i];
            if (rule.id === 'preset:yts-movies') {
              const nextSearch: string = rule.searchUrl.replace(/^https:\/\/yts\.(?:mx|lt)\//i, 'https://yts.bz/');
              const nextLatest: string | undefined = rule.latestUrl !== undefined
                ? rule.latestUrl.replace(/^https:\/\/yts\.(?:mx|lt)\//i, 'https://yts.bz/')
                : undefined;
              if (nextSearch !== rule.searchUrl || nextLatest !== rule.latestUrl) {
                state.rules[i] = {
                  id: rule.id, subscriptionId: rule.subscriptionId, name: rule.name, description: rule.description,
                  factoryId: rule.factoryId, searchUrl: nextSearch, latestUrl: nextLatest, tier: rule.tier,
                  nsfw: rule.nsfw, supported: rule.supported, enabled: rule.enabled,
                  categories: rule.categories, jsonAdapter: rule.jsonAdapter, jsonMapping: rule.jsonMapping
                };
              }
            }
            if (version < 5 && rule.id === 'preset:solidtorrents-video' &&
              /^https:\/\/solidtorrents\.to\//i.test(rule.searchUrl)) {
              const nextSearch: string = rule.searchUrl.replace(/^https:\/\/solidtorrents\.to\//i, 'https://bitsearch.eu/');
              state.rules[i] = {
                id: rule.id,
                subscriptionId: rule.subscriptionId,
                name: 'BitSearch (SolidTorrents)',
                description: 'BitSearch / SolidTorrents 公开视频 JSON 源',
                factoryId: rule.factoryId,
                searchUrl: nextSearch,
                latestUrl: rule.latestUrl,
                tier: rule.tier,
                nsfw: rule.nsfw,
                supported: rule.supported,
                enabled: rule.enabled,
                categories: rule.categories,
                jsonAdapter: rule.jsonAdapter,
                jsonMapping: rule.jsonMapping
              };
            }
            if (version < 6 && rule.id === 'preset:torrents-csv' &&
              rule.latestUrl === 'https://torrents-csv.com/service/new') {
              state.rules[i] = {
                id: rule.id,
                subscriptionId: rule.subscriptionId,
                name: rule.name,
                description: rule.description,
                factoryId: rule.factoryId,
                searchUrl: rule.searchUrl,
                latestUrl: undefined,
                tier: rule.tier,
                nsfw: rule.nsfw,
                supported: rule.supported,
                enabled: rule.enabled,
                categories: rule.categories,
                jsonAdapter: rule.jsonAdapter,
                jsonMapping: rule.jsonMapping
              };
            }
          }
          if (version < 2) {
            const v2NewIds: Set<string> = new Set<string>(['preset:apibay-movies', 'preset:apibay-tv', 'preset:apibay-other']);
            for (const preset of DEFAULT_MOVIE_TV_JSON_RULES) {
              if (v2NewIds.has(preset.id) && !existingIds.has(preset.id)) {
                state.rules.push(preset);
                existingIds.add(preset.id);
              }
            }
          }
          if (version < 4) {
            const v4NewIds: Set<string> = new Set<string>([
              'preset:torrentio',
              'preset:solidtorrents-video',
              'preset:torrents-csv'
            ]);
            for (const preset of DEFAULT_MOVIE_TV_JSON_RULES) {
              if (v4NewIds.has(preset.id) && !existingIds.has(preset.id)) {
                state.rules.push(preset);
                existingIds.add(preset.id);
              }
            }
          }
        }
        state.movieTvJsonSeeded = true;
        state.movieTvJsonSeedVersion = MOVIE_TV_JSON_SEED_VERSION;
      });
    } catch (_) {
      // Leave movieTvJsonSeedVersion unchanged so seeding/migration can retry later.
    }
  }

  private async runDefaultSeed(): Promise<void> {
    let initial: BtSubscriptionState;
    try {
      initial = await this.read();
    } catch (_) {
      return;
    }
    if (initial.defaultSeeded === true || initial.subscriptions.length > 0 || initial.rules.length > 0) return;
    const id: string = util.generateRandomUUID();
    let parsed: ParsedBtSubscription;
    try {
      parsed = await this.fetchSubscription(DEFAULT_XPLAYER_SUBSCRIPTION_URL, id);
    } catch (_) {
      return;
    }
    try {
      await this.update((state: BtSubscriptionState): void => {
        if (state.defaultSeeded === true || state.subscriptions.length > 0 || state.rules.length > 0) return;
        const name: string = parsed.name ?? DEFAULT_XPLAYER_SUBSCRIPTION_NAME;
        state.subscriptions.push(this.record(id, name, DEFAULT_XPLAYER_SUBSCRIPTION_URL, parsed.rules));
        for (const rule of parsed.rules) state.rules.push(rule);
        state.defaultSeeded = true;
      });
    } catch (_) {
      // Leave defaultSeeded unset so seeding can retry later.
    }
  }

  async restoreDefaultSubscription(): Promise<void> {
    const initial: BtSubscriptionState = await this.read();
    const initialExistingIndex: number = initial.subscriptions.findIndex((record: BtSubscriptionRecord): boolean =>
      record.url === DEFAULT_XPLAYER_SUBSCRIPTION_URL);
    const id: string = initialExistingIndex >= 0
      ? initial.subscriptions[initialExistingIndex].id
      : util.generateRandomUUID();
    const fallbackName: string = initialExistingIndex >= 0
      ? initial.subscriptions[initialExistingIndex].name
      : DEFAULT_XPLAYER_SUBSCRIPTION_NAME;
    const parsed: ParsedBtSubscription = await this.fetchSubscription(DEFAULT_XPLAYER_SUBSCRIPTION_URL, id);
    await this.update((state: BtSubscriptionState): void => {
      const existingIndex: number = state.subscriptions.findIndex((record: BtSubscriptionRecord): boolean =>
        record.url === DEFAULT_XPLAYER_SUBSCRIPTION_URL);
      if (existingIndex >= 0) {
        const existing: BtSubscriptionRecord = state.subscriptions[existingIndex];
        const remapped: ParsedBtSubscription = existing.id === id
          ? parsed
          : { name: parsed.name, rules: this.remapRuleSubscriptionId(parsed.rules, id, existing.id) };
        this.applyReplacedSubscription(state, existingIndex, existing.name || fallbackName, existing.url, remapped);
        state.defaultSeeded = true;
        return;
      }
      const name: string = parsed.name ?? fallbackName;
      state.subscriptions.push(this.record(id, name, DEFAULT_XPLAYER_SUBSCRIPTION_URL, parsed.rules));
      for (const rule of parsed.rules) state.rules.push(rule);
      state.defaultSeeded = true;
    });
  }

  async listCustomSites(): Promise<Array<BtSourceRule>> {
    const state: BtSubscriptionState = await this.read();
    return state.rules
      .filter((rule: BtSourceRule): boolean => rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID)
      .map((rule: BtSourceRule): BtSourceRule => this.withCategories(rule, effectiveBtSourceCategories(rule, state.categoryOverrides)));
  }

  private resolveCustomSiteConfig(rawSearchUrl: string, options?: CustomBtSiteOptions): ResolvedCustomSiteConfig | undefined {
    const factoryId: 'rss' | 'json' | 'stremio' | 'web-selector' | 'maccms' = options?.factoryId === 'json'
      ? 'json'
      : options?.factoryId === 'stremio'
        ? 'stremio'
        : options?.factoryId === 'maccms'
          ? 'maccms'
          : options?.factoryId === 'web-selector' ? 'web-selector' : 'rss';
    let jsonAdapter: BtJsonAdapterKind | undefined = undefined;
    let jsonMapping: BtJsonMapping | undefined = undefined;
    let webRule: WebSelectorRuleConfig | undefined = undefined;
    let urls: CustomRssSiteUrls | undefined = undefined;
    if (factoryId === 'web-selector') {
      webRule = normalizeWebSelectorRule(options?.webRule as Object | undefined);
      if (webRule === undefined) return undefined;
      urls = { searchUrl: webRule.searchUrl, latestUrl: webRule.baseUrl };
    } else if (factoryId === 'maccms') {
      const normalized: string | undefined = normalizeMacCmsApiUrl(rawSearchUrl);
      urls = normalized !== undefined ? { searchUrl: normalized, latestUrl: normalized } : undefined;
    } else if (factoryId === 'stremio') {
      const normalized: string | undefined = normalizeStremioAddonUrl(rawSearchUrl);
      urls = normalized !== undefined ? { searchUrl: normalized, latestUrl: normalized } : undefined;
    } else if (factoryId === 'json') {
      jsonMapping = normalizeBtJsonMapping(options?.jsonMapping as Object | undefined);
      if (isBtJsonAdapterKind(options?.jsonAdapter)) {
        jsonAdapter = options!.jsonAdapter;
      } else if (jsonMapping !== undefined) {
        jsonAdapter = 'generic';
      } else {
        return undefined;
      }
      if (jsonAdapter === 'generic' && jsonMapping === undefined) return undefined;
      const trimmed: string = rawSearchUrl.trim();
      const latest: string | undefined = buildRssSearchUrl(trimmed, '');
      urls = latest !== undefined ? { searchUrl: trimmed, latestUrl: latest } : undefined;
    } else {
      urls = normalizeCustomRssSiteUrl(rawSearchUrl);
    }
    if (urls === undefined) return undefined;
    const normalizedCategories: Array<BtSourceCategory> = normalizeBtSourceCategories(options?.categories);
    return {
      urls,
      factoryId,
      jsonAdapter,
      jsonMapping,
      webRule,
      categories: normalizedCategories.length > 0 ? normalizedCategories : undefined
    };
  }

  addCustomSite(rawName: string, rawSearchUrl: string, options?: CustomBtSiteOptions): Promise<void> {
    const config = this.resolveCustomSiteConfig(rawSearchUrl, options);
    if (config === undefined) return Promise.reject(new Error('BT_INVALID_URL'));
    const host: string = config.urls.searchUrl.match(/^https?:\/\/([^/?#:]+)/i)?.[1] ?? '自定义站点';
    const name: string = rawName.trim() || host;
    const description: string = config.factoryId === 'web-selector'
      ? '自定义网页规则源'
      : config.factoryId === 'maccms'
        ? '自定义苹果CMS 在线源'
        : config.factoryId === 'stremio'
          ? '自定义 Stremio 插件源'
          : config.factoryId === 'json' ? '自定义 JSON 站点' : '自定义 RSS 站点';
    return this.update((state: BtSubscriptionState): void => {
      const key: string = config.urls.searchUrl.toLowerCase();
      if (state.rules.some((rule: BtSourceRule): boolean =>
        rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID && rule.searchUrl.toLowerCase() === key)) {
        throw new Error('BT_SITE_EXISTS');
      }
      state.rules.push({
        id: 'custom:' + util.generateRandomUUID(),
        subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
        name,
        description,
        factoryId: config.factoryId,
        searchUrl: config.urls.searchUrl,
        latestUrl: config.urls.latestUrl,
        tier: 0,
        nsfw: false,
        supported: true,
        enabled: true,
        categories: config.categories,
        jsonAdapter: config.jsonAdapter,
        jsonMapping: config.jsonMapping,
        webRule: config.webRule
      });
    });
  }

  updateCustomSite(ruleId: string, rawName: string, rawSearchUrl: string, options?: CustomBtSiteOptions): Promise<void> {
    const config = this.resolveCustomSiteConfig(rawSearchUrl, options);
    if (config === undefined) return Promise.reject(new Error('BT_INVALID_URL'));
    const host: string = config.urls.searchUrl.match(/^https?:\/\/([^/?#:]+)/i)?.[1] ?? '自定义站点';
    const name: string = rawName.trim() || host;
    return this.update((state: BtSubscriptionState): void => {
      const index: number = state.rules.findIndex((rule: BtSourceRule): boolean =>
        rule.id === ruleId && rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID);
      if (index < 0) return;
      const key: string = config.urls.searchUrl.toLowerCase();
      if (state.rules.some((rule: BtSourceRule): boolean =>
        rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID && rule.id !== ruleId && rule.searchUrl.toLowerCase() === key)) {
        throw new Error('BT_SITE_EXISTS');
      }
      const prev: BtSourceRule = state.rules[index];
      const categories: Array<BtSourceCategory> | undefined = options?.categories !== undefined
        ? config.categories : prev.categories;
      const description: string = prev.factoryId === config.factoryId ? prev.description :
        (config.factoryId === 'web-selector'
          ? '自定义网页规则源'
          : config.factoryId === 'maccms'
            ? '自定义苹果CMS 在线源'
            : config.factoryId === 'stremio'
              ? '自定义 Stremio 插件源'
              : config.factoryId === 'json' ? '自定义 JSON 站点' : '自定义 RSS 站点');
      state.rules[index] = {
        id: prev.id,
        subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
        name,
        description,
        factoryId: config.factoryId,
        searchUrl: config.urls.searchUrl,
        latestUrl: config.urls.latestUrl,
        tier: prev.tier,
        nsfw: prev.nsfw,
        supported: true,
        enabled: prev.enabled,
        categories,
        jsonAdapter: config.jsonAdapter,
        jsonMapping: config.jsonMapping,
        webRule: config.webRule
      };
      if (options?.categories !== undefined && state.categoryOverrides !== undefined) {
        state.categoryOverrides = this.withoutCategoryOverrides(state.categoryOverrides, new Set<string>([ruleId]));
      }
    });
  }

  removeCustomSite(ruleId: string): Promise<void> {
    return this.update((state: BtSubscriptionState): void => {
      state.rules = state.rules.filter((rule: BtSourceRule): boolean =>
        !(rule.id === ruleId && rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID));
      if (state.categoryOverrides !== undefined && Object.keys(state.categoryOverrides).includes(ruleId)) {
        state.categoryOverrides = this.withoutCategoryOverrides(state.categoryOverrides, new Set<string>([ruleId]));
      }
    });
  }

  async activeRssRules(): Promise<Array<BtSourceRule>> {
    await this.ensureDefaultSubscription();
    const state: BtSubscriptionState = await this.read();
    const disabledSubIds: Set<string> = this.disabledSubscriptionIds(state);
    return this.buildListedRules(state).filter((rule: BtSourceRule): boolean =>
      rule.supported && rule.enabled && !disabledSubIds.has(rule.subscriptionId) &&
      (rule.factoryId === 'rss' || rule.factoryId === 'json' || rule.factoryId === 'stremio'));
  }

  async activeRulesForCategory(category?: BtSourceCategory): Promise<Array<BtSourceRule>> {
    await this.ensureMovieTvJsonPresets();
    const active: Array<BtSourceRule> = await this.activeRssRules();
    if (category === undefined) return active;
    return active.filter((rule: BtSourceRule): boolean => ruleMatchesCategory(rule, category));
  }

  async activeStremioRules(category?: BtSourceCategory): Promise<Array<BtSourceRule>> {
    const active: Array<BtSourceRule> = await this.activeRulesForCategory(category);
    return active.filter((rule: BtSourceRule): boolean => rule.factoryId === 'stremio');
  }

  async activeVodStremioRules(category?: BtSourceCategory): Promise<Array<BtSourceRule>> {
    const active: Array<BtSourceRule> = await this.activeStremioRules(category);
    return active.filter((rule: BtSourceRule): boolean => isStremioHttpCapableLocal(rule));
  }

  async activeWebSelectorRules(category?: BtSourceCategory): Promise<Array<BtSourceRule>> {
    await this.ensureDefaultSubscription();
    const state: BtSubscriptionState = await this.read();
    const disabledSubIds: Set<string> = this.disabledSubscriptionIds(state);
    const active: Array<BtSourceRule> = this.buildListedRules(state).filter((rule: BtSourceRule): boolean =>
      rule.supported && rule.enabled && !disabledSubIds.has(rule.subscriptionId) &&
      rule.factoryId === 'web-selector' && rule.webRule !== undefined);
    if (category === undefined) return active;
    return active.filter((rule: BtSourceRule): boolean => ruleMatchesCategory(rule, category));
  }

  async activeMacCmsRules(category?: BtSourceCategory): Promise<Array<BtSourceRule>> {
    await this.ensureDefaultSubscription();
    const state: BtSubscriptionState = await this.read();
    const disabledSubIds: Set<string> = this.disabledSubscriptionIds(state);
    const active: Array<BtSourceRule> = this.buildListedRules(state).filter((rule: BtSourceRule): boolean =>
      rule.supported && rule.enabled && !disabledSubIds.has(rule.subscriptionId) &&
      rule.factoryId === 'maccms' && normalizeMacCmsApiUrl(rule.searchUrl) !== undefined);
    if (category === undefined) return active;
    return active.filter((rule: BtSourceRule): boolean => ruleMatchesCategory(rule, category));
  }

  async hasEnabledOnlineVodSources(category?: BtSourceCategory): Promise<boolean> {
    const stremio: Array<BtSourceRule> = await this.activeVodStremioRules(category);
    if (stremio.length > 0) return true;
    const webRules: Array<BtSourceRule> = await this.activeWebSelectorRules(category);
    if (webRules.length > 0) return true;
    const macCmsRules: Array<BtSourceRule> = await this.activeMacCmsRules(category);
    return macCmsRules.length > 0;
  }

  setRuleCategories(ruleId: string, categories: Array<BtSourceCategory>): Promise<void> {
    const normalized: Array<BtSourceCategory> = normalizeBtSourceCategories(categories);
    const next: Array<BtSourceCategory> = normalized.length > 0 ? normalized : ['other'];
    return this.update((state: BtSubscriptionState): void => {
      if (state.categoryOverrides === undefined) state.categoryOverrides = {};
      state.categoryOverrides[ruleId] = next;
    });
  }

  private normalizeSubscriptionUrl(rawUrl: string): string {
    const cleaned: string = sanitizeBtTrackerUrl(rawUrl, '');
    if (cleaned.length === 0) return '';
    const kazumiNormalized: Array<string> = normalizeKazumiRepoSubscriptionUrls(cleaned);
    if (kazumiNormalized.length > 0) {
      return kazumiNormalized[0];
    }
    const ghJsonNormalized: Array<string> = typeof normalizeGithubJsonSubscriptionUrls === 'function'
      ? normalizeGithubJsonSubscriptionUrls(cleaned)
      : [];
    if (ghJsonNormalized.length > 0) {
      return ghJsonNormalized[0];
    }
    const rawNoQuery: string = rawUrl.trim().split(/[?#]/)[0];
    if (rawNoQuery.endsWith('/') && !cleaned.includes('?') &&
      !/^https:\/\/(?:github\.com|raw\.githubusercontent\.com)\//i.test(cleaned)) {
      return cleaned.replace(/\/+$/, '') + '/index.json';
    }
    return cleaned;
  }

  private remapRuleSubscriptionId(
    rules: ReadonlyArray<BtSourceRule>,
    oldId: string,
    newId: string
  ): Array<BtSourceRule> {
    const out: Array<BtSourceRule> = [];
    for (const rule of rules) {
      const nextId: string = rule.id.startsWith(oldId + ':')
        ? newId + ':' + rule.id.slice(oldId.length + 1)
        : rule.id.replace(oldId, newId);
      out.push({
        id: nextId,
        subscriptionId: newId,
        name: rule.name,
        description: rule.description,
        factoryId: rule.factoryId,
        searchUrl: rule.searchUrl,
        latestUrl: rule.latestUrl,
        tier: rule.tier,
        nsfw: rule.nsfw,
        supported: rule.supported,
        enabled: rule.enabled,
        deprecated: rule.deprecated,
        categories: rule.categories,
        jsonAdapter: rule.jsonAdapter,
        jsonMapping: rule.jsonMapping,
        webRule: rule.webRule
      });
    }
    return out;
  }

  async addSubscription(rawUrl: string): Promise<void> {
    const url: string = this.normalizeSubscriptionUrl(rawUrl);
    if (url.length === 0) throw new Error('BT_INVALID_URL');
    const initial: BtSubscriptionState = await this.read();
    if (initial.subscriptions.some((record: BtSubscriptionRecord): boolean =>
      record.url === url || this.normalizeSubscriptionUrl(record.url) === url)) {
      throw new Error('BT_SUBSCRIPTION_EXISTS');
    }
    const id: string = util.generateRandomUUID();
    const parsed: ParsedBtSubscription = await this.fetchSubscription(url, id);
    await this.update((state: BtSubscriptionState): void => {
      if (state.subscriptions.some((record: BtSubscriptionRecord): boolean =>
        record.url === url || this.normalizeSubscriptionUrl(record.url) === url)) {
        throw new Error('BT_SUBSCRIPTION_EXISTS');
      }
      const fallbackName: string = this.subscriptionFallbackName(url);
      const name: string = parsed.name ?? fallbackName;
      state.subscriptions.push(this.record(id, name, url, parsed.rules));
      for (const rule of parsed.rules) state.rules.push(rule);
      if (url === DEFAULT_XPLAYER_SUBSCRIPTION_URL) state.defaultSeeded = true;
    });
    this.lastNotice = parsed.notice ?? '';
  }

  importSubscriptionFromText(rawText: string, displayName?: string, sourceTag?: string): Promise<number> {
    if (utf8ByteLengthLocal(rawText) > MAX_BT_SUBSCRIPTION_BYTES) {
      return Promise.reject(new Error('BT_SUBSCRIPTION_TOO_LARGE'));
    }
    const id: string = util.generateRandomUUID();
    const fallbackName: string = displayName !== undefined && displayName.trim().length > 0
      ? displayName.trim()
      : '本地导入规则';
    const parsed: ParsedBtSubscription = parseImportedSubscriptionPayload(rawText, id, fallbackName);
    if (parsed.rules.length === 0) {
      return Promise.reject(new Error('BT_SUBSCRIPTION_INVALID'));
    }
    const safeTag: string = (sourceTag !== undefined && sourceTag.trim().length > 0 ? sourceTag.trim() : id)
      .replace(/[^A-Za-z0-9._\-]/g, '_');
    const url: string = LOCAL_SUBSCRIPTION_URL_PREFIX + safeTag + '-' + id.slice(0, 8);
    const name: string = displayName !== undefined && displayName.trim().length > 0
      ? displayName.trim()
      : (parsed.name ?? fallbackName);
    return this.update((state: BtSubscriptionState): void => {
      state.subscriptions.push(this.record(id, name, url, parsed.rules));
      for (const rule of parsed.rules) state.rules.push(rule);
    }).then((): number => {
      this.lastNotice = parsed.notice ?? '';
      return parsed.rules.filter((rule: BtSourceRule): boolean => rule.supported).length;
    });
  }

  async refreshSubscription(id: string): Promise<void> {
    const initial: BtSubscriptionState = await this.read();
    const initialIndex: number = initial.subscriptions.findIndex((record: BtSubscriptionRecord): boolean => record.id === id);
    if (initialIndex < 0) return;
    const initialRecord: BtSubscriptionRecord = initial.subscriptions[initialIndex];
    if (isLocalSubscriptionUrl(initialRecord.url)) return;
    const parsed: ParsedBtSubscription = await this.fetchSubscription(initialRecord.url, initialRecord.id);
    await this.update((state: BtSubscriptionState): void => {
      const index: number = state.subscriptions.findIndex((record: BtSubscriptionRecord): boolean => record.id === id);
      if (index < 0) return;
      const record: BtSubscriptionRecord = state.subscriptions[index];
      if (isLocalSubscriptionUrl(record.url)) return;
      this.applyReplacedSubscription(state, index, record.name, record.url, parsed);
    });
    this.lastNotice = parsed.notice ?? '';
  }

  async refreshAllSubscriptions(): Promise<SubscriptionRefreshAllResult> {
    const state: BtSubscriptionState = await this.read();
    const remoteSubs: Array<BtSubscriptionRecord> = state.subscriptions.filter(
      (sub: BtSubscriptionRecord): boolean => !isLocalSubscriptionUrl(sub.url)
    );
    let succeeded: number = 0;
    let failed: number = 0;
    for (const sub of remoteSubs) {
      try {
        await this.refreshSubscription(sub.id);
        succeeded += 1;
      } catch (_) {
        failed += 1;
      }
    }
    return { total: remoteSubs.length, succeeded, failed };
  }

  setSubscriptionEnabled(id: string, enabled: boolean): Promise<void> {
    return this.update((state: BtSubscriptionState): void => {
      const index: number = state.subscriptions.findIndex((record: BtSubscriptionRecord): boolean => record.id === id);
      if (index < 0) return;
      const prev: BtSubscriptionRecord = state.subscriptions[index];
      state.subscriptions[index] = {
        id: prev.id,
        name: prev.name,
        url: prev.url,
        updatedMs: prev.updatedMs,
        rssCount: prev.rssCount,
        webCount: prev.webCount,
        onlineCount: prev.onlineCount,
        btCount: prev.btCount,
        enabled
      };
    });
  }

  async updateSubscription(id: string, rawUrl: string): Promise<void> {
    const url: string = this.normalizeSubscriptionUrl(rawUrl);
    if (url.length === 0) throw new Error('BT_INVALID_URL');
    const initial: BtSubscriptionState = await this.read();
    const initialIndex: number = initial.subscriptions.findIndex((record: BtSubscriptionRecord): boolean => record.id === id);
    if (initialIndex < 0) return;
    if (initial.subscriptions.some((record: BtSubscriptionRecord): boolean =>
      record.id !== id && (record.url === url || this.normalizeSubscriptionUrl(record.url) === url))) {
      throw new Error('BT_SUBSCRIPTION_EXISTS');
    }
    const parsed: ParsedBtSubscription = await this.fetchSubscription(url, id);
    await this.update((state: BtSubscriptionState): void => {
      const index: number = state.subscriptions.findIndex((record: BtSubscriptionRecord): boolean => record.id === id);
      if (index < 0) return;
      if (state.subscriptions.some((record: BtSubscriptionRecord): boolean =>
        record.id !== id && (record.url === url || this.normalizeSubscriptionUrl(record.url) === url))) {
        throw new Error('BT_SUBSCRIPTION_EXISTS');
      }
      const fallbackName: string = this.subscriptionFallbackName(url);
      this.applyReplacedSubscription(state, index, fallbackName, url, parsed);
    });
    this.lastNotice = parsed.notice ?? '';
  }

  private applyReplacedSubscription(
    state: BtSubscriptionState,
    index: number,
    fallbackName: string,
    url: string,
    parsed: ParsedBtSubscription
  ): void {
    const id: string = state.subscriptions[index].id;
    const rules: Array<BtSourceRule> = parsed.rules;
    const name: string = parsed.name ?? fallbackName;
    const previous: Map<string, BtSourceRule> = new Map();
    for (const rule of state.rules) {
      if (rule.subscriptionId === id) previous.set(rule.id, rule);
    }
    state.rules = state.rules.filter((rule: BtSourceRule): boolean => rule.subscriptionId !== id);
    const nextIds: Set<string> = new Set();
    for (const rule of rules) {
      nextIds.add(rule.id);
      const old: BtSourceRule | undefined = previous.get(rule.id);
      const enabled: boolean = rule.deprecated === true
        ? false
        : (old !== undefined && old.nsfw === rule.nsfw ? old.enabled && rule.supported : rule.enabled);
      state.rules.push(this.withEnabled(rule, enabled));
    }
    const removedIds: Set<string> = new Set();
    for (const oldId of previous.keys()) {
      if (!nextIds.has(oldId)) removedIds.add(oldId);
    }
    if (state.categoryOverrides !== undefined && removedIds.size > 0) {
      state.categoryOverrides = this.withoutCategoryOverrides(state.categoryOverrides, removedIds);
    }
    const prevEnabled: boolean | undefined = state.subscriptions[index].enabled;
    state.subscriptions[index] = this.record(id, name, url, rules, prevEnabled);
  }

  removeSubscription(id: string): Promise<void> {
    return this.update((state: BtSubscriptionState): void => {
      const removedIds: Set<string> = new Set();
      for (const rule of state.rules) {
        if (rule.subscriptionId === id) removedIds.add(rule.id);
      }
      state.subscriptions = state.subscriptions.filter((record: BtSubscriptionRecord): boolean => record.id !== id);
      state.rules = state.rules.filter((rule: BtSourceRule): boolean => rule.subscriptionId !== id);
      if (state.categoryOverrides !== undefined && removedIds.size > 0) {
        state.categoryOverrides = this.withoutCategoryOverrides(state.categoryOverrides, removedIds);
      }
    });
  }

  setRuleEnabled(ruleId: string, enabled: boolean): Promise<void> {
    return this.update((state: BtSubscriptionState): void => {
      const index: number = state.rules.findIndex((rule: BtSourceRule): boolean => rule.id === ruleId);
      if (index >= 0 && state.rules[index].supported) state.rules[index] = this.withEnabled(state.rules[index], enabled);
    });
  }

  setRulesEnabled(ruleIds: ReadonlyArray<string>, enabled: boolean): Promise<void> {
    if (ruleIds.length === 0) return Promise.resolve();
    const targets: Set<string> = new Set(ruleIds);
    return this.update((state: BtSubscriptionState): void => {
      for (let i: number = 0; i < state.rules.length; i++) {
        const rule: BtSourceRule = state.rules[i];
        if (targets.has(rule.id) && rule.supported) {
          state.rules[i] = this.withEnabled(rule, enabled);
        }
      }
    });
  }

  private withoutCategoryOverrides(
    overrides: Record<string, Array<BtSourceCategory>>,
    removedIds: Set<string>
  ): Record<string, Array<BtSourceCategory>> {
    const next: Record<string, Array<BtSourceCategory>> = {};
    for (const key of Object.keys(overrides)) {
      if (!removedIds.has(key)) next[key] = overrides[key];
    }
    return next;
  }

  private withEnabled(rule: BtSourceRule, enabled: boolean): BtSourceRule {
    return {
      id: rule.id, subscriptionId: rule.subscriptionId, name: rule.name, description: rule.description,
      factoryId: rule.factoryId, searchUrl: rule.searchUrl, latestUrl: rule.latestUrl, tier: rule.tier,
      nsfw: rule.nsfw, supported: rule.supported, enabled, deprecated: rule.deprecated,
      categories: rule.categories,
      jsonAdapter: rule.jsonAdapter, jsonMapping: rule.jsonMapping, webRule: rule.webRule
    };
  }

  private withCategories(rule: BtSourceRule, categories: Array<BtSourceCategory>): BtSourceRule {
    return {
      id: rule.id, subscriptionId: rule.subscriptionId, name: rule.name, description: rule.description,
      factoryId: rule.factoryId, searchUrl: rule.searchUrl, latestUrl: rule.latestUrl, tier: rule.tier,
      nsfw: rule.nsfw, supported: rule.supported, enabled: rule.enabled, deprecated: rule.deprecated,
      categories,
      jsonAdapter: rule.jsonAdapter, jsonMapping: rule.jsonMapping, webRule: rule.webRule
    };
  }

  private record(
    id: string,
    name: string,
    url: string,
    rules: ReadonlyArray<BtSourceRule>,
    enabled?: boolean
  ): BtSubscriptionRecord {
    const counts: Array<number> = countOnlineAndBtRules(rules);
    return {
      id,
      name,
      url,
      updatedMs: Date.now(),
      rssCount: rules.filter((rule: BtSourceRule): boolean => rule.supported).length,
      webCount: rules.filter((rule: BtSourceRule): boolean => rule.factoryId === 'web-selector').length,
      onlineCount: counts[0],
      btCount: counts[1],
      enabled
    };
  }

  private subscriptionFallbackName(url: string): string {
    if (url === DEFAULT_XPLAYER_SUBSCRIPTION_URL) return DEFAULT_XPLAYER_SUBSCRIPTION_NAME;
    const ghMatch: RegExpExecArray | null =
      /^https:\/\/(?:github\.com|raw\.githubusercontent\.com)\/[^/]+\/([^/?#]+?)(?:\.git)?(?:\/|$)/i.exec(url);
    if (ghMatch !== null && ghMatch[1].length > 0) return ghMatch[1];
    const jsdMatch: RegExpExecArray | null =
      /^https:\/\/fastly\.jsdelivr\.net\/gh\/[^/]+\/([^/@?#]+)/i.exec(url);
    if (jsdMatch !== null && jsdMatch[1].length > 0) return jsdMatch[1];
    return url.match(/^https:\/\/([^/?]+)/)?.[1] ?? '订阅源';
  }

  private async fetchKazumiRepoRules(
    entries: ReadonlyArray<KazumiIndexEntry>,
    id: string
  ): Promise<Array<BtSourceRule>> {
    const MAX_KAZUMI_INDEX_RULES: number = 60;
    const limited: ReadonlyArray<KazumiIndexEntry> = entries.slice(0, MAX_KAZUMI_INDEX_RULES);
    const rulesById: Map<string, BtSourceRule> = new Map<string, BtSourceRule>();
    let nextIndex: number = 0;
    const runWorker = async (): Promise<void> => {
      while (nextIndex < limited.length) {
        const entry: KazumiIndexEntry = limited[nextIndex++];
        try {
          const raw: string | ArrayBuffer = await fetchBtHttp(entry.ruleUrl, http.HttpDataType.STRING, MAX_BT_SUBSCRIPTION_BYTES);
          if (typeof raw !== 'string') continue;
          const parsedObj: Object | null = JSON.parse(raw) as Object | null;
          if (parsedObj === null || typeof parsedObj !== 'object' || Array.isArray(parsedObj)) continue;
          const rule: BtSourceRule | undefined = parseKazumiRuleObject(parsedObj, id, entry);
          if (rule !== undefined && !rulesById.has(rule.id)) {
            rulesById.set(rule.id, rule);
          }
        } catch (_) {
          // Single broken rule must not block the rest of the repository index.
        }
      }
    };
    const workerCount: number = Math.min(4, limited.length);
    const workers: Array<Promise<void>> = [];
    for (let i: number = 0; i < workerCount; i++) {
      workers.push(runWorker());
    }
    await Promise.all(workers);
    return Array.from(rulesById.values());
  }

  private async fetchSubscriptionText(rawUrl: string): Promise<string> {
    if (typeof http.createHttp !== 'function') {
      const fallback: string | ArrayBuffer = await fetchBtHttp(rawUrl, http.HttpDataType.STRING, MAX_BT_SUBSCRIPTION_BYTES);
      if (typeof fallback === 'string') return fallback;
      throw new Error('BT_SUBSCRIPTION_INVALID');
    }
    let currentUrl: string = sanitizeBtTrackerUrl(rawUrl, '');
    if (currentUrl.length === 0 || !currentUrl.toLowerCase().startsWith('https://') || isPrivateOrLoopbackHost(currentUrl)) {
      throw new Error('BT_INVALID_URL');
    }
    const deadlineMs: number = Date.now() + SUBSCRIPTION_FETCH_TIMEOUT_MS;
    for (let redirectCount: number = 0; redirectCount <= SUBSCRIPTION_MAX_REDIRECTS; redirectCount++) {
      const remainingMs: number = deadlineMs - Date.now();
      if (remainingMs <= 0) throw new Error('BT_SUBSCRIPTION_TIMEOUT');
      const request: http.HttpRequest = http.createHttp();
      let timer: number = -1;
      try {
        const timedOut: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
          (_resolve, reject): void => {
            timer = setTimeout((): void => reject(new Error('BT_SUBSCRIPTION_TIMEOUT')), remainingMs);
          }
        );
        const requestPromise: Promise<http.HttpResponse> = request.request(currentUrl, {
          method: http.RequestMethod.GET,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: remainingMs,
          readTimeout: remainingMs,
          maxRedirects: 0,
          maxLimit: MAX_BT_SUBSCRIPTION_BYTES,
          usingCache: false,
          usingProxy: true,
          header: {
            'User-Agent': 'XPlayer/1.0 (HarmonyOS)',
            'Accept': 'application/json,text/plain,*/*;q=0.8'
          }
        });
        requestPromise.catch((): void => {});
        const response: http.HttpResponse = await Promise.race([requestPromise, timedOut]);
        const code: number = response.responseCode;
        if (code === 301 || code === 302 || code === 303 || code === 307 || code === 308) {
          if (redirectCount >= SUBSCRIPTION_MAX_REDIRECTS) throw new Error('BT_SUBSCRIPTION_REDIRECT_LIMIT');
          const loc: string | undefined = readRedirectLocation(response.header as Object | undefined);
          if (loc === undefined || loc.length === 0) throw new Error('BT_SUBSCRIPTION_INVALID');
          const resolved: string = resolveRelativeHttpUrl(currentUrl, loc);
          const safeNext: string = sanitizeBtTrackerUrl(resolved, '');
          if (safeNext.length === 0 || !safeNext.toLowerCase().startsWith('https://') || isPrivateOrLoopbackHost(safeNext)) {
            throw new Error('BT_INVALID_URL');
          }
          currentUrl = safeNext;
          continue;
        }
        if (code < 200 || code >= 300) throw new Error('BT_HTTP_' + code);
        if (typeof response.result === 'string') return response.result;
        if (response.result instanceof ArrayBuffer) {
          const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
          return decoder.decodeToString(new Uint8Array(response.result));
        }
        throw new Error('BT_SUBSCRIPTION_INVALID');
      } finally {
        if (timer >= 0) clearTimeout(timer);
        request.destroy();
      }
    }
    throw new Error('BT_SUBSCRIPTION_REDIRECT_LIMIT');
  }

  private async fetchSubscription(url: string, id: string): Promise<ParsedBtSubscription> {
    const kazumiCandidates: Array<string> = normalizeKazumiRepoSubscriptionUrls(url);
    const ghJsonCandidates: Array<string> = kazumiCandidates.length === 0 && typeof normalizeGithubJsonSubscriptionUrls === 'function'
      ? normalizeGithubJsonSubscriptionUrls(url)
      : [];
    const candidates: Array<string> = kazumiCandidates.length > 0
      ? kazumiCandidates.slice()
      : ghJsonCandidates.length > 0 ? ghJsonCandidates.slice() : [url];
    if (kazumiCandidates.length === 0 && url === DEFAULT_XPLAYER_SUBSCRIPTION_URL) {
      for (const mirror of XPLAYER_SUBSCRIPTION_MIRRORS) {
        if (candidates.indexOf(mirror) < 0) candidates.push(mirror);
      }
    }
    let lastError: Error | undefined = undefined;
    for (const candidate of candidates) {
      try {
        const data: string = await this.fetchSubscriptionText(candidate);
        const indexEntries: Array<KazumiIndexEntry> = parseKazumiIndexManifest(data, candidate);
        if (indexEntries.length > 0) {
          const rules: Array<BtSourceRule> = await this.fetchKazumiRepoRules(indexEntries, id);
          if (rules.length > 0) {
            return { name: this.subscriptionFallbackName(candidate), rules };
          }
          lastError = new Error('BT_SUBSCRIPTION_INVALID');
          continue;
        }
        const parsed: ParsedBtSubscription = parseBtSubscription(data, id);
        if (parsed.rules.length > 0) return parsed;
        lastError = new Error('BT_SUBSCRIPTION_INVALID');
      } catch (error) {
        lastError = error instanceof Error ? error : new Error('BT_SUBSCRIPTION_INVALID');
      }
    }
    throw lastError ?? new Error('BT_SUBSCRIPTION_INVALID');
  }

  private async read(): Promise<BtSubscriptionState> {
    if (!(await fs.access(this.path))) {
      return {
        subscriptions: [],
        rules: [],
        builtInEnabled: {},
        defaultSeeded: false,
        movieTvJsonSeeded: false,
        movieTvJsonSeedVersion: 0,
        categoryOverrides: {}
      };
    }
    return decodeBtSubscriptionState(await fs.readText(this.path));
  }

  private update(change: (state: BtSubscriptionState) => void | Promise<void>): Promise<void> {
    const next: Promise<void> = this.writeTail.then(async (): Promise<void> => {
      const state: BtSubscriptionState = await this.read();
      await change(state);
      const part: string = this.path + '.part';
      try {
        const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        try {
          await fs.write(file.fd, JSON.stringify(state));
        } finally {
          await fs.close(file);
        }
        await fs.rename(part, this.path);
        AppStorage.setOrCreate('btSourcesRevision', (AppStorage.get<number>('btSourcesRevision') ?? 0) + 1);
      } catch (error) {
        await fs.unlink(part).catch((): void => {});
        throw error as Error;
      }
    });
    this.writeTail = next.catch((): void => {});
    return next;
  }
}
