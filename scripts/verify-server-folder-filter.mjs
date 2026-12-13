import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as fbm from '../entry/src/main/ets/media/FolderBrowseModel.ts';
import { aggregatePosterWall, folderHasVideos } from '../entry/src/main/ets/media/PosterAggregateModel.ts';
import { subtitleFolderNames } from '../entry/src/main/ets/media/LocalSubtitleDiscovery.ts';

const rd = (p) => readFileSync(new URL('../entry/src/main/ets/' + p, import.meta.url), 'utf8');

// 1. 隐藏名单
for (const n of ['.git', '.hidden', '.@__thumb', '@eaDir', '@EADIR', '#recycle', '#snapshot', '$RECYCLE.BIN', '$recycle.bin',
  'System Volume Information', 'lost+found', 'Subs', 'subtitles', 'SUB', '字幕']) {
  assert.equal(fbm.isHiddenServerFolder(n), true, n);
}
for (const n of ['Show', '电影', 'Subs2', 'Season 1', 'eaDir', 'recycle', '字幕组']) {
  assert.equal(fbm.isHiddenServerFolder(n), false, n);
}
// 视频同名目录不属于字幕专用目录
assert.equal(fbm.isHiddenServerFolder('Movie.2010'), false);

// 2. 字幕匹配仍可用：ServerBrowser 用未过滤的 folderEntries 找字幕目录
assert.deepEqual(subtitleFolderNames('Movie.mkv', ['Subs', 'Movie', 'Other']), ['Subs', 'Movie']);
const sb = rd('media/ServerBrowser.ets');
assert.match(sb, /if \(entry\.isDirectory\) \{?\s*folderEntries\.push\(entry\)/);
assert.match(sb, /if \(entry\.isDirectory\) \{\s*if \(!isHiddenServerFolder\(entry\.name\)\) folders\.push\(/);

// 3. 已确认无视频隐藏，未确认或超限保留
const v = (name, path) => ({ name, relativePath: path, videoCount: -1 });
const f = (name, path) => ({ name, path, videoCount: -1 });
const view = (folders, videos) => ({ folders, videos, exists: true });
const root = view([f('Empty', '/Empty'), f('Unscanned', '/Unscanned'), f('Big', '/Big'), f('Has', '/Has')], []);
const children = new Map([
  ['/Empty', view([f('Deep', '/Empty/Deep')], [])],
  ['/Empty/Deep', view([], [])],
  ['/Has', view([], [v('a.mkv', '/Has/a.mkv')])]
]);
assert.equal(folderHasVideos('/Empty', children), false);
assert.equal(folderHasVideos('/Unscanned', children), undefined);
assert.equal(folderHasVideos('/Big', children), undefined); // 超过条目上限：不在结果里
const titles = aggregatePosterWall('server', 'r', '', root, children).map((g) => g.title).sort();
assert.deepEqual(titles, ['Big', 'Unscanned', 'a']); // 服务器已确认为空的目录被过滤
// 本地目录不过滤
assert.ok(aggregatePosterWall('local', 'r', '', root, children).some((g) => g.title === 'Empty'));

// 4. sample 小样不计入集数
for (const name of ['sample.mkv', 'Show.S01E01-sample.mkv', 'Show S01E01 Sample.mkv', 'Show.S01E01.sample.mkv']) {
  const out = aggregatePosterWall('server', 'r', '', view([], [v(name, '/' + name)]), new Map());
  assert.equal(out.length, 0, name);
}
assert.equal(aggregatePosterWall('server', 'r', '', view([], [v('Show.S01E01.mkv', '/Show.S01E01.mkv')]), new Map()).length, 1);
assert.equal(aggregatePosterWall('server', 'r', '', view([], [v('Examples.S01E01.mkv', '/Examples.S01E01.mkv')]), new Map()).length, 1);

// 5. 视频后缀只有一份
const repo = rd('media/LocalFolderRepository.ets');
assert.match(repo, /export function hasSupportedVideoSuffix[\s\S]*?for \(const suffix of VIDEO_SUFFIXES\)/);
assert.equal((repo.match(/export const VIDEO_SUFFIXES/g) ?? []).length, 1);
assert.doesNotMatch(sb, /\.mkv|\.mp4/);

// 6. 限流：每秒最多 16 次 list
assert.equal(fbm.MAX_SCAN_LISTS_PER_SECOND, 16);
const gate = new fbm.ListRateGate(fbm.MAX_SCAN_LISTS_PER_SECOND);
const delays = Array.from({ length: 17 }, () => gate.reserve(0));
assert.equal(delays[0], 0);
assert.ok(delays.filter((d) => d < 1000).length <= 16);
assert.equal(gate.reserve(100000), 0); // 空闲后不累积延迟
assert.match(sb, /new ListRateGate\(MAX_SCAN_LISTS_PER_SECOND\)/);
assert.match(sb, /posterScanLimiter/);
console.log('server folder filter ok');
