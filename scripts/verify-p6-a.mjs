import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const model = await import('../entry/src/main/ets/data/PlaybackHistoryModel.ts');

const valid = {
  mediaId: 'picked-session-1', uri: 'file://opaque', title: '真实标题',
  positionMs: 1000, durationMs: 5000, completed: false, lastPlayedAtMs: 10
};
const encoded = model.encodePlaybackHistoryRecord(valid);
assert.equal(model.decodePlaybackHistoryRecord(encoded).status, 'valid');
assert.deepEqual(model.decodePlaybackHistoryRecord(encoded).record, valid);
const preferences = { audioTrackId: 'mpv:audio:2', subtitleTrackId: null, subtitleDelayMs: -250, subtitleScalePercent: 125 };
const withPreferences = { ...valid, preferences };
assert.deepEqual(model.decodePlaybackHistoryRecord(model.encodePlaybackHistoryRecord(withPreferences)).record, withPreferences);
assert.deepEqual(model.decodePlaybackHistoryRecords(model.encodePlaybackHistoryRecords([withPreferences])).records, [withPreferences]);
assert.deepEqual(model.decodePlaybackHistoryRecords(JSON.stringify({ schemaVersion: 2, records: [valid] })).records, [valid]);
const invalidPreferences = { audioTrackId: '', subtitleTrackId: 'file://temporary-subtitle', subtitleDelayMs: -5001, subtitleScalePercent: 151 };
for (const bad of [invalidPreferences, null, 'invalid']) {
  assert.deepEqual(model.decodePlaybackHistoryRecord(JSON.stringify({ ...JSON.parse(encoded), preferences: bad })).record, valid);
}
assert.deepEqual(model.decodePlaybackHistoryRecords(JSON.stringify({ schemaVersion: 2, records: [{ ...valid, preferences: invalidPreferences }] })).records, [valid]);
assert.ok(!Object.hasOwn(JSON.parse(model.encodePlaybackHistoryRecord({ ...valid, preferences: invalidPreferences })), 'preferences'));
assert.ok(!JSON.stringify(model.encodePlaybackHistoryRecords([{ ...valid, preferences: invalidPreferences }])).includes('temporary-subtitle'));
const partial = model.decodePlaybackHistoryRecord(JSON.stringify({ ...JSON.parse(encoded), preferences: { ...invalidPreferences, subtitleTrackId: 'mpv:subtitle:4', subtitleDelayMs: 0 } })).record;
assert.equal(partial.positionMs, valid.positionMs);
assert.equal(partial.preferences.subtitleTrackId, 'mpv:subtitle:4');
assert.equal(partial.preferences.subtitleDelayMs, 0);
assert.equal(partial.preferences.audioTrackId, undefined);
assert.equal(partial.preferences.subtitleScalePercent, undefined);

for (const invalid of [
  { ...valid, mediaId: '' }, { ...valid, uri: 'preview://fake' }, { ...valid, title: '' },
  { ...valid, positionMs: -1 }, { ...valid, positionMs: 6000 },
  { ...valid, durationMs: Number.NaN }, { ...valid, lastPlayedAtMs: Number.POSITIVE_INFINITY }
]) assert.equal(model.encodePlaybackHistoryRecord(invalid), undefined);
assert.equal(model.decodePlaybackHistoryRecord('{broken').errorCode, 'INVALID_JSON');
assert.equal(model.decodePlaybackHistoryRecord('{"schemaVersion":99}').errorCode, 'UNSUPPORTED_SCHEMA');
assert.doesNotMatch(JSON.stringify(model.decodePlaybackHistoryRecord('{broken')), /file|标题|opaque/i);

const gate = new model.PlaybackCheckpointGate(10000);
assert.equal(gate.shouldCheckpoint(valid), true);
gate.mark(valid);
assert.equal(gate.shouldCheckpoint({ ...valid, positionMs: 9000 }), false);
assert.equal(gate.shouldCheckpoint({ ...valid, positionMs: 11000 }), true);
gate.mark({ ...valid, positionMs: 11000 });
assert.equal(gate.shouldCheckpoint({ ...valid, positionMs: 9000 }), true);

const home = read('../entry/src/main/ets/pages/HomePage.ets');
const playback = read('../entry/src/main/ets/components/home/HomePlayback.ets');
const content = read('../entry/src/main/ets/components/home/FolderContent.ets');
const page = read('../entry/src/main/ets/pages/PlayerPage.ets');
const controller = read('../entry/src/main/ets/player/PlayerController.ets');
const store = read('../entry/src/main/ets/data/PlaybackHistory.ets');
assert.doesNotMatch(home, /PREVIEW_PROGRESS|开发预览短片 A/);
assert.doesNotMatch(home, /列表与继续播放示例为虚构数据/);
assert.match(home, /continueList\(\)|openContinueItem/);
// UI rebuild plan 1: openMedia is gone; local routes are built by localRoute() and resume only unfinished items.
assert.match(playback, /route\.resumePositionMs = r\.positionMs/);
const homeShowBlock = home.match(/onPageShow\(\): void \{[\s\S]*?\n  \}/)[0];
assert.match(homeShowBlock, /this\.loadHistory\(\)/);
assert.match(content, /用 AVPlayer 播放[\s\S]*用 MPV 播放|用 MPV 播放[\s\S]*用 AVPlayer 播放/);
assert.match(page, /resumePositionMs\?: number/);
assert.match(page, /resumeValue !== undefined/);
assert.match(page, /this\.historyRouteError\) return 'other'/);
assert.match(page, /persistCurrentPlaybackHistory\(true\)/);
assert.match(page, /persistCurrentPlaybackHistory\(false\)/);
const disappearBlock = page.match(/aboutToDisappear\(\): void \{[\s\S]*?\n  \}/)[0];
const teardownBlock = page.match(/private teardownPlayer\(\): void \{[\s\S]*?\n  \}/)[0];
assert.match(disappearBlock, /this\.teardownPlayer\(\);/);
assert.match(teardownBlock, /void this\.persistCurrentPlaybackHistory\(true\);/);
assert.match(teardownBlock, /void this\.controller\.release\(\)/);
assert.doesNotMatch(disappearBlock, /persistPromise\.then/);
assert.match(controller, /open\(media: MediaItem, engineId: PlayerEngineId, initialPositionMs\?: number\)/);
assert.match(controller, /if \(resume === undefined && openedPositionMs > 0\) await engine\.seek\(openedPositionMs\)/);
const openBlock = controller.match(/open\(media: MediaItem[\s\S]*?\/\*\* Explicit switch only/)[0];
assert.doesNotMatch(openBlock, /await engine\.play\(\)/);
assert.match(store, /let writeTail: Promise<void> = Promise\.resolve\(\)/);
assert.match(store, /writeTail = operation\.then/);
assert.match(store, /await store\.flush\(\)/);
const persistBlock = page.slice(page.indexOf('private persistCurrentPlaybackHistory('), page.indexOf('private syncTrackSession('));
assert.ok(persistBlock.indexOf('WebDavPlaybackLeaseRegistry.isLeaseUri(state.media.uri)') < persistBlock.indexOf('store.save(record)') &&
  persistBlock.includes('WebDavPlaybackLeaseRegistry.isLeaseUri(state.media.uri)'), 'network sessions cannot write history or preferences');
assert.match(page, /!this\.rememberPlaybackPosition \|\| WebDavPlaybackLeaseRegistry\.isLeaseUri\(media\.uri\)[\s\S]*?historyStore\?\.load\(\)/);

process.stdout.write('P6-A playback history codec, privacy, checkpoint, route, resume and UI checks passed.\n');
