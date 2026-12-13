import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  decodeMatches,
  encodeMatches,
  externalPosterFileName,
  findByImdbUrl,
  isCacheImage,
  matchSource,
  sanitizeExternalPosterUrl
} from '../entry/src/main/ets/media/TmdbModel.ts';
import {
  detailUrl,
  parseTmdbDetail,
  parseTmdbSeasonVoteAverage
} from '../entry/src/main/ets/media/TmdbDetailModel.ts';
import {
  normalizeMediaTitle,
  pickBangumiHint,
  pickBangumiStrictRating
} from '../entry/src/main/ets/media/BangumiModel.ts';
import {
  buildAniListSearchBody,
  pickAniListMatch
} from '../entry/src/main/ets/media/AniListModel.ts';
import {
  parseWikidataSearchIds,
  pickWikidataExternalIds,
  wikidataEntitiesUrl,
  wikidataSearchUrl
} from '../entry/src/main/ets/media/WikidataModel.ts';
import {
  buildImdbRatingBody,
  buildImdbSeasonEpisodesBody,
  cinemetaMetaUrl,
  parseCinemetaImdbRatings,
  parseImdbAggregateRating,
  parseImdbSeasonAverage
} from '../entry/src/main/ets/media/ImdbModel.ts';
import { buildRatingEntries } from '../entry/src/main/ets/media/RatingModel.ts';
import { mergeGroupsByTmdbId } from '../entry/src/main/ets/media/PosterAggregateModel.ts';

// --- Task 1: TmdbModel multi-source poster whitelist, findByImdbUrl, decodeMatches ---
{
  assert.equal(
    sanitizeExternalPosterUrl('https://lain.bgm.tv/pic/cover/l/ab/cd.jpg'),
    'https://lain.bgm.tv/pic/cover/l/ab/cd.jpg'
  );
  assert.equal(
    sanitizeExternalPosterUrl('https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx1.png'),
    'https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx1.png'
  );
  assert.equal(sanitizeExternalPosterUrl('http://lain.bgm.tv/pic/cover/l/ab/cd.jpg'), undefined);
  assert.equal(sanitizeExternalPosterUrl('https://evil.com/lain.bgm.tv/a.jpg'), undefined);
  assert.equal(sanitizeExternalPosterUrl('https://lain.bgm.tv.evil.com/a.jpg'), undefined);
  assert.equal(sanitizeExternalPosterUrl('file:///etc/passwd'), undefined);
  assert.equal(sanitizeExternalPosterUrl('https://lain.bgm.tv/a.jpg\r\nX-Inject: 1'), undefined);

  const bgmFile = externalPosterFileName('bangumi', 12345, 'https://lain.bgm.tv/pic/cover/l/ab/cd.jpg');
  const aniFile = externalPosterFileName('anilist', 9876, 'https://s4.anilist.co/file/bx1.png');
  assert.equal(bgmFile, 'bgm_12345.jpg');
  assert.equal(aniFile, 'ani_9876.png');
  assert.equal(isCacheImage(bgmFile), true);
  assert.equal(isCacheImage(aniFile), true);

  assert.equal(matchSource(undefined), 'tmdb');
  assert.equal(matchSource({ id: 1, kind: 'tv', posterPath: '/a.jpg' }), 'tmdb');
  assert.equal(
    matchSource({ id: 2, kind: 'tv', source: 'bangumi', posterPath: '', externalPosterUrl: 'https://lain.bgm.tv/a.jpg' }),
    'bangumi'
  );

  const matches = new Map([
    ['k1', { id: 603, kind: 'movie', posterPath: '/a.jpg', titles: { 'zh-CN': '黑客帝国' } }],
    ['k2', {
      id: 400602,
      kind: 'tv',
      source: 'bangumi',
      posterPath: '',
      externalPosterUrl: 'https://lain.bgm.tv/pic/cover/l/ab/cd.jpg',
      titles: { 'zh-CN': '葬送的芙莉莲' }
    }],
    ['k3', {
      id: 999,
      kind: 'tv',
      source: 'bangumi',
      posterPath: '',
      externalPosterUrl: 'https://evil.com/x.jpg'
    }]
  ]);
  const decoded = decodeMatches(encodeMatches(matches));
  assert.equal(decoded.size, 2);
  assert.equal(decoded.get('k1')?.id, 603);
  assert.equal(decoded.get('k2')?.source, 'bangumi');
  assert.equal(decoded.get('k2')?.externalPosterUrl, 'https://lain.bgm.tv/pic/cover/l/ab/cd.jpg');
  assert.equal(decoded.has('k3'), false);

  const findUrl = new URL(findByImdbUrl('tt0903747', 'zh-CN', 'k1'));
  assert.equal(findUrl.origin, 'https://api.themoviedb.org');
  assert.equal(findUrl.pathname, '/3/find/tt0903747');
  assert.equal(findUrl.searchParams.get('external_source'), 'imdb_id');
  assert.equal(findUrl.searchParams.get('language'), 'zh-CN');
  assert.equal(findUrl.searchParams.get('api_key'), 'k1');
}

// --- Task 1: TmdbDetailModel external_ids & season voteAverage ---
{
  const u = new URL(detailUrl('tv', 1396, 'zh-CN', 'abc'));
  assert.equal(u.searchParams.get('append_to_response'), 'external_ids');

  const richJson = JSON.stringify({
    id: 209867,
    name: '葬送的芙莉莲',
    original_name: '葬送のフリーレン',
    first_air_date: '2023-09-29',
    origin_country: ['JP'],
    genres: [{ id: 16, name: '动画' }, { id: 18, name: '剧情' }],
    vote_average: 8.8,
    overview: '勇者一行人打倒魔王之后。',
    poster_path: '/frieren.jpg',
    external_ids: { imdb_id: 'tt22248376' }
  });
  const detail = parseTmdbDetail('tv', richJson);
  assert.equal(detail?.imdbId, 'tt22248376');
  assert.equal(detail?.originalTitle, '葬送のフリーレン');
  assert.deepEqual(detail?.originCountries, ['JP']);
  assert.equal(detail?.isAnimation, true);
  assert.equal(detail?.hasExternalIds, true);

  assert.equal(parseTmdbSeasonVoteAverage(JSON.stringify({ vote_average: 8.7 })), 8.7);
  assert.equal(
    parseTmdbSeasonVoteAverage(JSON.stringify({
      vote_average: 0,
      episodes: [{ vote_average: 8.0 }, { vote_average: 9.0 }, { vote_average: 0 }]
    })),
    8.5
  );
  assert.equal(parseTmdbSeasonVoteAverage(JSON.stringify({ vote_average: 0, episodes: [] })), undefined);
}

// --- Task 2: BangumiModel ---
{
  assert.equal(normalizeMediaTitle('葬送的芙莉莲 第二季'), '葬送的芙莉莲');
  assert.equal(normalizeMediaTitle('Attack on Titan Season 2'), 'attackontitan');
  assert.equal(normalizeMediaTitle('无职转生Ⅱ'), '无职转生');

  const bgmJson = JSON.stringify({
    data: [
      {
        id: 1,
        name: '葬送のフリーレン OVA',
        name_cn: '葬送的芙莉莲 OVA',
        date: '2024-01-01',
        rating: { score: 7.5, rank: 800 },
        images: { large: 'https://lain.bgm.tv/pic/cover/l/ova.jpg' }
      },
      {
        id: 400602,
        name: '葬送のフリーレン',
        name_cn: '葬送的芙莉莲',
        date: '2023-09-29',
        rating: { score: 8.6, rank: 15 },
        images: { large: 'https://lain.bgm.tv/pic/cover/l/frieren.jpg' }
      }
    ]
  });
  const hint = pickBangumiHint(bgmJson, 'frieren', 2023);
  assert.equal(hint?.id, 400602);
  assert.equal(hint?.score, 8.6);
  assert.equal(hint?.posterUrl, 'https://lain.bgm.tv/pic/cover/l/frieren.jpg');

  const strictHit = pickBangumiStrictRating(bgmJson, ['葬送的芙莉莲', '葬送のフリーレン'], 2023);
  assert.equal(strictHit?.score, 8.6);
  assert.equal(pickBangumiStrictRating(bgmJson, ['葬送的芙莉莲'], 2018), undefined);
  assert.equal(
    pickBangumiStrictRating(JSON.stringify({
      data: [{ id: 10, name: 'Test', name_cn: '测试', date: '2023-05-01', rating: { score: 0 } }]
    }), ['测试'], 2023),
    undefined
  );
}

// --- Task 2: AniListModel ---
{
  const body = JSON.parse(buildAniListSearchBody('Frieren'));
  assert.equal(body.variables.search, 'Frieren');

  const aniJson = JSON.stringify({
    data: {
      Page: {
        media: [
          {
            id: 154587,
            title: { romaji: 'Sousou no Frieren', english: 'Frieren: Beyond Journey\'s End', native: '葬送のフリーレン' },
            synonyms: ['葬送的芙莉莲'],
            startDate: { year: 2023 },
            averageScore: 91,
            coverImage: { extraLarge: 'https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx154587.jpg' }
          }
        ]
      }
    }
  });
  const hit = pickAniListMatch(aniJson, ['葬送のフリーレン', 'Frieren: Beyond Journey\'s End'], 2023, true);
  assert.equal(hit?.id, 154587);
  assert.equal(hit?.score, 91);
  assert.equal(hit?.posterUrl, 'https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx154587.jpg');
  assert.equal(pickAniListMatch(aniJson, ['葬送のフリーレン'], 2019, true), undefined);

  const ambiguousAni = JSON.stringify({
    data: {
      Page: {
        media: [
          { id: 1, title: { romaji: 'Same', english: 'Same', native: 'Same' }, synonyms: [], startDate: { year: 2020 }, averageScore: 70 },
          { id: 2, title: { romaji: 'Same', english: 'Same', native: 'Same' }, synonyms: [], startDate: { year: 2020 }, averageScore: 80 }
        ]
      }
    }
  });
  assert.equal(pickAniListMatch(ambiguousAni, ['Same'], 2020, true), undefined);
}

// --- Task 2: WikidataModel ---
{
  assert.equal(new URL(wikidataSearchUrl('流浪地球')).searchParams.get('language'), 'zh');
  assert.equal(new URL(wikidataSearchUrl('進撃の巨人')).searchParams.get('language'), 'ja');
  assert.equal(new URL(wikidataSearchUrl('Dune')).searchParams.get('language'), 'en');
  assert.equal(new URL(wikidataEntitiesUrl(['Q1', 'Q2'])).searchParams.get('ids'), 'Q1|Q2');
  assert.deepEqual(parseWikidataSearchIds(JSON.stringify({ search: [{ id: 'Q42' }, { id: 'bad' }] })), ['Q42']);

  const wdJson = JSON.stringify({
    entities: {
      Q55695294: {
        labels: { zh: { value: '流浪地球' }, en: { value: 'The Wandering Earth' } },
        aliases: { zh: [{ value: '流浪地球1' }] },
        claims: {
          P31: [{ mainsnak: { datavalue: { value: { id: 'Q11424' } } } }],
          P577: [{ mainsnak: { datavalue: { value: { time: '+2019-02-05T00:00:00Z' } } } }],
          P345: [{ mainsnak: { datavalue: { value: 'tt7605074' } } }],
          P4947: [{ mainsnak: { datavalue: { value: '535167' } } }]
        }
      }
    }
  });
  const wdHit = pickWikidataExternalIds(wdJson, '流浪地球', 'movie', 2019);
  assert.deepEqual(wdHit, { qid: 'Q55695294', imdbId: 'tt7605074', tmdbMovieId: 535167 });
  assert.equal(pickWikidataExternalIds(wdJson, '流浪地球', 'tv', 2019), undefined);
  assert.equal(pickWikidataExternalIds(wdJson, '流浪地球', 'movie', 2023), undefined);

  const wdAmbiguous = JSON.stringify({
    entities: {
      Q1: {
        labels: { zh: { value: '同名片' } },
        aliases: {},
        claims: {
          P31: [{ mainsnak: { datavalue: { value: { id: 'Q11424' } } } }],
          P577: [{ mainsnak: { datavalue: { value: { time: '+2020-01-01T00:00:00Z' } } } }],
          P345: [{ mainsnak: { datavalue: { value: 'tt1111111' } } }]
        }
      },
      Q2: {
        labels: { zh: { value: '同名片' } },
        aliases: {},
        claims: {
          P31: [{ mainsnak: { datavalue: { value: { id: 'Q11424' } } } }],
          P577: [{ mainsnak: { datavalue: { value: { time: '+2020-06-01T00:00:00Z' } } } }],
          P345: [{ mainsnak: { datavalue: { value: 'tt2222222' } } }]
        }
      }
    }
  });
  assert.equal(pickWikidataExternalIds(wdAmbiguous, '同名片', 'movie', 2020), undefined);
}

// --- Task 2: ImdbModel ---
{
  assert.equal(JSON.parse(buildImdbRatingBody('tt0903747')).variables.id, 'tt0903747');
  assert.equal(JSON.parse(buildImdbSeasonEpisodesBody('tt0903747', 2)).variables.season, '2');

  assert.equal(
    parseImdbAggregateRating(JSON.stringify({ data: { title: { ratingsSummary: { aggregateRating: 9.5 } } } })),
    9.5
  );
  assert.equal(
    parseImdbAggregateRating(JSON.stringify({ data: { title: { ratingsSummary: { aggregateRating: null } } } })),
    undefined
  );

  // Review Focus #3: 12 episodes, only 8 rated (4 null/0) -> divide by 8, not 12
  const edges = [
    ...Array.from({ length: 8 }, () => ({ node: { ratingsSummary: { aggregateRating: 9.0 } } })),
    { node: { ratingsSummary: { aggregateRating: null } } },
    { node: { ratingsSummary: { aggregateRating: 0 } } },
    { node: { ratingsSummary: {} } },
    { node: {} }
  ];
  assert.equal(
    parseImdbSeasonAverage(JSON.stringify({ data: { title: { episodes: { episodes: { edges } } } } })),
    9.0
  );
  assert.equal(
    parseImdbSeasonAverage(JSON.stringify({ data: { title: { episodes: { episodes: { edges: [{ node: { ratingsSummary: { aggregateRating: 0 } } }] } } } } })),
    undefined
  );
}

// --- Task 2: RatingModel ---
{
  const entries = buildRatingEntries(
    8.5,
    8.9,
    { imdbId: 'tt1234567', imdb: 8.7, imdbSeasons: { '2': 9.1 }, bangumi: 8.4, anilist: 86 },
    2
  );
  assert.deepEqual(
    entries.map((e) => [e.source, e.label, e.display, e.color]),
    [
      ['tmdb', 'TMDB', '8.9', '#F5C518'],
      ['imdb', 'IMDb', '9.1', '#F5C518'],
      ['bangumi', 'BGM', '8.4', '#F09199'],
      ['anilist', 'AniList', '8.6', '#3DB4F2']
    ]
  );

  const fallbackSeries = buildRatingEntries(8.5, undefined, { imdb: 8.7, bangumi: 0 }, 3);
  assert.deepEqual(
    fallbackSeries.map((e) => [e.source, e.display]),
    [['tmdb', '8.5'], ['imdb', '8.7']]
  );
}

// --- Task 3: External network client security contracts ---
{
  const readEts = (rel) => readFileSync(new URL(`../entry/src/main/ets/${rel}`, import.meta.url), 'utf8');
  for (const file of ['media/BangumiClient.ets', 'media/AniListClient.ets', 'media/WikidataClient.ets', 'media/ImdbClient.ets']) {
    const src = readEts(file);
    assert.match(src, /maxRedirects:\s*0/, `${file} must disable redirects`);
    assert.equal(src.includes('http://'), false, `${file} must not contain plain http://`);
    assert.equal(src.includes('console.log'), false, `${file} must not use console.log`);
    assert.match(src, /finally\s*\{\s*task\.destroy\(\);/, `${file} must destroy HttpRequest in finally`);
  }
  const imdbSrc = readEts('media/ImdbClient.ets');
  assert.match(imdbSrc, /status === 403 \|\| status === 429/);
  assert.match(imdbSrc, /imdbCircuitOpen\s*=\s*true/);
}

// --- Task 4: TmdbClient multi-source bridge & TMDB network error short-circuit ---
{
  const readEts = (rel) => readFileSync(new URL(`../entry/src/main/ets/${rel}`, import.meta.url), 'utf8');
  const clientSrc = readEts('media/TmdbClient.ets');
  assert.match(clientSrc, /if \(reply\.status !== 200\) return \{ match: undefined, networkFailed: true \};/);
  assert.match(clientSrc, /searchBangumiBridge/);
  assert.match(clientSrc, /searchAniList/);
  assert.match(clientSrc, /lookupWikidataExternalIds/);
  assert.match(clientSrc, /findByImdbUrl/);
  assert.match(clientSrc, /posterForMatch\(/);

  const wallSrc = readEts('components/home/PosterWall.ets');
  assert.match(wallSrc, /posterForMatch\(value\)/);
  assert.match(wallSrc, /matchSource\(found\) === 'tmdb'/);
}

// --- Task 5: RatingCache & RatingService contracts ---
{
  const readEts = (rel) => readFileSync(new URL(`../entry/src/main/ets/${rel}`, import.meta.url), 'utf8');
  const cacheSrc = readEts('data/RatingCache.ets');
  assert.match(cacheSrc, /isCacheFresh/);
  assert.match(cacheSrc, /\.part/);
  assert.match(cacheSrc, /fs\.rename\(part, target\)/);
  assert.match(cacheSrc, /clearRatingsCache/);

  const svcSrc = readEts('media/RatingService.ets');
  assert.match(svcSrc, /fetchImdbRatings/);
  assert.match(svcSrc, /fetchImdbSeasonRating/);
  assert.match(svcSrc, /fetchBangumiRating/);
  assert.match(svcSrc, /searchAniList/);
}

// --- Task 6: PosterDetailPage & PosterSettingsPage contracts ---
{
  const readEts = (rel) => readFileSync(new URL(`../entry/src/main/ets/${rel}`, import.meta.url), 'utf8');
  const detailSrc = readEts('pages/PosterDetailPage.ets');
  assert.match(detailSrc, /buildRatingEntries\(/);
  assert.match(detailSrc, /loadSeriesRatings\(/);
  assert.match(detailSrc, /loadSeasonImdbRating\(/);
  assert.match(detailSrc, /matchSource\(match\) !== 'tmdb'/);

  const settingsSrc = readEts('components/settings/pages/PosterSettingsPage.ets');
  assert.match(settingsSrc, /TMDB、IMDb、Bangumi、AniList 和 Wikidata/);

  const settingsContentSrc = readEts('components/settings/SettingsContent.ets');
  assert.match(settingsContentSrc, /clearRatingsCache\(context\.cacheDir\)/);
}

// --- Final Review Fix Pass Regression Tests ---
{
  // 1. normalizeMediaTitle must not strip letters from ordinary words (Kawaii, Hawaii, TV)
  assert.equal(normalizeMediaTitle('Kawaii'), 'kawaii');
  assert.equal(normalizeMediaTitle('Hawaii'), 'hawaii');
  assert.equal(normalizeMediaTitle('Apple TV'), 'appletv');

  // 2. pickBangumiHint must reject zero-overlap / year-conflict subjects instead of blindly returning pool[0]
  const unrelatedBgm = JSON.stringify({
    data: [{ id: 777, name: 'Completely Unrelated Anime', name_cn: '完全无关动画', date: '2010-01-01', rating: { score: 8.1, rank: 50 }, images: { large: 'https://lain.bgm.tv/pic/cover/l/x.jpg' } }]
  });
  assert.equal(pickBangumiHint(unrelatedBgm, 'Totally Different Movie', 2024), undefined);
  assert.equal(pickBangumiHint(unrelatedBgm, 'Completely Unrelated Anime', 2024), undefined);

  // 3. Cross-source numeric ID collision in mergeGroupsByTmdbId must NOT drop/merge items from different sources
  const makeMovieGroup = (id, key, title) => ({
    id,
    matchKey: key,
    kind: 'movie',
    title,
    parsed: { query: title.toLowerCase(), isEpisode: false },
    seasons: []
  });
  const mergedMovies = mergeGroupsByTmdbId(
    [makeMovieGroup('g1', 'k1', 'Movie A'), makeMovieGroup('g2', 'k2', 'Movie B')],
    (k) => k === 'k1'
      ? { id: 100, kind: 'movie', source: 'tmdb', posterPath: '/a.jpg' }
      : { id: 100, kind: 'movie', source: 'bangumi', posterPath: '', externalPosterUrl: 'https://lain.bgm.tv/a.jpg' }
  );
  assert.equal(mergedMovies.length, 2, 'TMDB id 100 and Bangumi id 100 must not collide');

  // 4. Source-level checks for Critical #1, Critical #2, Important #2, Important #3
  const readEts = (rel) => readFileSync(new URL(`../entry/src/main/ets/${rel}`, import.meta.url), 'utf8');
  const clientSrc = readEts('media/TmdbClient.ets');
  assert.doesNotMatch(clientSrc, /\^\[a-z0-9\\s\\-':\]\+\$\/i/, 'AniList must not fire on all ASCII titles');
  assert.match(clientSrc, /searchAniList\([^)]*,\s*true\)/, 'TmdbClient must use strict AniList matching');

  const detailSrc = readEts('pages/PosterDetailPage.ets');
  assert.match(detailSrc, /ensureSeasonLoaded[\s\S]{0,400}matchSource\(match\)\s*!==\s*'tmdb'/);
  assert.match(detailSrc, /loadOneTheatricalMovie[\s\S]{0,400}matchSource\(matched\)\s*!==\s*'tmdb'/);

  const svcSrc = readEts('media/RatingService.ets');
  assert.match(svcSrc, /writeChain|cacheWriteTail/, 'RatingService must serialize season cache updates');
  // 5. Cinemeta IMDb overall + per-season parsing & PosterSession silent prefetch
  assert.equal(cinemetaMetaUrl('tv', 'tt0903747'), 'https://v3-cinemeta.strem.io/meta/series/tt0903747.json');
  assert.equal(cinemetaMetaUrl('movie', 'tt0133093'), 'https://v3-cinemeta.strem.io/meta/movie/tt0133093.json');
  const cm = parseCinemetaImdbRatings(JSON.stringify({
    meta: {
      imdbRating: '9.5',
      videos: [
        { season: 1, rating: 8.0 },
        { season: 1, rating: '9.0' },
        { season: 1, rating: 0 },
        { season: 2, rating: 9.4 }
      ]
    }
  }));
  assert.deepEqual(cm, { imdb: 9.5, imdbSeasons: { '1': 8.5, '2': 9.4 } });

  const wallSrc2 = readEts('components/home/PosterWall.ets');
  assert.match(wallSrc2, /prefetchQueue: RequestQueue = new RequestQueue\(1\)/);
  assert.match(wallSrc2, /schedulePreload\(/);
  assert.match(wallSrc2, /this\.prefetchQueue\.clear\(\)/);
  assert.match(wallSrc2, /this\.prefetchQueue\.cancel\(key\)/);
}

console.log('verify-multi-source-metadata: ALL OK');
