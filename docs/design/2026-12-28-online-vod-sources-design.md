# 在线 VOD 订阅源（Stremio HTTP 流 + 声明式网页规则 / ArkWeb 嗅探）设计

日期：2026-12-28（修订版 · 组合 2）
状态：已定方案（待按实施计划分阶段施工）

## 1. 背景、决策与产品边界

### 1.1 用户确认的方案决策
1. **技术组合（组合 2 · 零自建后端）**：
   - **底层**：构建一套通用的纯客户端 **VOD 播放底座**（`VodPlaybackLeaseRegistry`、双引擎原生 HTTP Header 透传、独立 `VodProgressStore`、`UnifiedContinueModel` 扩展、播中换线保进度）。
   - **欧美剧 / 电影主力**：扩展现有 `stremio` 协议，放开对 `stream.url`（HTTP / HLS / MP4 直链）+ `behaviorHints.proxyHeaders.request` + `subtitles` 的消费，直接复用 IMDb 精准匹配与 5 分钟缓存。
   - **日漫番剧主力**：落地声明式网页规则（`web-selector`，原生兼容 Kazumi JSON 规则格式）+ 隐式无头 `ArkWeb` 视频流嗅探。一期不做 MacCMS，也不做易误杀正片的 M3U8 贴片去广告。
2. **聚合详情页交互**：在 `AggregateDetailPage.ets` 顶部采用紧凑**分段切换（`在线` / `BT`）**，减少纵向滚动；无任何在线源启用时默认仅展示 `BT`，不留空占位。
3. **订阅源导入能力**：在现有远程 HTTPS 订阅链接基础上，补齐**本地 `.json` 文件导入**与**文本粘贴 JSON 导入**，并同步提供兼容 XPlayer `schemaVersion: 1` 清单与标准 Kazumi 规则 JSON（单条 / 数组 / 清单）的解析与示例模板。

### 1.2 产品与合规边界
- **零新增权限、零新增第三方依赖**：严格守住 `entry/src/main/module.json5` 现有权限集（复用 `ohos.permission.INTERNET`）与 `entry/oh-package.json5` 现有依赖列表（不破坏 `verify-t6-playback.mjs` 精确断言）；HTML/XPath 解析以纯 TypeScript 实现，网页嗅探使用系统内置 `@ohos.web.webview`（ArkWeb）。
- **纯协议与规则适配**：官方代码与仓库示例清单**不内置、不硬编码未经授权的第三方盗版影视/动漫站点**；仅提供标准协议适配（Stremio HTTP + 兼容 Kazumi 结构的 `web-selector` 规则导入）及合规公开测试/公有领域示例模板（`docs/design/xplayer-vod-sources-sample.json`），由用户自行导入个人订阅源或规则包。
- **隐私与安全**：
  - 仅允许白名单 HTTP 请求头（`Referer`、`User-Agent`、`Origin`），**不支持、不持久化 `Cookie` / `Authorization`**；
  - 所有站点 URL、嗅探到的流 URL、自定义 Header 不进入诊断日志、HiLog、崩溃信息或本地 `PlaybackHistory`；
  - HTTP 明文规则或明文播放流必须经用户确认（或默认仅放行 HTTPS，明文显式二次确认）；
  - ArkWeb 强制开启 `incognitoMode: true` 无痕模式与静音，拦截非 `http(s)://` 跳转（如 `intent://`、`tel:`），嗅探结果拦截指向 `127.0.0.1` / `localhost` / RFC1918 私网地址的流（除非本地开发测试显式关闭或允许）。
- **引擎策略**：延续既有规则——用户显式选择 AVPlayer / MPV，AVPlayer 失败仅提供「用 MPV 重试」与「切换线路」，不静默回退。
- **页面路由守恒**：不新增 `main_pages.json` 页面（守住 `verify-t6-playback.mjs` 断言），全部 UI 集成在现有 `AggregateDetailPage`、`PlayerPage`、`HomePage`、`BtSettingsPage` 与弹窗组件内。

---

## 2. 总体分层架构

```mermaid
flowchart TD
  subgraph Sources["源适配器层（纯客户端，互不干扰 BT）"]
    S1["Stremio HTTP 扩展\n(BtStremioModel.parseStremioHttpStreams)"]
    S2["声明式网页规则\n(WebSelectorModel + HtmlXPathCore)"]
    S3["ArkWeb 无头嗅探器\n(ArkWebVideoSniffer, incognito)"]
    S2 --> S3
  end

  subgraph Unified["统一 VOD 数据与会话层"]
    M["VodModel.ts\n(VodStreamItem / VodRoute / VodWorkCandidate)"]
    L["VodPlaybackLease.ets\n(vod-lease://vod-lease-N/idx)"]
    P["VodProgressStore.ets\n(独立偏好存储 + UnifiedContinueModel)"]
  end

  subgraph Player["播放层（零回环代理，双引擎原生 Header）"]
    R["LocalMediaSourceResolver.ets"]
    AV["AvPlayerEngine.ets\n(media.createMediaSourceWithUrl + setMediaSource)"]
    MPV["MpvPlayerEngine.ets\n(new Media(uri, { httpHeaders, start }))"]
    UI["PlayerPage.ets + PlayerAnchorMenus + PlayerErrorCard\n(播中切换线路保进度 / 报错切线)"]
  end

  S1 --> M
  S3 --> M
  M --> L
  L --> R
  R --> AV
  R --> MPV
  L --> UI
  UI --> P
```

### 为什么一期不需要本机回环代理？
经核验本地 HarmonyOS API 26 SDK 与 `@mpv-ohos/mpv-arkts` 声明：
1. **AVPlayer**：`@ohos.multimedia.media` 原生提供 `media.createMediaSourceWithUrl(url: string, headers?: Record<string, string>)` 与 `avPlayer.setMediaSource(src: MediaSource)`；
2. **MPV**：`entry/oh_modules/@mpv-ohos/mpv-arkts/src/main/ets/models/Media.d.ets` 原生提供 `MediaOptions.httpHeaders?: Map<string, string>`。

双引擎均原生支持自定义 `Referer` / `User-Agent` / `Origin`，因此直接透传标准流 URL 与白名单头即可完整支持 HLS（含跨 CDN 域分片与 302 重定向）与 MP4（含原生 Range 拖动），彻底规避了 `LoopbackHlsProxy` 的跨域拒绝、302 基准错位、5MB 缓冲上限、丢失 `Content-Range` 与 SSRF 风险。

---

## 3. 核心数据结构与协议扩展

### 3.1 统一 VOD 模型（`entry/src/main/ets/media/VodModel.ts`，纯 TS，可 Node 单测）

```ts
export type VodSourceKind = 'stremio-http' | 'web-selector';

export interface VodSubtitleTrack {
  readonly url: string;
  readonly label: string;
  readonly language?: string;
}

export interface VodStreamCandidate {
  readonly id: string;
  readonly sourceId: string;
  readonly sourceName: string;
  readonly sourceKind: VodSourceKind;
  readonly routeLabel: string;          // 如 "Stremio · 1080p" 或 "线路 1"
  readonly title: string;               // 当前集/片显示标题
  readonly streamUrl?: string;          // Stremio HTTP 直接有值；web-selector 嗅探前为空
  readonly pageUrl?: string;            // web-selector 播放页 URL（点击播放时按需嗅探）
  readonly headers?: Record<string, string>; // 白名单：Referer / User-Agent / Origin
  readonly subtitles?: ReadonlyArray<VodSubtitleTrack>;
  readonly resolution?: string;
  readonly episodeNumber?: number;
  readonly seasonNumber?: number;
  readonly format?: 'hls' | 'mp4' | 'other';
  readonly useLegacyParser?: boolean;
}

export interface VodEpisodeEntry {
  readonly index: number;
  readonly episodeNumber?: number;
  readonly label: string;               // 如 "第01集" / "OVA"
  readonly pageUrl?: string;            // web-selector 播放页地址
  readonly streams: ReadonlyArray<VodStreamCandidate>;
}

export interface VodWorkCandidate {
  readonly sourceId: string;
  readonly sourceName: string;
  readonly detailUrl: string;
  readonly title: string;
  readonly matchScore: number;
}

export interface VodPlayRoute {
  readonly id: string;
  readonly sourceId: string;
  readonly sourceName: string;
  readonly sourceKind: VodSourceKind;
  readonly routeName: string;
  readonly workTitle: string;
  readonly workDetailUrl?: string;
  readonly episodes: ReadonlyArray<VodEpisodeEntry>;
}
```

### 3.2 `BtSubscriptionModel.ts` 向下兼容扩展
保持 `schemaVersion: 1` 与 `docs/design/xplayer-sources-v2-sample.json`（17 条既有 BT 源）100% 不变：
- 新增声明式网页规则配置 `WebSelectorRuleConfig`（完整覆盖 Kazumi 规则字段，可双向无损映射）：
  ```ts
  export interface WebSelectorRuleConfig {
    readonly baseURL: string;
    readonly searchURL: string;        // 支持 {keyword} 或 Kazumi 的 @keyword
    readonly searchList: string;       // XPath
    readonly searchName: string;       // 相对 XPath
    readonly searchResult: string;     // 相对 XPath（提取详情页 href）
    readonly chapterRoads: string;     // XPath（线路容器列表）
    readonly chapterResult: string;    // 相对 XPath（提取每集 <a> 文本与 href）
    readonly userAgent?: string;
    readonly referer?: string;
    readonly usePost?: boolean;
    readonly useLegacyParser?: boolean;
    readonly version?: string;
  }
  ```
- `BtSourceRule` 新增可选字段 `readonly webRule?: WebSelectorRuleConfig;`：
  - 当 `factoryId === 'web-selector'` 且 `webRule` 通过合法性校验（有效 HTTPS 或显式标记的 HTTP URL、必填 XPath 非空）时，`supported = true`！
  - `decodeBtSubscriptionState` 放行合法的 `web-selector` 规则；**严禁将 `web-selector` 混入 `BtSubscriptionService.activeRssRules()`**（避免掉入 `BtSourceService.collect()` 的 RSS 分支），单独提供 `activeWebSelectorRules(category?)` 与 `activeOnlineVodRuleCount(category?)`。
- **兼容多种导入格式（`parseImportedSubscriptionPayload(rawText, subscriptionId, fallbackName)`）**：
  1. XPlayer `schemaVersion: 1` 清单（`{ schemaVersion: 1, sources: [...] }`，支持 `type: 'web-selector'` 带 `webRule` 或扁平 Kazumi 字段）；
  2. Kazumi 单条规则 JSON 对象（检测 `baseURL` + `searchURL` + `searchList` + `chapterRoads`）；
  3. Kazumi 规则数组 `[ { ... }, { ... } ]` 或 `{ rules: [...] }` / `{ sources: [...] }`；
  4. Animeko 既有格式保持不变。

### 3.3 订阅源导入与管理 UI
- **`BtSubscriptionDialog.ets`**：
  - 顶部新增 3 项分段切换：**「订阅链接」 / 「本地 JSON」 / 「粘贴 JSON」**。
  - 「本地 JSON」调用 `@kit.CoreFileKit` 的 `picker.DocumentViewPicker` 选择 `.json` 文件读取（≤ 1MB，复用 `MAX_BT_SUBSCRIPTION_BYTES`，不新增权限）。
  - 「粘贴 JSON」支持直接粘贴 XPlayer 清单或单条/多条 Kazumi 规则 JSON，并允许自定义名称。
  - 底部保留「删除订阅源」按钮（守住 `verify-p0-settings-fixes.mjs` 契约）；统计文案从写死的 `X 个可用 RSS 源` 改为准确区分在线/BT 源数。
- **`BtCustomSiteDialog.ets`**：
  - 新增 **「网页规则」** 协议选项（或支持在新建自定义源时粘贴单条 Kazumi 规则一键填表 + 手动调整分类）。
- **`BtSettingsPage.ets`**：
  - 设置页入口更名为 **「资源与下载」**，数据源管理拆分为 **「在线源 / BT 源」双 Tab**（默认展示「在线源」）；
  - `readSources()` 放行 `supported === true` 的 `web-selector` 规则，角标显示 **`在线`**（与 `Stremio`、`JSON` 并列），保留 `Stremio` 与 `恢复 XPlayer 官方订阅源` 契约；
  - 支持单条与批量探活（「测试当前页」默认仅测已启用源，停止/切 Tab/离页时立即取消在途请求）及「停用失败源」。
- **示例订阅源清单（`docs/design/xplayer-vod-sources-sample.json`）**：
  - 不修改 `xplayer-sources-v2-sample.json`（保护 `verify-bt-sources-v2.mjs`）；
  - 新增 `xplayer-vod-sources-sample.json` 作为合规示例清单，仅提供指向本地 `127.0.0.1` 的 `web-selector` 联调模板（`sample-public-domain-template` 与 `sample-local-mock-vod`，均默认停用 `enabledByDefault: false`，配合本地 `mock-vod-server.mjs` 进行端到端验证与规则参考，不包含任何未经授权的第三方站点域名）。

---

## 4. 双适配器详细设计

### 4.1 适配器 A：Stremio HTTP 流扩展（欧美剧 / 电影）
- **保持 `parseStremioStreams` 不变**（保护 `verify-bt-sources-v2.mjs` L836-900 全部 BT 断言）。
- 在 `BtStremioModel.ts` 新增纯函数 `parseStremioHttpStreams(rawText, sourceId, sourceName, meta?)`：
  - 遍历 `parsed.streams`，提取 `typeof entry.url === 'string'` 且为合法 `https://`（或经允许的 `http://`）且非 `magnet:` 的流；
  - 读取 `entry.behaviorHints?.proxyHeaders?.request`，仅提取白名单头（`Referer` / `User-Agent` / `Origin`），过滤 CRLF 与空值；
  - 读取 `entry.subtitles`（若存在且为合法 `https://` URL）映射为 `VodSubtitleTrack[]`；
  - 提取清晰度、编码/HDR 标签与来源名，输出 `Array<VodStreamCandidate>`。
- 在 `BtStremioClient.ets` 新增 `queryMovieHttpStreams` / `queryEpisodeHttpStreams`（或单次拉取复用原始 JSON 同时给 BT 与 HTTP 两套解析器，**避免对同一个 Stremio Addon 发两次重复 HTTP 请求**！）。
  - **关键优化**：在 `BtSourceService` 中把 Stremio 原始响应按 `(ruleId, mediaType, imdbId, season, episode)` 共享 5 分钟 TTL 缓存，一次网络请求同时产出 BT 磁力项 + 在线 HTTP 流！

### 4.2 适配器 B：声明式网页规则 + 无头 ArkWeb 嗅探（日漫番剧）
1. **纯 TS HTML/XPath 解析器（`entry/src/main/ets/media/HtmlXPathCore.ts`）**：
   - 零外部依赖，实现容错 HTML 词法与轻量 DOM 树（处理自闭合标签、HTML 实体解码、`script/style` 跳过、属性引号）；
   - 实现 Kazumi 规则所需的 XPath 核心子集：
     - 轴与路径：`//tag`、`/tag`、`./tag`、`..`、`*`、多路联合 `expr1 | expr2`；
     - 谓词：`[@attr='val']`、`[@attr="val"]`、`[contains(@attr, 'val')]`、`[not(...)]`、`[N]`（1-based 索引）、`[last()]`、`[position()>N]`；
     - 取值：`/@href`、`/@title`、`/@src`、`/text()`、`string()` 及相对 URL 解析（基于 `baseURL` 或当前页 URL）。
   - 配套完整 Node 单测，覆盖真实 Kazumi 常见 XPath 写法。
2. **网络抓取层（`entry/src/main/ets/media/WebSelectorClient.ets` + `VodSourceService.ets`）**：
   - **独立于 `BtHttp.ets`**（不复用 `BtHttp` 的 `maxRedirects: 0` 与强 HTTPS 限制）：支持 GET / POST（`usePost: true`）、白名单 `User-Agent` / `Referer`、跟随最多 5 次重定向、8s 超时、响应体积上限 2MB、UTF-8/GBK 容错解码；
   - **HTTP 明文保护**：仅当规则为 `http://` 时需用户显式确认；默认只静默请求 `https://`；
   - **两步拉取 + 并发隔离**：
     1. 并发搜索已启用且匹配当前分类的 `web-selector` 规则（默认 4 路 worker 池，单站失败记入 `failedSites` 不阻塞其他源），解析出 `VodWorkCandidate[]` 并按与当前作品主标题/原名/别名/季号的相似度排序；
     2. 自动拉取每个站点 Top-1 候选作品的详情页，解析 `chapterRoads` + `chapterResult` 生成 `VodPlayRoute[]`；同时保留同源其他候选条目（如第 1 季 / 第 2 季 / 剧场版 / 国语版），**允许用户在详情页一键切换同源候选条目**，彻底解决多季错配！
3. **无头 ArkWeb 视频流嗅探器（`entry/src/main/ets/components/vod/ArkWebVideoSniffer.ets`）**：
   - 仅在用户点击某一集需要嗅探（或播中切线需要嗅探目标线路）时挂载隐式 `Web`（`width(1).height(1).opacity(0).hitTestBehavior(HitTestMode.None)`），嗅探完成 / 取消 / 超时后立刻卸载释放渲染进程；
   - 安全与隐私配置：
     - `Web({ src: 'about:blank', controller, incognitoMode: true })`；
     - `controller.setAudioMuted(true)`、`javaScriptAccess(true)`、`domStorageAccess(true)`、`mediaPlayGestureAccess(false)`（允许无手势自动触发媒体请求以便嗅探）；
     - `onLoadIntercept`：拒绝非 `http(s)://` scheme 的页面跳转；
     - `onInterceptRequest`：检查每个请求 URL 与 `getRequestHeader()`，匹配视频流规则（见下），一旦命中立即调用 `controller.stop()` 并返回 `{ streamUrl, headers }`；
     - 兜底定时 DOM 检查：页面 `onPageEnd` 后若 1.5s 仍未捕获流，通过 `runJavaScript` 读取主文档 `video / source` 的 `currentSrc` / `src`（排除 `blob:`），超时上限 15s 自动中止并提示切换其他线路。
   - **视频流命中判定纯函数（`classifySniffedMediaUrl` in `VodModel.ts`，可 Node 单测）**：
     - 排除图片/字体/样式/脚本/广告埋点域名关键词/HLS 单个分片（`.ts`、`.m4s`、`.key`）及静态网页（`.html`）；
     - 命中 `.m3u8`、`.mp4`、`.mkv`、`.flv`、`.webm` 或常见流媒体 path 特征（如 `/hls/`、`/manifest`、`mime=video`）；
     - 拦截私网与环回地址（`127.0.0.1`、`localhost`、`::1`、`10.0.0.0/8`、`172.16.0.0/12`、`192.168.0.0/16`）防止恶意网页诱导内网探测（测试开关仅限单测参数，不暴露 UI）；
     - 仅提取白名单头（`Referer`、`User-Agent`、`Origin`）传给播放器。

---

## 5. 通用 VOD 播放底座与播放器联动

### 5.1 `VodPlaybackLease.ets`（对齐 `MediaServerPlaybackLease.ets`）
- URI 模式：`vod-lease://vod-lease-<n>/<episodeIndex>`（正则 `/^vod-lease:\/\/(vod-lease-\d+)(?:\/(\d+))?$/`）。
- 这样 **`PlayerRouteParams` 与 `MediaItem` 的键名零改动**，100% 兼容 `PlayerPage.readRoute()` 与 `verify-t6-playback.mjs` 的 `hasOnlyKeys` 严格断言！
- Registry 持有：
  - 当前剧集列表（`playlist`）、每集对应直链或按需解析回调（支持连播下一集时自动触发下一集嗅探或拉取 Stremio 下一集 HTTP 流）；
  - 当前活跃线路列表（`alternatives: Array<VodStreamCandidate>`）及当前选中索引，供播放页「切换线路」与错误卡一键切线；
  - 关联的 `VodProgressMeta`（`workKey`、`sourceId`、`routeName`、`season`、`episode`、`title`），供退出/暂停时写入 `VodProgressStore`。
- 接入点：
  - [LocalMediaSourceResolver.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/player/LocalMediaSourceResolver.ets)：在 `resolve()` / `release()` 中加入 `VodPlaybackLeaseRegistry` 分支（保留既有 `WebDav`、`MediaServer`、`btPlayerPlayback` 与 `openPickedMediaSource` 原文断言）；
  - [PlayerPage.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/pages/PlayerPage.ets)：
    - `readRoute()` 中补充 `VodPlaybackLeaseRegistry.leaseIdOf` 一致性校验（不改 `hasOnlyKeys`）；
    - `isAnyNetworkLeaseUri()` 加入 `VodPlaybackLeaseRegistry.isLeaseUri(uri)`；
    - 现有唯一 `releaseNetworkLease()` 方法内部增加 `VodPlaybackLeaseRegistry.release(...)`（守住 `verify-network-home-player.mjs` 恰好出现 1 次的断言）。

### 5.2 双引擎原生 HTTP Header 透传
- `OpenedMediaSourceContract.ets` 新增可选 `readonly httpHeaders?: Record<string, string>;`（仅传递白名单头）。
- **`AvPlayerEngine.ets`**：
  - 当 `source.fd === undefined && source.httpHeaders !== undefined && Object.keys(source.httpHeaders).length > 0` 时，使用 `media.createMediaSourceWithUrl(source.media.uri, source.httpHeaders)` 并调用 `await player.setMediaSource(mediaSource)`；
  - 其余场景保持 `player.url = source.media.uri` 原逻辑不变。
- **`MpvPlayerEngine.ets`**：
  - 当 `source.httpHeaders` 非空时构造 `Map<string, string>` 传入 `new Media(uri, { start: startSec, httpHeaders })`；
  - **必须保留无 start 且无 httpHeaders 时的字面量分支 `this.player.open(new Media(uri), false)`**（守住 `verify-t6-playback.mjs` L73 断言）。

### 5.3 播中切换线路（保进度）与错误卡兜底
- 复用 `PlayerPage.switchMediaServerQuality`（L1092-1143）模式新增 `switchVodRoute(candidateId)`：
  - 关闭画中画 → 记录 `positionMs` / `wasPaused` / `playbackRate` → 若目标线路尚未嗅探则触发按需嗅探 → 更新 `VodPlaybackLeaseRegistry` 活跃流 → 重调 `controller.open(this.routeMedia, this.routeEngineId, resumePos)` → 胶囊提示「已切换至 <线路名>」。
- **`PlayerAnchorMenus.ets`**：仅在当前为 `VodPlaybackLeaseRegistry` 播放且存在多条可用线路时，在「更多」菜单显示 **「切换线路」** 入口与同面板二级列表（与现有 `'more-quality'` 风格完全一致）。
- **`PlayerErrorCard.ets`**：在线 VOD 播放出错时，除既有「用 MPV 重试」外，若有备用线路则展示 **「切换下一线路」** 按钮。

### 5.4 独立进度存储与首页「继续观看」
- 新增 `entry/src/main/ets/data/VodProgressStore.ets`（仿照 `BtProgressStore.ets`，独立 preferences store `'xplayer-vod-progress'`，上限 200 条，串行写队列；只存作品/分集标识与稳定元数据，**绝不持久化临时嗅探直链或代理 URL**）。
- 扩展 [UnifiedContinueModel.ts](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/data/UnifiedContinueModel.ts)：
  - `ContinueSourceKind` 扩展为 `'local' | ServerProtocol | 'bt' | 'vod'`；
  - `mergeContinueWatching` 新增第 6 个可选参数 `vod?: ReadonlyArray<VodProgressEntry>`（100% 兼容现有 3/4/5 参数调用与 `verify-media-server-model.mjs`）；
  - `HomePlayback.ts` 的 `openRemoteContinue` 对 `'vod'` 项跳入对应详情页或重新解析直链起播。

---

## 6. 详情页 UI 交互（`AggregateDetailPage.ets`）

1. **顶部紧凑分段切换（`在线` / `BT`）**：
   - 复用现有 `InteractiveSegmentBar` 组件（与多季切换风格统一，无描边、鸿蒙原生沉浸感）；
   - 仅当当前分类有已启用的在线源（含 Stremio 源或 `web-selector` 源）时显示分段条；否则不显示分段，保持现有纯 `BT` 界面；
   - 已有的本地/媒体服务器「已有资源」横条与「观看状态 / 想看」保留在分段上方或一致位置。
2. **「在线」分段内容**：
   - **动漫 / 剧集**：
     - 选集交互改为**先选集、后选资源站**（`buildOnlineEpisodeCards`）：主视图展示统一分集卡片，点击某集后弹出 `OnlineEpisodeSourcesSheet` 选择资源站；
     - 同源多线路自动合并为同一资源站候选列表，起播/嗅探时执行**同源多线路端到端自动重试**（单条失败自动切下一条）；
     - 已移除选集弹窗内的「切换条目」按钮，改由详情页 **「换关键词」** 入口处理检索词调整与重搜；
     - 点击某资源站后：若为 Stremio HTTP 直链直接创建 `VodPlaybackLease` 秒开播放；若为 `web-selector` 集数则轻浮层展示「正在解析播放地址…」（支持取消），隐式 `ArkWebVideoSniffer` 嗅探成功后立刻推入 `PlayerPage` 播放。
   - **电影**：
     - 直接展示 Stremio HTTP 清晰度流卡片与各 `web-selector` 线路胶囊，点击即播/嗅探即播。
3. **不强依赖 TMDB 的直搜兜底（`BtBrowseContent.ets`）**：
   - 当无 TMDB Key 或在搜索场景下，支持在已有分类下检索已启用的 `web-selector` 源并展示在线候选结果（含动漫/剧集/电影），点击直接打开选集弹窗或播放。

---

## 7. 分阶段交付与验证策略

实施计划与可直接投喂给 Gemini 的逐阶段施工提示词见配套文档：[2026-12-28-online-vod-sources-plan.md](file:///f:/Program/Xplayer_ohos/docs/design/2026-12-28-online-vod-sources-plan.md)。

| 阶段 | 核心交付 | 独立验收闭环 |
|---|---|---|
| **Phase 1** | 通用 VOD 模型 + 双引擎原生 Header 透传 + `VodPlaybackLease` + `LocalMediaSourceResolver` + `PlayerPage` 接入 | 源码契约单测 + API 26 构建 + 真机播放校验 |
| **Phase 2** | Stremio HTTP 流扩展 + `VodProgressStore` + `UnifiedContinueModel` 扩展 + `AggregateDetailPage` 分段切换与播中换线 | Stremio HTTP 单测 + 详情页与播放页真机闭环 |
| **Phase 3** | 纯 TS `HtmlXPathCore` + `WebSelectorModel` + 订阅源模型扩展 + 本地/粘贴 JSON 导入 + 合规示例清单 | Kazumi 规则/XPath/导入全套 Node 单测 + 设置页构建验证 |
| **Phase 4** | `WebSelectorClient` + `VodSourceService` + 无头 `ArkWebVideoSniffer` + 详情页 `web-selector` 选集/候选条目切换与嗅探播放 | 本地 `mock-vod-server.mjs` 端到端真机验收（含防盗链、302、多线路、换线保进度） |
| **Phase 5** | 收口打磨：`BtBrowseContent` 离线/无 TMDB 兜底、错误态与取消态边界、全量 `verify-*.mjs` 与真机全回归 | 100% 契约通过 + 签名 HAP + 真机验收记录 |
