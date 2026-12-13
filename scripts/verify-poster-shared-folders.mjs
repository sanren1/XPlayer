import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { buildFolderView, buildChildFolderViews } from '../entry/src/main/ets/media/FolderBrowseModel.ts';
import { aggregatePosterWall } from '../entry/src/main/ets/media/PosterAggregateModel.ts';
import { pickPrimaryEpisode } from '../entry/src/main/ets/media/TmdbDetailModel.ts';

const paths = [
  '/Shared/Drama/First/ShowA.S01E01.mkv',
  '/Shared/Drama/Second/ShowA.S02E01.mkv',
  '/Shared/Drama/Second/ShowB.S02E02.mkv',
  '/Shared/ShowB.S01E01.mkv',
  '/Shared/1080p.mkv',
  '/Shared/Movie.One.1999.mkv',
  '/Shared/Movie.Two.2007.mkv',
  '/ShowA.S02E02.mkv'
];
const view = buildFolderView(paths, '');
const groups = aggregatePosterWall('local', 'test', '/', view, buildChildFolderViews(paths, view.folders));
const showA = groups.find((g) => g.parsed.query === 'showa');
const showB = groups.find((g) => g.parsed.query === 'showb');
assert.deepEqual(showA?.seasons.map((s) => [s.season, s.episodes.length]), [[1, 1], [2, 2]]);
assert.deepEqual(showB?.seasons.map((s) => [s.season, s.episodes.length]), [[1, 1], [2, 1]]);
assert.notEqual(showA.matchKey, showB.matchKey);
assert.equal(showA.deletableTarget, undefined);
assert.equal(showB.deletableTarget, undefined);
assert.deepEqual(groups.filter((g) => g.kind === 'movie').map((g) => g.deletableTarget?.path),
  ['/Shared/Movie.One.1999.mkv', '/Shared/Movie.Two.2007.mkv']);
assert.ok(groups.some((g) => g.kind === 'unrecognized-video' && g.title === '1080p.mkv'));
assert.ok(!groups.some((g) => g.deletableTarget?.path === '/Shared'));

const romanPaths = [
  '/Drama/Example/E01.mkv',
  '/Drama/Example II/Example II - 01.mkv',
  '/Drama/Example II/Example II.mkv',
  '/Drama/Example III/Example III - 01.mkv',
  '/Drama/Example IV/Example IV - 01.mkv',
  '/Drama/Lupin III/Lupin III - 01.mkv'
];
const romanView = buildFolderView(romanPaths, '');
const roman = aggregatePosterWall('local', 'test', '/', romanView, buildChildFolderViews(romanPaths, romanView.folders));
assert.deepEqual(roman.filter((g) => g.kind === 'tv').map((g) => [g.title, g.seasons.map((s) => s.season)]),
  [['Example', [1, 2, 3, 4]], ['Lupin III', [1]]]);
assert.ok(roman.some((g) => g.kind === 'unrecognized-video' && g.title === 'Example II.mkv'));
assert.ok(!roman.some((g) => g.kind === 'movie' && g.title === 'Example II'));

const danmachiPaths = [13, 12, 12, 22, 15].flatMap((count, index) => {
  const title = ['DanMachi', 'DanMachi II', 'DanMachi III', 'DanMachi IV', 'DanMachi S5'][index];
  const dir = index === 4 ? `/Library/[Release] ${title}` : `/Library/[Collection] DanMachi/[Release] ${title}`;
  const episodes = Array.from({ length: count }, (_, i) =>
    `${dir}/[Release] ${title} [${String(i + 1).padStart(2, '0')}][Ma10p_1080p].mkv`);
  if (index < 3) episodes.push(`${dir}/[Release] ${title} [OVA][Ma10p_1080p].mkv`);
  return episodes;
});
danmachiPaths.push('/Library/[Collection] DanMachi/Orion no Ya/Orion.no.Ya.2019.mkv');
const danmachiView = buildFolderView(danmachiPaths, '');
const danmachi = aggregatePosterWall('local', 'test', '/', danmachiView, buildChildFolderViews(danmachiPaths, danmachiView.folders));
assert.deepEqual(danmachi.map((g) => [g.kind, g.title]), [['tv', 'DanMachi'], ['movie', 'Orion no Ya']]);
assert.deepEqual(danmachi[0].seasons.map((s) => [s.season, s.episodes.length]), [[0, 3], [1, 13], [2, 12], [3, 12], [4, 22], [5, 15]]);
assert.equal(pickPrimaryEpisode(danmachi[0].seasons, () => undefined)?.label, '播放 S01E01');
assert.equal(danmachi[0].deletableTarget, undefined);
const seasonDir = '/Library/[Collection] DanMachi/[Release] DanMachi II';
assert.deepEqual(aggregatePosterWall('local', 'test', seasonDir, buildFolderView(danmachiPaths, seasonDir), new Map())
  .map((g) => [g.kind, g.seasons.map((s) => [s.season, s.episodes.length])]), [['tv', [[0, 1], [1, 12]]]]);

const wall = readFileSync(new URL('../entry/src/main/ets/components/home/PosterWallView.ets', import.meta.url), 'utf8');
assert.doesNotMatch(wall, /\.column(?:Start|End)\([^\n]+undefined/);
