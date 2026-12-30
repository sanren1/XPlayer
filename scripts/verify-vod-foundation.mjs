import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import {
  buildOnlineEpisodeCards,
  classifySniffedMediaUrl,
  extractWrappedMediaUrl,
  groupOnlineMovieSources,
  isPrivateOrLoopbackHost,
  sanitizeVodHeaders,
  sanitizeVodStreamUrl
} from '../entry/src/main/ets/media/VodModel.ts';

const root = '../entry/src/main/ets/';
const read = (path) => readFileSync(new URL(root + path, import.meta.url), 'utf8');

const HTTPS = 'https' + '://';
const HTTP = 'http' + '://';

const vodModelHref = new URL(root + 'media/VodModel.ts', import.meta.url).href;
const vodLeaseSource = read('media/VodPlaybackLease.ets')
  .replace(/^import [^\n]+ from '\.\/MediaItem';\r?\n/gm, '')
  .replace(/^import [^\n]+ from '\.\/OpenedMediaSourceContract';\r?\n/gm, '')
  .replace(/\bVodProgressMeta,\s*/g, '')
  .replace(/\bVodStreamCandidate,\s*/g, '')
  .replace("'./VodModel'", JSON.stringify(vodModelHref));
const { VodPlaybackLeaseRegistry } = await import(
  'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(vodLeaseSource)).toString('base64')
);

test('sanitizeVodHeaders keeps only allowlisted headers and rejects CRLF/Cookie/Authorization', () => {
  assert.equal(sanitizeVodHeaders(undefined), undefined);
  assert.equal(sanitizeVodHeaders({}), undefined);
  assert.deepEqual(
    sanitizeVodHeaders({
      'referer': `${HTTPS}cdn.example.invalid/watch/1`,
      'User-Agent': 'XPlayer/1.0',
      'ORIGIN': `${HTTPS}cdn.example.invalid`,
      'Cookie': 'session=secret',
      'Authorization': 'Bearer tok',
      'X-Custom': 'drop-me',
      'Refer\r\ner': 'bad'
    }),
    {
      Referer: `${HTTPS}cdn.example.invalid/watch/1`,
      'User-Agent': 'XPlayer/1.0',
      Origin: `${HTTPS}cdn.example.invalid`
    }
  );
  assert.equal(sanitizeVodHeaders({ Referer: 'evil\r\nInjected: 1' }), undefined);
  assert.equal(sanitizeVodHeaders({ 'User-Agent': '   ' }), undefined);
  assert.equal(sanitizeVodHeaders({ 'User-Agent': 'a'.repeat(2049) }), undefined);
});

test('isPrivateOrLoopbackHost detects RFC1918, loopback, link-local, and IPv6 private hosts', () => {
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}127.0.0.1:8080/live.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}localhost/play.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}sub.localhost/play.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}10.0.0.5/video.mp4`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}192.168.1.2/video.mp4`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}172.16.0.1/video.mp4`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}172.31.255.254/video.mp4`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}169.254.169.254/latest`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}100.64.0.1/video.mp4`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}100.127.255.254/video.mp4`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTPS}100.63.255.254/video.mp4`), false);
  assert.equal(isPrivateOrLoopbackHost(`${HTTPS}100.128.0.1/video.mp4`), false);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}localhost./play.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}sub.localhost./play.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}2130706433/play.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}0x7f000001/play.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}0177.0.0.1/play.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}127.1/play.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}[::1]:8080/a.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}[0:0:0:0:0:0:0:0]/a.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}[::ffff:7f00:1]/a.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}[::ffff:c0a8:0101]/a.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTPS}[::ffff:8.8.8.8]/a.m3u8`), false);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}[fd12:3456::1]/a.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTP}[fe80::1]/a.m3u8`), true);
  assert.equal(isPrivateOrLoopbackHost(`${HTTPS}172.32.0.1/video.mp4`), false);
  assert.equal(isPrivateOrLoopbackHost(`${HTTPS}media.example.invalid/video.mp4`), false);
});

test('sanitizeVodStreamUrl enforces https default, allowHttp, allowPrivateHost, and blocks bad schemes', () => {
  const pubHttps = `${HTTPS}media.example.invalid/stream/index.m3u8`;
  const pubHttp = `${HTTP}media.example.invalid/stream/index.m3u8`;
  const lanHttp = `${HTTP}192.168.1.50/stream/index.m3u8`;

  assert.equal(sanitizeVodStreamUrl(pubHttps), pubHttps);
  assert.equal(sanitizeVodStreamUrl(pubHttp), undefined);
  assert.equal(sanitizeVodStreamUrl(pubHttp, true), pubHttp);
  assert.equal(sanitizeVodStreamUrl(lanHttp, true, false), undefined);
  assert.equal(sanitizeVodStreamUrl(lanHttp, true, true), lanHttp);
  assert.equal(sanitizeVodStreamUrl('file:///etc/passwd', true, true), undefined);
  assert.equal(sanitizeVodStreamUrl('javascript:alert(1)', true, true), undefined);
  assert.equal(sanitizeVodStreamUrl(`${HTTPS}media.example.invalid/a b.m3u8`), undefined);
  assert.equal(sanitizeVodStreamUrl(`${HTTPS}media.example.invalid/a\nb.m3u8`), undefined);
});

test('classifySniffedMediaUrl classifies video URLs, rejects wrapper pages, and extractWrappedMediaUrl extracts inner stream', () => {
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/v/index.m3u8?token=1`), 'hls');
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/play?type=m3u8&id=9`), 'hls');
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/play?format=m3u8&id=9`), 'hls');
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/play?ext=mp4&id=9`), 'mp4');
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/v/movie.mp4`), 'mp4');
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/v/movie.m4v`), 'mp4');
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/v/movie.mkv`), 'other');
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/hls/123`), 'other');
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/api/manifest`), undefined);
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/hls/config`), undefined);
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/hls/init`), undefined);
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/api/hls/123`), undefined);
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/v/seg001.ts`), undefined);
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/v/chunk.m4s`), undefined);
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/v/enc.key`), undefined);
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/app.js`), undefined);
  assert.equal(classifySniffedMediaUrl(`${HTTPS}cdn.example.invalid/poster.jpg`), undefined);
  assert.equal(classifySniffedMediaUrl('blob:https' + '://cdn.example.invalid/123'), undefined);

  const wrappedRaw = `${HTTPS}player.example.invalid/dp/?url=${HTTPS}cdn.example.invalid/v.m3u8`;
  const wrappedEncoded = `${HTTPS}player.example.invalid/dp/?v=${encodeURIComponent(`${HTTPS}cdn.example.invalid/ep1.mp4?token=abc`)}`;
  const wrappedDoubleEncoded = `${HTTPS}player.example.invalid/dp/?url=${encodeURIComponent(encodeURIComponent(`${HTTPS}cdn.example.invalid/ep2.m3u8?k=1`))}`;
  assert.equal(classifySniffedMediaUrl(wrappedRaw), undefined);
  assert.equal(classifySniffedMediaUrl(wrappedEncoded), undefined);
  assert.equal(classifySniffedMediaUrl(wrappedDoubleEncoded), undefined);
  assert.equal(extractWrappedMediaUrl(wrappedRaw), `${HTTPS}cdn.example.invalid/v.m3u8`);
  assert.equal(extractWrappedMediaUrl(wrappedEncoded), `${HTTPS}cdn.example.invalid/ep1.mp4?token=abc`);
  assert.equal(extractWrappedMediaUrl(wrappedDoubleEncoded), `${HTTPS}cdn.example.invalid/ep2.m3u8?k=1`);
  assert.equal(
    extractWrappedMediaUrl(`${HTTPS}player.example.invalid/dp/?src=${encodeURIComponent('blob:https://cdn.example.invalid/123')}`),
    undefined
  );
  assert.equal(
    extractWrappedMediaUrl(`${HTTPS}player.example.invalid/dp/?url=${encodeURIComponent(`${HTTPS}cdn.example.invalid/poster.jpg`)}`),
    undefined
  );
  assert.equal(extractWrappedMediaUrl(`${HTTPS}cdn.example.invalid/v/index.m3u8`), undefined);
});

test('buildOnlineEpisodeCards merges multi-line routes per source, handles meta/no-meta, and attaches Stremio', () => {
  const mkRoute = (id, sourceId, sourceName, routeName, workTitle, eps) => ({
    id,
    sourceId,
    sourceName,
    sourceKind: 'web-selector',
    routeName,
    workTitle,
    episodes: eps.map(([epNum, label, pageUrl], idx) => ({
      index: idx,
      episodeNumber: epNum,
      label,
      pageUrl,
      streams: [{
        id: `${id}|e${idx}`,
        sourceId,
        sourceName,
        sourceKind: 'web-selector',
        routeLabel: `${sourceName} · ${routeName}`,
        title: label,
        pageUrl,
        episodeNumber: epNum
      }]
    }))
  });

  const routes = [
    mkRoute('r1', 'src-a', '站点A', '线路1', '作品A', [
      [1, '第01集', `${HTTPS}a.example.invalid/ep1-l1`],
      [2, '第02集', `${HTTPS}a.example.invalid/ep2-l1`],
      [4, '第04集', `${HTTPS}a.example.invalid/ep4-l1`]
    ]),
    mkRoute('r2', 'src-a', '站点A', '线路2', '作品A', [
      [1, '第01集', `${HTTPS}a.example.invalid/ep1-l2`],
      [1, '第01集重复', `${HTTPS}a.example.invalid/ep1-l1`],
      [2, '第02集', `${HTTPS}a.example.invalid/ep2-l2`]
    ]),
    mkRoute('r3', 'src-b', '站点B', '线路1', '作品B', [
      [1, 'EP1', `${HTTPS}b.example.invalid/e1`]
    ])
  ];
  const stremioOpt = {
    sourceId: '__stremio__',
    sourceName: 'Stremio',
    sourceKind: 'stremio-http',
    workTitle: '在线直链',
    candidates: []
  };

  // With metadata skeleton: ep 1, 2, 3 (no web source), extra ep 4 appended
  const cardsWithMeta = buildOnlineEpisodeCards(
    [
      { episodeNumber: 1, title: '开篇' },
      { episodeNumber: 2, title: '转折' },
      { episodeNumber: 3, title: '高潮' }
    ],
    routes,
    stremioOpt
  );
  assert.equal(cardsWithMeta.length, 4);
  assert.deepEqual(cardsWithMeta.map((c) => c.episodeNumber), [1, 2, 3, 4]);
  assert.equal(cardsWithMeta[0].sources.length, 3); // src-a, src-b, stremio
  assert.equal(cardsWithMeta[0].sources[0].sourceId, 'src-a');
  assert.equal(cardsWithMeta[0].sources[0].candidates.length, 2); // deduped l1 + l2
  assert.equal(cardsWithMeta[0].sources[1].sourceId, 'src-b');
  assert.equal(cardsWithMeta[0].sources[2].sourceId, '__stremio__');
  assert.equal(cardsWithMeta[1].sources[0].candidates.length, 2);
  assert.equal(cardsWithMeta[2].sources.length, 1); // stremio only
  assert.equal(cardsWithMeta[3].episodeNumber, 4);
  assert.equal(cardsWithMeta[3].sources[0].sourceId, 'src-a');
  assert.equal(cardsWithMeta[3].sources[1].sourceId, '__stremio__');

  // Without metadata: merges all route episodes sorted ascending
  const cardsNoMeta = buildOnlineEpisodeCards([], routes);
  assert.deepEqual(cardsNoMeta.map((c) => c.episodeNumber), [1, 2, 4]);
  assert.equal(cardsNoMeta[0].sources.length, 2); // src-a, src-b
  assert.equal(cardsNoMeta[0].sources[0].candidates.length, 2);

  // Without metadata and with meta empty + no stremio + extra label-only episode
  const extraRoutes = [
    mkRoute('r4', 'src-c', '站点C', '线路1', '作品C', [
      [undefined, 'SP特别篇', `${HTTPS}c.example.invalid/sp`]
    ])
  ];
  const cardsWithExtra = buildOnlineEpisodeCards([], extraRoutes, stremioOpt);
  assert.equal(cardsWithExtra.length, 1);
  assert.equal(cardsWithExtra[0].episodeNumber, undefined);
  assert.equal(cardsWithExtra[0].sources.length, 1); // stremio NOT attached to non-positive-int episode
});

test('groupOnlineMovieSources aggregates multiple movie routes per source with deduplication', () => {
  const routes = [
    {
      id: 'm1',
      sourceId: 'src-a',
      sourceName: '站点A',
      sourceKind: 'web-selector',
      routeName: '线路1',
      workTitle: '测试电影',
      episodes: [{
        index: 0,
        label: 'HD中字',
        pageUrl: `${HTTPS}a.example.invalid/m-l1`,
        streams: [{
          id: 'm1|e0',
          sourceId: 'src-a',
          sourceName: '站点A',
          sourceKind: 'web-selector',
          routeLabel: '站点A · 线路1',
          title: 'HD中字',
          pageUrl: `${HTTPS}a.example.invalid/m-l1`
        }]
      }]
    },
    {
      id: 'm2',
      sourceId: 'src-a',
      sourceName: '站点A',
      sourceKind: 'web-selector',
      routeName: '线路2',
      workTitle: '测试电影',
      episodes: [
        {
          index: 0,
          label: '1080P',
          pageUrl: `${HTTPS}a.example.invalid/m-l2`,
          streams: [{
            id: 'm2|e0',
            sourceId: 'src-a',
            sourceName: '站点A',
            sourceKind: 'web-selector',
            routeLabel: '站点A · 线路2',
            title: '1080P',
            pageUrl: `${HTTPS}a.example.invalid/m-l2`
          }]
        },
        {
          index: 1,
          label: '重复线路',
          pageUrl: `${HTTPS}a.example.invalid/m-l1`,
          streams: [{
            id: 'm2|e1',
            sourceId: 'src-a',
            sourceName: '站点A',
            sourceKind: 'web-selector',
            routeLabel: '站点A · 线路2',
            title: '重复线路',
            pageUrl: `${HTTPS}a.example.invalid/m-l1`
          }]
        }
      ]
    },
    {
      id: 'm3',
      sourceId: 'src-b',
      sourceName: '站点B',
      sourceKind: 'web-selector',
      routeName: '主线',
      workTitle: '测试电影B',
      episodes: [{
        index: 0,
        label: '正片',
        pageUrl: `${HTTPS}b.example.invalid/m1`,
        streams: [{
          id: 'm3|e0',
          sourceId: 'src-b',
          sourceName: '站点B',
          sourceKind: 'web-selector',
          routeLabel: '站点B · 主线',
          title: '正片',
          pageUrl: `${HTTPS}b.example.invalid/m1`
        }]
      }]
    }
  ];

  const grouped = groupOnlineMovieSources(routes);
  assert.equal(grouped.length, 2);
  assert.equal(grouped[0].sourceId, 'src-a');
  assert.equal(grouped[0].candidates.length, 2);
  assert.equal(grouped[1].sourceId, 'src-b');
  assert.equal(grouped[1].candidates.length, 1);
});

test('VodPlaybackLeaseRegistry creates leases, resolves direct & lazy streams, switches alternatives, and closes cleanly', async () => {
  let resolveCalls = 0;
  const candidateA = {
    id: 'c1',
    sourceId: 'src-1',
    sourceName: 'Test Source',
    sourceKind: 'stremio-http',
    routeLabel: 'Line 1',
    title: 'EP 1',
    streamUrl: `${HTTPS}cdn.example.invalid/ep1.m3u8`,
    headers: {
      Referer: `${HTTPS}site.example.invalid/`,
      Cookie: 'should-strip'
    },
    format: 'hls'
  };
  const candidateB = {
    id: 'c2',
    sourceId: 'src-1',
    sourceName: 'Test Source',
    sourceKind: 'web-selector',
    routeLabel: 'Line 2',
    title: 'EP 1 Alt',
    pageUrl: `${HTTPS}site.example.invalid/watch/1`,
    format: 'mp4'
  };

  const handle = VodPlaybackLeaseRegistry.create(
    [{
      title: '测试剧集 - 第 1 集',
      episodeLabel: '第 1 集',
      alternatives: [candidateA, candidateB],
      resolveStream: async (candidate) => {
        resolveCalls += 1;
        assert.equal(candidate.id, 'c2');
        return {
          ...candidate,
          streamUrl: `${HTTPS}cdn.example.invalid/ep1-alt.mp4`,
          headers: { 'User-Agent': 'XPlayer/1.0' }
        };
      }
    }],
    0,
    {
      workKey: 'tmdb:1',
      sourceId: 'src-1',
      sourceName: 'Test Source',
      sourceKind: 'stremio-http',
      title: '测试剧集',
      episodeLabel: '第 1 集',
      mediaCategory: 'tv'
    }
  );

  const item = handle.playlist[handle.initialIndex];
  const itemUri = item.uri;
  assert.equal(VodPlaybackLeaseRegistry.isLeaseUri(itemUri), true);
  assert.equal(VodPlaybackLeaseRegistry.leaseIdOf(itemUri), handle.leaseId);
  assert.equal(VodPlaybackLeaseRegistry.alternativesOf(itemUri).length, 2);
  assert.equal(VodPlaybackLeaseRegistry.activeCandidateOf(itemUri)?.id, 'c1');
  assert.equal(VodPlaybackLeaseRegistry.progressMetaOf(itemUri)?.workKey, 'tmdb:1');

  const opened1 = await VodPlaybackLeaseRegistry.resolve(item);
  assert.equal(opened1.media.uri, `${HTTPS}cdn.example.invalid/ep1.m3u8`);
  assert.deepEqual(opened1.httpHeaders, { Referer: `${HTTPS}site.example.invalid/` });
  assert.equal(resolveCalls, 0);

  const next = VodPlaybackLeaseRegistry.nextAlternativeOf(itemUri);
  assert.equal(next?.id, 'c2');
  assert.equal(VodPlaybackLeaseRegistry.setActiveCandidate(itemUri, 'c2'), true);

  const opened2 = await VodPlaybackLeaseRegistry.resolve(item);
  assert.equal(opened2.media.uri, `${HTTPS}cdn.example.invalid/ep1-alt.mp4`);
  assert.deepEqual(opened2.httpHeaders, { 'User-Agent': 'XPlayer/1.0' });
  assert.equal(resolveCalls, 1);

  await VodPlaybackLeaseRegistry.releaseSource(opened2);
  await VodPlaybackLeaseRegistry.close(handle.leaseId);
  assert.equal(VodPlaybackLeaseRegistry.alternativesOf(itemUri).length, 0);
  await assert.rejects(
    VodPlaybackLeaseRegistry.resolve(item),
    /VOD_LEASE_/
  );

  // Per-candidate allowHttp/allowPrivateHost callbacks and superseded candidate guard
  let resolveDeferred;
  const candHttp = {
    id: 'ch1',
    sourceId: 'src-http',
    sourceName: 'HTTP Src',
    sourceKind: 'web-selector',
    routeLabel: 'L1',
    title: 'EP 1',
    streamUrl: `${HTTP}cdn.example.invalid/ep1.m3u8`,
    format: 'hls'
  };
  const candLazy = {
    id: 'cl1',
    sourceId: 'src-lazy',
    sourceName: 'Lazy Src',
    sourceKind: 'web-selector',
    routeLabel: 'L2',
    title: 'EP 1',
    pageUrl: `${HTTPS}site.example.invalid/watch/1`
  };
  const candNext = {
    id: 'cl2',
    sourceId: 'src-lazy',
    sourceName: 'Lazy Src',
    sourceKind: 'web-selector',
    routeLabel: 'L3',
    title: 'EP 1',
    streamUrl: `${HTTPS}cdn.example.invalid/ep1-next.m3u8`,
    format: 'hls'
  };
  const handlePerCand = VodPlaybackLeaseRegistry.create(
    [{
      title: 'Per-candidate test',
      alternatives: [candHttp, candLazy, candNext],
      allowHttpForCandidate: (c) => c.sourceId === 'src-http',
      allowPrivateHostForCandidate: () => false,
      resolveStream: () => new Promise((r) => { resolveDeferred = r; })
    }],
    0
  );
  const perCandItem = handlePerCand.playlist[0];
  const openedHttp = await VodPlaybackLeaseRegistry.resolve(perCandItem);
  assert.equal(openedHttp.media.uri, `${HTTP}cdn.example.invalid/ep1.m3u8`);
  VodPlaybackLeaseRegistry.releaseSource(openedHttp);

  assert.equal(VodPlaybackLeaseRegistry.setActiveCandidate(perCandItem.uri, 'cl1'), true);
  const pendingResolve = VodPlaybackLeaseRegistry.resolve(perCandItem);
  assert.equal(VodPlaybackLeaseRegistry.setActiveCandidate(perCandItem.uri, 'cl2'), true);
  resolveDeferred({ ...candLazy, streamUrl: `${HTTPS}cdn.example.invalid/stale.m3u8`, format: 'hls' });
  await assert.rejects(pendingResolve, /VOD_CANDIDATE_SUPERSEDED/);
  VodPlaybackLeaseRegistry.close(handlePerCand.leaseId);
});

test('OpenedMediaSourceContract, AvPlayerEngine, and MpvPlayerEngine wire native HTTP headers safely', () => {
  const contract = read('media/OpenedMediaSourceContract.ets');
  assert.match(contract, /readonly httpHeaders\?: Record<string, string>;/);

  const av = read('player/AvPlayerEngine.ets');
  assert.match(av, /source\.httpHeaders !== undefined && Object\.keys\(source\.httpHeaders\)\.length > 0/);
  assert.match(av, /media\.createMediaSourceWithUrl\(source\.media\.uri, source\.httpHeaders\)/);
  assert.match(av, /await player\.setMediaSource\(mediaSource\)/);

  const mpv = read('player/MpvPlayerEngine.ets');
  assert.match(mpv, /http_persistent=1/);
  assert.match(mpv, /multiple_requests=1/);
  assert.match(mpv, /cache-pause-wait/);
  assert.match(mpv, /network-timeout/);
  assert.match(mpv, /this\.setMpvProperty\('demuxer-lavf-o', 'allowed_extensions=ALL,extension_picky=0,http_persistent=1,multiple_requests=1'\);/);
  assert.match(mpv, /this\.setMpvProperty\('demuxer-lavf-o', ''\);/);
  assert.match(mpv, /lowerKey === 'user-agent'/);
  assert.match(mpv, /lowerKey === 'referer'/);
  assert.match(mpv, /!value\.includes\(','\)/);
  assert.match(mpv, /this\.setMpvProperty\('user-agent', userAgent\);/);
  assert.match(mpv, /this\.setMpvProperty\('referrer', referrer\);/);
  assert.match(mpv, /this\.setMpvProperty\('http-header-fields', ''\);/);
  assert.match(mpv, /this\.player\.open\(new Media\(uri\), false\);/);
  assert.match(mpv, /let httpHeaders: Map<string, string> \| undefined = undefined;/);
  assert.match(mpv, /new Media\(uri, \{ start: startSec, httpHeaders \}\)/);
  assert.match(mpv, /new Media\(uri, \{ httpHeaders \}\)/);
});

test('LocalMediaSourceResolver, PlayerPage, and HomePlayback integrate VodPlaybackLeaseRegistry without breaking invariants', () => {
  const resolver = read('player/LocalMediaSourceResolver.ets');
  assert.match(resolver, /VodPlaybackLeaseRegistry\.isLeaseUri\(media\.uri\)/);
  assert.match(resolver, /VodPlaybackLeaseRegistry\.resolve\(media\)/);
  assert.match(resolver, /VodPlaybackLeaseRegistry\.releaseSource\(source\)/);
  assert.match(resolver, /openPickedMediaSource\(media\.uri\)/);

  const page = read('pages/PlayerPage.ets');
  assert.match(page, /import \{ VodPlaybackLeaseRegistry \} from '\.\.\/media\/VodPlaybackLease';/);
  assert.match(page, /VodPlaybackLeaseRegistry\.leaseIdOf\(media\.uri\)/);
  assert.match(page, /VodPlaybackLeaseRegistry\.close\(vodLeaseId\)/);
  assert.match(page, /VodPlaybackLeaseRegistry\.isLeaseUri\(media\.uri\)/);
  assert.match(page, /VodPlaybackLeaseRegistry\.isLeaseUri\(state\.media\.uri\)/);
  assert.match(page, /VodPlaybackLeaseRegistry\.leaseIdOf\(eUri\) !== vodLeaseId/);
  assert.match(page, /VodPlaybackLeaseRegistry\.isLeaseUri\(uri\)/);
  const releaseCalls = page.match(/this\.releaseNetworkLease\(\)/g) ?? [];
  assert.equal(releaseCalls.length, 1);

  const homePlayback = read('components/home/HomePlayback.ets');
  assert.match(homePlayback, /import \{[^}]*\bVodPlaybackLeaseRegistry\b[^}]*\} from '\.\.\/\.\.\/media\/VodPlaybackLease';/);
  assert.match(homePlayback, /else if \(VodPlaybackLeaseRegistry\.isLeaseUri\(route\.media\.uri\)\) \{\s*await VodPlaybackLeaseRegistry\.close\(leaseId\);/);
});
