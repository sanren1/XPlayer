# 聚合搜索准确性、界面易用性与 BT 起播缓冲深度优化设计

日期：2026-12-26  
状态：已批准执行（用户 2026-12-26 授权自查并优化）  
适用范围：XPlayer HarmonyOS（平板 + 手机双端）

---

## 1. 自查定位的核心问题

结合代码全链路审查、真机反馈（「连上节点且有速度但仍报连接节点超时」）及 `parse-torrent-title` / `rank-torrent-name` / TRaSH Guides / Stremio / TorrServe 开源实践，定位出三类高优先级问题：

1. **BT 起播与在线播放（高严重度）**：
   - `BtStreamSession.start()` 并行拉取视频头块、尾块和伴生字幕；字幕进入 `torrent_napi.cpp:SetDeadlines()` 触发 `lastFile != range.file`，执行 `clear_piece_deadlines()` **抹掉刚设好的视频头块与 24 MiB 预读 deadline**，导致有节点有速度却把带宽花在无关分片上，60 秒后报「连接节点超时」。
   - `engine.Wait()` 仅用固定墙钟超时，不按活跃下载进度续期；失败时全部笼统映射为 `BT_TIMEOUT`（「连接节点超时」），且 `BtStreamSession.start()` 异常即 `stop()` 销毁热会话，重试需从零重连节点。
   - Seek 后旧 `top_priority` 分片从未降级；代理层尾块探测移动 `prefetchAnchor` 误逐出头部缓存；`BtBufferDialog` 用 `total_wanted_done` 导致假 `99%`；`PlayerPage.bufferSpeedText` 从未赋值。

2. **聚合搜索准确性与分集映射（高严重度）**：
   - `buildEpisodeCards` 不接收 `selectedSeason` 且丢弃 `SXXEXX` 季号，多季剧切季后 `S01E01` 与 `S02E01` 混排甚至错播；区间符 `–`（U+2013）与 `S01E01-E02` 双集未识别；含数字剧名（如 `The.100.S01`）可能生成虚假集卡。
   - `CAM_JUNK_RE` 误杀 `.ts` 封装与 `[TC]`/`[SC&TC]` 繁中字幕资源。
   - 相关性过滤未先剥离发布信息提取主片名（`Smoke Signal` 误匹配 `Signal`），剧集未校验年份，续集放宽过松；`extractReleaseGroup` 丢弃 `[QxR]`/`[YTS.MX]`/`[TGx]`、残留 `.mkv` 并误提取 `5.1`/`Vision`/`IMAX`。
   - 源查询每批 4 个 `Promise.all` 存在队头阻塞；Stremio/JSON 坏响应静默返回 `[]`；`queryStremioEpisode` 无缓存与 in-flight 去重。

3. **界面易用性（中严重度）**：
   - 单集 `EpisodeSourcesSheet` 不回写 Stremio 结果至剧集卡片计数，关闭重开重复查；筛选为空时电影页按钮错写「重试」而非「清空筛选」；筛选胶囊缺命中数、死种无视觉弱化；平板横屏 `SheetDialog`（460vp）偏窄；`BtFilePickerDialog` 下载模式不显示目录路径导致多季同名 `01.mkv` 无法区分。

---

## 2. 修复与优化方案

### 2.1 BT 起播缓存与边下边播（`torrent_napi.cpp` / `BtStreamSession.ets` / `ReadOnlyRangeProxyCore.ts` / `BtBufferDialog.ets` / `PlayerPage.ets`）
- **`SetDeadlines` 修复**：
  - 将小尾块探测阈值放宽至 `<= 2 MiB`；将独立小伴生文件（如 `< 8 MiB` 字幕文件，当主视频文件 `lastFile` 已建立时）标记为非主视频探测，**禁止触发 `clear_piece_deadlines()` 且不改写 `lastFile`**，仅为其自身分片设高优先级 + `deadline=0`。
  - 在 `Task` 记录 `lastTopFirst` / `lastTopLast`；真正的主视频 `isSeek` 时，把旧 `top_priority` 区间中不在新窗口内的未完成分片降回 `lt::default_priority`。
- **活跃下载续期与精准超时分类**：
  - `ReadBytes` 等待目标分片期间，追踪 `total_wanted_done` 增长与 `download_payload_rate >= 16 KiB/s`：只要处于活跃下载且未超过硬上限（起播读硬上限 180s、常规区间读硬上限 `min(timeout*2, 90s)`），自动续期不中途掐断；真正超时时若 `num_peers == 0` 抛 `BT_NO_PEERS`，否则抛 `BT_BUFFER_STALLED`。
  - `BtStreamModel.ts` 补齐 `BT_NO_PEERS` 与 `BT_BUFFER_STALLED` 准确中文文案。
- **起播尾块与热会话保留**：
  - `BtStreamSession.start()` 尾块预读提升至 `1 MiB`（`Math.min(file.size - headBytes, 1024 * 1024)`）；失败时不销毁已建好的热会话（仅在 `BT_CANCELLED` 或外部显式 `stop()` 时清理），并暴露 `status()` 给 `BtBufferDialog` / `PlayerPage`。
- **代理与界面透出**：
  - `ReadOnlyRangeProxyCore.ts`：尾块探测（`offset > 0 && offset + length >= fileSize - 2 * MIB && length <= 2 * MIB`）不改写 `prefetchAnchor`，避免误逐出头部缓存。
  - `LoopbackBtRangeProxy.ets`：`BT_RANGE_TIMEOUT_MS` 放宽至 `35_000`。
  - `BtBufferDialog.ets`：展示清晰阶段（准备元数据 / 校验缓存 / 连接节点 / 缓冲首段 / 校验关键分片）、实时速度、节点数与已等待秒数，消除假 `99%`，成播放前先 `clearInterval`。
  - `PlayerPage.ets`：BT 源 `buffering` 阶段轮询活跃 `BtStreamSession.status()` 写入 `bufferSpeedText`（如 `1.8 MB/s · 14 节点`），恢复播放后清空。

### 2.2 搜索准确性、按季分集与并发调度（`BtQualityModel.ts` / `BtStremioModel.ts` / `BtJsonModel.ts` / `BtSourceService.ets` / `AggregateDiscoveryModel.ts`）
- **按季分集与区间解析**：`buildEpisodeCards` 增加可选 `activeSeason?: number`；从标题提取季号（`S02E01`/`Season 2`/`S02`/`第2季`），存在明确季号且非跨季合集时严格匹配 `activeSeason`；支持 en-dash `–` 与 `S01E01-E02` 双集识别；对含 `S\d{1,2}` 但无 `E\d+` 的全季包不再把片名数字（`The 100`）误判为集号。`buildBtSearchKeywords` 自动补充去冒号/标点关键词。
- **`CAM_JUNK_RE`、主片名剥离比对与压制组修复**：
  - 先去常见视频后缀（`.ts`/`.mkv`/`.mp4`）再判枪版，移除裸 `tc` 改为 `telecine|hdtc|tcrip` 与 `telesync|hdts|tsrip`，彻底消除 `.ts` 与 `[TC]` 繁中字幕误杀。
  - 新增 `extractMediaTitlePart` 剥离年份/季集/技术标签后提取主片名，单词英文片名要求主片名高度匹配；剧集增加年份合理性校验（剔除明显不同年代重名剧如 2016 vs 2024 单季同名剧）；收紧续集放宽避免 `Dune Prophecy` 误匹配 `Dune Part Two`。
  - `extractReleaseGroup` 兼容 `[QxR]`/`[YTS.MX]`/`[TGx]` 与 `-Group`、先剥后缀再剥尾括号并扩充黑名单（`5.1`/`7.1`/`vision`/`imax`/`remastered`）。补全 `576p`/`540p`/`xvid`/`divx`、`TrueHD Atmos` 更高权重、`HDR10 Plus` 及 `🇹🇼`/`🇭🇰`/`Mandarin`/`Cantonese` 中字识别，优化 P2P 做种与中字权重。
- **并发池、解析报错与 Stremio 缓存**：
  - `BtStremioModel.ts` 支持千分位做种 `1,234`、剥离来源名尾随国旗 emoji；非法/超限 JSON 抛错以便准确记录失败源。
  - `BtSourceService.ets` 改为 4 路滑动并发池（消除慢源队头阻塞），移除重复基线过滤；`queryStremioEpisode` 增加 5 分钟内存缓存与 in-flight 去重。

### 2.3 聚合详情页与弹窗易用性（`AggregateDetailPage.ets` / `BtFilePickerDialog.ets` / `SheetDialog.ets`）
- `AggregateDetailPage.ets`：切季按 `selectedSeason` 过滤分集卡；缓存单集 Stremio 结果并回写 `episodeCards` 计数；筛选胶囊显示命中数量；筛选为空时提供「清空筛选」按钮；0 做种死种弱化视觉展示；提供「仅看有种」轻量切换（存在活种与死种混排时）；减少单卡片重复解析 `formatBtQualityTagChips`。
- `BtFilePickerDialog.ets`：下载模式改用 `displayTorrentPath(file.path)` 保留目录层级，区分多季合集同名文件。
- `SheetDialog.ets`：宽屏（`>= 840vp`）最大宽度从 `460vp` 适度放宽至 `540vp`，提升长种子名与标签可读性。

---

## 3. 实施批次
- **Worker 1（并发）**：BT 起播缓存与边下边播（C++ + 代理 + 会话 + 缓冲弹窗 + 播放页）。
- **Worker 2（并发）**：搜索准确性、按季分集、压制组/画质模型与并发调度。
- **Worker 3（串行，待 1/2 完成后）**：`AggregateDetailPage.ets`、`BtFilePickerDialog.ets`、`SheetDialog.ets`。
- **Worker 4（串行）**：更新/新增校验脚本、全量 `verify-*.mjs` + `verify-hash-audit.mjs`、API 26 Debug HAP 构建（含 C++ NDK 编译）与 `hdc` 自动安装。
