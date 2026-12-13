# P0 技术基线与直接 mpv-arkts 验证

更新日期：2026-09-14。本文只覆盖 P0；不表示已经通过设备验收。

## 范围与依赖

- 单 Stage Module、平板设备类型，使用 HarmonyOS `26.0.0` SDK 编译并设为目标 SDK。构建和工具链只使用 API 26 SDK；本机不安装或依赖单独的 API 24 SDK。设备报告的 API level 24 与工程兼容版本元数据 `6.1.1(24)` 用于描述运行兼容范围，不是另一个 SDK 工具链版本。
- Hvigor 配置使用 modelVersion `26.0.0`；本机 Hvigor 为 `6.26.4`，`@ohos/hvigor-ohos-plugin@6.26.4` 声明在根 `oh-package.json5` 的 `devDependencies`，Hvigor 配置自身不声明依赖。
- `entry/oh-package.json5` 直接依赖 `@mpv-ohos/mpv-arkts@1.0.0`，并已由 OHPM 安装进本地依赖目录。没有从旧项目复制上游源码、native 构建树、缓存、签名资料或凭据。
- 权限清单为空；不含 `INTERNET`、API 26 `FolderSelection`、网络播放、设置、历史记录或完整首页。
- 上游说明该库只支持 `arm64-v8a`；PoC 使用公开的 Player/XComponent controller、Surface callbacks、播放/Seek/状态流及同步 `destroy()` 接口。MPV `PlayerConfig.hwdec` 显式设为 `true`；PoC 通过 `hwdec-current` 属性读取当前实际解码器。[mpv-arkts README](https://github.com/mpv-ohos/mpv-arkts/blob/main/mpv/README.md) · [Player](https://github.com/mpv-ohos/mpv-arkts/blob/main/mpv/src/main/ets/Player.ets) · [PlayerConfig](https://github.com/mpv-ohos/mpv-arkts/blob/main/mpv/src/main/ets/models/PlayerConfig.ets)

## FD 所有权

`DocumentViewPicker` 返回 URI 后，`openPickedMediaSource()` 以只读方式打开一个 FD，并读取其长度；不复制文件，不保留 fd 到持久化状态。

- `OpenedMediaSource` 创建方把 `closeFd` 责任转交当前播放引擎。
- AVPlayer 使用 `fdSrc { fd, offset, length }`；释放时先解绑回调、reset/release，再由单一 `finally` 幂等关闭 FD。
- MPV 使用上游 libmpv 支持的 `fd://` 或 `slice://…@fd://…` 输入；当前播放 FD 在 `Player.destroy()` 后关闭，同一 Player 重开时的旧 FD 在 `END_FILE` 或新 `FILE_LOADED` 后关闭。
- AVPlayer 与 MPV 切换时先关闭旧会话，再从仍有效的 Picker URI 新开 FD，不跨引擎共用句柄。
- 打开过程失败、关闭按钮和页面销毁都经过幂等关闭路径。URI 失效时应重新通过 Picker 授权。

## 当前环境证据

| 项目 | 结果 | 证据边界 |
|---|---|---|
| 已连接设备 | API 24，HUAWEI MatePad Pro（MRDI-W10），`aarch64` | 只读 HDC 系统参数；未读取个人文件 |
| 设备 OS 字符串 | `MRDI-W10 6.1.0.135(SP9C00E125R7P4)` | API 为 24，但版本字符串与规划目标 `6.1.1` 不同 |
| 本机 SDK | `26.0.0` | 编译和目标均使用 API 26；较低系统版本通过兼容元数据及设备运行验证 |
| 构建工具 | DevEco Studio 工具安装于 `E:\Software\DevEco Studio`；OHPM `26.0.0.630`、Hvigor `6.26.4`、Node `v24.14.1` | 命令需通过绝对路径执行；当前不在 PATH |
| Java | DevEco 内置 JBR `25.0.2` | Hvigor daemon 启动时需继承 `JAVA_HOME` 和 PATH；仅在本次命令进程内设置 |
| 签名 | 已启用本机已保存的 HarmonyOS `default` 调试签名配置 | 默认 product 已绑定 `signingConfig=default`；仅确认引用文件存在，没有读取或记录私钥、密码等内容 |
| 设备连接 | HDC 设备 `59LYD26109200438`，API 24、HUAWEI MatePad Pro（MRDI-W10）、`aarch64` | 已安装 bundle `dev.xpalyer.localpoc`；系统报告 compatible API 24、target API 26、ABI `arm64-v8a` |
| HAP 产物 | `entry-default-signed.hap`，38,395,976 bytes | P0 launcher-skill 修复版 signed debug HAP；SHA-256 `780B9283FA5BEC1D7D4539188410B40910FB57B6BDB5E34CBB217E97C1FFD880` |

## P0 验收状态

“代码准备”只描述验证 harness 中的路径，不等于构建或真机通过。状态按“通过 / 失败 / 未测试”记录。

静态验证：**通过**。2026-09-14 已重跑 P0–P4 五项检查：`verify-p0-scope.mjs`、`verify-player-contract.mjs`（P1）、`verify-p2-scope.mjs`、`verify-p3-controls.mjs`、`verify-p4-tracks-subtitles.mjs`。P0 Index 的 SHA-256 保护基线仍为 `A9C8823E66333B7942C8CA01733567DAA0A885476633BB215055F15ABD837BA5`；P2/P3/P4 对已保护阶段文件的检查均通过，T0 基线保护仍通过。静态检查本身为只读；本次 launcher 修复的构建与安装结果见下文。API 26 是唯一使用的 SDK，较低设备兼容通过运行验证，不要求 API 24 SDK。

工具链与签名构建通过。旧版复测日志已确认重选时 Player/Surface 复用成功、视频输出及 `ohcodec` 正常；故障来自时间轴 Slider 回调，而不是 Surface 丢失或解码器配置。最新脱敏证据保留在 [p0.1-mpv-reselect-pid52103.log](../evidence/p0.1-mpv-reselect-pid52103.log)：session 8 首次加载在 2 秒快照推进到 1.67 秒；重选 attempt 2 只发生一次 `end-file`、`start-file`、`file-loaded`，并恢复到 `hwdec-current=ohcodec`、HEVC 1920×1080。之后约 51 秒内出现 1011 次 `timeline-seek-commit mode=drag target-seconds=0.00`，但一次 `timeline-seek-begin` 都没有；另有 68 次 `playback-restart`，MPV seek 汇总中的 suppressed no-op 合计 952。由此确定旧 End 分支把没有有效用户拖动的回调当作提交，连续跳回零秒。该日志没有 `Missing surface`，重选 attempt 2 也没有 engine-error 分类。

首轮重选故障确实来自新 MPV 会话缺少 Surface attach：会话 `12` 随后报告 `Missing surface pointer` 和 `Video: no video`；恢复会话 `16` 在 Surface attach 后以 `hwdec-current=ohcodec` 正常输出。复用 Player/Surface 的后续设备跟踪中，attempt 2 只出现一次 `start-file` / `file-loaded`，视频参数与硬解正常，但 app 每隔约 0.7 秒调用一次 `seek(0)`，产生 `PLAYBACK_RESTART` 并让位置停在起点。完整脱敏片段在 [p0.1-mpv-reselect-seek-loop-redacted.log](../evidence/p0.1-mpv-reselect-seek-loop-redacted.log)（893 行；扫描未发现 URI、本地路径或 FD 地址）。另一段恢复会话的节选保存在 [p0.1-mpv-reselect-session-redacted.log](../evidence/p0.1-mpv-reselect-session-redacted.log)，仅包含会话 16。

MPV 诊断通过 HiLog 标签 `XPlayerP0` 输出：每个选片 attempt 最多 300 条 MPV `Debug` 日志、播放器 session 与 attempt、播放状态、视频/音频参数与轨道、解码器、VO/GPU context、Native Surface attach/detach、`FILE_LOADED` / `VIDEO_RECONFIG` / `PLAYBACK_RESTART` / `END_FILE` 事件、帧率与丢帧计数，以及 Seek 操作。相同位置的 Seek 请求会被抑制并每 50 次汇总一次，避免重复 `seek(0)` 占满 HiLog 环形缓冲。应用会对 Picker URI、FD URI、常见本地路径和常见媒体扩展名做脱敏，不主动输出文件名或媒体内容。

P0.1 生命周期修复保持不变：MPV `open()` 仍等待 `onReady()` 确认 Surface attach；有效 Surface 上重选复用同一 Player/XComponent，旧 FD 延迟到 `END_FILE` 或新 `FILE_LOADED` 后关闭；切换引擎或 Surface 失效才释放并重建。Slider 状态机直接采用 ArkUI 的 `Begin` / `Moving` / `End` / `Click` 回调：Begin 建立一次性手势 token，Moving 只更新预览，End 只在 Begin 后提交一次，Click 独立提交一次，孤立 End 忽略。Down/Up/Cancel 只记录诊断，不再作为 Begin 的前置条件。用户复测确认初次播放和重选后都能操作进度条；日志也解释了旧门控失效原因：`Begin` 比 `Touch Down` 早约 1 ms。未改动 `vo`、`gpuContext`、`hwdec`，也未改 Player/Surface 复用策略。

时间轴状态机包的 API 26 构建已在设备重测。MPV 初次加载和重选后的内部时长均为 `1371.04` 秒，位置持续前进，重选 attempt 2 的 Surface 与 `ohcodec` 正常。修复包事件顺序证据显示 `timeline-seek-begin` 早于 `timeline-touch type=down` 约 1 ms；旧实现要求 Down 先到，因而拒绝 Begin。当前版本采用 Slider 自身模式后，设备日志记录 9 次 Begin、9 次提交，其中 MPV 6 次 Seek（初次与重选各 3 次），0 次忽略 End；用户确认初次和重选后进度条均可操作。最终脱敏日志：[p0.1-slider-final-acceptance-redacted.log](../evidence/p0.1-slider-final-acceptance-redacted.log)。这 9 个提交在 Slider 回调中均标记为 `track-click`，但用户已确认拖动操作可用。API 26 静态检查、签名构建、覆盖安装与启动均通过（PID `11204`）。

构建记录：

```text
& 'E:\Software\DevEco Studio\tools\hvigor\bin\hvigorw.bat' tasks --stacktrace
结果：BUILD SUCCESSFUL，列出 assembleApp / PackageApp / SignApp 等任务。

& 'E:\Software\DevEco Studio\tools\hvigor\bin\hvigorw.bat' assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --no-daemon --no-parallel --stacktrace
环境：DEVECO_SDK_HOME=E:\Software\DevEco Studio\sdk
      JAVA_HOME=E:\Software\DevEco Studio\jbr
结果：BUILD SUCCESSFUL；ArkTS 类型检查与 SignHap 通过，生成 signed HAP。该次构建使用 `--no-daemon --no-parallel`，避免本机 daemon 初始化阻塞。

& 'E:\Software\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe' install -r 'F:\Program\Xpalyer_ohos\entry\build\default\outputs\default\entry-default-signed.hap'
结果：install bundle successfully。

& 'E:\Software\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe' shell aa start -b dev.xpalyer.localpoc -a EntryAbility
本轮时间轴状态机包：`install bundle successfully`、`start ability successfully`。进程 PID `1825`，`EntryAbility` 前台；约 15 秒无用户操作预检中没有任何 `XPlayerP0` 输出。HAP 大小 `38,399,436` bytes，SHA-256 `BC3F1063010A852CD700E0C9F30FFBCC17E09FC4BFEC95BAE1C57C5D899C0531`。预检记录见 [p0.1-timeline-idle-preflight.txt](../evidence/p0.1-timeline-idle-preflight.txt)。
```

当前 P0.1 时间轴状态机修复包已由 HDC `install -r` 覆盖安装并启动。设备在线，`EntryAbility` 位于前台，没有观察到系统设置跳转。静置预检约 15 秒：没有 `timeline-seek-commit`、`mpv-seek` 或 `playback-restart`；由于无媒体被打开，`XPlayerP0` 标签没有输出。预检记录：[p0.1-timeline-idle-preflight.txt](../evidence/p0.1-timeline-idle-preflight.txt)。

OHPM 记录：根目录 `& 'E:\Software\DevEco Studio\tools\ohpm\bin\ohpm.bat' install` 因仓库对 `@ohos/hvigor-ohos-plugin@6.26.4` 返回 404 而失败；`entry` 目录下显式执行 `& 'E:\Software\DevEco Studio\tools\ohpm\bin\ohpm.bat' install '@mpv-ohos/mpv-arkts@1.0.0' --no-install_all --no-save` 成功。第一次安装尝试的用户缓存写入遭沙箱 `EPERM`，使用授权的提升权限重试后成功。构建仍有非阻断依赖安装告警和上游 `.d.ets` 严格类型告警；ArkTS 编译结果为通过。

| 验收项 | 代码准备 | 设备/构建状态 | 结果 |
|---|---|---|---|
| API 26 编译/目标、低版本设备兼容的单 Module 工程 | 使用 API 26 SDK 编译/目标；不依赖单独 API 24 SDK | 设备报告 API level 24；API 26 HAP 覆盖安装并启动成功 | 在 API 24 设备上继续做兼容验证 |
| Hvigor 任务发现 | 使用 Hvigor `6.26.4` | 通过 | 命令通过绝对路径及 SDK 环境变量运行 |
| OHPM 直接依赖 | `@mpv-ohos/mpv-arkts@1.0.0` 已安装并进入 HAP | 通过 | 根项目 OHPM 安装因 Hvigor 插件仓库 404 失败；显式模块依赖安装成功 |
| Debug HAP 构建 | ArkTS/资源/打包及 SignHap 任务已执行 | P0 launcher-skill 修复构建通过；38,395,976 bytes；SHA-256 `780B9283FA5BEC1D7D4539188410B40910FB57B6BDB5E34CBB217E97C1FFD880` | Hvigor API 26 compile/sign success；保留既有非阻断依赖与上游 `.d.ets` 告警 |
| HAP 安装与启动 | 已安装 P0 launcher-skill 修复版 | API 24 设备 `59LYD26109200438` 执行 `install -r` 成功，未卸载/清数据；实际桌面点击后 EntryAbility 前台，PID 9564 | 用户确认进入播放器，不再打开系统应用信息页 |
| EntryAbility 桌面入口 | EntryAbility 添加 `ohos.want.action.home` + `entity.system.home` skill | BM dump 已显示两个过滤值，但派生字段 `isLauncherAbility` 仍为 `false`；用户手动点击桌面图标后确认播放器正常进入，`aa dump` 显示 EntryAbility 前台 | 真机入口功能通过；不把 BM 派生字段 false 写成 true |
| `DocumentViewPicker` 打开视频 | 已实现只读 URI 选择 | 用户确认已选择本地视频并开始播放 | Picker 选片路径已实测；不记录媒体名称、URI 或路径 |
| 本地视频实际播放 | 已实现 Picker 选片和自动打开当前引擎 | AVPlayer 播放中；用户称表现正常 | 音画通过用户观察；Seek 等交互待测 |
| AVPlayer 播放与 Surface | 已实现 FD 和 XComponent | 本轮切入 AVPlayer 后用户观察约 10 秒正常 | 用户观察通过；本轮播放器启动与 Surface 日志缺失 |
| AVPlayer ↔ MPV 引擎切换 | 关闭旧会话后由 Picker URI 为新引擎打开独立 FD | 用户观察两引擎各播放约 10 秒正常；补充实时事件看到 MPV session24 release/detach，随后 generation27 MPV file-loaded、video-reconfig 和 position 前进 | MPV 恢复有内部证据；AVPlayer session-start/release、跨引擎 FD close、generation27 native attach 仍未证实 |
| mpv-arkts 播放与 Surface | 同一 MPV Player/Surface 原位打开后续媒体；首次 `open()` 等待 attach | 本轮连续重开 attempt 4–8 均完成 `end-file` / `start-file` / `file-loaded`；Surface 保持 attached，未见 Missing surface 或 engine-error | 同一 session 连续重开五次，内部生命周期与输出恢复通过 |
| FD / offset / length / closeFd | 已实现幂等 close 及按引擎重开 | 五次同引擎重开确认 END_FILE 后旧 FD close；本轮补充只有 session24 release-request，无 FD close 记录 | 本轮跨引擎的 FD 所有权和关闭时序未证实；不从肉眼播放结果推断 |
| Seek | 两引擎接口已接入；Slider Begin/Click 驱动单次提交；无 Begin 的 End 被忽略 | 连续重开期间 11 次 `timeline-seek-begin`、11 次 commit、11 次 MPV seek；均未抑制 | 一次 commit 标为 drag，十次标为 track-click；此前 Slider 手势验收记录不变 |
| MPV 硬件解码 | `hwdec=true` 并可读 `hwdec-current` | 五轮重开稳定快照均为 `ohcodec` / `gpu-next`，HEVC 3840×2160，格式 `p010` | 同轮有极短的 `display=0x0` 状态采样，数毫秒内恢复完整输出参数；该采样不能证明实际黑屏 |
| MPV 诊断日志 | HiLog `XPlayerP0` 标签；session/attempt、MPV Debug、播放状态/轨道/Surface 快照与 Seek 降噪 | 重开证据：[p0.1-mpv-five-reopens-redacted.log](../evidence/p0.1-mpv-five-reopens-redacted.log)；切换/桌面证据：[p0.1-engine-switch-background-redacted.log](../evidence/p0.1-engine-switch-background-redacted.log)；实时恢复摘要：[p0.1-live-mpv-recovery-summary.txt](../evidence/p0.1-live-mpv-recovery-summary.txt)；旋转证据：[p0.1-rotation-surface-redacted.log](../evidence/p0.1-rotation-surface-redacted.log) | 文件无 URI、媒体路径、媒体名或 FD 地址；实时恢复摘要包含 2 条 `cplayer` verbose `category=engine-error`，但后续 file-loaded/position 证明继续恢复，不能单独判失败 |
| T3 格式：MP4 / H.264 + AAC | 同一 MP4 经 Picker 分别由 AVPlayer 与 MPV 播放 | 用户确认 AVPlayer 正常；切换 MPV 后画面和声音正常。AVPlayer 输入元数据为 H.264/AAC；MPV 轨道为 H.264/AAC，1920×1080、23.976fps、`hwdec-current=ohcodec`、丢帧为 0 | **两引擎播放通过**。AVPlayer 输出解码路径 unknown，不推断硬解状态；MPV 与两引擎观察记录：[p0-t3-mp4-h264-redacted.log](../evidence/p0-t3-mp4-h264-redacted.log) |
| MKV + ASS | 由 MPV 打开 picker FD | 未测试 | 未提供测试媒体，尚未打开媒体 |
| AVPlayer 错误后 MPV 重试 | 明确按钮；不自动切换 | 未测试 | 需播放 AVPlayer 不支持的媒体 |
| 连续 5 次同文件重开 | 已提供“重开”操作 | 用户完成；HiLog 对应 attempt 4–8 | 通过：同一 session 和 Surface；每轮 FD 仅在 `END_FILE` 关闭一次，duration 与硬解输出恢复 |
| 横竖屏 | Ability 方向设为 unspecified | 用户确认首次旋转及旋转恢复均正常；19:23:32 初始快照为 PID 11204 / session 27 / attempt 1、position 37.12、ohcodec/gpu-next；随后 Surface 尺寸变化 2 次 | 用户观察通过；日志证明同一 session 的 Surface resize，没有 detach/reattach 或新 session |
| 后台→前台 | 保留当前会话和 Surface | 用户观察返回后播放正常；WMS/AbilityUsage 记录 OUT→IN；补充实时证据记录旧 session24 release/detach，generation27 file-loaded 后 position 从 1.58 前进到 7.55 | 系统生命周期、用户观察及 MPV 新会话恢复通过；generation27 的 native attach 计数和 FD close 仍未证实 |
| Surface 重建 | MPV 使用上游 `PlayerSurface` | 本次旋转没有触发 detach/reattach；此前关闭→重开有 session24 detach 和 generation27 file-loaded，但未提供新 session native-attach 计数 | 独立 Surface 销毁/重建及重新 attach 仍未证实 |

### 连续五次 MPV 重开日志分析

2026-09-14 在设备上连续重选同一媒体五次，HiLog 对应 session 6 的 attempt 4–8。每轮都复用 attached Surface，文件长度记录相同；事件链各出现一次 `end-file`、旧 FD 关闭（`count=1`）、`start-file` 和 `file-loaded`。每轮 duration 都恢复为 `9382.40` 秒，`slider-enabled=true`。重开区间内共记录 11 次 Slider Begin、11 次 commit 和 11 次 MPV seek，均为有效目标（`suppressed-noop=0`）；其中一次模式记为 `drag`，十次为 `track-click`。

每轮稳定快照均恢复 `playing=true`、`hwdec-current=ohcodec`、`current-vo=gpu-next` 和 HEVC 3840×2160 `ohcodec/p010` 视频输出，音频轨为 EAC3，解码输出为 48 kHz、5.1 声道。`videoDecoder` 属性仍为 `unknown`，但同一输出快照的 `hwdecCurrent` 与 `videoOutFormat` 都是 `ohcodec`，不能把 decoder 名称未知当作软件解码。attempt 5–8 的少数瞬时采样曾报告 `display=0x0` / `format=unknown`，但后续 1–7 ms 内恢复为 `3840x2160` / `ohcodec`；这是短时属性采样变化，不能单独证明屏幕实际黑屏。未发现 `Missing surface` 或 `engine-error`。每次重开均达到 300 条 MPV 详细日志上限，脱敏证据保留了结构化事件、输出快照及限流标记：[p0.1-mpv-five-reopens-redacted.log](../evidence/p0.1-mpv-five-reopens-redacted.log)。

### 双引擎切换与桌面往返（2026-09-14）

用户报告从 MPV 切到 AVPlayer、再切回 MPV，各等待约 10 秒确认正常；退出到桌面后返回也观察到播放正常。用户给出的基线为 `18:53:06.558`、PID `11204`。最初读取时 app/core HiLog 环形缓冲各为 512 KiB，最早保留的本应用相关事件为 `18:54:55.675`；旧缓冲中的两条 `XPlayerP0` 日志仅为 PID `11204` / session 24 的 `18:55:56.244` `pause` 与 `.277` `playing=false`，不足以判断切换链路。

补充的实时事件显示 `19:06:12` session24 收到一次 `release-request`，同时各有一次 `surface-view-disappear`、`native-detach-start`、`native-detach-complete`；`19:06:19` 出现 generation27 新 MPV 会话，`file-loaded` 1 次、`video-reconfig` 2 次。播放位置从约 2 秒时的 `1.58` 推进到约 8 秒时的 `7.55`，输出为 `ohcodec` / `gpu-next`、1920×1040、`p010`。`Missing surface`、Surface timeout、`mpv-stream-error`、`seek(0)` 均为 0。另有 2 条 cplayer verbose 日志被归类为 `category=engine-error`，但其后正常加载且位置前进，不足以单独判定失败。补充摘要未提供 AVPlayer 的 session-start/release、跨引擎 FD close 或 generation27 的 native-attach 计数，因此这些仍未证实。记录见 [p0.1-live-mpv-recovery-summary.txt](../evidence/p0.1-live-mpv-recovery-summary.txt)。

后台与前台转换有系统级证据：18:55:00.704 WMS 将 `EntryAbility` 从前台状态 1 改为后台状态 0；`.705` 记录 `requestSceneBackground isToDeskTop=true`，`.726` 为 AbilityUsage `OUT`，`.742` 为 `foreground=false`。18:55:02.996 WMS 状态从 0 回到 1；`.017` 请求恢复持久化场景，`.028` 为 `IN`，`.029` 为 `foreground=true`。返回后仍观察到同一 PID `11204`，且用户报告播放正常。补充实时记录提供了 MPV 旧会话释放/Surface detach 和新会话加载、position 前进的证据；但没有 generation27 的 native attach 计数，不能声称完整的 attach/detach 对已记录。旧窗口脱敏记录：[p0.1-engine-switch-background-redacted.log](../evidence/p0.1-engine-switch-background-redacted.log)，实时恢复摘要：[p0.1-live-mpv-recovery-summary.txt](../evidence/p0.1-live-mpv-recovery-summary.txt)。

### 横竖屏旋转复测（2026-09-14）

用户确认第一次旋转正常、旋转恢复正常。实时结构化摘要显示同一 PID `11204`、MPV session `27` / attempt `1`：19:23:32 快照 position `37.12`、`playing=true`、`ohcodec/gpu-next`、1920×1040 `p010`，decoder/VO dropped frames 均为 0；19:23:41 与 19:23:58 分别报告 Surface 尺寸 `1756×1494`、`2716×937`。整个旋转序列没有 detach/reattach、新 session、Missing surface、Surface timeout、`seek(0)` 或 `mpv-stream-error`。日志证明同一 session 收到两次 Surface resize；结合用户观察，旋转播放正常。这不等于独立 Surface 销毁/重建已覆盖。用户在 19:24:23 测试后暂停。脱敏记录：[p0.1-rotation-surface-redacted.log](../evidence/p0.1-rotation-surface-redacted.log)。

### 桌面启动入口修复（2026-09-14）

根因是 `entry/src/main/module.json5` 的 `EntryAbility` 没有 launcher skill。安装前 BM dump 显示 `isLauncherAbility=false`、`skills=[]`；桌面节点实际指向 `AppDetailAbility`，所以点击图标进入系统应用信息页。最小修复仅为 `EntryAbility` 添加 action `ohos.want.action.home` 和 entity `entity.system.home`；`mainElement`、`EntryAbility` 的 `loadContent('pages/Index')` 及播放器逻辑均保持不变。

P3/P4 静态保护原先对 `module.json5` 做精确 SHA-256 锁定；仅将这两处期望值更新到本次合法 manifest 内容的哈希 `C2D6FCD2F369F5545C8B03B52C46864515EFFB04145601AF6D8334BD39F2BA55`，未移除或放宽断言。构建使用 DevEco/Hvigor API 26 绝对路径和既有 `default` 签名，`assembleHap` 成功；产物 38,395,976 bytes，SHA-256 `780B9283FA5BEC1D7D4539188410B40910FB57B6BDB5E34CBB217E97C1FFD880`。设备 API 24 上 `install -r` 成功，没有卸载应用或清除数据。

安装后 BM dump 显示 `EntryAbility.skills` 已包含所需 action/entity，但派生字段 `isLauncherAbility` 仍为 `false`，不能据此伪称为 true。最终人工验证中，用户点击桌面图标后确认直接进入播放器；同一轮 `aa dump` 显示 mission `dev.xpalyer.localpoc:entry:EntryAbility` 前台、进程 PID `9564`。因此真机点击功能通过，BM 派生布尔值仍与实际入口表现不一致。此修复只完成 P0 启动入口，不计为 T3 格式或错误路径验收。

### T3 MP4 / H.264 双引擎验收（2026-09-14）

用户报告 MP4 在 AVPlayer 中播放正常，切换到 MPV 后也正常。实时日志中的 AVPlayer `media-input` 元数据为 H.264 (`video-avc`) 与 AAC (`audio-mp4a-latm`)，但 AVPlayer 输出解码路径为 unknown；不能据此判断其硬解或软解。MPV 轨道确认 H.264/AAC，视频输出为 1920×1080、23.976fps、`ohcodec` / `gpu-next`，decoder 与 VO 丢帧均为 0。两次位置快照之间用户进行了多次有效进度跳转，因此不把位置差解释为连续播放时长。脱敏摘要：[p0-t3-mp4-h264-redacted.log](../evidence/p0-t3-mp4-h264-redacted.log)。

## 下一步设备验收

T1 的用户可见验收（连续五次重开、桌面往返、双引擎播放观察）通过；MPV 关闭→重开及恢复位置也有实时事件证据。T2 的后台/前台和首次旋转及恢复的用户观察通过；旋转日志确认同一 Surface 两次 resize、没有 detach/reattach 或新 session。仍未证实的边界是跨引擎 FD close 时序，以及独立 Surface 销毁/重建后的 native attach；本次旋转只验证 resize。T3 格式矩阵首项 MP4/H.264 + AAC 已在 AVPlayer 与 MPV 通过用户播放观察；用户没有 MP4/H.265 样片，因此该项记为未测试而不是失败。其余 MKV、MKV + ASS 和 AVPlayer 错误后显式 MPV 重试按用户决定延期，当前直接进入 T4；AVPlayer 本次输出解码路径为 unknown。后续恢复 T3 或涉及销毁/重建的动作前应启动有限时长的 `XPlayerP0` / bundle 采集，避免 512 KiB 环形缓冲淘汰事件。此前时长正确但门控拦截 Begin 的证据留存在 [p0.1-duration-and-slider-redacted.log](../evidence/p0.1-duration-and-slider-redacted.log)。

若直接 mpv-arkts 稳定复现故障，先保留脱敏日志与复现步骤并尝试上层生命周期/Surface 处理；在设备复现和上层规避完成前，不扩展到旧自定义 native 栈。


