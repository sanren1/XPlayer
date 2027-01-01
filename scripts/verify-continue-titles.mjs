import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  buildPosterContinueTitleLookup,
  EMPTY_POSTER_TITLE_LOOKUP,
  formatContinueEntryCaption,
  formatPosterGroupTitle,
  resolveContinuePosterTitle
} from '../entry/src/main/ets/data/ContinueTitleModel.ts';
import { continueCaption } from '../entry/src/main/ets/data/HomePageModel.ts';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

// 1. formatPosterGroupTitle matches PosterWallView semantics
assert.equal(formatPosterGroupTitle('Raw Show', '葬送的芙莉莲'), '葬送的芙莉莲');
assert.equal(formatPosterGroupTitle('Raw Show', '葬送的芙莉莲', '第2季'), '葬送的芙莉莲（第2季）');
assert.equal(formatPosterGroupTitle('Raw Show', 'Frieren Season 2', 'season 2'), 'Frieren Season 2');
assert.equal(formatPosterGroupTitle('Raw Show', '   ', 'OVA'), 'Raw Show');
assert.equal(formatPosterGroupTitle('Raw Show', undefined, 'OVA'), 'Raw Show');

// 2. buildPosterContinueTitleLookup: TV, special, unknown season/ep, bundled movie, movie, unrecognized, malformed JSON
const localRoot = 'file://docs/storage/Users/currentUser/影视';
const serverId = 'nas-01';
const localGroups = [
  {
    id: 'tv-1',
    matchKey: 'local|tv-1',
    kind: 'tv',
    title: 'Frieren',
    titleQualifier: '2023',
    parsed: { query: 'Frieren', year: 2023, isEpisode: true },
    seasons: [
      {
        season: 0,
        episodes: [
          {
            season: 0,
            episode: 1,
            folderPath: '/剧集/SP',
            video: { name: 'SP01.mkv', relativePath: '/剧集/SP/SP01.mkv' }
          }
        ]
      },
      {
        season: 1,
        episodes: [
          {
            season: 1,
            episode: 3,
            folderPath: '/剧集',
            video: { name: 'Frieren.S01E03.1080p.mkv', relativePath: '/剧集/Frieren.S01E03.1080p.mkv' }
          },
          {
            season: 1,
            episode: 2,
            seasonKnown: false,
            folderPath: '/剧集',
            video: { name: 'Frieren.02.mkv', relativePath: '/剧集/Frieren.02.mkv' }
          },
          {
            season: 1,
            episode: 1,
            episodeKnown: false,
            folderPath: '/剧集',
            video: { name: 'Frieren.UnknownEp.mkv', relativePath: '/剧集/Frieren.UnknownEp.mkv' }
          }
        ]
      }
    ],
    movies: [
      {
        id: 'tv-movie-1',
        matchKey: 'local|tv-movie-1',
        kind: 'movie',
        title: 'Bundled Movie',
        parsed: { query: 'Bundled Movie', isEpisode: false },
        seasons: [],
        video: { name: 'Bundled.Movie.mkv', relativePath: '/剧集/剧场版/Bundled.Movie.mkv' }
      }
    ]
  },
  {
    id: 'movie-1',
    matchKey: 'local|movie-1',
    kind: 'movie',
    title: 'Dune Part Two',
    parsed: { query: 'Dune Part Two', year: 2024, isEpisode: false },
    seasons: [],
    video: { name: 'Dune.Part.Two.2024.2160p.mkv', relativePath: '/电影/Dune.Part.Two.2024.2160p.mkv' }
  },
  {
    id: 'unrec-1',
    matchKey: 'local|unrec-1',
    kind: 'unrecognized-video',
    title: 'random_clip',
    parsed: { query: 'random_clip', isEpisode: false },
    seasons: [],
    video: { name: 'random_clip.mp4', relativePath: '/random_clip.mp4' }
  }
];
const localTitles = {
  'local|tv-1': '葬送的芙莉莲',
  'local|tv-movie-1': '芙莉莲剧场版',
  'local|movie-1': '沙丘2'
};
const serverGroups = [
  {
    id: 'srv-tv-1',
    matchKey: 'server|srv-tv-1',
    kind: 'tv',
    title: 'Andor',
    parsed: { query: 'Andor', isEpisode: true },
    seasons: [
      {
        season: 1,
        episodes: [
          {
            season: 1,
            episode: 4,
            folderPath: '/Shows/Andor',
            video: { name: 'Andor.S01E04.mkv', relativePath: '/Shows/Andor/Andor.S01E04.mkv' }
          }
        ]
      }
    ]
  },
  {
    id: 'srv-movie-root',
    matchKey: 'server|srv-movie-root',
    kind: 'movie',
    title: 'Root Movie',
    parsed: { query: 'Root Movie', isEpisode: false },
    seasons: [],
    video: { name: 'Movie.mkv', relativePath: '/Movie.mkv' }
  }
];
const serverTitles = {
  'server|srv-tv-1': '安多',
  'server|srv-movie-root': '根目录电影'
};

const lookup = buildPosterContinueTitleLookup([
  { rootId: localRoot, groupsJson: '{bad json', titlesJson: '{bad' },
  { rootId: localRoot, groupsJson: JSON.stringify(localGroups), titlesJson: JSON.stringify(localTitles) },
  // Duplicate unlocalized summary must NOT overwrite localized title
  {
    rootId: localRoot,
    groupsJson: JSON.stringify([{
      ...localGroups[0],
      movies: []
    }]),
    titlesJson: '{}'
  },
  { rootId: serverId, groupsJson: JSON.stringify(serverGroups), titlesJson: JSON.stringify(serverTitles) },
  { rootId: serverId, groupsJson: '[]', titlesJson: 'not-an-object' }
]);

// 3. resolveContinuePosterTitle: local URI (encoded & unencoded), network exact, prefix & suffix
const baseItem = {
  id: 'id-1',
  sourceKind: 'local',
  title: '[SubsPlease] Frieren - 03 (1080p).mkv',
  positionMs: 60000,
  durationMs: 180000,
  progress: 1 / 3,
  updatedAtMs: 100
};

const encodedUri = 'file://docs/storage/Users/currentUser/%E5%BD%B1%E8%A7%86/%E5%89%A7%E9%9B%86/Frieren.S01E03.1080p.mkv';
const resolvedEp = resolveContinuePosterTitle(lookup, { ...baseItem, localUri: encodedUri });
assert.deepEqual(resolvedEp, { workTitle: '葬送的芙莉莲（2023）', episodeCode: 'S01E03', isTv: true });

const resolvedSp = resolveContinuePosterTitle(lookup, {
  ...baseItem,
  localUri: 'file://docs/storage/Users/currentUser/%E5%BD%B1%E8%A7%86/%E5%89%A7%E9%9B%86/SP/SP01.mkv'
});
assert.deepEqual(resolvedSp, { workTitle: '葬送的芙莉莲（2023）', episodeCode: '特别篇 E01', isTv: true });

const resolvedNoSeason = resolveContinuePosterTitle(lookup, {
  ...baseItem,
  localUri: 'file://docs/storage/Users/currentUser/影视/剧集/Frieren.02.mkv'
});
assert.deepEqual(resolvedNoSeason, { workTitle: '葬送的芙莉莲（2023）', episodeCode: 'E02', isTv: true });

const resolvedNoEp = resolveContinuePosterTitle(lookup, {
  ...baseItem,
  localUri: 'file://docs/storage/Users/currentUser/影视/剧集/Frieren.UnknownEp.mkv'
});
assert.deepEqual(resolvedNoEp, { workTitle: '葬送的芙莉莲（2023）', episodeCode: '第 1 季', isTv: true });

const resolvedBundledMovie = resolveContinuePosterTitle(lookup, {
  ...baseItem,
  localUri: 'file://docs/storage/Users/currentUser/影视/剧集/剧场版/Bundled.Movie.mkv'
});
assert.deepEqual(resolvedBundledMovie, { workTitle: '芙莉莲剧场版', isTv: false });

const resolvedMovie = resolveContinuePosterTitle(lookup, {
  ...baseItem,
  localUri: 'file://docs/storage/Users/currentUser/影视/电影/Dune.Part.Two.2024.2160p.mkv'
});
assert.deepEqual(resolvedMovie, { workTitle: '沙丘2', isTv: false });

assert.equal(resolveContinuePosterTitle(lookup, {
  ...baseItem,
  localUri: 'file://docs/storage/Users/currentUser/影视/random_clip.mp4'
}), undefined, 'unrecognized video is not overridden');

assert.equal(resolveContinuePosterTitle(lookup, {
  ...baseItem,
  localUri: 'file://docs/other/missing.mkv'
}, (uri) => uri.endsWith('missing.mkv') ? { rootId: localRoot, relativePath: '/电影/Dune.Part.Two.2024.2160p.mkv' } : undefined)?.workTitle, '沙丘2');

const netExact = resolveContinuePosterTitle(lookup, {
  ...baseItem,
  sourceKind: 'webdav',
  serverId,
  networkPath: '/Shows/Andor/Andor.S01E04.mkv'
});
assert.deepEqual(netExact, { workTitle: '安多', episodeCode: 'S01E04', isTv: true });

const netSuffix = resolveContinuePosterTitle(lookup, {
  ...baseItem,
  sourceKind: 'smb',
  serverId,
  networkPath: '/dav/media/Shows/Andor/Andor.S01E04.mkv'
});
assert.deepEqual(netSuffix, { workTitle: '安多', episodeCode: 'S01E04', isTv: true });

// Guard against false positive matching unrelated /Other/Movie.mkv to root /Movie.mkv
assert.equal(resolveContinuePosterTitle(lookup, {
  ...baseItem,
  sourceKind: 'webdav',
  serverId,
  networkPath: '/Other/Movie.mkv'
}), undefined);

// Exact match for root movie when serverPrefix is provided
const netWithContext = {
  byKey: lookup.byKey,
  networkPaths: new Map([['k1', '/dav/Movie.mkv']]),
  serverPrefixes: new Map([[serverId, '/dav']])
};
assert.deepEqual(resolveContinuePosterTitle(netWithContext, {
  ...baseItem,
  sourceKind: 'webdav',
  serverId,
  networkKey: 'k1'
}), { workTitle: '根目录电影', isTv: false });

assert.equal(resolveContinuePosterTitle(EMPTY_POSTER_TITLE_LOOKUP, baseItem), undefined);

// 4. formatContinueEntryCaption
assert.deepEqual(formatContinueEntryCaption(baseItem, resolvedEp), {
  title: '葬送的芙莉莲（2023）',
  detail: 'S01E03 · 剩余 2:00'
});
assert.deepEqual(formatContinueEntryCaption({ ...baseItem, positionMs: 45000, durationMs: 0 }, resolvedEp), {
  title: '葬送的芙莉莲（2023）',
  detail: 'S01E03 · 已看 0:45'
});
assert.deepEqual(formatContinueEntryCaption(baseItem, resolvedMovie), {
  title: '沙丘2',
  detail: '剩余 2:00'
});

// MediaServer titles must not be destroyed by parseAnitomy
const msItem = {
  ...baseItem,
  sourceKind: 'jellyfin',
  title: 'Re:Zero - S01E03',
  mediaServerSubtitle: '第 3 话 零开始的异世界'
};
assert.deepEqual(formatContinueEntryCaption(msItem), {
  title: 'Re:Zero - S01E03',
  detail: '第 3 话 零开始的异世界 · 剩余 2:00'
});
assert.deepEqual(formatContinueEntryCaption({ ...msItem, title: '沙丘2', mediaServerSubtitle: '沙丘2' }), {
  title: '沙丘2',
  detail: '剩余 2:00'
});

// VOD titles must not be destroyed by parseAnitomy
const vodItem = {
  ...baseItem,
  sourceKind: 'vod',
  title: '86 -不存在的战区- · 第03集',
  vodRawTitle: '86 -不存在的战区-',
  vodEpisodeLabel: '第03集'
};
assert.deepEqual(formatContinueEntryCaption(vodItem), {
  title: '86 -不存在的战区-',
  detail: '第03集 · 剩余 2:00'
});

// Unmatched local/network/BT fall back identically to continueCaption
const unmatchedLocal = { ...baseItem, title: 'Example.Show.S02E03.1080p.mkv', positionMs: 35000, durationMs: 100000 };
assert.deepEqual(formatContinueEntryCaption(unmatchedLocal), continueCaption(unmatchedLocal.title, unmatchedLocal.positionMs, unmatchedLocal.durationMs));
const btItem = { ...baseItem, sourceKind: 'bt', title: 'Example.Show.S02E03.1080p.mkv', positionMs: 35000, durationMs: 100000 };
assert.deepEqual(formatContinueEntryCaption(btItem), continueCaption(btItem.title, btItem.positionMs, btItem.durationMs));

// 5. Wiring & privacy contracts
const entries = read('components/home/HomeEntries.ets');
assert.match(entries, /listAllPosterLayoutSummaries\(\)/);
assert.match(entries, /buildPosterContinueTitleLookup\(/);
assert.match(entries, /formatContinueEntryCaption\(item,\s*resolveContinuePosterTitle\(posterTitles,\s*item\)\)/);
assert.match(entries, /posterTitles === this\.lastPosterTitles/);

const home = read('pages/HomePage.ets');
const homeLines = home.split('\n').length;
assert.ok(homeLines < 640, `HomePage.ets must stay under 640 lines (got ${homeLines})`);
assert.match(home, /this\.posterTitles = result\.posterTitles;/);
assert.equal((home.match(/this\.sidebarCache\.continueItems\(this\.continueList\(\), this\.loader\.facts, this\.loader\.frames, this\.posterTitles\)/g) ?? []).length, 2);
assert.match(home, /resolveContinuePosterTitle\(this\.posterTitles,\s*item\)\?\.workTitle/);

const playback = read('components/home/HomePlayback.ets');
assert.match(playback, /localContinueRoute\([\s\S]*?resolvedWorkTitle\?: string\)/);
assert.match(playback, /openRemoteContinue\([\s\S]*?resolvedWorkTitle\?: string\)/);

const posterBridge = read('components/home/PosterDetailBridge.ets');
const aggBridge = read('components/bt/AggregateDetailBridge.ets');
assert.match(posterBridge, /export function formatEpisodeDisplayTitle\(/);
assert.match(aggBridge, /formatEpisodeDisplayTitle\(/);

const networkModel = read('data/NetworkProgressModel.ts');
assert.doesNotMatch(networkModel, /remotePath|networkPath/);
const networkStore = read('data/NetworkProgressStore.ets');
assert.doesNotMatch(networkStore, /store\.put\([^\n]*(?:remotePath|networkPath|locator|\.path)/);

console.log(`verify-continue-titles OK (HomePage.ets: ${homeLines} lines)`);
