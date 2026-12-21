import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import {
  DETAIL_CACHE_TTL_MS,
  seasonImagesUrl,
  parseTmdbSeasonPoster,
  parseTmdbSeasonBackdrop,
  firstEpisodeStill,
  pickSeasonArt
} from '../entry/src/main/ets/media/TmdbDetailModel.ts';

const rd = (rel) => readFileSync(new URL('../entry/src/main/ets/' + rel, import.meta.url), 'utf8');

// 1. images URL: parameter whitelist (no language, no title/path/media leakage)
{
  const u = new URL(seasonImagesUrl(1396, 2, 'k1'));
  assert.equal(u.hostname, 'api.themoviedb.org');
  assert.equal(u.pathname, '/3/tv/1396/season/2/images');
  assert.deepEqual([...u.searchParams.keys()].sort(), ['api_key', 'include_image_language']);
  assert.equal(u.searchParams.get('include_image_language'), 'zh,en,null');
  const bearer = new URL(seasonImagesUrl(5, 0, undefined, 'https://api.tmdb.org/'));
  assert.equal(bearer.origin, 'https://api.tmdb.org');
  assert.deepEqual([...bearer.searchParams.keys()], ['include_image_language']);
}

// 2. parsers
{
  assert.equal(parseTmdbSeasonPoster(JSON.stringify({ poster_path: '/s2.jpg', episodes: [] })), '/s2.jpg');
  assert.equal(parseTmdbSeasonPoster(JSON.stringify({ poster_path: '../x.jpg' })), undefined);
  assert.equal(parseTmdbSeasonPoster(JSON.stringify({ poster_path: null })), undefined);
  assert.equal(parseTmdbSeasonPoster('nope'), undefined);
  assert.equal(parseTmdbSeasonBackdrop(JSON.stringify({ backdrops: [{ file_path: '/bad/x.jpg' }, { file_path: '/b1.jpg' }, { file_path: '/b2.jpg' }], posters: [] })), '/b1.jpg');
  assert.equal(parseTmdbSeasonBackdrop(JSON.stringify({ backdrops: [] })), undefined);
  assert.equal(parseTmdbSeasonBackdrop('nope'), undefined);
  const eps = new Map([[3, { episodeNumber: 3, name: '', stillPath: '/e3.jpg' }], [1, { episodeNumber: 1, name: '' }], [2, { episodeNumber: 2, name: '', stillPath: '/e2.jpg' }]]);
  assert.equal(firstEpisodeStill(eps), '/e2.jpg');
  assert.equal(firstEpisodeStill(new Map()), undefined);
}

// 3. priority
{
  const show = { posterPath: '/show-p.jpg', backdropPath: '/show-b.jpg' };
  assert.deepEqual(pickSeasonArt(show, undefined), {
    posterPath: '/show-p.jpg', backdropPath: '/show-b.jpg', backdropBlurred: false
  });
  assert.deepEqual(pickSeasonArt(show, { posterPath: '/sp.jpg', backdropPath: '/sb.jpg', stillPath: '/st.jpg' }), {
    posterPath: '/sp.jpg', backdropPath: '/sb.jpg', backdropBlurred: false
  });
  assert.deepEqual(pickSeasonArt(show, { stillPath: '/st.jpg' }), {
    posterPath: '/show-p.jpg', backdropPath: '/st.jpg', backdropBlurred: true
  });
  assert.deepEqual(pickSeasonArt(show, {}), {
    posterPath: '/show-p.jpg', backdropPath: '/show-b.jpg', backdropBlurred: false
  });
  assert.deepEqual(pickSeasonArt({}, { posterPath: '/sp.jpg' }), {
    posterPath: '/sp.jpg', backdropPath: undefined, backdropBlurred: false
  });
}

// 4. source contracts
{
  const model = readFileSync(new URL('../entry/src/main/ets/media/TmdbDetailModel.ts', import.meta.url), 'utf8');
  const cache = rd('data/TmdbDetailCache.ets');
  const client = rd('media/TmdbClient.ets');
  const page = rd('pages/PosterDetailPage.ets');

  // season art shares the 7-day season cache
  assert.equal(DETAIL_CACHE_TTL_MS, 7 * 24 * 60 * 60 * 1000);
  assert.match(cache, /backdropPath/, 'season envelope must store the season images result');
  assert.match(cache, /isCacheFresh\(savedAtMs, nowMs\)/);
  assert.match(client, /seasonImagesUrl\(/);
  assert.match(client, /putSeason\(tvId, seasonNumber, this\.language, data\)/);

  // no logging in the new request path
  assert.ok(!/console\.|hilog|recordDiagnostic/.test(model + cache), 'model and cache must not log');

  // TmdbDetailCache: no synchronous fs calls
  assert.ok(!/fs\.\w+Sync\(/.test(cache), 'TmdbDetailCache must not call sync fs APIs');
  assert.match(cache, /await fs\.rename\(/);

  // detail page: blur via ArkUI, season selection re-picks art, still downloaded at w780
  assert.match(page, /pickSeasonArt\(/);
  assert.match(page, /\.blur\(/);
  assert.match(page, /selectSeason[\s\S]*?refreshArt\(\)/);

  const apply = page.slice(page.indexOf('private async applyArtPick'), page.indexOf('private async refreshArt'));
  const art = runInNewContext(stripTypeScriptTypes(`new class { ${apply} }`));
  Object.assign(art, { alive: true, artSeq: 0, wallPoster: 'wall', entrySeasonIndex: 2, selectedSeasonIndex: 2 });
  const images = { image: async path => path };
  const season = { posterPath: 'season', backdropPath: 'still', backdropBlurred: false };
  await art.applyArtPick(images, season, 'still');
  assert.equal(art.posterFile, 'wall');
  assert.equal(art.backdropFile, 'still');
  art.selectedSeasonIndex = 1;
  await art.applyArtPick(images, season, 'poster');
  assert.equal(art.posterFile, 'season');
  await art.applyArtPick({ image: async () => undefined }, season, 'poster');
  assert.equal(art.posterFile, 'wall');
  const late = art.applyArtPick(images, season, 'poster');
  art.selectedSeasonIndex = 2;
  await art.applyArtPick(images, season, 'poster');
  await late;
  assert.equal(art.posterFile, 'wall');
  assert.equal(art.backdropFile, 'wall');
  assert.match(page, /payload\.match = match;\s*this\.wallPoster = undefined/);
  art.wallPoster = undefined;
  await art.applyArtPick(images, season, 'poster');
  assert.equal(art.posterFile, 'season');

  // poster wall view/aggregation/match store never fetch season art directly (PosterSession syncs active-season poster)
  for (const f of ['components/home/PosterWallView.ets', 'media/PosterAggregateModel.ts', 'data/PosterMatchStore.ets']) {
    const src = rd(f);
    assert.ok(!/seasonData|pickSeasonArt|seasonImagesUrl|parseTmdbSeasonPoster|\.season\(/.test(src), `${f} must not use season art`);
  }
}

console.log('verify-tmdb-season-art OK');
