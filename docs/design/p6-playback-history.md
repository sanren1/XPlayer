# P6-A/P6-B 播放历史与完成返回

日期：2026-09-18

## 交付状态

P6-A 的代码、纯模型检查、API 26 ArkTS 编译、HAP 打包和签名已完成。签名产物为 `entry/build/default/outputs/default/entry-default-signed.hap`，38,667,531 bytes，SHA-256 `2D5ACAC84F8C35DFD678B76DBAE5CD8681A652C8F32D772EA6FC2C3705A18DA9`。

## P6-B：播放完成状态与返回首页（2026-09-18）

已完成代码、检查、API 26 ArkTS 编译、HAP 打包和签名：

- `ended` 从 Engine 事件保留到 `PlayerState`、Presenter 和 controls，不再被 Controller 映射为 `stopped`；显式 stop 仍发布 `stopped` 且位置归零，引擎切换 resume 逻辑未改变。控件对完成态显示“播放结束”。
- P6-A 尚未安装 HAP，因此在现有 schemaVersion=1 中直接增加严格 boolean `completed`，不建立迁移框架。正常保存为 `false`，完成保存为 `true`；已知 duration 的完成位置写为 duration，未知 duration 保留最后有限非负位置。错误码不回显 URI/标题。
- 每个 Controller generation 只处理一次 `ended`：先将完成快照提交到现有 Preferences 写队列，再调用 `router.back()`；不等待 `flush()` 才释放 Engine/Surface/FD。离页保存不会覆盖已提交完成记录。`load()` 先等待同一模块写队列 settle，避免首页回到页面时读取旧值。
- HomePage 将完成记录视为无“继续播放”卡，但记录仍保留在 Preferences；空记录和完成记录均不显示卡，也不新增完成列表、清空历史或自动播放/选引擎/打开 Picker。

`verify-p6-b.mjs` 及 P0/P1/T5/T5.1/P2/P3/P4/T6/P4-A/P4-B/P6-A 全部通过。最终签名 HAP 为 `entry/build/default/outputs/default/entry-default-signed.hap`，38,669,216 bytes，SHA-256 `E20A7BD68A1DBC180F891D89064FDF0554F806470104111424F0EDD546607B88`。本批未安装 HAP、未启动设备、未自动播放媒体；真实播放到结尾、自动返回、完成记录落盘和重启行为待用户真机验证。

schemaVersion=1 的直接扩展仅适用于 P6-A 尚未安装 HAP 的当前开发阶段；若未来已有设备安装旧 schema，再变更字段必须单独设计迁移。

本批没有安装 HAP、启动设备或自动选择媒体。以下结论是代码/检查/构建结论，不是设备验收结论。

## 存储与隐私边界

使用 HarmonyOS Preferences（`@kit.ArkData` / `preferences`）保存一个 key：`latest`。值为单条 JSON，字段为：

```text
schemaVersion
mediaId
uri
title
positionMs
durationMs（未知为 null）
lastPlayedAtMs
completed
```

只保存 Plan 明确要求的 URI 和标题；不保存 FD、路径派生值、缩略图、媒体内容或多个历史条目。数据被当作本地不可信输入处理：codec 拒绝空 id/URI/标题、`preview://`、负数/非有限时间和位置超过已知时长；损坏或非法值只产生固定错误码，不回显 URI/标题、不删除原值、不构造假记录。

播放器暂停、错误和页面离开会保存当前真实 `PlayerState`，并以 `completed=false` 标记未完成记录；播放中只在位置至少增加 10 秒时 checkpoint。所有写入经过单一串行队列并 `flush()`，没有后台常驻 timer，也不为每个 time update 写盘。

## 待真机验收

首轮设备验收发现返回首页后没有显示继续播放卡。根因是 HomePage 仅在组件首次创建的 `aboutToAppear` 加载历史，路由返回时页面实例被复用。现已改为在每次页面显示都会执行的 `onPageShow` 刷新偏好和历史，并增加静态回归断言；API 26 构建、18 项检查、设备覆盖安装与启动均通过。当前 HAP 为 38,734,815 bytes，SHA-256 `E531BCB85DB293DB247B86629B7843F2EE79A05C1EA389B875E23D11C072E6F0`，该失败项待用户复验。

1. 选择普通本地视频，播放后暂停或离开页面，确认首页出现真实标题、位置/时长和进度。
2. 关闭并重新启动应用，确认 Preferences 记录能读出；点击首页的 AVPlayer 或 MPV 按钮，确认只在点击后进入且不自动播放。
3. 对同一记录分别验证已知时长和未知时长；确认位置不超过时长，未知时长显示明确文案。
4. 让历史 URI 授权失效或文件不可访问，确认记录保留、页面显示“历史文件可能无法访问，请返回首页重新选择”，且不自动打开 Picker、不删除记录。
5. 观察暂停、错误、返回、Surface/FD/Engine 释放顺序，以及横竖屏、深浅色、大字号和读屏焦点；播放完成状态和压力/生命周期矩阵留到后续批次。

## P6-C：跨进程历史 URI 失效后的显式重选（2026-09-18）

首轮真机复验已确认：启用记忆播放位置后，同一进程返回首页和点击继续播放均正常；关闭应用重新打开时继续播放卡仍存在，但进入播放页无法打开历史媒体，显示“历史文件可能无法访问，请返回首页重新选择”。这不是历史记录丢失，而是 API 24 `DocumentViewPicker` 返回的 URI 授权在跨进程/重启后不可重开。

根因证据保持在现有边界内：`PlaybackHistory` 只保存 URI、标题、位置等元信息；`OpenedMediaSource` 的 FD 只属于一次会话；重启后 `LocalMediaSourceResolver` 必须再次 `fileIo.openSync(history.uri)`，失败后 PlayerPage 原先只有错误文案。SDK 26 本地声明中 `DocumentViewPicker.select()` 仅返回 URI，没有普通应用可调用的持久授权 API；`@ohos.fileshare` 的 `persistPermission()` 明确要求 `ohos.permission.FILE_ACCESS_PERSIST`（FolderAuthorization，API 11 起），因此未采用，也未申请系统级媒体权限、复制媒体或保存 FD。

本轮最小修复：历史 URI 打开失败时，播放页错误区域增加用户显式点击的“重新选择视频并恢复进度”按钮；按钮点击后复用 `DocumentViewPickerAdapter`，取消选择保持原错误态，不自动打开 Picker。用户选择后以新 URI 重新解析新的 FD，并调用当前已显式选择的 AVPlayer/MPV 与原历史位置；不按标题猜测、不自动切换引擎、不新增 fallback。新 URI 打开失败仍保留可诊断错误态并可再次显式重选。新增 `verify-p6-c.mjs` 覆盖该动作、取消分支和无自动 Picker 断言。

本轮全部 `scripts/verify-*.mjs` 均通过（FTP transport 脚本保留其既有外部 curl 归档/arm64 库缺失的 BLOCKED 说明但退出成功）；API 26 Debug `CompileArkTS`、`PackageHap`、`SignHap` 成功。HAP：`entry/build/default/outputs/default/entry-default-signed.hap`，38,742,995 bytes，SHA-256 `071EF5A711CD5A6119EC2EABDFD33BAA399B6809B517FA7A43C98115F024311D`。未执行需要用户手动选择媒体或视觉判断的真机操作；待用户复验：重启后卡片→播放页错误→点击重选→选择同一视频→保持原进度，及取消选择后错误态不变。
