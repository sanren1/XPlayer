# MPV 引擎能力升级第三批实施计划

日期：2026-12-22  
对应设计：`docs/design/2026-12-22-mpv-capabilities-batch3-design.md`  
执行方式：主会话派工与审查，施工子代理（`Gemini Helium`）分任务串行实现；构建仅在单任务中执行。

---

## 任务拆解

### 任务 1：下载并核验 MIT 着色器 + 登记 `THIRD_PARTY_NOTICES.md`
**涉及文件**：
- `entry/src/main/resources/rawfile/shaders/extra/ArtCNN_C4F16.glsl`（新增，上游 `Artoriuz/ArtCNN`，MIT）
- `entry/src/main/resources/rawfile/shaders/extra/CAS-scaled.glsl`（新增，上游 `AMD FidelityFX CAS` mpv GLSL 移植，MIT）
- `THIRD_PARTY_NOTICES.md`（登记两款着色器来源、版本/提交、许可证与 SHA-256）

### 任务 2：偏好模型、着色器管理、字幕字体管理与 MPV 引擎层
**涉及文件**：
- `entry/src/main/ets/data/PreferencesModel.ts`：
  - `Anime4kPreset` 扩展为 `'off' | 'fast' | 'quality' | 'artcnn' | 'cas'`（保留原偏好键名 `anime4kPreset` 保持 schema v2 向后兼容）。
  - 新增 `subtitleFontName?: string`（默认 `''`）、`subtitleCustomFontFile?: string`（默认 `''`）。
- `entry/src/main/ets/player/Anime4kShaderManager.ts` & `Anime4kShaderFiles.ets`：
  - 为 `'artcnn'` 映射 `['extra/ArtCNN_C4F16.glsl']`，为 `'cas'` 映射 `['extra/CAS-scaled.glsl']`；更新 `anime4kLabel()` 返回简短中文标签（`关闭` / `Anime4K 快速` / `Anime4K 高清` / `ArtCNN 轻量` / `CAS 锐化`）。
  - `Anime4kShaderFiles.ets` 支持从 `rawfile/shaders/` 下对应路径释放并缓存 `extra/ArtCNN_C4F16.glsl` 与 `extra/CAS-scaled.glsl`。
- `entry/src/main/ets/player/SubtitleFontFiles.ets`（新增）：
  - 管理应用私有 `filesDir/fonts/` 目录：从 `DocumentViewPicker` 选中的 URI/fd 复制单个 `.ttf`/`.otf`/`.ttc` 字体文件并清理旧导入文件，提供清除恢复默认与路径查询方法。
- `entry/src/main/ets/player/MpvPlayerEngine.ets`：
  - `tryOpen()` 提交 `player.open(...)` 前根据来源自动设置 `hr-seek`：本地源（`this.source.fd !== undefined || !/^https?:\/\//i.test(uri)`）→ `'yes'`，网络流 → `'no'`。
- `entry/src/main/ets/player/MpvTrackSubtitlePort.ets`：
  - 移除无效的 CPU `vf=hflip/vflip` 下发（画面镜像改由 `PlayerPage.ets` 的 `XComponent` GPU 合成 `.scale` 实现）。
  - 新增原生管线缩放/裁边方法：`setVideoAspectMode(mode: VideoAspectMode)`（`fit -> panscan=0`, `wide -> panscan=0.5`, `fill -> panscan=1`）、`setVideoZoomPan(zoomScale: number, panXNorm: number, panYNorm: number)`（写 `video-zoom` / `video-pan-x` / `video-pan-y`）、`resetVideoZoomPan()`，并纳入 `attachPlayer()` 与 `reapplyEnhancements()`。
  - 新增 `seekSubtitleLine(delta: -1 | 1): boolean`（`command(['sub-seek', String(delta)])`）。
  - 在 `applySubtitleStyle()` 与 `setSubtitleFont(fontsDir: string, fontName: string)` 中支持 `sub-fonts-dir` 与 `sub-font`（默认恢复 `'HarmonyOS Sans'` 与 `''`）。

### 任务 3：镜像修复、原生管线缩放与播放页/设置页 UI 接线
**涉及文件**：
- `entry/src/main/ets/pages/PlayerPage.ets`：
  - `XComponent` `.scale` 接入水平/垂直镜像符号（`videoMirror === 'horizontal' ? -1 : 1`、`videoMirror === 'vertical' ? -1 : 1`），且当 `engineId === 'mpv'` 时缩放与平移走 `trackCommandPort` 原生属性（`XComponent` 不再做 `videoScale * zoomScale` 和 `panX/panY` 放大平移，仅留镜像符号）；AVPlayer 保留原 `XComponent` 缩放平移 + 叠加镜像符号。
  - 切集、重置缩放与进 PiP 时同步复位 MPV 原生缩放与镜像状态。
  - 接入 `seekSubtitleLine(-1 | 1)`、选择自定义字体文件（`DocumentViewPicker` 复制至 `filesDir/fonts/`）与恢复默认字体。
- `entry/src/main/ets/components/player/PlayerOverlay.ets` & `PlayerAnchorMenus.ets`：
  - `PlayerEnhanceMenu`：更新画质增强预设为 5 选 1（`关闭` / `Anime4K 快速` / `Anime4K 高清` / `ArtCNN 轻量` / `CAS 锐化`），紧凑 2 行排布不截断。
  - `more-picture`：镜像选项对 AVPlayer 与 MPV 均可用（或保持简洁一致）。
  - `more-tools`：逐帧下方（MPV 下）新增「字幕（上一句 / 下一句）」两枚胶囊按钮。
  - `subtitle-style`：新增「字幕字体（默认 / 自定义文件名）」选择导入与「恢复默认」按钮。
- `entry/src/main/ets/components/settings/SettingsContent.ets`、`PictureSettingsPage.ets`、字幕设置页：
  - 同步新偏好字段与 5 档画质增强选项；字幕设置页支持查看/导入/清除自定义字幕字体。

### 任务 4：契约脚本更新、新增校验与主会话审查 diff
- 同步更新 `verify-mpv-capabilities.mjs`、`verify-player-v4-tools.mjs`、`verify-prefs-v2.mjs` 等受影响脚本，新增 `scripts/verify-mpv-batch3.mjs`。
- 运行全量 `scripts/verify-*.mjs` 与 `node scripts/verify-hash-audit.mjs`（不擅自改哈希基线）。

### 任务 5：构建 API 26 Debug HAP 与自动真机推送安装
- 主会话审查全部 diff 后，派施工子代理运行 API 26 `assembleHap` 构建并自动 `hdc install -r`。
