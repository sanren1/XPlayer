# T5：Player Engine 适配器首批交付

更新日期：2026-09-16

## 交付结论

T5 首批已完成代码、契约和构建层工作。新增两个正式可复用适配器，并接入 P1 `PlayerController` 的生命周期、状态、代次和错误边界；没有切换 `EntryAbility`，没有接入 `Index.ets`、`PlayerPage` 或其他正式 UI 入口。

## 已完成

- `AvPlayerEngine.ets`
  - 使用已验证的 HarmonyOS MediaKit `AVPlayer`。
  - 支持 FD/URI source、Surface ID、prepare、play/pause、毫秒 seek、playback rate、stop、幂等 release。
  - `open()` 在 `prepared` 后完成，不自动开始播放。
  - AVPlayer 失败发布受控的 `AVPLAYER_USE_MPV_RETRY` 与 `use-mpv-retry` 恢复动作；Controller/UI 可显示“使用 MPV 重试”，不会静默切换。
  - 只接受系统 metadata 明确报告的 `hdr-vivid`；`hdrType=none`、文件名、扩展名均不转化为 HDR/Dolby 结论。

- `MpvPlayerEngine.ets`
  - 使用项目已验证的 `@mpv-ohos/mpv-arkts@1.0.0` 公共 API。
  - 固定 `vo=gpu-next`、`gpuContext=ohos`、`hwdec=true`。
  - 等待 `MPV_EVENT_FILE_LOADED` 后完成 `open()`；通过 `getSurfaceController()` 保留后续 XComponent 接入边界。
  - 从 `hwdec-current` 与公开 `video-out-params/*` / `audio-out-params/*` 读取输出事实。
  - 未启用历史 native 栈；未验证的 profile、位深、静态 metadata、原生输出、Dolby Vision/Atmos 状态保持 `unknown`。

- `LocalMediaSourceResolver.ets` / `DefaultPlayerEngineFactory.ets` / `PlayerRuntime.ets`
  - 每次 open 和显式 switch 创建新的 FD 租约，不跨引擎复用旧 FD。
  - 当前 picker resolver 使用 `closeFd=false`，在 Engine release 后由 resolver 幂等关闭 FD；契约增加可选 `close()`，为未来 `closeFd=true` 租约明确关闭责任。
  - Factory 只创建调用方明确请求的 `avplayer` 或 `mpv`，不包含异常 fallback。

## T5 修正（2026-09-16）

- `MpvPlayerEngine.open()` 现在只在 MPV `onReady`、native Surface 已 attach 且 source/pending open 有效时调用 `player.open()`；`onReady`、`onSurfaceCreated` 和 `open()` 共用幂等 `tryOpen()`，Surface 未就绪时保持 pending，不改变 `gpu-next` / `ohos` / `hwdec=true`。
- `PlayerController.disposeCurrentSession()` 使用 `try/finally` 清理；即使 Engine `release()` 抛错，也保证 resolver-owned FD 仍执行 release，并清空 active engine/source 引用，同时向上报告清理失败。
- `EngineFacts` 的音频声道事实改用 P0 已验证的 `audio-out-params/channels`，不再读取不存在的 `audio-out-params/channel-layout`。
- 新增静态契约断言并重新通过 P0–P4/T5 检查；本修正仍未接入正式 UI 或设备安装。

## T5.1 组合根修正（2026-09-16）

- `createLocalPlayerController()` 增加 MPV 专用窄回调；`DefaultPlayerEngineFactory` 创建 MPV 时立即交付现成的 `getSurfaceController()`，不扩大平台无关 `PlayerEngine`。
- `MpvPlayerEngine.release()` 会清除 Surface attach listener，并向宿主发送 `undefined` 解除绑定；重复 release 保持幂等。
- AVPlayer open 失败清理 Engine 后，`switchEngine('mpv')` 仍可基于已知 `MediaItem` 显式重开；重试重新 resolve 新 FD，未发生自动 fallback。
- `node scripts/verify-t5-1-contract.mjs` 覆盖 ready/Surface 两种顺序、单次 open、宿主绑定释放、显式重试前不创建 MPV，以及 Engine release 异常时 resolver 清理不跳过。

## 保守路线约束检查

| 约束 | 代码结果 |
|---|---|
| 双引擎、用户显式选择 | Factory 和 Controller 只按显式 engine ID 创建/切换 |
| 禁止按扩展名/文件名推断 HDR/Dolby | 没有能力判断分支；metadata 只保留明确 `hdr-vivid` |
| 禁止 `hdrType=none` 推断 SDR/Dolby 缺失 | `none` 统一转为 `unknown` |
| AVPlayer 失败 | 显式 `use-mpv-retry`，无静默 fallback |
| MPV 渲染路线 | `gpu-next` / `ohos` / `hwdec=true`，实际读取 `hwdec-current` |
| 未验证能力 | profile、位深、静态 metadata、原生输出、Dolby 保持 `unknown` |
| 历史 native 栈 | 未启用、未复制、未新增 native 依赖 |

## 验证记录

- `node scripts/verify-player-contract.mjs`：通过。
- `node scripts/verify-p0-scope.mjs`：通过。
- `node scripts/verify-p2-scope.mjs`：通过。
- `node scripts/verify-p3-controls.mjs`：通过；保护哈希按本次合法 Controller/State 变更精确重定标，未放宽断言。
- `node scripts/verify-p4-tracks-subtitles.mjs`：通过；保护哈希按本次合法 Source/Controller/State 变更精确重定标，未放宽断言。
- `node scripts/verify-t5-1-contract.mjs`：通过；T5.1 Surface 交接、显式重试、open 门控和清理契约检查通过。
- API 26 `assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --no-daemon --no-parallel --stacktrace`：ArkTS 类型检查、打包和签名通过。构建保留已有 OHPM/上游 `.d.ets` 非阻断告警。

本批在构建后未安装到设备，也未自动操作媒体。最终签名 HAP：`entry/build/default/outputs/default/entry-default-signed.hap`，38,404,674 bytes，SHA-256 `85EDE999983E1FA4DDF7246E1F8380BE5826262361915EC60BDE770EAD97ED5D`。

## 未接入项

- `EntryAbility` 仍加载 P0 `pages/Index`。
- P0 `Index.ets` 的 AVPlayer/MPV 逻辑未迁移、未改动，P0 播放行为保护保持有效。
- `PlayerPage`、HomePage、SettingsPage 尚未消费 `PlayerRuntime`。
- 未加入轨道切换、外挂字幕、音量/亮度、历史记录或 API 26 目录授权。

## 后续真机验收点

由独立测试宿主或后续 T6 页面显式调用，不在本批自动执行：

1. 各打开同一合法媒体一次，确认 AVPlayer/MPV 的 prepared/file-loaded 状态和释放无泄漏。
2. 确认 MPV XComponent Surface 创建、销毁、重建；确认 AVPlayer Surface ID 在生命周期变化时重新绑定。
3. 记录跨引擎切换前后 position/paused-playing 状态，以及两次独立 FD 的关闭时序。
4. 使用 AVPlayer 明确失败的媒体，确认只出现“使用 MPV 重试”，由用户触发 switch，不自动切换。
5. 获得合法 HDR Vivid、Dolby Vision、Dolby 音频样片后，逐项补回 P0.5 矩阵；不能从普通播放、`hwdec-current` 或 PCM 出声推断 Dolby 原生输出、认证或 Atmos 对象渲染。
