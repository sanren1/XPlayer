# 自动标记看过（比例/章节）+ 聚合标记同步 & 浅色模式详情页可读性优化设计

日期：2027-01-02

## 1. 需求一：按观看比例 / 章节自动标记看过，并同步至聚合页标记系统

### 1.1 现状问题
1. **各源完成判定割裂**：本地播放仅在 `ended` 或手动 `outroMs` 时写入 `completed: true`（看至 96% 退出仍显示未看完）；SMB/WebDAV/FTP 硬编码 95% 且 `ended` 漏写；Jellyfin/Emby 未主动调用 `setPlayed(true)`；仓内仅有按文件夹手动设置固定时长的 `IntroOutroModel`，尚无基于视频章节（Chapters）的片尾识别。
2. **未联动聚合页标记系统**：聚合页 `WatchMarkStore`（`want` / `watched`，经 `AppStorage('watchMarkVersion')` 自动驱动 `BtBrowseContent` / `AggregateDetailPage` 刷新）与本地/服务器端播放进度完全隔离。

### 1.2 设计方案

#### A. 统一完成观看判定模型（新增 `entry/src/main/ets/data/WatchCompletionModel.ts`）
- **默认观看比例阈值**：`DEFAULT_WATCHED_RATIO = 0.90`（90%，与 Jellyfin/Emby 常规片尾占比对齐；可选在设置中放开或先用 90% 保守默认值）。
- **片尾章节识别 `findOutroChapterStartMs(chapters, durationMs)`**（依赖 MPV 已接入的 `PlayerChapter` 列表；AVPlayer 无章节接口时自动回退比例判定）：
  - 排除占位标题（`第 N 章` / `Chapter N`），从后往前匹配片尾类关键词：
    `/\b(ed\d*|ending|outro|credits?|end\s*credits?|closing|preview|next\s*episode(?:\s*preview)?|epilogue)\b|片尾|片尾曲|演职[员表]*|字幕表|下[一]?集预告|预告/i`
  - **防误判护栏**：必须满足 `durationMs > 0`、非第 0 章、`chapter.timeMs >= durationMs * 0.65`、且章节起点至结尾剩余时长不超过总时长 35%（长视频同时限制不超过 15 分钟），防止片头/中场章节误触发。
  - 若用户为当前目录手动设置了 `introOutro.outroMs`，优先以手动 `outroMs` 为准。
- **统一判定 `isVideoWatchCompleted(positionMs, durationMs, ended, manualOutroMs?, chapters?, ratioThreshold?)`**：
  - 满足任一即判为「看过」：`ended === true`、命中手动 `outroMs`、进入片尾章节（`positionMs >= outroStartMs`）、或 `positionMs >= durationMs * ratioThreshold`。
  - **静默标记原则**：自动比例/片尾章节命中仅静默标记 `completed = true` 与同步聚合页，**不打断用户继续看片尾曲/彩蛋**（用户手动配置的 `introOutro.outroMs` 仍保留原自动结束与连播行为）。

#### B. 各播放来源统一写入（`PlayerPage.ets` + `MediaServerProgressSync.ets`）
- **本地（`PlaybackHistoryStore`）**：`persistCurrentPlaybackHistory()` 结合 `isVideoWatchCompleted()` 写入 `completed: true`（保持 `verify-p6-b.mjs` 的 `handlePlaybackEnded` 契约）；触发后（按 `generation` 去重单次）派发聚合标记同步。
- **SMB / WebDAV / FTP（`NetworkProgressStore`）**：将 `persistNetworkProgress()` 的硬编码 `0.95` 替换为 `isVideoWatchCompleted()`，并在 `handlePlaybackEnded()` 补齐写入；命中 `completed: true` 时（按 `generation` 去重单次）派发聚合标记同步。
- **Jellyfin / Emby（`MediaServerProgressSync`）**：在播放进度达到 `isVideoWatchCompleted()`、退出或 `ended` 时（遵循 `rememberPlaybackPosition` 且按 `generation` 去重），主动调用 `MediaServerClient.setPlayed(server, token, itemId, true)` 标记服务端已看，并派发聚合标记同步。
- **BT / VOD**：命中 `isVideoWatchCompleted()` 时沿用现有清理继续观看记录逻辑（不扩表结构，零侵入）。

#### C. 自动同步至聚合页标记系统（新增 `entry/src/main/ets/data/WatchMarkSync.ets` + 纯模型辅助）
- **作品标识解析（优先本地缓存与已有元数据，不新增无效网络扫描）**：
  - **本地 / SMB / WebDAV / FTP**：通过 `(sourceKind, rootId, relativePath)` 查 `MediaLibraryIndex.poster_layouts` 找到所属 `PosterGroup` → 查 `PosterMatchStore` 获取 `StoredMatch` → `source === 'tmdb'` 得 `tmdb:${kind}:${id}`，`source === 'bangumi'` 得 `bgm:${id}`。未匹配到权威 ID 的文件不写入（防止纯文件名误标污染「看过」列表）。
  - **Jellyfin / Emby**：在 `MediaServerLeaseItem` / `MediaServerSyncContext` 上携带打开播放时已拿到的轻量元数据（`tmdbId`、`itemType`、`seriesId`、`seriesTitle`、`seriesOriginalTitle`、`seriesYear`），Movie 直接得 `tmdb:movie:${tmdbId}`，Episode 使用父级 Series 的 `tmdbId` 得 `tmdb:tv:${seriesTmdbId}`。
- **电影 vs 剧集同步语义（单向推进、不降级）**：
  - 写入前调用 `ensureWatchMarksLoaded(context)`：若已存在同 `key` 或同 `tmdbId` 的 `'watched'` 记录则幂等跳过；若为 `'want'` 则升级为 `'watched'`；绝不反向降级或清除用户手动标记。
  - **电影（`movie`）**：完成观看即直接调用 `setWatchMark(context, work, 'watched')`。
  - **剧集（`tv` / `anime`）**：
    - 本地 / SMB / WebDAV / FTP：检查所属 `PosterGroup` 全部正片剧集在 `PlaybackHistoryStore` / `NetworkProgressStore` 中是否均已 `completed === true`，全部看完才将整部剧同步标为 `'watched'`；
    - Jellyfin / Emby：该集 `setPlayed(true)` 成功后，查询一次父级 `Series` 的 `UserData`（`played === true || unplayedItemCount === 0`），确认整部已看完才同步标为 `'watched'`。
  - `setWatchMark` 自动递增 `AppStorage('watchMarkVersion')`，聚合页与聚合详情页自动刷新。

---

## 2. 需求二：浅色模式下剧集详情页状态栏、返回按钮与在线/BT 胶囊可读性优化

### 2.1 真机截图与源码根因
1. **系统状态栏黑字压深底**：`AggregateDetailPage.ets` 与 `PosterDetailPage.ets` 均为始终深色沉浸页（`#0B0F17` + 顶部暗色模糊剧照），但浅色模式下 `WindowSystemControls` 仍维持 `HOME_SYSTEM_BAR_PROPERTIES`（`#FF1F2937` 黑灰字），且从 `PlayerPage` 退回详情页时 `setFullscreen(false)` 也会重置回首页黑字。
2. **`HdsTabs` 在系统浅色模式下首次渲染忽略 `WithTheme(DARK)` 导致胶囊发白**：
   - `TouchLightButton`（返回按钮、重新匹配按钮、`DialogCloseButton`）、`InteractiveSegmentBar`（「在线 / BT」切换胶囊、选季胶囊）及 `GlassSurface`（`translucent && interactive`）均走原生 `HdsTabs` + `hdsFloatingStyle`（SDK 不支持 `materialColor`），在系统浅色模式下首次进入渲染为奶白亮灰玻璃（导致返回按钮发白、在线/BT 胶囊首进发白点按后才变深）。
3. **深色沉浸底上的局部低对比度配色**：
   - `InteractiveSegmentBar` 深色滑块 `DARK_SLIDER_BG = '#2E4F8CFF'`（仅 18% 不透明）与未选中文字 `#A3AEC2` 区分度弱；
   - `AggregateDetailPage` 顶部「想看 / 看过」与「推荐 / 换关键词」在亮色模糊剧照上使用 `#26FFFFFF` 偏发灰；
   - 两处「展开/收起」使用 `Tokens.accentFill`（`#305FC4` 暗蓝压黑底），以及 `AggregateDetailPage` 两处错误图标使用浅色 `Tokens.danger`（`#BE283F` 暗红压黑底）。

### 2.2 设计方案
1. **深色沉浸页状态栏统一管理（`WindowSystemControls.ets` + `AggregateDetailPage.ets` + `PosterDetailPage.ets`）**：
   - 在 `WindowSystemControls` 新增引用计数的 `enterDarkSurfaceBars()` / `leaveDarkSurfaceBars()`（及模块级导出函数），进入深色详情页时保持亮色系统栏文字 `#FFE5E5E5`（`onHome = false`），离页计数归零且非播放页时恢复首页系统栏颜色；`applyHomeWindowStateInternal()` 在 `darkSurfaceDepth > 0` 时保持亮色系统栏，避免从 `PlayerPage` 退回详情页时状态栏闪烁黑字。
   - 在 `AggregateDetailPage.ets` 与 `PosterDetailPage.ets` 的 `onPageShow` / `onPageHide` / `aboutToDisappear` 成对接入。
2. **修复 `darkGlass: true` 在系统浅色模式下的首帧发白（保留真沉浸光感材质与全部契约）**：
   - **`InteractiveSegmentBar.ets`**：`useNativeBar()` 增加 `&& !this.darkGlass`，让 `darkGlass: true` 直接走 `GlassSurface` 的 `uiMaterial.ImmersiveMaterial` + 显式 `materialColor: DARK_GLASS_TINT`（`#6E10141C`）路径，首帧即呈稳定高对比深色磨砂玻璃，彻底消除「首进发白、点按变深」；同时将 `DARK_SLIDER_BG` 提亮为 `#594F8CFF`（35% 亮蓝）、选中文字用高对比白/亮蓝、未选中文字提亮为 `#C9D3E3`。
   - **`GlassSurface.ets`**：
     - `GlassSurface` 的 `translucent && interactive` 原生 `HdsTabs` 分支增加 `&& !this.darkGlass`，`darkGlass: true` 走显式 `DARK_GLASS_TINT` 的 `uiMaterial.ImmersiveMaterial` 分支；
     - `TouchLightButton` 在 `this.darkGlass && canUseMaterial(...)` 时，改用 `Button({ type: ButtonType.Capsule })` + `.backgroundColor(DARK_GLASS_TINT)` + `.border({ width: 0.8, color: '#38FFFFFF' })` + `.systemMaterial(immersiveMaterial(REGULAR, DARK_GLASS_TINT, level, true))` + `TouchFeedback`（浅色/跟随系统分支仍保留原 `HdsTabs` 路径，100% 兼容 `verify-ui-foundation.mjs` 与 `verify-tmdb-detail-page.mjs` 契约，且无需改动调用方）。
3. **补强详情页局部按钮与图标对比度**：
   - `AggregateDetailPage.ets` 的 `HERO_CHIP_BG`（用于顶部「想看 / 看过」、「推荐」、「换关键词」等深底胶囊）调整为深色半透明磨砂底 `#7310141C`（替代偏白的 `#26FFFFFF`），选中态用 `#594F8CFF`，在亮/暗任意剧照上均保持清晰可读；
   - `AggregateDetailPage.ets` 与 `PosterDetailPage.ets` 的「展开/收起」文字改为 `Tokens.accentOnDark`（`#92BDFF`）；`AggregateDetailPage.ets` 深底错误警告图标由 `Tokens.danger` 改为 `'#FF9298'`。

---

## 3. 涉及文件与验证计划

- **需求一**：新增 `WatchCompletionModel.ts`、`WatchMarkSync.ets`、`scripts/verify-watch-completion-sync.mjs`；修改 `PlayerPage.ets`、`MediaServerProgressSync.ets`、`MediaServerPlaybackLease.ets`、`PosterDetailBridge.ets`、`MediaServerBrowser.ets`、`HomePlayback.ets`。
- **需求二**：修改 `WindowSystemControls.ets`、`GlassSurface.ets`、`InteractiveSegmentBar.ets`、`AggregateDetailPage.ets`、`PosterDetailPage.ets`；补充 `scripts/verify-detail-light-mode.mjs` 并回归 `verify-ui-foundation.mjs`、`verify-detail-visual.mjs`、`verify-tmdb-detail-page.mjs`、`verify-p0-home-poster-fixes.mjs`、`verify-vod-stremio-and-ui.mjs`、`verify-v4-3-controls.mjs`、`verify-home-ui.mjs`。
- **最终验收**：全量 `scripts/verify-*.mjs` + `hvigorw.js assembleHap` + 自动 `hdc install -r` 到平板复测。
