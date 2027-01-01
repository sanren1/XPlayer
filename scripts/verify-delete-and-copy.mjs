import { readFileSync } from 'node:fs';
import { networkDeletePlan } from '../entry/src/main/ets/media/ReadOnlyNetworkSource.ts';
import assert from 'node:assert/strict';
import { localDeletePath } from '../entry/src/main/ets/media/LocalDeleteModel.ts';

assert.equal(localDeletePath('/storage/Users/a', 'folder/video.mp4'), '/storage/Users/a/folder/video.mp4');
for (const path of ['', '/', '../escape', 'folder/../../escape', 'folder//video.mp4', './video.mp4'])
  assert.equal(localDeletePath('/storage/Users/a', path), undefined);
assert.equal(localDeletePath('/storage/Users/a', ''), undefined);
const folder = { path: '/share/dir/sub', name: 'sub', isDirectory: true };
const file = { path: '/share/dir/sub/video.mp4', name: 'video.mp4', isDirectory: false };
const input = { async list(_session, path) { return path === '/share/dir' ? [folder] : [file]; } };
assert.deepEqual((await networkDeletePlan(input, {}, '/share/dir', true)).map(x => x.path),
  [file.path, folder.path, '/share/dir']);
await assert.rejects(networkDeletePlan({ list: async () => [{ ...file, path: '/share/dir/%2e%2e' }] }, {}, '/share/dir', true), /NETWORK_INVALID_ENDPOINT/);
const read = (p) => readFileSync(new URL('../entry/src/main/ets/' + p, import.meta.url), 'utf8');
assert.match(read('media/SmbNetworkSource.ets'), /root.nativePath === ''/);
const copy = read('media/NetworkCopyManager.ets');
assert.match(copy, /fs\.rename\(temporary, target\)/);
assert.doesNotMatch(copy, /fsync|moveFile/);
assert.match(copy, /lastIndexOf\('\/'\) \+ 1\) \+ '\.' \+\s*util\.generateRandomUUID\(\)\.replace\(\/-\/g, ''\)\.slice\(0, 8\) \+ '\.xplayer\.part'/);
assert.match(copy, /recordDiagnostic\(\{[^}]*quantity: stage, platformCode/);
assert.doesNotMatch(copy.slice(copy.indexOf('export function recordCopyFailure'), copy.indexOf('export class')), /path|name|host|uri/i);
const content = read('components/home/FolderContent.ets');
assert.match(content, /this\.localRepository\.pickWritableFolder\(ctx\)/);
const detail = read('pages/PosterDetailPage.ets');
assert.match(detail, /this\.localRepository\.pickWritableFolder\(ctx\)/);
assert.match(content, /title: '需要写入授权'[\s\S]*?value: '重新授权', action: \(\) => \{ void this\.copyTo\(\); \}/);
assert.match(detail, /title: '需要写入授权'[\s\S]*?value: '重新授权', action: \(\): void => \{ void this\.copySelectedTo\(\); \}/);
assert.match(content, /onAction: \(\) => this\.onReauthorize\(\)/);
const repository = read('media/LocalFolderRepository.ets');
assert.match(repository, /async deleteLocalEntry\(uri:[\s\S]*enumerablePathFromPickerUri\(uri\)[\s\S]*activatePermission[\s\S]*localDeletePath/);
assert.match(content, /copyTo[\s\S]*?FOLDER_PERMISSION_FAILED[\s\S]*?重新授权[\s\S]*?NETWORK_COPY_CANCELLED/);
assert.match(read('components/home/FolderContent.ets'), /showAlertDialog\([\s\S]*?secondaryButton:[\s\S]*?removeEntry/);
const notifier = read('media/CopyNotifier.ets');
assert.match(notifier, /notificationManager\.requestEnableNotification\(this\.context\)/);
assert.match(notifier, /NOTIFY_INTERVAL_MS: number = 1000;[\s\S]*?now - this\.lastPublishAt < NOTIFY_INTERVAL_MS\) return/);
assert.match(notifier, /OperationType\.SEND_COMMON_EVENT/);
assert.match(notifier, /createSubscriber\(\{[\s\S]*?events: \[CANCEL_EVENT\][\s\S]*?\}\)[\s\S]*?subscribeToEvent\([\s\S]*?handleCancelEvent\(\)/);
assert.match(notifier, /CANCEL_EVENT: string = 'dev\.xplayer\.ohos\.COPY_CANCEL'/);
assert.match(notifier, /this\.kind = bt \? 'bt' : 'copy'/);
assert.match(notifier, /notificationManager\.cancel\(BT_NOTIFICATION_ID\)/);
assert.match(notifier, /createSubscriber\(\{[\s\S]*?events: \[CANCEL_EVENT\],[\s\S]*?publisherBundleName: 'dev\.xplayer\.ohos'/);
assert.match(content, /aboutToDisappear\(\): void \{[\s\S]*?this\.dropPosterSession\(\);[\s\S]*?\}/);
assert.match(content, /private toast\(message: string\): void \{\s*try \{ this\.getUIContext\(\)\.getPromptAction\(\)\.showToast\(\{ message \}\); \} catch/);
assert.match(notifier, /title: '取消', wantAgent: this\.action/);
assert.match(notifier, /commonEventManager\.unsubscribe/);
assert.match(notifier, /RESULT_LIFETIME_MS: number = 5000/);
assert.doesNotMatch(notifier, /recordDiagnostic|console\.|downloadTemplate|template:/);
assert.match(notifier, /normal: \{ title: view\.title, text: view\.detail \}/);
assert.match(notifier, /isOngoing: true,\s*isAlertOnce: true/);
assert.match(notifier, /parameters: \{ openSection: 'bt-downloads' \}/);
const { addSample, transferRate, formatRate, RateMeter } = await import('../entry/src/main/ets/media/CopyRate.ts');
const MB = 1024 * 1024;
assert.equal(transferRate([{ time: 0, bytes: 0 }, { time: 500, bytes: MB }], 500), 0); // under 1 s: unknown
assert.equal(transferRate([{ time: 0, bytes: 0 }, { time: 2000, bytes: 40 * MB }], 2000), 20 * MB);
assert.equal(transferRate([{ time: 0, bytes: 0 }, { time: 2000, bytes: 512 * 1024 }], 2000), 256 * 1024);
assert.equal(transferRate([{ time: 0, bytes: 0 }, { time: 4000, bytes: 100 * MB }, { time: 5500, bytes: 106 * MB }], 5500), 4 * MB); // 0 s sample is outside the 3 s window
assert.deepEqual(addSample([{ time: 0, bytes: 0 }, { time: 2000, bytes: 1 }], { time: 3500, bytes: 2 }).map(x => x.time), [2000, 3500]);
assert.equal(formatRate(38.2 * MB), '38.2 MB/s');
assert.equal(formatRate(300 * 1024), '300 KB/s');
assert.equal(formatRate(0), '');
const meter = new RateMeter();
assert.equal(meter.push(0, 0), '');
assert.equal(meter.push(2000, 4 * MB), '2.0 MB/s');
assert.match(copy, /rate\.push\(now, progress\.bytes\)/);
assert.match(notifier, /this\.meter\.rateBps\(Date\.now\(\), progress\.bytes\)/);
assert.match(copy, /new CopyNotifier\(context, \(\) => NetworkCopyManager\.cancelActiveFromNotification\(\)\)/);
assert.match(content, /this\.toast\('已开始复制'\)/);
const transferStatus = read('components/home/CopyTransferStatus.ets');
assert.match(transferStatus, /GlassSurface\(\{[^}]*radius: Tokens\.radiusL/);
assert.match(transferStatus, /xmark_circle_fill[\s\S]*?NetworkCopyManager\.cancelActive\(/);
const moduleJson = readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8');
assert.doesNotMatch(moduleJson, /notification/i);
assert.match(moduleJson, /ohos\.permission\.KEEP_BACKGROUND_RUNNING/);
assert.match(moduleJson, /"backgroundModes": \["dataTransfer", "audioPlayback"\]/);
// Continuous task: started before the copy runs, stopped in finish(), which copyTo calls from finally on every path.
assert.match(notifier, /backgroundTaskManager\.startBackgroundRunning\(this\.context, \['dataTransfer'\], reopen\)/);
assert.match(notifier, /this\.taskId = info\.continuousTaskId/);
assert.match(notifier, /OperationType\.START_ABILITY/);
assert.match(notifier, /finish\(kind: TransferSourceKind, text: string, hasPendingNext: boolean = false\)[\s\S]*?finishInternal\(kind, text, hasPendingNext\)/);
assert.match(notifier, /stopBackgroundRunning\(this\.context, taskId\)[\s\S]*?if \(!this\.notificationReady\)/);
assert.match(copy, /notifier\.keepAlive\(\)[\s\S]*?finally \{[\s\S]*?await notifier\.finish\(result, hasMore\)/);
// Cancel/failure cleanup: only paths this job recorded.
assert.match(copy, /this\.directories\.push\(target\)/);
assert.match(copy, /this\.temporaries\.push\(temporary\)[\s\S]*?fs\.open\(temporary[\s\S]*?fs\.rename\(temporary, target\);\s*this\.temporaries\.pop\(\)/);
assert.match(copy, /catch \(error\) \{\s*await cleanupCopyJob\(this\.temporaries, this\.directories,/);
{
  const { cleanupCopyJob } = await import('../entry/src/main/ets/media/CopyCleanup.ts');
  // Fake tree: a kept file in a created dir, a .part in a created dir, an unrelated pre-existing .part and a pre-existing dir.
  const files = new Set(['/d/a/done.mp4', '/d/a/.1.xplayer.part', '/d/b/.2.xplayer.part', '/d/old.xplayer.part']);
  const dirs = new Set(['/d', '/d/a', '/d/b']);
  const kids = (p) => [...files, ...dirs].filter((x) => x !== p && x.startsWith(p + '/') && !x.slice(p.length + 1).includes('/'));
  await cleanupCopyJob(['/d/a/.1.xplayer.part', '/d/b/.2.xplayer.part', '/d/missing.part'], ['/d/a', '/d/b'],
    async (p) => files.has(p), async (p) => { files.delete(p); }, async (p) => kids(p),
    async (p) => { if (kids(p).length) throw new Error('recursive'); dirs.delete(p); });
  assert.deepEqual([...files].sort(), ['/d/a/done.mp4', '/d/old.xplayer.part']);
  assert.deepEqual([...dirs].sort(), ['/d', '/d/a']); // /d/b was emptied and removed; /d/a keeps the finished file; /d predates the job
  await cleanupCopyJob(['/x'], ['/y'], async () => { throw new Error('io'); }, async () => {}, async () => { throw new Error('io'); }, async () => {}); // errors swallowed
}


// Run the actual ArkTS batch method without ArkUI. The dialog and I/O are controlled by the test.
const { stripTypeScriptTypes } = await import('node:module');
const method = content.slice(content.indexOf('  private batch('), content.indexOf('  private scrollKey('));
const Batch = Function('NetworkCopyManager', 'Tokens', 'return ' + stripTypeScriptTypes('class Batch {' + method + '}'))(
  { hasActive: () => false }, {});
function selection() {
  const deleted = [];
  return Object.assign(new Batch(), {
    selectionMode: true, alive: true, rootId: 'local', path: '/', selectedPaths: ['a', 'b'], scopePaths: ['a', 'b', 'c'],
    transferBlocksFileAction: () => false, childViewCache: new Map(), deleted, refreshes: 0,
    getUIContext() { return { showAlertDialog: dialog => { this.dialog = dialog; } }; },
    async deleteTarget(path) { deleted.push(path); }, async onDeleted() {}, toast() {},
    syncVideoRowStates() {},
    onFilesChanged() { this.refreshes++; }, exitSelection() { this.selectionMode = false; }
  });
}
const settled = () => new Promise(resolve => setImmediate(resolve));
const stale = selection();
stale.batch();
stale.rootId = 'other';
stale.dialog.secondaryButton.action();
await settled();
assert.deepEqual(stale.deleted, []);
const moved = selection();
moved.onDeleted = async () => { moved.path = '/other'; };
moved.batch();
moved.dialog.secondaryButton.action();
await settled();
assert.deepEqual(moved.deleted, ['a']);
const partial = selection();
partial.deleteTarget = async path => { if (path === 'b') throw Error('denied'); partial.deleted.push(path); };
partial.batch();
assert.ok(partial.dialog.message.endsWith('a\nb'));
partial.selectedPaths.push('c');
partial.dialog.secondaryButton.action();
await settled();
assert.deepEqual(partial.deleted, ['a']);
assert.deepEqual(partial.selectedPaths, ['b']);
assert.deepEqual(partial.scopePaths, ['b', 'c']);
assert.equal(partial.refreshes, 1);
const revoked = selection();
revoked.deleteTarget = async path => { revoked.deleted.push(path); throw Error('FOLDER_PERMISSION_FAILED'); };
revoked.batch();
revoked.dialog.secondaryButton.action();
await settled();
assert.deepEqual(revoked.deleted, ['a']);
assert.equal(revoked.dialog.secondaryButton.value, '重新授权');
const marked = selection();
marked.onToggleWatched = async (path, watched) => { assert.equal(watched, false); marked.deleted.push(path); };
marked.batch(false);
await settled();
assert.deepEqual(marked.deleted, ['a', 'b']);
assert.equal(marked.refreshes, 1);
