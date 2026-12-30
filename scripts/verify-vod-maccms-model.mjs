import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

const macCms = await import(new URL('../entry/src/main/ets/media/MacCmsModel.ts', import.meta.url));
const btSub = await import(new URL('../entry/src/main/ets/media/BtSubscriptionModel.ts', import.meta.url));

const HTTPS = 'https' + '://';
const FTP = 'ftp' + '://';
const EX = 'mock' + '.local';

// 1. normalizeMacCmsApiUrl & macCmsCanonicalKey
const apiRaw1 = `${HTTPS}www.Vod-One.${EX}/api.php/provide/vod/from/lzm3u8/`;
const apiNorm1 = macCms.normalizeMacCmsApiUrl(apiRaw1);
assert.equal(apiNorm1, `${HTTPS}www.Vod-One.${EX}/api.php/provide/vod`);
assert.equal(macCms.macCmsCanonicalKey(apiNorm1), `vod-one.${EX}/api.php/provide/vod`);

const apiNorm2 = macCms.normalizeMacCmsApiUrl(`${HTTPS}vod-one.${EX}/api.php/provide/vod?ac=list`);
assert.equal(apiNorm2, `${HTTPS}vod-one.${EX}/api.php/provide/vod`);
assert.equal(macCms.macCmsCanonicalKey(apiNorm2), macCms.macCmsCanonicalKey(apiNorm1));

assert.equal(macCms.normalizeMacCmsApiUrl(`${FTP}invalid.${EX}/api.php`), undefined);
assert.equal(macCms.normalizeMacCmsApiUrl(`${HTTPS}bad host.${EX}/api.php`), undefined);
assert.equal(macCms.isMacCmsXmlUrl(`${HTTPS}xml.${EX}/api.php/provide/vod/at/xml/`), true);
assert.equal(macCms.isMacCmsXmlUrl(`${HTTPS}xml.${EX}/api.php/provide/vod?at=xml`), true);

// 2. URL builders
assert.equal(macCms.buildMacCmsListUrl(apiRaw1), `${HTTPS}www.Vod-One.${EX}/api.php/provide/vod?ac=list`);
assert.equal(
  macCms.buildMacCmsSearchUrl(apiRaw1, '进击的巨人'),
  `${HTTPS}www.Vod-One.${EX}/api.php/provide/vod?ac=videolist&wd=${encodeURIComponent('进击的巨人')}`
);
assert.equal(
  macCms.buildMacCmsDetailUrl(apiRaw1, '12345', 'videolist'),
  `${HTTPS}www.Vod-One.${EX}/api.php/provide/vod?ac=videolist&ids=12345`
);
assert.equal(
  macCms.buildMacCmsDetailUrl(apiRaw1, '12345', 'detail'),
  `${HTTPS}www.Vod-One.${EX}/api.php/provide/vod?ac=detail&ids=12345`
);

// 3. tvbox.json parsing (sites + lives + type:3 spider + xml + dedupe + stable ID)
const tvboxPayload = {
  name: '测试 TVBox 订阅',
  lives: [{ name: 'live1', url: `${HTTPS}live.${EX}/tv.m3u` }, { name: 'live2', url: `${HTTPS}live.${EX}/tv2.m3u` }],
  sites: [
    { key: 's1', name: '量子测试源', type: 1, api: `${HTTPS}www.alpha.${EX}/api.php/provide/vod/from/lzm3u8/` },
    { key: 's1_dup', name: '量子重复源', type: 1, api: `${HTTPS}alpha.${EX}/api.php/provide/vod/` },
    { key: 's2', name: '路径识别源', api: `${HTTPS}beta.${EX}/inc/apijson.php` },
    { key: 's3_spider', name: '爬虫源', type: 3, api: 'csp_AppYsV2' },
    { key: 's4_xml', name: 'XML源', type: 0, api: `${HTTPS}xml.${EX}/api.php/provide/vod/at/xml` },
    { key: 's5_unsearchable', name: '不可搜', type: 1, searchable: 0, api: `${HTTPS}nosearch.${EX}/api.php/provide/vod` }
  ]
};
const parsedTvbox = btSub.parseImportedSubscriptionPayload(JSON.stringify(tvboxPayload), 'sub-tvbox');
assert.equal(parsedTvbox.name, '测试 TVBox 订阅');
assert.equal(parsedTvbox.rules.length, 2, 'should keep 2 unique MacCMS JSON sites');
assert.equal(parsedTvbox.rules[0].factoryId, 'maccms');
assert.equal(parsedTvbox.rules[0].id, `sub-tvbox:maccms:alpha.${EX}/api.php/provide/vod`);
assert.deepEqual(parsedTvbox.rules[0].categories, ['anime', 'tv', 'movie']);
assert.equal(parsedTvbox.rules[0].supported, true);
assert.equal(parsedTvbox.rules[0].enabled, true);
assert.ok(parsedTvbox.notice && parsedTvbox.notice.includes('2 个直播源') && parsedTvbox.notice.includes('3 个不兼容站点'));

// 4. libretv_apis.json parsing
const libretvPayload = {
  apis: [
    { key: 'k1', name: 'Libre源1', api: `${HTTPS}gamma.${EX}/api.php/provide/vod` },
    { key: 'k2', name: 'Libre源XML', api: `${HTTPS}gamma.${EX}/api.php/provide/vod/at/xml` }
  ]
};
const parsedLibre = btSub.parseImportedSubscriptionPayload(JSON.stringify(libretvPayload), 'sub-libre');
assert.equal(parsedLibre.rules.length, 1);
assert.equal(parsedLibre.rules[0].id, `sub-libre:maccms:gamma.${EX}/api.php/provide/vod`);
assert.equal(btSub.isOnlineVodRule(parsedLibre.rules[0]), true);

// 5. checked_sources.json parsing (only status === 'ok' + liveResults skippedLives count)
const checkedPayload = {
  liveResults: [{ name: '直播1', status: 'ok' }, { name: '直播2', status: 'ok' }],
  results: [
    { name: '可用源', api: `${HTTPS}delta.${EX}/api.php/provide/vod`, status: 'ok' },
    { name: '超时源', api: `${HTTPS}dead.${EX}/api.php/provide/vod`, status: 'timeout' }
  ]
};
const parsedChecked = btSub.parseImportedSubscriptionPayload(JSON.stringify(checkedPayload), 'sub-checked');
assert.equal(parsedChecked.rules.length, 1);
assert.equal(parsedChecked.rules[0].name, '可用源');
assert.ok(parsedChecked.notice && parsedChecked.notice.includes('2 个直播源') && parsedChecked.notice.includes('1 个不兼容站点'));

// 6. XPlayer Sources v1 with type: 'maccms' + decodeBtSubscriptionState persistence
const xplayerV1 = {
  schemaVersion: 1,
  name: 'V1 MacCMS 测试',
  sources: [
    {
      id: 'm1',
      name: '示例苹果CMS',
      type: 'maccms',
      searchUrl: `${HTTPS}v1.${EX}/api.php/provide/vod/from/kkm3u8/`,
      enabledByDefault: true
    }
  ]
};
const parsedV1 = btSub.parseImportedSubscriptionPayload(JSON.stringify(xplayerV1), 'sub-v1');
assert.equal(parsedV1.rules.length, 1);
assert.equal(parsedV1.rules[0].factoryId, 'maccms');
assert.equal(parsedV1.rules[0].searchUrl, `${HTTPS}v1.${EX}/api.php/provide/vod`);
const decodedState = btSub.decodeBtSubscriptionState(JSON.stringify({
  subscriptions: [{ id: 'sub-v1', name: 'V1', url: `${HTTPS}v1.${EX}/sub.json`, updatedMs: 1, rssCount: 1, webCount: 0 }],
  rules: parsedV1.rules,
  builtInEnabled: { mikan: true, dmhy: true }
}));
assert.equal(decodedState.rules.length, 1);
assert.equal(decodedState.rules[0].factoryId, 'maccms');

// 7. parseMacCmsSearchResponse & parseMacCmsPlayRoutes (direct-first sorting, $$$/#/$ parsing)
const mockSearchResp = JSON.stringify({
  code: 1,
  list: [
    {
      vod_id: 9001,
      vod_name: '测试番剧',
      vod_pic: `${HTTPS}img.${EX}/poster.jpg`,
      vod_remarks: '全12集',
      vod_year: '2025',
      vod_play_from: 'shareweb$$$lzm3u8',
      vod_play_note: '$$$',
      vod_play_url: [
        `第01集$${HTTPS}share.${EX}/play/9001-1#第02集$${HTTPS}share.${EX}/play/9001-2`,
        `第01集$${HTTPS}cdn.${EX}/9001/ep1.m3u8#第02集$${HTTPS}cdn.${EX}/9001/ep2.m3u8$extra`
      ].join('$$$')
    }
  ]
});
const works = macCms.parseMacCmsSearchResponse(mockSearchResp, `${HTTPS}alpha.${EX}/api.php/provide/vod`);
assert.equal(works.length, 1);
assert.equal(works[0].vodId, '9001');
const routes = macCms.parseMacCmsPlayRoutes(
  works[0],
  `sub-tvbox:maccms:alpha.${EX}/api.php/provide/vod`,
  '量子测试源',
  `${HTTPS}alpha.${EX}/api.php/provide/vod`
);
assert.equal(routes.length, 2);
// Direct m3u8 route MUST be sorted before share web page route!
assert.equal(routes[0].routeName, 'lzm3u8');
assert.equal(routes[0].sourceKind, 'maccms');
assert.equal(routes[0].episodes.length, 2);
assert.equal(routes[0].episodes[0].episodeNumber, 1);
assert.equal(routes[0].episodes[0].streams[0].streamUrl, `${HTTPS}cdn.${EX}/9001/ep1.m3u8`);
assert.equal(routes[0].episodes[0].streams[0].pageUrl, undefined);
assert.equal(routes[0].episodes[0].streams[0].format, 'hls');
assert.equal(routes[0].episodes[1].streams[0].streamUrl, `${HTTPS}cdn.${EX}/9001/ep2.m3u8`);

assert.equal(routes[1].routeName, 'shareweb');
assert.equal(routes[1].episodes[0].streams[0].streamUrl, undefined);
assert.equal(routes[1].episodes[0].streams[0].pageUrl, `${HTTPS}share.${EX}/play/9001-1`);

// 7b. Regression: vod_play_note contains remark text ('高清') while vod_play_url still uses '$$$'
const noteRemarkResp = JSON.stringify({
  code: 1,
  list: [
    {
      vod_id: 9002,
      vod_name: '备注分隔符回归',
      vod_play_from: 'webline$$$hdline',
      vod_play_note: '高清',
      vod_play_url: `第1集$${HTTPS}share.${EX}/v/9002-1$$$第1集$${HTTPS}cdn.${EX}/9002/1.m3u8`
    }
  ]
});
const noteWorks = macCms.parseMacCmsSearchResponse(noteRemarkResp, `${HTTPS}alpha.${EX}/api.php/provide/vod`);
const noteRoutes = macCms.parseMacCmsPlayRoutes(
  noteWorks[0],
  `sub-tvbox:maccms:alpha.${EX}/api.php/provide/vod`,
  '量子测试源',
  `${HTTPS}alpha.${EX}/api.php/provide/vod`
);
assert.equal(noteRoutes.length, 2, 'must fall back to $$$ when vod_play_note is not in vod_play_url');
assert.equal(noteRoutes[0].routeName, 'hdline');
assert.equal(noteRoutes[0].episodes[0].streams[0].streamUrl, `${HTTPS}cdn.${EX}/9002/1.m3u8`);
assert.equal(noteRoutes[1].routeName, 'webline');
assert.equal(noteRoutes[1].episodes[0].streams[0].pageUrl, `${HTTPS}share.${EX}/v/9002-1`);

// 8. GitHub blob JSON normalization
const ghHost = ['github', 'com'].join('.');
const rawHost = ['raw', 'githubusercontent', 'com'].join('.');
const jsdHost = ['fastly', 'jsdelivr', 'net'].join('.');
const ghCandidates = btSub.normalizeGithubJsonSubscriptionUrls(`${HTTPS}${ghHost}/owner/repo/blob/main/dist/tvbox.json`);
assert.equal(ghCandidates.length, 2);
assert.equal(ghCandidates[0], `${HTTPS}${rawHost}/owner/repo/main/dist/tvbox.json`);
assert.equal(ghCandidates[1], `${HTTPS}${jsdHost}/gh/owner/repo@main/dist/tvbox.json`);

// 9. Static contract checks: activeRssRules isolation, SourceProbeService, Settings UI, sample manifest
const subServiceSrc = fs.readFileSync(path.join(root, 'entry/src/main/ets/media/BtSubscriptionService.ets'), 'utf8');
const activeRssMatch = /async activeRssRules\(\)[\s\S]*?\n  \}/.exec(subServiceSrc);
assert.ok(activeRssMatch, 'activeRssRules method must exist');
assert.ok(!activeRssMatch[0].includes("'web-selector'"), 'activeRssRules must not reference web-selector');
assert.ok(!activeRssMatch[0].includes("'maccms'"), 'activeRssRules must not reference maccms');
assert.ok(subServiceSrc.includes('activeMacCmsRules'), 'BtSubscriptionService must expose activeMacCmsRules');
assert.ok(subServiceSrc.includes('Promise.race([requestPromise, timedOut])') && subServiceSrc.includes('clearTimeout(timer)'), 'fetchSubscriptionText must enforce Promise.race hard timeout');

const probeSrc = fs.readFileSync(path.join(root, 'entry/src/main/ets/media/SourceProbeService.ets'), 'utf8');
assert.ok(probeSrc.includes("rule.factoryId === 'maccms'"), 'SourceProbeService must handle maccms');
assert.ok(probeSrc.includes('probeMacCms'), 'SourceProbeService must implement probeMacCms');

const settingsSrc = fs.readFileSync(path.join(root, 'entry/src/main/ets/components/settings/pages/BtSettingsPage.ets'), 'utf8');
assert.ok(settingsSrc.includes("Text('苹果CMS')"), 'BtSettingsPage must render 苹果CMS badge');
assert.ok(settingsSrc.includes('refreshSingleSubscription'), 'BtSettingsPage must support one-tap subscription refresh');

const customDialogSrc = fs.readFileSync(path.join(root, 'entry/src/main/ets/components/settings/BtCustomSiteDialog.ets'), 'utf8');
assert.ok(customDialogSrc.includes("protocolCapsule('苹果CMS', 'maccms')"), 'BtCustomSiteDialog must include 苹果CMS capsule');
assert.ok(customDialogSrc.includes('HTTP 明文，请求前需确认'), 'BtCustomSiteDialog must keep HTTP plaintext warning');

// 10. Compliance: no third-party piracy/checker domain in code or sample
const samplePath = path.join(root, 'docs/design/xplayer-maccms-sources-sample.json');
assert.ok(fs.existsSync(samplePath), 'xplayer-maccms-sources-sample.json must exist');
const sampleJson = JSON.parse(fs.readFileSync(samplePath, 'utf8'));
assert.equal(sampleJson.schemaVersion, 1);
assert.equal(sampleJson.sources[0].type, 'maccms');
assert.equal(sampleJson.sources[0].enabledByDefault, false);

const macCmsSrc = fs.readFileSync(path.join(root, 'entry/src/main/ets/media/MacCmsModel.ts'), 'utf8');
assert.ok(!macCmsSrc.includes('maccms-source-checker'), 'MacCmsModel must not hardcode maccms-source-checker');

console.log('verify-vod-maccms-model: ALL PASSED');
