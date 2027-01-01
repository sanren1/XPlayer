# 冷启动连接服务器海报布局加载卡顿优化设计

日期：2027-01-01

## 1. 真机日志实证与核心根因

基于平板实机 `hilog` 观测与源码排查，冷启动连服务器进海报墙卡顿由以下 5 类问题叠加引起：

1. **`POSTER_BATCH_APPLY` 毫秒级重绘风暴（P0）**：
   - 真机日志中 20ms 内连发 16 次 `POSTER_BATCH_APPLY`；
   - [PosterWallView.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/components/home/PosterWallView.ets#L121-L139) 的 `hasMergeCandidate()` 忽略冲突/重叠拒绝合并与搜索态过滤，导致存在任意冲突同名剧集时永久返回 `true`；每张缓存海报在 [PosterWall.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/components/home/PosterWall.ets#L299-L311) 标题/图片回填时都同步触发 `reapplyGroups()` 与 `persistPosterSnapshot()`，零防抖。
   - `hydrateFromSnapshot()` 缺少同快照去重，重复执行 `apply()`。
2. **渲染期非法修改 `@State pulse` 触发 ArkUI 二次重绘报错（P0）**：
   - [FolderContent.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/components/home/FolderContent.ets#L1887-L1890) 与 [MediaServerBrowseContent.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/components/home/MediaServerBrowseContent.ets#L1077-L1080) 在骨架屏 `onAppear`/`onDisAppear` 中同步修改宿主 `@State pulse`，真机抛出 `State variable 'pulse' has changed during render!` 与 `New UINode objects added to update queue while re-render!`。
3. **主线程 479~652ms Vsync 超时（冷启动 I/O、SHA-256、双重 JSON 编解码并发冲撞，P0）**：
   - [NetworkProgressStore.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/data/NetworkProgressStore.ets#L50-L58) `load()` 每次都重读 Preferences + 全量 `JSON.parse`；[FolderContent.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/components/home/FolderContent.ets#L689-L702) `syncGroupSeason()` 与 `ServerBrowser.read()` 在冷启动并发数百次 SHA-256 + `loadAll()`。
   - [MediaLibraryIndex.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/data/MediaLibraryIndex.ets#L864-L876) `decodeLayoutRow()` 先 `JSON.parse` 再 `JSON.stringify` 再 `JSON.parse`（双重解析）；`loadDescendantDirectories()` 未在 SQL 层按路径过滤，拉回服务器全部目录行。
   - [HomePage.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/pages/HomePage.ets#L61) 冷启动赋值 `this.settings` 立刻触发全量本地目录枚举 `countFolders()`，与 `checkAutoAppUpdate`、`verifyFolderPermissions`、`serverMonitor.refresh`、`loadHomeHistory`（全表解析 `poster_layouts`）同时抢占首帧。
   - [FolderContent.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/components/home/FolderContent.ets#L1109-L1114) 网络目录未走引用短路，反复计算目录与子目录指纹。
4. **`POSTER_AGG_WORKER` 耗时高达 1.8s（P1）**：
   - [FolderBrowseModel.ts](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/media/FolderBrowseModel.ts#L30-L32) `naturalCompare()` 每次调用均走 `localeCompare` 未复用 `Intl.Collator`。
   - L2 缓存子目录命中时即使快照已覆盖相同内容仍重复触发全量 TaskPool 聚合。
5. **媒体服务器（Jellyfin/Emby）海报浏览同类卡顿（P1）**：
   - [MediaServerBrowseContent.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/components/home/MediaServerBrowseContent.ets) 除 `pulse` 问题外，`LazyForEach` key 含易变进度导致重刷销毁卡片、无条件 `onDataReloaded()`、缺少 `Grid.cachedCount(2, true)`。

---

## 2. 优化方案

1. **海报墙合批与去重（`PosterWallView.ets` / `FolderContent.ets` / `PosterWall.ets` / `FolderBrowseModel.ts`）**：
   - 对齐 `hasMergeCandidate()` 与 `mergeGroupsByTmdbId()`（对比真实可合并后的组数与上次应用的未过滤组数，彻底消除假阳性）；`reapplyGroups()` 与 `persistPosterSnapshot()` 在高频回调中做好合批/防抖（保留既有契约断言）；`hydrateFromSnapshot()` 增加同快照去重。
   - `FolderContent.ets` 骨架屏 `pulse` 修改改为异步延后（`setTimeout(..., 0)` + 生命周期守卫），消除渲染期状态修改报错；网络目录补充 `lastChildrenRef` 引用短路；`syncGroupSeason()` 改为单次 `loadAll()` + 仅存在进度时计算 key；L2 缓存与已有同指纹快照一致时避免重复全量聚合；`PosterWall.ets` 的 `schedulePreload` 延后 500ms 错峰。
   - `FolderBrowseModel.ts` 复用模块级 `Intl.Collator('zh-Hans-CN', { numeric: true, sensitivity: 'base' })` 加速自然排序。
2. **冷启动 I/O 与缓存加速（`NetworkProgressStore.ets` / `PosterLayoutCacheModel.ts` / `MediaLibraryIndex.ets` / `HomeEntries.ets` / `HomePage.ets`）**：
   - `NetworkProgressStore` 增加内存缓存（随写/删/清同步更新）与有界 `key()` SHA-256 缓存。
   - `PosterLayoutCacheModel.ts` 导出对象级解码方法，`MediaLibraryIndex.decodeLayoutRow()` 消除多余 `JSON.stringify` + 第二次 `JSON.parse`；`loadDescendantDirectories()` 增加 SQL 路径前缀过滤。
   - `HomeEntries.ets` 仅在存在本地/网络继续播放项时查询 `listAllPosterLayoutSummaries()`，并按摘要指纹缓存解析后的 `PosterContinueTitleLookup`。
   - `HomePage.ets`（保持 `< 640` 行）在冷启动恢复服务器首屏时将 `countFolders`、`checkAutoAppUpdate`、`verifyFolderPermissions`、`serverMonitor.refresh` 错峰延后 ~600ms，优先保障服务器连接与首屏海报绘制。
3. **媒体服务器海报优化（`MediaServerBrowseContent.ets` / `MediaServerBrowser.ets`）**：
   - 同步修复 `pulse` 渲染期状态修改、`mediaServerItemKey` 稳态化（不因进度变化销毁重建卡片）、`reset()` 无变化跳过 `onDataReloaded()`、为海报 `Grid` 补充 `.cachedCount(2, true)`。
