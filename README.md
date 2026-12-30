<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/logo-dark.svg">
    <img src="site/assets/logo.svg" alt="Nimi" width="174" height="64">
  </picture>
  <p><strong>轻量、原生编译的 Nim 跨平台桌面应用框架</strong></p>
  <p>系统 WebView + 类型化流式 IPC 与自绘原生 UI 双路径，编译为单一原生二进制，无需附带 Chromium 或 Node.js。</p>

  <p>
    <a href="https://github.com/zhimoe/nimi/releases"><img src="https://img.shields.io/badge/release-v1.0.0-e07a3d?style=flat-square" alt="Nimi v1.0.0" /></a>
    <a href="https://github.com/zhimoe/nimi/actions/workflows/macos.yml"><img src="https://img.shields.io/github/actions/workflow/status/zhimoe/nimi/macos.yml?branch=main&label=macOS&style=flat-square" alt="macOS CI" /></a>
    <a href="https://github.com/zhimoe/nimi/actions/workflows/windows.yml"><img src="https://img.shields.io/github/actions/workflow/status/zhimoe/nimi/windows.yml?branch=main&label=Windows&style=flat-square" alt="Windows CI" /></a>
    <a href="https://github.com/zhimoe/nimi/actions/workflows/linux.yml"><img src="https://img.shields.io/github/actions/workflow/status/zhimoe/nimi/linux.yml?branch=main&label=Linux&style=flat-square" alt="Linux CI" /></a>
    <img src="https://img.shields.io/badge/nim-%3E%3D%202.4.0-ffe953?style=flat-square" alt="Nim >= 2.4.0" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT License" /></a>
  </p>

  <p>
    <a href="https://nimi.zhi.moe">官网</a> ·
    <a href="#快速开始">快速开始</a> ·
    <a href="docs/28-remediation-status.md">能力矩阵</a> ·
    <a href="docs/README.md">完整文档</a> ·
    <a href="examples/README.md">示例</a> ·
    <a href="docs/05-roadmap.md#当前执行计划">路线图</a>
  </p>
</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/design-gallery-dark.png">
    <img src="site/assets/design-gallery-light.png" alt="Nimi Design Gallery — 自绘原生 UI Design System v0.2（浅色 / 深色自动适配）" width="840" />
  </picture>
</p>

<table>
  <tr>
    <td align="center" width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="site/assets/envman-dark.png">
        <img src="site/assets/envman.png" alt="EnvMan — 纯 Nim 原生环境变量管理器" width="100%" />
      </picture>
      <sub><strong>EnvMan</strong> · 自绘原生 UI（零 WebView · Windows 注册表 / macOS & Linux 演示模式）</sub>
    </td>
    <td align="center" width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="site/assets/nimi-notes-dark.png">
        <img src="site/assets/nimi-notes.png" alt="Nimi Notes — 系统 WebView + 类型化 IPC Markdown 笔记" width="100%" />
      </picture>
      <sub><strong>Nimi Notes</strong> · 系统 WebView + 类型化 IPC（Markdown 实时预览与原生菜单）</sub>
    </td>
  </tr>
</table>

---

> **当前版本 v1.0.0（`main` 分支）**：macOS、Windows、Linux 三平台均可运行，内置 WebView + 类型化流式 IPC 与 Design System v0.2 自绘原生 UI 双路径。平台能力与验收状态见 [开发基线](docs/28-remediation-status.md)，后续规划见 [Backlog](docs/backlog/README.md)。

## 为什么选择 Nimi

- **原生编译，极低体积**：Nim 编译为 C 并链接本机工具链，配合 `--mm:atomicArc` 与系统自带 WebView，应用无需打包浏览器内核或脚本运行时。
- **双 UI 路径，按需付费**：既可用任意前端技术栈开发 WebView 应用，也可显式引入 `nimi/ui` 编写纯 Nim 自绘界面；纯 WebView 应用零原生 UI 引擎依赖。
- **类型化与流式 IPC**：`bindService` / `bindBackground` 宏在编译期生成 JSON 编解码与 TypeScript 客户端；底层采用无 GC 跨线程 `SharedQueue`，提供独立流式通道、文档级导航取消、1 MiB 确认流控、`AbortSignal` 与结构化 `IpcAppError`。
- **完整桌面宿主能力**：覆盖菜单/右键菜单、托盘、通知与点击回调、全局快捷键、原生对话框、文本/HTML/文件/PNG 剪贴板、原生拖放、多屏与主题、登录项、单实例与 URL 深链、本地音频与系统媒体控制、文件监视、内存/多挂载点 VFS `FileServer`（支持单段 HTTP Range 与 `embedAssets`）及宿主标准库（`nimi/paths`、`nimi/shell`、`nimi/log`）。
- **一体化 CLI 与跨平台分发**：内置 `nimi init / generate / dev / build / doctor`，支持 macOS `.app` / DMG、Windows `.exe` / Inno 安装器（含 `zig cc` + `zig rc` 交叉嵌入图标与 DPI Manifest）与 Linux `.desktop` / `.deb`。

---

## 代码预览

### WebView + 类型化 IPC

```nim
import nimi

type Greeter = ref object

proc greet(self: Greeter, name: string): string =
  "Hello, " & name & "!"

let greeter = Greeter()
bindService(greeter, greet)

const page = """
<h2 id="out">Loading...</h2>
<script>
  window.nimi.call("Greeter.greet", "Nimi").then(msg => {
    document.getElementById("out").textContent = msg;
  });
</script>
"""

app.whenReady(proc() =
  discard newWindow(WindowOptions(
    title: "Hello Nimi",
    width: 640,
    height: 400,
    html: page
  ))
)
app.run()
```

运行 `./nimi generate` 可自动导出对应的 `frontend/nimi.ts` 类型定义与调用客户端；耗时或流式任务可使用 `bindBackground` 注册到后台工作池，页面侧通过 `window.nimi.stream(..., { onChunk, signal })` 消费。

### 自绘原生 UI（保留式信号视图）

```nim
import nimi
import nimi/ui

let page = styleOf(fill(), center(), gap(16))
let big  = styleOf(fontSize(52), bold())

let view = uiView do ():
  let count = newSignal(0)
  column().style(page).children do ():
    text(count).style(big)
    row().style(gap(8)).children do ():
      button("-").onClick do (): count.update(proc(n: int): int = n - 1)
      primaryButton("+").onClick do (): count.update(proc(n: int): int = n + 1)

app.whenReady(proc() =
  discard newWindow(WindowOptions(
    title: "Counter",
    width: 360,
    height: 240,
    content: view
  ))
)
app.run()
```

原生 UI 采用信号驱动的保留式节点树（视图函数仅构建一次，状态更新局部生效），内置 **Design System v0.2**（冷中性 Slate/Zinc + 经典桌面蓝，支持 Light / Dark / Neutral / Warm / High Contrast 主题与 Standard / Compact 双密度）、全套基础与组合桌面控件（`card` / `alert` / `formField` / `stepper` / `segmented` / `tabs` / `sidebarItem` / `accordion` / `selectDropdown` / `modalDialog` / `toastBanner`）、flex 盒模型、Modal 遮罩、文本编辑与三端 IME、固定行高 `virtualList`、O(1) 字节预算 LRU 图像/文本缓存，以及可在无头 CI 中验证交互与离屏截图的 `Tester`。

---

## 平台支持矩阵

| 平台 | WebView | 原生渲染与文本 | 音频 / 媒体控制 | 打包产物 |
|---|---|---|---|---|
| **macOS** (12+) | WKWebView | Metal / CoreGraphics / CoreText | AVFoundation / Now Playing | `.app`、DMG（支持 dylib 捆绑与签名公证） |
| **Windows** (10/11) | WebView2 | D3D11 + DirectComposition / GDI / WIC | WaveOut + MF / SMTC | `.exe`（含 Manifest/图标）、绿色版、Inno 安装器 |
| **Linux** (X11/Wayland) | WebKitGTK 6.0 | GTK4 / Vulkan / Cairo / Pango | GStreamer / MPRIS2 | 二进制、`.desktop`、`.deb` |

> 详细能力边界、CI 运行记录与实机验收项见 [开发基线](docs/28-remediation-status.md#自动化与实机验收)。

---

## 快速开始

### 环境要求

| 平台 | 依赖 |
|---|---|
| **通用** | [Nim](https://nim-lang.org/) `>= 2.4.0` 与本机 C 工具链 |
| **macOS** | macOS 12+、Xcode Command Line Tools |
| **Windows** | MinGW-w64（GCC、G++ 与 Windows SDK 头文件）。WebView 窗口需系统安装 WebView2 Runtime |
| **Linux** | GTK ≥ 4.14。默认构建需要 Vulkan 开发包，WebView 需要 WebKitGTK 6.0 和 libsoup 3 |

<details>
<summary>Ubuntu 24.04 构建与运行依赖</summary>

```sh
sudo apt install libgtk-4-1 libwebkitgtk-6.0-4 libsoup-3.0-0 libvulkan-dev libnotify4 \
  gstreamer1.0-plugins-base gstreamer1.0-plugins-good
```

</details>

0.8 项目升级至 `v0.9.0` 前请阅读 [0.9 迁移说明](docs/migration-0.9.md)。

### 方式一：使用已发布的 CLI 包

从 [GitHub Releases](https://github.com/zhimoe/nimi/releases) 下载对应平台的 `nimi-cli-*` 压缩包并解压（已内置同版本 `src/`，保持 `nimi` 可执行文件与 `src/` 同目录）：

```sh
./nimi init my-app
./nimi generate my-app
./nimi dev my-app
```

> Windows PowerShell 下将 `./nimi` 替换为 `.\nimi.exe`。

### 方式二：从源码构建

```sh
git clone https://github.com/zhimoe/nimi.git
cd nimi
nim c -o:nimi src/nimi/cli.nim
./nimi doctor

# 运行 WebView + 类型化 IPC 示例
./nimi generate examples/hello
./nimi dev examples/hello

# 运行自绘原生 UI 示例
nim c -r --path:src examples/counter-native/main.nim

# 打包当前平台发布产物（输出至 dist/<平台>-<架构>/）
./nimi build examples/hello
```

<details>
<summary>Windows PowerShell 源码构建命令</summary>

```powershell
git clone https://github.com/zhimoe/nimi.git
cd nimi
nim c -o:nimi.exe src/nimi/cli.nim
.\nimi.exe doctor
.\nimi.exe generate examples/hello
.\nimi.exe dev examples/hello
nim c -r --path:src examples/counter-native/main.nim
.\nimi.exe build examples/hello
```

</details>

---

## 架构概览

Nimi 严格保持**单向分层与零逆向耦合**：平台后端不依赖 `core`，`core` 不依赖 `ui`。

```text
nimi.nim (facade)
  └─► core/         应用生命周期、窗口/桥接、同步/后台/流式 IPC、VFS FileServer、桌面策略
        └─► platform/contract.nim   主线程专属跨平台宿主契约
              └─► darwin | windows | linux   三端原生翻译层

nimi/ui (按需导入)
  └─► scene/        平台无关显示列表（rect / text / clip / image / imageQuad / polygon）
        └─► render/ Metal | D3D11 | Vulkan | CPU
```

### 核心源码导航

| 模块 | 职责说明 |
|---|---|
| [`src/nimi/core/`](src/nimi/core/README.md) | 生命周期、窗口/WebView 桥接、同步与后台流式 IPC、VFS `FileServer`、宿主标准库 |
| [`src/nimi/platform/`](src/nimi/platform/README.md) | 跨平台宿主契约 `contract.nim` 与 Darwin / Windows / Linux 后端实现 |
| [`src/nimi/ui/`](src/nimi/ui/README.md) | 原生保留式信号 UI 引擎、布局、控件、文本编辑/IME、虚拟列表与 `Tester` |
| [`src/nimi/render/`](src/nimi/render/README.md) | `Scene` 显示列表渲染器（Metal / D3D11 / Vulkan 与 CPU 回退）与 LRU 缓存 |
| [`src/nimi/cli/`](src/nimi/cli/README.md) | `nimi` CLI（脚手架、TS 绑定生成、热重载与三端打包） |

---

## 示例与验证

仓库内置 **15 个可运行示例**，覆盖从最小闭环到完整桌面应用（完整说明见 [examples/README.md](examples/README.md)）：

| 示例 | 展示重点 |
|---|---|
| [`hello`](examples/hello) | 三平台 WebView、可信来源隔离、preload、下载与类型化 IPC |
| [`notes`](examples/notes) | WebView-first 完整笔记应用：Markdown 实时预览、自动保存、原生菜单与打包 |
| [`design-gallery`](examples/design-gallery) | **Native UI Design System v0.2 全功能展厅**：Light/Dark/Neutral/HC 主题、双密度、全部基础与组合控件、数据表格与设置工作台 |
| [`counter-native`](examples/counter-native) / [`widgets-native`](examples/widgets-native) | 保留式信号原生 UI、布局、基础控件、图片、滚动视图、焦点与离屏 `Tester` |
| [`form-native`](examples/form-native) | 多行文本输入、选区/剪贴板、撤销重做、原生菜单对话框与三端 IME |
| [`desktop-native`](examples/desktop-native) | 原生拖放、文件与 PNG 剪贴板、通知点击、多屏、托盘与全局快捷键 |
| [`protocol-native`](examples/protocol-native) / [`watch-native`](examples/watch-native) / [`document-native`](examples/document-native) | 自定义 `nimi://` 协议、HTTP Range、三端文件监视、文件关联与外部冲突检测 |
| [`music`](examples/music) | 原生音乐播放器：虚拟列表、三端音频解码、系统媒体控制与 Subsonic |
| [`envman`](examples/envman) | 跨平台环境变量管理器：原生 UI、PATH 展开与差异预览、Windows 注册表与 UAC 提权（macOS/Linux 自动演示模式） |
| [`shredder`](examples/shredder) / [`shred-native`](examples/shred-native) / [`shred-metal`](examples/shred-metal) | WebGL 碎纸物理、跨平台原生纹理四边形动画与 macOS Metal 离屏/特效管线 |

### 门禁与测试

```sh
# 约 2 秒完成 macOS / Linux / Windows 三端静态类型与 UnusedImport 检查
./scripts/check.sh

# 运行当前平台自动发现测试套件
./scripts/test.sh
```

---

## 文档导航

0.9 的测试文件数、Knit 首帧和安装包预演结果见[验收记录](docs/backlog/0.9-execution.md)。后续架构建议见[源码调研](docs/research.md)。

### 核心文档

| 文档 | 内容 |
|---|---|
| [开发基线](docs/28-remediation-status.md) | 三平台能力矩阵、自动化与实机验收状态、运行时契约 |
| [工程踩坑手册](docs/pitfalls.md) | Nim/`atomicArc`、FFI、三端原生与 UI/IPC 防回归指南 |
| [实施路线图](docs/05-roadmap.md) | 0.9 至 1.0 执行计划、路线原则与 1.0 发布门槛 |
| [原生 UI 默认样式规范](docs/design-system/README.md) | 原生自绘控件色彩、排版、密度、状态与组件验收规范 |
| [Backlog](docs/backlog/README.md) | 跨平台与分平台未实现项及实机验收清单 |
| [异步 IPC 与工作池](docs/29-async-ipc.md) | 同步/后台/独立流式通道、取消语义与背压设计 |
| [FileServer 与自定义协议](docs/15-m5-file-server.md) | `nimi://`、内存 VFS、单段 Range 与媒体地址代理 |

### 架构与平台参考

- 总体设计：[架构设计](docs/01-architecture.md) · [原生 UI 模块](src/nimi/ui/README.md) · [CLI 工具链](src/nimi/cli/README.md) · [Nim 实践参考](docs/09-nim-practices.md)
- 平台后端：[macOS 桌面 API](docs/14-macos-desktop-apis.md) · [Windows 后端](docs/32-windows-framework.md) · [Linux 后端](docs/33-linux-framework.md) · [原生 IME](docs/24-m6-ime.md)
- 完整目录：[docs/README.md](docs/README.md)

---

## 致谢与许可

- 本项目采用 [MIT License](LICENSE) 开源。
- Nimi 的分层架构理念、JS Bridge、TypeScript 绑定与部分桌面协议设计受 [MyGo](https://github.com/egoist/mygo)（MIT License, Copyright (c) 2026 MyGo contributors）启发；Nimi 为独立的 Nim 语言原生实现，详见 [架构调研](docs/research.md)。
