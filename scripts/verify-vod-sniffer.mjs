import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
  normalizeWebSelectorRule,
  parseWebDetailHtml,
  parseWebSearchHtml,
  scoreWorkTitleMatch
} from '../entry/src/main/ets/media/WebSelectorModel.ts';
import { parseStremioHttpStreams } from '../entry/src/main/ets/media/BtStremioModel.ts';
import { startMockVodServer } from './mock-vod-server.mjs';

const read = (rel) => readFileSync(new URL('../' + rel, import.meta.url), 'utf8');

test('ArkWebVideoSniffer static safety and lifecycle contracts', () => {
  const src = read('entry/src/main/ets/components/vod/ArkWebVideoSniffer.ets');
  assert.match(src, /incognitoMode:\s*true/);
  assert.match(src, /setAudioMuted\(true\)/);
  assert.match(src, /\.onLoadIntercept\(/);
  assert.match(src, /\.onInterceptRequest\(/);
  assert.match(src, /sanitizeVodHeaders/);
  assert.match(src, /sanitizeVodStreamUrl/);
  assert.match(src, /classifySniffedMediaUrl/);
  assert.match(src, /VOD_SNIFF_TIMEOUT/);
  assert.match(src, /aboutToDisappear\(\)/);
  assert.match(src, /this\.controller\.stop\(\)/);
  assert.match(src, /DOM_FALLBACK_DELAY_MS:\s*number\s*=\s*1500/);
  assert.match(src, /JS_REPORT_DEFER_MS/);
  assert.match(src, /\.mediaPlayGestureAccess\(false\)/);
  assert.match(src, /DEFAULT_BROWSER_UA/);
  assert.match(src, /\.javaScriptProxy\(/);
  assert.match(src, /\.runJavaScriptOnDocumentStart\(/);
  assert.match(src, /\.onResourceLoad\(/);
  assert.match(src, /player_aaaa/);
  assert.match(src, /extractWrappedMediaUrl/);
  assert.match(src, /this\.controller\.loadUrl\(targetUrl\)/);
  assert.match(src, /onErrorReceive/);
  assert.match(src, /recordDiagnostic/);
  assert.match(src, /private navigationEpoch:\s*number\s*=\s*0/);
  assert.match(src, /sniffFormatPriority/);
  assert.match(src, /resolveRelativeHttpUrl/);
  assert.match(src, /isPrivateOrLoopbackHost/);
  assert.match(src, /deleteJavaScriptRegister\('__xplayerSniff'\)/);
  assert.match(src, /setTimeout\(\(\): void => \{[\s\S]*?this\.stopController\(\);[\s\S]*?this\.onResolved\(requestId, result\);/);
  assert.doesNotMatch(src, /console\./);
  assert.doesNotMatch(src, /hilog\./);
});

test('WebSelectorClient enforces HTTP plaintext guard and avoids URL logging', () => {
  const src = read('entry/src/main/ets/media/WebSelectorClient.ets');
  assert.match(src, /VOD_HTTP_CONFIRM_REQUIRED/);
  assert.match(src, /VOD_WEB_HTTP_ERROR/);
  assert.match(src, /maxLimit:\s*MAX_HTML_BYTES/);
  assert.match(src, /const MAX_HTML_BYTES:\s*number\s*=\s*2 \* 1024 \* 1024/);
  assert.match(src, /maxRedirects:\s*0/);
  assert.match(src, /const MAX_REDIRECTS:\s*number\s*=\s*5/);
  assert.match(src, /allowPrivateHost\?: boolean;/);
  assert.match(src, /isPrivateOrLoopbackHost/);
  assert.match(src, /resolveRelativeHttpUrl/);
  assert.match(src, /if \(statusCode === 303\)/);
  assert.match(src, /usingCache:\s*false/);
  assert.match(src, /application\/x-www-form-urlencoded; charset=UTF-8/);
  assert.match(src, /sanitizeVodHeaders/);
  assert.match(src, /DEFAULT_BROWSER_UA/);
  assert.match(src, /DEFAULT_ACCEPT/);
  assert.match(src, /DEFAULT_ACCEPT_LANGUAGE/);
  assert.match(src, /export class WebSelectorError extends Error/);
  assert.match(src, /readonly httpStatus\?: number;/);
  assert.match(src, /registerCancel\?: \(cancel: \(\) => void\) => \(\) => void;/);
  assert.match(src, /shouldCancel\?: \(\) => boolean;/);
  assert.match(src, /VOD_WEB_CANCELLED/);
  assert.match(src, /'CANCELLED'/);
  assert.match(src, /recordDiagnostic/);
  assert.doesNotMatch(src, /BtHttp/);
  assert.doesNotMatch(src, /console\./);
  assert.doesNotMatch(src, /hilog\./);
});

test('SourceProbeService exists, supports all rule kinds, and never logs URLs', () => {
  const probe = read('entry/src/main/ets/media/SourceProbeService.ets');
  assert.match(probe, /export interface SourceProbeResult/);
  assert.match(probe, /static probeRule\(/);
  assert.match(probe, /static async probeRules\(/);
  assert.match(probe, /static cancelActiveProbes\(\): void/);
  assert.match(probe, /function looksLikeHtmlResponse\(/);
  assert.match(probe, /function parseJsonOrFail\(/);
  assert.match(probe, /import \{ isWebRuleHttpPlaintext, withDefaultReferer \} from '\.\/VodSourceService';/);
  assert.doesNotMatch(probe, /function withDefaultReferer\(/);
  assert.match(probe, /registerCancel:/);
  assert.match(probe, /shouldCancel/);
  assert.match(probe, /probeWebSelector/);
  assert.match(probe, /probeStremio/);
  assert.match(probe, /probeRss/);
  assert.match(probe, /probeJson/);
  assert.match(probe, /maxRedirects:\s*0/);
  assert.match(probe, /PROBE_MAX_REDIRECTS:\s*number\s*=\s*5/);
  assert.match(probe, /isPrivateOrLoopbackHost/);
  assert.doesNotMatch(probe, /console\./);
  assert.doesNotMatch(probe, /hilog\./);
  assert.doesNotMatch(probe, /recordDiagnostic/);
});

test('VodSourceService uses 8-way concurrency and safe cache keys', () => {
  const src = read('entry/src/main/ets/media/VodSourceService.ets');
  assert.match(src, /const WEB_SOURCE_CONCURRENCY:\s*number\s*=\s*8/);
  assert.match(src, /activeWebSelectorRules\(category\)/);
  assert.match(src, /\$\{rule\.id\}\|\$\{rule\.searchUrl\}\|/);
  assert.match(src, /ruleContentSignature\(rule\)/);
  assert.match(src, /allowPrivateHost/);
  assert.match(src, /\|h:\$\{allowHttp \? '1' : '0'\}/);
  assert.match(src, /isWebRuleHttpPlaintext/);
  assert.match(src, /pendingHttpRules/);
  assert.match(src, /scoreWorkTitleMatch/);
  assert.match(src, /parseWebDetailHtml/);
});

test('AggregateDetailPage and PlayerPage integrate Phase 4 sniffer contracts cleanly', () => {
  const detail = read('entry/src/main/ets/pages/AggregateDetailPage.ets');
  assert.match(detail, /hasEnabledOnlineVodSources\(this\.work\.category\)/);
  assert.match(detail, /ArkWebVideoSniffer/);
  const sheetStart = detail.indexOf('struct OnlineEpisodeSourcesSheet');
  const sheetEnd = detail.indexOf('@Entry', sheetStart);
  const sheetSlice = detail.slice(sheetStart, sheetEnd);
  assert.doesNotMatch(sheetSlice, /切换条目/);
  assert.match(detail, /HTTP 明文连接确认/);
  assert.match(detail, /正在解析播放地址…/);
  assert.match(detail, /cancelActiveSniff/);
  assert.match(detail, /OnlineEpisodeSourcesSheet/);
  assert.match(detail, /buildOnlineEpisodeCards/);
  assert.match(detail, /groupOnlineMovieSources/);
  assert.match(detail, /resolveCandidatesWithRetry/);
  assert.match(detail, /createLazySniffResolver/);
  assert.match(detail, /sys\.symbol\.play_circle_fill/);
  assert.doesNotMatch(detail, /\.border\(/);
  assert.doesNotMatch(detail, /sys\.symbol\.play_circle\)/);

  const player = read('entry/src/main/ets/pages/PlayerPage.ets');
  assert.match(player, /VodPlaybackLeaseRegistry\.registerActiveSniffer/);
  assert.match(player, /VodPlaybackLeaseRegistry\.unregisterActiveSniffer/);
  assert.match(player, /vodAutoRetrying/);
  assert.match(player, /ArkWebVideoSniffer/);
  const releaseCalls = player.match(/this\.releaseNetworkLease\(\)/g) ?? [];
  assert.equal(releaseCalls.length, 1);
  assert.doesNotMatch(player, /console\./);
  assert.doesNotMatch(player, /hilog\./);
  assert.doesNotMatch(player, /JSON\.stringify/);
  assert.doesNotMatch(player, /localStorage/);
  assert.doesNotMatch(player, /filePath/);
  assert.doesNotMatch(player, /decodeURIComponent/);
  assert.doesNotMatch(player, /uri\.split/);
  assert.doesNotMatch(player, /\.switchEngine\(/);

  const lease = read('entry/src/main/ets/media/VodPlaybackLease.ets');
  assert.match(lease, /registerActiveSniffer/);
  assert.match(lease, /unregisterActiveSniffer/);
  assert.match(lease, /sniffWithActiveSniffer/);
});

test('Mock VOD server end-to-end: search, detail, ad filtering, Referer gate, redirect, and Stremio HTTP', async () => {
  const sampleManifest = JSON.parse(read('docs/design/xplayer-vod-sources-sample.json'));
  const mockEntry = sampleManifest.sources.find((s) => s.id === 'sample-local-mock-vod');
  assert.ok(mockEntry !== undefined, 'sample-local-mock-vod must exist in sample manifest');

  const srv = await startMockVodServer(0);
  try {
    const rewrittenRule = normalizeWebSelectorRule({
      ...mockEntry.webRule,
      baseURL: srv.baseUrl,
      searchURL: `${srv.baseUrl}/search?q=@keyword`
    });
    assert.ok(rewrittenRule !== undefined);

    // 1. Search page parsing & season ranking
    const searchRes = await fetch(`${srv.baseUrl}/search?q=${encodeURIComponent('示例番剧')}`);
    assert.equal(searchRes.status, 200);
    const searchHtml = await searchRes.text();
    const works = parseWebSearchHtml(searchHtml, rewrittenRule);
    assert.equal(works.length, 3);
    const s2Score = scoreWorkTitleMatch(works[1].title, ['示例番剧'], 2);
    const s1Score = scoreWorkTitleMatch(works[0].title, ['示例番剧'], 2);
    assert.ok(s2Score > s1Score, `Expected S2 score (${s2Score}) > S1 score (${s1Score})`);

    // 2. Detail page parsing & .ad filtering
    const detailUrl = works[0].detailUrl;
    const detailRes = await fetch(detailUrl);
    assert.equal(detailRes.status, 200);
    const detailHtml = await detailRes.text();
    const roads = parseWebDetailHtml(detailHtml, detailUrl, rewrittenRule);
    assert.equal(roads.length, 2);
    assert.equal(roads[0].episodes.length, 3);
    assert.equal(roads[1].episodes.length, 2);
    assert.ok(roads.every((r) => r.episodes.every((ep) => !ep.url.includes('/ad/'))));

    // 3. Play page + 302 redirect
    const playRes = await fetch(roads[0].episodes[0].url);
    assert.equal(playRes.status, 200);
    const playHtml = await playRes.text();
    assert.match(playHtml, /\/redirect\/demo-s1-r1-e1/);

    const redirectRes = await fetch(`${srv.baseUrl}/redirect/demo-s1-r1-e1`, { redirect: 'manual' });
    assert.equal(redirectRes.status, 302);
    assert.equal(redirectRes.headers.get('location'), '/stream/demo-s1-r1-e1/index.m3u8');

    // 4. Stream Referer check
    const m3u8NoRef = await fetch(`${srv.baseUrl}/stream/demo-s1-r1-e1/index.m3u8`);
    assert.equal(m3u8NoRef.status, 403);
    const m3u8WithRef = await fetch(`${srv.baseUrl}/stream/demo-s1-r1-e1/index.m3u8`, {
      headers: { Referer: `${srv.baseUrl}/play/demo-s1-r1-e1` }
    });
    assert.equal(m3u8WithRef.status, 200);
    const m3u8Text = await m3u8WithRef.text();
    assert.match(m3u8Text, /^#EXTM3U/);
    assert.match(m3u8Text, /seg0\.ts/);

    const tsNoRef = await fetch(`${srv.baseUrl}/stream/demo-s1-r1-e1/seg0.ts`);
    assert.equal(tsNoRef.status, 403);
    const tsWithRef = await fetch(`${srv.baseUrl}/stream/demo-s1-r1-e1/seg0.ts`, {
      headers: { Referer: `${srv.baseUrl}/play/demo-s1-r1-e1` }
    });
    assert.equal(tsWithRef.status, 200);
    const tsBuf = new Uint8Array(await tsWithRef.arrayBuffer());
    assert.ok(tsBuf.length > 0 && tsBuf.length % 188 === 0);
    assert.equal(tsBuf[0], 0x47);

    // 5. Stremio HTTP endpoints
    const movieRes = await fetch(`${srv.baseUrl}/stremio/stream/movie/tt0111161.json`);
    assert.equal(movieRes.status, 200);
    const movieStreams = parseStremioHttpStreams(await movieRes.text(), 'mock-stremio', 'MockStremio');
    assert.equal(movieStreams.length, 1);
    assert.equal(movieStreams[0].format, 'hls');
    assert.equal(movieStreams[0].headers?.Referer, 'https://cdn.example.invalid/');
    assert.equal(movieStreams[0].subtitles?.length, 1);

    const seriesRes = await fetch(`${srv.baseUrl}/stremio/stream/series/tt0944947:1:1.json`);
    assert.equal(seriesRes.status, 200);
    const seriesStreams = parseStremioHttpStreams(
      await seriesRes.text(),
      'mock-stremio',
      'MockStremio',
      { seasonNumber: 1, episodeNumber: 1 }
    );
    assert.equal(seriesStreams.length, 1);
    assert.equal(seriesStreams[0].format, 'mp4');
    assert.equal(seriesStreams[0].seasonNumber, 1);
    assert.equal(seriesStreams[0].episodeNumber, 1);
  } finally {
    await srv.close();
  }
});

test('Phase 5 & copy transfer isolation/card style contracts', () => {
  const transferModel = read('entry/src/main/ets/media/TransferCenterModel.ts');
  assert.match(transferModel, /readonly ownerKey\?: string;/);

  const copyMgr = read('entry/src/main/ets/media/NetworkCopyManager.ets');
  assert.match(copyMgr, /runTracked\([\s\S]*?ownerKey\?: string\)/);
  assert.match(copyMgr, /ownerKey: t\.ownerKey/);

  const detail = read('entry/src/main/ets/pages/PosterDetailPage.ets');
  assert.match(detail, /private currentCopyOwnerKey\(\): string \| undefined/);
  assert.match(detail, /this\.copyTransfer\.ownerKey !== undefined &&[\s\S]*?this\.copyTransfer\.ownerKey === this\.currentCopyOwnerKey\(\)/);
  assert.match(detail, /CopyTransferCapsule\(\{/);

  const copyStatus = read('entry/src/main/ets/components/home/CopyTransferStatus.ets');
  const capsuleSlice = copyStatus.slice(copyStatus.indexOf('export struct CopyTransferCapsule'));
  assert.doesNotMatch(capsuleSlice, /\.width\('100%'\)\.height\('100%'\)/);
  assert.match(copyStatus, /@Prop cardStyle: boolean = false;/);
  assert.match(copyStatus, /ProgressType\.Linear/);
  assert.match(copyStatus, /Tokens\.surface/);
  assert.doesNotMatch(copyStatus, /\.border\(/);

  const downloads = read('entry/src/main/ets/components/bt/BtDownloadContent.ets');
  assert.match(downloads, /CopyTransferStatus\(\{ cardStyle: true \}\)/);

  const sniffer = read('entry/src/main/ets/components/vod/ArkWebVideoSniffer.ets');
  assert.match(sniffer, /this\.controller = new webview\.WebviewController\(\);/);

  const client = read('entry/src/main/ets/media/WebSelectorClient.ets');
  assert.match(client, /requestPromise\.catch\(\(\): void => \{\}\);/);

  const browse = read('entry/src/main/ets/components/bt/BtBrowseContent.ets');
  assert.match(browse, /VodSourceService\.searchWebWorks\(/);
  assert.match(browse, /在线源结果/);

  const aggDetail = read('entry/src/main/ets/pages/AggregateDetailPage.ets');
  assert.match(aggDetail, /onPageHide\(\): void \{\s*this\.cancelActiveSniff\(\);/);

  const player = read('entry/src/main/ets/pages/PlayerPage.ets');
  assert.match(player, /onPageHide\(\): void \{\s*this\.pageShown = false;\s*this\.cancelActiveSniff\(\);/);
  assert.match(player, /if \(background\) \{\s*this\.cancelActiveSniff\(\);/);

  const playback = read('entry/src/main/ets/components/home/HomePlayback.ets');
  assert.match(playback, /item\.vodSourceKind === 'web-selector'/);
  assert.match(playback, /请从聚合详情页重新选线播放/);
});
