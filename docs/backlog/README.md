# Nimi Backlog

> 更新于 2026-12-29 · `v0.9.0` 已发布（`main` 分支）。[迁移说明](../migration-0.9.md)
> 已落地能力见 [开发基线](../28-remediation-status.md)，四阶段实施计划见 [实施路线图](../05-roadmap.md)，已修复的历史缺陷与工程踩坑见 [踩坑记录](../pitfalls.md)。

## 当前优先级（v0.9 → v1.0）

1. **Phase 1（`v0.9.5`）生产宿主闭环与可观测性（✅ 已合入）**：统一只读语义快照、`-d:nimiAutomation` 实窗控制通道、每窗口渲染诊断环形缓冲、产物大小门禁、`Document` 自动保存与崩溃恢复、Opt-in `nimi/updater`（Ed25519 验签 + 原子替换与回滚）、Design System v0.2 与基础/组合组件库。
2. **Phase 2（`v0.10.0`）IPC 2.0 与桌面三件套**：双向背压流控 `Channel[T]` 与消息批处理、TS 变体联合、显式 `Session`（Cookie/协议根/权限隔离）与声明式能力矩阵、`Secrets`/`Power`/`Network`。
3. **Phase 3（`v0.11.0`）原生 UI 内核与无障碍**：O(K) 局部布局截断、显式状态机 + `Attempt` 令牌、三端原生无障碍（`NSAccessibility`/`UIA`/`AT-SPI`）、可变行高虚拟列表与 `Tree`/`SplitPane`/虚拟化 `Table`。
4. **Phase 4（`v1.0.0`）发布与实机签收**：API 冻结、正式证书签名与 macOS 公证、干净机器升级回滚与真机多语种 IME / 混合 DPI 验收。

各阶段验收门槛见 [实施路线图](../05-roadmap.md)。

## 工作清单

| 清单 | 待验证或开发的内容 |
|---|---|
| [核心与工具链](core.md) | 双向 IPC、原生 UI 演进、自更新、示例与 i18n |
| [macOS](macos.md) | Developer ID/公证、通用 Metal、NSAccessibility、真实输入法/媒体键/登录项验收 |
| [Windows](windows.md) | D3D11/DirectComposition、TSF/IME 与混合 DPI、WinRT Toast、签名与实机验收 |
| [Linux](linux.md) | GtkGLArea/EGL、Wayland 快捷键/托盘、AT-SPI、桌面会话实测与 PKGBUILD/AppImage |
