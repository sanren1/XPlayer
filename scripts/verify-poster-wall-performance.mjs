import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { aggregatePosterWall, mergeGroupsByTmdbId } from '../entry/src/main/ets/media/PosterAggregateModel.ts';
import { buildFolderView } from '../entry/src/main/ets/media/FolderBrowseModel.ts';
import { RequestQueue } from '../entry/src/main/ets/media/PosterRequestQueue.ts';
import { scanCacheKey, encodeScan, decodeScan, SCAN_CACHE_TTL_MS } from '../entry/src/main/ets/data/ScanCacheModel.ts';

for (const size of [50, 200, 500]) {
  const videos = Array.from({ length: size }, (_, i) =>
    `/Show${Math.floor(i / 10)}.S01E${String(i % 10 + 1).padStart(2, '0')}.mkv`);
  const view = buildFolderView(videos, '');
  const start = performance.now();
  const groups = aggregatePosterWall('local', 'sample', '', view, new Map());
  const elapsed = performance.now() - start;
  console.log(`${size} 条，${groups.length} 组，${elapsed.toFixed(2)} ms`);
  assert.equal(groups.length, size / 10);
  assert.ok(elapsed < 100);
}

const home = (file) => readFileSync(new URL('../entry/src/main/ets/components/home/' + file, import.meta.url), 'utf8');
const folder = home('FolderContent.ets');
assert.doesNotMatch(folder, /private posterGrid\(/);
const view = home('PosterWallView.ets');
// Run the production data source with a controlled frame and count progress reads.
{
  const source = view.slice(view.indexOf('class PosterWallRow'), view.indexOf('@Component')).replace('export class', 'class');
  let frame;
  const rows = Function('POSTER_LAYOUT_CACHE_VERSION', 'PosterAggregator', 'mergeGroupsByTmdbId', 'recordPosterMetric', 'setTimeout', 'clearTimeout',
    stripTypeScriptTypes(source) + '\nreturn new PosterWallDataSource()')(
    1, class { cancel() {} }, mergeGroupsByTmdbId, () => {}, callback => { frame = callback; return 1; }, () => { frame = undefined; });
  const groups = Array.from({ length: 300 }, (_, i) => ({
    kind: 'tv', id: String(i), matchKey: i < 2 ? 'shared' : String(i),
    seasons: [{ episodes: Array.from({ length: 10 }, (_, e) => ({ video: { relativePath: i + '/' + e } })) }]
  }));
  let reads = 0;
  rows.setTiles({ get(path) { reads++; return path === '0/0' ? { completed: true } : undefined; } });
  rows.hydrateFromSnapshot('sample|', { groups, posters: {}, titles: {} });
  frame?.();
  assert.equal(rows.getData(0).watchBadge, '已看 1/10');
  reads = 0;
  rows.setArtwork('shared', 'poster.jpg', 'Title');
  frame?.();
  assert.equal(reads, 0, 'artwork must not rescan episode progress');
  assert.equal(rows.getData(0).posterFile, 'poster.jpg');
  assert.equal(rows.getData(1).title, 'Title');
  assert.equal(rows.getData(2).posterFile, undefined);
  rows.setTiles(new Map());
  frame();
  assert.equal(rows.getData(0).watchBadge, undefined);
  const pending = rows.exportSnapshot('server', 'sample', '');
  rows.setArtwork('2', 'second.jpg', 'Second');
  assert.equal(pending.titles['2'], undefined, 'unpersisted search changes do not mutate a pending snapshot');
  assert.equal(rows.exportSnapshot('server', 'sample', ''), pending, 'reuse records for artwork updates');
  assert.equal(pending.titles['2'], 'Second');
  rows.setArtwork('2', undefined, 'Second');
  const last = rows.exportSnapshot('server', 'sample', '');
  assert.equal(last.posters['2'], undefined, 'removed artwork does not survive a rematch');
  assert.equal(rows.exportSnapshot('server', 'sample', '/next'), undefined);
  rows.hydrateFromSnapshot('sample|/next', { groups, posters: {}, titles: {} });
  rows.setArtwork('shared', 'next.jpg', 'Next');
  rows.exportSnapshot('server', 'sample', '/next');
  assert.equal(last.posters.shared, 'poster.jpg', 'switching directories preserves the previous pending save');
  rows.clearPosters();
  assert.equal(rows.getData(1).title, undefined);
}
// hasMergeCandidate must match real mergeGroupsByTmdbId results (no storm on conflicts or search filtering)
// and hydrateFromSnapshot must skip duplicate snapshots for the same scope.
{
  const source = view.slice(view.indexOf('class PosterWallRow'), view.indexOf('@Component')).replace('export class', 'class');
  let applyCount = 0;
  const rows = Function('POSTER_LAYOUT_CACHE_VERSION', 'PosterAggregator', 'mergeGroupsByTmdbId', 'recordPosterMetric', 'setTimeout', 'clearTimeout',
    stripTypeScriptTypes(source) + '\nreturn new PosterWallDataSource()')(
    1, class { cancel() {} }, mergeGroupsByTmdbId, (code) => { if (code === 'POSTER_BATCH_APPLY') applyCount += 1; },
    () => 1, () => {});
  const tvConflict = [
    { kind: 'tv', id: 'c1', matchKey: 'm1', title: 'Show A', parsed: { query: 'show a', year: 2020 },
      seasons: [{ season: 1, episodes: [{ video: { name: 'E01.mkv', relativePath: '/a/e1.mkv' }, season: 1, episode: 1, folderPath: '/a' }] }] },
    { kind: 'tv', id: 'c2', matchKey: 'm2', title: 'Show A', parsed: { query: 'show a', year: 2024 },
      seasons: [{ season: 1, episodes: [{ video: { name: 'E01.mkv', relativePath: '/b/e1.mkv' }, season: 1, episode: 1, folderPath: '/b' }] }] }
  ];
  const sameId = () => ({ id: 999, kind: 'tv', source: 'tmdb' });
  const snap = { version: 2, scopeKey: 's|', kind: 'server', rootId: 's', path: '', updatedAt: 12345, groups: tvConflict, posters: {}, titles: {} };
  rows.hydrateFromSnapshot('s|', snap);
  assert.equal(applyCount, 1);
  rows.hydrateFromSnapshot('s|', snap);
  assert.equal(applyCount, 1, 'identical snapshot ref must skip duplicate apply');
  rows.hydrateFromSnapshot('s|', { ...snap });
  assert.equal(applyCount, 1, 'identical snapshot updatedAt must skip duplicate apply');
  assert.equal(rows.hasMergeCandidate(sameId), false, 'conflicting TV groups refused by mergeGroupsByTmdbId must not trigger reapply loop');

  const tvComplementary = [
    { kind: 'tv', id: 's1', matchKey: 'k1', title: 'Series', parsed: { query: 'series', year: 2020 },
      seasons: [{ season: 1, episodes: [{ video: { name: 'S01E01.mkv', relativePath: '/s1/e1.mkv' }, season: 1, episode: 1, folderPath: '/s1' }] }] },
    { kind: 'tv', id: 's2', matchKey: 'k2', title: 'Series 2', parsed: { query: 'series 2', year: 2020 },
      seasons: [{ season: 2, episodes: [{ video: { name: 'S02E01.mkv', relativePath: '/s2/e1.mkv' }, season: 2, episode: 1, folderPath: '/s2' }] }] },
    { kind: 'movie', id: 'mv1', matchKey: 'km1', title: 'Other', parsed: { query: 'other', year: 2021 }, seasons: [] }
  ];
  let activeMatch = () => undefined;
  let searchOnlyFirst = false;
  rows.setGroupTransform((groups) => {
    const merged = mergeGroupsByTmdbId(groups, activeMatch);
    rows.recordMergedGroups(merged);
    return searchOnlyFirst ? merged.slice(0, 1) : merged;
  });
  rows.hydrateFromSnapshot('s|/comp', { version: 2, scopeKey: 's|/comp', kind: 'server', rootId: 's', path: '/comp', updatedAt: 200, groups: tvComplementary, posters: {}, titles: {} });
  assert.equal(rows.totalCount(), 3);
  searchOnlyFirst = true;
  rows.reapplyGroups();
  assert.equal(rows.totalCount(), 1);
  assert.equal(rows.hasMergeCandidate(activeMatch), false, 'search-filtered rows must not cause false-positive merge candidate');
  activeMatch = (k) => (k === 'k1' || k === 'k2') ? { id: 777, kind: 'tv', source: 'tmdb' } : undefined;
  assert.equal(rows.hasMergeCandidate(activeMatch), true, 'complementary TV groups with same TMDB id must trigger one merge');
  rows.reapplyGroups();
  assert.equal(rows.hasMergeCandidate(activeMatch), false, 'after reapplyGroups merges them, hasMergeCandidate must settle to false');
}
assert.match(view, /Grid\(this\.scroller\)[\s\S]*LazyForEach\([\s\S]*\.cachedCount\(2(?:,\s*true)?\)/);
assert.match(view, /\(row: PosterWallRow\): string => row\.id/);
assert.doesNotMatch(view.slice(view.indexOf('@Component')), /aggregatePosterWall\(|\.fileOf\(|accessSync/);
assert.match(home('PosterWall.ets'), /Image\([^\n]*\.sourceSize\(/);

// ---- R5 大目录性能 ----
const ets = (file) => readFileSync(new URL('../entry/src/main/ets/' + file, import.meta.url), 'utf8');

// 基准：纯分组耗时（1000 / 3000 条，平铺在当前目录与分散在已扫描子目录两种形态）。
for (const size of [1000, 3000]) {
  const flat = buildFolderView(Array.from({ length: size }, (_, i) =>
    `/Show${Math.floor(i / 10)}.S01E${String(i % 10 + 1).padStart(2, '0')}.mkv`), '');
  let start = performance.now();
  const flatGroups = aggregatePosterWall('server', 'sample', '', flat, new Map());
  const flatMs = performance.now() - start;
  const shows = size / 10;
  const folders = Array.from({ length: shows }, (_, i) => ({ name: `Show${i}`, path: `/Show${i}`, videoCount: -1 }));
  const children = new Map(folders.map((f) => [f.path, {
    folders: [], exists: true,
    videos: Array.from({ length: 10 }, (_, e) => ({ name: `E${String(e + 1).padStart(2, '0')}.mkv`, relativePath: `${f.path}/E${String(e + 1).padStart(2, '0')}.mkv` }))
  }]));
  start = performance.now();
  const nestedGroups = aggregatePosterWall('server', 'sample', '', { folders, videos: [], exists: true }, children);
  const nestedMs = performance.now() - start;
  console.log(`基准 ${size} 条：平铺 ${flatGroups.length} 组 ${flatMs.toFixed(1)} ms；子目录 ${nestedGroups.length} 组 ${nestedMs.toFixed(1)} ms`);
  assert.equal(flatGroups.length, shows);
  assert.equal(nestedGroups.length, shows);
}

// 分组结果必须是纯数据，才能跨 worker 传递（无函数、无类实例）。
{
  const folders = [{ name: 'Show', path: '/Show', videoCount: -1 }];
  const groups = aggregatePosterWall('server', 'r', '', { folders, videos: [{ name: 'Movie.2020.mkv', relativePath: '/Movie.2020.mkv', size: 5 }], exists: true },
    new Map([['/Show', { folders: [], exists: true, videos: [{ name: 'Show.S01E01.mkv', relativePath: '/Show/Show.S01E01.mkv' }] }]]));
  const plain = (v) => {
    if (v === null || v === undefined || typeof v !== 'object') { assert.notEqual(typeof v, 'function'); return; }
    assert.ok(Array.isArray(v) || Object.getPrototypeOf(v) === Object.prototype, 'plain object');
    Object.values(v).forEach(plain);
  };
  plain(groups);
  assert.deepEqual(structuredClone(groups), groups);
}

// taskpool 里的分组任务。
const task = ets('media/PosterAggregateTask.ets');
assert.match(task, /import \{ taskpool \} from '@kit\.ArkTS';/);
assert.match(task, /@Concurrent\s+function aggregateInWorker\(/);
assert.match(task, /aggregatePosterWall\(/);
assert.match(task, /new taskpool\.Task\(aggregateInWorker,/);
assert.match(task, /taskpool\.execute\(/);
assert.match(task, /const SYNC_LIMIT: number = 30;/, '少于 30 条才同步计算');
assert.match(task, /if \(mine === this\.token\)/, '旧任务结果按代号丢弃');
assert.match(task, /\.catch\(\(_: Object\)[\s\S]{0,300}aggregatePosterWall\(/, 'taskpool 失败时降级为同步');
assert.match(task, /BATCH_THRESHOLD: number = 500;/);
assert.match(task, /MIN_LARGE_GAP_MS: number = 250;/, '超过 500 条时拉开两次分组的间隔');
assert.match(task, /recordPosterMetric\('POSTER_AGG_WORKER'/);
assert.match(task, /recordPosterMetric\('POSTER_AGGREGATION'/);
const wallView = ets('components/home/PosterWallView.ets');
assert.doesNotMatch(wallView, /aggregatePosterWall/, '分组计算不在 UI 线程文件里');
assert.match(wallView, /new PosterAggregator\(\)/);
assert.match(wallView, /this\.aggregator\.submit\(/);
assert.match(wallView, /this\.aggregator\.cancel\(\)/);
assert.match(wallView, /recordPosterMetric\('POSTER_BATCH_APPLY'/, '记录主线程处理一批结果的耗时');
assert.match(wallView, /scope === this\.scope/, '结果到达时目录已变则丢弃');

// 请求队列：行为。
{
  const q = new RequestQueue(4);
  const gates = []; let running = 0; let peak = 0; const started = [];
  const job = (name) => () => new Promise((resolve) => {
    running += 1; peak = Math.max(peak, running); started.push(name);
    gates.push(() => { running -= 1; resolve(name); });
  });
  const results = ['a', 'b', 'c', 'd', 'e', 'f'].map((n) => q.run(n, job(n)));
  assert.equal(running, 4, '并发上限 4');
  assert.equal(q.waitingCount, 2);
  q.cancel('f');
  assert.deepEqual(await results[5], { cancelled: true, value: undefined }, '未开始的请求可撤下');
  q.cancel('a');
  assert.equal(q.waitingCount, 1, '已开始的请求撤不掉');
  gates.shift()();
  assert.deepEqual(await results[0], { cancelled: false, value: 'a' });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(started, ['a', 'b', 'c', 'd', 'e'], '空出名额后队首开始');
  const tail = q.run('g', job('g'));
  q.clear();
  assert.deepEqual(await tail, { cancelled: true, value: undefined }, 'clear 撤下全部排队项');
  assert.equal(q.waitingCount, 0);
  assert.ok(q.peakWaiting >= 2);
  assert.ok(peak <= 4);
  gates.forEach((g) => g());
}
{
  const q = new RequestQueue(1);
  const gate = []; q.run('x', () => new Promise((r) => gate.push(r)));
  const dropped = q.run('old', async () => 1);
  for (let i = 0; i < 48; i++) q.run(`k${i}`, async () => i);
  assert.equal((await dropped).cancelled, true, '排队超过 48 项时丢弃最旧的');
  assert.equal(q.waitingCount, 48);
  q.clear(); gate[0]();
}

// 请求队列：接线。
const queueSrc = ets('media/PosterRequestQueue.ts');
assert.match(queueSrc, /POSTER_QUEUE_CONCURRENCY: number = 4;/);
const session = ets('components/home/PosterWall.ets');
assert.match(session, /apiQueue: RequestQueue = new RequestQueue\(POSTER_QUEUE_CONCURRENCY\)/, 'TMDB 搜索/详情队列');
assert.match(session, /imageQueue: RequestQueue = new RequestQueue\(POSTER_QUEUE_CONCURRENCY\)/, '图片下载队列');
assert.match(session, /this\.apiQueue\.run\(key, \(\)[^\n]*matchWithStatus/);
assert.match(session, /this\.apiQueue\.run\(key, \(\)[^\n]*detail\(/, '详情补标题也走 TMDB 队列');
assert.match(session, /this\.imageQueue\.run\(key, \(\)[^\n]*poster(?:ForMatch)?\(/);
assert.match(session, /cancelQueued\(key: string\): void \{\s*this\.apiQueue\.cancel\(key\);\s*this\.imageQueue\.cancel\(key\);/, '不可见时撤下');
assert.match(session, /this\.asked\.delete\(key\)/, '被撤下的请求再次可见时重新发起');
assert.match(session, /dispose\(\): void \{[\s\S]*?this\.apiQueue\.clear\(\);[\s\S]*?this\.imageQueue\.clear\(\);/, '离开目录时清空队列');
assert.match(session, /recordPosterMetric\('POSTER_QUEUE_PEAK'/);
assert.match(wallView, /onHidden: \(g: PosterGroup\) => void/);
assert.match(wallView, /if \(!visible \|\| ratio <= 0\) \{?[^\n]*this\.onHidden\(/, '离开可见区时通知撤下');
assert.match(wallView, /this\.data\.after\(row, this\.columns\(\)\)/, '预取下一行');
const fc = ets('components/home/FolderContent.ets');
assert.match(fc, /onHidden: \(g: PosterGroup\) => this\.session\?\.cancelQueued\(g\.matchKey\)/);
assert.match(fc, /pathChanged\(\): void \{[\s\S]*?this\.dropPosterSession\(\)/, '换目录时丢弃会话与队列');
assert.match(fc, /rootChanged\(\): void \{[\s\S]*?this\.dropPosterSession\(\)/);
assert.match(fc, /aboutToDisappear\(\): void \{[\s\S]*?this\.dropPosterSession\(\)/);
const client = ets('media/TmdbClient.ets');
assert.match(client, /imageLimiter: AsyncLimiter = new AsyncLimiter\(MAX_IMAGE_CONCURRENT\)/, '图片与 API 请求不共用限流');
assert.match(client, /this\.imageLimiter\.run\(/);

// build / onVisible 路径没有同步文件 IO。
for (const f of ['components/home/PosterWallView.ets', 'components/home/PosterWall.ets', 'components/home/FolderContent.ets',
  'media/PosterAggregateTask.ets', 'data/ScanCache.ets', 'data/PosterCache.ets']) {
  assert.doesNotMatch(ets(f), /(?:accessSync|mkdirSync|renameSync|unlinkSync|readTextSync|writeSync|openSync|statSync|listFileSync)\(/, f);
}
const dl = client.slice(client.indexOf('private async download('), client.indexOf('private async requestRaw('));
assert.doesNotMatch(dl, /Sync\(/, '海报下载路径全部异步');
assert.match(dl, /await fs\.access\(target\)/);

// 持久扫描缓存：10 分钟，键为哈希，值只有名称。
{
  assert.equal(SCAN_CACHE_TTL_MS, 10 * 60 * 1000);
  const key = scanCacheKey('server-1', '/Media/动漫');
  assert.match(key, /^[0-9a-f]{16}$/);
  assert.ok(!key.includes('Media') && !key.includes('server'));
  assert.notEqual(key, scanCacheKey('server-1', '/Media/电影'));
  assert.notEqual(key, scanCacheKey('server-2', '/Media/动漫'));
  const views = new Map([['/Media/动漫/A', {
    exists: true,
    folders: [{ name: 'S1', path: '/Media/动漫/A/S1', videoCount: -1 }],
    videos: [{ name: 'a.mkv', relativePath: '/Media/动漫/A/a.mkv', size: 7, subtitlePaths: ['/x.srt'], networkProgress: { key: 'k' } }]
  }]]);
  const raw = encodeScan(views, 1000);
  const back = decodeScan(raw, 1000 + SCAN_CACHE_TTL_MS - 1);
  assert.deepEqual(back.get('/Media/动漫/A').folders, [{ name: 'S1', path: '/Media/动漫/A/S1', videoCount: -1 }]);
  assert.deepEqual(back.get('/Media/动漫/A').videos, [{ name: 'a.mkv', relativePath: '/Media/动漫/A/a.mkv', size: 7 }]);
  assert.ok(!raw.includes('subtitlePaths') && !raw.includes('networkProgress') && !raw.includes('/x.srt'), '不存字幕路径与进度');
  assert.equal(decodeScan(raw, 1000 + SCAN_CACHE_TTL_MS), undefined, '满 10 分钟即过期');
  assert.equal(decodeScan(raw, 999), undefined, '时间倒退视为无效');
  assert.equal(decodeScan('{oops', 1000), undefined);
  assert.equal(decodeScan('{"t":1000,"c":[["a",1,2]]}', 1001), undefined);
}
const cacheSrc = ets('data/ScanCache.ets');
assert.match(cacheSrc, /\$\{cacheDir\}\/scan`/, '放应用私有缓存目录');
assert.doesNotMatch(cacheSrc, /preferences|recordDiagnostic|console\.|hilog/, '不进偏好与日志');
assert.match(cacheSrc, /\.part/);
assert.match(fc, /peekDescendantDirectories\('server', this\.rootId, this\.path\)/, 'L1 同步命中');
assert.match(fc, /loadDescendantDirectories\('server', this\.rootId, this\.path\)/, 'L2 命中');
assert.match(fc, /silent \? [^\n]*:\s*onBatch/, '命中缓存后的刷新是静默的，不推送中间批次');
assert.match(fc, /saveDescendantDirectories\('server', this\.rootId, this\.path, result\)/);
assert.match(fc, /const SCAN_BATCH_THROTTLE_MS:\s*number\s*=\s*800;/, '扫描分批更新需节流至 800ms');
const onBatchSlice = fc.slice(fc.indexOf('const onBatch ='), fc.indexOf('void this.scanChildren('));
assert.match(onBatchSlice, /SCAN_BATCH_THROTTLE_MS/, 'onBatch 定时器使用 SCAN_BATCH_THROTTLE_MS');
assert.doesNotMatch(onBatchSlice, /animateTo\(/, 'onBatch 不得包裹 animateTo 避免主线程卡顿');
const sb = ets('media/ServerBrowser.ets');
const sbLimiter = sb.match(/posterScanLimiter:\s*AsyncLimiter\s*=\s*new\s+AsyncLimiter\((\d+)\)/);
assert.ok(sbLimiter && Number(sbLimiter[1]) >= 1 && Number(sbLimiter[1]) <= 2, 'posterScanLimiter 并发上限 <= 2');
