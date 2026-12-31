# BT 连接与节点发现能力全面增强设计（含监听端口设置）

日期：2026-12-31  
状态：已批准（2026-12-31）  
范围：BT 能力提升 1–7 项全量实现 + BT 设置页「监听端口」配置项 + 默认开启 `prefer_rc4 = true`

---

## 1. 背景与目标

当前 XPlayer 已内置 `libtorrent-rasterbar 2.0.11`（含 `ut_pex` / `ut_metadata` / `smart_ban`、DHT、LSD、UPnP/NAT-PMP、IPv4/IPv6 双栈监听与 150 条合并 Tracker 列表），但在真实网络环境下仍存在冷启动寻节点慢、切网/唤醒后恢复慢、默认随机端口不利于入站连入、未持久化 `resume_data`、运营商明文特征易限速、以及清空 WebSeeds 等短板。

本次升级的目标是在严格遵守既有安全边界与 `scripts/verify-*.mjs` 契约的前提下，完整落地 7 项能力提升，并为用户提供「监听端口」设置项。

---

## 2. 详细设计

### 2.1 `.fastresume` 持久化（快速恢复 + 历史优质 Peer 复用）
- **文件命名与位置**：存放在每个下载任务的私有缓存目录 `cacheRoot/task.fastresume`（**禁止使用 `.resume.bin`**，遵守 `verify-bt-core.mjs` 契约）。
  - 随现有 `cleanBtDownloadCache()` 与任务取消/完成时的 `FinishRemove(deleteFiles=true)` 自动清理，不引入新的顶层目录或持久化泄露面。
- **保存时机**（Native `torrent_napi.cpp`）：
  - 在 `pauseTask`、`removeTask(deleteFiles=false)`、`shutdownSession` 时触发 `handle.save_resume_data(lt::torrent_handle::save_info_dict)`；
  - 运行中的非隔离下载任务每 60s（通过 `alerts_` 线程周期检查，使用单调时钟，**不使用 `lastActivity` 标识符**）触发一次增量保存；
  - 收到 `lt::save_resume_data_alert` 时写入 `task.fastresume.tmp` 后原子 `rename` 为 `task.fastresume`；保存内容包含 `peers`（历史活跃节点）与分片完成位图。
- **加载时机**：
  - `Engine::Add` 收到 `saveDir` 时，若 `saveDir/task.fastresume` 存在且大小合理（≤ 2 MB），调用 `lt::read_resume_data` 并校验 `info_hash` 匹配当前种子；
  - 匹配则复用其中的分片位图与历史 `peers` 列表，跳过全量 `checking_files` 并立即直连历史节点；
  - 若文件损坏、解析异常或 `info_hash` 不匹配，删除该文件并回退到正常校验流程，不阻断下载。

### 2.2 网络切换与前后台唤醒主动重连
- **Native 网络事件监听**：
  - 利用已链接的 `libnet_connection.so`，在 `Engine` 初始化时注册 `OH_NetConn_RegisterNetConnCallback`（监听默认网络可用/属性变更/切换事件），销毁时注销；
  - 回调内部带 1.5s 防抖（避免切网抖动风暴），触发轻量路由与连接刷新：重新评估 `DirectNetwork()`、调用 `session->reopen_network_sockets()`、刷新代理/路由、对所有活跃任务执行 `force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval)` 与 `force_dht_announce()`。
- **前后台切换联动**：
  - `torrent_napi.cpp` / `index.d.ts` 新增 `refreshNetwork(): void` 导出；
  - `EntryAbility.onForeground()` 调用 `torrentNapi.refreshNetwork()`（仅在主 session 已初始化且存在活跃任务时生效，内部与网络回调共享 1.5s 防抖）。
- **现有路由刷新补齐**：
  - `UpdateRoute` 在调用 `force_reannounce()` 的同时补齐 `force_dht_announce()`。
- **零节点超时前主动续命**：
  - `BtDownloadManager.waitForFiles()` 在 `FILE_IDLE_TIMEOUT_MS`（60s）过半（30s）且 `numPeers === 0` 时，先调用一次 `torrentNapi.refreshPeers(job.nativeId)`（原生侧同时执行 `force_reannounce` 与 `force_dht_announce`），再继续等待至 60s 才判 `BT_NO_PEERS`。

### 2.3 协议加密与规范客户端标识
- **默认开启 `prefer_rc4 = true`**：
  - `OpenSession` 中设置 `prefer_rc4 = true`，继续保持 `out_enc_policy = pe_enabled`、`in_enc_policy = pe_enabled`、`allowed_enc_level = pe_both`（优先加密握手以对抗 ISP 特征限速，同时兼容不支持加密的老节点）。
- **规范化客户端标识（BEP 20）**：
  - 设置 `user_agent = "XPlayer/1.3.0"`（与版本同步）及标准 Azureus 风格 `peer_fingerprint = lt::generate_fingerprint("XP", 1, 3, 0, 0)`（即 `-XP1300-`），避免默认 libtorrent 指纹被公共 Tracker 降权。

### 2.4 固定监听端口设置项与入站连通状态
- **默认端口选择**：**`51413`**（业界通用高位非限速端口，避开 6881–6889 传统 ISP 重点限速段与系统保留端口）。
- **偏好持久化**（`PreferencesModel.ts`）：
  - 新增 `btListenPort: number`（默认值 `DEFAULT_BT_LISTEN_PORT = 51413`）；
  - 允许值：`0`（自动随机端口）或 `1024..65535`（手动指定固定端口）；非法值回退默认值 `51413`；
  - 同步更新 `scripts/verify-prefs-v2.mjs` 中的完整字段集合。
- **设置页 UI**（`BtSettingsPage.ets` →「下载与网络」分组）：
  - 新增「监听端口」行，右侧显示当前值（如 `51413` 或 `随机`）；
  - 点击弹出简洁输入对话框（`SheetDialog`）：数字输入框（占位 `1024–65535，0 为随机`）+ 校验提示 + 快捷按钮「默认 51413」「随机端口」；
  - 保存后通过 `onPatch({ btListenPort })` 持久化并实时生效。
- **Native 热更新与状态反馈**：
  - `TorrentSessionSettings` 新增可选字段 `listenPort?: number`；
  - `BtStreamSession.ets`（`applyBtNetworkPreferences`、`initSession`）与 `BtDownloadManager.ets`（`initSession`）均传递 `btListenPort`；
  - `Engine::UpdateSettings` 检测到 `listenPort` 变化时，更新 `listenPort_` 并对主 session 应用新的 `listen_interfaces`（`"0.0.0.0:<port>,[::]:<port>"`，配合 `listen_system_port_fallback = true` 防止端口被占用导致监听失败），随后触发重通告；
  - `TorrentStatus` 新增可选字段 `listenPort?: number`（当前实际监听端口）与 `hasIncoming?: boolean`（是否已收到入站连接），在 `BtTaskDetailDialog` 详情页展示（如「端口 51413 · 已接收连入」或「端口 51413」）。

### 2.5 双栈 DHT 与 IPv6 深化
- **DHT 状态定时持久化**：
  - 保留既有 `FinishRemove` / `Shutdown` 保存逻辑，在 `alerts_` 线程增加运行中每 5 分钟检查保存 `bt-dht-state.bin`（复用现有 `dhtSaveThread_` 与 `nodes >= 16 || nodes6 >= 8` 门槛），防止应用被系统强杀后丢失 IPv4/IPv6 路由表。
- **隔离会话复用 DHT 缓存**：
  - `OpenSession(isolated = true)` 同样只读加载 `bt-dht-state.bin`（不反向写回，避免多会话并发写冲突），消除重复种子隔离会话的 DHT 冷启动延迟。
- **显式调优 `lt::dht::dht_settings`**：
  - `search_branching = 8`、`max_peers_reply = 100`、`max_dht_items = 700`、`aggressive_lookups = true`，提升冷门种与 IPv6 双栈查找命中率。
- **双栈 Tracker 兜底优化**：
  - 在 `TrackerListModel.ts` 的 `FALLBACK_TRACKERS` 与 `mergeTrackerLists` 中保留稳定支持 IPv4+IPv6 双栈的公共 UDP/HTTPS Tracker，并按规范化 URL 去重，避免 150 条上限截断优质双栈 Tracker。

### 2.6 WebSeeds 保留与私有种子保护
- **WebSeeds 安全策略**：
  - 移除 `Engine::Add` 中无条件的 `override_web_seeds`，改为检查解析后的 `url_seeds` / `http_seeds`：**仅保留 `https://` 开头的 WebSeed**，过滤掉未确认的明文 `http://` WebSeed，既利用开源/动漫种子的高速 HTTPS 直连源，又严格遵守“不静默发起未确认 HTTP 明文连接”的安全边界。
- **私有种子保护（BEP 27）**：
  - 当 `.torrent` 解析结果满足 `ti->priv() == true` 时，**跳过 `ApplyTrackers` 公共 Tracker 注入**且不设置 `override_trackers`，完整保留私有种子原始 Tracker 与私密属性，避免 PT 站违规。
- **会话内 Tracker 健康度优先排序**：
  - `Engine` 在内存中按归一化 Tracker URL 记录会话期内的 `working` / `failed` 计数（仅存内存，不落盘、不打日志），在 `ApplyTrackers` 截取前 150 条时优先保留原始种子 Tracker + 本次会话已知健康 Tracker + 内置兜底。

### 2.7 上传激励（Tit-for-Tat）与冷门种重连优化
- **动态 `unchoke_slots_limit`**：
  - 根据有效 `uploadLimitBytes_` 动态匹配上传槽位（在 `UpdateUploadBudget` 同步更新）：
    - 不限速（`0`）或 `≥ 2 MB/s`：`16` 槽
    - `1 MB/s` 档位：`10` 槽
    - `512 KB/s` 档位：`8` 槽（单槽可用带宽翻倍至 ~64 KB/s，更易赢得做种方乐观解锁）
- **冷门种重连容忍度**：
  - `max_failcount` 从 `5` 放宽至 `10`（保持 `min_reconnect_time = 3`、`peer_turnover_interval = 15`、`peer_turnover_cutoff = 75` 以满足既有契约）；
  - 显式设置 `half_open_limit = 64` 避免系统默认过紧限制并发握手。

---

## 3. 安全、隐私与现有契约兼容

- **不新增系统权限**：继续仅使用现有 `ohos.permission.INTERNET`、`ohos.permission.FILE_ACCESS_PERSIST`、`ohos.permission.KEEP_BACKGROUND_RUNNING`。
- **不引入隐私泄露**：`.fastresume`、Tracker 内存统计、监听端口均不输出 Peer IP、路径、主机或敏感 URL 到日志。
- **不触发未确认 HTTP 明文**：WebSeeds 严格仅保留 `https://`。
- **既有契约全量兼容**：
  - 保留 `torrent_napi.cpp` 中全部 `verify-bt-core.mjs`、`verify-discovery-watchlist-filters.mjs`、`verify-download-stream-play.mjs`、`verify-resumable-network-copy.mjs` 要求的符号与不变量；
  - 不出现禁止字面量 `.resume.bin`、`have_piece(`、`lastActivity`。

---

## 4. 验收计划

1. 补充/更新 `scripts/verify-prefs-v2.mjs` 与 BT 契约验证脚本（覆盖 `btListenPort` 编解码、默认值 `51413`、边界校验、`prefer_rc4 = true`、`.fastresume`、私有种子保护、HTTPS WebSeed 过滤、网络刷新接口与动态 unchoke 槽位）。
2. 运行全量 `scripts/verify-*.mjs` 与 `node scripts/verify-hash-audit.mjs`。
3. 运行完整 C++（`libxplayer_torrent.so`）+ ArkTS debug HAP 构建并自动安装到真机，由用户在真机实测端口设置、重连速度与校验跳过效果。
