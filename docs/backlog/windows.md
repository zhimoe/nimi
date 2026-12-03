# Windows Backlog

> Windows 后端尚未完成或仍需实机验收的事项。已实现能力见 [开发基线](../28-remediation-status.md) 与 [Windows 框架状态](../32-windows-framework.md)。

## 渲染与窗口

- D3D11 / DirectComposition 呈现循环与 VSync（当前为持久化双缓冲 GDI + `SetTimer`）。
- 圆角/透明窗口、缩略图工具栏与多屏混合 DPI 坐标校准专项。
- `WindowOptions.consumeActivationClick` 的 Windows 行为。

## 输入与桌面 API

- 微软拼音/日语输入法实机验证、候选窗多屏 DPI/滚动定位、TSF/重转换与 `UIAutomation` 无障碍。
- WinRT Toast、SMTC 与物理媒体键实机验收。
- 当前用户登录项注销后自动拉起与任务管理器启停实机验收。
- 独立会话 Cookie 读写/删除、作为拖放源、Power/Network/Secrets、最近文档与 Jump List。

## 打包与发布

- 正式证书代码签名验收、自动更新与升级回滚，以及 MSVC `rc.exe`/`link.exe` 适配。
- 完成 Windows 11 x64 / ARM64 完整 GUI 验收矩阵（含 WebView2 Runtime 缺失引导与真实页面视觉回归）。
