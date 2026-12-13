import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const root = new URL('../', import.meta.url);
const read = (path) => readFileSync(new URL(path, root), 'utf8');
const model = await import('../entry/src/main/ets/data/PlaybackHistoryModel.ts');

const incomplete = {
  mediaId: 'picked-session-1', uri: 'file://opaque', title: '真实标题',
  positionMs: 1000, durationMs: 5000, completed: false, lastPlayedAtMs: 10
};
const complete = { ...incomplete, positionMs: 5000, completed: true };
assert.deepEqual(model.decodePlaybackHistoryRecord(model.encodePlaybackHistoryRecord(incomplete)).record, incomplete);
assert.deepEqual(model.decodePlaybackHistoryRecord(model.encodePlaybackHistoryRecord(complete)).record, complete);
for (const invalid of [
  { ...incomplete, completed: undefined },
  { ...incomplete, completed: null },
  { ...incomplete, completed: 1 },
  { ...incomplete, completed: 'false' }
]) assert.equal(model.encodePlaybackHistoryRecord(invalid), undefined);
for (const raw of [
  JSON.stringify({ schemaVersion: 1, mediaId: 'id', uri: 'file://opaque', title: 'title',
    positionMs: 1, durationMs: 2, lastPlayedAtMs: 3 }),
  JSON.stringify({ ...complete, schemaVersion: 1, completed: 'true' })
]) assert.equal(model.decodePlaybackHistoryRecord(raw).errorCode, 'INVALID_RECORD');
assert.doesNotMatch(JSON.stringify(model.decodePlaybackHistoryRecord('{broken')), /file|标题|opaque/i);

const controller = read('entry/src/main/ets/player/PlayerController.ets');
const state = read('entry/src/main/ets/player/PlayerState.ets');
const controls = read('entry/src/main/ets/player/PlayerControlsModel.ts');
const presenter = read('entry/src/main/ets/player/PlayerControlsPresenter.ets');
const page = read('entry/src/main/ets/pages/PlayerPage.ets');
const home = read('entry/src/main/ets/pages/HomePage.ets');
const playback = read('entry/src/main/ets/components/home/HomePlayback.ets');
const store = read('entry/src/main/ets/data/PlaybackHistory.ets');
const p4a = read('scripts/verify-t6-p4-a.mjs');
const p4b = read('scripts/verify-t6-p4-b.mjs');
const p6a = read('scripts/verify-p6-a.mjs');
const module = read('entry/src/main/module.json5');
const mpv = read('entry/src/main/ets/player/MpvPlayerEngine.ets');

assert.match(state, /'buffering' \| 'stopped' \| 'ended' \| 'error'/);
assert.match(controller, /const phase: PlayerPhase = update\.phase/);
assert.doesNotMatch(controller, /update\.phase === 'ended' \? 'stopped' : update\.phase/);
assert.match(controller, /publishCurrent\('stopped',[\s\S]*?0,/);
assert.match(controls, /status: 'ended', label: '播放结束'/);
assert.match(presenter, /phase: state\.phase/);

assert.match(modelText(), /readonly completed: boolean/);
assert.match(modelText(), /completed: record\.completed/);
assert.match(modelText(), /typeof record\.completed !== 'boolean'/);
assert.match(page, /private completedGeneration: number \| undefined/);
const endedBlock = page.match(/private handlePlaybackEnded\(state: PlayerState\): void \{[\s\S]*?\n  \}/)?.[0];
assert.ok(endedBlock);
assert.match(endedBlock, /this\.completedGeneration === state\.generation/);
assert.match(endedBlock, /this\.completedGeneration = state\.generation/);
assert.ok(endedBlock.includes('persistCurrentPlaybackHistory(true, true, state)') && !endedBlock.includes('router.back()'));
assert.match(page, /const positionMs: number = canSavePosition\s*\? \(completed && state\.durationMs !== undefined \? state\.durationMs : state\.positionMs\)/);
assert.match(page, /completed: canSavePosition \? completed : \(previous\?\.completed \?\? false\)/);
assert.match(page, /this\.completedGeneration !== state\.generation && shouldSavePosition\(state\.positionMs, this\.currentVideoHistory !== undefined\)[\s\S]*?if \(!canSavePosition && !preferencesChanged\) return/);
const disappearBlock = page.match(/aboutToDisappear\(\): void \{[\s\S]*?\n  \}/)?.[0];
assert.ok(disappearBlock);
const teardownBlock = page.match(/private teardownPlayer\(\): void \{[\s\S]*?\n  \}/)?.[0];
assert.ok(teardownBlock);
assert.match(disappearBlock, /this\.teardownPlayer\(\);/);
assert.match(teardownBlock, /void this\.controller\.release\(\)/);
assert.doesNotMatch(disappearBlock, /await .*flush|persistCurrentPlaybackHistory\([^)]*\)\.then/);

// UI rebuild plan 1: finished items never resume or appear in 继续观看; an unreadable history shows nothing.
assert.match(playback, /!r\.completed/);
assert.match(home, /this\.recent = result\.items;[\s\S]*?this\.refreshView\(\);\s*void this\.loader\.withContinueThumbnails\(result\.records/);
assert.match(store, /await writeTail;[\s\S]*?preferences\.getPreferences/);
assert.match(page, /void this\.controller\.release\(\)\.catch/);
assert.match(page, /openWhenReady\(\)[\s\S]*?controller\.open/);
const openWhenReady = page.match(/private openWhenReady\(\): void \{[\s\S]*?\n  \}/)?.[0];
assert.ok(openWhenReady);
// Auto-play on entering PlayerPage was explicitly requested by the user (2026-11-28);
// openWhenReady still never invokes a file picker.
assert.doesNotMatch(openWhenReady, /openVideoPicker|DocumentViewPicker/);

assert.match(p4a, /XComponentType\.SURFACE|consumeInPageBack/);
assert.match(p4b, /XComponentType\.SURFACE|consumeInPageBack/);
assert.match(p6a, /preview:\/\/fake/);
assert.deepEqual(JSON.parse(module).module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.doesNotMatch(mpv, /@ohos\.native|libmpv_wrapper|old native/i);
// The P0 Index hash pin in verify-p2-scope.mjs was retired with pages/Index.ets (UI rebuild plan 1).
for (const script of [read('scripts/verify-p3-controls.mjs'), read('scripts/verify-p4-tracks-subtitles.mjs')]) {
  assert.match(script, /const protectedHashes = new Map/);
  assert.match(script, /assert\.equal\(sha256\(read\(path\)\), expected/);
}

function modelText() {
  return read('entry/src/main/ets/data/PlaybackHistoryModel.ts');
}

process.stdout.write('P6-B ended/completion/history-return, lifecycle, privacy and regression checks passed.\n');
