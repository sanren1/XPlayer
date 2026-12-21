import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { aggregatePosterWall, folderHasVideos, mergeGroupsByTmdbId } from '../entry/src/main/ets/media/PosterAggregateModel.ts';
import { matchKey } from '../entry/src/main/ets/media/TmdbModel.ts';

function video(name, relativePath = `/${name}`) {
  return { name, relativePath };
}

function folder(name, path = `/${name}`, videoCount = -1, folderCount = undefined) {
  return { name, path, videoCount, folderCount };
}

function viewOf(folders = [], videos = [], exists = true) {
  return { folders, videos, exists };
}

// 1. 同目录多集散落
{
  const view = viewOf([], [
    video('Breaking.Bad.S01E01.720p.mkv'),
    video('Breaking.Bad.S01E02.720p.mkv'),
    video('Breaking.Bad.S02E01.720p.mkv')
  ]);
  const groups = aggregatePosterWall('local', 'r1', '/', view, new Map());
  assert.equal(groups.length, 1);
  const g = groups[0];
  assert.equal(g.kind, 'tv');
  assert.equal(g.title, 'Breaking Bad');
  assert.equal(g.parsed.query, 'breaking bad');
  assert.equal(g.badge, '3 集');
  assert.equal(g.deletableTarget, undefined);
  assert.equal(g.seasons.length, 2);
  assert.equal(g.seasons[0].season, 1);
  assert.deepEqual(g.seasons[0].episodes.map((e) => e.episode), [1, 2]);
  assert.equal(g.seasons[1].season, 2);
  assert.deepEqual(g.seasons[1].episodes.map((e) => e.episode), [1]);
  assert.equal(g.seasons[0].episodes[0].folderPath, '/');
}

// 1b. 同目录单集保留 deletableTarget，无集号但 isEpisode 按自然序分配递增集号
{
  const single = aggregatePosterWall(
    'local',
    'r1',
    '/TV',
    viewOf([], [video('Breaking.Bad.S01E01.mkv', '/TV/Breaking.Bad.S01E01.mkv')]),
    new Map()
  );
  assert.equal(single.length, 1);
  assert.equal(single[0].kind, 'tv');
  assert.equal(single[0].badge, '1 集');
  assert.deepEqual(single[0].deletableTarget, {
    path: '/TV/Breaking.Bad.S01E01.mkv',
    name: 'Breaking.Bad.S01E01.mkv',
    directory: false
  });

  const seasonOnlyVideos = aggregatePosterWall(
    'local',
    'r1',
    '/TV',
    viewOf([], [
      video('Show.Name.S01.[B].mkv', '/TV/Show.Name.S01.[B].mkv'),
      video('Show.Name.S01.[A].mkv', '/TV/Show.Name.S01.[A].mkv')
    ]),
    new Map()
  );
  assert.equal(seasonOnlyVideos.length, 1);
  assert.equal(seasonOnlyVideos[0].kind, 'tv');
  assert.equal(seasonOnlyVideos[0].badge, '2 集');
  assert.deepEqual(
    seasonOnlyVideos[0].seasons[0].episodes.map((e) => e.video.name),
    ['Show.Name.S01.[A].mkv', 'Show.Name.S01.[B].mkv']
  );
  assert.deepEqual(seasonOnlyVideos[0].seasons[0].episodes.map((e) => e.episode), [1, 2]);
}

// 2. 单剧文件夹（Frieren 内 01.mkv, 02.mkv）
{
  const frierenFolder = folder('Frieren', '/Frieren', 2, 0);
  const children = new Map([
    ['/Frieren', viewOf([], [
      video('02.mkv', '/Frieren/02.mkv'),
      video('01.mkv', '/Frieren/01.mkv')
    ])]
  ]);
  const groups = aggregatePosterWall('local', 'r1', '/', viewOf([frierenFolder], []), children);
  assert.equal(groups.length, 1);
  const g = groups[0];
  assert.equal(g.kind, 'tv');
  assert.equal(g.title, 'Frieren');
  assert.equal(g.parsed.query, 'frieren');
  assert.equal(g.badge, '2 集');
  assert.equal(g.seasons.length, 1);
  assert.equal(g.seasons[0].season, 1);
  assert.deepEqual(g.seasons[0].episodes.map((e) => e.episode), [1, 2]);
  assert.equal(g.seasons[0].episodes[0].folderPath, '/Frieren');
  assert.deepEqual(g.deletableTarget, { path: '/Frieren', name: 'Frieren', directory: true });
}

// 3a. 多个季文件夹合并（同级 Game.of.Thrones.S01 + Game.of.Thrones.S02）
{
  const s1 = folder('Game.of.Thrones.S01', '/Game.of.Thrones.S01', 2, 0);
  const s2 = folder('Game.of.Thrones.S02', '/Game.of.Thrones.S02', 1, 0);
  const children = new Map([
    ['/Game.of.Thrones.S01', viewOf([], [
      video('01.mkv', '/Game.of.Thrones.S01/01.mkv'),
      video('02.mkv', '/Game.of.Thrones.S01/02.mkv')
    ])],
    ['/Game.of.Thrones.S02', viewOf([], [
      video('01.mkv', '/Game.of.Thrones.S02/01.mkv'),
      video('Game.of.Thrones.S03E01.mkv', '/Game.of.Thrones.S02/Game.of.Thrones.S03E01.mkv')
    ])]
  ]);
  const groups = aggregatePosterWall('server', 'srv1', '/', viewOf([s1, s2], []), children);
  assert.equal(groups.length, 1);
  const g = groups[0];
  assert.equal(g.kind, 'tv');
  assert.equal(g.title, 'Game of Thrones');
  assert.equal(g.parsed.query, 'game of thrones');
  assert.equal(g.badge, '4 集');
  assert.equal(g.deletableTarget, undefined);
  assert.deepEqual(g.seasons.map((s) => s.season), [1, 2, 3]);
  assert.deepEqual(g.seasons[0].episodes.map((e) => e.episode), [1, 2]);
  assert.deepEqual(g.seasons[1].episodes.map((e) => e.episode), [1]);
  assert.deepEqual(g.seasons[2].episodes.map((e) => e.episode), [1]);
}

// 3b. 当前目录 dirPath = 'Frieren' 下并列 Season 1 + Season 2 合并，及单个裸季文件夹保留 deletableTarget
{
  const s1 = folder('Season 1', '/Anime/Frieren/Season 1', 2, 0);
  const s2 = folder('Season 2', '/Anime/Frieren/Season 2', 1, 0);
  const children = new Map([
    ['/Anime/Frieren/Season 1', viewOf([], [
      video('01.mkv', '/Anime/Frieren/Season 1/01.mkv'),
      video('02.mkv', '/Anime/Frieren/Season 1/02.mkv')
    ])],
    ['/Anime/Frieren/Season 2', viewOf([], [
      video('01.mkv', '/Anime/Frieren/Season 2/01.mkv')
    ])]
  ]);
  const merged = aggregatePosterWall('local', 'r1', '/Anime/Frieren', viewOf([s1, s2], []), children);
  assert.equal(merged.length, 1);
  assert.equal(merged[0].kind, 'tv');
  assert.equal(merged[0].title, 'Frieren');
  assert.equal(merged[0].badge, '3 集');
  assert.equal(merged[0].deletableTarget, undefined);
  assert.deepEqual(merged[0].seasons.map((s) => s.season), [1, 2]);

  const singleSeason = aggregatePosterWall('local', 'r1', 'Frieren', viewOf([folder('第二季', 'Frieren/第二季')], []), new Map([
    ['Frieren/第二季', viewOf([], [video('01.mkv', 'Frieren/第二季/01.mkv')])]
  ]));
  assert.equal(singleSeason.length, 1);
  assert.equal(singleSeason[0].kind, 'tv');
  assert.equal(singleSeason[0].title, 'Frieren');
  assert.equal(singleSeason[0].seasons[0].season, 2);
  assert.equal(singleSeason[0].seasons[0].episodes[0].seasonKnown, true);
  assert.deepEqual(singleSeason[0].deletableTarget, {
    path: 'Frieren/第二季',
    name: '第二季',
    directory: true
  });
}

{
  const groups = aggregatePosterWall('local', 'r1', '/', viewOf([], [video('Show.E01.mkv')]), new Map());
  assert.equal(groups[0].seasons[0].episodes[0].season, 1);
  assert.equal(groups[0].seasons[0].episodes[0].seasonKnown, false);
}

// 3c. 具名剧集文件夹内含 Season 1 / S01 子目录
{
  const show = folder('Frieren', '/Frieren', 0, 2);
  const children = new Map([
    ['/Frieren', viewOf([
      folder('Season 1', '/Frieren/Season 1', 1, 0),
      folder('S02', '/Frieren/S02', 1, 0)
    ], [])],
    ['/Frieren/Season 1', viewOf([], [video('01.mkv', '/Frieren/Season 1/01.mkv')])],
    ['/Frieren/S02', viewOf([], [video('01.mkv', '/Frieren/S02/01.mkv')])]
  ]);
  const groups = aggregatePosterWall('local', 'r1', '/', viewOf([show], []), children);
  assert.equal(groups.length, 1);
  assert.equal(groups[0].kind, 'tv');
  assert.equal(groups[0].badge, '2 集');
  assert.deepEqual(groups[0].seasons.map((s) => s.season), [1, 2]);
  assert.deepEqual(groups[0].deletableTarget, { path: '/Frieren', name: 'Frieren', directory: true });
}

// 4. 单视频电影（文件直放 & 单视频电影文件夹）
{
  const direct = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([], [video('The.Matrix.1999.1080p.mkv')]),
    new Map()
  );
  assert.equal(direct.length, 1);
  assert.equal(direct[0].kind, 'movie');
  assert.equal(direct[0].title, 'The Matrix');
  assert.equal(direct[0].parsed.query, 'the matrix');
  assert.equal(direct[0].parsed.year, 1999);
  assert.equal(direct[0].badge, undefined);
  assert.deepEqual(direct[0].seasons, []);
  assert.equal(direct[0].video?.relativePath, '/The.Matrix.1999.1080p.mkv');
  assert.deepEqual(direct[0].deletableTarget, {
    path: '/The.Matrix.1999.1080p.mkv',
    name: 'The.Matrix.1999.1080p.mkv',
    directory: false
  });

  const movieFolder = folder('Spirited.Away.2001', '/Spirited.Away.2001', 1, 0);
  const folderGroups = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([movieFolder], []),
    new Map([['/Spirited.Away.2001', viewOf([], [video('Spirited.Away.2001.1080p.mkv', '/Spirited.Away.2001/Spirited.Away.2001.1080p.mkv')])]])
  );
  assert.equal(folderGroups.length, 1);
  assert.equal(folderGroups[0].kind, 'movie');
  assert.equal(folderGroups[0].title, 'Spirited Away');
  assert.equal(folderGroups[0].badge, undefined);
  assert.equal(folderGroups[0].video?.name, 'Spirited.Away.2001.1080p.mkv');
  assert.deepEqual(folderGroups[0].deletableTarget, {
    path: '/Spirited.Away.2001',
    name: 'Spirited.Away.2001',
    directory: true
  });
}

// 5. 混合目录排序与未识别保留原名
{
  const misc = folder('Misc', '/Misc', 0, 0);
  const zeta = folder('Zeta', '/Zeta', 2, 0);
  const frieren = folder('Frieren', '/Frieren', 1, 0);
  const children = new Map([
    ['/Misc', viewOf([], [])],
    ['/Zeta', viewOf([], [
      video('A.1999.mkv', '/Zeta/A.1999.mkv'),
      video('B.2000.mkv', '/Zeta/B.2000.mkv')
    ])],
    ['/Frieren', viewOf([], [video('01.mkv', '/Frieren/01.mkv')])]
  ]);
  const view = viewOf(
    [zeta, misc, frieren],
    [
      video('1080p.mkv'),
      video('The.Matrix.1999.1080p.mkv'),
      video('4k.mp4'),
      video('Breaking.Bad.S01E01.mkv'),
      video('Breaking.Bad.S01E02.mkv')
    ]
  );
  const groups = aggregatePosterWall('local', 'r1', '/', view, children);
  assert.deepEqual(
    groups.map((g) => [g.kind, g.title]),
    [
      ['movie', 'A'],
      ['movie', 'B'],
      ['tv', 'Breaking Bad'],
      ['tv', 'Frieren'],
      ['movie', 'The Matrix'],
      ['unrecognized-folder', 'Misc'],
      ['unrecognized-video', '4k.mp4'],
      ['unrecognized-video', '1080p.mkv']
    ]
  );
  assert.deepEqual(groups[5].deletableTarget, { path: '/Misc', name: 'Misc', directory: true });
  assert.deepEqual(groups[7].deletableTarget, { path: '/1080p.mkv', name: '1080p.mkv', directory: false });
}

// 6. matchKey 16 位十六进制哈希 & 源码无日志/无 any 检查
{
  const view = viewOf(
    [folder('Frieren', '/Frieren'), folder('Misc', '/Misc')],
    [video('The.Matrix.1999.1080p.mkv'), video('1080p.mkv')]
  );
  const children = new Map([
    ['/Frieren', viewOf([], [video('01.mkv', '/Frieren/01.mkv')])],
    ['/Misc', viewOf([], [])]
  ]);
  const localGroups = aggregatePosterWall('local', 'rootA', '/', view, children);
  const serverGroups = aggregatePosterWall('server', 'rootA', '/', view, children);
  assert.equal(localGroups.length, 4);
  for (const g of localGroups) {
    assert.match(g.matchKey, /^[0-9a-f]{16}$/);
    assert.ok(!g.id.includes('/'), `id must not contain plaintext path: ${g.id}`);
    assert.ok(!g.matchKey.includes('/'));
  }
  assert.notEqual(localGroups[0].matchKey, serverGroups[0].matchKey);
  assert.equal(localGroups[1].matchKey, matchKey('local', 'rootA', '/The.Matrix.1999.1080p.mkv'));
  assert.equal(localGroups[2].matchKey, matchKey('local', 'rootA', '/Misc'));
  assert.equal(localGroups[3].matchKey, matchKey('local', 'rootA', '/1080p.mkv'));

  const src = readFileSync(new URL('../entry/src/main/ets/media/PosterAggregateModel.ts', import.meta.url), 'utf8');
  assert.ok(!/console\.|hilog|recordDiagnostic|Logger/.test(src), 'PosterAggregateModel must not log');
  assert.ok(!/\bany\b/.test(src), 'PosterAggregateModel must keep ArkTS strict typing without any');
}

// 7. 边界场景：中文季合并、根目录裸季、同集号自然序、混合文件夹
{
  const cjk = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('进击的巨人 第一季', '/进击的巨人 第一季'), folder('进击的巨人 第二季', '/进击的巨人 第二季')], []),
    new Map([
      ['/进击的巨人 第一季', viewOf([], [video('01.mkv', '/进击的巨人 第一季/01.mkv')])],
      ['/进击的巨人 第二季', viewOf([], [video('01.mkv', '/进击的巨人 第二季/01.mkv')])]
    ])
  );
  assert.equal(cjk.length, 1);
  assert.equal(cjk[0].kind, 'tv');
  assert.equal(cjk[0].title, '进击的巨人');
  assert.equal(cjk[0].badge, '2 集');
  assert.deepEqual(cjk[0].seasons.map((s) => s.season), [1, 2]);

  const bareAtRoot = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Season 1', '/Season 1')], []),
    new Map([['/Season 1', viewOf([], [video('01.mkv', '/Season 1/01.mkv')])]])
  );
  assert.equal(bareAtRoot.length, 1);
  assert.equal(bareAtRoot[0].kind, 'unrecognized-folder');
  assert.equal(bareAtRoot[0].title, 'Season 1');

  const mixedFolder = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Mixed', '/Mixed')], []),
    new Map([['/Mixed', viewOf([], [
      video('The.Matrix.1999.mkv', '/Mixed/The.Matrix.1999.mkv'),
      video('Breaking.Bad.S01E01.mkv', '/Mixed/Breaking.Bad.S01E01.mkv')
    ])]])
  );
  assert.deepEqual(mixedFolder.map((g) => [g.kind, g.title]),
    [['tv', 'Breaking Bad'], ['movie', 'The Matrix']]);
  assert.equal(mixedFolder[0].deletableTarget, undefined);
  assert.equal(mixedFolder[1].deletableTarget?.path, '/Mixed/The.Matrix.1999.mkv');

  const dupEp = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([], [
      video('Show.S01E01.1080p.mkv'),
      video('Show.S01E01.720p.mkv')
    ]),
    new Map()
  );
  assert.equal(dupEp.length, 1);
  assert.equal(dupEp[0].kind, 'tv');
  assert.deepEqual(dupEp[0].seasons[0].episodes.map((e) => e.video.name), ['Show.S01E01.720p.mkv']);
}

// 8. Review Fix Round 1 回归测试：空季文件夹不生成 0 集 TV、数字开头电影文件夹、无空格中文剧名
{
  const emptySeasonFolder = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Game.of.Thrones.S01', '/Game.of.Thrones.S01')], []),
    new Map([['/Game.of.Thrones.S01', viewOf([], [])]])
  );
  assert.equal(emptySeasonFolder.length, 1);
  assert.equal(emptySeasonFolder[0].kind, 'unrecognized-folder');
  assert.equal(emptySeasonFolder[0].title, 'Game.of.Thrones.S01');

  const unexpandedSeasonSubfolders = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Frieren', '/Frieren')], []),
    new Map([['/Frieren', viewOf([folder('Season 1', '/Frieren/Season 1')], [])]])
  );
  assert.equal(unexpandedSeasonSubfolders.length, 1);
  assert.equal(unexpandedSeasonSubfolders[0].kind, 'unrecognized-folder');

  const numberedMovie = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('12 Angry Men', '/12 Angry Men')], []),
    new Map([['/12 Angry Men', viewOf([], [video('12.Angry.Men.1957.1080p.mkv', '/12 Angry Men/12.Angry.Men.1957.1080p.mkv')])]])
  );
  assert.equal(numberedMovie.length, 1);
  assert.equal(numberedMovie[0].kind, 'movie');
  assert.equal(numberedMovie[0].title, '12 Angry Men');
  assert.equal(numberedMovie[0].parsed.isEpisode, false);
  assert.equal(numberedMovie[0].parsed.year, 1957);

  const compactCjk = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([], [video('进击的巨人S01E01.mkv')]),
    new Map()
  );
  assert.equal(compactCjk.length, 1);
  assert.equal(compactCjk[0].kind, 'tv');
  assert.equal(compactCjk[0].title, '进击的巨人');
}

// 9. 用户反馈 #1：视频文件名优先、深层杂项文件夹探测与拆分、无剧名集文件回溯父目录
{
  // (a) 杂项外层文件夹 Download/NewFolder/Breaking.Bad.S01E01.mkv + S01E02.mkv 按视频文件名识别为 Breaking Bad
  const miscDownload = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Download', '/Download')], []),
    new Map([
      ['/Download', viewOf([folder('NewFolder', '/Download/NewFolder')], [])],
      ['/Download/NewFolder', viewOf([], [
        video('Breaking.Bad.S01E01.mkv', '/Download/NewFolder/Breaking.Bad.S01E01.mkv'),
        video('Breaking.Bad.S01E02.mkv', '/Download/NewFolder/Breaking.Bad.S01E02.mkv')
      ])]
    ])
  );
  assert.equal(miscDownload.length, 1);
  assert.equal(miscDownload[0].kind, 'tv');
  assert.equal(miscDownload[0].title, 'Breaking Bad');
  assert.equal(miscDownload[0].parsed.query, 'breaking bad');
  assert.equal(miscDownload[0].badge, '2 集');
  assert.deepEqual(miscDownload[0].seasons[0].episodes.map((e) => e.episode), [1, 2]);
  assert.deepEqual(miscDownload[0].deletableTarget, {
    path: '/Download',
    name: 'Download',
    directory: true
  });

  // (b) 混合多层文件夹内同时包含 A 剧、B 剧、1 部电影和 1 个无法识别散视频，展开为独立作品，删除范围限于具体文件
  const multiMixed = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('新番', '/新番')], []),
    new Map([
      ['/新番', viewOf([
        folder('PackA', '/新番/PackA'),
        folder('Movies', '/新番/Movies')
      ], [
        video('ShowB.S02E01.mkv', '/新番/ShowB.S02E01.mkv'),
        video('1080p.mkv', '/新番/1080p.mkv')
      ])],
      ['/新番/PackA', viewOf([], [
        video('ShowA.S01E01.mkv', '/新番/PackA/ShowA.S01E01.mkv'),
        video('ShowA.S01E02.mkv', '/新番/PackA/ShowA.S01E02.mkv')
      ])],
      ['/新番/Movies', viewOf([], [
        video('Inception.2010.1080p.mkv', '/新番/Movies/Inception.2010.1080p.mkv')
      ])]
    ])
  );
  assert.deepEqual(multiMixed.map((g) => [g.kind, g.title]),
    [['movie', 'Inception'], ['tv', 'ShowA'], ['tv', 'ShowB'], ['unrecognized-video', '1080p.mkv']]);
  assert.equal(multiMixed[0].deletableTarget?.path, '/新番/Movies/Inception.2010.1080p.mkv');
  assert.equal(multiMixed[1].deletableTarget, undefined);
  assert.equal(multiMixed[2].deletableTarget, undefined);
  assert.equal(multiMixed[3].deletableTarget?.path, '/新番/1080p.mkv');

  // (c) 无剧名集文件 Frieren/Season 2/01.mkv 回溯父目录识别为 Frieren 第 2 季（含更深层外层目录）
  const deepBareEpisodes = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Anime', '/Anime')], []),
    new Map([
      ['/Anime', viewOf([folder('Frieren', '/Anime/Frieren')], [])],
      ['/Anime/Frieren', viewOf([folder('Season 2', '/Anime/Frieren/Season 2')], [])],
      ['/Anime/Frieren/Season 2', viewOf([], [
        video('01.mkv', '/Anime/Frieren/Season 2/01.mkv'),
        video('02.mkv', '/Anime/Frieren/Season 2/02.mkv')
      ])]
    ])
  );
  assert.equal(deepBareEpisodes.length, 1);
  assert.equal(deepBareEpisodes[0].kind, 'tv');
  assert.equal(deepBareEpisodes[0].title, 'Frieren');
  assert.equal(deepBareEpisodes[0].parsed.query, 'frieren');
  assert.equal(deepBareEpisodes[0].seasons.length, 1);
  assert.equal(deepBareEpisodes[0].seasons[0].season, 2);
  assert.deepEqual(deepBareEpisodes[0].seasons[0].episodes.map((e) => e.episode), [1, 2]);
}

// 10. folderHasVideos & 过滤无视频的服务器文件夹
{
  // (a) folderHasVideos: true / false / undefined（未扫描、深层失败子目录、兄弟含视频）
  const tree = new Map([
    ['/Empty', viewOf([], [])],
    ['/Subs', viewOf([folder('Fonts', '/Subs/Fonts')], [])],
    ['/Subs/Fonts', viewOf([], [])],
    ['/Direct', viewOf([], [video('clip.mkv', '/Direct/clip.mkv')])],
    ['/Nested', viewOf([folder('S1', '/Nested/S1')], [])],
    ['/Nested/S1', viewOf([], [video('01.mkv', '/Nested/S1/01.mkv')])],
    ['/PartialFailed', viewOf([folder('Broken', '/PartialFailed/Broken'), folder('EmptySub', '/PartialFailed/EmptySub')], [])],
    ['/PartialFailed/EmptySub', viewOf([], [])],
    ['/PartialHasVideo', viewOf([folder('Broken', '/PartialHasVideo/Broken'), folder('Good', '/PartialHasVideo/Good')], [])],
    ['/PartialHasVideo/Good', viewOf([], [video('ok.mkv', '/PartialHasVideo/Good/ok.mkv')])]
  ]);
  assert.equal(folderHasVideos('/Unscanned', tree), undefined);
  assert.equal(folderHasVideos('/Empty', tree), false);
  assert.equal(folderHasVideos('/Subs', tree), false);
  assert.equal(folderHasVideos('/Direct', tree), true);
  assert.equal(folderHasVideos('/Nested', tree), true);
  assert.equal(folderHasVideos('/PartialFailed', tree), undefined);
  assert.equal(folderHasVideos('/PartialHasVideo', tree), true);

  // (b) 扫描确认为空也保留目录卡片，避免浏览中的重排。
  const serverView = viewOf([
    folder('Subs', '/Subs'),
    folder('Empty', '/Empty'),
    folder('Unscanned', '/Unscanned'),
    folder('PartialFailed', '/PartialFailed'),
    folder('Frieren', '/Frieren')
  ], []);
  const serverChildren = new Map([
    ['/Subs', viewOf([folder('Fonts', '/Subs/Fonts')], [])],
    ['/Subs/Fonts', viewOf([], [])],
    ['/Empty', viewOf([], [])],
    ['/PartialFailed', viewOf([folder('Broken', '/PartialFailed/Broken')], [])],
    ['/Frieren', viewOf([], [video('01.mkv', '/Frieren/01.mkv')])]
  ]);
  const serverGroups = aggregatePosterWall('server', 'srv1', '/', serverView, serverChildren);
  assert.deepEqual(
    serverGroups.map((g) => [g.kind, g.title]),
    [
      ['tv', 'Frieren'],
      ['unrecognized-folder', 'PartialFailed'],
      ['unrecognized-folder', 'Unscanned']
    ]
  );

  // (c) 本地文件夹不受服务器无视频过滤影响
  const localGroups = aggregatePosterWall('local', 'loc1', '/', serverView, serverChildren);
  assert.deepEqual(
    localGroups.map((g) => [g.kind, g.title]),
    [
      ['tv', 'Frieren'],
      ['unrecognized-folder', 'Empty'],
      ['unrecognized-folder', 'PartialFailed'],
      ['unrecognized-folder', 'Subs'],
      ['unrecognized-folder', 'Unscanned']
    ]
  );
}

// 11. 剧场版保持独立电影卡 + 按 TMDB TV ID 合并同名/异名剧集
{
  // (a) Gekijouban DanMachi 剧场版独立成电影卡，与 DanMachi TV 剧集和无关电影各自展示
  const danmachiView = viewOf(
    [folder('DanMachi', '/DanMachi')],
    [
      video('Gekijouban.DanMachi.Arrow.of.the.Orion.2019.1080p.mkv', '/Gekijouban.DanMachi.Arrow.of.the.Orion.2019.1080p.mkv'),
      video('The.Matrix.1999.1080p.mkv', '/The.Matrix.1999.1080p.mkv')
    ]
  );
  const danmachiChildren = new Map([
    ['/DanMachi', viewOf([], [
      video('DanMachi.S01E01.1080p.mkv', '/DanMachi/DanMachi.S01E01.1080p.mkv'),
      video('DanMachi.S01E02.1080p.mkv', '/DanMachi/DanMachi.S01E02.1080p.mkv')
    ])]
  ]);
  const danmachiGroups = aggregatePosterWall('local', 'r1', '/', danmachiView, danmachiChildren);
  assert.equal(danmachiGroups.length, 3);
  const danmachiTv = danmachiGroups.find((g) => g.kind === 'tv');
  const danmachiMovies = danmachiGroups.filter((g) => g.kind === 'movie');
  assert.ok(danmachiTv !== undefined);
  assert.equal(danmachiTv.title, 'DanMachi');
  assert.equal(danmachiTv.badge, '2 集');
  assert.equal(danmachiTv.movies, undefined);
  assert.equal(danmachiMovies.length, 2);
  assert.ok(danmachiMovies.some((m) => m.video?.name === 'Gekijouban.DanMachi.Arrow.of.the.Orion.2019.1080p.mkv'));
  assert.ok(danmachiMovies.some((m) => m.title === 'The Matrix'));

  // (b) 中文剧场版独立成电影卡，不归入中文 TV 剧集
  const cjkMovieGroups = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([], [
      video('鬼灭之刃 S01E01.mkv'),
      video('鬼灭之刃 剧场版 无限列车篇 2020.mkv')
    ]),
    new Map()
  );
  assert.equal(cjkMovieGroups.length, 2);
  const cjkTv = cjkMovieGroups.find((g) => g.kind === 'tv');
  const cjkMovie = cjkMovieGroups.find((g) => g.kind === 'movie');
  assert.ok(cjkTv !== undefined);
  assert.equal(cjkTv.movies, undefined);
  assert.equal(cjkMovie?.video?.name, '鬼灭之刃 剧场版 无限列车篇 2020.mkv');

  // (c) mergeGroupsByTmdbId: Claymore (19 eps, S01E02..E20) + 大剑 (1 ep, S01E01) 合并为 20 集
  const claymoreVideos = [];
  for (let ep = 2; ep <= 20; ep++) {
    const num = String(ep).padStart(2, '0');
    claymoreVideos.push(video(`Claymore.S01E${num}.mkv`, `/Claymore/Claymore.S01E${num}.mkv`));
  }
  const rawSplit = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Claymore', '/Claymore')], [video('大剑.S01E01.mkv', '/大剑.S01E01.mkv')]),
    new Map([['/Claymore', viewOf([], claymoreVideos)]])
  );
  assert.equal(rawSplit.length, 2);
  const claymoreGroup = rawSplit.find((g) => g.title === 'Claymore');
  const dajianGroup = rawSplit.find((g) => g.title === '大剑');
  assert.ok(claymoreGroup !== undefined && dajianGroup !== undefined);

  const sharedMatch = { id: 12718, kind: 'tv', posterPath: '/c.jpg' };
  const merged = mergeGroupsByTmdbId(rawSplit, (key) =>
    key === claymoreGroup.matchKey || key === dajianGroup.matchKey ? sharedMatch : undefined
  );
  assert.equal(merged.length, 1);
  assert.equal(merged[0].kind, 'tv');
  assert.equal(merged[0].title, 'Claymore');
  assert.equal(merged[0].matchKey, claymoreGroup.matchKey);
  assert.equal(merged[0].badge, '20 集');
  assert.equal(merged[0].deletableTarget, undefined);
  assert.equal(merged[0].seasons.length, 1);
  assert.equal(merged[0].seasons[0].season, 1);
  assert.deepEqual(
    merged[0].seasons[0].episodes.map((e) => e.episode),
    Array.from({ length: 20 }, (_, i) => i + 1)
  );

  // (d) 未匹配或不同 TMDB ID 的 TV 剧集保持独立
  const unmatched = mergeGroupsByTmdbId(rawSplit, () => undefined);
  assert.equal(unmatched.length, 2);
  const differentIds = mergeGroupsByTmdbId(rawSplit, (key) =>
    key === claymoreGroup.matchKey
      ? { id: 12718, kind: 'tv', posterPath: '/c.jpg' }
      : { id: 99999, kind: 'tv', posterPath: '/other.jpg' }
  );
  assert.equal(differentIds.length, 2);
}

// 12. 真实下载目录回归测试：集数范围目录首集不被排除、Part1/Part2 合并、OP/ED 归入特典、容器目录回溯、含数字中文片名电影
{
  // (a) [DBD-Raws][大剑][01-26TV全集+特典映像] 含 [01] 与 [02] -> 1 个大剑 TV 海报（2 集），0 个未识别视频
  const dajianDir = '[DBD-Raws][大剑][01-26TV全集+特典映像][1080P][BDRip][HEVC-10bit][FLAC]';
  const dajianGroups = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder(dajianDir, `/${dajianDir}`)], []),
    new Map([[`/${dajianDir}`, viewOf([], [
      video('[DBD-Raws][大剑][01][1080P][BDRip][HEVC-10bit][FLAC].mkv', `/${dajianDir}/[DBD-Raws][大剑][01][1080P][BDRip][HEVC-10bit][FLAC].mkv`),
      video('[DBD-Raws][大剑][02][1080P][BDRip][HEVC-10bit][FLAC].mkv', `/${dajianDir}/[DBD-Raws][大剑][02][1080P][BDRip][HEVC-10bit][FLAC].mkv`)
    ])]])
  );
  assert.equal(dajianGroups.length, 1);
  assert.equal(dajianGroups[0].kind, 'tv');
  assert.equal(dajianGroups[0].parsed.query, '大剑');
  assert.equal(dajianGroups[0].badge, '2 集');
  assert.deepEqual(dajianGroups[0].seasons[0].episodes.map((e) => e.episode), [1, 2]);
  assert.equal(dajianGroups.filter((g) => g.kind === 'unrecognized-video').length, 0);

  // (b) Gintama Part1 / Part2 合并为 1 个 gintama TV 海报
  const gintamaGroups = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Gintama Part1', '/Gintama Part1'), folder('Gintama Part2', '/Gintama Part2')], []),
    new Map([
      ['/Gintama Part1', viewOf([], [
        video('Gintama Part1 - 01.mkv', '/Gintama Part1/Gintama Part1 - 01.mkv'),
        video('Gintama Part1 - 02.mkv', '/Gintama Part1/Gintama Part1 - 02.mkv')
      ])],
      ['/Gintama Part2', viewOf([], [
        video('Gintama Part2 - 03.mkv', '/Gintama Part2/Gintama Part2 - 03.mkv'),
        video('Gintama Part2 - 04.mkv', '/Gintama Part2/Gintama Part2 - 04.mkv')
      ])]
    ])
  );
  assert.equal(gintamaGroups.length, 1);
  assert.equal(gintamaGroups[0].kind, 'tv');
  assert.equal(gintamaGroups[0].parsed.query, 'gintama');
  assert.equal(gintamaGroups[0].badge, '4 集');
  assert.deepEqual(gintamaGroups[0].seasons[0].episodes.map((e) => e.episode), [1, 2, 3, 4]);

  // (c) Neon Genesis Evangelion - OP.mkv / ED.mkv 不作为独立电影，归入 Season 0
  const evaOpEd = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([], [
      video('Neon Genesis Evangelion - 01.mkv'),
      video('Neon Genesis Evangelion - OP.mkv'),
      video('Neon Genesis Evangelion - ED.mkv')
    ]),
    new Map()
  );
  assert.equal(evaOpEd.length, 1);
  assert.equal(evaOpEd[0].kind, 'tv');
  assert.equal(evaOpEd[0].parsed.query, 'neon genesis evangelion');
  assert.deepEqual(evaOpEd[0].seasons.map((s) => [s.season, s.episodes.length]), [[0, 2], [1, 1]]);
  assert.equal(evaOpEd.filter((g) => g.kind === 'movie').length, 0);

  // (d) 通用容器目录 EVA新世纪福音战士/旧TV+剧场版 及 Show/Vol.1 回溯到父剧名
  const evaContainer = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('EVA新世纪福音战士', '/EVA新世纪福音战士')], []),
    new Map([
      ['/EVA新世纪福音战士', viewOf([folder('旧TV+剧场版', '/EVA新世纪福音战士/旧TV+剧场版')], [])],
      ['/EVA新世纪福音战士/旧TV+剧场版', viewOf([], [
        video('01.mkv', '/EVA新世纪福音战士/旧TV+剧场版/01.mkv'),
        video('02.mkv', '/EVA新世纪福音战士/旧TV+剧场版/02.mkv')
      ])]
    ])
  );
  assert.equal(evaContainer.length, 1);
  assert.equal(evaContainer[0].kind, 'tv');
  assert.equal(evaContainer[0].title, 'EVA新世纪福音战士');
  assert.equal(evaContainer[0].parsed.query, 'eva 新世纪福音战士');
  assert.equal(evaContainer[0].badge, '2 集');

  const volContainer = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Monster', '/Monster')], []),
    new Map([
      ['/Monster', viewOf([folder('Vol.1', '/Monster/Vol.1'), folder('Vol 2', '/Monster/Vol 2')], [])],
      ['/Monster/Vol.1', viewOf([], [video('01.mkv', '/Monster/Vol.1/01.mkv')])],
      ['/Monster/Vol 2', viewOf([], [video('02.mkv', '/Monster/Vol 2/02.mkv')])]
    ])
  );
  assert.equal(volContainer.length, 1);
  assert.equal(volContainer[0].kind, 'tv');
  assert.equal(volContainer[0].title, 'Monster');
  assert.equal(volContainer[0].parsed.query, 'monster');
  assert.equal(volContainer[0].badge, '2 集');

  // (e) 含数字中文片名电影 和莎莫的500天 (2009) 识别为 movie
  const summer500 = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([], [
      video('和莎莫的500天 (2009).mkv'),
      video('和莎莫的500天.500.Days.of.Summer.2009.1080p.mkv')
    ]),
    new Map()
  );
  assert.equal(summer500.length, 2);
  assert.equal(summer500[0].kind, 'movie');
  assert.equal(summer500[0].parsed.query, '和莎莫的500天');
  assert.equal(summer500[0].parsed.year, 2009);
  assert.equal(summer500[1].kind, 'movie');
  assert.equal(summer500[1].parsed.year, 2009);
}

// 13. Anitomy & Jellyfin 强化回归：孤立 OP 不成独立卡片、IV02 归入 Season 0、Vol.01/Vol.02 回溯父剧名、Ed Wood 仍为电影
{
  // (a) 孤立的 [Fussoir] Neon Genesis Evangelion - OP [1080P].mkv 不生成独立 movie 或 tv 海报（顶层及子目录）
  const standaloneOp = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([], [video('[Fussoir] Neon Genesis Evangelion - OP [1080P].mkv')]),
    new Map()
  );
  assert.equal(standaloneOp.filter((g) => g.kind === 'movie' || g.kind === 'tv').length, 0);
  assert.equal(standaloneOp.length, 1);
  assert.equal(standaloneOp[0].kind, 'unrecognized-video');

  const folderOpOnly = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('OPs', '/OPs')], []),
    new Map([['/OPs', viewOf([], [video('[Fussoir] Neon Genesis Evangelion - OP [1080P].mkv', '/OPs/[Fussoir] Neon Genesis Evangelion - OP [1080P].mkv')])]])
  );
  assert.equal(folderOpOnly.filter((g) => g.kind === 'movie' || g.kind === 'tv').length, 0);
  assert.equal(folderOpOnly.length, 1);
  assert.equal(folderOpOnly[0].kind, 'unrecognized-folder');

  // (b) [VCB-Studio] Ueno-san wa Bukiyou [IV02] 吸收进 Ueno-san wa Bukiyou Season 0，而非 unrecognized-video
  const uenoDir = '[VCB-Studio] Ueno-san wa Bukiyou [Ma10p_1080p]';
  const uenoGroups = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder(uenoDir, `/${uenoDir}`)], []),
    new Map([[`/${uenoDir}`, viewOf([], [
      video('[VCB-Studio] Ueno-san wa Bukiyou [01][Ma10p_1080p][x265_aac].mkv', `/${uenoDir}/[VCB-Studio] Ueno-san wa Bukiyou [01][Ma10p_1080p][x265_aac].mkv`),
      video('[VCB-Studio] Ueno-san wa Bukiyou [IV02][Ma10p_1080p][x265_aac].mkv', `/${uenoDir}/[VCB-Studio] Ueno-san wa Bukiyou [IV02][Ma10p_1080p][x265_aac].mkv`)
    ])]])
  );
  assert.equal(uenoGroups.length, 1);
  assert.equal(uenoGroups[0].kind, 'tv');
  assert.equal(uenoGroups[0].parsed.query, 'ueno san wa bukiyou');
  assert.deepEqual(uenoGroups[0].seasons.map((s) => [s.season, s.episodes.length]), [[0, 1], [1, 1]]);
  assert.equal(uenoGroups.filter((g) => g.kind === 'unrecognized-video').length, 0);

  // (c) ShowName/Vol.01.mkv & Vol.02.mkv 归入 ShowName，而非 vol
  const volFiles = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('ShowName', '/ShowName')], []),
    new Map([['/ShowName', viewOf([], [
      video('Vol.01.mkv', '/ShowName/Vol.01.mkv'),
      video('Vol.02.mkv', '/ShowName/Vol.02.mkv')
    ])]])
  );
  assert.equal(volFiles.length, 1);
  assert.equal(volFiles[0].kind, 'tv');
  assert.equal(volFiles[0].title, 'ShowName');
  assert.equal(volFiles[0].parsed.query, 'showname');
  assert.equal(volFiles[0].badge, '2 集');
  assert.deepEqual(volFiles[0].seasons[0].episodes.map((e) => e.episode), [1, 2]);

  // (d) Ed Wood (1994).mkv 仍识别为独立 movie
  const edWood = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([], [video('Ed Wood (1994).mkv')]),
    new Map()
  );
  assert.equal(edWood.length, 1);
  assert.equal(edWood[0].kind, 'movie');
  assert.equal(edWood[0].title, 'Ed Wood');
  assert.equal(edWood[0].parsed.year, 1994);
}

// 14. Torrent 实测回归：EVA 新剧场版 4 部不互覆盖、Monster TV 2004 不生重复电影卡、La La Land 同 TMDB 电影去重
{
  // (a) EVA新世纪福音战士/新剧场版/ 含 4 部新剧场版电影（1.11：序、2.22：破、3.33：Q、3.0+1.01：终），全部保留不互覆盖
  const evaRebuildVideos = [
    video('新世纪福音战士新剧场版 1.11：序.mkv', '/EVA新世纪福音战士/新剧场版/新世纪福音战士新剧场版 1.11：序.mkv'),
    video('新世纪福音战士新剧场版 2.22：破.mkv', '/EVA新世纪福音战士/新剧场版/新世纪福音战士新剧场版 2.22：破.mkv'),
    video('新世纪福音战士新剧场版 3.33：Q.mkv', '/EVA新世纪福音战士/新剧场版/新世纪福音战士新剧场版 3.33：Q.mkv'),
    video('新世纪福音战士新剧场版 3.0+1.01：终.mkv', '/EVA新世纪福音战士/新剧场版/新世纪福音战士新剧场版 3.0+1.01：终.mkv')
  ];
  const evaMoviesOnly = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('EVA新世纪福音战士', '/EVA新世纪福音战士')], []),
    new Map([
      ['/EVA新世纪福音战士', viewOf([folder('新剧场版', '/EVA新世纪福音战士/新剧场版')], [])],
      ['/EVA新世纪福音战士/新剧场版', viewOf([], evaRebuildVideos)]
    ])
  );
  assert.equal(evaMoviesOnly.length, 4);
  assert.ok(evaMoviesOnly.every((g) => g.kind === 'movie'));
  assert.deepEqual(
    evaMoviesOnly.map((g) => g.video?.name).sort(),
    evaRebuildVideos.map((v) => v.name).sort()
  );

  // 同目录并存 TV 剧集与新剧场版时，TV 剧集与 4 部新剧场版各自独立出卡，不互覆盖、不丢失
  const evaTvAndRebuild = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('EVA新世纪福音战士', '/EVA新世纪福音战士')], []),
    new Map([
      ['/EVA新世纪福音战士', viewOf([
        folder('旧TV+剧场版', '/EVA新世纪福音战士/旧TV+剧场版'),
        folder('新剧场版', '/EVA新世纪福音战士/新剧场版')
      ], [])],
      ['/EVA新世纪福音战士/旧TV+剧场版', viewOf([], [
        video('01.mkv', '/EVA新世纪福音战士/旧TV+剧场版/01.mkv'),
        video('02.mkv', '/EVA新世纪福音战士/旧TV+剧场版/02.mkv')
      ])],
      ['/EVA新世纪福音战士/新剧场版', viewOf([], evaRebuildVideos)]
    ])
  );
  assert.equal(evaTvAndRebuild.length, 5);
  const evaTvGroup = evaTvAndRebuild.find((g) => g.kind === 'tv');
  const evaMovieGroups = evaTvAndRebuild.filter((g) => g.kind === 'movie');
  assert.ok(evaTvGroup !== undefined);
  assert.equal(evaTvGroup.title, 'EVA新世纪福音战士');
  assert.equal(evaTvGroup.badge, '2 集');
  assert.equal(evaTvGroup.movies, undefined);
  assert.equal(evaMovieGroups.length, 4);
  assert.deepEqual(
    evaMovieGroups.map((m) => m.video?.name).sort(),
    evaRebuildVideos.map((v) => v.name).sort()
  );

  // (b) Monster TV 2004/ 含 EP01..EP02 + 无集号 MONSTER.TV.2004.EX.avi -> 不生成重复 movie 卡片
  const monsterGroups = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([folder('Monster TV 2004', '/Monster TV 2004')], []),
    new Map([['/Monster TV 2004', viewOf([], [
      video('MONSTER.TV.2004.EP01.avi', '/Monster TV 2004/MONSTER.TV.2004.EP01.avi'),
      video('MONSTER.TV.2004.EP02.avi', '/Monster TV 2004/MONSTER.TV.2004.EP02.avi'),
      video('MONSTER.TV.2004.EX.avi', '/Monster TV 2004/MONSTER.TV.2004.EX.avi')
    ])]])
  );
  assert.equal(monsterGroups.filter((g) => g.kind === 'movie').length, 0);
  assert.equal(monsterGroups.length, 1);
  assert.equal(monsterGroups[0].kind, 'tv');
  assert.equal(monsterGroups[0].parsed.query, 'monster');
  assert.equal(monsterGroups[0].parsed.year, 2004);
  assert.deepEqual(monsterGroups[0].seasons.map((s) => [s.season, s.episodes.length]), [[0, 1], [1, 2]]);

  // (c) mergeGroupsByTmdbId: 两份不同 BluRay 版本的 La La Land (2017) 指向同一 TMDB movie/313369 -> 合并为 1 张电影卡片
  const laLaRaw = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf([
      folder('La.La.Land.2017.1080p.BluRay', '/La.La.Land.2017.1080p.BluRay'),
      folder('La.La.Land.2017.2160p.UHD.BluRay', '/La.La.Land.2017.2160p.UHD.BluRay')
    ], [
      video('The.Matrix.1999.1080p.mkv', '/The.Matrix.1999.1080p.mkv')
    ]),
    new Map([
      ['/La.La.Land.2017.1080p.BluRay', viewOf([], [
        video('La.La.Land.2017.1080p.BluRay.mkv', '/La.La.Land.2017.1080p.BluRay/La.La.Land.2017.1080p.BluRay.mkv')
      ])],
      ['/La.La.Land.2017.2160p.UHD.BluRay', viewOf([], [
        video('La.La.Land.2017.2160p.UHD.BluRay.mkv', '/La.La.Land.2017.2160p.UHD.BluRay/La.La.Land.2017.2160p.UHD.BluRay.mkv')
      ])]
    ])
  );
  const laLaMovies = laLaRaw.filter((g) => g.kind === 'movie' && g.title === 'La La Land');
  assert.equal(laLaMovies.length, 2);
  const matrixGroup = laLaRaw.find((g) => g.title === 'The Matrix');
  assert.ok(matrixGroup !== undefined);

  const laLaMatch = { id: 313369, kind: 'movie', posterPath: '/lala.jpg' };
  const matrixMatch = { id: 603, kind: 'movie', posterPath: '/matrix.jpg' };
  const laLaMerged = mergeGroupsByTmdbId(laLaRaw, (key) => {
    if (key === laLaMovies[0].matchKey || key === laLaMovies[1].matchKey) return laLaMatch;
    if (key === matrixGroup.matchKey) return matrixMatch;
    return undefined;
  });
  assert.equal(laLaMerged.length, 2);
  assert.deepEqual(laLaMerged.map((g) => [g.kind, g.title]), [
    ['movie', 'La La Land'],
    ['movie', 'The Matrix']
  ]);
  assert.equal(laLaMerged[0].matchKey, laLaMovies[0].matchKey);
}

// 15. 方案 A 回归：集号高度重叠的多版本同 TMDB TV 保留各自卡片，集号互补的同 TMDB TV 仍合并
{
  const evaCnDir = 'EVA新世纪福音战士';
  const evaEnDir = '[Fussoir][Neon Genesis Evangelion][1080P]';
  const evaCnVideos = [];
  for (let ep = 1; ep <= 25; ep++) {
    const num = String(ep).padStart(2, '0');
    evaCnVideos.push(video(`${num}.mkv`, `/${evaCnDir}/旧TV+剧场版/${num}.mkv`));
  }
  const evaEnVideos = [];
  for (let ep = 1; ep <= 26; ep++) {
    const num = String(ep).padStart(2, '0');
    evaEnVideos.push(video(`[Fussoir] Neon Genesis Evangelion - ${num} [1080P].mkv`, `/${evaEnDir}/[Fussoir] Neon Genesis Evangelion - ${num} [1080P].mkv`));
  }
  const claymoreVideos = [];
  for (let ep = 2; ep <= 20; ep++) {
    const num = String(ep).padStart(2, '0');
    claymoreVideos.push(video(`Claymore.S01E${num}.mkv`, `/Claymore/Claymore.S01E${num}.mkv`));
  }

  const raw = aggregatePosterWall(
    'local',
    'r1',
    '/',
    viewOf(
      [folder(evaCnDir, `/${evaCnDir}`), folder(evaEnDir, `/${evaEnDir}`), folder('Claymore', '/Claymore')],
      [video('大剑.S01E01.mkv', '/大剑.S01E01.mkv')]
    ),
    new Map([
      [`/${evaCnDir}`, viewOf([folder('旧TV+剧场版', `/${evaCnDir}/旧TV+剧场版`)], [])],
      [`/${evaCnDir}/旧TV+剧场版`, viewOf([], evaCnVideos)],
      [`/${evaEnDir}`, viewOf([], evaEnVideos)],
      ['/Claymore', viewOf([], claymoreVideos)]
    ])
  );
  assert.equal(raw.length, 4);
  const evaCn = raw.find((g) => g.parsed.query === 'eva 新世纪福音战士');
  const evaEn = raw.find((g) => g.parsed.query === 'neon genesis evangelion');
  const claymore = raw.find((g) => g.title === 'Claymore');
  const dajian = raw.find((g) => g.title === '大剑');
  assert.ok(evaCn !== undefined && evaEn !== undefined && claymore !== undefined && dajian !== undefined);

  const evaMatch = { id: 890, kind: 'tv', posterPath: '/eva.jpg' };
  const claymoreMatch = { id: 12718, kind: 'tv', posterPath: '/claymore.jpg' };
  const merged = mergeGroupsByTmdbId(raw, (key) => {
    if (key === evaCn.matchKey || key === evaEn.matchKey) return evaMatch;
    if (key === claymore.matchKey || key === dajian.matchKey) return claymoreMatch;
    return undefined;
  });

  // 两套完整 EVA (25集 & 26集) 集号高度重叠，保留各自独立卡片；大剑 1 集 + Claymore 19 集互补合并为 1 张 20 集卡片
  assert.equal(merged.length, 3);
  const mergedEvaCards = merged.filter((g) => g.matchKey === evaCn.matchKey || g.matchKey === evaEn.matchKey);
  assert.equal(mergedEvaCards.length, 2);
  assert.deepEqual(
    mergedEvaCards.map((g) => [g.parsed.query, g.badge]),
    [
      ['eva 新世纪福音战士', '25 集'],
      ['neon genesis evangelion', '26 集']
    ]
  );
  assert.deepEqual(mergedEvaCards[0].deletableTarget, { path: `/${evaCnDir}`, name: evaCnDir, directory: true });
  assert.deepEqual(mergedEvaCards[1].deletableTarget, { path: `/${evaEnDir}`, name: evaEnDir, directory: true });

  const mergedClaymore = merged.find((g) => g.matchKey === claymore.matchKey);
  assert.ok(mergedClaymore !== undefined);
  assert.equal(mergedClaymore.kind, 'tv');
  assert.equal(mergedClaymore.badge, '20 集');
  assert.equal(mergedClaymore.deletableTarget, undefined);
  assert.deepEqual(
    mergedClaymore.seasons[0].episodes.map((e) => e.episode),
    Array.from({ length: 20 }, (_, i) => i + 1)
  );
}

console.log('verify-tmdb-aggregate OK');
