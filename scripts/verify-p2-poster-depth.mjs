import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { findLocalBackdropName, findLocalPosterName, parseNfoIds } from '../entry/src/main/ets/media/LocalArtworkResolver.ts';

assert.equal(findLocalPosterName(['ep01.mkv', 'Poster.JPG', 'cover.png']), 'Poster.JPG');
assert.equal(findLocalPosterName(['ep01.mkv', 'folder.png']), 'folder.png');
assert.equal(findLocalPosterName(['ep01.mkv']), undefined);
assert.equal(findLocalBackdropName(['ep01.mkv', 'Fanart.jpg']), 'Fanart.jpg');
assert.equal(findLocalBackdropName(['backdrop.png']), 'backdrop.png');
assert.deepEqual(
  parseNfoIds('<tvshow><uniqueid type="tmdb">1396</uniqueid><uniqueid type="imdb">TT0903747</uniqueid></tvshow>'),
  { tmdbId: 1396, imdbId: 'tt0903747' }
);
assert.deepEqual(parseNfoIds('<movie><tmdbid>550</tmdbid><id>tt0137523</id></movie>'), { tmdbId: 550, imdbId: 'tt0137523' });
assert.deepEqual(parseNfoIds('<movie><title>Unknown</title></movie>'), { tmdbId: undefined, imdbId: undefined });

const read = (p) => readFileSync(new URL(`../entry/src/main/ets/${p}`, import.meta.url), 'utf8');
assert.match(read('components/home/RematchDialog.ets'), /placeholder:\s*'片名或剧名'/);
assert.match(read('pages/PosterDetailPage.ets'), /已改为普通卡片[\s\S]*?getRouter\(\)\.back\(\)/);
assert.match(read('components/home/PosterWall.ets'), /this\.failed > 0 && this\.pending === 0/);

console.log('P2-3 poster depth: local artwork/NFO parser, rematch polish, unmatch auto-back & partial failure feedback passed.');
