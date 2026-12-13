# P1 播放器核心架构基础

更新日期：2026-09-15。本文件记录 P1/T5 的可复用引擎适配层与 Controller 接入边界，不表示正式页面已经接入，也不表示新增 Engine 已在设备上完成实播验收。

## 当前交付边界

- 新增 `MediaItem`、`OpenedMediaSource`、输入事实、输出事实、`PlayerState`、`PlayerEngine` 契约和独立 `PlayerController`。
- 新增 `AvPlayerEngine`、`MpvPlayerEngine`、`LocalMediaSourceResolver`、`DefaultPlayerEngineFactory` 与 `PlayerRuntime`；Controller 只依赖注入的工厂和 Resolver，仍未接入 `Index.ets`、`EntryAbility` 或正式 `PlayerPage`。
- 控制器串行执行 open、play、pause、seek、speed、stop、engine switch 和 release。命令失败会拒绝 Promise 并发布归一化 error 状态，不自动创建或切换到其他引擎。
- `scripts/verify-player-contract.mjs` 提供静态契约检查，覆盖双引擎、显式重试、MPV 配置和 HDR/Dolby unknown 边界。新增 ETS 文件已通过 API 26 ArkTS 编译检查，最终应用 HAP 已签名构建。
- 为使 Hvigor 编译图包含未接线模块，验证期间曾短暂从 `EntryAbility` 导入 `PlayerController`，没有创建控制器或触发播放；编译完成后已移除导入。最终源码仍未把架构接入页面或 Ability。
- 2026-09-14 的骨架阶段签名 HAP（37,953,360 bytes，SHA-256 `C0581B49D490265126D2CA5BAF9C2ADA3A742E29B08E5EB271F0BCA8EF91837F`）仅作为历史记录保留；T5 最新构建产物与验证边界见 `docs/design/t5-player-engine-adapters.md`。

## 模型与单位

`MediaItem` 是可持久化的纯业务标识，包含 id、URI、标题和可选的毫秒时长。它不保存 FD。

`OpenedMediaSource` 是单次引擎打开的只读输入租约。它引用 MediaItem，可选包含 FD、byte offset、byte length，并以 `closeFd` 明确关闭责任。`closeFd=true` 时，调用 `PlayerEngine.open(source)` 即把 FD 责任转给 Engine；Engine 必须在正常 release 和 open 失败清理路径关闭它。`closeFd=false` 时，Resolver 保留责任，控制器必须在 Engine 完成 release 后调用 Resolver 的幂等 `release(source)`。没有 FD 的 URI 输入仍可使用该模型。

seek 位置、播放位置和时长使用毫秒；FD offset/length 使用字节；播放速度使用正数倍率，`1.0` 表示正常速度。时间必须是有限非负值；seek 超过已知时长时由控制器限制到时长，时长未知时不猜测上限。

输入 `MediaPlaybackInfo` 与实际 `PlaybackOutputInfo` 是不同只读结构。HDR/Dolby profile、解码器、硬件解码状态、色彩映射、passthrough 和 Atmos 对象渲染均以 `unknown` 初始化；只有 Engine 从其公开接口读取到值后才可覆盖。显示能力、输入 metadata 或普通 PCM 出声不被推断为活动 Surface 信号或 Dolby 输出结论。

## Engine 与 Resolver 契约

`PlayerEngine` 只定义 open、play、pause、seek、setSpeed、stop、状态订阅和 release。`open` 不自动开始播放；状态订阅应立即提供当前引擎状态；回调时间单位固定为毫秒。Engine 的 `release()` 必须幂等，关闭其拥有的 FD，并在失败的 open 后清理 Engine 所持资源。

Resolver 每次 open 和显式引擎切换都必须返回新的 source lease。当前 `LocalMediaSourceResolver` 使用 picker URI 创建新的 FD，并把 `closeFd=false` 的关闭责任保留给 Resolver；切换顺序是先递增 generation 并解除旧订阅、释放旧 Engine 和 resolver-owned source，再按请求的目标 Engine 重新 resolve 同一 MediaItem；旧 FD 不跨 Engine 复用。Resolver 若在构造 source 前失败，必须自行清理部分创建的资源。`closeFd=true` 仅允许同时提供 source 的 `close()` 回调，具体 Engine 在 release/失败清理路径调用该回调。

错误状态只描述本次命令或 Engine 报告的失败。控制器不基于异常创建另一个 Engine；只有调用方明确调用 `switchEngine(engineId)` 才执行切换。AVPlayer 错误发布受控的 `use-mpv-retry` 恢复动作，表示 UI 可以提供“使用 MPV 重试”，不表示控制器已自动 fallback；open/switch 的失败会发布 error 并拒绝命令，原始异常文本不会放入公开状态。

## T5 适配器边界

`AvPlayerEngine`：使用 MediaKit `AVPlayer` 的 `fdSrc`/URI、`surfaceId`、`prepare`、`play`、`pause`、`seek`、`setPlaybackRate`、`stop` 和 `release`。`open` 在 `prepared` 后完成，但不自动播放。输入事实从短生命周期的系统 metadata 读取；只有明确的 `hdr-vivid` 才写入 `hdrType`，`none` 转为 `unknown`。AVPlayer 的解码器、硬解、色彩输出、Dolby Vision/Atmos 和 passthrough 均不作静态推断。

`MpvPlayerEngine`：组合 `mpv-arkts@1.0.0` 的 `Player`，暴露 `getSurfaceController()` 供后续 UI 绑定 XComponent；固定 `vo=gpu-next`、`gpuContext=ohos`、`hwdec=true`，在 `FILE_LOADED` 后完成 open，从 `hwdec-current`、`video-out-params/*` 和 `audio-out-params/*` 读取当前公开输出事实。它不检查文件名/扩展名，不识别或宣称未验证的 Dolby profile，不启用历史 native 栈。

这些适配器只完成代码和契约层接入。真实视频、Surface 创建/销毁、跨引擎 FD 关闭、AVPlayer 失败后手动 MPV 重试和 HDR/Dolby 能力仍需独立真机批次；详见 `docs/design/t5-player-engine-adapters.md`。

## PlayerController 生命周期边界

所有公开生命周期命令共享一个 promise 队列，前序命令失败不会阻断后续排队命令。每次 open、switch、stop、release 都推进 generation；Engine 订阅捕获创建时的 generation，旧 generation 回调直接丢弃。状态快照与事实接口只读，状态更新以新快照发布。

显式切换会尝试恢复位置、播放/暂停状态和当前速度；这只定义控制器逻辑，不证明任一 Engine 实际支持该操作。重复调用 controller `release()` 返回同一 Promise，Engine release 不会被重复调用。

## 验证与后续接入条件

静态契约脚本核对 FD 所有权模型、输入/输出分离与 unknown 默认值、Engine 命令契约、命令串行化、重复 release、过期 generation 回调丢弃、切换时重新 resolve source、失败不静默换引擎，以及页面/具体 Engine 隔离。API 26 ArkTS 编译、HAP 打包和签名通过；编译告警来自已有 mpv-arkts 声明及原 P0 文件。编译只验证类型与平台语法，不代表运行时生命周期已经验证。设备当前离线，因此未安装或启动。

后续接入至少要求：P0.1 完成设备上的启动、音画、同媒体重选和 5 次生命周期验收；P0.5 在此之后完成对应 HDR/Dolby 实播取证；分别实现并测试具体 Engine 与真实 Resolver 的 FD 成功/失败释放语义；再由单独任务设计页面接线。当前 P0.1 和 P0.5 结论保持原状，均不得因本架构骨架通过编译而改为通过。
