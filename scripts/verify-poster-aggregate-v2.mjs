import assert from 'node:assert/strict';
import { buildFolderView, buildChildFolderViews, MAX_POSTER_SCAN_ENTRIES, MAX_POSTER_SCAN_LISTS } from '../entry/src/main/ets/media/FolderBrowseModel.ts';
import { aggregatePosterWall } from '../entry/src/main/ets/media/PosterAggregateModel.ts';

import { seriesStem } from '../entry/src/main/ets/media/TmdbModel.ts';

assert.equal(seriesStem('[Group] Show.2019.S01E03.The.Return.1080p.mkv'), 'show');

const tv = (title, seasons, year) => ['tv', title, seasons, year];
const folder = (title) => ['unrecognized-folder', title, [], undefined];
const movie = (title, year) => ['movie', title, [], year];
const cases = [
  [['Show.S01E01.Pilot.mkv', 'Show.S01E02.The.Return.mkv'], [tv('Show', [[1, 2]])]],
  [['Show.2019.S01E01.mkv', 'Show.S01E02.mkv'], [tv('Show', [[1, 2]])]],
  [Array.from({ length: 12 }, (_, i) => `[Group] 剧名 - ${String(i + 1).padStart(2, '0')} [1080p].mkv`), [tv('剧名', [[1, 12]])]],
  [['剧名/Season 1/E01.mkv', '剧名/Season 1/E02.mkv', '剧名/Season 2/E01.mkv'], [tv('剧名', [[1, 2], [2, 1]])]],
  [['剧名/S01/Disc1/E01.mkv'], [tv('剧名', [[1, 1]])]],
  [['剧名 (2019)/第一季/第01集.mp4'], [tv('剧名', [[1, 1]], 2019)]],
  [['剧名/01.mkv', '剧名/02.mkv'], [tv('剧名', [[1, 2]])]],
  [['剧名/SP/E01.mkv', '剧名/Season 1/E01.mkv'], [tv('剧名', [[0, 1], [1, 1]])]],
  [['剧名/Extras/花絮.mkv', '剧名/Season 1/E01.mkv'], [tv('剧名', [[1, 1]])]],
  [['动漫/剧A/E01.mkv', '动漫/剧B/E01.mkv'], [tv('剧A', [[1, 1]]), tv('剧B', [[1, 1]])]],
  [['电影/片A.2010.mkv', '电影/片B.2015.mkv'], [movie('片A', 2010), movie('片B', 2015)]],
  [['片名.2010/片名.2010.1080p.mkv', '片名.2010/sample.mkv'], [movie('片名', 2010)]],
  [['片名.2010.mkv'], [movie('片名', 2010)]],
  [['ShowA.S01E01.mkv', 'ShowA.S01E02.mkv', 'ShowB.S01E01.mkv'], [tv('ShowA', [[1, 2]]), tv('ShowB', [[1, 1]])]],
  [['Network/Nested/movie.mkv'], [folder('Network')], true],
  [['未知/1080p.mkv'], [folder('未知')]],
  [['Show.S01E01-E02.mkv', 'Show.S01E03.mkv'], [tv('Show', [[1, 2]])]],
  [['Show.S01E01v2.mkv', 'Show.S01E01.mkv'], [tv('Show', [[1, 1]])]],
  [['Deep/Two/Three/Four/E01.mkv'], [folder('Deep')]],
  [['剧名第01话.mkv', '剧名第02话.mkv'], [tv('剧名', [[1, 2]])]],
  [['Download/01.mkv', 'Download/Show.S01E02.mkv', 'Download/Show.S01E03.mkv'], [tv('Show', [[1, 3]])]]
];

for (const [i, [files, expected, incomplete]] of cases.entries()) {
  const paths = files.map((path) => '/' + path);
  const root = buildFolderView(paths, '');
  const children = buildChildFolderViews(paths, root.folders);
  if (incomplete) children.delete('/Network/Nested');
  const groups = aggregatePosterWall(incomplete ? 'server' : 'local', 'test', '', root, children);
  assert.deepEqual(groups.map((g) => [g.kind, g.title, g.seasons.map((s) => [s.season, s.episodes.length]), g.parsed.year]),
    expected, `case ${i + 1}`);
}
const oversized = Array.from({ length: MAX_POSTER_SCAN_ENTRIES + 1 }, (_, i) => `/Oversized/${i}.mkv`);
const largeRoot = buildFolderView(oversized, '');
assert.equal(buildChildFolderViews(oversized, largeRoot.folders).size, 0);
assert.deepEqual(aggregatePosterWall('local', 'test', '', largeRoot, new Map()).map((g) => g.kind),
  ['unrecognized-folder']);

const many = Array.from({ length: MAX_POSTER_SCAN_LISTS + 1 }, (_, i) => `/Show${i}/E01.mkv`);
const manyRoot = buildFolderView(many, '');
const manyChildren = buildChildFolderViews(many, manyRoot.folders);
assert.equal(manyChildren.size, MAX_POSTER_SCAN_LISTS);
const manyGroups = aggregatePosterWall('local', 'test', '', manyRoot, manyChildren);
assert.equal(manyGroups.filter((g) => g.kind === 'unrecognized-folder').length, 1);
const firstFolder = manyRoot.folders[0];
const before = aggregatePosterWall('local', 'test', '', manyRoot, new Map()).find((g) => g.folder === firstFolder);
const after = manyGroups.find((g) => g.folder === firstFolder);
assert.equal(before.id, after.id, 'promoting a folder to a poster keeps its card id');

const specialsPath = '/Show/Specials';
const specialsView = buildFolderView([`${specialsPath}/Holiday.mkv`], specialsPath);
const specials = aggregatePosterWall('local', 'test', specialsPath, specialsView, new Map());
assert.deepEqual(specials.map((g) => [g.kind, g.title, g.seasons.map((s) => s.season)]), [['tv', 'Show', [0]]]);

console.log('verify-poster-aggregate-v2 OK');
