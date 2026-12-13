import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  displayTorrentPath, expandSelectionWithCompanionSubs, isBtSubtitleOrFont, planBtSavePaths, totalSelectedBytes
} from '../entry/src/main/ets/media/BtFileTreeModel.ts';
import { groupBtItemsByAnime } from '../entry/src/main/ets/media/BtAnimeGroupModel.ts';

assert.equal(isBtSubtitleOrFont('Season1/01.ass'), true);
assert.equal(isBtSubtitleOrFont('Season1/font.ttf'), true);
assert.equal(isBtSubtitleOrFont('Season1/01.mkv'), false);
assert.equal(displayTorrentPath('Show/SP/01.mkv'), 'SP/01.mkv');
assert.equal(displayTorrentPath('Show/Main/01.mkv'), 'Main/01.mkv');
assert.equal(displayTorrentPath('01.mkv'), '01.mkv');
assert.deepEqual(planBtSavePaths(['Show/S1/01.mkv', 'Show/S2/01.mkv'], 'Show'),
  ['Show/S1/01.mkv', 'Show/S2/01.mkv']);
assert.deepEqual(planBtSavePaths(['S1/01.mkv', 'S2/01.mkv'], '../Show'), ['_Show/S1/01.mkv', '_Show/S2/01.mkv']);
assert.deepEqual(planBtSavePaths(['Show/01.mkv'], 'Show'), ['01.mkv']);
assert.deepEqual(planBtSavePaths(['Show/S2/01.mkv'], 'Show', 10), ['Show/S2/01.mkv']);
for (const path of ['../outside.mkv', 'Show/../01.mkv', '/outside.mkv', 'C:/outside.mkv',
  'Show\\outside.mkv', 'Show//01.mkv', 'Show/\u000001.mkv']) {
  assert.throws(() => planBtSavePaths([path], 'Show'), /BT_INVALID_FILE/);
}

const files = [
  { index: 0, path: 'Show/Main/01.mkv', size: 1000, isVideo: true },
  { index: 1, path: 'Show/Main/01.ass', size: 50, isVideo: false },
  { index: 2, path: 'Show/SP/01.mkv', size: 500, isVideo: true },
  { index: 3, path: 'Show/SP/01.srt', size: 20, isVideo: false }
];
assert.deepEqual(expandSelectionWithCompanionSubs(files, [0]), [0, 1]);
assert.equal(totalSelectedBytes(files, [0, 1]), 1050);

const grouped = groupBtItemsByAnime([
  { id: '1', title: '[LoliHouse] Frieren - 01 [1080p].mkv', offers: [], pubDateMs: 100 },
  { id: '2', title: '[ANi] Frieren - 02 [1080p].mkv', offers: [], pubDateMs: 300 },
  { id: '3', title: '[LoliHouse] Apothecary Diaries - 01 [1080p].mkv', offers: [], pubDateMs: 200 }
]);
assert.equal(grouped.length, 2);
assert.equal(grouped[0].items.length, 2);
assert.equal(grouped[0].latestPubDateMs, 300);

const read = (p) => readFileSync(new URL(`../entry/src/main/ets/${p}`, import.meta.url), 'utf8');
const picker = read('components/bt/BtFilePickerDialog.ets');
assert.match(picker, /全选|取消全选/);
assert.match(picker, /secondaryLabel: .*'选择目录'[\s\S]*?onSecondary: .*finishDownload\(false\)/);
assert.match(picker, /primaryLabel: .*'直接下载' : '选择目录'[\s\S]*?finishDownload\(this.defaultDirName !== ''\)/);
assert.match(picker, /if \(this\.previewOpen\)\s*\{\s*ForEach\(this\.savePreview/);
for (const entry of ['BtBrowseContent', 'BtDownloadContent']) {
  const source = read('components/bt/' + entry + '.ets');
  assert.match(source, /if \(useDefault && (?:this\.defaultDownloadDirUri|defaultUri) !== ''\) \{\s*await this\.(?:download|enqueueManual)\(/);
  assert.match(source, /await this\.localFolders\.writablePath\(selectedUri\)[\s\S]*?\.enqueue\(/);
}
assert.match(picker, /displayTorrentPath\(/);
assert.match(picker, /expandSelectionWithCompanionSubs\(/);
assert.match(picker, /totalSelectedBytes\(/);

console.log('P2-4 BT file tree picker (select-all, preserved paths, companion subs/fonts, total size) & RSS anime grouping passed.');
