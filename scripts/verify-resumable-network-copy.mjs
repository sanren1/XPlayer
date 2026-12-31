import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  RESUMABLE_COPY_CHUNK_BYTES,
  computeChunkCount,
  computeFileCompletedBytes,
  computeJobCompletedBytes,
  decodeResumableCopyQueue,
  decodeResumableCopyQueueWithStatus,
  deterministicCopyPartName,
  encodeResumableCopyQueue,
  isSafeRelativeCopyPath,
  markFileChunkCompleted
} from '../entry/src/main/ets/media/ResumableCopyModel.ts';
import { copyProgressText } from '../entry/src/main/ets/media/TransferCenterModel.ts';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

// 1. Deterministic .part naming
const partA = deterministicCopyPartName('A1B2-C3D4-E5F6-7890', 0);
const partB = deterministicCopyPartName('A1B2-C3D4-E5F6-7890', 0);
const partC = deterministicCopyPartName('A1B2-C3D4-E5F6-7890', 12);
assert.equal(partA, '.xp-a1b2c3d4-0.part');
assert.equal(partA, partB);
assert.equal(partC, '.xp-a1b2c3d4-12.part');
assert.equal(deterministicCopyPartName('---!!!', -3), '.xp-00000000-0.part');

// 2. Chunk math & bitmap accumulation
const MB = 1024 * 1024;
assert.equal(RESUMABLE_COPY_CHUNK_BYTES, 2 * MB);
assert.equal(computeChunkCount(0), 0);
assert.equal(computeChunkCount(-10), 0);
assert.equal(computeChunkCount(RESUMABLE_COPY_CHUNK_BYTES), 1);
assert.equal(computeChunkCount(5 * MB), 3);

let file = {
  remotePath: '/movies/sample.mkv',
  name: 'sample.mkv',
  relativeTargetPath: 'Show/Season 1/sample.mkv',
  partFileName: partA,
  expectedSize: 5 * MB,
  completed: false,
  completedChunks: [],
  sequentialBytes: 0
};
assert.equal(computeFileCompletedBytes(file), 0);
file = markFileChunkCompleted(file, 2); // last 1MB chunk
file = markFileChunkCompleted(file, 0); // first 2MB chunk
file = markFileChunkCompleted(file, 0); // duplicate ignored
file = markFileChunkCompleted(file, 3); // out of range ignored
file = markFileChunkCompleted(file, -1); // negative ignored
assert.deepEqual(file.completedChunks, [0, 2]);
assert.equal(computeFileCompletedBytes(file), 3 * MB);

// Completed flag returns expectedSize
assert.equal(computeFileCompletedBytes({ ...file, completed: true }), 5 * MB);

// Sequential fallback and clamping
assert.equal(computeFileCompletedBytes({ ...file, completedChunks: [], sequentialBytes: 2 * MB }), 2 * MB);
assert.equal(computeFileCompletedBytes({ ...file, completedChunks: [], sequentialBytes: 99 * MB }), 5 * MB);

// Relative path guard
assert.equal(isSafeRelativeCopyPath('Show/Season 1/ep01.mkv'), true);
assert.equal(isSafeRelativeCopyPath('../escape.mkv'), false);
assert.equal(isSafeRelativeCopyPath('/abs/file.mkv'), false);
assert.equal(isSafeRelativeCopyPath('a//b.mkv'), false);
assert.equal(isSafeRelativeCopyPath('a\\b.mkv'), false);

// 3. Serialization, cold-start recovery & secret stripping
const records = [
  {
    taskId: 'job-copying-1',
    kind: 'webdav',
    serverId: 'srv-1',
    title: 'Sample Show',
    targetDirUri: 'file://docs/storage/Download',
    targetFolderName: 'Download',
    ownerKey: 'net:/:g1',
    state: 'copying',
    bytes: 3 * MB,
    total: 5 * MB,
    updatedAtMs: 1000,
    planned: true,
    directories: ['Show', 'Show/Season 1'],
    files: [file],
    // Extra fields that must never be serialized
    password: 'secret-password',
    token: 'secret-token',
    host: '192.168.1.99',
    url: 'https://secret.example/video.mkv',
    accessToken: 'secret-access-token'
  },
  {
    taskId: 'job-queued-2',
    kind: 'smb',
    serverId: 'srv-2',
    title: 'Queued Movie',
    targetDirUri: 'file://docs/storage/Movies',
    targetFolderName: 'Movies',
    state: 'queued',
    bytes: 0,
    total: 10 * MB,
    updatedAtMs: 2000,
    planned: true,
    files: [{
      remotePath: '/share/movie.mp4',
      name: 'movie.mp4',
      relativeTargetPath: 'movie.mp4',
      partFileName: deterministicCopyPartName('job-queued-2', 0),
      expectedSize: 10 * MB,
      completed: false,
      completedChunks: [],
      sequentialBytes: 3 * MB
    }]
  },
  {
    taskId: 'job-done-3',
    kind: 'jellyfin',
    serverId: 'srv-3',
    title: 'Done Movie',
    targetDirUri: 'file://docs/storage/Movies',
    targetFolderName: 'Movies',
    state: 'completed',
    bytes: 100,
    total: 100,
    updatedAtMs: 3000,
    planned: true,
    files: []
  }
];

const encoded = encodeResumableCopyQueue(records);
for (const secret of ['secret-password', 'secret-token', '192.168.1.99', 'secret.example', 'secret-access-token']) {
  assert.ok(!encoded.includes(secret), `encoded state must not leak ${secret}`);
}
assert.ok(!encoded.includes('job-done-3'), 'completed jobs must not be persisted');

const decoded = decodeResumableCopyQueue(encoded);
assert.equal(decoded.length, 2);
assert.equal(decoded[0].state, 'paused', 'copying job must recover as paused on cold start');
assert.deepEqual(decoded[0].files[0].completedChunks, [0, 2]);
assert.equal(decoded[0].bytes, 3 * MB);
assert.equal(decoded[1].state, 'paused', 'queued job must recover as paused on cold start');
assert.equal(decoded[1].bytes, 3 * MB);
assert.equal(computeJobCompletedBytes(decoded[0].files), 3 * MB);

// Malformed & traversal entries rejected
assert.deepEqual(decodeResumableCopyQueue('not-json'), []);
const badJson = JSON.stringify({
  version: 1,
  jobs: [
    { ...records[0], taskId: 'bad-proto', kind: 'sftp' },
    {
      ...records[0],
      taskId: 'bad-rel',
      files: [{ ...file, relativeTargetPath: '../etc/passwd' }]
    },
    {
      ...records[0],
      taskId: 'bad-part',
      files: [{ ...file, partFileName: 'random.tmp' }]
    }
  ]
});
assert.deepEqual(decodeResumableCopyQueue(badJson), []);

// 4. TransferCenterModel paused text
assert.equal(
  copyProgressText({ active: true, name: 'ep.mkv', index: 1, count: 2, bytes: 10, total: 100, rateText: '', cancelling: false, paused: true }),
  '已暂停'
);

// 5. Static contracts across engine, queue & UI
const httpParallel = read('media/HttpParallelDownload.ets');
assert.match(httpParallel, /readonly completedChunks\?: ReadonlySet<number>;/);
assert.match(httpParallel, /readonly onChunkCompleted\?: \(chunkIndex: number, chunkBytes: number\) => void;/);
assert.match(httpParallel, /readonly onRangeFallbackReset\?: \(\) => void;/);
assert.match(httpParallel, /completedSet\.has\(i\)/);
assert.match(httpParallel, /onChunkCompleted\(chunkIndex, res\.bytesWritten\)/);

const smb = read('media/SmbNetworkSource.ets');
assert.match(smb, /options\?\.resumeOffset !== undefined && options\.resumeOffset > 0[\s\S]*?return undefined;/);

const webdav = read('media/WebDavNetworkSource.ts');
assert.match(webdav, /options\?\.completedChunks, options\?\.onChunkCompleted, options\?\.onRangeFallbackReset/);

const webdavTransport = read('media/SystemWebDavHttpTransport.ets');
assert.match(webdavTransport, /completedChunks,\s*onChunkCompleted,\s*onRangeFallbackReset/);

const msClient = read('media/MediaServerClient.ets');
assert.match(msClient, /completedChunks: completedChunks,\s*onChunkCompleted: onChunkCompleted,\s*onRangeFallbackReset: onRangeFallbackReset/);

const copyMgr = read('media/NetworkCopyManager.ets');
assert.match(copyMgr, /NETWORK_COPY_PAUSED/);
assert.match(copyMgr, /static pauseActive\(\): void/);
assert.match(copyMgr, /isPaused\(\): boolean/);
assert.match(copyMgr, /isStopped\(\): boolean/);
assert.match(copyMgr, /async copyFileResumable\(/);
assert.match(copyMgr, /async copyStreamResumable\(/);
// Cancel unlinks .part, pause does not
const resumableSlice = copyMgr.slice(copyMgr.indexOf('async copyFileResumable('), copyMgr.indexOf('async copyStreamResumable('));
assert.match(resumableSlice, /if \(stopped\.message === 'NETWORK_COPY_CANCELLED'\)\s*\{\s*await fs\.unlink\(params\.partPath\)/);
assert.match(resumableSlice, /fs\.write\(output\.fd, slice, \{ offset: writeOffset \+ written \}\)/);
assert.match(copyMgr, /effectiveCompletedChunks\.size > 0 && existingSize === 0/);

const queue = read('media/NetworkCopyQueue.ets');
assert.match(queue, /network-copy-state\.json/);
assert.match(queue, /fs\.rename\(tmpPath, this\.statePath\)/);
assert.match(queue, /this\.writeTail/);
assert.match(queue, /this\.vault\.load\(server\.id\)/);
assert.match(queue, /NetworkCopyManager\.runTracked\(/);
const encodeSlice = read('media/ResumableCopyModel.ts');
const encodeBody = encodeSlice.slice(encodeSlice.indexOf('export function encodeResumableCopyQueue('), encodeSlice.indexOf('function decodeFileItem('));
assert.doesNotMatch(encodeBody, /\b(password|token|accessToken|host|url)\s*:/i);

const home = read('pages/HomePage.ets');
assert.match(home, /NetworkCopyQueue\.get\(this\.context\)\.ensureLoaded\(\)/);

const copyStatus = read('components/home/CopyTransferStatus.ets');
assert.match(copyStatus, /pause_fill[\s\S]*?NetworkCopyManager\.pauseActive\(\)/);
assert.doesNotMatch(copyStatus, /\.border\(/);

const downloads = read('components/bt/BtDownloadContent.ets');
assert.match(downloads, /@StorageProp\('networkCopyQueue'\)/);
assert.match(downloads, /arrow_clockwise/);
assert.doesNotMatch(downloads, /arrow_clockwise_circle_fill/);
assert.match(downloads, /NetworkCopyQueue\.get\(this\.context\(\)\)\.pause\(view\.taskId\)/);
assert.match(downloads, /NetworkCopyQueue\.get\(this\.context\(\)\)\.resume\(view\.taskId\)/);
assert.match(downloads, /NetworkCopyQueue\.get\(this\.context\(\)\)\.retry\(view\.taskId\)/);
assert.match(downloads, /NetworkCopyQueue\.get\(this\.context\(\)\)\.cancel\(item\.taskId\)/);
assert.match(downloads, /this\.rows\.length === 0 && !this\.copyTransfer\.active && this\.copyQueue\.length === 0/);
assert.doesNotMatch(downloads, /\.border\(/);

// 6. Real-time copy card refresh & anti-accidental-deletion regressions
assert.match(copyMgr, /private static transferListener: \(\(\) => void\) \| undefined;/);
assert.match(copyMgr, /static setTransferListener\(listener\?: \(\) => void\): void/);
assert.match(copyMgr, /AppStorage\.setOrCreate\('networkCopyTransfer', transfer\);[\s\S]*?transferListener\(\)/);
const mapStopSlice = copyMgr.slice(copyMgr.indexOf('private mapStopError('), copyMgr.indexOf('async copyFileResumable('));
assert.match(mapStopSlice, /if \(this\.cancelled\)/);
assert.doesNotMatch(mapStopSlice, /NETWORK_CANCELLED/);

assert.match(httpParallel, /let hasLocation: boolean = false;/);
assert.match(httpParallel, /lower === 'location'/);
assert.match(httpParallel, /if \(hasLocation\)\s*\{\s*return;\s*\}/);
assert.match(httpParallel, /isFull200Candidate && !hasContentRange/);

assert.match(queue, /NetworkCopyManager\.setTransferListener\(\(\): void => \{[\s\S]*?this\.publishViews\(\);/);
assert.match(queue, /doneRec\.planned === true &&[\s\S]*?doneRec\.files\.length > 0 &&[\s\S]*?doneRec\.files\.every/);
assert.match(queue, /btDownloadCompletedRevision/);
assert.match(queue, /if \(this\.cancelledIds\.has\(taskId\) \|\| this\.cancellingIds\.has\(taskId\)\)/);
assert.doesNotMatch(queue, /if \(this\.cancelledIds\.has\(taskId\) \|\| message === 'NETWORK_COPY_CANCELLED'\)/);
assert.match(queue, /else if \(message === 'NETWORK_COPY_CANCELLED'\)/);
assert.match(queue, /pause\(taskId: string\): void \{[\s\S]*?this\.pauseAsync\(taskId\)/);
assert.match(queue, /resume\(taskId: string\): void \{[\s\S]*?this\.resumeAsync\(taskId\)/);

const activeCopyCardStart = downloads.indexOf('struct ActiveCopyQueueTaskCard');
const activeCopyCardSlice = downloads.slice(activeCopyCardStart, downloads.indexOf('struct CopyQueueTaskCardBody', activeCopyCardStart));
assert.match(activeCopyCardSlice, /@StorageProp\('networkCopyTransfer'\)/);
assert.match(activeCopyCardSlice, /private mergedView\(\): ResumableCopyTaskView/);
assert.match(activeCopyCardSlice, /CopyQueueTaskCardBody\(\{\s*view: this\.mergedView\(\)/);
assert.equal((activeCopyCardSlice.match(/this\.mergedView\(/g) ?? []).length, 1);

const copyCardBodyStart = downloads.indexOf('struct CopyQueueTaskCardBody');
const copyCardBodySlice = downloads.slice(copyCardBodyStart);
assert.match(downloads, /服务器复制/);
assert.doesNotMatch(downloads, /局域网复制/);
assert.match(copyCardBodySlice, /this\.view\.title/);
assert.match(copyCardBodySlice, /formatCopyQueueStatusText\(this\.view\)/);
assert.match(copyCardBodySlice, /this\.view\.state === 'paused'/);
assert.match(copyCardBodySlice, /this\.view\.progress \* 100/);

// 7. Task 1 fixes: 2MB chunks, SMB sequentialOnly, anti-fake-complete guard & pause/resume race fix
assert.match(httpParallel, /const RANGE_CHUNK_BYTES:\s*number\s*=\s*2 \* 1024 \* 1024;/);
const netSourceContract = read('media/ReadOnlyNetworkSource.ts');
assert.match(netSourceContract, /readonly sequentialOnly\?:\s*boolean;/);
assert.match(smb, /options\?\.sequentialOnly !== true && primaryFile\.size >= SMB_PARALLEL_MIN_BYTES/);
assert.match(smb, /options\?\.sequentialOnly !== true && connectionIds\.length > 1/);
assert.match(resumableSlice, /sequentialOnly:\s*!params\.supportsChunkResume \? true : undefined/);
assert.match(resumableSlice, /let startOffset:\s*number\s*=\s*Math\.min\(existingSize,\s*Math\.max\(0,\s*Math\.floor\(params\.initialFileBytes\)\)\)/);
assert.match(resumableSlice, /await fs\.truncate\(output\.fd,\s*startOffset\)/);
assert.match(resumableSlice, /fs\.stat\(params\.partPath\)/);
assert.match(resumableSlice, /Math\.min\(statSize,\s*fileWrittenBytes\)/);
assert.match(resumableSlice, /if \(file\.size > 0 && writeOffset !== file\.size\)/);
const streamSlice = copyMgr.slice(copyMgr.indexOf('async copyStreamResumable('), copyMgr.indexOf('async run('));
assert.match(streamSlice, /params\.expectedSize !== undefined && params\.expectedSize > 0 && streamed !== params\.expectedSize/);
assert.match(queue, /const confirmedBytes:\s*number\s*=\s*this\.records\[idx\]\.planned && this\.records\[idx\]\.files\.length > 0/);
assert.match(queue, /if \(rec\.state === 'queued'\) \{[\s\S]*?return copyRecordWith\(rec, \{ bytes: nextBytes, clearError: true/);

// 8. P0 + P1 hardening regressions
// 8a. etag / modifiedTimeMs whitelist & decodeResumableCopyQueueWithStatus
const fileWithMeta = {
  ...file,
  etag: '"abc-123"',
  modifiedTimeMs: 1700000000123.9
};
const metaEncoded = encodeResumableCopyQueue([{ ...records[0], files: [fileWithMeta] }]);
const metaDecoded = decodeResumableCopyQueueWithStatus(metaEncoded);
assert.equal(metaDecoded.ok, true);
assert.equal(metaDecoded.records[0].files[0].etag, '"abc-123"');
assert.equal(metaDecoded.records[0].files[0].modifiedTimeMs, 1700000000123);

const badMetaDecoded = decodeResumableCopyQueueWithStatus(encodeResumableCopyQueue([{
  ...records[0],
  files: [{ ...file, etag: 'bad\netag', modifiedTimeMs: -5 }]
}]));
assert.equal(badMetaDecoded.ok, true);
assert.equal(badMetaDecoded.records[0].files[0].etag, undefined);
assert.equal(badMetaDecoded.records[0].files[0].modifiedTimeMs, undefined);

const overlongEtagDecoded = decodeResumableCopyQueueWithStatus(encodeResumableCopyQueue([{
  ...records[0],
  files: [{ ...file, etag: 'x'.repeat(300), modifiedTimeMs: Number.NaN }]
}]));
assert.equal(overlongEtagDecoded.ok, true);
assert.equal(overlongEtagDecoded.records[0].files[0].etag, undefined);
assert.equal(overlongEtagDecoded.records[0].files[0].modifiedTimeMs, undefined);

assert.deepEqual(decodeResumableCopyQueueWithStatus('   '), { ok: true, records: [] });
assert.deepEqual(decodeResumableCopyQueueWithStatus('{broken'), { ok: false, records: [] });
assert.deepEqual(decodeResumableCopyQueueWithStatus('[]'), { ok: false, records: [] });
assert.deepEqual(decodeResumableCopyQueueWithStatus('{"version":1}'), { ok: false, records: [] });

// 8b. HttpParallelDownload Range 200 guard & non-swallowed truncate before first byte
assert.match(httpParallel, /function parseContentRangeHeader\(/);
assert.match(httpParallel, /if \(!isResumeProbe\)\s*\{\s*abortAll\(params\.onStatusError\(200\), false\);/);
assert.match(httpParallel, /await fs\.truncate\(params\.fd, 0\);\s*writtenTotal = 0;\s*if \(params\.onRangeFallbackReset !== undefined\)/);
assert.doesNotMatch(httpParallel, /await fs\.truncate\(params\.fd, 0\)\.catch\(/);

// 8c. NetworkCopyManager no-overwrite + milestone flush + SMB pause/cancel separation
assert.match(resumableSlice, /if \(await fs\.access\(params\.targetPath\)\)\s*\{\s*throw new Error\('NETWORK_COPY_TARGET_EXISTS'\);/);
assert.match(copyMgr, /SEQUENTIAL_FLUSH_INTERVAL_BYTES/);
assert.match(resumableSlice, /params\.onSequentialProgress\?\.\(fileWrittenBytes,\s*shouldFlush\)/);
assert.match(resumableSlice, /params\.onSequentialProgress\?\.\(writeOffset,\s*shouldFlush\)/);
assert.match(resumableSlice, /params\.onSequentialProgress\?\.\(Math\.min\(statSize,\s*fileWrittenBytes\),\s*true\)/);
assert.match(queue, /onSequentialProgress:\s*\(writtenBytes:\s*number,\s*flush\?:\s*boolean\):\s*void\s*=>[\s\S]*?,\s*flush === true\);/);
assert.match(smb, /function isPausedOnly\(/);
assert.match(smb, /NETWORK_COPY_PAUSED/);

// 8d. NetworkCopyQueue filesDir migration, fsync, corrupt backup, safe decode, runVersion & cancel await
assert.match(queue, /context\.filesDir/);
assert.match(queue, /legacyStatePath = `\$\{context\.cacheDir\}/);
assert.match(queue, /decodeResumableCopyQueueWithStatus/);
assert.match(queue, /\.corrupt/);
assert.match(queue, /await fs\.fsync\(file\.fd\)/);
assert.match(queue, /function safeDecodeComponent\(/);
assert.match(queue, /private runVersion:\s*number\s*=\s*0;/);
assert.match(queue, /await waitForRun\.catch\(/);
assert.match(queue, /sizeChanged \|\| mtimeChanged \|\| etagChanged/);
assert.match(queue, /replaceRecordFile\(rec, fileIndex, resetFile, Date\.now\(\), true\)/);
assert.match(queue, /resolveUniqueName\(destination, file\.relativeTargetPath, false, reserved\)/);

// 8e. LocalFolderRepository persisted flag
const localFolders = read('media/LocalFolderRepository.ets');
assert.match(localFolders, /readonly persisted\?:\s*boolean;/);
assert.match(localFolders, /return \{ uri, title: displayNameFromUri\(uri\), path, persisted \};/);

// 8f. BtDownloadContent confirm cancel, cancelling disable & direct fallback without pause button
assert.match(downloads, /private confirmCancelCopy\(item: ResumableCopyTaskView\): void/);
assert.match(downloads, /onCancel:\s*\(view:\s*ResumableCopyTaskView\):\s*void\s*=>\s*this\.confirmCancelCopy\(view\)/);
assert.match(copyCardBodySlice, /this\.onCancel\(this\.view\)/);
assert.equal((copyCardBodySlice.match(/isEnabled: this\.view\.cancelling !== true/g) ?? []).length, 4);
assert.match(queue, /markRangeFallbackReset/);
assert.match(queue, /fallbackResetTaskId/);
assert.match(queue, /fallbackStaleBytes/);
assert.match(downloads, /CopyTransferStatus\(\{ cardStyle: true \}\)/);
assert.equal((copyStatus.match(/this\.transfer\.paused !== true && this\.transfer\.taskId !== undefined && this\.transfer\.taskId\.length > 0/g) ?? []).length, 2);

// 8g. PosterDetailPage ownerKey includes serverId
const posterDetail = read('pages/PosterDetailPage.ets');
assert.match(posterDetail, /net:\$\{p\.browser\?\.activeServer\(\)\?\.id \?\? ''\}:\$\{p\.serverPrefix \?\? ''\}:\$\{p\.group\.id\}/);

// 8h. torrent_napi.cpp atomics & protected head/tail pieces
const torrentCpp = readFileSync(new URL('../entry/src/main/cpp/torrent_napi.cpp', import.meta.url), 'utf8');
assert.match(torrentCpp, /std::atomic<int> uploadLimitBytes_/);
assert.match(torrentCpp, /std::atomic<int> downloadLimitBytes_/);
assert.match(torrentCpp, /std::atomic<bool> enableDht_/);
assert.match(torrentCpp, /std::atomic<bool> enableLsd_/);
assert.match(torrentCpp, /protectedHeadTailPieces/);
assert.match(torrentCpp, /protectedHeadTailDeadlines/);
assert.match(torrentCpp, /task\.protectedHeadTailPieces\.find\(p\) == task\.protectedHeadTailPieces\.end\(\)/);
assert.match(torrentCpp, /MAX_HEAD_TAIL_PIECES = 2048/);
assert.match(torrentCpp, /dhtSaveThread_/);
assert.doesNotMatch(torrentCpp, /lastActivity/);

console.log('verify-resumable-network-copy OK');
