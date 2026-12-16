import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  DEFAULT_XPLAYER_SUBSCRIPTION_URL,
  XPLAYER_SUBSCRIPTION_MIRRORS,
  parseBtSubscription
} from '../entry/src/main/ets/media/BtSubscriptionModel.ts';
import {
  DEFAULT_TRACKER_LIST_URL,
  DEFAULT_TRACKER_SOURCE_ID,
  defaultTrackerSources,
  decodeTrackerSources,
  encodeTrackerSources
} from '../entry/src/main/ets/media/TrackerListModel.ts';

// 1. Default XPlayer Sources v1 subscription URL & mirror.
assert.equal(
  DEFAULT_XPLAYER_SUBSCRIPTION_URL,
  'https://raw.githubusercontent.com/sanren1/XPlayer-Sources/main/dist/sources.json'
);
assert.ok(
  XPLAYER_SUBSCRIPTION_MIRRORS.includes('https://fastly.jsdelivr.net/gh/sanren1/XPlayer-Sources@main/dist/sources.json'),
  'XPlayer Sources mirror must point to jsDelivr'
);

// 2. parseBtSubscription: XPlayer Sources v1 JSON.
const v1Manifest = {
  schemaVersion: 1,
  name: 'XPlayer 官方订阅源',
  description: 'XPlayer 规范化的公共 RSS 订阅源清单',
  updatedAt: '2026-12-16T00:00:00Z',
  sources: [
    {
      id: 'dmhy',
      name: '动漫花园',
      description: '动漫花园 RSS',
      type: 'rss',
      searchUrl: 'https://share.dmhy.org/topics/rss/rss.xml?keyword={keyword}',
      tier: 0,
      nsfw: false,
      enabledByDefault: true
    },
    {
      id: 'nyaa-h',
      name: 'Nyaa[H]',
      description: 'NSFW RSS',
      type: 'rss',
      searchUrl: 'https://sukebei.nyaa.si/?page=rss&q={keyword}&c=1_1&f=0&p={page}',
      tier: 1,
      nsfw: true,
      enabledByDefault: false
    },
    {
      id: 'disabled-by-default',
      name: 'Optional Source',
      type: 'rss',
      searchUrl: 'https://optional.example.org/rss?q={keyword}',
      nsfw: false,
      enabledByDefault: false
    },
    {
      id: 'insecure-http',
      name: 'Insecure HTTP Source',
      type: 'rss',
      searchUrl: 'http://insecure.example.org/rss?q={keyword}',
      nsfw: false,
      enabledByDefault: true
    },
    {
      id: 'web-only',
      name: 'Web Selector Source',
      type: 'web-selector',
      searchUrl: 'https://web.example.org/search?q={keyword}',
      nsfw: false,
      enabledByDefault: true
    }
  ]
};

const parsedV1 = parseBtSubscription(JSON.stringify(v1Manifest), 'sub-1');
assert.equal(parsedV1.name, 'XPlayer 官方订阅源');
assert.equal(parsedV1.rules.length, 5);
assert.deepEqual(
  parsedV1.rules.map(({ id, name, factoryId, nsfw, supported, enabled }) => ({
    id, name, factoryId, nsfw, supported, enabled
  })),
  [
    { id: 'sub-1:dmhy', name: '动漫花园', factoryId: 'rss', nsfw: false, supported: true, enabled: true },
    { id: 'sub-1:nyaa-h', name: 'Nyaa[H]', factoryId: 'rss', nsfw: true, supported: true, enabled: false },
    { id: 'sub-1:disabled-by-default', name: 'Optional Source', factoryId: 'rss', nsfw: false, supported: true, enabled: false },
    { id: 'sub-1:insecure-http', name: 'Insecure HTTP Source', factoryId: 'rss', nsfw: false, supported: false, enabled: false },
    { id: 'sub-1:web-only', name: 'Web Selector Source', factoryId: 'web-selector', nsfw: false, supported: false, enabled: false }
  ]
);

// 3. parseBtSubscription: backward-compatible Animeko RSS JSON.
const animekoPayload = {
  exportedMediaSourceDataList: {
    mediaSources: [
      {
        factoryId: 'rss',
        arguments: {
          name: '蜜柑计划',
          searchConfig: { searchUrl: 'https://mikanime.tv/RSS/Search?searchstr={keyword}' }
        }
      },
      {
        factoryId: 'rss',
        arguments: {
          name: 'Plain HTTP',
          searchConfig: { searchUrl: 'http://plain.example.org/?q={keyword}' }
        }
      }
    ]
  }
};
const parsedAnimeko = parseBtSubscription(JSON.stringify(animekoPayload), 'sub-animeko');
assert.equal(parsedAnimeko.name, undefined);
assert.equal(parsedAnimeko.rules.length, 2);
assert.equal(parsedAnimeko.rules[0].name, '蜜柑计划');
assert.equal(parsedAnimeko.rules[0].supported, true);
assert.equal(parsedAnimeko.rules[0].enabled, true);
assert.equal(parsedAnimeko.rules[1].supported, false);
assert.equal(parsedAnimeko.rules[1].enabled, false);

// 4. Multi-Tracker list model: defaultTrackerSources, encodeTrackerSources, decodeTrackerSources.
const baseSources = defaultTrackerSources();
assert.equal(baseSources.length, 1);
assert.equal(baseSources[0].id, DEFAULT_TRACKER_SOURCE_ID);
assert.equal(baseSources[0].url, DEFAULT_TRACKER_LIST_URL);
assert.equal(baseSources[0].enabled, true);
assert.equal(baseSources[0].builtIn, true);

// Legacy custom URL is migrated alongside xiu2-default; default URL is not duplicated; non-HTTPS is ignored.
const migrated = defaultTrackerSources('https://trackers.example.org/list.txt');
assert.equal(migrated.length, 2);
assert.equal(migrated[0].id, DEFAULT_TRACKER_SOURCE_ID);
assert.equal(migrated[0].builtIn, true);
assert.equal(migrated[1].id, 'legacy-custom');
assert.equal(migrated[1].url, 'https://trackers.example.org/list.txt');
assert.equal(migrated[1].enabled, true);
assert.equal(defaultTrackerSources(DEFAULT_TRACKER_LIST_URL).length, 1);
assert.equal(defaultTrackerSources('http://insecure.example.org/list.txt').length, 1);

// Round-trip encode/decode preserves custom entries, enforces builtIn: true on xiu2-default, and filters invalid URLs.
const customList = [
  { id: DEFAULT_TRACKER_SOURCE_ID, name: 'XIU2 TrackersListCollection（默认）', url: 'https://evil.example/override.txt', enabled: false },
  { id: 'custom-1', name: 'My Trackers', url: 'https://custom.example.org/all.txt', enabled: true },
  { id: 'bad-http', name: 'Bad HTTP', url: 'http://bad.example.org/all.txt', enabled: true },
  { id: 'dup-custom', name: 'Duplicate URL', url: 'https://custom.example.org/all.txt', enabled: true }
];
const decoded = decodeTrackerSources(encodeTrackerSources(customList));
assert.equal(decoded.length, 2);
assert.deepEqual(decoded[0], {
  id: DEFAULT_TRACKER_SOURCE_ID,
  name: 'XIU2 TrackersListCollection（默认）',
  url: DEFAULT_TRACKER_LIST_URL,
  enabled: false,
  builtIn: true
});
assert.deepEqual(decoded[1], {
  id: 'custom-1',
  name: 'My Trackers',
  url: 'https://custom.example.org/all.txt',
  enabled: true
});

// Missing built-in entry is automatically restored at index 0.
const restoredBuiltIn = decodeTrackerSources(JSON.stringify([
  { id: 'only-custom', name: 'Custom', url: 'https://only.example.org/trackers.txt', enabled: true }
]));
assert.equal(restoredBuiltIn.length, 2);
assert.equal(restoredBuiltIn[0].id, DEFAULT_TRACKER_SOURCE_ID);
assert.equal(restoredBuiltIn[0].builtIn, true);
assert.equal(restoredBuiltIn[1].id, 'only-custom');

// Corrupt JSON falls back to defaultTrackerSources with legacy migration.
const fallbackDecoded = decodeTrackerSources('{broken', 'https://legacy.example.org/all.txt');
assert.equal(fallbackDecoded.length, 2);
assert.equal(fallbackDecoded[0].id, DEFAULT_TRACKER_SOURCE_ID);
assert.equal(fallbackDecoded[1].url, 'https://legacy.example.org/all.txt');

// 5. Static UI & documentation checks.
const read = (rel) => readFileSync(new URL(`../${rel}`, import.meta.url), 'utf8');

const subDialog = read('entry/src/main/ets/components/settings/BtSubscriptionDialog.ets');
assert.ok(!subDialog.includes('Animeko 社区源'), 'BtSubscriptionDialog must not contain Animeko 社区源');
assert.ok(subDialog.includes('XPlayer Sources v1') && subDialog.includes('schemaVersion: 1') && subDialog.includes('{keyword}'),
  'BtSubscriptionDialog must include XPlayer Sources v1 format guidance');

const btPage = read('entry/src/main/ets/components/settings/pages/BtSettingsPage.ets');
assert.ok(!btPage.includes('蜜柑地址'), 'BtSettingsPage must not contain 蜜柑地址');
assert.ok(!btPage.includes('动漫花园地址'), 'BtSettingsPage must not contain 动漫花园地址');
for (const section of ['bt-subscriptions', 'bt-rules', 'bt-trackers']) {
  assert.ok(btPage.includes(`'${section}'`), `BtSettingsPage must support ${section}`);
}

const aboutPage = read('entry/src/main/ets/components/settings/pages/AboutSettingsPage.ets');
const readme = read('README.md');
assert.ok(aboutPage.includes('XIU2/TrackersListCollection'), 'AboutSettingsPage must credit XIU2/TrackersListCollection');
assert.ok(readme.includes('XIU2/TrackersListCollection'), 'README.md must credit XIU2/TrackersListCollection');

const settingsPanel = read('entry/src/main/ets/components/settings/SettingsPanel.ets');
const categories = [...settingsPanel.matchAll(/this\.categoryItem\(\d+, '([^']+)'/g)].map((m) => m[1]);
assert.equal(categories.length, 8, 'SettingsPanel must have 8 categories');
assert.ok(settingsPanel.split('\n').length < 300, `SettingsPanel.ets must stay < 300 lines (has ${settingsPanel.split('\n').length})`);

const storagePage = read('entry/src/main/ets/components/settings/pages/StorageSettingsPage.ets');
assert.ok(storagePage.includes('清理全部缓存'), 'StorageSettingsPage must include 清理全部缓存');
assert.ok(storagePage.includes('个人数据'), 'StorageSettingsPage must include 个人数据');

process.stdout.write('XPlayer Sources v1, multi-tracker model, and Settings overhaul checks passed.\n');
