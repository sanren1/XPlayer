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
  LOCAL_SUBSCRIPTION_URL_PREFIX,
  MAX_BT_SUBSCRIPTION_BYTES,
  MOVIE_TV_JSON_SEED_VERSION,
  XPLAYER_SUBSCRIPTION_MIRRORS,
  buildRssSearchUrl,
  decodeBtSubscriptionState,
  dedupeBtSourceRules,
  effectiveBtSourceCategories,
  inferDefaultBtSourceCategories,
  isBtJsonAdapterKind,
  isLocalSubscriptionUrl,
  normalizeBtJsonMapping,
  normalizeBtSourceCategories,
  normalizeCustomRssSiteUrl,
  normalizeKazumiRepoSubscriptionUrls,
  parseBtSubscription,
  parseImportedSubscriptionPayload,
  parseKazumiIndexManifest,
  parseKazumiRuleObject,
  ruleMatchesCategory
} from '../entry/src/main/ets/media/BtSubscriptionModel.ts';
import { normalizeWebSelectorRule } from '../entry/src/main/ets/media/WebSelectorModel.ts';
import {
  mergeCrossSiteItems,
  parseGenericBtRss
} from '../entry/src/main/ets/media/BtRssModel.ts';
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
} from '../entry/src/main/ets/media/BtJsonModel.ts';
import {
  buildStremioStreamUrl,
  normalizeStremioAddonUrl,
  parseStremioStreams
} from '../entry/src/main/ets/media/BtStremioModel.ts';
import {
  extractMediaTitlePart,
  filterBtItemsByRelevance,
  filterBtQualityBaseline,
  formatBtQualityTagChips,
  isLowQualityCamJunk,
  isObviousNonVideoItem,
  isSdLowQuality,
  matchesBtTagFilter,
  parseBtQualityTags,
  sortBtMergedItems
} from '../entry/src/main/ets/media/BtQualityModel.ts';
import {
  buildBtSearchKeywords,
  buildEpisodeCards,
  extractBtSeasonInfo,
  pickDefaultBtSearchKeyword
} from '../entry/src/main/ets/media/AggregateDiscoveryModel.ts';
import { sanitizeBtTrackerUrl } from '../entry/src/main/ets/media/TrackerListModel.ts';

// 1. Category normalization, default inference, override precedence, and matching.
assert.deepEqual(BT_SOURCE_CATEGORIES, ['anime', 'tv', 'movie', 'other']);
assert.deepEqual(BT_JSON_ADAPTERS, ['generic', 'yts', 'eztv', 'knaben', 'apibay']);
assert.equal(isBtJsonAdapterKind('generic'), true);
assert.equal(isBtJsonAdapterKind('apibay'), true);
assert.equal(MOVIE_TV_JSON_SEED_VERSION, 6);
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
assert.equal(parsedSample.rules.length, 17);
assert.equal(parsedSample.rules.filter(r => r.factoryId === 'rss').length, 8);
assert.equal(parsedSample.rules.filter(r => r.factoryId === 'json').length, 8);
assert.equal(parsedSample.rules.filter(r => r.factoryId === 'stremio').length, 1);
assert.ok(parsedSample.rules.filter(r => r.factoryId === 'rss').every(r => r.categories.length === 1 && r.categories[0] === 'anime'));
assert.ok(parsedSample.rules.filter(r => r.factoryId === 'json').every(r => r.supported === true));
assert.ok(parsedSample.rules.filter(r => r.factoryId === 'stremio').every(r => r.supported === true));
assert.equal(parsedSample.rules.find(r => r.id === 'official:knaben-all').enabled, true);
assert.equal(parsedSample.rules.find(r => r.id === 'official:nyaa-h').enabled, false);
assert.equal(parsedSample.rules.find(r => r.id === 'official:torrentio').enabled, true);
assert.equal(parsedSample.rules.find(r => r.id === 'official:solidtorrents-video').enabled, true);
assert.equal(parsedSample.rules.find(r => r.id === 'official:solidtorrents-video').jsonAdapter, 'generic');
assert.equal(parsedSample.rules.find(r => r.id === 'official:torrents-csv').enabled, true);
assert.equal(parsedSample.rules.find(r => r.id === 'official:torrents-csv').jsonAdapter, 'generic');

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
  'preset:knaben-all',
  'preset:torrentio',
  'preset:solidtorrents-video',
  'preset:torrents-csv'
]);
assert.ok(DEFAULT_MOVIE_TV_JSON_RULES.every(r => (r.factoryId === 'json' || r.factoryId === 'stremio') && r.supported && r.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID));
assert.ok(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:yts-movies').searchUrl.startsWith('https://yts.bz/'));
assert.ok(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:yts-movies').latestUrl.startsWith('https://yts.bz/'));
assert.equal(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:knaben-all').enabled, true);
assert.equal(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:torrentio').factoryId, 'stremio');
assert.equal(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:torrentio').enabled, true);
assert.equal(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:solidtorrents-video').jsonAdapter, 'generic');
assert.equal(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:solidtorrents-video').searchUrl, 'https://bitsearch.eu/api/v1/search?q={keyword}&category=Video&sort=seeders');
assert.equal(DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:torrents-csv').jsonAdapter, 'generic');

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
  normalizeKazumiRepoSubscriptionUrls,
  normalizeStremioAddonUrl,
  normalizeWebSelectorRule,
  parseBtSubscription,
  parseImportedSubscriptionPayload,
  parseKazumiIndexManifest,
  parseKazumiRuleObject,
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
assert.ok(movieRules.some(r => r.id === 'preset:yts-movies' && r.searchUrl.startsWith('https://yts.bz/')), 'default movie JSON preset must be seeded with yts.bz');
assert.ok(movieRules.some(r => r.id === 'preset:apibay-movies'), 'default apibay movie preset must be seeded');
const allRulesAfterSeed = await svc.listRules();
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:apibay-tv'));
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:apibay-other'));
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:knaben-all' && r.enabled === true), 'knaben preset must default to enabled in v5');
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:torrentio' && r.factoryId === 'stremio' && r.enabled === true), 'torrentio preset must be seeded');
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:solidtorrents-video' && r.jsonAdapter === 'generic' && r.enabled === true && r.searchUrl === 'https://bitsearch.eu/api/v1/search?q={keyword}&category=Video&sort=seeders'), 'solidtorrents preset must be seeded with bitsearch.eu');
assert.ok(allRulesAfterSeed.some(r => r.id === 'preset:torrents-csv' && r.jsonAdapter === 'generic' && r.enabled === true), 'torrents-csv preset must be seeded');
assert.equal(JSON.parse(storeText).movieTvJsonSeeded, true);
assert.equal(JSON.parse(storeText).movieTvJsonSeedVersion, 6);

// Custom Stremio site CRUD + activeStremioRules
await svc.addCustomSite('My Torrentio', 'https://stremio.example/manifest.json', {
  factoryId: 'stremio',
  categories: ['movie', 'tv']
});
let stremioRules = await svc.activeStremioRules('movie');
const addedStremio = stremioRules.find(r => r.name === 'My Torrentio');
assert.ok(addedStremio !== undefined);
assert.equal(addedStremio.searchUrl, 'https://stremio.example');
await svc.updateCustomSite(addedStremio.id, 'My Torrentio Updated', 'https://stremio2.example/manifest.json', {
  factoryId: 'stremio',
  categories: ['tv']
});
assert.ok(!(await svc.activeStremioRules('movie')).some(r => r.id === addedStremio.id));
assert.ok((await svc.activeStremioRules('tv')).some(r => r.id === addedStremio.id && r.name === 'My Torrentio Updated' && r.searchUrl === 'https://stremio2.example'));
await svc.removeCustomSite(addedStremio.id);
assert.ok(!(await svc.activeStremioRules()).some(r => r.id === addedStremio.id));

// Deleting a seeded preset must NOT resurrect it on subsequent reads.
await svc.removeCustomSite('preset:yts-movies');
const movieRulesAfterDelete = await svc.activeRulesForCategory('movie');
assert.ok(!movieRulesAfterDelete.some(r => r.id === 'preset:yts-movies'), 'deleted preset must not resurrect');
assert.ok(movieRulesAfterDelete.some(r => r.id === 'preset:apibay-movies'));

// 7. v1 -> v4 migration: yts.mx -> yts.bz, preserve knaben user state, add apibay + v4 presets, do NOT resurrect deleted eztv.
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
assert.equal(migratedYts.searchUrl, 'https://yts.bz/api/v2/list_movies.json?query_term={keyword}&limit=30');
assert.equal(migratedYts.latestUrl, 'https://yts.bz/api/v2/list_movies.json?sort_by=date_added&limit=30');
assert.equal(migratedRules.find(r => r.id === 'preset:knaben-all').enabled, true, 'existing user knaben state must be preserved');
assert.ok(migratedRules.some(r => r.id === 'preset:apibay-movies'));
assert.ok(migratedRules.some(r => r.id === 'preset:apibay-tv'));
assert.ok(migratedRules.some(r => r.id === 'preset:apibay-other'));
assert.ok(migratedRules.some(r => r.id === 'preset:torrentio'));
assert.ok(migratedRules.some(r => r.id === 'preset:solidtorrents-video'));
assert.ok(migratedRules.some(r => r.id === 'preset:torrents-csv'));
assert.ok(!migratedRules.some(r => r.id === 'preset:eztv-tv'), 'deleted v1 preset must not resurrect during v5 migration');
assert.equal(JSON.parse(storeText).movieTvJsonSeedVersion, 6);

// 7b. v2 -> v4 migration: yts.lt -> yts.bz, do NOT resurrect deleted apibay presets, add v4 presets.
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
      searchUrl: 'https://yts.lt/api/v2/list_movies.json?query_term={keyword}&limit=30',
      latestUrl: 'https://yts.lt/api/v2/list_movies.json?sort_by=date_added&limit=30',
      tier: 0, nsfw: false, enabled: true, supported: true
    }
  ],
  builtInEnabled: {},
  defaultSeeded: true,
  movieTvJsonSeeded: true,
  movieTvJsonSeedVersion: 2,
  categoryOverrides: {}
});
const v2To4Rules = await svc.listRules();
const v2To4Yts = v2To4Rules.find(r => r.id === 'preset:yts-movies');
assert.equal(v2To4Yts.searchUrl, 'https://yts.bz/api/v2/list_movies.json?query_term={keyword}&limit=30');
assert.equal(v2To4Yts.latestUrl, 'https://yts.bz/api/v2/list_movies.json?sort_by=date_added&limit=30');
assert.ok(!v2To4Rules.some(r => r.id === 'preset:apibay-movies'), 'deleted v2 preset must not resurrect during v2->v5 migration');
assert.ok(v2To4Rules.some(r => r.id === 'preset:torrentio'));
assert.ok(v2To4Rules.some(r => r.id === 'preset:solidtorrents-video' && r.searchUrl === 'https://bitsearch.eu/api/v1/search?q={keyword}&category=Video&sort=seeders'));
assert.ok(v2To4Rules.some(r => r.id === 'preset:torrents-csv'));
assert.equal(JSON.parse(storeText).movieTvJsonSeedVersion, 6);

// 7c. v3 -> v4 migration: only add new v4 presets, do NOT resurrect deleted old rules or overwrite existing switch state.
storeText = JSON.stringify({
  subscriptions: [],
  rules: [
    {
      id: 'preset:knaben-all',
      subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
      name: 'Knaben 聚合',
      description: 'Knaben 多站聚合 JSON 源',
      factoryId: 'json',
      jsonAdapter: 'knaben',
      categories: ['movie', 'tv', 'anime', 'other'],
      searchUrl: 'https://api.knaben.org/v1',
      tier: 0, nsfw: false, enabled: false, supported: true
    }
  ],
  builtInEnabled: {},
  defaultSeeded: true,
  movieTvJsonSeeded: true,
  movieTvJsonSeedVersion: 3,
  categoryOverrides: {}
});
const v3To4Rules = await svc.listRules();
assert.equal(v3To4Rules.find(r => r.id === 'preset:knaben-all').enabled, false, 'v3->v4 migration must not overwrite existing switch state');
assert.ok(!v3To4Rules.some(r => r.id === 'preset:yts-movies'), 'deleted v3 rule must not resurrect during v3->v4 migration');
assert.ok(!v3To4Rules.some(r => r.id === 'preset:eztv-tv'), 'deleted v3 rule must not resurrect during v3->v4 migration');
assert.ok(!v3To4Rules.some(r => r.id === 'preset:apibay-movies'), 'deleted v3 rule must not resurrect during v3->v4 migration');
assert.ok(v3To4Rules.some(r => r.id === 'preset:torrentio'));
assert.ok(v3To4Rules.some(r => r.id === 'preset:solidtorrents-video' && r.searchUrl === 'https://bitsearch.eu/api/v1/search?q={keyword}&category=Video&sort=seeders'));
assert.ok(v3To4Rules.some(r => r.id === 'preset:torrents-csv'));
assert.equal(JSON.parse(storeText).movieTvJsonSeedVersion, 6);

// 7d. v4 -> v5 migration: rewrite solidtorrents.to -> bitsearch.eu, preserve user enabled/categories, do NOT resurrect deleted rules.
storeText = JSON.stringify({
  subscriptions: [],
  rules: [
    {
      id: 'preset:solidtorrents-video',
      subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
      name: 'SolidTorrents',
      description: 'SolidTorrents 公开视频 JSON 源',
      factoryId: 'json',
      jsonAdapter: 'generic',
      categories: ['movie'],
      searchUrl: 'https://solidtorrents.to/api/v1/search?q={keyword}&category=Video&sort=seeders',
      jsonMapping: {
        itemsPath: 'results',
        title: 'title',
        infoHash: 'infohash',
        sizeBytes: 'size',
        seeders: 'seeders',
        pubDate: 'updatedAt'
      },
      tier: 0, nsfw: false, enabled: false, supported: true
    }
  ],
  builtInEnabled: {},
  defaultSeeded: true,
  movieTvJsonSeeded: true,
  movieTvJsonSeedVersion: 4,
  categoryOverrides: {}
});
const v4To5Rules = await svc.listRules();
const migratedSolid = v4To5Rules.find(r => r.id === 'preset:solidtorrents-video');
assert.ok(migratedSolid !== undefined);
assert.equal(migratedSolid.searchUrl, 'https://bitsearch.eu/api/v1/search?q={keyword}&category=Video&sort=seeders');
assert.equal(migratedSolid.enabled, false, 'v4->v5 migration must preserve user enabled state');
assert.deepEqual(migratedSolid.categories, ['movie'], 'v4->v5 migration must preserve user categories');
assert.ok(!v4To5Rules.some(r => r.id === 'preset:yts-movies'), 'deleted v4 rule must not resurrect during v4->v5 migration');
assert.ok(!v4To5Rules.some(r => r.id === 'preset:torrentio'), 'deleted v4 rule must not resurrect during v4->v5 migration');
assert.equal(JSON.parse(storeText).movieTvJsonSeedVersion, 6);

// 7e. v5 -> v6 migration: clear dead latestUrl on preset:torrents-csv, preserve user enabled/categories, do NOT resurrect deleted rules.
storeText = JSON.stringify({
  subscriptions: [],
  rules: [
    {
      id: 'preset:torrents-csv',
      subscriptionId: CUSTOM_SITE_SUBSCRIPTION_ID,
      name: 'Torrents-CSV',
      description: 'Torrents-CSV 公开 JSON 源',
      factoryId: 'json',
      jsonAdapter: 'generic',
      categories: ['movie'],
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
      tier: 0, nsfw: false, enabled: false, supported: true
    }
  ],
  builtInEnabled: {},
  defaultSeeded: true,
  movieTvJsonSeeded: true,
  movieTvJsonSeedVersion: 5,
  categoryOverrides: {}
});
const v5To6Rules = await svc.listRules();
const migratedCsv = v5To6Rules.find(r => r.id === 'preset:torrents-csv');
assert.ok(migratedCsv !== undefined);
assert.equal(migratedCsv.latestUrl, undefined, 'v5->v6 migration must clear dead torrents-csv latestUrl');
assert.equal(migratedCsv.searchUrl, 'https://torrents-csv.com/service/search?q={keyword}&size=40');
assert.equal(migratedCsv.enabled, false, 'v5->v6 migration must preserve user enabled state');
assert.deepEqual(migratedCsv.categories, ['movie'], 'v5->v6 migration must preserve user categories');
assert.ok(!v5To6Rules.some(r => r.id === 'preset:yts-movies'), 'deleted v5 rule must not resurrect during v5->v6 migration');
assert.ok(!v5To6Rules.some(r => r.id === 'preset:torrentio'), 'deleted v5 rule must not resurrect during v5->v6 migration');
assert.equal(JSON.parse(storeText).movieTvJsonSeedVersion, 6);

// 8. EZTV limit>=100 enforcement and client-side keyword filtering
assert.equal(
  ensureEztvMinLimit('https://eztv.example/api/get-torrents?limit=50&page=1', 100),
  'https://eztv.example/api/get-torrents?limit=100&page=1'
);
assert.equal(
  ensureEztvMinLimit('https://eztv.example/api/get-torrents?limit=120&page=1', 100),
  'https://eztv.example/api/get-torrents?limit=120&page=1'
);
assert.equal(
  ensureEztvMinLimit('https://eztv.example/api/get-torrents?page=1', 100),
  'https://eztv.example/api/get-torrents?page=1&limit=100'
);
{
  const sampleItems = [
    { id: '1', site: 'eztv', title: 'Severance.S02E03.1080p.WEB-DL-EZTV' },
    { id: '2', site: 'eztv', title: 'Andor S01E05 1080p WEB h264-EZTV' },
    { id: '3', site: 'eztv', title: 'The.Last.of.Us.S02E01.2160p.WEB' }
  ];
  assert.deepEqual(filterBtItemsByKeyword(sampleItems, '').map(i => i.id), ['1', '2', '3']);
  assert.deepEqual(filterBtItemsByKeyword(sampleItems, 'severance s02').map(i => i.id), ['1']);
  assert.deepEqual(filterBtItemsByKeyword(sampleItems, 'Andor').map(i => i.id), ['2']);
  assert.deepEqual(filterBtItemsByKeyword(sampleItems, 'The Last of Us').map(i => i.id), ['3']);
  assert.deepEqual(filterBtItemsByKeyword(sampleItems, 'NonExistent Show').map(i => i.id), []);
}

// 9. YTS mirror origin rewriting
assert.deepEqual(YTS_API_ORIGINS, ['https://yts.bz', 'https://yts.am', 'https://yts.lt', 'https://movies-api.accel.li']);
assert.equal(
  rewriteYtsOrigin('https://yts.mx/api/v2/list_movies.json?query_term=dune&limit=30', 'https://yts.bz'),
  'https://yts.bz/api/v2/list_movies.json?query_term=dune&limit=30'
);
assert.equal(
  rewriteYtsOrigin('https://yts.lt/api/v2/list_movies.json?sort_by=date_added', 'https://yts.am'),
  'https://yts.am/api/v2/list_movies.json?sort_by=date_added'
);
assert.equal(
  rewriteYtsOrigin('https://yts.bz/api/v2/list_movies.json?limit=10', 'https://yts.lt/'),
  'https://yts.lt/api/v2/list_movies.json?limit=10'
);
assert.equal(
  rewriteYtsOrigin('https://yts.am/api/v2/list_movies.json', 'https://yts.bz'),
  'https://yts.bz/api/v2/list_movies.json'
);
assert.equal(
  rewriteYtsOrigin('https://yts.bz/api/v2/list_movies.json?limit=10', 'https://movies-api.accel.li'),
  'https://movies-api.accel.li/api/v2/list_movies.json?limit=10'
);
assert.equal(
  rewriteYtsOrigin('https://yts.example/api/v2/list_movies.json', 'https://yts.bz'),
  'https://yts.example/api/v2/list_movies.json',
  'non-YTS custom host must not be rewritten'
);
assert.equal(
  rewriteYtsOrigin('https://yts.bz/api/v2/list_movies.json', 'https://evil.example'),
  'https://yts.bz/api/v2/list_movies.json',
  'untrusted target origin must not rewrite'
);

// 10. BtStremioModel tests
assert.equal(normalizeStremioAddonUrl('https://torrentio.strem.fun/manifest.json'), 'https://torrentio.strem.fun');
assert.equal(normalizeStremioAddonUrl('https://torrentio.strem.fun/sort=seeders/manifest.json'), 'https://torrentio.strem.fun/sort=seeders');
assert.equal(normalizeStremioAddonUrl('http://torrentio.strem.fun/manifest.json'), undefined);
assert.equal(normalizeStremioAddonUrl('ftp://torrentio.strem.fun'), undefined);
assert.equal(normalizeStremioAddonUrl(''), undefined);

assert.equal(
  buildStremioStreamUrl('https://torrentio.strem.fun/manifest.json', 'movie', 'tt15239678'),
  'https://torrentio.strem.fun/stream/movie/tt15239678.json'
);
assert.equal(
  buildStremioStreamUrl('https://torrentio.strem.fun/', 'series', 'tt11280740', 2, 3),
  'https://torrentio.strem.fun/stream/series/tt11280740%3A2%3A3.json'
);
assert.equal(buildStremioStreamUrl('https://torrentio.strem.fun', 'movie', 'invalid-id'), undefined);
assert.equal(buildStremioStreamUrl('https://torrentio.strem.fun', 'series', 'tt11280740', 0, 1), undefined);
assert.equal(buildStremioStreamUrl('https://torrentio.strem.fun', 'series', 'tt11280740', 1), undefined);
assert.equal(buildStremioStreamUrl('http://torrentio.strem.fun', 'movie', 'tt15239678'), undefined);

const stremioPayload = JSON.stringify({
  streams: [
    {
      name: 'Torrentio\n4k DV HDR',
      title: 'Dune.Part.Two.2024.2160p.DV.HDR10+.TrueHD.Atmos.Remux-FraMeSToR\n👤 320 💾 62.5 GB ⚙️ 1337x',
      infoHash: hashA,
      fileIdx: 2,
      sources: [
        'tracker:https://tracker.example/announce',
        'tracker:http://insecure.example/announce',
        'dht:' + hashA
      ],
      behaviorHints: { filename: 'Dune.Part.Two.2024.2160p.DV.HDR10+.TrueHD.Atmos.Remux-FraMeSToR.mkv' }
    },
    {
      name: 'Direct HTTP Stream',
      title: 'Should be skipped',
      url: 'https://cdn.example/video.mp4'
    }
  ]
});
const stremioItems = parseStremioStreams(stremioPayload, 'stremio-1', 'Torrentio');
assert.equal(stremioItems.length, 1, 'HTTP-only stream must be skipped silently');
assert.equal(stremioItems[0].infoHash, hashA);
assert.equal(stremioItems[0].fileIdx, 2);
assert.equal(stremioItems[0].seeders, 320);
assert.equal(stremioItems[0].sizeBytes, Math.round(62.5 * 1024 * 1024 * 1024));
assert.equal(stremioItems[0].sourceName, 'Torrentio · 1337x');
assert.equal(stremioItems[0].exactMatch, true);
assert.ok(stremioItems[0].magnetUrl.includes('&tr=' + encodeURIComponent('https://tracker.example/announce')));
assert.ok(!stremioItems[0].magnetUrl.includes('insecure.example'));

const stremioCommaEmoji = parseStremioStreams(JSON.stringify({
  streams: [{
    name: 'Torrentio\n1080p',
    title: 'Show.S01E01.1080p.WEB-DL\n👤 1,234 💾 2.5 GB ⚙️ 1337x 🇬🇧',
    infoHash: hashB
  }]
}), 'stremio-1', 'Torrentio');
assert.equal(stremioCommaEmoji.length, 1);
assert.equal(stremioCommaEmoji[0].seeders, 1234);
assert.equal(stremioCommaEmoji[0].sourceName, 'Torrentio · 1337x');
assert.throws(() => parseStremioStreams('{invalid json', 'stremio-1'), /BT_STREMIO_INVALID_RESPONSE/);

// 11. BtJsonModel v4 helpers & generic JSON adapter
assert.equal(
  buildEztvImdbUrl('https://eztvx.to/api/get-torrents?limit=50', 'tt11280740'),
  'https://eztvx.to/api/get-torrents?imdb_id=11280740&limit=100&page=1'
);
assert.equal(buildEztvImdbUrl('http://eztvx.to/api/get-torrents', 'tt11280740'), undefined);
assert.equal(buildEztvImdbUrl('https://eztvx.to/api/get-torrents', 'bad'), undefined);
assert.equal(
  buildYtsImdbUrl('https://yts.bz/api/v2/list_movies.json?query_term=dune', 'tt15239678'),
  'https://yts.bz/api/v2/list_movies.json?query_term=tt15239678&limit=20'
);
assert.equal(buildYtsImdbUrl('https://yts.bz/api/v2/list_movies.json', 'invalid'), undefined);
assert.deepEqual(knabenCategoriesForBtCategory('movie'), [3000000]);
assert.deepEqual(knabenCategoriesForBtCategory('tv'), [2000000]);
assert.deepEqual(knabenCategoriesForBtCategory('anime'), [6000000]);
assert.equal(knabenCategoriesForBtCategory('other'), undefined);

const solidPayload = JSON.stringify({
  results: [{
    title: 'Dune.Part.Two.2024.2160p.WEB-DL-FLUX',
    infohash: hashA,
    size: 5368709120,
    seeders: 180,
    updatedAt: '2026-12-20T10:00:00Z'
  }]
});
const solidItems = parseBtGenericJsonResponse(solidPayload, {
  itemsPath: 'results',
  title: 'title',
  infoHash: 'infohash',
  sizeBytes: 'size',
  seeders: 'seeders',
  pubDate: 'updatedAt'
}, 'solid-1', 'SolidTorrents');
assert.equal(solidItems.length, 1);
assert.equal(solidItems[0].infoHash, hashA);
assert.equal(solidItems[0].seeders, 180);
assert.equal(solidItems[0].sizeBytes, 5368709120);
assert.equal(solidItems[0].pubDateMs, Date.parse('2026-12-20T10:00:00Z'));

const csvPayload = JSON.stringify({
  torrents: [{
    name: 'Severance.S02E01.1080p.WEB-DL',
    infohash: hashB,
    size_bytes: 2147483648,
    seeders: 90,
    created_unix: 1737000000
  }]
});
const csvItems = parseBtGenericJsonResponse(csvPayload, {
  itemsPath: 'torrents',
  title: 'name',
  infoHash: 'infohash',
  sizeBytes: 'size_bytes',
  seeders: 'seeders',
  pubDate: 'created_unix'
}, 'csv-1', 'Torrents-CSV');
assert.equal(csvItems.length, 1);
assert.equal(csvItems[0].infoHash, hashB);
assert.equal(csvItems[0].seeders, 90);
assert.equal(csvItems[0].sizeBytes, 2147483648);
assert.equal(csvItems[0].pubDateMs, 1737000000 * 1000);

// 12. BtQualityModel tests
const dvTags = parseBtQualityTags('Dune.Part.Two.2024.2160p.DV.HDR10+.TrueHD.Atmos.Remux.CHS-FraMeSToR', undefined, 250);
assert.equal(dvTags.hdr, 'DV+HDR');
assert.equal(dvTags.audio, 'Atmos');
assert.equal(dvTags.source, 'Remux');
assert.equal(dvTags.releaseGroup, 'FraMeSToR');
assert.equal(dvTags.hasChineseSub, true);
const chips = formatBtQualityTagChips(dvTags);
assert.deepEqual(chips, ['DV+HDR', 'Atmos', 'Remux', '中字', 'FraMeSToR']);

const hdr10PlusTags = parseBtQualityTags('Interstellar.2014.2160p.HDR10+.BluRay.x265-GROUP');
assert.equal(hdr10PlusTags.hdr, 'HDR10+');
assert.equal(hdr10PlusTags.source, 'BluRay');
assert.equal(hdr10PlusTags.codec, 'HEVC');

const qItems = [
  { title: 'Show.2160p.DV.Atmos.Remux-A', resolution: '2160p', seeders: 20, sizeBytes: 5000, pubDateMs: 100, qualityTags: dvTags },
  { title: 'Show.1080p.WEB-DL-B', resolution: '1080p', seeders: 300, sizeBytes: 1000, pubDateMs: 300, qualityTags: parseBtQualityTags('Show.1080p.WEB-DL-B', undefined, 300) },
  { title: 'Show.2160p.HDR10+.BluRay-C', resolution: '2160p', seeders: 50, sizeBytes: 9000, pubDateMs: 200, qualityTags: hdr10PlusTags }
];
assert.equal(matchesBtTagFilter(qItems[0], '4k'), true);
assert.equal(matchesBtTagFilter(qItems[1], '4k'), false);
assert.equal(matchesBtTagFilter(qItems[0], 'hdr_dolby'), true);
assert.equal(matchesBtTagFilter(qItems[2], 'hdr_dolby'), true);
assert.equal(matchesBtTagFilter(qItems[1], 'hdr_dolby'), false);
// Legacy filter value compatibility
assert.equal(matchesBtTagFilter(qItems[0], 'hdr'), true);
assert.equal(matchesBtTagFilter(qItems[0], 'dolby'), true);
assert.equal(matchesBtTagFilter(qItems[2], 'dolby'), false);
assert.equal(matchesBtTagFilter(qItems[0], 'remux'), true);
assert.equal(matchesBtTagFilter(qItems[2], 'remux'), false);
assert.equal(sortBtMergedItems(qItems, 'seeders')[0].title, qItems[1].title);
assert.equal(sortBtMergedItems(qItems, 'size')[0].title, qItems[2].title);
assert.equal(sortBtMergedItems(qItems, 'newest')[0].title, qItems[1].title);
assert.equal(sortBtMergedItems(qItems, 'recommended')[0].title, qItems[0].title);

// Baseline junk/SD quality helpers
assert.equal(isObviousNonVideoItem('Dune.Soundtrack.OST.MP3'), true);
assert.equal(isObviousNonVideoItem('Signal.eBook.pdf'), true);
assert.equal(isObviousNonVideoItem('Dune.2024.1080p.WEB-DL.mkv'), false);
assert.equal(isLowQualityCamJunk('Movie.2026.HDCAM.x264'), true);
assert.equal(isLowQualityCamJunk('Movie.2026.1080p.CAMRip'), true);
assert.equal(isLowQualityCamJunk('Movie.2026.1080p.BluRay'), false);
assert.equal(isLowQualityCamJunk('Show.S01E01.1080p.WEB-DL.ts'), false);
assert.equal(isLowQualityCamJunk('[Group] Anime - 01 [1080p][TC].mkv'), false);
assert.equal(isLowQualityCamJunk('[Group] Anime - 01 [1080p][SC&TC].mkv'), false);
for (const junk of ['Movie.2026.HDTS.x264', 'Movie.2026.TELESYNC.x264', 'Movie.2026.TELECINE.x264', 'Movie.2026.DVDSCR.x264']) {
  assert.equal(isLowQualityCamJunk(junk), true, `${junk} must be rejected`);
}
assert.equal(parseBtQualityTags('Movie.2024.1080p.BluRay [QxR]').releaseGroup, 'QxR');
assert.equal(parseBtQualityTags('Movie.2024.1080p.BluRay [YTS.MX]').releaseGroup, 'YTS.MX');
assert.equal(parseBtQualityTags('Movie.2024.1080p.WEB-DL [TGx]').releaseGroup, 'TGx');
assert.equal(parseBtQualityTags('Dune.2024.2160p.Remux-FraMeSToR.mkv').releaseGroup, 'FraMeSToR');
for (const nonGroup of ['Movie.2024.DDP5.1-5.1', 'Movie.2024.Dolby-Vision', 'Movie.2024.1080p-IMAX']) {
  assert.equal(parseBtQualityTags(nonGroup).releaseGroup, undefined, `${nonGroup} must not extract a bogus group`);
}
assert.equal(isSdLowQuality('Frisco King S01E01 480p x264-mSD'), true);
assert.equal(isSdLowQuality('Movie.2024.576p.WEB-DL'), true);
assert.equal(isSdLowQuality('Movie.2024.540p.WEB-DL'), true);
assert.equal(isSdLowQuality('Movie.2024.XviD'), true);
assert.ok(
  parseBtQualityTags('Movie.2024.2160p.TrueHD.Atmos.Remux', undefined, 50).qualityScore >
  parseBtQualityTags('Movie.2024.2160p.DDP.Atmos.Remux', undefined, 50).qualityScore,
  'TrueHD Atmos must score higher than DDP Atmos'
);
assert.equal(parseBtQualityTags('Movie.2024.1080p.WEB-DL 🇹🇼').hasChineseSub, true);
assert.equal(parseBtQualityTags('Movie.2024.1080p.WEB-DL 🇭🇰').hasChineseSub, true);
assert.equal(isSdLowQuality('Show S01E01 x264-mSD'), true);
assert.equal(isSdLowQuality('Show S01E01', '480p'), true);
assert.equal(isSdLowQuality('Show S01E01 1080p WEB-DL', '1080p'), false);

const mixedQuality = [
  { title: 'Show.2024.eBook.pdf' },
  { title: 'Show.2024.HDCAM.x264' },
  { title: 'Show.2024.480p.x264-mSD', resolution: '480p' },
  { title: 'Show.2024.1080p.WEB-DL', resolution: '1080p' }
];
assert.deepEqual(filterBtQualityBaseline(mixedQuality, 'tv').map(i => i.title), ['Show.2024.1080p.WEB-DL']);
const allSdFallback = [
  { title: 'Show.2024.eBook.pdf' },
  { title: 'Show.2024.480p.x264-mSD', resolution: '480p' },
  { title: 'Show.2024.360p.SDTV', resolution: '360p' }
];
assert.deepEqual(filterBtQualityBaseline(allSdFallback, 'tv').map(i => i.title), [
  'Show.2024.480p.x264-mSD',
  'Show.2024.360p.SDTV'
]);
assert.deepEqual(filterBtQualityBaseline(mixedQuality, 'anime').map(i => i.title), mixedQuality.map(i => i.title));

const relItems = [
  { title: 'Dune.Part.Two.2024.2160p.WEB-DL' },
  { title: 'Dune.1984.1080p.BluRay' },
  { title: 'Unrelated.Movie.2024.1080p' },
  { title: '沙丘2 中字 1080p' },
  { title: 'Exact.Match.WrongYear.1999.1080p', exactMatch: true }
];
const filteredRel = filterBtItemsByRelevance(relItems, {
  keyword: 'Dune Part Two 2024',
  year: 2024,
  expectedTitles: ['Dune: Part Two', '沙丘2'],
  category: 'movie'
});
assert.deepEqual(filteredRel.map(i => i.title), [
  'Dune.Part.Two.2024.2160p.WEB-DL',
  '沙丘2 中字 1080p',
  'Exact.Match.WrongYear.1999.1080p'
]);

// Non-Latin reference title without Latin fallback must drop unrelated English TV junk.
const koreanFiltered = filterBtItemsByRelevance([
  { title: 'Frisco King S01E01 480p x264-mSD' },
  { title: '시그널 Signal S01E01 1080p WEB-DL' },
  { title: '시그널.E02.720p.HDTV' }
], {
  keyword: '시그널',
  expectedTitles: ['시그널', '信号'],
  category: 'tv'
});
assert.deepEqual(koreanFiltered.map(i => i.title), [
  '시그널 Signal S01E01 1080p WEB-DL',
  '시그널.E02.720p.HDTV'
]);

// Multi-token Latin title requires at least 2 matching tokens when available.
const multiTokenFiltered = filterBtItemsByRelevance([
  { title: 'Signal.2016.S01E01.1080p.WEB-DL' },
  { title: 'Bad.Signal.Story.S01E01.1080p.WEB-DL' },
  { title: 'The.Last.of.Us.S01E01.1080p.WEB-DL' },
  { title: 'Last.Holiday.S01E01.1080p.WEB-DL' }
], {
  keyword: 'The Last of Us',
  expectedTitles: ['The Last of Us'],
  category: 'tv'
});
assert.deepEqual(multiTokenFiltered.map(i => i.title), [
  'The.Last.of.Us.S01E01.1080p.WEB-DL'
]);

assert.equal(extractMediaTitlePart('Smoke.Signal.2024.1080p.WEB-DL'), 'Smoke.Signal');
assert.equal(extractMediaTitlePart('Game.of.Thrones.S08.2019.2160p'), 'Game.of.Thrones');
assert.deepEqual(filterBtItemsByRelevance([
  { title: 'Smoke.Signal.2016.S01E01.1080p.WEB-DL' },
  { title: 'Signal.2024.S01E01.1080p.WEB-DL' },
  { title: 'Signal.2016.S01E01.1080p.WEB-DL' }
], {
  keyword: 'Signal',
  year: 2016,
  expectedTitles: ['Signal'],
  category: 'tv'
}).map(i => i.title), ['Signal.2016.S01E01.1080p.WEB-DL']);
assert.deepEqual(filterBtItemsByRelevance([
  { title: 'Dune.Prophecy.2024.2160p.WEB-DL' },
  { title: 'Dune.Part.Two.2024.2160p.WEB-DL' }
], {
  keyword: 'Dune Part Two 2024',
  year: 2024,
  expectedTitles: ['Dune: Part Two'],
  category: 'movie'
}).map(i => i.title), ['Dune.Part.Two.2024.2160p.WEB-DL']);
assert.deepEqual(filterBtItemsByRelevance([
  { title: 'Game.of.Thrones.S08.2019.2160p.BluRay' }
], {
  keyword: 'Game of Thrones',
  year: 2011,
  expectedTitles: ['Game of Thrones'],
  category: 'tv'
}).map(i => i.title), ['Game.of.Thrones.S08.2019.2160p.BluRay']);

// 13. AggregateDiscoveryModel season/episode cards & keyword candidates
assert.deepEqual(extractBtSeasonInfo('Show.S02E03.1080p'), { season: 2, isMultiSeason: false });
assert.deepEqual(extractBtSeasonInfo('Show.S01-S03.Complete.1080p'), { isMultiSeason: true });
assert.deepEqual(extractBtSeasonInfo('Show.Season.1-2.1080p'), { isMultiSeason: true });
const seasonCards = buildEpisodeCards(
  [],
  [],
  [
    { title: 'Show.S01E01.1080p.WEB-DL' },
    { title: 'Show.S02E03.1080p.WEB-DL' },
    { title: 'Show.S01-S02.Complete.1080p.WEB-DL' },
    { title: 'Show [01–12] 1080p' },
    { title: 'Show.S02E01-E02.1080p.WEB-DL' },
    { title: 'The.100.S02.1080p.WEB-DL' }
  ],
  2
);
assert.deepEqual(seasonCards.map(c => c.key), ['ep:3', 'collection']);
assert.equal(seasonCards[0].btItems[0].title, 'Show.S02E03.1080p.WEB-DL');
assert.deepEqual(seasonCards[1].btItems.map(i => i.title), [
  'Show.S01-S02.Complete.1080p.WEB-DL',
  'Show [01–12] 1080p',
  'Show.S02E01-E02.1080p.WEB-DL',
  'The.100.S02.1080p.WEB-DL'
]);

const enMovie = { key: 'm1', category: 'movie', title: '沙丘2', originalTitle: 'Dune: Part Two', year: 2024 };
const enMovieKeywords = buildBtSearchKeywords(enMovie);
assert.ok(enMovieKeywords.includes('Dune Part Two 2024'), 'must include colon-stripped keyword candidate');
assert.equal(pickDefaultBtSearchKeyword(enMovie, enMovieKeywords), 'Dune: Part Two 2024');
const cjkMovie = { key: 'm2', category: 'movie', title: '流浪地球2', originalTitle: '流浪地球2', year: 2023 };
assert.equal(pickDefaultBtSearchKeyword(cjkMovie, buildBtSearchKeywords(cjkMovie)), '流浪地球2');
const tvWork = { key: 't1', category: 'tv', title: '人生切割术', originalTitle: 'Severance', year: 2022 };
assert.equal(pickDefaultBtSearchKeyword(tvWork, buildBtSearchKeywords(tvWork)), 'Severance');
const animeWork = { key: 'a1', category: 'anime', title: '葬送的芙莉莲', originalTitle: '葬送のフリーレン', year: 2023 };
assert.equal(pickDefaultBtSearchKeyword(animeWork, buildBtSearchKeywords(animeWork)), '葬送的芙莉莲');

// 14. Static UI source contracts
const pickerSrc = readFileSync(new URL('../entry/src/main/ets/components/bt/BtFilePickerDialog.ets', import.meta.url), 'utf8');
assert.ok(pickerSrc.includes('preferredFileIndex'), 'BtFilePickerDialog must support preferredFileIndex');
const downloadRowSlice = pickerSrc.slice(pickerSrc.indexOf('private downloadRow('), pickerSrc.indexOf('private hasDownloads('));
assert.ok(downloadRowSlice.includes('displayTorrentPath(file.path)'), 'BtFilePickerDialog download mode must call displayTorrentPath');
const customSiteSrc = readFileSync(new URL('../entry/src/main/ets/components/settings/BtCustomSiteDialog.ets', import.meta.url), 'utf8');
assert.ok(customSiteSrc.includes('Stremio 插件'), 'BtCustomSiteDialog must include Stremio 插件');
const btSettingsSrc = readFileSync(new URL('../entry/src/main/ets/components/settings/pages/BtSettingsPage.ets', import.meta.url), 'utf8');
assert.ok(btSettingsSrc.includes("'Stremio'"), "BtSettingsPage must include 'Stremio' badge");
const detailSrc = readFileSync(new URL('../entry/src/main/ets/pages/AggregateDetailPage.ets', import.meta.url), 'utf8');
assert.ok(detailSrc.includes('queryStremioEpisode'), 'AggregateDetailPage must call queryStremioEpisode');
for (const token of ["'4k'", "'hdr_dolby'", "'remux'", "'recommended'", "'seeders'", "'size'", "'newest'", 'englishTitle', 'filterBtQualityBaseline', 'stremioFailures', 'episodeStremioCache', 'onlySeeded', '清空筛选', 'maxPanelWidth: 560']) {
  assert.ok(detailSrc.includes(token), `AggregateDetailPage must include token ${token}`);
}
assert.ok(!detailSrc.includes('EPISODE_GROUP_ITEMS'), 'AggregateDetailPage must not include legacy EPISODE_GROUP_ITEMS');
assert.ok(!detailSrc.includes('MOVIE_GROUP_ITEMS'), 'AggregateDetailPage must not include legacy MOVIE_GROUP_ITEMS');

console.log('PASS: BT sources v2 (v6 presets migration, Stremio, generic JSON, quality tags/baseline/sort/relevance, keywords, UI contracts).');
