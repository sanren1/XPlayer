import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  filterWatchMarksByCategory,
  parseWatchMarkStoreJson,
  serializeWatchMarkStoreJson,
  sortWatchMarkRecords,
  watchMarkRecordToWorkItem,
  workItemToWatchMarkRecord
} from '../entry/src/main/ets/media/WatchMarkModel.ts';
import {
  TMDB_MOVIE_GENRE_OPTIONS,
  TMDB_TV_GENRE_OPTIONS,
  discoveryDiscoverUrl,
  parseTmdbDiscoveryList
} from '../entry/src/main/ets/media/TmdbModel.ts';
import { tmdbItemToWorkItem } from '../entry/src/main/ets/media/AggregateDiscoveryModel.ts';
import {
  DEFAULT_MOVIE_TV_JSON_RULES,
  MOVIE_TV_JSON_SEED_VERSION
} from '../entry/src/main/ets/media/BtSubscriptionModel.ts';

// 1. WatchMarkModel pure logic tests
{
  const tvWork = {
    key: 'tmdb:tv:1396',
    category: 'tv',
    title: '绝命毒师',
    originalTitle: 'Breaking Bad',
    year: 2008,
    rating: 9.54,
    tmdbPosterPath: '/ggFHVNu6YYI5L9pCfOacjizRGt.jpg',
    tmdbId: 1396,
    imdbId: 'tt0903747',
    genreIds: [18, 80, 18, -3, 0, 1.5]
  };
  const tvRecord = workItemToWatchMarkRecord(tvWork, 'want', 1700000100.8);
  assert.equal(tvRecord.key, 'tmdb:tv:1396');
  assert.equal(tvRecord.status, 'want');
  assert.equal(tvRecord.updatedAtMs, 1700000100);
  assert.equal(tvRecord.rating, 9.5);
  assert.equal(tvRecord.tmdbId, 1396);
  assert.deepEqual(tvRecord.genreIds, [18, 80]);

  const roundTrippedTv = watchMarkRecordToWorkItem(tvRecord);
  assert.equal(roundTrippedTv.key, tvWork.key);
  assert.equal(roundTrippedTv.category, tvWork.category);
  assert.equal(roundTrippedTv.title, tvWork.title);
  assert.equal(roundTrippedTv.originalTitle, tvWork.originalTitle);
  assert.equal(roundTrippedTv.year, tvWork.year);
  assert.equal(roundTrippedTv.tmdbPosterPath, tvWork.tmdbPosterPath);
  assert.equal(roundTrippedTv.tmdbId, tvWork.tmdbId);
  assert.equal(roundTrippedTv.imdbId, tvWork.imdbId);
  assert.deepEqual(roundTrippedTv.genreIds, [18, 80]);

  const animeWork = {
    key: 'bgm:400602',
    category: 'anime',
    title: '葬送的芙莉莲',
    originalTitle: '葬送のフリーレン',
    year: 2023,
    rating: 8.8,
    posterUrl: 'https://lain.bgm.tv/pic/cover/l/12/34/400602.jpg',
    bangumiId: 400602,
    weekday: 5
  };
  const animeRecord = workItemToWatchMarkRecord(animeWork, 'watched', 1700000200);
  const roundTrippedAnime = watchMarkRecordToWorkItem(animeRecord);
  assert.equal(roundTrippedAnime.bangumiId, 400602);
  assert.equal(roundTrippedAnime.weekday, 5);
  assert.equal(roundTrippedAnime.posterUrl, animeWork.posterUrl);
  assert.equal(roundTrippedAnime.genreIds, undefined);

  const movieRecord = workItemToWatchMarkRecord({
    key: 'tmdb:movie:693134',
    category: 'movie',
    title: '沙丘2',
    originalTitle: 'Dune: Part Two',
    year: 2024,
    tmdbId: 693134,
    genreIds: [878, 12]
  }, 'want', 1700000300);

  // Deduplication keeps newest updatedAtMs for same key, skips malformed records
  const rawMixed = JSON.stringify([
    null,
    'bad',
    [],
    { key: '', status: 'want', updatedAtMs: 10, category: 'movie', title: 'Empty Key' },
    { key: 'tmdb:movie:1', status: 'invalid', updatedAtMs: 10, category: 'movie', title: 'Bad Status' },
    { key: 'tmdb:movie:2', status: 'want', updatedAtMs: -5, category: 'movie', title: 'Neg Time' },
    { key: 'tmdb:movie:3', status: 'want', updatedAtMs: 10, category: 'other', title: 'Bad Category' },
    { key: 'tmdb:movie:4', status: 'want', updatedAtMs: 10, category: 'movie', title: '   ' },
    { ...tvRecord, status: 'watched', updatedAtMs: 1700000050 },
    tvRecord,
    { ...tvRecord, status: 'watched', updatedAtMs: 1700000099 },
    animeRecord,
    movieRecord
  ]);
  assert.deepEqual(parseWatchMarkStoreJson('{broken'), []);
  assert.deepEqual(parseWatchMarkStoreJson('{}'), []);
  const parsed = parseWatchMarkStoreJson(rawMixed);
  assert.equal(parsed.length, 3);
  const dedupedTv = parsed.find(r => r.key === 'tmdb:tv:1396');
  assert.ok(dedupedTv !== undefined);
  assert.equal(dedupedTv.status, 'want');
  assert.equal(dedupedTv.updatedAtMs, 1700000100);

  // Serialization & sorting (newest first, tie-break key ascending)
  const serialized = serializeWatchMarkStoreJson([tvRecord, movieRecord, animeRecord]);
  const reParsed = parseWatchMarkStoreJson(serialized);
  assert.deepEqual(reParsed.map(r => r.key), ['tmdb:movie:693134', 'bgm:400602', 'tmdb:tv:1396']);

  const tiedA = { ...tvRecord, key: 'tmdb:tv:100', updatedAtMs: 500 };
  const tiedB = { ...tvRecord, key: 'tmdb:tv:200', updatedAtMs: 500 };
  const newer = { ...movieRecord, updatedAtMs: 900 };
  assert.deepEqual(sortWatchMarkRecords([tiedB, newer, tiedA]).map(r => r.key), [
    'tmdb:movie:693134',
    'tmdb:tv:100',
    'tmdb:tv:200'
  ]);

  // Category + status filtering
  const olderTvWant = workItemToWatchMarkRecord({
    key: 'tmdb:tv:100',
    category: 'tv',
    title: 'Show A',
    tmdbId: 100
  }, 'want', 1699999900);
  const tvWatched = workItemToWatchMarkRecord({
    key: 'tmdb:tv:200',
    category: 'tv',
    title: 'Show B',
    tmdbId: 200
  }, 'watched', 1700000500);
  const filteredTvWant = filterWatchMarksByCategory([olderTvWant, tvRecord, tvWatched, animeRecord, movieRecord], 'tv', 'want');
  assert.deepEqual(filteredTvWant.map(r => r.key), ['tmdb:tv:1396', 'tmdb:tv:100']);
  assert.deepEqual(filterWatchMarksByCategory([tvRecord, animeRecord, movieRecord], 'anime', 'watched').map(r => r.key), ['bgm:400602']);
  assert.deepEqual(filterWatchMarksByCategory([tvRecord, animeRecord, movieRecord], 'movie', 'watched'), []);
}

// 2. TmdbModel & AggregateDiscoveryModel genre pipeline tests
{
  const parsedTmdb = parseTmdbDiscoveryList('movie', JSON.stringify({
    results: [
      {
        id: 101,
        title: '测试电影',
        original_title: 'Test Movie',
        release_date: '2025-05-01',
        poster_path: '/abc123.jpg',
        vote_average: 8.26,
        overview: 'Intro',
        genre_ids: [28, 878, 28, 0, -5, 3.14, '18', null]
      },
      {
        id: 102,
        title: '无有效题材',
        original_title: 'No Valid Genres',
        genre_ids: [0, -1, 'bad']
      }
    ]
  }));
  assert.equal(parsedTmdb.length, 2);
  assert.deepEqual(parsedTmdb[0].genreIds, [28, 878]);
  assert.equal(parsedTmdb[1].genreIds, undefined);

  const mappedWork = tmdbItemToWorkItem(parsedTmdb[0]);
  assert.equal(mappedWork.key, 'tmdb:movie:101');
  assert.deepEqual(mappedWork.genreIds, [28, 878]);
  assert.equal(tmdbItemToWorkItem(parsedTmdb[1]).genreIds, undefined);

  const withGenreUrl = discoveryDiscoverUrl('movie', 'zh-CN', 'demo_key', 'https://api.themoviedb.org', 2, 878);
  assert.ok(withGenreUrl.includes('with_genres=878'));
  assert.ok(withGenreUrl.includes('page=2'));
  assert.ok(withGenreUrl.includes('sort_by=popularity.desc&vote_count.gte=50'));
  const ratingSortedUrl = discoveryDiscoverUrl('tv', 'zh-CN', 'demo_key', 'https://api.themoviedb.org', 1, 18, 'vote_average.desc');
  assert.ok(ratingSortedUrl.includes('sort_by=vote_average.desc&vote_count.gte=200'));
  assert.ok(ratingSortedUrl.includes('with_genres=18'));
  const defaultPopularUrl = discoveryDiscoverUrl('movie', 'zh-CN', 'demo_key', 'https://api.themoviedb.org', 1, undefined, 'popularity.desc');
  assert.ok(defaultPopularUrl.includes('sort_by=popularity.desc&vote_count.gte=50'));
  for (const invalidGenre of [undefined, 0, -1, 2.5]) {
    const url = discoveryDiscoverUrl('tv', 'zh-CN', undefined, 'https://api.themoviedb.org', 1, invalidGenre);
    assert.ok(!url.includes('with_genres='), `must omit with_genres for ${String(invalidGenre)}`);
  }

  for (const [label, options] of [
    ['TMDB_MOVIE_GENRE_OPTIONS', TMDB_MOVIE_GENRE_OPTIONS],
    ['TMDB_TV_GENRE_OPTIONS', TMDB_TV_GENRE_OPTIONS]
  ]) {
    assert.ok(options.length > 0, `${label} must be non-empty`);
    const ids = new Set();
    for (const opt of options) {
      assert.ok(Number.isInteger(opt.id) && opt.id > 0, `${label} id must be positive integer`);
      assert.ok(typeof opt.label === 'string' && opt.label.trim().length > 0, `${label} label must be non-empty`);
      assert.ok(!ids.has(opt.id), `${label} id ${opt.id} must be unique`);
      ids.add(opt.id);
    }
  }
}

// 3. Static contracts for "Other" tab source fetching fixes
{
  const jsonClientSrc = readFileSync(new URL('../entry/src/main/ets/media/BtJsonSourceClient.ets', import.meta.url), 'utf8');
  const knabenStart = jsonClientSrc.indexOf('if (isKnabenPost)');
  const knabenEnd = jsonClientSrc.indexOf("if (rule.jsonAdapter === 'generic')", knabenStart);
  assert.ok(knabenStart > 0 && knabenEnd > knabenStart);
  const knabenSlice = jsonClientSrc.slice(knabenStart, knabenEnd);
  const knabenEmptyStart = knabenSlice.indexOf('} else {');
  assert.ok(knabenEmptyStart > 0, 'isKnabenPost must separate empty-keyword payload');
  const knabenEmptySlice = knabenSlice.slice(knabenEmptyStart);
  assert.ok(!knabenEmptySlice.includes('query:'), 'isKnabenPost must omit query when keyword is empty');

  const genericStart = knabenEnd;
  const genericEnd = jsonClientSrc.indexOf("if (rule.jsonAdapter === 'yts'", genericStart);
  assert.ok(genericEnd > genericStart);
  const genericSlice = jsonClientSrc.slice(genericStart, genericEnd);
  assert.ok(
    genericSlice.includes("trimmedKeyword.length === 0 && rule.latestUrl === undefined && rule.searchUrl.includes('{keyword}')") &&
    genericSlice.includes('return [];'),
    'generic JSON adapter must return [] for empty keyword without latestUrl when searchUrl requires {keyword}'
  );

  assert.equal(MOVIE_TV_JSON_SEED_VERSION, 6);
  const torrentsCsvRule = DEFAULT_MOVIE_TV_JSON_RULES.find(r => r.id === 'preset:torrents-csv');
  assert.ok(torrentsCsvRule !== undefined);
  assert.equal(torrentsCsvRule.latestUrl, undefined);

  const subModelSrc = readFileSync(new URL('../entry/src/main/ets/media/BtSubscriptionModel.ts', import.meta.url), 'utf8');
  assert.ok(!subModelSrc.includes('torrents-csv.com/service/new'), 'BtSubscriptionModel must not contain dead torrents-csv latestUrl');

  const subServiceSrc = readFileSync(new URL('../entry/src/main/ets/media/BtSubscriptionService.ets', import.meta.url), 'utf8');
  assert.ok(subServiceSrc.includes('version < 6'), 'BtSubscriptionService must include version < 6 migration');
  assert.ok(subServiceSrc.includes("rule.latestUrl === 'https://torrents-csv.com/service/new'"));
}

// 4. UI interaction contracts
{
  const cardSrc = readFileSync(new URL('../entry/src/main/ets/components/bt/DiscoveryPosterCard.ets', import.meta.url), 'utf8');
  for (const token of [
    'ResponseType.LongPress',
    'MenuPreviewMode.NONE',
    'ResponseType.RightClick',
    'immersiveMenuMaterial',
    "@Consume('watchMarkVersion')",
    '标记想看',
    '标记看过',
    'peekPosterPath'
  ]) {
    assert.ok(cardSrc.includes(token), `DiscoveryPosterCard must include ${token}`);
  }

  const detailSrc = readFileSync(new URL('../entry/src/main/ets/pages/AggregateDetailPage.ets', import.meta.url), 'utf8');
  for (const token of ['toggleWatchMark', '想看', '看过']) {
    assert.ok(detailSrc.includes(token), `AggregateDetailPage must include ${token}`);
  }

  const browseSrc = readFileSync(new URL('../entry/src/main/ets/components/bt/BtBrowseContent.ets', import.meta.url), 'utf8');
  const searchStart = browseSrc.indexOf('@Builder private searchCapsule()');
  const searchEnd = browseSrc.indexOf('@Builder private header()', searchStart);
  assert.ok(searchStart > 0 && searchEnd > searchStart);
  const searchSlice = browseSrc.slice(searchStart, searchEnd);
  assert.ok(!searchSlice.includes('bindPopup'), 'searchCapsule must not contain bindPopup');
  assert.ok(!searchSlice.includes('筛选'), 'searchCapsule must not contain 筛选');

  const subStart = browseSrc.indexOf('@Builder private subControlRow()');
  const subEnd = browseSrc.indexOf('@Builder private discoverySlotBody(', subStart);
  assert.ok(subStart > 0 && subEnd > subStart);
  const subSlice = browseSrc.slice(subStart, subEnd);
  assert.ok(subSlice.includes('btFilterButton'), 'subControlRow must include btFilterButton');
  assert.ok(subSlice.includes('discoveryFilterButton'), 'subControlRow must include discoveryFilterButton');

  assert.ok(!browseSrc.includes('selectedSubgroups'), 'BtBrowseContent must not contain selectedSubgroups');
  assert.ok(!browseSrc.includes('collectSubgroups'), 'BtBrowseContent must not contain collectSubgroups');
  for (const token of [
    'availableBtSources',
    'availableBtResolutions',
    'pruneIncompatibleBtFilters',
    'peekWatchMarksByCategory',
    'DiscoverySortMode',
    '评分最高',
    'TouchLightButton',
    'inPopup: true',
    'systemMaterial: immersiveMenuMaterial(',
    'peekPosterPath',
    'activeSlot',
    'outgoingItems',
    'TransitionEffect.asymmetric',
    'SUB_BAR_HIDE_DELTA_VP',
    'SUB_BAR_SHOW_DELTA_VP',
    'SUB_BAR_HIDE_MIN_OFFSET_VP',
    'SUB_BAR_TOP_SNAP_VP',
    'btListOriginOffset'
  ]) {
    assert.ok(browseSrc.includes(token), `BtBrowseContent must include ${token}`);
  }

  const filterPopupStart = browseSrc.indexOf('@Builder private filterPopup()');
  const filterPopupEnd = browseSrc.indexOf('@Builder private discoveryFilterPopup()', filterPopupStart);
  assert.ok(filterPopupStart > 0 && filterPopupEnd > filterPopupStart);
  const filterPopupSlice = browseSrc.slice(filterPopupStart, filterPopupEnd);
  assert.ok(
    filterPopupSlice.includes('this.pruneIncompatibleBtFilters()'),
    'filterPopup must call pruneIncompatibleBtFilters() when changing selectedSites'
  );

  for (const fnName of ['weekdaySegment', 'tvBoardSegment', 'movieBoardSegment']) {
    const start = browseSrc.indexOf(`@Builder private ${fnName}()`);
    const end = browseSrc.indexOf('@Builder private ', start + 1);
    assert.ok(start > 0 && end > start, `must locate ${fnName}`);
    const slice = browseSrc.slice(start, end);
    assert.ok(
      slice.includes("this.discoveryStatusFilter === 'want'") &&
      slice.includes("this.discoveryStatusFilter === 'watched'") &&
      slice.includes("this.discoveryStatusFilter = 'all'"),
      `${fnName} must switch back to 'all' when tapped from want/watched`
    );
  }
}

// 5. Batch A contracts: genre pagination top-up & "Other" tab full source states
{
  const browseSrc = readFileSync(new URL('../entry/src/main/ets/components/bt/BtBrowseContent.ets', import.meta.url), 'utf8');
  for (const token of [
    'TARGET_GENRE_BATCH',
    'MAX_EXTRA_GENRE_PAGES',
    'needsNonAllGenreTopUp',
    'failedSiteIds',
    'BtSourceFilterState',
    "'need_keyword'",
    "'failed'",
    "'empty'",
    'isSearchOnlyGenericJsonRule'
  ]) {
    assert.ok(browseSrc.includes(token), `BtBrowseContent must include ${token}`);
  }

  const jsonClientSrc = readFileSync(new URL('../entry/src/main/ets/media/BtJsonSourceClient.ets', import.meta.url), 'utf8');
  assert.ok(
    jsonClientSrc.includes('export function isSearchOnlyGenericJsonRule('),
    'BtJsonSourceClient must export isSearchOnlyGenericJsonRule'
  );
  assert.ok(
    jsonClientSrc.includes('if (trimmedKeyword.length === 0 && isSearchOnlyGenericJsonRule(rule))') &&
    jsonClientSrc.includes('return [];'),
    'BtJsonSourceClient must skip search-only generic JSON rules when keyword is empty'
  );
}

// 6. Batch B contracts: BT resume auto-seek & peer refresh
{
  const cppSrc = readFileSync(new URL('../entry/src/main/cpp/torrent_napi.cpp', import.meta.url), 'utf8');
  for (const token of [
    'RefreshPeers',
    '"refreshPeers"',
    'isSmallHeadProbe',
    'stagnantSince',
    'lastReannounce'
  ]) {
    assert.ok(cppSrc.includes(token), `torrent_napi.cpp must include ${token}`);
  }
  assert.ok(
    cppSrc.includes('peer_turnover_interval, 15'),
    'torrent_napi.cpp must set peer_turnover_interval to 15'
  );
  assert.ok(
    cppSrc.includes('peer_turnover_cutoff, 75'),
    'torrent_napi.cpp must set peer_turnover_cutoff to 75'
  );

  const dtsSrc = readFileSync(new URL('../entry/src/main/cpp/types/libxplayer_torrent/index.d.ts', import.meta.url), 'utf8');
  assert.ok(
    dtsSrc.includes('export function refreshPeers(taskId: string): boolean;'),
    'libxplayer_torrent/index.d.ts must declare refreshPeers(taskId: string): boolean'
  );

  const sessionSrc = readFileSync(new URL('../entry/src/main/ets/media/BtStreamSession.ets', import.meta.url), 'utf8');
  for (const token of [
    'refreshPeers(): void',
    'resumeOffset',
    'TRACKER_FETCH_TIMEOUT_MS: number = 5_000'
  ]) {
    assert.ok(sessionSrc.includes(token), `BtStreamSession.ets must include ${token}`);
  }

  const mpvSrc = readFileSync(new URL('../entry/src/main/ets/player/MpvPlayerEngine.ets', import.meta.url), 'utf8');
  for (const token of [
    'setPendingMpvInitialStartPosition',
    'clearPendingMpvInitialStartPosition',
    'initialStartAppliedMs'
  ]) {
    assert.ok(mpvSrc.includes(token), `MpvPlayerEngine.ets must include ${token}`);
  }

  const playerSrc = readFileSync(new URL('../entry/src/main/ets/pages/PlayerPage.ets', import.meta.url), 'utf8');
  for (const token of [
    'autoReconnectBtPlayback',
    'btPlayback.refreshPeers',
    'beginSeekLoading(resumeMs)',
    'st.positionMs < 5000'
  ]) {
    assert.ok(playerSrc.includes(token), `PlayerPage.ets must include ${token}`);
  }

  const homePlaybackSrc = readFileSync(new URL('../entry/src/main/ets/components/home/HomePlayback.ets', import.meta.url), 'utf8');
  for (const token of ['item.btTrackers', 'resumeHint']) {
    assert.ok(homePlaybackSrc.includes(token), `HomePlayback.ets must include ${token}`);
  }
}

console.log('PASS: Discovery watchlist, genre filters, BT source fixes, and UI interaction contracts.');
