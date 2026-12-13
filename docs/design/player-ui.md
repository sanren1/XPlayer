# U2 播放器与诊断 UI

更新日期：2026-09-19

## 页面层级与边界

`PlayerPage` 仍沿用现有 `GridRow` 视频列和 `playerCanvas()`。画布调用不受轨道面板、控制显隐、错误态或响应式分支卸载；轨道面板只追加在视频列之后。系统/页内返回顺序保持为：关闭轨道面板 → 退出全屏 → 离页。`subtitlePickerInFlight`、`onPageHide/onPageShow/aboutToDisappear` 的 Picker 临时覆盖与 teardown 边界未改变。

错误卡按“发生了什么 / 下一步 / 关联码”呈现，只使用固定脱敏文案、当前 correlation id 和已有显式动作：AVPlayer 的“使用 MPV 重试”、历史媒体的“重新选择视频并恢复进度”，没有自动重试。不会展示 URI、文件名、路径、原始异常或堆栈。

轨道面板按音轨、内嵌字幕、外挂字幕与显示调整分组。loading、available、empty、error、unavailable、permission-required 只在 UI 映射为固定用户文案；读取错误没有真实重试接口时仅提示关闭面板并重新进入。当前选择使用 Radio 的 checked 状态，能力和命令 pending/失败继续使用现有 Presenter、generation、disabled 语义。

Settings 的诊断区在页面显示或用户手动刷新时读取 O1 快照，呈现当前 correlation id、最近固定 category/eventCode/state/level 与 generation/platformCode/quantity 字段；支持空态和清空。没有后台 timer，不展示自由文本或敏感身份字段。

控件使用 `HomeTheme` token、原生 Button/Radio、至少 52vp 的主要触控目标和 8vp 间距；轨道项移除固定高度以允许大字号换行。深色视频画布保留固定深色，页面文字、边框、禁用与焦点状态继续使用语义 token。

## 检查与证据边界

新增 `scripts/verify-u2-player-ui.mjs`，断言画布不被面板条件卸载、返回顺序与 Picker teardown 保护、错误文案脱敏、字幕 URI→FD→`fd://`/release 边界和诊断隐私字段；包含最小可运行状态映射检查。全部 `scripts/verify-*.mjs` 通过；FTP 检查保留既有外部 curl 归档/arm64 库缺失的 BLOCKED 说明但退出成功。

API 26 Debug `CompileArkTS`、`PackageHap`、`SignHap` 通过。签名 HAP：`entry/build/default/outputs/default/entry-default-signed.hap`，38,888,474 bytes，SHA-256 `01743A0A4910E1115F5BBBE9CEA758BBBA1673EAD159637699554E1387A0E36F`。本批未安装 HAP、未操作真机，不宣称视觉、读屏、字幕加载/渲染或真实网络功能通过。

U3 已完成代码与静态契约；待真机：小屏/横屏、大字号与动态字体换行、深浅色对比、焦点框与读屏顺序、安全区、系统返回和轨道/字幕实际效果；并保留 P4-B 外挂字幕失败复验及真实 FD/字幕渲染边界。

## U3 代码与构建事实

U3 已完成 Player/Home/Network/Settings 的响应式 Grid、安全区 padding、滚动底部 inset、Home 媒体条目动态高度、导航当前态与焦点语义收口。播放器控制区仅使用 HomeTheme 语义色；固定深色仅保留在视频画布内，既有 WindowSystemControls 全屏/方向逻辑与页面返回顺序未改。新增 scripts/verify-u3-ui.mjs，全部 scripts/verify-*.mjs 通过；FTP transport 保留既有 curl/arm64 依赖 BLOCKED。

API 26 Debug CompileArkTS、PackageHap、SignHap 通过。签名 HAP：entry/build/default/outputs/default/entry-default-signed.hap，38,897,743 bytes，SHA-256 A8B0E53CBDFC0864B119AE7F7C842EB89D030A5CB52D6D6C95177B7C83987140。本批未自动选择媒体、修改主题/字号/方向或替用户做视觉判断；安装/启动仅在设备在线且未锁屏时执行。

U3 待真机：375vp 级窄屏、横屏和平板双栏实际布局，最大字号换行，深浅色对比，系统焦点框/读屏顺序，安全区与滚动末项可见性，播放器 XComponent/控制与轨道面板实际效果，系统返回顺序，以及 P4-B 外挂字幕失败复验和真实 FD/字幕渲染。
