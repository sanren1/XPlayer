import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const model = await import('../entry/src/main/ets/media/TransferCenterModel.ts').catch((error) => {
  if (error.code !== 'ERR_MODULE_NOT_FOUND' || !error.url?.endsWith('/TransferCenterModel.ts')) throw error;
  return {};
});
assert.equal(typeof model.transferActiveCount, 'function', 'app aggregates live BT and LAN transfers');
const { transferActiveCount, copyProgressText, isBtTransferActive } = model;
const copy = { active: true, name: 'Episode.mkv', index: 2, count: 3, bytes: 24, total: 80, rateText: '4 MB/s', cancelling: false };
assert.equal(transferActiveCount(2, copy), 3);
assert.equal(transferActiveCount(0, undefined), 0);
assert.equal(copyProgressText(copy), '30% · 2/3 · 4 MB/s');
assert.equal(copyProgressText({ ...copy, index: 0, count: 0, total: 0, rateText: '' }), '正在准备…');
assert.equal(copyProgressText({ ...copy, cancelling: true }), '正在取消…');
assert.deepEqual(['queued', 'downloading', 'copying', 'paused', 'error', 'completed'].filter(isBtTransferActive),
  ['queued', 'downloading', 'copying']);

const { normalizeBtMagnet } = await import('../entry/src/main/ets/media/BtStreamModel.ts');
const hash = '1'.repeat(40);
assert.equal(normalizeBtMagnet(`  magnet:?xt=urn:btih:${hash}&dn=My Episode\n`),
  `magnet:?xt=urn:btih:${hash}&dn=My%20Episode`);
assert.equal(normalizeBtMagnet(`magnet:?xt=urn:btih:${hash}&tr=a b`), undefined);
assert.equal(normalizeBtMagnet(`magnet:?xt=urn:btih:${hash}&dn=a\nb`), undefined);

const browse = read('components/bt/BtBrowseContent.ets');
assert.doesNotMatch(browse.slice(browse.indexOf('private filterPopup'), browse.indexOf('private header')), /this\.onDownloads\(/);
const browseHeader = browse.slice(browse.indexOf('private header'), browse.indexOf('private actionButtons'));
assert.doesNotMatch(browseHeader, /this\.openAddLink\(/);
assert.match(browseHeader, /if\s*\(this\.narrow\)\s*\{[\s\S]*?this\.onDownloads\(\)/);
const add = read('components/bt/BtAddLinkDialog.ets');
assert.match(add, /'stream'\s*\|\s*'download'/);
assert.match(add, /DocumentViewPicker[\s\S]*?在线播放[\s\S]*?下载到本地/);
assert.match(add, /fileSuffixFilters[^\n]*\.torrent/);

const manager = read('media/NetworkCopyManager.ets');
assert.match(manager, /setOrCreate\('networkCopyTransfer',[\s\S]*?notifier\.updateSnapshot\(/);
assert.match(manager, /finally\s*\{[\s\S]*?notifier\.finish\(result, hasMore\)/);
for (const path of ['components/home/FolderContent.ets', 'pages/PosterDetailPage.ets']) {
  assert.match(read(path), /NetworkCopyManager\.runTracked/);
  assert.doesNotMatch(read(path), /new CopyNotifier|notifier === undefined/);
}
assert.match(read('components/home/FolderContent.ets'), /已有传输任务进行中/);
assert.match(read('components/home/CopyTransferStatus.ets'), /copyProgressText[\s\S]*?NetworkCopyManager\.cancelActive\(/);
const destinations = read('components/home/LocalTargetSheet.ets');
assert.doesNotMatch(destinations, /struct LocalTargetDialog/);
assert.match(destinations, /authorization-lost[\s\S]*?\.enabled\(/);
const downloads = read('components/bt/BtDownloadContent.ets');
assert.equal((downloads.match(/\.key\(\(row: BtDownloadTaskView\): string => row\.taskId\)/g) ?? []).length, 3);
assert.match(downloads, /Repeat<BtDownloadTaskView>\(this\.activeRows\(\)\)[\s\S]*?this\.taskRow\(task\)/);
assert.doesNotMatch(downloads, /\.swipeAction\(/);
for (const label of ['暂停下载', '继续下载', '重试下载']) assert.ok(downloads.includes("a11yLabel: '" + label + "'"));
assert.match(downloads, /Progress\(\{ value: (?:task\.item|this\.latestRow\(task\.item\))\.progress \* 100[\s\S]*?\.backgroundColor\(Tokens\.separator\)/);
assert.equal((downloads.match(/TouchLightButton\(\{/g) ?? []).length, 4);
assert.match(downloads, /this\.openAddLink\(\)/);
assert.match(downloads, /toggleAllDownloads[\s\S]*?\.pause\([\s\S]*?\.resume\(/);
assert.match(downloads, /全部暂停[\s\S]*?全部继续[\s\S]*?toggleAllDownloads\(\)/);
assert.match(read('components/settings/pages/BtSettingsPage.ets'), /pickWritableFolder[\s\S]*?btDefaultDownloadDirUri/);
assert.match(browse, /download\(defaultUri\)[\s\S]*?await this\.localFolders\.writablePath\(selectedUri\)[\s\S]*?BtDownloadManager\.get\(context\)\.enqueue/);

const { DEFAULT_PREFERENCES, withPreferences, decodePreferences, encodePreferences } =
  await import('../entry/src/main/ets/data/PreferencesModel.ts');
const uri = 'file://docs/storage/Download';
const settings = withPreferences(DEFAULT_PREFERENCES, { btDefaultDownloadDirUri: uri });
assert.equal(decodePreferences(encodePreferences(settings)).settings.btDefaultDownloadDirUri, uri);
assert.equal(withPreferences(settings, { defaultEngine: 'mpv' }).btDefaultDownloadDirUri, uri);
assert.match(read('media/BtDownloadManager.ets'), /job\.state = 'completed';[\s\S]*?setOrCreate\('btDownloadCompletedRevision'/);
assert.match(read('pages/HomePage.ets'), /@StorageProp\('btDownloadCompletedRevision'\) @Watch\('localTransfersChanged'\)/);
assert.match(read('pages/HomePage.ets'), /private localTransfersChanged\(\)[\s\S]*?this\.countFolders\(\)[\s\S]*?openPath\(this\.location\.path, true\)/);
assert.match(downloads, /private latestRow\(fallback: BtDownloadTaskView\): BtDownloadTaskView \{[\s\S]*?const currentRows: Array<BtDownloadTaskView> = this\.rows;/);
assert.doesNotMatch(downloads, /taskRowBody\(/);
assert.match(downloads, /CopyQueueTaskCard\(\{[\s\S]*?item:\s*this\.latestCopyItem\(entry\.item\)/);
assert.match(downloads, /ActiveStreamVideoRow\(\{[\s\S]*?\},\s*\(item: ActiveStreamVideoItem\): string => `[^`]*item\.playable[^`]*item\.progressText[^`]*`\)/);
const btMgr = read('media/BtDownloadManager.ets');
assert.match(btMgr, /readonly checking\?: boolean;/);
assert.match(btMgr, /readonly checkingProgress\?: number;/);
assert.match(btMgr, /status\.state === 'checking'/);
assert.match(downloads, /正在校验数据/);
assert.match(read('components/bt/BtTaskDetailDialog.ets'), /正在校验数据/);
assert.match(downloads, /private confirmCancel\([\s\S]*?savedLocalPaths\.length[\s\S]*?deleteLocal[\s\S]*?cancelDownloadTask/);
console.log('P1-2 transfer center: active count, copy status, manual import, targets, bulk controls and local refresh passed.');
