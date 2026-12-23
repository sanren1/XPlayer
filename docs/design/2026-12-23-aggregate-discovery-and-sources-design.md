# 聚合发现页与多分类 BT/JSON 订阅源设计

日期：2026-12-23  
状态：已批准（2026-12-23）  
适用范围：XPlayer HarmonyOS（平板 + 手机双端）

---

## 1. 背景与目标

当前 BT 搜索页（`BtBrowseContent.ets`）为单页扁平种子列表，订阅源（`BtSubscriptionModel.ts`）缺少内容分类，且与用户已有的本地文件夹、SMB/WebDAV/FTP、Jellyfin/Emby 媒体库彼此割裂。用户找片时需要自己记片名、自己切源、无法直观看本周新番或热门影视，也无法一眼确认自己本地/服务器是否已经存过该片。

本次升级的目标：
1. **入口升级为「聚合」**：统一宽屏侧栏（替换「BT 搜索」）与窄屏底栏（替换「资源」），宽屏侧栏保留「下载管理」。
2. **四分类视图**：拆分为 **动漫 / 剧集 / 电影 / 其他** 四个子页，各自匹配对应分类的订阅源与最合适的展示形态（动漫周更表、剧集/电影海报墙、其他直接资源流）。
3. **融合本地与已连接服务器**：海报墙展示「本地 / 服务器」已有角标并提供「全部 / 已有」快捷筛选；点进独立聚合作品详情页后，优先呈现本地/服务器可直接播放的已有片源，下方并行聚合可获取的 BT 下载源。
4. **订阅源分类与协议扩展**：为 `XPlayer-Sources` 与客户端数据源模型增加多值 `categories` 分类与端内覆写；现有 RSS 解析兼容 Torznab；新增轻量公开影视 **JSON 源**支持（Knaben / YTS / EZTV）。

### 明确 Non-Goals（本设计不做）
- 不做后台自动追番/定时轮询下载/自动洗版（不引入后台爬虫或新增系统权限）。
- 不做云盘、用户账号登录或远端写删操作。
- 不为发现页强迫用户配置 TMDB API Key；未配置时优雅降级。
- 不向已达 2900+ 行的 `PosterDetailPage.ets` 硬塞多源聚合与 BT 下载分支。

---

## 2. 导航与整体布局

### 2.1 一级入口调整
- **宽屏侧栏（`FloatingSidebar.ets`）**：「在线资源」分组中的 `BT 搜索` 更名为 `聚合`（图标保持 `sys.symbol.compass_circle_fill`）；`下载管理` 保持不变。
- **窄屏底栏（`NarrowHome.ets`）**：第 4 个 Tab `资源` 更名为 `聚合`（图标保持 `sys.symbol.compass_circle_fill`）。

### 2.2 聚合页顶部结构（双端适配）
遵循 `2026-11-25-ui-rebuild-design.md` 鸿蒙原生风格（`GlassSurface` 沉浸胶囊、HM Symbol `*_fill` 图标、无描边卡片、短文案）：
- **顶部悬浮胶囊栏**（`HEADER_VP = 52`）：
  - 左侧：侧栏开关（宽屏侧栏收起时）+ 4 分类分段胶囊（`动漫` / `剧集` / `电影` / `其他`）。
  - 右侧：搜索框（输入后按当前分类行为检索）+ 窄屏下载管理角标按钮。
  - 窄屏（手机端）若宽度不足，采用「第一行：标题/搜索/下载；第二行：4 分类分段胶囊」紧凑排布，保持 `Tokens.touchMin = 44`。
- **次级控制行**（按当前分类按需显示，紧贴内容顶部）：
  - **动漫页**：`一 / 二 / 三 / 四 / 五 / 六 / 日` 星期切换胶囊（默认高亮今天）+ 右侧 `全部 / 已有` 快捷筛选胶囊。
  - **剧集页**：`热播 / 近期更新` 榜单切换胶囊 + 右侧 `全部 / 已有` 快捷筛选胶囊。
  - **电影页**：`本周热门 / 近期新片` 榜单切换胶囊 + 右侧 `全部 / 已有` 快捷筛选胶囊。
  - **其他页**：保留现有 `筛选` 弹窗按钮（来源 / 画质 / 排序）与手动添加磁力/种子入口。

---

## 3. 四分类子页详细设计

### 3.1 动漫（`anime`）
- **默认视图**：每周放送表海报墙。
  - 数据源：新增 `BangumiClient.fetchCalendar()`，调用公开免 Key 接口 `GET https://api.bgm.tv/calendar`（带本地缓存，TTL 6 小时）。
  - 按 `weekday.id`（1–7）分组展示；默认定位当天星期几，切换星期无需重复请求。
- **搜索行为**：在动漫页输入关键词回车后，调用 `BangumiClient` 的 `POST https://api.bgm.tv/v0/search/subjects`（`type: [2]`，免 Key），以海报卡片网格展示匹配到的动漫作品；清空搜索框恢复周更表。
- **绑定 BT 源**：点击任意动漫卡片进入聚合详情页时，默认查询所有已启用且包含 `anime` 分类的 BT 数据源。

### 3.2 剧集（`tv`）
- **有 TMDB API Key 时**：
  - 默认视图：海报墙，支持切换 `热播`（`GET /3/trending/tv/week`）与 `近期更新`（`GET /3/tv/on_the_air`），响应按语言偏好（中文优先/英文）缓存 6 小时，海报图片复用 `PosterCache` LRU 缓存。
  - 搜索行为：调用 `GET /3/search/tv`，以海报卡片网格展示匹配作品；清空搜索框恢复榜单海报墙。
- **未配置 TMDB API Key 时（方案 A 降级）**：
  - 顶部显示一条简洁提示条（如「配置 TMDB API Key 开启剧集海报墙」+ `去设置` 按钮，直接跳转海报墙设置）。
  - 下方直接退回 `tv` 分类已启用 BT 源的「最新资源列表 + 关键词搜索」（复用现有扁平种子卡片与筛选逻辑），保证零配置也完全可用。

### 3.3 电影（`movie`）
- **有 TMDB API Key 时**：
  - 默认视图：海报墙，支持切换 `本周热门`（`GET /3/trending/movie/week`）与 `近期新片`（`GET /3/movie/now_playing`），缓存策略同剧集页。
  - 搜索行为：调用 `GET /3/search/movie`，以海报卡片网格展示匹配电影。
- **未配置 TMDB API Key 时（方案 A 降级）**：
  - 顶部轻提示前往设置填写 TMDB API Key，下方退回 `movie` 分类 BT 源的最新资源列表与关键词搜索。

### 3.4 其他（`other`）
- **默认视图与搜索行为**：保留现有「最新资源流 + 直接关键词搜索」形态，自然承接纪录片、综艺、演唱会、未分类自定义源及精确搜种需求；因此动漫/剧集/电影三页无需额外放置「直接搜 BT 种子」入口。
- **本地/服务器联动**：在「其他」页输入关键词搜索时，同步匹配已索引的本地/服务器视频文件名（按「已有文件」分段置顶展示，下方为 `other` 分类 BT 源结果）。

### 3.5 海报卡片复用与「已有」筛选
- 从 `entry/src/main/ets/components/home/PosterWall.ets` 抽取通用 2:3 圆角海报卡片组件（或新增无本地强依赖的 `DiscoveryPosterCard.ets`，复用相同圆角、占位图标、按压反馈、封面加载样式），用于聚合页海报网格。
- 卡片元素保持极简：2:3 海报 + 片名（最多两行）+ 评分/年份轻信息 + 左上/右上角轻徽标（当命中本地或已连接服务器时显示 `本地`、`服务器`，两者都有时显示 `本地·服务器`）。
- 当用户点击次级栏 `已有` 筛选胶囊时，仅保留当前列表（当前星期/当前榜单/当前搜索结果）中命中本地或已连接服务器的卡片；无命中时展示简洁空态提示。

---

## 4. 本地与已连接服务器聚合匹配设计

### 4.1 统一作品卡片模型（`DiscoveryWorkItem`）
新建纯数据模型 `entry/src/main/ets/media/AggregateDiscoveryModel.ts`：
- `key`: 唯一标识（如 `bgm:<id>` / `tmdb:tv:<id>` / `tmdb:movie:<id>`）
- `category`: `'anime' | 'tv' | 'movie'`
- `title`: 展示标题（中文优先）
- `originalTitle?`: 原名（日文/英文，用于跨站 BT 检索）
- `aliases?`: 可选别名（供 BT 关键词胶囊切换与本地保守匹配）
- `year?`: 首播/上映年份
- `posterUrl?` / `tmdbPosterPath?`: 封面来源
- `rating?`: 评分
- `overview?`: 简介
- `tmdbId?` / `bangumiId?`: 外部 ID（用于精确关联与详情补全）
- `weekday?`: 1–7（仅动漫周更表）

### 4.2 已有来源索引与匹配（`AggregateLibraryMatcher.ets`）
原则：**快速、低侵入、不惊动休眠 NAS**。
1. **数据来源与边界**：
   - **本地文件夹 & SMB / WebDAV / FTP**：仅读取 `MediaLibraryIndex.shared()`（`xplayer_library.db` 中的 `poster_layouts`、`dir_entries`）与 `PosterMatchStore`，全部为本地 SQLite / 内存查表，毫秒级完成，绝不触发实时网络目录遍历。
   - **Jellyfin / Emby**：海报墙批量打角标阶段仅读 `xplayer_library.db` 的 `media_server_lists` 缓存；当用户**点进某部作品的聚合详情页**时，对已连接的 Jellyfin/Emby 额外并发一次轻量服务端搜索（`GET /Items?searchTerm=...`），即使目录尚未浏览缓存也能命中。
2. **匹配优先级（保守匹配，宁缺毋滥）**：
   - 第一优先级：**TMDB ID 精确匹配**（`PosterMatchStore` 存有 `tmdbId`，Jellyfin/Emby 条目含 `ProviderIds.Tmdb`）。
   - 第二优先级：**规范化标题 + 年份（±1 年）匹配**（复用 `BangumiModel` / `TmdbModel` 标题规范化逻辑，比较 `title` / `originalTitle` / `aliases`，无年份时仅接受完整规范化标题相等）。
3. **命中结果结构（`OwnedMediaMatch`）**：
   - `sourceKind`: `'local' | 'webdav' | 'smb' | 'ftp' | 'jellyfin' | 'emby'`
   - `sourceName`: 文件夹名或服务器名
   - `label`: 展示名与简要信息（如 `共 12 集` / `4K · MKV`）
   - `canOpenDetail`: 是否可直接复用 `openPosterDetail` / `openMediaServerDetail` 打开完整本地/服务器详情页
   - `quickPlayAction`: 直接播放入口（电影直播；剧集从续播点或第 1 集起播）

---

## 5. 独立「聚合作品详情页」设计

新建 `entry/src/main/ets/pages/AggregateDetailPage.ets` 与 `AggregateDetailBridge.ets`（并在 `main_pages.json` 注册路由），不修改现有 `PosterDetailPage.ets` 的单源状态机。

### 5.1 页面结构
1. **顶部沉浸 Hero 区**：
   - 视觉延续 `PosterDetailPage` 的深色沉浸渐变底 + 左侧 2:3 海报 + 右侧片名、原名、年份、评分徽标、可展开简介。
   - 动漫卡片若仅有 Bangumi 简略信息，进入详情后可按需拉取 `GET https://api.bgm.tv/v0/subjects/{id}` 补全简介与别名（有缓存）。
2. **「已有来源」区（命中时置顶，毫秒级先出）**：
   - 按来源分组展示命中的本地文件夹、SMB/WebDAV/FTP、Jellyfin/Emby 条目。
   - 每条提供两个动作：`播放`（直达 `PlayerPage`）与 `打开详情`（直接桥接至现有 `PosterDetailPage`，复用完整的选集、多引擎、复制到本地、标记已看能力）。
   - 若某作品本地与服务器均未命中，则不展示该区块（不占空间）。
3. **「BT 资源」区（异步并发加载，与已有来源互不阻塞）**：
   - **默认检索策略**：自动选用当前分类所有**已启用**且归属该分类的 BT 数据源并发查询。
     - 动漫默认主查询词：`title`（中文名，无中文名时回退 `originalTitle`）。
     - 剧集/电影默认主查询词：若源以英文站为主优先 `originalTitle`（电影可附 `year`），否则用 `title`。
   - **可切换关键词胶囊栏**（紧贴 BT 列表上方）：自动生成去重后的候选词胶囊（如 `中文名`、`原名`、`原名 + 年份`、以及 `自定义` 编辑框），点击任意胶囊立即重查，解决中英文命名差异。
   - **筛选与排序**：复用现有 `bindPopup` 风格筛选面板，支持按**数据源 / 画质（2160p/1080p/720p）/ 字幕组 / 排序（最新 / 体积 / 做种数）**筛选。
   - **播放与下载衔接**：完全复用现有 `BtFilePickerDialog` → `BtBufferDialog` + `BtStreamSession`（边下边播）与 `LocalTargetSheet` → `BtDownloadManager.enqueue()`（下载到本地）。

---

## 6. 订阅源分类、Torznab 与 JSON 源协议设计

### 6.1 分类模型与 `XPlayer-Sources` 协议扩展
在 `entry/src/main/ets/media/BtSubscriptionModel.ts` 中定义：
```ts
export type BtSourceCategory = 'anime' | 'tv' | 'movie' | 'other';
export type BtJsonAdapterKind = 'yts' | 'eztv' | 'knaben';
```
- **`XPlayer-Sources` v1 向下兼容扩展**（`schemaVersion: 1` 保持不变，新增均为可选字段）：
  - `categories?: Array<BtSourceCategory>`：源所属分类（支持多选，例如综合站 `['movie', 'tv', 'other']`）。未声明时客户端默认归入 `['other']`。
  - `type`: 扩展为 `'rss' | 'json' | 'web-selector'`。
  - `adapter?: BtJsonAdapterKind`：当 `type === 'json'` 时必填，指定内置安全协议适配器，**不执行任何远端脚本**。
  - `searchUrl` / `latestUrl`：均校验合法 URL（公开订阅源限 `https://`；自定义局域网 Torznab/Prowlarr 如为 `http://` 走现有明文确认流程）。
- **`BtSubscriptionState` 扩展**：
  - 新增 `categoryOverrides: Record<string, Array<BtSourceCategory>>`（按 `rule.id` 存储用户手动调整的分类）。
  - 生效分类计算函数 `effectiveCategories(rule, overrides)`：优先取用户覆写，其次取规则自带 `categories`，最后兜底 `['other']`。刷新远端订阅时**保留用户覆写**，不会重置用户的分类设置。

### 6.2 设置页「数据源管理」升级
- 在 `BtSettingsPage.ets` 的「数据源管理」子页中：
  - 顶部增加分类筛选胶囊（`全部 / 动漫 / 剧集 / 电影 / 其他`）。
  - 每个源条目展示当前所属分类轻标签，点击源的「分类」操作弹出多选面板，允许用户勾选任意分类组合（实时写入 `categoryOverrides` 并递增 `btSourcesRevision` 通知聚合页刷新）。
  - 自定义添加源弹窗（`BtCustomSiteDialog.ets`）支持在添加时直接选择归属分类与协议类型（RSS/Torznab 或 JSON 适配器）。

### 6.3 RSS 解析兼容 Torznab
在 `entry/src/main/ets/media/BtRssModel.ts` 中：
- `BtResourceItem`、`BtResourceOffer`、`BtMergedResourceItem` 新增可选字段 `seeders?: number`（跨站合并时取最大做种数）。
- 在现有流式 XML 解析中新增对 `<torznab:attr name="..." value="..."/>` 的提取：
  - `size` → `sizeBytes`
  - `seeders` → `seeders`
  - `magneturl` → `magnetUrl`
  - `infohash` → `infoHash`
- 兼容 Prowlarr / Jackett 导出的标准 Torznab 搜索 URL（含 `{keyword}` 模板），无需新增独立协议类型。

### 6.4 轻量公开影视 JSON 源支持（`BtJsonSourceClient.ets` + `BtJsonModel.ts`）
在 `BtSourceService.ets` 并发查询管线中，根据 `rule.factoryId` 分发至 `GenericRssClient`（`rss`）或 `BtJsonSourceClient`（`json`），统一输出标准 `Array<BtResourceItem>` 并合入现有 `mergeCrossSiteItems()` 去重流程：
- **`yts` 适配器**（电影）：调用 YTS JSON API（`list_movies.json?query_term={keyword}`，空词取最新），将每部电影的 `torrents[]` 拆为按画质（2160p/1080p/720p）与体积/做种数/infoHash 构造的 `BtResourceItem`，自动拼接标准 `magnet:?xt=urn:btih:...`。
- **`eztv` 适配器**（剧集）：调用 EZTV JSON API（`get-torrents`），解析 `title`、`magnet_url`、`torrent_url`、`hash`、`size_bytes`、`seeds`、`date_released_unix`。
- **`knaben` 适配器**（综合/影视/动漫聚合）：调用 Knaben 公开搜索 JSON API（支持按分类 ID 过滤电影/剧集/动漫），解析 `title`、`magnetUrl`、`hash`、`bytes`、`seeders`、`date`。
- 所有 JSON 解析均放在纯 `.ts` 模块 `BtJsonModel.ts` 中，带响应体上限（4 MB）与严格字段校验，便于 Node 脚本直接做离线单测。

---

## 7. 安全、隐私与缓存边界

- **最小权限**：不申请任何新权限，仅使用现有 `ohos.permission.INTERNET`。
- **凭据隔离**：TMDB API Key 继续仅存系统 Asset Store（`TmdbKey.ets`），不进日志、诊断或偏好；若用户添加带 API Key 的私有 Torznab URL，日志与诊断脱敏遮蔽 query 参数（如 `apikey=`、`passkey=`）。
- **缓存与请求节流**：
  - Bangumi `/calendar` 与 TMDB 榜单响应走磁盘缓存（6 小时 TTL），切 Tab 优先命中内存/磁盘缓存不重复刷网。
  - 海报墙「已有」角标只查本地 SQLite，不触发网络请求。
  - BT 并发上限保持 4，取消旧查询避免竞态覆盖。

---

## 8. 建议的分批实施路线（待设计获批后编写详细计划）

1. **Batch 1 — 订阅源分类、Torznab 与 JSON 源底座**：`BtSubscriptionModel` 分类与覆写、`BtRssModel` Torznab 与 `seeders`、`BtJsonModel` + `BtJsonSourceClient`、`BtSourceService` 按分类检索、`BtSettingsPage` 分类管理 UI。
2. **Batch 2 — 发现元数据与本地/服务器聚合匹配**：`BangumiClient` 周更表/详情、`TmdbClient` 热门/更新/搜索、`AggregateDiscoveryModel`、`AggregateLibraryMatcher`（查 `xplayer_library.db` + Jellyfin/Emby 详情按需搜索）。
3. **Batch 3 — 聚合页四分类 UI 与独立聚合作品详情页**：侧栏/底栏更名「聚合」、4 分类海报墙 + 已有角标 + 已有筛选、未配 TMDB Key 方案 A 降级、`AggregateDetailPage`（已有来源 + BT 关键词胶囊/筛选/播放下载衔接）。
4. **Batch 4 — 同步更新 `XPlayer-Sources` 推荐配置与真机回归验证**：输出 `sources.json` 分类与影视 JSON 源示例、补齐源码契约检查与单测、完成 HAP 构建与真机安装。
