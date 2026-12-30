import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { startMockVodServer } from './mock-vod-server.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');

function readEts(relPath) {
  return fs.readFileSync(path.join(rootDir, 'entry/src/main/ets', relPath), 'utf8');
}

const macCmsModel = await import('../entry/src/main/ets/media/MacCmsModel.ts');

async function fetchText(url, headers = {}) {
  const resp = await fetch(url, { headers });
  const text = await resp.text();
  return { status: resp.status, text };
}

async function run() {
  const mock = await startMockVodServer(0);
  try {
    // 1. Verify /mock/tvbox.json import & skip counts
    const manifestResp = await fetchText(`${mock.baseUrl}/mock/tvbox.json`);
    assert.equal(manifestResp.status, 200);
    const parsedManifest = macCmsModel.parseMacCmsSubscriptionJson(JSON.parse(manifestResp.text), 'mock-sub');
    assert.equal(parsedManifest.rules.length, 1, 'should import exactly 1 type:1 MacCMS rule');
    assert.equal(parsedManifest.rules[0].factoryId, 'maccms');
    assert.equal(parsedManifest.rules[0].name, '本地模拟苹果CMS');
    assert.equal(parsedManifest.skippedSites, 2, 'should skip type:3 spider and type:0 XML');
    assert.equal(parsedManifest.skippedLives, 2, 'should count skipped lives');

    const apiUrl = parsedManifest.rules[0].searchUrl;

    // 2. Verify ac=list health probe endpoint
    const listResp = await fetchText(`${apiUrl}?ac=list`);
    assert.equal(listResp.status, 200);
    const listJson = JSON.parse(listResp.text);
    assert.equal(listJson.code, 1);
    assert.ok(Array.isArray(listJson.list) && listJson.list.length === 1);

    // 3. Verify ac=videolist&wd=... search & direct-stream-first route sorting
    const searchUrl = macCmsModel.buildMacCmsSearchUrl(apiUrl, '测试番剧');
    assert.ok(searchUrl);
    const searchResp = await fetchText(searchUrl);
    assert.equal(searchResp.status, 200);
    const works = macCmsModel.parseMacCmsSearchResponse(searchResp.text, apiUrl);
    assert.equal(works.length, 1);
    assert.equal(works[0].vodId, '1001');
    assert.ok(works[0].title.includes('测试番剧'));

    const routes = macCmsModel.parseMacCmsPlayRoutes(
      works[0],
      parsedManifest.rules[0].id,
      parsedManifest.rules[0].name,
      apiUrl,
      { Referer: `${mock.baseUrl}/` }
    );
    assert.equal(routes.length, 2, 'should parse both direct m3u8 and share-page routes');
    assert.equal(routes[0].routeName, 'lzm3u8', 'direct m3u8 route must sort ahead of share-page route');
    assert.equal(routes[1].routeName, 'liangzi', 'share-page route must remain as fallback');

    const directCand = routes[0].episodes[0].streams[0];
    assert.ok(directCand.streamUrl && directCand.streamUrl.endsWith('/index.m3u8'));
    assert.equal(directCand.sourceKind, 'maccms');

    // 4. Verify direct m3u8 enforces Referer and succeeds with candidate headers
    const noRef = await fetchText(directCand.streamUrl);
    assert.equal(noRef.status, 403, 'direct m3u8 should reject missing Referer');
    const withRef = await fetchText(directCand.streamUrl, directCand.headers ?? {});
    assert.equal(withRef.status, 200, 'direct m3u8 should succeed with candidate Referer');
    assert.ok(withRef.text.includes('#EXTM3U'));

    // 5. Verify share-page fallback route points to /share/... and serves sniffable HTML
    const shareCand = routes[1].episodes[0].streams[0];
    assert.equal(shareCand.streamUrl, undefined);
    assert.ok(shareCand.pageUrl && shareCand.pageUrl.includes('/share/maccms-1001-e1'));
    const shareResp = await fetchText(shareCand.pageUrl);
    assert.equal(shareResp.status, 200);
    assert.ok(shareResp.text.includes('/redirect/maccms-1001-e1'));
  } finally {
    await mock.close();
  }

  // 6. Static contract checks for Phase 3 UI & service wiring
  const detailSrc = readEts('pages/AggregateDetailPage.ets');
  assert.match(detailSrc, /VodSourceService\.searchWebWorks\([\s\S]*?progressiveGroups\.push\(group\)/, 'AggregateDetailPage should wire progressive onGroupReady');
  assert.match(detailSrc, /directStreamUrl\.length > 0[\s\S]*?sanitizeVodStreamUrl\(/, 'resolveCandidatesWithRetry should fast-path direct streamUrl without ArkWebVideoSniffer');
  assert.match(detailSrc, /createLazySniffResolver[\s\S]*?directUrl\.length > 0[\s\S]*?sanitizeVodStreamUrl\(/, 'createLazySniffResolver should fast-path direct streamUrl');
  assert.match(detailSrc, /sourceKind:\s*rule\.factoryId === 'maccms' \? 'maccms' : 'web-selector'/, 'createAndPushWebVodLease should persist maccms sourceKind');

  const browseSrc = readEts('components/bt/BtBrowseContent.ets');
  assert.match(browseSrc, /appendGroupHits\(group\);\s*this\.webSearchHits = progressiveHits\.slice\(\);/, 'BtBrowseContent should progressively update webSearchHits');

  const homePlaybackSrc = readEts('components/home/HomePlayback.ets');
  assert.match(homePlaybackSrc, /if \(item\.vodSourceKind === 'maccms'\)\s*\{\s*await openMacCmsContinue\(/, 'HomePlayback should dispatch maccms continue watching');
  assert.match(homePlaybackSrc, /isOnlineRuleHttpPlaintext\(rule\)/, 'HomePlayback should never silently bypass plaintext HTTP confirmation');
  assert.match(homePlaybackSrc, /sanitizeVodStreamUrl\(rawStream,\s*false,\s*false\)/, 'HomePlayback should validate direct streamUrl before playback');

  const serviceSrc = readEts('media/VodSourceService.ets');
  assert.match(serviceSrc, /MAX_ROUTES_CACHE_ENTRIES:\s*number\s*=\s*256/, 'routesCache should have independent 256 cap');
  assert.match(serviceSrc, /MAX_MACCMS_PREWARM_PER_SITE:\s*number\s*=\s*5/, 'MacCMS prewarm per site should be capped');

  const clientSrc = readEts('media/MacCmsClient.ets');
  assert.match(clientSrc, /err\.code === 'TIMEOUT'/, 'MacCmsClient.fetchVodDetail should rethrow TIMEOUT without waiting for detail fallback');

  console.log('verify-vod-maccms-e2e: ALL PASSED');
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
