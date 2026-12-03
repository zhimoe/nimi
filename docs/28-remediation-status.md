# 开发基线与验收状态

> 更新于 2026-12-02 · 当前开发版 **v0.6.8+ Preview**（`main`），最新正式发布 **[v0.6.0](https://github.com/zhimoe/nimi/releases/tag/v0.6.0)**（`fdffc03`）。
> 踩坑与缺陷防回归记录见 [代码缺陷与工程踩坑记录](pitfalls.md)，后续规划见 [实施路线图](05-roadmap.md#当前执行计划) 与 [Backlog](backlog/README.md)。

---

## 平台能力

| 能力 | 当前三平台实现（macOS / Windows / Linux） | 验证与验收边界 |
|---|---|---|
| **WebView 与脚本求值** | WKWebView / WebView2 / WebKitGTK 4.1(4.0)；运行时探测、`evalFuture`、异步 Promise 求值、可信来源隔离（显式 `allowBlank`）、preload、导航/弹窗/下载/权限回调 | `test_eval_and_range_webview` 覆盖真实跨端口 HTTP 隔离、iframe、导航与下载；三端 CI 通过 |
| **类型化与流式 IPC** | `bindService`（UI 线程）、`bindBackground` / `bindBackgroundService`（有界工作池 + 独立流式通道）、结构化 `IpcAppError(kind, hint)`、文档级导航取消、单向分块确认（1 MiB/块）、`AbortSignal`、条件变量 watchdog、TS 生成（结构体/枚举/数组/`Option`/`Table`） | `test_ipc`、`test_ipc_pool`、`test_eval_and_range_webview`；双向 `Channel[T]`、批处理与变体联合 TS 映射在 [Backlog](backlog/core.md) |
| **FileServer 与文件监视** | CoW 快照多挂载点 VFS + `embedAssets` 编译期校验、磁盘分块读取与单段 HTTP Range、Origin 收紧 CORS、`window.nimi.fileURL`（Linux loopback 媒体代理）；FSEvents / `ReadDirectoryChangesW` / inotify | `test_fileserver`、`test_document` 与原生 WebView seek 验证 |
| **原生 UI、文本与渲染** | CoreGraphics/CoreText、Win32 GDI（持久化双缓冲）/WIC、GTK3 Cairo/Pango；flex 盒模型、Modal 遮罩拦截、左右中键/修饰键/`mouseLeave`/`keyUp`/`setCursor`/`.disabled()`、自定义 `.family()` 字体、UAX #29 grapheme 二分换行与选区、固定行高虚拟列表、O(1) 字节预算 LRU（64 MiB）图像与文本缓存、macOS Metal 碎纸专用管线 | `test_ui`、`test_render`、`test_cache`、`test_unicode`、`test_platform_contract`；通用 GPU 合成器、Arena/Rope、无障碍与更多控件在 [路线图](05-roadmap.md) |
| **原生 IME** | macOS `NSTextInputClient`、Windows `IMM32`、Linux `GtkIMContext`；共享引擎处理 marked text 与 UTF-16 范围 | `test_ime`、`test_windows_input_native` 覆盖合成输入；真实中日韩候选窗与混合 DPI 待人工实机验收 |
| **桌面 API 与媒体** | 菜单与右键弹出菜单、托盘、通知及点击回调、全局快捷键、原生对话框、文本/HTML/文件/PNG 剪贴板、原生拖放、屏幕/主题、三端登录项、显式单实例锁与 URL 深链、原子保存 Document、本地音频与系统媒体控制（AVFoundation+NowPlaying / WaveOut+MF+SMTC / GStreamer+MPRIS2） | `desktop-native`、`document-native`、`test_login_and_single_instance`、`test_audio`；登录拉起审批、真实媒体键与 Wayland 托盘/快捷键待实机验收或演进 |
| **工具链与分发** | `nimi init/generate/dev/build/doctor`；`nimi dev` 编译失败保活+进程树清理+自动重跑 `generate`；macOS `.app`/DMG/签名公证钩子、Windows exe/manifest/`zig rc` 交叉资源嵌入/Inno 安装器、Linux `.desktop`/`.deb`、GitHub Actions 三平台 Release 工作流 | `test_cli_windows`（含 `zig rc`）、三端空环境/虚拟机安装包首次启动验收通过；生产证书签名、公证与自动更新待补齐 |

平台细化文档：[macOS 桌面 API](14-macos-desktop-apis.md)、[Windows 后端](32-windows-framework.md)、[Linux 后端](33-linux-framework.md)、[异步 IPC](29-async-ipc.md)、[MyGo 能力对照](30-mygo-alignment.md)。

---

## 自动化与实机验收

| 通道 | 覆盖范围 | 最新状态 |
|---|---|---|
| **本地三端静态门禁** | `./scripts/check.sh`（macOS / Linux / Windows 静态类型 + `UnusedImport`） | 2026-12-02 全部通过（~2s） |
| **macOS 自动化套件** | `./scripts/test.sh`（自动发现 **39** 个测试文件，含 P0/P1/P2 回归与 `test_cache`） | 2026-12-02 全量通过 |
| **Linux CI / 容器套件** | Ubuntu 24.04 + Xvfb/D-Bus（自动发现 42+ 测试文件、CLI 与 `.deb` 校验） | 2026-11-30 全绿；P0–P2 改动已过 Linux 静态检查，待推送后 CI 复跑 Cairo/WebKitGTK 运行期 |
| **Windows CI / 交叉构建** | `windows-latest`（46+ 测试文件、WebView2/GDI/IME/CLI/Inno）与 macOS `zig cc`/`zig rc` 交叉构建 | 2026-11-29 CI 全绿，2026-12-01 Win11 ARM64 VM 完成 Inno 安装验收；P0–P2 改动已过 Windows 静态检查与 `zig rc` 单测，待推送后 CI 复跑 |
| **人工实机验收重点** | 真实中日韩 IME 候选窗、物理媒体键、登录项系统审批、GNOME/KDE 原生 Wayland、正式证书签名与 macOS 公证 | 持续按 [Backlog](backlog/README.md) 追踪 |

---

## 核心运行时契约

- **线程模型**：应用状态、控件树、服务注册与平台操作均遵循**主线程契约**。后台结果通过 `postMain` 投递，跨线程数据经 `SharedQueue`/`SharedBytes` 传递（不跨线程共享 ARC 托管对象）。
- **IPC 边界**：`bindService` 在 UI 线程同步执行（适合短小状态/UI 操作）；耗时 I/O 与计算使用 `bindBackground`/`bindBackgroundService`（有界工作池 + 独立流式通道，支持超时、文档导航取消与单块 1 MiB 确认流控）。超时/取消为协作式，不会强杀阻塞中的工作线程。
- **持久化与存储**：Document 保存采用同目录临时文件写入后原子替换（保留普通权限、失败保留 dirty），不提供断电 fsync 或崩溃恢复副本；Cookie API 当前面向默认 store（查询/清空），按 Session 读写与单项删除尚未实现。
- **渲染与测试边界**：当前三端通用渲染器为 CPU 路径（CoreGraphics / GDI / Cairo），Metal 仅服务 macOS 碎纸专用管线；单元测试与离屏渲染不能替代真实窗口、系统输入法、网络、音频与正式签名包验收。
