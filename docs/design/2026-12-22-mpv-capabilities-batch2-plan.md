# MPV 引擎能力升级第二批实施计划

日期：2026-12-22  
对应设计：`docs/design/2026-12-22-mpv-capabilities-batch2-design.md`  
执行方式：主会话派工与审查，施工子代理（`Gemini Helium`）分任务串行实现；构建仅在单任务中执行。

---

## 任务拆解

### 任务 1：偏好模型、UI 模型与 MPV 引擎层（Vulkan + 后台音频模式）
**涉及文件**：
- `entry/src/main/ets/data/PreferencesModel.ts`
- `entry/src/main/ets/player/PlayerUiModel.ts`
- `entry/src/main/ets/player/PlayerEngine.ts`（或 `PlayerController.ts`，按现有接口结构增加可选 `setBackgroundAudioOnly` 与后台初始标志）
- `entry/src/main/ets/player/MpvPlayerEngine.ets`
- `entry/src/main/ets/player/DefaultPlayerEngineFactory.ets`
- `entry/src/main/ets/player/MpvTrackSubtitlePort.ets`（按需在渲染统计中透出当前渲染后端标签）

**改动要点**：
1. `PreferencesModel.ts`：
   - 新增 `MpvGpuBackend = 'opengl' | 'vulkan'`、`MPV_GPU_BACKENDS`、`mpvGpuContextValue(backend?: MpvGpuBackend): 'ohos' | 'ohosvk'`。
   - 在 `AppPreferences`、`DEFAULT_PREFERENCES`、`isValidPreferences`、`encodePreferences`、`decodePreferences`、`PreferencesPatch`、`withPreferences` 中接入 `mpvGpuBackend?: MpvGpuBackend`（默认 `'opengl'`）。
2. `PlayerUiModel.ts`：
   - `supportsBackgroundPlayback(engineId)` 改为 `engineId === 'avplayer' || engineId === 'mpv'`。
   - 如 `MpvRenderStats` 用于浮层展示，新增可选字段 `gpuBackend?: string`（如 `'OpenGL'` / `'Vulkan'`）。
3. `MpvPlayerEngine.ets`：
   - 构造参数支持 `gpuContext: 'ohos' | 'ohosvk' = 'ohos'` 与 `initialBackgroundAudioOnly: boolean = false`（保持向后兼容默认参数）。
   - `PlayerConfig.gpuContext` 使用 `this.gpuContext`。
   - 新增 `setBackgroundAudioOnly(enabled: boolean): void`：
     - 进入后台音频模式（`true`）：置 `backgroundAudioOnly = true`、`pendingRestoreVideo = false`，若 `mpvReady` 则下发 `player.native.setProperty('vid', 'no')`；若此时有待打开媒体，触发 `tryOpen()`。
     - 退出后台音频模式（`false`）：置 `backgroundAudioOnly = false`，若 `hasNativeSurfaceAttached()` 且 `mpvReady` 则立即 `restoreVideoOutput()`（`player.native.setProperty('vid', 'auto')`），否则置 `pendingRestoreVideo = true`，待 `onSurfaceCreated` 回调触发时再调用 `restoreVideoOutput()`。
   - `onReady` 回调中若 `this.backgroundAudioOnly` 为真，先下发 `player.native.setProperty('vid', 'no')`，再 `tryOpen()`。
   - `tryOpen()`：`const surfaceReady: boolean = this.player.hasNativeSurfaceAttached() || this.backgroundAudioOnly;`——前台必须等待 Surface 挂载，后台纯音频模式允许直接提交 `player.open(...)`。
4. `DefaultPlayerEngineFactory.ets`：
   - 支持提供当前 `mpvGpuBackend`（默认 `'opengl'`）与当前是否应以 `backgroundAudioOnly` 启动新引擎的 getter/状态，构造 `MpvPlayerEngine` 时传入。
   - 暴露 `setBackgroundAudioOnly(enabled: boolean)`（或在 `PlayerController` 中转发给当前活动 `PlayerEngine`）。

### 任务 2：前后台联动、播放页与设置页 UI 接线
**涉及文件**：
- `entry/src/main/ets/player/PlayerAvSessionAdapter.ets`
- `entry/src/main/ets/player/PlayerController.ts`（如需转发 `setBackgroundAudioOnly`）
- `entry/src/main/ets/pages/PlayerPage.ets`
- `entry/src/main/ets/components/player/PlayerOverlay.ets`（渲染性能浮层显示当前渲染后端）
- `entry/src/main/ets/components/settings/SettingsContent.ets`
- `entry/src/main/ets/components/settings/pages/PlaybackSettingsPage.ets`

**改动要点**：
1. `PlayerAvSessionAdapter.ets`：
   - `setPlayerAbilityBackground(background)` 触发时，除同步 `AVSession` 后台长时任务外，通过回调通知当前 `PlayerPage` 前后台状态变化（`onAbilityBackgroundChange?: (background: boolean) => void`）。
2. `PlayerPage.ets`：
   - 初始化偏好及设置更新时，将 `prefs.mpvGpuBackend` 同步给引擎工厂。
   - 注册前后台状态回调：当 `background === true` 且 `allowsBackgroundPlayback(state)` 且为 MPV 时，调用 `controller.setBackgroundAudioOnly(true)`；当 `background === false` 时调用 `controller.setBackgroundAudioOnly(false)`。
   - PiP 模式下 `allowsBackgroundPlayback` 为 `false`，绝不触发 `vid=no`。
   - 后台通过 `AVSession` 切集时，工厂读取 `isPlayerAbilityBackground() && allowsBackgroundPlayback(...)` 决定新引擎是否以 `initialBackgroundAudioOnly = true` 启动。
3. `SettingsContent.ets` & `PlaybackSettingsPage.ets`：
   - `SettingsContent.ets` 同步 `mpvGpuBackend` 的 `@State`、`syncFromSettings()` 与 `emit()`。
   - `PlaybackSettingsPage.ets`：
     - 「后台继续播放」解除仅 AVPlayer 限制（AVPlayer / MPV 均启用，移除 `'仅 AVPlayer 支持'` 禁用文案）。
     - 在 MPV 解码方式附近新增「MPV 渲染后端」`SelectRow`（`OpenGL（默认）` / `Vulkan（实验）`）。
4. `PlayerOverlay.ets`：
   - 渲染性能浮层（若已显示解码/帧率信息）增加当前渲染后端展示（`OpenGL` / `Vulkan`）。

### 任务 3：契约脚本更新、新增校验与全量静态检查
**涉及文件**：
- `scripts/verify-background-playback.mjs`
- `scripts/verify-player-contract.mjs`
- `scripts/verify-t6-playback.mjs`
- `scripts/verify-prefs-v2.mjs`
- `scripts/verify-mpv-batch2.mjs`（新增）

**验收标准**：
- 全量 `scripts/verify-*.mjs` 通过。
- `node scripts/verify-hash-audit.mjs` 检查通过。

### 任务 4：主会话审查 diff + 构建 API 26 Debug HAP 与自动真机安装
- 主会话审查全部 diff 后，派施工子代理运行 API 26 `assembleHap` 构建并自动 `hdc list targets` / `hdc install -r`。

---

## 真机首轮反馈修订（2026-12-22）

针对真机首轮实测反馈（1. Vulkan 开补帧/滤镜较 OpenGL 卡顿；2. MPV 后台播控手动切集卡在加载中；3. 性能浮窗增加 CPU/GPU 性能占用），追加以下 3 项改动：

### 修订 A：MPV 后台切集修复（方案 A）
- 根因：`@mpv-ohos/mpv-arkts` 的 `config.onReady()` 仅在 `onSurfaceCreated` 时触发，而 `new Player(config)` 构造内已同步完成 `native.initialize()`；后台切集新建实例时无 Surface 导致 `mpvReady` 永为 `false`，`tryOpen()` 被提前短路。
- 修复：在 `MpvPlayerEngine.ets` 中抽取幂等的 `markMpvReady()`；当 `initialBackgroundAudioOnly === true` 时构造完 `SurfaceAwareMpvPlayer` 后立即调用 `markMpvReady()`（置 `mpvReady = true`、`applyNetworkBuffer`、下发 `vid='no'`）；`setBackgroundAudioOnly(true)` 时若尚未 `mpvReady` 也调用 `markMpvReady()`；回前台触发 `onSurfaceCreated` 时 `config.onReady` 幂等跳过，并由 `surfaceAttachedListener` 恢复 `vid='auto'`。

### 修订 B：Shader 磁盘缓存 + Vulkan 移动端调优
- 新增私有内部配置准备辅助 `MpvConfigFiles.ets`（不向用户暴露自由 `mpv.conf`）：
  - 在应用 `cacheDir/mpv-config` 写入受控 `mpv.conf`，并创建 `cacheDir/mpv-shader-cache` 目录。
  - 公共项：`gpu-shader-cache=yes`、`gpu-shader-cache-dir=<cacheDir>/mpv-shader-cache`。
  - Vulkan（`ohosvk`）专属项：`vulkan-async-compute=no`、`vulkan-async-transfer=no`、`swapchain-depth=3`、`fbo-format=rgb10_a2`（兼顾 10-bit HDR 与减半显存带宽）。
- `MpvPlayerEngine.ets` 接受可选 `configDir?: string` 传给 `PlayerConfig.configDir`；`DefaultPlayerEngineFactory` / `PlayerRuntime` / `PlayerPage` 透传该目录。

### 修订 C：性能浮窗真实系统资源监控
- 新增 `SystemPerfMonitor.ets`（基于 `@kit.PerformanceAnalysisKit` 的 `hidebug`，零新增权限）：
  - 使用 `@Concurrent` + `taskpool.execute` 在后台线程采样 `hidebug.getCpuUsage()`（应用 CPU %）、`hidebug.getSystemCpuUsage()`（系统 CPU %）与 `hidebug.getRssInfo()`（进程内存 RSS MB）。
  - 异步调用 `hidebug.getGraphicsMemory()` 获取应用 GPU 显存（`gl + graph`，MB）。
  - 注意：HarmonyOS 公开应用 SDK 不提供 GPU 占用率百分比，遵循「只展示真实数据」原则，明确标注为 `显存 XX MB` 而非伪造 GPU %。
- `PlayerOverlay.ets` 渲染性能浮窗中新增一行展示 `CPU 应用 XX% · 系统 YY%` 与 `显存 ZZ MB · 内存 WW MB`（防重入采样，不阻塞主线程）。
