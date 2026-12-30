import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const macCmsModel = await import(new URL('../entry/src/main/ets/media/MacCmsModel.ts', import.meta.url));

// 1. Static security & contract checks for MacCmsClient.ets
const clientSrc = fs.readFileSync(path.join(root, 'entry/src/main/ets/media/MacCmsClient.ets'), 'utf8');
assert.ok(clientSrc.includes('maxRedirects: 0'), 'MacCmsClient must disable automatic redirects');
assert.ok(clientSrc.includes('MAX_REDIRECTS: number = 5'), 'MacCmsClient must cap manual redirects at 5');
assert.ok(clientSrc.includes('DEFAULT_TIMEOUT_MS: number = 8000'), 'MacCmsClient default timeout must be 8s');
assert.ok(clientSrc.includes('MAX_JSON_BYTES: number = 2 * 1024 * 1024'), 'MacCmsClient max response size must be 2MB');
assert.ok(clientSrc.includes('HTTP_CONFIRM_REQUIRED'), 'MacCmsClient must gate unconfirmed http://');
assert.ok(clientSrc.includes('isPrivateOrLoopbackHost'), 'MacCmsClient must block private/loopback hosts by default');
assert.ok(clientSrc.includes('sanitizeVodHeaders'), 'MacCmsClient must allowlist headers only');
assert.ok(clientSrc.includes('Promise.race'), 'MacCmsClient must enforce Promise.race timeout/cancel');
assert.ok(clientSrc.includes('clearTimeout(timer)'), 'MacCmsClient must clear timeout in finally');
assert.ok(clientSrc.includes("buildMacCmsDetailUrl(apiUrl, vodId, 'videolist')"), 'fetchVodDetail must try videolist first');
assert.ok(clientSrc.includes("buildMacCmsDetailUrl(apiUrl, vodId, 'detail')"), 'fetchVodDetail must fall back to detail');

// Zero URL/header leakage in recordDiagnostic calls
const diagMatches = clientSrc.match(/recordDiagnostic\(\{[\s\S]*?\}\)/g) ?? [];
assert.ok(diagMatches.length >= 2, 'MacCmsClient should record network diagnostics');
for (const block of diagMatches) {
  assert.ok(!/currentUrl|rawUrl|apiUrl|headers|location/i.test(block), `Diagnostic log must not leak URLs or headers: ${block}`);
}

// 2. Static contract checks for VodSourceService.ets
const serviceSrc = fs.readFileSync(path.join(root, 'entry/src/main/ets/media/VodSourceService.ets'), 'utf8');
assert.ok(serviceSrc.includes('activeMacCmsRules(category)'), 'VodSourceService must query activeMacCmsRules');
assert.ok(serviceSrc.includes('onGroupReady?: (group: VodWebSourceMatchGroup) => void'), 'searchWebWorks must support progressive onGroupReady callback');
assert.ok(serviceSrc.includes('shouldCancel?: () => boolean'), 'searchWebWorks must support shouldCancel');
assert.ok(serviceSrc.includes('MacCmsClient.searchVod'), 'VodSourceService must search MacCMS via MacCmsClient');
assert.ok(serviceSrc.includes('MacCmsClient.fetchVodDetail'), 'VodSourceService must load MacCMS detail via MacCmsClient');
assert.ok(serviceSrc.includes('parseMacCmsPlayRoutes'), 'VodSourceService must prewarm/parse MacCMS routes');
assert.ok(/VodSourceService\.routesCache,\s*routeCacheKey/.test(serviceSrc), 'VodSourceService must prewarm routesCache from videolist search');
assert.ok(serviceSrc.includes('succeededCount += 1'), 'VodSourceService must preserve succeededCount tracking');
assert.ok(serviceSrc.includes('isOnlineRuleHttpPlaintext'), 'VodSourceService must export isOnlineRuleHttpPlaintext');

// 3. Live local HTTP mock test: search -> videolist prewarm + videolist->detail fallback -> route generation
const HTTP = 'http' + '://';
const LOOPBACK = '127.0.0.1';
const requestsSeen = [];

const server = http.createServer((req, res) => {
  const reqUrl = new URL(req.url ?? '/', `${HTTP}${LOOPBACK}`);
  const ac = reqUrl.searchParams.get('ac');
  const wd = reqUrl.searchParams.get('wd');
  const ids = reqUrl.searchParams.get('ids');
  requestsSeen.push({ ac, wd, ids });

  res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
  if (ac === 'videolist' && wd) {
    res.end(JSON.stringify({
      code: 1,
      list: [
        {
          vod_id: 101,
          vod_name: '测试剧集 S01',
          vod_play_from: 'shareweb$$$lzm3u8',
          vod_play_note: '$$$',
          vod_play_url: `第1集$${HTTP}${LOOPBACK}/share/101-1$$$第1集$${HTTP}${LOOPBACK}/hls/101-1.m3u8`
        },
        {
          vod_id: 202,
          vod_name: '需降级详情剧集',
          vod_play_from: '',
          vod_play_note: '',
          vod_play_url: ''
        }
      ]
    }));
    return;
  }
  if (ac === 'videolist' && ids === '202') {
    // Missing vod_play_url -> triggers detail fallback
    res.end(JSON.stringify({
      code: 1,
      list: [{ vod_id: 202, vod_name: '需降级详情剧集', vod_play_url: '' }]
    }));
    return;
  }
  if (ac === 'detail' && ids === '202') {
    res.end(JSON.stringify({
      code: 1,
      list: [
        {
          vod_id: 202,
          vod_name: '需降级详情剧集',
          vod_play_from: 'kkm3u8',
          vod_play_note: '$$$',
          vod_play_url: `第1集$${HTTP}${LOOPBACK}/hls/202-1.m3u8#第2集$${HTTP}${LOOPBACK}/hls/202-2.m3u8`
        }
      ]
    }));
    return;
  }
  res.end(JSON.stringify({ code: 1, list: [] }));
});

await new Promise((resolve) => server.listen(0, LOOPBACK, resolve));
try {
  const port = server.address().port;
  const apiUrl = `${HTTP}${LOOPBACK}:${port}/api.php/provide/vod`;

  // Search flow (videolist returns inline playUrl for 101, empty for 202)
  const searchUrl = macCmsModel.buildMacCmsSearchUrl(apiUrl, '测试');
  const searchText = await (await fetch(searchUrl)).text();
  const works = macCmsModel.parseMacCmsSearchResponse(searchText, apiUrl);
  assert.equal(works.length, 2);
  assert.ok(works[0].playUrl.length > 0, 'work 101 should carry inline playUrl for prewarm');
  const prewarmedRoutes = macCmsModel.parseMacCmsPlayRoutes(works[0], 'rule:1', 'Mock源', apiUrl);
  assert.equal(prewarmedRoutes.length, 2);
  assert.equal(prewarmedRoutes[0].routeName, 'lzm3u8', 'direct stream route must be sorted first');
  assert.ok(prewarmedRoutes[0].episodes[0].streams[0].streamUrl.endsWith('.m3u8'));

  // Detail fallback flow for work 202: videolist empty -> detail returns routes
  const primaryDetailUrl = macCmsModel.buildMacCmsDetailUrl(apiUrl, '202', 'videolist');
  const primaryDetailWorks = macCmsModel.parseMacCmsDetailResponse(await (await fetch(primaryDetailUrl)).text(), apiUrl);
  assert.equal(primaryDetailWorks[0].playUrl, '');

  const fallbackDetailUrl = macCmsModel.buildMacCmsDetailUrl(apiUrl, '202', 'detail');
  const fallbackDetailWorks = macCmsModel.parseMacCmsDetailResponse(await (await fetch(fallbackDetailUrl)).text(), apiUrl);
  const fallbackRoutes = macCmsModel.parseMacCmsPlayRoutes(fallbackDetailWorks[0], 'rule:1', 'Mock源', apiUrl);
  assert.equal(fallbackRoutes.length, 1);
  assert.equal(fallbackRoutes[0].episodes.length, 2);
  assert.equal(fallbackRoutes[0].episodes[1].episodeNumber, 2);
  assert.ok(requestsSeen.some((r) => r.ac === 'detail' && r.ids === '202'));
} finally {
  server.close();
}

console.log('verify-vod-maccms-service: ALL PASSED');
