# 实施路线图（v0.9 → v1.0）

> 更新于 2026-12-29 · 当前已发布 `v0.9.0`（`main` 分支，三平台 CI 与 `knit` 集成全绿）。[迁移说明](migration-0.9.md)
> 已实现的平台能力与验收证据见 [开发基线](28-remediation-status.md)，分平台待办清单见 [Backlog](backlog/README.md)，三框架对照调研见 [源码调研](research.md)，工程避坑指南见 [踩坑记录](pitfalls.md)。

---

## 核心定位与设计护城河

相比 `mygo`、`nsh`、`rune` 等大型跨端框架，Nimi 刻意将核心体量控制在 ~3–5 万行 Nim 内，守住四条差异化红线：

1. **按需付费与极小产物**：纯 WebView 应用零原生 UI / 渲染引擎依赖（`hello` 与 `knit` DMG 保持 ~2–3 MB 级），CI 对产物大小与首帧设硬门槛。
2. **单向分层与静态门禁**：`platform/**` 严禁依赖 `core`/`ui`/`render`/`paths`，`core/**` 严禁依赖 `render`/`ui`；所有 `{.cdecl.}` FFI 入口必须经异常防火墙拦截，由 `scripts/check.nim` 在三平台强制阻断回归。
3. **专注三端桌面**：聚焦 macOS / Windows / Linux 桌面体验与原生编译性能，不引入移动端/TUI/自研全套字体引擎等高复杂度包袱。
4. **可观测与确定性优先**：先做统一语义树、实窗自动化、按窗口渲染诊断与显式状态机，再用真实下游应用（`knit`、`notes`、`document-native`、`music`）作为金丝雀验收。

---

## 0.9 → 1.0 四阶段执行计划

| 阶段 | 目标版本 | 核心重点 | 验收门槛 |
|---|---|---|---|
| **Phase 1：生产宿主闭环与可观测性** | `v0.9.5` | ① 统一只读语义快照（供 `Tester` / 自动化 / 读屏共用）与 `-d:nimiAutomation` 实窗控制通道（release 默认剔除）；② `presenter.nim` 按窗口渲染诊断环形缓冲 + 二进制体积门禁；③ Opt-in `nimi/updater`（Ed25519 验签全包更新 + 原子替换 + 失败回滚）；④ `Document` 自动保存与崩溃恢复副本 | `knit` 与 `document-native` 可通过自动化通道完成实窗回归；损坏清单/错误签名 100% 拒绝且回滚可启动；编辑强杀重启可恢复；`hello`/`counter-native` 体积在红线内 |
| **Phase 2：IPC 2.0、Session 隔离与桌面三件套** | `v0.10.0` | ① 双向背压流控 `Channel[T]`（滑动字节窗口 ack、关窗/导航代际立即唤醒）与消息批处理；② TS 变体联合（Discriminated Union）与可选参数生成；③ 显式 `Session`（隔离 Cookie/协议根/缓存/权限）+ 声明式能力权限矩阵（应用声明 ∩ 宿主授权、未知默认拒绝）；④ Opt-in 系统 `Secrets`（Keychain/Credential Manager/Secret Service）、`Power` 与 `Network/Proxy` | 慢消费者下未确认字节严格有界、旧页面无法唤醒新流；双 Session 同名 Cookie 完全隔离；生成代码通过 `tsc` 穷尽分支校验；`music` 实测密钥库与断网/代理恢复 |
| **Phase 3：原生 UI 内核提速、无障碍与高频控件** | `v0.11.0` | ① O(K) 局部布局截断（固定尺寸子树改字不触发整树重排）+ `hitDirty` 按需 rehover；② 显式状态机 + `Attempt` Fencing Token 收口焦点/IME/悬停/拖放；③ 基于 Phase 1 语义快照接入三端原生无障碍（`NSAccessibility` / `UI Automation` / `AT-SPI`）并统一 UTF-8/UTF-16 选区方向与跨屏 IME 候选窗坐标；④ 可变行高虚拟列表 + 6 个高频桌面控件（`Table`、`Tree`、`Tabs`、`Select/Combobox`、`SplitPane`、`Popover/Toast`），将 `examples/environment` 迁移至保留式信号 UI | 随机编辑与全量布局差分 0 分歧；十万行可变行高列表稳定滚动且保持焦点/锚点；AppKit/UIA/AT-SPI 实测 CJK+Emoji 选区与公告；`environment` 全量迁移通过 |
| **Phase 4：稳定性冻结与发布体系收口** | `v1.0.0` | ① 公开 API 冻结审查（`nimi`、`nimi/ui`、`nimi/reactive`、`nimi/style`、`nimi/cli`）；② 正式证书签名、macOS Developer ID 公证、Windows 代码签名与干净机器安装/升级/回滚验收；③ 三端真机多语种 IME（拼音/双拼/日文/韩文）与混合 DPI 签收；④ 官网多页文档、三端截图与体积/首帧/内存基准发布 | 三平台 CI 全绿、零已知 P0 崩溃/泄漏；生产签名包干净机器升级回滚验收通过；实机 IME 与混合 DPI 签收归档 |

---

## 路线原则

1. **纵向切片优先**：每个阶段以“可运行的示例 / `knit` 金丝雀 + 自动化回归测试”验收，拒绝空壳模块横向铺开。
2. **严守单向依赖与按需付费**：新增能力（`updater`、`automation`、`secrets` 等）一律作为 Opt-in 模块或编译期开关，不得增加未导入应用的二进制体积。
3. **测试与文档同步**：新增或变更公开 API 时同步更新 [开发基线](28-remediation-status.md)、[Backlog](backlog/README.md) 与回归测试；修复严重缺陷后将根因归档至 [踩坑记录](pitfalls.md)。
4. **实机验收与合成测试区分**：离屏渲染、Xvfb、交叉编译和合成输入不替代真实桌面会话、真实多语种 IME、物理媒体键与生产证书签名验收。

---

## 里程碑状态总览

> `v0.9.0` 已完成三端 GPU 窗口呈现（Metal / D3D11+DirectComposition / Vulkan+GDK）、GTK4 + WebKitGTK 6.0 迁移、全栈安全/FFI/分层审计修复，以及三平台 Release 与 `knit` 集成验证。

| 方向 | 当前状态 | 下一阶段重点 |
|---|---|---|
| **可观测性与实窗自动化** | ✅ Phase 1 完成 | 统一只读语义快照、`-d:nimiAutomation` 控制通道、每窗口渲染诊断环形缓冲、CI 体积与零泄漏门禁已合入 |
| **持久化与自更新** | ✅ Phase 1 完成 | `Document` 自动保存与崩溃恢复、`nimi/updater` Ed25519 验签全包更新与原子回滚已合入 |
| **WebView / IPC 与安全** | 🟡 0.9 已稳固 | Phase 2：双向流控 `Channel[T]`、批处理、TS 变体联合、显式 `Session` 与声明式能力矩阵 |
| **桌面系统能力** | 🟡 0.9 已稳固 | Phase 2：`Secrets/Keychain`、`Power`、`Network/Proxy`、拖放源、Wayland Portal 快捷键 |
| **原生 UI、文本与无障碍** | 🟡 Design System v0.2 已落地 | 已完成 [默认样式规范 v0.2](design-system/README.md)、基础与组合控件（`segmented`/`tabs`/`selectDropdown`/`accordion`/`modalDialog`/`toastBanner`/`card`/`alert`/`stepper` 等）与多分区 `design-gallery`；Phase 3 继续推进 O(K) 局部布局截断、显式状态机、三端无障碍、可变行高虚拟列表与 `Tree`/`SplitPane`/`Table` 虚拟化 |
| **打包、签名与生态** | 🟡 0.9 已稳固 | Phase 4：正式证书签名/公证、干净机升级回滚验收、i18n 与官网多页文档 |

---

## 1.0 发布门槛（Definition of Done）

- macOS / Windows / Linux 三平台 CI 与 `knit` 集成测试全绿，无已知 P0 崩溃、内存泄漏或跨平台契约缺失。
- 实窗自动化回归、二进制体积与首帧门禁接入 CI 并持续稳定。
- WebView IPC（含双向流控与 TS 生成）及原生保留式 UI 公开 API 稳定版本化。
- 真实中日韩 IME 候选窗、三端基础无障碍与多屏混合 DPI 通过实机签收。
- 正式签名/公证安装包及 Ed25519 签名自更新在干净系统完成安装、升级与回滚验收。
