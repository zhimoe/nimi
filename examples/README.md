# Nimi 示例与验证

在仓库根目录运行 `nim c -r --path:src examples/<示例>/main.nim`。也可用
`./nimi dev examples/<示例>`（Windows PowerShell 用 `.\nimi.exe`）。
各示例的 GUI 和系统集成依赖 [平台运行环境](../README.md#快速开始)。

| 示例 | 验证内容 |
|---|---|
| [hello](hello) | 三平台 WebView、类型化 IPC、可信页面 preload、链接和下载策略 |
| [design-gallery](design-gallery) | Native UI Design System v0.2 多分区组件展厅：4 主题、2 密度、全部基础与组合组件、数据表格与设置工作台 |
| [counter-native](counter-native) | 原生 UI、布局、键鼠、Tester |
| [form-native](form-native) | TextInput/TextArea、菜单、对话框和原生 IME |
| [widgets-native](widgets-native) | Checkbox、Switch、Slider、Progress、Image、ScrollView |
| [protocol-native](protocol-native) | 自定义 `nimi://` 协议与 FileServer |
| [watch-native](watch-native) | FSEvents、ReadDirectoryChangesW、inotify |
| [document-native](document-native) | `.nimidoc` 文件关联、拖入打开、保存和外部冲突 |
| [desktop-native](desktop-native) | 原生拖放、文件与图片剪贴板、通知点击、显示、主题和托盘 |
| [envman](envman/README.md) | 跨平台原生环境变量管理器：PATH 展开、差异预览、备份回滚、Windows 注册表与 UAC 提权（非 Windows 自动演示模式） |
| [notes](notes/README.md) | WebView Markdown 笔记、外部链接、IPC、原生菜单和导入导出 |
| [music](music/README.md) | 三平台本地音频、拖入曲目、媒体控制、队列和 Subsonic |
| [shredder](shredder) | WebView/WebGL 与 Nim 碎纸物理 |
| [shred-native](shred-native) | CoreGraphics/GDI/Cairo 纹理四边形与帧驱动 |
| [shred-metal](shred-metal) | macOS Metal mask 与 LayerEffect |

Image 和 ScrollView 演示位于 `widgets-native`。沿用 `NIMI_SMOKE=image` 和
`NIMI_SMOKE=scroll` 触发对应路径。

## 桌面交互

- `hello` 启动后显示 preload 状态，点击 GitHub 链接会打开系统浏览器。下载链接把样例保存到现有的 Downloads 目录。
- `desktop-native` 接收拖入的文件、链接和文本。可复制已拖入的文件，或复制和读取剪贴板图片。点击 **Notify** 后点击系统通知，窗口会显示 **Notification clicked**。macOS 建议使用已打包的应用验证系统授权和点击。
- 安装 `document-native` 后，从系统“打开方式”选择 Nimi Document 打开 `.nimidoc`。可拖入文件，或使用窗口内的 **Open…**。
- `notes` 将外部链接交给系统浏览器，`music` 可以把本地音频文件拖到窗口中加入队列。

## 自动化验证

| 平台 / 阶段 | 测试与 CI 构建 |
|---|---|
| 三端静态门禁 | `./scripts/check.sh` 在 ~2s 内完成 `darwin`、`linux`、`windows` 静态编译与 `UnusedImport` 零警告校验，同时校验 `nimi.nimble` 与 `src/nimi/version.nim` 版本一致。 |
| macOS | `./scripts/test.sh` 自动发现并运行测试文件（支持 `--core-only` 与子串过滤）。[macOS CI](../.github/workflows/macos.yml) 构建并校验 `desktop-native`、`protocol-native`、`notes`、`music`、`shred-native`、`shred-metal` 的 DMG。 |
| Windows | [Windows workflow](../.github/workflows/windows.yml) 运行 Windows 测试并构建 `hello` 与 `environment`。本地可用 Zig 执行 `./scripts/windows-cross-build.sh amd64` 或 `arm64` 验证全套交叉编译。 |
| Linux | `./scripts/test-linux.sh` 运行 Linux 测试（无显示环境时自动接入 Xvfb + D-Bus，依赖见 [Linux 安装说明](../docs/migration-0.9.md#linux)）。[Linux CI](../.github/workflows/linux.yml) 构建 6 个示例并检查 `.deb`。 |
| 版本发布 | 推送 `v*` 标签触发 [Release workflow](../.github/workflows/release.yml)。构建后由独立任务安装 Hello 和 Document，验证启动与文件关联，再上传产物。 |

0.9 的测试文件数、Knit 集成、安装预演和实机待验项见[验收记录](../docs/backlog/0.9-execution.md)。
