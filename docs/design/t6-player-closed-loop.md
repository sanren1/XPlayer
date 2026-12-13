# T6 第一批：真实双引擎播放闭环

日期：2026-09-17

## 已完成

- `EntryAbility` 默认入口为 `pages/HomePage`；`pages/Index` 仍保留为诊断路由，`Index.ets` 当前 SHA-256 仍为 `A9C8823E66333B7942C8CA01733567DAA0A885476633BB215055F15ABD837BA5`。
- HomePage 只把本次系统 Picker 返回的非 `preview://` MediaItem 交给 PlayerPage；预览条目没有播放按钮。
- 路由只传 `media` 和 `engineId`，PlayerPage 校验 id/uri/title/duration 与 `avplayer`/`mpv`，不从 URI 推断名称或格式，不记录/持久化真实 URI。
- PlayerPage 使用 `createLocalPlayerController`、`ControllerPlayerPresenter` 和 `PreviewSystemControls`。AVPlayer 等待 XComponent `onLoad` 取得非空 Surface ID；MPV 先创建 Engine，通过 T5.1 窄回调交付 Surface controller，再由 ready/native Surface 门控打开。
- AVPlayer 错误只显示“使用 MPV 重试”；只有用户点击后由 Presenter 调用 `switchEngine('mpv')`。页面离开时取消订阅、清空 MPV Surface 引用并幂等释放 Controller。

## 检查与构建

以下命令均在项目根目录执行，全部通过：

```text
node scripts/verify-p0-scope.mjs
node scripts/verify-player-contract.mjs
node scripts/verify-p2-scope.mjs
node scripts/verify-p3-controls.mjs
node scripts/verify-p4-tracks-subtitles.mjs
node scripts/verify-t5-1-contract.mjs
node scripts/verify-t6-playback.mjs
```

API 26 ArkTS 编译、HAP 打包和签名命令：

```text
$env:DEVECO_SDK_HOME='E:\Software\DevEco Studio\sdk'
$env:JAVA_HOME='E:\Software\DevEco Studio\jbr'
& 'E:\Software\DevEco Studio\tools\hvigor\bin\hvigorw.bat' assembleHap --no-daemon --stacktrace
```

结果：`BUILD SUCCESSFUL`。签名产物为 `entry/build/default/outputs/default/entry-default-signed.hap`，38,546,393 bytes，SHA-256 `469EFB141D4801F16506EEA2CA188DDD87C97F696403428FA0B1AF4D5FEB5315`。

## 规划复审重点

- 确认 AVPlayer `onLoad` 的非空 Surface ID 先于 `controller.open`，且 MPV 的 callback、XComponent 创建、native Surface attach 顺序在页面重建时仍成立。
- 确认返回/`aboutToDisappear` 后 AVPlayer、MPV、resolver FD 各自只释放一次；旧 MPV callback 不会把旧 XComponent 重新挂回页面。
- 确认 AVPlayer 失败时页面停留在错误态，未发生 catch/error 自动切换；点击重试后才创建 MPV。
- 确认 T6 未扩大为 P4、Settings、历史持久化、系统控制、API 26 FolderSelection 或 HDR/Dolby 结论。

## 真机验收结果

1. 已通过：桌面图标进入 HomePage；普通 MP4/H.264 由 Picker 返回后，显式 AVPlayer 的画面/声音、播放/暂停、单次 Seek 和返回正常。
2. 已通过：同一媒体显式 MPV 的画面/声音、播放/暂停、单次 Seek 和返回正常。
3. 已通过：对此前同一 PQ10 样片，AVPlayer 无法播放并停留在错误态，没有自动切换；点击“使用 MPV 重试”后音画正常，HDR 正常触发。
4. 静态检查已确认开发预览条目没有播放入口；真机未单独重复该项。

本批 HAP 已完成覆盖安装和上述人工真机验收。返回后的资源释放、独立 Surface 销毁/重建和 FD 关闭没有单独日志证据；PQ10 结果不代表完整 HDR10、10-bit、静态 metadata 或认证结论。

## T6 第二批：P4-A 正式 PlayerPage 轨道接线

日期：2026-09-17

已完成：

- 正式 `PlayerPage` 接入现有 `TrackSubtitlePresenter` 和轨道面板，复用原生 `Radio` / `Button`、52vp 控件、checked/enabled 状态和关闭后的焦点返回；没有视觉重做。
- 修复后 `playerCanvas()` 始终留在 `GridRow` 组件树中，轨道面板只追加在视频/控制区之后，不再卸载或重建 AV/MPV XComponent。系统返回与页内返回按钮共享 `consumeInPageBack()`：先关闭面板，再退出全屏，最后才离开页面。真实播放按钮和页面标题使用真实播放语义。
- `MpvTrackSubtitlePort` 只消费 `mpv-arkts@1.0.0` 已公开的 `player.state.tracks`、`player.state.track`、`stream.tracks` 和 `stream.track`。内嵌轨道以 `mpv:<kind>:<raw-id>` 生成稳定 opaque ID，命令端口再映射到当前 raw `AudioTrack` / `SubtitleTrack` 对象；不按列表位置映射。
- MPV 音轨选择调用 `setAudioTrack`，字幕轨选择调用 `setSubtitleTrack`，关闭字幕调用 `disableSubtitleTrack`。媒体或引擎 generation 改变时 Presenter 清空旧列表/选择并等待重新发现，旧 Player callback 通过当前 Player 身份隔离。
- AVPlayer 本批没有已验证的轨道映射，正式页显示 unavailable/unknown 和空列表；没有伪造能力或条目。
- 正式页未接外挂字幕 Picker/URI、SRT/ASS、字幕延迟、字号/缩放、AVPlayer 轨道映射、P5、系统控制或自动 fallback。页面离开时取消订阅、解除 track listener、清空 Player 引用并幂等释放 Controller。

P4-A 检查和构建：

```text
node --experimental-strip-types scripts/verify-t6-p4-a.mjs
node --experimental-strip-types scripts/verify-p0-scope.mjs
node --experimental-strip-types scripts/verify-player-contract.mjs
node --experimental-strip-types scripts/verify-p2-scope.mjs
node --experimental-strip-types scripts/verify-p3-controls.mjs
node --experimental-strip-types scripts/verify-p4-tracks-subtitles.mjs
node --experimental-strip-types scripts/verify-t5-1-contract.mjs
node --experimental-strip-types scripts/verify-t6-playback.mjs
```

以上检查全部通过。修复后 API 26 `CompileArkTS`、`PackageHap`、`SignHap` 再次通过；修复构建产物为 `entry/build/default/outputs/default/entry-default-signed.hap`，38,612,247 bytes，SHA-256 `6196A49A6F4F72533DBFC8C047894E6801B2F95EA34704E5C88B74B6628AA924`。该产物已在设备 `59LYD26109200438` 覆盖安装并启动。

P4-A-V1 修复版复验已通过：用户使用同一普通 MP4/H.264 确认 AVPlayer/MPV 音画正常，系统/页内返回均先关闭面板并仍留在播放页，关闭面板后音画连续；MPV 能发现当前音轨且无内嵌字幕时显示“暂无字幕轨”，AVPlayer 显示能力未知。另待 MPV 真实多音轨命令、字幕关闭/切换和渲染、媒体/引擎重新发现、Surface/FD/Engine 完整释放、外挂字幕、读屏和视觉验收。该结果不启动或证明 P5。

## T6 第三批：P4-B 正式播放页外挂字幕、延迟和字号接线

日期：2026-09-18

已完成代码、检查、API 26 编译/打包/签名，待用户真机验证：

- 正式 `PlayerPage` 复用 `DocumentViewSubtitlePicker` 和 `TrackSubtitlePresenter`；仅用户点击“添加外挂字幕”后打开系统 Picker。临时 URI 只在 Picker 回调栈内转发到 `MpvTrackSubtitlePort`，不记录、不显示、不持久化、不复制、不申请新权限；命令端口只读打开临时 FD。
- `MpvTrackSubtitlePort` 仅在当前 session/generation/engine context 和当前 MPV `Player` 有效时调用公开 `loadExternalSubtitleTrack`，传递 `fd://<fd>`；FD 在字幕替换或 `PlayerController.release()` 完成后关闭。命令端口接受后只显示命令已接收和待真机验证文案。字幕延迟映射为 `sub-delay` 秒，75–150% 缩放映射为 `sub-scale` 0.75–1.50。
- 正式轨道面板追加外挂字幕、延迟 `-250 ms / 重置 / +250 ms`、字号/缩放 `-5% / +5%`，复用原生 `Button`、既有 tokens、52vp 触控目标和 accessibilityText。AVPlayer、MPV 未 ready 或命令 pending 时控件明确 disabled。
- Presenter 的 generation、媒体/引擎清零和旧 Picker/旧命令结果丢弃继续生效；补充的 P4-B 检查覆盖临时 URI、命令端口、单位映射、AV disabled、pending/generation、XComponent 持续挂载和 `consumeInPageBack()`。

P4-B 未安装 HAP、未启动设备、未自动操作系统 Picker/媒体。真实外挂字幕加载、SRT/ASS/SSA 读取、字幕渲染、字幕延迟和字号效果均待用户真机验证，不写成代码或构建通过结论。

本轮失败事实（2026-09-18）：用户在 MPV 正常播放本地视频时打开轨道/字幕面板，经系统 Picker 选择外挂字幕；Picker 返回并退出字幕面板后播放进入错误态，页面显示“历史文件可能无法访问”。当前设备 hilog 缓冲未保留该操作时段的可用记录，未据此暴露 URI 或文件名。源码审查确认 `historyRouteError` 原先把带恢复位置路由的任意 Controller error 都映射为历史 URI 错误文案；同时正式页此前没有 Picker-in-flight 生命周期边界。修复加入显式 Picker 临时覆盖标志、`onPageHide/onPageShow` 恢复和销毁时的待处理 teardown；真实路由返回、应用退出和页面销毁仍走原有历史保存与 Controller/Surface/FD 释放顺序。

第二轮失败事实（2026-09-18）：修复版选择 SRT 后仍进入播放错误，正确文案为 `playback engine-event failed`。本轮脱敏 app hilog 只确认 Picker 成功返回，没有匹配的 `mpv`、`subtitle`、`fd`、`demux` 或 `engine-event` 记录；不能把缺失日志扩大为单一 native 错误。`mpv-arkts@1.0.0` 的 `loadExternalSubtitleTrack` 公开入口只声明字符串参数，`PlayerStream.error` 只声明无来源 `Stream<string>`，所以未按字符串吞掉主引擎错误。最小修复把 Picker URI 通过公开 `fileIo.openSync` 转成临时 `fd://` 输入，打开/命令抛错、取消、字幕替换和 Player/页面释放均有关闭路径；实际加载/渲染及错误来源仍待解锁后复验。

修复后待用户短验收：MPV 播放普通本地视频 → 打开轨道/字幕面板 → “添加外挂字幕” → 在系统 Picker 的 `Docs/Download` 选择 SRT → 返回后确认画面/声音/进度连续且页面仍在播放页 → 观察 0/10/20 秒字幕；重复选择 ASS，再测试延迟 -250ms/重置/+250ms 与字号 -5%/+5%。单独按返回键确认仍先关闭面板、再离开页面并保存/释放；若再次进入错误态，记录页面显示的真实错误，不将其写成历史 URI 失效。

修复版验证结果：相关 P4/P6 静态检查及 API 26 Debug `CompileArkTS`、`PackageHap`、`SignHap` 已通过；签名 HAP 为 38,749,196 bytes，SHA-256 `CD4AA7A944DE6473283A6E746D6BB2F07D7DC04689A4D2100C51DE1E8885DB49`，已覆盖安装设备 `59LYD26109200438`；该次启动尝试因设备屏幕锁定被系统拒绝（`10106102`），未进入前台。未替用户操作 Picker/媒体，未作字幕渲染或视觉通过结论。第二轮 FD 映射修复已另行完成构建、覆盖安装并成功启动到前台。

第二轮 FD 映射修复结果：最新签名 HAP 为 38,747,786 bytes，SHA-256 `9692BCCAEA250B1DD53DA825C931280B04DCF7152610472E3F17A7F885BA9AD0`；设备 `59LYD26109200438` 覆盖安装成功，`aa start` 返回成功，AbilityManagerService 显示 `dev.xpalyer.localpoc/EntryAbility` 为 FOREGROUND。未替用户选择媒体/字幕，未做渲染或视觉判断。

P4-B 检查和构建产物：`entry/build/default/outputs/default/entry-default-signed.hap`，38,636,590 bytes，SHA-256 `063EE8E02354EE55973D31519BE5F7E433AEE2315460D27A5D0A89C396D01C01`。

## T6 第四批：P6-A 单条播放历史与继续播放（2026-09-18）

已完成代码、检查、API 26 ArkTS 编译、HAP 打包和签名：

- 新增 `PlaybackHistoryModel.ts` 纯 codec/校验和 `PlaybackHistory.ets` Preferences 存储，只保留最新一条记录。校验拒绝空 `mediaId`/`uri`/`title`、`preview://`、非有限或负数时间，以及位置超过已知时长；损坏 JSON 或非法记录不会删除原值，也不会把错误内容写入日志/UI。
- PlayerPage 从真实 `PlayerState` 在暂停、错误、页面离开时保存，并按至少 10 秒位置增量 checkpoint；写入通过单一串行 Promise 队列和 `flush()`，不为每次时间更新写盘，不启动后台 timer。离页先提交最后快照，再释放 Controller；已有 Surface、MPV callback、FD 和幂等释放顺序保持不变。
- HomePage 不再使用 `PREVIEW_PROGRESS` 或开发预览继续播放卡。只有 Preferences 中经过校验的记录才显示真实标题、位置/时长和（时长已知时）进度；AVPlayer/MPV 两个按钮均须由用户点击后导航，继续播放不自动播放、不自动选引擎。
- PlayerPage 路由允许可选且经过校验的 `resumePositionMs`。Controller 在 `engine.open()` 成功后、公开 ready 前最多执行一次初始 seek，继续播放保持 ready/paused，不自动 play。历史 open/seek 失败保留记录并显示“历史文件可能无法访问，请返回首页重新选择”，不自动打开 Picker、不删除记录、不复用旧 FD。

检查通过：`verify-p6-a.mjs`、P0/P1/T5/T5.1/P2/P3/P4/T6、P4-A、P4-B 全部通过。合法修改使 P3/P4 保护脚本仅将 `PlayerController.ets` 哈希精确重定标为 `7DA29DA5B8F0FA3B7B4A00E12FAEB91B878D86E0E5556CA1798EC5D1D15C9925`，未移除保护断言。

签名产物：`entry/build/default/outputs/default/entry-default-signed.hap`，38,667,531 bytes，SHA-256 `2D5ACAC84F8C35DFD678B76DBAE5CD8681A652C8F32D772EA6FC2C3705A18DA9`。本批未安装 HAP、未启动设备、未自动选择媒体；跨重启授权、真实恢复 Seek/持久化效果、失效 URI 提示和 UI/无障碍视觉仍待真机验收。

## T6 第五批：P6-B 播放完成与返回首页（2026-09-18）

已完成代码、检查、API 26 ArkTS 编译、HAP 打包和签名：

- Engine 的 `ended` 保留为公开 `PlayerPhase`，Controller 不再压成 `stopped`；显式 stop 仍为 `stopped`/位置 0，controls 显示“播放结束”。
- `PlaybackHistoryRecord` 在仍未安装 P6-A HAP 的前提下直接增加严格 boolean `completed`，schemaVersion 保持 1，不引入迁移框架。正常/暂停/checkpoint 为 `false`，完成为 `true`；已知 duration 时完成位置为 duration，未知 duration 保留最后有限非负位置。
- PlayerPage 按 Controller generation 幂等处理 ended，先把完成快照交给既有单一 Preferences 写队列，再显式 `router.back()`；不等待磁盘 flush 才释放 Engine/Surface/FD，离页普通保存不会覆盖已提交完成。Store load 先等待 write tail settle。
- HomePage 不展示 completed 记录的继续播放卡，但不删除记录、不清空历史、不新增完成列表；不自动重播、选引擎或打开 Picker。

`verify-p6-b.mjs`、P0/P1/T5/T5.1/P2/P3/P4/T6/P4-A/P4-B/P6-A 全部通过。签名 HAP：`entry/build/default/outputs/default/entry-default-signed.hap`，38,669,216 bytes，SHA-256 `E20A7BD68A1DBC180F891D89064FDF0554F806470104111424F0EDD546607B88`。本批未安装、未启动设备、未自动播放媒体；真实播放结尾、自动返回、完成记录和重启行为待用户真机验证。

## T6 第六批：P3-B 正式 PlayerPage 系统窗口控制

日期：2026-09-18

已完成代码、P3/P3-B 检查、API 26 ArkTS 编译、HAP 打包和签名，待用户真机验证：

- `EntryAbility` 使用 `WindowStage.getMainWindowSync()` 创建 `WindowSystemControls`，放入 Ability-owned `LocalStorage`，再以 `loadContent('pages/HomePage', storage)` 注入页面；`PlayerPage` 没有直接调用 Window/audio API，也没有全局 service locator。
- Presenter 仍是页面唯一命令边界。窗口适配器使用公开 `Window` API：亮度按 `percent / 100` 映射到窗口 `[0.0, 1.0]`，0% 是最低亮度；`-1.0` 仅在离页恢复时回到系统默认/进入前亮度。全屏使用 `setWindowLayoutFullScreen` 与 `setWindowSystemBarEnable`；方向映射为 `UNSPECIFIED`、`LANDSCAPE`、`PORTRAIT`。
- 适配器保存进入播放页前的亮度和 preferred orientation，并串行化异步调用；公开 SDK 没有 API 24 可可靠读取两条系统栏可见性的 getter，因此不伪造保存未知系统栏状态。离页/release 退出播放器的非沉浸布局并显示 `status/navigation`（应用默认状态），重复恢复保持同一最终状态。页面返回顺序仍是轨道/字幕面板→全屏→离页。
- 全屏状态按窗口布局与系统栏组合建模；`setFullscreen(false)` 不依赖 `WindowProperties.isFullScreen` 的早退判断。系统栏设置失败时回滚窗口布局，回滚失败返回明确的“窗口状态未确认”状态。
- 系统音量保持明确 disabled/unavailable：API 24/26 的公开 `AudioManager.setVolume` 声明需要 `ohos.permission.ACCESS_NOTIFICATION_POLICY`；项目未申请该特权权限，也未使用 API 19/20 之后的音量接口、反射或内部 API。
- UI 保留既有布局、52vp 触控目标、可访问文本和无动画约束；亮度/方向/全屏显示真实能力状态，音量显示不可用原因。

P3-B 检查覆盖百分比和方向映射、全屏/恢复边界、Presenter/Ability 接线、无新增敏感权限/依赖、P0 Index SHA-256 和既有保护约束。UI UX 检索脚本因本机没有 `python`/`py` 命令未能运行，本批采用已读取的移动端规则与现有 48vp+触控/无障碍约束；未做视觉重构。

构建过程曾因环境变量缺失分别遇到 hvigor daemon 无输出、`DEVECO_SDK_HOME` 为空和 `java ENOENT`；临时设置 DevEco SDK/JBR 后最终 `CompileArkTS`、`PackageHap`、`SignHap` 全部成功。最终签名产物 `entry/build/default/outputs/default/entry-default-signed.hap` 为 38,689,333 bytes，SHA-256 `7A5257B4E313909095F3AF7EC596D485DA5994237DD7ECA36EF9932600729EBA`。P3-B 未安装 HAP、未启动设备、未自动修改真机音量/亮度/方向；真实窗口效果、离页恢复、音量 unavailable 文案和深浅色/大字号/读屏视觉仍待真机验收。

## T6 第七批：P2-B 系统媒体读取（2026-09-18）

已完成代码、P2-B 检查、API 26 ArkTS 编译、HAP 打包和签名，待用户真机验证：

- `EntryAbility` 不请求权限；`HomePage` 在 `aboutToAppear` 通过 `UIAbilityContext` 构造 `HomeMediaRepository`，系统视频来源内部使用公开 `PhotoAccessHelper` 与 `abilityAccessCtrl`。
- `module.json5` 仅声明 `ohos.permission.READ_IMAGEVIDEO`。系统视频来源首次点击只显示未授权状态，用户显式点击授权按钮后才调用 `requestPermissionsFromUser`；拒绝、不可再次请求/需系统设置、未授权、空库、查询失败分开建模，均不自动打开 Picker 或设置页。
- `getAssets` 使用 `PhotoType.VIDEO`、`DATE_ADDED` 倒序和 100 项上限，映射公开 `PhotoAsset.uri`、`displayName`、毫秒 `DURATION`；无 URI 解析、缩略图、媒体内容读取、日志或复制，`FetchResult` 在 `finally` 关闭。
- 系统媒体条目沿用 HomePage 现有选中→显式 AVPlayer/MPV 路由；开发预览、本次选择、播放引擎和 SMB/P4/P5/P6 边界未改变。

P2-B 静态检查覆盖视频过滤/排序/字段映射、启动路径不触发授权、`finally` 关闭、隐私/持久化/权限/依赖边界、显式引擎路由和 P0 Index 哈希。UI 保留现有双栏/窄屏布局、48vp+触控目标与可访问文本；UI UX 检索脚本因本机无 Python 解释器未运行，使用已读取的移动端触控、反馈、无障碍规则，未做视觉重构。

本批未安装 HAP、未启动设备、未自动点击授权或访问真机媒体库。API 24 实际授权结果、部分授权范围、媒体列表、PhotoAsset URI 的 AVPlayer/MPV 播放、错误状态呈现和真实视觉效果均待真机验收。

最终签名产物：`entry/build/default/outputs/default/entry-default-signed.hap`，38,721,534 bytes，SHA-256 `8B1D6A39D90B44F77369A1E80AD8D9BA617E5B7EF28173E7CC591E15D6EA29B5`。

## T6 第八批：设置与偏好第一批

日期：2026-09-18

已完成代码、设置检查、全部 verify 脚本与 API 26 编译/打包/签名：

- 新增严格 `schemaVersion=1` 的 `PreferencesModel.ts` 与 HarmonyOS Preferences `Preferences.ets`，只保存 `defaultEngine`（`avplayer` / `mpv`）和 `rememberPlaybackPosition`（默认 true）。损坏数据回到默认值，不记录原始内容；写入使用单一 Promise 队列并在 `put` 后明确 `flush()`。
- SettingsPage 以播放、MPV、字幕、关于四区呈现。播放区保存默认引擎和记忆播放位置，显示当前“结束后返回首页”及延期的下一文件；MPV 硬解/HDR 是只读事实说明；字幕区只说明播放页临时开关、外挂字幕和 75–150% 临时缩放；关于区显示 0.0.1、GPL-3.0 方向、mpv-arkts 1.0.0 包级 MIT 与 native 依赖闭包待审计，未发布 GitHub 显示“尚未发布”。
- HomePage 读取同一设置。媒体与 Continue Watching 仍需用户显式点击 AVPlayer 或 MPV；默认引擎只改变按钮默认标记。`rememberPlaybackPosition=false` 时不显示继续播放记录。
- PlayerPage 路由严格校验 boolean，缺失字段兼容为 true；关闭记忆时所有 checkpoint、暂停、错误、离页和 ended 历史写入均由单一门控跳过，既有记录不删除，重新开启后仍可读取。未改 Engine、hwdec、HDR、subtitle 命令、权限、依赖或网络。

新增 `verify-t6-settings.mjs`、`docs/design/settings-preferences.md`，并同步更新既有检查以保留新的显式路由契约。设置持久化、默认按钮语义、关闭记忆后的真实行为和 UI 视觉效果待真机验收；本批未安装 HAP、未启动设备、未自动操作真机。

最终签名产物：`entry/build/default/outputs/default/entry-default-signed.hap`，38,766,972 bytes，SHA-256 `54EC462CAAC24E655BCA74E8A9C0E36A3C2CDB1BE45F3353040C0F4BA20059ED`。

## T6 第九批：P6-C 跨重启历史 URI 失效后的显式重选（2026-09-18）

### 真机失败事实与根因

用户已确认：记忆播放位置开启时，同一进程返回首页后继续播放卡正常出现，点击卡可恢复；关闭应用重新打开后卡片仍存在，但进入播放页无法打开历史媒体，提示“历史文件可能无法访问，请返回首页重新选择”。历史记录本身仍可读，失败发生在重启后重新打开历史 URI。

`PlaybackHistory` 持久化的是 URI/元信息，`OpenedMediaSource` 的 FD 只在当前播放会话内有效；重启后 `LocalMediaSourceResolver` 再次调用 `fileIo.openSync(uri)`，API 24 设备上的原授权失效，因而进入 PlayerPage error。API 26 SDK 中 `DocumentViewPicker.select()` 只声明返回 URI；`@ohos.fileshare.persistPermission()` 虽存在，但声明要求 `ohos.permission.FILE_ACCESS_PERSIST`，不属于当前普通应用边界，也没有 API 24 证据，因此没有接入。

### 最小修复

- `PlayerPage` 错误态在历史 URI 失败时增加用户显式点击的“重新选择视频并恢复进度”按钮。
- 点击后复用现有 `DocumentViewPickerAdapter`；未点击时不打开 Picker，取消选择保持错误态。
- 选择成功后把新 URI 交给当前显式选择的 AVPlayer/MPV，Resolver 创建新的 opaque FD，并传入原历史位置；不猜标题、不静默替换、不自动切换引擎或 fallback。
- 新选择仍无法打开时保留诊断错误态；新增 `scripts/verify-p6-c.mjs` 做最小静态回归。

本批未自动操作 Picker/媒体，也未把构建结果写成真机通过。待用户复验：重启后从继续播放卡进入错误态，点击重选并选择同一视频，确认当前显式引擎打开且进度恢复；在 Picker 取消时确认仍停留在可诊断错误态。

本批全部 `scripts/verify-*.mjs` 均通过（FTP transport 检查保留既有外部 curl 归档/arm64 库缺失的 BLOCKED 说明但退出成功）；API 26 Debug `CompileArkTS`、`PackageHap`、`SignHap` 均成功。HAP：`entry/build/default/outputs/default/entry-default-signed.hap`，38,742,995 bytes，SHA-256 `071EF5A711CD5A6119EC2EABDFD33BAA399B6809B517FA7A43C98115F024311D`。
