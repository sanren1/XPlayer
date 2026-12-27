import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { fetchBtHttp } from './BtHttp';
import { normalizeStremioAddonUrl } from './BtStremioModel';
import {
  BtJsonAdapterKind, BtJsonMapping, BtSourceCategory, BtSourceRule, BtSubscriptionRecord, BtSubscriptionState,
  CUSTOM_SITE_SUBSCRIPTION_ID, CustomBtSiteOptions, CustomRssSiteUrls,
  DEFAULT_MOVIE_TV_JSON_RULES, DEFAULT_XPLAYER_SUBSCRIPTION_NAME, DEFAULT_XPLAYER_SUBSCRIPTION_URL,
  MAX_BT_SUBSCRIPTION_BYTES, MOVIE_TV_JSON_SEED_VERSION, ParsedBtSubscription, XPLAYER_SUBSCRIPTION_MIRRORS, buildRssSearchUrl,
  decodeBtSubscriptionState, dedupeBtSourceRules, effectiveBtSourceCategories, isBtJsonAdapterKind,
  normalizeBtJsonMapping, normalizeBtSourceCategories, normalizeCustomRssSiteUrl, parseBtSubscription, ruleMatchesCategory
} from './BtSubscriptionModel';
import { sanitizeBtTrackerUrl } from './TrackerListModel';

interface ResolvedCustomSiteConfig {
  readonly urls: CustomRssSiteUrls;
  readonly factoryId: 'rss' | 'json' | 'stremio';
  readonly jsonAdapter?: BtJsonAdapterKind;
  readonly jsonMapping?: BtJsonMapping;
  readonly categories?: Array<BtSourceCategory>;
}

export class BtSubscriptionService {
  private static readonly services: Map<string, BtSubscriptionService> = new Map();
  private readonly path: string;
  private writeTail: Promise<void> = Promise.resolve();
  private seedPending: Promise<void> | undefined = undefined;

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

  async listSubscriptions(): Promise<Array<BtSubscriptionRecord>> {
    await this.ensureDefaultSubscription();
    return (await this.read()).subscriptions;
  }

  async listRules(): Promise<Array<BtSourceRule>> {
    await this.ensureDefaultSubscription();
    await this.ensureMovieTvJsonPresets();
    const state: BtSubscriptionState = await this.read();
    const custom: Array<BtSourceRule> = state.rules
      .filter((rule: BtSourceRule): boolean => rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID)
      .map((rule: BtSourceRule): BtSourceRule => this.withCategories(rule, effectiveBtSourceCategories(rule, state.categoryOverrides)));
    const subscribed: Array<BtSourceRule> = state.rules
      .filter((rule: BtSourceRule): boolean => rule.subscriptionId !== CUSTOM_SITE_SUBSCRIPTION_ID)
      .map((rule: BtSourceRule): BtSourceRule => this.withCategories(rule, effectiveBtSourceCategories(rule, state.categoryOverrides)));
    return dedupeBtSourceRules([], custom.concat(subscribed));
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

  restoreDefaultSubscription(): Promise<void> {
    return this.update(async (state: BtSubscriptionState): Promise<void> => {
      const existingIndex: number = state.subscriptions.findIndex((record: BtSubscriptionRecord): boolean =>
        record.url === DEFAULT_XPLAYER_SUBSCRIPTION_URL);
      if (existingIndex >= 0) {
        const existing: BtSubscriptionRecord = state.subscriptions[existingIndex];
        await this.replaceSubscription(state, existingIndex, existing.name, existing.url);
        state.defaultSeeded = true;
        return;
      }
      const id: string = util.generateRandomUUID();
      const parsed: ParsedBtSubscription = await this.fetchSubscription(DEFAULT_XPLAYER_SUBSCRIPTION_URL, id);
      const name: string = parsed.name ?? DEFAULT_XPLAYER_SUBSCRIPTION_NAME;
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
    const factoryId: 'rss' | 'json' | 'stremio' = options?.factoryId === 'json'
      ? 'json' : options?.factoryId === 'stremio' ? 'stremio' : 'rss';
    let jsonAdapter: BtJsonAdapterKind | undefined = undefined;
    let jsonMapping: BtJsonMapping | undefined = undefined;
    let urls: CustomRssSiteUrls | undefined = undefined;
    if (factoryId === 'stremio') {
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
      categories: normalizedCategories.length > 0 ? normalizedCategories : undefined
    };
  }

  addCustomSite(rawName: string, rawSearchUrl: string, options?: CustomBtSiteOptions): Promise<void> {
    const config = this.resolveCustomSiteConfig(rawSearchUrl, options);
    if (config === undefined) return Promise.reject(new Error('BT_INVALID_URL'));
    const host: string = config.urls.searchUrl.match(/^https:\/\/([^/?#:]+)/i)?.[1] ?? '自定义站点';
    const name: string = rawName.trim() || host;
    const description: string = config.factoryId === 'stremio'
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
        jsonMapping: config.jsonMapping
      });
    });
  }

  updateCustomSite(ruleId: string, rawName: string, rawSearchUrl: string, options?: CustomBtSiteOptions): Promise<void> {
    const config = this.resolveCustomSiteConfig(rawSearchUrl, options);
    if (config === undefined) return Promise.reject(new Error('BT_INVALID_URL'));
    const host: string = config.urls.searchUrl.match(/^https:\/\/([^/?#:]+)/i)?.[1] ?? '自定义站点';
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
        (config.factoryId === 'stremio'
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
        jsonMapping: config.jsonMapping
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
    return (await this.listRules()).filter((rule: BtSourceRule): boolean =>
      rule.supported && rule.enabled &&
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

  setRuleCategories(ruleId: string, categories: Array<BtSourceCategory>): Promise<void> {
    const normalized: Array<BtSourceCategory> = normalizeBtSourceCategories(categories);
    const next: Array<BtSourceCategory> = normalized.length > 0 ? normalized : ['other'];
    return this.update((state: BtSubscriptionState): void => {
      if (state.categoryOverrides === undefined) state.categoryOverrides = {};
      state.categoryOverrides[ruleId] = next;
    });
  }

  addSubscription(rawUrl: string): Promise<void> {
    const url: string = sanitizeBtTrackerUrl(rawUrl, '');
    if (url.length === 0) return Promise.reject(new Error('BT_INVALID_URL'));
    return this.update(async (state: BtSubscriptionState): Promise<void> => {
      if (state.subscriptions.some((record: BtSubscriptionRecord): boolean => record.url === url)) {
        throw new Error('BT_SUBSCRIPTION_EXISTS');
      }
      const id: string = util.generateRandomUUID();
      const parsed: ParsedBtSubscription = await this.fetchSubscription(url, id);
      const fallbackName: string = url === DEFAULT_XPLAYER_SUBSCRIPTION_URL ? DEFAULT_XPLAYER_SUBSCRIPTION_NAME :
        (url.match(/^https:\/\/([^/?]+)/)?.[1] ?? '订阅源');
      const name: string = parsed.name ?? fallbackName;
      state.subscriptions.push(this.record(id, name, url, parsed.rules));
      for (const rule of parsed.rules) state.rules.push(rule);
      if (url === DEFAULT_XPLAYER_SUBSCRIPTION_URL) state.defaultSeeded = true;
    });
  }

  refreshSubscription(id: string): Promise<void> {
    return this.update(async (state: BtSubscriptionState): Promise<void> => {
      const index: number = state.subscriptions.findIndex((record: BtSubscriptionRecord): boolean => record.id === id);
      if (index < 0) return;
      const record: BtSubscriptionRecord = state.subscriptions[index];
      await this.replaceSubscription(state, index, record.name, record.url);
    });
  }

  updateSubscription(id: string, rawUrl: string): Promise<void> {
    const url: string = sanitizeBtTrackerUrl(rawUrl, '');
    if (url.length === 0) return Promise.reject(new Error('BT_INVALID_URL'));
    return this.update(async (state: BtSubscriptionState): Promise<void> => {
      const index: number = state.subscriptions.findIndex((record: BtSubscriptionRecord): boolean => record.id === id);
      if (index < 0) return;
      if (state.subscriptions.some((record: BtSubscriptionRecord): boolean => record.id !== id && record.url === url)) {
        throw new Error('BT_SUBSCRIPTION_EXISTS');
      }
      const fallbackName: string = url === DEFAULT_XPLAYER_SUBSCRIPTION_URL ? DEFAULT_XPLAYER_SUBSCRIPTION_NAME :
        (url.match(/^https:\/\/([^/?]+)/)?.[1] ?? '订阅源');
      await this.replaceSubscription(state, index, fallbackName, url);
    });
  }

  private async replaceSubscription(state: BtSubscriptionState, index: number, fallbackName: string, url: string): Promise<void> {
    const id: string = state.subscriptions[index].id;
    const parsed: ParsedBtSubscription = await this.fetchSubscription(url, id);
    const rules: Array<BtSourceRule> = parsed.rules;
    const name: string = parsed.name ?? fallbackName;
    const previous: Map<string, BtSourceRule> = new Map();
    for (const rule of state.rules) {
      if (rule.subscriptionId === id) previous.set(rule.id, rule);
    }
    state.rules = state.rules.filter((rule: BtSourceRule): boolean => rule.subscriptionId !== id);
    for (const rule of rules) {
      const old: BtSourceRule | undefined = previous.get(rule.id);
      const enabled: boolean = old !== undefined && old.nsfw === rule.nsfw ? old.enabled && rule.supported : rule.enabled;
      state.rules.push(this.withEnabled(rule, enabled));
    }
    state.subscriptions[index] = this.record(id, name, url, rules);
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
      nsfw: rule.nsfw, supported: rule.supported, enabled, categories: rule.categories,
      jsonAdapter: rule.jsonAdapter, jsonMapping: rule.jsonMapping
    };
  }

  private withCategories(rule: BtSourceRule, categories: Array<BtSourceCategory>): BtSourceRule {
    return {
      id: rule.id, subscriptionId: rule.subscriptionId, name: rule.name, description: rule.description,
      factoryId: rule.factoryId, searchUrl: rule.searchUrl, latestUrl: rule.latestUrl, tier: rule.tier,
      nsfw: rule.nsfw, supported: rule.supported, enabled: rule.enabled, categories,
      jsonAdapter: rule.jsonAdapter, jsonMapping: rule.jsonMapping
    };
  }

  private record(id: string, name: string, url: string, rules: ReadonlyArray<BtSourceRule>): BtSubscriptionRecord {
    return { id, name, url, updatedMs: Date.now(),
      rssCount: rules.filter((rule: BtSourceRule): boolean => rule.supported).length,
      webCount: rules.filter((rule: BtSourceRule): boolean => rule.factoryId === 'web-selector').length };
  }

  private async fetchSubscription(url: string, id: string): Promise<ParsedBtSubscription> {
    const candidates: Array<string> = [url];
    if (url === DEFAULT_XPLAYER_SUBSCRIPTION_URL) {
      for (const mirror of XPLAYER_SUBSCRIPTION_MIRRORS) {
        if (candidates.indexOf(mirror) < 0) candidates.push(mirror);
      }
    }
    let lastError: Error | undefined = undefined;
    for (const candidate of candidates) {
      try {
        const data: string | ArrayBuffer = await fetchBtHttp(candidate, http.HttpDataType.STRING, MAX_BT_SUBSCRIPTION_BYTES);
        const parsed: ParsedBtSubscription = typeof data === 'string' ? parseBtSubscription(data, id) : { rules: [] };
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
