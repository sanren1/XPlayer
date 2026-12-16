import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  LIBRARY_DB_NAME,
  LIBRARY_SCHEMA_VERSION,
  SERVER_DIR_FRESH_TTL_MS,
  MEDIA_SERVER_LIST_FRESH_TTL_MS,
  LIBRARY_DDL_STATEMENTS,
  dirScopeHash,
  mediaServerListCacheKey,
  normalizeDirPath,
  parentDirPath,
  relativeDirDepth,
  folderViewFingerprint,
  childViewsFingerprint,
  encodeFolderViewEntries,
  decodeFolderViewEntries,
  hasRecognizedPosterGroups,
  isDegradedLayoutOverwrite,
  isFreshTimestamp,
  LruMap
} from '../entry/src/main/ets/data/MediaLibraryIndexModel.ts';

// 1. Constants & DDL schema
assert.equal(LIBRARY_DB_NAME, 'xplayer_library.db');
assert.equal(LIBRARY_SCHEMA_VERSION, 1);
assert.equal(SERVER_DIR_FRESH_TTL_MS, 600000);
assert.equal(MEDIA_SERVER_LIST_FRESH_TTL_MS, 300000);

const ddlJoined = LIBRARY_DDL_STATEMENTS.join('\n');
for (const table of ['schema_meta', 'library_roots', 'dir_entries', 'poster_layouts', 'media_server_lists']) {
  assert.match(ddlJoined, new RegExp(`CREATE TABLE IF NOT EXISTS ${table}\\b`), `DDL missing table ${table}`);
}
for (const idx of ['idx_dir_parent', 'idx_dir_root_path', 'idx_dir_root', 'idx_layout_root', 'idx_ms_server']) {
  assert.match(ddlJoined, new RegExp(`CREATE INDEX IF NOT EXISTS ${idx}\\b`), `DDL missing index ${idx}`);
}
assert.doesNotMatch(ddlJoined, /\b(password|api_key|apikey|token|secret)\b/i, 'DDL must never store secrets');

// 2. Path normalization, parentDirPath, and scope hashing
assert.equal(normalizeDirPath('server', ''), '/');
assert.equal(normalizeDirPath('server', '/'), '/');
assert.equal(normalizeDirPath('server', '///'), '/');
assert.equal(normalizeDirPath('server', '/Movies/'), '/Movies');
assert.equal(normalizeDirPath('server', 'Movies//Show/'), '/Movies/Show');
assert.equal(normalizeDirPath('local', ''), '');
assert.equal(normalizeDirPath('local', '/'), '');
assert.equal(normalizeDirPath('local', '/Show/Season 1/'), 'Show/Season 1');
assert.equal(normalizeDirPath('media-server', '/lib-1/'), 'lib-1');

assert.equal(parentDirPath('server', '/'), '');
assert.equal(parentDirPath('server', '/Movies'), '/');
assert.equal(parentDirPath('server', '/Movies/Show/'), '/Movies');
assert.equal(parentDirPath('local', ''), '');
assert.equal(parentDirPath('local', 'Show'), '');
assert.equal(parentDirPath('local', 'Show/Season 1'), 'Show');

const h1 = dirScopeHash('server', 'srv-1', '/Movies/');
const h2 = dirScopeHash('server', 'srv-1', '/Movies');
const h3 = dirScopeHash('server', 'srv-2', '/Movies');
assert.equal(h1, h2);
assert.notEqual(h1, h3);
assert.match(h1, /^[0-9a-f]{16}$/);

const ms1 = mediaServerListCacheKey('ms-1', 'items', 'lib-a', 'name-asc', '');
const ms2 = mediaServerListCacheKey('ms-1', 'items', 'lib-a', 'name-asc', '');
const ms3 = mediaServerListCacheKey('ms-1', 'items', 'lib-a', 'date-desc', '');
assert.equal(ms1, ms2);
assert.notEqual(ms1, ms3);
assert.match(ms1, /^[0-9a-f]{16}$/);

// 3. Depth-3 descendant filter & sibling prefix boundary (/Movie vs /Movies)
assert.equal(relativeDirDepth('/Movies', '/Movies/Show/Season 1'), 2);
assert.equal(relativeDirDepth('/', '/Show/Season 1/Sub'), 3);
assert.equal(relativeDirDepth('/Movie', '/Movies/A'), -1);
assert.equal(relativeDirDepth('/Movies', '/Movies'), -1);
assert.equal(relativeDirDepth('/', '/'), -1);
assert.equal(relativeDirDepth('', ''), -1);
assert.equal(relativeDirDepth('', 'Show/Season 1'), 2);
assert.equal(relativeDirDepth('Show', 'Show/Season 1/Disc 1'), 2);
assert.equal(relativeDirDepth('Show', 'Shows/Season 1'), -1);
assert.equal(relativeDirDepth('/Movies/Show', '/Movies'), -1);

// 4. FolderView codec round-trip (preserving subtitlePaths) & corrupt JSON handling
const sampleView = {
  exists: true,
  folders: [
    { name: 'Season 1', path: '/Show/Season 1', videoCount: 12, folderCount: 0 },
    { name: 'Specials', path: '/Show/Specials', videoCount: -1 }
  ],
  videos: [
    {
      name: 'ep01.mkv',
      relativePath: '/Show/ep01.mkv',
      size: 123456789,
      subtitlePaths: ['ep01.ass', 'ep01.zh.srt']
    },
    {
      name: 'ep02.mkv',
      relativePath: '/Show/ep02.mkv'
    }
  ]
};
const encoded = encodeFolderViewEntries(sampleView);
const decoded = decodeFolderViewEntries(encoded.foldersJson, encoded.videosJson);
assert.ok(decoded !== undefined);
assert.equal(decoded.exists, true);
assert.deepEqual(decoded.folders, sampleView.folders);
assert.deepEqual(decoded.videos, sampleView.videos);
assert.deepEqual(decoded.videos[0].subtitlePaths, ['ep01.ass', 'ep01.zh.srt']);

// Corrupt or malformed JSON returns undefined without throwing
assert.equal(decodeFolderViewEntries('{not-json', '[]'), undefined);
assert.equal(decodeFolderViewEntries('[]', '{not-json'), undefined);
assert.equal(decodeFolderViewEntries('{}', '[]'), undefined);
assert.equal(decodeFolderViewEntries('[]', '{}'), undefined);
assert.equal(decodeFolderViewEntries('[{"name":123}]', '[]'), undefined);
assert.equal(decodeFolderViewEntries('[]', '[{"name":"a","relativePath":"/a","subtitlePaths":[123]}]'), undefined);

// 5. Structural fingerprinting (order-independent & sensitive to changes)
const reorderedView = {
  exists: true,
  folders: [sampleView.folders[1], sampleView.folders[0]],
  videos: [
    sampleView.videos[1],
    {
      name: 'ep01.mkv',
      relativePath: '/Show/ep01.mkv',
      size: 123456789,
      subtitlePaths: ['ep01.zh.srt', 'ep01.ass']
    }
  ]
};
const fpBase = folderViewFingerprint(sampleView);
assert.equal(fpBase, folderViewFingerprint(reorderedView), 'fingerprint must be order-independent');

// Sensitive to subtitlePaths change
const fpSubChanged = folderViewFingerprint({
  ...sampleView,
  videos: [
    { ...sampleView.videos[0], subtitlePaths: ['ep01.ass'] },
    sampleView.videos[1]
  ]
});
assert.notEqual(fpBase, fpSubChanged, 'fingerprint must change when subtitlePaths changes');

// Sensitive to video rename / addition / removal / size change
const fpRenamed = folderViewFingerprint({
  ...sampleView,
  videos: [
    { ...sampleView.videos[0], name: 'ep01_v2.mkv' },
    sampleView.videos[1]
  ]
});
assert.notEqual(fpBase, fpRenamed);

const fpRemoved = folderViewFingerprint({
  ...sampleView,
  videos: [sampleView.videos[0]]
});
assert.notEqual(fpBase, fpRemoved);

const fpSizeChanged = folderViewFingerprint({
  ...sampleView,
  videos: [
    { ...sampleView.videos[0], size: 999 },
    sampleView.videos[1]
  ]
});
assert.notEqual(fpBase, fpSizeChanged);

// childViewsFingerprint is order-independent across Map insertion order
const childA = { exists: true, folders: [], videos: [{ name: 'a.mkv', relativePath: '/A/a.mkv' }] };
const childB = { exists: true, folders: [], videos: [{ name: 'b.mkv', relativePath: '/B/b.mkv' }] };
const map1 = new Map([['/A', childA], ['/B', childB]]);
const map2 = new Map([['/B', childB], ['/A', childA]]);
const map3 = new Map([['/A', childA]]);
assert.equal(childViewsFingerprint(map1), childViewsFingerprint(map2));
assert.notEqual(childViewsFingerprint(map1), childViewsFingerprint(map3));

// 6. Recognized poster groups & degraded-layout overwrite guard
const dummyParsed = { query: 'test', isEpisode: false };
const tvGroup = { id: '1', matchKey: '1', kind: 'tv', title: 'Show', parsed: dummyParsed, seasons: [] };
const movieGroup = { id: '2', matchKey: '2', kind: 'movie', title: 'Movie', parsed: dummyParsed, seasons: [] };
const folderGroup = { id: '3', matchKey: '3', kind: 'unrecognized-folder', title: 'Dir', parsed: dummyParsed, seasons: [] };
const videoGroup = { id: '4', matchKey: '4', kind: 'unrecognized-video', title: 'Clip', parsed: dummyParsed, seasons: [] };

assert.equal(hasRecognizedPosterGroups([]), false);
assert.equal(hasRecognizedPosterGroups([folderGroup, videoGroup]), false);
assert.equal(hasRecognizedPosterGroups([folderGroup, tvGroup]), true);
assert.equal(hasRecognizedPosterGroups([movieGroup]), true);

assert.equal(isDegradedLayoutOverwrite(true, false, false), true);
assert.equal(isDegradedLayoutOverwrite(true, false, true), false);
assert.equal(isDegradedLayoutOverwrite(false, false, false), false);
assert.equal(isDegradedLayoutOverwrite(true, true, false), false);

// 7. TTL freshness check
assert.equal(isFreshTimestamp(1000, 500, 1000), true);
assert.equal(isFreshTimestamp(1000, 500, 1499), true);
assert.equal(isFreshTimestamp(1000, 500, 1500), false);
assert.equal(isFreshTimestamp(1000, 500, 999), false);
assert.equal(isFreshTimestamp(0, 500, 100), false);
assert.equal(isFreshTimestamp(1000, 0, 1000), false);

// 8. LruMap eviction & recency refresh
const lru = new LruMap(3);
lru.set('a', 1);
lru.set('b', 2);
lru.set('c', 3);
assert.equal(lru.size, 3);
// Refresh 'a' so 'b' becomes least-recently-used
assert.equal(lru.get('a'), 1);
lru.set('d', 4);
assert.equal(lru.size, 3);
assert.equal(lru.has('b'), false);
assert.equal(lru.has('a'), true);
assert.equal(lru.has('c'), true);
assert.equal(lru.has('d'), true);

// deleteWhere removes matching entries and returns count
const removed = lru.deleteWhere((val, key) => val >= 3 || key === 'missing');
assert.equal(removed, 2);
assert.equal(lru.size, 1);
assert.equal(lru.get('a'), 1);

assert.equal(lru.delete('a'), true);
assert.equal(lru.delete('a'), false);
lru.set('x', 10);
lru.clear();
assert.equal(lru.size, 0);

// ---- Task 2: MediaLibraryIndex.ets, PosterLayoutCache facade, TmdbKey, PosterCache & SettingsContent ----
const readEts = (rel) => readFileSync(new URL('../entry/src/main/ets/' + rel, import.meta.url), 'utf8');

const indexSrc = readEts('data/MediaLibraryIndex.ets');
assert.match(indexSrc, /import\s+\{\s*relationalStore\s*\}\s+from\s+'@kit\.ArkData'/);
assert.match(indexSrc, /relationalStore\.getRdbStore\(/);
assert.match(indexSrc, /relationalStore\.SecurityLevel\.S1/);
assert.match(indexSrc, /LIBRARY_DB_NAME/);
assert.match(indexSrc, /LIBRARY_DDL_STATEMENTS/);
assert.match(indexSrc, /export interface MediaServerViewState\b/);
assert.match(indexSrc, /export interface DescendantDirsResult\b/);
assert.match(indexSrc, /export class MediaLibraryIndex\b/);
assert.match(indexSrc, /static shared\(\):\s*MediaLibraryIndex/);
assert.match(indexSrc, /beginTransaction\(\)/);
assert.match(indexSrc, /commit\(\)/);
assert.match(indexSrc, /rollBack\(\)/);
assert.match(indexSrc, /finally\s*\{[\s\S]*?\.close\(\)/);
assert.match(indexSrc, /isDegradedLayoutOverwrite\(/);
assert.match(indexSrc, /hasRecognizedPosterGroups\(/);
assert.match(indexSrc, /relativeDirDepth\(/);
assert.match(indexSrc, /PosterCache\.of\(/);
assert.match(indexSrc, /getCachedFileSet\(\)/);
assert.match(indexSrc, /poster-layouts/);
assert.match(indexSrc, /\/scan/);
assert.doesNotMatch(indexSrc, /\b(password|api_key|apiKey|accessToken|authToken|secret)\b/i, 'MediaLibraryIndex must never store secrets');
assert.doesNotMatch(indexSrc, /(?:accessSync|mkdirSync|renameSync|unlinkSync|readTextSync|writeSync|openSync|statSync|listFileSync)\(/, 'MediaLibraryIndex must not use sync fs calls');

for (const methodName of [
  'init(',
  'peekPosterLayout(',
  'peekResolvedRootPath(',
  'peekDirectory(',
  'peekDescendantDirectories(',
  'peekMediaServerList(',
  'getMediaServerViewState(',
  'saveMediaServerViewState(',
  'clearMediaServerViewState(',
  'loadPosterLayout(',
  'savePosterLayout(',
  'loadResolvedRootPath(',
  'saveResolvedRootPath(',
  'loadDirectory(',
  'saveDirectory(',
  'loadDescendantDirectories(',
  'saveDescendantDirectories(',
  'loadMediaServerList(',
  'saveMediaServerList(',
  'clearRoot(',
  'clearPosterLayouts('
]) {
  assert.ok(indexSrc.includes(methodName), `MediaLibraryIndex.ets missing ${methodName}`);
}

const layoutCacheSrc = readEts('data/PosterLayoutCache.ets');
assert.match(layoutCacheSrc, /export type\s*\{\s*PosterLayoutSnapshot\s*\}/);
assert.match(layoutCacheSrc, /static of\(cacheDir:\s*string\):\s*PosterLayoutCache/);
assert.match(layoutCacheSrc, /peek\(kind:\s*'local'\s*\|\s*'server',\s*rootId:\s*string,\s*path:\s*string\):\s*PosterLayoutSnapshot\s*\|\s*undefined/);
assert.match(layoutCacheSrc, /MediaLibraryIndex\.shared\(\)\.peekPosterLayout\(/);
assert.match(layoutCacheSrc, /MediaLibraryIndex\.shared\(\)\.loadPosterLayout\(/);
assert.match(layoutCacheSrc, /MediaLibraryIndex\.shared\(\)\.savePosterLayout\(/);
assert.match(layoutCacheSrc, /MediaLibraryIndex\.shared\(\)\.clearRoot\(/);
assert.match(layoutCacheSrc, /MediaLibraryIndex\.shared\(\)\.clearPosterLayouts\(/);

const tmdbKeySrc = readEts('data/TmdbKey.ets');
assert.match(tmdbKeySrc, /export function peekTmdbKey\(\):\s*string\s*\|\s*undefined/);
assert.match(tmdbKeySrc, /export function isTmdbKeyLoaded\(\):\s*boolean/);

const posterCacheSrc = readEts('data/PosterCache.ets');
assert.match(posterCacheSrc, /async getCachedFileSet\(\):\s*Promise<Set<string>>/);
assert.match(posterCacheSrc, /async hasCachedFile\(fileName:\s*string\):\s*Promise<boolean>/);
assert.doesNotMatch(posterCacheSrc, /(?:accessSync|mkdirSync|renameSync|unlinkSync|readTextSync|writeSync|openSync|statSync|listFileSync)\(/);

const settingsSrc = readEts('components/settings/SettingsContent.ets');
const clearPostersSlice = settingsSrc.slice(
  settingsSrc.indexOf('private async clearPosters'),
  settingsSrc.indexOf('private confirmClearPosterMatches')
);
assert.match(clearPostersSlice, /MediaLibraryIndex\.shared\(\)\.clearPosterLayouts\(\)/);

console.log('MediaLibraryIndexModel & Task 2 checks passed.');
