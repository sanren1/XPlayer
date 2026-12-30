import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const rd = (rel) => readFileSync(new URL('../entry/src/main/' + rel, import.meta.url), 'utf8');

// 1. main_pages.json registration
const mainPages = JSON.parse(rd('resources/base/profile/main_pages.json'));
assert.ok(Array.isArray(mainPages.src), 'main_pages.json src must be an array');
assert.ok(mainPages.src.includes('pages/PosterDetailPage'), 'main_pages.json must include pages/PosterDetailPage');

// 2. PosterDetailBridge.ets
const bridge = rd('ets/components/home/PosterDetailBridge.ets');
assert.match(bridge, /export interface PosterDetailPayload/);
assert.match(bridge, /export function openPosterDetail\(/);
assert.match(bridge, /export function getPosterDetailPayload\(/);
assert.match(bridge, /export function releasePosterDetailPayload\(/);
assert.ok(bridge.includes("'pages/PosterDetailPage'"), 'bridge must navigate to pages/PosterDetailPage');
assert.doesNotMatch(bridge, /console\.|hilog|recordDiagnostic/, 'PosterDetailBridge must not log');
assert.doesNotMatch(bridge, /:\s*any\b|\bas\s+any\b/, 'PosterDetailBridge must not use any');

// 3. PosterDetailPage.ets
const page = rd('ets/pages/PosterDetailPage.ets');
assert.match(page, /@Entry[\s\S]*?@Component[\s\S]*?struct PosterDetailPage/);

// Backdrop gradient, w1280 HD image, top-aligned Scroll & safe area expansion
assert.ok(page.includes('linearGradient'), 'PosterDetailPage must render backdrop linearGradient');
assert.ok(page.includes("'w1280'"), 'PosterDetailPage must load w1280 backdrop');
assert.ok(page.includes('width: 1280, height: 720'), 'PosterDetailPage must decode backdrop at 1280x720');
assert.ok(page.includes('minHeight: this\.heroHeight\(\)'), 'PosterDetailPage hero must have minHeight 420');
assert.match(page, /Scroll\(\)[\s\S]*?\.align\(Alignment\.TopStart\)/, 'PosterDetailPage Scroll must align TopStart to prevent top cutoff');
const hero = page.slice(page.indexOf('private heroSection('), page.indexOf('private tvSeasonSection('));
const backdrop = page.slice(page.indexOf('private detailBackdrop('), page.indexOf('private metaYear('));
assert.match(backdrop, /Image\([\s\S]*?\.width\('100%'\)\s*\.height\('100%'\)\s*\.objectFit\(ImageFit.Cover\)/);
assert.match(backdrop, /SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM/);
assert.match(backdrop, /GradientDirection.Right/);
assert.match(backdrop, /GradientDirection.Bottom/);
assert.doesNotMatch(backdrop, /maxWidth|FlexAlign.End/);
assert.match(hero, /\.constraintSize\(\{ minHeight: this\.heroHeight\(\) \}\)\s*\.expandSafeArea\(\[SafeAreaType.SYSTEM\], \[SafeAreaEdge.TOP\]\)/);
const build = page.slice(page.indexOf('  build()', page.indexOf('struct PosterDetailPage')));
assert.equal((build.match(/TouchLightButton\(\{\s*[^\n]*fixedHeight: Tokens.touchMin, [^\n]*darkGlass: true/g) ?? []).length, 2);
assert.doesNotMatch(build, /\.systemMaterial\(|GlassSurface\(/);
assert.equal((build.match(/top: this.topInsetVp \+ Tokens.space3/g) ?? []).length, 2);
assert.doesNotMatch(build, /\.(?:padding|margin)\(\{[^}]*top:/);
assert.match(page, /特别篇/);
assert.match(build, /Stack\(\{ alignContent: Alignment.TopStart \}\) \{\s*this\.detailBackdrop\(\)[\s\S]*?Scroll\(\)/);
assert.match(page, /maxWidth: 920/);
assert.ok(page.includes('.expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])'), 'PosterDetailPage must expand safe area for backdrop and root');
assert.ok(page.includes('fileUri.getUriFromPath'), 'PosterDetailPage must use fileUri.getUriFromPath');

// Metadata: title, rating, expandable overview
assert.ok(page.includes('formatRating'), 'PosterDetailPage must format TMDB rating via formatRating');
assert.match(page, /\.maxLines\(this\.overviewExpanded \? 999 : this\.overviewCollapsedLines\(/, 'PosterDetailPage must toggle overview maxLines');

// Primary button & movie vs tv branching
assert.ok(page.includes('pickPrimaryEpisode'), 'PosterDetailPage must use pickPrimaryEpisode');
assert.ok(page.includes('继续播放') && page.includes('播放'), 'PosterDetailPage must show play/resume labels');
assert.ok(page.includes('onPlaySeason'), 'PosterDetailPage must wire onPlaySeason');
assert.ok(page.includes('onPlayMovie'), 'PosterDetailPage must wire onPlayMovie');
assert.match(page, /kind === 'tv'/, 'PosterDetailPage must branch TV vs movie to hide seasons/episodes for movies');

// Season dropdown & horizontal 16:9 episode cards (borderless)
assert.ok(page.includes('第 ') && page.includes(' 季') && page.includes(' · 共 ') && page.includes(' 集'),
  'PosterDetailPage must format season dropdown as 第 N 季 · 共 M 集');
assert.ok(page.includes('aspectRatio(16 / 9)'), 'Episode cards must be 16:9');
assert.ok(!page.includes('borderWidth') && !page.includes('.border('), 'Episode cards must have no border');
assert.match(page, /Text\(playbackEpisodeCode\(ep\)\)/, 'Episode cards use known season and episode numbers');
assert.match(page, /Button\('全部剧集'\)[\s\S]*?\.bindSheet\(this\.allEpisodesOpen/);
assert.match(page, /episodeQueueFor\(payload\.group\.seasons, ep\)[\s\S]*?candidate\.video\.relativePath === ep\.video\.relativePath/);
assert.match(page, /this\.pendingEpisodePath === ep\.video\.relativePath\) this\.scrollToEpisode\(index\)/);
assert.ok(page.includes("'w300'"), 'Episode cards must load w300 still images');
assert.ok(page.includes('thumbOf'), 'Episode cards must fall back to local thumbOf');

// Lifecycle: refreshProgress on onPageShow & release payload on aboutToDisappear
assert.match(page, /onPageShow\(\)[\s\S]*?refreshProgress[\s\S]*?refreshArt\(\)/);
assert.match(page, /progressVersion/);
assert.match(page, /aboutToDisappear\(\)[\s\S]*?releasePosterDetailPayload/);

// Dynamic backdrop following playback progress / continue-playing episode
assert.ok(page.includes('episodeStillFor'), 'PosterDetailPage must use episodeStillFor');
assert.ok(page.includes('activeStillPath'), 'PosterDetailPage must pass activeStillPath to pickSeasonArt');

const rematch = page.match(/private async applyRematch\([^\n]+\n([\s\S]*?)\n  \}/)[1];
assert.match(rematch, /this\.stillFiles\.clear\(\);[\s\S]*?this\.stillVersion \+= 1;[\s\S]*?this\.loadTmdbData\(/,
  'rematching invalidates retained episode cards before new TMDB data arrives');

// TMDB client & key loading
assert.ok(page.includes('loadTmdbKey'), 'PosterDetailPage must load TMDB key via loadTmdbKey');
assert.ok(page.includes('new TmdbClient('), 'PosterDetailPage must construct TmdbClient');

// ArkUI V1 strictness: mutable array for ForEach, no any
assert.match(page, /ForEach\([\s\S]*?\.slice\(\)/, 'ForEach must receive a mutable array via .slice()');
assert.doesNotMatch(page, /:\s*any\b|\bas\s+any\b/, 'PosterDetailPage must not use any');
assert.match(page, /this\.theatricalMovieCard\(movie\)\s*\},\s*\(movie: PosterGroup\): string => movie\.id\s*\)/, 'theatrical cards keep their stable group identity');
assert.match(page, /this\.episodeCard\([^\n]+\)\s*\},\s*\(ep: PosterEpisode, _index: number\): string => ep\.video\.relativePath\s*\)/, 'episode cards keep their stable file identity');

// Privacy & non-goals
assert.doesNotMatch(page, /console\.|hilog|recordDiagnostic/, 'PosterDetailPage must not log');
for (const forbidden of ['豆瓣', '收藏', '预告片', '演员表', '下集播出']) {
  assert.ok(!page.includes(forbidden), `PosterDetailPage must not include forbidden copy: ${forbidden}`);
}

// 4. Task C3: PosterDetailBridge playback & progress helpers + HomePage wiring
assert.match(bridge, /export function episodeProgressFromHistory\(/);
assert.match(bridge, /export async function playSeasonEpisodes\(/);
assert.ok(bridge.includes('localPlaylistRoute'), 'PosterDetailBridge must reuse localPlaylistRoute');
assert.ok(bridge.includes('pushNetworkPlaylist'), 'PosterDetailBridge must share network playback with HomePage');
assert.ok(bridge.includes('pushPlayer'), 'PosterDetailBridge must reuse pushPlayer');
assert.ok(bridge.includes('toServerAbsolute'), 'PosterDetailBridge must convert episode paths via toServerAbsolute');
assert.match(rd('ets/components/home/HomePlayback.ets'), /networkSubtitlePaths\(slice\.items\)/);
assert.ok(bridge.includes('folderKey'), 'PosterDetailBridge must set folderKey on playback route');

const home = rd('ets/pages/HomePage.ets');
assert.match(home, /FolderContent\(\{[\s\S]*?onOpenDetail:/, 'HomePage must pass onOpenDetail to FolderContent');
assert.ok(home.includes('openPosterDetail('), 'HomePage must call openPosterDetail');
assert.ok(home.includes('posterDetailBackdrop'), 'HomePage must pass posterDetailBackdrop into detail payload');
assert.ok(home.includes('fileFactsOf'), 'HomePage must pass fileFactsOf into detail payload');
assert.ok(home.split('\n').length < 640, 'HomePage must stay under 640 lines');
assert.doesNotMatch(home, /TmdbClient|PosterMatchStore/, 'HomePage must not import TmdbClient or PosterMatchStore');

// 5. Stream 4: backdropMode fill, theatrical movies tab, movie file info section
assert.ok(bridge.includes('backdropMode'), 'PosterDetailBridge must pass backdropMode');
assert.ok(bridge.includes('fileFactsOf'), 'PosterDetailBridge must pass fileFactsOf');
assert.ok(page.includes('backdropMode'), 'PosterDetailPage must consume backdropMode');
assert.match(backdrop, /\.scale\(\{[\s\S]*?1\.12/, 'detailBackdrop must scale blurred image to prevent dark border bleed');
assert.match(backdrop, /\.blur\(/, 'detailBackdrop must blur when backdropBlurred is true');
assert.match(backdrop, /\.clip\(true\)/, 'detailBackdrop container must clip scaled blurred image');
assert.match(backdrop, /Motion\.fadeNormal/, 'detailBackdrop must animate transitions smoothly');
assert.ok(page.includes('剧场版'), 'PosterDetailPage must support theatrical movies tab (剧场版)');
assert.ok(page.includes('文件信息'), 'PosterDetailPage must render movie 文件信息 section');
assert.ok(page.includes('formatFileSize'), 'PosterDetailPage must format movie file size');
assert.ok(page.includes('formatPlaybackTime'), 'PosterDetailPage must format movie duration/position');
const fileInfoSection = page.slice(page.indexOf('private movieFileInfoSection('), page.indexOf('  build()', page.indexOf('struct PosterDetailPage')));
assert.match(fileInfoSection, /maxWidth:\s*680/, 'movieFileInfoSection card must constrain maxWidth to 680');
assert.ok(fileInfoSection.includes('DETAIL_CARD_BG') || fileInfoSection.includes('DETAIL_CHIP_BG'),
  'movieFileInfoSection card must use translucent dark-glass fill');
assert.ok(!fileInfoSection.includes('DETAIL_SURFACE'), 'movieFileInfoSection card must not use opaque DETAIL_SURFACE');
assert.ok(!fileInfoSection.includes("'文件名'"), 'movieFileInfoSection must not show redundant 文件名 secondary label');
assert.ok(fileInfoSection.includes('sys.symbol.video_fill'), 'movieFileInfoSection header must include video_fill icon');
assert.ok(fileInfoSection.includes('this.metaChip('), 'movieFileInfoSection must use unified metaChip pills');

console.log('verify-tmdb-detail-page OK');
