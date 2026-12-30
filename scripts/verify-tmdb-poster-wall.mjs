import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { posterLayoutAvailable, shownLayout, episodeLabel } from '../entry/src/main/ets/media/TmdbModel.ts';
import { decodePreferences, encodePreferences, DEFAULT_PREFERENCES } from '../entry/src/main/ets/data/PreferencesModel.ts';

const rd = (p) => readFileSync(new URL('../entry/src/main/ets/' + p, import.meta.url), 'utf8');

// layout visibility: enabled and a key, nothing else
assert.equal(posterLayoutAvailable(true, true), true);
assert.equal(posterLayoutAvailable(true, false), false);
assert.equal(posterLayoutAvailable(false, true), false);
assert.equal(posterLayoutAvailable(false, false), false);
assert.equal(shownLayout('poster', true), 'poster');
assert.equal(shownLayout('poster', false), 'compact'); // shown as compact, preference untouched
for (const l of ['compact', 'grid', 'list']) {
  assert.equal(shownLayout(l, true), l);
  assert.equal(shownLayout(l, false), l);
}

// episode badge
assert.equal(episodeLabel('Breaking.Bad.S02E05.720p.mkv'), '第 5 集');
assert.equal(episodeLabel('[LoliHouse] Frieren - 12 [WebRip 1080p].mkv'), '第 12 集');
assert.equal(episodeLabel('进击的巨人 第3集.mp4'), '第 3 集');
assert.equal(episodeLabel('The.Matrix.1999.1080p.mkv'), undefined);

// 'poster' is a valid stored layout and roundtrips
assert.equal(DEFAULT_PREFERENCES.homeLayout, 'compact');
const base = { schemaVersion: 2, defaultEngine: 'mpv', rememberPlaybackPosition: true };
const on = decodePreferences(JSON.stringify({ ...base, homeLayout: 'poster' }));
assert.equal(on.settings.homeLayout, 'poster');
assert.equal(decodePreferences(encodePreferences(on.settings)).settings.homeLayout, 'poster');
assert.equal(decodePreferences(JSON.stringify({ ...base, homeLayout: 'bogus' })).settings.homeLayout, 'compact');
assert.match(rd('data/PreferencesModel.ts'), /HomeLayout = 'list' \| 'compact' \| 'grid' \| 'poster'/);

// HomePage stays small and does not know about TMDB
const home = rd('pages/HomePage.ets');
assert.ok(home.split('\n').length < 640, 'HomePage must stay under 640 lines');
assert.ok(!/TmdbClient|PosterMatchStore/.test(home));

// placeholder reference is gone, modules are really used
const loader = rd('components/home/MediaInfoLoader.ets');
assert.ok(!loader.includes('POSTER_WALL_MODULES'));
assert.ok(!/TmdbClient|PosterMatchStore/.test(loader));

// feature off: nothing creates a TmdbClient except the poster session, and only after a tile asks for a poster
const folder = rd('components/home/FolderContent.ets');
const wall = rd('components/home/PosterWall.ets');
assert.ok(!folder.includes('new TmdbClient'));
assert.equal(wall.split('new TmdbClient(').length - 1, 1); // session start only; rematch reuses the client
assert.ok(!/TmdbClient/.test(home));
assert.match(folder, /posterLayoutAvailable\(/);
assert.match(folder, /loadTmdbKey\(\)/);
assert.match(folder, /shownLayout\(/);
assert.match(folder, /private requestGroupPoster[\s\S]{0,200}if \(this\.layoutNow\(\) !== 'poster'\) return;/); // gate before any session exists
assert.match(folder, /layoutItem\('poster', '海报墙'\)/);
assert.match(folder, /if \(this\.posterAvailable\(\)\) items\.push\(this\.layoutItem\('poster'/);
assert.match(folder, /this\.layoutNow\(\) === 'poster'/); // poster grid only for the effective layout
assert.ok(!/\.update\(\{ homeLayout: 'compact'/.test(home)); // fallback is display-only

// poster wall: hash keys only, no plaintext paths stored, no logging
for (const [name, src] of [['PosterWall', wall], ['RematchDialog', rd('components/home/RematchDialog.ets')]]) {
  assert.ok(!/console\.|hilog|recordDiagnostic|Logger/.test(src), `${name} must not log`);
}
assert.match(folder, /matchKey\(this\.isNetwork/); // the session only ever sees hashed keys
assert.ok(!/relativePath|\.path\b/.test(wall)); // and never a path
assert.match(wall, /store\.set\(key,/);
assert.ok(!/store\.set\([^k)]/.test(wall));
assert.ok(wall.includes("'folder_fill'") || wall.includes('sys.symbol.folder_fill'));
assert.match(rd('components/home/PosterWallView.ets'), /onVisibleAreaChange/);
assert.ok(!/borderWidth|\.border\(/.test(wall)); // cards carry no outline
assert.match(wall, /aspectRatio\(2 \/ 3\)/);
assert.match(wall, /sourceSize\(\{\s*width:\s*500,\s*height:\s*750\s*\}\)/, 'PosterTile must decode poster at 500x750');
assert.match(rd('components/home/RematchDialog.ets'), /不显示海报/);
assert.match(folder, /重新匹配/);
// one request per series: the client already dedupes by query; the session must go through client.match
assert.match(wall, /client\.candidates\(/);

// Task A3: PosterSession endpoints + matchWithStatus + single onAllFailed, FolderContent failure capsule, HomePage prop wiring
assert.match(wall, /endpoints:\s*TmdbEndpoints/);
assert.match(wall, /client\.matchWithStatus\(/);
assert.match(wall, /onAllFailed\?\s*:\s*\(\)\s*=>\s*void/);
assert.match(wall, /this\.onAllFailed\?\.\(\)/);
assert.match(wall, /reportedAllFailed/);
assert.ok(folder.includes('无法连接 TMDB'), 'FolderContent must render 无法连接 TMDB capsule');
assert.match(folder, /tmdbApiBaseUrl:\s*string/);
assert.match(folder, /tmdbImageBaseUrl:\s*string/);
assert.match(folder, /pathChanged\(\): void \{[\s\S]*?this\.posterNetworkFailed = false;/);
assert.match(folder, /rootChanged\(\): void \{[\s\S]*?this\.posterNetworkFailed = false;/);
const view = rd('components/home/PosterWallView.ets');
const posterCard = view.slice(view.indexOf('PosterTile({'), view.indexOf('} else if (this.row.group?.folder'));
assert.match(posterCard, /ResponseType\.LongPress, \{ preview: MenuPreviewMode\.NONE/, 'avoid duplicating the pressed poster and title');
assert.match(posterCard, /ResponseType\.RightClick/);
const sharedImage = /\.borderRadius\(Tokens\.radiusM\)\.clip\(true\)\s*\.sharedTransition\(`poster-\$\{[^}]+\}`, (\{[^}]+\})\)/;
const sourceMotion = wall.match(sharedImage);
assert.ok(sourceMotion, 'the moving image must retain its own clip outside the grid');
assert.equal(rd('pages/PosterDetailPage.ets').match(sharedImage)?.[1], sourceMotion[1], 'match the rounded image and motion on return');
assert.match(folder, /endpointsChanged\(\): void \{[\s\S]*?this\.posterRows\.clearPosters\(\);[\s\S]*?this\.posterRows\.retryVisible\(/);
assert.match(view, /clearPosters\(\): void \{\s*this\.resetArtwork\(\);\s*this\.reapplyGroups\(\)/);
assert.match(view, /private resetArtwork\(\)[\s\S]*?this\.posters\.clear\(\);\s*this\.titles\.clear\(\)/);
assert.match(home, /FolderContent\(\{[\s\S]*?tmdbApiBaseUrl:/);
assert.match(home, /FolderContent\(\{[\s\S]*?tmdbImageBaseUrl:/);

// Task B3: aggregated poster wall rendering, lookupParsed/matchOf, no TMDB requests for unrecognized items, groupMenu
assert.match(wall, /async lookupParsed\(key: string, parsed: ParsedTitle\): Promise<void>/);
assert.match(wall, /matchOf\(key: string\): PosterMatch \| undefined/);
assert.match(wall, /parsedOfKey\(key: string, fallback: ParsedTitle\): ParsedTitle/);
assert.ok(!wall.includes('PosterAggregateModel'), 'PosterWall must not import PosterAggregateModel');
assert.match(view, /import \{ PosterAggregator \} from '\.\.\/\.\.\/media\/PosterAggregateTask';/);
assert.match(view, /update\(kind:[\s\S]*?this\.aggregator\.submit\(\{ kind, root, path, view, children \}/);
assert.match(rd('media/PosterAggregateTask.ets'), /aggregatePosterWall\(job\.kind, job\.root, job\.path, job\.view, job\.children\)/);
assert.match(view, /recognized: Array<PosterGroup>[\s\S]*?g\.kind === 'tv' \|\| g\.kind === 'movie'/);
assert.match(view, /folders: Array<PosterGroup>[\s\S]*?g\.kind === 'unrecognized-folder'/);
assert.match(view, /videos: Array<PosterGroup>[\s\S]*?g\.kind === 'unrecognized-video'/);
assert.match(view, /Grid\(this\.scroller\)[\s\S]*?LazyForEach\(this\.data/);
assert.match(folder, /private requestGroupPoster\(g: PosterGroup\): void \{[\s\S]*?if \(g\.kind !== 'tv' && g\.kind !== 'movie'\) return;[\s\S]*?lookupParsed\(g\.matchKey, g\.parsed\)/);
assert.match(folder, /private groupMenu\(g: PosterGroup\)[\s\S]*?重新匹配[\s\S]*?不显示海报[\s\S]*?if \(g\.deletableTarget !== undefined\)[\s\S]*?this\.fileActions\(g\.deletableTarget\.path, g\.deletableTarget\.name, g\.deletableTarget\.directory\)/);
assert.match(folder, /private alive: boolean = true;/);
assert.match(folder, /aboutToDisappear\(\): void \{[\s\S]*?this\.alive = false;/);
assert.match(folder, /loadTmdbKey\(\)\.then\([\s\S]*?if \(!this\.alive\) return;/);

// Task C3 & Unrecognized layout: poster wall opens PosterDetailPage for tv/movie and renders FolderTile/VideoTile for unrecognized items
assert.match(folder, /onOpenDetail:\s*\(group:\s*PosterGroup,\s*match:\s*PosterMatch \| undefined, posterFile\?: string\)\s*=>\s*void/);
assert.match(view, /if \(this\.row\.group\?\.kind === 'tv' \|\| this\.row\.group\?\.kind === 'movie'\) \{[\s\S]*?PosterTile\(\{/);
assert.match(folder, /onDetail: \(g: PosterGroup, file\?: string\) => this\.onOpenDetail\(g,\s*this\.session\?\.matchOf\(g\.matchKey\), file\)/);
assert.equal((view.match(/PosterTile\(/g) ?? []).length, 1);
assert.ok(view.includes("'其他文件'"), 'the grid must label the unrecognized items section');
assert.match(view, /else if \(this\.row\.group\?\.folder !== undefined\) \{[\s\S]*?FolderTile\(\{[\s\S]*?this\.onFolder\(/);
assert.match(view, /else if \(this\.row\.group\?\.video !== undefined\) \{[\s\S]*?VideoTile\(\{[\s\S]*?this\.onPlay\(/);
assert.match(home, /FolderContent\(\{[\s\S]*?onOpenDetail:/);
assert.ok(home.includes('openPosterDetail('), 'HomePage must call openPosterDetail');

// Final Review Fix Wave regression assertions
assert.match(folder, /@Prop\s+@Watch\('endpointsChanged'\)\s+posterLanguage:\s*string/, 'posterLanguage must watch endpointsChanged');
assert.match(folder, /refreshKey\(\): void \{[\s\S]*?const changed: boolean = nextKey !== this\.posterKey;[\s\S]*?if \(changed\) this\.endpointsChanged\(\);/, 'refreshKey must dispose session on key change');
const bridge = rd('components/home/PosterDetailBridge.ets');
assert.match(bridge, /!ctx\.beginNetworkOpening\(videos\[index\]\.relativePath\)[\s\S]*?finally \{\s*if \(network\) ctx\.endNetworkOpening\(\)/);
assert.match(bridge, /try \{\s*records = await store\.loadAll\(\);\s*\} catch \(_\) \{\s*return;\s*\}/, 'refreshProgress must return early on loadAll failure');
const player = rd('pages/PlayerPage.ets');
assert.match(player, /onPageHide\(\): void \{[\s\S]*?persistCurrentPlaybackHistory\(true\);[\s\S]*?persistNetworkProgress\(this\.controller\.getState\(\), true\)/, 'onPageHide must flush network progress');
assert.match(player, /private teardownPlayer\(\): void \{[\s\S]*?persistCurrentPlaybackHistory\(true\);[\s\S]*?persistNetworkProgress\(this\.controller\.getState\(\), true\)/, 'teardownPlayer must flush network progress');
assert.ok(!/if\s*\(loc === undefined \|\| index < 0\)\s*return;/.test(home), 'HomePage.play must not return early when index < 0');
assert.match(home, /private play\(relativePath: string, engine: PlayerEngineId\): void \{[\s\S]*?if \(index < 0\) \{[\s\S]*?playNetwork\(loc, single, engine\)[\s\S]*?this\.push\(this\.routeFor\(/, 'HomePage.play must play nested unrecognized videos directly');

// Stream 3: mergeGroupsByTmdbId wired in FolderContent via PosterWallDataSource transform
assert.match(folder, /mergeGroupsByTmdbId\(/, 'FolderContent must call mergeGroupsByTmdbId');
assert.match(folder, /if \(this\.posterRows\.hasMergeCandidate\([\s\S]*?\)\)\s*\{\s*this\.posterRows\.reapplyGroups\(\);\s*\}/,
  'FolderContent must gate reapplyGroups on hasMergeCandidate to avoid reload storms');
assert.match(view, /setGroupTransform\(/, 'PosterWallDataSource must expose setGroupTransform');
assert.match(view, /hasMergeCandidate\(/, 'PosterWallDataSource must expose hasMergeCandidate');
assert.match(view, /reapplyGroups\(\)/, 'PosterWallDataSource must expose reapplyGroups');

// Concurrency caps in TmdbClient: prevent UI jank on large directories
const tmdbClient = rd('media/TmdbClient.ets');
const maxConcurrentMatch = tmdbClient.match(/const\s+MAX_CONCURRENT:\s*number\s*=\s*(\d+)\s*;/);
const maxImageConcurrentMatch = tmdbClient.match(/const\s+MAX_IMAGE_CONCURRENT:\s*number\s*=\s*(\d+)\s*;/);
assert.ok(maxConcurrentMatch, 'TmdbClient must define MAX_CONCURRENT');
assert.ok(maxImageConcurrentMatch, 'TmdbClient must define MAX_IMAGE_CONCURRENT');
assert.ok(Number(maxConcurrentMatch[1]) >= 1 && Number(maxConcurrentMatch[1]) <= 2, 'MAX_CONCURRENT must be capped at <= 2');
assert.ok(Number(maxImageConcurrentMatch[1]) >= 1 && Number(maxImageConcurrentMatch[1]) <= 2, 'MAX_IMAGE_CONCURRENT must be capped at <= 2');
assert.match(tmdbClient, /private\s+readonly\s+limiter:\s*AsyncLimiter\s*=\s*new\s+AsyncLimiter\(MAX_CONCURRENT\)/);
assert.match(tmdbClient, /private\s+readonly\s+imageLimiter:\s*AsyncLimiter\s*=\s*new\s+AsyncLimiter\(MAX_IMAGE_CONCURRENT\)/);

console.log('verify-tmdb-poster-wall OK');
