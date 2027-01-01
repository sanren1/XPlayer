import assert from 'node:assert/strict';
import { RateMeter } from '../entry/src/main/ets/media/CopyRate.ts';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { planBtSavePaths, splitBtRelativePath } from '../entry/src/main/ets/media/BtFileTreeModel.ts';

const read = path => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const managerSource = read('media/BtDownloadManager.ets');
const content = read('components/bt/BtDownloadContent.ets');
{
  const method = content.slice(content.indexOf('private observeRows('), content.indexOf('aboutToDisappear()', content.indexOf('private observeRows(')));
  const panel = runInNewContext(stripTypeScriptTypes(`new class { ${method} }`));
  const listeners = new Set();
  let progress = 0;
  panel.alive = true;
  panel.manager = { list: () => [progress], subscribe: fn => { listeners.add(fn); return () => listeners.delete(fn); } };
  panel.observeRows(true);
  panel.observeRows(true);
  assert.equal(listeners.size, 1);
  panel.observeRows(false);
  assert.equal(listeners.size, 0);
  progress = 75;
  panel.observeRows(true);
  assert.equal(panel.rows[0], 75);
  progress = 100;
  listeners.forEach(fn => fn());
  assert.equal(panel.rows[0], 100);
}
const detail = read('components/bt/BtTaskDetailDialog.ets');

const files = new Set(['/original/first.mkv', '/original/second.mkv']);
const partialFiles = [{ index: 3, path: 'part-one.mkv', size: 1, isVideo: true },
  { index: 7, path: 'part-two.mkv', size: 1, isVideo: true }];
const restoreRecords = [
  { taskId: 'failed', title: 'failed', state: 'error', targetDirUri: 'file://docs/original', targetFolderName: '原目录',
    magnet: 'magnet:example', fileIndices: [2], files: [{ index: 2, path: 'selected.mkv', size: 1, isVideo: true }] },
  { taskId: 'complete', title: 'complete', state: 'completed', targetDirUri: 'file://docs/original',
    files: [{ path: 'first.mkv', size: 1 }, { path: 'second.mkv', size: 2 }],
    targetFolderName: '原目录', targetPath: '/original', savedLocalPaths: [...files, '/original/gone.mkv'].map(path => 'file://docs' + path) },
  { taskId: 'cancel-keep', title: 'cancel', state: 'error', targetDirUri: 'file://docs/original',
    targetFolderName: '原目录', savedLocalPaths: ['file://docs/original/keep.mkv'] },
  { taskId: 'cancel-delete', title: 'cancel', state: 'error', targetDirUri: 'file://docs/original',
    targetFolderName: '原目录', savedFiles: [{ uri: 'file://docs/original/delete.mkv', folderUri: 'file://docs/original',
      relativePath: 'delete.mkv', torrentPath: 'delete.mkv', identity: '1:1:2:3' }] }
];
files.add('/original/keep.mkv');
files.add('/original/delete.mkv');
const starts = [];
const activated = [];
const published = [];
const selections = [];
const directories = new Set();
const symlinks = new Set();
const writes = new Map();
const timers = [];
const seasonFiles = [{ index: 1, path: 'Show/S1/01.mkv', size: 1, isVideo: true },
  { index: 2, path: 'Show/S2/01.mkv', size: 1, isVideo: true },
  { index: 3, path: 'Show/S2/01.ass', size: 1, isVideo: false }];
let receiveSeason = false;
let restoredText = JSON.stringify(restoreRecords);
let unlinkFailure = '';
let failsSecondCopy = true;
let id = 0;
const historyMoves = [];
const removedHistory = [];
let revisions = 0;
const replacements = new Set();
let replaceOnPublish = '';
function fileStat(path) {
  if (path === '/original/gone.mkv') throw Object.assign(new Error('missing'), { code: 13900002 });
  return { ino: replacements.has(path) ? 9n : 1n, size: 1, mtimeNs: 2n, ctimeNs: 3n, isFile: () => true };
}
const Manager = runInNewContext(stripTypeScriptTypes(managerSource.replace(/^import\s[^;]+;\s*$/gm, '')
  .replace(/^export /gm, '') + '\nBtDownloadManager'), {
  RateMeter,
  statfs: { getFreeSize: async path => path === '/full' ? 0 : 1024 },
  PlaybackHistoryStore: class {
    async relocate(from, to) { historyMoves.push([from, to]); return { status: 'saved' }; }
    async remove(uri) { removedHistory.push(uri); return { status: 'saved' }; }
  },
  AppStorage: { get: () => revisions, setOrCreate(key, value) {
    if (key === 'btDownloadCompletedRevision') revisions = value;
  } },
  util: { generateRandomUUID: () => `test-${++id}` },
  fileUri: {
    FileUri: class { constructor(uri) { this.path = uri.replace('file://docs', ''); } },
    getUriFromPath: path => 'file://docs' + path
  },
  fs: {
    OpenMode: { READ_ONLY: 0, CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
    access: async path => path === '/app/bt-downloads-state.json' || directories.has(path) || symlinks.has(path),
    readText: async () => restoredText,
    statSync: fileStat, lstatSync: fileStat,
    unlinkSync: path => { if (path === unlinkFailure) throw new Error('unlink failed'); files.delete(path); },
    lstat: async path => ({
      ...fileStat(path),
      size: 1, isFile: () => files.has(path) || /\.(mkv|ass)$/.test(path),
      isDirectory: () => directories.has(path) || path.startsWith('/cache/bt-download/'), isSymbolicLink: () => symlinks.has(path)
    }),
    mkdir: async path => { directories.add(path); },
    rmdir: async () => {}, read: async () => 1,
    write: async (fd, data) => { if (typeof fd === 'string') writes.set(fd, data); return 1; },
    open: async path => {
      if (failsSecondCopy && path.endsWith('/part-two.mkv')) throw new Error('copy failed');
      return { fd: path.endsWith('.tmp') ? path : 5 };
    },
    close: async () => {}, fsync: async () => {},
    rename: async (temp, path) => { if (path === '/app/bt-downloads-state.json') restoredText = writes.get(temp); },
    unlink: async path => { if (path === unlinkFailure) throw new Error('unlink failed'); files.delete(path); }
  },
  LocalFolderRepository: class {
    async writablePath(uri) { activated.push(uri); return uri.replace('file://docs', ''); }
  },
  CopyNotifier: class { async start() {} async keepAlive() {} async finish() {} update() {} updateSnapshot() {} },
  formatBtErrorMessage: error => error.message,
  setTimeout: callback => timers.push(callback),
  DEFAULT_TRACKER_LIST_URL: 'test',
  TrackerListService: { forCache: () => ({ getTrackers: async () => [] }) },
  isBtTransferActive: state => state === 'queued' || state === 'downloading' || state === 'copying',
  currentBtListenPort: () => 51413,
  planBtSavePaths, splitBtRelativePath,
  torrentNapi: {
    initSession() {}, addSource(source) { starts.push(source); return source.magnet; },
    getDownloadStatus: async id => id === 'magnet:seasons' && !receiveSeason ? { state: 'metadata' } :
      (id === 'magnet:partial' || id === 'magnet:seasons' ? { state: 'seeding', progress: 1, downloadRate: 0,
        numPeers: 1, downloadedBytes: 3, totalBytes: 3 } : { state: 'error' }),
    getMetadata: async id => ({ infoHash: 'a'.repeat(40),
      files: id === 'magnet:seasons' ? seasonFiles : partialFiles.slice().reverse() }),
    selectFiles: (_id, indices) => selections.push(Array.from(indices)),
    selectFilesAsync: async (_id, indices) => { selections.push(Array.from(indices)); return true; },
    addSourceAsync: async source => { starts.push(source); return source.magnet; },
    getStatusAsync: async () => undefined,
    getContiguousEndOffsetAsync: async () => 0,
    prioritizeAheadAsync: async () => true,
    allocatedFileSizeAsync: async () => 0,
    pauseTask() {}, resumeTask() {}, resumeTaskAsync: async () => {},
    removeTask() {}, removeTaskAsync: async () => {},
    createDownloadPart: () => 4, createDownloadPartAsync: async () => 4,
    finishDownloadPartAsync: async (_part, dest) => {
      if (files.has(dest)) return false;
      if (replaceOnPublish) replacements.add(replaceOnPublish);
      published.push(dest); files.add(dest); return true;
    },
    finishDownloadPart: (_part, dest) => {
      if (files.has(dest)) return false;
      if (replaceOnPublish) replacements.add(replaceOnPublish);
      published.push(dest); files.add(dest); return true;
    }
  }
});

const manager = Manager.get({ cacheDir: '/cache', filesDir: '/app' });
const settle = () => new Promise(setImmediate);
await settle();
const checks = [
  ['single-file and multi-file task visibility are independent across refreshed rows', () => {
    const methods = content.slice(content.indexOf('  private filesVisible('), content.indexOf('  private completedSummary('));
    const page = runInNewContext(stripTypeScriptTypes('class Page {' + methods + '} new Page()'));
    page.fileVisibility = new Map();
    const single = { taskId: 'single', savedLocalPaths: ['a'] };
    const multi = { taskId: 'multi', savedLocalPaths: ['b', 'c'] };
    assert.equal(page.filesVisible(single), true);
    assert.equal(page.filesVisible(multi), false);
    page.toggleFiles(single);
    page.toggleFiles(multi);
    assert.equal(page.filesVisible({ ...single }), false);
    assert.equal(page.filesVisible({ ...multi }), true);
  }],
  ['both BT entry points retain selection on picker failure or cancel and enqueue only the chosen directory', async () => {
    for (const [source, name] of [[content, 'enqueueManual'], [read('components/bt/BtBrowseContent.ets'), 'download']]) {
      const start = source.indexOf('  private async ' + name + '(');
      const method = source.slice(start, source.indexOf('\n  }', start) + 4);
      const queued = [];
      const page = runInNewContext(stripTypeScriptTypes('class Page {' + method + '} new Page()'), {
        BtDownloadManager: { get: () => ({ enqueue: async input => queued.push(input) }) }
      });
      let retries = 0;
      const metadata = { name: 'test', files: [{index: 3, path: 'episode.mkv'}, {index: 4, path: 'other.mkv'}] };
      const reset = () => { page.source = page.manualSource = undefined; };
      const retry = (...args) => { assert.equal(args.at(-1), false); retries++; };
      Object.assign(page, {
        context: () => ({}), alive: true, attemptId: 4, source: {}, manualSource: {}, indices: [3], manualIndices: [3],
        metadata, manualMetadata: metadata, locations: [], cancel: reset, cancelManual: reset,
        chooseManualTarget: retry, selectDownloadTarget: retry,
        getUIContext: () => ({getPromptAction: () => ({ showToast() {} })}),
        localFolders: { pickWritableFolder: async () => { throw Error('FOLDER_PERMISSION_FAILED'); } }
      });
      await page[name]();
      page.localFolders.pickWritableFolder = async () => undefined;
      await page[name]();
      assert.equal(retries, 2);
      assert.equal(queued.length, 0);
      page.localFolders.pickWritableFolder = async () => ({ uri: 'file://docs/custom', title: 'custom' });
      await page[name]();
      assert.equal(queued.length, 1);
      assert.equal(queued[0].targetDirUri, 'file://docs/custom');
      assert.deepEqual(queued[0].selectedFiles, [metadata.files[0]]);
    }
  }],
  ['取消和清除须经确认', () => {
    assert.match(content, /onTap: \(\): void => this\.confirmCancel\(task\.item\)/);
    assert.match(content, /onTap: \(\): void => this\.confirmClearCompleted\(\)/);
    assert.match(content, /SheetDialog\(\{[\s\S]*?onPrimary: \(\): void => \{[\s\S]*?this\.onConfirm\(this\.deleteLocal\)/);
  }],
  ['失败任务用原来源与目标重试', async () => {
    assert.match(content, /row\.state === 'error'[\s\S]*?a11yLabel: '重试下载'/);
    assert.equal(await manager.retry('complete'), false);
    assert.equal(await manager.retry('failed'), true);
    await settle();
    assert.equal(starts.at(-1).magnet, 'magnet:example');
    assert.equal(manager.detail('failed').path, '/original');
    assert.equal(manager.detail('failed').files[0].index, 2);
    assert.equal(manager.detail('failed').task.state, 'error');
    assert.equal(await manager.retry('failed'), true, '失败后可再次重试');
    await settle();
    assert.equal(starts.length, 2);
  }],
  ['移动只更新所选文件，失败时保留原文件记录', async () => {
    const original = 'file://docs/original/first.mkv';
    await assert.rejects(manager.removeCompletedFile('complete', original, true), /BT_FILE_UNVERIFIED/);
    await assert.rejects(manager.confirmLegacyFile('complete', 'file://docs/original/second.mkv'), /BT_FILE_CHANGED/);
    assert.equal(await manager.removeCompletedFile('complete', 'file://docs/original/gone.mkv', true), 'missing');
    assert.equal(removedHistory.at(-1), 'file://docs/original/gone.mkv');
    await manager.confirmLegacyFile('complete', original);
    assert.equal(manager.detail('complete').savedFiles[0].verified, true);
    assert.equal(await manager.moveCompletedFile('complete', original, 'file://docs/original'), original);
    assert.equal(published.length, 0);
    const full = await manager.moveFilesWithResult('complete', [original], 'file://docs/full');
    assert.equal(full.error, 'BT_NO_SPACE');
    assert.deepEqual([...full.remainingUris], [original]);
    const active = manager.activeCount();
    const cancel = manager.subscribe(() => {
      const move = manager.detail('complete').task.move;
      if (move?.bytes && !move.cancelling) manager.cancelMove('complete');
    });
    const operation = manager.moveFilesWithResult('complete', [original], 'file://docs/moved');
    assert.equal(manager.activeCount(), active + 1);
    const cancelled = await operation;
    cancel();
    assert.equal(cancelled.cancelled, true);
    assert.equal(cancelled.pending, 1);
    assert.equal(cancelled.failed.length, 0);
    assert.equal(manager.activeCount(), active);
    assert.equal(published.length, 0);
    replaceOnPublish = '/original/first.mkv';
    await assert.rejects(manager.moveCompletedFile('complete', original, 'file://docs/moved'), /BT_FILE_CHANGED/);
    assert.ok(files.has(replaceOnPublish));
    replacements.clear();
    replaceOnPublish = '';
    unlinkFailure = '/original/first.mkv';
    await assert.rejects(manager.moveCompletedFile('complete', original, 'file://docs/moved'));
    assert.ok(files.has('/original/first.mkv'));
    assert.ok(!files.has('/moved/first.mkv'));
    assert.equal(manager.detail('complete').task.savedLocalPaths[0], original);
    unlinkFailure = '';
    assert.equal(manager.detail('complete').task.move, undefined);
    const samples = [];
    const stop = manager.subscribe(() => {
      const move = manager.detail('complete').task.move;
      if (move) samples.push([move.name, move.index, move.count, move.bytes, move.total]);
    });
    const moving = manager.moveCompletedFile('complete', original, 'file://docs/moved');
    assert.equal(manager.clearCompleted(), false);
    assert.equal(manager.clearCompleted('complete'), false);
    await assert.rejects(manager.removeCompletedFile('complete', original, true));
    const newUri = await moving;
    stop();
    assert.deepEqual(samples[0], ['', 0, 1, 0, 0]);
    assert.deepEqual(samples[1], ['first.mkv', 1, 1, 0, 1]);
    assert.deepEqual(samples.at(-1), ['first.mkv', 1, 1, 1, 1]);
    assert.equal(manager.detail('complete').task.move, undefined);
    assert.equal(newUri, 'file://docs/moved/first.mkv');
    const snapshot = manager.detail('complete');
    assert.equal(snapshot.path, '');
    assert.equal(snapshot.task.targetFolderName, '原目录');
    assert.deepEqual(Array.from(snapshot.task.savedLocalPaths), [newUri, 'file://docs/original/second.mkv']);
    replacements.add('/moved/first.mkv');
    await assert.rejects(manager.removeCompletedFile('complete', newUri, true), /BT_FILE_CHANGED/);
    assert.ok(files.has('/moved/first.mkv'));
    replacements.clear();
    const before = revisions;
    assert.equal(await manager.removeCompletedFile('complete', newUri, true), 'deleted');
    assert.equal(removedHistory.at(-1), newUri);
    assert.equal(revisions, before + 1);
    assert.equal(activated.at(-1), 'file://docs/moved');
    assert.ok(files.has('/original/second.mkv'));
  }],
  ['重试部分保存的任务时保留已保存文件', async () => {
    const taskId = await manager.enqueue({ magnet: 'magnet:partial', title: 'partial', fileIndices: [3, 7],
      selectedFiles: partialFiles, targetDirUri: 'file://docs/original', targetFolderName: '原目录' });
    await settle();
    assert.equal(manager.detail(taskId).task.state, 'error');
    assert.deepEqual(Array.from(manager.detail(taskId).task.savedLocalPaths), ['file://docs/original/partial/part-one.mkv']);
    assert.equal(manager.detail(taskId).savedBytes, 1);
    assert.equal(await manager.changeTargetDirectory(taskId, 'file://docs/retry', '重试目录'), true);
    assert.equal(manager.detail(taskId).path, '/retry');
    failsSecondCopy = false;
    assert.equal(await manager.retry(taskId), true);
    await settle();
    assert.equal(manager.detail(taskId).task.state, 'completed');
    assert.deepEqual(selections, [[3, 7], [3, 7]]);
    assert.deepEqual(published.filter(path => path.includes('/part-')),
      ['/original/partial/part-one.mkv', '/retry/partial/part-two.mkv']);
    assert.equal(manager.clearCompleted(taskId), true);
    assert.equal(manager.detail(taskId), undefined);
    assert.ok(files.has('/original/partial/part-one.mkv'));
    assert.ok(files.has('/retry/partial/part-two.mkv'));
    assert.ok(manager.detail('complete'));
  }],
  ['下载中更改目录并保存层级，跨季同名和已有文件互不覆盖', async () => {
    const taskId = await manager.enqueue({ magnet: 'magnet:seasons', title: 'Show', fileIndices: [1, 2, 3],
      selectedFiles: seasonFiles, targetDirUri: 'file://docs/original', targetFolderName: '原目录' });
    await settle();
    assert.equal(manager.detail(taskId).task.state, 'downloading');
    assert.equal(await manager.changeTargetDirectory(taskId, 'file://docs/new', '新目录'), true);
    manager.pause(taskId);
    assert.equal(await manager.changeTargetDirectory(taskId, 'file://docs/paused', '暂停目录'), true);
    assert.equal(JSON.parse(restoredText).find(job => job.taskId === taskId).targetDirUri, 'file://docs/paused');
    files.add('/paused/Show/S1/01.mkv');
    receiveSeason = true;
    manager.resume(taskId);
    for (const callback of timers.splice(0)) callback();
    await settle();
    const snapshot = manager.detail(taskId);
    assert.equal(snapshot.task.state, 'completed');
    assert.equal(snapshot.path, '/paused/Show');
    assert.equal(snapshot.savedBytes, 3);
    assert.deepEqual(Array.from(snapshot.savedFiles, item => item.path),
      ['/paused/Show/S1/01 (1).mkv', '/paused/Show/S2/01.mkv', '/paused/Show/S2/01.ass']);
    assert.ok(files.has('/paused/Show/S1/01.mkv'), '已有同名文件仍在');
    symlinks.add('/unsafe/Show');
    await assert.rejects(manager.moveCompletedFiles(taskId, snapshot.task.savedLocalPaths, 'file://docs/unsafe'), /BT_INVALID_FILE/);
    unlinkFailure = '/paused/Show/S2/01.mkv';
    const partial = await manager.moveFilesWithResult(taskId, snapshot.task.savedLocalPaths, 'file://docs/batch');
    assert.deepEqual([partial.moved, partial.failed.length, partial.pending], [1, 1, 1]);
    assert.deepEqual([...partial.remainingUris], [...snapshot.task.savedLocalPaths].slice(1));
    assert.deepEqual(Array.from(manager.detail(taskId).savedFiles, item => item.path),
      ['/batch/Show/S1/01.mkv', '/paused/Show/S2/01.mkv', '/paused/Show/S2/01.ass']);
    assert.deepEqual(historyMoves.at(-1), ['file://docs/paused/Show/S1/01 (1).mkv', 'file://docs/batch/Show/S1/01.mkv']);
    assert.ok(files.has(unlinkFailure), '失败文件的原件仍在');
    unlinkFailure = '';
    const progress = [];
    const unsubscribe = manager.subscribe(() => {
      const move = manager.detail(taskId).task.move;
      if (move) progress.push([move.index, move.count, move.bytes, move.total]);
    });
    const retry = await manager.moveFilesWithResult(taskId, manager.detail(taskId).task.savedLocalPaths, 'file://docs/batch');
    assert.deepEqual([retry.skipped, retry.moved, retry.remainingUris.length], [1, 2, 0]);
    unsubscribe();
    assert.deepEqual(progress[0], [0, 3, 0, 0]);
    assert.deepEqual(progress[1], [1, 2, 0, 2]);
    assert.deepEqual(progress.at(-1), [2, 2, 2, 2]);
    await manager.moveCompletedFiles(taskId, manager.detail(taskId).task.savedLocalPaths, 'file://docs/batch/Show');
    assert.equal(manager.detail(taskId).path, '/batch/Show');
    Manager.instance = undefined;
    const restarted = Manager.get({ cacheDir: '/cache', filesDir: '/app' });
    await settle();
    assert.deepEqual(Array.from(restarted.detail(taskId).savedFiles, item => item.path),
      ['/batch/Show/S1/01.mkv', '/batch/Show/S2/01.mkv', '/batch/Show/S2/01.ass']);
    const method = content.slice(content.indexOf('  private async deleteTaskFiles('), content.indexOf('  private async retryDownload('));
    const page = runInNewContext(stripTypeScriptTypes('class Page {' + method + '} new Page()'), { formatBtErrorMessage: String });
    page.manager = restarted;
    unlinkFailure = '/batch/Show/S2/01.mkv';
    await page.deleteTaskFiles(restarted.detail(taskId).task);
    assert.deepEqual(Array.from(restarted.detail(taskId).savedFiles, item => item.path),
      ['/batch/Show/S2/01.mkv']);
    assert.ok(!files.has('/batch/Show/S2/01.ass'), '部分失败后继续处理其余文件');
    assert.ok(!files.has('/batch/Show/S1/01.mkv') && files.has(unlinkFailure));
    unlinkFailure = '';
    await page.deleteTaskFiles(restarted.detail(taskId).task);
    assert.equal(restarted.detail(taskId), undefined);
    assert.ok(!files.has('/batch/Show/S2/01.ass') && files.has('/original/second.mkv'));
  }],
  ['取消默认保留已保存文件，明确要求时只删除任务文件', async () => {
    await manager.cancel('cancel-keep');
    await manager.cancel('cancel-delete', true);
    assert.ok(files.has('/original/keep.mkv'));
    assert.ok(!files.has('/original/delete.mkv'));
    assert.ok(files.has('/original/second.mkv'));
    assert.equal(manager.detail('cancel-keep'), undefined);
    assert.equal(manager.detail('cancel-delete'), undefined);
  }],
  ['多文件按种子原始索引显示进度，缺失时不套用任务进度', () => {
    const method = detail.slice(detail.indexOf('  private fileProgress('), detail.indexOf('  aboutToDisappear('));
    const dialog = runInNewContext(stripTypeScriptTypes('class Dialog {' + method + '} new Dialog()'));
    dialog.snapshot = { task: { state: 'downloading', progress: 0.8 }, fileBytes: [10, 0, 0, 3] };
    assert.equal(dialog.fileProgress({ index: 3, size: 10 }), '30%');
    assert.equal(dialog.fileProgress({ index: 7, size: 10 }), '暂无进度');
    dialog.snapshot.task.state = 'copying';
    assert.equal(dialog.fileProgress({ index: 7, size: 10 }), '100%');
    dialog.snapshot.task.state = 'completed';
    dialog.snapshot.savedFiles = [{ fileIndex: 3 }];
    assert.equal(dialog.fileProgress({ index: 3, size: 10 }), '已保存');
    assert.equal(dialog.fileProgress({ index: 7, size: 10 }), '已移除');
  }],
  ['移动状态及更多入口', () => {
    assert.match(content, /LoadingProgress\(\)/);
    const row = content.slice(content.indexOf('private completedFileRow'));
    assert.match(row, /sys\.symbol\.more_fill/);
    assert.doesNotMatch(row, /list_bullet_square_fill/);
  }],
  ['完整值仅点击复制，进度区分状态', () => {
    assert.match(detail, /onTap: \(\): void => \{ void this\.copyValue\(this\.snapshot\?\.infoHash/);
    assert.match(detail, /onTap: \(\): void => \{ void this\.copyValue\(this\.snapshot\?\.path/);
    assert.match(detail, /createData\(pasteboard\.MIMETYPE_TEXT_PLAIN, value\)/);
    assert.match(detail, /property\.shareOption = pasteboard\.ShareOption\.LOCALDEVICE/);
    assert.match(detail, /state === 'error' \? Tokens\.danger[\s\S]*state === 'paused' \? Tokens\.textSecondary : Tokens\.accent/);
  }]
];

let failures = 0;
for (const [label, run] of checks) {
  try {
    await run();
    console.log(`PASS: ${label}`);
  } catch (error) {
    failures += 1;
    console.error(`FAIL: ${label} (${error.message.split('\n')[0]})`);
  }
}
if (failures > 0) process.exitCode = 1;
