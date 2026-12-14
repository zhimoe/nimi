# Linux Backlog

> Linux 后端尚未完成或仍需真实桌面验收的事项。已实现能力见 [开发基线](../28-remediation-status.md) 与 [Linux 后端](../33-linux-framework.md)。

## 0.9 迁移

按 [0.9 迁移与验收计划](0.9.md) 执行。先迁移到 GTK 4.14+ 和 WebKitGTK 6.0，再接入 Vulkan 与 DMA-BUF。保留 Cairo 降级路径和 GTK 默认渲染器选择。以下事项包含长期待办，版本范围以验收计划为准。

## 桌面与渲染

- `AT-SPI` 无障碍（基于 GTK 4 无障碍接口对接屏幕阅读器）。
- Wayland 原生全局快捷键（XDG Desktop Portal）。
- 通过 D-Bus 自实现 `StatusNotifierItem` 托盘与菜单，移除 `GtkStatusIcon` / `AppIndicator` 依赖。
- HiDPI / Wayland 的窗口装饰、frame extents、CSD 与全屏恢复实测。

## WebView 与输入

- WebView 上下文菜单、应用管理的多窗口体验与更多系统权限类型。
- IME `delete-surrounding`（需共享引擎补齐按范围删除 API）与真实中日韩候选窗实机验收。
- 独立会话 Cookie 读写/删除、自定义协议缓存策略及 WebKitGTK 6.0 媒体兼容性。

## 桌面 API 与打包

- GNOME / KDE 真实桌面下的 XDG Autostart 登录启停、托盘、媒体键与 `.deb` 安装验收。
- `WindowOptions.consumeActivationClick` 支持。
- 作为拖放源、Power/Network/Secrets、最近文档。
- PKGBUILD / AppImage、签名与自动更新。
