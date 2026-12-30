# MacCMS（苹果CMS V10）订阅源与解析播放适配设计

日期：2026-12-30  
状态：设计已定稿（待用户审阅批准后按实施计划分阶段施工）  
参考项目：`https://github.com/WDXwang/maccms-source-checker`  
前置底座：[2026-12-28-online-vod-sources-design.md](file:///f:/Program/Xplayer_ohos/docs/design/2026-12-28-online-vod-sources-design.md)

---

## 1. 背景、已确认范围与产品边界

### 1.1 目标项目产物分析
`WDXwang/maccms-source-checker` 每日定时拉取社区公开苹果CMS采集接口并实测可用性，产出 3 类适合客户端直接消费的标准 JSON（另含 `libretv_customer_site.js` JS 片段及若干依赖 Android `.jar` 的 `type: 3` 爬虫推荐配置，后者在鸿蒙 ArkTS 端无法运行）：

| 上游产物 | 结构摘要 | 适配策略 |
| --- | --- | --- |
| `output/tvbox.json` | `{ name, notes, updated, sites: [{ key, name, type: 1, api, searchable, quickSearch, filterable }], lives: [...] }` | 仅提取 `type === 1` 或 URL 含 `provide/vod` / `inc/apijson` 的 JSON 点播源；自动跳过 XML、`type === 3` 爬虫源与 `lives` 直播源，并在导入反馈中清晰提示跳过数量 |
| `output/libretv_apis.json` | `{ updated, count, apis: [{ name, api }] }` | 直接映射为 MacCMS 点播源 |
| `output/checked_sources.json` | `{ updated, summary, results: [{ key, name, api, status, searchMs, playCheck, insecure }], liveResults }` | 仅导入 `status === 'ok'` 的点播源，忽略失败源与 `liveResults` |

### 1.2 用户已确认的范围决策（2026-12-30）
1. **一期仅做点播（MacCMS `sites`）**：严守 `plan.md` 第 1 节「明确不做：IPTV」边界；导入 `tvbox.json` 时自动忽略 `lives` 并在提示文案中说明已跳过直播源。
2. **无缝融入现有聚合搜索与详情页**：直接接入 `BtBrowseContent` 聚合搜索（有/无 TMDB Key 均可直搜）与 `AggregateDetailPage` 顶部「在线 / BT」分段，本期不新增「按单个 MacCMS 站点浏览分类片库」的独立页面或视图。
3. **不做 M3U8 贴片去广告，补齐订阅手动一键刷新**：避免 `#EXT-X-DISCONTINUITY` 误杀正片；针对上游每日 08:30 自动剔除失效源的特性，在设置页订阅列表补齐一键刷新操作。

### 1.3 工程与合规硬边界
- **零新增权限、零新增第三方依赖、零新增页面路由**：严禁修改 `entry/src/main/module.json5`、`entry/oh-package.json5`、`entry/src/main/resources/base/profile/main_pages.json` 与 `PlayerPage.readRoute()` 的 `hasOnlyKeys` 键列表。
- **纯协议适配，不内置第三方资源站**：不在代码、默认配置或示例清单中硬编码 `maccms-source-checker` 或任何第三方影视站域名；仅提供协议适配与指向本地 `127.0.0.1` Mock 服务的联调模板（默认停用），由用户自行通过远程 HTTPS 链接（支持 `raw.githubusercontent.com`、`cdn.jsdelivr.net`、`ghfast.top`、`gh-proxy.com` 等）、本地 `.json` 或粘贴 JSON 导入。
- **安全与隐私**：
  - 仅透传白名单请求头（`Referer`、`User-Agent`、`Origin`），禁止 `Cookie` / `Authorization`；
  - 站点地址、播放流 URL、自定义 Header 严禁写入诊断日志、HiLog、崩溃记录或 `PlaybackHistory`；
  - 订阅中含少量明文 `http://` 苹果CMS 接口或明文播放流，默认不静默放行，统一沿用现有 `HTTP_CONFIRM_REQUIRED` 二次确认机制；默认拦截 `localhost` / RFC1918 私网地址（仅显式允许本地联调测试时放开）。
- **引擎策略不变**：沿用用户显式选择 AVPlayer / MPV，不静默回退；失败时提供「切换下一线路」与「用 MPV 重试」。

---

## 2. 总体分层架构（复用既有 VOD 底座）

```mermaid
flowchart TD
  subgraph Sub["订阅导入与管理（扩展既有体系）"]
    D["BtSubscriptionDialog / BtSettingsPage / BtCustomSiteDialog\n(tvbox.json / libretv_apis.json / checked_sources.json / 一键刷新 / 单站测活)"]
    M1["BtSubscriptionModel + BtSubscriptionService\n(factoryId: 'maccms', 隔离于 activeRssRules)"]
    D --> M1
  end

  subgraph Adapter["MacCMS 适配器层（新增）"]
    MC1["MacCmsModel.ts (纯 TS)\n规范化 API / 多格式订阅解析 / $$$-#-$ 线路解析 / 直链优先排序"]
    MC2["MacCmsClient.ets\n安全 HTTP 抓取 / 重定向 / 明文确认 / 取消信号"]
    VS["VodSourceService.ets\n统一并发池 + 5min 缓存 + 渐进回填 + videolist 预热"]
    MC1 --> MC2 --> VS
  end

  subgraph Play["播放衔接层（复用既有底座）"]
    AD["AggregateDetailPage.ets\nresolveCandidatesWithRetry 分流"]
    SN["ArkWebVideoSniffer.ets\n仅分享页(/share/)按需无头嗅探"]
    LS["VodPlaybackLease.ets\n(vod-lease://)"]
    ENG["AvPlayerEngine / MpvPlayerEngine\n原生 HTTP Header 透传"]
    PR["VodProgressStore + HomePlayback\n独立续播与首页继续观看"]

    AD -->|streamUrl 直链| LS
    AD -->|仅 pageUrl 分享页| SN --> LS
    LS --> ENG
    LS --> PR
  end

  M1 --> VS --> AD
```

---

## 3. 核心协议与数据结构设计

### 3.1 `VodModel.ts` 与 `BtSubscriptionModel.ts` 扩展
1. **`VodSourceKind`**（[VodModel.ts](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/media/VodModel.ts)）：
   ```ts
   export type VodSourceKind = 'stremio-http' | 'web-selector' | 'maccms';
   ```
2. **`BtSourceRule.factoryId`**（[BtSubscriptionModel.ts](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/media/BtSubscriptionModel.ts)）：
   - 扩展为 `'rss' | 'json' | 'stremio' | 'web-selector' | 'maccms'`；
   - `maccms` 规则使用 `searchUrl` 保存规范化后的 MacCMS API 根地址（如 `https://example.com/api.php/provide/vod`），默认分类为 `['anime', 'tv', 'movie']`（苹果CMS 采集站通常全品类覆盖，用户仍可在设置页覆盖分类）；
   - **严格隔离**：`BtSubscriptionService.activeRssRules()` 严禁返回 `'maccms'`（与 `'web-selector'` 一致），另增 `activeMacCmsRules(category?)`，并纳入 `hasEnabledOnlineVodSources(category?)` 与 `countOnlineAndBtRules()` 的在线计数；
   - **稳定 `rule.id`**：按 `subscriptionId + ':maccms:' + canonicalKey`（优先用规范化 `host + path` 生成稳定键，避免 `tvbox.json` 中位置序号 `s1/s2/...` 随上游站点增删漂移导致用户手动开关错位！）。
     > 注：`maccms-source-checker` 的 `tvbox.json` 在 `buildOutputs()` 中使用 `r.key || s${i+1}`（实测 `tvbox.json` 出现 `s1`, `s2`, ... 顺位键，而 `checked_sources.json` 有基于域名的 `key`）。因此**绝不能直接用 `s1/s2` 作唯一 ID**，必须以规范化后的 `host + pathname`（去除 `www.` 与尾部 `/`）作为 `canonicalKey`！这样上游增删站点或换顺位时，用户手动禁用的慢站依然保持禁用。

### 3.2 订阅格式自动识别与反馈（`MacCmsModel.ts` + `BtSubscriptionModel.ts`）
在 `parseImportedSubscriptionPayload(rawText, subscriptionId, fallbackName)` 中新增 MacCMS 订阅识别（排在 `schemaVersion: 1` 与 Kazumi 规则识别之后、Animeko 回退之前；同时 `schemaVersion: 1` 内也支持 `type: 'maccms'`）：
1. **TVBox 格式**（对象含数组 `sites`）：
   - 遍历 `sites[]`：过滤 `api` 为 `http(s)://`、非 XML（不含 `/xml/i`）、且 `Number(s.type) === 1 || /provide\/vod|inc\/apijson/i.test(s.api)` 的条目；
   - 规范化 `api`：剥离 `/from/<线路>/` 段与尾部 `/`（与 `maccms-source-checker/sources/checker.mjs` 的 `normalizeApi` 一致）；
   - 按 `dedupeKey(host + path)` 去重；
   - 统计跳过项：`skippedLivesCount`（`Array.isArray(lives) ? lives.length : 0`）、`skippedUnsupportedSitesCount`（如 `type === 3` 爬虫 jar / XML 站）。
2. **LibreTV 清单格式**（对象含数组 `apis`）：
   - 遍历 `apis[]` 提取 `{ name, api }`，同样执行规范化与去重。
3. **Checker 全量报告格式**（对象含数组 `results` 且元素具备 `api` 与 `status`）：
   - 仅提取 `status === 'ok'` 的条目，忽略失败源与 `liveResults`。
4. **导入提示摘要（`ParsedBtSubscription.notice`）**：
   - 例如导入 `tvbox.json` 时返回简短提示：`已导入 38 个苹果CMS 点播源（已跳过 1 个直播源）` 或 `已导入 15 个点播源（已跳过 47 个爬虫/XML 源）`，让用户清楚哪些源被过滤及原因。
5. **远程订阅拉取兼容加速镜像与重定向**：
   - 保持 `BtHttp.ets` 不变（防破坏 BT 契约）；在 `BtSubscriptionService.fetchSubscriptionRaw` 中对订阅链接支持安全 HTTPS 跟随重定向（最多 3 次，强制每一跳均为 `https://` 且非私网 host，超时 15s），确保 `ghfast.top` / `gh-proxy.com` / `cdn.jsdelivr.net` 及常见短链镜像正常拉取。
   - 若用户直接粘贴 GitHub 文件页 `https://github.com/<owner>/<repo>/blob/<branch>/<path>.json`（非 `index.json`），自动映射为 `raw.githubusercontent.com` + `fastly.jsdelivr.net` 双候选地址。

### 3.3 MacCMS V10 API 与播放线路解析（`MacCmsModel.ts`，纯 TS）
1. **请求构造**：
   - 搜索：`{api}?ac=videolist&wd={encodeURIComponent(keyword)}&pg=1`
   - 详情：`{api}?ac=videolist&ids={encodeURIComponent(vodId)}`（与 `maccms-source-checker` 验证路径一致；若返回缺少 `vod_play_url`，降级请求一次 `{api}?ac=detail&ids={encodeURIComponent(vodId)}`）
   - 规范化 `detailUrl`：统一采用 `${normalizedApi}?ac=videolist&ids=${encodeURIComponent(vodId)}`。这样可直接复用于 `VodWorkCandidate.detailUrl`、`VodPlayRoute.workDetailUrl`、`VodWebFallbackHit.detailUrl` 与 `VodProgressStore`，零额外标识字段。
2. **`vod_play_from` & `vod_play_url` 解析规则**：
   - 分隔符：优先读 `vod_play_note`（若非空且在 `vod_play_url` 中出现），默认 `'$$$'`；
   - 按分隔符拆分 `fromGroups` 与 `urlGroups`；每组内部按 `'#'` 拆分为单集条目；
   - 单集条目解析：
     - 含 `'$'`：取第 1 段为集名 `label`，第 2 段为 `rawUrl`（兼容少数站点带第 3 段播放器标记如 `第01集$https://...$m3u8`）；
     - 不含 `'$'`：整段作为 `rawUrl`，自动生成 `第{i+1}集`（仅 1 集时为「正片」）；
   - **直链 vs 分享页判定（纯函数 `classifyMacCmsPlayUrl`）**：
     - 命中 `.m3u8` / `.mp4` / `.m4v` / `.mkv` / `.flv` / `.webm`（忽略 query）或 `classifySniffedMediaUrl(url) !== undefined` → 视为**直链**，写入 `VodStreamCandidate.streamUrl`，`pageUrl` 置空；
     - 其余合法 `http(s)://` 地址（如 `/share/...`、`/player/...`、`.html`）→ 视为**需嗅探网页播放页**，写入 `VodStreamCandidate.pageUrl`，`streamUrl` 置空；
   - **线路排序策略（直链优先）**：
     - 同一作品的多条线路按「直链占比高 / 线路名含 `m3u8`」排在前面，分享页线路排在后面作为嗅探兜底；
     - 集号推断复用 `WebSelectorModel.ts` 既有的分集号提取逻辑（或抽公共函数）以无缝对接 `buildOnlineEpisodeCards`。

---

## 4. 30+ 源并发治理与渐进加载

一次导入 `maccms-source-checker` 会产生约 38 个 MacCMS 站点，需避免「38 个站全等超时才出结果」的卡顿体验：

1. **搜索阶段直出路由预热**：绝大多数苹果CMS V10 站点的 `?ac=videolist&wd=...` 响应已完整携带 `vod_play_from` 与 `vod_play_url`。解析搜索结果时直接调用 `parseMacCmsPlayRoutes` 预写入 `VodSourceService` 的 5 分钟 `routesCache`，进入详情页或点击选集时**省去全部二次 `detail` 请求**！仅当某站点搜索响应缺失 `vod_play_url` 时才按需拉取详情。
2. **渐进回填（Incremental Streaming Callback）**：
   - `VodSourceService` 搜索接口新增可选回调 `onGroupReady?: (group: VodWebSourceMatchGroup) => void` 与取消信号 `shouldCancel?: () => boolean`；
   - 保持 4 路并发池与单请求 8s 超时；每当任一站点搜索完成且有命中，立即通过回调推送给 `AggregateDetailPage` / `BtBrowseContent` 增量更新 UI，用户 300–800ms 内即可看到首批可用站点并开始选集播放，慢站/超时站随后补入或静默归入失败计数；
   - 页面退出或用户「换关键词」时立即触发取消，中止未发出的队列任务与在途请求。
3. **设置页测活与治理（`SourceProbeService.ets` + `BtSettingsPage.ets`）**：
   - `SourceProbeService.probeRule` 新增 `probeMacCms` 分支：请求 `{api}?ac=list`（校验 JSON 且含 `list` 数组）并记录耗时；HTTP 明文源返回 `http-confirm` 提示；
   - 用户可在「在线源」Tab 点击「测试当前页」→ 一键「停用失败源」，快速筛掉当前网络环境下不可达或高延迟站点。

---

## 5. 播放衔接与容错设计

### 5.1 补齐 `AggregateDetailPage.resolveCandidatesWithRetry` 直链/嗅探分流
当前 `AggregateDetailPage.ets` L4078–4152 的 `resolveCandidatesWithRetry` 仅检查 `cand.pageUrl`，若为空会直接跳过。升级为统一分流：

1. **若 `cand.streamUrl` 非空（MacCMS 直链线路，如 `.m3u8` / `.mp4`）**：
   - 校验是否明文 `http://`（若当前源尚未获得明文授权，先调 `confirmPlainHttpRule` 弹窗确认）；
   - 通过 `sanitizeVodStreamUrl(cand.streamUrl, allowHttp, allowPrivateHost)` 校验，补充清洗后的默认 `Referer` / `User-Agent`；
   - **直接返回就绪的 `VodStreamCandidate`，完全跳过 `ArkWebVideoSniffer`**，由 `VodPlaybackLeaseRegistry.create(...)` 秒开进入 `PlayerPage`。
2. **若 `cand.streamUrl` 为空且 `cand.pageUrl` 非空（MacCMS 分享页线路 `/share/...` 或 `web-selector`）**：
   - 沿用现有 `startSniff(pageUrl, rule, allowHttp, ...)` 无头嗅探真实流地址；
   - 若某资源站同时提供直链线路和分享页线路，因排序时直链在前，默认秒开直链；当直链校验/起播失败时自动顺延尝试下一条线路或分享页嗅探。
3. **播中切集 / 换线保进度（`createLazySniffResolver` & `PlayerPage.ets`）**：
   - `VodPlaybackLeaseRegistry.resolve` 已原生支持「有 `streamUrl` 直通、无 `streamUrl` 调 `resolveStream`」；
   - 只需确保 `createLazySniffResolver` 对含 `streamUrl` 的候选同样走直通校验，连播下一集和播中切线即可零 WebView 无缝切换。

### 5.2 继续观看闭环（`HomePlayback.ets`）
- `VodProgressStore` 已持久化 `sourceKind`、`sourceId`、`workKey`、`episodeNumber`、`episodeLabel`（不存临时流 URL）；
- 扩展 `HomePlayback.openRemoteContinue` 的 `'vod'` 分支，识别 `sourceKind === 'maccms'`：找到对应规则后走 `VodSourceService` 重查最新路线（或跳入详情页自动定位该集），兼容上游动态 CDN 令牌过期场景。

---

## 6. 设置页与交互改动清单（遵守极简短文案规范）

| 文件 | 最小改动 |
| --- | --- |
| `BtSettingsPage.ets` | ① 「在线源」Tab `tabRules()` 纳入 `factoryId === 'maccms'`；② 源角标：保留 `Text('Stremio')`、`Text('在线')`，MacCMS 源显示 `苹果CMS` 胶囊标签；③ 订阅列表 `subscriptionsContent()` 为非本地订阅行右侧新增紧凑刷新图标按钮（`sys.symbol.arrow_clockwise` 或 `*_fill` 变体，点按调用 `refreshSubscription(id)` 并显示加载态与结果 toast）。 |
| `BtSubscriptionDialog.ets` | ① 更新底部提示文案补充支持「苹果CMS / TVBox JSON」；② 导入/刷新成功若有跳过项（如 `lives`、`type: 3`），展示简洁 toast/提示。 |
| `BtCustomSiteDialog.ets` | 协议胶囊新增 `'maccms'`（「苹果CMS」），输入单个 `provide/vod` API 地址即可添加自定义苹果CMS 源，明文 `http://` 显示既有 `'HTTP 明文，请求前需确认'` 提示。 |
| `BtBrowseContent.ets` | 聚合搜索 `query()` 并行检索已启用的 `maccms` 源，复用 `VodWebFallbackHit` 与 `webFallbackCard` 展示，点击直达 `AggregateDetailPage` 在线分段。 |

---

## 7. 契约与回归风险控制

经核查，本次拟修改的 9 个既有文件均**未被** `verify-hash-audit.mjs` 的 SHA-256 哈希钉住；实施中需严格守住以下字面量断言：
- `BtSubscriptionService.ets`：`activeRssRules()` 方法体内不得出现 `'web-selector'` 或 `'maccms'`；
- `BtSettingsPage.ets` / `BtSubscriptionDialog.ets`：保留 `onDelete`、`Button('删除订阅源'`、`confirmRemoveSubscription`、`restoreDefaultSubscription()`、`title: '恢复 XPlayer 官方订阅源'`、`Text('Stremio')`、`Text('在线')`、`'DocumentViewPicker'`、`'订阅链接'`、`'本地 JSON'`；
- `BtCustomSiteDialog.ets`：保留 `'Stremio 插件'`、`'网页规则'`、`['anime', 'tv', 'movie']`、`'HTTP 明文，请求前需确认'`；
- `VodSourceService.ets` / `AggregateDetailPage.ets`：保留 `succeededCount`、`webSucceededCount`、`Button('换关键词'`、`{ key: 'online', label: '在线' }, { key: 'bt', label: 'BT' }`、`sys.symbol.play_circle_fill` 等既有契约；
- 图标全用 HM Symbol `*_fill` 实心圆润变体，卡片不加 `.border(`，`scrollBar` 只用 `BarState.Off`。

---

## 8. 配套实施计划

分阶段施工任务书与子代理派工提示词见：[2026-12-30-maccms-vod-sources-plan.md](file:///f:/Program/Xplayer_ohos/docs/design/2026-12-30-maccms-vod-sources-plan.md)。
