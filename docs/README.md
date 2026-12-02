# Nimi 设计文档

> 更新于 2026-11-30 · 开发版 **v0.6.8**（macOS、Windows、Linux 三平台 Preview）。

| 需求 | 入口 |
|---|---|
| 运行第一个应用或构建安装产物 | [快速开始](../README.md#快速开始)、[示例与验证](../examples/README.md)、[官网文档](https://nimi.zhi.moe/docs.html) |
| 查询平台能力和验收状态 | [开发基线](28-remediation-status.md)、[macOS](14-macos-desktop-apis.md)、[Windows](32-windows-framework.md)、[Linux](33-linux-framework.md) |
| 了解当前优先级和任务 | [路线图](05-roadmap.md#当前执行计划)、[Backlog](backlog/README.md) |
| 开发 WebView / 原生 UI | [异步 IPC](29-async-ipc.md)、[原生 UI](03-native-ui.md)、[输入法](24-m6-ime.md) |

## 源码模块导航

每个核心包目录下均提供自包含的职责、入口、依赖边界与独立验证命令说明：

| 模块目录 | 职责边界 |
|---|---|
| [`src/nimi/core/`](../src/nimi/core/README.md) | 应用生命周期、窗口与 WebView 桥接、同步/后台/流式 IPC、VFS 与桌面能力策略 |
| [`src/nimi/ui/`](../src/nimi/ui/README.md) | 原生即时模式 UI 引擎、双遍布局、编辑/IME、虚拟列表与离线 `Tester` |
| [`src/nimi/platform/`](../src/nimi/platform/README.md) | 跨平台契约（`contract`）与 macOS / Windows / Linux 三端宿主实现 |
| [`src/nimi/render/`](../src/nimi/render/README.md) | `Scene` 显示列表渲染器（CoreGraphics / Metal / GDI / Cairo） |
| [`src/nimi/cli/`](../src/nimi/cli/README.md) | `nimi` 命令行工具链（配置、脚手架、TS 生成、热重载与三端打包） |

## 完整索引

| 文档 | 内容 | 适合谁 |
|---|---|---|
| [00 可行性分析](00-feasibility.md) | 代码规模、Nim 能力、原型、风险、工作量、Go/No-Go | 决策者、评审者 |
| [01 架构设计](01-architecture.md) | 分层、模块布局、线程/内存、平台契约、IPC、UI、构建 | 所有实现者 |
| [02 macOS 后端](02-macos-backend.md) | ObjC/AppKit/WKWebView/Surface/Metal/CoreText/打包 | macOS 后端 |
| [03 原生 UI](03-native-ui.md) | Element/arena、布局、scene、文本、输入、控件、Tester | UI/渲染 |
| [04 工具链与 IPC](04-tooling-and-ipc.md) | CLI、配置、模板、TS 生成、打包、更新、插件 | 工具链 |
| [05 实施路线图](05-roadmap.md) | 当前执行计划、验收条件和 M0–M10 历史工作包 | 项目管理 |
| [06 Windows/Linux](06-windows-linux.md) | Win32/WebView2/D3D11、GTK3/WebKitGTK/GL、交叉编译 | 平台后端 |
| [07 API 映射](07-api-mapping.md) | MyGo → Nimi 命名/语义/API 对照 | 迁移者、API 设计 |
| [08 M1 实现状态](08-m1-notes.md) | 已实现内容、崩溃修复、已知限制、下一步 | 实现者、评审者 |
| [09 Nim 实践参考](09-nim-practices.md) | planetis-m/skills 的采用/偏离与落点 | 实现者 |
| [10 M2 实现状态](10-m2-notes.md) | 原生 Surface + 布局/控件/输入/焦点/换行 + Tester/PNG + counter、决策、限制 | 实现者、评审者 |
| [11 M3–M7 状态](11-m3-m7-status.md) | 控件/菜单/对话框/TextInput/DMG 实现记录;剩余项见 backlog | 实现者、评审者 |
| [12 Nimi Notes 验收](12-notes-demo.md) | WebView-first 笔记应用、IPC、菜单、导入导出、自动保存、打包 | 实现者、评审者 |
| [13 官网与 Pages](13-website.md) | 静态官网、`nimi.zhi.moe` 自定义域名、Cloudflare DNS、GitHub Actions 部署 | 实现者、评审者 |
| [14 macOS 桌面 API](14-macos-desktop-apis.md) | 屏幕/主题/窗口/托盘/通知/快捷键/对话框/登录项/首次激活点击;决策、验证与限制 | 实现者、评审者 |
| [15 M5 FileServer](15-m5-file-server.md) | 自定义 `nimi://` scheme、FileServer、深链、Session、资源打包 | 实现者、评审者 |
| [16 M5 文件监视](16-m5-file-watching.md) | FSEvents、文件事件、关闭与后续去抖/忽略规则 | 实现者、评审者 |
| [17 M5 Cookies](17-m5-cookies.md) | WKHTTPCookieStore 查询/清理、异步 block、限制 | 实现者、评审者 |
| [18 macOS CI](18-macos-ci.md) | GitHub Actions 测试/构建/DMG artifact、架构输出 | 实现者、评审者 |
| [19 基础 TextArea](19-m6-textarea.md) | 多行输入、Enter、上下行、点击 caret、限制 | 实现者、评审者 |
| [20 选择与剪贴板](20-m6-selection.md) | Shift 选择、Cmd+A/C/X/V、responder 菜单、限制 | 实现者、评审者 |
| [21 ScrollView](21-m6-scrollview.md) | 垂直滚动、scene clip、命中裁剪、滚轮 | 实现者、评审者 |
| [22 原生 Image](22-m3-image.md) | ImageIO、scene opImage、缓存与限制 | 实现者、评审者 |
| [23 M5 文档](23-m5-document.md) | Document 生命周期、dirty/conflict、FSEvents 外部变更 | 实现者、评审者 |
| [24 M6 IME](24-m6-ime.md) | NSTextInputClient、marked text、候选窗、fallback | 实现者、评审者 |
| [25 碎纸效果](25-shredder.md) | MyGo shader 来源、Nim Verlet 物理、WebGL 纸带渲染、限制 | 实现者、评审者 |
| [26 原生碎纸](26-native-shred.md) | NSTimer 帧驱动、scene 纹理四边形、Metal mask/LayerEffect | 实现者、评审者 |
| [27 项目回检](27-project-review.md) | 2026-11-05 架构/文档/测试回检、已修复项与剩余债务 | 实现者、评审者 |
| [28 整改基线](28-remediation-status.md) | 平台能力矩阵、CI 与实机验收、共享契约、音乐集成 | 所有人 |
| [29 异步 IPC](29-async-ipc.md) | UI 线程同步 dispatch、后台工作池、背压与关闭 | 实现者、评审者 |
| [30 MyGo 能力对照](30-mygo-alignment.md) | v0.10.0/本地快照能力差异、计划校准、examples 回检 | 决策者、评审者 |
| [31 Windows 环境变量工具](31-windows-environment.md) | EnvMan 对等界面、HKCU/系统变量、导入导出 | 实现者、评审者 |
| [32 Windows 框架状态](32-windows-framework.md) | Win32/WebView2/GDI/IME/菜单/打包与验证记录 | 实现者、评审者 |
| [33 Linux 后端](33-linux-framework.md) | GTK3/Cairo/Pango、WebKitGTK、桌面 API、测试与未实现项 | 实现者、评审者 |
| [34 架构审查与补齐路线](34-architecture-audit.md) | 全栈架构评估、P0–P2 源码缺陷清单与 v0.7–v1.0 能力补齐路线图 | 决策者、实现者 |
| [Backlog](backlog/README.md) | Preview 版本范围、平台差距、里程碑状态与后续版本 | 所有人 |

## 阅读说明

- 00–04、06–07 包含设计方案。引用当前 API 时请核对源码与开发基线。
- 实现切片保留当时的决策和日志；实际平台差异及近期任务以开发基线与路线图为入口。
- 原型运行方法见 [spikes](../spikes/README.md)。MyGo 参考版本见 [能力对照](30-mygo-alignment.md)。

## 变更

| 日期 | 变更 |
|---|---|
| 2026-11-04 | 初稿:可行性、架构、macOS、原生 UI、工具链、路线图、Windows/Linux、API 映射;7 个原型 |
| 2026-11-04 | M1 核心切片实现:macOS WebView + IPC + TS 生成 + CLI;新增 08 M1 笔记 |
| 2026-11-04 | M2 第一步:原生 NSView Surface + CoreGraphics/CoreText 静态场景;新增 10 M2 笔记 |
| 2026-11-04 | M3 控件切片(Checkbox/Switch/Slider/Progress/Divider)、M4 剪贴板、M7 .app/DMG/签名;新增 11 状态 |
| 2026-11-05 | 碎纸效果:MyGo Verlet 物理移植到 `effects/shred`,WebGL 纸带 demo;新增 25 |
| 2026-11-05 | 原生碎纸:帧驱动、纹理四边形、Metal mask/LayerEffect;新增 26 |
| 2026-11-05 | 项目回检:renderer 注入、Metal 可移植性、动画语义、可移植测试;新增 27 |
| 2026-11-07 | grapheme/IME range、关闭生命周期、异步 IPC 工作池;新增 29 |
| 2026-11-09 | 对齐 MyGo v0.8.3/本地快照能力、examples 回检;新增 30 |
| 2026-11-22 | Linux 第一切片：GTK3/Cairo/Pango、WebKitGTK、桌面 API、Linux CI;新增 33 |
| 2026-11-22 | macOS 增量：SMAppService/LaunchAgent 登录项、首次激活点击、MyGo `9b0ae9ef` 回检;同步 README、00/02/03/04/05/07/11/14/18/24/28/30/32/33 的状态、规模与测试计数 |
| 2026-11-22 | 官网与 README 改为三平台 Preview;未完成项集中到 `docs/backlog/`，新增 backlog 索引与平台清单 |
| 2026-11-24 | 全量回检文档、官网和计划，补充跨平台快速开始、实现矩阵与 CI 证据。 |
| 2026-11-28 | 发布 v0.2.0：补齐无 GC 跨线程 `SharedQueue`、类型化后台流式 IPC 与 `AbortSignal`、三端内存/动态多挂载点 VFS `FileServer`、桌面宿主标准库（`paths`/`shell`/`log`）及 `zig cc` 跨平台打包。 |
| 2026-11-30 | v0.6.8 开发版补充文档级 IPC 隔离和流控、CLI 发布包源码、标签校验及三平台能力与验收记录。 |
| 2026-11-29 | 发布 v0.6.0：全库架构降熵、规范化归一与单向依赖解耦（拆分 `cli/`、`core/window_*`、`core/ipc_*`、`ui/widgets` 与三端宿主子模块，消除全部逆向依赖）；新增 `scripts/check.sh` 三端 ~2s 静态门禁、`scripts/run_tests.nim` 测试自动发现、核心包局部 `README.md` 及 GitHub Actions 三平台 Release 自动发布工作流。 |
| 2026-12-02 | 完成全栈架构深度审查，新增 [34 架构审查与补齐路线](34-architecture-audit.md)（P0–P2 缺陷清单与分阶段能力补齐计划）。 |
