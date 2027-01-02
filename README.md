<div align="center">
  <img src="AppScope/resources/base/media/app_icon.png" alt="XPlayer" width="108" height="108" />
  <h1>XPlayer</h1>
  <p>面向 HarmonyOS 平板的开源视频播放器（AVPlayer / mpv 双引擎）。支持本地文件夹与海报墙、NAS 网络共享、Jellyfin / Emby 媒体服务器，也支持通过用户自定义订阅源进行聚合发现、在线播放与 BT 边下边播。</p>
  <p><strong>HarmonyOS 6.1 · API 26 · arm64-v8a</strong>　|　版本 <code>1.3.3</code>　|　<a href="LICENSE">GPL-3.0</a></p>
  <p>
    <a href="#快速上手">快速上手</a> ·
    <a href="#海报墙与-tmdb-配置">海报墙与 TMDB</a> ·
    <a href="#订阅源与版权">订阅源与版权</a> ·
    <a href="#网络与隐私">网络与隐私</a> ·
    <a href="#从源码构建">从源码构建</a> ·
    <a href="#参与贡献">参与贡献</a>
  </p>
</div>

## 快速上手

1. **添加媒体**　从侧边栏选择「添加文件夹」，通过系统选择器授权。只想看一个视频时，选择「打开文件」即可。
2. **连接服务器**　在「网络」下选择「添加服务器」，填写 WebDAV、FTP、SMB、Jellyfin 或 Emby 连接信息。支持原画直连、服务端转码以及复制到已授权的本地目录。
3. **浏览和续播**　在文件夹中切换列表、卡片或海报墙。要自动匹配海报和剧集信息，请在「设置 → 海报墙」配置自己的 TMDB 凭据。下次打开应用时，可以从「继续观看」返回上次的播放位置。

本地播放无需配置 TMDB、服务器或订阅源。

## 播放与下载

| 想做什么 | 在 XPlayer 中如何操作 |
| --- | --- |
| 选择播放引擎 | 使用系统 AVPlayer 或 mpv。AVPlayer 无法播放时，可手动选择用 mpv 重试。 |
| 切换音轨和字幕 | 用 mpv 选择音轨、加载外挂字幕或在线搜索字幕（迅雷 / OpenSubtitles v3），调整字幕大小、位置（最高下移至 `150%`）和延迟；音轨与字幕超过 3 条时自适应展开并排二级菜单。可在「设置 → 字幕样式」中切换多款已导入字体、调整字幕编码并实时预览，或开启「覆盖字幕样式」统一覆盖内嵌样式。启用自动加载并设置语言优先级后，无内嵌字幕的视频可自动选用匹配的外挂字幕。 |
| 连续看剧 | 在播放页选集或切换上下集。开启「播完自动下一集」后，有下一集时会显示可取消的 3 秒倒计时。 |
| 调整画面 | 支持画中画、播放速度和画面比例调整。使用 mpv 时支持画质/音频调节、截图、Vulkan 后端与后台复用、性能 HUD、原生缩放/旋转、磁吸进度条、Anime4K 与插帧。 |
| 聚合发现与选源 | 内置「搜索 / 动漫 / 剧集 / 电影」四分类发现页：动漫周更表支持 Bangumi 国内镜像回退与封面缓存，剧集/电影支持 TMDB 全部/热播/近期更新海报墙、题材筛选与评分排序；自动关联本地与媒体服务器已有片源，支持想看/看过标记、按季精准分集与 IMDb/英文名自动匹配。进入详情页可切换「在线 / BT」分段，支持 8 路并发异步刷新、选源弹窗实时追加、直链秒播与无痕静音嗅探兜底，以及播中保进度切线。 |
| 连接媒体服务器 | 添加 Jellyfin 或 Emby 服务器，直接浏览服务器媒体库、海报与剧集详情；默认原画直链播放，支持在详情页或播放页按需切换服务端 HLS 转码画质、与服务器双向同步「继续观看」进度，以及将影片或单集断点续传复制到本地目录。 |
| 选择 BT 文件 | 从搜索结果、聚合详情、磁力链接或种子文件进入，勾选视频，查看总大小和保存路径。边下边播支持滑动预读缓存、起播头尾预缓冲活跃下载续期与连接预热，并在播放期实时提示缓冲速率，seek 起播与切换更流畅。 |
| 指定保存位置 | 已设置默认目录时，「直接下载」使用该目录，「选择目录」可为本次任务另选位置。在下载管理中可暂停、继续、修改保存目录或移动已完成文件。 |

**兼容性**　主要测试设备为 HUAWEI MatePad Pro（MRDI-W10）。解码、HDR 显示和插帧效果取决于片源、设备及播放引擎。格式标签只描述片源，实际输出请以播放信息为准。FTP 使用被动模式，建议仅在可信网络中使用明文连接。

## 海报墙与 TMDB 配置

海报墙功能用于根据文件名自动刮削本地目录与 WebDAV / SMB / FTP 网络共享的影视海报、剧集分集、简介和评分（Jellyfin / Emby 媒体服务器直接复用服务器自带海报，无需额外配置 TMDB）。本地与服务器的海报墙布局及目录条目会通过原生 SQLite 媒体索引库（`xplayer_library.db`）持久化缓存，切页与切源优先秒开并在后台增量校验。**应用不内置任何第三方 API Key**，你需要配置自己免费申请的 TMDB 凭据（凭据仅加密保存在本机系统凭据库中，不会上传或写入源码）：

1. **注册并申请 TMDB 凭据**　在浏览器打开 [TMDB API 设置页](https://www.themoviedb.org/settings/api) 登录或免费注册账号，按页面指引申请个人开发者 API（选择 Developer，用途填写个人媒体管理即可）。
2. **复制凭据**　申请通过后，复制页面中的 **API 密钥（v3，32 位字符）** 或 **API 读取访问令牌（v4 长令牌）**，两者均受 XPlayer 支持。
3. **在 XPlayer 中启用**　打开「设置 → 海报墙」，开启「启用海报墙」，点「API Key」粘贴并保存，然后点击「测试连接」确认状态为「可用」。若所在网络直连较慢，可在同一页面自定义「API 地址」与「图片地址」。
4. **浏览与纠错**　在本地文件夹或网络共享目录右上角将布局切换为「海报墙」即可自动扫描匹配。若个别剧集或电影识别偏差，进入详情页点击右上角「重新匹配」即可手动搜索替换。

## 订阅源与版权

### 添加和管理订阅

XPlayer 内置了规范化的官方订阅源仓库 [XPlayer-Sources](https://github.com/sanren1/XPlayer-Sources)（支持 `categories` 多分类与端内覆写），并原生兼容多种用户自定义订阅格式，不在应用内硬编码第三方资源站点。你可以在「设置 → 资源与下载」中管理：

- **订阅源管理**：支持远程 HTTPS 订阅链接、本地 `.json` 文件与文本粘贴导入，兼容 XPlayer Sources v1、苹果CMS V10（`tvbox.json` / `libretv_apis.json` / `checked_sources.json`，自动忽略直播与爬虫源）、Kazumi 网页规则及 Animeko RSS；支持订阅级启用/禁用开关、单条与全部刷新、删除或恢复官方订阅源。
- **数据源管理**：拆分为「在线源 / BT 源」双 Tab，支持按来源分组折叠、搜索、分类与仅看已启用筛选，以及单源/批量测活与一键停用失败源；支持手动添加苹果CMS、Kazumi 网页规则、Stremio 插件与 RSS / Torznab 站点（NSFW 源默认关闭，HTTP 明文源需经用户确认）。
- **Tracker 列表**：默认使用 [XIU2/TrackersListCollection](https://github.com/XIU2/TrackersListCollection/) 维护的公共 Tracker 列表（带镜像容灾），并支持手动添加、开关和管理多个 HTTPS Tracker 列表地址，刷新时自动合并去重。
- 搜索词会发送给参与检索的站点。只添加可信来源，避免公开带有私人令牌、账号或访问密钥的订阅链接。

### 使用和分享前请确认授权

**XPlayer 的开源许可证适用于项目代码，不授予第三方订阅规则、影视作品、字幕、海报或其他内容的使用权。** 社区订阅由第三方维护。应用能解析订阅或显示搜索结果，不代表项目已核实内容来源或取得传播许可。

- **添加或分享订阅源**　请遵守维护者的许可和目标站点的服务条款。将规则复制到自己的仓库、修改后再发布或随应用分发前，请确认许可范围，并按要求保留署名和许可声明。
- **播放或下载内容**　请确认拟进行的使用符合所在地法律及权利人的授权范围。可公开访问的链接不等于作品已进入公有领域。关于授权与例外，可参阅[世界知识产权组织的版权常见问题](https://www.wipo.int/zh/web/copyright/faq-copyright)。
- **使用 BitTorrent**　下载和边下边播期间，客户端可能同时向其他节点上传已获取的文件片段。若授权仅限个人观看，或无法确认是否允许向他人分享，请勿通过 BT 传输该内容。

发现疑似侵权内容时，可先停用相应来源，并联系内容提供方或订阅维护者。若问题涉及本仓库中的代码、资源或预设地址，请通过 GitHub Issues 提供相关文件路径、问题说明及可公开核实的依据。请勿在公开讨论中附上侵权文件、私人凭据或身份证明材料。

## 网络与隐私

「设置 → 资源与下载 → 允许 BT 传输使用系统代理」只控制 BT 传输。**资源站搜索、订阅更新、种子文件和 Tracker 列表请求始终允许使用系统代理。**

| 开关状态 | BT 节点和 Tracker 连接 |
| --- | --- |
| 关闭（默认） | 尝试绑定非 VPN 网络直连。若系统不允许建立直连，应用会提示连接失败。 |
| 开启 | 允许使用系统 HTTP 代理或 VPN。实际路由取决于系统配置、代理规则和协议支持。 |

直连可能向其他节点暴露网络出口 IP，也可能消耗移动数据。切换开关时，现有 BT 节点会重新连接。

应用通过系统选择器获取文件夹授权，服务器密码及 Jellyfin / Emby 访问令牌均保存在系统凭据存储中（媒体服务器仅存令牌，不保存明文密码）。应用启动时默认向 GitHub Releases 检查新版本，可在「设置 → 关于 → 自动检查更新」中关闭。模块声明的权限可在 [module.json5](entry/src/main/module.json5) 中核对。

| 权限 | 用途 |
| --- | --- |
| `INTERNET` | 访问网络共享、Jellyfin / Emby 媒体服务器、元数据服务、订阅站点、BT 网络及版本更新检查 |
| `GET_NETWORK_INFO` | 识别可用网络，为 BT 直连选择非 VPN 网络 |
| `FILE_ACCESS_PERSIST` | 保留用户选择的文件夹授权 |
| `KEEP_BACKGROUND_RUNNING` | 在后台维持播放和传输任务 |
| `VIBRATE` | 长按加速、缩放吸附和锁定或解锁时提供短促触感，遵循系统触感设置 |

## 从源码构建

以下步骤适用于 Windows PowerShell。请安装带有 HarmonyOS API 26 SDK、Native 工具链和 JBR 的 DevEco Studio，并确保可以运行 `curl.exe` 和 `tar.exe`。项目使用 ArkTS、ArkUI 和 C++，mpv 依赖版本见 [entry/oh-package.json5](entry/oh-package.json5)。

### 1. 准备工程和原生依赖

在仓库根目录打开 PowerShell，将 `$deveco` 改为实际安装路径。首次构建需联网下载并校验 libsmb2、libtorrent、Boost 和 LibreSSL 的源码。

```powershell
$ErrorActionPreference = 'Stop'
$deveco = 'E:/Software/DevEco Studio'
$env:DEVECO_SDK_HOME = "$deveco/sdk"
$env:JAVA_HOME = "$deveco/jbr"
$env:PATH = "$deveco/jbr/bin;$deveco/tools/node;$env:PATH"
$native = "$deveco/sdk/default/openharmony/native"

if (!(Test-Path ./build-profile.json5)) {
    Copy-Item ./build-profile.example.json5 ./build-profile.json5
}
& ./third_party/smb2/build-ohos-smb2.ps1 -SdkNative $native
& ./third_party/libtorrent/build-ohos-libtorrent.ps1 -SdkNative $native
```

### 2. 安装模块依赖并构建

在同一个 PowerShell 窗口执行。请从 `entry` 安装模块依赖，构建使用 DevEco Studio 自带的 Hvigor 插件。在根目录直接运行 `ohpm install` 可能因找不到该插件而失败。

```powershell
Push-Location entry
try {
    & "$deveco/tools/ohpm/bin/ohpm.bat" install --no-install_all
    if ($LASTEXITCODE -ne 0) { throw 'ohpm install failed' }
} finally {
    Pop-Location
}

& "$deveco/tools/node/node.exe" "$deveco/tools/hvigor/bin/hvigorw.js" `
    assembleHap --mode module -p product=default -p module=entry -p buildMode=debug --no-daemon
if ($LASTEXITCODE -ne 0) { throw 'assembleHap failed' }
```

构建产物位于 `entry/build/default/outputs/default/`。移动或重命名工程目录后，如果出现模块找不到的错误，请重新执行依赖安装步骤以更新本地链接。

### 3. 真机调试与分发

[构建模板](build-profile.example.json5) 不含签名信息。未配置签名时，可用 `entry-default-unsigned.hap` 验证构建。要安装到真机，请在 DevEco Studio 的 **File → Project Structure → Signing Configs** 中配置自动签名，确认签名与 [应用包名](AppScope/app.json5) 匹配，重新构建后使用 `entry-default-signed.hap`。

请勿提交根目录的 `build-profile.json5`、证书、私钥或密码。公开分发安装包前，请配置发布签名、核验最终产物，并逐项检查[第三方组件的源码和许可材料](THIRD_PARTY_NOTICES.md#distribution-materials)。

## 参与贡献

欢迎通过 Issues 反馈问题，或提交 Pull Request。报告播放问题时，请提供设备型号、系统版本、播放引擎、媒体格式、复现步骤和预期结果。请先隐去日志、截图中的私有路径、服务器地址和密钥。

| 目录 | 主要内容 |
| --- | --- |
| [entry/src/main/ets](entry/src/main/ets) | 页面与组件、播放控制、媒体访问、下载任务和偏好设置 |
| [entry/src/main/cpp](entry/src/main/cpp) | SMB 和 BitTorrent 原生接口 |
| [third_party](third_party) | 原生依赖的版本、校验值和构建脚本 |
| [scripts](scripts) | 源码检查和逻辑回归测试 |

在仓库根目录使用 Node.js 24 运行检查。涉及界面、播放或网络行为的改动，请另外说明真机验证结果。

```powershell
Get-ChildItem scripts/verify-*.mjs | Sort-Object Name | ForEach-Object {
    node $_.FullName
    if ($LASTEXITCODE -ne 0) { throw "Verification failed: $($_.Name)" }
}
```

## 许可证与致谢

XPlayer 采用 [GNU GPL v3](LICENSE) 发布。第三方组件各自遵循其许可证，来源、构建信息和声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

感谢 mpv、FFmpeg、libsmb2、libtorrent、Anime4K 以及 [XIU2/TrackersListCollection](https://github.com/XIU2/TrackersListCollection/)（默认 BT Tracker 列表来源）等开源项目。
