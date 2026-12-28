# 开发基线与验收状态

> 更新于 2026-12-28 · v0.9.0（`main` 分支）。[迁移说明](migration-0.9.md)
> 踩坑与缺陷防回归记录见 [代码缺陷与工程踩坑记录](pitfalls.md)，后续规划见 [实施路线图](05-roadmap.md#当前执行计划) 与 [Backlog](backlog/README.md)。

---

## 平台能力

| 能力 | 当前三平台实现（macOS / Windows / Linux） | 验证与验收边界 |
|---|---|---|
| **WebView 与脚本求值** | WKWebView / WebView2 / WebKitGTK 6.0；运行时探测、`evalFuture`、异步 Promise 求值、可信来源隔离（显式 `allowBlank`）、preload、导航/弹窗/下载/权限回调 | `test_eval_and_range_webview` 覆盖真实跨端口 HTTP 隔离、iframe、导航与下载；三端 CI 通过 |
| **类型化与流式 IPC** | `bindService`（UI 线程）、`bindBackground` / `bindBackgroundService`（有界工作池 + 独立流式通道）、结构化 `IpcAppError(kind, hint)`、文档级导航取消、单向分块确认（1 MiB/块）、`AbortSignal`、条件变量 watchdog、TS 生成（结构体/枚举/数组/`Option`/`Table`） | `test_ipc`、`test_ipc_pool`、`test_eval_and_range_webview`；双向 `Channel[T]`、批处理与变体联合 TS 映射在 [Backlog](backlog/core.md) |
| **FileServer 与文件监视** | CoW 快照多挂载点 VFS + `embedAssets` 编译期校验、磁盘分块读取与单段 HTTP Range、Origin 收紧 CORS、`window.nimi.fileURL`（Linux loopback 媒体代理）；FSEvents / `ReadDirectoryChangesW` / inotify | `test_fileserver`、`test_document` 与原生 WebView seek 验证 |
| **原生 UI、文本与渲染** | CoreGraphics/CoreText、Win32 GDI（持久化双缓冲）/WIC、GTK4 Cairo/Pango；flex 盒模型、Modal 遮罩拦截、左右中键/修饰键/`mouseLeave`/`keyUp`/`setCursor`/`.disabled()`、自定义 `.family()` 字体、UAX #29 grapheme 二分换行与选区、固定行高虚拟列表、O(1) 字节预算 LRU（64 MiB）图像与文本缓存、Metal、D3D11 和 Vulkan 窗口呈现 | `test_ui`、`test_render`、`test_cache`、`test_unicode`、`test_platform_contract`；GPU 实机覆盖、Arena/Rope、无障碍与更多控件在 [路线图](05-roadmap.md) |
| **原生 IME** | macOS `NSTextInputClient`、Windows `IMM32`、Linux `GtkIMContext`；共享引擎处理 marked text 与 UTF-16 范围 | `test_ime`、`test_windows_input_native` 覆盖合成输入；真实中日韩候选窗与混合 DPI 待人工实机验收 |
| **桌面 API 与媒体** | 菜单与右键弹出菜单、托盘、通知及点击回调、全局快捷键、原生对话框、文本/HTML/文件/PNG 剪贴板、原生拖放、屏幕/主题、三端登录项、显式单实例锁与 URL 深链、原子保存 Document、本地音频与系统媒体控制（AVFoundation+NowPlaying / WaveOut+MF+SMTC / GStreamer+MPRIS2） | `desktop-native`、`document-native`、`test_login_and_single_instance`、`test_audio`；登录拉起审批、真实媒体键与 Wayland 托盘/快捷键待实机验收或演进 |
| **工具链与分发** | `nimi init/generate/dev/build/doctor`；`nimi dev` 编译失败保活+进程树清理+自动重跑 `generate`；macOS `.app`/DMG/签名公证钩子、Windows exe/manifest/`zig rc` 交叉资源嵌入/Inno 安装器、Linux `.desktop`/`.deb`、GitHub Actions 三平台 Release 工作流 | `test_cli_windows`（含 `zig rc`）、三端空环境/虚拟机安装包首次启动验收通过；生产证书签名、公证与自动更新待补齐 |

平台细化文档：[macOS 桌面 API](14-macos-desktop-apis.md)、[Windows 后端](32-windows-framework.md)、[Linux 后端](33-linux-framework.md)、[异步 IPC](29-async-ipc.md)、[MyGo 能力对照](30-mygo-alignment.md)。

---

## 自动化与实机验收

| 通道 | 覆盖范围 | 最新状态 |
|---|---|---|
| 静态检查 | `./scripts/check.sh` | 覆盖 Darwin、Windows、Linux 的类型和未使用导入 |
| macOS | 48 个文件，WKWebView、Metal、DMG | Metal 设备缺失时，必须另查本机报告 |
| Linux | 52 个文件，Ubuntu 24.04、Xvfb、Weston、D-Bus、Lavapipe | 实体显卡及桌面宿主待验收 |
| Windows | 57 个文件，WebView2、GDI、WARP、DirectComposition 和 Inno | 真实显卡、混合 DPI 待验收 |
| 客户端与安装包 | Knit 使用本次检出的 Nimi 源码。Release 空标签运行安装测试 | [分提交记录](backlog/0.9-execution.md) |

数量来自 `nim r scripts/run_tests.nim --list --target:darwin`，另两端分别用 `linux` 和 `windows`。含示例及共享用例，不可相加。独立的窗口、托盘和安装任务另计。

## 核心运行时契约

- **线程模型**：应用状态、控件树、服务注册与平台操作均遵循**主线程契约**。后台结果通过 `postMain` 投递，跨线程数据经 `SharedQueue`/`SharedBytes` 传递（不跨线程共享 ARC 托管对象）。
- **IPC 边界**：`bindService` 在 UI 线程同步执行（适合短小状态/UI 操作）；耗时 I/O 与计算使用 `bindBackground`/`bindBackgroundService`（有界工作池 + 独立流式通道，支持超时、文档导航取消与单块 1 MiB 确认流控）。超时/取消为协作式，不会强杀阻塞中的工作线程。
- **持久化与存储**：Document 保存采用同目录临时文件写入后原子替换（保留普通权限、失败保留 dirty），不提供断电 fsync 或崩溃恢复副本；Cookie API 当前面向默认 store（查询/清空），按 Session 读写与单项删除尚未实现。
- **窗口呈现** 默认尝试 Metal、D3D11 + DirectComposition、Vulkan + GDK。无可用设备、无法表达的绘制操作或显式软件模式会使用 CoreGraphics、GDI 或 Cairo。只有硬件路径记录才能证明 DMA-BUF 导入成功。详见 [Linux 后端](33-linux-framework.md)。
