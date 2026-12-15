import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  DETAIL_CACHE_TTL_MS,
  detailUrl,
  seasonDetailUrl,
  parseTmdbDetail,
  parseTmdbSeason,
  episodeStillFor,
  episodePlaybackTitle,
  episodeQueueFor, episodePageStarts, episodePageLabel,
  pickSeasonArt,
  formatEpisodeCode,
  formatFileSize,
  formatRating,
  pickPrimaryEpisode,
  isCacheFresh
} from '../entry/src/main/ets/media/TmdbDetailModel.ts';

function makeEpisode(season, episode, relativePath = `/Show/S${String(season).padStart(2, '0')}E${String(episode).padStart(2, '0')}.mkv`) {
  return {
    video: { name: `Show.S${String(season).padStart(2, '0')}E${String(episode).padStart(2, '0')}.mkv`, relativePath },
    season,
    episode,
    folderPath: '/Show'
  };
}

{
  const first = makeEpisode(1, 1, '/Show/Season 1/01.mkv');
  const second = makeEpisode(2, 1, '/Show/Season 2/01.mkv');
  const special = makeEpisode(0, 1);
  const seasons = [special, first, second].map((ep) => ({ season: ep.season, episodes: [ep] }));
  assert.deepEqual(episodeQueueFor(seasons, second), [first, second]);
  assert.deepEqual(episodeQueueFor(seasons, special), [special]);
  const longSeason = { episodes: Array.from({ length: 49 }, (_, i) => ({ episode: i + 101 })) };
  assert.deepEqual(episodePageStarts(longSeason), [0, 24, 48]);
  assert.equal(episodePageLabel(longSeason, 24), '125–148 集');
  assert.equal(episodePageLabel(longSeason, 48), '第 149 集');
  longSeason.episodes[24].episodeKnown = false;
  assert.equal(episodePageLabel(longSeason, 24), '序号 25–48');
  assert.equal(episodePlaybackTitle('作品', second, '开端'), '作品 · S02E01 · 开端');
  assert.equal(episodePlaybackTitle('作品', second, ' '), '作品 · S02E01');
  assert.equal(episodePlaybackTitle('作品', { ...first, seasonKnown: false }), '作品 · E01');
  assert.equal(episodePlaybackTitle('作品', special), '作品 · 特别篇 E01');
  const unnumbered = { ...first, seasonKnown: false, episodeKnown: false };
  assert.equal(episodePlaybackTitle('作品', unnumbered), '作品');
  assert.equal(episodePlaybackTitle('', unnumbered), first.video.name);
}

// 1. detailUrl & seasonDetailUrl
{
  const tvUrl = new URL(detailUrl('tv', 1396, 'zh-CN', 'abc123'));
  assert.equal(tvUrl.protocol, 'https:');
  assert.equal(tvUrl.hostname, 'api.themoviedb.org');
  assert.equal(tvUrl.pathname, '/3/tv/1396');
  assert.deepEqual([...tvUrl.searchParams.keys()].sort(), ['api_key', 'append_to_response', 'language']);
  assert.equal(tvUrl.searchParams.get('language'), 'zh-CN');
  assert.equal(tvUrl.searchParams.get('api_key'), 'abc123');
  assert.equal(tvUrl.searchParams.get('append_to_response'), 'external_ids');

  const movieUrl = new URL(detailUrl('movie', 603, 'en-US', undefined));
  assert.equal(movieUrl.hostname, 'api.themoviedb.org');
  assert.equal(movieUrl.pathname, '/3/movie/603');
  assert.deepEqual([...movieUrl.searchParams.keys()].sort(), ['append_to_response', 'language']);

  const customDetail = new URL(detailUrl('tv', 99, 'zh-CN', undefined, 'https://proxy.example.com:8443/v3'));
  assert.equal(customDetail.origin, 'https://proxy.example.com:8443');
  assert.equal(customDetail.pathname, '/3/tv/99');

  const fallbackDetail = new URL(detailUrl('movie', 12, 'zh-CN', undefined, 'http://insecure.example.com'));
  assert.equal(fallbackDetail.origin, 'https://api.themoviedb.org');

  const seasonUrl = new URL(seasonDetailUrl(1396, 2, 'zh-CN', 'key1', 'https://api.tmdb.org/'));
  assert.equal(seasonUrl.origin, 'https://api.tmdb.org');
  assert.equal(seasonUrl.pathname, '/3/tv/1396/season/2');
  assert.deepEqual([...seasonUrl.searchParams.keys()].sort(), ['api_key', 'language']);

  const fallbackSeason = new URL(seasonDetailUrl(1396, 1, 'en-US', undefined, 'not-a-url'));
  assert.equal(fallbackSeason.origin, 'https://api.themoviedb.org');
  assert.equal(fallbackSeason.pathname, '/3/tv/1396/season/1');
}

// 2. parseTmdbDetail (tv, movie, invalid image paths, malformed JSON)
{
  const tvJson = JSON.stringify({
    id: 1396,
    name: '绝命毒师',
    first_air_date: '2008-01-20',
    genres: [{ id: 18, name: '剧情' }, { id: 80, name: '犯罪' }],
    vote_average: 8.91,
    overview: '  一名高中化学老师的故事。  ',
    backdrop_path: '/tsRy63Mu5cu8etL1X7ZLyf7UP1M.jpg',
    poster_path: '/ggFHVNu6YYI5L9pCfOacjizRGt.png'
  });
  assert.deepEqual(parseTmdbDetail('tv', tvJson), {
    id: 1396,
    kind: 'tv',
    title: '绝命毒师',
    year: 2008,
    genres: ['剧情', '犯罪'],
    voteAverage: 8.91,
    overview: '一名高中化学老师的故事。',
    backdropPath: '/tsRy63Mu5cu8etL1X7ZLyf7UP1M.jpg',
    posterPath: '/ggFHVNu6YYI5L9pCfOacjizRGt.png'
  });

  const movieJson = JSON.stringify({
    id: 603,
    title: 'The Matrix',
    release_date: '1999-03-31',
    genres: [{ id: 28, name: 'Action' }, { id: 878, name: '' }],
    vote_average: 8.2,
    overview: 'A computer hacker learns...',
    backdrop_path: '/../evil.jpg',
    poster_path: '//evil.com/p.jpg'
  });
  const movie = parseTmdbDetail('movie', movieJson);
  assert.deepEqual(movie, {
    id: 603,
    kind: 'movie',
    title: 'The Matrix',
    year: 1999,
    genres: ['Action'],
    voteAverage: 8.2,
    overview: 'A computer hacker learns...',
    backdropPath: undefined,
    posterPath: undefined
  });

  const missingOptionals = parseTmdbDetail('movie', JSON.stringify({
    id: 1,
    original_title: 'Fallback Title',
    poster_path: 'noslash.jpg'
  }));
  assert.deepEqual(missingOptionals, {
    id: 1,
    kind: 'movie',
    title: 'Fallback Title',
    year: undefined,
    genres: [],
    voteAverage: undefined,
    overview: '',
    backdropPath: undefined,
    posterPath: undefined
  });

  assert.equal(parseTmdbDetail('tv', '{bad json'), undefined);
  assert.equal(parseTmdbDetail('tv', 'null'), undefined);
  assert.equal(parseTmdbDetail('tv', JSON.stringify({ name: 'No Id' })), undefined);
  assert.equal(parseTmdbDetail('movie', JSON.stringify({ id: 5 })), undefined);
}

// 3. parseTmdbSeason
{
  const seasonJson = JSON.stringify({
    id: 3572,
    season_number: 1,
    episodes: [
      { episode_number: 1, name: 'Pilot', still_path: '/still_1.jpg' },
      { episode_number: 2, name: 'Cat in the Bag', still_path: '/../bad.jpg' },
      { episode_number: 3, name: 'Third', still_path: '//evil.com/s.jpg' },
      { episode_number: 4, name: '', still_path: null },
      { episode_number: 'bad', name: 'Ignored' }
    ]
  });
  const map = parseTmdbSeason(seasonJson);
  assert.equal(map.size, 4);
  assert.deepEqual(map.get(1), { episodeNumber: 1, name: 'Pilot', stillPath: '/still_1.jpg' });
  assert.deepEqual(map.get(2), { episodeNumber: 2, name: 'Cat in the Bag', stillPath: undefined });
  assert.deepEqual(map.get(3), { episodeNumber: 3, name: 'Third', stillPath: undefined });
  assert.deepEqual(map.get(4), { episodeNumber: 4, name: '', stillPath: undefined });

  assert.equal(parseTmdbSeason('not json').size, 0);
  assert.equal(parseTmdbSeason(JSON.stringify({ episodes: 'bad' })).size, 0);
}

// 4. formatEpisodeCode
assert.equal(formatEpisodeCode(1, 3), 'S01E03');
assert.equal(formatEpisodeCode(12, 105), 'S12E105');

// 5. formatRating & formatFileSize
assert.equal(formatRating(8.56), '8.6');
assert.equal(formatRating(0), undefined);
assert.equal(formatRating(undefined), undefined);

assert.equal(formatFileSize(undefined), undefined);
assert.equal(formatFileSize(0), undefined);
assert.equal(formatFileSize(-128), undefined);
assert.equal(formatFileSize(Number.NaN), undefined);
assert.equal(formatFileSize(512), '512 B');
assert.equal(formatFileSize(1024), '1 KB');
assert.equal(formatFileSize(1536), '1.5 KB');
assert.equal(formatFileSize(850 * 1024 * 1024), '850 MB');
assert.equal(formatFileSize(Math.round(4.2 * 1024 * 1024 * 1024)), '4.2 GB');

// 6. pickPrimaryEpisode
{
  const seasons = [
    { season: 1, episodes: [makeEpisode(1, 1), makeEpisode(1, 2)] },
    { season: 2, episodes: [makeEpisode(2, 1), makeEpisode(2, 2)] }
  ];

  // 空季列表
  assert.equal(pickPrimaryEpisode([], () => undefined), undefined);
  assert.equal(pickPrimaryEpisode([{ season: 1, episodes: [] }], () => undefined), undefined);

  // 无历史 -> 第 1 季第 1 集 播放 S01E01
  assert.deepEqual(pickPrimaryEpisode(seasons, () => undefined), {
    seasonIndex: 0,
    episodeIndex: 0,
    season: 1,
    episode: 1,
    resume: false,
    label: '播放 S01E01'
  });

  // 有未看完历史 -> 最近更新且未看完的集 继续播放 SxxExx
  const inProgressMap = new Map([
    ['/Show/S01E01.mkv', { positionMs: 1200000, durationMs: 1200000, completed: true, updatedAtMs: 100 }],
    ['/Show/S01E02.mkv', { positionMs: 300000, durationMs: 1200000, completed: false, updatedAtMs: 200 }],
    ['/Show/S02E01.mkv', { positionMs: 500000, durationMs: 1200000, completed: false, updatedAtMs: 350 }]
  ]);
  assert.deepEqual(pickPrimaryEpisode(seasons, (p) => inProgressMap.get(p)), {
    seasonIndex: 1,
    episodeIndex: 0,
    season: 2,
    episode: 1,
    resume: true,
    label: '继续播放 S02E01'
  });

  // 最近一集已看完且存在下一集（同季）-> 下一集 播放 S01E02
  const sameSeasonNext = new Map([
    ['/Show/S01E01.mkv', { positionMs: 1200000, completed: true, updatedAtMs: 100 }]
  ]);
  assert.deepEqual(pickPrimaryEpisode(seasons, (p) => sameSeasonNext.get(p)), {
    seasonIndex: 0,
    episodeIndex: 1,
    season: 1,
    episode: 2,
    resume: false,
    label: '播放 S01E02'
  });

  // 最近一集已看完且存在下一集（跨季）-> 下一集 播放 S02E01
  const crossSeasonNext = new Map([
    ['/Show/S01E01.mkv', { positionMs: 1200000, completed: true, updatedAtMs: 100 }],
    ['/Show/S01E02.mkv', { positionMs: 1200000, completed: true, updatedAtMs: 200 }]
  ]);
  assert.deepEqual(pickPrimaryEpisode(seasons, (p) => crossSeasonNext.get(p)), {
    seasonIndex: 1,
    episodeIndex: 0,
    season: 2,
    episode: 1,
    resume: false,
    label: '播放 S02E01'
  });

  // 全部看完 -> 第 1 集 播放 S01E01
  const allDone = new Map([
    ['/Show/S01E01.mkv', { positionMs: 1200000, completed: true, updatedAtMs: 100 }],
    ['/Show/S01E02.mkv', { positionMs: 1200000, completed: true, updatedAtMs: 200 }],
    ['/Show/S02E01.mkv', { positionMs: 1200000, completed: true, updatedAtMs: 300 }],
    ['/Show/S02E02.mkv', { positionMs: 1200000, completed: true, updatedAtMs: 400 }]
  ]);
  assert.deepEqual(pickPrimaryEpisode(seasons, (p) => allDone.get(p)), {
    seasonIndex: 0,
    episodeIndex: 0,
    season: 1,
    episode: 1,
    resume: false,
    label: '播放 S01E01'
  });

  // 跳过/未看完前一集后看完了后一集 -> 智能推荐下一集
  const longSeasons = [
    { season: 1, episodes: Array.from({ length: 13 }, (_, i) => makeEpisode(1, i + 1)) }
  ];
  const epPath = (n) => `/Show/S01E${String(n).padStart(2, '0')}.mkv`;

  // Ep 10 partial (t=100) + Ep 11 completed (t=200) -> Ep 12
  const partial10Completed11 = new Map([
    [epPath(10), { positionMs: 300000, durationMs: 1200000, completed: false, updatedAtMs: 100 }],
    [epPath(11), { positionMs: 1200000, durationMs: 1200000, completed: true, updatedAtMs: 200 }]
  ]);
  assert.deepEqual(pickPrimaryEpisode(longSeasons, (p) => partial10Completed11.get(p)), {
    seasonIndex: 0,
    episodeIndex: 11,
    season: 1,
    episode: 12,
    resume: false,
    label: '播放 S01E12'
  });

  // Ep 10 partial (t=100) + Ep 11 completed without timestamp -> Ep 12
  const partial10Completed11NoTs = new Map([
    [epPath(10), { positionMs: 300000, durationMs: 1200000, completed: false, updatedAtMs: 100 }],
    [epPath(11), { positionMs: 0, completed: true }]
  ]);
  assert.deepEqual(pickPrimaryEpisode(longSeasons, (p) => partial10Completed11NoTs.get(p)), {
    seasonIndex: 0,
    episodeIndex: 11,
    season: 1,
    episode: 12,
    resume: false,
    label: '播放 S01E12'
  });

  // Ep 1–11 completed (t=100) + Ep 3 re-watched partially (t=200) -> resume Ep 3
  const rewatchEp3 = new Map();
  for (let n = 1; n <= 11; n++) {
    rewatchEp3.set(epPath(n), { positionMs: 1200000, durationMs: 1200000, completed: true, updatedAtMs: 100 });
  }
  rewatchEp3.set(epPath(3), { positionMs: 420000, durationMs: 1200000, completed: false, updatedAtMs: 200 });
  assert.deepEqual(pickPrimaryEpisode(longSeasons, (p) => rewatchEp3.get(p)), {
    seasonIndex: 0,
    episodeIndex: 2,
    season: 1,
    episode: 3,
    resume: true,
    label: '继续播放 S01E03'
  });

  // Ep 10 partial (t=100) + Ep 11 completed (t=200) + Ep 12 completed (t=150) + Ep 13 unplayed -> Ep 13
  const skipCompleted12 = new Map([
    [epPath(10), { positionMs: 300000, durationMs: 1200000, completed: false, updatedAtMs: 100 }],
    [epPath(11), { positionMs: 1200000, durationMs: 1200000, completed: true, updatedAtMs: 200 }],
    [epPath(12), { positionMs: 1200000, durationMs: 1200000, completed: true, updatedAtMs: 150 }]
  ]);
  assert.deepEqual(pickPrimaryEpisode(longSeasons, (p) => skipCompleted12.get(p)), {
    seasonIndex: 0,
    episodeIndex: 12,
    season: 1,
    episode: 13,
    resume: false,
    label: '播放 S01E13'
  });

  // Ep 10 partial (t=100) + Ep 11 (finale) completed (t=200) -> fallback resume Ep 10
  const elevenEpSeasons = [
    { season: 1, episodes: Array.from({ length: 11 }, (_, i) => makeEpisode(1, i + 1)) }
  ];
  assert.deepEqual(pickPrimaryEpisode(elevenEpSeasons, (p) => partial10Completed11.get(p)), {
    seasonIndex: 0,
    episodeIndex: 9,
    season: 1,
    episode: 10,
    resume: true,
    label: '继续播放 S01E10'
  });
}

// 7. episodeStillFor & pickSeasonArt (activeStillPath priority)
{
  const episodes = new Map([
    [1, { episodeNumber: 1, name: 'E1', stillPath: '/still_1.jpg' }],
    [2, { episodeNumber: 2, name: 'E2' }],
    [3, { episodeNumber: 3, name: 'E3', stillPath: '/still_3.jpg' }]
  ]);
  assert.equal(episodeStillFor(episodes, 3), '/still_3.jpg');
  assert.equal(episodeStillFor(episodes, 2), '/still_1.jpg');
  assert.equal(episodeStillFor(episodes, 99), '/still_1.jpg');
  assert.equal(episodeStillFor(episodes, undefined), '/still_1.jpg');
  assert.equal(episodeStillFor(new Map(), 1), undefined);

  const show = { posterPath: '/show_p.jpg', backdropPath: '/show_b.jpg' };
  // activeStillPath takes priority over season.backdropPath and season.stillPath
  assert.deepEqual(
    pickSeasonArt(show, {
      posterPath: '/s_p.jpg',
      backdropPath: '/s_b.jpg',
      stillPath: '/still_1.jpg',
      activeStillPath: '/still_3.jpg'
    }),
    { posterPath: '/s_p.jpg', backdropPath: '/still_3.jpg', backdropBlurred: true }
  );
  // without activeStillPath, existing priority is preserved
  assert.deepEqual(
    pickSeasonArt(show, {
      posterPath: '/s_p.jpg',
      backdropPath: '/s_b.jpg',
      stillPath: '/still_1.jpg'
    }),
    { posterPath: '/s_p.jpg', backdropPath: '/s_b.jpg', backdropBlurred: false }
  );
  assert.deepEqual(
    pickSeasonArt(show, {
      stillPath: '/still_1.jpg'
    }),
    { posterPath: '/show_p.jpg', backdropPath: '/still_1.jpg', backdropBlurred: true }
  );
  assert.deepEqual(
    pickSeasonArt(show, {}),
    { posterPath: '/show_p.jpg', backdropPath: '/show_b.jpg', backdropBlurred: false }
  );
  // backdropMode === 'poster' uses posterPath as blurred backdrop
  assert.deepEqual(
    pickSeasonArt(show, {
      posterPath: '/s_p.jpg',
      backdropPath: '/s_b.jpg',
      stillPath: '/still_1.jpg',
      activeStillPath: '/still_3.jpg'
    }, 'poster'),
    { posterPath: '/s_p.jpg', backdropPath: '/s_p.jpg', backdropBlurred: true }
  );
  assert.deepEqual(
    pickSeasonArt(show, { backdropPath: '/s_b.jpg' }, 'poster'),
    { posterPath: '/show_p.jpg', backdropPath: '/show_p.jpg', backdropBlurred: true }
  );
  assert.deepEqual(
    pickSeasonArt({ backdropPath: '/show_b.jpg' }, undefined, 'poster'),
    { posterPath: undefined, backdropPath: '/show_b.jpg', backdropBlurred: false }
  );
}

// 8. isCacheFresh
{
  const t0 = 1_700_000_000_000;
  assert.equal(DETAIL_CACHE_TTL_MS, 7 * 24 * 60 * 60 * 1000);
  assert.equal(isCacheFresh(t0, t0), true);
  assert.equal(isCacheFresh(t0, t0 + 3 * 24 * 60 * 60 * 1000), true);
  assert.equal(isCacheFresh(t0, t0 + DETAIL_CACHE_TTL_MS), true);
  assert.equal(isCacheFresh(t0, t0 + DETAIL_CACHE_TTL_MS + 1), false);
  assert.equal(isCacheFresh(t0 + 1000, t0), false);
  assert.equal(isCacheFresh(Number.NaN, t0), false);
}

// 8. 源码隐私与结构契约
{
  const detailModelSrc = readFileSync('entry/src/main/ets/media/TmdbDetailModel.ts', 'utf8');
  const detailCacheSrc = readFileSync('entry/src/main/ets/data/TmdbDetailCache.ets', 'utf8');
  const clientSrc = readFileSync('entry/src/main/ets/media/TmdbClient.ets', 'utf8');

  for (const [name, src] of [['TmdbDetailModel.ts', detailModelSrc], ['TmdbDetailCache.ets', detailCacheSrc]]) {
    assert.ok(!/console\.|hilog|recordDiagnostic|logger/i.test(src), `${name} must not log or emit diagnostics`);
    assert.ok(!/\bany\b/.test(src), `${name} must not use any`);
  }
  assert.ok(!/\bany\b/.test(clientSrc), 'TmdbClient.ets must not use any');
  assert.ok(!/http:\/\//i.test(detailModelSrc + detailCacheSrc + clientSrc), 'HTTPS only');

  assert.match(detailCacheSrc, /export class TmdbDetailCache/);
  assert.match(detailCacheSrc, /tmdb-detail/);
  assert.match(detailCacheSrc, /\.part/);
  assert.match(detailCacheSrc, /await fs\.rename\(/);
  assert.match(detailCacheSrc, /isCacheFresh/);
  assert.match(detailCacheSrc, /async clear\(\):\s*Promise<void>/);

  assert.match(clientSrc, /detail\(kind:\s*TmdbKind,\s*id:\s*number\):\s*Promise<TmdbDetailInfo \| undefined>/);
  assert.match(clientSrc, /season\(tvId:\s*number,\s*seasonNumber:\s*number\):\s*Promise<Map<number,\s*TmdbEpisodeInfo> \| undefined>/);
  assert.match(clientSrc, /TmdbDetailCache/);
  assert.match(clientSrc, /detailUrl\(/);
  assert.match(clientSrc, /seasonDetailUrl\(/);
  assert.ok(clientSrc.includes("'en-US'"), 'TmdbClient.ets must define en-US fallback');
  assert.match(clientSrc, /info\.overview\.length === 0/);
  assert.match(clientSrc, /mergeDetailFallback/);
  assert.match(clientSrc, /hasEpisodeNames/);
  assert.match(clientSrc, /mergeSeasonFallback/);
}

console.log('verify-tmdb-detail OK');
