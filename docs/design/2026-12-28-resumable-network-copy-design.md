# 服务器复制到本地：可暂停与重启断点续传设计

日期：2026-12-28
状态：已获用户批准，进入实施

## 1. 目标与背景

当前服务器复制到本地（WebDAV / SMB / FTP / Jellyfin / Emby）存在两个痛点：
1. **无法暂停**：`NetworkCopyManager` 仅支持「取消」（中止后立即删除 `.part` 临时文件），没有「暂停」态。
2. **重启无法续传**：任务仅存于内存静态单例且 `.part` 文件名每次随机生成；应用被杀或重启后任务消失、已下载字节全部浪费。

本设计将服务器复制到本地升级为**可持久化、可暂停、支持应用重启后真断点续传**的传输队列，与下载管理页 BT 任务卡片保持一致交互与视觉体验。

---

## 2. 核心设计方案

### 2.1 纯逻辑持久化模型：`entry/src/main/ets/media/ResumableCopyModel.ts`（可 Node 单测）
- **状态机**：`queued | copying | paused | error | completed`。
- **任务记录 `ResumableCopyJobRecord`**（仅落盘元数据，**绝不落盘密码、Token、主机明文或敏感代理 URL**）：
  - `taskId`、`kind: 'webdav' | 'smb' | 'ftp' | 'jellyfin' | 'emby'`、`serverId`、`title`、`targetDirUri`、`targetFolderName`、`ownerKey?`、`state`、`bytes`、`total`、`errorMessage?`、`updatedAtMs`；
  - 若复制目录则记录 `rootFolderName`、`planned: boolean` 与展开后的 `files: Array<ResumableCopyFileItem>`。
- **单文件断点记录 `ResumableCopyFileItem`**：
  - `remotePath`（媒体服务器为 `itemId`）、`name`、`relativeTargetPath`（含子目录路径）、`partFileName`（确定性短名 `.xp-<8位taskId>-<fileIdx>.part`，重启后路径完全一致）、`expectedSize`、`completed`、`completedChunks: Array<number>`（8MB 分块完成索引）、`sequentialBytes: number`（顺序写入已落盘偏移）。
- **冷启动恢复策略**：`decodeCopyQueueState` 读取 `cacheDir/network-copy-state.json` 时，自动把重启前处于 `copying` / `queued` 的未完成任务恢复为 `paused`，保留 `.part` 与已完成文件/分块位图，等待用户点击继续。

### 2.2 两层真断点续传引擎

1. **多文件级续传**：
   - 每个文件复制完成并原子 `fs.rename(partPath, targetPath)` 后，标记 `file.completed = true` 并立刻持久化队列；暂停、重试或重启后直接跳过所有 `completed === true` 的文件。
2. **单文件级续传**：
   - **并发分块模式（WebDAV / Jellyfin / Emby ≥ 16MB，`HttpParallelDownload.ets`）**：
     - 扩展 `HttpParallelDownloadParams` 新增可选 `completedChunks?: ReadonlySet<number>` 与 `onChunkCompleted?: (chunkIndex: number, chunkBytes: number) => void`；
     - 打开确定性 `.part` 文件（`CREATE | WRITE_ONLY`，**不截断**）；
     - 续传时仅调度未在 `completedChunks` 中的 8MB 分块；每个分块写盘完成后回调 `onChunkCompleted`，由队列节流持久化位图；
     - 若远端不支持 `Range`（返回 `200`）或远端文件大小变化（与 `expectedSize` 不符），自动清空位图并截断 `.part` 从 `0` 安全重下。
   - **顺序读模式（SMB / FTP / 小文件）**：
     - 打开确定性 `.part` 文件后通过 `fs.stat(partPath)` 读取已落盘字节 `existingSize`；
     - 若 `0 < existingSize < expectedSize`（或 SMB 续传 `existingSize > 0`），跳过不支持偏移的 native 整文件拷贝，改走 `source.open` + `source.readAt({ offset: existingSize, ... })` 从断点偏移续读，并以 `{ offset }` 写入 `.part`；
     - 全新 0 字节 SMB 任务继续走全速原生 `downloadToFdMulti` / `downloadToFd`。
3. **暂停 vs 取消语义严格分离**：
   - **暂停（`NETWORK_COPY_PAUSED`）**：中止在途网络请求，**保留 `.part` 文件与分块位图/进度**，释放后台长时任务与屏幕常亮，状态置为 `paused`；
   - **取消（`NETWORK_COPY_CANCELLED`）**：中止在途请求，**清理未完成的 `.part` 文件**（保留已重命名落盘的整集），并从队列移除任务。

### 2.3 队列调度与重启无密恢复：`entry/src/main/ets/media/NetworkCopyQueue.ets`
- 原子落盘 `cacheDir/network-copy-state.json`（`.tmp` + `fs.rename`，串行 `writeTail`）；
- 重启后用户点击「继续」或「重试」时：
  - 通过 `PreferencesRepository` 按 `serverId` 还原 `SavedServer`；
  - 通过 `CredentialVault`（系统 Asset Store）读取服务器密码 / 媒体服务器 Token（无需重输密码；若凭据失效则转 `error` 提示重新认证并保留 `.part`）；
  - 通过 `LocalFolderRepository.writablePath(targetDirUri)` 校验目标目录写权限（若授权失效转 `error` 并保留 `.part`）；
  - 复用 `NetworkCopyManager.runTracked` 驱动当前活跃任务的系统通知、后台 `dataTransfer` 保活、速率/ETA 与 `CopyTransferCapsule` 展示。

### 2.4 下载管理页统一卡片交互（`BtDownloadContent.ets` & `CopyTransferStatus.ets`）
- 下载管理页「局域网复制」分组渲染全部未完成的持久化复制任务（活跃中 / 已暂停 / 失败），卡片采用与 BT 任务完全一致的 `Tokens.surface`、`Tokens.radiusL`、4vp `ProgressType.Linear` 与透明圆形 `ImmersivePressSurface` 操作按钮：
  - `copying` / `queued`：**暂停**（`pause_fill`）+ **取消**（`trash_fill` / `xmark_circle_fill`）；
  - `paused`：**继续**（`play_fill`）+ **取消**；
  - `error`：**重试**（`arrow_clockwise`）+ **移除**；
- `CopyTransferCapsule`（来源详情页底部胶囊）同样补充紧凑「暂停」按钮。

---

## 3. 契约保护与验证

- 严禁破坏 `verify-p1-transfer-center.mjs`（保留 `NetworkCopyManager.runTracked`、`setOrCreate('networkCopyTransfer', ...)`、`notifier.update(progress)`、`finally { ... notifier.finish(result)`、`CopyTransferStatus` 含 `copyProgressText` 与 `NetworkCopyManager.cancelActive(`、`BtDownloadContent` 保持 `TouchLightButton` 恰好 4 个与 `.key((row: BtDownloadTaskView): string => row.taskId)` 恰好 3 次）、`verify-delete-and-copy.mjs` 与 `verify-t6-playback.mjs`。
- 新增 `scripts/verify-resumable-network-copy.mjs`：覆盖 `ResumableCopyModel.ts` 分块位图计算、确定性 `.part` 命名、冷启动 `copying -> paused` 恢复、暂停保留 `.part` 与取消清理 `.part` 契约、以及 `HttpParallelDownload` 分块续传与 UI 暂停/继续按钮契约。
