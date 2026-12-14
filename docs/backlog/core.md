# Core and Tooling Backlog

> 跨平台 IPC、原生 UI、桌面基建、工具链与示例的**未实现项**。已落地能力见 [开发基线](../28-remediation-status.md)。

## IPC 与 WebView

- 带窗口流控 ack 的双向 `Channel[T]` 与消息批处理。
- 变体对象（discriminated union）与可选参数的自动 TypeScript 映射。
- 扩展已接入的页面权限回调，按 WebKit / WebView2 运行时版本补齐可用权限与测试。
- 自定义路由的异步流式响应、多 scheme/多 root 与缓存策略。
- 按 Session 隔离的 Cookie 写入与单项删除 API。

## 桌面基建与文档

- 系统级 **Secrets / Keychain**、**Power**（电源/休眠抑制）、**Network / Proxy** 状态感知。
- Document 完整闭环：Autosave 定时器、崩溃恢复副本、最近文档列表、冲突 diff UI。
- 作为拖放源（Drag Source）能力。

## 原生 UI 与渲染

- 内核深化（已落地 `nimi/reactive` 细粒度信号图、`nimi/style` 样式即数据、`nimi/ui/retained` 扁平保留树 + Scene 子树重放 + `Tester` 诊断）：后续补齐 tight-dirty 固定尺寸局部布局截断、Flexbox `flex-shrink`/`flex-wrap`/`zIndex` 与锚点定位，并逐步将 `examples/environment` 迁移到保留式信号 API。
- 文本管线：Rope / Piece Table 缓冲、平台原生段落命中（CoreText/DirectWrite/Pango `xy_to_index`）、Undo 合并与基础 Bidi/RTL。
- 通用 GPU 合成器与 Linux 图形栈分阶段演进（跳过 OpenGL）：
  - **Phase A**：Linux 窗口 / 事件 / WebView 从 GTK 3 + WebKitGTK 4.1 迁移至 GTK 4 + WebKitGTK 6.0（先保留 Cairo 渲染可用，靠 Ubuntu 24.04 CI 验收，详见 [Linux Backlog](linux.md)）。
  - **Phase B**：建立跨平台 GPU 合成器抽象与 VSync 帧循环，补齐 **Metal / D3D11+DirectComposition / Vulkan + DMA-BUF**；扩展 `Scene` 原语（圆角描边、阴影、渐变、图层透明度、变换矩阵）与跨渲染器 golden 测试。
- 高频控件：List/Table/Tree/Grid/Tabs/Select/Radio、日期/时间/颜色选择、Combobox/Autocomplete、Tooltip/Popover/Modal/Toast、SplitPane、可变行高虚拟列表、属性过渡动画。
- 富文本/代码编辑器、Markdown 渲染、图表与视频组件（长线）。
- 无障碍（`NSAccessibility` / `UIAutomation` / `AT-SPI`）。
- 真实输入法矩阵（拼音、双拼、日文、韩文）与候选窗人工验收。

## 工具链、发布与示例

- 完善 `nimi init` 独立前端工程模板与前端静态资源热刷新。
- 自动更新（Ed25519 manifest / delta 签名校验、回滚与更新窗口）。
- 生产证书复核 macOS 公证与 Windows 代码签名，补齐干净环境升级与回滚验收；Linux 扩展 PKGBUILD / AppImage。
- 兼容 `MYGO_AUTOMATION` 自动化 Socket、真实 GUI E2E 与输入延迟/内存/帧率回归基准。
- 示例深化：Nimi Notes（SQLite/FTS、多窗口、TS 接入打包）、Music（缓存淘汰 UI、流式播放、真实 Subsonic 账号与媒体键验收）。
- i18n：locale 匹配、ICU/CLDR 复数/日期/数字、类型化消息目录生成。
- 官网：多页文档与站内搜索、Windows/Linux 与浅色主题截图、Pages 构建前链接与 HTML 校验。
