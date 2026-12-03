# Nimi

**用 Nim 重实现 [MyGo](https://github.com/egoist/mygo) 的桌面应用框架。**

> [官网](https://nimi.zhi.moe) · **开发版 v0.6.8 Preview**（`main`） · [已发布 v0.6.0](https://github.com/zhimoe/nimi/releases/tag/v0.6.0)
>
> **Preview**：macOS、Windows、Linux 三平台均可运行。API 仍可能调整；
> 查看 [平台能力与验证](docs/28-remediation-status.md)、[实施路线图](docs/05-roadmap.md#当前执行计划) 和 [项目 backlog](docs/backlog/README.md)。

Nimi 保留 MyGo 的架构与开发体验——系统 WebView + 类型化 IPC + 自绘原生 UI +
一套桌面 API——但用 Nim 编写，不依赖 cgo，也不依赖 Go 运行时。

## Preview 能力

- **三平台后端**：macOS（AppKit / WKWebView / CoreGraphics / CoreText）、
  Windows（Win32 / WebView2 / GDI）、Linux（GTK3 / WebKitGTK / Cairo / Pango）。
- **两条 UI 路径**：系统 WebView 承载页面，或完全自绘的原生 UI；两者共享窗口生命周期、
  菜单和事件。原生 UI 提供布局、滚动、文本输入和 Tester。
- **类型化与流式 IPC**提供 `bindService`、`bindBackground`、跨线程事件推送和 TypeScript 类型生成。流式请求归属发起它的顶层文档，导航时取消。每个请求保留一个待确认分块，上限 1 MiB，支持异步分块处理与 `AbortSignal`。
- **桌面 API 与宿主基建**：菜单与原生右键弹出菜单（`popupMenu`）、托盘、通知、全局快捷键、文件对话框、剪贴板、屏幕、主题、Now Playing、登录项、单实例/深链、降噪文件监视、VFS 静态内嵌与多挂载点 `FileServer`、OS Shell 集成（`nimi/shell`）、规范化数据目录与便携模式（`nimi/paths`）、脱敏滚动日志（`nimi/log`）、窗口尺寸位置记忆（`autosaveName`）及平台能力探针（`app.supports`）。
- **打包与跨平台构建**：macOS `.app`（自动捆绑第三方 `.dylib`） / DMG / 签名与公证钩子，Windows exe / manifest / `zig cc` 交叉编译绿色版与 Inno Setup 脚本，Linux `.desktop` / `.deb`，并提供 GitHub Actions 三平台 Release 自动构建与资产发布。
- **验证**由 `./scripts/check.sh` 执行三平台静态检查。测试运行器自动发现 macOS 39、Linux 42、Windows 46 个测试文件，环境与实际运行结果见 [开发基线](docs/28-remediation-status.md#自动化与实机验收)。

## WebView 与桌面集成

- `webViewAvailable()` 可在 `app.run()` 前探测系统 WebView。页面加载后，`win.eval(js, callback)` 在主线程回传 JSON 或错误，`win.evalFuture(js)` 返回 `Future[JsonNode]`。两者都会等待 JavaScript Promise。需要 Nim 类型时可用 `evalAs[T]` 或 `evalAsFuture[T]`。
- 在 `app.run()` 前检查 `app.requestSingleInstanceLock()`，第二次启动返回 `false` 时退出。主实例通过 `app.onSecondInstance` 收到参数和工作目录，深链同时传给 `app.onOpenURL`。
- `app.setOpenAtLogin` 在 Windows 使用当前用户的启动项，在 Linux 使用 XDG Autostart。`app.wasOpenedAtLogin()` 可识别登录启动。Windows 本地播放使用 `nimi/audio`，通过 `setNowPlaying` 和 `onMediaCommand` 接入系统媒体控制。
- 页面从 `WindowOptions.files` 加载媒体时，可将 `window.nimi.fileURL("/track.mp3")` 用作 `<audio>` 或 `<video>` 的地址。磁盘资源支持单段 HTTP Range 和分块读取。详见 [FileServer](docs/15-m5-file-server.md)。

## 为什么

- **Nim 的形态**：编译为 C、ARC/atomicArc、小二进制、强宏能力、直接 C/ObjC FFI。
- **MyGo 的形态**：系统 WebView、类型化 Go↔TS IPC、自绘原生 UI、完整桌面 API。
- **目标**：在 Nim 里得到同样的低开销、单二进制、跨平台桌面开发体验。

Nimi 不是 Go 源码兼容层，也不是 MyGo 的分支维护；它是一个独立的 Nim 重实现。

## 快速开始

需要 Nim 2.4+ 和 C 工具链。下列命令检出开发分支 `main`，从仓库根目录运行。要复现已发布的版本，把克隆命令中的 `--branch main` 改为 `--branch v0.6.0`。

| 平台 | 环境 |
|---|---|
| macOS | macOS 12+、Xcode Command Line Tools |
| Windows | GCC/MinGW 工具链。运行网页窗口需要 WebView2 Runtime。 |
| Linux | GTK3 和桌面会话。运行网页窗口需要 WebKitGTK 4.1（后端也支持 4.0）。 |

### macOS / Linux

```sh
git clone --branch main https://github.com/zhimoe/nimi.git
cd nimi
nim c -o:nimi src/nimi/cli.nim
./nimi doctor

# WebView + 类型化 IPC
./nimi generate examples/hello
./nimi dev examples/hello

# 原生 UI
nim c -r --path:src examples/counter-native/main.nim

# 在当前平台打包
./nimi build examples/hello
```

Ubuntu 24.04 运行示例所需的常用依赖：

```sh
sudo apt install libgtk-3-0t64 libwebkit2gtk-4.1-0 libnotify4 \
  gstreamer1.0-plugins-base gstreamer1.0-plugins-good
```

### Windows PowerShell

```powershell
git clone --branch main https://github.com/zhimoe/nimi.git
cd nimi
nim c -o:nimi.exe src/nimi/cli.nim
.\nimi.exe doctor
.\nimi.exe generate examples/hello
.\nimi.exe dev examples/hello
nim c -r --path:src examples/counter-native/main.nim
.\nimi.exe build examples/hello
```

默认构建目录为 `examples/hello/dist/<平台>-<架构>/`。macOS 输出 `.app` 和 DMG，Windows 输出嵌入 manifest 的 exe 与 WebView2 Loader，安装 Inno Setup 后可用 `--installer` 构建安装器。Linux 输出程序和 `.desktop`，装有 `dpkg-deb` 时也生成 `.deb`。

macOS 使用 `./scripts/test.sh`。Linux headless 依赖和 Windows CI 测试入口见 [验证指南](examples/README.md#自动化验证)。

### 使用发布的 CLI 压缩包

从 [GitHub Releases](https://github.com/zhimoe/nimi/releases) 下载目标平台的 CLI 压缩包。v0.6.8 的发布工作流把匹配版本的框架源码放在压缩包的 `src/` 中。解压后保持二进制和 `src/` 在同一目录，在该目录运行 `./nimi init demo`、`./nimi generate demo` 和 `./nimi dev demo`。Windows PowerShell 下将 `./nimi` 换成 `.\nimi.exe`。应用由本机 Nim 和 C 工具链编译。

对于 v0.6.0 的 CLI 压缩包，另行检出 `v0.6.0` 源码，将环境变量 `NIMI_LIB` 设为该检出中 `src/` 的绝对路径。macOS/Linux 使用 `export NIMI_LIB=/absolute/path/nimi/src`，Windows PowerShell 使用 `$env:NIMI_LIB = 'C:\path\to\nimi\src'`。

## 示例

| 示例 | 内容 |
|---|---|
| [`hello`](examples/hello) | WKWebView/WebView2/WebKitGTK 页面、可信来源、preload、下载与类型化 IPC |
| [`counter-native`](examples/counter-native) | 原生布局、鼠标、键盘、Tab/Enter、Tester |
| [`widgets-native`](examples/widgets-native) | Checkbox、Switch、Slider、Progress、Image、ScrollView |
| [`form-native`](examples/form-native) | TextInput/TextArea、菜单、文件/消息对话框、IME |
| [`desktop-native`](examples/desktop-native) | 原生拖放、文件和图片剪贴板、通知点击、屏幕与托盘 |
| [`protocol-native`](examples/protocol-native) | 自定义 `nimi://` scheme 与 FileServer |
| [`watch-native`](examples/watch-native) | 文件监视（FSEvents / inotify / ReadDirectoryChangesW） |
| [`document-native`](examples/document-native) | 系统文件关联、拖入打开、保存与外部修改 |
| [`notes`](examples/notes) | WebView-first 完整应用：Markdown、搜索、自动保存、打包 |
| [`music`](examples/music) | 原生 UI + 音频 + 队列/会话 + Subsonic |
| [`environment`](examples/environment) | Windows 环境变量工具与桌面集成 |
| [`shredder`](examples/shredder) | WebGL 碎纸效果 + Nim Verlet 物理 |
| [`shred-native`](examples/shred-native) | CoreGraphics/GDI/Cairo 纹理四边形与帧驱动 |
| [`shred-metal`](examples/shred-metal) | Metal mask/LayerEffect |

完整清单与验收路径见 [examples/README.md](examples/README.md)。

## 文档

| 文档 | 内容 |
|---|---|
| [可行性分析](docs/00-feasibility.md) | 代码规模、Nim 能力评估、原型结果与工作量 |
| [架构设计](docs/01-architecture.md) | 分层、线程/内存模型、平台契约、IPC、原生 UI |
| [macOS 后端](docs/02-macos-backend.md) | ObjC runtime、AppKit、WKWebView、Surface、CoreText、打包 |
| [原生 UI](docs/03-native-ui.md) | Element/arena、布局、scene、文本、输入、控件、Tester |
| [工具链与 IPC](docs/04-tooling-and-ipc.md) | CLI、配置、TS 生成、打包、插件与测试 |
| [实施路线图](docs/05-roadmap.md) | 当前执行顺序、验收条件与 M0–M10 历史范围 |
| [开发基线](docs/28-remediation-status.md) | 平台能力矩阵与 CI / 实机验证记录 |
| [踩坑记录](docs/pitfalls.md) | Nim/ARC、FFI、三端原生与 UI/IPC 工程避坑手册 |
| [Windows/Linux](docs/06-windows-linux.md) | Win32/WebView2、GTK3/WebKitGTK 与跨平台设计 |
| [API 映射](docs/07-api-mapping.md) | MyGo → Nimi 命名与语义对照 |
| [Backlog](docs/backlog/README.md) | Preview 版本范围、平台差异与后续工作 |
| [文档索引](docs/README.md) | 所有设计、实现、验证与平台文档 |

从 [文档索引](docs/README.md) 查找使用指南、平台细节和历史设计。

## 仓库结构

```text
nimi/
├── .github/workflows/      # macOS / Linux / Windows CI、Pages 部署与三端 Release 构建
├── docs/                   # 设计、实现与 backlog
│   └── backlog/            # Preview 版本范围与平台差异
├── scripts/                # check.sh（三端静态门禁）、test.sh / run_tests.nim（测试自动发现）
├── site/                   # 官网（GitHub Pages）
├── src/nimi/
│   ├── core/               # app / window_* / ipc_* / ipcpool / fileserver / menu / dialog / paths / log / shell
│   ├── platform/
│   │   ├── contract.nim    # 唯一跨平台宿主契约（辅以 loop / bridge / scheme / accel / unsupported）
│   │   ├── darwin/         # ObjC / AppKit / WKWebView / surface / menu / shortcuts / watch / nowplaying
│   │   ├── windows/        # Win32 / WebView2 / GDI / IME / window / desktop / clipboard / shortcuts / watch
│   │   └── linux/          # dlopen(ffi_*) / GTK3 / WebKitGTK / ime / webview / menu / mpris / gst / watch
│   ├── scene/              # rect / text / clip / image / imageQuad / polygon display list
│   ├── render/             # cg / cairo / gdi / metal
│   ├── text/               # CoreText / Pango / GDI 测量、grapheme 与换行
│   ├── effects/            # 可复用视觉物理效果（shred 等）
│   ├── ui/                 # node / widgets / layout / paint / editor / input / view / tester
│   ├── cli/                # config / init / generate / dev / doctor / winres / build_{macos,windows,linux}
│   └── cli.nim             # nimi CLI 入口（version 统一自 src/nimi/version.nim）
├── tests/                  # 核心框架单元测试（零业务示例反向耦合）
├── examples/               # 14 个可运行验收示例（含各自独立测试套件）
└── spikes/                 # 早期可行性原型
```

公开仓库不包含 `mygo/`。本地开发时可把 MyGo v0.10.0 的只读副本放在
`mygo/` 用于架构对照；当前能力盘点快照是 `9b0ae9ef`。

## 许可与致谢

- Nimi 的 JS bridge、TypeScript 运行时、协议、模板与文档设计参考自
  [MyGo](https://github.com/egoist/mygo)，MIT License，
  Copyright (c) 2026 MyGo contributors。
- MyGo 的架构思想（分层、主线程调度、typed IPC、scene display list、
  CPU/GPU 双渲染器）是 Nimi 的基础。
- Nimi 自身代码采用 [MIT License](LICENSE)。
