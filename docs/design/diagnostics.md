# 脱敏诊断链

O1 建立了进程内唯一的 `XPlayerDiag` HiLog 适配层（domain `0xD026`）和容量 128 的内存环形缓冲。事件只有固定的 `category/eventCode`、级别、时间、短寿命 correlation/session id，以及可选的 controller generation、engine、protocol、state、平台数值码和数量；调用方不能传入自由文本或 key/value map。快照通过 `recentDiagnosticEvents()` 读取，`clearDiagnosticEvents()` 清空；进程结束后数据自然丢失，不写文件、不上传、不联网、不新增依赖。

当前接线覆盖 Entry/Page 生命周期、视频/字幕 Picker 请求/结果/取消/错误、AVPlayer/MPV Engine 阶段与错误、Controller 状态/命令/generation、AV/MPV Surface 创建/改变/销毁、媒体与外挂字幕 FD 的 open/hand-off/close/error、音轨/字幕命令结果，以及 WebDAV 请求/结果/关闭/错误阶段。高频位置更新、seek moving 和网络 `readAt` 分块不逐条写入。

隐私边界：诊断事件不记录 URI、路径、文件名、标题、字幕内容、主机、端口、用户名、凭据、认证头、capability 或原始异常对象；HiLog 参数为固定类型和白名单值。设置诊断 UI 后续只应消费快照和 `currentDiagnosticCorrelationId()`，不显示内部堆栈。

验证边界：`scripts/verify-o1-diagnostics.mjs` 是可运行的环形模型测试和静态隐私/接线断言；API 26 ArkTS 编译/打包只证明代码与构建，不证明真机 HiLog。需由后续真机旅程通过 HDC `hilog` 获取设备证据；本批不安装 HAP、不操作真机，也不宣称设备日志已验证。

本批 API 26 Debug `CompileArkTS`、`PackageHap`、`SignHap` 通过；签名 HAP 为 `entry/build/default/outputs/default/entry-default-signed.hap`，38,791,858 bytes，SHA-256 `0C60D9486C52E957B1EC1EAA867E0433CFB87CB26643D8F8E03A84FBA41F6F33`。全部 `scripts/verify-*.mjs` 通过；网络 FTP 脚本保留既有“缺少官方 curl 归档/arm64 库”的 BLOCKED 说明但退出成功。
