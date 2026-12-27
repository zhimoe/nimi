# Linux 后端现状（GTK3 / Cairo / WebKitGTK）

> 默认后端仍使用 GTK3。试用原生 GTK4 后端请参阅 [编译方式和限制](backlog/0.9-execution.md)。目标架构与验收见 [0.9 迁移计划](backlog/0.9.md)。
>
> 更新于 2026-12-02 · 对应 `src/nimi/platform/linux/` 与 `src/nimi/render/cairo.nim`。
> 跨平台总览见 [开发基线](28-remediation-status.md)，未实现与实机验收见 [Linux Backlog](backlog/linux.md)，工程踩坑（Cairo 缓存/`g_error_free`/`g_malloc0`/GStreamer loopback 等）见 [踩坑记录](pitfalls.md)。

---

## 1. 架构与加载策略

Linux 后端通过纯 `dlopen` 动态绑定系统库，构建机无需安装 GTK/WebKit 开发头文件：

- **核心层**（`ffi_core.nim`）：GLib / GObject / GIO / Cairo / Pango / PangoCairo / GdkPixbuf / libnotify（离屏渲染与文本测量仅依赖此层）。
- **GUI 层**（`ffi_gtk.nim`）：GDK3 / GTK3 / X11（原生窗口、输入、IME、菜单、对话框、剪贴板、托盘、快捷键）。
- **WebView 层**（`ffi_webkit.nim`）：按 `libwebkit2gtk-4.1.so.0` → `4.0.so.37` → `4.0.so` 与 `libjavascriptcoregtk` 延迟加载；纯原生应用不依赖 WebKitGTK。
- **音频层**（`gst.nim`）：延迟加载 GStreamer `playbin`/`playbin3`。

所有必需符号通过 `mustBind` 校验，缺失时显式抛出带符号名的 `BackendError`。

## 2. 已实现能力

- **主循环与跨线程唤醒**：`gtk_init_check` + `gtk_main()`；任意线程经 `g_idle_add` 唤醒主上下文执行 `dispatch`。
- **窗口与 Cairo/Pango 渲染**：
  - `GtkWindow` → `GtkBox`（窗口内 `GtkMenuBar` + `GtkDrawingArea` 或 `WebKitWebView`）。
  - Cairo 完整支持矩形/圆角/裁剪、文本（Pango 按绝对像素尺寸渲染，支持 `.family()` 自定义字体名）、`opImage`、`opImageQuad`（复用已缓存整图 surface 裁剪）与 `opPolygon`。
  - 图片缓存使用统一 O(1) 条目+字节预算 LRU（默认 64 MiB，提供 `setImageCacheBudget` / `imageCacheBytes` / `imageCacheStats`）。
  - 动画基于 `g_timeout_add` + 单调时钟 `dt`（钳制 250 ms）。
- **输入、光标与 IME**：
  - 鼠标左右中键（按钮 1/2/3）、多击计数、平滑/离散滚轮与 `Shift+滚轮`、`leave-notify-event`、`key-release-event`、`gdk_cursor_new_from_name`。
  - `ime: true` 启用 `GtkIMMulticontext`，接入 `commit` / `preedit-changed` / `preedit-end` / `retrieve-surrounding` 与光标矩形同步（`delete-surrounding` 返回 false 由 GTK 回退）。
- **WebKitGTK 与媒体代理**：
  - 独立 `WebKitUserContentManager`、`script-message-received::nimi`、异步 `evalFuture`、ephemeral `WebKitWebContext`、默认 Cookie 查询/清理、导航/弹窗/下载/权限回调与 Origin 收紧 CORS。
  - 自定义 `nimi://` scheme 接入 `FileServer`；`<audio>`/`<video>` 经 `window.nimi.fileURL` 走窗口专属 loopback `MediaServer`（128-bit 随机 token + `Host`/CORS 校验），规避 WebKitGTK GStreamer 协议限制。
- **桌面 API、单实例与音频**：
  - 窗口内菜单与右键 `popupMenu`、`GtkFileChooserNative` / `GtkDialog`、文本/HTML/文件/PNG 剪贴板与拖入、`inotify` + `g_unix_fd_add` 文件监视、`libnotify` 通知与点击、`GtkStatusIcon` 托盘、X11 `XGrabKey` 全局快捷键、GDBus MPRIS2 媒体控制、GStreamer 本地音频、XDG Autostart 登录项、D-Bus 自动激活与跨平台本地锁/Unix socket 单实例转发。
- **打包**：`nimi build` 输出 `dist/linux-<arch>/<slug>`、`.desktop` 及 `.deb`（`/opt/<slug>` + `/usr/bin` 软链 + 图标 + 桌面入口）。

## 3. 验证入口

```sh
# Ubuntu 24.04 无头测试（自动发现 42+ 测试文件）
xvfb-run -a dbus-run-session -- ./scripts/test-linux.sh
```

CI（`.github/workflows/linux.yml`）覆盖全部共享/Linux 测试（Cairo 渲染、GTK 生命周期、WebKitGTK、MPRIS、D-Bus 深链、GStreamer `fakesink`）与 `.deb` 包检验；Ubuntu 24.04 arm64 空容器已完成 `.deb` 安装、文档打开与卸载验收。

未实现项（`GtkGLArea`/EGL、Wayland Portal 全局快捷键、AppIndicator/StatusNotifier 托盘、`ATK`/`AT-SPI`、IME `delete-surrounding`、PKGBUILD/AppImage 与 GNOME/KDE 实机验收等）见 [Linux Backlog](backlog/linux.md)。
