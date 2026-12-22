# MPV 引擎能力升级设计（分批路线 + 第一批详设）

日期：2026-12-22  
状态：已批准（2026-12-22）  
适用范围：XPlayer HarmonyOS（`dev.xplayer.ohos`，HarmonyOS 6.1 / API 26，arm64 平板）

---

## 1. 背景与总体路线

当前应用通过 `@mpv-ohos/mpv-arkts@1.0.0` 已内嵌 `mpv v0.41.0-dev`、`FFmpeg n8.0`（`ohcodec` + `dav1d`）、`libplacebo v7.360.1`、`libass 0.17.4`、`dovi_tool`、`Little CMS` 并链接 `libvulkan.so`，但 ArkTS 层仅使用了其中少量能力。

遵循本项目的产品边界（鸿蒙原生风格、简洁短文案、不提供自由 `mpv.conf` / Lua / 外部任意 Shader 导入、所有偏好经 `withPreferences` 读写），整体升级分三批推进，**一次只落地一个里程碑**：

| 批次 | 主题 | 核心内容 | 风险与验证 |
|---|---|---|---|
| **第一批（本设计详述）** | 画质与声音菜单补完 | 去色带（Deband）、去交错、HDR 色调映射、画面色彩/旋转/镜像、音效模式与声道下混、截图含字幕 | 零原生改动，直接调用现有 `libmpv` 属性/命令 |
| **第二批（后续单独立项）** | 底层渲染与后台攻坚 | `gpuContext: 'ohosvk'`（Vulkan）实验开关真机压测；`vid=no` 方案打通 MPV 后台播放与切集 | 涉及渲染后端与生命周期，需真机长稳验证 |
| **第三批（后续单独立项）** | 原生缩放与字幕精修 | `panscan`/`video-zoom` 下沉至 MPV 渲染管线；字幕按句跳转（`sub-seek`）、自定义字体目录、本地/网络 `hr-seek` 分流 | 涉及播放页手势与渲染坐标系改造 |

---

## 2. 第一批详细设计

### 2.1 设计原则

1. **引擎隔离**：所有新增 MPV 专属项仅在 `engineId === 'mpv'` 时显示；AVPlayer 下自动隐藏，不展示无效开关。
2. **克制的控件与短文案**：不堆砌极客参数；将「人声增强」与「均衡器」合并为单一「音效模式」预设；将低频项（如倍速保调）放设置页，不挤占播放页弹出菜单。
3. **单一属性写入点**：
   - `af` 滤镜由 `MpvTrackSubtitlePort` 内统一函数 `buildAudioFilterChain()` 拼接后一次写入，禁止多处覆写。
   - `vf` 滤镜由 `buildVideoFilterChain()` 统一拼接后一次写入。
4. **生命周期重放**：所有生效中的 MPV 增强/画面/声音状态均纳入 `attachPlayer()` 与 `reapplyEnhancements()`，保证切换引擎或加载新文件后状态不丢失。

---

### 2.2 能力与 MPV 属性映射

#### A. 画质增强与画面控制

| 能力 | 选项值 | 默认值 | MPV 属性映射 | 生效与持久化策略 | UI 入口 |
|---|---|---|---|---|---|
| **去色带（Deband）** | `off` / `low` / `high` | `off` | `off`：`deband=no`<br>`low`：`deband=yes`, `deband-iterations=1`, `deband-threshold=32`, `deband-range=16`, `deband-grain=16`<br>`high`：`deband=yes`, `deband-iterations=2`, `deband-threshold=48`, `deband-range=16`, `deband-grain=24` | 全局偏好 + 受 `enhanceSessionOnly` 控制 | 播放页 `PlayerEnhanceMenu`（与 Anime4K、补帧并列）+ 设置页「画面与声音」 |
| **HDR 色调映射** | `auto` / `spline` / `bt.2446a` / `bt.2390` / `reinhard` | `auto` | `tone-mapping=<value>`（保持 `hdr-compute-peak=auto`） | 全局偏好 | 播放页 `more-picture` + 设置页「画面与声音」 |
| **去交错** | `auto` / `yes` / `no` | `auto` | `deinterlace=<value>` | 全局偏好 | 播放页 `more-picture` + 设置页「画面与声音」 |
| **画面旋转** | `0` / `90` / `180` / `270` | `0` | `video-rotate=<deg>` | **仅当前会话**（切集/关闭重置为 0） | 播放页 `more-picture`（单按钮每次 +90° 循环，显示当前角度） |
| **画面镜像** | `none` / `horizontal` / `vertical` | `none` | `vf` 统一写入：`''` / `'hflip'` / `'vflip'` | **仅当前会话**（切集/关闭重置） | 播放页 `more-picture`（3 档胶囊分段） |
| **色彩调节** | 亮度 / 对比度 / 饱和度 / 伽马：`-50` ~ `+50`（步进 1） | 全 `0` | `brightness` / `contrast` / `saturation` / `gamma` | **仅当前会话**（切集/关闭重置；提供一键「重置」） | 播放页 `more-picture` 底部「色彩调节」子页（新增 `PlayerMenuSubPage: 'more-color'`，保持 `more-picture` 紧凑不超长） |

#### B. 声音增强进阶

| 能力 | 选项值 | 默认值 | MPV 属性映射 | 生效与持久化策略 | UI 入口 |
|---|---|---|---|---|---|
| **音效模式** | `off`（原声） / `vocal`（人声） / `cinema`（影院） / `bass`（低音） | `off` | 与夜间模式（`dynaudnorm`）由 `buildAudioFilterChain()` 合并写入 `af`：<br>- `vocal`：`lavfi=[equalizer=f=300:t=q:w=1:g=-2,equalizer=f=1200:t=q:w=1.2:g=4,equalizer=f=3200:t=q:w=1.2:g=3]`<br>- `cinema`：`lavfi=[equalizer=f=80:t=q:w=1:g=3,equalizer=f=1200:t=q:w=1.2:g=2,equalizer=f=8000:t=q:w=1:g=2]`<br>- `bass`：`lavfi=[equalizer=f=70:t=q:w=1:g=5,equalizer=f=150:t=q:w=1:g=3]` | 全局偏好（与现有夜间模式、音量增强一致） | 播放页 `more-sound`（4 档胶囊分段）+ 设置页「画面与声音」 |
| **声道输出** | `auto`（自动） / `stereo`（立体声下混） | `auto` | `audio-channels` 设为 `'auto-safe'` 或 `'stereo'`；同时设置 `audio-normalize-downmix` 为 `'yes'`（仅 `stereo` 时开启，防下混破音或人声过小） | 全局偏好 | 播放页 `more-sound`（2 档胶囊分段）+ 设置页「画面与声音」 |
| **倍速保持音调** | `true` / `false` | `true` | `audio-pitch-correction` 设为 `'yes'` / `'no'` | 全局偏好 | 仅设置页「画面与声音 → 声音」（低频设置） |

> **实施前核验点**：需在真机确认 `libmpv.so` 内嵌的 `FFmpeg n8.0` 已编译 `equalizer` 音频滤镜（`lavfi=[equalizer=...]`）。若未编入该滤镜，降级检查 `anequalizer` / `firequalizer` / `superequalizer` 或 `bass`/`treble` 滤镜，不得静默失效。

#### C. 工具增强

| 能力 | 选项值 | 默认值 | MPV 命令/属性 | 生效与持久化策略 | UI 入口 |
|---|---|---|---|---|---|
| **截图含字幕** | `true` / `false` | `false` | `screenshot-to-file <tempPath> subtitles`（关时为 `video`） | 全局偏好 | 播放页 `more-tools` 中紧邻「截图」按钮上方/同组放置「截图含字幕」开关 |

---

### 2.3 数据模型与持久化变更

在 `entry/src/main/ets/data/PreferencesModel.ts` 中保持 `PREFERENCES_SCHEMA_VERSION = 2`（全部为可选字段，旧配置无损兼容），新增以下字段并同步更新 `DEFAULT_PREFERENCES`、`isValidPreferences`、`encodePreferences`、`decodePreferences`、`PreferencesPatch`、`withPreferences` 以及 `SettingsContent.ets` 的 `syncFromSettings` / `emit`：

```ts
export type DebandMode = 'off' | 'low' | 'high';
export type ToneMappingMode = 'auto' | 'spline' | 'bt.2446a' | 'bt.2390' | 'reinhard';
export type DeinterlaceMode = 'auto' | 'yes' | 'no';
export type AudioEffectPreset = 'off' | 'vocal' | 'cinema' | 'bass';
export type AudioChannelMode = 'auto' | 'stereo';

// AppPreferences 新增可选字段：
debandMode?: DebandMode;                  // 默认 'off'
toneMappingMode?: ToneMappingMode;        // 默认 'auto'
deinterlaceMode?: DeinterlaceMode;        // 默认 'auto'
audioEffectPreset?: AudioEffectPreset;    // 默认 'off'
audioChannelMode?: AudioChannelMode;      // 默认 'auto'
audioPitchCorrection?: boolean;           // 默认 true
screenshotIncludeSubtitles?: boolean;     // 默认 false
```

`PlayerUiModel.ts` 新增仅会话内使用的轻状态结构：
- `MpvVideoColor`: `{ brightness: number; contrast: number; saturation: number; gamma: number }`（默认全 `0`）
- `VideoMirrorMode`: `'none' | 'horizontal' | 'vertical'`
- `VideoRotateDeg`: `0 | 90 | 180 | 270`
- `PlayerMenuSubPage` 增加 `'more-color'`。

---

### 2.4 涉及文件清单

1. **模型与偏好**：
   - `entry/src/main/ets/data/PreferencesModel.ts`
   - `entry/src/main/ets/player/PlayerUiModel.ts`
2. **MPV 引擎端口**：
   - `entry/src/main/ets/player/MpvTrackSubtitlePort.ets`（统一 `buildAudioFilterChain()`、`buildVideoFilterChain()`、新增 Deband / ToneMapping / Deinterlace / 色彩 / 旋转 / 镜像 / 声道 / 倍速保调方法，扩展 `captureScreenshot(tempPath, includeSubtitles)`、`attachPlayer()` 与 `reapplyEnhancements()`）
3. **播放页与菜单**：
   - `entry/src/main/ets/pages/PlayerPage.ets`（状态接入、偏好同步、切集重置会话级画面参数、截图传参）
   - `entry/src/main/ets/components/player/PlayerOverlay.ets`（透传状态与回调）
   - `entry/src/main/ets/components/player/PlayerAnchorMenus.ets`（更新 `PlayerEnhanceMenu`、`more-picture`、新增 `more-color`、更新 `more-sound` 与 `more-tools`）
4. **设置页**：
   - `entry/src/main/ets/components/settings/SettingsContent.ets`
   - `entry/src/main/ets/components/settings/PictureSettingsPage.ets`
5. **契约检查脚本（同步更新 + 新增）**：
   - `scripts/verify-volume-boost.mjs`：更新 `af` 写入点断言，保留「全文件仅一处写 `'af'`」的不变量，适配 `buildAudioFilterChain()`。
   - `scripts/verify-t6-playback.mjs`：将原先写死 `tone-mapping` 为 `'auto'` 与禁止 `audio-channels` 设为 `'stereo'` 的旧断言更新为新契约（默认 `'auto'` / `'auto-safe'`，仅用户选择时下发对应值，`audio-spdif` 仍保持 `''`）。
   - `scripts/verify-player-v4-tools.mjs`：适配 `more-tools` 中新增的「截图含字幕」开关，保留原有 A-B 循环/逐帧/截图不变量。
   - 新增 `scripts/verify-mpv-capabilities.mjs`：验证本批所有偏好往返编码/解码、属性写入点、会话重置及引擎隔离。

---

### 2.5 验证与验收计划

1. **静态契约与哈希审计**：
   - 全量运行 `scripts/verify-*.mjs` 全部通过。
   - 运行 `node scripts/verify-hash-audit.mjs`，审阅后仅更新有意改动的基线。
2. **编译与真机安装**：
   - 运行 API 26 Debug `assembleHap` 构建并签名；若连接 MatePad Pro 则自动 `hdc install -r`。
3. **真机验收清单（由用户实机确认）**：
   - 暗场/动画片源切换 Deband `off`/`low`/`high`，观察色带平滑效果与帧率（渲染统计浮层无明显掉帧）。
   - HDR 片源切换 Tone Mapping 算法（`auto`/`spline`/`bt.2446a`/`reinhard`），确认画面实时响应且无崩溃。
   - 切换画面旋转 90°/180°/270°、水平/垂直镜像及色彩滑块调节与重置，切下一集后自动复位。
   - 多声道片源切换音效模式（`vocal`/`cinema`/`bass`）及叠加夜间模式，确认出声正常（验证 `lavfi` `equalizer` 滤镜在包内生效）且切换声道输出无报错。
   - 打开/关闭「截图含字幕」分别截图，确认导出 PNG 是否包含当前显示字幕。
   - 切换回 AVPlayer，确认所有 MPV 专属项均已隐藏。
