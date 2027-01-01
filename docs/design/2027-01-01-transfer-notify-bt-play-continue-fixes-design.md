# 传输通知统一、BT 边下边播失败与继续播放漏显修复设计

日期：2027-01-01

## 1. 背景与已确认根因

### 1.1 下载管理多任务时通知交替不停刷新 & 信息不统一
结合源码与真机 `hilog`（`C01203/dev.xplayer.ohos/Ans` 每 0.5s 连续两次刷新普通通知、每 1s 刷新 `ContentType 8` 实况窗）确认：
1. **双 `CopyNotifier` 争抢实况窗与并发保活**：`NetworkCopyManager`（ID `7001`）与 `BtDownloadManager`（ID `7002`）各自实例化 `CopyNotifier`，各自独立调用 `backgroundTaskManager.startBackgroundRunning(context, ['dataTransfer'], reopen)`，同时各自按 500ms 刷新普通通知、按 1000ms 争抢同一个 `dataTransfer` 实况窗；任意一方先结束还会 `stopBackgroundRunning` 误停另一方的后台保活。
2. **一任务双通知 + BT 多任务轮询抖动**：单次任务同时发送普通通知与实况窗；`BtDownloadManager` 并发任务（`PARALLEL_DOWNLOADS >= 2`）各自在 500ms `waitForFiles()` 轮询中汇总字节喂给同一 `RateMeter`，任务增减及 `checking`/`copying` 阶段未更新导致进度与速率跳变。
3. **复制队列切换闪烁**：`NetworkCopyQueue` 串行切换任务时先 `finish()` 销毁通知与保活，再 `start()`/`keepAlive()` 重建。
4. **通知文案不统一与交互缺失**：复制标题为文件名而 BT 固定 `'BT 下载'`；实况窗 `total === 0` 时硬编码 `'正在复制…'`（BT 也显示「正在复制…」）；忽略 `index/count`；点击通知无法直达下载管理页；`NetworkCopyQueue` 收到通知栏取消事件后误标为 `error`（「传输中断，请点击重试」）。

### 1.2 播放下载中的 BT 任务显示「播放遇到问题」
结合真机截图（`Possible.Love.2026.2160p.NF.WEB-DL.DUAL.DDP5.1.Atmos.H.265-XEBEC.mkv`，下载速率 13 MB/s，MPV 引擎停在 `0:00 / --:--`，提示「播放遇到问题 — 网络连接中断 · 引擎: mpv · 关联码: ca」）与全链路排查确认：
1. **TS 与 C++ 尾部探测判定不一致 + 1 MiB 切片触发误判 seek**：`ReadOnlyRangeProxyCore.ts` 将距 EOF `<= 2 MiB`、长 `<= 2 MiB` 的请求判为 `isTailProbe`，但仍按 1 MiB 分块调 C++ `readFileRange`；而 `torrent_napi.cpp` 的 `isSmallTailProbe` 要求严格相等 `offset + length == size`。4K MKV 探测末尾 `Cues` 一旦超过 1 MiB，第一块被 C++ 误判为 seek，递增 `readGeneration` 并清空 piece deadlines，把在途读取打断为 `BT_RANGE_SUPERSEDED`；重试上限仅 2 次，超限即返回 HTTP 502 → `MPV_OPEN_FAILED`。
2. **`VideoHeadTailRanges` 首尾窗口偏小**：设计要求 `>= 2 GiB` 视频优先首 6 MiB + 尾 2 MiB（与 `BtStreamSession` 一致），实际 `torrent_napi.cpp` 仅检查首 4 MiB + 尾 1 MiB，4K MKV 头信息或末尾 `Cues` 易落到未就绪分片。
3. **`BtDownloadManager.openStreamPlayback()` 缺失起播预热与续播预缓冲**：对比 `BtStreamSession.start()`，未对 `resumePositionMs > 0` 对应的 `resumeOffset` 做预缓冲，也未提前调用 `prioritizeAheadAsync()`；同时 `ReadOnlyRangeProxyCore.runPrefetch()` 在首块读完后立即并发预取后续块，与起播探测争抢 deadline。
4. **`MpvPlayerEngine.ets` 的 `stream-lavf-o` 含未转义逗号导致静默失效**：`reconnect_on_http_error=429,502,503,504` 在 mpv 键值列表语法中因逗号分隔解析失败并被 `catch` 吞掉，导致 `reconnect=1` 等重连参数完全未生效。
5. **辅助问题**：回环代理固定返回 `application/octet-stream`（不利于 AVPlayer 重试识别封装）；`LoopbackBtRangeProxy` 未细化 `BT_READ_FAILED` / `BT_RANGE_SUPERSEDED` 等诊断原因码；`BtDownloadManager` 写入 `BtProgressStore` 漏存 `trackers`。

### 1.3 播放本地电影后侧边栏没有「继续播放」信息（及全来源同步排查）
1. **聚合 / 聚合详情页播放未触发 `historyDirty`**：`HomePage.onPageShow()` 仅在 `this.historyDirty === true` 时调用 `loadHistory()`；从「聚合」或「聚合详情页」播放本地已拥有电影/剧集、SMB/WebDAV/FTP、Jellyfin/Emby、在线 VOD（Stremio / WebSelector / MacCMS）均未置 `historyDirty`，返回主页侧栏不刷新（另：VOD 续播进聚合详情页再播 BT 时也漏传 `onPlayBt`）。
2. **本地历史校验拒绝 `durationMs === 0` 或 `positionMs > durationMs` 且静默吞错**：`AvPlayerEngine` / `MpvPlayerEngine` 可能上报 `durationMs: 0` 或片尾 `positionMs` 略超 `durationMs`，`PlayerPage.persistCurrentPlaybackHistory()` 未归一化，触发 `PlaybackHistoryModel.ts` 的 `INVALID_RECORD` 静默丢弃；且历史数组任一坏记录会锁死整份 `load()`/`save()`。
3. **`mergeContinueWatching` 硬过滤丢弃 `maccms`**：`UnifiedContinueModel.ts` 仅允许 `'stremio-http'` 和 `'web-selector'`，MacCMS 进度已存盘但永不进入侧栏。
4. **其他同源漏项**：
   - `HomePage.toggleWatched` 的网络 `server` 分支未调用 `loadHistory()`；
   - `MediaServerBrowser` 对无 `lastPlayedAtMs` 的 Jellyfin/Emby 项用 `Date.now() - i` 占位，抢占前 3 位挤掉本地电影；
   - `SettingsContent`「清除所有播放记录」漏清 `VodProgressStore`。

---

## 2. 设计方案

### 2.1 统一传输通知与后台保活协调（`TransferNotificationCoordinator` + `CopyNotifier`）
1. **单实例保活与单通知槽位**：
   - 抽象统一的传输通知协调器（承载唯一 `dataTransfer` `continuousTaskId` / `continuousNotificationId` 与唯一普通通知 ID `7001`，启动时取消旧 `7002`），`BtDownloadManager` 与 `NetworkCopyManager`/`NetworkCopyQueue` 改为向协调器注册并推送各自状态快照，不再各自 `startBackgroundRunning` 或并发抢刷通知。
   - **保活引用计数**：只要存在任意活跃 BT 任务或复制任务（含队列待执行项），保持同一 `dataTransfer` 长时任务不断开；仅在全部传输清空后才 `stopBackgroundRunning` 并展示 1 条 5 秒自动消失的汇总结果通知，彻底消除队列切换闪烁与互相停保活。
   - **去重与节流**：当 `dataTransfer` 系统实况窗（`systemLiveView`）可用时，仅以 **1000ms** 节流刷新实况窗，不再额外每 500ms 叠加一条普通进度通知；当实况窗不可用时回退单条普通进度通知（1000ms 节流，`isOngoing: true, isAlertOnce: true`）。
2. **统一信息格式（单任务 / 多任务、实况窗与回退通知一致）**：
   - **单任务**：
     - 标题：当前任务名称（文件名或 BT 标题）；
     - 胶囊：BT 为 `下载中`（校验阶段 `校验中`，落盘阶段 `写入中`），复制为 `复制中`；
     - 正文：已知大小时统一 `百分比 · 已传输 / 总大小 [· index/count] [· 速率] [· 剩余时间]`；未知大小时按真实阶段显示 `正在准备…` / `正在校验…` / `正在下载…` / `正在复制…` / `正在写入本地…`（移除硬编码 `'正在复制…'`）。
   - **多任务（运行中 ≥ 2 或存在等待任务）**：
     - 标题：`正在传输 N 项任务`（若有排队项附 `（等待 M 项）`）；
     - 胶囊：`传输中`；
     - 速率计算：各任务独立计速后相加（BT 直接累加 `downloadRate`，复制用自身独立 `RateMeter`），避免任务增减导致全局 `RateMeter` 跳变归零；
     - 正文：`总百分比 · 总已传输 / 总大小 [· 总速率] [· 预计剩余]`（全部未知大小时显示阶段摘要与总速率）。
3. **点击跳转与取消行为**：
   - 实况窗与普通通知统一挂载带 `openSection: 'bt-downloads'` 参数的 `WantAgent`，`EntryAbility` 透传到 `AppStorage`，`HomePage` 监听并直接切入下载管理页；
   - 回退普通通知仅在单一复制任务时提供「取消」动作（多任务点击主体进入下载管理逐项管理，避免误取消全部任务）；同时修正 `NetworkCopyQueue` 收到通知栏触发的 `NETWORK_COPY_CANCELLED` 时按用户取消清理，而非归入 `error`。

### 2.2 BT 下载中边下边播稳定性修复
1. **首尾块窗口与尾探测判定对齐（`torrent_napi.cpp` + `ReadOnlyRangeProxyCore.ts`）**：
   - `VideoHeadTailRanges()` 对 `>= 2 GiB` 文件对齐设计规格：**6 MiB 首 + 2 MiB 尾**（`< 2 GiB` 维持 2 MiB 首 + 1 MiB 尾）；
   - `SetDeadlines()` 与 `ReadBytes()` 的 `isSmallTailProbe` 放宽为 `range.offset > 0 && range.offset >= size - 2 MiB && range.length <= 2 MiB`，与 TS 完全一致；
   - `ReadOnlyRangeProxyCore` 在 `isTailProbe` 命中且长度 `<= 2 MiB` 时单次完整读取（不拆 1 MiB 两块），并对 `BT_RANGE_SUPERSEDED` 将重试次数由 2 提升至 5（带短退避 120ms），同时在 `btStream` 初始未读过第 1 块之后再启动后台 `runPrefetch()`，避免起播首包即与 MPV 尾探测抢占 deadline。
2. **`BtDownloadManager.openStreamPlayback()` 起播预热与续播保护**：
   - 若 `resumePositionMs > 0` 且对应 `resumeOffset` 尚未连续就绪，先执行一次有上限（如 6s）的 `prioritizeRange` + `readFileRange` 预缓冲；若超时未就绪仍允许起播并继续拉高该处优先级（或对明显无节点给出清晰提示），避免 MPV 带 `start` 直撞 502；
   - 启动回环代理前主动调用 `prioritizeAheadAsync(nativeId, target.index, startOffset)` 提前拉高顺读分片优先级；
   - `stopPlayback()` 写入 `BtProgressStore` 时同步保存当前任务 `trackers`。
3. **MPV 参数修复、MIME 提示与诊断细化**：
   - 修复 `MpvPlayerEngine.ets` 的 `stream-lavf-o` 键值语法（对含逗号值按 mpv 规则包裹/规避解析失败，确保 `reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1` 生效；回环 `127.0.0.1` 不向 `stream-lavf-o` 注入 `http_persistent=1,multiple_requests=1`）；
   - `ReadOnlyRangeProxyCore` 支持按文件名后缀推断 `Content-Type`（`.mkv` → `video/x-matroska`，`.mp4`/`.m4v` → `video/mp4`，`.webm` → `video/webm`，`.ts`/`.m2ts` → `video/mp2t`，缺省 `application/octet-stream`）；
   - `LoopbackBtRangeProxy` 细分 `BT_READ_FAILED` / `BT_RANGE_SUPERSEDED` / `BT_NO_PEERS` / `BT_BUFFER_STALLED` 诊断 `reasonCode`（不含路径/隐私）。

### 2.3 「继续播放」全来源数据流与本地电影漏显修复
1. **统一历史变更信号，消除入口漏标 `historyDirty`**：
   - 新增轻量 `AppStorage` 计数器 `playbackHistoryRevision`（工具函数 `notifyPlaybackHistoryChanged()`）：在 `PlayerPage` 任一来源（Local / Network / BT / MediaServer / VOD）写入或更新进度、`PlaybackHistoryStore` / `NetworkProgressStore` / `BtProgressStore` / `VodProgressStore` 变更时递增；
   - `HomePage.onPageShow()` 只要检测到 `this.historyDirty || lastSeenRevision !== currentRevision` 即触发 `loadHistory()`；同时在 `BtBrowseContent` / `AggregateDetailBridge` 补齐 `onPlayBt` 与回调传递，双保险杜绝任何入口漏刷新。
2. **本地历史保存归一化与损坏容错**：
   - `PlayerPage.persistCurrentPlaybackHistory()` 写入前：`durationMs` 仅在 `> 0` 时保留（否则置为 `undefined`）；当 `durationMs > 0` 时将 `positionMs` clamp 到 `[0, durationMs]`；
   - `PlaybackHistoryModel.ts` 反序列化 `records` 时单条非法记录跳过容错，不因 1 条异常数据导致整份历史不可读/不可写。
3. **补齐其他来源同源漏洞**：
   - `UnifiedContinueModel.ts` `mergeContinueWatching` 放行 `'maccms'`；
   - `HomePage.toggleWatched()` 的 `server` 分支补充 `await this.loadHistory()`；
   - `MediaServerBrowser.ts` 缺少 `lastPlayedAtMs` 的条目改用小兜底值 `Math.max(1, list.length - i)`，不再用 `Date.now() - i` 挤占本地与近期播放排序；
   - `SettingsContent.ets`「清除所有播放记录」补清 `VodProgressStore.clear()`。

### 2.4 侧边栏服务器在线连接状态显示（补充需求）
1. **统一轻量 TCP 探测（`ServerStatusModel.ts` + `ServerStatusProbe.ets`）**：
   - 运行时状态枚举：`export type ServerReachability = 'unknown' | 'checking' | 'online' | 'offline'`（不修改 `SavedServer` 持久化结构，不新增权限）。
   - **全协议统一探测**：覆盖 `smb` / `webdav` / `ftp` / `jellyfin` / `emby` 五类服务器，统一使用 `defaultServerPort(server.scheme, getServerProtocol(server))` 与原生 `socket.TCPSocket`（IPv4 直连，域名经 `connection.getAddressesByName` 解析并优先尝试 IPv4，多地址依次回退），单次超时 `2500ms`，建连成功即按安全顺序清理关闭 socket（参考 `SystemFtpSocketTransport.ets`）。
   - **安全与隐私边界**：零认证副作用（不读 `CredentialVault`、不发应用层账号/路径请求）、绝不记录 host/port/url 到日志或诊断。
   - **调度与节流（`ServerStatusMonitor`）**：并发上限 `3`、`onPageShow` 节流 `30s`、`generation` 竞态取消；在应用启动加载偏好后静默探测，增改服务器立即单点探测，删除服务器移除缓存，主页销毁时释放；实际打开服务器成功/网络失败时可同步实时态。
2. **宽窄屏一致的原生视觉呈现（无冗余副文案、无描边）**：
   - `SidebarEntry` 增加可选 `status?: ServerReachability`；`HomeEntries.ts` 的 `serverEntries()` / `SidebarEntriesCache.servers()` 保持 `detail: serverProtocolLabel(s)` 不变并按状态快照版本失效缓存。
   - **宽屏（`FloatingSidebar.ets` + `ListRow.ets`）**：服务器行右侧显示 `7vp` 纯色圆点（在线：绿色 `#16A34A` / 深色适配良好可见度 `#34D399`；离线：红/柔和警示色；检测中：低透明度中性灰；未知不显示），附带 `accessibilityText`（「在线」/「离线」/「检测中」），不增加文字干扰、不加 `.border(`；服务器 `ForEach` key 拼入 `${item.status ?? ''}` 确保状态变化即时重绘。
   - **窄屏（`NarrowHome.ets` + `FolderTile.ets`）**：在卡片副标题（协议名）旁同步渲染同款状态圆点，避开右上角 44vp `cardMenuButton`。
   - **行数约束**：严格遵守 `HomePage.ets < 640` 行契约，状态监控与回调全部收敛在独立模块与 `HomeEntries.ets`。

---

## 3. 涉及文件与验证计划

- **预计改动文件**：
  - 问题 1：`entry/src/main/ets/media/CopyNotifier.ets`（及新增/整合协调器与纯模型）、`entry/src/main/ets/media/NetworkCopyManager.ets`、`entry/src/main/ets/media/NetworkCopyQueue.ets`、`entry/src/main/ets/media/BtDownloadManager.ets`、`entry/src/main/ets/entryability/EntryAbility.ets`、`entry/src/main/ets/pages/HomePage.ets`
  - 问题 2：`entry/src/main/cpp/torrent_napi.cpp`、`entry/src/main/ets/media/ReadOnlyRangeProxyCore.ts`、`entry/src/main/ets/media/LoopbackBtRangeProxy.ets`、`entry/src/main/ets/media/LoopbackWebDavRangeProxy.ets`、`entry/src/main/ets/media/BtDownloadManager.ets`、`entry/src/main/ets/player/MpvPlayerEngine.ets`
  - 问题 3：`entry/src/main/ets/pages/HomePage.ets`、`entry/src/main/ets/pages/PlayerPage.ets`、`entry/src/main/ets/data/PlaybackHistoryModel.ts`、`entry/src/main/ets/data/UnifiedContinueModel.ts`、`entry/src/main/ets/media/MediaServerBrowser.ets`、`entry/src/main/ets/components/bt/BtBrowseContent.ets`、`entry/src/main/ets/components/bt/AggregateDetailBridge.ets`、`entry/src/main/ets/components/settings/SettingsContent.ets`
  - 契约与单测：`scripts/verify-delete-and-copy.mjs`、`scripts/verify-p1-transfer-center.mjs`、`scripts/verify-download-stream-play.mjs`、`scripts/verify-bt-core.mjs`、`scripts/verify-p1-unified-continue.mjs`、`scripts/verify-l1-local-playback.mjs` 及对应新验证用例。
- **验证方式**：
  1. 全量运行 `scripts/verify-*.mjs`（含 `verify-hash-audit.mjs`）；
  2. 使用 DevEco `hvigorw.js` 编译 debug HAP（覆盖 ArkTS 与 C++ `torrent_napi.cpp`）；
  3. 检测 `hdc list targets`，自动 `hdc install -r` 推送至真机供用户复测。
