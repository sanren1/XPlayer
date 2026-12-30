import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import {
  CUSTOM_SITE_SUBSCRIPTION_ID,
  DEFAULT_MOVIE_TV_JSON_RULES,
  DEFAULT_XPLAYER_SUBSCRIPTION_NAME,
  DEFAULT_XPLAYER_SUBSCRIPTION_URL,
  LOCAL_SUBSCRIPTION_URL_PREFIX,
  MAX_BT_SUBSCRIPTION_BYTES,
  MOVIE_TV_JSON_SEED_VERSION,
  XPLAYER_SUBSCRIPTION_MIRRORS,
  buildRssSearchUrl,
  decodeBtSubscriptionState,
  dedupeBtSourceRules,
  effectiveBtSourceCategories,
  isBtJsonAdapterKind,
  isLocalSubscriptionUrl,
  isSubscriptionEnabled,
  normalizeBtJsonMapping,
  normalizeBtSourceCategories,
  normalizeCustomRssSiteUrl,
  normalizeGithubJsonSubscriptionUrls,
  normalizeKazumiRepoSubscriptionUrls,
  parseBtSubscription,
  parseImportedSubscriptionPayload,
  parseKazumiIndexManifest,
  parseKazumiRuleObject,
  ruleMatchesCategory
} from '../entry/src/main/ets/media/BtSubscriptionModel.ts';
import { normalizeStremioAddonUrl } from '../entry/src/main/ets/media/BtStremioModel.ts';
import { normalizeMacCmsApiUrl } from '../entry/src/main/ets/media/MacCmsModel.ts';
import { sanitizeBtTrackerUrl } from '../entry/src/main/ets/media/TrackerListModel.ts';
import { normalizeWebSelectorRule } from '../entry/src/main/ets/media/WebSelectorModel.ts';

const read = (rel) => readFileSync(new URL(`../${rel}`, import.meta.url), 'utf8');
const HTTPS = 'https' + '://';

// 1. Model compatibility: missing enabled => enabled, explicit false persisted, non-boolean rejected.
assert.equal(isSubscriptionEnabled(undefined), true);
assert.equal(isSubscriptionEnabled({ id: 'a', name: 'A', url: `${HTTPS}a.local/s.json`, updatedMs: 1, rssCount: 1, webCount: 0 }), true);
assert.equal(isSubscriptionEnabled({ id: 'a', name: 'A', url: `${HTTPS}a.local/s.json`, updatedMs: 1, rssCount: 1, webCount: 0, enabled: true }), true);
assert.equal(isSubscriptionEnabled({ id: 'a', name: 'A', url: `${HTTPS}a.local/s.json`, updatedMs: 1, rssCount: 1, webCount: 0, enabled: false }), false);

const decoded = decodeBtSubscriptionState(JSON.stringify({
  subscriptions: [
    { id: 'legacy', name: 'Legacy', url: `${HTTPS}legacy.local/s.json`, updatedMs: 1, rssCount: 1, webCount: 0 },
    { id: 'off', name: 'Off', url: `${HTTPS}off.local/s.json`, updatedMs: 2, rssCount: 1, webCount: 0, enabled: false },
    { id: 'bad', name: 'Bad', url: `${HTTPS}bad.local/s.json`, updatedMs: 3, rssCount: 1, webCount: 0, enabled: 'yes' }
  ],
  rules: [],
  builtInEnabled: {},
  defaultSeeded: true,
  movieTvJsonSeedVersion: MOVIE_TV_JSON_SEED_VERSION
}));
assert.equal(decoded.subscriptions.length, 2);
assert.equal(isSubscriptionEnabled(decoded.subscriptions[0]), true);
assert.equal(decoded.subscriptions[1].id, 'off');
assert.equal(decoded.subscriptions[1].enabled, false);
assert.equal(isSubscriptionEnabled(decoded.subscriptions[1]), false);

// 2. Service runtime test: disable isolation, rule memory preservation, refresh preserves enabled, refreshAll skips local & tolerates failure.
const subOkUrl = `${HTTPS}ok.local/sources.json`;
const subFailUrl = `${HTTPS}fail.local/sources.json`;
const subLocalUrl = `${LOCAL_SUBSCRIPTION_URL_PREFIX}manual-1`;
const remoteManifestOk = {
  schemaVersion: 1,
  name: 'OK Sub',
  sources: [
    { id: 'rss-1', name: 'OK RSS', type: 'rss', searchUrl: `${HTTPS}rss.ok.local/search?q={keyword}`, enabledByDefault: true },
    { id: 'mac-1', name: 'OK MacCMS', type: 'maccms', searchUrl: `${HTTPS}mac.ok.local/api.php/provide/vod`, enabledByDefault: true },
    {
      id: 'web-1',
      name: 'OK Web',
      type: 'web-selector',
      baseURL: `${HTTPS}web.ok.local`,
      searchURL: `${HTTPS}web.ok.local/s?q=@keyword`,
      searchList: '//li',
      searchName: './a',
      searchResult: './a/@href',
      chapterRoads: '//div',
      chapterResult: './a',
      enabledByDefault: true
    }
  ]
};
const parsedOk = parseBtSubscription(JSON.stringify(remoteManifestOk), 'sub-ok');
let storeText = JSON.stringify({
  subscriptions: [
    { id: 'sub-ok', name: 'OK Sub', url: subOkUrl, updatedMs: 1, rssCount: 3, webCount: 1 },
    { id: 'sub-fail', name: 'Fail Sub', url: subFailUrl, updatedMs: 1, rssCount: 1, webCount: 0 },
    { id: 'sub-local', name: 'Local Sub', url: subLocalUrl, updatedMs: 1, rssCount: 0, webCount: 0 }
  ],
  rules: [
    ...parsedOk.rules,
    {
      id: 'custom:rss-1',
      subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
      name: 'Custom RSS',
      description: '',
      factoryId: 'rss',
      searchUrl: `${HTTPS}custom.rss.local/?q={keyword}`,
      tier: 0,
      nsfw: false,
      enabled: true,
      supported: true,
      categories: ['anime']
    }
  ],
  builtInEnabled: {},
  defaultSeeded: true,
  movieTvJsonSeeded: true,
  movieTvJsonSeedVersion: MOVIE_TV_JSON_SEED_VERSION,
  categoryOverrides: {}
});
let pendingText = '';
let uuidSeq = 0;
const fetchedUrls = [];
const serviceSrc = read('entry/src/main/ets/media/BtSubscriptionService.ets')
  .replace(/^import[\s\S]*?;\s*$/gm, '')
  .replace(/^export /gm, '') + '\nBtSubscriptionService';

const BtSubscriptionService = runInNewContext(stripTypeScriptTypes(serviceSrc), {
  CUSTOM_SITE_SUBSCRIPTION_ID,
  DEFAULT_MOVIE_TV_JSON_RULES,
  DEFAULT_XPLAYER_SUBSCRIPTION_NAME,
  DEFAULT_XPLAYER_SUBSCRIPTION_URL,
  LOCAL_SUBSCRIPTION_URL_PREFIX,
  MAX_BT_SUBSCRIPTION_BYTES,
  MOVIE_TV_JSON_SEED_VERSION,
  XPLAYER_SUBSCRIPTION_MIRRORS,
  buildRssSearchUrl,
  decodeBtSubscriptionState,
  dedupeBtSourceRules,
  effectiveBtSourceCategories,
  isBtJsonAdapterKind,
  isLocalSubscriptionUrl,
  normalizeBtJsonMapping,
  normalizeBtSourceCategories,
  normalizeCustomRssSiteUrl,
  normalizeGithubJsonSubscriptionUrls,
  normalizeKazumiRepoSubscriptionUrls,
  normalizeMacCmsApiUrl,
  normalizeStremioAddonUrl,
  normalizeWebSelectorRule,
  parseBtSubscription,
  parseImportedSubscriptionPayload,
  parseKazumiIndexManifest,
  parseKazumiRuleObject,
  ruleMatchesCategory,
  sanitizeBtTrackerUrl,
  http: { HttpDataType: { STRING: 0 } },
  fetchBtHttp: async (url) => {
    fetchedUrls.push(url);
    if (url === subFailUrl) throw new Error('network error');
    return JSON.stringify(remoteManifestOk);
  },
  util: { generateRandomUUID: () => `u-${++uuidSeq}` },
  fs: {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
    access: async () => true,
    readText: async () => storeText,
    open: async () => ({ fd: 1 }),
    close: async () => {},
    write: async (_, text) => { pendingText = text; },
    rename: async () => { storeText = pendingText; },
    unlink: async () => {}
  },
  AppStorage: { get: () => 0, setOrCreate: () => {} }
});

const svc = BtSubscriptionService.forCache('/tmp-toggle');
assert.equal((await svc.activeRssRules()).some((r) => r.id === 'sub-ok:rss-1'), true);
assert.equal((await svc.activeWebSelectorRules()).length, 1);
assert.equal((await svc.activeMacCmsRules()).length, 1);
assert.equal(await svc.hasEnabledOnlineVodSources(), true);

// Turn off sub-ok: active lists exclude sub-ok, custom remains active, listRules keeps full list & rule.enabled=true.
await svc.setSubscriptionEnabled('sub-ok', false);
assert.equal((await svc.activeRssRules()).some((r) => r.id === 'sub-ok:rss-1'), false);
assert.equal((await svc.activeRssRules()).some((r) => r.id === 'custom:rss-1'), true);
assert.equal((await svc.activeWebSelectorRules()).length, 0);
assert.equal((await svc.activeMacCmsRules()).length, 0);
assert.equal(await svc.hasEnabledOnlineVodSources(), false);
assert.equal((await svc.listRules()).find((r) => r.id === 'sub-ok:mac-1').enabled, true);

// Refresh all: skips local, succeeds on sub-ok, fails gracefully on sub-fail, preserves enabled: false on sub-ok.
const refreshRes = await svc.refreshAllSubscriptions();
assert.equal(refreshRes.total, 2);
assert.equal(refreshRes.succeeded, 1);
assert.equal(refreshRes.failed, 1);
assert.deepEqual(fetchedUrls, [subOkUrl, subFailUrl]);
const subsAfter = await svc.listSubscriptions();
assert.equal(subsAfter.find((s) => s.id === 'sub-ok').enabled, false);
assert.equal((await svc.activeMacCmsRules()).length, 0);

// Re-enable sub-ok: per-rule enabled memory takes effect again immediately.
await svc.setSubscriptionEnabled('sub-ok', true);
assert.equal((await svc.activeRssRules()).some((r) => r.id === 'sub-ok:rss-1'), true);
assert.equal((await svc.activeWebSelectorRules()).length, 1);
assert.equal((await svc.activeMacCmsRules()).length, 1);
assert.equal(await svc.hasEnabledOnlineVodSources(), true);

// 3. Static assertions on BtSubscriptionService.ets
const serviceRaw = read('entry/src/main/ets/media/BtSubscriptionService.ets');
assert.ok(serviceRaw.includes('setSubscriptionEnabled('));
assert.ok(serviceRaw.includes('refreshAllSubscriptions()'));
assert.ok(serviceRaw.includes('disabledSubscriptionIds('));
const activeRssMatch = /async activeRssRules\(\): Promise<Array<BtSourceRule>> \{[\s\S]*?\n  \}/.exec(serviceRaw);
assert.ok(activeRssMatch);
assert.equal(activeRssMatch[0].includes("'web-selector'"), false);
assert.equal(activeRssMatch[0].includes("'maccms'"), false);
const applyMatch = /private applyReplacedSubscription\([\s\S]*?\n  \}/.exec(serviceRaw);
assert.ok(applyMatch && applyMatch[0].includes('state.subscriptions[index].enabled'));

// 4. Static assertions on BtSettingsPage.ets
const settingsRaw = read('entry/src/main/ets/components/settings/pages/BtSettingsPage.ets');
assert.ok(settingsRaw.includes('isSubscriptionEnabled(subscription)'));
assert.ok(settingsRaw.includes('refreshAllSubscriptions()'));
assert.ok(settingsRaw.includes('刷新全部订阅'));
assert.ok(settingsRaw.includes("placeholder: '搜索数据源'"));
assert.ok(settingsRaw.includes('sys.symbol.xmark_circle_fill'));
assert.ok(settingsRaw.includes("Button('仅看已启用'"));
assert.ok(settingsRaw.includes('groupedFilteredRules()'));
assert.ok(settingsRaw.includes('collapsedGroupIds'));
assert.ok(settingsRaw.includes("sys.symbol.chevron_up"));
assert.ok(settingsRaw.includes("GENERIC_RULE_DESCRIPTIONS"));
assert.ok(settingsRaw.includes("Text('Stremio')"));
assert.ok(settingsRaw.includes("Text('在线')"));
assert.ok(settingsRaw.includes("Text('苹果CMS')"));
assert.ok(settingsRaw.includes('refreshSingleSubscription'));
assert.ok(settingsRaw.includes('restoreDefaultSubscription()'));
assert.ok(settingsRaw.includes("title: '恢复 XPlayer 官方订阅源'"));
assert.ok(settingsRaw.includes('onDelete: (): void => this.confirmRemoveSubscription(subscription)'));
assert.ok(settingsRaw.includes('scrollBar(BarState.Off)'));
assert.equal(settingsRaw.includes('.border('), false);
assert.equal(settingsRaw.includes('arrow_clockwise_circle_fill'), false, 'must not nest circular arrow icon inside circular button');
assert.ok(settingsRaw.includes("Button('刷新', { type: ButtonType.Capsule"));
assert.ok(settingsRaw.includes("Button('测试', { type: ButtonType.Capsule"));
assert.ok(settingsRaw.includes('this.remoteSubscriptionCount()'));
assert.equal(settingsRaw.includes('this.customSites'), false, 'duplicate customSites list must be removed');

console.log('verify-bt-subscription-toggle-ui: ALL PASSED');
