# T6 第八批：设置与偏好第一批

日期：2026-09-18

## 代码事实

- `PreferencesModel.ts` 定义 `schemaVersion=1`、`defaultEngine` 和 `rememberPlaybackPosition`，只接受 `avplayer` / `mpv` 与严格 boolean；缺失、损坏、未知 schema 或多余字段均回到默认值，不记录原始内容。
- `Preferences.ets` 复用 HarmonyOS Preferences，单一 Promise 写队列、`put` 后明确 `flush()`；本批不新增数据库、依赖或权限。
- SettingsPage 按播放、MPV、字幕、关于四区呈现。播放区可保存默认引擎和记忆播放位置；播放结束准确显示“结束后返回首页”，下一文件延期。MPV 硬解与 HDR 为只读事实说明，字幕区只说明播放页临时能力。
- 关于区显示 AppScope `versionName=0.0.1`、项目 GPL-3.0 方向、mpv-arkts 1.0.0 包级 MIT 与 native 依赖闭包待审计；正式 GitHub 未配置时显示“尚未发布”。
- HomePage 读取同一设置。媒体和继续播放仍须用户显式点击引擎按钮；默认引擎只改变按钮默认标记。`rememberPlaybackPosition=false` 时不读取继续播放卡。
- PlayerPage 路由携带严格 boolean；字段缺失兼容为 `true`。关闭记忆时所有播放历史写入门控关闭，已有记录不删除；重新开启后仍可读取。

## 检查与边界

- `verify-t6-settings.mjs` 覆盖 codec 严格校验、串行写与 flush、四区只读边界、默认引擎显式点击、`remember=false` Home/Player 门控、历史不删除、权限/依赖/网络边界和 P0 Index 注册保护。
- 设置持久化、默认按钮语义、关闭记忆后的真实读写行为和 UI 视觉效果只记录代码/检查事实，未写成真机通过；本批不改 Engine、hwdec、HDR、subtitle 命令。
