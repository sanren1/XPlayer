import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { fetchBtHttp } from './BtHttp';
import {
  BtSourceRule, BtSubscriptionRecord, BtSubscriptionState, CUSTOM_SITE_SUBSCRIPTION_ID, CustomRssSiteUrls,
  DEFAULT_ANIMEKO_SUBSCRIPTION_URL, MAX_BT_SUBSCRIPTION_BYTES, decodeBtSubscriptionState, dedupeBtSourceRules,
  normalizeCustomRssSiteUrl, parseAnimekoSubscription
} from './BtSubscriptionModel';
import { sanitizeBtTrackerUrl } from './TrackerListModel';

export class BtSubscriptionService {
  private static readonly services: Map<string, BtSubscriptionService> = new Map();
  private readonly path: string;
  private writeTail: Promise<void> = Promise.resolve();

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
    return (await this.read()).subscriptions;
  }

  async listRules(): Promise<Array<BtSourceRule>> {
    const state: BtSubscriptionState = await this.read();
    const custom: Array<BtSourceRule> = state.rules.filter((rule: BtSourceRule): boolean => rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID);
    const subscribed: Array<BtSourceRule> = state.rules.filter((rule: BtSourceRule): boolean => rule.subscriptionId !== CUSTOM_SITE_SUBSCRIPTION_ID);
    return dedupeBtSourceRules(
      [this.builtInRule(state, 'mikan', '蜜柑计划'), this.builtInRule(state, 'dmhy', '动漫花园')],
      custom.concat(subscribed)
    );
  }

  async listCustomSites(): Promise<Array<BtSourceRule>> {
    return (await this.read()).rules.filter((rule: BtSourceRule): boolean => rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID);
  }

  addCustomSite(rawName: string, rawSearchUrl: string): Promise<void> {
    const urls: CustomRssSiteUrls | undefined = normalizeCustomRssSiteUrl(rawSearchUrl);
    if (urls === undefined) return Promise.reject(new Error('BT_INVALID_URL'));
    const host: string = urls.searchUrl.match(/^https:\/\/([^/?#:]+)/i)?.[1] ?? '自定义站点';
    const name: string = rawName.trim() || host;
    return this.update((state: BtSubscriptionState): void => {
      const key: string = urls.searchUrl.toLowerCase();
      if (state.rules.some((rule: BtSourceRule): boolean =>
        rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID && rule.searchUrl.toLowerCase() === key)) {
        throw new Error('BT_SITE_EXISTS');
      }
      state.rules.push({
        id: 'custom:' + util.generateRandomUUID(),
        subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
        name,
        description: '自定义 RSS 站点',
        factoryId: 'rss',
        searchUrl: urls.searchUrl,
        latestUrl: urls.latestUrl,
        tier: 0,
        nsfw: false,
        supported: true,
        enabled: true
      });
    });
  }

  updateCustomSite(ruleId: string, rawName: string, rawSearchUrl: string): Promise<void> {
    const urls: CustomRssSiteUrls | undefined = normalizeCustomRssSiteUrl(rawSearchUrl);
    if (urls === undefined) return Promise.reject(new Error('BT_INVALID_URL'));
    const host: string = urls.searchUrl.match(/^https:\/\/([^/?#:]+)/i)?.[1] ?? '自定义站点';
    const name: string = rawName.trim() || host;
    return this.update((state: BtSubscriptionState): void => {
      const index: number = state.rules.findIndex((rule: BtSourceRule): boolean =>
        rule.id === ruleId && rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID);
      if (index < 0) return;
      const key: string = urls.searchUrl.toLowerCase();
      if (state.rules.some((rule: BtSourceRule): boolean =>
        rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID && rule.id !== ruleId && rule.searchUrl.toLowerCase() === key)) {
        throw new Error('BT_SITE_EXISTS');
      }
      const prev: BtSourceRule = state.rules[index];
      state.rules[index] = {
        id: prev.id,
        subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
        name,
        description: prev.description,
        factoryId: 'rss',
        searchUrl: urls.searchUrl,
        latestUrl: urls.latestUrl,
        tier: prev.tier,
        nsfw: prev.nsfw,
        supported: true,
        enabled: prev.enabled
      };
    });
  }

  removeCustomSite(ruleId: string): Promise<void> {
    return this.update((state: BtSubscriptionState): void => {
      state.rules = state.rules.filter((rule: BtSourceRule): boolean =>
        !(rule.id === ruleId && rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID));
    });
  }

  async activeRssRules(): Promise<Array<BtSourceRule>> {
    return (await this.listRules()).filter((rule: BtSourceRule): boolean => rule.supported && rule.enabled);
  }

  addSubscription(rawUrl: string): Promise<void> {
    const url: string = sanitizeBtTrackerUrl(rawUrl, '');
    if (url.length === 0) return Promise.reject(new Error('BT_INVALID_URL'));
    return this.update(async (state: BtSubscriptionState): Promise<void> => {
      if (state.subscriptions.some((record: BtSubscriptionRecord): boolean => record.url === url)) {
        throw new Error('BT_SUBSCRIPTION_EXISTS');
      }
      const id: string = util.generateRandomUUID();
      const rules: Array<BtSourceRule> = await this.fetchRules(url, id);
      const name: string = url === DEFAULT_ANIMEKO_SUBSCRIPTION_URL ? 'Animeko 社区源' :
        (url.match(/^https:\/\/([^/?]+)/)?.[1] ?? '订阅源');
      state.subscriptions.push(this.record(id, name, url, rules));
      state.rules.push(...rules);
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
      const name: string = url === DEFAULT_ANIMEKO_SUBSCRIPTION_URL ? 'Animeko 社区源' :
        (url.match(/^https:\/\/([^/?]+)/)?.[1] ?? '订阅源');
      await this.replaceSubscription(state, index, name, url);
    });
  }

  private async replaceSubscription(state: BtSubscriptionState, index: number, name: string, url: string): Promise<void> {
    const id: string = state.subscriptions[index].id;
    const rules: Array<BtSourceRule> = await this.fetchRules(url, id);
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
      state.subscriptions = state.subscriptions.filter((record: BtSubscriptionRecord): boolean => record.id !== id);
      state.rules = state.rules.filter((rule: BtSourceRule): boolean => rule.subscriptionId !== id);
    });
  }

  setRuleEnabled(ruleId: string, enabled: boolean): Promise<void> {
    return this.update((state: BtSubscriptionState): void => {
      if (ruleId === 'mikan' || ruleId === 'dmhy') {
        state.builtInEnabled[ruleId] = enabled;
      } else {
        const index: number = state.rules.findIndex((rule: BtSourceRule): boolean => rule.id === ruleId);
        if (index >= 0 && state.rules[index].supported) state.rules[index] = this.withEnabled(state.rules[index], enabled);
      }
    });
  }

  private builtInRule(state: BtSubscriptionState, id: string, name: string): BtSourceRule {
    return { id, subscriptionId: '', name, description: '', factoryId: 'rss', searchUrl: '',
      tier: 0, nsfw: false, supported: true, enabled: state.builtInEnabled[id] ?? true };
  }

  private withEnabled(rule: BtSourceRule, enabled: boolean): BtSourceRule {
    return { id: rule.id, subscriptionId: rule.subscriptionId, name: rule.name, description: rule.description,
      factoryId: rule.factoryId, searchUrl: rule.searchUrl, latestUrl: rule.latestUrl, tier: rule.tier,
      nsfw: rule.nsfw, supported: rule.supported, enabled };
  }

  private record(id: string, name: string, url: string, rules: ReadonlyArray<BtSourceRule>): BtSubscriptionRecord {
    return { id, name, url, updatedMs: Date.now(),
      rssCount: rules.filter((rule: BtSourceRule): boolean => rule.supported).length,
      webCount: rules.filter((rule: BtSourceRule): boolean => rule.factoryId === 'web-selector').length };
  }

  private async fetchRules(url: string, id: string): Promise<Array<BtSourceRule>> {
    const data: string | ArrayBuffer = await fetchBtHttp(url, http.HttpDataType.STRING, MAX_BT_SUBSCRIPTION_BYTES);
    const rules: Array<BtSourceRule> = typeof data === 'string' ? parseAnimekoSubscription(data, id) : [];
    if (rules.length === 0) throw new Error('BT_SUBSCRIPTION_INVALID');
    return rules;
  }

  private async read(): Promise<BtSubscriptionState> {
    if (!(await fs.access(this.path))) return { subscriptions: [], rules: [], builtInEnabled: {} };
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
