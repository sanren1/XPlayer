import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');

function readEts(relPath) {
  return fs.readFileSync(path.join(rootDir, 'entry/src/main/ets', relPath), 'utf8');
}

const macCms = await import(new URL('../entry/src/main/ets/media/MacCmsModel.ts', import.meta.url));

const HTTPS = 'https' + '://';
const EX = 'mock' + '.local';

// 1. extractMacCmsQualityTag unit tests
assert.equal(macCms.extractMacCmsQualityTag(undefined, '更新至第12集', '第01集', 'lzm3u8'), undefined);
assert.equal(macCms.extractMacCmsQualityTag('', '全24集', '正片', '官方线路'), undefined);
assert.equal(macCms.extractMacCmsQualityTag(undefined, 'HDR10', 'EP01', 'batch'), undefined, 'must not false-match HD in HDR or TC in batch');
assert.equal(macCms.extractMacCmsQualityTag(undefined, 'STATS', 'EP02', 'ABCDEF'), undefined, 'must not false-match TS/BD inside words');

assert.equal(macCms.extractMacCmsQualityTag(undefined, 'HD', '4K修复', 'route1'), '4K');
assert.equal(macCms.extractMacCmsQualityTag('2160p', '1080p', '第01集', 'route1'), '4K');
assert.equal(macCms.extractMacCmsQualityTag(undefined, 'HD2160P', '正片', 'route1'), '4K');
assert.equal(macCms.extractMacCmsQualityTag(undefined, '更新至1080p', 'HD中字', 'route1'), 'HD', 'episodeLabel has highest priority');
assert.equal(macCms.extractMacCmsQualityTag('1080p', '720p', '正片', 'HD线路'), '1080p', 'version precedes remarks and routeName');
assert.equal(macCms.extractMacCmsQualityTag(undefined, 'HD1080i中字', '第01集', 'route1'), '1080p');
assert.equal(macCms.extractMacCmsQualityTag(undefined, '720P', '正片', 'route1'), '720p');
assert.equal(macCms.extractMacCmsQualityTag(undefined, '蓝光原盘', '正片', 'route1'), '蓝光');
assert.equal(macCms.extractMacCmsQualityTag('BluRay', undefined, '第01集', 'route1'), '蓝光');
assert.equal(macCms.extractMacCmsQualityTag('BD中字', undefined, '第01集', 'route1'), '蓝光');
assert.equal(macCms.extractMacCmsQualityTag(undefined, '超清国语', '第01集', 'route1'), 'HD');
assert.equal(macCms.extractMacCmsQualityTag(undefined, '高清修复', '第01集', 'route1'), 'HD');
assert.equal(macCms.extractMacCmsQualityTag(undefined, 'TC抢先版', '正片', 'route1'), '抢先版');
assert.equal(macCms.extractMacCmsQualityTag(undefined, 'TS枪版', '正片', 'route1'), '抢先版');
assert.equal(macCms.extractMacCmsQualityTag(undefined, undefined, '第01集', '高清线路'), 'HD');

// 2. parseMacCmsSearchResponse reads vod_version & parseMacCmsPlayRoutes propagates resolution
const apiUrl = `${HTTPS}vod.${EX}/api.php/provide/vod`;
const searchJson = JSON.stringify({
  list: [
    {
      vod_id: 2001,
      vod_name: '测试电影',
      vod_version: '1080P',
      vod_remarks: 'HD中字',
      vod_play_from: 'lzm3u8$$$backup',
      vod_play_note: '$$$',
      vod_play_url: `4K臻彩$${HTTPS}cdn.${EX}/4k.m3u8#正片$${HTTPS}cdn.${EX}/main.m3u8$$$第01集$${HTTPS}share.${EX}/play/1`
    },
    {
      vod_id: 2002,
      vod_name: '无标签剧集',
      vod_remarks: '更新至第3集',
      vod_play_from: 'lzm3u8',
      vod_play_note: '$$$',
      vod_play_url: `第01集$${HTTPS}cdn.${EX}/ep1.m3u8`
    }
  ]
});
const works = macCms.parseMacCmsSearchResponse(searchJson, apiUrl);
assert.equal(works.length, 2);
assert.equal(works[0].version, '1080P');
assert.equal(works[1].version, undefined);

const movieRoutes = macCms.parseMacCmsPlayRoutes(works[0], 'rule-1', '测试站', apiUrl);
assert.equal(movieRoutes.length, 2);
assert.equal(movieRoutes[0].episodes[0].streams[0].resolution, '4K');
assert.equal(movieRoutes[0].episodes[1].streams[0].resolution, '1080p');
assert.equal(movieRoutes[1].episodes[0].streams[0].resolution, '1080p');

const unknownRoutes = macCms.parseMacCmsPlayRoutes(works[1], 'rule-1', '测试站', apiUrl);
assert.equal(unknownRoutes[0].episodes[0].streams[0].resolution, undefined, 'must not fabricate resolution');

// 3. Static contracts for VodSourceService.ets
const vodSvc = readEts('media/VodSourceService.ets');
assert.match(vodSvc, /const WEB_SOURCE_CONCURRENCY: number = 8;/);
assert.match(vodSvc, /onProgress\?: \(completed: number, total: number\) => void/);
assert.match(vodSvc, /onProgress\(0, runnable\.length\)/);
assert.match(vodSvc, /completedCount \+= 1;\s*if \(onProgress !== undefined\)/);
assert.doesNotMatch(vodSvc, /\bconsole\.|\bhilog\./);

// 4. Static contracts for AggregateDetailPage.ets
const detail = readEts('pages/AggregateDetailPage.ets');
assert.match(detail, /`online:\$\{card\.key\}:\$\{card\.sources\.length\}:\$\{card\.title\}`/);
assert.match(detail, /`mweb:\$\{option\.sourceId\}:\$\{option\.candidates\.length\}:\$\{option\.workTitle\}`/);
assert.match(detail, /registerUpdater:/);
assert.match(detail, /activeOnlineSheetCardKey/);
assert.match(detail, /onlineSheetUpdater/);
assert.match(detail, /this\.findOnlineEpisodeCard\(card\.key\) \?\? card/);
assert.match(detail, /@State private webSearchProgressText: string = '';/);
assert.match(detail, /inspectOnlineSourceBadges/);
assert.match(detail, /Text\('直链'\)/);
assert.match(detail, /if \(this\.sheetLoading\)/);
assert.doesNotMatch(detail, /\.border\(/);
assert.doesNotMatch(detail, /\bconsole\.|\bhilog\./);
assert.doesNotMatch(detail, /sys\.symbol\.play_circle\)/);

// Verify loadRoutesForGroups fallback tasks call syncWebRoutesList in both then & catch
const lrStart = detail.indexOf('private async loadRoutesForGroups(');
const lrEnd = detail.indexOf('private confirmPlainHttpRule(', lrStart);
assert.ok(lrStart >= 0 && lrEnd > lrStart);
const lrBody = detail.slice(lrStart, lrEnd);
const syncMatches = lrBody.match(/this\.syncWebRoutesList\(\);/g) ?? [];
assert.ok(syncMatches.length >= 4, `expected syncWebRoutesList in empty guard, then, catch, and final (got ${syncMatches.length})`);

// 5. Static contracts for BtBrowseContent.ets
const browse = readEts('components/bt/BtBrowseContent.ets');
assert.match(browse, /@State private webSearchProgressText: string = '';/);
assert.match(browse, /`在线源结果 · 加载中 \$\{this\.webSearchProgressText\}`/);
assert.match(browse, /this\.webSearchProgressText = total > 0 \? `\$\{completed\}\/\$\{total\}` : '';/);
assert.match(browse, /if \(this\.loading \|\| \(this\.webSearchLoading && this\.filteredItems\(\)\.length === 0 && this\.webSearchHits\.length === 0\)\)/);
assert.match(browse, /VodSourceService\.getSessionAllowedHttpRuleIds\(\)/);
assert.doesNotMatch(browse, /\bconsole\.|\bhilog\./);

// 6. Session-level HTTP authorization & incremental batch confirmation contracts
assert.match(vodSvc, /private static readonly sessionAllowedHttpRuleIds:\s*Set<string>\s*=\s*new Set<string>\(\);/);
assert.match(vodSvc, /static getSessionAllowedHttpRuleIds\(\):\s*Set<string>/);
assert.match(vodSvc, /static allowSessionHttpRuleIds\(ruleIds:\s*ReadonlyArray<string>\):\s*void/);
assert.match(vodSvc, /static allowSessionHttpRuleId\(ruleId:\s*string\):\s*void/);
assert.match(vodSvc, /static async searchSpecificOnlineRules\(/);
assert.match(detail, /this\.allowedHttpRuleIds = VodSourceService\.getSessionAllowedHttpRuleIds\(\);/);
assert.match(detail, /VodSourceService\.allowSessionHttpRuleId\(rule\.id\);/);
assert.match(detail, /private async activateAllPendingHttpRules\(\): Promise<void>/);
assert.match(detail, /VodSourceService\.allowSessionHttpRuleIds\(ids\);/);
assert.match(detail, /const targetAllowHttp: boolean = this\.allowedHttpRuleIds\.has\(targetRule\.id\);/);
assert.match(detail, /允许 \$\{this\.webPendingHttpRules\.length\} 个 HTTP 源/);

const actStart = detail.indexOf('private async activateAllPendingHttpRules(');
const actEnd = detail.indexOf('private startSniff(', actStart);
assert.ok(actStart >= 0 && actEnd > actStart);
const actBody = detail.slice(actStart, actEnd);
assert.match(actBody, /VodSourceService\.searchSpecificOnlineRules\(/);
assert.doesNotMatch(actBody, /loadOnlineWebSources\(/);
assert.doesNotMatch(actBody, /webRoutesBySource\.clear\(\)/);

console.log('verify-vod-queue-and-quality: ALL PASSED');
