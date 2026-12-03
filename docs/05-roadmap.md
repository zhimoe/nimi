# 实施路线图

> 更新于 2026-12-02 · 当前基线 **v0.6.8+ Preview**（三平台静态门禁与 P0/P1/P2 地基修复已完成）。
> 已实现的平台能力与验收证据见 [开发基线](28-remediation-status.md)，分平台待办清单见 [Backlog](backlog/README.md)，工程避坑指南见 [踩坑记录](pitfalls.md)。

---

## 当前执行计划

| 阶段 | 目标版本 | 核心重点 | 验收门槛 |
|---|---|---|---|
| **阶段 1：三平台 CI 与桌面验收** | v0.7.0 | 推送并跑通最新三端 CI（含 Cairo/GDI/WebView2 实测）、补齐真机 IME/媒体键/登录项/混合 DPI 人工验收、收敛公开 Preview API | 三端 CI 全绿，记录真实桌面环境验收报告与打包安装结果 |
| **阶段 2：IPC 演进、桌面基建与分发闭环** | v0.8.0 | 双向 `Channel[T]` 与消息批处理、TS 变体联合（Discriminated Union）、独立 Session/Cookie 读写删、Secrets/Power/Network API、Document 自动保存/崩溃恢复/最近文档、Linux Wayland 快捷键与 StatusNotifier 托盘、Ed25519 签名自更新、正式证书签名与 macOS 公证 | 真实证书签名/公证包在干净机器完成安装、升级与回滚；核心桌面 API 覆盖三端单测 |
| **阶段 3：原生 UI 内核升级与 GPU 合成** | v0.9.0+ | UI 分层哈希 ID + 帧级 Arena 复用 + 完整 Flexbox（`flex-shrink`/`wrap`/`zIndex`/锚点定位）；文本 Rope 缓冲 + 原生段落命中 + Bidi/RTL；扩展 `Scene` 原语并建设通用 Metal / D3D11+DirectComposition / OpenGL 合成器与 VSync；高频桌面控件（Table/Tree/Tabs/Select/SplitPane/Popover/Toast、可变行高虚拟列表、属性过渡动画） | CPU/GPU 渲染器 golden 一致，千行动态列表稳定 60fps，空闲 CPU ≈ 0% |
| **阶段 4：无障碍、i18n 与质量体系** | v1.0+ | `NSAccessibility` / `UIAutomation` / `AT-SPI` 无障碍接入；ICU/CLDR 国际化与消息目录生成；兼容 `MYGO_AUTOMATION` 自动化 Socket、真机 GUI E2E 与输入延迟/内存/帧率回归基准 | VoiceOver/屏幕阅读器可操作核心控件，建立持续回归性能基线 |

---

## 路线原则

1. **纵向切片优先**：每个阶段以“可运行的示例 + 自动化回归测试”验收，拒绝只有空壳模块的横向铺开。
2. **严守单向依赖**：`platform/**` 不得依赖 `core/*`，`core/*` 不得依赖 `ui/*`；纯 WebView 应用不连带编译原生 UI 引擎。
3. **测试与文档同步**：新增或变更公开 API 时同步更新 [开发基线](28-remediation-status.md)、[Backlog](backlog/README.md) 与回归测试；修复严重缺陷后将根因归档至 [踩坑记录](pitfalls.md)。
4. **实机验收与合成测试区分**：离屏渲染、Xvfb、交叉编译和合成输入不替代真实桌面会话、真实多语种 IME、物理媒体键与生产证书签名验收。

---

## 1. 里程碑总览

> M0–M9 的基础纵向切片均已进入 Preview，完整能力矩阵以 [开发基线](28-remediation-status.md) 为准；以下仅保留各方向尚未完成的收口范围。

| 里程碑方向 | 当前状态 | 剩余未收口核心项 |
|---|---|---|
| **WebView / IPC（原 M1/M5）** | ✅ 基础切片完成 | 双向 `Channel[T]`、消息批处理、TS 变体联合、多 scheme/缓存策略、按 Session 读写/删除 Cookie |
| **原生 UI 与文本（原 M2/M3/M6）** | 🟡 Preview | 帧级 Arena/布局缓存、Rope 文本缓冲、Bidi/RTL、通用 GPU 合成器（Metal/D3D11/GL）、高级桌面控件（Table/Tree/Tabs/Select 等）、无障碍（NSAccessibility/UIA/AT-SPI） |
| **桌面 API（原 M4/M5）** | 🟡 Preview | Secrets/Keychain、Power/App Nap、Network/Proxy、Document 自动保存/崩溃恢复/最近文档、拖放源、Wayland Portal 快捷键、AppIndicator/StatusNotifier 托盘 |
| **打包与分发（原 M7/M8/M9）** | 🟡 Preview | Ed25519 签名自动更新与增量回滚、DMG 视觉布局、正式 Developer ID 公证与 Windows 代码签名、Linux PKGBUILD/AppImage |
| **扩展生态（原 M10）** | ⬜ 长线规划 | i18n（CLDR/消息目录）、通用跨平台混音/流式音频、兼容 `MYGO_AUTOMATION` 的 GUI 自动化与性能基线、官方插件与可选浏览器/WASM 后端 |

---

## 2. 1.0 发布门槛（Definition of Done）

- macOS / Windows / Linux 三平台 CI 全绿，无已知 P0 崩溃、内存泄漏或跨平台契约缺失。
- WebView IPC 与 TypeScript 生成协议稳定版本化；原生 UI 覆盖高频桌面表单/列表/弹层场景。
- 真实中日韩 IME 候选窗、基础无障碍与多屏混合 DPI 通过实机验收。
- 正式签名/公证安装包、自动更新与回滚在干净系统验收通过。
- 上游能力对照与差异持续在 [MyGo 能力对照](30-mygo-alignment.md) 中维护（当前快照 `9b0ae9ef`）。
