# U1 应用壳与正式 UI

状态：2026-09-19，U1 代码与静态契约、U3 响应式/主题/安全区代码与静态契约及 API 26 Debug 构建完成；视觉、读屏、系统栏和网络协议仍待真机验收。

## 信息架构

- `Home`：真实 `DocumentViewPicker`、本次选择、继续播放、显式 AVPlayer / MPV、历史和设置行为。
- `Network`：WebDAV / FTP 会话内表单与 HTTP/FTP 明文风险确认；SMB 只有尚未启用入口。当前适配器未接线，连接、目录和远端条目不会伪造。
- `Settings`：播放 Preferences、MPV 事实边界、字幕、网络与隐私、诊断入口占位、关于与许可证说明。
- `PlayerPage` 与轨道/字幕页继续沿用既有路由，本批不做视觉收敛。

主导航由 FloatingHomeNavigation 统一提供三项，当前项同时由文案、边框和无障碍描述表达；页面底部滚动 inset 预留导航与系统手势区。Home、Network、Settings、Player 根容器使用系统安全区 padding；系统返回仍由路由栈处理。

## 状态与边界

`NetworkPage` 使用小型 `NetworkView` / `NetworkProtocol` 状态模型覆盖连接空态、表单、连接中、错误、空目录、浏览列表和不可用状态。用户名/密码只绑定页面组件状态，不写 Preferences、route 参数或诊断日志。`NetworkView` 的连接中、错误、空目录和浏览列表为适配器接线后的正式承载状态，U1 的可用出口是明确“尚未接线/不可连接”。

Home 的加载、空、错误、权限待验证和忙碌状态沿用真实 Repository / Picker 结果；不新增视频权限、假媒体或假目录。

## 可访问性与响应式边界

使用系统字体、HomeTheme 语义色和 ArkUI 原生 Button / TextInput / Checkbox；主要按钮高度 52–56vp，导航间隔至少 8vp，密码字段遮蔽且可粘贴。Home、Network、Settings 使用 600/840vp 响应式断点：窄屏单列，平板内容按 Grid 分栏；媒体条目和状态卡使用最小高度而非固定高度，允许大字号换行；滚动区底部保留导航 inset。播放器 XComponent 仍位于固定视频列，控制/轨道面板不卸载画布。

## 后续消费

U2 可消费统一三项导航、NetworkPage 的展示状态模型和 Settings 的诊断摘要；真实 WebDAV / FTP adapter 接线应在 I1 完成，并将连接中/错误/目录结果接入现有状态，不改变表单的会话内凭据边界。

## U3 代码与待真机清单

U3 已新增 scripts/verify-u3-ui.mjs，覆盖响应式 Grid、系统安全区 padding、导航焦点/当前态、动态文本最小高度、播放器画布深色边界和 SMB 不可用边界；全部 scripts/verify-*.mjs 通过，FTP transport 保留既有 curl/arm64 依赖 BLOCKED。API 26 Debug CompileArkTS、PackageHap、SignHap 通过；签名 HAP 为 38,897,743 bytes，SHA-256 A8B0E53CBDFC0864B119AE7F7C842EB89D030A5CB52D6D6C95177B7C83987140。唯一请求权限仍为 ohos.permission.INTERNET。

待真机验收：小屏/横屏/平板实际换行与 Grid 观感、最大系统字号、深浅色对比、系统焦点框和读屏顺序、状态栏/手势区实际 inset、播放器画布与控制手感、系统返回顺序，以及既有本地播放/字幕/网络旅程。U3 不自动选择媒体、修改主题/字号/方向或替用户做视觉判断。
