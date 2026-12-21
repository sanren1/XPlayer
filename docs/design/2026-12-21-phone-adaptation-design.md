# 鸿蒙手机（HarmonyOS 6.1 / API 26）完整适配设计

- 日期：2026-12-21
- 目标：在保持平板端现有体验完全不变的前提下，开放 HarmonyOS 6.1（API 26）ARM64 手机安装支持，并针对手机典型尺寸（竖屏 `360–430 × 780–930 vp`、横屏 `780–930 × 360–430 vp`）完成播放页、安全区、弹窗与窄屏浏览界面的自适应收口。

## 1. 设备清单与契约
- `entry/src/main/module.json5`：`deviceTypes` 由 `["tablet"]` 扩展为 `["tablet", "phone"]`。
- `scripts/verify-p0-scope.mjs`：同步更新 `deviceTypes` 断言。
- 不新增任何权限，不改动原生 ABI（仍为 `arm64-v8a`）。

## 2. 播放页手机竖屏 & 矮横屏适配
- **安全区与挖孔避让**：`PlayerPage.ets` 读取窗口 `TYPE_SYSTEM` 与 `TYPE_CUTOUT` 四向安全区（`top`、`bottom`、`left`、`right`），在手机横屏时向 `PlayerOverlay` 传递左右安全边距，避免顶/底控制栏与锁屏按钮落入摄像头挖孔或侧边手势区。
- **竖屏窄宽顶/底控制栏**：当播放页宽度 `< 500 vp` 时，`PlayerOverlay.ets` 收紧按钮间距与内边距，并将次要操作收敛到「更多」菜单，防止按钮挤压或折行。
- **矮横屏弹出菜单**：`PlayerAnchorMenus.ets` 按视口高度动态限制菜单最大高度并提供滚动容器，保证在 ~360 vp 高度的手机横屏下，音轨、字幕、倍速、更多工具与定时关闭菜单均完整可点。
- **手势边缘保护**：`PlayerGestureLayer.ets` 在窄屏/矮屏下保持合理的上下/左右防误触区，不与系统侧滑返回冲突。

## 3. 首页、海报墙、详情页与弹窗 360 vp 巡检
- 仅针对 360 vp 窄屏与 ~360 vp 矮横屏下真实存在的截断、越界或无滚动问题做最小改动；已经适配良好的组件（如现有窄屏小窗已验证通过的页面）保持不动。
- 重点核查：`NarrowHome` 底部 Tab、`PosterWallView` 360 vp 列数与卡片比例、`PosterDetailPage` 竖屏操作区，以及 `ServerSheet`、`LocalTargetSheet`、`FileInfoDialog`、`RematchDialog`、`BtFilePickerDialog`、`BtTaskDetailDialog` 的最大宽高与边距。

## 4. 验证策略
- 全量运行 `scripts/verify-*.mjs`（含哈希审计与 `HomePage.ets < 640` 行约束）。
- `hvigorw.js assembleHap` 编译验证并自动推送至已连接 MatePad Pro（通过自由多窗/悬浮小窗 360–410 vp 宽度实测竖屏与矮横屏布局）。
- 后续可通过 DevEco / AGC 云调试 ARM64 手机真机完成最终真机验收。
