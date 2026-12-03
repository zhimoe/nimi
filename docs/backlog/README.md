# Nimi Preview Backlog

> 更新于 2026-12-02 · 开发版 **v0.6.8+ Preview**。macOS、Windows、Linux 均已进入 Preview，公开 API 仍可能调整。
> 已实现能力见 [开发基线](../28-remediation-status.md)，已修复的历史缺陷与工程踩坑见 [踩坑记录](../pitfalls.md)。

## 当前优先级

1. **三端 CI 与实机验收**：在 macOS / Windows / Linux 跑通最新回归，记录真实输入法、媒体键、登录项与混合 DPI 实测结果。
2. **IPC 与桌面基建**：补齐双向 `Channel[T]` 与消息批处理、TS 变体联合、按 Session 读写/删除 Cookie、Secrets/Power/Network、Document 自动保存与崩溃恢复。
3. **原生 UI 与 GPU 管线**：推进帧级 Arena/布局缓存、Rope 文本与 Bidi/RTL、通用 Metal/D3D11/GL 合成器及高频桌面控件。
4. **发布与更新**：完成正式证书签名、macOS 公证、Ed25519 自更新与升级回滚验收。

各阶段验收门槛见 [实施路线图](../05-roadmap.md#当前执行计划)。

## 工作清单

| 清单 | 待验证或开发的内容 |
|---|---|
| [核心与工具链](core.md) | 双向 IPC、原生 UI 演进、自更新、示例与 i18n |
| [macOS](macos.md) | Developer ID/公证、通用 Metal、NSAccessibility、真实输入法/媒体键/登录项验收 |
| [Windows](windows.md) | D3D11/DirectComposition、TSF/IME 与混合 DPI、WinRT Toast、签名与实机验收 |
| [Linux](linux.md) | GtkGLArea/EGL、Wayland 快捷键/托盘、AT-SPI、桌面会话实测与 PKGBUILD/AppImage |
