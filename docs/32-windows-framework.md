# Windows 后端现状

> 更新于 2026-12-02 · 对应 `src/nimi/platform/windows/` 与 `src/nimi/render/gdi.nim`。
> 跨平台总览见 [开发基线](28-remediation-status.md)，未实现与实机验收见 [Windows Backlog](backlog/windows.md)，工程踩坑（`host.c` 双缓冲、IMM32 重入、WSL 目录选择、`zig rc` 等）见 [踩坑记录](pitfalls.md)。

---

## 1. 后端契约与窗口生命周期

- 基于 `platform/unsupported.nim` 构造默认契约并覆写已实现接口，缺口操作显式抛 `UnsupportedBackendError`。
- `Backend.shutdown` 幂等释放剩余窗口、message-only 派发窗口、回调与残留 `WM_QUIT`，按实例所有权隔离重复初始化失败。
- 创建与 `setSize` 按 96 DPI 逻辑客户区像素换算物理像素并调整非客户区；`setPosition` 使用物理桌面坐标。支持动态 `setResizable`、最大化/全屏恢复（保留原 style/placement 与客户区 DIP）、`isVisible/isMinimized/isMaximized`、`getSize/getPosition` 与 DWM 深色标题栏（`setAppearance`）。

## 2. 桌面 API、输入与 IME

- **文件与消息对话框**：`IFileOpenDialog` / `IFileSaveDialog`（Unicode、多选、扩展名过滤；目录模式移除 `FOS_FORCEFILESYSTEM` 兼容 WSL 共享路径）；自定义按钮消息框使用 `TaskDialogIndirect`。
- **原生菜单与右键弹出**：每窗口独立 `HMENU`/`HACCEL` 与版本化命令路由，支持快捷键校验与父菜单联动禁用；支持 `popupMenu`。
- **键鼠、光标与 IME**：
  - 完整接入左右中键、修饰键、纵横滚轮（`WM_MOUSEHWHEEL` / `Shift+滚轮`）、`WM_MOUSELEAVE`（`TrackMouseEvent`）、`WM_KEYUP` 与 `WM_SETCURSOR`。
  - `WM_CAPTURECHANGED` / `WM_CANCELMODE` / `WM_KILLFOCUS` 触发 `cancelInput` 并清理待配对 UTF-16 高代理项与未提交组合串。
  - IMM32 读取组合串/提交串/UTF-16 光标与子句属性，定位候选窗带 `syncingIme` 重入保护，消费 `WM_IME_CHAR` 防二次提交。
- **剪贴板与拖放**：支持 UTF-8 文本、HTML（`CF_HTML`）、文件与 PNG 剪贴板（严格校验 UTF-8/NUL 并区分占用错误），以及原生文件/文本/链接拖入。
- **系统集成**：显示器枚举与动态加载 `GetDpiForMonitor`、主题/强调色监听、全局快捷键（`RegisterHotKey`）、`ReadDirectoryChangesW` 文件监视、系统托盘（Explorer 重启自动恢复）、通知与点击回调、Run/`StartupApproved` 登录项、命名互斥锁+管道单实例转发、WAV/Media Foundation + `waveOut` 音频与 SMTC 媒体控制。

## 3. 渲染与帧驱动

- `host.c` 维护每窗口持久化 `NimiBackbuffer`（`HDC` + `HBITMAP`），仅客户区尺寸变更时重建并于 `WM_NCDESTROY` 释放。
- 默认 GPU 窗口通过 D3D11 和 DirectComposition 呈现，支持文字、图像和局部刷新，遇到不支持的场景回退 GDI。
- GDI 完整支持矩形/圆角/边框/裁剪、`opText`（含半透明遮罩与 mono CJK `NSimSun` 回退）、`opPolygon`、`opImage`（WIC 解码 32bpp PBGRA + `AlphaBlend`）与 `opImageQuad`。
- 图片缓存已升级为统一 O(1) 条目+字节预算 LRU（默认 64 MiB，经 `render/gdi.nim` 暴露 `setImageCacheBudget` / `imageCacheBytes` / `imageCacheStats`）。
- 动画帧驱动基于 Win32 `SetTimer`（~15.6 ms 分辨率）+ 单调时钟 `dt`（钳制 250 ms）。

## 4. WebView2 与打包分发

- 内置 WebView2 SDK `1.0.4314.35` 头文件与 x64/arm64 `WebView2Loader.dll`；异步初始化期间排队 load/eval 并记录可见状态，提前关窗安全回收迟到 controller。
- 支持 `nimi://app/...`（映射到 `https://app.local/...` 并接入 `FileServer` 与单段 HTTP Range）、`evalFuture`、可信来源隔离、preload、导航/弹窗/下载/权限回调与默认 profile Cookie 查询/清理。
- `nimi build` 输出 GUI 子系统 `.exe`（`--passL:-Wl,--subsystem,windows`）、复制对应架构 `WebView2Loader.dll`，并通过 `cli/winres.nim`（支持 `zig rc` / `windres` / `llvm-rc`）在原生与 `zig cc` 交叉构建下均嵌入图标与 `PerMonitorV2`/`longPathAware` Manifest；支持 `--installer` 生成 Inno Setup 安装器。

## 5. 验证入口

- 静态门禁：`./scripts/check.sh`（覆盖 Windows 目标静态检查）。
- 交叉构建：`./scripts/windows-cross-build.sh [amd64|arm64]`，以及本地 `tests/test_cli_windows.nim`（验证 ICO/Manifest 与 `zig rc` 编译 `.res`）。
- Windows CI（`.github/workflows/windows.yml`）运行 57 个测试文件（含 Win32 host、GDI、IME、WebView2 IPC/`nimi://`、桌面 API、环境变量集成与 CLI/Inno 构建）；Windows 11 ARM64 VM 已通过环境变量 GUI 与 Inno 安装/文件关联/卸载验收。

未实现项（DirectComposition 硬件实测、TSF/UIA、WinRT Toast、MSVC 适配、正式签名与混合 DPI 实机验收等）见 [Windows Backlog](backlog/windows.md)。
