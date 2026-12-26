# BT 播放期提前缓存优化与在线播放进度条缓存区分设计

日期：2026-12-26  
状态：已批准执行  
适用范围：XPlayer HarmonyOS（平板 + 手机双端）

---

## 1. 背景与目标

当前在线播放存在两点不足：
1. **BT 播放期提前缓存偏保守**：`torrent_napi.cpp:SetDeadlines()` 固定仅向前预读 `24 MiB`，`LoopbackBtRangeProxy` 内存池仅 `12 MiB`（前向预读最多 `4 MiB`），且播放器暂停或 MPV 内存缓存满时不再触发 HTTP Range 请求，导致 libtorrent 不会继续向后推进磁盘预缓存；MPV 缓冲还可能受 WebDAV 低档或 `0` 设置影响。
2. **进度条看不出缓存进度**：`PlayerOverlay.ets` 虽然预留了 `bufferedMs` 轨道，但上游 `PlayerPage.ets` 始终为 `0`，且原缓冲轨颜色（`#66FFFFFF`）与底轨（`#4DFFFFFF`）几乎无法肉眼分辨。

本轮目标（不触碰受 SHA-256 哈希钉扎的 `PlayerController.ets` / `PlayerState.ets` / `PlayerEngine.ets`）：
1. 全面增强 BT 播放期提前缓存能力（C++ 自适应 32–96 MiB 预读窗口 + 暂停/满缓主动推进 + 代理 24 MiB 内存池 + MPV 回环流最小 32 MiB/45s 缓冲）。
2. 为全部在线播放源（BT、WebDAV、FTP、SMB、Jellyfin、Emby）实时计算并展示清晰的缓存进度轨，BT 同时融合播放器解封装缓存与磁盘连续已下分片范围。

---

## 2. 技术设计

### 2.1 BT 播放期提前缓存与连续缓存查询（Batch 1）
- **`entry/src/main/cpp/torrent_napi.cpp` & `entry/src/main/cpp/types/libxplayer_torrent/index.d.ts`**：
  - `SetDeadlines()`：将固定 `24 MiB` 升级为自适应 `std::clamp<int64_t>(size / 10, 32 * 1024 * 1024, 96 * 1024 * 1024)`；当前需求分片 `[first, last]` 保持 `top_priority` + `deadline = 0`，紧邻 8 片保持 `25 * delta` ms，远端预读分片使用平缓递增 `250 + 60 * (delta - 8)` ms（上限 `10000ms`），充分利用节点带宽同时不抢占紧迫读块。
  - 新增 `getContiguousEndOffset(taskId: string, fileIndex: number, fromOffset: number): number`：纯内存顺序扫描 `have_piece(p)`，返回从 `fromOffset` 起在 `fileIndex` 内连续已缓存到磁盘的末尾字节偏移（`[fromOffset, fileSize]`），零磁盘 I/O。
  - 新增 `prioritizeAhead(taskId: string, fileIndex: number, fromOffset: number): void`：找到 `fromOffset` 后首个缺失分片 `missingPiece`，在不清除现有 deadline、不改写 `lastFile`/`lastFirstPiece`/`lastTop*` 的前提下，为 `[missingPiece, min(fileLastPiece, missingPiece + adaptiveAhead)]` 内的缺失分片设置平缓递进 deadline（`300 + 60 * delta` ms，上限 `10000ms`），确保暂停缓冲或 MPV 内存已满时后台仍持续提前缓存。
- **`ReadOnlyRangeProxyCore.ts` & `LoopbackBtRangeProxy.ets`**：
  - `LoopbackBtRangeProxy` 内存缓冲由 `12 MiB` 提升至 `24 MiB`，并透传 `getLastReadOffset(): number`。
  - `ReadOnlyRangeProxyCore` 将 `aheadLimit()` 上限由 `4` 块提升至 `8` 块（`Math.min(Math.max(1, this.maxChunks - 4), 8)`），在非尾块需求读中记录 `lastDemandOffset` 并暴露 `getLastReadOffset(): number`。
- **`BtStreamSession.ets`**：
  - 导出统一接口：
    ```ts
    export interface BtBufferProgressSnapshot {
      readonly bufferedMs: number;
      readonly contiguousAheadBytes: number;
      readonly downloadRate: number;
      readonly numPeers: number;
    }
    ```
  - 记录当前播放的 `activeFileIndex` 与 `activeFileSize`；新增 `static activeBufferProgress(positionMs: number, durationMs: number): BtBufferProgressSnapshot | undefined`：以 `proxy.getLastReadOffset()`（为 0 时按 `positionMs / durationMs * fileSize` 估算）为起点调用 `getContiguousEndOffset`，换算 `bufferedMs = positionMs + Math.round((aheadBytes / fileSize) * durationMs)`（满文件直达 `durationMs`）；若未缓至文件末尾且提前量低于自适应窗口，同步触发 `torrentNapi.prioritizeAhead(...)` 持续推动后台预读。

### 2.2 全在线源缓冲进度采集与进度条区分（Batch 2）
- **`MpvPlayerEngine.ets`**：
  - 打开回环 BT 地址（`/^http:\/\/127\.0\.0\.1:/i.test(uri)`）时，确保解封装缓冲下限 `demuxer-max-bytes >= 32MiB`、`demuxer-max-back-bytes >= 8MiB`、`demuxer-readahead-secs >= 45`、`cache-secs = 45`（不破坏用户更高档位设置）。
  - 导出 `readActiveMpvBufferedMs(positionMs: number, durationMs: number): number`：读取当前活跃未释放 MPV 实例的 `demuxer-cache-time`（秒→毫秒；回退 `positionMs + demuxer-cache-duration * 1000`），夹紧于 `[0, durationMs]`。
- **`AvPlayerEngine.ets`**：
  - 注册 `bufferingUpdate` 监听，当 `infoType === media.BufferingInfoType.CACHED_DURATION` 时记录 `cachedDurationMs`（`reset`/`open`/`release` 时归零）。
  - 导出 `readActiveAvBufferedMs(positionMs: number, durationMs: number): number`（返回 `Math.min(durationMs, positionMs + cachedDurationMs)`）。
- **`PlayerPage.ets`**：
  - 将原仅在 `btStream && phase === 'buffering'` 运行的轮询升级为统一的 `syncOnlineBufferPolling()`：对任意在线播放（`this.isNetworkMedia()`，含 BT、WebDAV、FTP、SMB、Jellyfin、Emby）在活跃播放/暂停/缓冲期每 `1s` 采样一次，计算 `bufferedMs = Math.max(engineBufferedMs, btBufferedMs)` 写入 `@State private bufferedMs`（变化 `>= 400ms` 或 Seek 回退时更新）；BT 处于 `buffering` 时继续更新 `bufferSpeedText`；本地源或退页/销毁时清空归零。
- **`PlayerOverlay.ets`**：
  - 增强在线进度条三层轨道视觉区分：
    - 未缓存底轨：`#33FFFFFF`（低对比背景底轨）
    - **已缓存进度轨**：`#85D4E6FF`（冰白蓝半透高亮，清晰区别于底轨与已播实心蓝轨）
    - 已播放进度轨：`Tokens.accentOnDark`（`#92BDFF`）

---

## 3. 实施与验收
- **Batch 1 & Batch 2（并发，文件零重叠）** → **Batch 3（补充校验断言 + 全量 113 项 `verify-*.mjs` + `verify-hash-audit.mjs` + API 26 Debug HAP 构建含 C++ NDK 编译 + `hdc` 自动安装）**。
