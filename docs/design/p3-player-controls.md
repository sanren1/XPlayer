# P3 完整播放控制

更新日期：2026-09-18。本文记录正式 PlayerPage 的播放控制与 P3-B 系统窗口控制接线；代码/构建通过不表示真实设备效果已通过。

## 交付状态

| 项目 | 状态 | 证据边界 |
|---|---|---|
| 独立 PlayerPage、Presenter 和 P1 PlayerState 映射 | 代码完成 | 默认页和 HomePage 均未接入；Controller adapter 不在路由页实例化 |
| 播放/暂停状态演示、时间、进度条、±10 秒、倍速和横向 Seek | 代码完成、纯逻辑检查通过 | 进度/播放状态仅更新本地预览；没有打开媒体或启动引擎 |
| 单次 Seek 提交、相同位置抑制和边界裁剪 | 纯逻辑检查通过 | Moving 仅更新预览；Click/End 通过一次性提交协调器；±10 秒限定在 [0, duration] |
| 音量、亮度、方向和全屏调用边界 | P3-B 代码完成、检查通过 | `EntryAbility` 通过 Ability-owned `LocalStorage` 注入 `WindowSystemControls`；亮度、方向、全屏调用公开 Window API；系统音量明确 unavailable |
| 锁定、自动隐藏、计时器释放与过期回调隔离 | 纯逻辑检查通过 | 锁定后只显示解锁入口；自动隐藏仅在状态允许时运行，页面消失会 dispose |
| 平板/窄屏适配与无障碍标注 | 代码完成 | ArkUI GridRow 在 840vp 起将画布和设置分栏；字号、方向、安全区和深浅色仍待设备目测 |
| 路由 | 代码完成、隔离检查通过 | `main_pages.json` 增加 `pages/PlayerPage`；EntryAbility 仍默认加载 `pages/Index` |
| 权限与依赖 | 静态检查通过 | 无新增权限、依赖或平台播放 API |
| API 26 ArkTS 编译、HAP 打包与签名 | 通过 | `CompileArkTS`、`PackageHap`、`SignHap` 均成功 |
| 设备安装、启动和视觉/交互验收 | 待真机验收 | 本轮不安装或启动 HAP；真实亮度/方向/全屏效果、离页恢复、音量 unavailable 文案和触控手感未验证 |

## 页面与命令边界

正式 `PlayerPage` 使用 `ControllerPlayerPresenter`；系统控制实现由 `EntryAbility` 创建并经 `LocalStorage` 注入为 `WindowSystemControls`。如果 Ability 注入缺失，页面只显示明确的窗口能力未注入状态，不构造伪成功。正式页仍通过 Presenter 访问播放和系统控制，页面没有直接调用 Window/audio API。

`PlayerControlsPresenter` 是页面的单一命令边界。`ControllerPlayerPresenter` 将播放、暂停、毫秒 Seek 和正数倍率映射到 P1 `PlayerController`，并把 `PlayerState` 映射到控件状态。音量、亮度、方向、全屏都经可注入 `SystemControls`；`WindowSystemControls` 只消费公开 Window API。系统音量不调用 audio API：SDK 中 API 24/26 可用的公开 `AudioManager.setVolume` 声明需要 `ohos.permission.ACCESS_NOTIFICATION_POLICY`，项目不申请该特权权限；API 19/20 才出现的应用/流百分比接口不作为 API 24 基线。亮度使用 `percent / 100` 映射到窗口 `[0.0, 1.0]`，`0%` 是最低亮度；SDK 规定的 `-1.0` 仅用于恢复系统默认/进入页面前值。方向 `automatic` 映射到 `window.Orientation.UNSPECIFIED`，其余映射到 `LANDSCAPE`/`PORTRAIT`。全屏使用 `setWindowLayoutFullScreen` 与 `setWindowSystemBarEnable` 的组合；不把 `WindowProperties.isFullScreen` 当作 navigation bar 可见性 getter。离页通过 Presenter 调用适配器恢复保存的亮度和方向，并退出播放器的非沉浸布局、显示 `status/navigation`（应用默认状态）。

时间和位置一律使用毫秒；速率使用倍率，`1.0` 为正常速度。Slider 移动与横向手势只更新预览值，松手后提交一次；轨道点击只提交一次；Click/End 的重复回调、相同位置和边界值由纯逻辑协调器处理。±10 秒按钮保留作为无需拖动的替代操作。横向手势只作用在无控件的画布区域，不取代 Slider 或按钮。

锁定在 Presenter 命令门处阻断播放与系统控制；页面只展示“解锁控制”。系统返回键仍按轨道/字幕面板→全屏→页面离开的顺序消费；非全屏时返回可离开页面。窗口调用异步失败只返回明确的非敏感状态，不显示媒体 URI、标题或底层错误细节。

## 控件显示与布局

控件自动隐藏延时为 5 秒，仅在状态为播放演示时允许隐藏。暂停、拖动/Seek、倍速菜单展开、错误、无障碍焦点和锁定都会阻止隐藏。状态机只拥有一个计时器；重新调度或页面消失时清理旧 timer，generation 检查会忽略已经进入事件队列的陈旧回调。控件无位移/淡入动画，因此 reduced-motion 下不会启动空间动画。

画布使用固定深色影院背景；操作卡片和文字沿用 P2 `HomeTheme` 语义资源与系统字体。触控按钮/Slider 高度至少 48vp，相邻控件留至少 8vp。控制按钮有可读文字与 `accessibilityText`；当前方向、倍速和锁定状态也有文字说明。全页不使用结构 emoji、网页 Hero、Google Font、CSS 或第三方 UI 框架。页面使用滚动容器和内边距适配窄屏；实际系统安全区、横竖屏、大字号、深浅色和视觉对比必须由真机检查确认。

## 检查与构建

已执行纯逻辑与隔离检查：

```text
node --experimental-strip-types scripts/verify-p3-controls.mjs
node --experimental-strip-types scripts/verify-p3-b-controls.mjs
node --experimental-strip-types scripts/verify-p2-scope.mjs
node scripts/verify-p0-scope.mjs
node scripts/verify-player-contract.mjs
```

P3 检查覆盖单次 Seek、相同位置抑制、±10 秒边界、自动隐藏 blocker、timer 清理与 generation、锁定命令门、P1 状态映射、路由隔离、Index 哈希、权限/依赖和 P0/P1/P2 保护文件哈希。P3-B 检查额外覆盖亮度百分比、方向映射、全屏/恢复边界、Presenter/Ability 注入、无 audio/反射 API、无新增敏感权限/依赖和 Index 哈希。

API 26 构建命令：

```text
& 'E:\Software\DevEco Studio\tools\hvigor\bin\hvigorw.bat' assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --stacktrace
```

构建结果：API 26 ArkTS 编译、HAP 打包和签名通过。产物 `entry/build/default/outputs/default/entry-default-signed.hap`，38,689,333 bytes，SHA-256 `7A5257B4E313909095F3AF7EC596D485DA5994237DD7ECA36EF9932600729EBA`。当前 `Index.ets` SHA-256 为 `A9C8823E66333B7942C8CA01733567DAA0A885476633BB215055F15ABD837BA5`；本批未改动 P0 Index。EntryAbility 正式加载 `pages/HomePage`，并把窗口适配器放入 Ability-owned `LocalStorage` 后传给 `loadContent`；未安装或启动 HAP。

## 待真机验收

真实播放与暂停、实际视频画面/Surface、系统音量不可用状态、窗口亮度调用、屏幕方向和全屏效果、离页窗口恢复、手势灵敏度/冲突、自动隐藏时序、锁定与返回手感，以及浅色/深色/大字号/窄屏/平板横竖屏视觉均待目标设备验收。API 24 P0.1 的 MPV 音画和 5 次生命周期回归仍按 `docs/design/p0-validation.md` 执行；P0.5 HDR/Dolby 结论仍未测试。P4-B、P6-A/P6-B 的真实设备验收状态不因本批改变。

## P3-B API 与构建事实

本批核对本机 API 26 SDK `E:\Software\DevEco Studio\sdk\default\openharmony\ets\api`：

- `@ohos.window.d.ts`：`Window.brightness` 和 `setWindowBrightness` 自 API 6/9，`setWindowLayoutFullScreen`、`setWindowSystemBarEnable`、`setPreferredOrientation` 自 API 9，`getPreferredOrientation` 自 API 12；相关声明无新增权限。`brightness = -1.0` 表示恢复系统亮度，`Orientation.UNSPECIFIED` 表示由系统决定。
- `@ohos.multimedia.audio.d.ts`：API 7 的公开 `AudioManager.setVolume` 声明需要 `ohos.permission.ACCESS_NOTIFICATION_POLICY`；`setAppVolumePercentage` 自 API 19，按流读写百分比的替代 API 自 API 20，均不作为 API 24 基线。项目未添加 audio import 或敏感权限。
- 适配器将窗口异步操作串行化；全屏第二步失败时回滚窗口布局，回滚失败则返回“窗口状态未确认”，离页仍会尝试应用默认非沉浸布局。所有失败状态仅为非敏感文案，不包含 URI、标题或底层异常对象。

本批最终签名 HAP：`entry/build/default/outputs/default/entry-default-signed.hap`，38,689,333 bytes，SHA-256 `7A5257B4E313909095F3AF7EC596D485DA5994237DD7ECA36EF9932600729EBA`；未安装 HAP、未启动设备、未修改真机系统状态。


