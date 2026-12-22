# MPV 引擎能力升级第一批实施计划

日期：2026-12-22  
对应设计：`docs/design/2026-12-22-mpv-capabilities-upgrade-design.md`  
执行方式：主会话派工与审查，施工子代理（`Gemini Helium`）分任务串行实现；构建仅在单任务中执行。

---

## 任务拆解

### 任务 1：偏好模型、UI 状态模型与 MPV 引擎端口
**涉及文件**：
- `entry/src/main/ets/data/PreferencesModel.ts`
- `entry/src/main/ets/player/PlayerUiModel.ts`
- `entry/src/main/ets/player/MpvTrackSubtitlePort.ets`

**改动要点**：
1. `PreferencesModel.ts`：
   - 定义类型与选项常量：`DebandMode`（`off/low/high`）、`ToneMappingMode`（`auto/spline/bt.2446a/bt.2390/reinhard`）、`DeinterlaceMode`（`auto/yes/no`）、`AudioEffectPreset`（`off/vocal/cinema/bass`）、`AudioChannelMode`（`auto/stereo`）。
   - 在 `AppPreferences`、`DEFAULT_PREFERENCES`、`isValidPreferences`、`encodePreferences`、`decodePreferences`、`PreferencesPatch`、`withPreferences` 中完整接入 7 个可选字段：`debandMode`、`toneMappingMode`、`deinterlaceMode`、`audioEffectPreset`、`audioChannelMode`、`audioPitchCorrection`、`screenshotIncludeSubtitles`。
2. `PlayerUiModel.ts`：
   - 新增 `MpvVideoColor`、`DEFAULT_MPV_VIDEO_COLOR`、`VideoMirrorMode`、`VideoRotateDeg`。
   - `PlayerMenuSubPage` 增加 `'more-color'`。
   - 扩展 `MpvPlaybackAudio`（或保留兼容性并新增字段）：加入 `effectPreset: AudioEffectPreset`、`channelMode: AudioChannelMode`、`pitchCorrection: boolean`。
3. `MpvTrackSubtitlePort.ets`：
   - 新增统一滤镜构建函数 `buildAudioFilterChain(nightMode, effectPreset)`，确保全文件仅此一处写入 `'af'`。
   - 新增统一视频滤镜构建函数 `buildVideoFilterChain(mirror)`，确保全文件仅此一处写入 `'vf'`。
   - 新增并持久化/暂存状态：`pendingDeband`、`pendingToneMapping`、`pendingDeinterlace`、`videoColor`、`videoRotate`、`videoMirror`。
   - 提供 setter：`setDeband`、`setToneMapping`、`setDeinterlace`、`setVideoColor`、`resetVideoColor`、`setVideoRotate`、`setVideoMirror`、`resetSessionVideoTransforms`、`setAudioEffectPreset`、`setAudioChannelMode`、`setAudioPitchCorrection`。
   - 更新 `attachPlayer()`：初始化 `tone-mapping` 使用当前 `pendingToneMapping`，`hdr-compute-peak` 保持 `'auto'`，`audio-spdif` 保持 `''`；同步重放所有增强与声音设置。
   - 更新 `reapplyEnhancements()`：补齐 Deband、ToneMapping、Deinterlace、视频变换（旋转/镜像/色彩）与声音配置重放。
   - 扩展 `captureScreenshot(tempPath: string, includeSubtitles: boolean = false): boolean`，按参数传 `'subtitles'` 或 `'video'`。

### 任务 2：播放页、锚点菜单与设置页 UI 接线
**涉及文件**：
- `entry/src/main/ets/pages/PlayerPage.ets`
- `entry/src/main/ets/components/player/PlayerOverlay.ets`
- `entry/src/main/ets/components/player/PlayerAnchorMenus.ets`
- `entry/src/main/ets/components/settings/SettingsContent.ets`
- `entry/src/main/ets/components/settings/PictureSettingsPage.ets`

**改动要点**：
1. `PlayerPage.ets`：
   - 维护状态：`debandMode`、`toneMappingMode`、`deinterlaceMode`、`videoColor`、`videoRotate`、`videoMirror`、`audioEffectPreset`、`audioChannelMode`、`audioPitchCorrection`、`screenshotIncludeSubtitles`。
   - 切集/加载新媒体时调用 `resetSessionVideoTransforms()`，确保旋转、镜像、色彩仅当前会话有效；`debandMode` 遵循 `enhanceSessionOnly`；其余偏好经 `withPreferences` 持久化。
   - `saveScreenshot()` 传入 `this.screenshotIncludeSubtitles`。
2. `PlayerOverlay.ets` & `PlayerAnchorMenus.ets`：
   - `PlayerEnhanceMenu`：MPV 下增加「去色带」3 档胶囊分段（关闭 / 轻度 / 强力）。
   - `more-picture`：MPV 下增加「色调映射」、「去交错」、「旋转（当前角度）」、「镜像（无/水平/垂直）」以及跳转「色彩调节」子页入口（`more-color`）。
   - 新增 `more-color` 子页：亮度 / 对比度 / 饱和度 / 伽马 4 条滑块（-50~+50）+ 顶部/底部「重置」按钮。
   - `more-sound`：在音量增强与夜间模式外，增加「音效模式（原声/人声/影院/低音）」与「声道输出（自动/立体声）」。
   - `more-tools`：MPV 下在截图项旁增加「截图含字幕」`Toggle` 开关。
   - 严格保持 AVPlayer 下隐藏所有 MPV 专属项；保持鸿蒙原生风格、极简短文案、无多余说明文字。
3. `SettingsContent.ets` & `PictureSettingsPage.ets`：
   - 同步 7 个新偏好的 `@State`、`syncFromSettings()` 与 `emit()`。
   - `PictureSettingsPage.ets`：
     - 画质增强区（MPV）新增：去色带、HDR 色调映射、去交错。
     - 声音区（MPV）新增：音效模式、声道输出、倍速保持音调。

### 任务 3：契约脚本更新、新增校验与哈希审计检查
**涉及文件**：
- `scripts/verify-volume-boost.mjs`
- `scripts/verify-t6-playback.mjs`
- `scripts/verify-player-v4-tools.mjs`
- `scripts/verify-mpv-capabilities.mjs`（新增）
- `scripts/verify-hash-audit.mjs`（仅在主会话审阅差异后按需更新基线）

**验收标准**：
- 全量 `scripts/verify-*.mjs` 通过。
- `node scripts/verify-hash-audit.mjs` 检查通过。

### 任务 4：构建 API 26 Debug HAP 与自动真机检测安装
- 运行标准 DevEco Node + `hvigorw.js assembleHap` 构建签名调试包。
- 自动执行 `hdc list targets`，若检测到连接设备则 `hdc install -r entry/build/default/outputs/default/entry-default-signed.hap`，否则明确报告跳过。
