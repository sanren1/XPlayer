import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const { buildFolderView, buildChildFolderViews } =
  await import('../entry/src/main/ets/media/FolderBrowseModel.ts');
const { aggregatePosterWall } =
  await import('../entry/src/main/ets/media/PosterAggregateModel.ts');

const rd = (p) => readFileSync(new URL('../entry/src/main/ets/' + p, import.meta.url), 'utf8');

// 1. buildChildFolderViews: empty folders -> empty Map
assert.equal(typeof buildChildFolderViews, 'function', 'buildChildFolderViews must be exported');
assert.equal(buildChildFolderViews(['/a.mp4'], []).size, 0);
assert.equal(buildChildFolderViews([], []).size, 0);

// 2. buildChildFolderViews: expands descendant folders through depth 3
const paths = [
  '/movie.mp4',
  '/ShowA/S01E01.mkv',
  '/ShowA/S01E02.mkv',
  '/ShowA/Season 2/S02E01.mkv',
  '/ShowB/Season 1/E01.mkv',
  '/ShowB/Season 1/Extra/deep.mkv',
  '/ShowB/Extras/behind.mkv'
];
const root = buildFolderView(paths, '');
const children = buildChildFolderViews(paths, root.folders);
assert.equal(children.size, 6);

const showA = children.get('/ShowA');
assert.ok(showA !== undefined && showA.exists);
assert.deepEqual(showA.videos.map((v) => v.name), ['S01E01.mkv', 'S01E02.mkv']);
assert.deepEqual(showA.folders.map((f) => f.name), ['Season 2']);
assert.equal(showA.folders[0].path, '/ShowA/Season 2');
assert.equal(showA.folders[0].videoCount, 1);
assert.ok(children.has('/ShowA/Season 2'), 'season subfolder under ShowA must be populated');

const showB = children.get('/ShowB');
assert.ok(showB !== undefined && showB.exists);
assert.deepEqual(showB.videos, []);
assert.deepEqual(showB.folders.map((f) => f.name), ['Extras', 'Season 1']);
const showBSeason1 = showB.folders.find((f) => f.name === 'Season 1');
assert.ok(showBSeason1 !== undefined);
assert.equal(showBSeason1.path, '/ShowB/Season 1');
assert.equal(showBSeason1.videoCount, 1);
assert.equal(showBSeason1.folderCount, 1);
assert.ok(children.has('/ShowB/Season 1'), 'season subfolder under ShowB must be populated');
assert.ok(children.has('/ShowB/Extras'), 'non-season grandchildren must be populated');
assert.ok(children.has('/ShowB/Season 1/Extra'), 'depth-3 grandchildren must be populated');
assert.deepEqual(children.get('/ShowB/Season 1/Extra')?.videos.map((v) => v.name), ['deep.mkv']);

// 2b. End-to-end multi-level (4-level) Show aggregation via buildChildFolderViews + aggregatePosterWall
{
  const deepPaths = [
    '/Root/Anime/Show/Season 1/E01.mkv',
    '/Root/Anime/Show/Season 1/E02.mkv',
    '/Root/Anime/Show/Season 2/E01.mkv'
  ];
  const deepRoot = buildFolderView(deepPaths, '');
  const deepChildren = buildChildFolderViews(deepPaths, deepRoot.folders);
  assert.ok(deepChildren.has('/Root'), 'must populate level 1 /Root');
  assert.ok(deepChildren.has('/Root/Anime'), 'must populate level 2 /Root/Anime');
  assert.ok(deepChildren.has('/Root/Anime/Show'), 'must populate level 3 /Root/Anime/Show');
  assert.ok(!deepChildren.has('/Root/Anime/Show/Season 1'), 'level 4 is outside scan budget');
  assert.ok(!deepChildren.has('/Root/Anime/Show/Season 2'), 'level 4 is outside scan budget');
  const deepGroups = aggregatePosterWall('local', 'root1', '', deepRoot, deepChildren);
  assert.deepEqual(deepGroups.map((g) => [g.kind, g.title, g.seasons.length]),
    [['unrecognized-folder', 'Root', 0]]);

}

// 2c. Two-level Show/Season 1 + Show/Season 2 aggregation via buildChildFolderViews + aggregatePosterWall
{
  const tvPaths = [
    '/Breaking Bad/Season 1/E01.mkv',
    '/Breaking Bad/Season 1/E02.mkv',
    '/Breaking Bad/Season 2/E01.mkv'
  ];
  const tvRoot = buildFolderView(tvPaths, '');
  const tvChildren = buildChildFolderViews(tvPaths, tvRoot.folders);
  assert.ok(tvChildren.has('/Breaking Bad/Season 1'), 'must populate Season 1');
  assert.ok(tvChildren.has('/Breaking Bad/Season 2'), 'must populate Season 2');
  const groups = aggregatePosterWall('local', 'root1', '', tvRoot, tvChildren);
  assert.equal(groups.length, 1, 'two-level Show/Season 1 + Season 2 must aggregate into 1 TV poster');
  assert.equal(groups[0].kind, 'tv');
  assert.equal(groups[0].seasons.length, 2, 'must aggregate both seasons');
  assert.deepEqual(groups[0].seasons.map((s) => s.season), [1, 2]);
  assert.equal(groups[0].seasons[0].episodes.length, 2);
  assert.equal(groups[0].seasons[1].episodes.length, 1);
}

// 3. buildChildFolderViews: prefix boundary safety (/S1 vs /S10)
const boundaryPaths = ['/S1/e1.mkv', '/S10/e10.mkv', '/S10/sub/e11.mkv'];
const boundaryRoot = buildFolderView(boundaryPaths, '');
const boundaryChildren = buildChildFolderViews(boundaryPaths, boundaryRoot.folders);
assert.deepEqual(boundaryChildren.get('/S1')?.videos.map((v) => v.name), ['e1.mkv']);
assert.deepEqual(boundaryChildren.get('/S1')?.folders, []);
assert.deepEqual(boundaryChildren.get('/S10')?.videos.map((v) => v.name), ['e10.mkv']);
assert.deepEqual(boundaryChildren.get('/S10')?.folders.map((f) => f.name), ['sub']);
assert.deepEqual(boundaryChildren.get('/S10/sub')?.videos.map((v) => v.name), ['e11.mkv']);

// 4. buildChildFolderViews: non-root directory context
const subView = buildFolderView(paths, '/ShowB');
const subChildren = buildChildFolderViews(paths, subView.folders);
assert.equal(subChildren.size, 3);
assert.deepEqual(subChildren.get('/ShowB/Season 1')?.videos.map((v) => v.name), ['E01.mkv']);
assert.deepEqual(subChildren.get('/ShowB/Season 1')?.folders.map((f) => f.name), ['Extra']);
assert.deepEqual(subChildren.get('/ShowB/Season 1/Extra')?.videos.map((v) => v.name), ['deep.mkv']);
assert.deepEqual(subChildren.get('/ShowB/Extras')?.videos.map((v) => v.name), ['behind.mkv']);

// 5. ServerBrowser.ets: listChildrenOneLevel with AsyncLimiter(4), BFS up to MAX_POSTER_SCAN_DEPTH=3, visited set, cancellation checks, no logging
const browser = rd('media/ServerBrowser.ets');
assert.match(browser, /import \{[^}]*AsyncLimiter[^}]*\} from '\.\/TmdbModel';/);
assert.match(browser, /import \{[^}]*toServerAbsolute[^}]*\} from '\.\.\/data\/HomePageModel';/);
assert.match(rd('media/FolderBrowseModel.ts'), /const MAX_POSTER_SCAN_DEPTH:\s*number\s*=\s*3;/);
const methodStart = browser.indexOf('async listChildrenOneLevel(');
assert.ok(methodStart >= 0, 'ServerBrowser must define listChildrenOneLevel');
const methodBody = browser.slice(methodStart, browser.indexOf('\n  }', methodStart) + 4);
assert.match(methodBody, /prefix:\s*string,\s*folders:\s*ReadonlyArray<FolderEntry>,\s*isCurrent:\s*\(\)\s*=>\s*boolean/);
assert.match(methodBody, /Promise<Map<string,\s*FolderView>>/);
const scanLimiterMatch = browser.match(/posterScanLimiter:\s*AsyncLimiter\s*=\s*new\s+AsyncLimiter\((\d+)\)/);
assert.ok(scanLimiterMatch, 'ServerBrowser must define posterScanLimiter with AsyncLimiter');
assert.ok(Number(scanLimiterMatch[1]) >= 1 && Number(scanLimiterMatch[1]) <= 2, 'concurrency must be capped at <= 2');
assert.match(methodBody, /visited:\s*Set<string>\s*=\s*new Set<string>\(\)/, 'must guard against cycles with visited set');
assert.match(methodBody, /MAX_POSTER_SCAN_DEPTH/, 'must bound BFS depth by MAX_POSTER_SCAN_DEPTH');
assert.match(methodBody, /this\.list\(toServerAbsolute\(prefix,/);
assert.match(methodBody, /relativeServerView\(prefix,/);
const isCurrentChecks = methodBody.match(/isCurrent\(\)/g) ?? [];
assert.ok(isCurrentChecks.length >= 3, 'must check isCurrent() across BFS loop and before/after list()');
const recursiveCalls = methodBody.match(/listChildrenOneLevel\(/g) ?? [];
assert.equal(recursiveCalls.length, 1, 'listChildrenOneLevel must use iterative BFS instead of self-recursion');
assert.match(methodBody, /catch\s*\(/, 'single-folder failure must be caught and skipped');
assert.ok(!/console\.|hilog|recordDiagnostic|Logger/.test(methodBody), 'listChildrenOneLevel must not log');

// 6. FolderContent.ets: localChildViews, scannedChildViews, childScanToken, network ready gating & shownFolders filtering
const folder = rd('components/home/FolderContent.ets');
assert.match(folder, /@Prop\s+@Watch\('refreshPosterGroups'\)\s+localChildViews:\s*Map<string,\s*FolderView>\s*=\s*new Map<string,\s*FolderView>\(\);/);
assert.match(folder, /@State\s+private\s+scannedChildViews:\s*Map<string,\s*FolderView>\s*=\s*new Map<string,\s*FolderView>\(\);/);
assert.match(folder, /private\s+childScanToken:\s*number\s*=\s*0;/);
assert.match(folder, /private\s+activeChildViews\(\):\s*Map<string,\s*FolderView>\s*\{[\s\S]*?this\.isNetwork\s*\?\s*this\.scannedChildViews\s*:\s*this\.localChildViews/);
const shownFoldersStart = folder.indexOf('private shownFolders(');
assert.ok(shownFoldersStart >= 0, 'FolderContent must define shownFolders');
const shownFoldersBody = folder.slice(shownFoldersStart, folder.indexOf('\n  }', shownFoldersStart) + 4);
assert.match(shownFoldersBody, /folderHasVideos\(f\.path, this\.scannedChildViews\) !== false/);
assert.match(folder, /private folderVideoCount[\s\S]*?folderHasVideos\(folder\.path, this\.scannedChildViews\) === false \? 0 : folder\.videoCount/);
const refreshStart = folder.indexOf('private refreshChildViews(');
assert.ok(refreshStart >= 0, 'FolderContent must define refreshChildViews');
const refreshBody = folder.slice(refreshStart, folder.indexOf('\n  }', refreshStart) + 4);
assert.match(refreshBody, /\+\+this\.childScanToken/);
assert.match(refreshBody, /!this\.isNetwork \|\| this\.status !== 'ready'/);
assert.ok(!refreshBody.includes("layoutNow() !== 'poster'"), 'network subtree scan must run for all layouts when ready');
assert.match(refreshBody, /void this\.scanChildren\(scanKey, token, onBatch, seed, forced\);/);
const scanBody = folder.slice(folder.indexOf('private async scanChildren('), folder.indexOf('private dropPosterSession('));
assert.match(scanBody, /this\.browser\.listChildrenOneLevel\(/);
assert.match(scanBody, /token === this\.childScanToken/);
assert.match(scanBody, /if \(token !== this\.childScanToken\) return;/);
assert.match(refreshBody, /token === this\.childScanToken|token !== this\.childScanToken/);
assert.match(refreshBody, /if \(token !== this\.childScanToken\) return;/);
assert.match(folder, /aboutToDisappear\(\): void \{[\s\S]*?this\.childScanToken \+= 1;/);
assert.match(folder, /pathChanged\(\): void \{[\s\S]*?this\.refreshChildViews\(\);/);
assert.match(folder, /rootChanged\(\): void \{[\s\S]*?this\.refreshChildViews\(\);/);
assert.match(folder, /layoutChanged\(\): void \{[\s\S]*?this\.refreshChildViews\(\);/);
assert.match(folder, /statusChanged\(\): void \{[\s\S]*?this\.refreshChildViews\(\);/);

// 7. HomePage.ets: childViews computed via HomeEntries and passed to FolderContent, < 640 lines
const home = rd('pages/HomePage.ets');
const homeEntries = rd('components/home/HomeEntries.ets');
assert.ok(home.split('\n').length < 640, 'HomePage.ets must stay under 640 lines');
assert.ok(!/TmdbClient|PosterMatchStore/.test(home), 'HomePage.ets must not import TmdbClient or PosterMatchStore');
assert.match(home, /import \{[^}]*homeFolderEntries[^}]*\} from '\.\.\/components\/home\/HomeEntries';/);
assert.match(homeEntries, /import \{[^}]*buildChildFolderViews[^}]*\} from '\.\.\/\.\.\/media\/FolderBrowseModel';/);
assert.match(home, /@State\s+private\s+childViews:\s*Map<string,\s*FolderView>\s*=\s*new Map<string,\s*FolderView>\(\);/);
assert.match(home, /homeFolderEntries\(this\.rawView,\s*this\.location,\s*this\.localPaths,[\s\S]*?this\.childViews = entries\.childViews/);
assert.match(
  homeEntries,
  /(?:childViews:\s*(?:local|wantsPosterChildren)\s*\?\s*buildChildFolderViews\(paths,\s*raw\.folders\)|const\s+(\w+):\s*Map<string,\s*FolderView>\s*=\s*(?:local|wantsPosterChildren)\s*\?\s*buildChildFolderViews\(paths,\s*raw\.folders\)\s*:\s*new Map<string,\s*FolderView>\(\);[\s\S]*?childViews:\s*\1\b)/
);
assert.match(home, /FolderContent\(\{[\s\S]*?localChildViews:\s*this\.childViews/);

// 8. ServerBrowser.ets: software/game directory pruning & TTL directory cache
assert.match(browser, /const SOFTWARE_FILE_RE:\s*RegExp\s*=/, 'ServerBrowser must define SOFTWARE_FILE_RE');
assert.match(browser, /const SOFTWARE_DIR_RE:\s*RegExp\s*=/, 'ServerBrowser must define SOFTWARE_DIR_RE');
assert.match(browser, /videoCount === 0 && hasSoftwareMarker && self !== trimSlash\(this\.server\?\.path \?\? ''\)/,
  'software/game pruning must skip the server root and require videoCount === 0');
assert.match(browser, /const DIR_CACHE_TTL_MS:\s*number\s*=\s*5 \* 60 \* 1000;/, 'ServerBrowser must define 5min DIR_CACHE_TTL_MS');
assert.match(browser, /if \(view\.exists\) this\.cacheFor\(server\.id\)\.set\(trimSlash\(path\), \{ view, at: Date\.now\(\) \}\);/,
  'ServerBrowser.list must cache any existing listing regardless of maxEntries');
assert.match(browser, /private readonly dirCaches:\s*Map<string,\s*Map<string,\s*CachedFolderView>>\s*=\s*new Map<string,\s*Map<string,\s*CachedFolderView>>\(\);/);
assert.match(browser, /peekCached\(path:\s*string\):\s*FolderView \| undefined/, 'ServerBrowser must expose peekCached');
assert.match(browser, /async list\(path:\s*string,\s*maxEntries\?:\s*number,\s*forceRefresh:\s*boolean = false\):\s*Promise<FolderView>/);
const deleteBody = browser.slice(browser.indexOf('async deleteEntry('), browser.indexOf('async copyEntry('));
assert.match(deleteBody, /this\.invalidateServer\(server\.id\)/, 'deleteEntry must invalidate server dirCache');
const closeBody = browser.slice(browser.indexOf('async close('), browser.indexOf('private async connect('));
assert.doesNotMatch(closeBody, /this\.dirCaches\.clear\(\)/, 'close must retain per-server dirCaches');

// 9. HomePage.ets: instant cached server navigation via peekCached & forceRefresh on retry
const openBody = home.slice(home.indexOf('private async open('), home.indexOf('private async openLocal('));
assert.match(openBody, /rawLoc\.kind === 'server' && rawLoc\.path === ''/,
  'HomePage.open must normalize empty server path to /');
assert.match(openBody, /this\.browser\.ownsServer\(server\.id\)[\s\S]*?this\.browser\.peekCached\(toServerAbsolute\(server\.path,\s*loc\.path\)\)/,
  'HomePage.open must consult browser.peekCached for instant server navigation');
assert.ok(openBody.indexOf('this.browser.peekCached') < openBody.indexOf("this.status = 'loading'"),
  'cached server hit must apply synchronously before setting loading status');
assert.match(home, /onRetry:\s*\(\)\s*=>\s*\{\s*void this\.refreshCurrentLocation\(\)/,
  'onRetry must forceRefresh server listing');

assert.match(methodBody, /completed % 12 === 0\) onBatch\(/);
assert.match(refreshBody, /this\.childViewCache\.get\(scanKey\)/);
assert.match(scanBody, /this\.childViewCache\.set\(scanKey, result\)/);

console.log('verify-tmdb-scan OK');
