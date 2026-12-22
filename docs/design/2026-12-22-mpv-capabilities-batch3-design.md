# MPV 引擎能力升级第三批设计（画面镜像修复 + 原生管线缩放 + 字幕进阶 + `hr-seek` 分流）

日期：2026-12-22  
状态：已批准（2026-12-22，含 ArtCNN_C4F16 + CAS 锐化）  
前置提交：`805463a`（第二批 Vulkan 后端、MPV 后台复用切集与性能浮窗，真机验收通过）

---

## 1. 目标

第三批围绕**画面变换真实生效、渲染像素密度保真、字幕交互效率与网络拖动流畅度**展开，共 4 项核心内容：

1. **修复画面镜像失效**：解决 `ohcodec` 零拷贝硬解下 `vf=hflip/vflip` 不生效的问题。
2. **MPV 原生渲染管线缩放与裁边（`panscan` / `video-zoom` / `video-pan-x/y`）**：放大与裁边时保持屏幕原生像素密度，避免画面和字幕发糊。
3. **字幕按句跳转（`sub-seek`）与自定义字幕字体（`sub-font` / `sub-fonts-dir`）**。
4. **本地 vs 网络 `hr-seek` 自动分流**：本地精准跳转、网络关键帧快速拖动。
5. **内置超分/锐化预设扩展（`ArtCNN_C4F16` + `AMD FidelityFX CAS`）**：均采用 MIT 协议，在现有「画质增强」单选预设中新增 `ArtCNN 轻量`（二次元自然超分）与 `CAS 锐化`（写实电影清晰度增强），与现有 `关闭 / Anime4K 快速 / Anime4K 高清` 组成 5 选 1 互斥项。

---

## 2. 详细设计

### 2.1 修复画面镜像（GPU 合成翻转）

- **失效根因**：`libmpv.so` 中仅编入 `ohcodec`（无 `ohcodec-copy`），`vf=hflip/vflip` 为 FFmpeg CPU 软滤镜，无法处理零拷贝硬解帧，导致点击「水平 / 垂直」无视觉变化。
- **修复方案**：
  - 将画面镜像从 `MpvTrackSubtitlePort` 的 CPU `vf` 滤镜迁移到 `PlayerPage.ets` 的 `XComponent` GPU 合成 `.scale({ x, y })`：
    - `mirrorScaleX = this.videoMirror === 'horizontal' ? -1 : 1`
    - `mirrorScaleY = this.videoMirror === 'vertical' ? -1 : 1`
    - 叠加在现有缩放因子上（PiP 模式下保持 `1`）。
  - 移除 `MpvTrackSubtitlePort.ets` 中无效的 `vf=hflip/vflip` 下发（保留 `resetSessionVideoTransforms()` 复位于 `PlayerPage` 侧同步归零）。
  - 优点：零帧拷贝、零 CPU 开销、同时兼容 `ohcodec` 硬解 / 软解 / OpenGL / Vulkan，且可顺带对 AVPlayer 也开放水平/垂直镜像。

---

### 2.2 MPV 原生渲染管线缩放与裁边

- **现状局限**：当前 `fit / fill / wide` 比例切换与双指缩放/拖动均在 ArkUI `XComponent` 层放大平移，放大后字幕和线条会随 Surface 像素一起变糊。
- **方案设计**（仅 MPV 走原生管线，AVPlayer 保留现有 `XComponent` 变换）：
  - **比例模式（`aspectMode`）**：
    - `fit`：`panscan = 0`、`video-aspect-override = -1`
    - `fill`（去黑边铺满）：`panscan = 1`
    - `wide`（轻度裁边放大）：`panscan = 0.5`
  - **双指无极缩放与拖动**：
    - `video-zoom = Math.log2(clamp(zoomScale, 1, 4))`（mpv 的 `video-zoom` 为 2 的指数缩放，0 = 1×，1 = 2×，2 = 4×）。
    - `video-pan-x = clamp(panX / surfaceWidth, -1, 1)`、`video-pan-y = clamp(panY / surfaceHeight, -1, 1)`。
  - **渲染画布协同**：
    - 当 `engineId === 'mpv'` 时，`XComponent` 的 `.scale` 仅保留镜像符号（`mirrorScaleX` / `mirrorScaleY`），`.translate` 为 `0`，缩放和平移完全交由 MPV `gpu-next` 管线以原生分辨率重渲染（超分、去色带与字幕均保持清晰）。
    - 当 `engineId === 'avplayer'` 时，仍沿用 `this.videoScale * this.zoomScale` 与 `panX` / `panY`。
    - 切集、重置缩放或进入 PiP 时，MPV 同步复位 `panscan = 0`、`video-zoom = 0`、`video-pan-x = 0`、`video-pan-y = 0`。

---

### 2.3 字幕按句跳转与自定义字幕字体

#### A. 字幕按句跳转（`sub-seek`）
- **引擎能力**：`MpvTrackSubtitlePort` 新增 `seekSubtitleLine(delta: -1 | 1): boolean`，调用 `this.player.native.command(['sub-seek', String(delta)])`。
- **UI 入口**：`PlayerAnchorMenus.ets` 的 `more-tools` 子页（仅 MPV 显示），紧邻「逐帧（上一帧 / 下一帧）」新增一行「字幕（上一句 / 下一句）」两枚等分胶囊按钮，点击不关闭菜单，便于连续按句定位。

#### B. 自定义字幕字体（`sub-font` / `sub-fonts-dir`）
- **偏好模型（`PreferencesModel.ts`）**：
  - 新增可选字段：
    - `subtitleFontName?: string`（默认 `''`，空表示沿用默认 `HarmonyOS Sans`）
    - `subtitleCustomFontFile?: string`（应用私有 `filesDir/fonts/` 下的已导入字体文件名，默认 `''`）
- **导入机制（零新增权限）**：
  - 用户在 `subtitle-style` 子页或设置页「字幕」分组点击「选择字体文件」，通过系统 `DocumentViewPicker` 选择本地 `.ttf` / `.otf` / `.ttc` 字体文件，复制到应用私有 `filesDir/fonts/`（仅单个小字体文件，清理旧导入文件避免堆积），记录文件名并持久化。
  - 同步提供「恢复默认字体」操作（清空 `subtitleCustomFontFile` 与 `subtitleFontName`）。
- **MPV 下发**：
  - `MpvTrackSubtitlePort.applySubtitleStyle()` 与 `attachPlayer()`：
    - 存在自定义字体时设置 `sub-fonts-dir` 为 `${filesDir}/fonts`、`sub-font` 为对应字体名（或从系统预设字体如 `HarmonyOS Sans` / `HarmonyOS Sans SC` / 自定义字体切换）；恢复默认时置回 `'HarmonyOS Sans'` 与 `''`。
  - *真机核验点*：确认 `libass` + `fontconfig` 在导入自定义 `.ttf`/`.otf` 后可通过 `sub-fonts-dir` 立即刷新文本字幕渲染。

---

### 2.4 本地 vs 网络 `hr-seek` 自动分流

- **现状**：MPV 默认 `hr-seek` 对网络流（WebDAV / FTP / SMB / Jellyfin 代理）拖动时可能等待非关键帧精确解码，导致拖动卡顿。
- **方案**：在 `MpvPlayerEngine.tryOpen()` 提交 `player.open(...)` 之前，根据当前 `OpenedMediaSource` 判断来源：
  - 本地源（`this.source.fd !== undefined` 或 `!(/^https?:\/\//i.test(uri))`）：下发 `hr-seek = 'yes'`（精准定位，配合片头跳过、A-B 循环与逐句跳转）。
  - 网络源（`http://` / `https://` 代理或直链）：下发 `hr-seek = 'no'`（关键帧快速落点，降低缓冲延迟）。
  - 无需额外 UI 开关，自动生效。

---

## 3. 涉及文件与契约脚本

### 产品代码
- `entry/src/main/ets/data/PreferencesModel.ts`
- `entry/src/main/ets/player/MpvPlayerEngine.ets`
- `entry/src/main/ets/player/MpvTrackSubtitlePort.ets`
- `entry/src/main/ets/player/SubtitleFontFiles.ets`（新增：私有字体目录管理与导入清理）
- `entry/src/main/ets/pages/PlayerPage.ets`
- `entry/src/main/ets/components/player/PlayerOverlay.ets`
- `entry/src/main/ets/components/player/PlayerAnchorMenus.ets`
- `entry/src/main/ets/components/settings/SettingsContent.ets`
- `entry/src/main/ets/components/settings/pages/SubtitleSettingsPage.ets`（确认实际路径后接入）

### 契约检查脚本
- `scripts/verify-mpv-capabilities.mjs`：更新画面镜像由 `vf` 迁至 `XComponent.scale` 的断言。
- `scripts/verify-player-v4-tools.mjs`：解除旧的 `doesNotMatch(/video-zoom|video-pan/)` 禁令，改为校验 MPV 原生管线缩放 + AVPlayer 保留 `XComponent` 变换，并同步 `more-tools` 行数断言。
- `scripts/verify-prefs-v2.mjs`：补入 `subtitleFontName` / `subtitleCustomFontFile`。
- 新增 `scripts/verify-mpv-batch3.mjs`：验证画面镜像 GPU 合成、MPV 原生 `panscan`/`video-zoom`/`video-pan-x/y`、`sub-seek`、自定义字体与 `hr-seek` 分流。

---

## 4. 真机验收清单

1. **画面镜像**：硬解模式下点击水平/垂直镜像，画面立即翻转；切下一集自动复位。
2. **MPV 原生缩放与裁边**：切换 `fit` / `wide` / `fill` 及双指放大拖动，观察文字/线条/字幕是否保持原生清晰度；重置缩放与切回 AVPlayer 正常。
3. **字幕按句跳转**：加载带 SRT/ASS 字幕的视频，点击工具菜单「上一句 / 下一句」能精准跳到相邻台词。
4. **自定义字幕字体**：导入本地 `.ttf`/`.otf` 字体，确认字幕字体立即切换且重启后保留；点「恢复默认」恢复 `HarmonyOS Sans`。
5. **`hr-seek` 分流**：本地视频精确拖动正常；网络视频（WebDAV/Jellyfin）拖动响应更轻快。
