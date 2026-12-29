# Nimi 设计文档

> 更新于 2026-12-29 · v0.9.0+（`main` 分支）。[迁移说明](migration-0.9.md)

| 需求 | 入口 |
|---|---|
| 运行第一个应用或构建安装产物 | [快速开始](../README.md#快速开始)、[示例与验证](../examples/README.md)、[官网文档](https://nimi.zhi.moe/docs.html) |
| 查询平台能力和验收状态 | [开发基线](28-remediation-status.md)、[macOS](14-macos-desktop-apis.md)、[Windows](32-windows-framework.md)、[Linux](33-linux-framework.md) |
| 查阅历史缺陷与工程踩坑 | [代码缺陷与工程踩坑记录](pitfalls.md)、[Nim 实践参考](09-nim-practices.md) |
| 了解后续优先级和未实现项 | [实施路线图](05-roadmap.md)、[Backlog](backlog/README.md)、[三个框架的源码调研](research.md) |
| 开发 WebView / 原生 UI | [异步 IPC](29-async-ipc.md)、[FileServer](15-m5-file-server.md)、[原生 UI 模块](../src/nimi/ui/README.md)、[原生 UI 默认样式规范](design-system/README.md)、[输入法](24-m6-ime.md) |

## 源码模块导航

每个核心包目录下均提供自包含的职责、入口、依赖边界与独立验证命令说明：

| 模块目录 | 职责边界 |
|---|---|
| [`src/nimi/core/`](../src/nimi/core/README.md) | 应用生命周期、窗口与 WebView 桥接、同步/后台/流式 IPC、VFS 与桌面能力策略 |
| [`src/nimi/ui/`](../src/nimi/ui/README.md) | 原生保留式信号 UI 引擎、双遍布局、编辑/IME、虚拟列表与离线 `Tester` |
| [`src/nimi/platform/`](../src/nimi/platform/README.md) | 跨平台契约（`contract`）与 macOS / Windows / Linux 三端宿主实现 |
| [`src/nimi/render/`](../src/nimi/render/README.md) | `Scene` 显示列表渲染器（Metal / D3D11 / Vulkan 及 CoreGraphics / GDI / Cairo） |
| [`src/nimi/cli/`](../src/nimi/cli/README.md) | `nimi` 命令行工具链（配置、脚手架、TS 生成、热重载与三端打包） |

## 完整索引

### 运行基线、规划与避坑（活文档）

| 文档 | 内容 | 适合谁 |
|---|---|---|
| [代码缺陷与工程踩坑记录](pitfalls.md) | Nim/atomicArc、FFI、三端原生、IPC、UI/文本/缓存与 CLI 避坑手册 | 所有贡献者 |
| [开发基线](28-remediation-status.md) | 三平台能力矩阵、自动化与实机验收状态、核心运行时契约 | 所有人 |
| [实施路线图](05-roadmap.md) | 当前阶段计划（0.9 至 1.0）、路线原则与发布门槛 | 项目管理、贡献者 |
| [Backlog](backlog/README.md) | 跨平台与分平台未实现清单及实机验收待办 | 所有人 |
| [原生 UI 默认样式规范](design-system/README.md) | 原生自绘控件色彩、排版、密度、状态、组件与绘制验收规范（附对比度校验脚本） | UI 实现者、设计师 |
| [三个框架的源码调研](research.md) | 对照 `mygo`、`nsh`、`rune` 的架构优先级与实现参考 | 决策者、评审者 |

### 平台与专题实现文档

| 文档 | 内容 | 适合谁 |
|---|---|---|
| [09 Nim 实践参考](09-nim-practices.md) | C 绑定、资源所有权与 API 设计规范落点 | 实现者 |
| [12 Nimi Notes 验收](12-notes-demo.md) | WebView-first 笔记应用、IPC、菜单与打包示例 | 实现者、评审者 |
| [13 官网与 Pages](13-website.md) | 静态官网、`nimi.zhi.moe` 自定义域名与 GitHub Actions 部署 | 维护者 |
| [14 macOS 桌面 API](14-macos-desktop-apis.md) | macOS 屏幕/主题/托盘/通知/快捷键/Now Playing/登录项与实现决策 | macOS 后端 |
| [15 FileServer 与自定义协议](15-m5-file-server.md) | `nimi://` scheme、FileServer、HTTP Range、深链与 Session | WebView/核心 |
| [24 原生 IME](24-m6-ime.md) | NSTextInputClient/IMM32/GtkIMContext、marked text 与 UTF-16 范围 | UI/输入 |
| [25 碎纸效果](25-shredder.md) | Nim Verlet 物理与 WebGL 纸带渲染示例 | 效果/渲染 |
| [26 原生碎纸](26-native-shred.md) | 帧驱动、纹理四边形、macOS Metal mask/LayerEffect | 渲染/Metal |
| [29 异步 IPC 与工作池](29-async-ipc.md) | UI 线程同步 dispatch、后台工作池、独立流式通道与取消语义 | 核心/IPC |
| [32 Windows 后端](32-windows-framework.md) | Win32/WebView2/GDI/IMM32/桌面 API 与交叉打包现状 | Windows 后端 |
| [33 Linux 后端](33-linux-framework.md) | GTK4/Vulkan/Cairo/Pango、WebKitGTK、dlopen 架构与桌面 API 现状 | Linux 后端 |

### 架构概览

| 文档 | 内容 | 适合谁 |
|---|---|---|
| [01 架构设计](01-architecture.md) | `v0.9.0` 分层边界、线程/内存模型、平台契约、GPU 呈现与静态门禁 | 所有实现者 |

## 阅读说明

- 引用当前 API、分层边界、默认样式或平台支持状态时请以源码、[架构设计](01-architecture.md)、[原生 UI 默认样式规范](design-system/README.md) 与 [开发基线](28-remediation-status.md) 为准。
- 历史工程经验与已修复缺陷统一沉淀在 [代码缺陷与工程踩坑记录](pitfalls.md)；早期 M0 草案与过期能力快照已清理。
- 早期可行性原型见 [spikes](../spikes/README.md)。

## 近期里程碑变更

| 日期 | 变更 |
|---|---|
| 2026-11-28 | 发布 v0.2.0：补齐无 GC `SharedQueue`、类型化后台流式 IPC 与 `AbortSignal`、多挂载点 VFS `FileServer`、宿主标准库（`paths`/`shell`/`log`）及 `zig cc` 跨平台构建。 |
| 2026-11-29 | 发布 v0.6.0：全库单向依赖解耦、大文件拆分、`./scripts/check.sh` 三端 ~2s 静态门禁、测试自动发现及 GitHub Actions 三平台 Release 自动发布。 |
| 2026-11-30 | v0.6.8 开发版补齐文档级 IPC 隔离、流式确认、WebView 权限/导航/下载边界、三端原生拖放/剪贴板文件与 PNG/单实例锁及 Inno 安装器。 |
| 2026-12-02 | 完成全栈架构审查与 P0–P2 修复（Modal 拦截、Document ARC 环、FFI 异常防火墙、独立流式通道与零轮询 Watchdog、O(1) 字节预算 LRU、输入/右键/光标/`disabled`、Origin CORS 与 `about:blank` 隔离、`zig rc` 交叉资源嵌入与 `nimi dev` 增强）；统一归档 [踩坑记录](pitfalls.md) 并清理 14 份过期历史切片文档。 |
| 2026-12-04 | 发布 v0.7.0：修复 Windows `host.c` 光标资源类型与 macOS IPC 超时测试竞态，全面升级 README 与官网文档并发布三平台安装包。 |
| 2026-12-08 | 0.8 引入信号驱动的保留式原生 UI 与响应式状态。 |
| 2026-12-28 | 0.9 分支切换至 GTK4、WebKitGTK 6.0 和三端 GPU 窗口呈现。见 [执行记录](backlog/0.9-execution.md)。 |
| 2026-12-29 | 发布 v0.9.0；完成 Phase 1 可观测性与宿主闭环（统一只读语义快照、`-d:nimiAutomation` 实窗通道、逐窗口渲染诊断、Document 自动保存与崩溃恢复、Opt-in Ed25519 签名自更新与体积门禁）；落地 [原生 UI 默认样式规范 v0.2](design-system/README.md)（中性 Slate/Zinc + 经典桌面蓝、macOS SF Pro、全 GPU 原生基础与组合组件库、多分区 `examples/design-gallery`）并全面清理过期历史文档。 |
