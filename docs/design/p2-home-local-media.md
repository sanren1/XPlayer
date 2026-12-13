# P2 首页和本地媒体

更新日期：2026-09-18。本文区分代码/构建完成与设备验收，不把开发预览当作设备媒体能力证据。

## 交付状态

| 项目 | 状态 | 证据边界 |
|---|---|---|
| HomePage、Settings 占位页、导航与路由 | 代码完成、API 26 ArkTS 编译通过 | 页面已加入 `main_pages.json`；T6 后 `EntryAbility` 默认加载 `pages/HomePage`，`Index` 保留为诊断路由 |
| 平板双栏/窄屏单栏、开发预览、列表及加载/空/错误/不可用状态 | 代码完成、编译通过 | GridRow 在 760vp 以上双栏；设备分辨率、系统字号和深浅色视觉仍待实机查看 |
| MediaRepository/MediaSource、DocumentViewPicker 适配边界 | 代码完成、静态检查通过 | 普通应用只保留用户显式 Picker 选取；系统视频源已因权限级别不适用于普通应用而撤销 |
| Continue Watching 数据与去重/更新/排序 | P2 纯逻辑代码完成；P6-A 已接入单条持久化记录 | P2 模型仍只保留 opaque mediaId、位置、时长、更新时间；P6-A 的 URI/标题持久化边界见下文 |
| 权限、依赖与媒体复制范围 | 静态检查与设备安装门通过 | 网络阶段仅声明 `INTERNET`；本地媒体不申请 `READ_IMAGEVIDEO`/WRITE，不复制到私有目录 |
| Debug HAP 构建与签名 | 通过 | `entry-default-signed.hap`，38,734,815 bytes，SHA-256 `E531BCB85DB293DB247B86629B7843F2EE79A05C1EA389B875E23D11C072E6F0` |
| 安装、页面交互与视觉验收 | 安装启动通过；交互待用户验收 | 设备 `59LYD26109200438` 已成功覆盖安装并启动；Picker、页面与播放行为不能由此视为通过 |

## 页面与来源模型

首页使用 HarmonyOS 原生 ArkUI 控件和系统默认字体。GridRow 在宽屏显示左侧来源栏与右侧媒体内容，窄屏将其折为单列。来源栏只保留“最近打开”“本次选择”两个应用内分组；API 24 下这些名称不代表可递归访问的磁盘目录。Home/Settings 悬浮 Tab 位于滚动内容之外，列表不会被其遮挡；当前页同时使用边框和“当前”文字表示选中。系统语义颜色资源随系统浅色/深色模式变化，按钮使用原生按压反馈，触控目标高度不低于 48vp，分组之间至少留 8vp。

“最近打开”当前只来自正式的单条播放历史；`HomeMediaRepository` 不持有 Ability 上下文，也不接入 `PhotoAccessHelper`。设备安装门证明 `READ_IMAGEVIDEO` 为普通应用不可申请的 `system_basic` 权限，因此系统视频源及授权状态 UI 已撤销，不使用系统签名或特殊 ACL 绕过。

DocumentViewPicker 返回的视频在媒体来源页只在当前页面会话内保留 URI，并进入 `permission-required` 状态；界面使用通用“已选择的视频”标题，不解析文件名，不写入日志或磁盘，也不复制到应用私有目录。P6-A 仅在用户实际播放后按 Plan 要求把一条历史的 URI/标题/进度写入 Preferences；Picker 权限持续性、URI 可重开性和系统媒体实际播放仍未实测。

P1 `MediaItem` 用于列表项；FD 只存在于既有 P0 播放打开路径，本次没有将 FD 加入列表或 Continue Watching。继续观看纯模型不引用 `MediaItem`，也不含 URI、标题、路径或 FD。`deduplicateAndSortContinueWatching()` 按 mediaId 去重、保留最新进度并按更新时间倒序；`updateContinueWatching()` 替换同一 mediaId 的记录并重新排序。P2 阶段的列表数据只用于开发预览；真实媒体历史持久化由 P6-A 单独接入，不能把预览列表当作历史记录。

列表项只支持选中展示，不开始播放；Picker 条目必须由用户显式选择 AVPlayer 或 MPV 后才进入 PlayerPage，不自动选引擎或 fallback。P2 不接入 API 26 目录权限；P6-A 已接入正式 PlayerController/Engine 页面和单条持久历史。`EntryAbility` 的当前正式入口已由 T6 切换到 `HomePage`，`Index` 仍保留为诊断路由。

## 验证

已通过：

- `node scripts/verify-p0-scope.mjs`
- `node scripts/verify-player-contract.mjs`
- `node --experimental-strip-types scripts/verify-p2-scope.mjs`
- `node --experimental-strip-types scripts/verify-p2-b.mjs`
- API 26 `assembleHap --mode module -p product=default -p module=entry -p buildMode=debug`：ArkTS 编译、打包与 SignHap 均成功。
- 当时的 P2 检查记录 P0 `Index.ets` SHA-256 为 `354F63208CBAB69CF0643123095C59C51C057896C7C0EA2A1393F4B558CA4A61`。P0.1 真机验收后，当前静态保护基线已重定标为 `A9C8823E66333B7942C8CA01733567DAA0A885476633BB215055F15ABD837BA5`；页面路由可用且默认入口未改变。

Hvigor 仍报告已有 OHPM 依赖安装告警和 `mpv-arkts` 声明告警；页面路由 API 也有弃用提示，但本轮 ArkTS 编译、HAP 打包和签名均通过。

## 待设备/用户验收

设备已安装并启动修正版。待用户检查 API 24 页面路由、DocumentViewPicker 选取及取消流程、Picker URI 在页面会话期间的有效性、平板横竖屏和窄屏布局、系统深浅色及大字号、无障碍焦点顺序和返回行为。系统视频授权、部分授权范围与 PhotoAsset URI 不再属于验收项。代码、构建、安装和启动均不能替代这些交互事实。

## T6 第七批 P2-B（2026-09-18，历史方案已撤销）

以下记录说明当时完成过的实现，但该路线随后在设备安装门被否定，不再待用户验证：

- `SystemVideoMediaSource` 以注入的 `UIAbilityContext` 创建 `PhotoAccessHelper` 和 `AtManager`；没有全局 service locator，HomePage 仍只依赖 `HomeMediaRepository`。
- 仅声明 `ohos.permission.READ_IMAGEVIDEO`。权限请求不在 `EntryAbility` 或 HomePage 启动路径，只有系统视频来源的授权按钮触发；拒绝与授权设置状态不自动打开 Picker 或系统设置。
- 查询只过滤视频、按 `DATE_ADDED` 倒序并限制 100 项；`PhotoAsset.uri` 作为稳定 id/URI，`displayName` 作为标题，`DURATION` 按公开毫秒字段映射；不解析 URI、不记日志、不复制媒体、不持久化系统库、不加载缩略图，`FetchResult.close()` 位于 `finally`。
- 系统媒体条目复用现有显式 AVPlayer/MPV 路由；无自动播放、自动选引擎或自动 fallback。最近打开开发预览和本次 Picker 规则保留。

当时的源码检查和构建通过不能覆盖设备权限事实：带 `READ_IMAGEVIDEO` 的 HAP 安装失败，设备返回 `9568289` / `grant request permissions failed`；SDK 定义为 `availableLevel: system_basic`，应用为 `appPrivilegeLevel: normal`。修正版已删除这些代码和权限，只保留 Picker；全部 18 个检查、API 26 构建、设备覆盖安装与启动均通过。设备 `bm dump` 仅列出 `ohos.permission.INTERNET`。

## P6-A 变更（2026-09-18）

P2 的继续播放开发预览数据已移除。正式首页现在只从 Preferences 读取一条真实播放历史；无记录时不显示继续播放卡，有记录时显示持久化的标题、位置、时长和（时长已知时）进度条，并由用户显式选择 AVPlayer 或 MPV 后进入 PlayerPage。首页不显示 URI，不自动播放，也不自动选择引擎。

P6-A 的历史记录、首页路由和恢复位置代码已完成，纯模型/隐私/节流/路由检查及 API 26 ArkTS 编译、HAP 打包和签名已完成。Preferences 中只保存一条 JSON 记录，包含 `schemaVersion`、`mediaId`、`uri`、`title`、`positionMs`、`durationMs`（未知编码为 `null`）和 `lastPlayedAtMs`；不保存 FD、路径派生值或媒体副本。Preferences 内容属于本地不可信输入，损坏或非法数据会保留原值并返回不含 URI/标题的诊断错误。

本批尚未安装 HAP 或启动/操作设备。跨重启的 URI 授权、实际恢复 Seek、进度持久化效果、历史文件失效提示和深浅色/大字号/无障碍视觉表现均待真机验收；播放完成状态、清空历史、多条历史及后台/生命周期压力矩阵不属于 P6-A。

P6-A 签名产物：`entry/build/default/outputs/default/entry-default-signed.hap`，38,667,531 bytes，SHA-256 `2D5ACAC84F8C35DFD678B76DBAE5CD8681A652C8F32D772EA6FC2C3705A18DA9`。


