# 播放状态上报缺陷与构建可复现性修复

更新时间：2026-09-22。

本记录只保存本次会话的源码差异、自动检查、构建事实和仍待真机确认的边界。构建成功不等于真机验收通过。

## 1. MPV 播放状态未上报（真机自动隐藏失败的根因）

### 现象

`validation-artifacts/v43-20260919/v432_player_hidden_after_play.jpeg` 及其 UI dump 显示：播放已推进到 `0:14 / 22:51`，但播放器状态文案仍为 `mpv · 已就绪`，控件在播放超过 8 秒后依然可见。此前该现象被记录为“约 7 秒自动隐藏失败”。

### 根因

不是计时器问题，而是播放状态从未离开 `ready`：

1. `MpvPlayerEngine` 仅通过 `player.stream.playing` 推导 `playing` / `paused`。该 `Stream` 只在对内缓存值**发生变化**时通知监听者，不重放当前值。`mpv` 的 `pause` 属性在文件加载后不再变化，因此该流不会再次触发。
2. `MPV_EVENT_FILE_LOADED` 处理分支无条件 `publish({ phase: 'ready' })`。
3. `PlayerController.openResolvedMedia` 在 `engine.open()` 返回后再次无条件把相位写回 `'ready'`（仅 `resume.phase === 'paused'` 例外）。

三者叠加后，播放中的 `presentation.phase` 恒为 `ready`，于是：

- `blockers().playing === false` → `canAutoHideControls()` 恒为假 → 自动隐藏计时器永不排程。
- `ControllerPlayerPresenter.togglePlayback()` 依据 `mapPlayerStateToControlsStatus` 判断，`ready` 不是 `playing`，因此首次点击“播放/暂停”发出的是 `play()` 而不是 `pause()`，按钮表现与画面不一致。

UI dump 证据（`v432_player_hidden_after_play.xml`）同时显示 `mpv · 已就绪` 与进度 `0:14 / 22:51`，两者矛盾，直接证明相位与画面脱节。

### 修复

复用本地历史工程 `F:\Program\NextPlayer_ohos` 已验证的模式（其 `MpvPlayerEngine` 用自有 `pauseRequested` 意图标志配合 `playback-restart` 事件推导 `PLAYING`，并在 `pause` 属性回调中只接受与自身意图一致的值）：

- `entry/src/main/ets/player/MpvPlayerEngine.ets`
  - 新增 `playIntent`（自有播放意图）与 `fileLoaded`（文件已加载）两个标志。
  - 新增 `syncPlaybackPhase()`：读取 mpv **可拉取**的 `player.state`（`eof` / `buffering` / `playing`），据此发布相位，不再依赖只报变化的流事件。
  - `MPV_EVENT_PLAYBACK_RESTART` 触发 `syncPlaybackPhase()`；该事件在 `file-loaded` 之后到达，因此相位同步发生在 Controller 的 open 收敛之后。
  - `stream.playing` 监听改为同时受 `fileLoaded` 与 `playIntent` 约束，避免加载前发布伪 `playing`；`stream.buffering` 在缓冲结束时按意图恢复相位，而不是只处理 `buffering === true`。
  - `play()` / `pause()` 在原生调用成功后显式设置意图并发布相位，使 UI 响应确定，不依赖事件回环。
  - `open()` / `stop()` / `release()` 重置 `fileLoaded`。
- `entry/src/main/ets/player/PlayerController.ets`
  - `openResolvedMedia` 不再把引擎已上报的实时相位降级为 `'ready'`：仅当引擎相位为 `playing` / `buffering` 时保留之，否则沿用原有 `ready` / `paused` 语义。

### 回归保护

`scripts/verify-player-contract.mjs` 新增断言，锁定 `playIntent` / `fileLoaded` / `syncPlaybackPhase` / `MPV_EVENT_PLAYBACK_RESTART` 的存在，锁定 `stream.playing` 监听必须受 `fileLoaded` 约束，并禁止 Controller 恢复为无条件写 `'ready'` 的写法。

### 未完成边界

- **真机未复验**：本次只完成源码、静态检查与 API 26 构建。`CONTROL_HIDE_DELAY_MS` 仍为 `7000`；播放超过 7 秒自动隐藏、空白点击显隐、首次点击播放/暂停的语义均需在目标设备重新采集截图与 UI dump 确认。
- 系统栏完全隐藏与背景贯通仍未解决，属独立问题，本批未处理。

## 2. 项目无法构建（ohpm 软链接指向旧目录名）

### 根因

`ohpm` 以绝对路径记录模块依赖。项目目录曾在 `Xpalyer_ohos` 与 `Xplayer_ohos` 之间改名，留下 4 个指向旧名的失效软链接：

```text
entry/oh_modules/@mpv-ohos/mpv-arkts
oh_modules/.ohpm/oh_modules/@mpv-ohos/mpv-arkts
build/outputs/default/symbol/release/entry
entry/build/default/outputs/default/symbol/release/arm64-v8a
```

直接后果：`CompileArkTS` 报 `Cannot find module '@mpv-ohos/mpv-arkts'`，并连带报 `Property 'open' does not exist on type 'SurfaceAwareMpvPlayer'`、`Property 'state' does not exist`（基类解析失败）。该工程在本次会话开始时处于**不可构建**状态。

### 修复

四个软链接重建为当前目录名的目标；未改动 `oh-package.json5`、依赖版本或锁文件。修复后 `CompileArkTS`、`PackageHap`、`SignHap` 全部成功。

### 防复发

`README.md` 的构建章节记录该行为：任何目录改名或移动后必须重跑 `ohpm install` 或重指软链接。

## 3. 静态检查断言同步（6 项失效 → 0 项）

本次会话开始时 27 个 `verify-*.mjs` 中 6 个失败。全部为断言与当前合法实现脱节，其中一项是断言本身过宽，另有两项哈希重定标此前遗漏：

| 脚本 | 原因 | 处理 |
|---|---|---|
| `verify-p3-controls.mjs` | 断言 `@StorageProp('playerSystemControls')`，V4.3.2 已合法改为 `@LocalStorageProp` | 同步为 `@LocalStorageProp`，并新增禁止 `@StorageProp` 的反向断言 |
| `verify-u3-ui.mjs` | 同上，`homeTopInsetVp` / `homeBottomInsetVp` | 同上 |
| `verify-t6-p4-a.mjs` | 断言旧 `GridRow` 壳层；V4.1/V4.3 已改为 `Stack` 根 | 直接断言“画布在页面根无条件挂载”与“轨道面板位于画布内部” |
| `verify-t6-p4-b.mjs` | 同上 | 同上 |
| `verify-t6-playback.mjs` | 禁止词正则带 `/i`，把合法的 `@LocalStorageProp` 误判为 AppStorage 全局 `localStorage` | 去掉大小写不敏感标志，保留原有禁止 `copyFile` / `JSON.stringify` 的意图 |
| `verify-p4-tracks-subtitles.mjs` | `HomeTheme.ets` 与 `PlayerControlsModel.ts` 保护哈希过期（后者非本次改动，属此前重定标遗漏） | 重定标到当前值 |

另有一项被本次一并修正的**过宽断言**：`verify-t6-p4-a.mjs` 原先用 `[\s\S]*` 跨全文件的 `if (this.trackPanelOpen) ... } else { ... this.playerCanvas()` 反向匹配。由于 `this.playerCanvas()` 只出现在文件末尾且其前存在大量无关 `} else {`，该断言既可被无关代码误命中，也无法真正证明画布未被条件卸载。现改为断言 `this.playerCanvas()` 全文件出现次数恰好为 1，并禁止 `else { this.playerCanvas() }` 分支。

## 4. 验证结果

| 项目 | 结果 |
|---|---|
| `scripts/verify-*.mjs` | **27 / 27 通过**（修复前 21 / 27） |
| API 26 `CompileArkTS` | 通过（仅既有弃用/类型告警） |
| `PackageHap` / `SignHap` | 通过 |
| 签名 HAP | `entry/build/default/outputs/default/entry-default-signed.hap`，`38,771,524` bytes，SHA-256 `F5E1D9F525CC92D3211BAE1282AB79F9A5AB0FA8CFE33C9EDE3DD80FE029BA6F` |
| 源码与产物一致性 | 无源码文件比该 HAP 更新 |
| 真机 | **未执行**，设备未在本轮连接 |

## 5. 工程规范

- 初始化 git 仓库并提交基线 `ff9f7b7`（215 个文件）。
- 新增 `LICENSE`（GPL-3.0 全文）、`README.md`、`THIRD_PARTY_NOTICES.md`。
- `.gitignore` 加固：排除根 `build-profile.json5`（含 `C:\Users\...` 机器相关绝对路径与 4 处密钥口令）、`.idea/`，以及 `test-assets/t4/staging/` 下 96 MB 的第三方广播样片（仅保留 `ATTRIBUTION.md` 溯源记录）。
- `THIRD_PARTY_NOTICES.md` 明确记录 `libmpv.so` 内静态包含 `mpv` / `FFmpeg` / `libplacebo`，其许可证义务**尚未审计**，属发布阻断项。

## 6. 仍待处理

1. 真机复验本批相位修复（自动隐藏、空白点击、首次播放/暂停语义）。
2. 系统栏完全沉浸与背景贯通。
3. 外挂字幕两轮真机失败，根因未隔离。
4. `bundleName` 为 `dev.xpalyer.localpoc`，含拼写错误，属开发占位值；改名会改变应用标识并需要重新安装，待决策。
5. 网络 N1/N2 传输与回环 Range 代理未实现。
6. `libmpv.so` 构建参数与最终许可证闭包审计。
