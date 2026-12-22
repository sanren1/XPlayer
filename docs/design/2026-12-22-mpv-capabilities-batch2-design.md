# MPV 引擎能力升级第二批设计（Vulkan 渲染后端 + MPV 后台播放与切集）

日期：2026-12-22  
状态：已批准（2026-12-22）  
前置提交：`22d822a`（第一批画质与声音菜单补完，真机验收通过）

---

## 1. 目标

第二批聚焦两个底层能力升级：
1. **Vulkan 渲染后端实验开关（`gpuContext: 'ohosvk'`）**：释放 `vo=gpu-next`（`libplacebo`）在鸿蒙平板上的 Vulkan 渲染管线，供真机对比 OpenGL/EGL（`'ohos'`）与 Vulkan（`'ohosvk'`）的帧率、功耗、HDR 与超分表现。
2. **打通 MPV 后台播放与后台系统播控切集**：解决 `plan.md` F6 记录的「MPV 在后台从系统播控切集后停在打开阶段」根因，解除后台播放仅限 AVPlayer 的限制。

---

## 2. 设计 A：Vulkan 渲染后端实验开关（`ohosvk`）

### 2.1 根因与约束
- `@mpv-ohos/mpv-arkts` 的 `PlayerConfig.gpuContext` 为构造期 `readonly` 参数，支持 `'ohos'`（OpenGL/EGL）与 `'ohosvk'`（Vulkan），不支持运行中热切换。
- `libmpv.so` 已动态链接 `libvulkan.so`，无需重新编译原生库。

### 2.2 方案设计
1. **偏好模型（`PreferencesModel.ts`）**：
   - 新增类型与常量：`export type MpvGpuBackend = 'opengl' | 'vulkan';`、`MPV_GPU_BACKENDS`。
   - `AppPreferences` 新增可选字段 `mpvGpuBackend?: MpvGpuBackend`（默认 `'opengl'`，保持旧行为 100% 兼容）。
   - 新增映射辅助：`mpvGpuContextValue(backend?: MpvGpuBackend): 'ohos' | 'ohosvk'`。
   - 同步更新 `DEFAULT_PREFERENCES`、`isValidPreferences`、`encodePreferences`、`decodePreferences`、`PreferencesPatch`、`withPreferences` 及 `SettingsContent.ets`。
2. **引擎注入（`MpvPlayerEngine.ets` + `DefaultPlayerEngineFactory.ets`）**：
   - `MpvPlayerEngine` 构造函数新增可选参数 `gpuContext: 'ohos' | 'ohosvk' = 'ohos'`，透传给 `PlayerConfig.gpuContext`。
   - `DefaultPlayerEngineFactory` 读取当前偏好中的 `mpvGpuBackend` 并传入 `new MpvPlayerEngine(...)`（每次打开媒体或切换引擎新建 `MpvPlayerEngine` 时自动生效）。
3. **UI 入口与可观测性**：
   - 仅放设置页「播放」分组（`PlaybackSettingsPage.ets`，MPV 解码方式下方）：**MPV 渲染后端**（`OpenGL（默认）` / `Vulkan（实验）`），不放播放页菜单，避免误解为热切换。
   - 在渲染性能浮层（`MpvRenderStats` / `PlayerOverlay`）或播放信息中显示当前使用的渲染后端（`OpenGL` / `Vulkan`），便于真机实测比对。

---

## 3. 设计 B：`vid=no` 方案打通 MPV 后台播放与切集

### 3.1 F6 卡死根因
真机问题「MPV 从系统播控切集后停在打开阶段」的精确代码根因：
1. 后台通过 `AVSession` 触发上一集/下一集 → `PlayerController.openResolvedMedia()` 先销毁旧 `MpvPlayerEngine`，再 `new MpvPlayerEngine(...)`（`nativeSurfaceAttached === false`），然后 `await engine.open(source)`。
2. 应用在后台时 `XComponent` 不可见，不会触发 `onSurfaceCreated`，因此新实例的 `hasNativeSurfaceAttached()` 始终为 `false`。
3. `MpvPlayerEngine.tryOpen()` 在 `!this.player.hasNativeSurfaceAttached()` 时直接 `return`，导致 `pendingOpenResolve` 永久挂起，播放状态停死在 `opening`。

### 3.2 方案设计
借鉴 **mpv-android / mpvKt** 的纯音频后台模式，分三条路径闭环处理：

1. **解除仅限 AVPlayer 的限制**：
   - `PlayerUiModel.ts`：`supportsBackgroundPlayback(engineId)` 改为 `engineId === 'avplayer' || engineId === 'mpv'`。
   - `PlaybackSettingsPage.ets`：「后台继续播放」开关对 AVPlayer 与 MPV 均可用，移除「仅 AVPlayer 支持」的禁用限制。

2. **MPV 后台音频模式（`vid=no`）与生命周期联动**：
   - 在 `MpvPlayerEngine` 中新增后台音频状态 `private backgroundAudioOnly: boolean = false` 与 `private pendingRestoreVideo: boolean = false`，并提供 `setBackgroundAudioOnly(enabled: boolean): void`（同时扩展 `PlayerEngine` 可选方法或专用回调，由 `PlayerPage` / `PlayerController` 在应用前后台切换时通知）。
   - **退后台（`EntryAbility.onBackground` → `setPlayerAbilityBackground(true)`）**：
     - 若当前为 MPV 且允许后台播放（`allowsBackgroundPlayback(state)`），调用 `setBackgroundAudioOnly(true)`：通过 `player.native.setProperty('vid', 'no')` 关闭视频解码与渲染，仅保留音频解码与 `AVSession` 后台长时任务（`audioPlayback`），降低功耗并脱离 Surface 依赖。
   - **后台切集打开新媒体**：
     - 创建新 `MpvPlayerEngine` 时若 `isPlayerAbilityBackground() && allowsBackgroundPlayback`，初始 `backgroundAudioOnly = true`。
     - `onReady` 回调中，若 `this.backgroundAudioOnly` 为真，先下发 `player.native.setProperty('vid', 'no')`。
     - `tryOpen()` 放行条件改为：`const surfaceReady: boolean = this.player.hasNativeSurfaceAttached() || this.backgroundAudioOnly;`——前台依然严格等待 Surface 挂载，后台纯音频模式无需 Surface 即可直接 `player.open(...)`，彻底消除卡在 `opening` 的问题。
   - **回前台（`EntryAbility.onForeground` → `setPlayerAbilityBackground(false)`）**：
     - 通知当前 `MpvPlayerEngine` 调用 `setBackgroundAudioOnly(false)`：
       - 若 `hasNativeSurfaceAttached()` 已就绪，立即执行 `restoreVideoOutput()`：下发 `player.native.setProperty('vid', 'auto')`（若需要刷新画面则同步当前进度或等待 `VIDEO_RECONFIG`）。
       - 若 Surface 尚未重建，标记 `pendingRestoreVideo = true`，在 `onSurfaceCreated` 回调触发时立即执行 `restoreVideoOutput()`。

3. **异常与边界保护**：
   - 若关闭了「后台继续播放」开关，MPV 保持原有前台行为不变（不启用 `vid=no` 后台放行）。
   - 画中画（PiP）模式下 `allowsBackgroundPlayback` 仍为 `false`（`!this.pipRequested`），不进入 `vid=no`，避免画中画黑屏。
   - 切集或停止后，若 `release()` 被调用，仍按现有 `waitForNativeSurfaceDetach` 与 `destroy()` 正常释放（无 Surface 时 `waitForNativeSurfaceDetach` 立即返回 `true`）。

---

## 4. 涉及文件与契约脚本

### 产品代码
- `entry/src/main/ets/data/PreferencesModel.ts`
- `entry/src/main/ets/player/PlayerUiModel.ts`
- `entry/src/main/ets/player/PlayerEngine.ts`（按需增加可选 `setBackgroundAudioOnly?(enabled: boolean): void`）
- `entry/src/main/ets/player/MpvPlayerEngine.ets`
- `entry/src/main/ets/player/DefaultPlayerEngineFactory.ets`
- `entry/src/main/ets/player/PlayerAvSessionAdapter.ets`（前后台状态变化回调给当前页面/引擎）
- `entry/src/main/ets/pages/PlayerPage.ets`
- `entry/src/main/ets/components/settings/SettingsContent.ets`
- `entry/src/main/ets/components/settings/pages/PlaybackSettingsPage.ets`

### 契约检查脚本
- `scripts/verify-background-playback.mjs`：更新 `supportsBackgroundPlayback('mpv') === true` 及 MPV 后台音频模式契约断言。
- `scripts/verify-player-contract.mjs`：将 `gpuContext: 'ohos'` 静态字面量断言更新为支持 `'ohos' | 'ohosvk'` 且默认 `'ohos'`。
- `scripts/verify-t6-playback.mjs`：同步适配 `tryOpen()` 的 `surfaceReady` 条件（保留前台必须等待 `hasNativeSurfaceAttached()` 的不变量）。
- `scripts/verify-prefs-v2.mjs`：补入 `mpvGpuBackend` 字段。
- 新增 `scripts/verify-mpv-batch2.mjs`：验证 `mpvGpuBackend` 偏好往返、Vulkan 映射、MPV 后台 `vid=no` 与回前台 `vid=auto` 恢复及 PiP 隔离。

---

## 5. 真机验收清单

1. **Vulkan 后端**：在设置页切换为「Vulkan（实验）」，重开 1080p/4K/HDR 与 Anime4K 影片，核验能正常出画、无闪退，并通过渲染性能浮层对比 OpenGL 与 Vulkan 的帧率与丢帧。
2. **MPV 后台播放**：开启「后台继续播放」，MPV 播放中退到桌面及熄屏，确认持续出声、无黑屏崩溃。
3. **MPV 后台系统播控切集**：在桌面/锁屏播控中点击「下一集 / 上一集」，确认能直接切集并出声（不再卡在打开阶段）。
4. **回前台恢复画面**：后台播放或后台切集后返回应用，确认视频画面与声音同步恢复正常；画中画模式不受影响。
