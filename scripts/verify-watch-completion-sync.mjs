import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  DEFAULT_WATCHED_RATIO,
  areAllEpisodesCompleted,
  findOutroChapterStartMs,
  isOutroChapterTitle,
  isVideoWatchCompleted,
  resolveWatchMarkKeyFromMatch,
  shouldSyncAggregateWatched
} from '../entry/src/main/ets/data/WatchCompletionModel.ts';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

// 1. Default ratio constant
assert.equal(DEFAULT_WATCHED_RATIO, 0.90);

// 2. isOutroChapterTitle: matches
for (const title of [
  'ED',
  'ED1',
  'ED2',
  'ED - 主题曲',
  '[ED]',
  'Ending',
  'Ending Theme',
  'Ending Song',
  'Ending Credits',
  'Outro',
  'Credits',
  'End Credits',
  'Closing',
  'Preview',
  'Next Episode',
  'Next Episode Preview',
  'Epilogue',
  '片尾',
  '片尾曲',
  '片尾字幕',
  '片尾彩蛋',
  '【片尾曲】',
  '演职员表',
  '演职人员',
  '演职表',
  '字幕表',
  '下集预告',
  '下一集预告',
  '下回预告',
  '尾声'
]) {
  assert.equal(isOutroChapterTitle(title), true, `Expected outro match for: ${title}`);
}

// 2b. isOutroChapterTitle: rejections (placeholders & non-outro substrings)
for (const title of [
  '',
  '   ',
  '第 1 章',
  '第12话',
  '第 03 集',
  'Chapter 1',
  'Chapter 10',
  'Part 2',
  '03',
  'credited',
  'bed',
  'red',
  'speed',
  'needed',
  'Opening',
  'OP',
  'Prologue',
  'Main Story',
  'Post-credit',
  'Post-credits scene',
  'Mid-credit',
  'After Credits'
]) {
  assert.equal(isOutroChapterTitle(title), false, `Expected non-outro for: ${title}`);
}

// 3. findOutroChapterStartMs guardrails
const epDuration = 24 * 60 * 1000; // 24 min
assert.equal(findOutroChapterStartMs(undefined, epDuration), undefined);
assert.equal(findOutroChapterStartMs([], epDuration), undefined);
assert.equal(findOutroChapterStartMs([{ index: 0, title: 'Ending', timeMs: 0 }], epDuration), undefined);
assert.equal(findOutroChapterStartMs([{ index: 0, title: 'Ending', timeMs: 1000 }, { index: 1, title: 'Part A', timeMs: 2000 }], 0), undefined);
assert.equal(findOutroChapterStartMs([{ index: 0, title: 'Ending', timeMs: 1000 }, { index: 1, title: 'Part A', timeMs: 2000 }], Number.NaN), undefined);

// Chapter 0 ignored even if timeMs > 0 and title is Ending
assert.equal(findOutroChapterStartMs([
  { index: 0, title: 'Ending', timeMs: 20 * 60 * 1000 },
  { index: 1, title: 'Main', timeMs: 21 * 60 * 1000 }
], epDuration), undefined);

// < 65% rejected
assert.equal(findOutroChapterStartMs([
  { index: 0, title: 'Intro', timeMs: 0 },
  { index: 1, title: 'ED', timeMs: 15 * 60 * 1000 } // 62.5%
], epDuration), undefined);

// >= 65% accepted
assert.equal(findOutroChapterStartMs([
  { index: 0, title: 'Intro', timeMs: 0 },
  { index: 1, title: 'Main', timeMs: 2 * 60 * 1000 },
  { index: 2, title: 'ED', timeMs: 21 * 60 * 1000 } // 87.5%
], epDuration), 21 * 60 * 1000);

// Long video (>= 45 min): remaining > 15 min rejected, <= 15 min accepted
const movieDuration = 120 * 60 * 1000; // 120 min
assert.equal(findOutroChapterStartMs([
  { index: 0, title: 'Part 1', timeMs: 0 },
  { index: 1, title: 'Credits', timeMs: 100 * 60 * 1000 } // 83.3%, but 20 min remaining > 15 min
], movieDuration), undefined);
assert.equal(findOutroChapterStartMs([
  { index: 0, title: 'Part 1', timeMs: 0 },
  { index: 1, title: 'Credits', timeMs: 108 * 60 * 1000 } // 12 min remaining <= 15 min
], movieDuration), 108 * 60 * 1000);

// Contiguous trailing outro chapters (ED + 下集预告) return earliest start in trailing block
assert.equal(findOutroChapterStartMs([
  { index: 0, title: 'Prologue', timeMs: 0 },
  { index: 1, title: 'Main', timeMs: 90 * 1000 },
  { index: 2, title: 'ED', timeMs: 20 * 60 * 1000 },
  { index: 3, title: '下集预告', timeMs: 22 * 60 * 1000 }
], epDuration), 20 * 60 * 1000);

// Unsorted chapters still resolved correctly
assert.equal(findOutroChapterStartMs([
  { index: 3, title: 'Preview', timeMs: 22 * 60 * 1000 },
  { index: 0, title: 'OP', timeMs: 0 },
  { index: 2, title: 'Ending', timeMs: 20 * 60 * 1000 },
  { index: 1, title: 'Main', timeMs: 90 * 1000 }
], epDuration), 20 * 60 * 1000);

// Non-outro chapter separating an earlier ED and final Credits stops at final Credits
assert.equal(findOutroChapterStartMs([
  { index: 0, title: 'OP', timeMs: 0 },
  { index: 1, title: 'ED', timeMs: 19 * 60 * 1000 },
  { index: 2, title: 'Post-credit', timeMs: 21 * 60 * 1000 },
  { index: 3, title: 'Credits', timeMs: 22 * 60 * 1000 }
], epDuration), 22 * 60 * 1000);

// 4. isVideoWatchCompleted
assert.equal(isVideoWatchCompleted(0, undefined, true), true);
assert.equal(isVideoWatchCompleted(0, 0, true), true);
assert.equal(isVideoWatchCompleted(0, epDuration, false), false);
assert.equal(isVideoWatchCompleted(5000, undefined, false), false);
assert.equal(isVideoWatchCompleted(5000, 0, false), false);
assert.equal(isVideoWatchCompleted(epDuration * 0.899, epDuration, false), false);
assert.equal(isVideoWatchCompleted(epDuration * 0.90, epDuration, false), true);
assert.equal(isVideoWatchCompleted(epDuration * 0.95, epDuration, false), true);

const chaptersWithEd = [
  { index: 0, title: 'OP', timeMs: 0 },
  { index: 1, title: 'Main', timeMs: 90 * 1000 },
  { index: 2, title: '片尾曲', timeMs: epDuration * 0.82 }
];
assert.equal(isVideoWatchCompleted(epDuration * 0.81, epDuration, false, undefined, chaptersWithEd), false);
assert.equal(isVideoWatchCompleted(epDuration * 0.82, epDuration, false, undefined, chaptersWithEd), true);

// Manual outroMs overrides chapter detection; still allows 90% ratio threshold
assert.equal(isVideoWatchCompleted(epDuration * 0.85, epDuration, false, 60 * 1000, chaptersWithEd), false);
assert.equal(isVideoWatchCompleted(epDuration - 60 * 1000, epDuration, false, 60 * 1000, chaptersWithEd), true);
assert.equal(isVideoWatchCompleted(epDuration * 0.92, epDuration, false, 30 * 1000, chaptersWithEd), true);

// Custom ratio threshold
assert.equal(isVideoWatchCompleted(epDuration * 0.85, epDuration, false, undefined, undefined, 0.85), true);
assert.equal(isVideoWatchCompleted(epDuration * 0.84, epDuration, false, undefined, undefined, 0.85), false);

// 5. resolveWatchMarkKeyFromMatch
assert.deepEqual(
  resolveWatchMarkKeyFromMatch({ id: 550, kind: 'movie', source: 'tmdb' }),
  { key: 'tmdb:movie:550', category: 'movie', tmdbId: 550 }
);
assert.deepEqual(
  resolveWatchMarkKeyFromMatch({ id: 1399, kind: 'tv' }),
  { key: 'tmdb:tv:1399', category: 'tv', tmdbId: 1399 }
);
assert.deepEqual(
  resolveWatchMarkKeyFromMatch({ id: 400602, kind: 'tv', source: 'bangumi' }),
  { key: 'bgm:400602', category: 'anime', bangumiId: 400602 }
);
assert.equal(resolveWatchMarkKeyFromMatch({ id: 100, kind: 'tv', source: 'anilist' }), undefined);
assert.equal(resolveWatchMarkKeyFromMatch('none'), undefined);
assert.equal(resolveWatchMarkKeyFromMatch(undefined), undefined);
assert.equal(resolveWatchMarkKeyFromMatch({ id: 0, kind: 'movie', source: 'tmdb' }), undefined);

// 6. shouldSyncAggregateWatched (idempotency, no downgrade, dedup by tmdbId/bangumiId)
assert.deepEqual(shouldSyncAggregateWatched([], 'tmdb:movie:550', 550), { action: 'set', targetKey: 'tmdb:movie:550' });
assert.deepEqual(
  shouldSyncAggregateWatched([{ key: 'tmdb:movie:550', status: 'watched', tmdbId: 550 }], 'tmdb:movie:550', 550),
  { action: 'skip', targetKey: 'tmdb:movie:550' }
);
assert.deepEqual(
  shouldSyncAggregateWatched([{ key: 'bgm:400602', status: 'watched', tmdbId: 209867, bangumiId: 400602 }], 'tmdb:tv:209867', 209867),
  { action: 'skip', targetKey: 'bgm:400602' }
);
assert.deepEqual(
  shouldSyncAggregateWatched([{ key: 'bgm:400602', status: 'want', tmdbId: 209867, bangumiId: 400602 }], 'tmdb:tv:209867', 209867),
  { action: 'set', targetKey: 'bgm:400602' }
);
assert.deepEqual(
  shouldSyncAggregateWatched([{ key: 'tmdb:tv:1399', status: 'want', tmdbId: 1399 }], 'tmdb:tv:1399', 1399),
  { action: 'set', targetKey: 'tmdb:tv:1399' }
);

// 7. areAllEpisodesCompleted
assert.equal(areAllEpisodesCompleted([], new Set(['ep1'])), false);
assert.equal(areAllEpisodesCompleted(['ep1', 'ep2', 'ep3'], new Set(['ep1', 'ep2'])), false);
assert.equal(areAllEpisodesCompleted(['ep1', 'ep2', 'ep3'], new Set(['ep1', 'ep2']), 'ep3'), true);
assert.equal(areAllEpisodesCompleted(['ep1', 'ep2', 'ep3'], new Set(['ep1', 'ep2', 'ep3'])), true);

// 8. Source wiring contracts
const playerSrc = read('entry/src/main/ets/pages/PlayerPage.ets');
assert.match(playerSrc, /syncedCompletedGeneration/);
assert.match(playerSrc, /mediaServerMarkedPlayedGeneration/);
assert.match(playerSrc, /isVideoWatchCompleted\(/);
assert.match(playerSrc, /syncLocalCompletedToWatchMark\(/);
assert.match(playerSrc, /syncNetworkCompletedToWatchMark\(/);
assert.match(playerSrc, /syncMediaServerCompletedToWatchMark\(/);
assert.match(playerSrc, /this\.mediaServerSync\.markPlayed\(/);
assert.doesNotMatch(playerSrc, /state\.positionMs >= durationMs \* 0\.95/);
const endedBlock = playerSrc.match(/private handlePlaybackEnded\(state: PlayerState\): void \{[\s\S]*?\n  \}/)?.[0] ?? '';
assert.match(endedBlock, /persistNetworkProgress\(state, true, true\)/);

const syncSrc = read('entry/src/main/ets/data/WatchMarkSync.ets');
assert.match(syncSrc, /export interface MediaServerWatchWorkRef/);
assert.match(syncSrc, /export async function syncLocalCompletedToWatchMark/);
assert.match(syncSrc, /export async function syncNetworkCompletedToWatchMark/);
assert.match(syncSrc, /export async function syncMediaServerCompletedToWatchMark/);
assert.match(syncSrc, /season\.season > 0/);
assert.match(syncSrc, /series\.userData\.played === true \|\| series\.userData\.unplayedItemCount === 0/);
assert.doesNotMatch(syncSrc, /console\.(?:log|info|warn|error)/);

const storeSrc = read('entry/src/main/ets/data/WatchMarkStore.ets');
assert.match(storeSrc, /export function peekAllWatchMarkRecords/);

const msProgressSrc = read('entry/src/main/ets/media/MediaServerProgressSync.ets');
assert.match(msProgressSrc, /async markPlayed\(ctx: MediaServerSyncContext\): Promise<boolean>/);
assert.match(msProgressSrc, /this\.client\.setPlayed\(ctx\.server, ctx\.token, ctx\.itemId, true\)/);

const msLeaseSrc = read('entry/src/main/ets/media/MediaServerPlaybackLease.ets');
assert.match(msLeaseSrc, /readonly watchWork\?: MediaServerWatchWorkRef/);

for (const bridgePath of [
  'entry/src/main/ets/components/home/PosterDetailBridge.ets',
  'entry/src/main/ets/components/home/HomePlayback.ets',
  'entry/src/main/ets/components/bt/AggregateDetailBridge.ets'
]) {
  assert.match(read(bridgePath), /watchWork/, `${bridgePath} must populate watchWork`);
}

console.log('verify-watch-completion-sync: ok');
