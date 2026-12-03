# Linux Backlog

> Linux 后端尚未完成或仍需真实桌面验收的事项。已实现能力见 [开发基线](../28-remediation-status.md) 与 [Linux 后端](../33-linux-framework.md)。

## 桌面与渲染

- `ATK` / `AT-SPI` 无障碍。
- `GtkGLArea` / EGL 的 GL surface（当前仅 Cairo CPU 路径）。
- Wayland 原生全局快捷键（XDG Desktop Portal）。
- AppIndicator / StatusNotifier 托盘（`GtkStatusIcon` 在现代 GNOME/Wayland 可能隐藏）。
- HiDPI / Wayland 的窗口装饰、frame extents、CSD 与全屏恢复实测。

## WebView 与输入

- WebView 上下文菜单、应用管理的多窗口体验与更多系统权限类型。
- IME `delete-surrounding`（需共享引擎补齐按范围删除 API）与真实中日韩候选窗实机验收。
- 独立会话 Cookie 读写/删除、自定义协议缓存策略及 WebKitGTK 4.0 媒体兼容性。

## 桌面 API 与打包

- GNOME / KDE 真实桌面下的 XDG Autostart 登录启停、托盘、媒体键与 `.deb` 安装验收。
- `WindowOptions.consumeActivationClick` 支持。
- 作为拖放源、Power/Network/Secrets、最近文档。
- PKGBUILD / AppImage、签名与自动更新。
