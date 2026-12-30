# XPlayer 加载、切页与转场流畅度优化三批实施计划

日期：2026-12-29  
状态：待分批施工  
目标：按投入产出比（ROI）分 3 批系统性消除冷启动阻塞、切页/切目录掉帧、高频列表闪烁与播放/后台主线程卡顿，全程守住全部 121 项 `scripts/verify-*.mjs` 契约与 SHA-256 基线。

---

## 全局红线（所有批次施工方必读）

1. **禁止修改被 SHA-256 哈希钉住的核心文件**：
   - `entry/src/main/ets/player/PlayerController.ets`
   - `entry/src/main/ets/player/PlayerState.ets`
   - `entry/src/main/ets/player/PlayerEngine.ets`
   - `entry/src/main/ets/player/PlayerControlsModel.ts`
   - `entry/src/main/ets/diagnostics/PlaybackDiagnostics.ets`
   - `entry/src/main/module.json5`、`entry/oh-package.json5`、`oh-package.json5`
   - 任何时候不得为变绿而改哈希或删安全/架构不变量断言。
2. **禁止破坏既有高频契约**：
   - `HomePage.ets` 总行数 **必须严格 `< 640` 行**（当前 638 行；新增辅助函数一律放 `HomeEntries.ets` 或 Model 文件），且禁止出现 `console.`、`hilog.`、`JSON.stringify`、`uri.split`、`decodeURIComponent`、`filePath`、`.switchEngine(`；`onPageShow()` 必须保留 `this.loadMediaInfo()`。
   - `PlayerPage.ets` 中 `this.releaseNetworkLease()` **必须恰好出现 1 次**；保留 `if (!this.presentation.locked && this.hasPlaybackError()) { PlayerErrorCard(`；保留 `PageTransitionEnter({ duration: Motion.fadeNormal`；禁止上述禁用词。
   - `MpvPlayerEngine.ets` 必须保留字面量 `this.player.open(new Media(uri), false);`。
   - `FloatingSidebar.ets` 的 `ForEach` key（含 `${item.id}|${item.title}|${item.needsReauth}` 与 `${item.thumbPath ?? ''}` / `progress`）被 `verify-home-ui.mjs` 与 `verify-p0-home-poster-fixes.mjs` 硬断言，**不要修改其 `ForEach` key**。
   - `VideoTile.ets` 的 `sourceSize({ width: 640, height: 360 })` 与 `ImageInterpolation.High` 被 `verify-home-ui.mjs` 硬断言，**不要修改**。
   - `BtDownloadContent.ets` 必须保持 `TouchLightButton` 数量 === 4、`.key((row: BtDownloadTaskView): string => row.taskId)` 数量 === 3、无 `.swipeAction(`、无 `.border(`、保留 `CopyTransferStatus({ cardStyle: true })`。
   - `ArkWebVideoSniffer.ets` 必须保留 `incognitoMode: true`、`setAudioMuted(true)`、`DOM_FALLBACK_DELAY_MS: number = 1500`、无 `console.`/`hilog.`。
   - `NetworkCopyManager.ets` 禁止出现 `fsync` 或 `moveFile`（`verify-delete-and-copy.mjs`）。
   - `torrent_napi.cpp` 必须保留 `uploadLimitBytes_.*\/ \(1 \+ isolated\)` 及 `std::atomic` 线程安全。
   - 隐私红线：绝不将 URL、主机名、请求头、密码、媒体路径写入日志、诊断、历史或偏好。
3. **每批统一验收命令（PowerShell）**：
   ```powershell
   # 1. 基线哈希审计
   node scripts/verify-hash-audit.mjs

   # 2. 全量 121 项源码契约测试（必须 TOTAL_FAIL=0）
   $failed = @()
   Get-ChildItem scripts\verify-*.mjs | ForEach-Object {
     & node $_.FullName > $null 2>&1
     if ($LASTEXITCODE -ne 0) { $failed += $_.Name; Write-Output "FAIL $($_.Name)" }
   }
   Write-Output "TOTAL_FAIL=$($failed.Count)"

   # 3. API 26 Debug HAP 构建（必须前置 jbr\bin 到 PATH）
   $env:DEVECO_SDK_HOME = "E:\Software\DevEco Studio\sdk"
   $env:JAVA_HOME = "E:\Software\DevEco Studio\jbr"
   $env:PATH = "E:\Software\DevEco Studio\jbr\bin;" + $env:PATH
   & "E:\Software\DevEco Studio\tools\node\node.exe" "E:\Software\DevEco Studio\tools\hvigor\bin\hvigorw.js" `
     assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --no-daemon

   # 4. 自动检测连接设备并安装（不自动启动 App，不操作真机 UI）
   $hdc = "E:\Software\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe"
   $targets = (& $hdc list targets | Where-Object { $_ -and $_ -notmatch 'Empty' })
   if ($targets) { & $hdc install -r entry/build/default/outputs/default/entry-default-signed.hap }
   ```

---

## 第一批（Batch 1）：高 ROI 立竿见影优化（低风险、不拆大架构）

### 目标与体感收益
- 冷启动点亮首屏显著提速，避免同步初始化 BT 会话与穿透 SQLite 缓存；
- 顶栏玻璃胶囊与侧边栏切页/缩放不再反复撕毁重建 `HdsTabs` 和叠加双重模糊；
- 大本地目录进入/切目录/返回从 `O(目录 × 子目录 × 文件)` 降为 `O(N)`，消除主线程卡顿；
- 消除下载页/在线选集/媒体服务器等高频 `ForEach` 节点重建闪烁；
- 后台顺序复制不再以 25–50 次/秒卡主线程 `JSON.stringify + fsync`；
- 播放页进出更快、AVPlayer 补齐 250ms 节流、进度条圆点移除实时毛玻璃、ArkWeb 嗅探关闭无关图片加载。

### 涉及文件与详细施工项

1. **玻璃材质去双重模糊 & 消除 `HdsTabs` 宽高销毁重建**
   - `entry/src/main/ets/components/GlassSurface.ets`
     - 在非 `translucent && interactive` 的 `else if (this.activeMaterial() !== undefined)` 分支（约 L431-445）：既然已挂 `.systemMaterial(this.activeMaterial())`，去掉重复叠加的 `.backgroundBlurStyle(...)`（保留 `.backgroundColor(this.darkGlass ? DARK_GLASS_TINT : Color.Transparent)`、`.border(...)`、`.systemMaterial(...)` 等全部被 `verify-home-ui.mjs` 和 `verify-p0-home-poster-fixes.mjs` 断言的写法）。
     - 在 `TouchLightButton`（约 L232-246）和 `GlassSurface`（约 L405-419）的 `ForEach` 中：去掉将精确像素宽高拼进 key 的写法（改为仅绑定 `${this.materialLevel}:${this.darkGlass ? 1 : 0}`），将宽高直接通过状态绑到 `.width`/`.height`/`.barWidth`/`.barHeight`，并去掉 `GlassSurface:419` 上的 `TransitionEffect.OPACITY` 闪烁（如 `HdsTabs` 在某系统版本对动态宽度有依赖，至少改为 `Math.ceil(w / 16)` 粗粒度桶并去掉 `animateTo` 与 `OPACITY` 过渡，先测试直接绑定优先）。
   - `entry/src/main/ets/components/common/InteractiveSegmentBar.ets`（约 L299-311）：同步去掉 `ForEach` key 中的精确像素宽度，保留 `materialLevel` / `darkGlass` / `tabCount`。
   - `entry/src/main/ets/components/home/FloatingSidebar.ets`（约 L289-290）：移除内层重复的 `.transition(TransitionEffect.move(...)...)`（外层 `HomePage.ets:608` 已统一提供 `Motion.springPanel` 滑入/滑出转场，避免双曲线重影拖滞）。

2. **清理高频 `ForEach` key（保留稳定 ID，防止闪烁与点击失灵）**
   - `entry/src/main/ets/components/bt/BtDownloadContent.ets`（约 L947）：边下边播子文件列表，改为抽一个轻量 `@Component` 子项接收 `@Prop item: ActiveStreamVideoItem`，`ForEach` key 改为 `(item: ActiveStreamVideoItem): string => String(item.index)`（不再把每 500ms 变化的 `progressText` 放进 key）。
   - `entry/src/main/ets/pages/AggregateDetailPage.ets`：
     - `OnlineEpisodeSourcesSheet`（约 L1144-1145）：抽轻量行组件或通过稳定 key `opt.sourceId` 原地更新 `resolvingText` 与失败原因（不再把 `resolvingText` / `failedVersion` 放进 key，防止一源失败整页卡片闪烁打断点击）。
     - 电影在线源列表（约 L4565）：key 去掉 `openingMovieProgressText`，改稳定 `mweb:${option.sourceId}` + 局部子组件或状态读取。
     - 横滑剧集卡片（约 L3276 / L4803）与 `EpisodeSourcesSheet`（约 L834 / L844）：key 仅保留稳定业务标识（`card.key` / `item.key`），动态计数由子组件 `@Prop` 原地更新。
   - `entry/src/main/ets/components/bt/BtBrowseContent.ets`（约 L2722）：BT 搜索结果列表 key 仅保留 `item.key`（去掉 `item.offers.length` 与 `this.queryId`，通过行子组件更新来源数量）。
   - `entry/src/main/ets/pages/PosterDetailPage.ets`（约 L2774）：媒体服务器剧集卡片 key 改为稳定 `ep.id`（抽轻量 `@Component` 接收 `played` / `progressRatio`，去掉把 `playbackPositionMs` 拼进 key）。
   - **注意**：绝对保留 `FloatingSidebar.ets` 原有 `ForEach` key 与 `PlayerAnchorMenus.ets` 的 `more-vod-route` 选中态 key（除非抽出子 `@Component` 并确认 `verify-vod-stremio-and-ui.mjs` 不报错）。

3. **冷启动提速与 SQLite 初始化对齐**
   - `entry/src/main/ets/data/BtProgressStore.ets`（约 L35-47）：移除 `loadAll()` 中的同步 `torrentNapi.initSession(this.context.cacheDir)`（BT 页与聚合详情页已有延迟 150ms 按需初始化）。
   - `entry/src/main/ets/components/home/HomeEntries.ets` & `entry/src/main/ets/pages/HomePage.ets`（**严守 `< 640` 行**）：
     - 在 `HomeEntries.ets` 中让 `initLibraryIndex(context)` 返回缓存的 `Promise<void>`（如 `ensureLibraryIndexReady(context)`），`cachedServerOpen` 入口先 `await ensureLibraryIndexReady()` 确保冷启动首次打开网络目录直接命中 SQLite 缓存而不穿透；
     - `HomePage.start()`（约 L146-160）：`await store.load()` 拿到目标位置后，先设 `this.started = true` 点亮首屏，再并行触发 `void this.loadHistory()` 与 `void this.open(start)`；将本地文件夹权限循环校验改为 `Promise.all` 并行（辅助逻辑可放 `HomeEntries.ets` 避免增加 `HomePage.ets` 行数）。

4. **本地文件夹扫描降为 `O(N)` & `refreshPosterGroups` 前置短路**
   - `entry/src/main/ets/media/FolderBrowseModel.ts`：
     - 保持 `buildFolderView(relativeVideoPaths, path)` 公开签名和返回值完全一致（满足 `verify-folder-browse.mjs`）；
     - 新增内部一次性索引结构 `buildDirectoryIndex(relativeVideoPaths)`（单次 `O(N)` 遍历按父目录归组直接子文件夹与直接视频），并在 `buildChildFolderViews` 中使用该索引构建最多 180 个子目录视图，复杂度从 `O(180 × 子目录 × 文件)` 降为 `O(N)`！
     - `buildFolderView` 内部用 `Set<string>` 替代 `folderNames.indexOf(name) < 0` 查重，并用单次遍历统计每个直接子目录的 `videoCount` / `folderCount`（替代逐子目录重扫全量数组）。
   - `entry/src/main/ets/components/home/FolderContent.ets`（约 L933-959）：
     - 在 `refreshPosterGroups()` 中先记录上一次的 `lastRawViewRef`（`UIUtils.getTarget(this.view)` 引用）与轻量 `params`；若为本地目录且 `raw === this.lastRawViewRef && params === this.lastPosterParams`，直接 `return`，彻底避免播放进度刷新时反复调用 `activeChildViews()` 解包 180 个子目录并重算全量哈希！

5. **后台顺序复制降频 & 消除重复 `AppStorage` 广播**
   - `entry/src/main/ets/media/NetworkCopyManager.ets`（约 L18, L389）：
     - `SEQUENTIAL_FLUSH_INTERVAL_BYTES` 从 `2 * 1024 * 1024` 提高到 `16 * 1024 * 1024`（16 MiB），并对 `readAt` 分支的 `onSequentialProgress` 增加 500ms 时间节流（对齐 `:281`）；暂停与错误退出路径仍立刻触发 `flush = true`。
   - `entry/src/main/ets/media/NetworkCopyQueue.ets`（约 L414-461, L479-508）：
     - 常规进度更新走 `schedulePersist()`（1.5s 节流），仅在暂停、出错、单文件完成或队列增删时才调用 `persistNow()` 执行同步写盘 + `fsync`；
     - 合并 `updateRecord` 与 `transferListener` 的重复 `publishViews()`，并在记录上维护增量计数避免 `listViews()` 每次全量 `rec.files.filter(...)`。

6. **播放页快速止血优化**
   - `entry/src/main/ets/player/AvPlayerEngine.ets`（约 L95-97）：给 `timeUpdate` 补齐与 MPV 一致的 250ms 节流（起播首帧、seek 完成、暂停/结束事件立即上报不节流）。
   - `entry/src/main/ets/components/player/PlayerOverlay.ets`（约 L1479-1482, L1779）：
     - 移除进度条拖动圆点（thumb）上的实时 `.backdropBlur(8)`，改用高亮半透明实心圆点 + 轻阴影；
     - 取消底部控制栏（含动态进度条与时钟）常驻 `.renderGroup(true)`（或仅在控制栏显隐动画期间/静态按钮区使用），保留 `Motion.springQuick` 契约。
   - `entry/src/main/ets/pages/PlayerPage.ets`：
     - `openWhenReady()`（约 L1877-1910）：将 `loadCurrentVideoHistory`、`preferencesLoaded`、`networkResume` 改为 `Promise.all` 并行等待后再 `openWithIntro()`；
     - `leavePlayback()`（约 L1482-1506）：先同步采集进度快照，仅在真正处于 PiP 时等待 `pipController.stop()`，进度写盘（`persistNetworkProgress` / `persistVodProgress`）放后台异步执行不阻塞 `router.back()`。
   - `entry/src/main/ets/components/vod/ArkWebVideoSniffer.ets`：
     - 关闭无关资源加载：`.imageAccess(false)`、`.onlineImageAccess(false)`；
     - `SNIFF_INIT_SCRIPT` 在 JS 侧先按媒体特征（`.m3u8`/`.mp4`/`.flv`/`.mkv`/`hls`/`manifest`/`player`/`url=` 等）初筛再跨桥调 `__xplayerSniff.report()`，屏蔽 95%+ 无关统计/埋点/图片请求跨进程通信；
     - `stopController()` 移除销毁前多余的 `loadUrl('about:blank')` 导航，保留 `stop()` + `deleteJavaScriptRegister()`。

---

### 第一批（Batch 1）直接可用的 Gemini 施工提示词

```text
请按 docs/design/2026-12-29-fluency-optimization-plan.md 中的【第一批（Batch 1）：高 ROI 立竿见影优化】完整施工。

严格要求：
1. 必须先完整阅读 docs/design/2026-12-29-fluency-optimization-plan.md 的「全局红线」与「第一批（Batch 1）」全部条款，逐项落实，不做超出第一批范围的无关重构。
2. 严守全局红线：不修改被 SHA-256 哈希钉住的文件（PlayerController/PlayerState/PlayerEngine/PlayerControlsModel/PlaybackDiagnostics/module.json5/oh-package.json5）；不改 FloatingSidebar 的 ForEach key；不改 VideoTile 的 sourceSize；HomePage.ets 严格保持 < 640 行；PlayerPage.ets 中 this.releaseNetworkLease() 恰好出现 1 次；MpvPlayerEngine.ets 保留 this.player.open(new Media(uri), false);；NetworkCopyManager.ets 不出现 fsync/moveFile；BtDownloadContent.ets 保持 TouchLightButton===4、.key((row: BtDownloadTaskView): string => row.taskId)===3、无 .swipeAction(、保留 CopyTransferStatus({ cardStyle: true })。
3. 改完后按计划中的「每批统一验收命令」依次执行：
   - node scripts/verify-hash-audit.mjs（必须 HASH AUDIT OK）
   - 全量 scripts/verify-*.mjs（必须 TOTAL_FAIL=0）
   - API 26 Debug HAP 构建（hvigorw.js assembleHap，必须 BUILD SUCCESSFUL）
   - 若 hdc list targets 检测到真机则自动 hdc install -r 安装（不自动启动 App，不操作真机 UI）
4. 如个别测试脚本因本次合理优化触发源码字面量正则（非安全/架构不变量），先核对原因再谨慎更新并汇报，严禁删除任何不变量断言。
5. 完成后按文件简要汇报：关键改动、验证结果、构建与安装状态，以及任何需要注意的边界点。
```

---

## 第二批（Batch 2）：中大型体验与转场精修

### 目标与体感收益
- 播放页进度更新、手势缩放与色彩调节彻底与 4020 行根组件解耦，控制栏与手势丝滑跟手；
- 播放页多栏锚点菜单改用 GPU `translate` 替代每帧 Relayout 的 `margin` 动画；
- 下载管理页 500ms 高频刷新彻底隔离到活跃卡片，列表滚动不再发涩；
- 详情页消除首帧 1–3 次简介高度跳动、清理 37 处 `build()` 内联 `new TouchFeedback`、背景模糊加 `.renderGroup(true)`、底部抽屉改底边滑入；
- 首页与详情/播放页转场节奏统一、回页不再无条件重刷全部历史、海报墙去重 `onVisibleAreaChange` 与防抖重排。

### 涉及文件与详细施工项

1. **播放页高频状态解耦 & 菜单 GPU 动画 & 引擎切换提速**
   - `entry/src/main/ets/pages/PlayerPage.ets` & `entry/src/main/ets/components/player/PlayerOverlay.ets` & `entry/src/main/ets/player/PlayerControlsPresenter.ets`：
     - 引入独立的细粒度播放时钟载体（如 `@Observed class PlaybackClockState { positionMs: number; bufferedMs: number; durationMs: number; previewPositionMs?: number }`），在 `PlayerPage` 播放进度的常规心跳更新时**只更新时钟对象属性**，不再每次克隆并覆盖整个 `@State presentation` 对象！（控制栏显隐、播放/暂停、标题、轨道、错误态变化时照常更新 `presentation`）。
     - `PlayerOverlay` 的时间文本与进度条区域抽为独立子 `@Component` 用 `@ObjectLink clock: PlaybackClockState` 订阅，避免每秒 4 次重绘整个 4020 行 `PlayerPage` 与全部 8 个 `bindPopup`。
     - 双指缩放/平移/旋转与色彩滑块在手势 `Move` 期间做帧级合并（≥16ms 节流或直接操作画布子组件状态），`PlayerOverlay.onZoomChanged` 不在每帧重置定时器。
     - `PlayerPage.saveScreenshot`（约 L3465-3476）将同步 `openSync`/`copyFileSync`/`closeSync`/`unlinkSync` 改为异步 API；`PlayerOverlay` 缓存 `popupEffect()` 与 `PlayerHudSurface.material()`。
   - `entry/src/main/ets/components/player/PlayerAnchorMenus.ets`：
     - 字幕/音轨/更多 3 个副卡的垂直偏移（约 L680, L1363, L2979）由 `.margin({ top: this.secondaryTopOffset() }).animation(...)` 改为 GPU 属性 `.translate({ y: this.secondaryTopOffset() }).animation({ curve: Motion.springPanel })`；
     - 去掉 `ForEach` 里不必要的 `.slice()`；
     - `subtitle-online` 与 `more-vod-route` 列表项抽为独立 `@Component`（接收 `@Prop active: boolean` / `@Prop loading: boolean`），使 `ForEach` key 保持稳定 ID 同时切线选中态实时刷新（注意核对 `verify-vod-stremio-and-ui.mjs` 对 `more-vod-route` key 的断言并同步覆盖新子组件契约）。
   - `entry/src/main/ets/player/MpvPlayerEngine.ets`（约 L538-541, L576-617）：
     - `release()` 中 `waitForNativeSurfaceDetach` 超时由 `2000ms` 合理收紧至 `400ms`（先停止解码再等待），缩短 MPV ↔ AVPlayer 切换黑屏时间；
     - `tryOpen()` 对连续 `setProperty` 做上次值去重，避免重复写入未变属性。

2. **下载管理页 500ms 高频刷新隔离与计算缓存**
   - `entry/src/main/ets/components/bt/BtDownloadContent.ets`：
     - 移除页面顶层的 `@StorageProp('networkCopyTransfer')` 订阅，把实时复制进度下沉到仅活跃复制任务渲染的子 `@Component`；
     - 在 `rows` 变更回调中一次性预计算并缓存 `activeRows` / `completedRows` / `moveRows`（并建立 `Map<string, BtDownloadTaskView>`），`taskRow` 只读取一次 `row` 对象（彻底消除单卡 20 余次 `this.rows.find()`）；
     - 已完成任务的 `localFiles(taskId)` 按 `taskId + savedLocalPaths.length` 缓存排序结果，不再随每 500ms 下载心跳重排；
     - 清理 4 处 `build()` 内联 `new TouchFeedback(...)`；
     - 严守 `verify-p1-transfer-center.mjs`（`TouchLightButton === 4`、`.key(...) === 3`、无 `.swipeAction(`、`CopyTransferStatus({ cardStyle: true })`）。

3. **详情页首帧防跳动、清理内联 `TouchFeedback`、背景模糊缓存与底部抽屉滑入**
   - `entry/src/main/ets/pages/PosterDetailPage.ets` & `entry/src/main/ets/pages/AggregateDetailPage.ets`：
     - **合并首帧测高/测宽防跳动**：在 `aboutToAppear` 按已知窗口宽度与固定海报宽度×1.5 预估初始 `heroPosterHeightVp` 与 `overviewWidth`；3 处 `onAreaChange` 写入临时暂存字段并用**单个**合并微任务/定时器一次性提交 `@State`，消除首帧连续 1–3 次简介行数跳动；
     - **背景模糊加离屏缓存**：两页全屏 `.blur(48)` 背景容器补充 `.renderGroup(true)`；`PosterDetailPage` 取消对 `blur` 半径本身做 `.animation`，只保留图片交叉淡入淡出；
     - **清理 37 处 `build()` 内联 `new TouchFeedback` 与根部 `@State pressedKey`**：将剧集卡片抽成独立子 `@Component`（自身维护 `pressed` 状态与 `aboutToAppear` 创建的成员 `TouchFeedback`），按钮区域复用组件成员 `TouchFeedback` 实例；
     - **`PosterDetailPage.msMediaSpecsSection`**：单次缓存 `selectDirectPlaySource(...)` 结果（替代重复调用 8 次）；
     - **`AggregateDetailPage.aboutToAppear` 错峰启动**：首帧优先发起海报与基础详情，BT 搜索、多源评分与在线源探测延后 `~160ms`（待路由入场动画完成）再启动，避免首帧 6–7 路并发抢帧。
   - `entry/src/main/ets/components/SheetDialog.ets` & `entry/src/main/ets/pages/AggregateDetailPage.ets`：
     - `SheetDialog` 新增 `@Prop compact: boolean = false`，在内部透传给 `dialogTransition(this.panelMotion, this.compact)`（保留居中弹窗原有 `scale(0.96)` 契约满足 `verify-motion-tokens.mjs`）；
     - `AggregateDetailPage.ets` 中所有 `DialogAlignment.Bottom` 弹窗（`EpisodeSourcesSheet`、`OnlineEpisodeSourcesSheet`）传入 `compact: true`，使底部抽屉从底边自然滑入/滑出；
     - 清理 `SheetDialog.ets` 内联 `new TouchFeedback`。

4. **首页转场统一、去重复重刷与海报墙滚动顺滑**
   - `entry/src/main/ets/pages/HomePage.ets`（**严守 `< 640` 行**）& `entry/src/main/ets/components/home/HomeEntries.ets`：
     - 缓存传给侧边栏和窄屏 Tab 的 `continueItems` / `folders` / `servers` 数组（仅在依赖数据实际变化时重算，不在 `build()` 每次重新 `.map`）；
     - 为 `HomePage.onPageShow()` 增加播放/历史脏标记：仅在确实进入过播放页或历史有变动时才重新 `loadHistory()`，纯浏览详情页返回不再触发整页重建（保留 `this.loadMediaInfo()` 满足 `verify-home-ui.mjs`）；
     - `HomePage` 补齐与详情/播放页节奏一致的轻量 `pageTransition()`（可把辅助逻辑外提以守住 `< 640` 行）；
     - `localTransfersChanged()` 仅在当前目录匹配下载目标时才强制刷新当前目录。
   - `entry/src/main/ets/components/home/PosterWall.ets`、`PosterWallView.ets`、`FolderContent.ets`、`MediaServerBrowseContent.ets`、`MediaInfoLoader.ets`：
     - 移除 `PosterWall.ets:457` 中 `PosterTile` 内重复的 `onVisibleAreaChange`（统一由 `PosterWallView.ets` 外层 `GridItem` 驱动，滚动回调减半）；
     - `FolderContent.ets:1137-1146` 的 `reapplyGroups()` 增加 180ms 防抖合批，避免海报逐张返回反复触发全量排序与 `onDataReloaded()`；
     - `FolderContent.ets:667-715` 的 `syncGroupSeason` 将双层串行 `await` 改为 `Promise.all` 并发并按 `historyRevision` 缓存；
     - `MediaInfoLoader.ets` 合并缓存读批并以 120ms 节流替代每批微任务 `tiles.slice()`；`FolderCounter` 复用当前已打开根目录的 `localPaths` 避免重复全盘扫描；
     - 移除 `MediaServerBrowseContent.ets:180` 无目标对应的单边 `sharedTransition`。

---

### 第二批（Batch 2）直接可用的 Gemini 施工提示词

```text
请按 docs/design/2026-12-29-fluency-optimization-plan.md 中的【第二批（Batch 2）：中大型体验与转场精修】完整施工（假定第一批已合入并全绿）。

严格要求：
1. 必须先阅读 docs/design/2026-12-29-fluency-optimization-plan.md 的「全局红线」与「第二批（Batch 2）」全部条款，严格逐项落实。
2. 严守全局红线：绝不修改 PlayerController.ets / PlayerState.ets / PlayerEngine.ets / PlayerControlsModel.ts / PlaybackDiagnostics.ets；HomePage.ets 严格保持 < 640 行（必要时把辅助函数迁入 HomeEntries.ets）；PlayerPage.ets 保留 this.releaseNetworkLease() 恰好 1 次与 PageTransitionEnter({ duration: Motion.fadeNormal；PosterDetailPage.ets 保留 triggerPrimaryPlay() 在 Text(this.detail.overview) 之前及 maxWidth: 920、overviewCollapsedLines 契约；SheetDialog.ets 保留 verify-motion-tokens.mjs 所需 TransitionEffect 契约；BtDownloadContent.ets 保持 TouchLightButton===4、.key(...)===3、无 .swipeAction(、保留 CopyTransferStatus({ cardStyle: true })。
3. 完成后执行计划中的全部 4 步验收命令：
   - node scripts/verify-hash-audit.mjs（必须 HASH AUDIT OK）
   - 全量 scripts/verify-*.mjs（必须 TOTAL_FAIL=0）
   - API 26 Debug HAP 构建（hvigorw.js assembleHap，必须 BUILD SUCCESSFUL）
   - 若检测到真机则自动 hdc install -r 安装（不自动启动 App，不操作真机 UI）
4. 完成后按文件简要汇报关键改动、验证与构建结果、以及对真机实测的重点建议。
```

---

## 第三批（Batch 3）：深度性能工程（Native 异步化 + 大列表虚拟化）

### 目标与体感收益
- 彻底消除 BT 起播、拖动、轮询、删任务、选集期间 `torrent_napi.cpp` 在 JS 线程的同步锁等待与阻塞调用（最严重的卡死源 `RemoveTask` 抢 `unique_lock` 彻底根治）；
- 发现页海报墙、聚合电影 BT 列表、本地/服务器详情页长剧集条与 `FolderContent` 非海报视图全面接入 `LazyForEach` 虚拟化，大媒体库与多页发现流滚动保持稳定高帧率与低内存峰值；
- 发现页降低同屏 `HdsTabs` 数量并优化海报解码尺寸；SQLite 批量写入缩短事务持锁时间。

### 涉及文件与详细施工项

1. **`torrent_napi.cpp` 全量阻塞操作迁入 `napi_async_work`（核心 Native 优化）**
   - `entry/src/main/cpp/torrent_napi.cpp` & `entry/src/main/cpp/types/libxplayer_torrent/index.d.ts` & 调用方（`BtStreamSession.ets`、`BtDownloadManager.ets`、`LoopbackBtRangeProxy.ets`、`PlayerPage.ets`）：
     - 新增异步 N-API 出口（保留原同步函数名或平滑升级为异步，优先新增 `*Async` 并在所有 TS/ETS 调用方切换，确保 C++ ABI 与 `verify-bt-core.mjs` 契约零破坏）：
       - `getStatusAsync`（复用现有 `GetDownloadStatus` 的 `Queue()` 模式）替代播放页 1s 轮询与 500ms 重连轮询的同步 `getStatus`；
       - `getContiguousEndOffsetAsync` 与 `prioritizeAheadAsync` 迁入 `Queue()`，消除 BT 播放期间主线程同步调 `handle.status(query_pieces)`；
       - `selectFilesAsync` / `resumeTaskAsync` 中的 `PrioritizeVideoHeadTail` 迁入后台队列，消除选集/恢复大种子时的主线程顿挫；
       - **`removeTaskAsync`（最高优先级）**：JS 线程仅置位 `task->cancelled = true` + `Wake()` 并立即入队，把 `std::unique_lock<std::shared_mutex> lock(task->workers)` 等待、`session->remove_torrent` 与 `SaveDhtState` 全部移入 worker 线程执行，彻底消灭删任务/切集时 UI 线程被读取 worker 锁死长达数秒的风险！
       - `addSourceAsync`：将 8MB `.torrent` 解析和隔离 `lt::session` 创建移入 worker 线程；
       - `allocatedFileSizeAsync` / `createDownloadPartAsync` / `finishDownloadPartAsync` 迁入异步，消除 JS 线程同步 `lstat`/`open`/`renameat2`。
     - 保留全部 `std::atomic` 字段、首尾片保护集合与 `uploadLimitBytes_.*\/ \(1 \+ isolated\)` 契约。

2. **大列表全面虚拟化（`LazyForEach` + 稳定 `IDataSource`）**
   - `entry/src/main/ets/components/bt/BtBrowseContent.ets`：
     - 将发现页海报墙由 `Scroll > GridRow > ForEach` 迁移为 `Grid` + `LazyForEach`（配合 `cachedCount(2)`），消除 40+ 张海报全量同时挂载与切换分类时的掉帧；
     - `DiscoveryPosterCard.ets`：图片 `sourceSize` 按实际列宽降档为 `{ width: 342, height: 513 }`，去掉全墙共享的 `@Consume('watchMarkVersion')` 广播改为按 `work.key` 精准通知或仅更新命中项；
     - `subControlRow` 滚动动画去掉 `scale`，仅保留 `translateY` + `opacity`；减少同屏 `HdsTabs` 数量（尽量 ≤ 2 个）；
     - 缓存 `filterPopup` 的 `availableBtSources()` / `availableBtResolutions()`，修复 `want`/`watched` 筛选跳过缓存问题。
   - `entry/src/main/ets/pages/PosterDetailPage.ets` & `entry/src/main/ets/pages/AggregateDetailPage.ets`：
     - `PosterDetailPage` 的 `tvSeasonSection`（约 L2423）和 `msSeasonSection`（约 L2769）横滑剧集条改为 `List({ direction: Axis.Horizontal })` + `LazyForEach`（`cachedCount(3)`，保留 `episodeScroller.scrollTo` 行为满足 `verify-p0-home-poster-fixes.mjs`！）；
     - `AggregateDetailPage` 的 `movieBtSection`（约 L3495）和 `EpisodeSourcesSheet`（约 L821）长 BT 列表改为 `List` + `LazyForEach`，并在 `build()` 顶部缓存过滤排序结果，消除 2–3 次重复遍历。
   - `entry/src/main/ets/components/home/FolderContent.ets`：
     - 非海报视图（`list` / `grid` / `compact`）的 `Scroll > Column > GridRow > ForEach` 迁移为 `List` / `Grid` + `LazyForEach`（注意核查 `verify-home-ui.mjs:285` 关于 `(v: VideoEntry) => this.entryKey(v.relativePath)` 的两条断言，如架构切 `LazyForEach` 需先同步评审并更新该条源码字面量断言）。

3. **SQLite 批量事务优化**
   - `entry/src/main/ets/data/MediaLibraryIndex.ets`（约 L590-610）：
     - `saveDescendantDirectories` 将循环内逐行 `await executeSql` 改为批量多值 `INSERT OR REPLACE`（如每 50 条拼一次参数化 SQL 或用 `batchInsert`），大幅缩短写事务持锁时间，消除与其他查询的锁竞争。

---

### 第三批（Batch 3）直接可用的 Gemini 施工提示词

```text
请按 docs/design/2026-12-29-fluency-optimization-plan.md 中的【第三批（Batch 3）：深度性能工程（Native 异步化 + 大列表虚拟化）】完整施工（假定第一、二批已合入并全绿）。

严格要求：
1. 必须先阅读 docs/design/2026-12-29-fluency-optimization-plan.md 的「全局红线」与「第三批（Batch 3）」全部条款。
2. C++ Native 改造要求：
   - 保持 torrent_napi.cpp 全部 std::atomic 线程安全、protectedHeadTailPieces 保护及 verify-bt-core.mjs 的正则契约（含 uploadLimitBytes_.*\/ \(1 \+ isolated\)）；
   - removeTaskAsync 绝不在 JS 线程持有或等待 task->workers 的 unique_lock，也不在 JS 线程阻塞等待 Shutdown/SaveDhtState；
   - 确保 C++ NDK（BuildNativeWithNinja）与 ArkTS（CompileArkTS）双端零错误编译。
3. 虚拟化改造要求：
   - 新增 IDataSource 实现必须正确触发 onDataReloaded / onDataChange / onDataAdd / onDataDelete，确保筛选、切季、搜索、切目录无脏节点残留；
   - PosterDetailPage 必须保留 episodeScroller.scrollTo 与全部既有 verify-p0-home-poster-fixes.mjs / verify-detail-visual.mjs / verify-tmdb-detail-page.mjs 契约；
   - 若 FolderContent 迁移 LazyForEach 触发 verify-home-ui.mjs:285 的旧 ForEach 写法字面量正则，必须保持稳定 key 语义等价并在汇报中明确说明测试脚本更新点，严禁删除行为不变量。
4. 完成后执行计划中的全部 4 步验收命令（verify-hash-audit.mjs、全量 121 项 verify-*.mjs、API 26 Debug HAP 构建含 Native 编译、自动 hdc install -r 安装），并按模块简洁汇报改动、编译/测试结果及真机验证重点。
```

---

## 每批交回主会话审查的检查清单

每批施工完成后，把结果交回主会话，主会话按以下 5 项复核无误后再进入下一批：
1. `git diff --stat` 与关键代码 diff 审阅（无越界改动、无哈希钉文件被碰、无隐私泄露）；
2. `node scripts/verify-hash-audit.mjs` 输出 `HASH AUDIT OK`；
3. 全量 `scripts/verify-*.mjs` 全部通过（`TOTAL_FAIL=0`）；
4. API 26 Debug HAP `assembleHap` 构建成功（含 Batch 3 的 C++ NDK）；
5. 真机实测核心体感（冷启动速度、切目录与侧栏动效、详情页首帧无跳动、下载/复制时滑动不卡、播放页控栏/菜单/BT 删任务顺滑）。
