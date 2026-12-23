# 聚合发现页与多分类 BT/JSON 订阅源实施计划

对应设计：[2026-12-23-aggregate-discovery-and-sources-design.md](./2026-12-23-aggregate-discovery-and-sources-design.md)  
日期：2026-12-23

---

## 分批实施与验收计划

### Batch 1 — 订阅源分类、Torznab 兼容与公开影视 JSON 源底座
**目标**：完成数据源模型、解析器、检索服务与设置页分类管理，全部保持向下兼容。

**涉及文件**：
- 修改 `entry/src/main/ets/media/BtSubscriptionModel.ts`：
  - 新增 `BtSourceCategory = 'anime' | 'tv' | 'movie' | 'other'`、`BT_SOURCE_CATEGORIES`、`BtJsonAdapterKind = 'yts' | 'eztv' | 'knaben'`。
  - `BtSourceRule` 扩展 `factoryId: 'rss' | 'json' | 'web-selector'`、可选 `categories?: Array<BtSourceCategory>`、可选 `jsonAdapter?: BtJsonAdapterKind`。
  - `BtSubscriptionState` 扩展 `categoryOverrides: Record<string, Array<BtSourceCategory>>`；新增 `effectiveBtSourceCategories(rule, overrides)`、`normalizeBtSourceCategories(raw)`、`ruleMatchesCategory(rule, category, overrides)`。
  - `parseBtSubscription()` 兼容 `XPlayer-Sources` v1 中新增可选 `categories`、`type: 'json'`、`adapter`。
- 修改 `entry/src/main/ets/media/BtSubscriptionService.ets`：
  - `listRules()` / `activeSearchRules(category?)` / `activeRssRules()` 返回合并 `categoryOverrides` 后的规则，刷新远端订阅保留 `categoryOverrides`。
  - 新增 `setRuleCategories(ruleId, categories)`；`addCustomSite` / `updateCustomSite` 支持可选分类和协议类型（`rss` / `json` + `jsonAdapter`）。
- 修改 `entry/src/main/ets/media/BtRssModel.ts`：
  - `BtResourceItem` / `BtResourceOffer` / `BtMergedResourceItem` 新增可选 `seeders?: number`（`mergeCrossSiteItems` 聚合取最大 `seeders`）。
  - 流式 XML 解析兼容 `<torznab:attr name="size|seeders|magneturl|infohash" value="..."/>`。
- 新增 `entry/src/main/ets/media/BtJsonModel.ts`（纯 `.ts`）：
  - 解析 `yts` / `eztv` / `knaben` 三种公开影视 JSON API 响应并输出标准 `Array<BtResourceItem>`（含 `seeders`、画质、体积、`infoHash`、`magnetUrl`），复用 `parseAnitomy` 补全分辨率/集数。
  - 响应上限 `MAX_BT_JSON_BYTES = 4 * 1024 * 1024`，严格字段校验。
- 新增 `entry/src/main/ets/media/BtJsonSourceClient.ets`：
  - 使用 `fetchBtHttp` 请求 JSON 源（`yts` / `eztv` / `knaben`），调用 `BtJsonModel.parseBtJsonResponse()`。
- 修改 `entry/src/main/ets/media/BtSourceService.ets`：
  - 新增按分类查询入口 `queryByCategory(keyword, category, site, endpoints, cacheDir, onBatch?)`（旧 `query()` 保留兼容）。
  - `collect()` 按 `rule.factoryId` 分发到 `GenericRssClient` 或 `BtJsonSourceClient`。
- 修改 `entry/src/main/ets/components/settings/pages/BtSettingsPage.ets` 与 `entry/src/main/ets/components/settings/dialogs/BtCustomSiteDialog.ets`：
  - 「数据源管理」增加分类筛选胶囊（全部/动漫/剧集/电影/其他）、源分类标签展示与多选编辑弹窗（保存后触发 `btSourcesRevision` 递增）。
  - 自定义站点弹窗支持选择分类与协议（RSS / JSON 适配器）。
- 新增校验脚本 `scripts/verify-bt-sources-v2.mjs`：离线验证分类解析/覆写、Torznab XML 提取、`yts`/`eztv`/`knaben` JSON 解析与 `seeders` 跨站合并。

---

### Batch 2 — 发现元数据与本地/服务器聚合匹配
**目标**：补齐 Bangumi 周更表/详情、TMDB 热门/更新/搜索接口，并实现毫秒级本地 SQLite 索引匹配 + Jellyfin/Emby 按需搜索。

**涉及文件**：
- 修改 `entry/src/main/ets/media/BangumiModel.ts` 与 `entry/src/main/ets/media/BangumiClient.ets`：
  - 新增 `BangumiCalendarDay` / `BangumiCalendarEntry` / `BangumiSubjectDetail` 解析与接口：`fetchCalendar(cacheDir)`（`GET /calendar`，6 小时磁盘缓存）、`searchAnimeSubjects(keyword)`（`POST /v0/search/subjects`，`type: [2]`）、`fetchSubjectDetail(id)`（`GET /v0/subjects/{id}`）。
- 修改 `entry/src/main/ets/media/TmdbModel.ts` 与 `entry/src/main/ets/media/TmdbClient.ets`：
  - 新增榜单与搜索接口：`trending(kind, cacheDir)`（`/3/trending/{tv|movie}/week`）、`onTheAir(cacheDir)`（`/3/tv/on_the_air`）、`nowPlaying(cacheDir)`（`/3/movie/now_playing`）、`searchMedia(kind, query)`（`/3/search/{tv|movie}`），榜单带 6 小时磁盘缓存，海报复用 `PosterCache`。
- 新增 `entry/src/main/ets/media/AggregateDiscoveryModel.ts`（纯 `.ts`）：
  - 定义 `DiscoveryCategory`、`DiscoveryWorkItem`、`OwnedMediaSourceBadge`、`OwnedMediaMatch`、候选 BT 搜索关键词生成器 `buildBtSearchKeywords(work)`、规范化标题+年份保守匹配函数 `matchWorkAgainstCandidate()`。
- 新增 `entry/src/main/ets/media/AggregateLibraryMatcher.ets`：
  - 读取 `MediaLibraryIndex.shared()`（`xplayer_library.db` 的 `poster_layouts`、`dir_entries`、`media_server_lists`）与 `PosterMatchStore`，提供：
    1. `buildOwnedSnapshot()`：一次性构建内存快照，供海报墙毫秒级批量打「本地 / 服务器」徽标与「全部 / 已有」筛选。
    2. `matchWorkDetailed(work)`：结合快照 + 对已连接 Jellyfin/Emby 并发轻量服务端搜索，返回可直接播放/可跳转原详情页的 `Array<OwnedMediaMatch>`。
    3. `searchOwnedFiles(keyword)`：供「其他」页关键词搜索时置顶匹配本地/服务器视频文件。
- 新增校验脚本 `scripts/verify-aggregate-matching.mjs`：验证 Bangumi 日历解析、关键词候选生成、TMDB ID 与标题+年份保守匹配逻辑。

---

### Batch 3 — 聚合页四分类 UI 与独立聚合作品详情页
**目标**：将原 BT 搜索页升级为「聚合」四分类发现页，并落地独立的 `AggregateDetailPage`。

**涉及文件**：
- 导航更名：
  - `entry/src/main/ets/components/home/FloatingSidebar.ets`：「BT 搜索」→「聚合」（保留「下载管理」）。
  - `entry/src/main/ets/components/home/NarrowHome.ets`：底栏「资源」→「聚合」。
- 新增通用海报卡片 `entry/src/main/ets/components/bt/DiscoveryPosterCard.ets`：
  - 2:3 圆角无描边卡片，支持封面加载、占位图标、两行标题、评分/年份轻信息、以及右上角「本地 / 服务器」已有徽标。
- 升级 `entry/src/main/ets/components/bt/BtBrowseContent.ets`（拆分子组件避免单文件过长，如 `AggregateHeader.ets` / `AggregateOtherList.ets`）：
  - 顶部悬浮胶囊集成 4 分类分段（`动漫 / 剧集 / 电影 / 其他`）+ 搜索框 + 窄屏下载管理按钮。
  - 动漫页：周一~周日胶囊（默认当天）+ `全部 / 已有` 快捷筛选 + 海报墙 + Bangumi 作品搜索。
  - 剧集页：`热播 / 近期更新` + `全部 / 已有` + 海报墙 + TMDB 搜索；无 TMDB Key 时按方案 A 顶栏轻提示去设置 + 下方退回 `tv` 分类 BT 列表与搜索。
  - 电影页：`本周热门 / 近期新片` + `全部 / 已有` + 海报墙 + TMDB 搜索；无 TMDB Key 时同方案 A。
  - 其他页：保留最新资源流 + 直接关键词搜索（置顶展示本地/服务器已索引文件匹配结果）+ 原筛选弹窗与手动添加磁力/种子。
- 新增独立详情页：
  - `entry/src/main/ets/components/bt/AggregateDetailBridge.ets`
  - `entry/src/main/ets/pages/AggregateDetailPage.ets`
  - 注册路由至 `entry/src/main/resources/base/profile/main_pages.json`。
  - 顶部沉浸 Hero + 「已有来源」区（置顶、可直播/打开原详情页）+ 「BT 资源」区（异步并发查当前分类源、可一键切换关键词胶囊、画质/字幕组/来源/做种数排序筛选、复用 `BtFilePickerDialog` / `BtBufferDialog` / `LocalTargetSheet`）。

---

### Batch 4 — 验证、构建、`XPlayer-Sources` 示例与真机安装
**目标**：全量契约检查、ArkTS HAP 构建、自动检测真机安装，并提供可直接合入 `sanren1/XPlayer-Sources` 的分类与 JSON 源配置示例。

**验收命令**：
1. `node scripts/verify-bt-sources-v2.mjs`
2. `node scripts/verify-aggregate-matching.mjs`
3. `node scripts/verify-hash-audit.mjs`（确认变更均为有意且审阅后再评估）
4. 全量 `scripts/verify-*.mjs` 全部通过
5. DevEco `hvigorw.js assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --no-daemon` 零错误通过
6. `hdc list targets` 检测设备，若存在则执行 `hdc install -r entry/build/default/outputs/default/entry-default-signed.hap`
