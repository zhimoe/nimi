# Nimi Preview Backlog

> 更新于 2026-11-30 · 开发版 **v0.6.8 Preview**。macOS、Windows、Linux 均已进入 Preview，公开 API 仍可能调整。

## 当前优先级

1. **验收与 CI**。复核 macOS seek 回归及后续 DMG 构建，记录三平台实际桌面验收结果。
2. **IPC 与生命周期**。持续验证已接入的导航取消、背压与关闭。进一步实现双向 Channel 和消息批处理。
3. **桌面能力与示例**。跟进通知交互、拖放、媒体键和音乐缓存，按平台约束安排实现。
4. **发布**。验证签名、公证、安装和首次启动，再推进各平台的升级、回滚与分发。

各阶段通过条件见 [实施路线图](../05-roadmap.md#当前执行计划)。实现矩阵与自动化运行记录见 [开发基线](../28-remediation-status.md)。

## 工作清单

| 清单 | 待验证或开发的内容 |
|---|---|
| [macOS](macos.md) | DMG 校验、Developer ID、公证、输入法、媒体键、登录项 |
| [Windows](windows.md) | Windows 11 x64/ARM64、WebView2 Runtime、DPI、IME、安装器 |
| [Linux](linux.md) | GNOME/KDE、Wayland、输入法、托盘和实际安装 |
| [核心与工具链](core.md) | 流式 IPC、原生 UI、工具链、示例与站点 |

## 验收记录

- 为每项可运行能力记录对应示例或自动化测试，标明系统、架构与运行环境。
- 对真实输入法、媒体键、通知交互、签名与安装包记录实测结果。合成输入、Xvfb 与交叉构建分别记录。
- 里程碑 M0–M10 保留在 [路线图](../05-roadmap.md#1-里程碑总览)。初稿工期仅供回顾。
