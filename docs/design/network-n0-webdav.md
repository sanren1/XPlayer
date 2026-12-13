# N0 + N1-B：只读网络契约与系统 HTTP WebDAV

状态：2026-09-18。N0/N1-B 的代码、静态检查、fake transport 检查和 API 26 构建完成；没有访问远端服务器、真实凭据或设备，因此不代表 API 24 真机 WebDAV、服务器认证兼容或网络播放通过。

## 本批完成

- `ReadOnlyNetworkSource.ts` 定义会话、目录条目、stat、文件句柄、`readAt` 和幂等 `close`；接口没有上传、删除、重命名、移动或建目录方法。
- `WebDavCore.ts` 生成不带请求体的 `PROPFIND` + `Depth: 1` 请求，依赖 WebDAV 空体的 allprop 语义，解析 207 Multi-Status 的 href、displayname、collection、size 和 last-modified，并严格校验单段 206 Range 的 `Content-Range`、总长度和响应字节数。
- href 允许常见绝对 URL，但会校验 scheme、host、port 与当前 endpoint 同源，最终只输出远端 path；拒绝 userinfo、query/fragment、控制字符、解码失败和 endpoint 根路径之外的越界路径。
- `WebDavNetworkSource.ts` 实现共享只读契约：`list/stat/open/readAt/close`，认证、超时、缓存和重定向选项都由会话内存状态生成；传输异常统一为稳定错误代码。
- `SystemWebDavHttpTransport.ets` 使用平台 `@ohos.net.http`：`PROPFIND` 通过 `customMethod: 'PROPFIND'` 且不传 `extraData`，Range 使用 GET，`serverAuthentication` 注入会话凭据，`remoteValidation: 'system'`，`maxRedirects: 0`，关闭缓存，并在 `finally` 中 `destroy()`。
- 未接入 `MediaItem`、Preferences、PlaybackHistory、页面路由、`PlayerController`、Player Engine、HomePage 或回环代理。

## API 24/26 结论

本机 API 26 SDK 声明位于：
`E:\Software\DevEco Studio\sdk\default\openharmony\ets\api\@ohos.net.http.d.ts`。

- `HttpRequestOptions.customMethod?: string` 标注 `@since 23`，声明注释直接以 WebDAV 扩展协议为例，因此不使用 `RequestMethod` 枚举强转。
- `serverAuthentication` 与 `Credential` 标注 `@since 18`；公开认证类型为 `basic`、`digest`、`ntlm`。代码支持显式选择，但不宣称任何服务器已经支持某种认证。
- `remoteValidation: 'system'` 保留系统 CA/服务器校验；没有 `skip` 路径。
- `maxRedirects: 0` 禁止自动重定向，避免凭据跨源泄漏；没有实现自定义重定向。
- 当前模块 `compatibleSdkVersion` 为 `6.1.1(24)`，`compileSdkVersion/targetSdkVersion` 为 `26.0.0`。API 24 真机上的 `customMethod`、认证协商、Range body 和 TLS 行为仍需 N4 验证。

结论：WebDAV 正式传输优先使用平台 HTTP，不引入 libcurl。libcurl 8.22.0 仅保留为后续 FTP 独立任务候选；本批不引入其源码、预编译包、TLS backend 或传递许可证闭包。

## 凭据与安全边界

`NetworkCredentialSession` 只在当前进程会话对象内保存凭据，`ReadOnlyNetworkSession.close()` 会清除凭据；公共句柄、媒体模型、错误消息和请求 URL 不含用户名、密码或 Authorization。平台 HTTP 错误不会向上暴露原始错误文本。HTTP 明文协议仍允许后续连接，但 UI 批次必须先显示明确风险提示；本批没有 UI。

## 检查与构建证据

- `node scripts/verify-network-n0.mjs`：通过；覆盖契约、PROPFIND、207、URL 编码、同源 href、越界拒绝和 Range 校验。
- `node scripts/verify-network-n1-b.mjs`：通过；使用 fake transport 实际执行 list/open/readAt/close，验证平台选项、空体 PROPFIND、认证会话、零重定向、缓存关闭、超时、destroy 静态接线、错误脱敏和凭据清除。
- `node scripts/verify-player-contract.mjs`：通过；PlayerController/Engine 没有网络协议、凭据或 `readAt` 接线。
- API 26 `CompileArkTS`、`PackageHap`、`SignHap`：通过。命令：`hvigorw assembleHap --mode module -p product=default -p module=entry --stacktrace --no-daemon`，`BUILD SUCCESSFUL`。
- signed HAP：[entry-default-signed.hap](../../entry/build/default/outputs/default/entry-default-signed.hap)，38,766,970 bytes，SHA-256 `6119F7151F038961F9CE6E80B375540D1613E3242981AE114AE6ED747E7F28B1`。
- unsigned HAP：38,395,881 bytes，SHA-256 `5770102A42ADDEC1B9E6C3206380967C422BE59257078A555678C97023769286`。

构建成功只证明当前 API 26 编译/打包/签名成立，不证明 API 24 真机上的 WebDAV、认证、TLS、断网、Seek 或播放链路可用。

## 权限与依赖

- 新增且仅新增 `ohos.permission.INTERNET`，因为本批已接入真实系统 HTTP 调用；没有新增写权限、后台权限或其他网络权限。
- `entry/oh-package.json5` 与 lockfile 未新增依赖，仍仅使用既有 `@mpv-ohos/mpv-arkts`。
- 没有真实服务器、账号、密码、共享目录、测试夹具或设备操作。

## N1-C：loopback Range lease

`ReadOnlyRangeProxyCore.ts` 将一个已打开的只读文件句柄包装为单文件 HTTP Range 响应：仅接受 GET/HEAD、精确 capability 路径和单段 byte Range；请求头上限 16 KiB、每次读取上限 1 MiB、并发读取上限 4；Range 长度/边界与来源响应长度都会校验。它不接收远端 endpoint 或凭据，也没有写入方法。

`LoopbackWebDavRangeProxy.ets` 使用 CryptoFramework 生成 256-bit 随机 capability，TCP server 绑定 `127.0.0.1` 和系统分配端口，并在取回实际地址后再次校验必须是 loopback。每个客户端连接有 16 KiB 接收缓冲、5 秒超时、最多 4 个连接、单请求后关闭；关闭 lease 会先吊销 capability，再关连接、监听器和来源文件句柄。API 26 `@ohos.net.socket.d.ts` 声明这些 server/connection API 自 API 20/10 起可用；初版代理完成 API 26 编译/打包/签名，之后只微调了连接事件注册顺序与关闭中的响应状态，按 UI 实机检查优先安排未重跑构建。尚未真机验证端口绑定和连接事件行为。

`scripts/verify-network-n1-c-range-proxy.mjs` 用 fake reader 检查 HEAD、非零 Range、错误请求、超长 Range、capability 不匹配、关闭后吊销和幂等资源释放。该检查不替代本机 loopback socket 冒烟，也不证明播放器对 Range 行为的实际兼容性。

当前只完成 N1-C 代理自身，不接 PlayerController/Engine、UI、MediaItem、历史或播放器 URI。播放接线仍需后续阶段确保代理 URL 不进入持久化/日志，并在关闭/切换时同步释放 lease；真实 WebDAV 服务的目录、Range/seek、断线和播放验收仍待用户 LAN 服务与设备测试。

## L2 接线进度（2026-10-07）

- `HomePage.ets` 已接入 WebDAV 地址校验、匿名或成对凭据、HTTP 明文确认、只读目录浏览、视频后缀筛选、上级目录、选择、重试和断开。地址和凭据仅在表单/会话内存中；连接结果与目录错误使用固定文案。
- `WebDavPlaybackLease.ets` 在选择播放时接管当前会话，播放器路由只携带 `webdav-lease://<id>` 内部标识。真实 loopback URL 和 capability 仅在 lease resolver/engine source 内存；网络播放强制关闭播放位置记录。播放器退出或打开失败后关闭代理及 WebDAV 会话；引擎切换会先释放旧代理，再为同一文件创建新代理。
- `LocalMediaSourceResolver.ets` 对普通本地来源保留现有路径；只对内部 lease 标识走网络 resolver。网络来源不生成 FD 诊断事件。
- `verify-network-home-player.mjs` 检查首页、route handoff、历史排除及关闭接线；N0、N1-B、N1-C fake 检查和 `git diff --check` 通过。
- 本次修改尚未重跑 API 26 构建，也没有执行设备 loopback 冒烟或访问真实 WebDAV 服务。当前代码状态不能证明 API 26 ArkTS 编译、设备 socket 事件、AVPlayer/MPV 对本机代理的兼容性、远端认证、Seek 或真实播放通过。需要非敏感 LAN 测试服务后再完成真实服务验收；FTP 仍因缺少已核验 curl 源码归档及 OHOS arm64 产物而阻塞，SMB 不在本批范围。

## 2026-10-08 复核补充：API 26 构建已重跑并修复

对当前源码首次执行 API 26 `assembleHap` 时 CompileArkTS 失败，共 8 个错误，全部位于本批新增文件，与上文「未重跑构建」的风险一致：

- `LoopbackWebDavRangeProxy.ets`：`NetAddress.port` 在 API 26 typings 中为可选，直接读 `local.port` 报 `possibly undefined`；已改为先窄化为 `const port: number | undefined` 再校验。另 `TCPSocketConnection` 在 API 26 没有 `setExtraOptions`（仅 `TCPSocketServer` 有），已删除连接级调用，缓冲区与超时保持在 server 级并继承给 accept 的连接。
- `WebDavNetworkSource.ts`：`close(resource: ReadOnlyNetworkFileHandle | ReadOnlyNetworkSession)` 原以 `resource.kind === 'file'` 判别，但 `ReadOnlyNetworkSession` 是类且没有文件 `kind`，ArkTS 无法据此窄化联合；已改为 `!(resource instanceof ReadOnlyNetworkSession)`，文件分支逻辑不变。

修复后 API 26 `assembleHap` BUILD SUCCESSFUL。`verify-network-n1-c-range-proxy.mjs` 已加两条守卫：`local.port` 必须窄化、`connection.setExtraOptions` 必须不存在。

**仍未验证**：设备 `hdc list targets` 为空，本机 loopback socket 冒烟、真实 LAN WebDAV 服务、认证、Range/seek、断线与退出清理全部未测。构建成功不等于设备通过。

### 预登记的设备测试假设：无 Range 的 GET 会得到 416

`ReadOnlyRangeProxyCore.parseRange` 在 `Range` 头缺失时返回 `undefined`，`handleRequest` 随即返回 **416 Range Not Satisfiable**（`ReadOnlyRangeProxyCore.ts:55-56`）。这是刻意的设计——代理只服务单段 Range——但存在一个设备风险：若 AVPlayer 或 MPV/libcurl 在探测阶段先发一个**不带 Range 的普通 `GET`**，它会收到 416，而部分 HTTP 客户端把 416 视为致命错误。

设备测试时应先确认这一点：抓取代理收到的首个请求行与 `Range` 头，判断播放器是否总是带 Range。若确实存在无 Range 的探测请求，再决定是改为返回 200 全量、还是返回 400（语义更准）。**在拿到设备证据前不改**——按计划只接受单段 Range 是安全边界的一部分，无证据的放宽会削弱它。
