# Nimi 架构设计（v0.9.0）

> 本文档反映 `v0.9.0` 现行代码结构与强制静态门禁；三平台详细能力与验收状态见 [开发基线](28-remediation-status.md)，踩坑防回归见 [踩坑手册](pitfalls.md)。

## 1. 分层与单向依赖边界

Nimi 严格执行单向依赖，由 `scripts/check.nim` 在静态门禁中自动扫描阻断违规导入：

```text
src/nimi.nim (最小化公开门面，显式选择性 export)
  └─► core/        应用生命周期、窗口与 WebView 桥接、同步/后台/流式 IPC、
                   VFS FileServer、Document、菜单/对话框/桌面 API、结构化日志
        └─► platform/contract.nim   跨平台主线程宿主契约（Backend / NativeWindow / SurfaceHandler）
              ├─► platform/darwin/  AppKit / WKWebView / CoreText / AVFoundation / FSEvents
              ├─► platform/windows/ Win32 / WebView2 / IMM32 / Media Foundation / ReadDirectoryChangesW
              └─► platform/linux/   GTK4 / WebKitGTK 6.0 / GStreamer / MPRIS2 / SNI Tray / inotify

src/nimi/ui.nim (按需导入，纯 WebView 应用零原生 UI / 渲染依赖)
  ├─► reactive/    细粒度信号图（Signal / Memo / Effect / Owner，DAG 刷新 + 环路保护）
  ├─► style/       Design System v0.2 调色板/主题（theme）、密度与 7 级排版度量（tokens）、
  │                样式即数据与状态表（attr）
  ├─► ui/          保留式信号节点树（retained_{arena,widgets,controls,composites,flow,render}.nim）、
  │                GPU 原生控件绘制（paint / paint_controls）、统一只读语义树（semantics）、
  │                布局与收尾（layout / frame）、文本编辑与 IME、虚拟列表、离屏 Tester
  ├─► scene/       平台无关显示列表（Scene / Rect / Color / Transform2D）
  ├─► text/        CoreText (SF Pro) / Pango / GDI 字体测量（经 platform/textmeasure）、grapheme 与换行
  └─► render/      持久化 GPU 呈现（Metal / D3D11+DirectComposition / Vulkan+GDK）与
                   CPU 回退（CoreGraphics / GDI / Cairo），由 ui/view.nim 挂载时按需装配

Opt-in 生产模块（不自动进入默认门面，按需导入/编译开关启用）：
  ├─► nimi/updater      纯 Nim Ed25519 + SHA-256 签名校验、全包原子替换与失败回滚
  └─► -d:nimiAutomation 实窗语义快照与动作控制本地 Socket 通道（release 默认剔除）
```

**强制边界不变量**：
- `src/nimi/platform/**` 禁止导入 `core`、`ui`、`render`、`effects` 或 `paths`。
- `src/nimi/core/**` 禁止导入 `render/*` 或 `ui/*`。
- 所有非 `importc` 的 `{.cdecl.}` FFI 回调入口必须经 `platform/firewall.nim`（`ffiFirewall`/`ffiFirewallVal` 或平台守卫）拦截全部 `Exception`/`Defect`，禁止 Nim 异常穿透 C/ObjC/Win32/GTK 栈帧。

## 2. 内存模型与线程契约

- 默认编译配置见 `config.nims`：`--mm:atomicArc` + `--threads:on`。
- **主线程契约**：窗口、菜单、应用状态、响应式信号图与 UI 树均为主线程专属，由 `platform/loop.nim:requireMainThread` 在入口处运行时断言。
- **跨线程通信**：禁止使用 Nim 标准库 `system.Channel[T]`（在 ARC 下存在堆损坏风险）。工作线程与主线程间仅通过无 GC 的 `core/sharedqueue.nim`（`SharedQueue` / `SharedBytes`）传递序列化载荷，并经 `postMain` / 平台主线程唤醒机制回到主线程执行回调。
- **析构安全**：所有 `=destroy` 钩子捕获 `Exception`（而非窄 `CatchableError`），并在清理完成后移除全局指针登记表项，防止悬挂指针与资源泄漏。

## 3. 安全与隔离边界

- **WebView 来源与 CORS 隔离**：所有自定义协议与媒体代理仅根据 `PageTrust`（`platform/pagepolicy.nim:allowedCorsOrigin`）动态回显已授权 `Origin`，严禁返回 `Access-Control-Allow-Origin: *`；`loadHTML` / `loadURL` 切换页面时同步调用 `NativeWindow.updatePageTrust` 刷新宿主信任策略与注入脚本。
- **IPC 生命周期与参数校验**：Bridge 携带窗口 `secret` + `token` 并按顶层文档导航代际隔离；同步/后台服务统一校验参数数量与类型；后台流式 IPC 走独立工作池与 1 MiB 分块确认流控。
- **CLI 与 Shell 命令安全**：`nimi.json` 中 `mm` 字段严格白名单校验；Windows `.cmd`/`.bat` 参数拒绝 `cmd.exe` 元字符；编辑器启动在 `-` 开头路径前自动插入 `--` 终止符；macOS `Info.plist`、Linux `.desktop`/`control` 与 Windows Inno 脚本均对元数据转义或拒绝多行注入。

## 4. GPU 窗口呈现与设备丢失恢复

- `render/presenter.nim` 通过 `withDestination` 为单次绘制绑定宿主目标（`NSView` / `HWND` / `GtkPicture`），支持脏矩形跳过与 CPU 自动回退。
- Metal、D3D11（`d3d11_reference.c` + `composition.cpp`）与 Vulkan（`vulkan_reference.c`）均维护持久化设备/管线上下文，着色器与管线仅初始化一次，并在设备丢失时执行真实上下文重建与存活校验。
- `render/` 所有 C/C++ FFI 接口均通过共享 `.h` 头文件（`vulkan_reference.h`、`d3d11_reference.h`、`composition.h`）约束签名，并在 `scripts/check.nim` 中纳入语法检查。

## 5. 门禁与测试体系

- `./scripts/check.sh`：并行执行版本同步、依赖边界与 FFI 防火墙扫描、`src/nimi/ui/*.nim` 单文件行数上限校验、C/C++ 语法检查、三平台（含 `-d:nimiCpuOnly` 与 `-d:nimiAutomation`）全库类型检查，以及全部 `examples/`、`benchmarks/`、`tests/` 的零 `UnusedImport`/`Deprecated` 静态检查。
- `./scripts/test.sh`：自动发现平台适用测试，按 worker 独立 nimcache 并行编译并执行测试（带 60s 单测超时强杀、耗时统计与 skip 汇总）。
- `nim r scripts/check_size.nim`：发布体积与零 UI 符号泄漏门禁（验证纯 WebView `examples/hello` 产物大小红线且零 `ui`/`render` 符号）。
- `python3 docs/design-system/check_contrast.py`：校验 Design System v0.2 全色阶 WCAG AA ≥ 4.5∶1 对比度。
