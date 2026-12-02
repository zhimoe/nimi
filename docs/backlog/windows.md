# Windows Backlog

> 当前 Preview 已覆盖 Win32 窗口、WebView2/IPC、`nimi://`、GDI 渲染、
> 原生菜单/IME/托盘/通知、文件监视、默认 Cookie 查询/清理与 exe/manifest 打包。
> 以下为尚未完成或仍需实机验收的部分。

## 渲染与窗口

- D3D11/DirectComposition 呈现循环（当前为 GDI + `SetTimer`）。
- 圆角/透明窗口、缩略图工具栏、窗口状态恢复与多屏 DPI 专项。
- `WindowOptions.consumeActivationClick` 的 Windows 行为。

## 输入与桌面 API

- 微软拼音/日语输入法实机验证、候选窗多屏 DPI/滚动定位、TSF/重转换。
- WinRT Toast、SMTC 和真实媒体键验收。通知区域已转发运行中应用的点击回调。
- 当前用户登录项已接入 Run/StartupApproved，注销后登录与任务管理器启停待实机验收。
- 独立会话 Cookie、作为拖放源。
- Power/Network/Secrets、最近文档与 Jump List。

## 打包与发布

- Windows 安装器已接入 Inno Setup 与产物安装检查，仍需正式证书签名验收及自动更新。
- 完成 Windows 11 x64/ARM64 GUI 验收矩阵。现有 ARM64 虚拟机记录和 Windows CI 覆盖见 [验证记录](../32-windows-framework.md#验证)。
- WebView2 Runtime 缺失/Loader 版本与真实页面视觉回归。

详见 [Windows 框架状态](../32-windows-framework.md)。
