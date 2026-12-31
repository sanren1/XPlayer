import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  DEFAULT_BT_LISTEN_PORT,
  decodePreferences,
  encodePreferences,
  normalizeBtListenPort
} from '../entry/src/main/ets/data/PreferencesModel.ts';
import {
  FALLBACK_TRACKERS,
  normalizeTrackerUrlKey,
  parseTrackerList
} from '../entry/src/main/ets/media/TrackerListModel.ts';

const read = (rel) => readFileSync(new URL(`../${rel}`, import.meta.url), 'utf8');

// 1. Native C++ connectivity upgrade contracts and forbidden literals
const cpp = read('entry/src/main/cpp/torrent_napi.cpp');
const requiredCppTokens = [
  'task.fastresume',
  'read_resume_data',
  'write_resume_data_buf',
  'OH_NetConn_RegisterDefaultNetConnCallback',
  'RefreshNetwork',
  'reopen_network_sockets',
  'prefer_rc4, true',
  'XPlayer/1.3.1',
  'generate_fingerprint',
  'dht_search_branching',
  'FilterHttpsWebSeeds',
  'ti->priv()',
  'UnchokeSlotsForUpload',
  'max_failcount, 10',
  'half_open_limit, 64',
  'hasIncoming',
  'listenPort'
];
for (const token of requiredCppTokens) {
  assert.ok(cpp.includes(token), `torrent_napi.cpp must include ${token}`);
}
for (const forbidden of ['.resume.bin', 'have_piece(', 'lastActivity']) {
  assert.ok(!cpp.includes(forbidden), `torrent_napi.cpp must not include ${forbidden}`);
}

// 2. N-API type declarations
const dts = read('entry/src/main/cpp/types/libxplayer_torrent/index.d.ts');
assert.match(dts, /readonly listenPort\?: number;/);
assert.match(dts, /readonly hasIncoming\?: boolean;/);
assert.match(dts, /export function initSession\(cacheDir: string, listenPort\?: number\): boolean;/);
assert.match(dts, /export function refreshNetwork\(\): void;/);

// 3. PreferencesModel defaults & validation
const prefs = read('entry/src/main/ets/data/PreferencesModel.ts');
assert.match(prefs, /export const DEFAULT_BT_LISTEN_PORT: number = 51413;/);
assert.match(prefs, /export function normalizeBtListenPort\(/);
assert.equal(DEFAULT_BT_LISTEN_PORT, 51413);
assert.equal(normalizeBtListenPort(0), 0);
assert.equal(normalizeBtListenPort(1024), 1024);
assert.equal(normalizeBtListenPort(65535), 65535);
assert.equal(normalizeBtListenPort(80), 51413);
assert.equal(normalizeBtListenPort(70000), 51413);
assert.equal(normalizeBtListenPort(-1), 51413);
const decoded = decodePreferences(encodePreferences({
  schemaVersion: 2,
  defaultEngine: 'avplayer',
  rememberPlaybackPosition: true,
  btListenPort: 60000
}));
assert.equal(decoded.settings.btListenPort, 60000);

// 4. BtSettingsPage & SettingsContent wiring
const btSettings = read('entry/src/main/ets/components/settings/pages/BtSettingsPage.ets');
assert.ok(btSettings.includes("'监听端口'"), 'BtSettingsPage must include 监听端口 item');
assert.ok(btSettings.includes('btListenPort'), 'BtSettingsPage must patch btListenPort');
assert.ok(btSettings.includes('BtListenPortDialog'), 'BtSettingsPage must define BtListenPortDialog');
assert.ok(btSettings.includes('默认 51413') && btSettings.includes('随机端口'));
const settingsContent = read('entry/src/main/ets/components/settings/SettingsContent.ets');
assert.match(settingsContent, /listenPort:\s*this\.settings\.btListenPort/);

// 5. BtStreamSession, BtDownloadManager, BtTaskDetailDialog, EntryAbility
const streamSession = read('entry/src/main/ets/media/BtStreamSession.ets');
assert.match(streamSession, /export function currentBtListenPort\(\): number/);
assert.match(streamSession, /patch\.btListenPort === undefined/);
assert.match(streamSession, /listenPort:\s*configuredListenPort/);
assert.match(streamSession, /torrentNapi\.initSession\(this\.context\.cacheDir,\s*currentBtListenPort\(\)\)/);

const downloadManager = read('entry/src/main/ets/media/BtDownloadManager.ets');
assert.match(downloadManager, /torrentNapi\.initSession\(this\.context\.cacheDir,\s*currentBtListenPort\(\)\)/);
assert.match(downloadManager, /readonly listenPort\?: number;/);
assert.match(downloadManager, /readonly hasIncoming\?: boolean;/);
assert.match(downloadManager, /listenPort:\s*connected \? status\?\.listenPort : undefined/);
assert.match(downloadManager, /hasIncoming:\s*connected \? status\?\.hasIncoming : undefined/);
assert.match(downloadManager, /midIdleRefreshed[\s\S]*FILE_IDLE_TIMEOUT_MS \/ 2[\s\S]*torrentNapi\.refreshPeers\(job\.nativeId\)/);

const detailDialog = read('entry/src/main/ets/components/bt/BtTaskDetailDialog.ets');
assert.match(detailDialog, /this\.snapshot\.listenPort !== undefined && this\.snapshot\.listenPort > 0/);
assert.ok(detailDialog.includes('已接收连入'));

const ability = read('entry/src/main/ets/entryability/EntryAbility.ets');
assert.match(ability, /onForeground\(\): void \{[\s\S]*torrentNapi\.refreshNetwork\(\)/);

// 6. Tracker fallback reserve bound and case-insensitive scheme/host dedup
assert.ok(FALLBACK_TRACKERS.length <= 36, `FALLBACK_TRACKERS must stay <= 36 (got ${FALLBACK_TRACKERS.length})`);
assert.ok(FALLBACK_TRACKERS.includes('https://tracker.opentrackr.org:443/announce'));
assert.equal(
  normalizeTrackerUrlKey('UDP://Tracker.OpenTrackr.ORG:1337/Announce'),
  'udp://tracker.opentrackr.org:1337/Announce'
);
assert.deepEqual(
  parseTrackerList('UDP://TRACKER.EXAMPLE.ORG:1337/announce\nudp://tracker.example.org:1337/announce'),
  ['UDP://TRACKER.EXAMPLE.ORG:1337/announce']
);

// 7. BtDownloadContent batch clear completed wording
const downloadContent = read('entry/src/main/ets/components/bt/BtDownloadContent.ets');
assert.ok(downloadContent.includes("totalFiles > 0 ? '将清除全部已完成下载记录。' : '已保存的本地文件会保留。'"));

console.log('verify-bt-connectivity-upgrade OK');
