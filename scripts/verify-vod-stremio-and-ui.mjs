import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
  parseStremioHttpStreams,
  parseStremioStreams
} from '../entry/src/main/ets/media/BtStremioModel.ts';
import {
  isOnlineVodRule,
  isStremioHttpCapableRule
} from '../entry/src/main/ets/media/BtSubscriptionModel.ts';
import { mergeContinueWatching } from '../entry/src/main/ets/data/UnifiedContinueModel.ts';

const root = '../entry/src/main/ets/';
const read = (path) => readFileSync(new URL(root + path, import.meta.url), 'utf8');

const HTTPS = 'https' + '://';
const HTTP = 'http' + '://';

test('parseStremioHttpStreams extracts https streams, allowlisted proxyHeaders, subtitles, and ignores magnet/http', () => {
  const payload = JSON.stringify({
    streams: [
      {
        name: 'Addon 720p',
        title: 'Show.S01E02.720p.WEB-DL\n⚙️ DirectCDN',
        url: `${HTTPS}cdn.example.invalid/show/s01e02-720p.mp4`,
        behaviorHints: {
          proxyHeaders: {
            request: {
              Referer: `${HTTPS}site.example.invalid/`,
              'User-Agent': 'XPlayer/2.0',
              Origin: `${HTTPS}site.example.invalid`,
              Cookie: 'sid=secret',
              Authorization: 'Bearer nope'
            }
          }
        },
        subtitles: [
          { id: 'zh', lang: 'zho', label: '中文', url: `${HTTPS}sub.example.invalid/zh.vtt` },
          { id: 'bad', lang: 'eng', url: `${HTTP}sub.example.invalid/en.vtt` }
        ]
      },
      {
        name: 'Addon 4K',
        title: 'Show.S01E02.2160p.HDR',
        url: `${HTTPS}cdn.example.invalid/show/s01e02-4k.m3u8`
      },
      {
        name: 'Torrent Only',
        title: 'Show.S01E02.1080p',
        infoHash: '0123456789abcdef0123456789abcdef01234567',
        url: 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567'
      },
      {
        name: 'Insecure HTTP',
        title: 'Show.S01E02.1080p',
        url: `${HTTP}cdn.example.invalid/insecure.mp4`
      },
      {
        name: 'Private Host',
        title: 'Show.S01E02.1080p',
        url: `${HTTPS}127.0.0.1/local.m3u8`
      }
    ]
  });

  const streams = parseStremioHttpStreams(payload, 'stremio-1', 'MyAddon', { seasonNumber: 1, episodeNumber: 2 });
  assert.equal(streams.length, 2);
  assert.equal(streams[0].resolution, '2160p');
  assert.equal(streams[0].format, 'hls');
  assert.equal(streams[0].seasonNumber, 1);
  assert.equal(streams[0].episodeNumber, 2);

  assert.equal(streams[1].resolution, '720p');
  assert.equal(streams[1].format, 'mp4');
  assert.deepEqual(streams[1].headers, {
    Referer: `${HTTPS}site.example.invalid/`,
    'User-Agent': 'XPlayer/2.0',
    Origin: `${HTTPS}site.example.invalid`
  });
  assert.deepEqual(streams[1].subtitles, [
    { url: `${HTTPS}sub.example.invalid/zh.vtt`, label: '中文', language: 'zho' }
  ]);

  // Existing BT parser must still ignore HTTP streams and only return the infoHash/magnet entry.
  const btItems = parseStremioStreams(payload, 'stremio-1', 'MyAddon');
  assert.equal(btItems.length, 1);
  assert.equal(btItems[0].infoHash, '0123456789abcdef0123456789abcdef01234567');
});

test('mergeContinueWatching merges vod items on 6th arg while keeping 3/4/5-arg compatibility', () => {
  const local = [{
    mediaId: 'local-1',
    uri: 'file:///video.mp4',
    title: 'Local Movie',
    positionMs: 120_000,
    durationMs: 1_200_000,
    completed: false,
    lastPlayedAtMs: 1000
  }];
  const compat3 = mergeContinueWatching(local, [], []);
  assert.equal(compat3.length, 1);
  assert.equal(compat3[0].sourceKind, 'local');

  const merged6 = mergeContinueWatching(local, [], [], undefined, undefined, [
    {
      workKey: 'tmdb:tv:1399',
      sourceId: 'stremio-1',
      sourceName: 'MyAddon',
      sourceKind: 'stremio-http',
      title: 'Test Series',
      episodeLabel: '第 1 集',
      seasonNumber: 1,
      episodeNumber: 1,
      imdbId: 'tt0944947',
      mediaCategory: 'tv',
      positionMs: 240_000,
      durationMs: 2_400_000,
      updatedAtMs: 2000
    },
    {
      workKey: 'tmdb:tv:1399',
      sourceId: 'stremio-1',
      sourceName: 'MyAddon',
      sourceKind: 'stremio-http',
      title: 'Test Series',
      episodeLabel: '第 1 集',
      seasonNumber: 2,
      episodeNumber: 1,
      imdbId: 'tt0944947',
      mediaCategory: 'tv',
      positionMs: 360_000,
      durationMs: 2_400_000,
      updatedAtMs: 3000
    }
  ]);
  assert.equal(merged6.length, 3);
  assert.equal(merged6[0].sourceKind, 'vod');
  assert.equal(merged6[0].vodWorkKey, 'tmdb:tv:1399');
  assert.equal(merged6[0].vodRawTitle, 'Test Series');
  assert.equal(merged6[0].vodImdbId, 'tt0944947');
  assert.equal(merged6[0].vodSeasonNumber, 2);
  assert.equal(merged6[0].vodEpisodeNumber, 1);
  assert.equal(merged6[1].sourceKind, 'vod');
  assert.equal(merged6[1].vodSeasonNumber, 1);
  assert.notEqual(merged6[0].id, merged6[1].id);
  assert.equal(merged6[2].sourceKind, 'local');
});

test('VodProgressStore matches seasonNumber + trimmed episodeLabel and never persists streamUrl or headers', () => {
  const store = read('data/VodProgressStore.ets');
  assert.match(store, /const STORE: string = 'xplayer-vod-progress';/);
  assert.match(store, /const LIMIT: number = 200;/);
  assert.match(store, /item\.episodeLabel\.trim\(\) === episodeLabel\.trim\(\)/);
  assert.match(store, /\(item\.seasonNumber \?\? 0\) === \(seasonNumber \?\? 0\)/);
  assert.doesNotMatch(store, /\bstreamUrl\b/);
  assert.doesNotMatch(store, /\bheaders\b/);
});

test('AvPlayerEngine guards openPromise and Stremio cache keys include source searchUrl', () => {
  const av = read('player/AvPlayerEngine.ets');
  assert.match(av, /openPromise\.catch\(\(\): void => \{\}\);\s*await player\.setMediaSource\(mediaSource\);/);

  const client = read('media/BtStremioClient.ets');
  assert.match(client, /\$\{rule\.id\}\|\$\{rule\.searchUrl\}\|movie\|/);
  assert.match(client, /\$\{rule\.id\}\|\$\{rule\.searchUrl\}\|series\|/);

  const service = read('media/BtSourceService.ets');
  assert.match(service, /\$\{s\.id\}@\$\{s\.searchUrl\}/);
});

test('PlayerAnchorMenus, PlayerErrorCard, PlayerPage, HomePlayback, and AggregateDetailPage wire Phase 2 VOD UI contracts', () => {
  const menus = read('components/player/PlayerAnchorMenus.ets');
  assert.match(menus, /this\.subPage === 'more-vod-route'/);
  assert.match(menus, /this\.vodAlternatives\.length >= 2/);
  assert.match(menus, /'切换线路'/);

  const errorCard = read('components/player/PlayerErrorCard.ets');
  assert.match(errorCard, /@Prop canSwitchVodRoute: boolean = false;/);
  assert.match(errorCard, /onSwitchVodRoute: \(\) => void = \(\) => \{\};/);
  assert.match(errorCard, /'切换下一线路'/);

  const playerPage = read('pages/PlayerPage.ets');
  assert.match(playerPage, /private async switchVodCandidate\(candidateId: string\): Promise<void>/);
  assert.match(playerPage, /private switchNextVodCandidate\(\): void/);
  assert.match(playerPage, /private async persistVodProgress\([\s\S]*?if \(!this\.prefs\.rememberPlaybackPosition\) return;/);
  assert.match(playerPage, /canSwitchVodRoute:/);
  assert.match(playerPage, /onSwitchVodRoute:/);
  const releaseCalls = playerPage.match(/this\.releaseNetworkLease\(\)/g) ?? [];
  assert.equal(releaseCalls.length, 1);

  const homePlayback = read('components/home/HomePlayback.ets');
  assert.match(homePlayback, /const rawTitle: string = item\.vodRawTitle \?\? item\.title;/);

  const detail = read('pages/AggregateDetailPage.ets');
  assert.match(detail, /@State private hasOnlineVodSources: boolean = false;/);
  assert.match(detail, /@State private vodOpeningMovie: boolean = false;/);
  assert.match(detail, /const seasonNum: number = this\.selectedSeason;/);
  assert.match(detail, /new VodProgressStore\(this\.context\(\)\)/);
  assert.match(detail, /\{ key: 'online', label: '在线' \}, \{ key: 'bt', label: 'BT' \}/);
  assert.match(detail, /@Builder private movieOnlineSection\(\)/);
  assert.match(detail, /@Builder private episodesOnlineSection\(\)/);
  assert.match(detail, /VodPlaybackLeaseRegistry\.create\(/);
  assert.doesNotMatch(detail, /sys\.symbol\.play_circle\)/);
  assert.match(detail, /sys\.symbol\.play_circle_fill/);
});

test('P0/P1 regressions: cross-source HTTP isolation, sniff cancellation, MPV reset, menu keys, continue watching, and state timing', () => {
  const detail = read('pages/AggregateDetailPage.ets');
  assert.match(detail, /allowHttpForCandidate:/);
  assert.match(detail, /allowPrivateHostForCandidate:/);
  assert.match(detail, /private movieVodQuerySeq: number = 0;/);
  assert.match(detail, /private isCandidateAllowedByHttpPolicy\(candidate: VodStreamCandidate\): boolean/);
  assert.match(detail, /const targetAllowHttp: boolean = this\.allowedHttpRuleIds\.has\(targetRule\.id\);/);
  assert.doesNotMatch(detail, /targetAllowHttp: boolean = defaultAllowHttp/);
  assert.match(detail, /if \(prevMode === 'online' && mode === 'bt'\) \{[\s\S]*?this\.cancelActiveSniff\(\);[\s\S]*?this\.movieAttemptSeq \+= 1;/);
  assert.match(detail, /this\.webCandidateIndexBySource\.clear\(\);/);
  assert.match(detail, /initialWebSourceId/);

  const bridge = read('components/bt/AggregateDetailBridge.ets');
  assert.match(bridge, /readonly initialWebSourceId\?: string;/);
  assert.match(bridge, /readonly initialWebDetailUrl\?: string;/);

  const btBrowse = read('components/bt/BtBrowseContent.ets');
  assert.match(btBrowse, /initialWebSourceId: hit\.sourceId/);
  assert.match(btBrowse, /initialWebDetailUrl: hit\.detailUrl/);
  assert.match(btBrowse, /webPendingHttpCount/);

  const playerPage = read('pages/PlayerPage.ets');
  assert.match(playerPage, /private async switchPlaybackEngine[\s\S]*?this\.cancelActiveSniff\(\);/);
  assert.match(playerPage, /private async switchVodCandidate[\s\S]*?this\.cancelActiveSniff\(\);/);
  assert.match(playerPage, /private async retryCurrentPlayback[\s\S]*?this\.cancelActiveSniff\(\);/);
  assert.match(playerPage, /VOD_CANDIDATE_SUPERSEDED/);
  assert.match(playerPage, /this\.isAnyNetworkLeaseUri\(media\.uri\) \|\| \/\^https\?:\\\/\\\//);
  assert.match(playerPage, /private async networkResume[\s\S]*?VodPlaybackLeaseRegistry\.isLeaseUri\(media\.uri\)/);
  assert.match(playerPage, /this\.lastVodProgressAt/);

  const mpv = read('player/MpvPlayerEngine.ets');
  assert.match(mpv, /this\.setMpvProperty\('stream-lavf-o', ''\)/);
  assert.match(mpv, /this\.setMpvProperty\('cache', 'auto'\)/);
  assert.match(mpv, /this\.setMpvProperty\('cache-pause-initial', 'no'\)/);
  assert.match(mpv, /this\.setMpvProperty\('network-timeout', '0'\)/);
  assert.match(mpv, /if \(!\/\^https\?:\\\/\\\/\/i\.test\(source\.media\.uri\)\)/);

  const av = read('player/AvPlayerEngine.ets');
  assert.match(av, /if \(!\/\^https\?:\\\/\\\/\/i\.test\(source\.media\.uri\)\)/);

  const menus = read('components/player/PlayerAnchorMenus.ets');
  assert.match(menus, /VodRouteOptionRow\(\{[\s\S]*?active:\s*this\.vodActiveCandidateId === candidate\.id[\s\S]*?\}\)\s*\}, \(candidate: VodStreamCandidate\) => candidate\.id\)/);
  assert.match(menus, /Math\.abs\(next - this\.activeAnchorOffsetY\) >= 1/);

  const homePlayback = read('components/home/HomePlayback.ets');
  assert.match(homePlayback, /queryStremioEpisodeStreams\([\s\S]*?context\.cacheDir, true\)/);
  assert.match(homePlayback, /queryStremioMovieStreams\(item\.vodImdbId, context\.cacheDir, true\)/);
  assert.match(homePlayback, /onOpenVodDetail\?: \(item: UnifiedContinueItem\) => void/);

  const aggregateBridge = read('components/bt/AggregateDetailBridge.ets');
  assert.match(aggregateBridge, /export function openVodContinueAggregateDetail\(ui: UIContext, item: UnifiedContinueItem, settings: AppPreferences\): void/);
  assert.match(aggregateBridge, /openAggregateDetail\(ui,/);

  const homePage = read('pages/HomePage.ets');
  assert.match(homePage, /openVodContinueAggregateDetail\(this\.getUIContext\(\), vodItem, this\.settings\)/);
});

test('Closing UI regressions: continue-detail parsing, poster fallback, player overlays, and browse anti-flicker', () => {
  const bridge = read('components/bt/AggregateDetailBridge.ets');
  assert.match(bridge, /workKey\.match\(\/\^tmdb:\(tv\|movie\):\(\\d\+\)\$\/\)/);
  assert.match(bridge, /workKey\.match\(\/\^\(\?:bgm\|bangumi\):\(\\d\+\)\$\/\)/);
  assert.match(bridge, /initialSeason:\s*item\.vodSeasonNumber !== undefined && item\.vodSeasonNumber > 0 \? item\.vodSeasonNumber : undefined/);

  const detail = read('pages/AggregateDetailPage.ets');
  assert.match(detail, /private applyResolvedTmdbDetail\(detail: TmdbDetailInfo, reqId: number\): boolean[\s\S]*?if \(this\.posterFile\.length === 0 && posterPath !== undefined\) \{\s*void this\.fetchTmdbPosterIfMissing\(posterPath\);/);
  assert.match(detail, /private async loadAnimeDetail\(work: DiscoveryWorkItem\): Promise<void>[\s\S]*?if \(this\.posterFile\.length === 0 && detail\.posterUrl !== undefined && detail\.posterUrl\.length > 0\)[\s\S]*?this\.posterFile = path;/);
  assert.match(detail, /private async resolvePosterIfNeeded\(work: DiscoveryWorkItem, initialPosterFile\?: string\): Promise<void>[\s\S]*?this\.posterFile = path;/);
  assert.match(detail, /if \(\(work\.category === 'tv' \|\| work\.category === 'anime'\) && work\.tmdbId !== undefined\)/);

  const playerPage = read('pages/PlayerPage.ets');
  const sniffOverlayIdx = playerPage.indexOf('if (this.activeSniffRequest !== undefined)');
  assert.ok(sniffOverlayIdx >= 0);
  const sniffOverlaySlice = playerPage.slice(sniffOverlayIdx, sniffOverlayIdx + 1200);
  assert.match(sniffOverlaySlice, /GlassSurface\(/);
  assert.match(sniffOverlaySlice, /\.hitTestBehavior\(HitTestMode\.Block\)/);
  assert.match(sniffOverlaySlice, /\.hitTestBehavior\(HitTestMode\.None\)/);

  const retryOverlayIdx = playerPage.indexOf('if (this.vodAutoRetrying && this.activeSniffRequest === undefined)');
  assert.ok(retryOverlayIdx >= 0);
  const retryOverlaySlice = playerPage.slice(retryOverlayIdx, retryOverlayIdx + 1000);
  assert.match(retryOverlaySlice, /GlassSurface\(/);
  assert.match(retryOverlaySlice, /\.hitTestBehavior\(HitTestMode\.Block\)/);
  assert.match(retryOverlaySlice, /\.hitTestBehavior\(HitTestMode\.None\)/);

  const btBrowse = read('components/bt/BtBrowseContent.ets');
  assert.match(btBrowse, /if \(this\.loading \|\| \(this\.webSearchLoading && this\.filteredItems\(\)\.length === 0 && this\.webSearchHits\.length === 0\)\)/);
  assert.match(btBrowse, /if \(!this\.loading && this\.filteredItems\(\)\.length === 0 && !this\.webSearchLoading && this\.webSearchHits\.length === 0\)/);
  assert.match(btBrowse, /if \(this\.webSearchHits\.length === 0 && \(this\.loading \|\| this\.filteredItems\(\)\.length > 0\)\)[\s\S]*?Text\('BT 资源'\)/);
  assert.match(btBrowse, /if \(this\.loading \|\| this\.filteredItems\(\)\.length > 0\)[\s\S]*?Text\('BT 资源'\)/);
});

test('VOD poster persistence and legacy local-cache fallback chain', () => {
  const merged = mergeContinueWatching([], [], [], undefined, undefined, [
    {
      workKey: 'bgm:4242',
      sourceId: 'web-1',
      sourceName: 'AnimeSite',
      sourceKind: 'web-selector',
      title: 'Cyber Show',
      episodeLabel: '第 2 集',
      seasonNumber: 1,
      episodeNumber: 2,
      mediaCategory: 'anime',
      thumbPath: '/data/cache/posters/bgm_deadbeef.jpg',
      posterUrl: `${HTTPS}lain.bgm.tv/pic/cover/l/ab/cd/4242.jpg`,
      tmdbPosterPath: '/poster4242.jpg',
      positionMs: 60_000,
      durationMs: 1_200_000,
      updatedAtMs: 5000
    }
  ]);
  assert.equal(merged.length, 1);
  assert.equal(merged[0].thumbPath, '/data/cache/posters/bgm_deadbeef.jpg');
  assert.equal(merged[0].vodPosterUrl, `${HTTPS}lain.bgm.tv/pic/cover/l/ab/cd/4242.jpg`);
  assert.equal(merged[0].vodTmdbPosterPath, '/poster4242.jpg');

  const vodModel = read('media/VodModel.ts');
  assert.match(vodModel, /readonly thumbPath\?: string;/);
  assert.match(vodModel, /readonly posterUrl\?: string;/);
  assert.match(vodModel, /readonly tmdbPosterPath\?: string;/);

  const store = read('data/VodProgressStore.ets');
  assert.match(store, /sanitizeExternalPosterUrl\(raw\.posterUrl\)/);
  assert.match(store, /sanitizeThumbPath\(raw\.thumbPath, cacheDir\)/);
  assert.match(store, /sanitizeTmdbPosterPath\(raw\.tmdbPosterPath\)/);
  assert.match(store, /trimmed\.includes\('\.\.'\)/);
  assert.doesNotMatch(store, /\bstreamUrl\b/);
  assert.doesNotMatch(store, /\bheaders\b/);

  const lease = read('media/VodPlaybackLease.ets');
  assert.match(lease, /thumbPath: this\.progressMeta\.thumbPath/);
  assert.match(lease, /posterUrl: this\.progressMeta\.posterUrl/);
  assert.match(lease, /tmdbPosterPath: this\.progressMeta\.tmdbPosterPath/);

  const playerPage = read('pages/PlayerPage.ets');
  assert.match(playerPage, /thumbPath: meta\.thumbPath/);
  assert.match(playerPage, /posterUrl: meta\.posterUrl/);
  assert.match(playerPage, /tmdbPosterPath: meta\.tmdbPosterPath/);

  const bridge = read('components/bt/AggregateDetailBridge.ets');
  assert.match(bridge, /readonly initialPosterFile\?: string;/);
  assert.match(bridge, /posterUrl: item\.vodPosterUrl/);
  assert.match(bridge, /tmdbPosterPath: item\.vodTmdbPosterPath/);
  assert.match(bridge, /initialPosterFile: item\.thumbPath/);

  const bangumiClient = read('media/BangumiClient.ets');
  assert.match(bangumiClient, /export async function lookupCachedBangumiCalendarEntry\(/);
  assert.match(bangumiClient, /readCalendarCacheDays\(cacheDir, true\)/);
  assert.match(bangumiClient, /normalizeMediaTitle/);

  const watchStore = read('data/WatchMarkStore.ets');
  assert.match(watchStore, /export function peekWatchMarkRecord\(key: string\): WatchMarkRecord \| undefined/);

  const detail = read('pages/AggregateDetailPage.ets');
  assert.match(detail, /private async resolvePosterIfNeeded\(work: DiscoveryWorkItem, initialPosterFile\?: string\): Promise<void>/);
  assert.match(detail, /await fs\.access\(candidate\)/);
  assert.match(detail, /peekWatchMarkRecord\(work\.key\)/);
  assert.match(detail, /lookupCachedBangumiCalendarEntry\(/);
  assert.match(detail, /searchBangumiBridge\(/);
  assert.match(detail, /client\.posterForMatch\(match\)/);
  const thumbMetaMatches = detail.match(/thumbPath: this\.posterFile\.length > 0 \? this\.posterFile : undefined/g) ?? [];
  assert.equal(thumbMetaMatches.length, 2);
});

test('AggregateDetailPage unifies hero multi-source ratings, genre chips, and wider overview expand/collapse', () => {
  const detail = read('pages/AggregateDetailPage.ets');
  assert.match(detail, /import \{ MediaRatings, RatingEntry, buildRatingEntries \} from '\.\.\/media\/RatingModel';/);
  assert.match(detail, /import \{ RatingLookupInput, RatingService \} from '\.\.\/media\/RatingService';/);
  assert.match(detail, /new RatingService\(this\.context\(\)\.cacheDir\)/);
  assert.match(detail, /buildRatingEntries\(tmdbScore, undefined, mergedRatings, activeSeason\)/);
  assert.match(detail, /sys\.symbol\.star_fill/);
  assert.match(detail, /loadImdbSeasonRating\(/);

  assert.match(detail, /TMDB_MOVIE_GENRE_OPTIONS/);
  assert.match(detail, /TMDB_TV_GENRE_OPTIONS/);
  assert.match(detail, /@State private resolvedGenres: Array<string> = \[\];/);
  assert.match(detail, /@Builder\s+private heroMetaChip\(label: string\)/);
  assert.match(detail, /private heroMetaChip\(label: string\)[\s\S]*?\.borderRadius\(Tokens\.radiusL\)/);

  assert.match(detail, /private overviewOverflows\(text: string\): boolean/);
  assert.match(detail, /private overviewCollapsedLines\(text: string\): number/);
  assert.match(detail, /heroPosterHeightVp/);
  assert.match(detail, /heroHeaderHeightVp/);
  assert.match(detail, /this\.overviewExpanded \? '收起' : '展开'/);
  assert.match(detail, /this\.overviewExpanded \? 999 : this\.overviewCollapsedLines\(/);
  assert.match(detail, /\.constraintSize\(\{ maxWidth: 920 \}\)/);
  assert.match(detail, /setTimeout\(\(\): void => \{[\s\S]*?this\.overviewWidth = w;/);
  assert.match(detail, /private async enrichFromTmdbMatch\(/);
  assert.match(detail, /bridgeDetail: BangumiSubjectDetail \| undefined = await fetchBangumiSubjectDetail\(hit\.id\)/);

  assert.doesNotMatch(detail, /\.border\(/);
  assert.doesNotMatch(detail, /sys\.symbol\.play_circle\)/);
  const sheetStart = detail.indexOf('struct OnlineEpisodeSourcesSheet');
  assert.ok(sheetStart >= 0);
  const sheetEnd = detail.indexOf('struct AggregateDetailPage', sheetStart);
  assert.ok(sheetEnd > sheetStart);
  assert.doesNotMatch(detail.slice(sheetStart, sheetEnd), /切换条目/);
});

test('isStremioHttpCapableRule excludes pure-BT Torrentio and allows Debrid/third-party HTTP Stremio addons', () => {
  const mkRule = (overrides) => ({
    id: 'custom:stremio',
    subscriptionId: '__custom_sites__',
    name: 'Stremio',
    description: '',
    factoryId: 'stremio',
    searchUrl: `${HTTPS}nuvio.example/manifest.json`,
    tier: 0,
    nsfw: false,
    enabled: true,
    supported: true,
    ...overrides
  });

  // Built-in pure-BT Torrentio and bare Torrentio URLs must be excluded from HTTP VOD sources.
  assert.equal(isStremioHttpCapableRule(mkRule({ id: 'preset:torrentio', searchUrl: `${HTTPS}torrentio.strem.fun` })), false);
  assert.equal(isStremioHttpCapableRule(mkRule({ id: 'official:torrentio', searchUrl: `${HTTPS}torrentio.strem.fun` })), false);
  assert.equal(isStremioHttpCapableRule(mkRule({ searchUrl: `${HTTPS}torrentio.strem.fun/` })), false);
  assert.equal(isStremioHttpCapableRule(mkRule({ searchUrl: `${HTTPS}torrentio.strem.fun/manifest.json` })), false);
  assert.equal(isStremioHttpCapableRule(mkRule({ searchUrl: `${HTTPS}TORRENTIO.STREM.FUN/MANIFEST.JSON/` })), false);
  assert.equal(isOnlineVodRule(mkRule({ id: 'preset:torrentio', searchUrl: `${HTTPS}torrentio.strem.fun` })), false);

  // Debrid-configured Torrentio and third-party HTTP Stremio addons must be allowed.
  assert.equal(isStremioHttpCapableRule(mkRule({ searchUrl: `${HTTPS}torrentio.strem.fun/realdebrid=abc` })), true);
  assert.equal(isStremioHttpCapableRule(mkRule({ searchUrl: `${HTTPS}torrentio.strem.fun/realdebrid=abc/manifest.json` })), true);
  assert.equal(isStremioHttpCapableRule(mkRule({ searchUrl: `${HTTPS}nuvio.example/manifest.json` })), true);
  assert.equal(isOnlineVodRule(mkRule({ searchUrl: `${HTTPS}nuvio.example/manifest.json` })), true);

  // Non-Stremio factory rules.
  assert.equal(isStremioHttpCapableRule(mkRule({ factoryId: 'web-selector', searchUrl: `${HTTPS}web.example` })), false);
  assert.equal(isOnlineVodRule(mkRule({ factoryId: 'web-selector', searchUrl: `${HTTPS}web.example` })), true);
  assert.equal(isStremioHttpCapableRule(mkRule({ factoryId: 'rss', searchUrl: `${HTTPS}rss.example` })), false);
  assert.equal(isOnlineVodRule(mkRule({ factoryId: 'rss', searchUrl: `${HTTPS}rss.example` })), false);

  // Source wiring checks for VOD Stremio filtering and HTTP headers.
  const subService = read('media/BtSubscriptionService.ets');
  assert.match(subService, /async activeVodStremioRules\(/);
  assert.match(subService, /hasEnabledOnlineVodSources[\s\S]*?activeVodStremioRules\(category\)/);
  assert.match(subService, /rule\.factoryId === 'web-selector' \|\| isStremioHttpCapableLocal\(rule\)/);

  const srcService = read('media/BtSourceService.ets');
  assert.match(srcService, /vodOnly[\s\S]*?activeVodStremioRules\(category\)/);

  const btHttp = read('media/BtHttp.ets');
  assert.match(btHttp, /headers\?: Record<string, string>/);
  assert.match(btHttp, /header: headers as Object/);

  const stremioClient = read('media/BtStremioClient.ets');
  assert.match(stremioClient, /'User-Agent':/);
  assert.match(stremioClient, /'Accept': 'application\/json'/);

  const settingsPage = read('components/settings/pages/BtSettingsPage.ets');
  assert.match(settingsPage, /isStremioHttpCapableRule\(rule\)/);
});
