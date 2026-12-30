import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const readMain = (path) => readFileSync(new URL(`../entry/src/main/${path}`, import.meta.url), 'utf8');

// 1. C++ native: head/tail top_priority, clearPieceDeadlines, playableFileIndices via query_pieces (no have_piece)
const cpp = readMain('cpp/torrent_napi.cpp');
for (const token of [
  'VideoHeadTailRanges',
  'PrioritizeVideoHeadTail',
  'set_piece_deadline',
  'lt::top_priority',
  'ClearPieceDeadlines',
  '"clearPieceDeadlines"',
  'playableFileIndices',
  'query_pieces'
]) {
  assert.ok(cpp.includes(token), `torrent_napi.cpp must include ${token}`);
}
assert.ok(!cpp.includes('have_piece('), 'torrent_napi.cpp must not call have_piece(');

// 2. Native type declarations
const dts = readMain('cpp/types/libxplayer_torrent/index.d.ts');
for (const token of [
  'prioritizeHeadTail?: boolean',
  'clearPieceDeadlines(taskId: string): boolean',
  'playableFileIndices?: Array<number>'
]) {
  assert.ok(dts.includes(token), `index.d.ts must include ${token}`);
}

// 3. BtStreamSession external active stream adapter
const session = readMain('ets/media/BtStreamSession.ets');
for (const token of [
  'ActiveBtStreamAdapter',
  'registerExternalBtStream',
  'unregisterExternalBtStream'
]) {
  assert.ok(session.includes(token), `BtStreamSession.ets must include ${token}`);
}

// 4. BtDownloadManager sequential + head/tail priority + stream playback + deferred cleanup + error cache retention
const manager = readMain('ets/media/BtDownloadManager.ets');
for (const token of [
  'sequential: true',
  'openStreamPlayback',
  'activeStreamCount',
  'pendingCleanup',
  'pendingCleanupDeleteFiles',
  'shouldDeleteCache',
  'removeTaskAsync(taskId, false)',
  "status.state === 'checking'",
  'registerExternalBtStream',
  'clearPieceDeadlines'
]) {
  assert.ok(manager.includes(token), `BtDownloadManager.ets must include ${token}`);
}
assert.ok(!manager.includes("job.state !== 'completed' && job.state !== 'error'"),
  'BtDownloadManager.ets keepIds must retain error tasks');
assert.ok(!manager.includes('this.releaseTorrent(job, true)'),
  'BtDownloadManager.ets must not delete cached files during failure retry/fallback');
assert.ok(manager.includes('job.cacheRoot.length > 0 ? job.cacheRoot : (base + job.taskId)'),
  'BtDownloadManager.ets must reuse job.cacheRoot across retries');
assert.ok(manager.includes('waitingForCheck'),
  'BtDownloadManager.ets must guard downloadedBytes/progress/totalBytes during retry re-check');
assert.match(manager, /selectFilesAsync\(job\.nativeId[^\n]*true,\s*true\)/);

// 5. BtDownloadContent unified action buttons + stream play + multi-video picker + UI contracts
const content = readMain('ets/components/bt/BtDownloadContent.ets');
for (const token of [
  'isTaskPlayable',
  'playDownloadingTask',
  'play_round_rectangle_fill',
  'play_fill',
  'arrow_clockwise',
  'trash_fill',
  'Color.Transparent',
  'isEnabled:',
  'activeStreamVideos',
  'sectionHeader',
  'activeSectionExpanded',
  'completedSectionExpanded',
  'FontWeight.Bolder'
]) {
  assert.ok(content.includes(token), `BtDownloadContent.ets must include ${token}`);
}
assert.doesNotMatch(content, /\.border\(/);
assert.doesNotMatch(content, /\.swipeAction\(/);

// 6. Targeted review fixes: cacheDirName persistence/restore, hasActiveStream guard, clearPieceDeadlines guard
for (const token of [
  'readonly cacheDirName?: string',
  'item.cacheDirName',
  'hasActiveStream(taskId: string): boolean',
  'void this.schedulePersist();'
]) {
  assert.ok(manager.includes(token), `BtDownloadManager.ets must include ${token}`);
}
assert.match(manager, /job\.activeStreamCount === 0 && !job\.pendingCleanup && job\.nativeId === nativeId[\s\S]{0,120}clearPieceDeadlines\(nativeId\)/);
assert.ok(content.includes('this.manager?.hasActiveStream(taskId) === true'),
  'BtDownloadContent.ets must guard retryDownload with hasActiveStream');
assert.ok(content.includes('正在边下边播，请先退出播放再重试'),
  'BtDownloadContent.ets must toast active stream retry message');

console.log('PASS: download stream play and unified action buttons contracts verified.');
