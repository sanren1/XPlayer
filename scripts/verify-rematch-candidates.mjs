import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { rankCandidates, MAX_CANDIDATES, imageUrl, searchUrl } from '../entry/src/main/ets/media/TmdbModel.ts';

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
const client = read('entry/src/main/ets/media/TmdbClient.ets');
const wall = read('entry/src/main/ets/components/home/PosterWall.ets');
const dialog = read('entry/src/main/ets/components/home/RematchDialog.ets');
const folder = read('entry/src/main/ets/components/home/FolderContent.ets');

// rankCandidates: cap, order, merge of tv and movie, dedupe, poster required
const r = (o) => ({ id: 1, poster_path: '/a.jpg', ...o });
assert.equal(MAX_CANDIDATES, 8);
const many = Array.from({ length: 12 }, (_, i) => r({ id: 100 + i, name: 'Frieren' }));
assert.equal(rankCandidates('frieren', [{ kind: 'tv', results: many }], {}).length, 8);
const merged = rankCandidates('dune', [
  { kind: 'movie', results: [r({ id: 1, title: 'Dune', release_date: '1984-12-14' })] },
  { kind: 'tv', results: [r({ id: 2, name: 'Dune', first_air_date: '2000-12-03' })] }
], { language: 'zh-CN' });
assert.deepEqual(merged.map((c) => c.kind).sort(), ['movie', 'tv']);
assert.deepEqual(merged.find((c) => c.kind === 'movie'), { id: 1, kind: 'movie', title: 'Dune', year: 1984, posterPath: '/a.jpg' });
const ranked = rankCandidates('the matrix', [{ kind: 'movie', results: [
  r({ id: 7, title: 'The Matrix Resurrections', release_date: '2021-12-16' }),
  r({ id: 8, title: 'The Matrix', release_date: '1999-03-30' })] }], { year: 1999 });
assert.equal(ranked[0].id, 8);
assert.equal(rankCandidates('x', [{ kind: 'movie', results: [r({ title: 'Nothing like it' }), r({ id: 2, title: 'The X', poster_path: null })] }], {}).length, 0);
assert.equal(rankCandidates('dune', [{ kind: 'movie', results: [r({ id: 1, title: 'Dune' })] }, { kind: 'movie', results: [r({ id: 1, title: 'Dune' })] }], {}).length, 1);
// request carries only query, year, language, api_key
assert.equal(searchUrl('tv', 'abc', 2020, 'zh-CN', 'K'), 'https://api.themoviedb.org/3/search/tv?query=abc&first_air_date_year=2020&language=zh-CN&api_key=K');
assert.ok(imageUrl('/a.jpg', undefined, 'w154').includes('/t/p/w154/'));

// client.candidates: shared sequence (<=4 requests), same search URL builder, thumbnails via the image limiter
assert.match(client, /candidates\(query: string, year: number \| undefined, kind\?: TmdbKind\): Promise<Array<TmdbCandidate>>/);
const cand = client.slice(client.indexOf('async candidates('), client.indexOf('private async lookup('));
assert.ok(cand.includes('searchSequence(') && cand.includes('searchUrl(') && cand.includes('rankCandidates('));
assert.ok(!/recordDiagnostic|console\.|hilog/.test(cand));
assert.match(client, /image\(imagePath: string, size: TmdbImageSize/); // thumbnails use image(path, 'w154') -> imageLimiter

// session: applyCandidate writes titles for the current language, clears the miss through apply, then shows the poster
assert.match(wall, /async applyCandidate\(key: string, candidate: TmdbCandidate\): Promise<void>/);
const ac = wall.slice(wall.indexOf('async applyCandidate('), wall.indexOf('async unmatch('));
assert.ok(ac.includes('withTitle(') && ac.includes('this.language') && ac.includes('this.apply('));
const ap = wall.slice(wall.indexOf('private async apply('), wall.indexOf('private async show('));
assert.ok(ap.includes('loadedMisses') && ap.includes('clearMiss(k)') && ap.includes('await this.show(k, value)'));
assert.ok(ap.includes('parsedIdentity(p) === parsedIdentity(old)')); // same-title entries of the directory follow
assert.match(wall, /thumb\(imagePath: string\)[^]*?client\.image\(imagePath, 'w154'\)/);

// dialog: results in a bounded Scroll, loading and empty states, late results dropped, no Promise without catch
assert.match(dialog, /Scroll\(\)/);
assert.match(dialog, /constraintSize\(\{ maxHeight:/);
assert.ok(dialog.includes('没有找到') && dialog.includes('LoadingProgress'));
assert.ok(dialog.includes("'剧集'") && dialog.includes("'电影'"));
assert.match(dialog, /aboutToDisappear\(\): void \{\s*this\.closed = true;/);
assert.match(dialog, /\.then\([^]*?if \(this\.closed \|\| [^]*?return;[^]*?\)\.catch\(/);
assert.match(dialog, /Button\('不显示海报'\)[^]*?Tokens\.danger/);
assert.ok(dialog.includes('onPrimary: (): void => this.runSearch()')); // search stays in the dialog
assert.ok(!/console\.|hilog|recordDiagnostic/.test(dialog));
for (const src of [dialog, folder.slice(folder.indexOf('private openRematchFor('), folder.indexOf('private openRematch('))]) {
  for (const m of src.matchAll(/\.then\(/g)) assert.ok(src.indexOf('.catch(', m.index) > m.index, 'every then has a catch');
}

// crash-fix constraints stay
assert.match(folder, /\n  private rematchDialog: CustomDialogController \| undefined = undefined;/);
assert.match(folder, /setTimeout\(\(\): void => \{\s*if \(this\.rematchAlive\(session\)\) this\.rematchDialog\?\.open\(\);\s*\}, 0\);/);
assert.match(folder, /private rematchAlive\(session: PosterSession\): boolean \{\s*return this\.alive && this\.session === session;/);
const opener = folder.slice(folder.indexOf('private openRematchFor('), folder.indexOf('private openRematch('));
assert.ok(opener.includes('this.rematchAlive(session)') && opener.includes('applyCandidate(key, candidate).catch('));
assert.match(opener, /session\.unmatch\(key\)\.then\([^\n]*toast\('已改为普通卡片'\)[^\n]*\.catch\(/);
console.log('rematch candidate checks passed');
