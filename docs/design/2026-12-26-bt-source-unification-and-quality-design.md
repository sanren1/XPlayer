# BT 订阅源协议统一、精准检索与高画质体验设计

日期：2026-12-26  
状态：已批准（2026-12-26）  
适用范围：XPlayer HarmonyOS（平板 + 手机双端）

---

## 1. 背景与目标

用户反馈当前电影/剧集 BT 发现存在两类核心痛点：
1. **搜索结果经常对不上**：TMDB 已拉取的 `imdbId` 未传递给 BT 源；EZTV 未传 `imdb_id` 仅拉全站最新 100 条；电影默认关键词不带年份；全链路缺少标题/年份相关性校验。
2. **高质量 HDR / 杜比 / 压制组资源偏弱**：默认源只有 YTS（小体积压制）+ APIBay + EZTV；Knaben 默认关闭且按时间排序；客户端缺少 HDR / 杜比视界 / Atmos / Remux / 压制组标签解析与按画质/做种的排序筛选；每新增一个 JSON 源就需扩展硬编码适配器枚举。

本轮目标：
1. **协议收口为 3 类**：`rss`（RSS/Torznab）+ `stremio`（Stremio Addon 统一流协议）+ 声明式 `json` 字段映射（内部向下兼容旧 `yts`/`eztv`/`knaben`/`apibay`），为后续可选的在线直链/解析源预留 `stremio` 的 `url` 字段空间（当前仅消费 BT `infoHash`/`magnet`，不放开在线直链）。
2. **数据源增强**：默认启用 Torrentio（`stremio`）、SolidTorrents（声明式 `json`）、Torrents-CSV（声明式 `json`），升级 Knaben（按 `seeders` + 分类）、EZTV（优先 `imdb_id`）、YTS（优先 `imdb_id` + 补充 `movies-api.accel.li` 镜像）。
3. **精准度与高画质体验**：透传 `imdbId`/年份、客户端相关性过滤、提取 `HDR/DV/Atmos/Remux/压制组/中字` 标签、综合质量与做种优先排序/筛选、剧集单集弹窗按需查 Stremio 并透传 `fileIdx` 直播。

### 明确 Non-Goals
- 本轮不启用 Stremio HTTP/HLS `url` 直链播放（仅消费 BT `infoHash`/`magnet`），不接入网盘，不内置 Cloudflare/反爬绕过。
- 不修改现有 `TmdbClient.ets` 的未提交改动；保留所有现有用户未提交文件。

---

## 2. 协议与数据模型设计

### 2.1 `BtSubscriptionModel.ts` 协议统一
- `BtSourceRule.factoryId` 扩展为 `'rss' | 'json' | 'stremio' | 'web-selector'`。
- `BtJsonAdapterKind` 扩展为 `'generic' | 'yts' | 'eztv' | 'knaben' | 'apibay'`，新增纯配置声明式映射 `BtJsonMapping`（零脚本）：
  ```ts
  export interface BtJsonMapping {
    readonly itemsPath?: string;
    readonly title: string;
    readonly infoHash?: string;
    readonly magnet?: string;
    readonly torrentUrl?: string;
    readonly detailUrl?: string;
    readonly sizeBytes?: string;
    readonly seeders?: string;
    readonly pubDate?: string;
    readonly imdbSearchUrl?: string;
  }
  ```
- `XPlayer Sources v1`（`schemaVersion: 1` 向下兼容）新增可选字段：`mapping?: BtJsonMapping`，并允许 `type: 'stremio'`。
- 新增 `normalizeStremioAddonUrl(rawUrl)`：仅允许 HTTPS，自动剥离末尾 `/manifest.json` 和多余斜杠。
- 预置源升级至 `MOVIE_TV_JSON_SEED_VERSION = 4`，新增 3 条默认启用预置源并默认启用 `preset:knaben-all`：
  - `preset:torrentio`：`type: 'stremio'`，`categories: ['movie', 'tv']`，`searchUrl: 'https://torrentio.strem.fun'`，`enabled: true`
  - `preset:solidtorrents-video`：`type: 'json'`，`adapter: 'generic'`，`categories: ['movie', 'tv', 'other']`，`searchUrl: 'https://solidtorrents.to/api/v1/search?q={keyword}&category=Video&sort=seeders'`，含 `jsonMapping`，`enabled: true`
  - `preset:torrents-csv`：`type: 'json'`，`adapter: 'generic'`，`categories: ['movie', 'tv', 'other']`，`searchUrl: 'https://torrents-csv.com/service/search?q={keyword}&size=40'`，`latestUrl: 'https://torrents-csv.com/service/new'`，含 `jsonMapping`，`enabled: true`
- `BtSubscriptionService.ensureMovieTvJsonPresets()`：v3→v4 迁移仅补充缺失的新预置规则，不复活用户主动删除的旧规则，也不覆盖用户已有开关状态。

### 2.2 Stremio 协议客户端（`BtStremioModel.ts` + `BtStremioClient.ets`）
- 端点拼装：
  - 电影：`${baseUrl}/stream/movie/${imdbId}.json`
  - 剧集单集：`${baseUrl}/stream/series/${imdbId}:${season}:${episode}.json`
- 纯 TS 解析 `parseStremioStreams(rawText, site, sourceName)`（上限 4 MB）：
  - 仅消费含合法 40 位 hex `infoHash`（或 `magnet:` 含 btih）的流；仅含 HTTP `url` 的流当前静默跳过。
  - 从 `title` / `description` / `name` / `behaviorHints.filename` 提取展示标题、做种数（`👤 N`）、体积（`💾 X GB/MB/TB`）、来源站点（`⚙️ ...`）、`fileIdx`（非负整数），并将 `sources[]` 中 `tracker:` 项拼入磁力链接。
  - 所有命中条目打标 `exactMatch: true`。

### 2.3 声明式 JSON 映射与现有适配器升级（`BtJsonModel.ts` + `BtJsonSourceClient.ets`）
- 新增 `parseGenericJson(data, mapping, site, sourceName)`：按点路径读取数组与各字段，自动兼容 Unix 秒/毫秒/ISO 时间、大小写 hex `infoHash` 构造磁力、零哈希过滤。
- **YTS**：`YTS_API_ORIGINS` 补充 `'https://movies-api.accel.li'`；传入 `imdbId` 时直接请求 `query_term=${imdbId}` 并标记 `exactMatch: true`。
- **EZTV**：传入 `imdbId` 时剥离 `tt` 前缀请求 `https://eztvx.to/api/get-torrents?imdb_id=${digits}&limit=100&page=1`（跳过本地关键词过滤并标记 `exactMatch: true`）；无 `imdbId` 时保留现有最新 100 条 + 本地过滤回退。
- **Knaben**：非空搜索词时 `order_by` 改为 `'seeders'`（空词保持 `'date'`），按 `ctx.category` 附加 `categories`（`movie: [3000000]`、`tv: [2000000]`、`anime: [6000000]`）。

---

## 3. 精准度、画质标签与聚合页联动设计

### 3.1 `BtQualityModel.ts`（纯 TS，可离线单测）
- **结构化规格解析 `parseBtQualityTags(title, hint?)`**：
  - `hdr`: `'DV+HDR' | 'DV' | 'HDR10+' | 'HDR10' | 'HDR' | 'HLG'`
  - `audio`: `'Atmos' | 'TrueHD' | 'DTS-HD' | 'DTS' | 'DDP' | 'FLAC'`
  - `source`: `'Remux' | 'BluRay' | 'WEB-DL' | 'WEBRip' | 'HDTV'`
  - `codec`: `'HEVC' | 'AV1' | 'AVC'`
  - `releaseGroup`: 从末尾 `-Group` 提取并过滤非压制组技术词
  - `hasChineseSub`: 识别 `中字/简/繁/CHS/CHT/🇨🇳/Chi`
  - `qualityScore`: 综合分辨率、HDR/DV、杜比/无损音轨、Remux/BluRay/WEB-DL 与 `log10(seeders + 1)` 的确定性评分（有做种优先于 0 做种）。
- **相关性过滤 `filterBtItemsByRelevance(items, context)`**：
  - `exactMatch === true` 的条目直接放行。
  - 电影带 `year` 时，若种子标题显式带有与 `year` 相差超过 1 年的发行年份（1920–2035），剔除。
  - 当提供 `expectedTitles` / `keyword` 且存在可比对拉丁词元时，要求候选标题至少命中核心词元，防止无关噪音混入；对纯 CJK 标题匹配英文种子保持保守策略避免误杀。
- **排序与筛选**：
  - `BtSortMode`: `'recommended' | 'seeders' | 'size' | 'newest'`（电影/剧集默认 `'recommended'`，动漫/其他保持 `'newest'`）。
  - `BtTagFilter`: `'all' | '4k' | 'hdr' | 'dolby' | 'remux'`。

### 3.2 聚合详情页与播放/设置联动
- **`BtRssModel.ts`**：`BtResourceItem`、`BtResourceOffer`、`BtMergedResourceItem` 新增可选字段 `fileIdx?: number`、`exactMatch?: boolean`、`qualityTags?: BtQualityTags`；跨站合并时保留 `exactMatch`（任一为真即真）、优先保留 `fileIdx`、`qualityTags` 按解析结果补全。
- **`BtSourceService.ets`**：`query` / `queryByCategory` 增加可选参数 `context?: BtSearchContext`；新增 `queryStremioEpisode(imdbId, season, episode, cacheDir)` 供剧集单集弹窗按需拉取 Stremio 单集流。
- **`AggregateDetailPage.ets`**：
  - `loadMetadataAndEpisodes` 为 `movie` 补调 `TmdbClient.detail('movie', work.tmdbId)` 并保存 `resolvedImdbId`，同时在 `tv` 分支保留 `detail.imdbId`。
  - 电影默认搜索词在英文 `originalTitle` 且有 `year` 时优先 `${originalTitle} ${year}`；`resolvedImdbId` 补全后自动触发精准源补查并合并。
  - 电影 BT 列表与 `EpisodeSourcesSheet` 增加简洁的筛选胶囊（`全部 / 4K / HDR·杜比 / Remux`）与排序切换（`推荐 / 做种 / 体积 / 最新`），并在卡片紧凑元信息中展示 HDR/DV/Atmos/Remux/压制组/中字标签。
  - 打开剧集单集 `EpisodeSourcesSheet` 时，若有 `resolvedImdbId`，并发拉取 Stremio 单集流并合入当前集列表。
- **`BtFilePickerDialog.ets`**：新增可选 `preferredFileIndex?: number`；当 `mode === 'play'` 且种子文件列表中命中对应合法视频文件时，直接自动关闭并回调 `onPickPlay`，实现整季包单集直点即播，未命中时回退文件选择列表。
- **`BtCustomSiteDialog.ets` & `BtSettingsPage.ets`**：手动添加弹窗协议精简为 `RSS / Torznab` 与 `Stremio 插件`（编辑已有旧版自定义 JSON 源时仍向下兼容）；数据源列表展示 `Stremio` / `JSON` 徽标并支持启停与分类覆写。

---

## 4. 分批实施计划

1. **Batch 1 — 协议收口、Stremio 客户端、声明式 JSON 映射与查询上下文**
   - 涉及文件：`BtQualityModel.ts`（新建）、`BtStremioModel.ts`（新建）、`BtStremioClient.ets`（新建）、`BtRssModel.ts`、`BtSubscriptionModel.ts`、`BtSubscriptionService.ets`、`BtJsonModel.ts`、`BtJsonSourceClient.ets`、`BtSourceService.ets`、`docs/design/xplayer-sources-v2-sample.json`。
   - 验收：纯 TS 单测与现有 `verify-bt-core.mjs`、`verify-bt-sources-v1.mjs` 契约无回归。
2. **Batch 2 — 聚合页 IMDb 联动、画质标签/排序筛选、`fileIdx` 直播与设置页 UI 精简**
   - 涉及文件：`AggregateDiscoveryModel.ts`、`AggregateDetailPage.ets`、`BtFilePickerDialog.ets`、`BtCustomSiteDialog.ets`、`BtSettingsPage.ets`。
   - 验收：UI 契约（无 `.border(`、仅 `*_fill` HM Symbol、短文案）与全量类型衔接通过。
3. **Batch 3 — 补齐验证脚本、全量检查、HAP 构建与真机安装**
   - 涉及文件：`scripts/verify-bt-sources-v2.mjs`（更新 v4 迁移/预置源断言并新增 Stremio/声明式 JSON/画质标签/相关性过滤/EZTV&YTS IMDb 精确查询用例）、运行全量 `scripts/verify-*.mjs` + `verify-hash-audit.mjs` + API 26 Debug `assembleHap` + `hdc list targets` / 自动安装。
