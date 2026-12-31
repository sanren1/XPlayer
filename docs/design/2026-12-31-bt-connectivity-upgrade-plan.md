# BT 连接与节点发现能力全面增强实施计划

日期：2026-12-31  
关联设计：[2026-12-31-bt-connectivity-upgrade-design.md](./2026-12-31-bt-connectivity-upgrade-design.md)

---

## 阶段一：C++ 原生层与 N-API 类型（`torrent_napi.cpp`、`index.d.ts`）

1. **会话基础参数与加密/标识（项 3、5、7）**
   - `OpenSession(int port, bool isolated)`：
     - `prefer_rc4 = true`；
     - `user_agent = "XPlayer/1.3.0"`、`peer_fingerprint = lt::generate_fingerprint("XP", 1, 3, 0, 0)`；
     - `max_failcount = 10`、`half_open_limit = 64`（保留 `peer_turnover_interval = 15`、`peer_turnover_cutoff = 75`）；
     - 动态 `unchoke_slots_limit`（独立函数 `UnchokeSlotsForUpload(int uploadBytes)`：`0` 或 `>= 2*1024*1024` 返回 `16`，`>= 1024*1024` 返回 `10`，否则 `8`），并在 `UpdateUploadBudget()` 同步下发；
     - 显式设置 `lt::dht::dht_settings`（`search_branching = 8`、`max_peers_reply = 100`、`max_dht_items = 700`、`aggressive_lookups = true`）；
     - `LoadDhtState(params)` 同时用于 `isolated = true` 的只读冷启动加速（仅加载，不回写）。
2. **监听端口热更新与入站状态透传（项 4）**
   - `Engine` 新增 `std::atomic<int> listenPort_{51413}`；`Start()` 记录端口；`UpdateSettings()` 支持可选 `listenPort`（`>= 0 && <= 65535`），若变更则热更新主 session 的 `listen_interfaces` 并触发重通告；
   - `StatusSnapshot` 读取并透传 `listenPort`（`session->listen_port()`）与 `hasIncoming`（`status.has_incoming`）到 JS 对象。
3. **`.fastresume` 持久化（项 1）**
   - 严格使用文件名 `task.fastresume`（禁止 `.resume.bin`），路径为 `task->directory + "/task.fastresume"`；
   - `Engine::Add()` 在 `saveDir` 已存在 `task.fastresume`（`<= 2 MB`）时读取并调用 `lt::read_resume_data`，校验 `info_hashes` 一致后合并 `peers` / `banned_peers` / 分片完成状态与保存路径；损坏或不匹配则 `unlink` 并回退正常校验；
   - `OpenSession` 的 `alert_mask` 增加 `lt::alert_category::storage` 以接收 `lt::save_resume_data_alert` / `lt::save_resume_data_failed_alert`；
   - `alerts_` 线程：
     - 处理 `save_resume_data_alert`：将 `lt::write_resume_data_buf(alert->params)` 原子写入 `task.fastresume.tmp` 后 `rename` 到 `task.fastresume`；
     - 周期（60s）为非隔离下载中任务调用 `save_resume_data(lt::torrent_handle::save_info_dict)`；
     - 周期（300s）检查并异步保存 `bt-dht-state.bin`；
   - `PauseTask`、`FinishRemove(deleteFiles=false)`、`Shutdown` 前对非隔离下载任务触发 `save_resume_data`（`FinishRemove(deleteFiles=false)` 和 `Shutdown` 短暂等待完成写盘或同步落盘）。
4. **网络切换监听与唤醒主动重连（项 2）**
   - 查询 HarmonyOS NDK `network/netmanager/net_connection.h` 签名，接入 `OH_NetConn_RegisterNetConnCallback`（监听默认网络可用/属性变化/丢失后恢复，并在 `Shutdown` 时 `OH_NetConn_UnregisterNetConnCallback`）；
   - 新增 `Engine::RefreshNetwork()` 与 N-API 导出 `refreshNetwork(): void`：带 1.5s 防抖，使 `DirectNetwork()` 缓存立即失效、对主 session 与隔离 session 调用 `reopen_network_sockets()` 与 `RefreshRoute()`，并对所有活跃任务执行 `force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval)` 与 `force_dht_announce()`；
   - `UpdateRoute()` 同样补齐对活跃任务的 `force_dht_announce()`。
5. **WebSeeds、私有种子保护与 Tracker 内存健康度排序（项 6）**
   - `AddSource` / `AddSourceAsync` 中：解析 `.torrent` 后检查 `params.ti && params.ti->priv()`；私有种子不设置 `override_trackers`，不调用 `ApplyTrackers` 注入公共 Tracker；
   - 移除 `Engine::Add` 无条件的 `override_web_seeds`；改为保留仅以 `https://` 开头的 `url_seeds` / `http_seeds`，过滤掉明文 `http://` 与其他非 HTTPS scheme；
   - `Engine` 在内存维护 `trackerHealth_`（仅存内存，不落盘不打日志），由 `StatusSnapshot::Read(..., includeTrackers=true)` 或 `alerts_` 更新 tracker 成功/失败计数，`ApplyTrackers` 截取 150 条时优先：原始种子 Tracker → 会话内已验证健康的 Tracker → 兜底双栈 Tracker → 其余外部 Tracker。
6. **类型声明更新**
   - 更新 `entry/src/main/cpp/types/libxplayer_torrent/index.d.ts`：`TorrentStatus` 增加 `listenPort?: number`、`hasIncoming?: boolean`；`TorrentSessionSettings` 增加 `listenPort?: number`；导出 `refreshNetwork(): void`。

---

## 阶段二：ArkTS 偏好、设置页、管理器联动与契约验证

1. **偏好模型与默认值**（`entry/src/main/ets/data/PreferencesModel.ts`）
   - 新增 `DEFAULT_BT_LISTEN_PORT = 51413` 与 `btListenPort: number`（允许 `0` 或 `1024..65535`，非法值归一化回 `51413`）；
   - `withPreferences`、`decodePreferences`、`encodePreferences` 完整支持。
2. **BT 设置页「监听端口」设置项**（`entry/src/main/ets/components/settings/pages/BtSettingsPage.ets`）
   - 在「下载与网络」分组增加「监听端口」项，显示当前端口（`0` 显示为「随机」）；
   - 点击弹出基于 `SheetDialog` 的端口编辑对话框，支持输入 `1024–65535` 或 `0`，带即时范围校验与「恢复默认 (51413)」「随机端口」快捷操作。
3. **设置同步与启动/前台联动**
   - `BtStreamSession.ets`：`applyBtNetworkPreferences()` 监听 `btListenPort` 并将 `listenPort` 传入 `updateSettings()` 与 `initSession(cacheDir, listenPort)`；
   - `BtDownloadManager.ets`：`initSession` 传入当前 `btListenPort`；`waitForFiles()` 在 `FILE_IDLE_TIMEOUT_MS`（60s）过半（30s）且 `numPeers === 0` 时调用一次 `torrentNapi.refreshPeers(job.nativeId)`；`detail()` 透传 `listenPort` 与 `hasIncoming`；
   - `BtTaskDetailDialog.ets`：在详情信息行中展示监听端口与入站连接状态（有值时展示，未知时显示未知/省略）；
   - `EntryAbility.ets`：`onForeground()` 安全调用 `torrentNapi.refreshNetwork()`；
   - `TrackerListModel.ts`：`FALLBACK_TRACKERS` 补充稳定 IPv4+IPv6 双栈公共 UDP/HTTPS Tracker 并按规范化 URL 去重；
   - `BtDownloadContent.ets`：顺手润色顶部批量清理已完成弹窗文案（当 `totalFiles > 0` 时改为「将清除全部已完成下载记录。」避免与勾选复选框后下方的删除警告矛盾）。
4. **契约验证脚本更新与补充**
   - 更新 `scripts/verify-prefs-v2.mjs`（加入 `btListenPort` 全字段测试与合法/非法值边界验证）；
   - 新增/补充 `scripts/verify-bt-connectivity-upgrade.mjs` 校验全部 7 项核心契约与安全红线；
   - 确保全部既有 `scripts/verify-*.mjs` 与 `scripts/verify-hash-audit.mjs` 全绿。

---

## 阶段三：构建、真机安装与审查交付

1. 执行全量 `scripts/verify-*.mjs` 与 `node scripts/verify-hash-audit.mjs`。
2. 执行完整原生 C++ + ArkTS debug HAP 构建（确保 `libxplayer_torrent.so` 重新编译打包）。
3. 检测 `hdc list targets` 并推送安装到真机，主会话审查完整 diff 与构建日志后汇报。
