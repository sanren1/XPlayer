# 聚合页筛选重构、其他页过滤修复与想看/看过标记设计

日期：2026-12-27

## 1. 背景与现状诊断

### 1.1 「其他」页筛选为何导致部分数据源不显示资源
经代码检查与实时接口复测，存在两类原因（**接口请求层真缺陷** + **筛选层问题**）：

1. **接口请求层真缺陷（导致「其他」页默认态部分数据源无结果或报错）**：
   - **`Knaben 聚合`（核心根因）**：[BtJsonSourceClient.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/media/BtJsonSourceClient.ets#L92-L98) 在空关键词浏览时向 `https://api.knaben.org/v1` 发送了 `{"query":"","size":50,"order_by":"date","order_direction":"desc"}`。实测 Knaben API 收到 `"query":""` 会静默返回 `200 {"hits":[],"total":{"value":0}}`（0 条且不报错），导致一选 `Knaben 聚合` 就变空；而**省略 `query` 字段**（`{"size":50,"order_by":"date","order_direction":"desc"}`）可立刻返回 50 条最新资源。
   - **`BitSearch (SolidTorrents)`**：[BtSubscriptionModel.ts](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/media/BtSubscriptionModel.ts#L154-L171) 未配置 `latestUrl`，空关键词时代码把空串填入 `searchUrl`（`q=`）发出请求，服务端返回 **HTTP 400** 并触发失败横幅，使空态显示「可用数据源中没有匹配资源」。
   - **`Torrents-CSV`**：内置 `latestUrl`（`https://torrents-csv.com/service/new`）实测返回 **HTTP 404**，而搜索接口 `service/search?q=...` 正常（HTTP 200）。
2. **筛选层叠加问题**：
   - **硬编码画质与严格字段匹配导致缺字段条目整源被滤空**：`filteredItems()` 在勾选 `selectedResolutions`（硬编码 `2160p / 1080p / 720p`）或 `selectedSubgroups` 时，要求 `item.resolution !== undefined` / `item.subgroup !== undefined`。大量综合源条目标题未按固定格式标注分辨率或压制组，勾选后会整批消失。
   - **「数据源」列出 0 结果源**：浮层直接渲染 `this.sources` 全部分类规则，包括纯中文搜索时因英文源策略跳过返回 0 条的源，或仅支持搜索、无最新列表的源。
   - **跨查询筛选条件残留**：切换关键词重新搜索时，`selectedResolutions` 未按新结果裁剪，`selectedSites` 也仅校验源规则是否存在而未校验本次是否有命中。
   - **「字幕组」筛选错位**：目前 `collectSubgroups(this.items)` 确实是从当前结果动态提取，并非硬编码；但它按顺序截断前 60 个、不按频次排，且把欧美/综合源里的英文压制组或 RSS `<author>` 当作「字幕组」展示，YTS 等无该字段的源一旦勾选就会被全量排空，不适合作为「其他」页通用筛选项（仅动漫详情页单集弹层的「按字幕组」分组开关符合场景）。

### 1.2 题材 / 类型数据现状
- **电影 / 剧集（TMDB）**：TMDB 接口本身返回 `genre_ids`，`discover/movie` 与 `discover/tv` 原生支持 `with_genres` 服务端筛选；目前发现页模型（`TmdbDiscoveryItem` / `DiscoveryWorkItem`）尚未透传 `genre_ids`，`discoveryDiscoverUrl` 尚未支持 `with_genres`。
- **动漫（Bangumi / Mikan）**：周更表接口（Bangumi `/calendar` 与 Mikan 首页 HTML）仅提供 `weekday`、`rating`、`airDate`，**不返回题材标签**。按「只展示真实数据、不伪造分类」原则，动漫页不在周更表里硬造题材标签，提供真实存在的「状态 + 评分」筛选。

---

## 2. 设计方案

### 2.1 「其他」页数据源拉取修复、筛选修复与独立胶囊栏

1. **修复「其他」页默认无词浏览的三个接口缺陷**：
   - **`Knaben 聚合`（`BtJsonSourceClient.ets`）**：`KnabenQueryBody.query` 改为可选字段；当 `trimmedKeyword.length === 0` 时**省略 `query`**（仅发送 `size`、`order_by: 'date'`、`order_direction: 'desc'` 及可选 `categories`），让 Knaben 正常返回最新 50 条资源而不再静默返回 `hits: []`。
   - **`BitSearch` / 仅搜索型 `generic` JSON 源（`BtJsonSourceClient.ets`）**：当 `trimmedKeyword.length === 0` 且规则无 `latestUrl` 且 `searchUrl` 包含 `{keyword}` 时，直接返回 `[]` 而不再发出 `q=` 触发 HTTP 400 假报错。
   - **`Torrents-CSV`（`BtSubscriptionModel.ts` + `BtSubscriptionService.ets`）**：移除已失效（HTTP 404）的 `latestUrl: 'https://torrents-csv.com/service/new'`，并将 `MOVIE_TV_JSON_SEED_VERSION` 升至 `6` 迁移已有缓存，避免打开「其他」页默认挂红条；有关键词搜索时继续正常走 `service/search`。
2. **移除通用「字幕组」筛选**：
   - 从 `BtBrowseContent.ets` 的 BT 筛选浮层中移除「字幕组」区及 `selectedSubgroups` 状态。
   - 保留动漫详情页 `AggregateDetailPage.ets` 单集弹层内现有的「按字幕组」分组开关不变。
2. **「数据源」与「画质」全面动态化并带命中计数**：
   - **数据源**：基于当前结果 `this.items` 统计各数据源实际返回的条目数，仅展示命中数 > 0 的数据源并附带条数（如 `Knaben 聚合 (38)`）；若已选数据源在新查询结果中命中为 0，查询完成后自动清除失效勾选。
   - **画质**：基于当前结果（若已选数据源则在该子集内统计）动态提取实际存在的清晰度（按 `2160p > 1080p > 720p > 其他` 排序并显示条数），不再写死三档；新查询完成后自动清除不再存在的画质勾选。
   - **仅看有种**：当当前结果同时包含 `seeders > 0` 与无种/未知条目时动态显示「仅看有种」开关，避免在纯无种统计源上出现无效选项。
   - **排序**：保留 `最新` / `体积` / `做种数`，底部保留「重置筛选」。
3. **筛选按钮移出搜索栏，独立到下方副栏胶囊**：
   - `searchCapsule()` 统一只保留 `🔍 输入框 + [搜索]`，四个标签视觉宽度与节奏完全一致。
   - 「其他」页下方副栏 `subControlRow()` 改为独立胶囊行：左侧「添加磁力 / 种子」玻璃胶囊，右侧「筛选」玻璃胶囊（与动漫/剧集/电影页的右侧「筛选」胶囊对齐，保持跨标签位置一致）。
   - 无 TMDB Key 回退为 BT 模式的剧集/电影页，同样在副栏提示条旁/右侧提供独立「筛选」胶囊，不丢筛选能力。

### 2.2 「想看 / 看过」标记体系与持久化

1. **持久化存储（新建 `WatchMarkModel.ts` + `WatchMarkStore.ets`）**：
   - 使用独立 Preferences 文件 `xplayer-watchlist`（参考 `PosterMatchStore` / `BtProgressStore`：模块级 `Map<string, WatchMarkRecord>` 同步内存缓存 + `writeTail` 串行落盘），不占用 `xplayer-settings`，也不受清空海报缓存 DB 影响。
   - `WatchMarkRecord` 主键复用 `DiscoveryWorkItem.key`（`bgm:<id>` / `tmdb:movie:<id>` / `tmdb:tv:<id>`），字段包含：
     - `key`、`status: 'want' | 'watched'`、`updatedAtMs`
     - 作品轻量快照：`category`、`title`、`originalTitle?`、`year?`、`rating?`、`posterUrl?`、`tmdbPosterPath?`、`tmdbId?`、`bangumiId?`、`imdbId?`、`weekday?`、`genreIds?`
   - 借助轻量快照，用户在发现页筛选「想看」或「看过」时，可以直接展示该分类下的**全部已标记作品**（按最近标记倒序），不受当前榜单页数或周更日限制，且点击可直接进入详情页。
   - 通过递增 `watchMarkVersion`（`@Provide('watchMarkVersion')` / `@Consume('watchMarkVersion')` + `AppStorage` 同步），详情页与聚合页双向即时同步，海报卡片无需整卡重建。

2. **聚合页海报卡片长按 / 右键菜单与角标（`DiscoveryPosterCard.ets`）**：
   - 遵循现有 `PosterWallView.ets` / `FolderContent.ets` 规范，同时绑定 `ResponseType.LongPress`（`preview: MenuPreviewMode.NONE`）与 `ResponseType.RightClick`，浮层材质使用 `immersiveMenuMaterial(...)`。
   - 菜单项（短文案 + `*_fill` HM Symbol）：
     - 未标记：`标记想看`（`star_fill`）、`标记看过`（`checkmark_circle_fill`）
     - 已标「想看」：`取消想看`（`xmark_circle_fill`）、`标记看过`（`checkmark_circle_fill`）
     - 已标「看过」：`标记想看`（`star_fill`）、`取消看过`（`xmark_circle_fill`）
   - 卡片角标：保留右上角（`TopEnd`）现有的「本地 / 服务器」角标；在**左上角（`TopStart`）**新增紧凑胶囊角标显示 `想看` / `看过`，互不遮挡。

3. **详情页标记按钮（`AggregateDetailPage.ets`）**：
   - 在 `heroSection()` 顶栏右侧（与左侧返回按钮对称）或元信息标签下方，放置两个紧凑玻璃胶囊按钮：`想看`（`star_fill`）与 `看过`（`checkmark_circle_fill`）。
   - 选中态高亮为 `DETAIL_ACCENT_SOFT` + 主色文字/图标；再次点击当前选中项取消标记，点击另一项直接切换。
   - 覆盖 `anime` / `tv` / `movie` 三类详情页，写入 `WatchMarkStore` 并递增 `AppStorage` 中的 `watchMarkVersion`。

### 2.3 发现页统一「筛选」按钮与题材 / 类型筛选

1. **「全部 / 已有」升级为统一「筛选」玻璃胶囊按钮**：
   - 动漫、剧集、电影（发现模式）副栏右侧由原 2 段 `InteractiveSegmentBar` 改为与「其他」页一致的独立「筛选」玻璃胶囊（`GlassSurface` + 短文案 + `chevron_down`）。
   - 按钮文案动态反映激活态：默认显示 `筛选`；仅激活一项状态或题材时显示该简称（如 `想看`、`科幻`）；同时激活多项时显示 `筛选 · N` 并主色高亮。
   - 点击弹出 `bindPopup` 玻璃浮层（复用 `GlassSurface` + `BtFilterChip`）：
     - **状态（单选）**：`全部` / `已有` / `想看` / `看过`
     - **题材 / 类型（按页面定制，单选，含「全部」）**：
       - **电影（`movie`）**：`全部`、`动作 (28)`、`科幻 (878)`、`剧情 (18)`、`喜剧 (35)`、`悬疑 (9648)`、`惊悚 (53)`、`犯罪 (80)`、`动画 (16)`、`冒险 (12)`、`奇幻 (14)`、`爱情 (10749)`、`纪录 (99)`、`战争 (10752)`、`恐怖 (27)`
       - **剧集（`tv`）**：`全部`、`剧情 (18)`、`喜剧 (35)`、`科幻奇幻 (10765)`、`犯罪 (80)`、`悬疑 (9648)`、`动作冒险 (10759)`、`动画 (16)`、`纪录 (99)`、`家庭 (10751)`、`真人秀 (10764)`
       - **动漫（`anime`）**：因周更表无题材字段，提供真实数据的「评分」筛选项：`全部`、`7.5 分以上`、`8.0 分以上`（若当前周更/搜索项无评分则过滤逻辑保持透明，不伪造标签）。
     - 底部提供「重置筛选」。

2. **TMDB 题材筛选数据链路（`TmdbModel.ts` / `TmdbClient.ets` / `AggregateDiscoveryModel.ts`）**：
   - `RawTmdbDiscoveryEntry`、`TmdbDiscoveryItem`、`DiscoveryWorkItem` 透传 `genreIds?: ReadonlyArray<number>`（解析 `genre_ids` 合法正整数数组）。
   - `discoveryDiscoverUrl` 与 `TmdbClient.discoverPopular` 增加可选 `genreId?: number`，有值时附带 `with_genres=${genreId}` 并使用独立缓存键 `aggregate-tmdb-discover-${kind}-g${genreId}.json`。
   - 筛选策略：
     - 在剧集/电影「全部」看板且状态为 `全部` / `已有` 时，切换题材触发服务端 `discover/{kind}?with_genres=<id>` 拉取，并保持「加载更多」分页能力，确保任意冷门题材也有完整片库。
     - 在「热播 / 本周热门 / 近期更新 / 近期新片 / 搜索结果 / 想看 / 看过」下切换题材时，基于作品已携带的 `genreIds` 在本地即时过滤，无需破坏当前榜单或片单。

---

## 3. 涉及文件与契约保护

- **新增**：
  - `entry/src/main/ets/media/WatchMarkModel.ts`（纯逻辑：类型、快照转换、状态切换与序列化/反序列化，便于 `scripts/verify-*.mjs` 单测）
  - `entry/src/main/ets/data/WatchMarkStore.ets`（`xplayer-watchlist` Preferences 持久化与内存缓存）
  - `scripts/verify-discovery-watchlist-filters.mjs`（纯逻辑与 UI 契约检查）
- **修改**：
  - `entry/src/main/ets/media/BtJsonSourceClient.ets`、`entry/src/main/ets/media/BtSubscriptionModel.ts`、`entry/src/main/ets/media/BtSubscriptionService.ets`（修复 Knaben 空词省略 `query`、无 `latestUrl` 仅搜索型 JSON 源空词静默跳过、清理失效的 Torrents-CSV `latestUrl` 并 v6 迁移）
  - `entry/src/main/ets/media/TmdbModel.ts`、`entry/src/main/ets/media/TmdbClient.ets`、`entry/src/main/ets/media/AggregateDiscoveryModel.ts`（透传 `genreIds`、`discoverPopular` 支持 `with_genres`）
  - `entry/src/main/ets/components/bt/DiscoveryPosterCard.ets`（长按/右键菜单、左上角「想看/看过」角标、`@Consume('watchMarkVersion')`）
  - `entry/src/main/ets/components/bt/BtBrowseContent.ets`（搜索栏去筛选按钮、副栏统一独立「筛选」胶囊、发现页状态+题材/评分筛选浮层、「其他」页移除字幕组并动态化数据源/画质计数）
  - `entry/src/main/ets/pages/AggregateDetailPage.ets`（Hero「想看 / 看过」切换胶囊与同步）
- **既有契约保护**：
  - 保留 `BtBrowseContent.ets` 中 `verify-bt-core.mjs`、`verify-p1-transfer-center.mjs`（`filterPopup`..`header`..`actionButtons` 切片边界）、`verify-aggregate-matching.mjs` 的全部不变量；
  - 保留 `AggregateDetailPage.ets` 中 `verify-bt-sources-v2.mjs` 的全部不变量；
  - 全部图标限定在 `*_fill` 及已允许的 HM Symbol（`star_fill`、`checkmark_circle_fill`、`xmark_circle_fill`、`chevron_down` 等），不使用 `.border(`。
