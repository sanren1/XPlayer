# P4 音轨和字幕（P4-A/P4-B 正式播放页接线）

更新日期：2026-09-18。本文件区分 P4 自动代码/构建结果与目标设备证据；P4-A 已接入正式 `PlayerPage`，修复版短验收已通过，但不把普通单音轨媒体结果扩大为真实轨道切换或字幕渲染结论。

## 交付状态

P4-B 代码、检查、API 26 编译/打包/签名已完成，待用户真机验证；本批不宣称外挂字幕已加载、字幕已渲染、延迟或字号效果已生效。

本轮真机短验收发现：MPV 正常播放本地视频时，打开轨道/字幕面板并经系统 Picker 选择外挂字幕，Picker 返回、退出面板后播放进入错误态，页面错误文案误显示为“历史文件可能无法访问”。该事实保留为失败记录，尚未据此宣称 SRT/ASS 读取或渲染通过。

本轮修复版 API 26 Debug 构建已通过 `CompileArkTS`、`PackageHap`、`SignHap`：`entry/build/default/outputs/default/entry-default-signed.hap`，38,749,196 字节，SHA-256 `CD4AA7A944DE6473283A6E746D6BB2F07D7DC04689A4D2100C51DE1E8885DB49`。已覆盖安装目标设备；启动尝试因设备屏幕锁定被系统拒绝，字幕 Picker/媒体视觉复验仍待用户解锁后操作。

第二轮真机失败事实（2026-09-18）：用户确认修复版选择 SRT 返回后仍进入播放错误，页面文案为 `playback engine-event failed`。本轮脱敏 app hilog 仅保留到 Picker 成功返回记录，未取得 `mpv`、`subtitle`、`fd`、`demux` 或 `engine-event` 相关行，不能把缺失日志当作成功或单一 native 错误证据。

> 根因已于 2026-09-22 离线隔离，见本文末「外挂字幕『播放错误』根因」。上述两轮失败**不能**作为 SRT/ASS 读取或渲染失败的证据；字幕能力仍是未验证状态。

根因证据与最小修复：`mpv-arkts@1.0.0` 的 `loadExternalSubtitleTrack` 公开签名是字符串参数，文档示例只覆盖 URI；系统 SDK 的 `fileIo.openSync` 支持 Picker URI 并返回可关闭 FD，而本工程已有 `fd://` 媒体映射。正式端口现在在命令调用期间打开临时 URI，传递 `fd://<fd>`，持有该 FD 到字幕替换或 `PlayerController.release()` 完成后关闭；打开/命令抛错会立即关闭新 FD，取消不打开，页面释放后的关闭不依赖延时。库的 `player.stream.error` 仍是无来源 `Stream<string>`，因此没有按字符串吞掉主引擎错误；字幕命令失败若再次复现，仍需取得可区分的库事件证据后再处理。

| 项目 | 状态 | 证据边界 |
|---|---|---|
| 音轨、内嵌字幕、外挂字幕只读模型 | 代码完成 | 稳定 opaque track ID、类型、标签、language/codec/profile unknown、default/forced/selected、embedded/external 来源和 capability 状态；没有根据 URI、扩展名或列表位置推测能力 |
| TrackSubtitleCommandPort / Presenter | 代码完成、纯逻辑检查通过 | 正式页只使用音轨选择、字幕关闭/选择；外挂字幕、延迟和字号/缩放仍是后续边界，预览页保留原有开发预览端口 |
| MPV 正式命令端口 | 已接入、静态/映射检查通过 | `player.state.tracks` / `state.track` 与 `stream.tracks` / `stream.track` 发现；opaque ID 映射到当前 `AudioTrack` / `SubtitleTrack`；选择调用 `setAudioTrack` / `setSubtitleTrack`，关闭调用 `disableSubtitleTrack` |
| 会话/generation 隔离 | 正式页已接入；跨媒体/引擎真机待验收 | PlayerController 的媒体/引擎 generation 变化会重新开始 Presenter 会话，清空旧列表/选择；旧 MPV Player callback 通过当前 Player 身份隔离，按稳定 track ID 操作，不按列表位置映射 |
| DocumentViewPicker 临时 URI 边界 | 代码完成、静态隐私检查通过 | 仅在回调期间打开 Picker URI；命令端口传递短生命周期 `fd://`，不复制、不记录、不持久化 URI、FD、路径或文件名 |
| 正式 PlayerPage 轨道面板 | P4-A 修复版短验收通过；P4-B 代码完成 | 复用原生 Radio/Button、52vp 控件、明确 checked/enabled/accessibilityText 状态；系统/页内返回先收起面板并留在播放页；正式页追加外挂字幕、延迟和字号/缩放控件，AVPlayer/MPV 未 ready/命令 pending 时明确 disabled |
| 独立 ArkUI 预览页与路由 | 保留 | `TrackSubtitlePreviewPage` 仍可独立访问；`EntryAbility` 默认入口和 P0 `Index.ets` 保持不变 |
| 触控和无障碍语义 | 静态检查通过；返回行为真机通过，读屏/焦点视觉待验收 | 原生 Radio/Button、checked/disabled/accessibilityText、52vp 控件、至少 8vp 间距、滚动内容；面板内关闭后请求焦点回到打开按钮 |
| API 26 ArkTS 编译、HAP 构建与签名 | P4-B FD 映射修复通过 | `entry/build/default/outputs/default/entry-default-signed.hap`，38,747,786 字节；SHA-256：`9692BCCAEA250B1DD53DA825C931280B04DCF7152610472E3F17A7F885BA9AD0` |
| 真机短验收 | P4-A-V1 修复版已通过；P4-B 第二轮失败待复验 | 最新 HAP 已覆盖安装并成功启动到前台；未自动操作系统 Picker/媒体；外挂字幕加载、字幕渲染、延迟和字号效果均未作通过结论 |

## 模型和状态边界

`TrackDescriptor` 不依赖 AVPlayer、MPV 或具体编解码库，包含稳定 `id`、`kind`、可显示 `displayLabel`、language/codec/profile 的 known-or-unknown 值、`isDefault`、`isForced`、`isSelected`、`source` 和 `capability`。轨道来源只允许 `embedded` 或 `external`；能力只允许已确认可用、不可用、未知或开发预览。未知事实使用 `{ status: 'unknown' }`，不会根据媒体文件名、扩展名或轨道位置推导。

轨道列表显式区分 loading、available、empty、error、unavailable 与 permission-required。播放器当前渲染能力固定保持 unknown / waiting-device-test。`SRT / ASS / SSA / VTT` 在面板中显示未知、待真机验证；扩展名过滤和识别都不被用作解码或渲染成功证据。

纯 TypeScript `TrackSubtitlePresenter` 仅拥有短生命周期页面状态。所有操作都带 `{ sessionId, generation, engineId }`。媒体变化会推进 generation、清空列表与选择，并把延迟/字号恢复默认；引擎变化也会推进 generation、清空旧轨道并显示等待重新发现。旧 generation 的轨道回调、命令结果和 Picker 返回结果都被丢弃。选择和映射只接受稳定 track ID；没有任何列表 index 转换。

`TrackSubtitleCommandPort` 定义音轨选择、字幕关闭/选择、外挂字幕请求、毫秒字幕延迟和百分比字号/缩放。字幕延迟限制为 -5000 至 5000ms、步进 250ms；字号/缩放限制为 75% 至 150%、步进 5%。命令只有返回 accepted 或 preview-only 后才更新对应选择/数值；失败时保留原状态并显示固定、可理解的错误，不切换引擎。默认 `PreviewTrackSubtitleCommandPort` 不连接任何播放器 API，仅在本地更新开发预览状态。

正式 `PlayerPage` 使用 `MpvTrackSubtitlePort` 作为 Presenter 命令端口。它消费 `mpv-arkts@1.0.0` 的公开轨道状态；内嵌轨道以 `mpv:<kind>:<raw-id>` 映射为稳定 opaque ID。外挂字幕、字幕延迟和字号/缩放只由命令端口调用公开 MPV API，页面不直接调用 `Player` 或 `native`。AVPlayer 没有已验证的本批轨道/字幕命令映射，因此正式页显示 unavailable/unknown 并禁用相关控件。

## P4-B 正式播放页接线

`DocumentViewSubtitlePicker` 只在用户点击“添加外挂字幕”后运行；临时 URI 在 Picker 回调栈内直接转发给 `MpvTrackSubtitlePort`，不进入 Presenter/UI 状态，不记录、不显示、不持久化、不复制、不申请新权限。端口只为当前命令打开只读 FD，并以 `fd://<fd>` 交给 MPV；FD 在下一次字幕命令替换或当前 Player 释放后关闭。当前 MPV context 或当前 `Player` 无效时端口返回 failed。

字幕延迟模型毫秒值映射到 MPV `sub-delay` 秒值，75–150% 模型值映射到 `sub-scale` 0.75–1.50。命令被接受后界面只显示“命令已接收；实际字幕加载、渲染和效果仍待真机验证”。媒体/引擎 generation 会清零延迟、缩放和外挂字幕状态；旧 Picker/旧命令结果继续丢弃。命令 pending、MPV 未 ready 和 AVPlayer 状态均为 disabled。

如果 discovery 同时报告多个 selected 轨道或重复 ID，本批数据会进入 error 状态，不猜测其中哪一项有效。字幕选择使用单选状态，`null` 明确表示字幕关闭。

## 外挂字幕 Picker

`DocumentViewSubtitlePicker` 使用系统 `DocumentViewPicker`，每次最多选择一个文件。Picker URI 仅作为 `pickAndForward()` 的临时局部值，在回调中交给命令端口；Presenter 不保存 URI，UI 不接收 URI 或文件名。命令端口用公开 `fileIo.openSync` 建立只读 FD，并传入公开 MPV 字符串 API 能接受的 `fd://` 输入；不复制到私有目录、不调用持久授权，也不新增权限。FD 的关闭责任由命令端口持有，替换字幕或 `PlayerController.release()` 后幂等关闭。

修复边界：正式 `PlayerPage` 以 `subtitlePickerInFlight` 标记系统 Picker 临时覆盖；`onPageHide` 在该标记期间不把页面标成离开，`aboutToDisappear` 也只记录待处理 teardown，Picker 返回时恢复页面；真正路由返回、Ability 退出或页面销毁仍由原有 teardown 顺序保存历史并释放 Controller、Surface、FD。`historyRouteError` 仅在带恢复位置的初始历史打开阶段收到 error 时设置，不再把外挂字幕命令或后续播放错误误报为历史 URI 失效。未添加延时、自动重开、错误吞掉、文件复制或权限。

默认预览端口丢弃临时 URI 并返回 preview-only。正式 MPV 端口已增加 URI→FD 映射，但 `loadExternalSubtitleTrack` 返回 `void`，且 `stream.error` 不携带来源；因此界面仍不能将命令已接收表述成字幕已加载或已渲染。真实外部字幕能力、SRT/ASS 渲染和字幕延迟/字号效果全部待设备验证。

## 预览页与无障碍

P4 页只通过 `pages/TrackSubtitlePreviewPage` 路由访问。页面初始显示一个“打开轨道与字幕面板”的触发按钮；打开后面板内容占据页面布局，不使用固定浮层，不会覆盖焦点项。单列滚动顺序与视觉顺序一致：关闭面板、音轨、字幕关闭/字幕轨、外挂字幕、延迟、字号。关闭按钮和系统返回在面板打开时都会收起面板，并通过 UIContext FocusController 请求焦点返回打开按钮；路由页面整体返回仍使用系统返回行为。

选项使用原生 `Radio`，以 `checked` 表示单选和关闭状态，以 `enabled` 表示能力禁用；操作按钮使用原生 `Button` 并设置可读 `accessibilityText`。触控目标至少 48vp，本页控制目标为 52vp，相邻操作控件至少 8vp。所有预览音轨/字幕均标为“开发预览”，语言、codec、profile 显示未知。实际系统读屏顺序、焦点框、字体缩放、安全区、深浅色对比、手机窄屏和目标平板横竖屏均需真机验收。

## 检查与构建

纯逻辑和静态保护检查：

```text
node --experimental-strip-types scripts/verify-p4-tracks-subtitles.mjs
node --experimental-strip-types scripts/verify-t6-p4-a.mjs
node --experimental-strip-types scripts/verify-t6-p4-b.mjs
node --experimental-strip-types scripts/verify-p3-controls.mjs
node --experimental-strip-types scripts/verify-p2-scope.mjs
node scripts/verify-player-contract.mjs
node scripts/verify-p0-scope.mjs
```

P4 检查覆盖音轨/字幕单选与关闭、范围边界、命令失败保留状态、过期 generation、媒体改变清空、引擎改变等待重新发现且不按 index 复用、临时 Picker URI 不落状态、P4-B MPV 命令端口/单位映射/pending 与 AVPlayer disabled、P4 路由与 P0 默认页隔离、P0/P1/P2/P3 保护文件 hash、权限和依赖无增量。

API 26 构建命令：

```text
& 'E:\Software\DevEco Studio\tools\hvigor\bin\hvigorw.bat' assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --stacktrace --no-daemon
```

构建结果：P4-B FD 映射修复的 API 26 `CompileArkTS`、`PackageHap` 与 `SignHap` 均通过（`BUILD SUCCESSFUL`）。产物为 38,747,786 字节，SHA-256 为 `9692BCCAEA250B1DD53DA825C931280B04DCF7152610472E3F17A7F885BA9AD0`。已覆盖安装并启动到设备前台；本批未自动操作 Picker/媒体，第二轮失败仍待用户只复验。

当前 `Index.ets` SHA-256 保护基线为 `A9C8823E66333B7942C8CA01733567DAA0A885476633BB215055F15ABD837BA5`。旧 P4 交付时记录的 `Index.ets` SHA-256 为 `354F63208CBAB69CF0643123095C59C51C057896C7C0EA2A1393F4B558CA4A61`，作为历史源码记录保留；此前列出的 HAP SHA-256 不变。P4 静态检查同时核对 P0、P1、P2、P3 实现文件和权限/依赖配置的 SHA-256；仅 `main_pages.json` 增加 P4 可编译路由。

## 待真机验收

- MPV 的真实轨道发现、音轨切换、字幕关闭和字幕轨切换；确认 `stream.tracks` / `stream.track` 在目标媒体上报告完整状态。
- MPV opaque ID 与真实 `Track.id` 的实际命令映射、命令失败提示，以及引擎切换后的重新发现与选择重置行为。
- AVPlayer 正式页的 unavailable/unknown 文案、禁用态和空列表是否清晰。
- 媒体切换后旧轨道/选择/延迟/字号重置行为。
- DocumentViewPicker 临时授权 URI 的实际可访问性、生命周期与取消/失败流程；是否需要重新授权。
- SRT、ASS/SSA（及其他字幕格式）的读取与实际渲染。
- 字幕延迟、基础字号/缩放实际效果和边界反馈。
- 复验本轮失败修复：MPV 播放 → 打开轨道/字幕面板 → 系统 Picker 选择 `Docs/Download` 中的 SRT 或 ASS → 返回后确认播放仍连续、退出面板仍留在播放页；再确认真实字幕加载、渲染、延迟和字号效果，失败时记录 MPV/页面错误事实而不扩大结论。
- 面板视觉、单选状态、焦点顺序与焦点返回、系统读屏、浅深色、大字号、安全区、窄屏和目标平板横竖屏。

自动测试和 API 26 构建只证明代码契约、ArkTS 编译与签名产物生成；目标设备短验收另行确认了普通单音轨媒体的两引擎面板音画连续、返回行为、MPV 当前音轨发现/字幕空态和 AVPlayer 能力未知文案。两类证据都不代表真实多音轨切换、字幕命令/渲染、外挂字幕或 AVPlayer 轨道映射通过，也没有开始 P5。

## P4-A-V1 真机结果

2026-09-17 首轮短验收未通过：AVPlayer unavailable/unknown 文案正确，MPV 能发现当前音轨，无内嵌字幕时正确显示“暂无字幕轨”；但返回路径直接离开播放页，且两引擎在轨道面板开关后均有声无画。根因是面板条件分支卸载了承载 AV/MPV Surface 的 `playerCanvas()`；返回按钮与系统返回也没有共享同一状态处理。修复前不得把 P4-A 或面板音画连续性标记为通过。

修复已完成并通过静态检查、API 26 签名构建和同一普通 MP4/H.264 的覆盖安装复验：`playerCanvas()` 始终保留在 `GridRow` 组件树中，面板只追加在视频/控制区之后；系统返回和页内返回按钮共享 `consumeInPageBack()`，顺序为关闭面板、退出全屏、最后离页。用户确认 AVPlayer/MPV 音画、两种面板返回和关闭后连续播放全部正常；MPV 能发现当前音轨且无内嵌字幕显示“暂无字幕轨”，AVPlayer 能力未知文案正确。修复构建 HAP 为 38,612,247 字节，SHA-256 `6196A49A6F4F72533DBFC8C047894E6801B2F95EA34704E5C88B74B6628AA924`。该结果仍不覆盖真实多音轨切换、字幕关闭/选择及渲染、外挂字幕、媒体/引擎重新发现、资源释放或视觉/读屏验收。

## 外挂字幕「播放错误」根因（2026-09-22 离线隔离）

结论：两轮真机失败的**不是字幕加载，也不是播放**，而是 `MpvPlayerEngine` 把 mpv 的**错误级别日志**当成致命播放错误。任何子系统写下一条 `level == "error"` 的日志，都会无条件把整个播放会话置为 `phase: 'error'`。

证据链（全部为可复核的静态事实）：

1. `mpv-arkts` 的 `Player.onLogMessage` 末尾为 `if (level == "error") { this.stream.error.add(msg); }`。`stream.error` 是**日志镜像**，不是状态通道；README 亦把它记为「mpv 错误日志」。
2. 原生 `event.cpp` 的 `thread_event()` 只把 `MPV_EVENT_LOG_MESSAGE` 交给 `dispatch_log_message`，其余事件走 `dispatch_event`。错误日志与致命状态在原生侧本就是两条通道。
3. 本工程当时订阅 `stream.error` 并执行 `fail('MPV_STREAM_ERROR', 'stream')`；`fail()` 直接 `publish({ phase: 'error' })`。
4. `PlayerController.normalizeEngineError` → `makeError('engine-event', code, engineId)`，文案模板为 `Playback ${operation} failed`，即 **`Playback engine-event failed`**，与真机观测逐字一致。
5. `native.command()` 返回 `void`，`sub-add` 的失败经 `MPV_EVENT_COMMAND_REPLY` 异步返回。因此 `MpvTrackSubtitlePort` **无法**同步捕获 `sub-add` 失败，只能乐观返回 `applied`；失败只能以错误日志形式暴露，正好落进上述致命路径。

这解释了为什么两轮表现不同却同源：第一轮错误被归因到历史 URI（文案「历史文件可能无法访问」），修掉归因后，同一条错误日志以 `playback engine-event failed` 原样露出。

修复策略迁移自 `NextPlayer_ohos`（plan.md 23.17 允许迁移）。该工程**从不订阅 `stream.error`**，致命状态只来自 `MPV_EVENT_END_FILE` 并区分自然结束与提前中止。本工程按同一策略重写：

- `stream.error` 改为**只记诊断、不改状态**（`ENGINE_ERROR` / `warn`）。消息文本有意丢弃，诊断模型本身无自由文本字段。
- 打开失败由 `MPV_EVENT_END_FILE` 承担（该分支此前已存在），移除日志致命化不丢失打开失败检测。
- 加载成功后「可证明的提前结束」只记 `ENGINE_EVENT` 诊断、**不致命**；判别式未在真机验证，真机确认无误报后才可升级。

边界：本批**未连接设备**，因此只证明「日志不再致命」与编译/构建通过，不证明字幕已被 mpv 接受或渲染。复验时应观察是否仍有播放错误、字幕是否可见，并顺带采集 `ENGINE_EVENT` 提前结束诊断的出现频率。


