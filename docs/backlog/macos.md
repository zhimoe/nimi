# macOS Backlog

> macOS 后端尚未完成或仍需真机验收的事项。已实现能力见 [开发基线](../28-remediation-status.md) 与 [macOS 桌面 API](../14-macos-desktop-apis.md)。

## WebView 与协议

- 扩展 WebKit 权限类型与页面事件，补齐 GPU 进程 ID。
- 完整的页面导航失败回调与连续导航验收。
- 每窗口多 scheme 注册与自定义协议缓存策略。

## 原生 UI、渲染与输入

- 通用 Metal scene 合成器与 VSync/CVDisplayLink 帧循环（当前 Metal 仅服务碎纸专用管线）。
- `NSAccessibility` / VoiceOver 无障碍支持。
- 真实拼音/日文/韩文输入法、Character Viewer 与候选窗人工验收。

## 桌面 API

- 通知移除与可配置的前台展示策略。
- 系统托盘图标/模板图、快捷键冲突提示、多屏窗口迁移。
- 剪贴板自定义格式、作为拖放源、窗口输入区域（`SetInputRegion`）。
- Power/App Nap、Network/Proxy、Keychain/Secrets、最近文档、Dock 菜单/徽标/弹跳/图标。
- 常开菜单与徽标对齐等高级菜单能力。
- 真实媒体键/控制中心与 `.app` 登录项系统审批实机验收。

## 打包与发布

- DMG 自定义背景与图标布局。
- 真实 Developer ID 签名与 `notarytool` 公证验证，在干净机器验收首次启动、升级与回滚。
- 自动更新（Ed25519 manifest/delta）与更新窗口。

详见 [MyGo 能力对照](../30-mygo-alignment.md)。
