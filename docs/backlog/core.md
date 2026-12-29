# Core and Tooling Backlog

> 跨平台 IPC、原生 UI、桌面基建、工具链与示例的**未实现项**。已落地能力见 [开发基线](../28-remediation-status.md)。

## IPC 与 WebView

- 带窗口流控 ack 的双向 `Channel[T]` 与消息批处理。
- 变体对象（discriminated union）与可选参数的自动 TypeScript 映射。
- 扩展已接入的页面权限回调，按 WebKit / WebView2 运行时版本补齐可用权限与测试。
- 自定义路由的异步流式响应、多 scheme/多 root 与缓存策略。
- 按 Session 隔离的 Cookie 写入与单项删除 API，并使读取也接受 Session。

## 桌面基建与文档

- 系统级 **Secrets / Keychain**、**Power**（电源/休眠抑制）、**Network / Proxy** 状态感知。
- Document 后续增强：定时 Autosave 策略、最近文档列表、冲突 diff UI（`.nimi-recovery` 自动保存与崩溃恢复副本已落地）。
- 作为拖放源（Drag Source）能力。

## 原生 UI 与渲染

- 内核深化（已落地 `nimi/reactive` 细粒度信号图、`nimi/style` 样式即数据、`nimi/ui/retained` 扁平保留树 + Scene 子树重放 + `Tester` 诊断）：后续补齐 tight-dirty 固定尺寸局部布局截断、Flexbox `flex-shrink`/`flex-wrap`/`zIndex` 与锚点定位，并逐步将 `examples/environment` 迁移到保留式信号 API。
- 文本管线：Rope / Piece Table 缓冲、平台原生段落命中（CoreText/DirectWrite/Pango `xy_to_index`）、Undo 合并与基础 Bidi/RTL。
- [0.9 验收记录](0.9-execution.md) 已覆盖默认 GPU、图文比对和窗口局部提交。后续补齐显式帧节奏控制、硬件矩阵及旋转和多边形加速。
- 高频控件后续扩展（已落地 `Radio`/`Badge`/`SearchField`/`Card`/`Alert`/`FormField`/`Stepper`/`Segmented`/`Tabs`/`SidebarItem`/`Accordion`/`SelectDropdown`/`ModalDialog`/`ToastBanner`）：虚拟化 `Table`/`Tree`/`Grid`、日期/时间/颜色选择、`Combobox/Autocomplete`、`Tooltip/Popover`、`SplitPane`、可变行高虚拟列表、属性过渡动画。
- 富文本/代码编辑器、Markdown 渲染、图表与视频组件（长线）。
- 无障碍（`NSAccessibility` / `UIAutomation` / `AT-SPI`）。
- 真实输入法矩阵（拼音、双拼、日文、韩文）与候选窗人工验收。

## 工具链、发布与示例

- 完善 `nimi init` 独立前端工程模板与前端静态资源热刷新。
- 自动更新后续增强：差分 delta 更新、签名证书轮换与内置更新进度 UI（Opt-in `nimi/updater` Ed25519 全包验签与原子替换回滚已落地）。
- 生产证书复核 macOS 公证与 Windows 代码签名，补齐干净环境升级与回滚验收；Linux 扩展 PKGBUILD / AppImage，支持 DMG 自定义布局。
- 真实 GUI E2E 与输入延迟/内存/帧率回归基准（统一只读语义快照与 `-d:nimiAutomation` 实窗控制通道已落地）。
- 示例深化：Nimi Notes（SQLite/FTS、多窗口、TS 接入打包）、Music（缓存淘汰 UI、流式播放、真实 Subsonic 账号与媒体键验收）。
- i18n：locale 匹配、ICU/CLDR 复数/日期/数字、类型化消息目录生成。
- 官网：多页文档与站内搜索、Windows/Linux 与浅色主题截图、Pages 构建前链接与 HTML 校验。

## 0.9 之后的实施顺序与验收建议

以下是下一阶段的建议，尚未通过验收。优先解决数据丢失和不可观测问题，再扩展 API 和组件。

| 顺序 | 现有入口 | 首个可验收结果 |
| --- | --- | --- |
| 1 | `core/document.nim` 的 save、reload、checkExternal | 编辑后强杀再打开，能选择恢复。外部变更保留两份内容。最近文档忽略恢复临时文件 |
| 1 | 安装流水线和 CLI | 在干净系统安装签名包，验证公证、升级和回滚后用户数据。更新器用现成库验签，拒绝损坏的清单和差分包，差分不可用时可退回全包 |
| 1 | `ui/tester.nim`、三端窗口 | 以同一测试标识定位、输入、观测焦点与截图。系统读屏可读名称、角色和状态。记录四种输入法跨屏组合、取消、提交与候选位置 |
| 2 | `core/ipcpool.nim`、`ipc_tsgen.nim`、`cookie.nim` | 慢消费者下队列有界，关窗取消，批次按序。生成代码通过 TS 穷尽分支检查。两个 Session 同名 Cookie 互不影响 |
| 2 | `core/fileserver.nim` 与系统适配层 | 两个 scheme 隔离根目录，Range、缓存命中和中断释放可测。密钥库锁定、代理变化、休眠恢复及拖出取消有明确结果 |
| 2 | `ui/retained.nim`、`layout.nim` 和 `editor.nim` | 固定尺寸子树改字后外部布局计数为零，换行和重叠命中与全量结果一致。混排文本的选择、组合输入和撤销可往返 |
| 3 | 控件和示例 | 先让 Table、Tree 共用可变行高虚拟化，滚动时保留焦点。再以 Notes 全文搜索、Music 断网续播验证编辑和媒体组件 |
| 3 | 模板、国际化和官网 | 新建项目修改静态资源后自动刷新，复数与日期在两种语言下有快照。站点构建验证搜索、链接和三平台截图 |
