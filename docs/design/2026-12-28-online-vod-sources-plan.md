# 在线 VOD 订阅源（组合 2）完整实施计划与 Gemini 施工提示词

配套设计：[2026-12-28-online-vod-sources-design.md](file:///f:/Program/Xplayer_ohos/docs/design/2026-12-28-online-vod-sources-design.md)
日期：2026-12-28
执行方式：按 Phase 1 → Phase 5 **串行推进**；每完成一个 Phase，由主会话亲自审查 `git diff`、源码契约检查输出与 API 26 构建产物后，再进入下一 Phase。

---

## 0. 全局硬约束（所有阶段共同遵守）

在每个 Phase 施工前，必须遵守以下仓库红线（违反任意一条会导致既有 `scripts/verify-*.mjs` 失败或破坏架构）：

1. **零新增依赖与权限**：禁止修改 `entry/oh-package.json5` 依赖项与 `entry/src/main/module.json5` 权限列表（`verify-t6-playback.mjs` 精确断言）。
2. **零新增页面路由**：禁止修改 `entry/src/main/resources/base/profile/main_pages.json`（`verify-t6-playback.mjs` 精确断言）。
3. **禁止改动 `PlayerPage` 路由白名单**：禁止修改 `PlayerPage.ets` 的 `hasOnlyKeys(route, [...])` 与 `hasOnlyKeys(media, [...])`，一律通过 `VodPlaybackLeaseRegistry`（`vod-lease://...`）传递上下文。
4. **禁止破坏既有字面量断言**：
   - `MpvPlayerEngine.ets` 必须保留字面量分支 `this.player.open(new Media(uri), false)`；
   - `PlayerPage.ets` 中 `this.releaseNetworkLease()` 必须恰好出现 1 次（在 `controller.release()...finally(...)` 中）；
   - `LocalMediaSourceResolver.ets` 必须保留 `if (btPlayerPlayback(media.uri) !== undefined) return { media, closeFd: false }` 与 `openPickedMediaSource(media.uri)`；
   - `BtStremioModel.ts` 必须保留既有 `parseStremioStreams` 跳过纯 HTTP 流的行为不变；
   - `docs/design/xplayer-sources-v2-sample.json` 保持 17 条既有内容不动；
   - `UnifiedContinueModel.ts` 的 `mergeContinueWatching` 保持 3/4/5 参数向后兼容；
   - `HomePage.ets` / `PlayerPage.ets` 禁止出现 `console.`、`hilog.`、`JSON.stringify`、`localStorage`、`filePath`、`decodeURIComponent`、`uri.split`、`.switchEngine(`。
5. **UI 与合规底线**：
   - 图标仅使用 HM Symbol `*_fill` 实心圆润变体，卡片不加 `.border(`；
   - 仅允许白名单 HTTP 请求头（`Referer`、`User-Agent`、`Origin`），禁止 `Cookie` / `Authorization`；
   - 禁止将任何站点 URL、嗅探流 URL、Header 写入诊断日志、HiLog 或 `PlaybackHistory`；
   - 不在代码或示例清单中写入任何未经授权的第三方盗版资源站域名。
6. **每阶段必须通过的统一验收命令（Windows PowerShell）**：
   ```powershell
   # 1) 全量契约与哈希审计
   $fails = @(); Get-ChildItem scripts\verify-*.mjs | ForEach-Object { node $_.FullName 2>&1 | Out-Null; if ($LASTEXITCODE -ne 0) { $fails += $_.Name } }; Write-Host "Fails: $($fails.Count)"; $fails

   # 2) API 26 Debug HAP 构建
   $env:DEVECO_SDK_HOME = "E:\Software\DevEco Studio\sdk"
   $env:JAVA_HOME = "E:\Software\DevEco Studio\jbr"
   & "E:\Software\DevEco Studio\tools\node\node.exe" "E:\Software\DevEco Studio\tools\hvigor\bin\hvigorw.js" assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --no-daemon

   # 3) 检测连接设备并自动安装（无设备跳过）
   & "E:\Software\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" list targets
   # 若有设备 ID：
   & "E:\Software\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" install -r entry/build/default/outputs/default/entry-default-signed.hap
   ```
7. **禁止自动提交**：严禁执行 `git commit`、`git push`、`git checkout` 或回滚工作区无关文件。

---

## 阶段总览

| Phase | 目标 | 新增文件 | 修改文件 | 新增验证脚本 |
|---|---|---|---|---|
| **Phase 1** | 通用 VOD 模型 + 双引擎原生 Header + `VodPlaybackLease` + `PlayerPage` 接入 | `VodModel.ts`, `VodPlaybackLease.ets` | `OpenedMediaSourceContract.ets`, `AvPlayerEngine.ets`, `MpvPlayerEngine.ets`, `LocalMediaSourceResolver.ets`, `PlayerPage.ets`, `HomePlayback.ets` | `scripts/verify-vod-foundation.mjs` |
| **Phase 2** | Stremio HTTP 流扩展 + `VodProgressStore` + 继续观看 + 详情页分段切换 + 播中换线与错误卡切线 | `VodProgressStore.ets` | `BtStremioModel.ts`, `BtStremioClient.ets`, `BtSourceService.ets`, `UnifiedContinueModel.ts`, `HomePage.ets`, `HomePlayback.ets`, `AggregateDetailPage.ets`, `PlayerPage.ets`, `PlayerAnchorMenus.ets`, `PlayerErrorCard.ets` | `scripts/verify-vod-stremio-and-ui.mjs` |
| **Phase 3** | 纯 TS `HtmlXPathCore` + `WebSelectorModel` + 订阅模型扩展 + 本地/粘贴 JSON 导入 + 合规示例清单 | `HtmlXPathCore.ts`, `WebSelectorModel.ts`, `docs/design/xplayer-vod-sources-sample.json` | `BtSubscriptionModel.ts`, `BtSubscriptionService.ets`, `BtSubscriptionDialog.ets`, `BtCustomSiteDialog.ets`, `BtSettingsPage.ets` | `scripts/verify-vod-web-rules.mjs` |
| **Phase 4** | `WebSelectorClient` + `VodSourceService` + 无头 `ArkWebVideoSniffer` + 详情页 `web-selector` 候选切换与嗅探播放 + 本地 Mock 服务 | `WebSelectorClient.ets`, `VodSourceService.ets`, `ArkWebVideoSniffer.ets`, `scripts/mock-vod-server.mjs` | `AggregateDetailPage.ets`, `PlayerPage.ets`, `HomePlayback.ets` | `scripts/verify-vod-sniffer.mjs` |
| **Phase 5** | `BtBrowseContent` 兜底搜索 + 播中冷启动换线与取消态打磨 + 回归清理 | — | `BtBrowseContent.ets`, `AggregateDetailPage.ets`, `PlayerPage.ets` | 补充至上述 4 个 verify 脚本 |

---

## Phase 1：通用 VOD 播放底座与双引擎原生 Header 透传

### 目标
在不修改 `PlayerRouteParams` / `MediaItem` 路由键、不引入本机代理的前提下，打通「`VodPlaybackLease` → `LocalMediaSourceResolver` → AVPlayer / MPV 原生自定义 HTTP Header 播放」的完整播放底座。

### 可直接投喂给 Gemini 的施工提示词（Phase 1）

```text
请根据 `docs/design/2026-12-28-online-vod-sources-design.md` 与 `docs/design/2026-12-28-online-vod-sources-plan.md` 完成 **Phase 1：通用 VOD 播放底座与双引擎原生 HTTP Header 透传**。

### 必读现有代码（动手前先读）
- `entry/src/main/ets/player/OpenedMediaSourceContract.ets`
- `entry/src/main/ets/player/AvPlayerEngine.ets`
- `entry/src/main/ets/player/MpvPlayerEngine.ets`
- `entry/oh_modules/@mpv-ohos/mpv-arkts/src/main/ets/models/Media.d.ets`
- `entry/src/main/ets/player/LocalMediaSourceResolver.ets`
- `entry/src/main/ets/media/MediaServerPlaybackLease.ets`（参照其 Lease Registry 写法）
- `entry/src/main/ets/pages/PlayerPage.ets`（`readRoute`、`isAnyNetworkLeaseUri`、`isNetworkMedia`、`releaseNetworkLease`、`openWithIntro`）
- `entry/src/main/ets/components/home/HomePlayback.ets`（`pushPlayer`）

### 具体改动清单
1. **新增 `entry/src/main/ets/media/VodModel.ts`（纯 TS，可被 Node 直接 import）**：
   - 定义并导出 `VodSourceKind` (`'stremio-http' | 'web-selector'`)、`VodSubtitleTrack`、`VodStreamCandidate`、`VodEpisodeEntry`、`VodWorkCandidate`、`VodPlayRoute`、`VodProgressMeta`。
   - 导出纯函数：
     - `sanitizeVodHeaders(raw?: Record<string, string>): Record<string, string> | undefined`：仅允许白名单头（忽略大小写匹配 `Referer`、`User-Agent`、`Origin`），剔除 `\r\n\0`，拒绝 `Cookie` / `Authorization` 等非白名单头；无有效头时返回 `undefined`。
     - `isPrivateOrLoopbackHost(rawUrl: string): boolean`：识别 `localhost`、`127.*`、`0.0.0.0`、`::1`、`10.*`、`192.168.*`、`172.16-31.*`、`169.254.*`、`fc00::/fd00::/fe80::`。
     - `sanitizeVodStreamUrl(rawUrl: string, allowHttp?: boolean, allowPrivateHost?: boolean): string | undefined`：校验合法 `https://`（仅 `allowHttp === true` 时放行 `http://`），剔除控制字符，默认拒绝 `isPrivateOrLoopbackHost`（仅 `allowPrivateHost === true` 时允许，用于测试）。
     - `classifySniffedMediaUrl(rawUrl: string): 'hls' | 'mp4' | 'other' | undefined`：过滤 `.ts` / `.m4s` / `.key` / `.js` / `.css` / `.png` / `.jpg` / `.jpeg` / `.webp` / `.gif` / `.svg` / `.woff` / `.woff2` / `.html` / `.htm` 与 `blob:` / `data:`；识别 `.m3u8` -> `'hls'`，`.mp4`/`.m4v` -> `'mp4'`，`.mkv`/`.flv`/`.webm` 或明确流路径 -> `'other'`。
2. **新增 `entry/src/main/ets/media/VodPlaybackLease.ets`**：
   - 参照 `MediaServerPlaybackLease.ets`，定义 URI 协议 `vod-lease://vod-lease-<n>/<index>`（`/^vod-lease:\/\/(vod-lease-\d+)(?:\/(\d+))?$/`）。
   - 提供静态 `VodPlaybackLeaseRegistry`：
     - `isLeaseUri(uri?: string): boolean`、`leaseIdOf(uri?: string): string | undefined`
     - `create(episodes: ReadonlyArray<VodLeaseEpisode>, initialIndex: number, progressMeta?: VodProgressMeta): VodLeaseHandle`（返回 `{ leaseId, playlist, initialIndex }`，每集支持已就绪的 `alternatives: Array<VodStreamCandidate>` 及可选按需解析器 `resolveStream?: (candidate: VodStreamCandidate) => Promise<VodStreamCandidate>`）
     - `alternativesOf(uri: string): ReadonlyArray<VodStreamCandidate>`、`activeCandidateOf(uri: string): VodStreamCandidate | undefined`、`setActiveCandidate(uri: string, candidateId: string): boolean`、`nextAlternativeOf(uri: string): VodStreamCandidate | undefined`
     - `progressMetaOf(uri: string): VodProgressMeta | undefined`
     - `resolve(media: MediaItem): Promise<OpenedMediaSource>`（读取当前活跃候选流的 `streamUrl` 与经 `sanitizeVodHeaders` 清洗后的 `headers`；若尚未解析且存在 `resolveStream`，先解析并校验 URL 合法性；返回 `{ media: { ...media, uri: resolvedUrl }, httpHeaders, closeFd: false, close }`）
     - `releaseSource(source: OpenedMediaSource): void` 与 `close(leaseId: string): void`。
   - 严禁把原始 URL 或 Header 写入日志/诊断。
3. **扩展 `entry/src/main/ets/player/OpenedMediaSourceContract.ets`**：
   - 新增可选字段 `readonly httpHeaders?: Record<string, string>;`。
4. **更新 `entry/src/main/ets/player/AvPlayerEngine.ets`**：
   - 在 `open(source)` 中，当 `source.fd === undefined` 时：
     - 若 `source.httpHeaders !== undefined && Object.keys(source.httpHeaders).length > 0`，调用 `const mediaSource: media.MediaSource = media.createMediaSourceWithUrl(source.media.uri, source.httpHeaders); await player.setMediaSource(mediaSource);`；
     - 否则保持原有 `player.url = source.media.uri;` 不变。
5. **更新 `entry/src/main/ets/player/MpvPlayerEngine.ets`**：
   - 在 `tryOpen()` 中，从 `source.httpHeaders` 构造 `Map<string, string>`（若有条目）：
     - 若同时有 `startSec` 和 `httpHeaders`，传 `new Media(uri, { start: startSec, httpHeaders })`；
     - 若仅有 `httpHeaders`，传 `new Media(uri, { httpHeaders })`；
     - 若仅有 `startSec`，保持 `new Media(uri, { start: startSec })`；
     - **若均无，必须保留原字面量分支 `this.player.open(new Media(uri), false)`**（`verify-t6-playback.mjs` 精确断言！）。
6. **更新 `entry/src/main/ets/player/LocalMediaSourceResolver.ets`**：
   - 在 `resolve()` 与 `release()` 中新增 `VodPlaybackLeaseRegistry.isLeaseUri(media.uri)` / `releaseSource(source)` 分支；保留既有 `WebDav`、`MediaServer`、`btPlayerPlayback` 与 `openPickedMediaSource(media.uri)` 逻辑不变。
7. **更新 `entry/src/main/ets/pages/PlayerPage.ets` 与 `entry/src/main/ets/components/home/HomePlayback.ets`**：
   - `PlayerPage.readRoute()`：不修改 `hasOnlyKeys` 键列表！在 playlist lease 一致性校验处补充 `VodPlaybackLeaseRegistry.leaseIdOf(uri)` 校验。
   - `PlayerPage.isAnyNetworkLeaseUri(uri)`：加入 `VodPlaybackLeaseRegistry.isLeaseUri(uri)`。
   - `PlayerPage.releaseNetworkLease()`：在方法体内增加 `VodPlaybackLeaseRegistry.close(vodLeaseId)`（**确保全文件 `this.releaseNetworkLease()` 仍恰好出现 1 次**）。
   - `HomePlayback.pushPlayer`：推入失败时的清理分支补充 `VodPlaybackLeaseRegistry.isLeaseUri(route.media.uri)`。
8. **新增源码与单测脚本 `scripts/verify-vod-foundation.mjs`**：
   - 真实导入 `VodModel.ts` 测试 `sanitizeVodHeaders`（拒绝 `Cookie`/`Authorization`/CRLF，保留 `Referer`/`User-Agent`/`Origin`）、`isPrivateOrLoopbackHost`、`sanitizeVodStreamUrl`、`classifySniffedMediaUrl`；
   - 校验 `VodPlaybackLease.ets`、`AvPlayerEngine.ets`（`createMediaSourceWithUrl`/`setMediaSource`）、`MpvPlayerEngine.ets`（`httpHeaders`）、`LocalMediaSourceResolver.ets`、`PlayerPage.ets` 契约。

### 严格禁止
- 禁止改动 `module.json5`、`entry/oh-package.json5`、`main_pages.json`、`hasOnlyKeys` 键名。
- 禁止在 `PlayerPage.ets` / `HomePage.ets` 引入 `console.`、`hilog.`、`JSON.stringify`、`uri.split`、`decodeURIComponent`、`filePath`、`.switchEngine(`。
- 禁止执行 `git commit` / `git push` / 回滚无关文件。

### 验收要求
1. 运行全量 `scripts/verify-*.mjs`（确认 0 失败，含 `verify-hash-audit.mjs` 与新脚本 `verify-vod-foundation.mjs`）。
2. 使用 DevEco 自带 node 运行 API 26 `assembleHap` 构建成功。
3. 检测 `hdc list targets`，如有连接设备则自动 `hdc install -r`。
4. 汇报：改动文件与关键行号、全量 verify 结果、构建输出、hdc 状态，停下等待主会话审查。
```

---

## Phase 2：Stremio HTTP 流扩展 + 详情页分段切换 + 播中换线与继续观看

### 目标
在 Phase 1 底座上，立刻打通 **欧美剧 / 电影 Stremio HTTP 直链播放**、`AggregateDetailPage` 顶部「在线 / BT」分段切换、`PlayerPage` 播中切线保进度 + 错误卡一键切线、以及独立 `VodProgressStore` 接入首页「继续观看」。

### 可直接投喂给 Gemini 的施工提示词（Phase 2）

```text
请基于已审查通过的 Phase 1，继续完成 `docs/design/2026-12-28-online-vod-sources-design.md` 中的 **Phase 2：Stremio HTTP 流扩展 + 详情页分段切换 + 播中换线与继续观看**。

### 必读现有代码
- `entry/src/main/ets/media/BtStremioModel.ts`
- `entry/src/main/ets/media/BtStremioClient.ets`
- `entry/src/main/ets/media/BtSourceService.ets`
- `entry/src/main/ets/data/BtProgressStore.ets`
- `entry/src/main/ets/data/UnifiedContinueModel.ts`
- `entry/src/main/ets/pages/HomePage.ets`（`openRemoteContinue` 及继续观看加载）
- `entry/src/main/ets/components/home/HomePlayback.ets`
- `entry/src/main/ets/pages/AggregateDetailPage.ets`（`InteractiveSegmentBar`、`episodesSection`、`movieBtSection`、`openEpisodeSheet`）
- `entry/src/main/ets/pages/PlayerPage.ets`（`switchMediaServerQuality`、`persistNetworkProgress`、`PlayerErrorCard` 与 `PlayerAnchorMenus` 传参）
- `entry/src/main/ets/components/player/PlayerAnchorMenus.ets`（`'more-quality'` 子页）
- `entry/src/main/ets/components/player/PlayerErrorCard.ets`

### 具体改动清单
1. **Stremio HTTP 流解析（`BtStremioModel.ts` + `BtStremioClient.ets` + `BtSourceService.ets`）**：
   - **严禁改动既有 `parseStremioStreams` 的行为**（`verify-bt-sources-v2.mjs` 断言它跳过纯 HTTP 流）。
   - 在 `BtStremioModel.ts` 新增导出 `parseStremioHttpStreams(rawText, sourceId, sourceName, meta?): Array<VodStreamCandidate>`：
     - 解析 `streams[]` 中合法 `https://`（且非 `magnet:`）的 `entry.url`；
     - 从 `entry.behaviorHints?.proxyHeaders?.request` 经 `sanitizeVodHeaders` 提取白名单头；
     - 从 `entry.subtitles` 提取合法 `https://` 外挂字幕；
     - 提取清晰度与简洁线路名，按清晰度与来源排序去重。
   - 在 `BtStremioClient.ets` 中支持单次 HTTP 拉取同时返回 `{ btItems, vodStreams }`（避免对同一 Stremio 插件重复发两次请求），保持原有 `queryMovie` / `queryEpisode` 签名兼容。
   - 在 `BtSourceService.ets` 中扩展 Stremio 5 分钟缓存同时保留 `vodStreams`，并新增 `queryStremioMovieStreams(imdbId, cacheDir, forceRefresh?)` 与 `queryStremioEpisodeStreams(imdbId, season, episode, cacheDir, forceRefresh?)`（复用同一 4 路并发与 TTL 缓存）。
2. **独立 VOD 进度存储与继续观看（`VodProgressStore.ets` + `UnifiedContinueModel.ts` + `HomePage.ets` + `HomePlayback.ets`）**：
   - 新增 `entry/src/main/ets/data/VodProgressStore.ets`（仿 `BtProgressStore.ets`，store 名 `'xplayer-vod-progress'`，上限 200 条，串行写队列；字段：`workKey`, `sourceId`, `sourceName`, `sourceKind`, `title`, `episodeLabel`, `seasonNumber?`, `episodeNumber?`, `imdbId?`, `mediaCategory`, `positionMs`, `durationMs`, `updatedAtMs`——**绝不持久化 `streamUrl` 或 `headers`**）。
   - 扩展 `UnifiedContinueModel.ts`：`ContinueSourceKind` 新增 `'vod'`，`UnifiedContinueItem` 新增 VOD 可选元数据字段，`mergeContinueWatching` 新增第 6 个可选参数 `vod?: ReadonlyArray<VodProgressRecord>`（**保持 3/4/5 参数调用 100% 兼容 `verify-media-server-model.mjs`**）。
   - `HomePage.ets` 加载继续观看时合入 `VodProgressStore.loadAll()`；`HomePlayback.openRemoteContinue` 处理 `sourceKind === 'vod'`（对 `stremio-http` 且有 `imdbId` 的项自动重查当前集 HTTP 流起播；若暂不可用则提示用户进入详情页选线）。
3. **播放页播中换线保进度与错误卡兜底（`PlayerPage.ets` + `PlayerAnchorMenus.ets` + `PlayerErrorCard.ets`）**：
   - 在 `PlayerPage.ets` 参照 `switchMediaServerQuality` 新增 `switchVodCandidate(candidateId: string)`：退出画中画、保留 `positionMs`/`wasPaused`/`playbackRate`、更新 `VodPlaybackLeaseRegistry.setActiveCandidate`、重开并恢复进度，成功显示沉浸胶囊提示「已切换至 <线路名>」。
   - 在暂停/退出/切集时，若当前为 `VodPlaybackLeaseRegistry` URI，将进度写入 `VodProgressStore`（**不修改现有 `persistNetworkProgress` / `networkResume` 被 `verify-p1-unified-continue.mjs` 约束的签名与核心逻辑**）。
   - 在 `PlayerAnchorMenus.ets` 参照 `'more-quality'` 新增 `'more-vod-route'` 子页：仅当在线 VOD 存在 `>= 2` 条可用线路时，在「更多」面板展示「切换线路」入口，列出全部线路并标示当前选中项。
   - 在 `PlayerErrorCard.ets` 新增可选 `canSwitchVodRoute?: boolean` 与 `onSwitchVodRoute?: () => void`，出错时提供「切换下一线路」按钮（与既有「用 MPV 重试」并存，不静默回退引擎）。
4. **详情页顶部紧凑分段切换（`AggregateDetailPage.ets`）**：
   - 当当前分类存在已启用的 Stremio 源（或后续 `web-selector` 源）时，在 `heroSection` 与资源区之间展示紧凑 `InteractiveSegmentBar`：**`在线` / `BT`**；无在线源启用时不展示分段栏，完全保留原 `BT` 界面。
   - **「在线」分段**：
     - 电影：展示已命中的 Stremio HTTP 流卡片（清晰度、来源、标题），点击即通过 `VodPlaybackLeaseRegistry` + `pushPlayer` 秒开播放；
     - 剧集 / 动漫：复用现有季切换与分集卡片，点击某集按需加载该集 Stremio HTTP 流（单条直接播，多条展示简洁线路列表或默认起播首条并带入全部备用线路供播中换线）。
   - **保留 `verify-bt-sources-v2.mjs` 对 `AggregateDetailPage.ets` 的全部断言**（不得删除 `queryStremioEpisode`、`stremioFailures`、`episodeStremioCache`、`onlySeeded`、`清空筛选`、`maxPanelWidth: 560` 等，且不得出现 `EPISODE_GROUP_ITEMS`/`MOVIE_GROUP_ITEMS`）。
5. **新增验证脚本 `scripts/verify-vod-stremio-and-ui.mjs`**：
   - 真实导入 `BtStremioModel.ts` 测试 `parseStremioHttpStreams`（HTTP/HLS 提取、白名单 `proxyHeaders`、拒绝 `Cookie`、提取字幕、忽略 `magnet:`）；
   - 真实导入 `UnifiedContinueModel.ts` 测试 6 参数合并 `'vod'` 项且不破坏 3/4/5 参数兼容；
   - 静态校验 `VodProgressStore.ets` 不存 `streamUrl`/`headers`、`PlayerAnchorMenus.ets` / `PlayerErrorCard.ets` / `AggregateDetailPage.ets` 分段切换与切线契约。

### 验收要求
1. 运行全量 `scripts/verify-*.mjs`（确认 0 失败）。
2. 运行 API 26 Debug HAP `assembleHap` 构建成功。
3. 检测 `hdc list targets`，有设备则自动 `hdc install -r`。
4. 汇报改动清单、验证与构建结果，等待主会话审查。
```

---

## Phase 3：纯 TS HTML/XPath 解析 + `web-selector`（Kazumi 兼容）模型 + 本地/粘贴 JSON 导入 + 合规示例源

### 目标
实现零外部依赖的 HTML/XPath 核心解析器，升级订阅源模型支持 `web-selector`（原生兼容 XPlayer `schemaVersion: 1` 清单与标准 Kazumi JSON 规则），在设置页补齐「订阅链接 / 本地 JSON 文件 / 粘贴 JSON」三种导入方式，并落盘合规示例清单 `docs/design/xplayer-vod-sources-sample.json`。

### 可直接投喂给 Gemini 的施工提示词（Phase 3）

```text
请基于已审查通过的 Phase 1–2，完成 `docs/design/2026-12-28-online-vod-sources-design.md` 中的 **Phase 3：纯 TS `HtmlXPathCore` + `WebSelectorModel` + 订阅模型扩展 + 本地/粘贴 JSON 导入 + 合规示例清单**。

### 必读现有代码
- `entry/src/main/ets/media/BtSubscriptionModel.ts`
- `entry/src/main/ets/media/BtSubscriptionService.ets`
- `entry/src/main/ets/components/settings/BtSubscriptionDialog.ets`
- `entry/src/main/ets/components/settings/BtCustomSiteDialog.ets`
- `entry/src/main/ets/components/settings/pages/BtSettingsPage.ets`
- `scripts/verify-bt-sources-v2.mjs`、`scripts/verify-bt-core.mjs`、`scripts/verify-p0-settings-fixes.mjs`（避免踩坏断言）

### 具体改动清单
1. **新增 `entry/src/main/ets/media/HtmlXPathCore.ts`（纯 TS，零依赖，可 Node 单测）**：
   - 实现容错 HTML 解析为轻量 DOM 节点树（支持标签大小写归一化、自闭合标签如 `img/br/hr/meta/link/input/source`、属性单双引号与无引号值、常见 HTML 实体 `&amp; &lt; &gt; &quot; &#39; &nbsp; &#x...; &#...;`、`script`/`style`/注释跳过）。
   - 实现 Kazumi 规则常用的 XPath 子集求值器：
     - `queryXPathNodes(root, xpath)` 与 `queryXPathString(root, xpath)`；
     - 支持 `//`、`/`、`./`、`..`、`*`、`|` 联合表达式；
     - 支持属性与谓词：`[@class='foo']`、`[@id="bar"]`、`[contains(@class, 'foo')]`、`[not(contains(@class, 'ad'))]`、`[1]`、`[last()]`、`[position()>1]`、`/@href`、`/@title`、`/@src`、`/text()`、`normalize-space()`。
   - 导出 `resolveRelativeHttpUrl(baseUrl, rawHref)` 正确处理绝对 URL、`//host/...`、`/path`、相对路径，并拒绝 `javascript:` / `data:`。
2. **新增 `entry/src/main/ets/media/WebSelectorModel.ts`（纯 TS，可 Node 单测）**：
   - 定义并导出 `WebSelectorRuleConfig`、`NormalizedKazumiRule`、`ParsedWebSearchWork`、`ParsedWebChapterRoad`。
   - 导出纯函数：
     - `normalizeWebSelectorRule(raw: Object): WebSelectorRuleConfig | undefined`：同时支持 XPlayer 嵌套 `webRule` 结构与标准 Kazumi 扁平字段（`baseURL`, `searchURL`, `searchList`, `searchName`, `searchResult`, `chapterRoads`, `chapterResult`, `userAgent`, `referer`, `usePost`, `useLegacyParser`, `version`），自动把 Kazumi 的 `@keyword` 兼容识别为搜索占位符；拒绝非法 URL 或缺失必填 XPath。
     - `buildWebSelectorSearchRequest(rule, keyword): { url: string; method: 'GET' | 'POST'; body?: string; headers: Record<string, string>; isHttpPlaintext: boolean } | undefined`（支持 `usePost: true` 表单提交与普通 GET 替换 `{keyword}` / `@keyword`）。
     - `parseWebSearchHtml(html, rule): Array<ParsedWebSearchWork>`（应用 `searchList` / `searchName` / `searchResult`，解析出去重后的 `{ title, detailUrl }`）。
     - `parseWebDetailHtml(html, detailUrl, rule): Array<ParsedWebChapterRoad>`（应用 `chapterRoads` / `chapterResult`，提取每条线路的分集列表与推断集号 `episodeNumber`）。
     - `scoreWorkTitleMatch(candidateTitle, expectedTitles, seasonHint?): number`：结合主标题、原名、别名及季号（第一季/第二季/Season 2/OVA/剧场版）打分，避免不同季混排。
3. **扩展 `BtSubscriptionModel.ts` 与 `BtSubscriptionService.ets`**：
   - `BtSourceRule` 新增可选 `readonly webRule?: WebSelectorRuleConfig;`。
   - `decodeBtSubscriptionState` 与 `parseXPlayerSourcesV1`：当 `factoryId === 'web-selector'` 且 `webRule` 校验通过时标记 `supported = true`（无有效 `webRule` 时维持 `supported = false` 兼容旧 Animeko 清单）。
   - 新增 `parseImportedSubscriptionPayload(rawText, subscriptionId, fallbackName?)`：自动识别并解析：
     1. XPlayer `schemaVersion: 1` 清单；
     2. 单条 Kazumi 规则 JSON 对象；
     3. Kazumi 规则 JSON 数组（或 `{ rules: [...] }`）；
     4. 既有 Animeko 清单。
   - **严格隔离查询路径**：
     - `BtSubscriptionService.activeRssRules()` **严禁返回 `'web-selector'`**（否则 `BtSourceService.collect()` 会错当 RSS 查！）；
     - 新增 `activeWebSelectorRules(category?)` 与 `hasEnabledOnlineVodSources(category?)`（检查是否存在启用的 `stremio` 或已支持的 `web-selector` 规则）；
     - 新增 `importSubscriptionFromText(rawText: string, displayName?: string, sourceTag?: string)`，支持本地 JSON 文件和粘贴 JSON 落盘到同一套 `bt-subscriptions.json` 串行原子写入流程中，刷新时仅对 `https://` 远程订阅走网络拉取，本地/粘贴导入的订阅标注为本地导入。
4. **升级设置 UI（`BtSubscriptionDialog.ets` + `BtCustomSiteDialog.ets` + `BtSettingsPage.ets`）**：
   - `BtSubscriptionDialog.ets`：新增态提供顶部 3 段切换「订阅链接 / 本地 JSON / 粘贴 JSON」：
     - 「本地 JSON」使用 `@kit.CoreFileKit` `picker.DocumentViewPicker` 选择 `.json` 文件并读取文本（≤ 1MB）；
     - 「粘贴 JSON」提供多行 `TextArea` + 可选名称输入；
     - 编辑态保留现有「删除订阅源」按钮（守住 `verify-p0-settings-fixes.mjs`），统计文案不再写死「RSS 源」，准确显示总可用源数。
   - `BtCustomSiteDialog.ets`：新增「网页规则」选项（允许粘贴单条 Kazumi 规则 JSON 自动校验并设置分类），保留既有 `'Stremio 插件'` 断言。
   - `BtSettingsPage.ets`：`readSources()` 展示 `supported === true` 的 `web-selector` 规则并显示 **`在线`** 角标；保留 `"'Stremio'"`、`restoreDefaultSubscription()` 与 `'恢复 XPlayer 官方订阅源'` 等既有断言；底部未支持提示仅统计 `factoryId === 'web-selector' && !supported` 的旧条目。
5. **新增合规示例清单 `docs/design/xplayer-vod-sources-sample.json`**：
   - **严禁修改 `docs/design/xplayer-sources-v2-sample.json`**（保护 `verify-bt-sources-v2.mjs`）。
   - 新建 `docs/design/xplayer-vod-sources-sample.json`，包含：
     - 注释说明（via `description` 字段）与标准 `schemaVersion: 1` 结构；
     - 合规公开测试/公有领域示例（如 Internet Archive 公开视频页规则模板、本地 Mock 测试服务规则模板），**严禁包含任何未经授权的第三方盗版站域名**。
6. **新增验证脚本 `scripts/verify-vod-web-rules.mjs`**：
   - 真实导入 `HtmlXPathCore.ts` 与 `WebSelectorModel.ts`：覆盖常见 Kazumi XPath 表达式、HTML 实体、`usePost`、`@keyword`、相对 URL 解析、多线路选集解析、季号打分区分；
   - 真实导入 `BtSubscriptionModel.ts`：验证 XPlayer v1（含 `web-selector`）、单条 Kazumi JSON、Kazumi JSON 数组导入、`docs/design/xplayer-vod-sources-sample.json` 合法性，以及 `activeRssRules` 不含 `web-selector`；
   - 静态校验 `BtSubscriptionDialog.ets` / `BtSettingsPage.ets` 支持本地/粘贴导入与「在线」角标。

### 验收要求
1. 运行全量 `scripts/verify-*.mjs`（确认 0 失败）。
2. 运行 API 26 Debug HAP `assembleHap` 构建成功。
3. 检测 `hdc list targets`，有设备则自动 `hdc install -r`。
4. 汇报改动清单、验证与构建结果，等待主会话审查。
```

---

## Phase 4：无头 ArkWeb 嗅探器 + `VodSourceService` + 详情页 `web-selector` 完整闭环 + 本地 Mock 联调服务

### 目标
实现 `WebSelectorClient`、`VodSourceService` 与无痕静音 `ArkWebVideoSniffer`，在 `AggregateDetailPage` 与 `PlayerPage` 完整打通「搜索网页规则 → 切换同源候选条目 / 选线路 / 选集 → 隐式 ArkWeb 嗅探视频流 → 原生 Header 秒播与播中换线」，并提供本地合规 Mock 服务用于真机端到端验收。

### 可直接投喂给 Gemini 的施工提示词（Phase 4）

```text
请基于已审查通过的 Phase 1–3，完成 `docs/design/2026-12-28-online-vod-sources-design.md` 中的 **Phase 4：无头 `ArkWebVideoSniffer` + `WebSelectorClient` + `VodSourceService` + 详情页 `web-selector` 嗅探播放 + 本地 Mock 服务**。

### 必读现有代码
- `entry/src/main/ets/media/VodModel.ts`、`VodPlaybackLease.ets`、`HtmlXPathCore.ts`、`WebSelectorModel.ts`
- `entry/src/main/ets/media/BtSubscriptionService.ets`
- `entry/src/main/ets/pages/AggregateDetailPage.ets`
- `entry/src/main/ets/pages/PlayerPage.ets`
- `entry/src/main/ets/components/home/HomePlayback.ets`

### 具体改动清单
1. **新增 `entry/src/main/ets/media/WebSelectorClient.ets`**：
   - 使用 `@ohos.net.http` 实现独立 HTTP 客户端（不复用 `BtHttp.ets`）：
     - 支持 GET / POST（`application/x-www-form-urlencoded`）；
     - 仅发送白名单头（`User-Agent`、`Referer`、`Origin`）；
     - 超时 8000ms，响应体积上限 2MB，`maxRedirects: 5`；
     - 对 `http://` 明文规则强制校验 `allowHttp === true`（未确认直接抛 `VOD_HTTP_CONFIRM_REQUIRED`）；
     - 诊断日志仅记录事件码与 HTTP 状态码，**严禁输出 URL、主机名或 Header**。
2. **新增 `entry/src/main/ets/media/VodSourceService.ets`**：
   - 并发查询当前分类已启用的 `web-selector` 规则（4 路并发 worker 池，单站失败记入 `failedSites`，5 分钟内存 TTL 缓存 + in-flight 去重）：
     - `searchWebWorks(keyword, category, cacheDir, expectedTitles?, seasonHint?)`：返回每个站点排序后的 `VodWorkCandidate[]`（保留多个候选条目供详情页切换，如第一季 / 第二季 / 剧场版）；
     - `loadWebWorkRoutes(rule, candidate, allowHttp?)`：拉取详情页并解析 `VodPlayRoute[]`（含多线路与每集 `pageUrl`）。
3. **新增 `entry/src/main/ets/components/vod/ArkWebVideoSniffer.ets`**：
   - 使用 `@ohos.web.webview` 构建按需挂载的隐式无头嗅探组件（`width(1).height(1).opacity(0).hitTestBehavior(HitTestMode.None)`），**仅当 `request !== undefined` 时渲染 `Web`，完成/取消/超时后立刻销毁释放渲染进程**。
   - 必须包含的安全与稳定性机制：
     - `Web({ src: 'about:blank', controller: this.controller, incognitoMode: true })`；
     - `onControllerAttached` 设置 `this.controller.setAudioMuted(true)`，并在配置自定义 UA 时调用 `setCustomUserAgent`；
     - `.javaScriptAccess(true)`、`.domStorageAccess(true)`、`.mediaPlayGestureAccess(true)`；
     - `.onLoadIntercept`：拦截并拒绝非 `http://` / `https://` scheme 的页面跳转；
     - `.onInterceptRequest`：检查 `event.request.getRequestUrl()`，调用 `classifySniffedMediaUrl` + `sanitizeVodStreamUrl` 判定是否为有效视频流；命中后提取 `event.request.getRequestHeader()` 经 `sanitizeVodHeaders` 清洗，立即 `controller.stop()` 并回调 `onResolved(streamUrl, headers, format)`；返回 `null` 不阻塞正常加载；
     - `.onPageEnd` 后若 1.5s 内未命中，执行一次轻量 `runJavaScript` 读取主文档 `video / source` 元素的 `currentSrc || src`（非 `blob:`）兜底；
     - 15s 硬超时自动 `controller.stop()` 并回调 `onError('VOD_SNIFF_TIMEOUT')`；支持用户主动取消。
4. **接入 `AggregateDetailPage.ets` 与 `PlayerPage.ets`**：
   - `AggregateDetailPage.ets`「在线」分段整合 `Stremio HTTP` 与 `web-selector` 两种线路：
     - 顶部横向胶囊展示全部可用「站点 · 线路」；
     - 若当前选中 `web-selector` 站点命中多个候选条目，提供紧凑「切换条目」按钮弹出列表（彻底避免多季/国语错配）；
     - 点击某集 `web-selector` 项时：弹出轻提示/取消态「正在解析播放地址…」，由页内 `ArkWebVideoSniffer` 嗅探；成功后为整条线路创建 `VodPlaybackLease`（当前集带已嗅探直链，其余集带按需嗅探参数）并推入 `PlayerPage`；
     - 若规则为 `http://` 明文，首次触发时弹系统确认对话框，用户确认后方才请求。
   - `PlayerPage.ets`：挂载同一轻量按需 `ArkWebVideoSniffer` 实例，支持：
     - 自动连播下一集或播中切换至另一条未嗅探的 `web-selector` 线路时，自动无头嗅探新地址并无缝续播/保进度；
     - 嗅探超时或失败时展示清晰错误与「切换下一线路」按钮。
5. **新增本地合规联调测试服务 `scripts/mock-vod-server.mjs`**：
   - 仅使用公开合规测试流（如本地合成最小合法 HLS `.m3u8`/`.ts` 或 Apple `bipbop` / Blender Open Movies 等公开合规样本）模拟：
     - 标准 Stremio HTTP Addon 响应（含 `url` + `behaviorHints.proxyHeaders.request` + `subtitles`）；
     - 标准 Kazumi 风格网页搜索页 → 详情多线路选集页 → 播放页（自动请求防盗链 `.m3u8` / `.mp4`，校验 `Referer` 缺头返回 403、含头返回 200）；
     - 可控模拟 302 重定向、多候选季条目、单站 500 超时，供真机端到端验收。
6. **新增验证脚本 `scripts/verify-vod-sniffer.mjs`**：
   - 校验 `ArkWebVideoSniffer.ets` 必含 `incognitoMode: true`、`setAudioMuted(true)`、`onLoadIntercept`、`onInterceptRequest`、`sanitizeVodHeaders`、`sanitizeVodStreamUrl`、超时清理与取消逻辑；
   - 校验 `WebSelectorClient.ets` 的 HTTP 明文守卫与日志零 URL 泄露；
   - 启动 `scripts/mock-vod-server.mjs` 做一次快速自检验证 HTML 搜索页/详情页能被 `WebSelectorModel.ts` 正确解析出候选条目与多线路选集。

### 验收要求
1. 运行全量 `scripts/verify-*.mjs`（确认 0 失败）。
2. 运行 API 26 Debug HAP `assembleHap` 构建成功。
3. 检测 `hdc list targets`，有设备则自动 `hdc install -r`。
4. 汇报改动清单、验证与构建结果，等待主会话审查。
```

---

## Phase 5：聚合页兜底搜索、体验打磨与全量回归

### 目标
补齐无 TMDB Key / 直搜场景的在线源发现入口，打磨播中切线与取消/错误/后台切换体验，并完成最终全量回归与文档同步。

### 可直接投喂给 Gemini 的施工提示词（Phase 5）

```text
请基于已审查通过的 Phase 1–4，完成 **Phase 5：聚合页直搜兜底、交互打磨与全量回归**。

### 必读现有代码
- `entry/src/main/ets/components/bt/BtBrowseContent.ets`
- `entry/src/main/ets/pages/AggregateDetailPage.ets`
- `entry/src/main/ets/pages/PlayerPage.ets`
- `entry/src/main/ets/components/settings/pages/BtSettingsPage.ets`

### 具体改动清单
1. **`BtBrowseContent.ets` 无 TMDB Key / 搜索兜底**：
   - 在无 TMDB Key 的 `tv` / `movie` 以及 `other` 分类，或用户明确搜索时，若启用了 `web-selector` 源，支持并行检索在线候选条目并在结果中清晰区分为在线源卡片，点击后直接进入选集弹窗或播放，不强依赖 TMDB。
   - **保留 `verify-aggregate-matching.mjs` 对 `BtBrowseContent.ets` 的全部断言**（`isPagedDiscoveryBoard`、`trending`、`onTheAir`、`nowPlaying`）。
2. **播中与退出生命周期打磨（`PlayerPage.ets` & `AggregateDetailPage.ets`）**：
   - 页面退出或切后台时确保中止进行中的 `ArkWebVideoSniffer` 任务并释放隐式 Web 实例；
   - `HomePage` 点击 `vod` 继续观看项时，对 `web-selector` 项支持自动按 `workKey`/`sourceId` 重拉详情页并嗅探对应集号起播，失败给出明确提示；
   - 核查全部新增 UI 文案简洁、无多余副标题、卡片无 `.border(`、图标全 `*_fill`、无敏感 URL 进入任何诊断日志。
3. **补充边界断言到 `scripts/verify-vod-*.mjs`**，并跑通全量验证、API 26 构建与 `hdc` 自动安装。

### 验收要求
1. 全量 `scripts/verify-*.mjs` 0 失败（含 `verify-hash-audit.mjs`）。
2. API 26 Debug HAP 构建成功并推送到连接设备（如有）。
3. 汇报全量验收摘要与建议的真机验收检查表，等待主会话最终审查。
```

---

## 主会话审查清单（每个 Phase 施工完成后由主会话核查）

1. `git status -sb` 与 `git diff --stat`：确认只改了该 Phase 允许的文件，无无关改动或夹带盗版源。
2. 静态红线复核：`module.json5`、`entry/oh-package.json5`、`main_pages.json`、`hasOnlyKeys`、`releaseNetworkLease` 次数、无 `Cookie`、无 URL 进日志。
3. 安全复核：`ArkWeb` 无痕静音、`onLoadIntercept` 协议白名单、私网/环回拦截、HTTP 明文确认。
4. 实测全量 `scripts/verify-*.mjs` 通过、API 26 HAP 构建成功、`hdc` 推送状态确认。
