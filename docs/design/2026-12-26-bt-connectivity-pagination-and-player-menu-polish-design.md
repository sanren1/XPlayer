# BT 全链路连接与续播修复、TMDB 榜单分页及播放页菜单体验优化设计

- 日期：2026-12-26
- 状态：已批准，实施中

## 1. 目标范围

1. **修复「继续播放」进入 BT 资源后在播放页加载失败**，并降低弹窗结束进入播放页后的二次加载等待。
2. **全链路优化 BT 节点获取与连接能力**（DHT 路由表持久化、libtorrent 流式抗卡死参数、主动重连/重宣告、Tracker 列表与续播原 Tracker 保留）。
3. **优化 BT 缓存速度显示位置、字体与配色**（底部进度条右上方轻胶囊 + 等宽数字 `tnum`）。
4. **TMDB「本周热门 / 热播 / 近期更新 / 近期新片」支持分页加载更多**。
5. **优化播放页菜单过渡动效与宽屏二级菜单弹出位置**（双槽位定宽消除一级卡跳动、画质增强并入 `PlayerMoreMenu` 消除重建闪烁、二级卡按触发行垂直就近对齐、统一 `bindPopup` 轻盈动效）。

## 2. 分批设计要点

### Batch 1：BT 续播修复与全链路节点/起播优化
- **DHT 状态持久化（`torrent_napi.cpp`）**：
  - `OpenSession` 读取 `${cacheDir}/bt-dht-state.bin`（若存在且 < 512 KiB）通过 `lt::read_session_params` 恢复 DHT 节点；`Remove`（最后任务结束或间隔 >= 60s）与 `Shutdown` 通过 `lt::write_session_params_buf(session_->session_state(lt::session::save_dht_state))` 原子写入 `.part` 后改名落盘。
  - 若 `BtProgressStore.loadAll()` 返回非空记录，在首页冷启阶段静默调用 `torrentNapi.initSession(cacheDir)` 预热 DHT（不增加 `HomePage.ets` 行数）。
- **libtorrent 节点连接与抗卡死调优（`torrent_napi.cpp`）**：
  - `active_downloads=16`、`active_seeds=8`、`active_limit=32`、`unchoke_slots_limit=16`、`dht_upload_rate_limit=32000`、`prefer_rc4=false`（保持 `pe_enabled + pe_both`）；
  - 缩短慢节点卡顿与淘汰周期：`piece_timeout=8`、`request_timeout=8`、`peer_connect_timeout=6`、`handshake_timeout=8`、`inactivity_timeout=30`、`peer_turnover_interval=60`、`whole_pieces_threshold=10`；
  - `GetMetadata` 与 `ReadBytes` 等待期间，若 `num_peers == 0` 超过 8 秒（后每 15 秒一次）主动触发 `force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval)` 与 `force_dht_announce()`；`Add` 成功后如开启 DHT 立即 `force_dht_announce()`；
  - 保留现有 `dht_bootstrap_nodes` 字符串满足契约，额外节点在 `SetDiscovery` 中通过 `add_dht_node` 补充。
- **Tracker 强化与续播原 Tracker 保留**：
  - `BtProgressEntry` 新增可选 `readonly trackers?: ReadonlyArray<string>`（最多保留 20 条原磁链/种子 Tracker），向下兼容旧记录；`BtContinueDialogHost` 续播时拼回磁链并传入 `BtStreamSession.prepare`。
  - 扩充 `TrackerListModel.ts` 内置 `FALLBACK_TRACKERS` 高可用列表，`TrackerListService.ets` 优化镜像降级速度。
- **修复续播秒关弹窗、Seek 竞态与错误误判**：
  - `BtStreamSession.start(fileIndex, remember, prebufferMb, resumeHint?)`：读取 `BtProgressStore` 完整记录（含 `durationMs`）或使用传入 `resumeHint`；对 `> 2 GiB` 文件首段下限抬至 `6 MiB`、尾段增至 `2 MiB`；当存在有效恢复进度（`positionMs > 5000 && durationMs > 0`）时，在弹窗阶段同步按比例预取恢复点附近 `min(4 MiB, file.size - resumeOffset)` 分片；代理启动前调用 `torrentNapi.prioritizeAhead` 预先排期后续 32–96 MiB。
  - `ReadOnlyRangeProxyCore.ts`：大跨度跳转（`|chunkIndex - prefetchAnchor| > aheadLimit`）时递增 `prefetchEpoch` 并清理窗口外缓存，杜绝旧位置预取调用 `SetDeadlines` 清空新 seek 优先级。
  - `LoopbackBtRangeProxy.ets`：`BT_RANGE_TIMEOUT_MS` 由 `35_000` 提至 `60_000`。
  - `PlayerPage.ets`：保留 `this.historyOpenPending = route.historyEntry || this.routeHasResume;` 契约，并在下一行对 BT/网络租约流置 `false`，防止续播加载失败误弹本地文件失权卡片。
  - `MpvPlayerEngine.ets`：`applyLoopbackBuffer` 增加 `cache-pause-initial=no`、`cache-pause-wait=1`。

### Batch 2：TMDB 榜单分页、BT 速度样式与播放页菜单动效/弹出位置
- **TMDB 榜单分页**：
  - `TmdbModel.ts`：`discoveryTrendingUrl`、`discoveryOnTheAirUrl`、`discoveryNowPlayingUrl` 新增可选 `page: number = 1`（`page === 1` 不附加 `&page=` 保持兼容，`page > 1` 附加 `&page=${page}`）。
  - `TmdbClient.ets`：`trending`、`onTheAir`、`nowPlaying` 新增 `page: number = 1`（第 1 页走 6 小时缓存，第 2 页起实时拉取）。
  - `BtBrowseContent.ets`：允许全部 TMDB 榜单（`all`、`trending`、`on_the_air`、`now_playing`）分页加载更多并去重追加。
- **BT 缓存速度胶囊（`PlayerOverlay.ets`）**：
  - 从顶部第二行移至底部进度条正上方靠右对齐，采用轻量深半透明胶囊（`#5C0D121A`、`11sp` Medium、等宽数字 `tnum`、左侧 `arrow_down_circle_fill` / `checkmark_circle_fill` 图标），缓存中速度亮白 `#F2FFFFFF` + 节点 `#99FFFFFF`，满缓存图标 `#86EFAC`。
- **播放页菜单动效与宽屏二级菜单位置（`PlayerAnchorMenus.ets` / `PlayerOverlay.ets`）**：
  - 宽屏 `PlayerSubtitleMenu` 与 `PlayerMoreMenu` 采用固定双槽位宽度透明 `Row`（右侧固定一级卡，左侧透明空槽点击即关闭，一级卡全程零跳动）；
  - 将「画质增强」合并进 `PlayerMoreMenu` 内部二级槽位（通过 props/回调直接渲染，不再在 `morePopupBuilder` 切换销毁重建整个 `PlayerMoreMenu`）；
  - 记录各一级入口行相对一级卡顶部的垂直偏移，二级卡通过受限 `margin({ top })`（钳制在 `[0, max(0, rootHeight - subHeight)]` 且带弹簧平滑过渡）就近对齐到触发行；点击已高亮一级行可收起二级卡；
  - 为 `PlayerOverlay.ets` 中全部 `bindPopup` 统一配置 `transition`（轻缩放 + 6vp 位移 + 淡入淡出，`Motion.springQuick`）；宽屏二级卡去除重复内层 transition，改用单一弹簧展开 + 子页切换轻柔淡入。

### Batch 3：测试、全量校验、NDK + Debug HAP 编译与真机安装
- 补齐/更新 `verify-bt-core.mjs`、`verify-aggregate-matching.mjs`、`verify-player-ui.mjs`；
- 全量运行 `scripts/verify-*.mjs`（含 `verify-hash-audit.mjs`）0 失败；
- 执行 Debug HAP 编译（含 `libxplayer_torrent.so` NDK 重编）并自动 `hdc -t 59LYD26109200438 install -r`。
