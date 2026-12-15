import { readSettingsSource } from './settings-source.mjs';
// R2: search fallback ladder, candidate scoring, negative cache, poster LRU, localized card titles, privacy.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import {
  searchSequence, stripSubtitle, splitBilingual, pickResult, searchUrl, MAX_SEARCH_REQUESTS,
  NEGATIVE_TTL_MS, isMissFresh, encodeMisses, decodeMisses,
  POSTER_CACHE_LIMIT, planEviction, encodeAccess, decodeAccess, formatCacheSize, isCacheImage,
  encodeMatches, decodeMatches, matchTitle, needsTitle, withTitle
} from '../entry/src/main/ets/media/TmdbModel.ts';

const sig = (steps) => steps.map((s) => `${s.kind}|${s.query}|${s.year ?? ''}`);

// ---- search ladder ------------------------------------------------------------------------
assert.deepEqual(sig(searchSequence({ query: 'the matrix', year: 1999, isEpisode: false })),
  ['movie|the matrix|1999', 'tv|the matrix|1999', 'movie|the matrix|', 'tv|the matrix|']);
assert.deepEqual(sig(searchSequence({ query: 'frieren', year: undefined, isEpisode: true })), ['tv|frieren|']); // no duplicate steps
assert.deepEqual(sig(searchSequence({ query: '进击的巨人 attack on titan', year: 2013, isEpisode: true })),
  ['tv|进击的巨人 attack on titan|2013', 'tv|进击的巨人 attack on titan|', 'tv|进击的巨人|', 'tv|attack on titan|']);
assert.deepEqual(sig(searchSequence({ query: '间谍过家家之新篇章', year: undefined, isEpisode: true })),
  ['tv|间谍过家家之新篇章|', 'tv|间谍过家家|']);
assert.deepEqual(sig(searchSequence({ query: '', year: 2000, isEpisode: true })), []);
assert.equal(MAX_SEARCH_REQUESTS, 4);
for (const parsed of [
  { query: '中文名 english name', year: 2020, isEpisode: false },
  { query: '中文名 english name', year: 2020, isEpisode: true },
  { query: 'a b: c', year: 1999, isEpisode: false }
]) assert.ok(searchSequence(parsed).length <= MAX_SEARCH_REQUESTS, JSON.stringify(parsed));
assert.equal(stripSubtitle('frieren: beyond journey'), 'frieren');
assert.equal(stripSubtitle('show - the movie'), 'show');
assert.equal(stripSubtitle('进击之巨人'), '进击');
assert.equal(stripSubtitle('之后'), '之后'); // never strips down to nothing
assert.equal(stripSubtitle('plain title'), 'plain title');
assert.deepEqual(splitBilingual('中文名 english name'), ['中文名', 'english name']);
assert.deepEqual(splitBilingual('only english'), []);
assert.deepEqual(splitBilingual('只有中文'), []);

// year parameter name depends on kind; only query, year, language, api_key are sent
const tvUrl = new URL(searchUrl('tv', 'x', 2020, 'zh-CN', 'k'));
assert.deepEqual([...tvUrl.searchParams.keys()].sort(), ['api_key', 'first_air_date_year', 'language', 'query']);
const mvUrl = new URL(searchUrl('movie', 'x', 2020, 'zh-CN', 'k'));
assert.deepEqual([...mvUrl.searchParams.keys()].sort(), ['api_key', 'language', 'query', 'year']);
assert.deepEqual([...new URL(searchUrl('tv', 'x', undefined, 'en-US', undefined)).searchParams.keys()].sort(), ['language', 'query']);

// ---- candidate scoring --------------------------------------------------------------------
const r = (o) => ({ id: 1, poster_path: '/a.jpg', ...o });
assert.equal(pickResult('the matrix', [r({ id: 7, title: 'Nothing' }), r({ id: 8, title: 'The Matrix' })], 'movie')?.id, 8); // best candidate, not first
assert.equal(pickResult('the matrix', [r({ id: 7, title: 'The Matrix Reloaded' }), r({ id: 8, title: 'The Matrix' })], 'movie')?.id, 8);
// boundary: Dice 0.333 is under the 0.4 threshold; a year within 1 or a matching kind lifts it over
const near = [r({ title: 'abcxyzw', first_air_date: '2010-05-01', release_date: '2010-05-01' })];
assert.equal(pickResult('abcdefg', near, 'tv'), undefined);
assert.equal(pickResult('abcdefg', near, 'tv', [], { year: 2010 })?.id, 1);
assert.equal(pickResult('abcdefg', near, 'tv', [], { year: 2011 })?.id, 1); // difference of 1 still counts
assert.equal(pickResult('abcdefg', near, 'tv', [], { year: 2012 }), undefined); // difference of 2 does not
assert.equal(pickResult('abcdefg', near, 'tv', [], { isEpisode: true })?.id, 1); // tv + episode number
assert.equal(pickResult('abcdefg', near, 'tv', [], { isEpisode: false }), undefined); // tv without episode number
assert.equal(pickResult('abcdefg', near, 'movie', [], { isEpisode: false })?.id, 1); // movie without episode number
// floor: a very weak title cannot be rescued by both bonuses
const weak = [r({ title: 'abcxyzwvut', first_air_date: '2010-01-01' })];
assert.equal(pickResult('abcdefghij', weak, 'tv', [], { year: 2010, isEpisode: true }), undefined);
// alias still wins, exact-title rule for very short CJK queries is kept
assert.equal(pickResult('seitokai', [r({ name: '生徒会' })], 'tv', ['Seitokai'])?.id, 1);
assert.equal(pickResult('学生会', [r({ name: '妄想学生会' })], 'tv', [], { year: 2010, isEpisode: true }), undefined);
// titles come back under the requested language only
assert.deepEqual(pickResult('进击的巨人', [r({ id: 5, name: '进击的巨人' })], 'tv', [], { language: 'zh-CN' }),
  { id: 5, kind: 'tv', posterPath: '/a.jpg', titles: { 'zh-CN': '进击的巨人' } });
assert.equal(pickResult('the matrix', [r({ title: 'The Matrix' })], 'movie')?.titles, undefined);

// ---- negative cache -----------------------------------------------------------------------
assert.equal(NEGATIVE_TTL_MS, 24 * 3600 * 1000);
const T = 1_000_000_000_000;
assert.equal(isMissFresh(T - NEGATIVE_TTL_MS + 1, T), true);
assert.equal(isMissFresh(T - NEGATIVE_TTL_MS, T), false); // exactly 24 h: retry
assert.equal(isMissFresh(T + 5000, T), false); // clock went backwards: do not trust it
const misses = decodeMisses(encodeMisses(new Map([['a', T - 1000], ['b', T - NEGATIVE_TTL_MS - 1]])), T);
assert.deepEqual([...misses], [['a', T - 1000]]); // expired rows are dropped on load
assert.equal(decodeMisses('garbage', T).size, 0);
assert.equal(decodeMisses(JSON.stringify([['', 1], ['k', 'x'], [5, 5]]), T).size, 0);
const manyMisses = new Map(); for (let i = 0; i < 2100; i++) manyMisses.set(`k${i}`, T - 1);
const keptMisses = decodeMisses(encodeMisses(manyMisses), T);
assert.ok(keptMisses.size <= 2000 && keptMisses.has('k2099') && !keptMisses.has('k0'));

// ---- poster LRU ---------------------------------------------------------------------------
assert.equal(POSTER_CACHE_LIMIT, 300 * 1024 * 1024);
const f = (name, size, accessMs) => ({ name, size, accessMs });
assert.deepEqual(planEviction([f('a.jpg', 100, 3), f('b.jpg', 100, 1), f('c.jpg', 100, 2)], 300), []); // exactly at the limit
assert.deepEqual(planEviction([f('a.jpg', 100, 3), f('b.jpg', 100, 1), f('c.jpg', 100, 2), f('d.jpg', 100, 4)], 300), ['b.jpg']);
assert.deepEqual(planEviction([f('a.jpg', 100, 3), f('b.jpg', 100, 1), f('c.jpg', 100, 2), f('d.jpg', 100, 4)], 150), ['b.jpg', 'c.jpg', 'a.jpg']);
assert.deepEqual(planEviction([f('b.jpg', 10, 1), f('a.jpg', 10, 1)], 10), ['a.jpg']); // ties: stable by name
assert.deepEqual(planEviction([f('a.jpg', 500, 1)], 300), ['a.jpg']);
assert.deepEqual(planEviction([], 300), []);
assert.deepEqual([...decodeAccess(encodeAccess(new Map([['a.jpg', 5], ['w300_b.png', 9]])))], [['a.jpg', 5], ['w300_b.png', 9]]);
assert.equal(decodeAccess('garbage').size, 0);
assert.equal(decodeAccess(JSON.stringify([['../x.jpg', 1], ['a.jpg', 'x'], ['b.jpg', 2]])).size, 1); // path-like names and bad times dropped
assert.equal(formatCacheSize(0), '0 MB');
assert.equal(formatCacheSize(500 * 1024), '<1 MB');
assert.equal(formatCacheSize(126 * 1024 * 1024 + 1000), '126 MB');
assert.equal(formatCacheSize(Number.NaN), '0 MB');

// ---- localized card titles; legacy records still decode ------------------------------------
const legacy = JSON.stringify([['k1', { id: 1, kind: 'tv', posterPath: '/a.jpg' }], ['k2', { id: 2, kind: 'movie', posterPath: '/b.jpg', titleChecked: true }], ['k3', 'none']]);
const old = decodeMatches(legacy);
assert.deepEqual(old.get('k1'), { id: 1, kind: 'tv', posterPath: '/a.jpg' });
assert.deepEqual(old.get('k2'), { id: 2, kind: 'movie', posterPath: '/b.jpg', titleChecked: true });
assert.equal(old.get('k3'), 'none');
assert.equal(needsTitle(old.get('k1'), 'zh-CN'), true); // no title yet: fetch once when visible
assert.equal(matchTitle(old.get('k1'), 'zh-CN'), undefined);
const filled = withTitle(old.get('k2'), 'zh-CN', ' 标题 ');
assert.deepEqual(filled, { id: 2, kind: 'movie', posterPath: '/b.jpg', titleChecked: true, titles: { 'zh-CN': '标题' } });
assert.equal(matchTitle(filled, 'zh-CN'), '标题');
assert.equal(needsTitle(filled, 'zh-CN'), false);
assert.equal(needsTitle(filled, 'en-US'), true); // language switched: missing in the new language
assert.equal(matchTitle(filled, 'en-US'), undefined);
assert.equal(withTitle(filled, 'zh-CN', '   '), filled); // empty titles are never stored
const both = withTitle(filled, 'en-US', 'Title');
assert.deepEqual(both.titles, { 'zh-CN': '标题', 'en-US': 'Title' });
assert.deepEqual(decodeMatches(encodeMatches(new Map([['k', both]]))).get('k'), both); // round trip
const hostile = decodeMatches(JSON.stringify([['k', { id: 1, kind: 'tv', posterPath: '/a.jpg', titles: { 'zh-CN': 5, 'bad lang': 'x', 'en-US': 'ok', 'fr-FR': 'y'.repeat(500) } }]]));
assert.deepEqual(hostile.get('k').titles, { 'en-US': 'ok' });
assert.equal(decodeMatches(JSON.stringify([['k', { id: 1, kind: 'tv', posterPath: '/a.jpg', titles: 'x' }]])).get('k').titles, undefined);

// ---- source contracts / privacy -------------------------------------------------------------
const dir = 'entry/src/main/ets/';
const rd = (p) => readFileSync(dir + p, 'utf8');
const client = rd('media/TmdbClient.ets');
const wall = rd('components/home/PosterWall.ets');
const view = rd('components/home/PosterWallView.ets');
const folder = rd('components/home/FolderContent.ets');
const panel = readSettingsSource();
const store = rd('data/PosterMatchStore.ets');
const cache = rd('data/PosterCache.ets');
const cacheFiles = ['w342-a.jpg', 'w342-b.jpg', '_access.json'];
let missing = false;
let unreadable = false;
let racingFile = false;
const PosterCache = runInNewContext(stripTypeScriptTypes(cache.replace(/^import\s[^;]+;$/gm, '')
  .replace(/^export class /m, 'class ') + '\nPosterCache;'), {
  isCacheImage,
  fs: {
    async access() { return !missing; },
    async listFile() { if (unreadable) throw new Error('unreadable directory'); return cacheFiles; },
    async stat(path) { if (racingFile && path.endsWith('b.jpg')) throw new Error('missing file'); return { size: 40 }; }
  }
});
const usage = PosterCache.of('/posters');
unreadable = true;
assert.equal(await usage.usage(), undefined, 'unreadable directory does not report zero');
unreadable = false;
assert.equal(await usage.usage(), 80, 'counts cached images and skips the index');
racingFile = true;
assert.equal(await usage.usage(), undefined, 'a failed stat does not report a partial size');
missing = true;
assert.equal(await usage.usage(), 0, 'known absent cache has zero bytes');
assert.match(panel, /this\.posterCacheText = (bytes|totalBytes) === undefined \? '' : formatCacheSize\(\1\)/);

assert.match(client, /searchSequence\(parsed\)/);
assert.match(client, /searchUrl\(step\.kind,\s*step\.query,\s*step\.year,\s*this\.language,\s*auth\.apiKey,\s*this\.apiBase\)/);
assert.ok(!/FALLBACK_LANGUAGE\s*\)\s*\{?\s*return primary/.test(client));
assert.match(client, /const cache: PosterCache = PosterCache\.of\(this\.postersDir\)/);
assert.match(client, /cache\.touch\(fileName\)/); // memory-only on every display
assert.match(client, /cache\.scheduleEvict\(\)/);
assert.match(client, /language:\s*this\.language/); // titles tagged with the search language

assert.match(store, /loadMisses\(\)/);
assert.match(store, /setMiss\(key: string\)/);
assert.match(store, /clearMiss\(key: string\)/);
assert.match(wall, /isMissFresh\(/);
assert.match(wall, /store\.setMiss\(key\)/);
assert.match(wall, /store\.clearMiss\(/);
assert.match(wall, /!outcome\.networkFailed|outcome\.networkFailed\)/); // a network failure is never recorded as a miss
assert.match(wall, /needsTitle\(/);
assert.match(wall, /titleOf\(key: string\)/);
assert.match(view, /row\.title|title:\s*this\.row\.title/);
assert.match(folder, /setArtwork\(key, this\.session\?\.fileOf\(key\), this\.session\?\.titleOf\(key\)\)/);

// LRU: access times are kept in memory and flushed in batches, never per display
assert.match(cache, /touch\(name: string\): void/);
assert.match(cache, /setTimeout\(/);
assert.match(cache, /planEviction\(/);
assert.match(cache, /POSTER_CACHE_LIMIT/);
const touchBody = cache.slice(cache.indexOf('touch(name: string): void'), cache.indexOf('scheduleEvict'));
assert.ok(!/fs\.(write|open)|flush\(\)\s*;/.test(touchBody.replace(/scheduleFlush\(\)/g, '')), 'touch must not write to disk');
assert.match(panel, /formatCacheSize\(/);
assert.match(panel, /PosterCache\.of\(/);
assert.match(panel, /trailing:\s*this\.posterCacheText/);
assert.ok(!/\.listFileSync|statSync|readdirSync/.test(cache + panel), 'size is computed asynchronously');

for (const [name, src] of [['PosterCache', cache], ['PosterMatchStore', store], ['PosterWall', wall]]) {
  assert.ok(!/console\.|hilog|recordDiagnostic/.test(src), `${name} must not log`);
}
for (const call of client.matchAll(/recordDiagnostic\(([\s\S]*?)\);/g)) {
  assert.ok(!/title|query|name|path|year/i.test(call[1].replace(/platformCode:\s*status/g, '').replace(/reasonCode:\s*errorCategory/g, '')),
    'diagnostics carry no title, query, or path');
}
// TMDB titles live in the match record only: never in preferences
const prefs = rd('data/PreferencesModel.ts');
assert.ok(!/btitlesb|matchTitle|posterTitle/.test(prefs));
assert.ok(!/btitlesb/.test(rd("diagnostics/DiagnosticLogModel.ts")));
// requests carry only query, year, language, api_key, and TMDB ids
const urlBuilders = readFileSync(dir + 'media/TmdbModel.ts', 'utf8');
const searchFn = urlBuilders.slice(urlBuilders.indexOf('export function searchUrl'), urlBuilders.indexOf('export function imageUrl'));
assert.ok(!/matchKey|folder|path|uri|host/i.test(searchFn.replace(/encodeURIComponent|apiBase/g, '')));

console.log('verify-tmdb-search-v3 OK');
