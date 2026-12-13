# HarmonyOS 本地视频播放器项目规划

> **2026-11-25 说明**：本文件是原 `plan.md` 的 §1–§38，按原文保留作需求与设计参考，章节编号不变。
> 其中「API 24 基线」「初版不做网络」等前提已被后续决定取代，以根目录 [plan.md](../plan.md) 为准；施工记录见 [dev-log.md](dev-log.md)。

> 工作名：HarmonyOS Local Player  
> 项目定位：面向 HarmonyOS NEXT / HarmonyOS 6.1.1（API 24）平板优先的轻量级本地视频播放器  
> 产品参考：NextPlayer 的文件夹式媒体浏览与简洁播放体验  
> 首要测试设备：HarmonyOS 6.1.1（API 24）平板  
> 开源目标：GPL-3.0  
> 规划原则：最小可用、成熟组件优先、不过度抽象、不过度开发
> 决策基线：2026-09-13 更新；后续实现以本文件为唯一需求基线

---

## 1. 项目目标

本项目的第一阶段目标不是制作一个“全功能媒体中心”，而是实现一个可以在现有 HarmonyOS 6.1.1（API 24）平板上长期日常使用的本地视频播放器。

核心目标：

1. 稳定播放本地视频。
2. 支持系统 AVPlayer 与 MPV 双播放引擎。
3. 采用接近 NextPlayer 的文件夹式媒体浏览体验。
4. 平板优先设计，兼顾后续手机适配。
5. 界面保持简洁，仅保留必要信息与操作。
6. 不复制用户视频到应用私有目录。
7. 不为未来功能提前建立复杂架构。
8. 优先复用成熟的 HarmonyOS / OpenHarmony / MPV 开源组件。
9. 初版不实现 SMB、WebDAV、FTP、SFTP 等网络媒体功能，只保证播放器接口未来可以接收网络 URI。
10. 在首版范围内增加 HDR、杜比视界与杜比音频的兼容适配，并对每种能力明确区分解码、映射、设备输出和认证状态。
11. 后续再适配 API 26 的目录级授权能力和 Anime4K。
12. 2026-09-18 起，按用户确认的“局域网兼容”方案启动首版之后的只读 FTP / WebDAV 阶段；该阶段不追溯改变本地播放器首版的验收结论。

---

## 2. 非目标

以下功能明确不属于初版范围：

- 初版本地阶段的 SMB / WebDAV / FTP / SFTP；其中 FTP / WebDAV 后续只读阶段已于 2026-09-18 单独获批，SMB 仍未启用，SFTP 仍不在范围内。
- Jellyfin / Emby / Plex。
- DLNA / 投屏。
- IPTV。
- 媒体刮削。
- TMDB / 海报墙。
- 演员、年份、标签等媒体中心式分类。
- 云同步。
- 用户账号。
- 收藏系统。
- 视频文件管理器能力。
- 删除、重命名、移动用户文件。
- 双字幕。
- 高级 mpv.conf 编辑。
- Lua 脚本。
- 用户自定义 GLSL Shader。
- Anime4K。
- ArtCNN。
- 后台媒体库自动扫描。
- 复杂数据库和多模块架构。
- 未经 Dolby 授权的 Dolby Vision / Dolby Atmos 品牌认证宣称。
- 首版强制实现 HDMI / S/PDIF Dolby bitstream 直通、Atmos 对象渲染或 Dolby Vision 原始动态元数据直通。

原则：只有在实际使用中确认存在需求后，才进入后续版本。

---

# 3. 平台与设备基线

## 3.1 首要平台

首个开发与验收目标：

```text
HarmonyOS 6.1.1
API Version 24
设备类型：Tablet
CPU：优先 arm64
```

所有核心功能必须优先在该设备通过实机测试。

## 3.2 API 策略

初期工程以 API 24 作为最低运行兼容与首要实机验收基线，但使用本机现有 API 26 SDK 编译和作为目标 SDK：

```text
compileSdkVersion = 26.0.0
targetSdkVersion = 26.0.0
compatibleSdkVersion = 26.0.0
```

不要求安装并不存在的独立 API 24 编译 SDK；“API 24 优先”表示产物必须在 API 24 目标平板上安装并通过核心功能实测，而不是把编译工具链降到 API 24。

**2026-09-22 基线提升（用户授权）**：测试设备已升级到 API 26，用户明确指示“计划中的需求也可以同步提高”。
因此 `compatibleSdkVersion` 由 `6.1.1(24)` 提升为 `26.0.0`，与 `targetSdkVersion`/`compileSdkVersion` 一致。
上面那段“API 24 优先”的表述保留为历史记录，但它描述的**前瞻性要求已失效**：
最低支持设备现在是 API 26。此后新写的需求一律以 API 26 为基线，
不得再以“API 24 兼容”为由回避 API 26 才提供的能力。
（历史段落中出现的 “API 24” 字样是当时的记录，不回改。）

不以 API 26 功能作为首版前提。

后续版本再使用条件能力检测增加：

```text
API 24
├─ DocumentViewPicker
└─ 用户显式选择的本地单文件 / 多文件访问

API 26+
└─ FolderSelection
   ├─ 用户选择已有目录
   ├─ 持久目录授权
   └─ 原始目录结构浏览
```

要求：

- API 26 功能必须作为增强能力。
- API 24 核心播放器不得因 API 26 功能缺失而受影响。
- 不使用特殊系统权限绕过 HarmonyOS 文件访问模型。

---

# 4. 产品定位

产品本质定义为：

> 一个轻量、文件夹导向、支持 MPV 的 HarmonyOS 本地播放器。

不是：

> Jellyfin / Plex 风格的媒体中心。

交互目标：

```text
打开 App
   ↓
找到视频
   ↓
播放
```

所有设计优先优化这条路径。

---

# 5. UI 总体设计

## 5.1 设计原则

2026-09-19 确认采用 V4 UI 方案，后续实现以本章和第 42 章为准；第 41 章保留此前执行事实，其中与 V4 冲突的旧视觉描述不再作为实现依据。

- 使用 HarmonyOS 原生组件、系统字体和系统图标，不增加 UI 依赖。
- 浅中性背景、近白内容面、深色正文、克制蓝青强调色、适度圆角和轻量阴影。
- 沉浸光效只用于当前项、焦点项和悬浮层边缘，不使用大面积渐变或霓虹装饰。
- 内容优先、信息密度适中；不添加宣传语、开发预览文案或无功能装饰。
- 所有主要触控目标至少 48vp，相邻目标至少 8vp；选中、禁用和错误状态不能只靠颜色表达。
- 优先复用当前功能、状态模型、`HomeTheme` 与持久化能力；允许为新信息架构重组页面，不为视觉重写播放器或网络底层。

主要参考 SweetVideo 的侧栏文件浏览与沉浸式播放器层级，并吸收 NextPlayer 的文件夹浏览心智；不复制参考项目的业务范围、内核或媒体库模型。

已确认效果图：

- `docs/ui-concepts/ui-home-local-compact-concept-v4.png`
- `docs/ui-concepts/ui-home-network-concept-v4.png`
- `docs/ui-concepts/ui-settings-floating-concept-v4.png`
- `docs/ui-concepts/ui-player-sweetvideo-concept-v3.png`

效果图约束布局和视觉层级，不授权假数据。运行时只显示真实媒体、目录、连接与能力状态。

---

# 6. 页面结构

V4 只保留两个页面层级：

```text
HomePage
├─ 本地模式
├─ 网络模式
├─ SettingsOverlay
└─ AddNetworkAddressOverlay
PlayerPage
```

网络是首页的来源模式，设置和添加网络地址都是悬浮弹层，不再建立独立 `NetworkPage` 或 `SettingsPage`。不增加独立：

```text
HistoryPage
LibraryPage
SearchPage
```

系统返回优先关闭最上层弹层，其次关闭播放器二级面板，最后才离开当前页面。

---

# 7. 首页设计

## 7.1 平板整体布局

横屏平板采用固定侧栏与自适应内容区：

```text
┌───────────────────────────────────────────────────────────┐
│ ┌──────────────┐ │  当前目录                     布局 排序 │
│ │ 首页 / 设置  │ │                                       │
│ └──────────────┘ │  ┌──────────────┐ ┌──────────────┐   │
│ ┌──────────────┐ │  │ 紧凑媒体条目 │ │ 紧凑媒体条目 │   │
│ │ 本地 / 网络  │ │  └──────────────┘ └──────────────┘   │
│ └──────────────┘ │                                       │
│ ┌──────────────┐ │  ┌──────────────┐ ┌──────────────┐   │
│ │ 目录 / 地址  │ │  │ 紧凑媒体条目 │ │ 紧凑媒体条目 │   │
│ │              │ │  └──────────────┘ └──────────────┘   │
│ └──────────────┘ │                                       │
└───────────────────────────────────────────────────────────┘
```

侧栏约占可用宽度的 24%–28%，设合理最小/最大宽度；内容区占其余空间。取消底部悬浮 Tab，不与侧栏保留重复导航。

---

## 7.2 左侧文件夹栏

侧栏由三个相互独立的圆角矩形面板组成：

1. 顶部面板只放一行等宽的“首页”“设置”两个文本按钮；不显示图标、“当前”、箭头、说明文字或第二行状态。“设置”用于打开悬浮设置层，不进行页面跳转。
2. 中部面板是“本地 / 网络”胶囊分段按钮，切换目录面板和右侧内容来源。
3. 底部面板显示当前模式的目录或连接。

本地模式的底部面板标题为“本地目录”，第一行固定为“添加目录”，下方依次显示用户已授权并持久化的真实目录；“最近打开”和“本次选择”作为辅助来源保留，不再承担主要媒体入口。右侧不常驻“打开视频”按钮。目录名、来源名和媒体文件名始终单行显示；超出可用宽度时使用 ArkUI 原生 `TextOverflow.MARQUEE` 循环横向滚动，不增高条目或换行。

“添加目录”通过系统 `DocumentViewPicker` 的 `DocumentSelectMode.FOLDER` 让用户明确选择一个目录，随后只对该目录 URI 建立只读持久授权。应用重启后检查并激活授权，递归扫描其中可识别的视频文件和子目录并展示；不复制视频，不索引目录外内容，不申请写入或全盘访问。扫描不得把 Picker 返回的 `file://docs/...` URI 直接交给只接受文件系统路径的 `fs.listFile()`；必须在授权激活后用平台支持的 URI→路径转换或经实机验证的等价方式取得目录路径，再递归枚举，并为子文件生成可由 `fileIo.open()` 使用的 URI。用户移除目录时同时撤销持久授权。授权失效、目录被移动、URI 不能转换或设备不支持 FolderSelection 时，在该目录行就地显示对应原因和“重新授权/移除”操作，不退回广泛文件权限。

目录行不常驻“移除”按钮。用户从右向左滑动目录行时，右侧露出“移除”；触发后只移除应用保存的目录并撤销只读授权，不删除磁盘文件。长按上下文菜单提供同一操作，作为键盘、读屏及不便执行滑动用户的等价入口。媒体文件条目只有在其来源本身支持“从应用列表移除”时才提供相同交互；首版不申请写权限，也不把“移除条目”扩展成删除真实视频文件。

API 24 继续保留单文件 Picker 兼容路径；持久目录能力以目标 API 26 平板的系统能力和实机探针为准，不得把视觉分组伪装成未经授权的真实文件系统树。

网络模式的底部面板标题为“网络地址”，第一行固定为“添加网络地址”，下方显示真实已配置的 WebDAV / FTP 连接；SMB 只显示“尚未启用”，不可进入凭据表单或建立连接。

---

## 7.3 主内容区

顶部只显示当前目录/来源标题、项目数量、布局切换和排序按钮。明确移除右上角“打开视频”按钮；点击视频条目本身直接播放，点击文件夹进入下一级。

布局切换只使用一个图标按钮。每次点击按“单列列表 → 紧凑双列 → 密集网格 → 单列列表”循环切换，按钮图标立即变成当前布局对应图标，并通过无障碍文本同时说明当前布局和下一次点击的结果：

- 单列列表：信息最完整。
- 紧凑双列：平板默认，一屏目标显示约 8 项。
- 密集网格：适合大量媒体快速浏览。

紧凑双列的媒体条目目标高度约 92vp，16:9 缩略图约 116×66vp；标题、分辨率/时长和溢出菜单必须保持清晰。无真实缩略图时显示中性视频图标，不生成伪缩略图。

排序按钮点按后打开原生弹出菜单，不在工具栏中展开第二排控件，也不与筛选混用。菜单至少提供“来源顺序、名称、文件类型”；数据真实具备相应字段时再提供“时长、最近打开”，每种可排序字段均提供升序/降序，当前项用勾选态和文字共同标识。文件夹始终先于视频，同组排序稳定；未知字段不伪造为 0。布局和排序偏好复用现有 Preferences 持久化能力。

---

## 7.4 条目与响应式行为

- 整个媒体条目是主点击区域；溢出菜单只承载“使用其他引擎播放”等次要动作。
- 所有目录名和文件名保持单行；只有确实溢出时循环滚动，不能因为多个 `Marquee` 同时运行影响列表帧率。
- 可移除条目使用 `ListItem.swipeAction(end: ...)` 从右向左露出操作，页面静止时不显示删除按钮；同时保留长按菜单或读屏动作这一非手势入口。
- 继续播放记录融入“最近打开”条目，以进度信息表达，不额外占用大型横幅。
- 加载、空、错误、不可用和成功状态均在当前内容区就地呈现，并提供明确恢复动作。
- 宽屏使用紧凑双列或网格；窄屏退化为单列，侧栏改为可收起覆盖层，但保持同一信息结构。
- 不实现批量操作、删除、重命名、移动、标签或推测性的媒体库功能。

应用壳从窗口顶部状态栏到底部导航手势区使用同一页面背景，状态栏和导航栏透明并与内容沉浸衔接；交互内容继续遵守安全区，不得与系统手势热区重叠。播放器进入后隐藏系统栏并铺满视频画布，退出播放器时恢复首页的透明沉浸样式，而不是恢复白色系统栏色块。

---

# 8. 悬浮设置页

设置不是独立路由。点击侧栏“设置”后，在首页上方打开居中的大尺寸悬浮面板：背景使用中性遮罩和轻微模糊，面板使用近白半透明内容面、统一圆角、轻量阴影及克制的沉浸边缘光。

面板左侧为分类，右侧为设置内容；宽度不足时改为单列。设置即时生效，不使用强主按钮式“保存”，只保留关闭和“完成”。关闭按钮、点击遮罩、系统返回键或 Esc 均可退出，关闭后焦点返回“设置”入口；弹层打开时焦点不得进入背景。

初版设置控制在四个区域。

## 8.1 播放

```text
默认播放引擎
系统播放器 / MPV

记忆播放位置
开 / 关

播放结束行为
停止 / 下一文件
```

如果开发周期需要继续压缩，“下一文件”可以延后。

## 8.2 MPV

```text
硬件解码
自动 / 开 / 关

HDR 处理
自动 / 优先保留 HDR / 映射到 SDR
```

HDR 处理选项只有在 P0.5 能可靠识别输入与实际输出时才显示；否则首版固定为经过目标设备验证的“自动”。不向普通用户暴露峰值亮度、tone-mapping 算法、Dolby Vision profile 或 `audio-spdif` 等高级参数。

## 8.3 字幕

```text
默认开启字幕
字幕大小
```

字幕延迟优先放在播放页面临时调整，不一定进入设置页。

## 8.4 关于

```text
版本
GitHub
开源许可
```

“网络与隐私”和“诊断”可作为现有设置内容中的次级分组保留，但不得因此增加顶层分类或新页面。添加网络地址表单复用同一悬浮层语言，使用更小尺寸，并继续遵守第 40 章的凭据与明文协议约束。

---

# 9. 播放器功能范围

## 9.0 播放页布局基线

播放页以 `docs/ui-concepts/ui-player-sweetvideo-concept-v3.png` 为视觉基线。视频画布占满窗口主区域，标题/返回/引擎状态位于画布顶部渐变层，进度、播放暂停、快退快进、时间、倍速、音轨字幕、设置、锁定与全屏位于底部渐变控制层。控制隐藏后只保留视频，不得在画布外长期占用顶部标题栏、说明卡、时间轴卡、倍速卡、亮度/方向卡或右侧设置列。

倍速、音轨/字幕、亮度与方向、播放列表及诊断/错误详情均作为画布内悬浮菜单、底部面板或右侧抽屉出现；同一时刻只打开一个次级面板，系统返回先关闭面板，再退出全屏，最后离开播放页。必须继续保持 `playerCanvas()` 常驻，不能因面板开关卸载 `XComponent`、重建 Surface 或中断当前播放。不可用的系统音量能力只在设置面板中简洁标注，不在播放页外增加常驻说明横幅。

## 9.1 必须功能

初版播放器必须实现：

| 功能 | 目标 |
|---|---|
| 播放 / 暂停 | 必须 |
| Seek | 必须 |
| 快进 / 快退 | 必须 |
| 倍速 | 必须 |
| 音量 | 必须 |
| 亮度 | 必须 |
| 横向拖动 Seek | 必须 |
| 音轨切换 | 必须 |
| 字幕轨切换 | 必须 |
| 外挂字幕 | 必须 |
| SRT | 必须 |
| ASS / SSA | MPV 必须 |
| 播放位置记忆 | 必须 |
| 播放结束返回 | 必须 |
| 横竖屏适配 | 必须 |
| 全屏 | 必须 |
| 缩放 | 建议 |
| 引擎切换 | 必须 |
| 播放失败切 MPV | 必须 |
| HDR10 / HLG 正确播放或正确映射到 SDR | 必须 |
| HDR Vivid 系统播放 | 目标设备支持时必须验证 |
| Dolby Vision Profile 5 / 8 正确出画 | MPV 必须，允许映射到 HDR10 或 SDR |
| Dolby Vision Profile 7 | 首版保证基础层可观看，FEL 完整重建为后续增强 |
| AC-3 / E-AC-3 / TrueHD 解码出声 | MPV 必须 |
| Dolby Atmos 元数据保留、对象渲染或 bitstream 直通 | 后续能力，不作为首版完成条件 |

双引擎允许存在能力差异：MPV 负责 ASS / SSA、内嵌字幕以及完整的音轨/字幕能力；AVPlayer 只暴露已经由官方 API 支持并在目标设备验证通过的能力。AVPlayer 遇到不支持的能力时，应明确提示切换到 MPV，不为追求表面一致而扩大系统引擎实现范围。

---

# 10. 双播放引擎设计

## 10.1 总体架构

```mermaid
flowchart TD
    UI[Player UI] --> PC[PlayerController]
    PC --> PE[PlayerEngine]
    PE --> AV[AvPlayerEngine]
    PE --> MPV[MpvPlayerEngine]
    AV --> MEDIA[HarmonyOS MediaKit]
    MPV --> MPVARKTS[mpv-arkts]
    MPVARKTS --> LIBMPV[libmpv / FFmpeg]
```

---

## 10.2 PlayerEngine

当前唯一值得提前抽象的核心接口。

原因：

AVPlayer 和 MPV 都属于初版确定需求。

建议保持接口最小化：

```ts
interface PlayerEngine {
  open(source: OpenedMediaSource): Promise<void>
  play(): void
  pause(): void
  seek(positionMs: number): void
  setSpeed(speed: number): void

  getDuration(): number
  getPosition(): number
  getMediaInfo(): MediaPlaybackInfo
  getOutputInfo(): PlaybackOutputInfo

  getAudioTracks(): AudioTrack[]
  selectAudioTrack(id: number): void

  getSubtitleTracks(): SubtitleTrack[]
  selectSubtitleTrack(id: number): void
  loadExternalSubtitle(uri: string): Promise<void>

  release(): void
}
```

`MediaItem` 是页面、历史记录和播放控制器使用的公开业务模型；播放器引擎只接收经过统一解析和授权的 `OpenedMediaSource`。这样可以让 AVPlayer 与 MPV 共享同一套 FD、offset、length 和关闭责任规则，同时不把 HarmonyOS 文件句柄细节泄漏到 UI。

`MediaPlaybackInfo` 描述输入轨道事实，`PlaybackOutputInfo` 描述引擎实际采用的解码器、色彩/音频输出与映射方式。两者分离，避免 UI 把“源文件带 Dolby Vision/Atmos 元数据”误显示成“当前正在原生 Dolby Vision/Atmos 输出”。若引擎无法提供某字段，返回 unknown，不猜测。

不要把未来能力加入当前接口：

```text
Anime4K
Shader
SMB
WebDAV
HTTP Proxy
Lua
Audio Filter
```

---

# 11. PlayerController

PlayerController 负责统一管理：

- 当前媒体。
- 当前播放状态。
- 当前进度。
- 当前引擎。
- 引擎切换。
- 播放失败处理。
- 播放位置恢复。
- UI 状态同步。
- 输入媒体信息与实际输出信息。
- 将 `MediaItem` 解析为 `OpenedMediaSource`。
- 串行化 open / switch / release 等生命周期命令。
- 使用播放代次和 Surface 代次隔离过期回调。

播放器 UI 不直接依赖：

```text
AVPlayer
mpv-arkts
```

只依赖：

```text
PlayerController
```

---

# 12. 引擎切换

播放器设置：

```text
默认播放引擎
├─ 系统播放器
└─ MPV
```

播放时提供临时切换。

切换过程：

```text
获取当前播放位置
   ↓
记录播放状态
   ↓
释放旧 Engine
   ↓
创建新 Engine
   ↓
加载同一 MediaItem
   ↓
Seek 到原位置
   ↓
恢复播放状态
```

初版只要求保留：

- 播放位置。
- 暂停 / 播放状态。

音轨 / 字幕轨跨引擎自动映射可作为增强项。

本地媒体切换引擎时不得复用已经关闭或所有权不明的 FD。控制器应在授权仍有效时重新打开一个新 FD；若无法重新打开，则提示用户重新选择文件。初版不静默缓存文件内容，也不复制文件到应用私有目录。

---

# 13. AVPlayer 定位

系统 AVPlayer 适合：

- HarmonyOS 原生媒体能力。
- 系统硬件解码。
- 系统生命周期。
- HDR / Audio Vivid 等系统能力。
- 功耗优先场景。

HDR 路线优先让 AVPlayer 使用系统硬件解码、系统色彩管理和目标设备能力。HarmonyOS 公共媒体接口可以识别 HDR Vivid，并提供 AVPlayer 播放路线；但当前 ArkTS `HdrType` 只明确枚举 none / HDR Vivid，不能据此推断公开 API 已提供 Dolby Vision 检测或认证输出。因此 HDR10、HLG、HDR Vivid 与 Dolby Vision 必须分别以样片和设备日志验证。

杜比音频在 AVPlayer 中按设备实际能力处理。若 AC-3、E-AC-3 或 TrueHD 出现无声、无法准备或轨道不可选，显示“使用 MPV 重试”；不把 Audio Vivid 等同于 Dolby Atmos，也不因视频轨正常就判定音频兼容。

首版默认引擎建议：

```text
AVPlayer
```

如果某文件失败：

```text
无法使用系统播放器播放
[使用 MPV 重试]
```

不实现复杂自动格式判断。

---

# 14. MPV 定位

使用：

```text
mpv-ohos/mpv-arkts
```

作用：

- MKV。
- 更广泛编码格式。
- DTS / TrueHD 等。
- AC-3 / E-AC-3 / TrueHD 软件解码与安全声道映射。
- HDR10 / HLG 色彩处理和 HDR→SDR tone mapping。
- Dolby Vision RPU 解析与 Profile 5 / 8 到 HDR/PQ 或 SDR 的正确颜色映射候选。
- ASS / SSA。
- 内嵌字幕。
- 更丰富音轨。
- 后续 Anime4K。

首版直接依赖 `mpv-arkts`，不自行编译 / fork libmpv。只有当 P0 在目标 API 24 实机稳定复现且确认无法在上层绕过的 Surface、紫屏或销毁时序 blocker 时，才允许启用旧工程的自定义 MPV 栈作为冻结的排错与兜底候选；启用前必须形成问题证据、影响范围和维护成本记录。

---

# 15. MPV PoC 必测内容

在开始正式 UI 前，必须先验证：

```text
MP4 H.264
MP4 H.265
MKV H.264
MKV H.265
MKV AV1（设备支持情况下）
AAC
FLAC
AC3
EAC3
DTS
TrueHD（设备条件允许）
SRT
ASS
内嵌字幕
外挂字幕
多音轨
多字幕轨
Seek
暂停恢复
后台→前台
横竖屏切换
Surface 重建
```

P0 不需要漂亮 UI。

技术验证比页面开发优先。

---

# 16. MediaItem

播放器不接受“本地文件路径”这种强耦合接口。

统一为：

```ts
interface MediaItem {
  id: string
  uri: string
  title: string
  duration?: number
}

interface OpenedMediaSource {
  media: MediaItem
  fd?: number
  offset?: number
  length?: number
  closeFd: boolean
}
```

边界规则：

- `MediaItem` 可持久化，可被首页、历史记录和 `PlayerController` 使用。
- `OpenedMediaSource` 仅在一次播放/切换会话内存在，不持久化 FD。
- FD 的创建方必须明确 `closeFd`，释放路径必须幂等，任何异常和引擎切换都不得泄漏 FD。
- AVPlayer 与 MPV 的 URI / FD 适配集中在 Source Resolver 和各自 Engine 内，不让页面分别处理。

原因：

当前：

```text
file://
media://
document://
```

未来：

```text
http://127.0.0.1:xxxxx/
https://
```

都可直接进入 PlayerController。

这就是网络功能初版唯一需要预留的接口。

---

# 17. 本地媒体访问

## 17.1 API 24

API 24 初版只支持普通应用可发布的 Picker 路径。

### 手动打开

使用：

```text
DocumentViewPicker
```

用途：

- 用户打开任意可访问视频。
- 用户选择外挂字幕。

要求：

- 不复制媒体文件。
- 不创建软件专属视频目录。
- 尽可能使用系统提供的 URI。
- 只存储必要的 URI / 元信息。

---

# 18. API 26 本地文件夹支持

2026-09-19 起，本节由“未来能力”调整为 V4 UI 完成阶段的已批准需求：

```text
DocumentSelectMode.FOLDER
        ↓
选择已有目录
        ↓
persistPermission()
        ↓
LocalFolderSource
        ↓
递归扫描并浏览视频
```

实现用户期望的：

```text
/Movies
  /Anime
    /Frieren
      01.mkv
      02.mkv
```

完整目录结构。

权限和数据边界：

- 在 `module.json5` 新增 `ohos.permission.FILE_ACCESS_PERSIST`，用于 `fileShare.persistPermission()`、启动后的检查/激活以及移除目录时撤销授权。该权限属于 ACL 权限，可能要求自动签名 Profile 同步更新。
- 只申请 `fileShare.OperationMode.READ_MODE`；不申请写入、创建、删除、重命名、全盘访问、相册读取或公共目录读写权限。
- Picker 返回的临时目录 URI 只有在持久授权成功后才进入已添加目录列表；失败时不保存为可用来源。
- 只持久化目录 URI、用户可读名称和排序所需的最小元信息；不持久化 FD，不把 URI/路径写入诊断日志。
- 启动和回到前台时检查授权；已失效目录保留可读条目并要求用户重新授权，不静默删除。
- 扫描只识别项目播放器支持的视频后缀；目录和视频条目均来自真实文件系统结果，不生成假媒体或假缩略图。
- 目录扫描不得阻塞主线程；加载、部分失败、空目录、授权失效和取消选择都有明确界面状态。
- 目标 MatePad 必须用最小实机探针确认 FolderSelection、持久授权、重启后激活、子目录枚举和文件打开；源码声明或构建成功不能替代设备证据。

---

# 19. 数据持久化

首版只保存两个类型的数据。

## 19.1 Preferences

内容：

```text
默认播放器
MPV 硬解模式
字幕设置
默认排序
UI 偏好
已添加本地目录（只读 URI、显示名和最小状态）
```

优先使用轻量 Preferences / AppStorage 等系统能力。

不引入大型 ORM。

## 19.2 PlaybackHistory

保存：

```text
mediaId
uri
title
position
duration
lastPlayedAt
```

用途：

- 继续播放。
- 恢复播放位置。

不建立复杂媒体数据库。

历史记录不能只保存哈希键和进度；为支持“继续播放”，至少必须同时保存上表中的 `uri`、`title`、`duration` 与 `lastPlayedAt`。恢复时若 URI 授权失效，应保留可读记录并引导用户重新选择，不尝试复用旧 FD。

---

# 20. 推荐工程结构

首版保持单 Module：

```text
entry/
└── src/main/ets/
    ├── pages/
    │   ├── HomePage.ets
    │   ├── PlayerPage.ets
    │   └── SettingsPage.ets
    │
    ├── player/
    │   ├── PlayerController.ets
    │   ├── PlayerEngine.ets
    │   ├── AvPlayerEngine.ets
    │   ├── MpvPlayerEngine.ets
    │   └── PlayerState.ets
    │
    ├── media/
    │   ├── MediaItem.ets
    │   ├── OpenedMediaSource.ets
    │   ├── MediaSourceResolver.ets
    │   └── MediaRepository.ets
    │
    ├── data/
    │   ├── Preferences.ets
    │   └── PlaybackHistory.ets
    │
    ├── components/
    │   ├── FloatingTab.ets
    │   ├── FolderSidebar.ets
    │   ├── MediaList.ets
    │   ├── ContinueWatchingCard.ets
    │   └── player/
    │
    └── utils/
```

暂时不要创建：

```text
core/
domain/
usecase/
network/
feature/
database/
repository/
service/
```

当真实代码规模证明有必要时再拆。

---

# 21. 网络功能预留方式

初版不实现：

```text
SMB
StreamProxy
WebDAV
FTP
SFTP
```

但 MediaItem 使用 URI。

未来新增网络支持：

```text
SMB Source
    ↓
Local HTTP Range Proxy
    ↓
MediaItem(uri=http://127.0.0.1:PORT/...)
    ↓
PlayerController
```

播放层无需重构。

这就是初版应该保留的全部网络扩展设计。

2026-09-18 范围更新：本节以上描述继续作为“本地播放器初版”的历史边界；后续 N 阶段开始实现只读 FTP / WebDAV，并复用同一随机读取与回环 Range 代理边界。网络协议不得进入 `PlayerController` / `PlayerEngine`，播放器只接收无凭据的 `http://127.0.0.1:<port>/<capability>` 临时 URI。详细范围、顺序与验收门见第 40 节。

---

# 22. 高动态范围、杜比与 Anime4K 路线

## 22.1 术语和验收边界

“支持”不得作为单一布尔值使用，必须区分：

```text
识别容器/轨道
    ↓
成功解码
    ↓
正确色彩/声道映射
    ↓
以设备真实能力输出
    ↓
获得技术商标授权与产品认证
```

首版目标到“正确映射并可观看/可听”，不承诺最后一级。尤其：

- HDR 视频能打开但画面灰白、偏紫、偏绿、严重过暗，不算通过。
- Dolby Vision 通过 libplacebo 映射为 HDR10/PQ 或 SDR 后正确出画，可以标记为“DV 兼容播放”，不能标记为“原生 Dolby Vision 输出”。
- E-AC-3 JOC 或 TrueHD Atmos 解码为 PCM/下混后出声，可以标记为“音轨兼容”，不能标记为“Dolby Atmos 对象音频输出”。
- Dolby 名称和 Logo 的产品宣传、认证或专有实现必须单独完成授权、测试和批准流程。

## 22.2 HDR 目标

首版覆盖：

- HDR10（HEVC Main10、BT.2020、PQ）。
- HLG（BT.2020、HLG）。
- HDR Vivid（优先 AVPlayer 系统路径）。
- SDR 屏幕上的 HDR→SDR tone mapping。

实现顺序：

1. 读取并记录脱敏媒体属性：codec、bit depth、primaries、transfer、matrix、HDR 类型、硬解状态和实际输出参数。
2. AVPlayer 验证系统原生路径；不得自行把 Surface 当作 HDR 输出已经成立。
3. MPV 先使用当前 `mpv-arkts` 的 `gpu-next` / libplacebo 与 property/command 接口验证色彩映射。
4. 在目标平板不提供可验证 HDR Surface 输出时，优先保证高质量 HDR→SDR，而不是输出错误 HDR。
5. 原生 HDR 输出需同时确认播放器参数、Surface/窗口色彩空间、系统合成器与面板能力。

## 22.3 Dolby Vision 目标

首版优先级：

| 类型 | 首版目标 |
|---|---|
| Profile 5 单层 | 正确解析并通过 libplacebo 映射到目标 HDR/PQ 或 SDR |
| Profile 8.x | 使用兼容基础层与 RPU 正确映射；至少覆盖 8.1 |
| Profile 7 MEL | 优先验证基础层 + 元数据路径；失败时保证 HDR10 基础层可观看 |
| Profile 7 FEL | 不作为首版硬门槛；需要更新 FFmpeg/mpv/libplacebo 或自定义 native 栈时单独评审 |

当前 `mpv-arkts@1.0.0` 的预编译 `libmpv.so` 已静态发现 libplacebo、dovi、`gpu-next`、OHCodec 和 Dolby Vision property/日志字符串，但静态存在不等于 HarmonyOS 实机输出通过。先做样片矩阵；只有确认缺失能力或版本过旧时，才评审历史工程锁定的 `dovi_tool/libdovi + libplacebo + FFmpeg + mpv` 构建闭包。

不在首版承诺：

- 向 HarmonyOS 显示链路直通完整 Dolby Vision 动态元数据。
- 系统弹出 Dolby Vision 标识。
- Profile 7 FEL 双层完整重建。
- Dolby 官方认证。

## 22.4 Dolby 音频目标

首版通过 MPV/FFmpeg 解决“本地视频能听见且声道合理”：

- AC-3 2.0 / 5.1。
- E-AC-3 5.1，包括带 Atmos/JOC 元数据的样片以普通解码路径验证。
- TrueHD 5.1 / 7.1，包括带 Atmos 元数据的样片以普通解码路径验证。
- 平板扬声器和耳机优先安全下混；支持的多声道输出设备按系统报告能力选择声道。

首版默认不打开 `audio-spdif`。mpv 虽提供 AC-3、E-AC-3、TrueHD 等 compressed passthrough 选项，但 HarmonyOS 音频输出、USB/HDMI 路径和接收设备能力仍需分别验证。直通、独占输出和 Atmos 对象渲染单独列为后续高风险能力。

## 22.5 复用优先级与成本

| 候选 | 可复用/参考内容 | 直接采用条件 | 预计成本 |
|---|---|---|---|
| HarmonyOS AVPlayer / AVMetadataExtractor | HDR Vivid 系统播放、HDR 类型与设备原生色彩链路 | 目标 API 24 设备实测 | 2–4 日 |
| 当前 `mpv-arkts@1.0.0` | `gpu-next`、OpenGL/Vulkan、MpvLib property/command、已打包 libmpv | 不改 native 即可正确出画/出声 | HDR/DV/音频合计 4–8 日 |
| mpv + libplacebo | HDR tone mapping、色彩管理、DV Profile 5/元数据 reshaping | 当前二进制功能可用或仅需参数调整 | 已包含于上一项 |
| SweetVideo | HarmonyOS AVPlayer HDR/Audio Vivid 路线、双引擎差异与测试交互 | 仅提取与本需求一致的最小思路 | 1–2 日阅读与对照 |
| FinVideo | HarmonyOS HDR/DV 产品行为和样片场景 | 其播放器依赖可审计时才考虑代码复用；否则只做黑盒体验参考 | 0.5–1 日评估 |
| 历史工程 `NextPlayer_ohos` | 已锁定 dovi_tool/libdovi、libplacebo、FFmpeg、mpv、OHCodec 构建链 | 当前直接依赖出现有证据的 blocker 且规划会话批准 | 额外 8–15+ 日 |
| VLC OpenHarmony 移植 | OH_AVCodec 硬解、HarmonyOS vout/aout 适配思路 | 不替换现有双引擎，只做 native 排错参考 | 1–3 日定点研究 |

成本结论：

- “正确播放/映射”的实用首版增量预计 **7–12 个有效开发日**。
- 若要求 MPV 原生 HDR 输出、更多 Dolby Vision Profile 或外接设备多声道，预计增加到 **12–22 日**。
- Dolby Vision/Atmos 官方认证、商标使用、专有 bitstream/object renderer 不属于普通开源移植成本，需单独授权与送测，当前不承诺工期。

## 22.6 调研依据

- HarmonyOS 官方：[HDR Vivid Video Playback and Recording](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/hdr-vivid-video-play-recording)——确认 AVPlayer 是 HDR Vivid 的系统集成播放路线，能力仍受设备支持影响。
- mpv 官方：[mpv manual](https://mpv.io/manual/master/)——HDR target colorspace、tone mapping、`audio-spdif`、声道选择和 Dolby Vision 元数据处理语义。
- libplacebo 官方：[libplacebo README](https://github.com/haasn/libplacebo/blob/master/README.md)——动态 HDR tone mapping、色彩管理及 Dolby Vision Profile 5 / side data / reshaping。
- dovi_tool 官方：[quietvoid/dovi_tool](https://github.com/quietvoid/dovi_tool)——RPU 解析、Profile 转换与 libdovi 构建参考。
- Dolby 官方：[Getting licensed](https://professional.dolby.com/licensing/)——授权、技术交付、产品测试和批准流程。
- HarmonyOS 实现参考：[SweetVideo](https://github.com/Yebingiscn/SweetVideo)、[FinVideo](https://github.com/OHPG/FinVideo)、[app-vlc-ohos](https://github.com/eclipse-oniro4openharmony/app-vlc-ohos)。项目 README 中的能力声明只作为候选线索，必须继续审计源码和实机验证。

## 22.7 Anime4K

不进入初版。

已验证存在成熟 HarmonyOS / MPV 项目可参考：

- SweetVideo。
- Kazumi。
- Anime4K 官方 GLSL Shader。

未来设计：

```text
画质增强

Anime4K
├─ 关闭
├─ 效率
└─ 质量
```

建议：

```text
效率
→ S 级 CNN Shader

质量
→ M 级 CNN Shader
```

不向普通用户暴露复杂 Shader 参数。

---

# 23. 参考项目、第三方组件与复用策略

本项目的核心原则之一是：

> **成熟能力优先复用，不重复造轮子；参考项目只学习与当前目标直接相关的部分，不因为参考项目功能丰富就跟随扩张 Scope。**

为了避免开发阶段反复搜索和选型，本节将参考项目分为四类：

1. **直接依赖**：计划实际引入工程的组件。
2. **核心代码参考**：不一定直接依赖，但需要认真研究其实现。
3. **产品 / UI 参考**：主要参考信息架构、交互和视觉组织方式。
4. **后续版本参考**：初版不实现，但提前记录成熟路线。

---

## 23.1 参考项目总表

| 项目 | 链接 | 定位 | 当前阶段使用方式 |
|---|---|---|---|
| NextPlayer | https://github.com/anilbeesetti/nextplayer | Android 原生视频播放器 | 产品、文件夹浏览、播放器交互参考 |
| mpv-arkts | https://github.com/mpv-ohos/mpv-arkts | HarmonyOS ArkTS + libmpv 封装 | **直接依赖候选，首选 MPV 集成方案** |
| libmpv-ohos-build | https://github.com/mpv-ohos/libmpv-ohos-build | HarmonyOS libmpv 构建脚本 | MPV 底层问题、构建与能力排查参考 |
| libplacebo | https://github.com/haasn/libplacebo | MPV 使用的 GPU 色彩处理库 | HDR tone mapping、色彩管理、Dolby Vision Profile 5 / RPU 处理的核心上游参考 |
| dovi_tool / libdovi | https://github.com/quietvoid/dovi_tool | Dolby Vision RPU 解析与处理 | 仅在当前 mpv-arkts 能力不足并批准自定义 native 栈后启用 |
| SweetVideo | https://github.com/Yebingiscn/SweetVideo | HarmonyOS 原生视频播放器 | **最重要的 HarmonyOS 实现参考** |
| Kazumi | https://github.com/ErBWs/Kazumi | Flutter 多平台动漫播放器，含 HarmonyOS 分支 | MPV / Anime4K / Shader 参考 |
| Anime4K | https://github.com/bloc97/Anime4K | 成熟 GLSL 动漫超分辨率方案 | 后续 Anime4K 直接复用 Shader |
| JellyFin_HarmonyOS | https://github.com/chashaochang/JellyFin_HarmonyOS | HarmonyOS Jellyfin 客户端 | 播放器手势、AVSession、平板适配参考 |
| FinVideo | https://github.com/OHPG/FinVideo | HarmonyOS Jellyfin/Emby/Plex 播放器 | HarmonyOS 媒体 UI / 多端布局辅助参考 |
| app-vlc-ohos | https://github.com/eclipse-oniro4openharmony/app-vlc-ohos | VLC 的 OpenHarmony/HarmonyOS 移植 | OH_AVCodec、vout/aout 和硬解路径的定点排错参考，不引入第三播放引擎 |
| libsmb2-ohos | https://github.com/isaced/libsmb2-ohos | HarmonyOS SMB2/SMB3 ArkTS/N-API 封装 | 后续 SMB 网络版本优先复用 |
| mpv-android | https://github.com/mpv-android/mpv-android | Android MPV 播放器 | MPV 参数、播放行为、设置语义参考 |
| HarmonyOS-Haps | https://github.com/Zitann/HarmonyOS-Haps | HarmonyOS 开源应用索引 | 持续发现可参考 HarmonyOS 项目 |

---

# 23.2 NextPlayer

项目：

https://github.com/anilbeesetti/nextplayer

## 定位

NextPlayer 是本项目最主要的**产品体验参考**，而不是源码移植对象。

它本身：

- Kotlin。
- Jetpack Compose。
- Android Media3 / ExoPlayer。
- Android Storage Access Framework。
- Android 生命周期与权限模型。

这些都无法直接搬到 HarmonyOS ArkTS。

因此项目策略不是：

> Kotlin → ArkTS 逐行翻译。

而是：

> 保留 NextPlayer 好用的产品结构，在 HarmonyOS 上重新实现。

## 重点学习内容

### 1. 文件夹式媒体浏览

重点参考：

- Tree / Folder / File 视图思路。
- 文件夹优先于媒体库式组织。
- 用户可以从文件结构自然进入视频。
- 不要求用户先建立海报墙或影视库。

本项目对应实现：

```text
HomePage
  ↓
Folder-style Browser
  ↓
Folder / Video
  ↓
PlayerPage
```

### 2. 播放器手势

参考：

- 左侧上下滑：亮度。
- 右侧上下滑：音量。
- 横向滑动：Seek。
- 双击 / 快捷跳转。
- Pinch Zoom。

这些交互已经被大量播放器验证，不需要重新设计一套新的手势体系。

### 3. 播放控制信息层级

参考：

- 中央区域聚焦播放内容。
- 播控尽量在需要时出现。
- 音轨、字幕、倍速进入二级菜单。
- 不让高级选项长期占据播放器主界面。

### 4. 播放历史

学习其：

- 记录当前进度。
- 恢复播放。
- 文件列表与播放状态之间的关系。

本项目不需要照搬其 Room / Android 数据层，只保存最小必要数据。

## 不直接复用内容

不要尝试复用：

```text
Media3
ExoPlayer
Compose UI
Hilt
Room
Android DataSource
Android Storage Access Framework
```

## 不照搬功能

首版不照搬：

- SMB / FTP / SFTP / WebDAV。
- Android TV。
- PiP。
- 后台播放。
- URL 播放。
- 复杂搜索。

这些全部根据后续真实需求再实现。

---

# 23.3 mpv-arkts

项目：

https://github.com/mpv-ohos/mpv-arkts

## 定位

这是当前首选的 HarmonyOS MPV 集成方案。

初版原则：

> **优先直接依赖 mpv-arkts，不自行重新实现 libmpv N-API。**

它已经解决了最昂贵的一部分工作：

```text
ArkTS
  ↓
N-API / Native Bridge
  ↓
libmpv
  ↓
FFmpeg / GPU / Decoder
```

## 计划直接复用的能力

### 1. Player

直接使用其 Player 封装进行：

- open。
- play。
- pause。
- seek。
- speed。
- playlist。
- track。
- event。

### 2. PlayerSurface

复用已有 XComponent / Surface 与 MPV 渲染连接。

避免自行实现：

- Surface Native Window。
- MPV render context。
- N-API callback。
- 图像呈现线程。

### 3. 音视频轨道

复用：

- AudioTrack。
- SubtitleTrack。
- VideoTrack。

本项目的 PlayerEngine 再转换成自己的统一模型。

### 4. MPV property / command

mpv-arkts 还公开底层 MpvLib，可用于：

```text
command()
commandWithReturn()
setOptionString()
getProperty()
setProperty()
observeProperty()
```

这很重要，因为后续：

- Anime4K。
- Shader。
- 更细粒度硬解设置。
- MPV 调试。

可能不需要 fork native 层，只需要调用 MPV 原生 property / command。

## 初版不应该做的事情

不要一开始：

- Fork mpv-arkts。
- 修改 FFmpeg。
- 修改 libmpv。
- 重写 N-API。
- 加一大套 mpv.conf UI。

只有在 API 24 实机发现明确 blocker 时，才研究底层。

---

# 23.4 libmpv-ohos-build

项目：

https://github.com/mpv-ohos/libmpv-ohos-build

## 定位

不是首版业务代码依赖，而是：

> MPV 底层排错与自定义构建的“备用工具链”。

## 主要学习内容

### 1. HarmonyOS libmpv 编译方式

研究：

- HarmonyOS toolchain。
- arm64 target。
- FFmpeg 编译参数。
- mpv Meson 编译参数。

### 2. HarmonyOS 硬件解码

关注：

- OHCodec。
- GPU / Vulkan。
- OpenGL。
- FFmpeg hwaccel。

如果 mpv-arkts 在设备上：

- 无法硬解。
- 特定编码崩溃。
- Vulkan 黑屏。

再从这里排查。

### 3. License

项目最终开源时，需要记录：

- libmpv License。
- FFmpeg License。
- 实际构建启用的 codec/library。

不要简单认为：

```text
-Dgpl=false
```

就自动解决全部 License 问题。

最终发布前需要单独完成依赖许可证清单。

---

# 23.5 SweetVideo

项目：

https://github.com/Yebingiscn/SweetVideo

## 定位

SweetVideo 是目前最重要的 **HarmonyOS 原生播放器实现参考**。

相比 NextPlayer：

```text
NextPlayer
→ 告诉我们“产品应该怎么用”

SweetVideo
→ 告诉我们“HarmonyOS 上具体怎么实现”
```

这是两个不同角色。

## 重点研究内容

### 1. AVPlayer / MPV 双引擎架构

SweetVideo 已经实现类似：

```text
PlayerControllerInterface
        │
 ┌──────┴──────┐
 │             │
AVPlayer      MPV
```

这是本项目 `PlayerEngine` 设计的重要参考。

学习：

- 两套 Engine 如何被同一套 UI 调用。
- Engine 切换如何管理状态。
- 当前媒体如何在 Engine 间传递。
- Controller 生命周期如何组织。

不要直接复制其全部接口，因为 SweetVideo 功能远超本项目需求。

本项目要做的是：

> 从其成熟架构中提取最小子集。

### 2. MPV Surface 生命周期

这是高优先级学习对象。

需要重点研究：

- Surface 创建。
- Surface attach。
- Surface detach。
- 页面退出。
- 页面返回。
- 横竖屏。
- Surface 重建。
- MPV 实例销毁。
- MPV 实例复用。

目的：

避免：

```text
黑屏
有声音无画面
Surface 泄漏
返回后无法继续播放
重复初始化崩溃
```

### 3. MPV Engine Adapter

SweetVideo 已经经历了真实播放器迭代，并处理了：

- loadfile replace。
- buffering。
- hardware decode mode。
- MPV state。
- callback。
- network state。

初版重点学习其：

```text
状态机
事件解绑
load generation
异步请求防竞态
```

而不是简单照抄所有业务逻辑。

### 4. 字幕

学习：

- 内嵌字幕。
- 外挂字幕。
- ASS。
- 字幕 Track。
- 字幕延迟。
- 字幕 Style 与 MPV 的交互。

初版只实现：

```text
Track Select
External Subtitle
Delay
Basic Size
```

不要照搬：

- 副字幕。
- 3D 字幕。
- 高级样式编辑器。

### 5. 音轨

参考：

- 音轨枚举。
- 当前音轨同步。
- UI 选择 → MPV 设置。

### 6. HarmonyOS 手势

参考：

- 音量。
- 亮度。
- Seek。
- 长按。
- 横竖屏。

从中选择最符合 NextPlayer 使用习惯的部分。

### 7. API 26 FolderSelection

后续版本重点参考：

```text
DocumentSelectMode.FOLDER
allowsMulFolderSelection
persistPermission
activatePermission
递归目录扫描
```

初版 API 24 不实现，但代码位置和实现方式已经明确，可以避免未来重新调研。

### 8. Anime4K

SweetVideo 已经在 HarmonyOS MPV 环境实际使用：

```text
Anime4K_Clamp_Highlights
Anime4K_Restore_CNN_M
Anime4K_Upscale_CNN_x2_M
AutoDownscalePre
```

并通过 MPV GLSL Shader 接口启用。

因此未来 Anime4K 属于成熟方案复用，而不是研发型工作。

## 明确不复用的部分

SweetVideo 功能非常丰富，但本项目首版不要引入：

- VIP / 用户系统。
- IPTV。
- DVD。
- Blu-ray。
- ISO。
- VRR。
- 智能倍速。
- ArtCNN。
- 副字幕。
- 3D Subtitle。
- 大量播放设置。
- 网络串流页面。
- 文件管理能力。

原因：

> 这些功能会明显扩大项目规模，但并不改善首版本地播放的核心体验。

---

# 23.6 Kazumi

项目：

https://github.com/ErBWs/Kazumi

HarmonyOS 分支：

https://github.com/ErBWs/Kazumi/tree/feat-ohos

## 定位

Kazumi 不适合作为本项目架构基础，因为：

- 使用 Flutter。
- UI 技术栈不同。
- 业务定位不同。

但是它对：

```text
MPV
硬件解码
Anime4K
Shader
```

有很高参考价值。

## 重点学习内容

### Anime4K Shader 资源组织

其工程中已经包含：

```text
Anime4K_Restore_CNN_S
Anime4K_Restore_CNN_M
Anime4K_Restore_CNN_VL

Anime4K_Upscale_CNN_x2_S
Anime4K_Upscale_CNN_x2_M
Anime4K_Upscale_CNN_x2_VL

Anime4K_AutoDownscalePre_x2
Anime4K_AutoDownscalePre_x4
Anime4K_Clamp_Highlights
```

后续设计：

```text
效率
→ S

质量
→ M
```

可以直接基于这些成熟组合测试。

不建议首版支持 VL，因为移动 GPU 负载明显更高。

### MPV HarmonyOS 适配

如果 mpv-arkts 出现某些：

- Flutter 版本能播。
- ArkTS 版本不能播。

的差异，可以用于对比底层实现。

---

# 23.7 Anime4K

项目：

https://github.com/bloc97/Anime4K

## 定位

未来画质增强功能的直接技术来源。

项目本身提供成熟 GLSL Shader。

本项目不开发自己的：

```text
CNN 模型
Upscale Algorithm
Sharpen Algorithm
Restore Algorithm
```

而是：

> 直接使用 Anime4K 官方 / 成熟发行的 Shader Chain。

## 后续实现方式

```text
MpvPlayerEngine
       ↓
MPV glsl-shaders
       ↓
Anime4K Shader Chain
```

UI 保持：

```text
Anime4K
关闭
效率
质量
```

用户不需要理解：

- Restore。
- Upscale。
- CNN size。
- passes。

## License

Anime4K 为 MIT License。

发布时：

- 保留 License。
- 在 Third-party Licenses 中注明来源。

---

# 23.8 JellyFin_HarmonyOS

项目：

https://github.com/chashaochang/JellyFin_HarmonyOS

## 定位

不复用其播放器内核，但值得学习 HarmonyOS 播放交互。

其播放器使用 ijkPlayer，因此：

> **不把 ijkPlayer 引入本项目。**

## 重点学习内容

### 1. HarmonyOS Player UI

学习：

- 横屏布局。
- 竖屏布局。
- 控件位置。
- 控制条。
- 锁定。

### 2. 手势

参考：

- 音量。
- 亮度。
- Seek。
- 长按倍速。

### 3. AVSession

未来如果加入后台播放，可以参考：

- HarmonyOS AVSession。
- 系统播放卡片。
- 通知栏控制。

### 4. Tablet

其平板 / PC 适配可以帮助我们判断：

- 横屏控件尺寸。
- 双栏宽度。
- 字体密度。
- 操作区域。

---

# 23.9 FinVideo

项目：

https://github.com/OHPG/FinVideo

## 定位

辅助性的 HarmonyOS 视频应用参考。

不作为首版核心依赖。

## 可学习内容

- ArkUI 视频类应用布局。
- Tablet 响应式布局。
- 音轨 / 字幕 UI。
- 视频详情与播放器跳转。
- HarmonyOS 原生视觉风格。

不学习：

- Jellyfin / Emby / Plex Server 架构。
- 服务器账号体系。
- 网络媒体元数据逻辑。

---

# 23.10 libsmb2-ohos

项目：

https://github.com/isaced/libsmb2-ohos

## 定位

网络版本 SMB 的首选基础组件。

**初版不引入依赖。**

只是明确未来路线，避免网络阶段重新从零研究。

## 可以直接复用的能力

目前组件已经提供：

- SMB2。
- SMB3。
- Share。
- Directory List。
- Stat。
- 用户名。
- 密码。
- Domain。
- N-API worker。

因此未来不要：

```text
自己实现 SMB 协议
自己移植 libsmb2
```

## 未来需要补的能力

视频播放需要：

```text
open()
readAt(offset, length)
close()
```

现有高层 API 更偏完整文件读取，因此未来可能需要在其 native wrapper 上补一个薄层。

最终：

```text
libsmb2-ohos
     ↓
readAt
     ↓
Local HTTP Range Proxy
     ↓
MediaItem
     ↓
PlayerEngine
```

播放器层无需知道 SMB。

---

# 23.11 mpv-android

项目：

https://github.com/mpv-android/mpv-android

## 定位

MPV 用户体验与 MPV 参数设计参考。

不是 HarmonyOS 实现参考。

## 重点学习

未来需要高级 MPV 设置时，优先研究：

- hwdec。
- vo。
- audio output。
- subtitle。
- track。
- scale。
- interpolation。
- cache。

UI 不需要把所有 mpv 参数直接暴露给用户。

原则：

> 桌面 MPV 有 100 个选项，不代表移动 App 需要 100 个设置开关。

---

# 23.12 HarmonyOS-Haps

项目：

https://github.com/Zitann/HarmonyOS-Haps

## 定位

作为 HarmonyOS 开源生态的项目索引。

用途：

- 查找播放器。
- 查找媒体应用。
- 查找文件访问示例。
- 查找 HarmonyOS 原生 UI 项目。
- 查找新出现的 MPV / FFmpeg / NAS 方案。

它本身不作为依赖。

开发过程中若遇到 HarmonyOS 特有问题：

```text
文件系统
媒体库
Surface
平板 UI
AVSession
后台播放
```

可以先从该索引寻找已有成熟项目，而不是直接自己研究底层。

---

# 23.13 参考项目优先级

开发过程中不要平均花时间研究所有仓库。

优先级：

## Tier 1：必须深入阅读

```text
mpv-arkts
SweetVideo
NextPlayer
```

对应：

```text
播放内核
HarmonyOS 实现
产品体验
```

## Tier 2：特定问题再看

```text
libmpv-ohos-build
JellyFin_HarmonyOS
Kazumi
```

对应：

```text
MPV native
HarmonyOS 播控
Anime4K
```

## Tier 3：后续版本

```text
Anime4K
libsmb2-ohos
FinVideo
mpv-android
HarmonyOS-Haps
```

不要在首版阶段投入过多时间。

---

# 23.14 “直接复用”与“学习参考”的边界

为了避免开源 License 和项目维护问题，需要明确区分。

## 可以作为依赖直接使用

优先：

```text
mpv-arkts
```

未来：

```text
libsmb2-ohos
Anime4K Shader
```

## 可以阅读并参考架构

```text
SweetVideo
NextPlayer
JellyFin_HarmonyOS
FinVideo
Kazumi
```

## 如果直接复制代码

必须：

- 检查原项目 License。
- 保留 Copyright。
- 保留 License Notice。
- 确认 GPL 兼容。
- 在 README / Third-party Notice 标注来源。

不要：

> 把 GPL 项目的一大段代码复制进项目后，却当成自己原创代码。

本项目本身计划 GPL-3.0，可以降低 GPL 项目间代码复用的 License 冲突，但仍然需要规范保留版权信息。

---

# 23.15 开发过程中如何使用这些参考项目

推荐工作方式：

```text
遇到需求 / Bug
     ↓
先确认 HarmonyOS 官方 API
     ↓
查看 Tier 1 项目是否已有成熟实现
     ↓
存在
 ┌───┴───┐
 │       │
可依赖  只能参考
 │       │
直接用  提取最小实现思想
 │       │
 └───┬───┘
     ↓
写入本项目
     ↓
API 24 实机验证
```

例如：

### “MPV 返回页面黑屏”

不要马上重新设计 Surface 生命周期。

顺序：

```text
1. 查看 mpv-arkts
2. 查看 SweetVideo Surface 生命周期
3. 对比当前实现
4. 找差异
5. 修本项目
```

### “需要 Anime4K”

不要自己研究超分算法。

顺序：

```text
1. Anime4K 官方 Shader
2. Kazumi 的 S/M/VL 组合
3. SweetVideo 的 HarmonyOS MPV 加载方式
4. 在目标平板测试性能
```

### “未来要 SMB”

不要写 SMB。

顺序：

```text
1. libsmb2-ohos
2. 验证 browse
3. 补 readAt
4. HTTP Range Proxy
5. MediaItem
```

---

# 23.16 参考项目研究成果应沉淀

开发时若从外部项目确认了关键实现，应将结论写入项目：

```text
docs/
  architecture.md
  mpv-notes.md
  harmony-file-access.md
  third-party.md
```

至少记录：

```text
问题
参考项目
参考文件
采用方案
为什么这么做
License
```

这样未来不会再次从零调研同一个问题。

---

# 23.17 本地历史工程审查结论

已审查本地历史工程：

```text
NextPlayer_ohos
```

该工程是早期技术验证和播放器实验工程，不是本项目的需求基线，也不作为可直接迁移的应用骨架。任何复用都必须先满足本规划，不因历史工程已经实现某项能力而将该能力加入当前版本。

## 可以迁移或改写复用

以下内容与当前规划一致，可在新单 Module 工程中按最小范围迁移，并保留来源记录：

- AVPlayer 的状态序列、异步回调代次隔离、Surface 绑定时序与幂等释放思路。
- `MediaSource` 中 URI、FD、offset、length、`closeFd` 的所有权模型，按本规划收敛为 `OpenedMediaSource`。
- 播放命令串行化、引擎切换快照、重新打开 FD 和异常清理机制。
- MPV 的 `fd://` / slice 输入映射、音轨/字幕轨转换和外挂字幕命令，改写到直接 `mpv-arkts` 依赖之上。
- 播放页的 Seek、亮度、音量、锁定、控件自动隐藏等交互逻辑；迁移时拆成小组件，不复制整页。
- 媒体标识哈希、轻量 Preferences 存储思路以及与当前验收目标一致的契约测试、测试样本说明和实机证据模板。

## 只作为故障参考或冻结兜底

历史工程中的自定义 libmpv、FFmpeg、libplacebo、OHCodec、N-API 构建链及相关 patch 已经证明若干 API 24 可行性，包括 EGL/OpenGL + OHCodec 对紫屏问题的规避、运行时 Surface 绑定和有序销毁。

这些内容不进入默认工程，也不预先复制。只有直接 `mpv-arkts` 在 P0 出现已复现、已定位且上层无法规避的 blocker 时，才从以下最小点开始对照：

1. Surface 运行时绑定与重建。
2. MPV shutdown 事件后的异步销毁顺序。
3. Vulkan 与 EGL/OpenGL 输出差异。
4. OHCodec 包装层与硬解参数。

若最终必须启用自定义 native 栈，应单独批准其维护成本，并补齐固定源码版本、构建复现、SBOM、第三方 License 和发布二进制审计。

## 明确不迁移

- 调试性质的 `MainPage`、HTTP 示例、URL 播放入口及 `INTERNET` 权限。
- 对用户暴露的 `AUTO` 引擎模式和复杂自动回退启发式；初版只提供“系统播放器 / MPV”，默认系统播放器，失败时由用户选择“使用 MPV 重试”。
- 历史工程的 `entry + commons` 多 Module 结构、整份大型 `PlayerPage` 和不属于当前页面设计的 UI。
- native 源码树、下载缓存、编译缓存、预编译产物和历史 HAP。
- 任何签名配置、证书或凭据值。
- 仅保存哈希键与进度、无法支撑标题和 URI 恢复的旧版播放历史实现。

## 历史证据的使用边界

历史工程已经提供 API 24 上 AVPlayer、定制 MPV、本地 MKV、基础控制、部分生命周期和轨道 UI 的可行性证据。其 native 构建闭包还包含 dovi_tool/libdovi、libplacebo、FFmpeg、mpv 与 OHCodec，可作为 HDR/Dolby 排错和成本评估参考；但历史文档明确没有形成 Dolby Vision 真机能力或认证证据。这些资料可缩短排错，不能替代新工程使用“直接 `mpv-arkts`”路线的验收，也不能把尚未实机验证的 HDR/DV/多轨/外挂字幕能力标记为完成。

---

# 24. 权限原则

最小权限。

只申请当前功能真正需要的权限。

原则：

```text
能 READ 就不申请 WRITE
能用户 Picker 授权就不申请全盘权限
特殊 ACL 仅在用户明确批准且系统最小能力确实需要时申请
```

首版不提供文件删除/重命名，因此不申请任何文件写入权限。

初版本地播放本身不需要 `INTERNET` 权限。2026-09-18 获批的 FTP / WebDAV 阶段已新增 `ohos.permission.INTERNET`；该授权不包含媒体写入、远端修改、后台扫描、凭据持久化、SFTP 或 SMB。

2026-09-19 用户批准新增持久本地目录，因此允许再申请且只申请 `ohos.permission.FILE_ACCESS_PERSIST`，仅持久化用户通过系统 Picker 明确选择的目录 URI，并只启用 READ_MODE。仍不申请 `READ_IMAGEVIDEO`、`ACCESS_USER_FULL_DISK`、公共目录读写或其他媒体/文件权限；如果 ACL 签名或目标设备 FolderSelection 能力不成立，功能应明确不可用并保留单文件 Picker，不得扩大权限绕过。

---

# 25. 开发阶段

## P0：技术验证

状态（2026-09-14）：API 26 构建、签名和 API 24 设备安装启动已通过；AVPlayer 与 MPV 基础音画均由用户确认正常。直接 `mpv-arkts` 的“重选后有声无画”与周期性 `seek(0)` 已完成定位和上层修复；初次播放、同 Surface 连续 5 次重开、时间轴操作、AVPlayer↔MPV 切换、播放器关闭再打开、桌面往返、后台恢复及横竖屏 resize 均已通过用户验收，并有相应脱敏日志。桌面图标曾因 `EntryAbility` 缺少 Home launcher skill 而被系统绑定到 `AppDetailAbility`；已在 manifest 中补充标准 action/entity，覆盖安装后用户确认桌面图标直接进入播放器。P0 尚未完成的项目保持为跨引擎 FD 关闭直接证据、独立 Surface 销毁/重建、MP4/MKV H.264/H.265、MKV+ASS 及 AVPlayer 失败后的显式 MPV 重试，详见 `docs/design/p0-validation.md`。

目标：

确认项目最核心技术在 API 24 平板上成立。

内容：

```text
创建 ArkTS 工程
确认 API 26 编译、API 24 向下兼容、安装与独立调试签名基线
直接集成 mpv-arkts（不带入旧 native 栈）
建立最小 AVPlayer / MPV 对照页
通过 DocumentViewPicker 打开本地文件
统一 FD / offset / length / closeFd 所有权
验证 MPV Surface、硬解、字幕与 Seek
验证 AVPlayer 基础播放与失败提示
验证横竖屏、后台→前台、Surface 重建
连续执行进入/退出及同文件重开测试
记录日志、设备信息和逐项验收证据
```

验收：

- API 26 SDK 构建成功，产物可在 API 24 平板安装。
- AVPlayer 播放正常。
- MPV 播放正常。
- MKV + ASS 可以通过 MPV 正常播放。
- DocumentViewPicker 文件可以分别交给两种引擎，关闭责任明确，无可观察 FD 泄漏。
- MPV 至少连续 5 次打开→播放→退出→重开无黑屏、紫屏、卡死或崩溃。
- 后台→前台、横竖屏和 Surface 重建后播放可继续或可控恢复。
- AVPlayer 无法播放测试文件时给出“使用 MPV 重试”，不自动静默切换。
- P0 证据文档明确区分“通过”“失败”“未测试”，历史工程结果不得代替本轮结果。

P0 失败处理：

1. 先确认使用方式、API 版本、ABI、权限、FD 所有权和 Surface 生命周期。
2. 再对照 `mpv-arkts` 上游接口与历史工程中已验证的生命周期处理。
3. 只有稳定复现上层无法规避的 blocker，才提出启用旧自定义 native 栈的变更申请。
4. 未经规划确认，不得直接复制 20GB 级 native 工作区或切换技术路线。

预计：

```text
2–4 个有效开发日
```

---

## P0.1：MPV 有声无画稳定性阻断修复

状态（2026-09-14）：核心阻断修复与本轮真机验收通过。设备日志先后定位到重选媒体时新 MPV 会话缺少 Surface attach，以及复用 Player/Surface 后 ArkUI Slider 的程序性 `End` 被误判为用户操作并周期性提交 `seek(0)`。当前实现会等待 Surface attach 后首次打开，在有效 Surface 上复用同一 Player/XComponent，并以 Slider `Begin` / `Moving` / `End` / `Click` 的一次性状态机隔离用户手势与程序化位置同步。用户确认初次播放、重选和时间轴操作可用；最终日志记录同一 MPV session 的 attempt 2 成功 `file-loaded`，位置从 568 秒继续增长至 572.54 秒，`hwdec-current=ohcodec`，没有 `Missing surface` 或自动零秒 Seek。P0.1 的阻断解除，允许开始 P0.5 真机能力探针；P0 的剩余生命周期与格式矩阵仍单独保留为待验收。

问题定义：

- 同一本地视频经 AVPlayer 可正常出画、出声，经直接 `mpv-arkts` 再次出现有声音、无画面。
- 当前 `hwdec-current=no` 只证明硬件解码未实际启用，不等于无画面的根因；软件解码路径也必须出画。
- 当前优先假设为：播放器 `open` 与 `PlayerSurface` 挂载/NativeWindow 绑定存在竞态，或默认 VO、GPU context 与目标 API 24 设备不兼容。硬解/OHCodec 问题作为独立分支，在软件解码画面恢复后再验证。
- 已获得的当前证据为：首次重选故障确有 `Missing surface pointer` / `Video: no video`；复用 Surface 后第二媒体只发生一次 `start-file` / `file-loaded`，并成功初始化 `ohcodec`，但重复的应用侧 `seek(0)` 导致连续 `PLAYBACK_RESTART`。因此现阶段不需要先改 VO/GPU 配置，先验收已安装的生命周期与时间轴修复。

执行与取证顺序：

1. 使用当前已安装的诊断版本复现：选择 MPV、打开同一文件、等待至少 10 秒、执行“检查硬解状态”；设备在线时由执行会话直接通过 HDC 获取新鲜 HiLog，不要求用户手工转抄可自动取得的日志。
2. 同时记录 Surface 组件出现/消失和 native attach/detach，MPV 的 `FILE_LOADED`、`VIDEO_RECONFIG`、`PLAYBACK_RESTART`、`END_FILE`，以及 `current-vo`、`vo-configured`、`vid`、`aid`、`video-codec`、`video-format`、`video-params`、`video-out-params`、`width`、`height`、`estimated-vf-fps`、`hwdec-current`、decoder/VO 丢帧计数；日志继续隐藏文件名、URI 和真实路径。
3. 先检查依赖实现和当前页面时序，确认 Player 创建、`PlayerSurface` 挂载、Surface 绑定与 `player.open()` 的先后关系；若存在先 open 后挂载的竞态，改为明确等待 Surface 可用后再加载，且在引擎切换、页面退出和重进时保证旧 Surface/Player 成对释放。
4. 若时序正确但仍无画面，保持软件解码，显式对照 `vo=gpu-next` + `gpuContext=ohos` 的 OpenGL/EGL 路径；它是旧工程已有真机证据的优先基线。必要时再把 `gpuContext=ohosvk` 作为单独实验，不把多个变量合并修改。
5. 使用 `hwdec=false` 明确隔离渲染与 OHCodec：软解能出画后再恢复 `hwdec=true`，检查硬解协商、OHCodec 和 NativeWindow；不得用“硬解为 no”解释软解黑屏。
6. 可参考旧工程已验证的 Surface 生命周期、EGL/OpenGL 与 OHCodec 经验，但仍使用直接 `mpv-arkts`，不得为了复用切回或复制旧自定义 native 栈。
7. 每次只改变一个变量，保留“配置—日志—真机结果”对照。若公开 ArkTS 配置和生命周期修复后仍稳定失败，再把最小复现、依赖实现证据和变更成本交回规划会话决定是否启用 fallback。

验收：

- 同一测试文件在 MPV 中稳定同时出画、出声；`hwdec-current=no` 时也必须通过软件解码正常显示，而不是黑屏或只有声音。
- 至少连续 5 次冷启动/打开/退出/重开成功，并覆盖 AVPlayer↔MPV 切换、页面离开再返回和一次 Surface 重建；不得出现黑屏、紫屏、卡死或崩溃。
- `hwdec=true` 时准确记录实际硬解是否启用；若设备或编码不支持硬解，应明确显示“软件解码”，但不把硬解未启用本身判定为播放失败。
- 修复后重新构建、签名、安装到 API 24 目标设备并完成真机复测，保存关键脱敏日志，并更新 `docs/design/p0-validation.md` 的通过/失败/未测试状态。
- 在本节验收全部通过前，不开展 HDR/Dolby 实播探针或依赖设备结论的播放器架构接入；允许先完成第 39 节定义的、不接入页面和具体 Engine 的隔离 P1 架构基础。

预计：

```text
0.5–2 个有效开发日
```

---

## P0.5：HDR、Dolby Vision 与 Dolby 音频能力探针

状态（2026-09-15）：无人值守准备工作已完成，并已进入真机筛查。HLG10 首轮已由用户结束：AVPlayer 无法播放（原因未隔离）；MPV 可播放并报告 `hwdec=ohcodec`，用户观察颜色无明显偏差、扬声器可听。首轮当时显示模式无法分辨；用户在 PQ10 对照后判断 HLG 播放未触发 HDR，这只描述本轮样片观察，不表示设备不支持 HLG。PQ10 首轮已完成：仅 MPV 播放/颜色正常，用户观察系统/显示模式明显切换至 HDR；AVPlayer 对同一样片仍无法播放。近期日志确认 MPV 输入 `hevc`、7680×4320、估计 50 fps、`bt.2020 / pq / bt.2020-ncl`，输出 PQ、`hwdec=ohcodec`，音频 `aac_latm` 并输出 float/stereo/48 kHz；profile、pixel format、位深、mastering display、MaxCLL/MaxFALL、`activeSurfaceSignal` 未知。AVPlayer 的失败原因/输出未知。用户确认实播的是所给 DVB 官方下载样片，设备日志长度 37,517,844 bytes 与 staging 候选一致；本地源文件与 staging 副本的 SHA-256 均为 `33773E7275B83976B0D9A19D3AED47AA0FEDB1280BA2019FE3DD344A05DA8D83`，188-byte TS packet-start sync 检查通过。设备端未计算 SHA-256，不能描述为设备字节级或密码学同一性已证实；完整 HDR10 静态 metadata 也未核验。本轮未发现可信 `ffprobe`/MediaInfo 等现成解析器，未安装工具。上一轮 MPV 解码像素格式诊断补丁已完成 API 26 类型检查、签名 HAP 构建并覆盖安装；最后的 HDR10 元数据诊断补丁也已完成并覆盖安装，HAP SHA-256 为 `5FA1EB4AF4D12E0DDBFF457951075D8A06FD2C7AF622BEEE6EC3696572242BFE`（38,404,671 bytes），`Index.ets` SHA-256 为 `A9C8823E66333B7942C8CA01733567DAA0A885476633BB215055F15ABD837BA5`。第三轮、最终 PQ10 MPV 实播已完成：用户观察画面正常并确认 HDR 触发；日志报告 `videoDecodedHwPixelFormat=p010`、`videoDecodedAverageBpp=24.000`，`videoDecodedMinLuma`/`videoDecodedMaxLuma`/`videoDecodedMaxCLL`/`videoDecodedMaxFALL` 均为 `0.000`，目标参数为 `videoTargetPrimaries=bt.2020`、`videoTargetTransfer=pq`、`videoTargetPixelFormat=fbo`，`videoBitDepth` 仍为 `unknown`；播放位置约从 0.54 秒推进至 5.74 秒，未见 Surface/seek 错误。PQ10/HDR10 同类诊断到此关闭：MPV 已达到“至少一个引擎正确出画”的阶段验收，但不宣称完整 HDR10/10-bit/静态 metadata/面板原生输出。T4 下一格式只做一次许可明确的小体积 HDR Vivid 样片 AVPlayer/MPV 对照；若 HDR Vivid 或 Dolby 样片无法取得公开再分发授权，则记录阻断并进入 T5 保守路线评审。

剩余样片边界（2026-09-15）：UWA 官方技术资料页仍明确要求会员账号权限，HDR Vivid 自测/认证码流没有公开可直接留存与再分发的许可；Dolby Vision 与 Dolby 音频候选同样没有取得满足本地离线测试要求的公开授权样片。因此 HDR Vivid、DV Profile 5/8/7、AC-3/E-AC-3/TrueHD/Atmos 矩阵继续标记为“合法样片访问阻断/未测试”，不得写成设备或引擎不支持。根据用户此前“需要用户操作时可先执行后续规划”的指示，允许进入 T5 的保守路线实现，但 P0.5 不标记为完整完成；获得合法样片后仍须回到本矩阵补验。

T5 保守路线约束：保持双引擎与用户显式选择，不按扩展名、文件名或 `hdrType=none` 自动推断 HDR/Dolby 格式；只有系统 metadata 明确报告 HDR Vivid 时才将其作为 AVPlayer 系统路径的输入事实。AVPlayer 失败时提供显式“使用 MPV 重试”，不静默切换。MPV 沿用已验证的 `gpu-next` / `ohos` 与实际 `hwdec-current` 记录，未取得的 profile、位深、静态 metadata、原生输出和 Dolby 状态保持 `unknown`。不启用历史 native 栈，不承诺 Dolby 原生输出、认证或商标状态。

目的：

在正式播放器架构和 UI 扩大之前，确认当前 `mpv-arkts@1.0.0` 与目标 API 24 平板的能力上限，避免后期才发现需要更新或自建 native 栈。

内容：

- 增加不记录文件名/URI 的媒体与输出诊断：视频 codec、bit depth、primaries、transfer、matrix、HDR/DV profile、硬解、实际输出参数；音频 codec、profile、声道布局、采样率、实际输出格式。
- 准备并登记来源合法的小体积样片：HDR10、HLG、HDR Vivid、DV Profile 5、DV Profile 8.1、DV Profile 7 MEL/FEL、AC-3、E-AC-3、E-AC-3 JOC、TrueHD、TrueHD Atmos。
- 同一样片分别走 AVPlayer 与 MPV，记录“无法打开 / 有声无画 / 有画无声 / 色彩错误 / 正常映射 / 原生输出未证实”。
- MPV 对比默认渲染、`gpu-next`、OpenGL `ohos` 与 Vulkan `ohosvk`；只测试上游公开配置和 property/command，不改 native。
- 在 SDR 和设备可用 HDR 显示模式下分别检查；HDR 截图不能单独作为正确性的证据。
- 形成 `docs/design/hdr-dolby-capability.md`，给出每种格式、引擎、输出设备的证据矩阵和后续路线建议。

验收：

- HDR10 / HLG 在至少一个引擎正确出画，HDR 显示不可证实时必须有正确 SDR tone mapping。
- HDR Vivid 通过 AVPlayer 在设备支持范围内验证；不支持时记录能力查询和失败方式。
- DV Profile 5 / 8.1 通过 MPV 正确出画；允许输出为 HDR10/PQ 或 SDR，但必须记录实际映射模式。
- DV Profile 7 至少验证 HDR10 基础层回退；MEL/FEL 完整性分开记录。
- AC-3、E-AC-3、TrueHD 通过 MPV 在平板扬声器或耳机可听且声道映射安全。
- Atmos/JOC 只记录元数据与输出路径，不把普通 PCM 出声认定为 Atmos 渲染。
- 若当前依赖不能满足首版硬目标，提交最小 blocker 证据、上游版本差距和成本，不直接启用历史 native 栈。

预计：

```text
2–4 个有效开发日
```

---

## P1：播放器核心架构

状态（2026-09-17）：T5 与 T5.1 的代码、契约检查和 API 26 构建已完成；T6 第一批已把运行时组合根接入正式 `PlayerPage`，并把默认入口切到 `HomePage`。已保留 MediaItem、OpenedMediaSource、输入/输出信息、PlayerState、PlayerEngine 与串行 PlayerController 边界，新增可复用 AvPlayerEngine、MpvPlayerEngine、LocalMediaSourceResolver、DefaultPlayerEngineFactory 和运行时组合根；Controller 已接入两引擎的 open/play/pause/seek/speed/stop/release 生命周期。MPV open 由 MPV ready、native Surface attach 和 pending source 的幂等 `tryOpen()` 统一门控；T5.1 又以 MPV 专用窄回调把现成 Surface controller 从组合根交给宿主，并在 release 时解除绑定和 listener。Controller 用 `try/finally` 保证 resolver-owned FD 清理，即使 Engine release 抛错也不跳过；AVPlayer open 失败清理 active Engine 后，用户仍可显式执行 `switchEngine('mpv')`，并为同一 MediaItem 重新解析新 FD，未引入自动 fallback。音频声道事实固定为 P0 已验证的 `audio-out-params/channels`。T6 的真实 Picker 路由、双引擎 Surface 和 Presenter 控件已接线并通过静态检查及 API 26 签名构建；普通 MP4/H.264 的两引擎音画、播放/暂停、单次 Seek 和返回均已真机通过，PQ10 也已确认 AVPlayer 失败时不自动切换、用户点击后 MPV 重试音画正常并触发 HDR。Surface 独立销毁/重建、FD 关闭与完整资源释放仍无独立证据。P0.5 的真实 HDR/Dolby 矩阵仍未完整完成，详情见 `docs/design/p1-player-architecture.md` 与 `docs/design/t5-player-engine-adapters.md`。

内容：

```text
MediaItem
OpenedMediaSource
MediaSourceResolver
MediaPlaybackInfo
PlaybackOutputInfo
PlayerState
PlayerEngine
AvPlayerEngine
MpvPlayerEngine
PlayerController
```

完成：

- open。
- play。
- pause。
- seek。
- speed。
- position。
- duration。
- release。

验收：

两个 Engine 使用同一套 Player UI 控制逻辑；所有 open / switch / release 命令串行执行，过期异步回调不能覆盖新会话状态，引擎切换仅保证恢复播放位置和播放/暂停状态。

预计：

```text
2–3 个有效开发日
```

---

## P2：首页和本地媒体

状态（2026-09-18）：P2 独立 UI、媒体 Repository/Source 边界、DocumentViewPicker 适配与 Continue Watching 持久化闭环已完成；T6 已将 `EntryAbility` 默认入口切到 `HomePage`，Picker 条目和继续播放记录均只允许通过显式 AVPlayer/MPV 按钮进入 PlayerPage。系统视频 PhotoAccessHelper 方案曾完成代码与构建，但设备安装门确认 `READ_IMAGEVIDEO` 为普通应用不可申请的 `system_basic` 权限，现已完整撤销，不使用特殊签名或 ACL。API 24 本地媒体只经用户显式 Picker 授权。修正版 API 26 构建、18 项检查、设备覆盖安装和启动通过；Picker、真实播放、继续播放、设置持久化及 UI 视觉仍按合并验收流程由用户确认。详见 `docs/design/p2-home-local-media.md` 与 `docs/design/t6-player-closed-loop.md`。

内容：

- HomePage。
- 文件夹式视觉结构。
- DocumentViewPicker。
- Continue Watching。
- 悬浮 Home / Settings Tab。
- 平板双栏 UI。

验收：

用户可以：

```text
打开 App
→ 找到视频
→ 进入播放器
```

预计：

```text
2–4 个有效开发日
```

---

## P3：完整播放控制

状态（2026-09-18）：P3 的单一 Presenter 边界、P1 PlayerState 映射、播放/暂停、毫秒时间轴、单次 Seek、±10 秒、倍速、系统控制注入、锁定与 generation 保护的自动隐藏已完成；T6 已将 `ControllerPlayerPresenter` 接入真实 `PlayerController`，PlayerPage 增加 AV/MPV XComponent Surface、严格路由校验、AV 失败后的显式 MPV 重试和离页释放。普通 MP4/H.264 的两引擎画面/声音、播放/暂停、单次 Seek 和返回均已真机通过；PQ10 的 AVPlayer 错误态、无自动切换、用户点击 MPV 重试后的正常音画和 HDR 触发也已通过。T6 第六批 P3-B 已把正式 PlayerPage 的系统控制改为 Ability-owned `LocalStorage` 注入的真实窗口适配器：亮度、全屏/系统栏、automatic/landscape/portrait 方向使用公开 Window API；系统音量因 API 24/26 公开 `setVolume` 需要 `ACCESS_NOTIFICATION_POLICY` 而保持明确 unavailable。代码、P3/P3-B 静态检查和 API 26 编译/打包/签名已完成；P3-B 亮度/全屏/方向、离页恢复、真实设备效果仍待真机验收，不写成通过。详见 `docs/design/p3-player-controls.md` 与 `docs/design/t6-player-closed-loop.md`。

内容：

- 播放/暂停。
- Seek bar。
- ±10 秒。
- 倍速。
- 音量。
- 亮度。
- 横向 Seek 手势。
- 全屏。
- 屏幕方向。
- 锁定控制。
- 控件自动隐藏。

自动检查覆盖纯逻辑、路由隔离、窗口控制百分比/方向映射、恢复幂等、权限/依赖、P0 Index 哈希和受保护 P0/P1/P2 源文件哈希。真实视频输出、Surface、系统音量/亮度、全屏/方向、手势手感、自动隐藏时序、深浅色、大字号及横竖屏布局均不得因代码或构建通过而标记完成。

预计：

```text
3–4 个有效开发日
```

---

## P4：音轨和字幕

状态（2026-09-18）：P4 隔离模型、命令端口/Presenter、独立预览页、DocumentViewPicker 临时 URI 边界和纯逻辑/静态保护检查已完成；P4-A 已把 MPV 内嵌轨道发现及正式轨道面板接入 `PlayerPage`。修复版真机复验确认普通 MP4/H.264 在 AVPlayer、MPV 中打开/关闭面板前后音画连续，系统/页内返回先关闭面板并停留在播放页；MPV 能发现当前音轨，无内嵌字幕时正确显示“暂无字幕轨”，AVPlayer 正确显示能力未知。真实多音轨切换、内嵌字幕选择/关闭及渲染、外挂字幕授权、SRT/ASS、延迟/字号效果、媒体/引擎切换后的重新发现、完整资源释放和无障碍/视觉仍待验收，详见 `docs/design/p4-tracks-subtitles.md`。

P4-B（2026-09-18）：代码、检查、API 26 编译/打包/签名完成，待用户真机验证。正式 `PlayerPage` 已接通外挂字幕 Picker、字幕延迟和基础字号/缩放；MPV 命令端口使用公开 `loadExternalSubtitleTrack` / `native.setProperty`，Picker URI 在命令端口内以只读 FD 映射为 `fd://`，不落状态；AVPlayer、MPV 未 ready 和命令 pending 明确 disabled。真实外挂字幕加载、字幕渲染、延迟和字号效果不写成通过结论。真实 AVPlayer/MPV 轨道发现、字幕授权与渲染仍待真机验收。

P4-B 第二轮真机失败记录（2026-09-18）：用户复验选择 SRT 后仍进入播放错误，页面文案为 `playback engine-event failed`。脱敏 app hilog 只确认 Picker 成功返回，未取得匹配 `mpv`/`subtitle`/`engine-event`/`fd`/`demux` 行，不能扩大为单一 native 错误结论。审查确认 `mpv-arkts@1.0.0` 的外挂字幕入口只声明字符串参数，`PlayerStream.error` 只声明无来源 `Stream<string>`；因此没有字符串吞错或猜测事件来源。最小修复把 Picker URI 用公开 `fileIo.openSync` 打开为临时只读 FD，传递 `fd://<fd>`，在字幕替换或 Controller/Player 释放后关闭；命令抛错、取消和无效会话均不持有 FD。待用户解锁后仅复验该失败点，并在失败时保留脱敏 MPV 日志。

P4-A 最终复审修正（2026-09-18）：正式 `PlayerPage` 的 AV/MPV XComponent 在面板开关时保持挂载；轨道面板系统返回和页内返回共享 `consumeInPageBack()`，先收起面板，仅在面板关闭后继续全屏/页面返回。修复构建的全部相关检查、API 26 编译/打包/签名及短真机复验已通过。该结果只覆盖普通 MP4/H.264 的两引擎音画连续、面板返回、MPV 单音轨发现/字幕空态和 AVPlayer 能力未知文案；外挂字幕、SRT/ASS、字幕延迟/字号、真实轨道切换/字幕渲染、AVPlayer 轨道映射、资源释放和 P5 仍不在本次通过范围内。

内容：

- 音轨列表。
- 字幕轨列表。
- 外挂字幕。
- SRT。
- ASS。
- 字幕延迟。
- 基础字幕大小。

实现限制：未知能力保持 unknown；选择和命令按稳定 track ID 操作。媒体改变时清空轨道/选择，切换引擎后等待重新发现，不跨引擎按列表位置映射。Picker URI 只在当前调用中传给命令端口，不读、不复制、不持久化，不新增权限。代码或构建通过不代表音轨切换、字幕授权或渲染已在设备成功。

预计：

```text
2–4 个有效开发日
```

---

## P5：HDR、Dolby Vision 与 Dolby 音频适配

前置条件：P0.5 能力矩阵完成并由规划会话确认实现路线。T5 已按 P0.5 的保守路线完成首批适配，但不等同于 P5 的实机能力验收完成。

内容：

- 媒体 HDR/DV/音频能力模型与诊断日志。
- AVPlayer 的 HDR/HDR Vivid 原生路径与 MPV 重试提示。
- MPV `gpu-next` / libplacebo HDR→HDR、HDR→SDR 与 DV Profile 5 / 8 映射配置。
- AC-3、E-AC-3、TrueHD 解码和安全声道选择。
- 播放信息页显示实际检测结果，例如 HDR10、HLG、HDR Vivid、DV Profile、音频 codec/声道；不显示未经证实的 Dolby 认证状态。
- 在设置页只暴露“自动 / 优先保留 HDR / 始终映射到 SDR”这类经过目标设备验证的少量选项；若系统无法可靠判断显示能力，首版只保留自动。

验收以第 22 节和第 28 节矩阵为准。

预计：

```text
5–8 个有效开发日
```

---

## P6：历史与稳定性

内容：

- 记忆播放位置。
- 继续播放。
- 播放完成状态。
- 崩溃修复。
- Surface 生命周期。
- 多次切换 Engine。
- 大文件。
- 长时间播放。
- 横竖屏反复切换。
- 后台 / 前台恢复。

P6-B（2026-09-18）已完成播放完成与返回首页闭环：`ended` 保留为公开播放状态，显式 stop 仍为 `stopped`/位置 0；P6-A HAP 从未安装，因此 schemaVersion=1 直接增加严格 boolean `completed`，不搭迁移框架。正常/暂停/checkpoint 保存 false，完成保存 true；已知 duration 的完成位置为 duration，未知 duration 保留最后有限非负位置。PlayerPage 每个 controller generation 只处理一次 ended，先提交完成快照到单一 Preferences 写队列，再 `router.back()`；不等待 flush 才释放 Engine/Surface/FD，离页普通保存不覆盖完成记录。Store load 等待 writeTail，HomePage 对 completed 记录不显示继续播放卡但保留记录，不新增完成列表、不清空历史、不自动重播/选引擎/打开 Picker。代码、`verify-p6-b.mjs` 及 P0/P1/T5/T5.1/P2/P3/P4/T6/P4-A/P4-B/P6-A 检查、API 26 ArkTS 编译、HAP 打包和签名已完成；最终 HAP 为 38,669,216 bytes，SHA-256 `E20A7BD68A1DBC180F891D89064FDF0554F806470104111424F0EDD546607B88`。真实播放到结尾、自动返回、完成记录落盘和重启行为待用户真机验证。

P6-C（2026-09-18，跨进程历史 URI 失效后的显式重选）：首轮真机复验确认同一进程返回首页、继续播放和进度恢复正常；关闭应用重新打开后继续播放卡仍存在，但历史 URI 无法重开，播放页显示“历史文件可能无法访问，请返回首页重新选择”。根因是 API 24 `DocumentViewPicker` 的 URI 授权未能跨进程/重启持续，历史只保存 URI/元信息，`OpenedMediaSource` FD 不持久化，重启时 `LocalMediaSourceResolver` 的 `fileIo.openSync(uri)` 失败。本机 API 26 SDK 声明 `DocumentViewPicker.select()` 仅返回 URI；`@ohos.fileshare.persistPermission()` 要求 `ohos.permission.FILE_ACCESS_PERSIST`，不符合普通应用边界，未采用、未申请 `READ_IMAGEVIDEO`/特殊 ACL、未复制媒体、未保存 FD。最小修复是在历史打开失败的 PlayerPage 错误区域增加用户显式“重新选择视频并恢复进度”按钮，复用现有 `DocumentViewPickerAdapter`；取消保持错误态，选择成功后使用新 URI/新 FD、当前显式引擎和原历史位置重开，不自动 Picker、猜标题、切引擎或 fallback。新增 `verify-p6-c.mjs`；全部 `scripts/verify-*.mjs` 通过（FTP transport 检查保留外部 curl 归档/arm64 库缺失的 BLOCKED 说明但退出成功），API 26 Debug CompileArkTS/PackageHap/SignHap 通过；HAP 为 38,742,995 bytes，SHA-256 `071EF5A711CD5A6119EC2EABDFD33BAA399B6809B517FA7A43C98115F024311D`。

P6-C 真机复验（2026-09-18）通过：用户确认取消系统 Picker 后仍保持原播放错误态与重选入口（这是未获得新授权时的预期行为），再次显式重选原视频后播放正常且恢复到原历史进度。该结论只覆盖跨重启后的显式重选闭环，不代表播放完成、设置持久化或其他控制项通过。

正式入口合并验收（2026-09-18）通过：用户在 P6-C 修复 HAP 上确认播放/暂停、±10 秒或进度拖动、倍速均正常；锁定/解锁与控制栏自动隐藏正常；亮度、全屏、旋转及退到桌面再返回正常；播放至结尾后自动返回首页且“继续播放”卡消失；设置页默认 MPV 与“记住播放位置”在重开后保持。该结论关闭上述正式页与 P3-B/P6-B/设置持久化待验收项，不扩大为多音轨、内嵌/外挂字幕、AVPlayer 正式页回归或网络协议通过。

预计：

```text
3–5 个有效开发日
```

---

# 26. 初版开发周期估算

## 26.1 定义

这里的“初版”定义为：

> 一个可以在 API 24 HarmonyOS 6.1.1 平板上实际日常使用的本地播放器版本。

必须具备：

```text
本地视频读取
AVPlayer
MPV
基础播放控制
倍速
字幕
音轨
手势
播放进度记忆
平板 UI
悬浮 Tab
基础设置
HDR10 / HLG 正确播放或 SDR 映射
HDR Vivid 设备能力验证
Dolby Vision Profile 5 / 8 兼容播放
AC-3 / E-AC-3 / TrueHD 解码出声
```

不包含：

```text
网络播放
API 26 FolderSelection
Anime4K
PiP
后台播放
投屏
媒体刮削
```

---

## 26.2 规划会话与执行会话

本规划会话是项目的主要任务规划入口，负责：

- 维护本 `plan.md` 的需求、边界、阶段和验收标准。
- 审核实现结果是否偏离 Scope。
- 决定阶段切换、重大技术路线变化和旧 native 兜底是否启用。
- 将每个阶段拆成边界明确、可验收的独立执行任务。

具体编码、构建、测试和排错在新建的执行会话中完成，默认使用 Luna High。每个执行会话必须：

1. 先完整阅读当前 `plan.md`，以其为需求优先级最高的项目内文档。
2. 只完成提示中指定的阶段/任务，不自行扩张到后续阶段。
3. 保留用户已有改动，不复制旧工程的签名、缓存和整套 native 工作区。
4. 对修改执行与风险相称的构建、静态检查或实机验证。
5. 回报改动文件、验证结果、未验证项、风险和需要规划会话决策的问题。

执行中若发现直接 `mpv-arkts` 的 blocker、需求冲突或需要扩大权限/依赖/架构，应暂停扩张并回到规划会话确认，不得自行改变本规划。

---

## 26.3 时间区间

不含新增 HDR/Dolby 目标的原估算为 10–25 日。纳入第 22 节“正确播放/映射”首版目标后：

理想情况：

```text
17–22 个有效开发日
```

正常情况：

```text
21–30 个有效开发日
```

遇到较明显 MPV / Surface / HDR 输出兼容问题，但仍不进入 Dolby 官方认证：

```text
30–45 个有效开发日
```

建议项目计划按：

> **约 24–32 个有效开发日**

进行安排。

如果每天有效投入：

```text
5–6 小时
```

预计：

> **5–7 周**

如果每天：

```text
2–3 小时
```

预计：

> **9–13 周**

---

# 27. 最早可用版本

不需要等待所有功能完成。

可以先做一个 V0.1-alpha：

```text
AVPlayer
MPV
打开视频
播放/暂停
Seek
基础字幕
基础 UI
HDR/Dolby 能力诊断入口（不要求此时完成全部适配）
```

目标：

```text
5–8 个有效开发日
```

该版本即可开始在真实平板上日常测试。

随后通过真实使用决定：

- 哪些播放控件需要调整。
- MPV 是否应改成默认。
- 是否需要自动下一集。
- 是否真的需要搜索。
- 是否真的需要列表/网格切换。

这符合最小化开发原则。

---

# 28. 测试矩阵

至少准备以下测试媒体。

## 视频容器

```text
MP4
MKV
WEBM
```

## 视频编码

```text
H.264
H.265 / HEVC
AV1
VP9
```

## HDR / Dolby Vision

```text
SDR BT.709 对照样片
HDR10 / HEVC Main10 / BT.2020 / PQ
HLG / BT.2020
HDR Vivid
Dolby Vision Profile 5
Dolby Vision Profile 8.1
Dolby Vision Profile 7 MEL
Dolby Vision Profile 7 FEL
```

每个样片记录容器、编码、bit depth、primaries、transfer、matrix、DV profile、是否含 HDR10 基础层，以及播放器实际输出模式。不得仅按文件名判断格式。

## 分辨率

```text
720p
1080p
1440p
4K
```

## 帧率

```text
24 fps
30 fps
60 fps
```

## 音频

```text
AAC
FLAC
AC3
EAC3
DTS
TrueHD
E-AC-3 JOC / Atmos 元数据样片
TrueHD Atmos 元数据样片
```

音频测试至少覆盖平板扬声器和耳机；若有可用 USB/HDMI 音频设备，再增加 PCM 多声道与 bitstream 路径，但外接设备结果不作为首版平板验收前提。

## 字幕

```text
SRT
ASS
SSA
VTT
内嵌字幕
外挂字幕
```

## 场景

```text
正常播放
快速 Seek
连续 Seek
切换音轨
切换字幕
横竖屏切换
暂停 10 分钟恢复
后台 1 分钟恢复
连续播放 2 小时
重复进入退出 PlayerPage
AVPlayer → MPV
MPV → AVPlayer
HDR 显示模式 / SDR 显示模式
HDR→SDR 画面无灰白、偏紫、偏绿和严重裁切
DV Profile 5 / 8 映射后肤色、暗部与高光可辨
Dolby 音轨切换、Seek、暂停恢复后持续有声
```

---

# 29. 性能目标

首版关注：

- 播放不掉帧。
- UI 操作不卡顿。
- 视频列表滚动流畅。
- 切换播放器不会导致应用崩溃。
- Surface 重建不长期黑屏。
- 退出播放页面后资源及时释放。

不做首版 KPI：

- 极限启动时间优化。
- 复杂缩略图预加载系统。
- 大规模媒体数据库优化。

---

# 30. 缩略图策略

首版避免开发复杂缩略图缓存系统。

优先：

- 使用系统已有媒体缩略图。
- Document Picker 打开的单文件可按需生成。
- 没有缩略图时直接显示视频图标。

不要为了首页美观提前引入：

```text
FFmpeg Thumbnail Worker
多级磁盘缓存
预加载队列
智能淘汰
```

后续需要再做。

---

# 31. 日志策略

首版保留最简单统一日志接口：

```text
Player
Media
Lifecycle
MPV
AVPlayer
```

必须记录：

- open。
- close。
- engine。
- media uri 类型。
- seek。
- error。
- state transition。
- Surface attach/detach。

避免记录：

- 用户真实文件内容。
- 敏感路径信息到远程服务器。

默认不上传日志。

---

# 32. 错误处理

用户可理解的错误：

```text
无法打开视频
系统播放器不支持该格式
字幕加载失败
文件不可访问
```

AVPlayer 失败：

```text
[使用 MPV 重试]
```

MPV 失败：

显示错误，不继续做第三播放器 fallback。

遵循：

> 双引擎就是上限。

---

# 33. Git 与版本策略

建议：

```text
main
dev
feature/*
fix/*
```

但如果只有一个开发者：

```text
main
feature/*
```

已经足够。

不要为了“专业”建立复杂 Git Flow。

版本：

```text
0.1.0-alpha
0.1.0-beta
0.1.0
```

本地播放器稳定后再进入：

```text
0.2.x
```

API 26 / 网络 / Anime4K 等版本规划可以等实际需求确定后再编号。

---

# 34. 开源准备

正式公开前需要：

```text
GPL-3.0 LICENSE
README.md
Build Guide
Dependency Notice
Third-party Licenses
Screenshots
Known Issues
```

README 明确说明：

- 目标 HarmonyOS 版本。
- API 24 测试设备。
- MPV 依赖。
- AVPlayer 与 MPV 的差异。
- 当前限制。
- 不支持网络媒体。

---

# 35. License 方向

项目建议：

```text
GPL-3.0
```

理由：

- NextPlayer 为 GPL-3.0。
- SweetVideo 也是 GPL。
- 方便合理参考和复用 GPL 代码。
- Anime4K 等 MIT 组件可兼容。
- 最终目标本身是开源播放器。

需要单独检查所有最终打包二进制依赖的 License。

---

# 36. 风险清单

## 高风险

### MPV Surface 生命周期

表现：

- 黑屏。
- 返回页面后无画面。
- 切换横竖屏失败。
- MPV 实例未释放。

处理：

先核对 `mpv-arkts` 官方用法和当前工程生命周期，再参考 SweetVideo 与历史工程已经验证的 Surface 运行时绑定、代次隔离和有序销毁思路。

### API 24 与 mpv-arkts 实机兼容

AVPlayer 本地基础播放已确认；直接 `mpv-arkts` 的 Surface/Seek 修复已完成自动开发，但仍等待目标设备重新在线后的音画与生命周期验收。HDR、Dolby Vision、Dolby 音频必须由 P0.5 单独验证，不能由 SDR/普通音轨播放结果或静态字段推断。

如果 mpv-arkts 无法直接工作：

先定位其 API / native 依赖、ABI、图形输出和硬解路径，不立即自行重写 libmpv。只有形成稳定复现证据并确认上层无法规避后，才返回规划会话评审是否启用历史自定义 MPV 栈。

### HDR 输出链路不透明

播放器识别 HDR 不代表 Surface、系统合成器和屏幕正在以正确 HDR 模式输出。必须同时记录输入元数据、解码路径、输出参数、窗口/显示能力和主观画面；必要时以可靠 SDR tone mapping 作为保底。

### Dolby Vision Profile 差异

Profile 5、8、7 MEL 与 7 FEL 的基础层、RPU 和增强层处理不同。当前预编译 libmpv 虽包含 dovi/libplacebo 相关能力，但二进制字符串还表明增强层路径存在限制，因此不得用单个 DV 样片代表全部 Profile。

### Dolby 授权与认证

开源解码、RPU 映射或 PCM 输出不等于 Dolby 官方认证。产品文案、Logo、原生 DV/Atmos 输出和专有实现一旦进入范围，必须先评审 Dolby 授权、送测和合规成本。

---

## 中风险

### AVPlayer 与 MPV 状态模型不一致

通过 PlayerController 做统一状态。

### 外挂字幕权限

统一使用系统 Picker 获取 URI。

### 播放位置恢复

不要依赖文件绝对路径作为唯一 ID。

### Dolby 音频输出语义

“可以解码出声”“保留 5.1/7.1 PCM”“压缩 bitstream 直通”“Atmos 对象渲染”是不同能力。首版只承诺第一项和设备允许时的安全声道映射；UI 与文档不得混写。

---

## 低风险

- 设置页。
- 首页 UI。
- 悬浮 Tab。
- 普通列表。
- 排序。

这些工作适合 Luna 快速实现。

---

# 37. 开发决策原则

每增加一个功能前问三个问题：

```text
1. 当前版本真的需要吗？
2. 有没有成熟组件可以直接复用？
3. 不做它会不会影响核心播放？
```

如果答案是：

```text
不需要
有替代
不影响
```

则延期。

---

# 38. 当前版本最终边界

初版应该是：

> 一个轻量、好用、支持 MPV，并能实用兼容 HDR、Dolby Vision 与 Dolby 音轨的 HarmonyOS 本地视频播放器。

不是：

> 一个包含网络、媒体中心、超分、投屏、NAS、云同步和高级 MPV 配置的超级播放器。

首版只有一个硬目标：

> **在 HarmonyOS 6.1.1（API 24）平板上稳定、顺手地找到并播放本地视频，同时让常见 HDR、Dolby Vision 与 Dolby 音轨在明确的能力边界内正确呈现。**

---

