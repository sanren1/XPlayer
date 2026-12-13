import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseMediaTitle, SPECIAL_EPISODE_TAG, pickResult, rankCandidates, searchSequence, searchUrl, imageUrl, authOf, posterFileName, matchKey,
  encodeMatches, decodeMatches, AsyncLimiter, MATCH_LIMIT,
  DEFAULT_TMDB_API_BASE, FALLBACK_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE,
  normalizeHttpsBase, configurationUrl, classifyTmdbFailure } from '../entry/src/main/ets/media/TmdbModel.ts';

const p = (n, f = false) => parseMediaTitle(n, f);

// parseMediaTitle
assert.deepEqual(p('The.Matrix.1999.1080p.BluRay.x265-GRP.mkv'), { query: 'the matrix', year: 1999, isEpisode: false });
assert.deepEqual(p('Spirited Away (2001) [1080p].mkv'), { query: 'spirited away', year: 2001, isEpisode: false });
assert.deepEqual(p('Breaking.Bad.S02E05.720p.HDTV.x264-GRP.mkv'), { query: 'breaking bad', year: undefined, isEpisode: true });
assert.deepEqual(p('[LoliHouse] Frieren - 12 [WebRip 1080p HEVC-10bit AAC].mkv'), { query: 'frieren', year: undefined, isEpisode: true });
assert.deepEqual(p('进击的巨人 第12集 1080p.mp4'), { query: '进击的巨人', year: undefined, isEpisode: true });
assert.deepEqual(p('Dune Part Two 2024 2160p WEB-DL.mkv'), { query: 'dune part two', year: 2024, isEpisode: false });
assert.deepEqual(p('Game.of.Thrones.S01.1080p.BluRay', true), { query: 'game of thrones', year: undefined, isEpisode: true });
assert.equal(p('Season 2', true).query, '');
assert.equal(p('1080p.mkv').query, '');
assert.equal(p('[ReleaseGroup][辉夜大小姐想让我告白][01][1080p].mkv').query, '辉夜大小姐想让我告白');
assert.deepEqual(p('[SubGroup][大剑][01][1080P][BDRip].mkv'), { query: '大剑', year: undefined, isEpisode: true });
assert.deepEqual(p('[LoliHouse][葬送的芙莉莲][01][WebRip 1080p].mkv'), { query: '葬送的芙莉莲', year: undefined, isEpisode: true });
assert.equal(p('[1080p][HEVC].mkv').query, '');
assert.equal(p('[Ma10p_1080p].mkv').query, '');
assert.equal(p('[Hi10p][DVDRip][Complete].mkv').query, '');
assert.deepEqual(p('Ueno-san wa Bukiyou [Ma10p_1080p].mkv'), { query: 'ueno san wa bukiyou', year: undefined, isEpisode: false });
assert.deepEqual(p('Gintama Part1', true), { query: 'gintama', year: undefined, isEpisode: false });
assert.deepEqual(p('Gintama Part2', true), { query: 'gintama', year: undefined, isEpisode: false });
assert.deepEqual(p('Gintama Part 3', true), { query: 'gintama', year: undefined, isEpisode: false });
assert.deepEqual(p('Spy x Family Cour 2', true), { query: 'spy family', year: undefined, isEpisode: false });
assert.deepEqual(p('Monster TV 2004', true), { query: 'monster', year: 2004, isEpisode: false });
assert.deepEqual(p('Neon Genesis Evangelion - OP.mkv'), { query: 'neon genesis evangelion', year: undefined, isEpisode: true });
assert.deepEqual(p('Neon Genesis Evangelion - ED.mkv'), { query: 'neon genesis evangelion', year: undefined, isEpisode: true });
assert.deepEqual(p('[Fussoir] Neon Genesis Evangelion - OP [1080P].mkv'), { query: 'neon genesis evangelion', year: undefined, isEpisode: true });
assert.deepEqual(p('Neon Genesis Evangelion - ED (Creditless) [BD].mkv'), { query: 'neon genesis evangelion', year: undefined, isEpisode: true });
assert.deepEqual(p('Show - OP1.mkv'), { query: 'show', year: undefined, isEpisode: true });
assert.deepEqual(p('[Group] Show [NCOP1][1080p].mkv'), { query: 'show', year: undefined, isEpisode: true });
assert.deepEqual(p('[VCB-Studio] Ueno-san wa Bukiyou [IV02][Ma10p_1080p][x265_aac].mkv'), { query: 'ueno san wa bukiyou', year: undefined, isEpisode: true });
for (const bonus of [
  '[Fussoir] Neon Genesis Evangelion - OP [1080P].mkv',
  'Neon Genesis Evangelion - ED (Creditless) [BD].mkv',
  'Show - OP1.mkv',
  '[VCB-Studio] Ueno-san wa Bukiyou [IV02][Ma10p_1080p][x265_aac].mkv',
  '[Group] Show [PV][1080p].mkv',
  '[Group] Show [CM][1080p].mkv',
  '[Group] Show [Menu][1080p].mkv',
  '[Group] Show [Creditless][1080p].mkv',
  'Show 映像特典.mkv',
  'Show 特典映像.mkv',
  'Show 実写パート.mkv',
  'Show ノンテロップOP.mkv',
  'Show 予告.mkv',
  'Show 番宣.mkv'
]) {
  assert.equal(SPECIAL_EPISODE_TAG.test(bonus), true, `expected SPECIAL_EPISODE_TAG match: ${bonus}`);
}
assert.equal(SPECIAL_EPISODE_TAG.test('Ed Wood (1994).mkv'), false);
assert.equal(SPECIAL_EPISODE_TAG.test('The Menu (2022).mkv'), false);
assert.deepEqual(p('Ed Wood (1994).mkv'), { query: 'ed wood', year: 1994, isEpisode: false });
assert.equal(p('Vol.01.mkv').query, '');
assert.equal(p('Vol 02.mkv').query, '');
assert.equal(p('Volume 03.mkv').query, '');
assert.deepEqual(p('和莎莫的500天 (2009).mkv'), { query: '和莎莫的500天', year: 2009, isEpisode: false });
assert.deepEqual(p('和莎莫的 500 天.mkv'), { query: '和莎莫的', year: undefined, isEpisode: false });
assert.equal(p('和莎莫的500天.500.Days.of.Summer.2009.1080p.mkv').isEpisode, false);
assert.equal(p('(500) Days of Summer (2009).mkv').isEpisode, false);
assert.equal(p('Inception.1080p.mkv').year, undefined);
assert.deepEqual(p('26END.mkv'), { query: '', year: undefined, isEpisode: true });
assert.deepEqual(p('12Fin.mkv'), { query: '', year: undefined, isEpisode: true });
assert.deepEqual(p('[philosophy-raws][Samurai Champloo][01][BDRIP][Hi10P FLAC][1920X1080].mkv'),
  { query: 'samurai champloo', year: undefined, isEpisode: true, hints: { year: undefined, country: undefined, variant: undefined, languageHint: undefined, isAnime: true } });

// pickResult
const r = (o) => ({ id: 1, poster_path: '/a.jpg', ...o });
assert.deepEqual(pickResult('the matrix', [r({ id: 603, title: 'The Matrix' })], 'movie'), { id: 603, kind: 'movie', posterPath: '/a.jpg' });
assert.equal(pickResult('x', [], 'movie'), undefined);
assert.equal(pickResult('the matrix', [r({ title: 'Totally Different Film' })], 'movie'), undefined);
assert.equal(pickResult('the matrix', [r({ title: 'The Matrix', poster_path: null })], 'movie'), undefined);
assert.equal(pickResult('frieren', [r({ name: '葬送的芙莉莲', original_name: 'Frieren' })], 'tv')?.kind, 'tv'); // original title matches
assert.equal(pickResult('the matrix', [r({ id: 7, title: 'Nothing' }), r({ id: 8, title: 'The Matrix' })], 'movie')?.id, 8); // best-scoring candidate, not only the first (R2)
assert.equal(pickResult('', [r({ title: 'A' })], 'movie'), undefined);
assert.equal(pickResult('进击的巨人', [r({ name: '进击的巨人' })], 'tv')?.id, 1);
assert.equal(pickResult('学生会', [r({ name: '妄想学生会' })], 'tv'), undefined);
assert.equal(pickResult('Seitokai ni mo Ana wa Aru!', [r({ name: '生徒会にも穴はある！' })], 'tv',
  ['Seitokai ni mo Ana wa Aru!'])?.id, 1);
assert.equal(pickResult('Seitokai ni mo Ana wa Aru!', [r({ name: '生徒会にも穴はある！' })], 'tv',
  ['Seitokai'])?.id, undefined);
assert.equal(pickResult('danmachi', [{
  id: 62745,
  name: '在地下城寻求邂逅是否搞错了什么',
  original_name: 'ダンジョンに出会いを求めるのは間違っているだろうか',
  poster_path: '/dm.jpg'
}], 'tv', ['DanMachi: Is It Wrong to Try to Pick Up Girls in a Dungeon?'])?.id, 62745);
assert.deepEqual(rankCandidates('danmachi', [{
  kind: 'tv',
  results: [{
    id: 62745,
    name: '在地下城寻求邂逅是否搞错了什么',
    original_name: 'ダンジョンに出会いを求めるのは間違っているだろうか',
    poster_path: '/dm.jpg',
    first_air_date: '2015-04-04'
  }]
}], {}), [{
  id: 62745,
  kind: 'tv',
  title: '在地下城寻求邂逅是否搞错了什么',
  year: 2015,
  posterPath: '/dm.jpg'
}]);
assert.ok(searchSequence({ query: 'gekijouban danmachi', year: undefined, isEpisode: false })
  .some((s) => s.query === 'danmachi'), 'searchSequence strips leading gekijouban prefix');
assert.ok(searchSequence({ query: '剧场版 在地下城', year: undefined, isEpisode: false })
  .some((s) => s.query === '在地下城'), 'searchSequence strips leading 剧场版 prefix');

// URLs
const u = new URL(searchUrl('movie', '进击 & 巨人', 2001, 'zh-CN', 'abc123'));
assert.equal(u.protocol, 'https:');
assert.equal(u.hostname, 'api.themoviedb.org');
assert.deepEqual([...u.searchParams.keys()].sort(), ['api_key', 'language', 'query', 'year']);
assert.equal(u.searchParams.get('query'), '进击 & 巨人');
const noYear = new URL(searchUrl('tv', 'a', undefined, 'en-US', undefined));
assert.deepEqual([...noYear.searchParams.keys()].sort(), ['language', 'query']);
assert.equal(noYear.pathname, '/3/search/tv');
assert.equal(imageUrl('/abc.jpg'), 'https://image.tmdb.org/t/p/w500/abc.jpg');
assert.equal(imageUrl('/abc.jpg', undefined, 'w342'), 'https://image.tmdb.org/t/p/w342/abc.jpg');
assert.equal(imageUrl('/abc.jpg', undefined, 'w1280'), 'https://image.tmdb.org/t/p/w1280/abc.jpg');
assert.equal(imageUrl('/a.jpg', 'https://img.example.com', 'w780'), 'https://img.example.com/t/p/w780/a.jpg');
assert.equal(imageUrl('/../x.jpg'), undefined);
assert.equal(imageUrl('//evil.com/a.jpg'), undefined);
assert.equal(imageUrl('abc.jpg'), undefined);
assert.equal(posterFileName('/abc.jpg'), 'abc.jpg');

// endpoints, normalization & failure classification
assert.equal(DEFAULT_TMDB_API_BASE, 'https://api.themoviedb.org');
assert.equal(FALLBACK_TMDB_API_BASE, 'https://api.tmdb.org');
assert.equal(DEFAULT_TMDB_IMAGE_BASE, 'https://image.tmdb.org');
assert.equal(normalizeHttpsBase('https://api.tmdb.org/'), 'https://api.tmdb.org');
assert.equal(normalizeHttpsBase('https://proxy.example.com:8443/sub?a=1'), 'https://proxy.example.com:8443');
assert.equal(normalizeHttpsBase('  HTTPS://API.TMDB.ORG/v3  '), 'https://api.tmdb.org');
assert.equal(normalizeHttpsBase('http://api.tmdb.org'), undefined);
assert.equal(normalizeHttpsBase('not a url'), undefined);
assert.equal(normalizeHttpsBase('   '), undefined);
assert.equal(normalizeHttpsBase('https://example.com:0'), undefined);
assert.equal(normalizeHttpsBase('https://example.com:65536'), undefined);
assert.equal(normalizeHttpsBase('https://user:pw@example.com'), undefined);
assert.equal(configurationUrl('https://api.tmdb.org', 'abc'), 'https://api.tmdb.org/3/configuration?api_key=abc');
assert.equal(configurationUrl('https://api.tmdb.org', undefined), 'https://api.tmdb.org/3/configuration');
assert.equal(configurationUrl('http://bad.example.com', undefined), 'https://api.themoviedb.org/3/configuration');
assert.ok(searchUrl('tv', 'frieren', undefined, 'zh-CN', undefined, 'https://api.tmdb.org').startsWith('https://api.tmdb.org/3/search/tv'));
assert.equal(classifyTmdbFailure(401), 'http');
assert.equal(classifyTmdbFailure(500, 2300028, 'Timeout'), 'http');
assert.equal(classifyTmdbFailure(0, 2300028, 'Timeout'), 'timeout');
assert.equal(classifyTmdbFailure(0, 2300006, 'Could not resolve host'), 'dns');
assert.equal(classifyTmdbFailure(0, 2300060, 'SSL certificate'), 'tls');
assert.equal(classifyTmdbFailure(0, 2300035), 'tls');
assert.equal(classifyTmdbFailure(0, undefined, 'Timeout was reached'), 'timeout');
assert.equal(classifyTmdbFailure(0, undefined, 'Could not resolve host'), 'dns');
assert.equal(classifyTmdbFailure(0, undefined, 'SSL handshake failed'), 'tls');
assert.equal(classifyTmdbFailure(0, 2300007), 'http');

// auth
assert.deepEqual(authOf('0123456789abcdef0123456789ABCDEF'), { apiKey: '0123456789abcdef0123456789ABCDEF' });
assert.deepEqual(authOf(' eyJhbGciOi.payload.sig '), { bearer: 'eyJhbGciOi.payload.sig' });
assert.equal(authOf(''), undefined);
assert.equal(authOf('has space inside'), undefined);

// store model
assert.equal(matchKey('local', 'root', 'a/b'), matchKey('local', 'root', 'a/b'));
assert.notEqual(matchKey('local', 'root', 'a/b'), matchKey('server', 'root', 'a/b'));
assert.match(matchKey('local', 'root', 'a/b'), /^[0-9a-f]{16}$/);
const m = new Map([['k1', { id: 1, kind: 'tv', posterPath: '/a.jpg' }], ['k2', 'none']]);
assert.deepEqual([...decodeMatches(encodeMatches(m))], [...m]);
assert.equal(decodeMatches('garbage').size, 0);
assert.equal(decodeMatches(JSON.stringify([['k', { id: 'x', kind: 'tv', posterPath: '/a.jpg' }], ['k', { id: 1, kind: 'bad', posterPath: '/a.jpg' }], ['z', { id: 1, kind: 'tv', posterPath: '/../a' }]])).size, 0);
const big = new Map(); for (let i = 0; i < MATCH_LIMIT + 5; i++) big.set(`k${i}`, 'none');
const back = decodeMatches(encodeMatches(big));
assert.equal(back.size, MATCH_LIMIT);
assert.ok(back.has(`k${MATCH_LIMIT + 4}`) && !back.has('k0')); // newest kept
assert.ok(!encodeMatches(m).includes('/folder')); // only hash, id, kind, poster path

// limiter: never more than 4 in flight
{
  const lim = new AsyncLimiter(4); let cur = 0, peak = 0;
  await Promise.all(Array.from({ length: 12 }, () => lim.run(async () => { cur++; peak = Math.max(peak, cur); await new Promise((r) => setTimeout(r, 5)); cur--; })));
  assert.equal(peak, 4);
  await assert.rejects(lim.run(async () => { throw new Error('x'); }));
  assert.equal(await lim.run(async () => 7), 7); // a failure releases the slot
}

// source privacy contract
const dir = 'entry/src/main/ets/';
const model = readFileSync(dir + 'media/TmdbModel.ts', 'utf8');
const client = readFileSync(dir + 'media/TmdbClient.ets', 'utf8');
const bangumi = readFileSync(dir + 'media/BangumiClient.ets', 'utf8');
const store = readFileSync(dir + 'data/PosterMatchStore.ets', 'utf8');
const all = model + client + bangumi + store;
const hosts = new Set([...all.matchAll(/https?:\/\/([a-z0-9.-]+)/gi)].map((x) => x[1]));
assert.deepEqual([...hosts].sort(), ['api.bgm.tv', 'api.themoviedb.org', 'api.tmdb.org', 'image.tmdb.org']);
assert.ok(!/http:\/\//i.test(all), 'HTTPS only');
assert.ok(!/console\.|hilog|logger/i.test(all), 'no raw logging');
for (const src of [client, bangumi, store]) {
  for (const call of src.matchAll(/recordDiagnostic\(([\s\S]*?)\);/g)) {
    const body = call[1].replace(/platformCode:\s*status/g, '').replace(/reasonCode:\s*errorCategory/g, '');
    assert.ok(!/query|apiKey|key|posterPath|path|url|apiBase|imageBase|name|title|host|bearer/i.test(body),
      'diagnostic carries only status/reason: ' + call[1]);
  }
}
const bangumiModel = readFileSync(new URL('../entry/src/main/ets/media/BangumiModel.ts', import.meta.url), 'utf8');
assert.ok(bangumi.includes('https://api.bgm.tv/v0/search/subjects?limit=5'), 'BangumiClient uses https://api.bgm.tv with limit=5');
assert.match(bangumi, /sort:\s*'rank'/, 'BangumiClient requests sort: rank');
assert.match(bangumiModel, /pickBangumiHint/, 'BangumiModel selects best non-spinoff subject');
assert.match(bangumiModel, /isSpinoff/, 'BangumiModel filters spinoff markers');
assert.match(bangumiModel, /rating\?\.rank/, 'BangumiModel considers rating.rank when picking subject');
assert.ok(!/\bany\b/.test(bangumi) && !/\bany\b/.test(bangumiModel), 'BangumiClient/Model must keep ArkTS strict typing without any');
assert.match(client, /searchBangumiBridge\(/, 'TmdbClient integrates searchBangumiBridge');
assert.match(client, /this\.language !== FALLBACK_LANGUAGE && \/\[a-z\]\{3,\}\/i\.test\(parsed\.query\)/,
  'TmdbClient runs FALLBACK_LANGUAGE search fallback for Latin queries');
assert.match(client, /steps\.slice\(0,\s*2\)/, 'TmdbClient caps FALLBACK_LANGUAGE search fallback to top 2 steps');
assert.match(client, /searchUrl\(step\.kind,\s*step\.query,\s*step\.year,\s*FALLBACK_LANGUAGE,\s*auth\.apiKey,\s*this\.apiBase\)/,
  'TmdbClient searches with FALLBACK_LANGUAGE on fallback pass');
assert.ok(
  client.indexOf('steps.slice(0, 2)') < client.indexOf('searchBangumiBridge(parsed.query'),
  'TmdbClient runs en-US fallback before Bangumi bridge fallback'
);
assert.ok(/CredentialVault/.test(client) === false, 'client takes the key as a parameter, never persists it');
assert.ok(!/Authorization.*(console|record)/s.test(client));
assert.ok(/'Authorization'/.test(client) && /Bearer/.test(client));
const parse = model.slice(model.indexOf('export function searchUrl'), model.indexOf('export function imageUrl'));
assert.ok(!/path|folder|uri|host/i.test(parse.replace(/encodeURIComponent|api\.themoviedb/gi, '')), 'search URL built from query/year/language/key only');
assert.ok(/posters/.test(client) && /cacheDir/.test(client));

// Task A2 TmdbClient source contracts: endpoints, testConnection, image sizing, matchWithStatus, classified diagnostics
assert.match(client, /export interface TmdbEndpoints\s*\{[\s\S]*readonly apiBase:\s*string;[\s\S]*readonly imageBase:\s*string;[\s\S]*\}/);
assert.match(client, /export interface TmdbMatchOutcome\s*\{[\s\S]*readonly match:\s*PosterMatch \| undefined;[\s\S]*readonly networkFailed:\s*boolean;[\s\S]*\}/);
assert.match(client, /constructor\(cacheDir:\s*string,\s*apiKey:\s*string,\s*language:\s*string,\s*endpoints\?:\s*TmdbEndpoints\)/);
assert.match(client, /normalizeHttpsBase\(endpoints\.apiBase\)\s*\?\?\s*DEFAULT_TMDB_API_BASE/);
assert.match(client, /normalizeHttpsBase\(endpoints\.imageBase\)\s*\?\?\s*DEFAULT_TMDB_IMAGE_BASE/);
assert.match(client, /searchUrl\(step\.kind,\s*step\.query,\s*step\.year,\s*this\.language,\s*auth\.apiKey,\s*this\.apiBase\)/); // R2: steps come from searchSequence
assert.match(client, /imageUrl\(imagePath,\s*this\.imageBase,\s*size\)/);
assert.match(client, /async testConnection\(\):\s*Promise<TmdbTestResult>/);
assert.match(client, /configurationUrl\(this\.apiBase,\s*auth\.apiKey\)/);
assert.ok(client.includes("return 'ok'") && client.includes("return 'invalid-key'") && client.includes("return 'unreachable'"));
assert.match(client, /401[\s\S]*403/);
assert.match(client, /image\(imagePath:\s*string,\s*size:\s*TmdbImageSize\s*=\s*'w500'\):\s*Promise<string \| undefined>/);
assert.match(client, /size === 'w342' \? .* : `\$\{size\}_/);
assert.match(client, /poster\(posterPath:\s*string\):\s*Promise<string \| undefined>\s*\{\s*return this\.image\(posterPath,\s*'w500'\);/);
assert.match(client, /FALLBACK_LANGUAGE:\s*string\s*=\s*'en-US'/);
assert.match(client, /searchSequence\(parsed\)/); // R2: one language, at most 4 search requests
assert.ok(!/searchByLanguage/.test(client)); // R2: no second-language search pass
assert.match(client, /matchWithStatus\(parsed:\s*ParsedTitle\):\s*Promise<TmdbMatchOutcome>/);
assert.match(client, /networkFailed:\s*true/);
assert.match(client, /networkFailed:\s*false/);
assert.match(client, /classifyTmdbFailure\(/);
assert.match(client, /reasonCode:\s*errorCategory/);
assert.match(client, /if\s*\(\s*await fs\.access\(target\)\s*\)\s*return target;/, 'TmdbClient must check boolean return of await fs.access(target)');
assert.ok(!/^\s*fs\.accessSync\(target\);/m.test(client), 'TmdbClient must never use bare fs.accessSync(target);');
assert.match(client, /bytes\.byteLength\s*<=\s*0/, 'TmdbClient must reject empty image payloads');
assert.match(client, /await fs\.unlink\(part\)/, 'TmdbClient must clean up partial file on write/rename error');
assert.ok(!/\bany\b/.test(client), 'TmdbClient must keep ArkTS strict typing without any');
const diagModel = readFileSync(dir + 'diagnostics/DiagnosticLogModel.ts', 'utf8');
for (const cat of ['timeout', 'dns', 'tls', 'http']) {
  assert.ok(diagModel.includes(`'${cat}'`), `DiagnosticReason must allow '${cat}'`);
}
console.log('verify-tmdb-core OK');
