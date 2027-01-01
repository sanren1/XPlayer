import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  decodePlaybackHistoryRecord,
  decodePlaybackHistoryRecords,
  encodePlaybackHistoryRecords,
  PLAYBACK_HISTORY_LIMIT,
  removePlaybackHistoryRecord,
  upsertPlaybackHistory
} from '../entry/src/main/ets/data/PlaybackHistoryModel.ts';
import { stepPlaylistIndex } from '../entry/src/main/ets/player/PlayerControlsModel.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const historyStore = read('../entry/src/main/ets/data/PlaybackHistory.ets');
const home = read('../entry/src/main/ets/pages/HomePage.ets');
const playback = read('../entry/src/main/ets/components/home/HomePlayback.ets');
const content = read('../entry/src/main/ets/components/home/FolderContent.ets');
const mediaRepository = read('../entry/src/main/ets/media/HomeMediaRepository.ets');
const player = read('../entry/src/main/ets/pages/PlayerPage.ets');

const record = (id, completed = false) => ({
  mediaId: id,
  uri: `file://${id}.mp4`,
  title: `${id}.mp4`,
  positionMs: completed ? 1000 : 400,
  durationMs: 1000,
  completed,
  lastPlayedAtMs: Number(id.replace(/\D/g, '')) || 1
});

const legacy = record('legacy');
assert.equal(decodePlaybackHistoryRecord(JSON.stringify({
  schemaVersion: 1,
  mediaId: legacy.mediaId,
  uri: legacy.uri,
  title: legacy.title,
  positionMs: legacy.positionMs,
  durationMs: legacy.durationMs,
  completed: legacy.completed,
  lastPlayedAtMs: legacy.lastPlayedAtMs
})).status, 'valid');

const records = upsertPlaybackHistory([legacy, record('done', true)], record('legacy', true));
assert.equal(records.length, 2);
assert.equal(records[0].completed, true);
assert.deepEqual(removePlaybackHistoryRecord(records, 'legacy').map((entry) => entry.mediaId), ['done']);
const bounded = Array.from({ length: PLAYBACK_HISTORY_LIMIT + 3 }, (_, index) => record(`m${index}`));
const stored = encodePlaybackHistoryRecords(bounded.slice(0, PLAYBACK_HISTORY_LIMIT));
assert.equal(decodePlaybackHistoryRecords(stored).records.length, PLAYBACK_HISTORY_LIMIT);
assert.equal(encodePlaybackHistoryRecords(bounded), undefined);
const unknownDuration = { ...record('unknown'), durationMs: undefined };
assert.deepEqual(decodePlaybackHistoryRecords(encodePlaybackHistoryRecords([unknownDuration])).records, [unknownDuration]);
const mixedWithCorrupt = JSON.stringify({
  schemaVersion: 2,
  records: [
    unknownDuration,
    null,
    { ...record('over'), positionMs: 1200, durationMs: 1000 },
    { ...record('unknown') },
    record('good')
  ]
});
const skippedResult = decodePlaybackHistoryRecords(mixedWithCorrupt);
assert.equal(skippedResult.status, 'valid');
assert.deepEqual(skippedResult.records.map((entry) => entry.mediaId), ['unknown', 'good']);
assert.equal(decodePlaybackHistoryRecords(JSON.stringify({ schemaVersion: 2, records: 'bad' })).errorCode, 'INVALID_RECORD');
assert.equal(decodePlaybackHistoryRecords(JSON.stringify({ schemaVersion: 99, records: [] })).errorCode, 'UNSUPPORTED_SCHEMA');
assert.equal(decodePlaybackHistoryRecords('{broken').errorCode, 'INVALID_JSON');
assert.equal(stepPlaylistIndex(1, -1, 3), 0);
assert.equal(stepPlaylistIndex(1, 1, 3), 2);
assert.equal(stepPlaylistIndex(0, -1, 3), undefined);
assert.equal(stepPlaylistIndex(2, 1, 3), undefined);

assert.match(historyStore, /HISTORY_KEY: string = 'latest'/);
assert.match(historyStore, /HISTORY_LIST_KEY: string = 'records'/);
assert.match(historyStore, /store\.put\(HISTORY_LIST_KEY, migrated\)/);
assert.match(historyStore, /remove\(mediaId: string\)/);
// UI rebuild plan 1: search lives in the folder view; the queue is the current folder's sorted videos.
assert.equal(content.match(/TextInput\(\{ placeholder: this\.layoutNow\(\) === 'poster' \? '搜索作品和剧集' : '搜索当前目录'/g)?.length, 2);
assert.match(home, /playlistFor\(this\.view\.videos, index\)/);
const routes = playback.slice(playback.indexOf('export function localRoute'), playback.indexOf('function tryLease'));
const localPlaylistRoute = runInNewContext(stripTypeScriptTypes(routes.replaceAll('export ', '')) + '\nlocalPlaylistRoute');
const items = ['a', 'b'].map(folder => ({ relativePath: folder + '/01.mkv', name: '01.mkv' }));
const route = localPlaylistRoute({ items, index: 1 }, 'mpv', true, () => undefined,
  path => 'file:///' + path, ['作品甲', '作品乙']);
assert.equal(route.playlistIndex, 1);
assert.equal(route.media, route.playlist[1]);
assert.equal(route.media.id, 'file:///b/01.mkv');
assert.equal(route.media.uri, route.media.id);
assert.equal(route.media.title, '01.mkv');
assert.equal(route.media.displayTitle, '作品乙');
assert.match(home, /openContinue\(/);
assert.match(mediaRepository, /class RecentMediaSource/);
assert.match(mediaRepository, /status: this\.records\.length > 0 \? 'available' : 'empty'/);
assert.match(player, /private async movePlaylist\(delta: number, fromSession: boolean = false\)/);
assert.match(player, /await this\.openWithIntro\(media, this\.routeEngineId, target\)/);
assert.match(player, /const rawPlaylist: Object \| undefined = route\['playlist'\]/);
assert.match(player, /this\.historyOpenPending = route\.historyEntry \|\| this\.routeHasResume/);
assert.match(player, /const safeDurationMs: number \| undefined = rawDurationMs !== undefined && Number\.isFinite\(rawDurationMs\) && rawDurationMs > 0[\s\S]*?\? Math\.round\(rawDurationMs\)\s*:\s*undefined;/);
assert.match(player, /const safePositionMs: number = safeDurationMs !== undefined \? Math\.min\(clampedBaseMs, safeDurationMs\) : clampedBaseMs;/);
assert.match(player, /durationMs: safeDurationMs,/);
assert.match(player, /notifyPlaybackHistoryChanged\(\);/);

process.stdout.write('L1 history migration, bounded list, delete, local search and folder queue checks passed.\n');
