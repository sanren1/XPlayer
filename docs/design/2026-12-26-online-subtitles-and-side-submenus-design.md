# 播放页旁侧二级菜单、在线搜索字幕与全态缓存速率设计

日期：2026-12-26  
状态：已批准执行（2026-12-26）  
适用范围：XPlayer HarmonyOS（平板 + 手机双端）

---

## 1. 目标与边界

1. **缓存速率在播放与暂停态均显示**：在线 BT 播放时，顶部信息栏第二行右侧在 `playing` 和 `paused` 状态均展示当前缓存速率与节点数（或「已全部缓存」）；`buffering` 态仍保留居中缓冲圈下方速率提示。
2. **播放页统一「一级菜单 + 旁侧二级弹窗」布局**：
   - 宽屏（`!inSheet && viewportWidthVp >= 680`）下，打开任意二级子页（字幕菜单与更多菜单）时，**原一级菜单保留在右侧并高亮当前选中入口，二级弹窗作为独立深色毛玻璃浮层在左侧紧邻弹出**（同一 `bindPopup` 透明宿主内并排渲染两张独立毛玻璃卡片，彻底避免多窗口抢焦点/自动关闭冲突）。
   - 窄屏（手机/窄分屏）自动退回单面板内翻页与 `< 返回`，保证不溢出。
   - 字幕菜单当字幕轨道数 `> 3` 时不再全量平铺在一级菜单，收口为 `字幕轨道（共 N 条）` 入口，点击在旁侧二级弹窗滚动选择；轨道数 `<= 3` 时可直接内联选择。
3. **在线搜索字幕（Phase 1，仅 MPV 可用）**：
   - 接入 **迅雷公开字幕**（`api-shoulei-ssl.xunlei.com/oracle/subtitle`）与 **OpenSubtitles v3 Stremio**（`opensubtitles-v3.strem.io/subtitles/{movie|series}/{imdbId}.json`），免 API Key、直链下载。
   - 入口放在「外挂字幕」二级面板中，与「选择外挂字幕文件」并列，**仅在用户主动点击「在线搜索字幕」时发起网络查询**。
   - 下载字幕统一存应用缓存 `${cacheDir}/online-subs/`（50 MiB LRU，单文件上限 5 MiB，自动转 UTF-8 防乱码，不写用户视频目录，零新增权限），支持单会话多次挂载及主/副双字幕。

### 明确 Non-Goals
- 不触碰受 SHA-256 哈希钉扎的文件（`PlayerController.ets`、`PlayerState.ets`、`PlayerEngine.ets`、`MediaItem.ets`、`PlayerControlsModel.ts`、`PlaybackDiagnostics.ets`）。
- 本轮不接入需自填 Key 的 Assrt / SubDL，也不做 SubHD / Zimuku 网页反爬。

---

## 2. 技术设计

### 2.1 在线字幕模型、双源服务与缓存（Batch 1）
- **`entry/src/main/ets/media/OnlineSubtitleModel.ts`**（纯 TS，可离线单测）：
  - `OnlineSubtitleSource = 'xunlei' | 'opensubtitles'`
  - `OnlineSubtitleLangGroup = 'zh-hans' | 'zh-hant' | 'zh-bilingual' | 'en' | 'other'`
  - `OnlineSubtitleItem`：`id`, `source`, `sourceName`, `title`, `languageLabel`, `langGroup`, `format` (`'ass' | 'ssa' | 'srt' | 'vtt'`), `downloadUrl`, `durationMs?`, `releaseGroup?`, `score`
  - `parseXunleiSubtitles(rawText, ctx)`：解析 `data[]`，仅保留 HTTPS 下载地址与支持扩展名（`srt/ass/ssa/vtt`），识别简/繁/双语/英文与毫秒 `duration`。
  - `parseOpenSubtitlesV3(rawText, ctx)`：解析 `subtitles[]`，校验 HTTPS 下载地址，映射语言码与 `releaseGroup`。
  - `rankOnlineSubtitles(items, ctx)`：按「首选字幕语言匹配 > 与当前视频时长吻合度（差值 <= 15s 加分，残缺/半片大幅降权） > 压制组命中 > ASS 优先」排序去重。
  - `decodeSubtitleBytesToUtf8(bytes: Uint8Array): string`：识别 UTF-8 BOM / UTF-16LE / UTF-16BE，无 BOM 时优先严格 UTF-8，非法字节回退 `gb18030`（覆盖 GBK/GB2312），确保中文外挂字幕零乱码。
  - `buildDefaultOnlineSubtitleQuery(fileTitle, displayTitle, hint?)`：复用 `AnitomyParser` 提取干净默认搜索词。
- **`entry/src/main/ets/media/PlaybackSubtitleHints.ts`**：
  - 轻量内存旁路表（键为播放 URI / BT playback streamUrl，不进日志与偏好），供 `AggregateDetailPage.ets` 等在起播前登记 `imdbId` / `season` / `episode` / `year` / `englishTitle` / `title`，不修改 `MediaItem.ets`。
- **`entry/src/main/ets/media/OnlineSubtitleService.ets`**：
  - `search(query, ctx)`：并发查询迅雷公开字幕与 OpenSubtitles v3（无 `imdbId` 时静默跳过 OpenSubtitles v3 而不记失败；支持仅中文/英文筛选）。
  - `downloadToCache(item, cacheDir)`：HTTPS 下载（上限 5 MiB，拒绝 HTML 错误页）→ `decodeSubtitleBytesToUtf8` 转 UTF-8 → 原子写入 `${cacheDir}/online-subs/${key}.${format}` → 50 MiB LRU 清理；命中本地缓存直接返回路径。
  - `onlineSubtitleCacheUsage(cacheDir)` / `clearOnlineSubtitleCache(cacheDir)` 供设置页清理使用。
- **`entry/src/main/ets/player/MpvTrackSubtitlePort.ets`**：
  - 将单句柄 `externalSubtitleFile` 升级为 `externalSubtitleFiles: Array<fileIo.File>`，支持同一会话加载多条在线/本地外挂字幕而不关闭先前句柄，便于试切与主/副双字幕组合；新增 `addLocalSubtitlePath(path, displayName, lang?)`。
- **`entry/src/main/ets/components/settings/pages/SubtitlesSettingsPage.ets`**（或 `StorageSettingsPage.ets`）：
  - 在「清除缓存」区域补充「清除在线字幕缓存」操作行。

### 2.2 旁侧二级弹窗、在线字幕面板与全态缓存速率（Batch 2）
- **`entry/src/main/ets/player/PlayerUiModel.ts`**：
  - `PlayerMenuSubPage` 新增 `'subtitle-tracks' | 'subtitle-online'`；`stepBackMenu` 支持 `'subtitle-online'` 返回 `'subtitle-external'`、`'subtitle-tracks'` 返回 `'none'`，保留所有既有断言兼容。
- **`entry/src/main/ets/components/player/PlayerAnchorMenus.ets` & `PlayerOverlay.ets`**：
  - 宽屏（`!inSheet && viewportWidthVp >= 680`）：
    - `PlayerOverlay` 的 `subtitle` 与 `more` 锚点 `bindPopup` 采用透明宿主（`popupColor: Color.Transparent`、`backgroundEffect: undefined`、`shadow: undefined`），由内部每张 `PlayerMenuShell` 独立呈现深色毛玻璃浮层（圆角 `Tokens.radiusL`、暗玻底色与模糊、柔和外阴影）。
    - `PlayerSubtitleMenu` 与 `PlayerMoreMenu` 在宽屏且 `subPage !== 'none'` 时渲染 `Row({ space: Tokens.space2 }) { SecondaryPanel(); PrimaryPanel(); }.alignItems(VerticalAlign.Top)`：右侧一级菜单保持原位并高亮当前激活行，左侧紧邻弹出二级弹窗！
    - `PlayerOverlay.morePopupBuilder` 在宽屏 `menuSubPage === 'more-enhance'` 时同样以 `Row` 将 `PlayerEnhanceMenu` 弹在 `PlayerMoreMenu` 左侧，窄屏保留原单页切入行为。
  - `PlayerSubtitleMenu`：
    - 字幕轨 `> 3` 时折叠为一级入口「字幕轨道（当前 · 共 N 条）」，点击在旁侧打开 `subtitle-tracks` 完整轨道列表；
    - `subtitle-external` 面板内保留「选择外挂字幕文件」并与「在线搜索字幕」并列；点击「在线搜索字幕」切至 `subtitle-online` 视图（含可编辑搜索框、`全部 / 中文 / 英文` 筛选、加载/错误态与一键下载挂载列表）。
- **`entry/src/main/ets/pages/PlayerPage.ets` & `PlayerOverlay.ets`**：
  - `PlayerPage` 接入在线字幕搜索/下载/加载状态与回调（仅在点击「在线搜索字幕」或点搜索时请求网络）。
  - `PlayerPage.refreshOnlineBufferProgress` 在 `this.btStream` 且 `phase === 'playing' || phase === 'paused'` 时均维护 `bufferSpeedText`；`PlayerOverlay` 顶部第二行右侧在 `(this.phase === 'playing' || this.phase === 'paused') && this.bufferSpeedText.length > 0` 时显示。

---

## 3. 分批实施
- **Batch 1**：在线字幕纯 TS 模型、旁路提示、下载/缓存服务、MPV 多外挂字幕句柄、聚合页登记提示与设置页清理缓存。
- **Batch 2**：`PlayerUiModel`、`PlayerAnchorMenus` 旁侧双面板与在线字幕 UI、`PlayerOverlay` 透明双浮层宿主与全态缓存速率、`PlayerPage` 接线。
- **Batch 3**：新增离线单元测试与 UI 契约检查、全量 `verify-*.mjs` + `verify-hash-audit.mjs`、API 26 Debug HAP 构建与真机自动安装。
