import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  formatTransferNotification,
  formatTransferResultText
} from '../entry/src/main/ets/media/TransferNotificationModel.ts';

const MB = 1024 * 1024;
const read = (p) => readFileSync(new URL('../entry/src/main/ets/' + p, import.meta.url), 'utf8');

// 1. Empty / inactive sources return undefined.
assert.equal(formatTransferNotification([]), undefined);
assert.equal(formatTransferNotification([
  { kind: 'bt', runningCount: 0, queuedCount: 0, title: 'x', phase: 'downloading', bytes: 10, total: 100, rateBps: 10 }
]), undefined);

// 2. Single BT downloading (known size + rate + ETA).
{
  const view = formatTransferNotification([{
    kind: 'bt',
    runningCount: 1,
    queuedCount: 0,
    title: 'Movie.2026.mkv',
    phase: 'downloading',
    bytes: 50 * MB,
    total: 100 * MB,
    rateBps: 5 * MB
  }]);
  assert.ok(view);
  assert.equal(view.title, 'Movie.2026.mkv');
  assert.equal(view.capsule, '下载中');
  assert.equal(view.percent, 50);
  assert.equal(view.totalActiveCount, 1);
  assert.equal(view.canCancelCopy, false);
  assert.equal(view.detail, '50% · 50 MB / 100 MB · 5.0 MB/s · 剩余 10 秒');
}

// 3. Single copy (known size, index/count, canCancelCopy=true).
{
  const view = formatTransferNotification([{
    kind: 'copy',
    runningCount: 1,
    queuedCount: 0,
    title: 'Episode02.mkv',
    phase: 'copying',
    bytes: 25 * MB,
    total: 100 * MB,
    rateBps: 10 * MB,
    index: 2,
    count: 5
  }]);
  assert.ok(view);
  assert.equal(view.title, 'Episode02.mkv');
  assert.equal(view.capsule, '复制中');
  assert.equal(view.percent, 25);
  assert.equal(view.canCancelCopy, true);
  assert.equal(view.detail, '25% · 25 MB / 100 MB · 2/5 · 10.0 MB/s · 剩余 8 秒');
}

// 4. Single task unknown size across all phases (never hardcoded '正在复制…' for BT).
{
  const checking = formatTransferNotification([{
    kind: 'bt', runningCount: 1, queuedCount: 0, title: 'A.mkv', phase: 'checking', bytes: 0, total: 0, rateBps: 0
  }]);
  assert.equal(checking.capsule, '校验中');
  assert.equal(checking.detail, '正在校验…');

  const meta = formatTransferNotification([{
    kind: 'bt', runningCount: 1, queuedCount: 0, title: 'A.mkv', phase: 'preparing', bytes: 0, total: 0, rateBps: 0
  }]);
  assert.equal(meta.capsule, '下载中');
  assert.equal(meta.detail, '正在获取元数据…');

  const dl = formatTransferNotification([{
    kind: 'bt', runningCount: 1, queuedCount: 0, title: 'A.mkv', phase: 'downloading', bytes: 0, total: 0, rateBps: 2 * MB
  }]);
  assert.equal(dl.capsule, '下载中');
  assert.equal(dl.detail, '正在下载… · 2.0 MB/s');

  const cp = formatTransferNotification([{
    kind: 'copy', runningCount: 1, queuedCount: 0, title: 'A.mkv', phase: 'copying', bytes: 0, total: 0, rateBps: 3 * MB
  }]);
  assert.equal(cp.capsule, '复制中');
  assert.equal(cp.detail, '正在复制… · 3.0 MB/s');

  const saving = formatTransferNotification([{
    kind: 'bt', runningCount: 1, queuedCount: 0, title: 'A.mkv', phase: 'saving', bytes: 0, total: 0, rateBps: 0
  }]);
  assert.equal(saving.capsule, '写入中');
  assert.equal(saving.detail, '正在写入本地…');

  const copyPrep = formatTransferNotification([{
    kind: 'copy', runningCount: 1, queuedCount: 0, title: 'A.mkv', phase: 'preparing', bytes: 0, total: 0, rateBps: 0
  }]);
  assert.equal(copyPrep.capsule, '复制中');
  assert.equal(copyPrep.detail, '正在准备…');
}

// 5. Fallback titles when title is blank.
{
  assert.equal(formatTransferNotification([
    { kind: 'bt', runningCount: 1, queuedCount: 0, title: '   ', phase: 'downloading', bytes: 0, total: 0, rateBps: 0 }
  ]).title, 'BT 下载');
  assert.equal(formatTransferNotification([
    { kind: 'copy', runningCount: 1, queuedCount: 0, title: '', phase: 'copying', bytes: 0, total: 0, rateBps: 0 }
  ]).title, '复制到本地');
}

// 6. Multiple BT tasks parallel (independent rates summed, no cancel button).
{
  const view = formatTransferNotification([{
    kind: 'bt',
    runningCount: 2,
    queuedCount: 0,
    title: 'BT 下载',
    phase: 'downloading',
    bytes: 60 * MB,
    total: 200 * MB,
    rateBps: 12 * MB
  }]);
  assert.ok(view);
  assert.equal(view.title, '正在传输 2 项任务');
  assert.equal(view.capsule, '传输中');
  assert.equal(view.percent, 30);
  assert.equal(view.totalActiveCount, 2);
  assert.equal(view.canCancelCopy, false);
  assert.equal(view.detail, '30% · 60 MB / 200 MB · 12.0 MB/s · 剩余 12 秒');
}

// 7. BT + copy parallel with queued items (summed bytes/total/rates + ETA).
{
  const view = formatTransferNotification([
    {
      kind: 'bt',
      runningCount: 2,
      queuedCount: 1,
      title: 'BT 下载',
      phase: 'downloading',
      bytes: 100 * MB,
      total: 400 * MB,
      rateBps: 8 * MB
    },
    {
      kind: 'copy',
      runningCount: 1,
      queuedCount: 2,
      title: 'ServerEp.mkv',
      phase: 'copying',
      bytes: 100 * MB,
      total: 100 * MB,
      rateBps: 2 * MB
    }
  ]);
  assert.ok(view);
  assert.equal(view.title, '正在传输 3 项（等待 3 项）');
  assert.equal(view.capsule, '传输中');
  assert.equal(view.percent, 40);
  assert.equal(view.totalActiveCount, 6);
  assert.equal(view.canCancelCopy, false);
  assert.equal(view.detail, '40% · 200 MB / 500 MB · 10.0 MB/s · 剩余 30 秒');
}

// 8. Only queued items (runningCount = 0, queuedCount >= 2).
{
  const view = formatTransferNotification([{
    kind: 'copy',
    runningCount: 0,
    queuedCount: 2,
    title: 'Queued.mkv',
    phase: 'preparing',
    bytes: 0,
    total: 0,
    rateBps: 0
  }]);
  assert.ok(view);
  assert.equal(view.title, '等待传输 2 项');
  assert.equal(view.capsule, '传输中');
  assert.equal(view.detail, '正在准备…');
  assert.equal(view.canCancelCopy, false);
}

// 9. Percent caps at 99 before completion.
{
  const view = formatTransferNotification([{
    kind: 'copy', runningCount: 1, queuedCount: 0, title: 'Almost.mkv', phase: 'copying', bytes: 100 * MB, total: 100 * MB, rateBps: 5 * MB
  }]);
  assert.equal(view.percent, 99);
}

// 10. Result text helper.
assert.equal(formatTransferResultText('复制完成', undefined), '复制完成');
assert.equal(formatTransferResultText(undefined, '下载任务已结束'), '下载任务已结束');
assert.equal(formatTransferResultText('复制完成', '下载任务已结束'), '复制完成 · 下载任务已结束');
assert.equal(formatTransferResultText('已取消', '已取消'), '已取消');
assert.equal(formatTransferResultText('', ''), '传输已结束');

// 11. Structural contracts for unified coordinator, EntryAbility deep link, and queue cancel.
const notifier = read('media/CopyNotifier.ets');
assert.match(notifier, /class TransferNotificationCoordinator/);
assert.match(notifier, /if \(this\.taskId !== undefined\)[\s\S]*?return true;/);
assert.match(notifier, /if \(this\.activeSources\.size > 0\)[\s\S]*?this\.flushView\(true\);[\s\S]*?return;/);
assert.match(notifier, /if \(useLiveView\)[\s\S]*?notificationManager\.cancel\(NOTIFICATION_ID\)[\s\S]*?publishContinuousProgress\(view\)/);
assert.match(notifier, /actionButtons: view\.canCancelCopy && this\.action !== undefined/);
assert.match(notifier, /parameters: \{ openSection: 'bt-downloads' \}/);
assert.doesNotMatch(notifier, /recordDiagnostic|console\./);

const ability = read('entryability/EntryAbility.ets');
assert.match(ability, /onCreate\(want: Want/);
assert.match(ability, /onNewWant\(want: Want/);
assert.match(ability, /want\?\.parameters\?\.\['openSection'\]/);
assert.match(ability, /section === 'bt-downloads'/);
assert.match(ability, /AppStorage\.setOrCreate\('pendingOpenSection', 'bt-downloads'\)/);
assert.doesNotMatch(ability, /recordDiagnostic\([^)]*want|console\./i);

const copyMgr = read('media/NetworkCopyManager.ets');
assert.match(copyMgr, /private static lastRateBps: number = 0;/);
assert.match(copyMgr, /private static lastQueuedCount: number = -1;/);
assert.match(copyMgr, /cancelActiveFromNotification\(\)/);
assert.match(copyMgr, /setQueuedCountProvider/);
assert.match(copyMgr, /releaseIdleNotification/);
assert.match(copyMgr, /await notifier\.finish\(result, hasMore\)/);
const notifyQueueFn = copyMgr.slice(copyMgr.indexOf('static notifyQueueStateChanged()'), copyMgr.indexOf('static async releaseIdleNotification'));
assert.match(notifyQueueFn, /if \(queued === NetworkCopyManager\.lastQueuedCount\) return;/);
assert.match(notifyQueueFn, /NetworkCopyManager\.lastQueuedCount = queued;/);
assert.match(notifyQueueFn, /rateBps: NetworkCopyManager\.lastRateBps,/);
assert.doesNotMatch(notifyQueueFn, /rateBps:\s*0\b/);

const home = read('pages/HomePage.ets');
assert.match(home, /@StorageLink\('pendingOpenSection'\) @Watch\('openPendingSection'\) private pendingOpenSection: string = '';/);
assert.match(home, /private openPendingSection\(\): void \{[\s\S]*?bt-downloads/);
assert.match(home, /openPendingSection\(\);/);

const queue = read('media/NetworkCopyQueue.ets');
assert.match(queue, /NetworkCopyManager\.setQueuedCountProvider/);
assert.match(queue, /NetworkCopyManager\.setNotificationCancelListener/);
assert.match(queue, /this\.cancelledIds\.add\(taskId\);[\s\S]*?this\.cancellingIds\.add\(taskId\);[\s\S]*?void this\.cancel\(taskId\);/);

const btMgr = read('media/BtDownloadManager.ets');
assert.match(btMgr, /private reportNotification\(force: boolean = false\): void/);
assert.match(btMgr, /jobNotificationPhase\(job: DownloadJob\)/);
assert.match(btMgr, /this\.notifier\.updateSnapshot\(/);
assert.doesNotMatch(btMgr, /this\.notifier\.update\(\{/);

console.log('PASS: transfer notification model, coordinator dedup, deep-link parameters, and queue cancel verified.');
