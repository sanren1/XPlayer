# 下载管理操作按钮统一与进行中任务边下边播设计

日期：2026-12-27

## 1. 目标与背景

1. **操作按钮视觉统一**：当前 [BtDownloadContent.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/components/bt/BtDownloadContent.ets#L719-L735) 中，任务卡片的重试（`arrow_clockwise_circle_fill`）与取消/移除（`xmark_circle_fill`）是裸挂在透明 `SymbolButton` 上的重实心圆圈图标，与主界面柔和底色圆角/胶囊操作按钮风格不一致，也缺乏与新增「播放」按钮的清晰区分。
2. **进行中任务边下边播**：当前下载任务（[BtDownloadManager.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/media/BtDownloadManager.ets#L1164-L1180)）未开启顺序下载也未优先下载首尾块，且任务进行中无播放入口，必须等 100% 复制到本地后才能播放。
3. **完整播放页能力复用**：从下载管理页进入边下边播时，播放页需与在线 BT 播放保持一致的缓冲进度条、实时速度与节点数显示、跳转加载反馈、节点刷新及进度记忆，且退出播放不得中断或删除后台下载任务。

---

## 2. 设计方案

### 2.1 下载管理任务操作按钮样式统一（`BtDownloadContent.ets`）

任务行右侧操作区统一采用 **`36vp` 高度的柔和底色 `ImmersivePressSurface` 按钮**（无描边、自带 `TouchFeedback`，不改变页面 `TouchLightButton` 总数 4 个，完整兼容 `verify-p1-transfer-center.mjs` 契约；所有图标均为 `*_fill` 变体）：

| 操作 | 显示时机 | 视觉样式 | 图标与文案 |
|---|---|---|---|
| **边下边播** | 含视频文件的 `downloading` / `copying` / `queued` / `paused` 任务 | **可播态**：`Tokens.accentFill` 主色胶囊 + 白色图标/短字（窄屏紧凑胶囊或 `36×36` 圆形）<br>**不可播态**：`#14808080` + `Tokens.textSecondary` + `opacity(0.42)` + **`isEnabled: false`** | `play_fill`（+ `播放`） |
| **暂停下载** | `downloading` / `queued` | `36×36` 柔和中性圆按钮（`#14808080` + `Tokens.text`） | `pause_fill`（`a11yLabel: '暂停下载'`） |
| **继续下载** | `paused` | `36×36` 柔和主色圆按钮（`Tokens.accentSoft` + `Tokens.accent`） | `arrow_down_to_line_circle_fill`（与播放按钮明确区分，`a11yLabel: '继续下载'`） |
| **重试下载** | `error` | `36vp` 柔和主色胶囊（`Tokens.accentSoft` + `Tokens.accent`） | `arrow_clockwise_circle_fill` + `重试`（`a11yLabel: '重试下载'`） |
| **取消 / 删除** | 全部活跃/等待/异常任务 | `36×36` 柔和危险红底圆按钮（`#18BE283F` + `Tokens.danger`） | `trash_fill`（`a11yLabel: '移除任务' / '取消下载'`） |

### 2.2 所有下载任务优先下载首尾文件块 + 真实位图可播放判定

1. **C++ 首尾块优先调度（`entry/src/main/cpp/torrent_napi.cpp` + `index.d.ts`）**：
   - 扩展 `selectFiles(taskId, fileIndices, sequential, prioritizeHeadTail?)`：
     - `BtDownloadManager` 启动下载时将 `sequential` 设为 `true`、`prioritizeHeadTail` 设为 `true`。
     - 对所有选中的**视频文件**，将开头 `headBytes`（文件 ≥ 2GB 取 `6MB`，否则 `2MB`，小文件取全长）和末尾 `tailBytes`（文件 ≥ 2GB 取 `2MB`，否则 `1MB`）映射的 piece 设为 `lt::top_priority`，让 libtorrent 第一时间抢下 MP4 `moov` / MKV `Cues` 索引块与起播块，随后顺序推进剩余分片。
     - 保持 `engine.ForceReannounce(*task);` 不变。
2. **基于真实 piece 位图的可播放判定**：
   - 在 `getDownloadStatus`（`StatusSnapshot`）中新增 `playableFileIndices: Array<number>`，通过 `lt::torrent_handle::query_pieces` + 现有 `HasPiece(st.pieces, piece)`（严禁使用 `have_piece(`）实时判定：
     - `checking` 态或无 metadata 时返回空数组 `[]`；
     - 其余状态下，仅当某已选视频文件的首部 `[0, headBytes)` 与尾部 `[size - tailBytes, size)` 全部 piece 均已 `HasPiece` 时，才将该 `fileIndex` 列入 `playableFileIndices`。
   - **不可播放时禁用按钮规则**：
     - 仅当任务处于 `downloading` 或 `copying` 且 `playableFileIndices.length > 0` 时，播放按钮启用可点；
     - `queued`、`paused`、`error` 或首尾分片尚未全部就绪（`playableFileIndices.length === 0`）时，播放按钮强制 `isEnabled: false` 不可点击。

### 2.3 进行中任务边下边播架构与播放页全能力复用

1. **复用活下载 `job.nativeId`（零重复流量、零重复占盘）**：
   - `BtDownloadManager.openStreamPlayback(taskId, preferredFileIndex?, rememberPosition?)` 直接复用正在运行的 `job.nativeId` 启动 `LoopbackBtRangeProxy`，封装并返回标准 `BtStreamPlayback`，通过现有 `BtDownloadContent.onPlay → HomePage.pushBtPlayback` 进入 `PlayerPage`。
   - 若种子包含伴随字幕，按 `cacheDir/bt-download/<taskId>/<sub.path>` 检测并加载已下载的伴随字幕。
2. **播放页缓冲信息、进度与自愈能力完全一致**：
   - 在 [BtStreamSession.ets](file:///f:/Program/Xplayer_ohos/entry/src/main/ets/media/BtStreamSession.ets) 抽象轻量活动流适配器注册接口（`registerActiveStream` / `unregisterActiveStream`），让下载管理开启的 `BtStreamPlayback` 同样接入 `BtStreamSession.activeStatus()` 与 `BtStreamSession.activeBufferProgress(posMs, durMs)`。
   - 播放页由此自动具备：
     - 实时下载速度与节点数胶囊；
     - 进度条上的已缓冲区间显示与 `prioritizeAhead` 动态顺读提权；
     - 拖动进度条星环加载、轻量 `refreshPeers()` 与卡顿自愈；
     - 基于 `infoHash + fileIndex` 的播放进度记忆（`BtProgressStore`）。
   - 注意：边下边播的重连回调仅执行轻量 `refreshPeers()` + 重置代理缓存，不销毁或清空下载任务本地已下载数据。
3. **关键生命周期防误删保护**：
   - `DownloadJob` 新增 `activeStreamCount: number` 与 `pendingCleanup: boolean`：
     - 开始边下边播时递增 `activeStreamCount`；
     - 若播放途中下载恰好 100% 完成并复制到用户目录，`run()` 的 `finally` 检测到 `activeStreamCount > 0` 时延迟执行 `releaseTorrent(job)` 与 `fs.rmdir(root)`（标记 `pendingCleanup = true`），防止播放中途断流；
     - 退出播放调用 `playback.stop()` 时：**只关闭 `LoopbackBtRangeProxy`、注销活动流、清理播放临时 piece deadlines（保留下载首尾优先）、递减 `activeStreamCount`**，后台下载不受影响；若此时 `activeStreamCount === 0 && pendingCleanup`，再补清临时下载目录。
4. **多视频文件任务交互**：
   - 单视频任务：点击卡片「播放」按钮直接进入 `PlayerPage`。
   - 多视频任务：点击卡片「播放」按钮默认起播首个已就绪视频；同时任务行在 `downloading` / `copying` 态也可展开文件列表（按 `compareBtFilePaths` 排序），每个视频文件单独标示「可播放 / 缓冲中」，已就绪的可逐集点播，未就绪的不可点击。

---

## 3. 涉及文件与契约保护

- **修改**：
  - `entry/src/main/cpp/torrent_napi.cpp`、`entry/src/main/cpp/types/libxplayer_torrent/index.d.ts`（`selectFiles` 首尾块 `top_priority`、新增 `clearPieceDeadlines(taskId)`、`getDownloadStatus` 返回 `playableFileIndices`）
  - `entry/src/main/ets/media/BtStreamSession.ets`（抽象 `ActiveBtStreamHandle` 供下载流接入 `activeStatus` / `activeBufferProgress`）
  - `entry/src/main/ets/media/BtDownloadManager.ets`（开启 `sequential + prioritizeHeadTail`、透出 `playableFileIndices` / `videoCount`、`openStreamPlayback` 与 `activeStreamCount` 延迟清理保护）
  - `entry/src/main/ets/components/bt/BtDownloadContent.ets`（统一重试/删除/暂停/继续/播放按钮样式、不可播禁用态、多文件进行中展开选集点播）
  - `scripts/verify-bt-core.mjs` 或新增 `scripts/verify-download-stream-play.mjs`（覆盖首尾优先、位图就绪判定、防误删与 UI 契约）
- **既有契约保护**：
  - 保留 `BtDownloadContent.ets` 中 `TouchLightButton` 恰好 4 个、`.key((row) => row.taskId)` 恰好 3 次、`a11yLabel: '暂停下载' / '继续下载' / '重试下载'`、无 `.border(` 与 `.swipeAction(`、全 `*_fill` 符号及 VM 单测方法边界；
  - 保留 `torrent_napi.cpp` 不出现 `have_piece(` 且 `SelectFiles` 保留 `ForceReannounce`。
