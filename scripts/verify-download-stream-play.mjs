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

// 7. BT download-while-playing stability fixes (2027-01-01 design §2.2)
assert.match(cpp, /fileSize >= TwoGiB \? 6LL \* MiB : 2LL \* MiB/);
assert.match(cpp, /fileSize >= TwoGiB \? 2LL \* MiB : 1LL \* MiB/);
const tailProbeMatches = cpp.match(/range\.offset >= size - 2LL \* 1024 \* 1024/g) ?? [];
assert.equal(tailProbeMatches.length, 2, 'Both SetDeadlines and ReadBytes must relax isSmallTailProbe');
assert.ok(!cpp.includes('range.offset + range.length == size'),
  'torrent_napi.cpp must not require exact EOF alignment for isSmallTailProbe');

const proxyCore = readMain('ets/media/ReadOnlyRangeProxyCore.ts');
assert.ok(proxyCore.includes('inferVideoContentType'), 'ReadOnlyRangeProxyCore.ts must export inferVideoContentType');
assert.match(proxyCore, /const maxRetries: number = 5;/);
assert.ok(proxyCore.includes('BT_RETRY_BACKOFF_MS'), 'ReadOnlyRangeProxyCore.ts must apply retry backoff');
assert.match(proxyCore, /bypassCache && remaining <= TAIL_PROBE_MAX_BYTES/);

const btProxy = readMain('ets/media/LoopbackBtRangeProxy.ets');
assert.ok(btProxy.includes('inferVideoContentType(filePath)'),
  'LoopbackBtRangeProxy.ets must pass inferred contentType');
assert.ok(btProxy.includes("typeof err === 'string'"),
  'LoopbackBtRangeProxy.ets must handle string-thrown native errors');

assert.ok(manager.includes('proxy.start(nativeId, target.index, target.size, target.path)'),
  'BtDownloadManager.ets must pass target.path to proxy.start');
assert.match(manager, /getContiguousEndOffsetAsync\(nativeId, target\.index, resumeOffset\)[\s\S]{0,900}readFileRange\(nativeId, target\.index, resumeOffset, prebufferLen, 6000\)/);
assert.match(manager, /prioritizeAheadAsync\(nativeId, target\.index, startOffset\)[\s\S]{0,400}proxy\.start\(nativeId, target\.index, target\.size, target\.path\)/);
assert.ok(manager.includes('trackers: persistedTrackers'),
  'BtDownloadManager.ets must persist trackers when writing BtProgressEntry');

const mpvEngine = readMain('ets/player/MpvPlayerEngine.ets');
assert.ok(mpvEngine.includes('reconnect_on_http_error=%15%429,502,503,504'),
  'MpvPlayerEngine.ets must escape comma value in stream-lavf-o');
assert.ok(!mpvEngine.includes('reconnect_on_http_error=429,'),
  'MpvPlayerEngine.ets must not have unescaped comma in reconnect_on_http_error');

console.log('PASS: download stream play and unified action buttons contracts verified.');
