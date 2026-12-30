# 在线源异步队列优化、质量标签展示与订阅/数据源管理 UI 设计

日期：2026-12-30  
状态：待用户批准（批准后派施工方子代理落地）

---

## 1. 现状诊断（真机反馈根因）

### 1.1 在线源清晰度/分辨率来源
- 播放页信息栏的 `1920×1080` 来自 [PlayerUiModel.ts](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/player/PlayerUiModel.ts) 的 `formatPlayerInfoLine()`，直接读取 AVPlayer/MPV 解码器探测到的真实视频宽高，**代码中无 1920 硬编码**；公开 MacCMS 采集站片源本身大多就是 1080p。
- 起播前缺失质量展示：Stremio HTTP 已解析并展示 `resolution`，但 [MacCmsModel.ts](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/media/MacCmsModel.ts) 解析了 `vod_remarks` 却未透传到 `VodStreamCandidate`，也未读取 `vod_version`；[AggregateDetailPage.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/pages/AggregateDetailPage.ets) 的 `MovieOnlineSourceRow` 与 `OnlineEpisodeSourcesSheet` 也未展示质量/直链标签。

### 1.2 在线资源队列显得「等全部加载完」的 3 个根因
1. **`ForEach` Key 未包含动态计数导致增量更新不重绘**：
   - `episodesOnlineSection` 的 key 为 `` `online:${card.key}` ``（不含 `card.sources.length` / `card.title`）；
   - `movieOnlineSection` 的 key 为 `` `mweb:${option.sourceId}` ``（不含 `option.candidates.length` / `option.workTitle`）；
   - 先建好的卡片不会随异步到达的新源实时更新计数，`onTap` 也可能捕获旧快照。
2. **`OnlineEpisodeSourcesSheet` 为静态快照**：
   - 点开某集选源弹窗时传入 `card.sources.slice()`，后续异步返回的新资源站不会追加进已打开的弹窗，必须关掉重开。
3. **并发偏低与进度不可见**：
   - `VodSourceService.WEB_SOURCE_CONCURRENCY = 4`，启用 38 个 MacCMS 站需排 10 轮且容易被 4 个慢源堵住；
   - `loadRoutesForGroups` 中补拉任务未逐条刷新 UI；页面缺少「已查 X/Y」进度反馈。

### 1.3 订阅源与数据源管理 UI 痛点
- 订阅源缺少「启用/禁用」开关，想临时停用含 38 站的订阅只能逐个关或删订阅；
- 订阅源管理缺少「全部刷新」；
- 数据源管理把所有订阅的 38+ 条源扁平混排，缺少按订阅分组、搜索和快捷启停，自定义源在上下两组重复出现，每行 MacCMS 源还重复显示无意义的副文案「苹果CMS 在线源」。

---

## 2. 改造设计

### 2.1 真实质量标签提取与展示（不伪造分辨率）
- **模型层（`VodModel.ts` + `MacCmsModel.ts`）**：
  - `ParsedMacCmsWork` 补充读取 `vod_version`；
  - `parseMacCmsPlayRoutes` 从 `vod_version`、`vod_remarks`、集标题与线路名中提取**真实明确出现**的质量标签（仅匹配 `4K/2160p`、`1080p`、`720p`、`蓝光/BD`、`HD`、`TC/抢先` 等明确字样，未知时留空，绝不猜测或虚构分辨率）写入 `VodStreamCandidate.resolution`。
- **详情与选源 UI（`AggregateDetailPage.ets`）**：
  - `MovieOnlineSourceRow` 与 `OnlineEpisodeSourcesSheet` 在来源名右侧紧凑展示真实标签胶囊：优先显示 `resolution`（若有），直链源可附紧凑 `直链` 标签（与 `Stremio` / `N 线路` 统一视觉，无描边、短文案）。

### 2.2 在线获取队列异步实时刷新
1. **并发与流式进度（`VodSourceService.ets`）**：
   - 将 `WEB_SOURCE_CONCURRENCY` 从 `4` 提升至 `8`（MacCMS 响应轻，减少慢站阻塞）；
   - `searchWebWorks` 新增可选进度回调 `onProgress?: (completed: number, total: number) => void`，每完成一个站（无论命中、空结果或失败）立即回报；
   - `loadRoutesForGroups` 中未走 `existingTasks` 的补拉任务同样在每个 `.then/.catch` 内立即 `syncWebRoutesList()`。
2. **修复 `ForEach` Key 与实时弹窗同步（`AggregateDetailPage.ets`）**：
   - 剧集卡片 `ForEach` key 改为 `` `online:${card.key}:${card.sources.length}:${card.title}` ``，点击时按 `card.key` 从最新 `this.onlineEpisodeCards` 读取；
   - 电影源行 `ForEach` key 改为 `` `mweb:${option.sourceId}:${option.candidates.length}:${option.workTitle}` ``；
   - **选源弹窗实时更新**：在 `AggregateDetailPage` 保存当前打开弹窗的 `activeOnlineSheetCardKey` 与回调引用 `onlineSheetSourcesUpdater?: (sources: Array<OnlineEpisodeSourceOption>, loading: boolean, progressText: string) => void`；每次 `rebuildOnlineModels()` 或搜索进度更新时，若弹窗处于打开状态，**实时把最新到达的源同步推送进弹窗**并在弹窗顶部展示紧凑加载提示（加载完自动消失）。
3. **搜索与详情加载进度提示（`AggregateDetailPage.ets` + `BtBrowseContent.ets`）**：
   - 加载中在「在线选集 / 在线播放 / 在线源结果」标题旁显示简洁进度（如 `12/38`），已返回的源立即呈现并可直接点击播放，不阻塞用户。

### 2.3 订阅源启停开关与管理页 UI 优化
1. **订阅级启停模型与服务（`BtSubscriptionModel.ts` + `BtSubscriptionService.ets`）**：
   - `BtSubscriptionRecord` 新增可选 `readonly enabled?: boolean;`（缺省视为 `true`，完全兼容旧存档）；
   - `BtSubscriptionService` 新增 `setSubscriptionEnabled(id: string, enabled: boolean)` 与 `refreshAllSubscriptions()`（串行/限流刷新全部远程订阅并返回成功/失败数）；
   - `applyReplacedSubscription` 刷新订阅时保留原 `record.enabled`；
   - 停用订阅时，保留订阅内单条规则的 `rule.enabled` 记忆，但在 `activeRssRules`、`activeWebSelectorRules`、`activeMacCmsRules` 与 `hasEnabledOnlineVodSources` 中统一排除所属订阅 `enabled === false` 的规则（**严禁在 `activeRssRules()` 方法体中出现 `'web-selector'` 字样**，守住 `verify-vod-web-rules.mjs`）。
2. **订阅源管理页（`BtSettingsPage.ets` `subscriptionsContent`）**：
   - 顶部同组提供「添加订阅源」与「刷新全部远程订阅」（存在远程订阅时显示）；
   - 每条订阅采用统一原生行排版：
     - 左侧点击进 `BtSubscriptionDialog`（编辑/删除，守住 `onDelete` / `Button('删除订阅源')` / `restoreDefaultSubscription()` 断言）：主标题为订阅名，副行仅显示简洁计数与状态（如 `在线 38 · 已停用` / `在线 38 · BT 12`）；
     - 右侧紧凑排列：**圆形刷新按钮**（仅远程订阅，HM Symbol `sys.symbol.arrow_clockwise_circle_fill`）+ **订阅级 `Toggle(Switch)` 开关**；停用时左侧信息降透明度清晰区分。
3. **数据源管理页（`BtSettingsPage.ets` `rulesContent`）**：
   - **顶部控制区**：保留 `在线源 / BT 源` 分段与 `测试当前页` / `停用失败源` 操作，新增一行紧凑**关键字搜索框 + 状态筛选胶囊**（`全部` / `已启用`），配合既有分类筛选胶囊；
   - **消除重复并按订阅分组**：
     - 顶部仅保留「手动添加数据源」单行快捷入口；
     - 下方按来源分成独立 `ListItemGroup` 卡片：**「自定义数据源」**（支持编辑、测活、分类、开关，不再在下方重复显示）与**各订阅分组**（组头显示 `订阅名 · 已启用 X/Y`，支持点击折叠/展开；若该订阅已在订阅管理中停用，组头标示「已停用」且组内默认折叠/置灰，点击可一键启用）；
   - **单行减噪**：对 `BtSourceRuleRow` 去除重复的通用占位副标题（如每行都写「苹果CMS 在线源」），仅在存在实际差异描述、`成人内容` 或不支持提示时显示副行，提升 38+ 源时的信息密度与可读性。

---

## 3. 契约红线与验证计划

- 零新增权限、零新增依赖、零新增页面路由；
- 守住 `verify-p0-settings-fixes.mjs`、`verify-vod-web-rules.mjs`、`verify-vod-stremio-and-ui.mjs`、`verify-vod-maccms-*.mjs` 全部既有断言；
- 新增纯 TS 单测与契约检查：订阅 `enabled: false` 隔离测试（保留单源记忆、刷新不丢失 `enabled`）、MacCMS 质量标签提取（含未知不伪造）、`AggregateDetailPage` `ForEach` 动态 key 与弹窗实时同步契约；
- 验收闭环：全量 `scripts/verify-*.mjs` 0 失败 + API 26 Debug HAP 构建成功 + `hdc` 自动推送安装。
