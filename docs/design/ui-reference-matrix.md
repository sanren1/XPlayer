# UI 参考对照矩阵

本文件只记录与本项目当前范围直接相关的 UI/交互原则。参考项目不作为代码、依赖、媒体数据或功能范围的来源；所有采用项都必须服从 `Plan.md` 第 5、7、23、41.2、41.6 节，尤其是本地优先、浅色优先、平板双栏、悬浮胶囊导航和不使用伪媒体内容。

## 用户直接视觉参考（2026-09-19）

来源：`docs/ui-concepts/ui-reference-user-home-2026-09-19.png`。

采用：柔和浅色背景、左侧来源分区与右侧内容区、顶部标题和主操作、横向继续播放卡、紧凑内容条目、较高信息密度、底部悬浮胶囊导航。

不采用：图片中的示例目录、搜索/添加文件夹、排序、网格/列表切换、彩色缩略图、示例媒体和图片文字；这些仅表达视觉组织，不代表本项目获得对应功能授权。缺少真实缩略图时继续使用中性视频图标；API 24 只展示真实 Picker、历史和网络来源。

## 参考来源

| 项目 | 当前公开资料 | 采用原则 | 对应页面 | 不采用内容 |
|---|---|---|---|---|
| NextPlayer | https://github.com/anilbeesetti/nextplayer | 文件夹/来源优先；首页先找视频再播放；继续播放信息保持紧凑，控制层级清楚 | Home、Player | Android Compose/Media3 代码；海报墙、媒体库、刮削、账号、文件管理能力 |
| SweetVideo | https://github.com/Yebingiscn/SweetVideo | ArkUI 原生播放器的页面层级、播放器控制位置、侧栏/主内容的响应式组织；保持简洁和内容优先 | App shell、Home、Player | 其 MPV/native 内核、音乐/网络扩展、额外字幕功能、品牌视觉和与本项目不一致的功能入口 |
| JellyFin_HarmonyOS | https://github.com/chashaochang/JellyFin_HarmonyOS | 横屏平板的分栏比例、播放器控制分组、轨道/字幕面板的层级；作为 ArkUI 实机布局参考 | Player、Settings | Jellyfin 服务端、账号、服务器切换、投屏、下载、媒体元数据体系；其 ijkPlayer 与本项目播放引擎无关 |
| FinVideo | https://github.com/OHPG/FinVideo | ArkUI 的手机/平板自适应布局、媒体列表与设置分组；参考宽度变化时的重排而不是简单缩放 | Home、Network、Settings | Jellyfin/Emby/Plex、多服务器、多用户、海报/元数据、FinPlayer、夜间主题作为默认视觉 |
| 本地历史工程 | `NextPlayer_ohos` | 仅复用已确认的播放器生命周期、FD、诊断和证据经验； UI 只用来识别应删除的调试性质内容 | Player、Settings/诊断 | 调试页、HTTP/URL 入口、整份旧 `MainPage`/`PlayerPage`、旧 UI 骨架、权限和凭据 |

## 本项目落地规则

- 应用壳、Home、Network、Settings 的默认视觉固定为浅色：浅中性背景、近白内容面、深色正文、克制系统蓝、低对比边框和轻阴影。
- 平板横屏优先使用有意义的双栏/内容分区；窄屏退化为单栏。不能用空白区域冒充响应式适配。
- 继续播放、最近打开、本次选择只能展示真实 `MediaItem`/播放历史；不创建假缩略图、伪海报或假连接。
- 悬浮导航保留胶囊容器和清晰当前态，入口仅按当前批准范围提供首页、网络、设置；不遮挡滚动内容。
- 播放器视频画布和全屏沉浸遮罩可以黑色，画布外的错误卡、轨道/字幕面板、诊断入口仍采用浅色应用层级。
- 参考资料只用于对照；不因参考项目拥有网络、服务器、媒体中心或夜间模式而扩大本项目 Scope。

## 资料核对备注

- SweetVideo 公开仓库 README 说明其为 HarmonyOS ArkTS 原生播放器，并公开双引擎、字幕和后续网络能力路线；仓库源码资料显示 `SideBarContainer` 用于侧栏/主内容的响应式组织。
- JellyFin_HarmonyOS README 公开了平板/PC 适配、播放器控制、音轨/字幕等页面范围，并提供 `screenshots` 目录；这些只作为布局和层级观察材料。
- FinVideo README 公开了 ArkUI、手机/平板自适应布局以及媒体播放器能力，但其服务端媒体中心模型不属于本项目。
- NextPlayer 是 Android 项目，公开定位是本地视频播放器；本项目只提取文件夹式浏览和播放信息层级，不移植 Android 实现。
