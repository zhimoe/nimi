# Linux 后端 · GTK4 / WebKitGTK 6.0

[迁移和安装](migration-0.9.md) · [运行记录](backlog/0.9-execution.md) · [待验收](backlog/linux.md)

## 边界

`platform/linux/app.nim` 导出 GTK4 后端。`ffi_core.nim` 绑定 GLib、Cairo、Pango 和 GdkPixbuf，`ffi_gtk4.nim` 检查 GTK ≥ 4.14，按需加载 WebKitGTK 6.0 和 libsoup 3。原生窗口无需启动 WebKit。默认 GPU 构建另需 Vulkan 开发包。

| 组件 | 实现与限制 |
| --- | --- |
| 生命周期 | GLib 主上下文、跨线程唤醒、帧时钟和关窗否决。D-Bus 转发 OpenURL 与 Raise，MPRIS2 接入系统媒体控制。 |
| 原生绘制 | GtkDrawingArea 提供绘制和输入。GPU 帧在快照结束后交给 GtkPicture。DMA-BUF 导入失败可回读，软件 Vulkan 默认走 Cairo。 |
| 输入 | GtkIMMulticontext 支持预编辑、提交、周边文本查询与删除，按 Unicode 字符转换到 UTF-16 范围。X11 使用独立 X 连接处理全局快捷键。Wayland 光标只能回报最近的窗口内位置。 |
| 桌面 | GMenu、GtkPopoverMenu、异步 GtkFileDialog 和 GtkAlertDialog、剪贴板、文件拖入、inotify、通知及 XDG Autostart。托盘通过 D-Bus 导出 StatusNotifierItem 和 DBusMenu。 |
| WebView | WebKitNetworkSession 支持持久和临时存储。默认 Cookie 查询与清空为异步。保留受信来源、导航、下载、权限检查与关闭取消。下载目标使用绝对文件路径。 |
| 媒体 | 自定义协议接入 FileServer。媒体元素经 window.nimi.fileURL 使用窗口专属 loopback 服务，校验 Host、随机路径和跨域来源。 |
| 分发 | `nimi build` 生成二进制、桌面入口和 deb。安装到 `/opt/<slug>`，从 `/usr/bin/<slug>` 启动。 |

## 复测

```sh
xvfb-run -a dbus-run-session -- ./scripts/test-linux.sh
nim r scripts/check_gtk4.nim --web
nim r scripts/check_vulkan.nim
nim r -d:nimiGpu scripts/check_window_gpu.nim
```

后面三项需要图形会话。GitHub Actions 在独立的 Xvfb 和 Weston 会话运行窗口测试。托盘测试另起一个 D-Bus 进程注册宿主并读取菜单。实机验收仍需 GNOME、KDE、真实候选窗、多屏和硬件驱动记录。
