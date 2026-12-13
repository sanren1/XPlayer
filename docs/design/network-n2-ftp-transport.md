# N2-A：FTP 只读传输依赖门

状态：2026-09-18。已完成来源锁定、OHOS 工具链盘点、最小 FTP-only 构建脚本和静态验证脚本；本机源码下载被 Windows Schannel `SEC_E_NO_CREDENTIALS (0x8009030e)` 阻断，因此没有创建或宣称任何 arm64-v8a 产物，也没有访问 FTP 服务器、账号或设备。

## 结论

当前没有可接受的现成 OHOS arm64-v8a libcurl：SDK 只找到 `openharmony/previewer/common/bin/libcurl_shared.dll`，这是预览器主机 DLL，不是设备产物；`@mpv-ohos/mpv-arkts` 只带 `libmpv.so`、`libmpv_wrapper.so`、`libc++_shared.so` 和 `libaki_jsbind.so`，没有公开可链接的 curl。

候选固定为官方 curl/libcurl 8.22.0，tag `curl-8_22_0`，来源和构建锁见 [source-lock.json](../../third_party/curl/source-lock.json)。官方发布页提供源码包和 PGP 签名；锁定的 `curl-8.22.0.tar.xz` SHA-256 为 `f7ef3ae8a22e521f289803fe93543eb64c329b58aa73a9e224dfd915a2a5f4f7`。正式构建默认要求使用 release manager key `27ED EAF2 2F3A BCEB 50DB 9A12 5CC9 08FD B71E 12C2` 验签。

## 本机盘点

| 项目 | 结果 |
|---|---|
| OHOS native SDK | `E:\Software\DevEco Studio\sdk\default\openharmony\native`，版本 `26.0.0.105` |
| 目标 | `arm64-v8a`，显式 `OHOS_PLATFORM_LEVEL=24` / `OHOS_COMPATIBLE_SDK_VERSION=24` |
| 编译器 | SDK `clang/clang++`、`ld.lld`、`llvm-readelf` |
| 构建 | SDK CMake 3.28 与 Ninja |
| 已有 curl | 仅 previewer `libcurl_shared.dll`；禁止当作设备库 |
| 现有 MPV 依赖 | 无 curl 头文件、静态库或设备动态库 |

## 构建边界

脚本 [build-ohos-ftp.ps1](../../third_party/curl/build-ohos-ftp.ps1) 不读取开发者全局 SDK 状态：默认指向上述 SDK，也可传入 `-SdkNative`；它显式固定 Ninja、OHOS CMake toolchain、API 24、`arm64-v8a`、`MinSizeRel` 和全部协议裁剪选项。

本批使用静态 `libcurl.a`，关闭命令行工具、样例、测试和文档；关闭 HTTP/HTTPS、FILE、Gopher、IMAP、LDAP、MQTT、POP3、代理、RTSP、SMTP、Telnet、TFTP、SMB、SSH、PSL、zlib、zstd、HTTP/2/3、Unix sockets 和所有 TLS backend。保留 FTP；因为 `CURL_ENABLE_SSL=OFF`，FTPS 不会编入。FTP-only 不是 FTPS 支持，未来若启用 FTPS 必须另行选择、锁定、构建和审计 TLS backend/CA 闭包。

## FTP 能力依据

libcurl 官方 API/源码支持并可供下一批 adapter 复用：

- 被动模式：默认使用 EPSV/EPRT，且可通过 [`CURLOPT_FTP_USE_EPSV`](https://curl.se/libcurl/c/CURLOPT_FTP_USE_EPSV.html) 控制。
- 目录 listing：[`CURLOPT_DIRLISTONLY`](https://curl.se/libcurl/c/CURLOPT_DIRLISTONLY.html)；adapter 仍需把服务器返回文本当作不可信输入解析。
- 文件大小：FTP 实现会使用 `SIZE` 等服务器能力；正式 adapter 必须以实际服务器响应记录 stat 成功/失败，不能把库支持写成服务器保证。
- 随机读取：[`CURLOPT_RANGE`](https://curl.se/libcurl/c/CURLOPT_RANGE.html) 和 [`CURLOPT_RESUME_FROM_LARGE`](https://curl.se/libcurl/c/CURLOPT_RESUME_FROM_LARGE.html) 提供范围/续传入口；`SIZE`、`REST` 是否被目标服务器接受仍需 N4 真机验收。
- UTF-8 文件名：curl 提供 FTP URL/路径传输能力，但服务器编码与 listing 方言不统一；不得在依赖门宣称 UTF-8 listing 已验证。

## 许可证、依赖与安全

libcurl 本体按 upstream `COPYING` 记录为 curl license（MIT/X 衍生）。本构建不带 TLS、压缩、IDN、SSH 或其他第三方库；静态库最终链接仍会引用 OHOS 系统 libc、resolver 和 sockets，接入 HAP 前必须以实际最终链接命令检查动态依赖和许可证闭包。许可证记录见 [licenses/README.md](../../third_party/curl/licenses/README.md)，不能只凭上游 `COPYING` 代替闭包审计。

脚本不会申请 `ohos.permission.INTERNET`、接入 `entry`、修改播放器或页面，也不包含测试凭据。产物验证需使用 `llvm-readelf` 检查 ELF 目标架构、动态依赖和导出符号；无产物时验证脚本明确返回 blocked。

## 复现与阻断证据

```powershell
pwsh -NoProfile -File .\third_party\curl\build-ohos-ftp.ps1
node .\scripts\verify-network-n2-ftp-transport.mjs
```

2026-09-18 本机复现：

```text
Invoke-WebRequest https://curl.se/download/curl-8.22.0.tar.gz
Authentication failed, see inner exception.

curl.exe -k --fail --location https://curl.se/download/curl-8.22.0.tar.gz
curl: (35) schannel: AcquireCredentialsHandle failed: SEC_E_NO_CREDENTIALS (0x8009030e)
```

因此当前状态是“依赖门材料完成，真实 OHOS arm64-v8a libcurl 未生成”。没有把 Android arm64 预编译库、previewer DLL 或空文件当作替代品。

## 下一批入口

只有在源码下载、PGP、SHA-256、OHOS 构建和 ELF/许可证审计全部通过后，N2 adapter 才可从 `libcurl.a`/`curl/curl.h` 进入 FTP `list/stat/readAt`。adapter 必须复用 N1 的 `RandomAccessMediaSource` 和既有回环 Range 代理；本批不实现 UI、凭据会话、播放器接线、代理或真实服务器测试。
