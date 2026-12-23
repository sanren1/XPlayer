import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import {
  BT_JSON_ADAPTERS,
  BT_SOURCE_CATEGORIES,
  CUSTOM_SITE_SUBSCRIPTION_ID,
  DEFAULT_MOVIE_TV_JSON_RULES,
  DEFAULT_XPLAYER_SUBSCRIPTION_NAME,
  DEFAULT_XPLAYER_SUBSCRIPTION_URL,
  MAX_BT_SUBSCRIPTION_BYTES,
  MOVIE_TV_JSON_SEED_VERSION,
  XPLAYER_SUBSCRIPTION_MIRRORS,
  buildRssSearchUrl,
  decodeBtSubscriptionState,
  dedupeBtSourceRules,
  effectiveBtSourceCategories,
  inferDefaultBtSourceCategories,
  isBtJsonAdapterKind,
  normalizeBtSourceCategories,
  normalizeCustomRssSiteUrl,
  parseBtSubscription,
  ruleMatchesCategory
} from '../entry/src/main/ets/media/BtSubscriptionModel.ts';
import {
  mergeCrossSiteItems,
  parseGenericBtRss
} from '../entry/src/main/ets/media/BtRssModel.ts';
import {
  MAX_BT_JSON_BYTES,
  parseBtJsonResponse
} from '../entry/src/main/ets/media/BtJsonModel.ts';
import { sanitizeBtTrackerUrl } from '../entry/src/main/ets/media/TrackerListModel.ts';

// 1. Category normalization, default inference, override precedence, and matching.
assert.deepEqual(BT_SOURCE_CATEGORIES, ['anime', 'tv', 'movie', 'other']);
assert.deepEqual(BT_JSON_ADAPTERS, ['yts', 'eztv', 'knaben', 'apibay']);
assert.equal(isBtJsonAdapterKind('apibay'), true);
assert.equal(MOVIE_TV_JSON_SEED_VERSION, 2);
assert.deepEqual(normalizeBtSourceCategories(['Movie', 'anime', 'MOVIE', 'invalid', '', 'tv']), ['movie', 'anime', 'tv']);
assert.deepEqual(normalizeBtSourceCategories(undefined), []);
assert.deepEqual(normalizeBtSourceCategories(['unknown']), []);

// Default category inference for known IDs / names
assert.deepEqual(inferDefaultBtSourceCategories('dmhy', 'DMHY'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('mikan', 'Mikan'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('acgnx-cc', '末日资源库'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('acgnx-se', 'Other'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('animegarden', 'Garden'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('nyaa-cn', 'Mirror'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('acgrip', 'ACG'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('bangumi', 'Feed'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('comicat', 'Feed'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('miobt', 'Feed'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('custom-1', '某动漫站'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('custom-2', '蜜柑镜像'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('custom-3', '番组计划'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('custom-4', 'Nyaa Mirror'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('custom-5', 'Anime Feed'), ['anime']);
assert.deepEqual(inferDefaultBtSourceCategories('yts-movies', 'YTS'), ['movie']);
assert.deepEqual(inferDefaultBtSourceCategories('custom-6', '高清电影站'), ['movie']);
assert.deepEqual(inferDefaultBtSourceCategories('eztv-tv', 'EZTV'), ['tv']);
assert.deepEqual(inferDefaultBtSourceCategories('custom-7', '美剧集站'), ['tv']);
assert.deepEqual(inferDefaultBtSourceCategories('no-cat-rss', 'No Cat'), ['other']);

const baseRule = {
  id: 'sub-1:demo',
  subscriptionId: 'sub-1',
  name: 'Demo',
  description: '',
  factoryId: 'rss',
  searchUrl: 'https://demo.example/rss?q={keyword}',
  tier: 0,
  nsfw: false,
  enabled: true,
  supported: true,
  categories: ['movie', 'tv']
};
assert.deepEqual(effectiveBtSourceCategories(baseRule), ['movie', 'tv']);
assert.deepEqual(effectiveBtSourceCategories({ ...baseRule, categories: undefined }), ['other']);
assert.deepEqual(effectiveBtSourceCategories({ ...baseRule, id: 'sub-1:acgnx-cc', name: 'ACGNX', categories: undefined }), ['anime']);
assert.deepEqual(effectiveBtSourceCategories({ ...baseRule, id: 'mikan-sub:other-feed', subscriptionId: 'mikan-sub', name: 'Other', categories: undefined }), ['other']);
assert.deepEqual(effectiveBtSourceCategories({ ...baseRule, id: 'sub-1:acgnx-cc', name: 'ACGNX', categories: ['tv'] }), ['tv']);
assert.deepEqual(effectiveBtSourceCategories({ ...baseRule, id: 'sub-1:acgnx-cc', name: 'ACGNX', categories: undefined }, { 'sub-1:acgnx-cc': ['movie'] }), ['movie']);
assert.deepEqual(effectiveBtSourceCategories(baseRule, { 'sub-1:demo': ['anime'] }), ['anime']);
assert.deepEqual(effectiveBtSourceCategories(baseRule, { 'sub-1:demo': ['bad'] }), ['movie', 'tv']);
assert.equal(ruleMatchesCategory(baseRule, 'movie'), true);
assert.equal(ruleMatchesCategory(baseRule, 'anime'), false);
assert.equal(ruleMatchesCategory(baseRule, 'anime', { 'sub-1:demo': ['anime'] }), true);
assert.equal(ruleMatchesCategory(baseRule, 'movie', { 'sub-1:demo': ['anime'] }), false);
// Prototype pollution safety
assert.deepEqual(effectiveBtSourceCategories({ ...baseRule, id: 'toString', categories: undefined }, {}), ['other']);

// 2. XPlayer Sources v1 manifest parsing with categories and json adapters.
const manifest = {
  schemaVersion: 1,
  name: 'Multi Category Sources',
  sources: [
    {
      id: 'mikan-cat',
      name: 'Mikan',
      type: 'rss',
      categories: ['anime'],
      searchUrl: 'https://mikan.example/RSS/Search?searchstr={keyword}',
      enabledByDefault: true
    },
    {
      id: 'yts-json',
      name: 'YTS Movies',
      type: 'json',
      adapter: 'yts',
      categories: ['movie'],
      searchUrl: 'https://yts.example/api/v2/list_movies.json?query_term={keyword}',
      latestUrl: 'https://yts.example/api/v2/list_movies.json?limit=20',
      enabledByDefault: true
    },
    {
      id: 'knaben-json',
      name: 'Knaben',
      type: 'json',
      adapter: 'knaben',
      categories: ['movie', 'tv', 'anime'],
      searchUrl: 'https://api.knaben.org/v1',
      enabledByDefault: true
    },
    {
      id: 'bad-json-adapter',
      name: 'Bad Adapter',
      type: 'json',
      adapter: 'script-eval',
      categories: ['other'],
      searchUrl: 'https://bad.example/api?q={keyword}',
      enabledByDefault: true
    },
    {
      id: 'bad-json-http',
      name: 'HTTP JSON',
      type: 'json',
      adapter: 'eztv',
      categories: ['tv'],
      searchUrl: 'http://eztv.example/api/get-torrents',
      enabledByDefault: true
    },
    {
      id: 'no-cat-rss',
      name: 'No Cat',
      type: 'rss',
      searchUrl: 'https://nocat.example/rss?q={keyword}'
    },
    {
      id: 'acgnx-cc',
      name: '末日动漫资源库 1',
      type: 'rss',
      searchUrl: 'https://share.acgnx.cc/rss.xml?keyword={keyword}'
    }
  ]
};
const parsed = parseBtSubscription(JSON.stringify(manifest), 'sub-1');
assert.equal(parsed.rules.length, 7);
assert.deepEqual(parsed.rules[0].categories, ['anime']);
assert.equal(parsed.rules[1].factoryId, 'json');
assert.equal(parsed.rules[1].jsonAdapter, 'yts');
assert.equal(parsed.rules[1].supported, true);
assert.equal(parsed.rules[1].enabled, true);
assert.equal(parsed.rules[2].jsonAdapter, 'knaben');
assert.equal(parsed.rules[2].supported, true);
assert.equal(parsed.rules[3].supported, false);
assert.equal(parsed.rules[3].enabled, false);
assert.equal(parsed.rules[3].jsonAdapter, undefined);
assert.equal(parsed.rules[4].supported, false);
assert.equal(parsed.rules[4].enabled, false);
assert.deepEqual(parsed.rules[5].categories, ['other']);
assert.deepEqual(effectiveBtSourceCategories(parsed.rules[5]), ['other']);
assert.deepEqual(parsed.rules[6].categories, ['anime']);

// Validate generated XPlayer-Sources v2 sample manifest parses cleanly.
const sampleRaw = readFileSync(new URL('../docs/design/xplayer-sources-v2-sample.json', import.meta.url), 'utf8');
const parsedSample = parseBtSubscription(sampleRaw, 'official');
assert.equal(parsedSample.rules.length, 13);
assert.equal(parsedSample.rules.filter(r => r.factoryId === 'rss').length, 7);
assert.equal(parsedSample.rules.filter(r => r.factoryId === 'json').length, 6);
assert.ok(parsedSample.rules.filter(r => r.factoryId === 'rss').every(r => r.categories.length === 1 && r.categories[0] === 'anime'));
assert.ok(parsedSample.rules.filter(r => r.factoryId === 'json').every(r => r.supported === true));
assert.equal(parsedSample.rules.find(r => r.id === 'official:knaben-all').enabled, false);
assert.equal(parsedSample.rules.find(r => r.id === 'official:nyaa-h').enabled, false);

// 3. decodeBtSubscriptionState backward compatibility & override decoding.
const legacyState = JSON.stringify({
  subscriptions: [{ id: 'sub-1', name: 'Old', url: 'https://old.example/s.json', updatedMs: 10, rssCount: 1, webCount: 0 }],
  rules: [{
    id: 'sub-1:r1', subscriptionId: 'sub-1', name: 'Old RSS', description: '',
    factoryId: 'rss', searchUrl: 'https://old.example/rss?q={keyword}',
    tier: 0, nsfw: false, supported: true, enabled: true
  }],
  builtInEnabled: { mikan: true },
  defaultSeeded: true
});
const decodedLegacy = decodeBtSubscriptionState(legacyState);
assert.equal(decodedLegacy.rules.length, 1);
assert.equal(decodedLegacy.movieTvJsonSeeded, false);
assert.equal(decodedLegacy.movieTvJsonSeedVersion, 0);
assert.deepEqual(decodedLegacy.categoryOverrides, {});
assert.deepEqual(effectiveBtSourceCategories(decodedLegacy.rules[0], decodedLegacy.categoryOverrides), ['other']);

assert.deepEqual(DEFAULT_MOVIE_TV_JSON_RULES.map(r => r.id), [
  'preset:yts-movies',
  'preset:apibay-movies',
  'preset:apibay-tv',
  'preset:eztv-tv',
  'preset:apibay-other',
  'preset:knaben-all'
]);
assert.ok(DEFAULT_MOVIE_TV_JSON_RULES.every(r => r.factoryId === 'json' && r.supported && r.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID));
assert.ok(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:yts-movies').searchUrl.startsWith('https://yts.lt/'));
assert.ok(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:yts-movies').latestUrl.startsWith('https://yts.lt/'));
assert.equal(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:knaben-all').enabled, false);

const newState = JSON.stringify({
  subscriptions: [{ id: 'sub-1', name: 'New', url: 'https://new.example/s.json', updatedMs: 10, rssCount: 2, webCount: 0 }],
  rules: [
    parsed.rules[1],
    { ...parsed.rules[1], id: 'sub-1:bad-json', jsonAdapter: 'nope' }
  ],
  builtInEnabled: {},
  defaultSeeded: true,
  categoryOverrides: {
    'sub-1:yts-json': ['movie', 'other', 'bad'],
    'sub-1:empty': ['nope']
  }
});
const decodedNew = decodeBtSubscriptionState(newState);
assert.equal(decodedNew.rules.length, 1);
assert.equal(decodedNew.rules[0].jsonAdapter, 'yts');
assert.deepEqual(decodedNew.categoryOverrides, { 'sub-1:yts-json': ['movie', 'other'] });

// 4. Torznab RSS extraction & seeders cross-site merge.
const hashA = '0123456789abcdef0123456789abcdef01234567';
const hashB = 'fedcba9876543210fedcba9876543210fedcba98';
const torznabXml = `<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:torznab="http://torznab.com/schemas/2015/feed">
  <channel>
    <item>
      <title>[Sub] Example Show - 01 [1080p]</title>
      <link>https://indexer.example/details/1</link>
      <pubDate>Tue, 23 Dec 2026 08:00:00 GMT</pubDate>
      <torznab:attr name="size" value="536870912" />
      <torznab:attr name="seeders" value="42" />
      <torznab:attr name="infohash" value="${hashA}" />
      <torznab:attr name="magneturl" value="magnet:?xt=urn:btih:${hashA}&amp;dn=Example" />
    </item>
    <item>
      <title>Paired Tag Show S01E02 2160p</title>
      <link>https://indexer.example/details/2</link>
      <newznab:attr name="size" value="1073741824"></newznab:attr>
      <newznab:attr name="seeders" value="15"></newznab:attr>
      <newznab:attr name="infohash" value="${hashB}"></newznab:attr>
    </item>
  </channel>
</rss>`;
const torznabItems = parseGenericBtRss(torznabXml, 'https://indexer.example/api?t=search&q={keyword}', 'tz-1', 'Prowlarr');
assert.equal(torznabItems.length, 2);
assert.equal(torznabItems[0].infoHash, hashA);
assert.equal(torznabItems[0].sizeBytes, 536870912);
assert.equal(torznabItems[0].seeders, 42);
assert.equal(torznabItems[0].magnetUrl, `magnet:?xt=urn:btih:${hashA}&dn=Example`);
assert.equal(torznabItems[1].infoHash, hashB);
assert.equal(torznabItems[1].sizeBytes, 1073741824);
assert.equal(torznabItems[1].seeders, 15);
assert.equal(torznabItems[1].magnetUrl, `magnet:?xt=urn:btih:${hashB}`);

const merged = mergeCrossSiteItems([
  { ...torznabItems[0], site: 'src-a', sourceName: 'A', seeders: 12 },
  { ...torznabItems[0], site: 'src-b', sourceName: 'B', seeders: 87 },
  { ...torznabItems[0], site: 'src-c', sourceName: 'C', seeders: undefined }
]);
assert.equal(merged.length, 1);
assert.equal(merged[0].seeders, 87);
assert.equal(merged[0].offers.length, 3);
assert.deepEqual(merged[0].offers.map(o => o.seeders), [12, 87, undefined]);

// 5. JSON adapters: yts, eztv, knaben.
const ytsPayload = JSON.stringify({
  data: {
    movies: [{
      title: 'Dune',
      title_long: 'Dune (2021)',
      year: 2021,
      url: 'https://yts.example/movies/dune-2021',
      torrents: [
        {
          url: 'https://yts.example/torrent/download/' + hashA,
          hash: hashA.toUpperCase(),
          quality: '2160p',
          type: 'web',
          seeds: 120,
          size_bytes: 4294967296,
          date_uploaded_unix: 1700000000
        },
        {
          url: 'https://yts.example/torrent/download/' + hashB,
          hash: 'bad-hash',
          quality: '1080p',
          type: 'bluray',
          seeds: 5,
          size_bytes: 100
        }
      ]
    }]
  }
});
const ytsItems = parseBtJsonResponse('yts', ytsPayload, 'yts-1', 'YTS');
assert.equal(ytsItems.length, 1);
assert.equal(ytsItems[0].infoHash, hashA);
assert.equal(ytsItems[0].resolution, '2160p');
assert.equal(ytsItems[0].seeders, 120);
assert.equal(ytsItems[0].sizeBytes, 4294967296);
assert.equal(ytsItems[0].pubDateMs, 1700000000 * 1000);
assert.ok(ytsItems[0].title.includes('Dune (2021)') && ytsItems[0].title.includes('2160p') && ytsItems[0].title.includes('web'));
assert.ok(ytsItems[0].magnetUrl.startsWith(`magnet:?xt=urn:btih:${hashA}`));

const eztvPayload = JSON.stringify({
  torrents: [{
    hash: hashB,
    title: 'Andor S01E05 1080p WEB h264-EZTV',
    magnet_url: `magnet:?xt=urn:btih:${hashB}&dn=Andor`,
    torrent_url: `https://eztv.example/${hashB}.torrent`,
    episode_url: 'https://eztv.example/ep/1',
    size_bytes: '987654321',
    seeds: '64',
    date_released_unix: 1700001000
  }]
});
const eztvItems = parseBtJsonResponse('eztv', eztvPayload, 'eztv-1', 'EZTV');
assert.equal(eztvItems.length, 1);
assert.equal(eztvItems[0].infoHash, hashB);
assert.equal(eztvItems[0].resolution, '1080p');
assert.equal(eztvItems[0].episodeLabel, '5');
assert.equal(eztvItems[0].sizeBytes, 987654321);
assert.equal(eztvItems[0].seeders, 64);
assert.equal(eztvItems[0].pubDateMs, 1700001000 * 1000);

const knabenHits = JSON.stringify({
  hits: [{
    title: 'Oppenheimer.2023.2160p.UHD.BluRay',
    magnetUrl: `magnet:?xt=urn:btih:${hashA}&dn=Oppenheimer`,
    hash: hashA,
    bytes: 8000000000,
    seeders: 230,
    date: '2026-12-20T12:00:00Z'
  }]
});
const knabenItems = parseBtJsonResponse('knaben', knabenHits, 'knaben-1', 'Knaben');
assert.equal(knabenItems.length, 1);
assert.equal(knabenItems[0].infoHash, hashA);
assert.equal(knabenItems[0].resolution, '2160p');
assert.equal(knabenItems[0].sizeBytes, 8000000000);
assert.equal(knabenItems[0].seeders, 230);
assert.equal(knabenItems[0].pubDateMs, Date.parse('2026-12-20T12:00:00Z'));

const knabenResults = JSON.stringify({
  results: [{
    title: 'Severance S02E01 1080p WEB-DL',
    magnet: `magnet:?xt=urn:btih:${hashB}`,
    size: '1500000000',
    seeds: '33',
    pubDate: '2026-12-21T00:00:00Z'
  }]
});
const knabenAlt = parseBtJsonResponse('knaben', knabenResults, 'knaben-1', 'Knaben');
assert.equal(knabenAlt.length, 1);
assert.equal(knabenAlt[0].infoHash, hashB);
assert.equal(knabenAlt[0].seeders, 33);
assert.equal(knabenAlt[0].episodeLabel, '1');

// APIBay adapter parsing & zero-hash filtering
const apibayPayload = JSON.stringify([
  {
    id: '0',
    name: 'No results returned',
    info_hash: '0000000000000000000000000000000000000000',
    seeders: '0',
    size: '0',
    added: '0'
  },
  {
    id: '101',
    name: 'Invalid Hash Release 1080p',
    info_hash: 'NOT_A_VALID_HASH',
    seeders: '10',
    size: '1000',
    added: '1700000000'
  },
  {
    id: '102',
    name: 'Dune.Part.Two.2024.2160p.WEB-DL',
    info_hash: hashA.toUpperCase(),
    seeders: '412',
    size: '6442450944',
    added: '1710000000'
  },
  {
    id: '103',
    name: 'Severance.S02E03.1080p.WEB',
    info_hash: hashB,
    seeders: '95',
    size: '1200000000',
    added: '1710001000'
  }
]);
const apibayItems = parseBtJsonResponse('apibay', apibayPayload, 'apibay-1', 'APIBay');
assert.equal(apibayItems.length, 2);
assert.equal(apibayItems[0].infoHash, hashA);
assert.equal(apibayItems[0].resolution, '2160p');
assert.equal(apibayItems[0].seeders, 412);
assert.equal(apibayItems[0].sizeBytes, 6442450944);
assert.equal(apibayItems[0].pubDateMs, 1710000000 * 1000);
assert.equal(apibayItems[0].magnetUrl, `magnet:?xt=urn:btih:${hashA}&dn=${encodeURIComponent('Dune.Part.Two.2024.2160p.WEB-DL')}`);
assert.equal(apibayItems[1].infoHash, hashB);
assert.equal(apibayItems[1].episodeLabel, '3');
assert.equal(apibayItems[1].resolution, '1080p');
assert.deepEqual(parseBtJsonResponse('apibay', JSON.stringify([{ id: '0', name: 'No results returned', info_hash: '0'.repeat(40) }]), 'apibay-1'), []);

// Reject malformed or oversize JSON
assert.deepEqual(parseBtJsonResponse('yts', '{broken', 'yts-1'), []);
assert.deepEqual(parseBtJsonResponse('knaben', ' '.repeat(MAX_BT_JSON_BYTES + 1), 'knaben-1'), []);

// 6. BtSubscriptionService preserves categoryOverrides across refresh and bumps revision.
let storeText = JSON.stringify({
  subscriptions: [{
    id: 'sub-1', name: 'Test Sub', url: 'https://sub.example/sources.json',
    updatedMs: 1, rssCount: 1, webCount: 0
  }],
  rules: [parsed.rules[0], parsed.rules[1]],
  builtInEnabled: {},
  defaultSeeded: true,
  categoryOverrides: {}
});
let pendingText = '';
let uuidSeq = 0;
let revision = 0;
const serviceSrc = readFileSync(new URL('../entry/src/main/ets/media/BtSubscriptionService.ets', import.meta.url), 'utf8')
  .replace(/^import[\s\S]*?;\s*$/gm, '').replace(/^export /gm, '') + '\nBtSubscriptionService';
const BtSubscriptionService = runInNewContext(stripTypeScriptTypes(serviceSrc), {
  CUSTOM_SITE_SUBSCRIPTION_ID,
  DEFAULT_MOVIE_TV_JSON_RULES,
  DEFAULT_XPLAYER_SUBSCRIPTION_NAME,
  DEFAULT_XPLAYER_SUBSCRIPTION_URL,
  MAX_BT_SUBSCRIPTION_BYTES,
  MOVIE_TV_JSON_SEED_VERSION,
  XPLAYER_SUBSCRIPTION_MIRRORS,
  buildRssSearchUrl,
  decodeBtSubscriptionState,
  dedupeBtSourceRules,
  effectiveBtSourceCategories,
  isBtJsonAdapterKind,
  normalizeBtSourceCategories,
  normalizeCustomRssSiteUrl,
  parseBtSubscription,
  ruleMatchesCategory,
  sanitizeBtTrackerUrl,
  http: { HttpDataType: { STRING: 0 } },
  fetchBtHttp: async () => JSON.stringify(manifest),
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
  AppStorage: {
    get: () => revision,
    setOrCreate: (k, v) => { if (k === 'btSourcesRevision') revision = v; }
  }
});
const svc = BtSubscriptionService.forCache('/tmp-v2');
await svc.setRuleCategories('sub-1:mikan-cat', ['anime', 'tv']);
assert.equal(revision, 1);
await svc.refreshSubscription('sub-1');
const animeRules = await svc.activeRulesForCategory('anime');
const tvRules = await svc.activeRulesForCategory('tv');
assert.ok(animeRules.some(r => r.id === 'sub-1:mikan-cat'));
assert.ok(tvRules.some(r => r.id === 'sub-1:mikan-cat'), 'refreshSubscription must preserve categoryOverrides');

await svc.addCustomSite('My YTS', 'https://yts.example/api/v2/list_movies.json?query_term={keyword}', {
  factoryId: 'json',
  jsonAdapter: 'yts',
  categories: ['movie']
});
const movieRules = await svc.activeRulesForCategory('movie');
assert.ok(movieRules.some(r => r.name === 'My YTS' && r.factoryId === 'json' && r.jsonAdapter === 'yts'));
assert.ok(movieRules.some(r => r.id === 'preset:yts-movies' && r.searchUrl.startsWith('https://yts.lt/')), 'default movie JSON preset must be seeded with yts.lt');
assert.ok(movieRules.some(r => r.id === 'preset:apibay-movies'), 'default apibay movie preset must be seeded');
const allRulesAfterSeed = await svc.listRules();
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:apibay-tv'));
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:apibay-other'));
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:knaben-all' && r.enabled === false), 'knaben preset must default to disabled');
assert.equal(JSON.parse(storeText).movieTvJsonSeeded, true);
assert.equal(JSON.parse(storeText).movieTvJsonSeedVersion, 2);

// Deleting a seeded preset must NOT resurrect it on subsequent reads.
await svc.removeCustomSite('preset:yts-movies');
const movieRulesAfterDelete = await svc.activeRulesForCategory('movie');
assert.ok(!movieRulesAfterDelete.some(r => r.id === 'preset:yts-movies'), 'deleted preset must not resurrect');
assert.ok(movieRulesAfterDelete.some(r => r.id === 'preset:apibay-movies'));

// 7. v1 -> v2 migration: yts.mx -> yts.lt, preserve knaben user state, add apibay presets, do NOT resurrect deleted eztv.
storeText = JSON.stringify({
  subscriptions: [],
  rules: [
    {
      id: 'preset:yts-movies',
      subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
      name: 'YTS 电影',
      description: 'YTS 公开电影 JSON 源',
      factoryId: 'json',
      jsonAdapter: 'yts',
      categories: ['movie'],
      searchUrl: 'https://yts.mx/api/v2/list_movies.json?query_term={keyword}&limit=30',
      latestUrl: 'https://yts.mx/api/v2/list_movies.json?sort_by=date_added&limit=30',
      tier: 0, nsfw: false, enabled: true, supported: true
    },
    {
      id: 'preset:knaben-all',
      subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
      name: 'Knaben 聚合',
      description: 'Knaben 公开聚合 JSON 源',
      factoryId: 'json',
      jsonAdapter: 'knaben',
      categories: ['movie', 'tv', 'anime', 'other'],
      searchUrl: 'https://api.knaben.org/v1',
      tier: 0, nsfw: false, enabled: true, supported: true
    }
  ],
  builtInEnabled: {},
  defaultSeeded: true,
  movieTvJsonSeeded: true,
  categoryOverrides: {}
});
const migratedRules = await svc.listRules();
const migratedYts = migratedRules.find(r => r.id === 'preset:yts-movies');
assert.equal(migratedYts.searchUrl, 'https://yts.lt/api/v2/list_movies.json?query_term={keyword}&limit=30');
assert.equal(migratedYts.latestUrl, 'https://yts.lt/api/v2/list_movies.json?sort_by=date_added&limit=30');
assert.equal(migratedRules.find(r => r.id === 'preset:knaben-all').enabled, true, 'existing user knaben state must be preserved');
assert.ok(migratedRules.some(r => r.id === 'preset:apibay-movies'));
assert.ok(migratedRules.some(r => r.id === 'preset:apibay-tv'));
assert.ok(migratedRules.some(r => r.id === 'preset:apibay-other'));
assert.ok(!migratedRules.some(r => r.id === 'preset:eztv-tv'), 'deleted v1 preset must not resurrect during v2 migration');
assert.equal(JSON.parse(storeText).movieTvJsonSeedVersion, 2);

console.log('PASS: BT sources v2 (categories, default inference, overrides, Torznab XML, JSON adapters incl. apibay, seeders merge, v2 presets migration).');
