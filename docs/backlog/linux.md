# Linux Backlog

> Linux 后端尚未完成或仍需真实桌面验收的事项。已实现能力见 [开发基线](../28-remediation-status.md) 与 [Linux 后端](../33-linux-framework.md)。

## GTK 4 与 Vulkan 分阶段迁移路线

- **Phase A（窗口 / 事件 / WebView 迁移）**：将 Linux 后端从 GTK 3 + WebKitGTK 4.1 迁移至 **GTK 4（≥4.14）+ WebKitGTK 6.0**；此阶段先保留 Cairo CPU 渲染路径保持可用，补齐 X11/Wayland 差异兼容并通过 Ubuntu 24.04 CI 验收。
- **Phase B（跨平台 GPU 合成器与 Vulkan）**：建立跨平台 GPU 合成器抽象后，补齐 **Metal / D3D11 / Vulkan + DMA-BUF** 零拷贝直达合成器（跳过 OpenGL / `GtkGLArea` 路线），并同步关闭 GDK OpenGL 以避免单应用加载双 GPU 驱动。

## 桌面与渲染

- `AT-SPI` 无障碍（基于 GTK 4 无障碍接口对接屏幕阅读器）。
- Wayland 原生全局快捷键（XDG Desktop Portal）。
- 通过 D-Bus 自实现 `StatusNotifierItem` 托盘与菜单，移除 `GtkStatusIcon` / `AppIndicator` 依赖。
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
