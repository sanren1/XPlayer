import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  decodeHtmlEntities,
  parseHtmlDocument,
  queryXPathNodes,
  queryXPathString,
  resolveRelativeHttpUrl
} from '../entry/src/main/ets/media/HtmlXPathCore.ts';

import {
  buildWebSelectorSearchRequest,
  extractHrefFromNode,
  extractHrefFromXPath,
  normalizeWebSelectorRule,
  parseWebDetailHtml,
  parseWebSearchHtml,
  scoreWorkTitleMatch,
  serializeWebSelectorRule
} from '../entry/src/main/ets/media/WebSelectorModel.ts';

import {
  MAX_BT_SUBSCRIPTION_BYTES,
  decodeBtSubscriptionState,
  isLocalSubscriptionUrl,
  LOCAL_SUBSCRIPTION_URL_PREFIX,
  normalizeKazumiRepoSubscriptionUrls,
  parseImportedSubscriptionPayload,
  parseKazumiIndexManifest,
  parseKazumiRuleObject
} from '../entry/src/main/ets/media/BtSubscriptionModel.ts';
import {
  MAX_STREMIO_JSON_BYTES,
  parseStremioHttpStreams,
  parseStremioStreams
} from '../entry/src/main/ets/media/BtStremioModel.ts';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '..');

let passed = 0;
function check(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS: ${name}`);
}

const HTTP = 'http:' + '//';
const HTTPS = 'https:' + '//';
const DEMO_HOST = `${HTTPS}demo.local`;
const SINGLE_HOST = `${HTTPS}single.local`;
const LEGACY_HOST = `${HTTPS}legacy.local`;
const CDN_REF = '//cdn.local';
const BASE_ORIGIN = `${HTTPS}base.local`;
const BASE_URL = `${BASE_ORIGIN}/movies/list/index.html`;
const OTHER_URL = `${HTTPS}other.local/v/1`;
const MOCK_HOST = `${HTTP}127.0.0.1:8787`;

check('HTML entity decoding and tolerant parser skip script/style/comments', () => {
  assert.equal(decodeHtmlEntities('Tom &amp; Jerry &lt;2026&gt; &quot;OK&quot; &#39;A&#39; &#x4E2D;&#25991;&nbsp;!'), 'Tom & Jerry <2026> "OK" \'A\' 中文 !');

  const html = `
    <!DOCTYPE html>
    <HTML>
      <HEAD><style>.ad { display: none; }</style><script>const x = "<div class='fake'></div>";</script></HEAD>
      <BODY>
        <!-- ignored comment -->
        <DIV class="list" id="main">
          <div class="item hot"><a href="/detail/1" title="Title One">  Foo &amp; Bar  </a><img src="/a.jpg"><br></div>
          <div class="item ad"><a href="/ad">Skip Ad</a></div>
          <div class="item"><a href="detail/2">Second</a></div>
          <div class="item"><a href="${CDN_REF}/3">Third</a></div>
        </DIV>
      </BODY>
    </HTML>
  `;
  const doc = parseHtmlDocument(html);
  assert.equal(queryXPathNodes(doc, "//div[@class='fake']").length, 0);
  assert.equal(queryXPathNodes(doc, "//div[@id='main']/div[contains(@class, 'item')]").length, 4);
  assert.equal(queryXPathNodes(doc, "//div[contains(@class, 'item')][not(contains(@class, 'ad'))]").length, 3);
  assert.equal(queryXPathString(doc, "normalize-space(//div[contains(@class, 'hot')]/a/text())"), 'Foo & Bar');
  assert.equal(queryXPathString(doc, "//div[contains(@class, 'item')][1]/a/@title"), 'Title One');
  assert.equal(queryXPathString(doc, "//div[contains(@class, 'item')][last()]/a/@href"), `${CDN_REF}/3`);
  assert.equal(queryXPathNodes(doc, "//div[contains(@class, 'item')][position()>1]").length, 3);
  assert.equal(queryXPathNodes(doc, "//div[@id='main']/div[1]/a | //div[@id='main']/div[last()]/a").length, 2);
  assert.equal(queryXPathString(doc, "//div[@id='main']/div[1]/a/../a/@href"), '/detail/1');
  assert.equal(queryXPathString(doc, "//div[@id='main']//img/@src"), '/a.jpg');
});

check('resolveRelativeHttpUrl resolves valid URLs and rejects unsafe schemes', () => {
  assert.equal(resolveRelativeHttpUrl(BASE_URL, OTHER_URL), OTHER_URL);
  assert.equal(resolveRelativeHttpUrl(BASE_URL, `${CDN_REF}/v/2`), `https:${CDN_REF}/v/2`);
  assert.equal(resolveRelativeHttpUrl(BASE_URL, '/detail/10'), `${BASE_ORIGIN}/detail/10`);
  assert.equal(resolveRelativeHttpUrl(BASE_URL, '../play/10.html'), `${BASE_ORIGIN}/movies/play/10.html`);
  assert.equal(resolveRelativeHttpUrl(BASE_URL, 'ep1.html'), `${BASE_ORIGIN}/movies/list/ep1.html`);
  assert.equal(resolveRelativeHttpUrl(BASE_URL, 'javascript:alert(1)'), '');
  assert.equal(resolveRelativeHttpUrl(BASE_URL, 'data:text/html,hi'), '');
  assert.equal(resolveRelativeHttpUrl(BASE_URL, '\n/play/1'), `${BASE_ORIGIN}/play/1`);
  assert.equal(resolveRelativeHttpUrl(BASE_URL, '\r\n/play/2\n'), `${BASE_ORIGIN}/play/2`);
});

check('WebSelectorModel normalizes Kazumi rule, @keyword, and usePost request', () => {
  const kazumi = {
    name: 'Demo Rule',
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/search?wd=@keyword&page=1`,
    searchList: "//ul[@class='results']/li",
    searchName: './a/text()',
    searchResult: './a/@href',
    chapterRoads: "//div[@class='road']",
    chapterResult: ".//a[not(contains(@class, 'ad'))]",
    userAgent: 'TestAgent/1.0',
    referer: `${DEMO_HOST}/`,
    usePost: true,
    useLegacyParser: false,
    version: '1.2'
  };
  const rule = normalizeWebSelectorRule(kazumi);
  assert.ok(rule);
  assert.equal(rule.baseUrl, DEMO_HOST);
  assert.equal(rule.searchUrl, `${DEMO_HOST}/search?wd={keyword}&page=1`);

  const postReq = buildWebSelectorSearchRequest(rule, '葬送的芙莉莲');
  assert.ok(postReq);
  assert.equal(postReq.method, 'POST');
  assert.equal(postReq.url, `${DEMO_HOST}/search`);
  assert.equal(postReq.body, `wd=${encodeURIComponent('葬送的芙莉莲')}&page=1`);
  assert.equal(postReq.headers['User-Agent'], 'TestAgent/1.0');
  assert.equal(postReq.headers['Referer'], `${DEMO_HOST}/`);
  assert.equal(postReq.isHttpPlaintext, false);

  const getRule = normalizeWebSelectorRule({ ...kazumi, usePost: false, searchURL: `${MOCK_HOST}/s?q=@keyword` });
  const getReq = buildWebSelectorSearchRequest(getRule, 'test');
  assert.ok(getReq);
  assert.equal(getReq.method, 'GET');
  assert.equal(getReq.url, `${MOCK_HOST}/s?q=test`);
  assert.equal(getReq.isHttpPlaintext, true);

  assert.equal(normalizeWebSelectorRule({ ...kazumi, baseURL: 'ftp://bad.local' }), undefined);
  assert.equal(normalizeWebSelectorRule({ ...kazumi, searchList: '' }), undefined);
});

check('parseWebSearchHtml and parseWebDetailHtml extract deduped works and multi-route episodes', () => {
  const rule = normalizeWebSelectorRule({
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/search?q=@keyword`,
    searchList: "//ul[@class='results']/li",
    searchName: './a/text()',
    searchResult: './a/@href',
    chapterRoads: "//div[@class='road']",
    chapterResult: ".//a[not(contains(@class, 'ad'))]"
  });
  const searchHtml = `
    <ul class="results">
      <li><a href="/vod/100">示例剧集 第一季</a></li>
      <li><a href="/vod/100">重复项</a></li>
      <li><a href="vod/101">示例剧集 第二季</a></li>
      <li><a href="javascript:void(0)">无效链接</a></li>
    </ul>
  `;
  const works = parseWebSearchHtml(searchHtml, rule);
  assert.equal(works.length, 2);
  assert.equal(works[0].title, '示例剧集 第一季');
  assert.equal(works[0].detailUrl, `${DEMO_HOST}/vod/100`);
  assert.equal(works[1].detailUrl, `${DEMO_HOST}/vod/101`);

  const detailHtml = `
    <div class="road">
      <a href="/play/100-1">第01集</a>
      <a href="/play/100-2">第2集</a>
      <a class="ad" href="/ad">广告</a>
    </div>
    <div class="road">
      <a href="/play/alt-1" title="EP01"></a>
      <a href="/play/alt-3">E03</a>
    </div>
  `;
  const roads = parseWebDetailHtml(detailHtml, `${DEMO_HOST}/vod/100`, rule);
  assert.equal(roads.length, 2);
  assert.equal(roads[0].episodes.length, 2);
  assert.equal(roads[0].episodes[0].episodeNumber, 1);
  assert.equal(roads[0].episodes[1].episodeNumber, 2);
  assert.equal(roads[1].episodes[0].label, 'EP01');
  assert.equal(roads[1].episodes[0].episodeNumber, 1);
  assert.equal(roads[1].episodes[1].episodeNumber, 3);
});

check('scoreWorkTitleMatch distinguishes seasons and specials', () => {
  const s1 = scoreWorkTitleMatch('示例番剧 第一季', ['示例番剧', 'Demo Anime'], 1);
  const s2 = scoreWorkTitleMatch('示例番剧 第二季', ['示例番剧', 'Demo Anime'], 1);
  const ova = scoreWorkTitleMatch('示例番剧 OVA', ['示例番剧', 'Demo Anime'], 1);
  assert.ok(s1 > s2, `Expected S1 (${s1}) > S2 (${s2})`);
  assert.ok(s1 > ova, `Expected S1 (${s1}) > OVA (${ova})`);

  const s2Match = scoreWorkTitleMatch('Demo Anime Season 2', ['示例番剧', 'Demo Anime'], 2);
  const s1Miss = scoreWorkTitleMatch('Demo Anime Season 1', ['示例番剧', 'Demo Anime'], 2);
  assert.ok(s2Match > s1Miss, `Expected S2 match (${s2Match}) > S1 miss (${s1Miss})`);
});

check('BtSubscriptionModel parses XPlayer v1, single Kazumi, Kazumi array, and sample manifest', () => {
  const kazumiOne = {
    name: '单条规则',
    baseURL: SINGLE_HOST,
    searchURL: `${SINGLE_HOST}/search?q=@keyword`,
    searchList: '//li',
    searchName: './a/text()',
    searchResult: './a/@href',
    chapterRoads: '//div',
    chapterResult: './a'
  };
  const pSingle = parseImportedSubscriptionPayload(JSON.stringify(kazumiOne), 'sub-single');
  assert.equal(pSingle.rules.length, 1);
  assert.equal(pSingle.rules[0].factoryId, 'web-selector');
  assert.equal(pSingle.rules[0].supported, true);
  assert.ok(pSingle.rules[0].webRule);

  const pArray = parseImportedSubscriptionPayload(JSON.stringify([kazumiOne]), 'sub-arr', '自定义数组');
  assert.equal(pArray.name, '自定义数组');
  assert.equal(pArray.rules.length, 1);
  assert.equal(pArray.rules[0].supported, true);

  const pWrapped = parseImportedSubscriptionPayload(JSON.stringify({ name: '规则包', rules: [kazumiOne] }), 'sub-wrap');
  assert.equal(pWrapped.name, '规则包');
  assert.equal(pWrapped.rules.length, 1);

  const samplePath = path.join(ROOT, 'docs', 'design', 'xplayer-vod-sources-sample.json');
  const sampleText = fs.readFileSync(samplePath, 'utf8');
  const pSample = parseImportedSubscriptionPayload(sampleText, 'sub-sample');
  assert.ok(pSample.rules.length >= 2);
  for (const r of pSample.rules) {
    assert.equal(r.factoryId, 'web-selector');
    assert.equal(r.supported, true);
    assert.ok(r.webRule);
  }

  const localUrl = `${LOCAL_SUBSCRIPTION_URL_PREFIX}paste-1234`;
  assert.equal(isLocalSubscriptionUrl(localUrl), true);
  const decoded = decodeBtSubscriptionState(JSON.stringify({
    subscriptions: [{
      id: 'sub-single',
      name: '单条规则',
      url: localUrl,
      updatedMs: Date.now(),
      rssCount: 1,
      webCount: 1
    }],
    rules: pSingle.rules,
    builtInEnabled: {}
  }));
  assert.equal(decoded.subscriptions.length, 1);
  assert.equal(decoded.rules.length, 1);
  assert.equal(decoded.rules[0].supported, true);
  assert.ok(decoded.rules[0].webRule);

  const legacyParsed = parseImportedSubscriptionPayload(JSON.stringify({
    schemaVersion: 1,
    sources: [{ name: 'Legacy Web', type: 'web-selector', searchUrl: LEGACY_HOST }]
  }), 'sub-legacy');
  assert.equal(legacyParsed.rules.length, 1);
  assert.equal(legacyParsed.rules[0].supported, false);
});

check('Static checks: activeRssRules isolation, UI import modes, and online badge', () => {
  const serviceCode = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/media/BtSubscriptionService.ets'), 'utf8');
  const activeRssMatch = /async activeRssRules\(\): Promise<Array<BtSourceRule>> \{[\s\S]*?\}/.exec(serviceCode);
  assert.ok(activeRssMatch);
  assert.equal(activeRssMatch[0].includes("'web-selector'"), false, 'activeRssRules MUST NOT return web-selector');
  assert.ok(serviceCode.includes('activeWebSelectorRules('));
  assert.ok(serviceCode.includes('hasEnabledOnlineVodSources('));
  assert.ok(serviceCode.includes('importSubscriptionFromText('));

  const dialogCode = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/components/settings/BtSubscriptionDialog.ets'), 'utf8');
  assert.ok(dialogCode.includes('DocumentViewPicker'));
  assert.ok(dialogCode.includes('订阅链接'));
  assert.ok(dialogCode.includes('本地 JSON'));
  assert.ok(dialogCode.includes('粘贴 JSON'));
  assert.ok(dialogCode.includes('删除订阅源'));

  const customDialogCode = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/components/settings/BtCustomSiteDialog.ets'), 'utf8');
  assert.ok(customDialogCode.includes('Stremio 插件'));
  assert.ok(customDialogCode.includes('网页规则'));

  const settingsCode = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/components/settings/pages/BtSettingsPage.ets'), 'utf8');
  assert.ok(settingsCode.includes("Text('Stremio')"));
  assert.ok(settingsCode.includes("Text('在线')"));
  assert.ok(settingsCode.includes('restoreDefaultSubscription()'));
  assert.ok(settingsCode.includes('恢复 XPlayer 官方订阅源'));
  assert.ok(settingsCode.includes("rule.factoryId === 'web-selector' && rule.supported"));
  assert.ok(settingsCode.includes("rule.factoryId === 'web-selector' && !rule.supported"));
  assert.ok(settingsCode.includes("Button('在线源'"));
  assert.ok(settingsCode.includes("Button('BT 源'"));
  assert.ok(settingsCode.includes('测试当前页'));
  assert.ok(settingsCode.includes('停用失败源'));
  assert.ok(settingsCode.includes('SourceProbeService'));
  assert.equal(settingsCode.includes('.border('), false);
});

check('Phase 3 review regressions: CRLF headers, URL control chars, nested XPath, usePost, 1080P, unknown type', () => {
  // 1. CRLF Header injection blocked in normalizeWebSelectorRule & buildWebSelectorSearchRequest
  const crlfRule = normalizeWebSelectorRule({
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/search?q=@keyword`,
    searchList: '//li',
    searchName: './a/text()',
    searchResult: './a/@href',
    chapterRoads: '//div',
    chapterResult: './a',
    userAgent: 'GoodAgent\r\nCookie: evil=1',
    referer: `${DEMO_HOST}/\r\nAuthorization: Bearer secret`
  });
  assert.ok(crlfRule);
  assert.equal(crlfRule.userAgent, undefined);
  assert.equal(crlfRule.referer, undefined);
  const crlfReq = buildWebSelectorSearchRequest({
    ...crlfRule,
    userAgent: 'Injected\nCookie: x=1',
    referer: `${DEMO_HOST}/\0bad`
  }, 'test');
  assert.ok(crlfReq);
  assert.equal(crlfReq.headers['User-Agent'], undefined);
  assert.equal(crlfReq.headers['Referer'], undefined);
  assert.equal(crlfReq.headers['Cookie'], undefined);
  assert.equal(crlfReq.headers['Authorization'], undefined);

  // serializeWebSelectorRule produces valid JSON even with control characters
  const serialized = serializeWebSelectorRule({ ...crlfRule, searchName: 'a\u0007b\nc' });
  const reparsed = JSON.parse(serialized);
  assert.equal(reparsed.searchName, 'a\u0007b\nc');

  // 2. resolveRelativeHttpUrl rejects control characters
  assert.equal(resolveRelativeHttpUrl(BASE_URL, '/ok\tpath'), '');
  assert.equal(resolveRelativeHttpUrl(BASE_URL, '/ok\r\npath'), '');
  assert.equal(resolveRelativeHttpUrl(BASE_URL, '/ok\0path'), '');

  // 3. Nested XPath predicate, (//a)[1], starts-with(), and string()
  const nestedHtml = `
    <div class="wrap">
      <div class="p"><a href="/ep1">Ep 1</a></div>
      <div class="p"><a href="/ep3">  Ep 3  </a><span class="ok">OK</span></div>
      <div class="q"><a href="/other">Other</a></div>
    </div>
  `;
  const doc = parseHtmlDocument(nestedHtml);
  assert.equal(queryXPathNodes(doc, "//div[a[@href='/ep3']]").length, 1);
  assert.equal(queryXPathNodes(doc, "//div[@class='p' and a[@href='/ep3']]").length, 1);
  assert.equal(queryXPathNodes(doc, "//div[span[@class='ok']]").length, 1);
  assert.equal(queryXPathString(doc, '(//a)[1]/@href'), '/ep1');
  assert.equal(queryXPathNodes(doc, "//a[starts-with(@href, '/ep')]").length, 2);
  assert.equal(queryXPathString(doc, "string((//a)[2])"), 'Ep 3');
  assert.equal(queryXPathNodes(doc, "//div[(@class='p' or @class='q') and a]").length, 3);
  assert.equal(queryXPathNodes(doc, "//div[(@class='p' or @class='q') and span[@class='ok']]").length, 1);
  assert.equal(queryXPathNodes(doc, "//div[@class='p']/a/@href[contains(., 'ep3')]").length, 1);
  assert.equal(queryXPathString(doc, "//div[@class='p']/a/@href[contains(., 'ep3')]"), '/ep3');

  // 4. usePost without '?' replaces {keyword} in URL
  const postNoQuery = normalizeWebSelectorRule({
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/search/{keyword}`,
    searchList: '//li',
    searchName: './a/text()',
    searchResult: './a/@href',
    chapterRoads: '//div',
    chapterResult: './a',
    usePost: true
  });
  const postNoQueryReq = buildWebSelectorSearchRequest(postNoQuery, 'demo show');
  assert.ok(postNoQueryReq);
  assert.equal(postNoQueryReq.method, 'POST');
  assert.equal(postNoQueryReq.url, `${DEMO_HOST}/search/${encodeURIComponent('demo show')}`);
  assert.equal(postNoQueryReq.url.includes('{keyword}'), false);

  // 5. inferEpisodeNumber strips resolution tags (1080P正片 != episode 1080)
  const detailResHtml = `
    <div class="road">
      <a href="/play/movie">1080P 正片</a>
      <a href="/play/ep2">4K 2160P 第02集</a>
    </div>
  `;
  const roads = parseWebDetailHtml(detailResHtml, `${DEMO_HOST}/vod/999`, postNoQuery);
  assert.equal(roads.length, 1);
  assert.equal(roads[0].episodes[0].episodeNumber, 1);
  assert.equal(roads[0].episodes[1].episodeNumber, 2);

  // 6. Unknown source type is skipped in parseXPlayerSourcesV1
  const unknownTypeParsed = parseImportedSubscriptionPayload(JSON.stringify({
    schemaVersion: 1,
    sources: [
      { name: 'Unknown Type', type: 'torznab-v2', searchUrl: DEMO_HOST },
      { name: 'Legacy Web', type: 'web-selector', searchUrl: LEGACY_HOST }
    ]
  }), 'sub-unk');
  assert.equal(unknownTypeParsed.rules.length, 1);
  assert.equal(unknownTypeParsed.rules[0].name, 'Legacy Web');
  assert.equal(unknownTypeParsed.rules[0].supported, false);

  // 7. Dialog UI details
  const customDialogCode = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/components/settings/BtCustomSiteDialog.ets'), 'utf8');
  assert.ok(customDialogCode.includes("['anime', 'tv', 'movie']"));
  assert.ok(customDialogCode.includes('HTTP 明文，请求前需确认'));

  const subDialogCode = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/components/settings/BtSubscriptionDialog.ets'), 'utf8');
  assert.ok(subDialogCode.includes('rule.supported'));
  assert.ok(subDialogCode.includes('try {'));
  assert.equal(subDialogCode.includes("this.pickedFileName + '.json'"), false);
});

check('Kazumi / Kazumi-Plus repo protocol: URL normalization, index manifest, mode filter, and scoped XPath', () => {
  // 1. normalizeKazumiRepoSubscriptionUrls
  assert.deepEqual(
    normalizeKazumiRepoSubscriptionUrls(`${HTTPS}github.com/example-org/anime-rules`),
    [
      `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/main/index.json`,
      `${HTTPS}fastly.jsdelivr.net/gh/example-org/anime-rules@main/index.json`,
      `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/master/index.json`,
      `${HTTPS}fastly.jsdelivr.net/gh/example-org/anime-rules@master/index.json`
    ]
  );
  assert.deepEqual(
    normalizeKazumiRepoSubscriptionUrls(`${HTTPS}github.com/example-org/anime-rules/tree/dev`),
    [
      `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/dev/index.json`,
      `${HTTPS}fastly.jsdelivr.net/gh/example-org/anime-rules@dev/index.json`
    ]
  );
  assert.deepEqual(
    normalizeKazumiRepoSubscriptionUrls(`${HTTPS}github.com/example-org/anime-rules/blob/main/index.json`),
    [
      `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/main/index.json`,
      `${HTTPS}fastly.jsdelivr.net/gh/example-org/anime-rules@main/index.json`
    ]
  );
  assert.deepEqual(
    normalizeKazumiRepoSubscriptionUrls(`${HTTPS}raw.githubusercontent.com/example-org/anime-rules/main/`),
    [
      `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/main/index.json`,
      `${HTTPS}fastly.jsdelivr.net/gh/example-org/anime-rules@main/index.json`
    ]
  );
  assert.deepEqual(
    normalizeKazumiRepoSubscriptionUrls(`${DEMO_HOST}/rules/`),
    [`${DEMO_HOST}/rules/index.json`]
  );
  assert.deepEqual(
    normalizeKazumiRepoSubscriptionUrls(`${DEMO_HOST}/custom/index.json`),
    [`${DEMO_HOST}/custom/index.json`]
  );
  assert.deepEqual(
    normalizeKazumiRepoSubscriptionUrls(`${DEMO_HOST}/dist/sources.json`),
    []
  );

  // 2. parseKazumiIndexManifest (fileName + default <name>.json + wrapped + inline rule rejected)
  const indexUrl = `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/main/index.json`;
  const manifestEntries = parseKazumiIndexManifest(JSON.stringify([
    { name: 'Rule Alpha', fileName: 'rules/Rule Alpha.json', version: '1.1', author: 'Alice', type: 'anime' },
    { name: '示例番剧' },
    { name: 'Inline Rule', searchList: '//li', chapterRoads: '//div' }
  ]), indexUrl);
  assert.equal(manifestEntries.length, 2);
  assert.equal(
    manifestEntries[0].ruleUrl,
    `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/main/rules/Rule%20Alpha.json`
  );
  assert.equal(manifestEntries[0].type, 'anime');
  assert.equal(manifestEntries[0].author, 'Alice');
  assert.equal(
    manifestEntries[1].ruleUrl,
    `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/main/${encodeURIComponent('示例番剧')}.json`
  );
  const wrappedEntries = parseKazumiIndexManifest(JSON.stringify({
    plugins: [{ name: 'Wrapped Rule', file: 'wrapped.json' }]
  }), indexUrl);
  assert.equal(wrappedEntries.length, 1);
  assert.equal(
    wrappedEntries[0].ruleUrl,
    `${HTTPS}raw.githubusercontent.com/example-org/anime-rules/main/wrapped.json`
  );
  // Path traversal rejected
  const traversalEntries = parseKazumiIndexManifest(JSON.stringify([
    { name: 'Bad', fileName: '../secret.json' }
  ]), indexUrl);
  assert.equal(traversalEntries.length, 0);

  // 3. Kazumi-Plus type mapping and non-xpath mode filtering
  const baseRule = {
    name: 'Generic Source',
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/search?q=@keyword`,
    searchList: '//li',
    searchName: "//a[@class='title']",
    searchResult: '//a/@href',
    chapterRoads: '//div',
    chapterResult: '//a'
  };
  const animeRule = parseKazumiRuleObject({ ...baseRule, type: 'anime' }, 'sub-k');
  assert.ok(animeRule);
  assert.deepEqual(animeRule.categories, ['anime']);
  const movieRule = parseKazumiRuleObject({ ...baseRule, type: 'movie' }, 'sub-k');
  assert.deepEqual(movieRule.categories, ['movie']);
  const tvRule = parseKazumiRuleObject({ ...baseRule, type: 'tv' }, 'sub-k');
  assert.deepEqual(tvRule.categories, ['tv']);
  const defaultAnimeRule = parseKazumiRuleObject(baseRule, 'sub-k');
  assert.deepEqual(defaultAnimeRule.categories, ['anime']);
  assert.equal(normalizeWebSelectorRule({ ...baseRule, searchMode: 'xpath', chapterMode: 'XPath' }) !== undefined, true);
  assert.equal(normalizeWebSelectorRule({ ...baseRule, searchMode: 'api' }), undefined);
  assert.equal(normalizeWebSelectorRule({ ...baseRule, chapterMode: 'script' }), undefined);
  assert.equal(parseKazumiRuleObject({ ...baseRule, searchMode: 'api' }, 'sub-k'), undefined);

  // 4. Scoped XPath '//a' must never escape contextNode, and element text falls back to @title
  const pageHtml = `
    <header><a class="title" href="/home">Site Header</a></header>
    <main>
      <div class="card"><a class="title" href="/v/1">  Card One  </a></div>
      <div class="card"><a class="title" href="/v/2" title="Fallback Title">   </a></div>
    </main>
  `;
  const doc = parseHtmlDocument(pageHtml);
  const cards = queryXPathNodes(doc, "//div[@class='card']");
  assert.equal(cards.length, 2);
  const scopedLinks0 = queryXPathNodes(cards[0], '//a');
  assert.equal(scopedLinks0.length, 1);
  assert.equal(scopedLinks0[0].attrs.href, '/v/1');
  assert.equal(queryXPathString(cards[0], "//a[@class='title']"), 'Card One');
  assert.equal(queryXPathString(cards[1], "//a[@class='title']"), 'Fallback Title');
});

check('Kazumi real-world regressions: W3C //tag[n], element href extraction, Dart ops, axes, HTML5 implicit close', () => {
  // 1. W3C //tag[n] semantics with multiple nested preceding divs
  const kazumiHtml = `
    <div id="header">
      <div class="nav"><div class="logo"></div><div class="menu"></div></div>
      <div class="banner"><div class="ad"></div></div>
    </div>
    <div id="main">
      <div class="topbar">
        <div>
          <ul class="items">
            <li class="vod-card active">
              <div class="c1"></div>
              <div class="c2"></div>
              <div class="c3">
                <div class="meta"><span>2026</span></div>
                <div class="link"><a href="/vod/中文 剧名.html">中文 标题</a></div>
              </div>
            </li>
            <li class="vod-card search-hit">
              <div class="c1"></div>
              <div class="c2"></div>
              <div class="c3">
                <div class="meta"><span>2025</span></div>
                <div class="link"><a data-href="/vod/item-2.html">第二部</a></div>
              </div>
            </li>
          </ul>
        </div>
      </div>
      <div class="sidebar"></div>
    </div>
    <div id="footer">
      <div class="col1"><div class="inner">Wrong</div></div>
      <div class="col2"><a href="/wrong.html">Wrong Link</a></div>
    </div>
  `;
  const kdoc = parseHtmlDocument(kazumiHtml);
  assert.equal(queryXPathNodes(kdoc, '//div[2]/div[1]/ul/li').length, 0);
  const listItems = queryXPathNodes(kdoc, '//div[2]/div[1]/div[1]/ul/li');
  assert.equal(listItems.length, 2);
  assert.equal(queryXPathString(kdoc, '//div[3]/div[1]/div[1]'), 'Wrong');
  assert.equal(queryXPathNodes(kdoc, '//div[3]/div[2]/a').length, 3);
  assert.equal(queryXPathString(kdoc, '//div[3]/div[2]/a'), '中文 标题');
  assert.equal(queryXPathString(listItems[0], '//div[3]/div[1]'), '2026');
  assert.equal(queryXPathString(listItems[0], '//div[3]/div[2]/a'), '中文 标题');
  assert.equal(queryXPathNodes(kdoc, '//@href').length, 2);
  // Parenthesized (//div)[2] still uses global flat document-order index
  assert.equal(queryXPathNodes(kdoc, '(//div)[2]')[0].attrs.class, 'nav');

  // 2. searchResult pointing to <a> element, '.', or '//a' extracts href (never Chinese title text)
  const ruleNestedAnchor = normalizeWebSelectorRule({
    baseURL: DEMO_HOST,
    searchURL: '/search.php?wd=@keyword',
    searchList: '//div[2]/div[1]/div[1]/ul/li',
    searchName: '//div[3]/div[2]/a',
    searchResult: '//div[3]/div[2]/a',
    chapterRoads: '//div[@class="roads"]',
    chapterResult: './ul/li'
  });
  assert.ok(ruleNestedAnchor);
  assert.equal(ruleNestedAnchor.searchUrl, `${DEMO_HOST}/search.php?wd={keyword}`);
  const works = parseWebSearchHtml(kazumiHtml, ruleNestedAnchor);
  assert.equal(works.length, 2);
  assert.equal(works[0].title, '中文 标题');
  assert.equal(works[0].detailUrl, `${DEMO_HOST}/vod/${encodeURIComponent('中文')}%20${encodeURIComponent('剧名')}.html`);
  assert.equal(works[1].detailUrl, `${DEMO_HOST}/vod/item-2.html`);

  const ruleSelfAnchor = normalizeWebSelectorRule({
    baseURL: DEMO_HOST,
    searchURL: 'search?q=@keyword',
    searchList: '//li/div[3]/div[2]/a',
    searchName: '.',
    searchResult: '.',
    chapterRoads: '//ul',
    chapterResult: './li'
  });
  assert.ok(ruleSelfAnchor);
  assert.equal(ruleSelfAnchor.searchUrl, `${DEMO_HOST}/search?q={keyword}`);
  const selfWorks = parseWebSearchHtml(kazumiHtml, ruleSelfAnchor);
  assert.equal(selfWorks.length, 2);
  assert.equal(selfWorks[0].detailUrl, `${DEMO_HOST}/vod/${encodeURIComponent('中文')}%20${encodeURIComponent('剧名')}.html`);

  const ruleVirtualRoot = normalizeWebSelectorRule({
    ...ruleSelfAnchor,
    searchResult: '//a'
  });
  assert.equal(parseWebSearchHtml(kazumiHtml, ruleVirtualRoot).length, 2);

  // Plain Chinese text node must never be returned as href; attr node is returned
  const titleOnlyDoc = parseHtmlDocument('<div class="item"><a>中文标题</a></div>');
  assert.equal(extractHrefFromXPath(titleOnlyDoc, '//a/text()'), '');
  assert.equal(extractHrefFromXPath(titleOnlyDoc, '//a'), '');
  assert.equal(extractHrefFromNode({ type: 'text', tag: '#text', attrs: {}, children: [], text: '/ok/1' }), '/ok/1');
  assert.equal(extractHrefFromNode({ type: 'text', tag: '#text', attrs: {}, children: [], text: '中文标题' }), '');

  // chapterResult pointing to <li> wrapping <a>
  const detailLiHtml = '<div class="roads"><ul><li><a href="/ep/1">第1集</a><li><a href="/ep/2">第2集</a></ul></div>';
  const liRoads = parseWebDetailHtml(detailLiHtml, `${DEMO_HOST}/detail/1`, ruleNestedAnchor);
  assert.equal(liRoads.length, 1);
  assert.equal(liRoads[0].episodes.length, 2);
  assert.equal(liRoads[0].episodes[1].url, `${DEMO_HOST}/ep/2`);

  // 3. Dart xpath_selector ops, ends-with(), explicit axes, and img alt fallback
  assert.equal(queryXPathNodes(kdoc, "//li[@class*='search']").length, 1);
  assert.equal(queryXPathNodes(kdoc, "//li[@class^='vod-']").length, 2);
  assert.equal(queryXPathNodes(kdoc, "//a[@href$='.html']").length, 2);
  assert.equal(queryXPathNodes(kdoc, "//li[@class~='active']").length, 1);
  assert.equal(queryXPathNodes(kdoc, "//a[ends-with(@href, '.html')]").length, 2);
  assert.equal(queryXPathNodes(kdoc, "//a[contains(@href, 'item-2')]").length, 0);
  assert.equal(queryXPathNodes(kdoc, "//div[@class='meta']/following-sibling::div[1]/a").length, 2);
  assert.equal(queryXPathNodes(kdoc, "//div[@class='link']/preceding-sibling::div[1]/span").length, 2);
  assert.equal(queryXPathNodes(kdoc, "//li/self::li").length, 2);
  assert.equal(queryXPathNodes(kdoc, "//li/self::div").length, 0);
  assert.equal(queryXPathNodes(kdoc, "//div[@class='meta']/parent::div[@class='c3']").length, 2);
  assert.equal(queryXPathString(parseHtmlDocument('<div class="card"><a href="/v"><img src="/x.jpg" alt="封面标题"></a></div>'), '//a'), '封面标题');

  // 4. HTML5 implicit tag closing for <li>, <p>, and raw <textarea>
  const unclosedHtml = `
    <ul>
      <li><a href="/1">一</a>
      <li><a href="/2">二</a>
      <li><a href="/3">三</a>
    </ul>
    <div class="desc">
      <p>第一段
      <p>第二段
      <div>块级</div>
    </div>
    <textarea><div class="fake-in-ta"></div></textarea>
  `;
  const udoc = parseHtmlDocument(unclosedHtml);
  assert.equal(queryXPathNodes(udoc, '//ul/li').length, 3);
  assert.equal(queryXPathNodes(udoc, '//div[@class="desc"]/p').length, 2);
  assert.equal(queryXPathNodes(udoc, '//div[@class="fake-in-ta"]').length, 0);

  // 5. URL percent-encoding without double-encoding existing %XX or breaking {keyword}
  assert.equal(
    resolveRelativeHttpUrl(BASE_URL, '/play/中文 空格?a=%E4%B8%AD&b=1'),
    `${BASE_ORIGIN}/play/${encodeURIComponent('中文')}%20${encodeURIComponent('空格')}?a=%E4%B8%AD&b=1`
  );
  const spacedRule = normalizeWebSelectorRule({
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/search 中文/@keyword`,
    searchList: '//li',
    searchName: './a',
    searchResult: './a',
    chapterRoads: '//div',
    chapterResult: './a'
  });
  assert.ok(spacedRule);
  assert.ok(spacedRule.searchUrl.includes('{keyword}'));
  const spacedReq = buildWebSelectorSearchRequest(spacedRule, '测试');
  assert.ok(spacedReq);
  assert.equal(spacedReq.url.includes(' '), false);
  assert.equal(spacedReq.url.includes('%20'), true);
  assert.equal(spacedReq.url, `${DEMO_HOST}/search%20${encodeURIComponent('中文')}/${encodeURIComponent('测试')}`);

  // 6. deprecated: true defaults enabled to false
  const deprecatedRule = parseKazumiRuleObject({
    name: 'Old Rule',
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/s?q=@keyword`,
    searchList: '//li',
    searchName: './a',
    searchResult: './a',
    chapterRoads: '//div',
    chapterResult: './a',
    deprecated: true
  }, 'sub-dep');
  assert.ok(deprecatedRule);
  assert.equal(deprecatedRule.enabled, false);

  // 7. Wiring checks for VodSourceService, AggregateDetailPage, WebSelectorClient, SourceProbeService
  const vodSvc = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/media/VodSourceService.ets'), 'utf8');
  assert.ok(vodSvc.includes('readonly succeededCount: number;'));
  assert.ok(vodSvc.includes('succeededCount += 1;'));

  const detailCode = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/pages/AggregateDetailPage.ets'), 'utf8');
  assert.ok(detailCode.includes('webSucceededCount'));
  assert.ok(detailCode.includes('this.userSelectedKeyword && this.activeKeyword.trim().length > 0'));
  assert.ok(detailCode.includes("Button('换关键词'"));
  assert.ok(detailCode.includes('已搜到条目但暂无可用分集'));
  assert.ok(detailCode.includes('未找到匹配条目，可换关键词重试'));

  const webClient = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/media/WebSelectorClient.ets'), 'utf8');
  assert.ok(webClient.includes('MAX_REDIRECTS: number = 5;'));
  assert.ok(webClient.includes('maxRedirects: 0'));
  assert.ok(webClient.includes('normalizeUrlEncoding(trimmed)'));

  const probeSvc = fs.readFileSync(path.join(ROOT, 'entry/src/main/ets/media/SourceProbeService.ets'), 'utf8');
  assert.ok(probeSvc.includes('PROBE_MAX_REDIRECTS: number = 5;'));
  assert.ok(probeSvc.includes('maxRedirects: 0'));
});

check('Behavioral regressions: HtmlXPathCore hardening, WebSelectorModel rules, and UTF-8 byte limits', () => {
  // 1. HtmlXPathCore: <script> skip, __proto__/toString safety, duplicate attr keeps first, cmp before contains
  const edgeHtml = `
    <html>
      <body>
        <script type="text/javascript">const trap = '<div id="script-leak"></div>';</script>
        <div id="proto-test" __proto__="polluted" data-dup="first" data-dup="second" data-expr="contains(a,b)" data-a="ok=1">safe</div>
      </body>
    </html>
  `;
  const edgeDoc = parseHtmlDocument(edgeHtml);
  assert.equal(queryXPathNodes(edgeDoc, "//div[@id='script-leak']").length, 0);
  assert.equal(({}).polluted, undefined);
  assert.equal(queryXPathString(edgeDoc, "//div[@id='proto-test']/@__proto__"), '');
  assert.equal(queryXPathString(edgeDoc, "//div[@id='proto-test']/@tostring"), '');
  assert.equal(queryXPathNodes(edgeDoc, '//*[@tostring]').length, 0);
  assert.equal(queryXPathString(edgeDoc, "//div[@id='proto-test']/@data-dup"), 'first');
  assert.equal(queryXPathNodes(edgeDoc, "//div[@data-expr='contains(a,b)']").length, 1);
  assert.equal(queryXPathNodes(edgeDoc, "//div[@data-a='ok=1']").length, 1);
  assert.equal(queryXPathNodes(edgeDoc, "//div[contains(@data-a, 'ok=1')]").length, 1);
  assert.equal(queryXPathNodes(edgeDoc, "//div[contains(@data-a, 'ok') != 'nope']").length, 1);

  // 2. WebSelectorModel: POST #hash stripping, inferEpisodeNumber exclusions, scoreWorkTitleMatch char dedupe
  const postHashRule = normalizeWebSelectorRule({
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/search?q=@keyword#section`,
    searchList: '//li',
    searchName: './a',
    searchResult: './a',
    chapterRoads: '//div',
    chapterResult: './a',
    usePost: true
  });
  assert.ok(postHashRule);
  const postHashReq = buildWebSelectorSearchRequest(postHashRule, 'test');
  assert.ok(postHashReq);
  assert.equal(postHashReq.method, 'POST');
  assert.equal(postHashReq.url, `${DEMO_HOST}/search`);
  assert.equal(postHashReq.body, 'q=test');
  assert.equal(postHashReq.body.includes('#'), false);

  const postHashNoQueryRule = normalizeWebSelectorRule({
    baseURL: DEMO_HOST,
    searchURL: `${DEMO_HOST}/search/{keyword}#frag`,
    searchList: '//li',
    searchName: './a',
    searchResult: './a',
    chapterRoads: '//div',
    chapterResult: './a',
    usePost: true
  });
  const postHashNoQueryReq = buildWebSelectorSearchRequest(postHashNoQueryRule, 'test');
  assert.ok(postHashNoQueryReq);
  assert.equal(postHashNoQueryReq.url, `${DEMO_HOST}/search/test`);
  assert.equal(postHashNoQueryReq.url.includes('#'), false);

  const metaNoiseHtml = `
    <div class="road">
      <a href="/ep/movie">2025版 10bit H265 正片</a>
      <a href="/ep/03">2025版 10bit H.265 第03集</a>
    </div>
  `;
  const noiseRoads = parseWebDetailHtml(metaNoiseHtml, `${DEMO_HOST}/vod/1`, postHashRule);
  assert.equal(noiseRoads.length, 1);
  assert.equal(noiseRoads[0].episodes[0].episodeNumber, 1);
  assert.equal(noiseRoads[0].episodes[1].episodeNumber, 3);

  const repeatedScore = scoreWorkTitleMatch('aaaa', ['abcd']);
  const uniqueScore = scoreWorkTitleMatch('dcba', ['abcd']);
  assert.ok(repeatedScore < uniqueScore, `Expected repeated chars (${repeatedScore}) < unique overlap (${uniqueScore})`);

  // 3. UTF-8 multi-byte size limits (char length < limit, UTF-8 bytes > limit)
  const subCjkCount = Math.floor(MAX_BT_SUBSCRIPTION_BYTES / 2);
  assert.ok(subCjkCount < MAX_BT_SUBSCRIPTION_BYTES && subCjkCount * 3 > MAX_BT_SUBSCRIPTION_BYTES);
  const bigSubJson = JSON.stringify({
    schemaVersion: 1,
    name: '中'.repeat(subCjkCount),
    sources: [{ name: 'Demo', type: 'rss', searchUrl: `${DEMO_HOST}/rss?q={keyword}` }]
  });
  assert.ok(bigSubJson.length < MAX_BT_SUBSCRIPTION_BYTES);
  assert.equal(parseImportedSubscriptionPayload(bigSubJson, 'sub-big').rules.length, 0);
  const bigKazumiIndex = JSON.stringify([{ name: '中'.repeat(subCjkCount), fileName: 'a.json' }]);
  assert.ok(bigKazumiIndex.length < MAX_BT_SUBSCRIPTION_BYTES);
  assert.equal(parseKazumiIndexManifest(bigKazumiIndex, `${DEMO_HOST}/index.json`).length, 0);

  const stremioCjkCount = Math.floor(MAX_STREMIO_JSON_BYTES / 2);
  assert.ok(stremioCjkCount < MAX_STREMIO_JSON_BYTES && stremioCjkCount * 3 > MAX_STREMIO_JSON_BYTES);
  const bigStremioJson = JSON.stringify({
    streams: [{
      name: '中'.repeat(stremioCjkCount),
      url: `${DEMO_HOST}/video.m3u8`
    }]
  });
  assert.ok(bigStremioJson.length < MAX_STREMIO_JSON_BYTES);
  assert.throws(() => parseStremioStreams(bigStremioJson, 'stremio-1', 'Addon'), /BT_STREMIO_INVALID_RESPONSE/);
  assert.throws(() => parseStremioHttpStreams(bigStremioJson, 'stremio-1', 'Addon'), /BT_STREMIO_INVALID_RESPONSE/);
});

console.log(`\nALL ${passed} CHECKS PASSED`);
