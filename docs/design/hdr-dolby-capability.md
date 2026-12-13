# P0.5 HDR、Dolby Vision 与 Dolby 音频能力探针

更新日期：2026-09-15。此文档记录 P0.5 准备情况、HLG/PQ10 候选的首轮实播筛查，以及最后一轮 MPV HDR10 诊断字段覆盖构建；目前证据不足以形成完整 HDR/Dolby 实机能力结论。

## 当前状态与边界

P0.1 的 Surface 重选与重复 `seek(0)` 修复版已在 API 24 设备上通过用户可见验收；P0.5 已完成首轮 HLG 样片的 AVPlayer/MPV 对比筛查，完整脱敏记录见 [T4-HLG10 首轮证据](../evidence/t4-hlg10-first-run-redacted.md)。当前连接设备为 `59LYD26109200438`（型号 `MRDI-W10`，系统 `6.1.0.135(SP9C00E125R7P4)`，API 24）。最后一轮诊断字段补丁覆盖安装的 HAP 为 38,404,671 bytes，SHA-256 `5FA1EB4AF4D12E0DDBFF457951075D8A06FD2C7AF622BEEE6EC3696572242BFE`；对应 `Index.ets` SHA-256 为 `A9C8823E66333B7942C8CA01733567DAA0A885476633BB215055F15ABD837BA5`。上一轮像素格式补丁 HAP（38,398,784 bytes，SHA-256 `B3C31C50A4F1E071206419EDDDE6C287F7261F13434D270975848B56F0E0FB41`）及此前已验收 HAP（38,395,976 bytes，SHA-256 `780B9283FA5BEC1D7D4539188410B40910FB57B6BDB5E34CBB217E97C1FFD880`）仅作历史记录；旧 `Index.ets` 基线 `E9F68ED779188C13AB514C464BBB13D226E75DFBF3C7A57248B249FFF1797ADA` 也仅作历史记录。

- HLG 与 PQ10 候选样片已有首轮结果：HLG 的 MPV 播放未触发 HDR（用户与 PQ10 对比后的观察）；PQ10 候选由 MPV 正常播放并报告 PQ 输入/输出，AVPlayer 仍无法播放。其余格式/引擎/输出设备组合仍为**未测试**。PQ10 的 profile/位深和完整 HDR10 静态 metadata 未知；MPV `activeDisplaySignal` 也仍为 `unknown`，系统切换为 HDR 是用户现场观察，不等同于设备输出读回或 Dolby 原生输出证据。
- 本轮不调整 `Player` / `PlayerSurface` 生命周期、Seek、VO/GPU context 或 `hwdec`；不启用旧 native 栈。
- 不实现 HDR 设置页、播放器架构、首页、历史记录、API 26 目录访问或 fallback。

### 当前设备静态能力基线

通过当前签名 HAP 的 `XPlayerP0` 日志读取设备能力（设备本地时间 2026-09-14 20:29:59，HDC 在线）：

```text
displayHdrCapabilities=video-hlg,video-hdr10,video-hdr-vivid
displayColorSpaceCapabilities=bt2020-hlg,bt2020-pq
windowColorSpace=default
activeSurfaceSignal=unknown
```

这只是 display 能力列表和 app Window 色彩空间设置。当前活动视频 Surface 信号、实际面板模式、当前片源的 HDR 输出和 Dolby 输出均未读到，必须保持 `unknown`；不得将能力列表写成正在播放 HDR、Dolby Vision 或 Atmos 的结论。

P0–P4 静态检查在当前源码上全部通过。MPV 日志报告 `hwdec-current=ohcodec` 及视频/音频输出参数；AVPlayer 当前 decoder/输出色彩读数保持 `unknown`。HLG 首轮用户观察为颜色无明显偏差、平板扬声器可听；用户当时无法辨别模式，后与 PQ10 实播对照后判断 HLG 未触发 HDR。PQ10 首轮用户观察为 MPV 播放和颜色正常、系统/显示模式明显切换至 HDR；应用日志的 `activeSurfaceSignal` 仍是 `unknown`。这些观察不证明 HLG/HDR10 完整元数据、原生输出或 Dolby 能力通过。

### T4 解码像素格式与 HDR10 元数据诊断补丁

补丁在 MPV 快照和 `media-input-facts` 中读取 `video-dec-params/{pixelformat,hw-pixelformat,average-bpp,min-luma,max-luma,max-cll,max-fall}`，并在 `engine-output-facts` 中读取 `video-target-params/{primaries,gamma,pixelformat}`；所有不支持的值保持 `unknown`，不从 `average-bpp` 或 `p010` 反推源位深。未改变 Surface、Seek、VO/GPU、`hwdec` 或播放时序。最后一轮已用 API 26 SDK 完成类型检查、打包、签名并覆盖安装到在线 API 24 设备。

补丁后的第二轮 MPV 实播已完成，脱敏日志见 [T4-PQ10 第二轮日志](../evidence/t4-pq10-second-run-redacted.log)。稳定快照记录 `videoCodec=hevc`、`videoDecodedPixelFormat=ohcodec`、`videoBitDepth=unknown`、`primaries=bt.2020`、`transfer=pq`、`matrix=bt.2020-ncl`，输出 `ohcodec / bt.2020 / pq / bt.2020-ncl`，`hwdecCurrent=ohcodec`、`vo=gpu-next`、`gpuContext=ohos`；播放位置由约 0.46 秒推进到 4.90 秒。`mpv-video` 另报 `hw-format=p010`，但这不是 `video-dec-params/pixelformat` 的明确位深 token，因此不足以确认源 10-bit 解码。未见 `Missing surface`、失败错误或实际 seek；用户观察为画面正常并触发 HDR，应用 `activeDisplaySignal` 仍为 `unknown`。

这轮证据仍不足以确认 10-bit 解码或完整 HDR10 链路；mastering display、MaxCLL、MaxFALL、Dolby Vision profile、面板原生信号及 AVPlayer 输出事实继续为 `unknown`。

第三轮、最终 PQ10 实播已完成，脱敏日志见 [T4-PQ10 第三轮日志](../evidence/t4-pq10-third-run-redacted.log)。稳定报告 `videoDecodedHwPixelFormat=p010`、`videoDecodedAverageBpp=24.000`，`videoDecodedMinLuma`、`videoDecodedMaxLuma`、`videoDecodedMaxCLL`、`videoDecodedMaxFALL` 均为 `0.000`；目标参数为 `videoTargetPrimaries=bt.2020`、`videoTargetTransfer=pq`、`videoTargetPixelFormat=fbo`。`videoBitDepth` 仍为 `unknown`。用户观察画面正常并确认 HDR 触发，MPV 播放位置约从 0.54 秒推进到 5.74 秒，未见 Surface/seek 回归。由此达到“至少一个引擎正确出画”的阶段验收，但不确认完整 HDR10、有效静态 metadata、10-bit 源位深、面板原生信号或 Dolby 输出；`activeDisplaySignal` 继续为 `unknown`。

PQ10/HDR10 同类诊断已关闭，不再追加字段。T4 下一格式只做一次许可明确的小体积 HDR Vivid 样片 AVPlayer/MPV 对照；若 HDR Vivid 或 Dolby 样片无法取得公开再分发授权，则记录阻断并进入 T5 保守路线评审。

## 输入媒体事实与播放输出事实

诊断日志刻意分成 `media-input-facts`、`engine-output-facts` 和 `device-output-capabilities`。它们回答不同问题，不能相互代替。

| 类别 | 字段 | 当前信息来源 | 能力边界 |
|---|---|---|---|
| 输入视频 | codec | `AVMetadataExtractor` 的 video track `codec_mime`；MPV 的选中 video track codec | 不记录容器名、轨道标题或媒体标识 |
| 输入视频 | profile、bit depth、pixel format、primaries、transfer、matrix | MPV `video-dec-params/{pixelformat,primaries,gamma,colormatrix}` 报告未施加覆盖的解码视频参数；仅对明确带位深后缀的像素格式 token 映射 `videoBitDepth`；ArkTS 系统 metadata 未声明 video profile/bit depth/这些色彩项 | 未由实际 API 明确给出的值为 `unknown`。解码像素格式只作为诊断事实，不等同于源 profile 或完整 HDR10 metadata |
| 输入视频 | HDR 类型、Dolby Vision profile | `AVMetadata.hdrType` 仅映射其明示的 `none` / `hdr-vivid`；其他检测不到 | 系统此字段不能区分 HDR10、HLG、Dolby Vision P5/P8/P7；DV profile 固定为 `unknown`，不会按文件名或 transfer 猜测 |
| 输入音频 | codec、声道数、采样率 | `AVMetadataExtractor` 的 audio track `codec_mime`、`channel_count`、`sample_rate`；MPV 选中 audio track codec | 系统 API 不给声道布局或 codec profile 时为 `unknown`。不读 track name/language |
| 输入音频 | profile、声道布局 | 当前公开轨道/metadata 接口没有可靠 profile/layout 字段 | 输出 `unknown`，不得将声道数当作布局或 Atmos 元数据 |
| MPV 输出 | decoder、`hwdec-current`、VO、GPU context、video/audio 输出标量参数 | `mpv-arkts` 的 `MpvLib.getPropertyString()` / `getProperty()` 查询 MPV 手册列明的子属性，如 `video-out-params/primaries`、`audio-out-params/channels`；`PlayerState` 提供解码后 video/audio 参数 | 这些是引擎/渲染后端报告，不证明系统合成器、面板或外接 sink 已按该格式发出信号。每个不支持或不安全的字段为 `unknown` |
| AVPlayer 输出 | 实际 decoder、硬解、输出色彩/采样格式、passthrough | 目标公开 ArkTS AVPlayer 声明未提供本诊断所需的当前 decoder/output-format readback | 对应字段均为 `unknown`；播放成功也不自动证明 HDR 原生输出、杜比 passthrough 或 Atmos 对象渲染 |
| 设备能力 | display `hdrFormats`、`colorSpaces` | API 24/26 SDK 的 `display.getDefaultDisplaySync()` | 是显示能力列表，不是当前视频信号状态 |
| 窗口/Surface 输出 | `getWindowColorSpace()`、active surface signal | 采集 Window 当前色彩空间；当前 XComponent/系统合成器的活动视频 signal 没有从已核接口得到 | Window 色彩空间不等于视频 Surface 实际输出；`activeSurfaceSignal` 保持 `unknown`，原生 HDR/DV 输出需外部证据与肉眼检查 |
| 音频输出设备 | 解码后格式、设备 sink、压缩直通、对象渲染 | MPV 可以报告引擎 audio output params；当前应用/系统接口没有形成端到端 Dolby 输出确认 | 平板扬声器/耳机可听与 PCM 出声需要用户听测；PCM 出声不能证明 E-AC-3 JOC/Atmos 或 TrueHD Atmos 对象渲染 |

`unknown` 表示“本次诊断所用公开接口没有给出该字段或安全解析失败”，不表示设备不支持，也不表示值为 SDR/软件解码/无 Atmos。

### 依赖与系统接口核对

- `@mpv-ohos/mpv-arkts@1.0.0` 的类型声明暴露 Player state/stream、video/audio params、track codec、property/command/event observer、播放和 surface lifecycle。`VideoParams` 公开 primaries、gamma、colormatrix、pixel format；`AudioParams` 公开解码参数 format、sample rate、channels。它未在 ArkTS model 中声明视频 profile、源位深、DV profile、音频 profile、Dolby passthrough 或对象渲染字段。
- 本工程 API 26 SDK 的 `AVMetadataExtractor` / `AVMetadata` 声明始于 API 11/12；metadata `tracks` 从 API 20 提供，轨道键包括 codec MIME、音频 channel count 和 sample rate。诊断只读取这些键及 `hdrType`，忽略 title、artist、location、customInfo 等内容字段。API 24 目标在 API 26 编译产物上仍需实机确认。
- SDK `HdrType` 只有 `AV_HDR_TYPE_NONE` 和 `AV_HDR_TYPE_VIVID`。官方 HDR Vivid 指南也只要求用此字段区分 HDR Vivid / none；它不是 HDR10、HLG 或 Dolby Vision 的通用分类器。
- SDK `display.Display` 提供 display 支持的 HDR format 和 color space 列表；`Window.getWindowColorSpace()` 提供 app Window 当前设置。两项都是能力/窗口信息，不是当前视频 surface 的实际 HDR signal 检测。
- `mpv-arkts` 在工程内固定为包版本 `1.0.0`，包 manifest 标为 MIT、compatible SDK 20；本工程 compile/target API 26、compatible API 24。该差距仍须以 API 24 真机结果为准，包本身的 MIT 声明也不能代替其预编译 libmpv/FFmpeg/native 闭包的逐组件许可证与发布义务审计。

## 诊断脱敏约束

- 日志只允许技术 token、数字和预定义类别。包含 URI/path 分隔符、FD 形式、已知媒体扩展名或不符合 allowlist 的 property 值会被抑制或变成 `unknown`。
- 不记录文件名、URI、真实路径、FD 值、track title/language、metadata title/location/customInfo、媒体字节、帧内容或音频内容；日志不上传。
- MPV 自由文本日志只用于本地归类为固定错误类别，原始 `entry.text` 和自由文本 error 不写入 HiLog；错误日志仅保留数字错误码或固定类别。
- 输入、引擎输出和设备能力日志均不含媒体 ID；不要用截图、日志中的 codec 或支持能力列表代替人工画面/声音观察。

## 小体积合法测试样片需求

单个文件优先 5–20 秒，720p/1080p、单音轨、无字幕；降低体积不能破坏 profile、10-bit、色彩 metadata、DV RPU/base/enhancement layer 或音频对象 metadata。每个实际取得的样片需要登记：来源 URL/发布方、具体许可及允许的测试用途、下载/生成日期、容器、codec/profile、bit depth、primaries/transfer/matrix、HDR/DV metadata、声道信息、文件大小、SHA-256、生成/验证工具版本。来源合法性或许可不清楚时不下载、不入库。

不得使用电影/电视剧片段、流媒体录屏、YouTube rip、torrent、网盘转载或来源不明的“演示片”。可先使用自制色条/灰阶/高光渐变等无版权图样生成 SDR/HDR 基础素材；生成端、编码器和 metadata 写入方式也需登记。Dolby Vision 与 Dolby 编码样片仅接受 Dolby/UWA 等权利方提供且许可范围允许本地互操作测试的材料。

### 样片来源登记

下表记录本轮核验后的候选与取得状态。2026-09-14 已从用户本机取得 DVB/EBU 官方 HLG10 候选，并仅复制到隔离 staging；项目文档只保留测试代号、大小和 hash，不记录用户目录。TS 包同步字节 `0x47` 在偏移 0、188、376 处出现，文件长度可被 188 整除，基本 transport stream 结构检查通过；这不证明视频 codec、profile、bit depth、primaries、transfer 或 matrix。设备端 MPV 报告 `hevc`、BT.2020、`bt.1886`，但 profile/bit depth 未知且 transfer 与 HLG 不符；不能据源站标签或文件名确认当前输入确为 HLG。样片仍是来源登记样片，不是长期交付资产。

| 测试项 | 样片事实要求 | 可审查的来源入口 | 许可/访问状态 | 本地登记 |
|---|---|---|---|---|
| SDR BT.709 对照 | H.264 或 HEVC 8-bit、BT.709/BT.1886；色条、灰阶、高光细节 | 自制图样；Blender Sintel 官方 CC-BY 3.0 版本仅作开放许可候选 | 自制图样无需外部影像许可；若用 Sintel，裁切/转码须保留署名与来源。当前不需要下载长片 | 未获取；无 hash |
| HDR10 / PQ10 候选 | HEVC Main10、BT.2020、PQ、静态 metadata | DVB 发布的 EBU HDR 原始序列：[PQ10 HEVC 8K/50 下载页](https://dvb.org/specifications/verification-validation/hevc-test-content/)；[下载端点](https://fetch.dvb.org/?filename=DVB_7680x4320_HEVC_50fps_PQ10.ts)，文件名 `DVB_7680x4320_HEVC_50fps_PQ10.ts` | 页面列明 35.7 MB，并说明 EBU 原始素材采用 CC BY 4.0，可改编/再分发但需署名。页面只确认 PQ10；实际完整 HDR10 静态 metadata 仍需码流核验 | 本地样片 `T4-PQ10-EBU-01` 与 staging 副本均为 37,517,844 bytes，SHA-256 `33773E7275B83976B0D9A19D3AED47AA0FEDB1280BA2019FE3DD344A05DA8D83`，两者一致；199,563 个 188-byte packet-start sync 字节均通过。用户确认实播的是所给 DVB 官方下载样片，设备日志长度 37,517,844 bytes 与 staging 候选一致，因此来源/样片对应关系已确认；设备端未采集 hash，不能描述为设备字节级或密码学同一性已证实。MPV 报告 `hevc`、BT.2020、PQ、BT.2020-ncl；profile/位深未知。用户报告 MPV 播放/颜色正常且观察到 HDR 模式切换、AVPlayer 无法播放；见 `T4-PQ10-R1` |
| HLG | HEVC Main10、BT.2020、HLG | DVB 发布的 EBU HLG 原始序列：[HLG10 HEVC 8K/50 下载页](https://dvb.org/specifications/verification-validation/hevc-test-content/)；[下载端点](https://fetch.dvb.org/?filename=DVB_7680x4320_HEVC_50fps_HLG10.ts)，文件名 `DVB_7680x4320_HEVC_50fps_HLG10.ts` | 页面标示 60.1 MB、8K/50，并说明 EBU 原始素材采用 CC BY 4.0，可改编/再分发但需署名。实际文件已取得；codec、profile、bit depth、primaries、transfer、matrix 仍待可靠解析，不按名称推断 | `T4-HLG10-EBU-01`；63,111,224 bytes；SHA-256 `B9EA646565751BB41CFC1F954172FDF5162C890D35AAC22238F536F6CF425300`；基础 TS 包同步检查通过 |
| HDR Vivid | HEVC 与 HDR Vivid metadata | UWA 官方 [技术资料 FAQ](https://theuwa.com/tech/faq_en.html) 列有 HDR Vivid 自测码流与元数据工具 | UWA 明确技术资料下载需要会员账号；目前没有可公开使用的再分发许可，也没有已授权会员凭据。需获得访问授权并核对随包条款后再取样 | 未获取；无 hash |
| Dolby Vision P5 | P5 单层、RPU/profile 可由独立媒体分析器确认 | Dolby 官方 [Browser Test Kit](https://ott.dolby.com/browser_test_kit/help_files/index.html) 的[测试指引](https://ott.dolby.com/browser_test_kit/help_files/topics/r_testing_guide.html)列出非 DRM MP4 文件及 [UHD_DoVi_24fps_Profiles.zip](https://ott.dolby.com/browser_test_kit/source_mp4s/UHD_DoVi_24fps_Profiles.zip) | 官方指引说明内容用于浏览器播放测试，但页面标注 © Dolby、未提供可供本地 HarmonyOS app 离线留存/转用的许可；样例 ZIP 在本次检索中返回 403。先向 Dolby 核实用途许可与访问，再验证 ZIP 内实际 profile | 未获取；无 hash |
| Dolby Vision P8.1 | HEVC HDR10-compatible base layer + P8.1 RPU | 同上：Dolby Browser Test Kit 的 profile ZIP 是官方候选 | 不按文件名推定 profile；需先获准访问并逐流核验 profile、BL、RPU 和 HDR10 metadata | 未获取；无 hash |
| Dolby Vision P7 MEL | base layer、RPU、MEL 标志 | Dolby 授权测试素材；Browser Test Kit ZIP 的公开文档未列出每个内部 profile | 需权利方确认本地测试许可，且逐流验证 MEL；不能仅凭 ZIP 或文件名登记 | 未获取；无 hash |
| Dolby Vision P7 FEL | base layer、RPU、FEL enhancement layer | Dolby 授权测试素材；Browser Test Kit ZIP 的公开文档未列出每个内部 profile | 需权利方确认本地测试许可，且逐流验证 FEL；不从商业影片抽取 | 未获取；无 hash |
| AC-3 | AC-3 2.0 与 5.1，短 PCM 对照音 | Dolby 授权开发/测试材料 | Dolby 官方说明其 Dolby 技术测试/实现工具随技术许可交付；目前未找到许可明确的公开独立样片。自编码方案还需另行核对编码器许可与专利条件 | 未获取；无 hash |
| E-AC-3 | E-AC-3 5.1 | Dolby Digital Plus 授权测试材料 | 未找到允许本地互操作测试的公开独立样片；需获授权或使用明确获准的用户自有素材 | 未获取；无 hash |
| E-AC-3 JOC | E-AC-3 JOC/Atmos metadata 与明确声道/bed 说明 | Dolby 授权测试素材 | 普通 E-AC-3 5.1 不等于 JOC；目前没有核验到可公开再用的 JOC 样片 | 未获取；无 hash |
| TrueHD | TrueHD 5.1 / 7.1，短测试音 | Dolby TrueHD 授权测试材料 | 没有许可明确的公开样片；不从商业蓝光影片抽取 | 未获取；无 hash |
| TrueHD Atmos | TrueHD + Atmos metadata/object test case | Dolby / 设备合作方授权测试素材 | 普通 TrueHD PCM 出声不证明 Atmos；需要包含对象元数据且测试用途获准的样片 | 未获取；无 hash |

登记实际文件时只将 SHA-256、文件大小和人工分配的样片代号写入项目文档；不记录用户原始文件名或路径。可先由用户在本地选片并口头确认许可，不要求上传样片。

## 判定规则

每条证据记录分别填写“打开、画面、声音、颜色/映射、硬解/解码器、输出路径、主观观察、证据 ID”。以下状态不可互相替代：

| 状态 | 判定条件 |
|---|---|
| 未测试 | 没有按指定格式、引擎和输出设备执行本项测试；这是当前矩阵的默认状态 |
| 无法打开 | 引擎未能加载媒体或到达可播放状态；保留脱敏错误类别/错误码，不推断为 codec 不支持，除非日志能确认 |
| 有声无画 | 人工确认声音持续可听，但视频没有可见画面；MPV state 或文件加载事件本身不算画面证据 |
| 有画无声 | 人工确认画面存在，但选定音轨不可听；未选择音轨/静音/系统音量状态需单独排除 |
| 色彩错误 | 人工观察到灰白、偏紫、偏绿、过暗、裁切或高光/暗部明显错误；单张截图不能单独证明 HDR 正常或异常 |
| 正常映射 | 画面/声音均可用，人工观察符合已登记对照，且输入事实与引擎映射参数相互一致；记录实际映射到 SDR、HDR10/PQ 或其他明确目标 |
| 原生输出未证实 | 输入检测到 HDR/DV/Atmos 元数据，但没有 surface/display 信号、外部 AVR 状态或可验证 sink evidence。它不是通过状态；PCM 可听也不能证明 Atmos 对象输出 |

Dolby Vision 经过 MPV/libplacebo 映射后颜色正确，可记录为“正常映射”，不得改写为“原生 Dolby Vision 输出”。DV P7 MEL/FEL 要分开记录；P7 base layer 可看不代表 enhancement layer 已处理。对 Atmos/JOC，要分别记录输入元数据、MPV/系统输出参数和接收设备可观测状态；拿不到的项一律 `unknown`。

### 首轮 HLG 样片实播记录

样片 `T4-HLG10-EBU-01` 在 API 24 设备上完成首轮 AVPlayer/MPV 对比，证据 ID 为 `T4-HLG10-EBU-01-R1`；用户已结束本轮检测。用户观察为 AVPlayer 无法播放、MPV 正常播放且 MPV `hwdec-current=ohcodec`；MPV 画面颜色无明显偏差、平板扬声器可听。MPV 报告的输入 transfer 为 `bt.1886`，profile 与 bit depth 均为 `unknown`。首轮当时用户无法分辨显示模式；用户后续与 PQ10 实播对照后观察判断 HLG 播放未触发 HDR。此结论只记录这次 HLG 样片的播放表现，不代表设备不支持 HLG，也不能登记为正常 HDR 映射。脱敏日志不包含样片文件名、路径、URI 或 FD。

### 首轮 PQ10 候选实播记录

用户已完成 PQ10 候选实播。用户确认实播的是所给 DVB 官方下载样片，且仅 MPV 播放正常、颜色正常，并观察到系统/显示模式明显切换至 HDR；同一样片 AVPlayer 仍无法播放。日志支持 MPV 输入为 `hevc`、`bt.2020 / pq / bt.2020-ncl`，分辨率 7680×4320、估计 50 fps，引擎输出报告 `ohcodec` 与 PQ，稳定快照显示播放位置推进；profile、pixel format、位深、mastering display、MaxCLL/MaxFALL 仍为 `unknown`。音频输入为 `aac_latm`，输入声道/采样率未知；MPV 输出为 float/stereo/48 kHz。AVPlayer 仅有媒体会话开始和输入 metadata，失败原因及输出事实未知。两引擎日志中的 `activeSurfaceSignal=unknown`、`windowColorSpace=default`；系统/显示模式切换是用户现场观察，未从系统 API/服务日志取得独立读回。本地 PQ10 候选与 staging 副本的大小/hash 一致，且 TS packet-start sync 检查通过；设备日志长度 37,517,844 bytes 与 staging 候选一致，来源/样片对应关系已由用户确认，但设备端未计算 SHA-256，不能描述为设备字节级或密码学同一性已证实，也不能据此认定完整 HDR10 静态 metadata 已验证。详见 [T4-PQ10 首轮脱敏证据](../evidence/t4-pq10-first-run-redacted.md) 与 staging 的署名记录。

## 格式 × 引擎 × 输出设备证据矩阵

列定义：

- **平板 SDR + 扬声器**：主屏设为 SDR/默认模式，使用内置扬声器；音频样片记录可听性，视频样片记录画面与映射。
- **平板 HDR + 扬声器**：只有设备/系统实际提供 HDR 模式时才填写；否则记“无法测试该输出模式”，不要标成不支持。
- **平板屏幕 + 有线耳机**：记录内屏画面与耳机可听性；若没有耳机则记“未提供设备”。
- **外接 HDR + AVR/音频设备**：可选增强项；需记设备型号/输入输出模式，但不记录用户身份。没有设备时保留“未测试”。

每格按 `状态｜证据 ID` 填写。AVPlayer 与 MPV 行必须使用同一合法样片。遇到多条硬件/输出模式结果时拆成独立证据记录，不覆盖旧记录。

| 格式 | 引擎 | 平板 SDR + 扬声器 | 平板 HDR + 扬声器 | 平板屏幕 + 有线耳机 | 外接 HDR + AVR/音频设备 |
|---|---|---|---|---|---|
| HDR10 / PQ10 候选 | AVPlayer | 未测试｜— | 无法播放（用户观察；有效播放/输出未发生）｜T4-PQ10-R1 | 未测试｜— | 未测试｜— |
| HDR10 / PQ10 候选 | MPV | 未测试｜— | 播放及颜色正常、用户观察到系统/显示模式切换至 HDR；声音未确认，日志输入/输出 PQ、`hwdec=ohcodec`，`activeSurfaceSignal=unknown`｜T4-PQ10-R1 | 未测试｜— | 未测试｜— |
| HLG 候选样片 | AVPlayer | 模式无法分辨；无法播放（用户观察；原因未隔离）｜T4-HLG10-EBU-01-R1 | 未测试｜— | 未测试｜— | 未测试｜— |
| HLG 候选样片 | MPV | 首轮模式当时无法分辨；用户对照 PQ10 后判断未触发 HDR（仅此样片观察）；播放可进行，颜色无明显偏差、扬声器可听；`hwdec=ohcodec`；原生输出未证实｜T4-HLG10-EBU-01-R1 | 未测试｜— | 未测试｜— | 未测试｜— |
| HDR Vivid | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| HDR Vivid | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| Dolby Vision P5 | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| Dolby Vision P5 | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| Dolby Vision P8.1 | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| Dolby Vision P8.1 | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| Dolby Vision P7 MEL | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| Dolby Vision P7 MEL | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| Dolby Vision P7 FEL | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| Dolby Vision P7 FEL | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| AC-3 | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| AC-3 | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| E-AC-3 | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| E-AC-3 | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| E-AC-3 JOC | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| E-AC-3 JOC | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| TrueHD | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| TrueHD | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| TrueHD Atmos | AVPlayer | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |
| TrueHD Atmos | MPV | 未测试｜— | 未测试｜— | 未测试｜— | 未测试｜— |

播放设备模式不可用时，在证据登记中标记“无法测试该输出模式”，不要改矩阵默认状态为格式不支持。每次更新矩阵还需新增以下证据字段：样片代号/hash、设备型号与 API/OS、引擎包版本、编译参数、`hwdec-current`、VO/GPU context、视频/音频输出参数、开播/首画/可听结果、人工色彩结论、当前显示能力、原生输出证据或 `unknown`。

## 后续最小实机清单

P0.1 已通过。样片 `T4-HLG10-EBU-01` 已在设备端通过文件选择器完成两引擎首轮筛查；HDC shell 无权创建共享 Download 子目录，但本轮没有通过 HDC 推送设备样片。当前 `Index.ets` 的 `fileSuffixFilters` 明列 `.ts`。不要因硬解为 `no` 单独判定失败；若基础播放/生命周期回归，回到 P0.1 排障，并保留 Surface/Seek/VO/GPU/hwdec 变量不变。

1. HLG10 首轮检测已结束，PQ10 首轮也已完成 MPV 播放筛查。PQ10 官方候选已登记于隔离 staging，源文件与副本的大小/hash 一致且 TS 包同步检查通过；用户已确认设备实播就是所给 DVB 官方下载样片，且设备日志长度与 staging 候选一致。设备端未计算 SHA-256，不能把该对应关系写成设备字节级或密码学同一性证明。后续应先核验完整静态 HDR metadata（尤其 profile/bit depth 与 mastering/content-light metadata），再按已知显示模式测试。不得从文件名推定实际 codec/profile/HDR metadata。Dolby/UWA 样片等许可或会员访问确认后再加入。
2. 每个样片分别用 AVPlayer、MPV 播放；记录设备/系统、输入事实、引擎输出、显示能力、解码器与错误类别。测试前后不需要把 URI、路径或文件名发给执行会话。
3. HLG 首轮显示模式无法分辨；PQ10 首轮用户观察到系统/显示模式切换至 HDR。后续需在已知 SDR/default 与 HDR 模式分别记录色彩映射，不能用用户界面模式观察代替 active-surface/output 读数。画面由用户观察；截图只能辅助定位，不能独立证明原生 HDR。
4. 首轮用户确认平板扬声器可听；后续至少用平板扬声器和耳机检查声音与声道映射。只有存在外接设备时才测试 passthrough；普通 PCM 出声不得记录为 Atmos 渲染。
5. DV P7 MEL 与 FEL 分开测试，并确认样片含有对应层；base layer 正常不表示 FEL 完整重建。
6. 更新矩阵与脱敏日志后再评估 `mpv-arkts@1.0.0` 是否满足首版目标。若出现 blocker，只提交最小证据、上游版本差距与成本供规划会话决策，不切换历史 native 栈。

## 可复用点与历史实现边界

用户消息中的 `F:\Program\NextPlayer\_ohos` 路径不存在；按 `Plan.md` 所记录的历史工程路径，只读审查了 `F:\Program\NextPlayer_ohos` 的 `docs/ReferenceReuse.md` 和相关 `docs/evidence`。该工程中的自建 EGL/OpenGL + OHCodec / libmpv / libplacebo / dovi_tool 构建、source-lock、provenance 与 SBOM 仅提供历史排错和许可留档思路；资料没有 Dolby Vision 真机输出或认证证据。

- 可参考：`docs/ReferenceReuse.md` 中按字段白名单提取 track 元数据、错误文本在进入日志前丢弃、路径/URI 不输出的诊断边界；`docs/evidence` 中脱敏设备证据格式；`native/mpv/build/source-lock.json`、provenance 与 SBOM 对版本/许可/构建来源的留档思路。
- 仅作为故障参考：历史工程的 EGL/OpenGL + OHCodec、XComponent runtime binding、有序 MPV shutdown 与 `dovi_tool/libdovi + libplacebo + FFmpeg + mpv` 构建闭包。它们是不同 native 路线，不能替代本工程直接 `mpv-arkts` 的 P0/P0.5 实测。
- 不复制：历史工程 native 源码、N-API wrapper、patch、构建缓存、`.so`、HAP、签名或大模块结构。本轮没有从历史工程复制代码或二进制。
- 许可证风险：当前 `mpv-arkts` OHPM 包 manifest 声明 MIT、版本 1.0.0、compatible SDK 20；它包含预编译 native 库，包级 MIT 不代表整个 native 依赖闭包都是 MIT，也不替代逐文件 notice/SBOM 审计。历史工程的 mpv/FFmpeg/libplacebo/OHCodec/dovi 组件具有各自许可证和 build flags；复用前必须按精确锁定源码及最终二进制闭包重新核对。
- 版本风险：本工程依赖精确 pin 到 `1.0.0`，但本地 OHPM 产物未登记源码 commit/tree hash；后续升级需固定版本、重审类型/API/本地 API 24 安装与 native 闭包。当前已安装 HAP 的基础播放与 P0.1 运行验收通过；HDR/Dolby 的 API 24 实播结果仍待样片测试。

## 依据

- HarmonyOS 官方 [HDR Vivid 视频播放与录制](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/hdr-vivid-video-play-recording)：官方建议通过 `AVMetadataExtractor.fetchMetadata()` 查看 `hdrType`，其示例枚举为 `AV_HDR_TYPE_NONE` 与 `AV_HDR_TYPE_VIVID`；因此不可把它扩展成通用 DV/HDR10 classifier。
- HarmonyOS 官方 [Media Kit API](https://developer.huawei.com/consumer/en/doc/harmonyos-references/arkts-apis-media-t)：`AVMetadataExtractor` 与 `MediaDescription` 的 API 文档入口。本地 API 26 SDK 声明用于本次精确字段盘点。
- HarmonyOS 官方 [HDR Capability API](https://developer.huawei.com/consumer/cn/doc/doccenter-capabilities/api/js-apis-hdrcapability)：HDR format enum 的平台能力边界；本地 SDK `Display.hdrFormats` 及 `colorSpaces` 声明用于核对设备能力查询。
- DVB [HEVC test content](https://dvb.org/specifications/verification-validation/hevc-test-content/)：提供 EBU PQ10 与 HLG 8K/50 HEVC 样片，并明确由 EBU 以 CC BY 4.0 授权；页面写明了体积、源素材历史和署名要求。PQ10 是否满足完整 HDR10 静态 metadata 需检查实际 bitstream。
- UWA [Technical Resources FAQ](https://theuwa.com/tech/faq_en.html)：列有 HDR Vivid 自测码流/工具，并明确技术资料下载需会员账号；没有把其会员材料视作公开可再分发样片。
- Dolby [Dolby Vision Browser Test Kit](https://ott.dolby.com/browser_test_kit/help_files/index.html) 与[测试指引](https://ott.dolby.com/browser_test_kit/help_files/topics/r_testing_guide.html)：官方指引列出不带 DRM 的 MP4 测试文件和 profile ZIP，但其公开网页没有给出本地离线使用/再分发授权；本轮未下载。
- Dolby [Getting licensed](https://professional.dolby.com/licensing/) 与[Demo Content Support](https://www.dolby.com/about/support/dolby-demo-content/)：产品技术许可流程涵盖测试和实现工具；商业 demo disc 只提供给 licensees。二者不能当作某个测试文件许可的替代品。
- Apple [HLS examples](https://developer.apple.com/streaming/examples/) 页面列有 Dolby Vision / Atmos 流媒体示例，但内容是 Apple TV 预告片流，未找到授权离线复制成测试文件的条款，因此不作为本地样片来源。
- Creative Commons [Sintel 许可登记](https://wiki.creativecommons.org/wiki/Sintel)：仅用于 SDR 开放素材候选；它不是 HDR/Dolby 样片来源。


