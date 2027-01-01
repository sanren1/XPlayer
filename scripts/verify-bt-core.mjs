import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import {
  DEFAULT_DMHY_BASE_URL, DEFAULT_MIKAN_BASE_URL, DEFAULT_TRACKER_LIST_URL,
  parseTrackerList, sanitizeBtBaseUrl
} from '../entry/src/main/ets/media/TrackerListModel.ts';
import { decodePreferences, encodePreferences, withPreferences } from '../entry/src/main/ets/data/PreferencesModel.ts';
import {
  BT_STREAM_CACHE_LIMIT_BYTES, findMatchingSubtitleFiles, formatBtErrorMessage, matchBtSelectedFiles, planBtCacheEviction,
  sanitizeTorrentFileName
} from '../entry/src/main/ets/media/BtStreamModel.ts';
import { MAX_RANGE_PROXY_CONNECTIONS, ReadOnlyRangeProxyCore, inferVideoContentType } from '../entry/src/main/ets/media/ReadOnlyRangeProxyCore.ts';
import { btContinueMagnet } from '../entry/src/main/ets/data/UnifiedContinueModel.ts';
import { btExtra, btPlaybackTitle, compareBtFilePaths } from '../entry/src/main/ets/components/bt/BtFileOrder.ts';
import { planBtSavePaths, splitBtRelativePath } from '../entry/src/main/ets/media/BtFileTreeModel.ts';
import { MAX_BT_RSS_BYTES, btResourceLocations, collectSubgroups, decodeXmlEntities, filterBtItems, mergeCrossSiteItems, parseDmhyRss, parseGenericBtRss, parseMikanRss } from
  '../entry/src/main/ets/media/BtRssModel.ts';

const mixed = [
  '# Tracker list', '', ' http://tracker.example.org:1337/announce ',
  'udp://tracker.example.org:1337/announce', 'http://tracker.example.org:1337/announce',
  'https://tracker.example.org:443/announce', 'wss://tracker.example.org/announce'
].join('\r\n');
assert.deepEqual(parseTrackerList(mixed), [
  'http://tracker.example.org:1337/announce', 'udp://tracker.example.org:1337/announce',
  'https://tracker.example.org:443/announce'
]);
const long = Array.from({ length: 200 }, (_, i) => `udp://tracker-${i}.example.org:1337/announce`).join('\n');
assert.equal(parseTrackerList(long).length, 150);
assert.equal(parseTrackerList(long, 200).length, 150);
assert.equal(parseTrackerList(long, 5).length, 5);

const fallback = 'https://default.example.org';
assert.equal(sanitizeBtBaseUrl('https://mikanani.me/', fallback), 'https://mikanani.me');
assert.equal(sanitizeBtBaseUrl('https://mirror.example.org:8443/bt/', fallback), 'https://mirror.example.org:8443/bt');
for (const invalid of ['http://mikanani.me', 'javascript:alert(1)', 'not-a-url', 'https://',
  'https://x.example.org:65536', 'https://user:pass@x.example.org', 'https://x.example.org\\@y.example.org']) {
  assert.equal(sanitizeBtBaseUrl(invalid, fallback), fallback);
}

const localFolders = [{ uri: 'file://docs/storage/Users/currentUser/Movies', title: 'Movies', status: 'ready' }];
const servers = [{ id: 's1', name: 'NAS', scheme: 'https', host: 'nas.local', port: 5006, path: '/dav',
  username: 'me', authType: 'digest' }];
const old = JSON.stringify({ schemaVersion: 2, defaultEngine: 'mpv', rememberPlaybackPosition: true,
  localFolders, servers });
const decoded = decodePreferences(old);
assert.equal(decoded.status, 'valid');
assert.equal(decoded.settings.mikanBaseUrl, DEFAULT_MIKAN_BASE_URL);
assert.equal(decoded.settings.dmhyBaseUrl, DEFAULT_DMHY_BASE_URL);
assert.equal(decoded.settings.btTrackerListUrl, DEFAULT_TRACKER_LIST_URL);
assert.equal(decoded.settings.btMaxConcurrentDownloads, 2);
assert.equal(decoded.settings.btUploadLimitKbps, 512);
assert.equal(decoded.settings.btDownloadLimitKbps, 0);
assert.equal(decoded.settings.btEnableDht, true);
assert.equal(decoded.settings.btEnableLsd, true);
assert.equal(decoded.settings.btPrebufferMb, 2);
const configured = withPreferences(decoded.settings, { btMaxConcurrentDownloads: 3, btUploadLimitKbps: 2048,
  btDownloadLimitKbps: 10240, btEnableDht: false, btEnableLsd: false, btPrebufferMb: 4, btStreamCacheLimitMb: 4096 });
const decodedConfigured = decodePreferences(encodePreferences(configured)).settings;
for (const field of ['btMaxConcurrentDownloads', 'btUploadLimitKbps', 'btDownloadLimitKbps', 'btEnableDht',
  'btEnableLsd', 'btPrebufferMb', 'btStreamCacheLimitMb']) assert.equal(decodedConfigured[field], configured[field]);
const invalidBt = decodePreferences(JSON.stringify({ ...JSON.parse(old), btMaxConcurrentDownloads: 12,
  btUploadLimitKbps: -1, btDownloadLimitKbps: 2, btEnableDht: 'false', btPrebufferMb: 3 })).settings;
assert.equal(invalidBt.btMaxConcurrentDownloads, 2);
assert.equal(invalidBt.btUploadLimitKbps, 512);
assert.equal(invalidBt.btDownloadLimitKbps, 0);
assert.equal(invalidBt.btEnableDht, true);
assert.equal(invalidBt.btPrebufferMb, 2);
const patched = withPreferences(decoded.settings, { mikanBaseUrl: 'https://mirror.example.org/' });
const roundTrip = decodePreferences(encodePreferences(patched)).settings;
assert.deepEqual(roundTrip.localFolders, localFolders);
assert.equal(decoded.settings.servers.length, 1);
assert.deepEqual(roundTrip.servers, decoded.settings.servers);
assert.equal(roundTrip.mikanBaseUrl, 'https://mirror.example.org');
console.log('PASS: Tracker filtering and legacy BT preference upgrade.');

assert.equal(sanitizeTorrentFileName('../../evil/ep01.mkv'), 'ep01.mkv');
assert.equal(sanitizeTorrentFileName('/etc/passwd'), 'passwd');
assert.equal(sanitizeTorrentFileName('C:\\bad\\わ.mkv'), 'わ.mkv');
assert.equal(sanitizeTorrentFileName('../..'), '');
assert.equal(sanitizeTorrentFileName('bad\u0000.mkv'), '');
const files = [
  { index: 0, path: 'series/ep01.mkv', size: 99, isVideo: true },
  { index: 1, path: 'series/ep01.zh.ass', size: 4, isVideo: false },
  { index: 2, path: 'series/subs/ep01.srt', size: 4, isVideo: false },
  { index: 3, path: 'series/ep02.ass', size: 4, isVideo: false },
  { index: 4, path: 'series/../ep01.ass', size: 4, isVideo: false },
  { index: 5, path: 'series/ep01.ass.exe', size: 4, isVideo: false }
];
assert.deepEqual(findMatchingSubtitleFiles(files, 0).map(file => file.index), [1, 2]);
const gib = 1024 ** 3;
assert.deepEqual(planBtCacheEviction([
  { name: 'current', sizeBytes: 1.5 * gib, accessMs: 4 },
  { name: 'old', sizeBytes: gib, accessMs: 1 },
  { name: 'new', sizeBytes: 0.3 * gib, accessMs: 3 }
], BT_STREAM_CACHE_LIMIT_BYTES, 'current'), ['old']);
assert.deepEqual(planBtCacheEviction([
  { name: 'large', sizeBytes: 2.5 * gib, accessMs: 6 }
], BT_STREAM_CACHE_LIMIT_BYTES), ['large']);

const token = 'a'.repeat(64);
const rangeCore = new ReadOnlyRangeProxyCore({
  size: 64, readAt: async ({ offset, length }) => Uint8Array.from({ length }, (_, i) => offset + i).buffer,
  close: async () => {}
}, token, { btStream: true });
const req = (range, key = token) =>
  `GET /stream/${key} HTTP/1.1\r\nHost: 127.0.0.1\r\n${range === undefined ? '' : `Range: bytes=${range}\r\n`}\r\n`;
const replies = await Promise.all(['0-3', '60-63', '0-', '64-', undefined].map(r => rangeCore.handleRequest(req(r))));
const decode = bytes => new TextDecoder().decode(bytes);
for (const reply of replies.slice(0, 3)) assert.match(decode(reply), /^HTTP\/1\.1 206/);
assert.deepEqual([...replies[1].slice(-4)], [60, 61, 62, 63]);
assert.match(decode(replies[3]), /^HTTP\/1\.1 416/);
assert.match(decode(replies[3]), /Content-Range: bytes \*\/64/);
assert.match(decode(replies[4]), /^HTTP\/1\.1 200/);
assert.match(decode(await rangeCore.handleRequest(req('0-3', 'f'.repeat(64)))), /^HTTP\/1\.1 403/);
const read = path => readFileSync(new URL(`../entry/src/main/${path}`, import.meta.url), 'utf8');
const proxy = read('ets/media/LoopbackBtRangeProxy.ets');
assert.match(proxy, /startFile\([\s\S]+readFileRange\(taskId, fileIndex, range\.offset, range\.length/);
assert.match(proxy, /btStream: true/);
assert.match(proxy, /BT_PROXY_BUFFER_BYTES: number = 24 \* 1024 \* 1024/);
assert.match(proxy, /getLastReadOffset\(\): number/);
const session = read('ets/media/BtStreamSession.ets');
assert.match(session, /BUFFER_TIMEOUT_MS: number = 60_000/);
assert.match(session, /prebufferMb \* MIB[\s\S]*1024 \* 1024/);
assert.match(session, /removeTaskAsync\(taskId, true\)[\s\S]*await this\.proxy\.close\(\)/);
assert.match(session, /export interface BtBufferProgressSnapshot/);
assert.match(session, /static activeBufferProgress\(/);
const torrentDts = read('cpp/types/libxplayer_torrent/index.d.ts');
assert.match(torrentDts, /export function getContiguousEndOffset\(/);
assert.match(torrentDts, /export function prioritizeAhead\(/);
const cpp = read('cpp/torrent_napi.cpp');
assert.doesNotMatch(session, /getDefaultHttpProxy|proxyHost/);
assert.match(session, /allowSystemProxy: settings\.btUseSystemProxy \?\? false/);
for (const file of ['BtHttp', 'TrackerListService']) {
  assert.match(read('ets/media/' + file + '.ets'), /usingProxy: true/);
}
assert.match(cpp, /if \(fd < 0 \|\| allowSystemProxy\.load\(\).*return fd;/);
assert.match(cpp, /if \(allow\) \{[\s\S]*?OH_NetConn_GetDefaultHttpProxy/);
assert.match(cpp, /RefreshRoute\(\*baseSession\)[\s\S]*?for \(const auto& iso : isolatedSnapshot\)[\s\S]*?RefreshRoute\(\*iso\)[\s\S]*?clear_peers\(\)/);
assert.match(read('cpp/CMakeLists.txt'), /--wrap=socket/);
assert.match(cpp, /!has\(NETCONN_NET_CAPABILITY_NOT_VPN\)[\s\S]*?bearer\(NETCONN_BEARER_VPN\)/);
assert.match(cpp, /OH_NetConn_BindSocket\(fd, &net\) == 0\) return fd;\s*close\(fd\);\s*errno = ENETUNREACH;\s*return -1;/);
assert.match(cpp, /lt::settings_pack::announce_to_all_trackers, true/);
assert.match(cpp, /lt::settings_pack::announce_to_all_tiers, true/);
assert.match(cpp, /lt::settings_pack::dht_bootstrap_nodes,\s*"dht\.libtorrent\.org:25401,router\.bittorrent\.com:6881,router\.utorrent\.com:6881,dht\.transmissionbt\.com:6881"/);
assert.match(cpp, /\{"updateSettings", nullptr, Call<UpdateSettings>/);
assert.match(cpp, /task->cancelled = true;\s*Wake\(\);\s*const std::unique_lock lock\(task->workers\);[\s\S]*session\.remove_torrent/);
assert.match(cpp, /enable_dht, enableDht_/);
assert.match(cpp, /enable_lsd, enableLsd_/);
assert.doesNotMatch(cpp, /if \(tasks_\.empty\(\)\) \{\s*SetDiscovery\(false\);/);
assert.match(cpp, /signal_\.wait_until\([\s\S]*task\.cancelled \|\| version != signalVersion_/);
assert.match(cpp, /duplicate_torrent[\s\S]*isolatedSession->add_torrent/);
assert.match(cpp, /UpdateUploadBudget\(true\);\s*task->handle\.resume\(\);/);
assert.match(cpp, /uploadLimitBytes_.*\/ \(1 \+ isolated\)/);
assert.match(cpp, /stream \? infoHash : root\.substr\(downloadPrefix\.size\(\)\)/);
assert.match(cpp, /MetadataValue\(value, task->infoHash,/);
assert.match(cpp, /void Shutdown\(\)[\s\S]*item\.second->cancelled = true;[\s\S]*Wake\(\);[\s\S]*engineOpsCv_\.wait\(lock,[\s\S]*std::unique_lock lock\(item\.second->workers\)[\s\S]*session_\.reset\(\)/);
assert.match(cpp, /napi_create_async_work[\s\S]*std::shared_lock lock\(work\.task->workers\);\s*Engine::CheckActive\(\*work\.task\);\s*work\.execute\(\)/);
assert.match(cpp, /napi_delete_async_work\(env, work->work\);[\s\S]*work->result\(value\)[\s\S]*catch \(\.\.\.\)/);
assert.match(cpp, /isCompanionAuxFile/);
assert.match(cpp, /lastTopFirst/);
assert.match(cpp, /BT_NO_PEERS/);
assert.match(cpp, /BT_BUFFER_STALLED/);
assert.match(cpp, /AdaptiveAheadBytes/);
assert.match(cpp, /napi_value GetContiguousEndOffset\(/);
assert.match(cpp, /napi_value PrioritizeAhead\(/);
assert.match(cpp, /RunPrioritizeAhead\([\s\S]*?task\.lastTopFirst[\s\S]*?task\.lastTopLast[\s\S]*?activeFile == file && topFirst >= 0/);
assert.match(cpp, /\{"getContiguousEndOffset", nullptr, Call<GetContiguousEndOffset>/);
assert.match(cpp, /\{"prioritizeAhead", nullptr, Call<PrioritizeAhead>/);
const mib = 1024 * 1024;
const tailReadOffsets = [];
const tailProxy = new ReadOnlyRangeProxyCore({
  size: 10 * mib,
  readAt: async ({ offset, length }) => {
    tailReadOffsets.push(offset);
    return new Uint8Array(length).buffer;
  },
  close: async () => {}
}, token, { btStream: true, chunkBytes: mib, bufferBytes: 2 * mib });
assert.match(decode(await tailProxy.handleRequest(req('0-1023'))), /^HTTP\/1\.1 206/);
await new Promise(setImmediate);
await new Promise(setImmediate);
assert.equal(tailReadOffsets.filter(o => o === 0).length, 1);
assert.equal(tailReadOffsets.filter(o => o === mib).length, 1);
assert.equal(tailProxy.prefetchAnchor, 0);
assert.match(decode(await tailProxy.handleRequest(req(`${10 * mib - 1024}-${10 * mib - 1}`))), /^HTTP\/1\.1 206/);
assert.equal(tailProxy.prefetchAnchor, 0, 'tail probe must not overwrite prefetchAnchor');
assert.equal(tailReadOffsets.filter(o => o === 8 * mib || o === 9 * mib).length, 0, 'tail probe must not prefetch tail chunks');
assert.match(decode(await tailProxy.handleRequest(req('0-1023'))), /^HTTP\/1\.1 206/);
assert.equal(tailReadOffsets.filter(o => o === 0).length, 1, 'tail probe must not evict cached head chunk');
assert.match(decode(await tailProxy.handleRequest(req(`${mib}-${mib + 1023}`))), /^HTTP\/1\.1 206/);
assert.equal(tailReadOffsets.filter(o => o === mib).length, 1, 'tail probe must not evict prefetched chunk');
assert.match(decode(await tailProxy.handleRequest(req(`${3 * mib}-${3 * mib + 1023}`))), /^HTTP\/1\.1 206/);
assert.equal(tailProxy.getLastReadOffset(), 3 * mib, 'non-tail demand read must update getLastReadOffset');
assert.match(decode(await tailProxy.handleRequest(req(`${10 * mib - 1024}-${10 * mib - 1}`))), /^HTTP\/1\.1 206/);
assert.equal(tailProxy.getLastReadOffset(), 3 * mib, 'tail probe must not modify getLastReadOffset');
assert.match(read('ets/components/bt/BtBrowseContent.ets'), /new BtStreamSession\([^\n]+mode === 'download'\)/);
assert.match(session, /downloadPickerRoot = downloadPicker \? context\.cacheDir \+ '\/bt-download\/'/);
assert.match(session, /if \(this\.downloadPickerRoot\.length > 0\) \{\s*if \(taskId\.length > 0\) \{\s*await torrentNapi\.removeTaskAsync\(taskId, true\);/);
console.log('PASS: Torrent paths, subtitles, stream cache eviction and concurrent authenticated Range responses.');

const downloads = read('ets/media/BtDownloadManager.ets');
assert.match(downloads, /PARALLEL_DOWNLOADS: number = 2/);
assert.match(downloads, /splitBtRelativePath\(file\.path\)/);
assert.match(downloads, /\.xplayer\.part[\s\S]+createDownloadPartAsync\(part\)[\s\S]+finishDownloadPartAsync\(part, target\)/);
assert.match(downloads, /removeTaskAsync\(taskId, true\)/);
assert.match(cpp, /renameat2\(AT_FDCWD, source\.c_str\(\), AT_FDCWD, target\.c_str\(\), RENAME_NOREPLACE\)/);
const publication = cpp.slice(cpp.indexOf('bool RenameDownloadPart('), cpp.indexOf('template<napi_value (*method)'));
assert.match(publication, /EINVAL.*ENOSYS.*EOPNOTSUPP[\s\S]*lstat\(target\.c_str\(\), &st\)[\s\S]*errno == ENOENT/);
assert.match(publication, /open\(target\.c_str\(\), O_WRONLY \| O_CREAT \| O_EXCL[^\n]*\);[\s\S]*errno == EEXIST[\s\S]*return false;/);
assert.match(publication, /rename\(source\.c_str\(\), target\.c_str\(\)\) == 0[\s\S]*return true;[\s\S]*unlink\(target\.c_str\(\)\)/);
assert.match(publication, /st\.st_dev == reservation\.st_dev && st\.st_ino == reservation\.st_ino/);
assert.match(publication, /if \(ownsTarget\(\)\) \{\s*unlink\(target\.c_str\(\)\);/);
assert.doesNotMatch(publication, /\blink\(/);
assert.match(read('ets/entryability/EntryAbility.ets'), /void cleanBtDownloadCache\(this\.context\.cacheDir\)/);
console.log('PASS: Bounded download queue, cache cleanup and atomic no-overwrite publication.');

const folders = read('ets/media/LocalFolderRepository.ets');
assert.match(folders, /export function resolvePickerPath[\s\S]*new fileUri\.FileUri\(uri\)\.path/);
assert.match(folders, /validPickerPath[\s\S]*\\u0000[\s\S]*segment === '\.\.'/);
const FolderAccess = runInNewContext(stripTypeScriptTypes(`class FolderAccess {
  ${folders.slice(folders.indexOf('async writablePath'), folders.indexOf('async deleteLocalEntry'))}
}; FolderAccess`), {
  resolvePickerPath: uri => uri, policyFor: uri => uri,
  fileShare: { async activatePermission() {} },
  fs: { AccessModeType: { WRITE: 2 }, async access(path, mode) {
    assert.equal(mode, 2);
    return path === '/writable';
  } }
});
assert.equal(await new FolderAccess().writablePath('/writable'), '/writable');
await assert.rejects(new FolderAccess().writablePath('/readonly'), /FOLDER_PERMISSION_FAILED/);
assert.match(read('ets/components/bt/BtBrowseContent.ets'), /this\.localFolders\.pickWritableFolder\(context\)/);

const subscriptionModule = new URL('../entry/src/main/ets/media/BtSubscriptionModel.ts', import.meta.url);
assert.ok(existsSync(subscriptionModule), 'Animeko subscription parser is available');
const {
  parseAnimekoSubscription, parseBtSubscription, buildRssSearchUrl, decodeBtSubscriptionState, dedupeBtSourceRules,
  effectiveBtSourceCategories, isBtJsonAdapterKind, normalizeBtSourceCategories, normalizeCustomRssSiteUrl,
  normalizeKazumiRepoSubscriptionUrls, parseKazumiIndexManifest, parseKazumiRuleObject,
  ruleMatchesCategory, CUSTOM_SITE_SUBSCRIPTION_ID, DEFAULT_MOVIE_TV_JSON_RULES, DEFAULT_XPLAYER_SUBSCRIPTION_NAME,
  DEFAULT_XPLAYER_SUBSCRIPTION_URL, MAX_BT_SUBSCRIPTION_BYTES, MOVIE_TV_JSON_SEED_VERSION, XPLAYER_SUBSCRIPTION_MIRRORS
} = await import(subscriptionModule);
const { sanitizeBtTrackerUrl } = await import('../entry/src/main/ets/media/TrackerListModel.ts');
const animekoSources = [
  ['蜜柑计划', 'https://mikanime.tv/RSS/Search?searchstr={keyword}', 'rss'],
  ['AnimeGarden', 'https://api.animes.garden/feed.xml?include={keyword}&type=动画', 'rss'],
  ['Nyaa[CN]', 'https://nyaa.land/?page=rss&q={keyword}&c=1_0&f=0', 'rss'],
  ['Nyaa[H]', 'https://sukebei.nyaa.si/?page=rss&q={keyword}&p={page}', 'rss'],
  ['网页源', 'https://web.example.org/search?q={keyword}', 'web-selector'],
  ['明文源', 'http://test.example.org/?q={keyword}', 'rss']
].map(([name, searchUrl, factoryId]) => ({ factoryId, arguments: { name, searchConfig: { searchUrl } } }));
const parsedSources = parseAnimekoSubscription(JSON.stringify({ exportedMediaSourceDataList: { mediaSources: animekoSources } }), 's1');
assert.deepEqual(parsedSources.map(({ nsfw, supported, enabled }) => [nsfw, supported, enabled]),
  [[false, true, true], [false, true, true], [false, true, true], [true, true, false], [false, false, false], [false, false, false]]);
assert.deepEqual(parseAnimekoSubscription(JSON.stringify({ mediaSources: animekoSources }), 's1'), parsedSources);
assert.deepEqual(parseAnimekoSubscription(JSON.stringify(animekoSources), 's1'), parsedSources);
assert.deepEqual(parseAnimekoSubscription('{', 's1'), []);
assert.deepEqual(parseAnimekoSubscription(' '.repeat(MAX_BT_SUBSCRIPTION_BYTES + 1), 's1'), []);
assert.equal(buildRssSearchUrl(animekoSources[2].arguments.searchConfig.searchUrl, '芙莉莲'),
  'https://nyaa.land/?page=rss&q=%E8%8A%99%E8%8E%89%E8%8E%B2&c=1_0&f=0');
assert.equal(buildRssSearchUrl(animekoSources[3].arguments.searchConfig.searchUrl, 'test'),
  'https://sukebei.nyaa.si/?page=rss&q=test&p=1');
assert.equal(buildRssSearchUrl(animekoSources[5].arguments.searchConfig.searchUrl, 'test'), undefined);

let subscriptionText = '{';
let pendingSubscriptionText;
let subscriptionReadError;
let uuidCounter = 0;
const SubscriptionService = runInNewContext(stripTypeScriptTypes(read('ets/media/BtSubscriptionService.ets')
  .replace(/^import[\s\S]*?;\s*$/gm, '').replace(/^export /gm, '') + '\nBtSubscriptionService'), {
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
  normalizeKazumiRepoSubscriptionUrls,
  parseBtSubscription,
  parseKazumiIndexManifest,
  parseKazumiRuleObject,
  ruleMatchesCategory,
  sanitizeBtTrackerUrl,
  http: { HttpDataType: { STRING: 0 } },
  fetchBtHttp: async () => { throw new Error('offline'); },
  util: { generateRandomUUID: () => `uuid-${++uuidCounter}` },
  fs: {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 }, access: async () => true,
    readText: async () => { if (subscriptionReadError) throw subscriptionReadError; return subscriptionText; },
    open: async () => ({ fd: 1 }), close: async () => {},
    write: async (_, text) => { pendingSubscriptionText = text; },
    rename: async () => { subscriptionText = pendingSubscriptionText; }
  },
  AppStorage: { get() {}, setOrCreate() {} }
});
const subscriptions = SubscriptionService.forCache('/cache');
const activeRuleIds = async () => Array.from(await subscriptions.activeRssRules(), rule => rule.id);
const presetIds = DEFAULT_MOVIE_TV_JSON_RULES.filter(rule => rule.enabled).map(rule => rule.id);
assert.deepEqual(await activeRuleIds(), presetIds);
const savedSubscription = { id: 's1', name: 'Animeko', url: 'https://example.org/sources.json',
  updatedMs: 1, rssCount: 2, webCount: 0 };
subscriptionText = JSON.stringify({ subscriptions: [null, savedSubscription],
  rules: [null, { ...parsedSources[0], enabled: 'true' }, parsedSources[1], parsedSources[3]], builtInEnabled: {}, defaultSeeded: true, movieTvJsonSeeded: true, movieTvJsonSeedVersion: MOVIE_TV_JSON_SEED_VERSION });
assert.deepEqual(await activeRuleIds(), [parsedSources[1].id]);
assert.deepEqual(Array.from(await subscriptions.listSubscriptions(), record => record.id), ['s1']);
const dedupedRules = dedupeBtSourceRules([
  { id: 'mikan', subscriptionId: '', name: '蜜柑计划', description: '', factoryId: 'rss', searchUrl: '', tier: 0, nsfw: false, supported: true, enabled: true },
  { id: 'dmhy', subscriptionId: '', name: '动漫花园', description: '', factoryId: 'rss', searchUrl: '', tier: 0, nsfw: false, supported: true, enabled: true }
], [
  ...parsedSources,
  { id: 'dup-dmhy', subscriptionId: 's1', name: '动漫花园', description: '', factoryId: 'rss', searchUrl: 'https://share.dmhy.org/topics/rss/rss.xml?keyword={keyword}', tier: 0, nsfw: false, supported: true, enabled: true },
  { id: 'dup-garden', subscriptionId: 's2', name: 'AnimeGarden Mirror', description: '', factoryId: 'rss', searchUrl: 'https://api.animes.garden/feed.xml?include={keyword}&type=动画', tier: 0, nsfw: false, supported: true, enabled: true }
]);
assert.deepEqual(dedupedRules.map(rule => rule.name), ['蜜柑计划', '动漫花园', 'AnimeGarden', 'Nyaa[CN]', 'Nyaa[H]', '网页源', '明文源']);
await Promise.all([subscriptions.setRuleEnabled(parsedSources[1].id, false), subscriptions.setRuleEnabled(parsedSources[3].id, true)]);
assert.deepEqual(await activeRuleIds(), [parsedSources[3].id]);
assert.deepEqual(JSON.parse(subscriptionText).rules.map(rule => [rule.id, rule.enabled]),
  [[parsedSources[1].id, false], [parsedSources[3].id, true]]);
subscriptionReadError = new Error('Read denied');
await assert.rejects(subscriptions.setRuleEnabled(parsedSources[1].id, true), subscriptionReadError);
assert.deepEqual(JSON.parse(subscriptionText).rules.map(rule => [rule.id, rule.enabled]),
  [[parsedSources[1].id, false], [parsedSources[3].id, true]]);
subscriptionReadError = undefined;
assert.deepEqual(normalizeCustomRssSiteUrl('https://sukebei.nyaa.si/'), {
  searchUrl: 'https://sukebei.nyaa.si/?page=rss&q={keyword}',
  latestUrl: 'https://sukebei.nyaa.si/?page=rss'
});
await subscriptions.addCustomSite('Sukebei', 'https://sukebei.nyaa.si/');
const customSites = await subscriptions.listCustomSites();
assert.equal(customSites.length, 1);
assert.equal(customSites[0].name, 'Sukebei');
assert.equal(customSites[0].searchUrl, 'https://sukebei.nyaa.si/?page=rss&q={keyword}');
assert.ok((await activeRuleIds()).includes(customSites[0].id));
await subscriptions.updateCustomSite(customSites[0].id, 'Sukebei Nyaa', 'https://sukebei.nyaa.si/?page=rss&c=1_1&q={keyword}');
assert.equal((await subscriptions.listCustomSites())[0].name, 'Sukebei Nyaa');
await subscriptions.removeCustomSite(customSites[0].id);
assert.equal((await subscriptions.listCustomSites()).length, 0);

for (const [code, message] of Object.entries({
  BT_HTTP_TIMEOUT: '网络请求超时', BT_INVALID_URL: '资源链接无效', BT_DOWNLOAD_FAILED: 'BT 下载未完成',
  BT_NO_PEERS: '暂未找到可用做种节点，可尝试切换其他高做种源',
  BT_BUFFER_STALLED: '节点传输较慢，首段尚未就绪，可点重试继续缓冲',
  BT_COPY_READ_FAILED: '无法读取下载缓存', BT_COPY_WRITE_FAILED: '无法写入所选目录',
  BT_READ_FAILED: '无法读取视频数据', BT_METADATA_MISSING: '种子文件列表尚未获取'
})) assert.equal(formatBtErrorMessage(new Error(code)), message);

const timers = [];
const lifecycle = [];
const statuses = new Map();
const torrentAdds = [];
const selectedIndices = [];
let id = 0;
let now = 0;
const Manager = runInNewContext(stripTypeScriptTypes(downloads.replace(/^import\s[^;]+;\s*$/gm, '')
  .replace(/^export /gm, '') + '\nBtDownloadManager'), {
  AppStorage: { setOrCreate() {} },
  util: { generateRandomUUID: () => `test-${++id}` },
  fs: { access: async () => false, rmdir: async () => {} },
  LocalFolderRepository: class { async writablePath() { return '/local'; } },
  CopyNotifier: class {
    async start() { lifecycle.push('start'); }
    async keepAlive() { lifecycle.push('keepAlive'); }
    async finish() { lifecycle.push('finish'); }
    update() {}
    updateSnapshot() {}
  },
  Date: { now: () => now },
  setTimeout: callback => { timers.push(callback); },
  DEFAULT_TRACKER_LIST_URL,
  isBtTransferActive: state => state === 'queued' || state === 'downloading' || state === 'copying',
  currentBtListenPort: () => 51413,
  planBtSavePaths, splitBtRelativePath,
  TrackerListService: { forCache: () => ({ getTrackers: async () => [] }) },
  torrentNapi: {
    initSession() {},
    addSource({ saveDir, magnet }) {
      const task = saveDir.split('/').pop();
      torrentAdds.push({ task, magnet });
      statuses.set(task, 'metadata');
      return task;
    },
    addSourceAsync: async ({ saveDir, magnet }) => {
      const task = saveDir.split('/').pop();
      torrentAdds.push({ task, magnet });
      statuses.set(task, 'metadata');
      return task;
    },
    pauseTask() {}, resumeTask() {}, resumeTaskAsync: async () => {}, removeTask() {}, removeTaskAsync: async () => {},
    getStatusAsync: async () => undefined,
    getContiguousEndOffsetAsync: async () => 0,
    prioritizeAheadAsync: async () => true,
    allocatedFileSizeAsync: async () => 0,
    createDownloadPartAsync: async () => 4,
    finishDownloadPartAsync: async () => true,
    getDownloadStatus: async task => ({ state: statuses.get(task), progress: 0.25, downloadRate: 42,
      numPeers: 4, downloadedBytes: 25, totalBytes: 100 }),
    getMetadata: async task => {
      if (statuses.get(task) === 'metadata') return new Promise(() => {});
      const index = torrentAdds.find(entry => entry.task === task)?.magnet === 'alternate' ? 3 : 0;
      return { infoHash: 'b'.repeat(40), files: [{ index, size: 100, isVideo: true, path: 'series/ep.mkv' }] };
    },
    selectFiles(task, indices) { selectedIndices.push({ task, indices: [...indices] }); },
    selectFilesAsync: async (task, indices) => { selectedIndices.push({ task, indices: [...indices] }); return true; }
  }
});
const manager = Manager.get({ cacheDir: '/cache' });
const settle = () => new Promise(setImmediate);
const taskInput = { fileIndices: [0], targetDirUri: 'file:///local', targetFolderName: 'local', title: 'series' };
const [first, second, third] = await Promise.all([0, 1, 2].map(() => manager.enqueue(taskInput)));
const state = task => manager.list().find(row => row.taskId === task).state;
await settle();
manager.pause(first);
manager.pause(second);
await settle();
assert.equal(state(third), 'downloading', 'paused tasks must release slots to queued jobs');
manager.pause(third);
await settle();
assert.deepEqual(lifecycle, ['start', 'keepAlive', 'finish'], 'all paused jobs must release the background notification');
now = 31_000;
manager.resume(first);
await settle();
for (const callback of timers.splice(0)) callback();
await settle();
assert.equal(state(first), 'downloading', 'the old metadata deadline must not fail a resumed task');
statuses.set(first, 'downloading');
for (const callback of timers.splice(0)) callback();
await settle();
assert.equal(manager.list().find(row => row.taskId === first).progress, 0.25);
for (const task of [first, second, third]) manager.cancel(task);
for (const callback of timers.splice(0)) callback();
await settle();
console.log('PASS: Paused downloads release capacity and notifications, and metadata resumes with its own deadline.');

const fallbackJob = await manager.enqueue({ ...taskInput, magnet: 'primary', alternativeLocations: [
  { url: 'alternate', torrent: false }
], selectedFiles: [{ index: 0, size: 100, isVideo: true, path: 'series/ep.mkv' }] });
await settle();
statuses.set(fallbackJob, 'error');
for (const callback of timers.splice(0)) callback();
await settle();
const alternateTask = torrentAdds.at(-1);
assert.equal(alternateTask.magnet, 'alternate');
assert.notEqual(alternateTask.task, fallbackJob);
statuses.set(alternateTask.task, 'downloading');
for (const callback of timers.splice(0)) callback();
await settle();
assert.deepEqual(selectedIndices.at(-1), { task: alternateTask.task, indices: [3] });
assert.equal(manager.detail(fallbackJob).files[0].index, 3);
assert.equal(manager.detail(fallbackJob).totalBytes, 100);
manager.cancel(fallbackJob);
for (const callback of timers.splice(0)) callback();
await settle();

const feed = items => `<?xml version="1.0" encoding="utf-8"?><rss version="2.0"><channel>${items}</channel></rss>`;
const hash = '0123456789abcdef0123456789abcdef01234567';
const mikan = `<item><title>[LoliHouse] Frieren - 01 [WebRip 1080p HEVC-10bit]</title>
  <link>/Home/Episode/${hash}</link><pubDate>Mon, 25 May 2026 01:05:00 GMT</pubDate>
  <torrent xmlns="https://mikanani.me/0.1/"><contentLength>4567</contentLength></torrent>
  <enclosure url="/Download/20260525/${hash}.torrent" length="4567" type="application/x-bittorrent" /></item>`;
const magnet = 'magnet:?xt=urn:btih:' + 'a'.repeat(40);
const dmhy = `<item><title><![CDATA[[ANi] Frieren - 02 [2160p]]]></title>
  <description><![CDATA[<item>Fake entry</item>]]></description><author>Source Author</author>
  <pubDate>Tue, 26 May 2026 01:05:00 GMT</pubDate>
  <enclosure url="${magnet}&amp;dn=Frieren" length="7654" type="application/x-bittorrent" /></item>`;
const mikanItems = parseMikanRss(feed(mikan), DEFAULT_MIKAN_BASE_URL);
assert.equal(mikanItems.length, 1);
assert.equal(mikanItems[0].id, hash);
assert.equal(mikanItems[0].subgroup, 'LoliHouse');
assert.equal(mikanItems[0].resolution, '1080p');
assert.equal(mikanItems[0].sizeBytes, 4567);
assert.equal(mikanItems[0].torrentUrl, `${DEFAULT_MIKAN_BASE_URL}/Download/20260525/${hash}.torrent`);
const dmhyItems = parseDmhyRss(feed(dmhy), DEFAULT_DMHY_BASE_URL);
assert.equal(dmhyItems.length, 1);
assert.equal(dmhyItems[0].magnetUrl, magnet + '&dn=Frieren');
assert.equal(dmhyItems[0].resolution, '2160p');
const styledMikan = feed(mikan.replace(/<pubDate>[^<]+<\/pubDate>/, '')
  .replace('</torrent>', '<pubDate>2026-05-27T01:05:00Z</pubDate></torrent>'))
  .replace('<rss', '<?xml-stylesheet type="text/xsl" href="/rss.xsl?v=1"?><rss');
const styledMikanItems = parseMikanRss(styledMikan, DEFAULT_MIKAN_BASE_URL);
assert.equal(styledMikanItems.length, 1);
assert.equal(styledMikanItems[0].pubDateMs, Date.parse('2026-05-27T01:05:00Z'));
assert.deepEqual(filterBtItems([...dmhyItems, ...styledMikanItems], 'all', '', ''), [...styledMikanItems, ...dmhyItems]);
const openBracket = parseDmhyRss(feed(dmhy.replace('Frieren - 02 [2160p]', 'Frieren - 02 [2160p')), DEFAULT_DMHY_BASE_URL);
assert.equal(openBracket.length, 1);
assert.match(openBracket[0].title, /\[2160p$/);
assert.equal(decodeXmlEntities('A &amp; &#65;&#x1F3AC; &nope;'), 'A & A🎬 &nope;');
for (const invalid of ['<html>503</html>', feed(mikan).slice(0, -8),
  feed(mikan).replace('<rss', '<rss><!DOCTYPE rss><ignore'),
  feed(mikan.replace('/Download/', 'javascript:')), feed(mikan.replace('/Download/', 'http://mirror.example.org/')),
  feed(mikan).replace('</rss>', '<broken></rss>'), ' '.repeat(MAX_BT_RSS_BYTES + 1) + feed(mikan)]) {
  assert.deepEqual(parseMikanRss(invalid, DEFAULT_MIKAN_BASE_URL), []);
}
assert.deepEqual(parseDmhyRss(feed(dmhy.replace(magnet, 'file:///bad.torrent')), DEFAULT_DMHY_BASE_URL), []);
const nyaaItems = parseGenericBtRss(feed(`<item><title>[ANi] Example - 03 [1080p]</title>
  <enclosure url="/download/123.torrent" length="12345" /><nyaa:infoHash>${hash}</nyaa:infoHash>
  </item>`), 'https://nyaa.example.org/?page=rss', 's1', 'Nyaa[CN]');
assert.equal(nyaaItems[0].torrentUrl, 'https://nyaa.example.org/download/123.torrent');
assert.equal(nyaaItems[0].infoHash, hash);
assert.equal(nyaaItems[0].sourceName, 'Nyaa[CN]');
assert.equal(nyaaItems[0].sizeBytes, 12345);
const items = [...mikanItems, ...dmhyItems];
const threeSites = mergeCrossSiteItems([
  { ...dmhyItems[0], infoHash: hash },
  { ...mikanItems[0], infoHash: hash.toUpperCase() },
  { ...dmhyItems[0], site: 'garden', id: 'garden-item', sourceName: 'AnimeGarden', infoHash: hash }
]);
assert.equal(threeSites.length, 1);
assert.equal(threeSites[0].offers.length, 3);
assert.equal(threeSites[0].offers[0].sourceId, 'mikan');
assert.deepEqual(btResourceLocations([
  { sourceId: 'a', sourceName: 'A', torrentUrl: 'https://a.example/episode.torrent', magnetUrl: magnet },
  { sourceId: 'b', sourceName: 'B', torrentUrl: 'https://b.example/episode.torrent', magnetUrl: magnet }
]), [{ url: 'https://a.example/episode.torrent', torrent: true },
  { url: 'https://b.example/episode.torrent', torrent: true }, { url: magnet, torrent: false }]);
const firstSelection = { index: 0, path: 'episode.mkv', size: 500, isVideo: true };
assert.deepEqual(matchBtSelectedFiles([firstSelection], [{ ...firstSelection, index: 3 }]), [{ ...firstSelection, index: 3 }]);
assert.throws(() => matchBtSelectedFiles([firstSelection], [{ ...firstSelection, size: 501 }]), /BT_INVALID_FILE/);
const hashless = { id: 'one', site: 'mikan', title: 'Example Series', subgroup: 'LoliHouse', episodeLabel: '1',
  resolution: '1080p', torrentUrl: 'https://example.org/one.torrent' };
const [enriched] = mergeCrossSiteItems([{ ...hashless, infoHash: hash, pubDateMs: 301 },
  { ...dmhyItems[0], infoHash: hash, sizeBytes: 401, pubDateMs: 302 }]);
assert.equal(enriched.sizeBytes, 401);
assert.equal(enriched.pubDateMs, 301);
const [datedFromPeer] = mergeCrossSiteItems([{ ...hashless, infoHash: hash },
  { ...dmhyItems[0], infoHash: hash, pubDateMs: 302 }]);
assert.equal(datedFromPeer.pubDateMs, 302);
const [mergedWithoutHash] = mergeCrossSiteItems([hashless, { ...hashless, id: 'two', site: 'dmhy', sizeBytes: 401 }]);
assert.equal(mergedWithoutHash.sizeBytes, undefined);
assert.equal(mergeCrossSiteItems([hashless, { ...hashless, id: 'two', site: 'dmhy', title: 'example  series' }]).length, 1);
assert.equal(mergeCrossSiteItems([hashless, { ...hashless, episodeLabel: '2' },
  { ...hashless, subgroup: 'ANi' }, { ...hashless, resolution: '2160p' }]).length, 4);
assert.equal(mergeCrossSiteItems([{ ...hashless, infoHash: '0'.repeat(40) },
  { ...hashless, infoHash: '1'.repeat(40) }]).length, 2);
assert.deepEqual(filterBtItems(items, 'all', '', ''), [...dmhyItems, ...mikanItems]);
assert.deepEqual(filterBtItems(items, 'mikan', '1080p', 'LoliHouse'), mikanItems);
assert.deepEqual(collectSubgroups(items).sort(), ['ANi', 'LoliHouse']);
console.log('PASS: Mikan and DMHY RSS parsing, malformed input handling and result filtering.');

for (const [name, tokens] of [
  ['BtFilePickerDialog', ['SheetDialog', 'GroupCard']],
  ['BtBufferDialog', ['SheetDialog', 'GroupCard']],
  ['BtBrowseContent', ['GlassSurface', 'EdgeFades', 'LocalTargetSheet', 'bindPopup']],
  ['BtDownloadContent', ['GlassSurface', 'EdgeFades', 'GroupCard']]
]) {
  const component = read(`ets/components/bt/${name}.ets`);
  for (const token of tokens) assert.match(component, new RegExp(`\\b${token}\\b`));
  assert.doesNotMatch(component, /\.border\s*\(/);
  for (const [, symbol] of component.matchAll(/sys\.symbol\.([a-z_0-9]+)/g)) assert.match(symbol, /(?:_fill|^plus|^clean|^chevron_down|^chevron_left|^line_3_horizontal|^arrow_down_to_line|^arrow_clockwise|^magnifyingglass)$/);
}
console.log('PASS: BT dialogs and browse/download UI follow the shared native component contracts.');

const btBrowse = read('ets/components/bt/BtBrowseContent.ets');
const btDownload = read('ets/components/bt/BtDownloadContent.ets');
assert.match(btBrowse, /HEADER_VP: number = 52[\s\S]*\.bindPopup\([\s\S]*\.zIndex\(2\)/);
assert.match(btBrowse, /mergeCrossSiteItems\(/);
assert.match(btBrowse, /alignment: DialogAlignment\.Center/);
assert.match(btDownload, /HEADER_VP: number = 52[\s\S]*Scroll\(\)[\s\S]*\.align\(Alignment\.Top\)/);
const detail = read('ets/components/bt/BtTaskDetailDialog.ets');
assert.match(detail, /manager\.subscribe\([\s\S]*aboutToDisappear\(\)[\s\S]*this\.unsubscribe\?\.\(\)/);
assert.match(detail, /\.detail\(this\.taskId\)/);
assert.deepEqual([
  'Show/Season 2/01.mkv', 'Show/第一季/10.mkv', 'Show/S1/2.mkv', 'Show/S1/01.5.mkv', 'Show/S1/01.mkv'
].sort(compareBtFilePaths), [
  'Show/S1/01.mkv', 'Show/S1/01.5.mkv', 'Show/S1/2.mkv', 'Show/第一季/10.mkv', 'Show/Season 2/01.mkv'
]);

let inFlight = 0;
let maxInFlight = 0;
const deferred = new Map();
const sourceService = runInNewContext(stripTypeScriptTypes(read('ets/media/BtSourceService.ets')
  .replace(/^import[^;]+;\s*$/gm, '').replace(/^export /gm, '') + '\nBtSourceService'), {
  BtSubscriptionService: { forCache: () => ({
    activeRssRules: async () => Array.from({ length: 6 }, (_, id) => ({ id: String(id) }))
  }) },
  BtJsonSourceClient: { query: async () => [] },
  BtStremioClient: { queryMovie: async () => [], queryEpisode: async () => [] },
  GenericRssClient: { query: async rule => {
    inFlight += 1;
    maxInFlight = Math.max(maxInFlight, inFlight);
    try {
      return await new Promise((resolve, reject) => {
        deferred.set(rule.id, { resolve, reject });
      });
    } finally {
      inFlight -= 1;
    }
  } },
  filterBtItems,
  filterBtItemsByRelevance: items => items,
  filterBtQualityBaseline: items => items
});
const batchProgress = [];
const queryPromise = sourceService.query('', 'all', {}, '/cache', (batch, completed, total) => {
  batchProgress.push([completed, total, batch.items.length, batch.failedSites.length]);
  return true;
});
const tick = () => new Promise(setImmediate);
await tick();
assert.equal(maxInFlight, 4, 'concurrency pool must start at most 4 workers');
assert.deepEqual([...deferred.keys()].sort(), ['0', '1', '2', '3']);
deferred.get('2').resolve([]);
await tick();
assert.equal(deferred.has('4'), true, 'finishing one source must immediately pull the next');
deferred.get('0').reject(new Error('offline'));
await tick();
assert.equal(deferred.has('5'), true, 'failed source must immediately pull the next');
deferred.get('1').resolve([]);
await tick();
deferred.get('3').resolve([]);
await tick();
deferred.get('4').resolve([]);
await tick();
deferred.get('5').resolve([{ id: 'last' }]);
const siteResult = await queryPromise;
assert.equal(maxInFlight, 4, 'concurrency must never exceed 4');
assert.deepEqual(batchProgress, [
  [1, 6, 0, 0],
  [2, 6, 0, 1],
  [3, 6, 0, 1],
  [4, 6, 0, 1],
  [5, 6, 0, 1],
  [6, 6, 1, 1]
]);
assert.deepEqual(Array.from(siteResult.failedSites), ['0']);
assert.equal(siteResult.items[0].id, 'last');
assert.match(btBrowse, /!this\.loading && this\.filteredItems\(\)\.length === 0/);

const prepareMethod = btBrowse.slice(btBrowse.indexOf('  private async prepare('), btBrowse.indexOf('  private pick('));
const startMethod = btBrowse.slice(btBrowse.indexOf('  private async startSelected('), btBrowse.indexOf('  private buffer('));
let retrySessions = 0;
const torrentVideo = { index: 2, path: 'Season 2/01.mkv', size: 24, isVideo: true };
const BrowserRetry = runInNewContext(stripTypeScriptTypes(`class BrowserRetry {
  nextLocation = 0;
  locations = [{ url: 'magnet:example', torrent: false }];
  checkAttempt() {}
  context() {}
  ${prepareMethod}
  ${startMethod}
}\nBrowserRetry`), {
  BtStreamSession: class {
    closed = false;
    attempt = ++retrySessions;
    async prepare() { return { files: [{ ...torrentVideo, index: 9 }] }; }
    async start(index) {
      assert.equal(this.closed, false);
      if (this.attempt === 1) { this.closed = true; throw new Error('buffer failed'); }
      return index;
    }
    async stop() { this.closed = true; }
  },
  matchBtSelectedFiles
});
const retry = new BrowserRetry();
await retry.prepare(1, 'play');
await assert.rejects(retry.startSelected(1, torrentVideo), /buffer failed/);
assert.equal(await retry.startSelected(1, torrentVideo), 9);
assert.equal(retrySessions, 2);
const playbackSource = read('ets/components/home/HomePlayback.ets');
const btSavedPlaylist = runInNewContext(stripTypeScriptTypes(playbackSource.slice(
  playbackSource.indexOf('function btSavedPlaylist('), playbackSource.indexOf('export async function localContinueRoute')) +
  'btSavedPlaylist'), { btExtra, btPlaybackTitle, compareBtFilePaths });
const localPlaybackMethods = btDownload.slice(btDownload.indexOf('  private localFiles('), btDownload.indexOf('  private movingFile('));
const LocalPlayback = runInNewContext(stripTypeScriptTypes(`class LocalPlayback {
  ${localPlaybackMethods}
}\nLocalPlayback`), { compareBtFilePaths, btSavedPlaylist });
const local = new LocalPlayback();
local.manager = { detail: () => ({
  files: [torrentVideo, { ...torrentVideo, index: 3, path: 'Season 1/01.mkv' },
    { index: 4, path: 'Season 1/01.ass', size: 3, isVideo: false }],
  savedFiles: [{ fileIndex: 2, uri: 'file://s2-01' }, { fileIndex: 3, uri: 'file://s1-01' },
    { fileIndex: 4, uri: 'file://s1-subtitle' }]
}) };
local.onPlayLocalFile = (uri, title, playlist) => {
  assert.equal(uri, 'file://s2-01');
  assert.equal(title, '01.mkv');
  assert.deepEqual(Array.from(playlist, file => [file.id, file.uri, file.title]),
    [['file://s1-01', 'file://s1-01', '01.mkv'], ['file://s2-01', 'file://s2-01', '01.mkv']]);
};
assert.equal(btPlaybackTitle('12.mkv'), 'E12');
assert.equal(btPlaybackTitle('Season 2/[NEST] Fool Night - 03 [1080p].mkv'), 'Fool Night · S02E03');
const mixedTask = local.manager.detail();
mixedTask.files.push({ index: 5, path: 'Extras/01.mkv', isVideo: true }, { index: 6, path: 'NCOP.mkv', isVideo: true });
mixedTask.savedFiles.push({ fileIndex: 5, uri: 'bonus' }, { fileIndex: 6, uri: 'opening' });
assert.deepEqual(Array.from(btSavedPlaylist(mixedTask, 'bonus'), f => f.uri), ['bonus', 'opening']);
assert.deepEqual(Array.from(btSavedPlaylist(mixedTask, 'file://s2-01'), f => f.displayTitle),
  ['S01E01', 'S02E01']);
local.playLocalFile('task', 'file://s2-01');
local.onPlayLocalFile = () => assert.fail('附件不能打开播放器');
local.playLocalFile('task', 'file://s1-subtitle');
console.log('PASS: BT batch search feedback, season/episode order, playback retry and video-only playlist.');

const home = read('ets/pages/HomePage.ets');
assert.match(home, /onPageShow\(\): void \{\s*const stopped: Promise<void> = stopBtPlayerPlayback\(\)[\s\S]*?void stopped\.then\(\(\): Promise<void> => this\.loadHistory\(\)\)/);
assert.match(home, /onBtChange: \(patch: PreferencesPatch\): void => this\.update\(patch\)/);
assert.match(home, /BtContinueDialogHost\(/);
const btContinueHost = read('ets/components/bt/BtContinueDialogHost.ets');
assert.match(btContinueHost, /\bBtBufferDialog\b/);
assert.match(btContinueHost, /session\.prepare\(/);
assert.match(btContinueHost, /session\.start\(/);
assert.match(btContinueHost, /\bpushBtPlayback\b/);
assert.doesNotMatch(btContinueHost, /\.border\s*\(/);
const homePlayback = read('ets/components/home/HomePlayback.ets');
assert.match(homePlayback, /function pushBtPlayback[\s\S]*setBtPlayerPlayback\(playback\)[\s\S]*rememberPlaybackPosition: false, historyEntry: false/);
assert.match(read('ets/player/LocalMediaSourceResolver.ets'), /if \(btPlayerPlayback\(media\.uri\) !== undefined\) return \{ media, closeFd: false \}/);
const player = read('ets/pages/PlayerPage.ets');
assert.match(player, /noteBtPlayerPosition\(this\.routeMedia\.uri, state\.positionMs, state\.durationMs\)/);
assert.match(player, /stopBtPlayerPlayback\(state\.media\.uri, 0\)/);
assert.match(player, /loadAutoSubtitles\(playback\.subtitleFiles\.map/);
const settings = read('ets/components/settings/pages/BtSettingsPage.ets');
const trackerDialog = read('ets/components/settings/BtTrackerDialog.ets');
const subscriptionDialog = read('ets/components/settings/BtSubscriptionDialog.ets');
assert.match(trackerDialog, /sanitizeBtTrackerUrl\(this\.urlInput, ''\)/);
assert.match(subscriptionDialog, /sanitizeBtTrackerUrl\(this\.input, ''\)/);
assert.match(settings, /trimBtStreamCache/);
console.log('PASS: BT player ownership, isolated progress, and HTTPS settings wiring.');

// Batch 3: continue magnet tracker dedup/filter, prefetch epoch jump abort, and native/engine contracts
{
  const bare = btContinueMagnet(hash);
  assert.equal(bare, `magnet:?xt=urn:btih:${hash}`);
  const withTrackers = btContinueMagnet(hash, [
    'udp://a.example:1337/announce',
    'udp://a.example:1337/announce',
    'invalid://bad'
  ]);
  assert.equal(
    withTrackers,
    `magnet:?xt=urn:btih:${hash}&tr=${encodeURIComponent('udp://a.example:1337/announce')}`
  );

  // Large forward jump must increment prefetchEpoch and abort old prefetch loop
  const jumpReadOffsets = [];
  let releaseOldPrefetch;
  const oldPrefetchGate = new Promise(resolve => { releaseOldPrefetch = resolve; });
  const jumpProxy = new ReadOnlyRangeProxyCore({
    size: 20 * mib,
    readAt: async ({ offset, length }) => {
      jumpReadOffsets.push(offset);
      if (offset === mib) await oldPrefetchGate;
      return new Uint8Array(length).buffer;
    },
    close: async () => {}
  }, token, { btStream: true, chunkBytes: mib, bufferBytes: 8 * mib });
  assert.match(decode(await jumpProxy.handleRequest(req('0-1023'))), /^HTTP\/1\.1 206/);
  await tick();
  const epochBefore = jumpProxy.prefetchEpoch;
  assert.ok(jumpReadOffsets.includes(mib), 'reading offset 0 should start prefetching chunk 1');
  assert.match(decode(await jumpProxy.handleRequest(req(`${12 * mib}-${12 * mib + 1023}`))), /^HTTP\/1\.1 206/);
  assert.ok(jumpProxy.prefetchEpoch > epochBefore, 'large jump must increment prefetchEpoch');
  assert.equal(jumpProxy.prefetchAnchor, 12);
  releaseOldPrefetch();
  await tick();
  await tick();
  assert.equal(jumpReadOffsets.includes(2 * mib), false, 'stale prefetch loop must abort instead of reading chunk 2');
  assert.equal(jumpReadOffsets.includes(12 * mib), true, 'new jump position must be served');

  for (const tokenStr of ['bt-dht-state.bin', 'save_dht_state', 'piece_timeout', 'ForceReannounce', 'active_downloads', 'readGeneration', 'BT_RANGE_SUPERSEDED', 'no_connect_privileged_ports', 'dht_state.nodes.size()']) {
    assert.ok(cpp.includes(tokenStr), `torrent_napi.cpp must contain ${tokenStr}`);
  }
  const webDavProxySrc = read('ets/media/LoopbackWebDavRangeProxy.ets');
  assert.ok(webDavProxySrc.includes('state.abortSignal'),
    'LoopbackWebDavRangeProxy.ets must pass state.abortSignal');
  assert.ok(webDavProxySrc.includes('SEND_SLICE_BYTES'),
    'LoopbackWebDavRangeProxy.ets must slice sends with SEND_SLICE_BYTES');
  const rejectPending = [];
  const abortResolvers = [];
  let failHangingRead = true;
  const abortProxy = new ReadOnlyRangeProxyCore({
    size: 4096,
    readAt: async ({ length }) => {
      if (!failHangingRead) return new Uint8Array(length).buffer;
      return new Promise((_, reject) => { rejectPending.push(reject); });
    },
    close: async () => {}
  }, token, { btStream: true });
  const abortedServes = Array.from({ length: MAX_RANGE_PROXY_CONNECTIONS }, () => {
    let closed = false;
    const signal = new Promise((resolve) => {
      abortResolvers.push(() => { closed = true; resolve(); });
    });
    return abortProxy.serve(req('0-15'), async () => {}, () => closed, signal);
  });
  await tick();
  assert.match(decode(await abortProxy.handleRequest(req('0-15'))), /^HTTP\/1\.1 503 /);
  for (const trigger of abortResolvers) trigger();
  const abortedStatuses = await Promise.all(abortedServes);
  assert.deepEqual(abortedStatuses, Array(MAX_RANGE_PROXY_CONNECTIONS).fill(410));
  for (const rejectRead of rejectPending) rejectRead(new Error('late failure'));
  await tick();
  failHangingRead = false;
  assert.match(decode(await abortProxy.handleRequest(req('0-15'))), /^HTTP\/1\.1 206 /);
  await abortProxy.close();
  for (const tokenStr of ['BtResumePrebufferHint', 'prioritizeAhead', 'extractMagnetTrackers']) {
    assert.ok(session.includes(tokenStr), `BtStreamSession.ets must contain ${tokenStr}`);
  }
  assert.ok(proxy.includes('BT_RANGE_TIMEOUT_MS: number = 30_000'),
    'LoopbackBtRangeProxy.ets must contain BT_RANGE_TIMEOUT_MS: number = 30_000');
  assert.ok(cpp.includes('download_payload_rate < 8 * 1024'),
    'torrent_napi.cpp must reannounce when download_payload_rate < 8 * 1024');
  const mpvEngineSrc = read('ets/player/MpvPlayerEngine.ets');
  for (const tokenStr of ['cache-pause-initial', 'cache-pause-wait']) {
    assert.ok(mpvEngineSrc.includes(tokenStr), `MpvPlayerEngine.ets must contain ${tokenStr}`);
  }
  assert.ok(cpp.includes('lt::torrent_handle::query_pieces'), 'torrent_napi.cpp must snapshot piece bitfields with query_pieces');
  assert.ok(cpp.includes('status = task->handle.status(lt::status_flags_t{})'), 'StatusSnapshot::Read must use lt::status_flags_t{}');
  assert.match(cpp, /void Read\([^)]*bool includeTrackers\)/);
  assert.doesNotMatch(cpp.slice(cpp.indexOf('napi_value GetContiguousEndOffset('), cpp.indexOf('napi_value PrioritizeAhead(')), /have_piece\(/);
  assert.doesNotMatch(cpp.slice(cpp.indexOf('napi_value PrioritizeAhead('), cpp.indexOf('napi_value ReadFileRange(')), /have_piece\(/);
  assert.doesNotMatch(cpp, /have_piece\(/);
  assert.match(session, /if \(safeDurationMs <= 0\)[\s\S]*?return \{\s*bufferedMs: 0,\s*contiguousAheadBytes: 0,/);
  for (const tokenStr of ['close_redundant_connections', 'listPeers', 'connectCandidates']) {
    assert.ok(cpp.includes(tokenStr), `torrent_napi.cpp must contain ${tokenStr}`);
  }
  assert.ok(!cpp.includes('.resume.bin'), 'torrent_napi.cpp must not contain .resume.bin');
  assert.match(session, /async prepare\([\s\S]*?else await trimBtStreamCache\(this\.context\.cacheDir, 0\);/);
  assert.match(session, /async stop\([\s\S]*?await trimBtStreamCache\(this\.context\.cacheDir, 0\);/);
  assert.match(cpp, /ApplySelectFiles\([\s\S]*?engine\.ForceReannounce\(task\);/);
  assert.match(session, /selectFilesAsync\(this\.taskId, selected, true\);[\s\S]*?state === 'checking'/);
  assert.ok(read('ets/components/bt/BtBufferDialog.ets').includes('正在校验本地缓存 ${pct}%…'),
    'BtBufferDialog.ets must display checking percentage');

  // Batch 4: seek backward probe tolerance, BT_RANGE_SUPERSEDED retry, and reconnect flow
  for (const tokenStr of ['BackwardProbeTolerancePieces', 'ReconnectTask', 'reconnectTask', 'clear_peers()']) {
    assert.ok(cpp.includes(tokenStr), `torrent_napi.cpp must contain ${tokenStr}`);
  }
  assert.ok(torrentDts.includes('export function reconnectTask('),
    'libxplayer_torrent/index.d.ts must export reconnectTask');
  const rangeCoreSrc = read('ets/media/ReadOnlyRangeProxyCore.ts');
  assert.ok(rangeCoreSrc.includes('resetCache(): void'),
    'ReadOnlyRangeProxyCore.ts must expose resetCache()');
  assert.ok(read('ets/media/LoopbackWebDavRangeProxy.ets').includes('resetCache(): void'),
    'LoopbackWebDavRangeProxy.ets must expose resetCache()');
  assert.ok(proxy.includes('resetCache(): void'),
    'LoopbackBtRangeProxy.ets must expose resetCache()');
  assert.ok(session.includes('reconnectTask') && session.includes('reconnect('),
    'BtStreamSession.ets must wire reconnectTask and reconnect()');
  assert.ok(player.includes('btReconnecting') && player.includes('btPlayback.reconnect('),
    'PlayerPage.ets must manage btReconnecting and call btPlayback.reconnect()');
  assert.ok(mpvEngineSrc.includes('reconnect_on_http_error=%15%429,502,503,504'),
    'MpvPlayerEngine.ets must escape reconnect_on_http_error=%15%429,502,503,504');
  assert.ok(!mpvEngineSrc.includes('reconnect_on_http_error=429,'),
    'MpvPlayerEngine.ets must not pass unescaped comma in reconnect_on_http_error');
  assert.match(mpvEngineSrc, /isLoopback\s*\?\s*'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_on_http_error=%15%429,502,503,504,reconnect_delay_max=3'/);
  assert.match(mpvEngineSrc, /if \(isLoopback\) \{\s*this\.setMpvProperty\('demuxer-lavf-o', 'allowed_extensions=ALL,extension_picky=0'\);/);
  assert.match(mpvEngineSrc, /private hasCustomHttpHeaders: boolean = false;/);
  assert.match(mpvEngineSrc, /if \(this\.source\.httpHeaders !== undefined \|\| this\.hasCustomHttpHeaders\) \{[\s\S]*?this\.setMpvProperty\('http-header-fields', ''\);[\s\S]*?this\.hasCustomHttpHeaders = this\.source\.httpHeaders !== undefined;\s*\}/);

  // BT loopback proxy RFC 7230 compatibility & reject diagnostics
  assert.match(decode(await rangeCore.handleRequest(
    `GET http://127.0.0.1:12345/stream/${token} HTTP/1.1\r\nHost: 127.0.0.1:12345\r\n` +
    `Connection: keep-alive\r\nConnection: close\r\nUser-Agent:\tmpv\r\nUser-Agent: mpv/2\r\n` +
    `Icy-MetaData: 1\r\nIcy-MetaData: 1\r\nRange:\tbytes=0-3\r\n\r\n\r\n`)),
  /^HTTP\/1\.1 206 /);
  assert.equal(rangeCore.lastRejectCode(), 0);
  assert.match(decode(await rangeCore.handleRequest(
    `GET http://evil.example:12345/stream/${token} HTTP/1.1\r\nHost: evil.example:12345\r\nRange: bytes=0-3\r\n\r\n`)),
  /^HTTP\/1\.1 400 /);
  assert.equal(rangeCore.lastRejectCode(), 3);
  assert.match(decode(await rangeCore.handleRequest(
    `GET /stream/${token} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-3\r\n\r\nX`)),
  /^HTTP\/1\.1 400 /);
  assert.equal(rangeCore.lastRejectCode(), 2);
  for (const dup of [
    `GET /stream/${token} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\nRange: bytes=2-3\r\n\r\n`,
    `GET /stream/${token} HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 0\r\nContent-Length: 0\r\n\r\n`,
    `GET /stream/${token} HTTP/1.1\r\nHost: 127.0.0.1\r\nHost: 127.0.0.1\r\n\r\n`,
    `GET /stream/${token} HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: chunked\r\n\r\n`
  ]) {
    assert.match(decode(await rangeCore.handleRequest(dup)), /^HTTP\/1\.1 400 /);
    assert.equal(rangeCore.lastRejectCode(), 5);
  }

  // Content-Type inference and default header preservation
  assert.equal(inferVideoContentType('dir/movie.mkv'), 'video/x-matroska');
  assert.equal(inferVideoContentType('dir/movie.mp4'), 'video/mp4');
  assert.equal(inferVideoContentType('dir/movie.m4v'), 'video/mp4');
  assert.equal(inferVideoContentType('dir/movie.webm'), 'video/webm');
  assert.equal(inferVideoContentType('dir/stream.ts'), 'video/mp2t');
  assert.equal(inferVideoContentType('dir/stream.m2ts'), 'video/mp2t');
  assert.equal(inferVideoContentType('dir/clip.mov'), 'video/quicktime');
  assert.equal(inferVideoContentType('dir/clip.avi'), 'video/x-msvideo');
  assert.equal(inferVideoContentType('dir.mkv/noext'), 'application/octet-stream');
  assert.equal(inferVideoContentType(undefined), 'application/octet-stream');
  const mimeProxy = new ReadOnlyRangeProxyCore({
    size: 16,
    readAt: async ({ length }) => new Uint8Array(length).buffer,
    close: async () => {}
  }, token, { btStream: true, contentType: 'video/x-matroska' });
  assert.match(decode(await mimeProxy.handleRequest(req('0-3'))), /Content-Type: video\/x-matroska\r\n/);
  await mimeProxy.close();
  const defaultMimeProxy = new ReadOnlyRangeProxyCore({
    size: 16,
    readAt: async ({ length }) => new Uint8Array(length).buffer,
    close: async () => {}
  }, token, { btStream: true });
  assert.match(decode(await defaultMimeProxy.handleRequest(req('0-3'))), /Content-Type: application\/octet-stream\r\n/);
  await defaultMimeProxy.close();

  // Tail probe <= 2 MiB must issue a single read instead of splitting into two 1 MiB reads
  const tailSingleReads = [];
  const tailSingleSize = 10 * mib;
  const tailSingleLen = Math.floor(1.5 * mib);
  const tailSingleStart = tailSingleSize - tailSingleLen;
  const tailSingleProxy = new ReadOnlyRangeProxyCore({
    size: tailSingleSize,
    readAt: async (r) => {
      tailSingleReads.push(r);
      return new Uint8Array(r.length).buffer;
    },
    close: async () => {}
  }, token, { btStream: true, chunkBytes: mib, bufferBytes: 4 * mib });
  assert.match(decode(await tailSingleProxy.handleRequest(req(`${tailSingleStart}-${tailSingleSize - 1}`))), /^HTTP\/1\.1 206 /);
  assert.deepEqual(tailSingleReads, [{ offset: tailSingleStart, length: tailSingleLen }]);
  await tailSingleProxy.close();

  // btStream chunk 0 prefetch must stop at 1 chunk ahead instead of racing chunks 1..8
  const chunk0PrefetchOffsets = [];
  const chunk0Proxy = new ReadOnlyRangeProxyCore({
    size: 20 * mib,
    readAt: async ({ offset, length }) => {
      chunk0PrefetchOffsets.push(offset);
      return new Uint8Array(length).buffer;
    },
    close: async () => {}
  }, token, { btStream: true, chunkBytes: mib, bufferBytes: 12 * mib });
  assert.match(decode(await chunk0Proxy.handleRequest(req('0-1023'))), /^HTTP\/1\.1 206 /);
  await tick();
  await tick();
  assert.ok(chunk0PrefetchOffsets.includes(mib), 'chunk 0 must still prefetch chunk 1');
  assert.equal(chunk0PrefetchOffsets.includes(2 * mib), false, 'chunk 0 must not prefetch chunk 2+');
  await chunk0Proxy.close();

  let supersededCalls = 0;
  const retryProxy = new ReadOnlyRangeProxyCore({
    size: 256,
    readAt: async ({ offset, length }) => {
      supersededCalls += 1;
      if (supersededCalls <= 5) throw new Error('BT_RANGE_SUPERSEDED');
      return Uint8Array.from({ length }, (_, i) => (offset + i) & 0xff).buffer;
    },
    close: async () => {}
  }, token, { btStream: true });
  const retryReply = await retryProxy.handleRequest(req('0-15'));
  assert.match(decode(retryReply), /^HTTP\/1\.1 206 /, 'BT_RANGE_SUPERSEDED must retry up to 5 times instead of returning 502');
  assert.equal(supersededCalls, 6, 'BT_RANGE_SUPERSEDED should succeed on 6th attempt (5 retries)');
  assert.deepEqual([...retryReply.slice(-4)], [12, 13, 14, 15]);
  await retryProxy.close();

  let exhaustCalls = 0;
  const exhaustProxy = new ReadOnlyRangeProxyCore({
    size: 256,
    readAt: async () => {
      exhaustCalls += 1;
      throw new Error('BT_RANGE_SUPERSEDED');
    },
    close: async () => {}
  }, token, { btStream: true });
  const exhaustReply = await exhaustProxy.handleRequest(req('0-15'));
  assert.match(decode(exhaustReply), /^HTTP\/1\.1 502 /, 'BT_RANGE_SUPERSEDED should return 502 after exhausting 5 retries');
  assert.equal(exhaustCalls, 6, 'BT_RANGE_SUPERSEDED must stop after 1 initial + 5 retries');
  await exhaustProxy.close();

  console.log('PASS: BT continue trackers, prefetch epoch jump abort, and native/engine contracts.');
}
