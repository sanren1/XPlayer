# SMB-A：只读接入准备（未启用）

状态：2026-09-18 调研和隔离骨架完成。首版仍是本地播放器：没有 `INTERNET` 权限、没有 SMB 依赖、没有真实凭据、没有远端共享访问，也没有回环 HTTP 服务。

本文件是只读技术调研，不是实机兼容性、许可证合规或安全认证结论。外部资料访问日期为 2026-09-18；“unknown”表示官方仓库/源码/manifest 未提供足够证据，不能用 README 的能力宣称替代设备和发布闭包验证。

## 资料快照

| 项目 | 当前可见资料 | 结论 |
|---|---|---|
| `libsmb2-ohos` | [官方仓库](https://github.com/isaced/libsmb2-ohos)，当前 `main` 内容；最新可见 release/tag 为 `v0.2.0`，release 页面显示 commit `c05d490` | 以 `v0.2.0` 为研究快照；`main` HEAD 的独立完整 SHA 未从页面可靠取得，记为 unknown |
| ArkTS 包 | 官方 `libsmb2/oh-package.json5` | 包名 `@isaced/libsmb2-ohos`，版本 `0.2.0`，manifest 声明 `LGPL-2.1-or-later`；安装说明是 Release HAR 的 `file:` 依赖，不是已确认的 OHPM registry 发布 |
| 上游 native | `HPKBUILD` 固定 `libsmb2-6.2`；[官方 tag](https://github.com/sahlberg/libsmb2/releases/tag/libsmb2-6.2) 显示 commit `d67e213` | 当前 wrapper 的上游版本为 6.2；构建由 Lycium recipe + CMake 交叉编译 |
| HarmonyOS / ABI | 官方 README：HarmonyOS Next API 11+；`v0.2.0` 支持 `arm64-v8a`、`x86_64` | 项目是 API 24 compatible、目标 arm64 的事实不能由 README 变成实机证明；当前工程未引入或运行该 HAR，API 24 实机兼容性保持 unknown |

## 公开接口和实际能力

官方 ArkTS `SmbClient` 暴露：`listShares()`、`connectShare()`、`disconnectShare()`、`listDirectory()`、`stat()`、`readFile()`，以及写入、创建、删除、重命名操作。`readFile()` 是完整文件读入内存并带 64 MiB 默认、1 GiB 上限；公开 API 没有 `open()`、`readAt(offset,length)` 或文件句柄。官方 N-API 声明也只有 `readFile`，没有 range/read-at 方法。

上游 `libsmb2-6.2` 的官方 `libsmb2.h` 则提供 `smb2_open`、`smb2_close`、`smb2_pread` / `smb2_pread_async`、`smb2_stat`、`smb2_fstat`、目录 API 和最大读大小查询。因此未来可评估在 native wrapper 增加薄的只读 `open/readAt/close`，但这不是当前包已具备的能力，也没有在本项目实现。

### 线程、连接和错误

- wrapper 的 N-API 使用 `napi_create_async_work`；每个 ArkTS 操作建立自己的 native `smb2_context`，完成后 `smb2_disconnect_share` 并 `smb2_destroy_context`。ArkTS `disconnectShare()` 只清除当前 share 选择，不是一个长生命周期 native 连接关闭动作。
- 上游 context 销毁会关闭 socket、清理密钥、终止待处理命令并释放句柄；文件句柄不能在 context 销毁后继续使用。未来 port 必须把 connection/file 的所有权和关闭顺序写死。
- wrapper 将 native 错误转换为标准 `Error`，错误文本可能来自 `smb2_get_error()`；没有看到面向应用的结构化、脱敏错误类型，也没有看到密码日志保护。未来错误层只能传递安全类别/可行动结果，不得包含远端 URI、用户名密码或原始 native 文本。

### 协议和安全能力

- 上游资料定位为 SMB2/SMB3；公开协商枚举为 SMB 2.0.2、2.1、3.0、3.0.2、3.1.1 及 `ANY` 变体，未看到 SMB1 枚举。仍需把“拒绝 SMB1”的实际互操作结果作为未来验收门，不能仅凭静态扫描宣称。
- 上游支持 NTLMSSP，构建条件满足时可选 MIT Kerberos；当前 `HPKBUILD` 没有 Kerberos 依赖，wrapper 只传入 username/password/domain，因此 Kerberos 在本 wrapper/HAR 中为 unknown。
- 上游分别提供 signing 和 SMB3 sealing/encryption 设置，默认值在官方 header/README 中不是“强制开启”。当前 ArkTS wrapper 没有公开对应的配置项，不能声称未来接入默认具有签名或加密。
- SMB3 encryption 是 SMB 协议层的 sealing，不是 TLS。不能用“SMB 加密”描述传输层 TLS，也不能用 TLS 术语掩盖签名、认证和加密是不同控制。

## 构建、二进制和许可证初评

官方 CMake 明确把 `src/main/libs/<ABI>/libsmb2.so` 作为 `SHARED IMPORTED` 库，再构建共享的 `smb2_napi` 并链接 `libsmb2`；因此 Release HAR 是动态 native 闭包，当前没有静态链接证据。README 还说明 HAR 携带预编译 `libsmb2.so`，`v0.2.0` release 说明为修复加载而包含 `libc++_shared.so`。发布包包含 native archive、headers 和 `SHA256SUMS`，但这不等于逐组件 SBOM。

已观察到的许可声明：

- wrapper manifest：`LGPL-2.1-or-later`；README/文件清单没有呈现单独的 wrapper LICENSE 文件，wrapper 自身逐文件版权/NOTICE 仍需在真正引入 Release 时复核。
- 上游 `libsmb2` 的 `lib/` 和 `include/`：LGPL-2.1-or-later；上游 `examples/`：2-Clause BSD，见 [upstream COPYING](https://github.com/sahlberg/libsmb2/blob/libsmb2-6.2/COPYING)。`HPKBUILD` 自身带 Huawei Device Apache-2.0 头，并声明 native recipe 的 `lgpl-2.1`。
- 发行前必须以实际 HAR/native archive、精确 tag、构建 flags 和所有 transitive native 依赖生成 SBOM，保留 LGPL 文本和 NOTICE，并由发布/法务确认动态链接、修改源代码/对应源码提供、再分发材料和 source-offer 的适用方式。这是候选义务清单，不是法律意见或合规保证。

## 凭据和数据生命周期风险

官方 wrapper 的 options 和 native `Work` 都接收/保存明文 password 字符串；native context 销毁时会释放密码字段，但 ArkTS client 会在对象生命周期内保留它。源码中没有看到密码直接写日志，但标准 `Error` 会传递 native 错误文本，README 示例还展示了直接 `console.error`。因此未来实现不得复用原始错误文本、不得把密码放进可序列化 MediaItem/Preferences/历史/URI/日志，也不得把 server/share/path 拼成可长期持久化的远端标识。凭据方案（仅内存、系统安全存储、用户重新输入、过期/清除时机）必须在实现前单独批准。

## 最小隔离架构

路线保持 Plan 第 21、23.10 节：

```text
libsmb2-ohos
    ↓ 只读薄层（必要时补 open/readAt/close）
RandomAccessMediaSource / SmbSourcePort
    ↓ 仅回环、带短期 capability token 的 Local HTTP Range Proxy
MediaItem(uri=http://127.0.0.1:port/token)
    ↓ 现有 URI 播放入口
PlayerController → 现有 Engine
```

播放器层不接 SMB：播放器只消费稳定的 MediaItem/HTTP Range 契约，避免把协议认证、目录权限、重连、range 分片、远端错误和凭据生命周期扩散到 `PlayerController`、Engine、HomePage。`SmbSourcePort` 仅表达 connection/file 所有权和 `readAt` 契约；它不导入 `libsmb2-ohos`，不执行连接、socket、HTTP、URI 解析或认证。

回环代理仍是安全边界，不是“本机所以安全”：未来必须绑定 loopback、使用不可预测且短时有效的 token、只允许已授权媒体的 Range、限制并发/大小/超时、禁止目录列举和写入、关闭时立即撤销 token，并避免把 token/远端路径/凭据写入日志或持久化数据。真正实现前必须重新评审。

## 风险和阻断表

| 风险 | 当前证据 | 状态 | 进入实现前的门 |
|---|---|---|---|
| API/ABI | README API 11+、v0.2.0 arm64/x86_64 | API 24 + 本项目设备 unknown | API 26 编译、API 24 arm64 实机短验收 |
| range 读取 | 上游有 `pread`，wrapper 只有完整 `readFile` | P0 阻断 | native 薄层 API、跨 chunk/EOF/错误实测 |
| 连接模型 | 每个 wrapper 操作独立 context | 可规划 | 明确长期 session、句柄所有权、close/disconnect 幂等 |
| 错误和凭据 | 标准 Error + native 文本；明文 password 在内存 | 高风险 | 脱敏错误枚举、无密码日志、凭据存储/清除方案批准 |
| 签名/SMB 加密 | 上游有开关，wrapper 未暴露 | wrapper 能力 unknown | 暴露并默认安全配置，实测协商结果；与 TLS 分开验收 |
| SMB1 / 域认证 | SMB2/3 枚举；Kerberos 构建条件不明 | 部分 unknown | 明确拒绝 SMB1；NTLM/域/Kerberos 目标矩阵 |
| 许可证闭包 | wrapper manifest LGPL；upstream LGPL；预编译 `.so`/libc++ 闭包 | 未闭合 | 精确 HAR SBOM、NOTICE、source-offer/再分发审查 |
| 回环代理 | 尚未实现 | 未设计完 | token、范围、生命周期、并发、日志和本机攻击面评审 |

## 分阶段验收门

1. **A0：批准边界**：用户批准 `INTERNET`、凭据方案、远端测试目标、许可证结论和 loopback proxy 安全模型；当前首版不满足，因此不启用。
2. **A1：依赖闭包**：锁定 `libsmb2-ohos` tag/HAR、上游 tag、ABI、API 兼容性、SBOM/NOTICE/source-offer；不能用 README 替代产物核验。
3. **A2：只读 source port**：只实现 list/stat/open/readAt/close，拒绝写入；验证 range、EOF、取消/超时、重连和所有权，错误不泄露秘密。
4. **A3：回环代理**：只绑定 `127.0.0.1`，短期 token + Range 白名单 + 资源上限；验证 token 撤销、越权路径、并发和日志脱敏。
5. **A4：播放器接线**：只把 `MediaItem(http://127.0.0.1:port/token)` 交给现有 `PlayerController`，不在播放器层引入 SMB 类型；远端真实播放、断线/seek/后台恢复另列用户验收，不能写成静态检查通过。

## 本轮变更和未做事项

- 新增 `entry/src/main/ets/media/SmbSourcePort.ets`：纯类型、未实现、未被入口/页面/Controller/Engine 引用。
- 新增本文件：调研、风险、最小架构和验收门。
- 新增 `scripts/verify-smb-preparation.mjs`：检查无 INTERNET、依赖仍只有 `@mpv-ohos/mpv-arkts`、P0 Index/HAP 精确哈希、入口链路无 SMB 引用以及骨架无网络/日志/凭据实现。
- 未新增网络权限、依赖、UI、设置、凭据、socket、HTTP server、URI 解析、远端访问或设备操作。
