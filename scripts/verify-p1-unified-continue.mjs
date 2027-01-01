import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { decodeNetworkProgress, NETWORK_PROGRESS_LIMIT, upsertNetworkProgress } from '../entry/src/main/ets/data/NetworkProgressModel.ts';
import { worthRemembering } from '../entry/src/main/ets/data/HomePageModel.ts';

const model = await import('../entry/src/main/ets/data/UnifiedContinueModel.ts').catch((error) => {
  if (error.code !== 'ERR_MODULE_NOT_FOUND' || !error.url?.endsWith('/UnifiedContinueModel.ts')) throw error;
  return {};
});
assert.equal(typeof model.mergeContinueWatching, 'function', 'the three-source merge is available');
const { mergeContinueWatching, btContinueMagnet } = model;
const local = { mediaId: 'local-1', uri: 'file://media/Movie.mp4', title: 'Movie.mp4', positionMs: 10000,
  durationMs: 100000, completed: false, lastPlayedAtMs: 20 };
const network = { key: 'a'.repeat(64), serverId: 'saved-server', sourceKind: 'smb', title: 'Network.mkv',
  positionMs: 30000, durationMs: 100000, completed: false, updatedAt: 30 };
const hash = 'b'.repeat(40);
const bt = { infoHash: hash, fileIndex: 2, title: 'Episode.mkv', positionMs: 20000, durationMs: 0, updatedAtMs: 40 };

const mixed = mergeContinueWatching([local], [network], [bt]);
assert.deepEqual(mixed.map(({ sourceKind, progress }) => [sourceKind, progress]), [['bt', 0], ['smb', 0.3], ['local', 0.1]]);
assert.deepEqual(mergeContinueWatching([local], [network], [bt], 2), mixed.slice(0, 2));
assert.deepEqual(mergeContinueWatching([local], [network], [bt], 0), []);
assert.equal(mixed[2].localUri, local.uri);
assert.equal(mixed[1].serverId, network.serverId);
assert.equal(mixed[0].btFileIndex, 2);

const newest = mergeContinueWatching([local, { ...local, positionMs: 95000, lastPlayedAtMs: 21 }],
  [network, { ...network, positionMs: 50000, updatedAt: 31 }],
  [bt, { ...bt, positionMs: 95000, durationMs: 100000, updatedAtMs: 41 }, { ...bt, fileIndex: 3 }]);
assert.deepEqual(newest.map(({ sourceKind, progress, btFileIndex }) => [sourceKind, progress, btFileIndex]),
  [['bt', 0, 3], ['smb', 0.5, undefined]]);
assert.deepEqual(mergeContinueWatching([{ ...local, completed: true }], [{ ...network, completed: true }], []), []);
assert.deepEqual(mergeContinueWatching([{ ...local, positionMs: 9999 }], [], []), []);

const bad = { host: 'hidden.example', password: 'super-secret', username: 'private-user', remotePath: '/private/dir/Movie.mkv',
  magnet: 'magnet:?tr=https://tracker.example' };
const redacted = JSON.stringify(mergeContinueWatching([], [{ ...network, ...bad }], [{ ...bt, ...bad }]));
assert.doesNotMatch(redacted, /host|hidden\.example|password|super-secret|username|private-user|remotePath|\/private\/|magnet|tracker\.example/);
assert.deepEqual(mergeContinueWatching([], [{ ...network, key: bad.remotePath }], [{ ...bt, infoHash: bad.magnet }]), []);
assert.equal(btContinueMagnet(hash), `magnet:?xt=urn:btih:${hash}`);
assert.equal(btContinueMagnet('c'.repeat(64)), `magnet:?xt=urn:btmh:1220${'c'.repeat(64)}`);
assert.equal(btContinueMagnet(bad.magnet), undefined);

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const entries = read('components/home/HomeEntries.ets');
assert.match(entries, /history\.load\(\)[\s\S]*?network\.loadContinueEntries\(\)[\s\S]*?new BtProgressStore\(context\)\.loadAll\(\)[\s\S]*?mergeContinueWatching\(records,\s*(?:await remote|remoteEntries),\s*(?:await bt|btEntries)(?:,\s*[^)]*)?\)/);
assert.match(entries, /item\.sourceKind === 'local' \? '' :[\s\S]*?item\.sourceKind === 'webdav' \? 'WebDAV' :[\s\S]*?item\.sourceKind\.toUpperCase\(\)/);
assert.match(read('components/home/FloatingSidebar.ets'), /badge: item\.badge \?\? ''/);
assert.match(read('components/home/NarrowHome.ets'), /badge: this\.current\(item\)\.badge \?\? ''/);
const playback = read('components/home/HomePlayback.ets');
assert.match(playback, /server === undefined[\s\S]*?原服务器已移除[\s\S]*?value: '移除播放记录', action: onRemove/);
assert.match(playback, /readLocator\(item\.networkKey\)[\s\S]*?pushNetworkPlaylist\([\s\S]*?isCurrent, onBeforePush, item\.positionMs/);
assert.match(playback, /session\.prepare\(\{ magnet \}[\s\S]*?session\.start\(item\.btFileIndex[\s\S]*?pushBtPlayback\(ui, playback, settings\.defaultEngine, item\.positionMs\)/);
const networkStore = read('data/NetworkProgressStore.ets');
assert.match(networkStore, /store\.put\(STORE_KEY, JSON\.stringify\(records\)\)[\s\S]*?(?:asset\.Tag\.SECRET, secret)/);
assert.doesNotMatch(networkStore, /store\.put\([^\n]*(?:locator|\.path|\.host|\.username|\.password)/);

const storeScript = stripTypeScriptTypes(networkStore.replace(/^import .*;\r?\n/gm, '').replace('export class', 'class'));
const makeProgressStore = new Function('preferences', 'asset', 'util', 'decodeNetworkProgress', 'upsertNetworkProgress',
  'worthRemembering', 'recordDiagnostic', `${storeScript}\nreturn new NetworkProgressStore({});`);
const previous = Array.from({ length: NETWORK_PROGRESS_LIMIT }, (_, index) => ({
  key: index.toString(16).padStart(64, '0'), positionMs: 10000, durationMs: 100000, completed: false, updatedAt: index
}));
const evicted = previous.at(-1);
let committed = JSON.stringify(previous);
let pending = committed;
let flushFails = true;
let removeFails = true;
let addFails = true;
const removals = [];
let additions = 0;
const diagnostics = [];
const store = makeProgressStore({ async getPreferences() { return {
  async get() { return committed; }, async put(_key, value) { pending = value; },
  async flush() { if (flushFails) throw new Error('preference flush failure'); committed = pending; }
}; } }, {
  Tag: { ALIAS: 'alias', SECRET: 'secret' }, ErrorCode: { NOT_FOUND: 1, DUPLICATED: 2 },
  async remove(attrs) {
    removals.push(new TextDecoder().decode(attrs.get('alias')));
    if (removeFails) throw Object.assign(new Error(bad.remotePath), { code: 42 });
  },
  async add() {
    additions++;
    if (addFails) throw Object.assign(new Error(bad.remotePath), { code: 43 });
  }
}, { TextEncoder }, decodeNetworkProgress, upsertNetworkProgress, worthRemembering, (event) => diagnostics.push(event));
store.key = async () => network.key;
const locator = { serverId: network.serverId, sourceKind: network.sourceKind, path: bad.remotePath };
await assert.rejects(store.save(locator, 20000, 100000, false, 201), /preference flush failure/);
assert.deepEqual(removals, [], 'keep old locators when the new progress snapshot is not durable');
assert.equal(additions, 0);
assert.ok(await store.load(evicted.key));
flushFails = false;
await store.save(locator, 20000, 100000, false, 201);
assert.equal((await store.load(network.key)).positionMs, 20000, 'a locator removal error does not prevent saving progress');
assert.equal(await store.load(evicted.key), undefined);
assert.match(removals.at(-1), new RegExp(`${evicted.key}$`));
assert.deepEqual(diagnostics.slice(-2).map((event) => event.platformCode), [42, 43]);
assert.doesNotMatch(JSON.stringify(diagnostics), /private|Movie\.mkv/);
removeFails = false;
addFails = false;
await store.save(locator, 21000, 100000, false, 202);
assert.equal(removals.length, 2, 'retry the failed locator removal with the next checkpoint');
assert.equal(additions, 2, 'retry the missing locator with the next checkpoint');
const longPathKey = 'b'.repeat(64);
store.key = async () => longPathKey;
await store.save({ ...locator, path: '/'.padEnd(1025, 'a') }, 22000, 100000, false, 203);
assert.equal(additions, 2, 'locators beyond the Asset Store limit do not enter it');
assert.equal((await store.load(longPathKey)).positionMs, 22000, 'long paths retain hashed in-folder resume');

assert.match(read('components/settings/SettingsContent.ets'), /new PlaybackHistoryStore\(context\)\.clear\(\)[\s\S]*?new NetworkProgressStore\(context\)\.clear\(\)[\s\S]*?new BtProgressStore\(context\)\.clear\(\)[\s\S]*?new VodProgressStore\(context\)\.clear\(\)[\s\S]*?notifyPlaybackHistoryChanged\(\)[\s\S]*?this\.onHistoryCleared\(\)/);

const maccmsMerged = mergeContinueWatching([], [], [], undefined, undefined, [{
  workKey: 'tmdb:movie:9001',
  sourceId: 'mac-1',
  sourceName: 'MacCMS Site',
  sourceKind: 'maccms',
  title: 'Test Movie',
  episodeLabel: 'HD',
  mediaCategory: 'movie',
  positionMs: 120000,
  durationMs: 600000,
  updatedAtMs: 500
}]);
assert.equal(maccmsMerged.length, 1);
assert.equal(maccmsMerged[0].sourceKind, 'vod');
assert.equal(maccmsMerged[0].vodSourceKind, 'maccms');
assert.equal(maccmsMerged[0].progress, 0.2);

const homePage = read('pages/HomePage.ets');
assert.match(homePage, /onPageShow\(\): void \{[\s\S]*?currentPlaybackHistoryRevision\(\)[\s\S]*?this\.historyDirty \|\| rev !== this\.lastHistoryRevision[\s\S]*?this\.loadHistory\(\)/);
assert.match(homePage, /private async loadHistory\(\): Promise<void> \{[\s\S]*?this\.lastHistoryRevision = currentPlaybackHistoryRevision\(\);/);
assert.match(homePage, /if \(this\.location\?\.kind === 'server'\)[\s\S]*?await store\.save\([\s\S]*?await this\.loadHistory\(\); this\.openPath\(this\.location\.path\);/);

const mediaServerBrowser = read('media/MediaServerBrowser.ets');
assert.match(mediaServerBrowser, /updatedAtMs:\s*item\.userData\.lastPlayedAtMs \?\? Math\.max\(1, items\.length - i\)/);
assert.doesNotMatch(mediaServerBrowser, /now - i/);

const player = read('pages/PlayerPage.ets');
function playerMethod(name) {
  const start = player.indexOf(`private async ${name}(`);
  assert.notEqual(start, -1, `${name} exists`);
  return player.slice(start, player.indexOf('\n  }', start));
}
assert.match(playerMethod('persistNetworkProgress'), /\{\s*if \(!this\.prefs\.rememberPlaybackPosition\) return;[\s\S]*?this\.networkProgressStore\.save\(/,
  'disable automatic network writes, including locator persistence, before looking up a lease');
assert.match(playerMethod('networkResume'), /\{\s*if \(!this\.prefs\.rememberPlaybackPosition\) return undefined;[\s\S]*?store\.load\(/,
  'disable automatic network resume from saved progress');
assert.match(player, /let resumeMs: number \| undefined = this\.routeResumePositionMs;[\s\S]*?this\.preferencesLoaded\.then\(\(\): Promise<number \| undefined> => this\.networkResume\(media\)\)[\s\S]*?resumeMs = resumeMs \?\? /,
  'an explicit route position takes precedence over the optional saved network position');

console.log('P1-1 unified continue watching: ordering, filtering, limits, privacy, routing and history removal passed.');
