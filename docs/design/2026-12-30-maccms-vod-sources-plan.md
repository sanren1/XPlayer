# MacCMS（苹果CMS V10）订阅源与解析播放实施计划

配套设计：[2026-12-30-maccms-vod-sources-design.md](file:///f:/Program/Xplayer_ohos/docs/design/2026-12-30-maccms-vod-sources-design.md)  
日期：2026-12-30  
执行方式：按 **Phase 1 → Phase 3** 串行推进；施工由子代理（优先 `Gemini Helium` 模型）执行，每完成一个 Phase，由主会话亲自审查 `git diff`、全量源码契约检查与 API 26 构建结果后，再进入下一 Phase。

---

## 0. 全局硬约束（各 Phase 共同遵守）

1. **零新增依赖、权限与页面路由**：严禁修改 `entry/oh-package.json5`、`entry/src/main/module.json5`、`entry/src/main/resources/base/profile/main_pages.json` 与 `PlayerPage.readRoute()` 的 `hasOnlyKeys` 键列表。
2. **禁止破坏既有契约断言**：
   - `BtSubscriptionService.ets` 的 `activeRssRules()` 内不得出现 `'web-selector'` 或 `'maccms'`；
   - `BtSubscriptionModel.ts` 保留 `BT_SOURCE_CATEGORIES`、`BT_JSON_ADAPTERS`、`MOVIE_TV_JSON_SEED_VERSION = 6` 与既有 BT/Kazumi 行为不变；
   - `BtSettingsPage.ets` / `BtSubscriptionDialog.ets` / `BtCustomSiteDialog.ets` 保留全部 `verify-p0-settings-fixes.mjs` 与 `verify-vod-web-rules.mjs` 断言（`onDelete`、`Button('删除订阅源'`、`restoreDefaultSubscription()`、`Text('Stremio')`、`Text('在线')`、`'DocumentViewPicker'`、`'Stremio 插件'`、`'网页规则'`、`'HTTP 明文，请求前需确认'`、`BarState.Off`）；
   - `VodSourceService.ets` / `AggregateDetailPage.ets` / `BtBrowseContent.ets` 保留全部 `verify-vod-*.mjs` 与 `verify-aggregate-matching.mjs` 断言；
   - `BtHttp.ets` 保持不变，订阅 HTTPS 重定向在 `BtSubscriptionService` 内独立处理。
3. **合规与安全底线**：
   - 不在代码或示例清单中写入 `maccms-source-checker` 或任何第三方影视资源站域名；
   - 仅透传白名单头（`Referer`、`User-Agent`、`Origin`），禁止 `Cookie` / `Authorization`；
   - 任何站点 URL、播放流 URL、Header 不得写入诊断日志、HiLog 或 `PlaybackHistory`；
   - 明文 `http://` 接口与播放流不得静默放行，必须经用户显式确认；默认拒绝私网/环回 host（本地联调需显式开启）。
4. **UI 风格底线**：HM Symbol 仅用圆润实心 `*_fill` 变体，卡片不加 `.border(`，文案简短无多余副标题。
5. **每阶段统一验收命令（PowerShell）**：
   ```powershell
   # 1) 全量源码契约与哈希审计
   $fails = @(); Get-ChildItem scripts\verify-*.mjs | ForEach-Object { node $_.FullName 2>&1 | Out-Null; if ($LASTEXITCODE -ne 0) { $fails += $_.Name } }; Write-Host "Fails: $($fails.Count)"; $fails

   # 2) API 26 Debug HAP 构建
   $env:DEVECO_SDK_HOME = "E:\Software\DevEco Studio\sdk"
   $env:JAVA_HOME = "E:\Software\DevEco Studio\jbr"
   & "E:\Software\DevEco Studio\tools\node\node.exe" "E:\Software\DevEco Studio\tools\hvigor\bin\hvigorw.js" assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --no-daemon

   # 3) 自动检测真机并推送安装（无设备时跳过并说明）
   & "E:\Software\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" list targets
   # 若有设备 ID：
   & "E:\Software\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" install -r entry/build/default/outputs/default/entry-default-signed.hap
   ```
6. **禁止自动提交**：严禁执行 `git commit`、`git push`、`git checkout` 或改动无关文件。

---

## 阶段总览

| Phase | 核心目标 | 新增文件 | 修改文件 | 新增校验脚本 |
| --- | --- | --- | --- | --- |
| **Phase 1** | MacCMS 纯 TS 模型 + 多格式订阅解析/刷新 + 设置页在线源管理与测活 | `entry/src/main/ets/media/MacCmsModel.ts`, `docs/design/xplayer-maccms-sources-sample.json` | `VodModel.ts`, `BtSubscriptionModel.ts`, `BtSubscriptionService.ets`, `SourceProbeService.ets`, `BtSettingsPage.ets`, `BtSubscriptionDialog.ets`, `BtCustomSiteDialog.ets` | `scripts/verify-vod-maccms-model.mjs` |
| **Phase 2** | `MacCmsClient` 安全网络层 + `VodSourceService` 并发渐进搜索与路由预热 | `entry/src/main/ets/media/MacCmsClient.ets` | `VodSourceService.ets` | `scripts/verify-vod-maccms-service.mjs` |
| **Phase 3** | 详情页直链/嗅探分流 + 聚合搜索兜底 + 继续观看续播 + 本地 Mock 端到端验证 | — | `AggregateDetailPage.ets`, `BtBrowseContent.ets`, `HomePlayback.ets`, `scripts/mock-vod-server.mjs` | `scripts/verify-vod-maccms-e2e.mjs` |

---

## Phase 1：MacCMS 纯 TS 模型 + 订阅格式兼容与刷新 + 设置页管理与测活

### 目标
完成苹果CMS V10 协议纯 TS 解析核心，打通 `tvbox.json` / `libretv_apis.json` / `checked_sources.json` / XPlayer v1（`type: 'maccms'`）的远程订阅、本地导入、文本粘贴导入与单站自定义添加，并在设置页补齐订阅一键刷新、在线源展示与单/批量测活。

### 施工任务书（派工给施工方子代理）
1. **扩展 `entry/src/main/ets/media/VodModel.ts`**：
   - 将 `VodSourceKind` 扩展为 `'stremio-http' | 'web-selector' | 'maccms'`。
2. **新增 `entry/src/main/ets/media/MacCmsModel.ts`（纯 TS，可被 Node 直接 import）**：
   - `normalizeMacCmsApiUrl(rawUrl: string): string | undefined`：
     - 剥离 `/from/<线路>/` 段与尾部 `/`；拒绝控制字符、空白与非 `http(s)://`；
     - 导出 `macCmsCanonicalKey(normalizedApi: string): string`（去 `www.` 的 `host + pathname.toLowerCase()`，供去重与稳定 `rule.id` 使用）。
   - `buildMacCmsListUrl` / `buildMacCmsSearchUrl` / `buildMacCmsDetailUrl`（统一用 `?ac=videolist&wd=...`、`?ac=videolist&ids=...`，另提供 `ac=detail&ids=...` 降级构造）。
   - `parseMacCmsSubscriptionJson(parsed: Object, subscriptionId: string, fallbackName?: string)`：
     - 识别 3 种格式：`tvbox.json`（`sites[]`，仅收 `type === 1` 或 `/provide\/vod|inc\/apijson/i`，跳过 XML 与 `type === 3` 爬虫，统计 `skippedLives` 与 `skippedSites`）、`libretv_apis.json`（`apis[]`）、`checked_sources.json`（`results[]` 仅收 `status === 'ok'`）；
     - 生成 `BtSourceRule`（`factoryId: 'maccms'`、`id: subscriptionId + ':maccms:' + canonicalKey`、`categories: ['anime', 'tv', 'movie']`、`supported: true`、`enabled: true`）并按 `canonicalKey` 去重；
     - 返回 `{ name?, rules, notice? }`（若有跳过直播/爬虫源，生成简短中文说明）。
   - `parseMacCmsSearchResponse(rawText: string, apiUrl: string)` 与 `parseMacCmsDetailResponse(rawText: string, apiUrl: string)`：
     - 解析 `list[]` 中的 `vod_id`、`vod_name`、`vod_pic`、`vod_remarks`、`vod_year`、`vod_play_from`、`vod_play_note`、`vod_play_url`；
     - 解析出带内联播放数据的 `ParsedMacCmsWork`（供 `videolist` 预热路由缓存）。
   - `parseMacCmsPlayRoutes(work, ruleId, ruleName, apiUrl, baseHeaders?): Array<VodPlayRoute>`：
     - 按 `vod_play_note`（默认 `'$$$'`）拆分线路、`#` 拆集、`$` 拆 `集名$URL`（容错无 `$` 与多 `$`）；
     - 调用 `classifySniffedMediaUrl` 区分直链（写入 `streamUrl`）与网页分享页（写入 `pageUrl`）；
     - 将直链线路排在分享页线路前，推断分集号 `episodeNumber`。
3. **扩展 `entry/src/main/ets/media/BtSubscriptionModel.ts` 与 `BtSubscriptionService.ets`**：
   - `BtSourceRule.factoryId` 与 `CustomBtSiteOptions.factoryId` 纳入 `'maccms'`；
   - `decodeBtSubscriptionState`、`parseXPlayerSourcesV1`（支持 `type: 'maccms'`）与 `parseImportedSubscriptionPayload` 接入 `parseMacCmsSubscriptionJson`，`ParsedBtSubscription` 增加可选 `readonly notice?: string`；
   - `BtSubscriptionService.ts`：
     - 保持 `activeRssRules()` 严格不包含 `'web-selector'` 与 `'maccms'`；
     - 新增 `activeMacCmsRules(category?: BtSourceCategory)`，更新 `hasEnabledOnlineVodSources` 与 `countOnlineAndBtRules` 纳入 `'maccms'`；
     - 新增订阅 HTTPS 安全拉取（支持最多 3 次 HTTPS 且非私网重定向、15s 超时，不修改 `BtHttp.ets`）；支持把通用 `github.com/<owner>/<repo>/blob/<branch>/<path>.json` 映射为 `raw.githubusercontent.com` + `fastly.jsdelivr.net`；
     - `addSubscription` / `importSubscriptionFromText` / `refreshSubscription` 返回或暴露导入摘要 `notice`（保持原有调用兼容）。
4. **扩展 `entry/src/main/ets/media/SourceProbeService.ets`**：
   - 新增 `probeMacCms(rule, allowHttp, shouldCancel?)`：请求 `{api}?ac=list`，校验 JSON 且含 `list` 数组，返回延迟与状态（明文 `http://` 返回 `http-confirm`）。
5. **更新设置 UI（`BtSettingsPage.ets`、`BtSubscriptionDialog.ets`、`BtCustomSiteDialog.ets`）**：
   - `BtSettingsPage.ets`：`tabRules()` 在 `ruleTab === 'online'` 纳入 `'maccms'`；规则行显示 `苹果CMS` 角标（保留 `Text('Stremio')` 与 `Text('在线')`）；订阅列表 `subscriptionsContent()` 为非本地订阅行右侧新增紧凑一键刷新按钮（使用 HM Symbol `*_fill` 或现有旋转刷新图标规范，刷新时显示 `LoadingProgress`，完成后更新列表并展示简短提示）。
   - `BtSubscriptionDialog.ets`：更新引导说明涵盖「苹果CMS / TVBox JSON」，导入或刷新若有 `notice`（如跳过直播源/爬虫源）通过提示展示。
   - `BtCustomSiteDialog.ets`：协议胶囊新增 `'maccms'`（「苹果CMS」），校验 `provide/vod` 等有效 URL，保留 `'HTTP 明文，请求前需确认'` 提示与既有协议选项。
6. **新增联调示例与单测脚本**：
   - 新增 `docs/design/xplayer-maccms-sources-sample.json`（仅指向 `127.0.0.1` Mock 模板，默认 `enabledByDefault: false`，无第三方域名）；
   - 新增 `scripts/verify-vod-maccms-model.mjs`：直接导入 `MacCmsModel.ts` 与 `BtSubscriptionModel.ts`，全面测试 `tvbox.json`（含 `lives` 与 `type: 3` 过滤）、`libretv_apis.json`、`checked_sources.json`、稳定 `rule.id`、`/from/.../` 规范化、`$$$`/`#`/`$` 混合直链+分享页解析与直链优先排序、以及 `activeRssRules` 隔离与 UI 契约。

### Phase 1 验收标准
- 全量 `scripts/verify-*.mjs`（含新脚本 `verify-vod-maccms-model.mjs`）0 失败；
- API 26 Debug HAP 构建成功，检测 `hdc` 并自动安装（无设备说明跳过）。

---

## Phase 2：`MacCmsClient` 网络层 + `VodSourceService` 渐进多源聚合

### 目标
实现安全的 MacCMS HTTP 客户端，并将 `maccms` 源接入 `VodSourceService` 的统一在线源并发池，支持 30+ 源渐进回填、取消信号、`videolist` 路由缓存预热与 HTTP 明文隔离。

### 施工任务书（派工给施工方子代理）
1. **新增 `entry/src/main/ets/media/MacCmsClient.ets`**：
   - 独立于 `BtHttp.ets`，参照 `WebSelectorClient.ets` 实现安全请求（`maxRedirects: 0` 手动校验最多 5 次重定向、8s 超时、2MB 上限、白名单头、取消回调、`http://` 未确认抛 `HTTP_CONFIRM_REQUIRED`、默认拦截私网/环回 host、诊断日志零 URL/Header 泄露）；
   - 提供 `searchVod(apiUrl, keyword, options)` 与 `fetchVodDetail(apiUrl, vodId, options)`（先查 `?ac=videolist&ids=...`，若缺失 `vod_play_url` 则降级补查 `?ac=detail&ids=...`）。
2. **扩展 `entry/src/main/ets/media/VodSourceService.ets`**：
   - 扩展 `isWebRuleHttpPlaintext(rule)`（或新增 `isOnlineRuleHttpPlaintext(rule)` 兼容调用）覆盖 `maccms` 的 `http://` 检测；
   - 在 `searchWebWorks(...)`（或统一在线源搜索路径，保留原方法签名与 `succeededCount` 断言完全向后兼容）中并行纳入 `BtSubscriptionService.activeMacCmsRules(category)`：
     - 新增可选参数 `onGroupReady?: (group: VodWebSourceMatchGroup) => void` 与 `shouldCancel?: () => boolean`，每个站点命中即刻回调推送；
     - 若 MacCMS 搜索响应的 `ParsedMacCmsWork` 已携带有效 `vod_play_url`，直接构建 `VodPlayRoute[]` 写入 `routesCache`（key 对齐 `${rule.id}|...|${detailUrl}`），实现零二次请求；
     - 保持 4 路并发池、5 分钟 TTL 缓存与 in-flight 去重，将未授权的 `http://` MacCMS 规则归入 `pendingHttpRules`。
   - 扩展 `loadWebWorkRoutes(rule, candidate, allowHttp, forceRefresh)`：当 `rule.factoryId === 'maccms'` 时优先命中 `routesCache`，未命中则通过 `MacCmsClient.fetchVodDetail` 拉取并解析为 `VodPlayRoute[]`。
3. **新增验证脚本 `scripts/verify-vod-maccms-service.mjs`**：
   - 静态校验 `MacCmsClient.ets` 安全边界（`maxRedirects: 0`、`HTTP_CONFIRM_REQUIRED`、私网拦截、无 URL 日志）与 `VodSourceService.ets` 渐进回调、缓存预热及 `maccms` 分发；
   - 结合临时本地 HTTP server 校验 MacCMS 搜索 → 详情降级 → 路由生成契约。

### Phase 2 验收标准
- 全量 `scripts/verify-*.mjs`（含 `verify-vod-maccms-service.mjs`）0 失败；
- API 26 Debug HAP 构建成功，检测 `hdc` 并自动安装。

---

## Phase 3：详情页直链/嗅探分流 + 聚合搜索兜底 + 继续观看与全链路验收

### 目标
在 `AggregateDetailPage`、`BtBrowseContent` 与 `HomePlayback` 打通 MacCMS 端到端搜索、选集、直链秒开、分享页自动嗅探兜底、播中换线与首页续播，并扩展本地 Mock 服务完成全链路验证。

### 施工任务书（派工给施工方子代理）
1. **升级 `entry/src/main/ets/pages/AggregateDetailPage.ets`**：
   - 在 `loadOnlineWebSources` 中接入 `onGroupReady` 渐进回填（并维护请求代次 `seq` 与离页/换关键词取消信号，防止旧请求覆盖新状态）；
   - **升级 `resolveCandidatesWithRetry(candidates, rule, onProgress)`**：
     - 若 `cand.streamUrl` 非空：检查明文 HTTP 授权（若为 `http://` 且未授权，调用 `confirmPlainHttpRule`），经 `sanitizeVodStreamUrl` 校验并补齐白名单默认头后直接返回就绪候选，**不拉起 `ArkWebVideoSniffer`**；
     - 若 `cand.streamUrl` 为空且 `cand.pageUrl` 非空：保持现有 `startSniff` 无头嗅探路径；
     - 同一资源站含多条候选（如直链线路 + 分享页线路）时按序串联重试。
   - **升级 `createLazySniffResolver`**：同样对 `cand.streamUrl` 直通校验、对仅 `pageUrl` 走按需嗅探，确保连播下一集与播中切线（`PlayerPage`）无感支持直链和分享页混合线路。
   - `openOnlineEpisodeSourceOption` / `openOnlineMovieSource` / `createAndPushWebVodLease` 中正确传递 `sourceKind: rule.factoryId === 'maccms' ? 'maccms' : 'web-selector'`，保证 `VodProgressStore` 准确记录来源类型。
2. **更新 `entry/src/main/ets/components/bt/BtBrowseContent.ets`**：
   - 聚合搜索 `query()` 中 `VodSourceService` 自动覆盖已启用的 `maccms` 源（含渐进更新 `webSearchHits`），无 TMDB Key 时也可直接搜到苹果CMS 条目并点击「选线」进入 `AggregateDetailPage` 在线分段。
   - 保留 `verify-aggregate-matching.mjs` 全部断言。
3. **更新 `entry/src/main/ets/components/home/HomePlayback.ets`**：
   - 在 `openRemoteContinue` 的 `'vod'` 分支支持 `sourceKind === 'maccms'`：按 `sourceId` 找到规则后通过 `VodSourceService` 重查路线并定位对应集号，直链直接起播、分享页或缺失时清晰引导进入详情页。
4. **扩展 `scripts/mock-vod-server.mjs` 并新增 `scripts/verify-vod-maccms-e2e.mjs`**：
   - 在 `scripts/mock-vod-server.mjs` 新增本地模拟苹果CMS V10 端点（`/maccms/api.php/provide/vod`，支持 `ac=list`、`ac=videolist&wd=...`、`ac=videolist&ids=...`，返回 `lzm3u8$$$liangzi` 双线路——一条为带防盗链检测的 `.m3u8` 直链，一条为可嗅探 `/share/` 播放页）及 `/mock/tvbox.json`（含 `sites` + `lives` + `type: 3` 跳过用例）；
   - `scripts/verify-vod-maccms-e2e.mjs`：启动 Mock 服务验证订阅导入（含跳过统计）、API 搜索与路由解析（直链前置）、以及 `AggregateDetailPage` / `BtBrowseContent` / `HomePlayback` 分流契约。

### Phase 3 验收标准
- 全量 `scripts/verify-*.mjs` 0 失败（含 `verify-hash-audit.mjs` 与 3 个新 MacCMS 校验脚本）；
- API 26 Debug HAP 构建成功，检测 `hdc` 并自动安装；
- 输出供用户在 MatePad Pro `MRDI-W10` 上实测的真机验收检查表（导入 `tvbox.json` 订阅 → 一键刷新 → 在线源测活与停用失败源 → 聚合搜索/详情页秒播直链 → 分享页嗅探兜底 → 播中切线与续播）。

---

## 主会话每阶段审查清单

1. 检查 `git status -sb` 与 `git diff --stat`，确认改动范围严格匹配当前 Phase，无夹带第三方盗版域名或无关改动。
2. 逐条核查全局硬约束（零新增依赖/权限/页面、`activeRssRules` 隔离、明文 HTTP 与私网防护、日志零 URL、UI 规范）。
3. 亲自复核全量 `scripts/verify-*.mjs` 输出、API 26 构建结果与 `hdc` 设备安装状态。
