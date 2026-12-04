# 代码缺陷与工程踩坑记录

> 汇总 Nimi 在 Nim (`--mm:atomicArc`)、三平台原生 FFI、WebView/IPC、自绘 UI、文本渲染与工具链开发中实际遭遇的崩溃、泄漏、性能瓶颈与跨平台陷阱。
> 所有条目的对应缺陷均已在源码修复；本文仅保留**根因 → 规避准则**，作为后续开发的防回归手册。

---

## 1. Nim 编译器、ARC 与并发边界

| 问题 / 现象 | 根因 | 规避准则 / 现行做法 |
|---|---|---|
| `--mm:atomicArc` 下跨线程 `system.Channel[T]` 传递 `string` 引发随机堆损坏 | `system.Channel` 传递 ARC 托管内存跨线程存在释放竞争 | 跨线程队列统一走 [`core/sharedqueue.nim`](../src/nimi/core/sharedqueue.nim)，以 `SharedBytes`（`allocShared` 裸内存）跨线程，接收端回到目标线程再拷贝为普通 `string` |
| `ref object → closure → 自身` 永久内存泄漏 | `--mm:atomicArc` 无循环垃圾回收器；对象字段持有的回调若反向捕获自身 `ref`，引用计数永不归零（曾在 `ui/view.nim` 与 `core/document.nim` 的 `Document ↔ FileWatcher` 踩坑） | 子组件回指父节点用 `{.cursor.}`；宿主回调与资源对象间改用 ID 弱表（如 `activeDocuments`）+ `=destroy` 钩子解绑 |
| `=destroy` 钩子内捕获异常报 `[Effect]` 警告/失败 | Nim `=destroy` 隐式带有 `{.raises: [].}`，仅写 `except CatchableError:` 无法覆盖 `Defect` | `=destroy` 内的清理逻辑统一用 `try ... except Exception: discard` |
| 宏解析 `nnkIdentDefs` 在多变量声明（如 `a, b: int`）时类型错位 | `nnkIdentDefs` 末尾两个子节点才是类型和默认值，取 `formal[i][1]` 会误拿到第二个参数名 `b` | 宏取参数类型始终用 `formal[i][^2]`（见 `core/ipc_macros.nim`） |
| 对象构造器中多行 `proc() = ...` 字段被初始化为 `nil` 导致 `EXC_BAD_ACCESS` | 构造器字面量内混写多行 `proc` 易触发缩进/逗号解析歧义（早期 `AppHandler.ready` 崩溃） | 含多个回调字段的 handler 结构体先初始化默认对象，再逐字段赋值，且调用前加 `nil` 检查 |
| 循环体中注册控件回调总是作用于最后一项 | 闭包捕获循环变量引用而非当次迭代值（`examples/environment` 变量列表踩坑） | 在循环内用独立 `let` / 辅助工厂 proc 显式绑定当次迭代值再生成闭包 |
| 帧回调内调用 `stopAnimation` 导致 `seq` 迭代崩溃 | 遍历监听器 `seq` 时回调直接清空或缩短同一 `seq` | 派发监听器前先拷贝快照，或允许在遍历期间延迟删除 |
| Nim 2.4.0 Windows 编译器报 `0xC00000FD`（栈溢出）且 `--app:gui` 报 `MessageBoxA` 声明冲突 | Windows 版 `nim.exe` 默认栈仅 2 MiB，编译过大单文件易溢出；`--app:gui` 与运行库头文件声明顺序冲突 | 保持单模块体积精简（CI 必要时将 `nim.exe` PE `SizeOfStackReserve` 调至 8 MiB）；Windows GUI 子系统显式传 `--passL:-Wl,--subsystem,windows` 替代 `--app:gui` |

---

## 2. 跨平台 FFI 与对象生命周期

| 问题 / 现象 | 根因 | 规避准则 / 现行做法 |
|---|---|---|
| 用户回调抛出 Nim 异常穿透 C / ObjC / GTK / Win32 栈触发 UB 或直接闪退 | C ABI 回调不能安全展开 Nim 异常栈 | 所有 `{.cdecl.}` 平台入口（ObjC runtime 方法、WKURLSchemeHandler、GTK 信号、Win32 WndProc）必须用 `try ... except` 包裹异常防火墙 |
| 跨分配器释放崩溃或泄漏 `GError->message` | Nim `alloc0` 与 GLib `g_malloc0`/`g_free` 分配器不兼容；对 `GError*` 误调用 `g_free` 不会释放内部的 `message` 字段 | 交由 GTK/GLib 释放的结构体（如 `GtkTargetEntry`）必须用 `g_malloc0` 分配；`GError*` 一律用 `g_error_free` 释放 |
| 扩展平台契约后部分平台调用空函数指针崩溃 | 新增 `Backend` / `NativeWindow` / `SurfaceHandler` 回调时漏配其他平台或 `unsupported.nim` | 扩展 `platform/contract.nim` 时同步在 `platform/unsupported.nim` 填默认 stub，由 `tests/test_platform_contract.nim` 反射校验所有字段非空 |
| 窗口刚创建时丢早期原生事件，或关窗后操作句柄崩盘 | 先调用 `backend.newWindow` 再登记 `windows[id]` 会漏掉建窗期同步事件；关窗后继续调用窗口方法会访问失效原生指针 | 建窗前先注册 `windows[id]`（失败回滚）；`window_base.nim` 全部原生写操作均先校验 `w != nil and not w.closed`；关窗清理保持幂等 |
| 退出应用绕过窗口脏状态确认 | `requestQuit` 直接停事件循环未逐一询问窗口 `onClose` 钩子 | `requestQuit` 先遍历全部打开窗口调用 `onClose` 并持久化几何状态，全部放行后再退出；支持配置 `quitOnLastWindowClosed` 适配托盘常驻应用 |

---

## 3. macOS（AppKit / WKWebView / Metal / 打包）

| 问题 / 现象 | 根因 | 规避准则 / 现行做法 |
|---|---|---|
| `postMain` 唤醒主线程在 `dispatch_async_f` 处 `SIGSEGV` | `dispatch_get_main_queue` 在 macOS 是内联宏，`dlsym` 返回 `nil` | 直接解析导出符号 `_dispatch_main_q`（见 `platform/darwin/objc.nim`），缺失时初始化即报错 |
| `WKURLSchemeHandler` 返回的 HTML 被当作纯文本显示 | 将 `text/html; charset=utf-8` 整串塞进 `NSURLResponse.MIMEType` 会导致 WebKit 回退为 `text/plain` | `MIMEType` 只传裸类型（如 `text/html`），编码通过独立的 `textEncodingName: "utf-8"` 参数传递 |
| 原生滚轮方向与 Windows/Linux 相反、普通鼠标滚不动、丢失横滚、`Shift+Tab` 方向错误 | AppKit `scrollingDeltaY` 与左上原点符号相反；非精确滚轮单位为“行”而非 DIP；`insertBacktab:` 未补 `KeyShift` | `darwinScrollDeltas` 对 `scrollingDeltaX/Y` 取反，非精确滚轮按 `40 DIP/line` 缩放并接入横滚；`insertBacktab:` 显式分发 `("tab", KeyShift)` |
| `render/metal.nim` 泄漏 `MTLLibrary` 或破坏非 macOS 编译 | 编译 MSL 创建完 pipeline state 后未 `release(library)`；无条件导入 Darwin ObjC 导致 Linux/Windows 编译失败 | `initMetalShred` 中 `defer: release(library)`；非 macOS 以 `when defined(macosx)` 隔离为可编译 stub |
| 直接执行 `.app/Contents/MacOS/MyApp` 立即退出 0；`hdiutil verify` 在 CI 偶发失败；路径前缀检查误判 | LaunchServices 对 bundle 的拉起机制；CI 磁盘挂载竞态；macOS `/var` 是 `/private/var` 符号链接 | 验证 `.app` 用 `open`；CI 对 `hdiutil verify` 做重试；路径越界检查前先 `expandFilename` 规范化 |
| 登录启动检测读不到标记 | AppKit 仅在 `applicationDidFinishLaunching:` 回调期间持有 launch Apple Event | 在 `applicationDidFinishLaunching:` 内立即读取并缓存 `wasOpenedAtLogin` 状态，并兼容 LaunchAgent 启动参数 |

---

## 4. Windows（Win32 / GDI / IMM32 / WebView2 / 交叉构建）

| 问题 / 现象 | 根因 | 规避准则 / 现行做法 |
|---|---|---|
| `WM_PAINT` 高频绘制闪烁与 GDI 句柄抖动 | 每帧都调用 `CreateCompatibleDC` + `CreateCompatibleBitmap` 再销毁 | 在 `host.c` 维护每窗口持久化 `NimiBackbuffer`，仅客户区尺寸变化时重建并在 `WM_NCDESTROY` 释放 |
| IMM32 候选窗定位递归重入或提交重复字符、失焦残留代理项 | 更新候选窗位置会同步触发 `WM_IME_NOTIFY`；未消费 `WM_IME_CHAR` 导致二次插入 | 候选窗更新加 `syncingIme` 重入守卫；消费 `WM_IME_CHAR`；`WM_KILLFOCUS` 清理待配对 UTF-16 高代理项与未提交组合串；`mouse-up` 先提交点击再 `ReleaseCapture` |
| 目录选择器在 WSL 共享路径下无法选中目录 | 启用 `FOS_FORCEFILESYSTEM` 触发与 MyGo #2024 同类的 Shell 路径拒绝 | 目录选择模式移除 `FOS_FORCEFILESYSTEM`，提交时校验真实文件系统路径；文件打开/保存模式保留该标志 |
| 全屏恢复丢失尺寸、剪贴板读出非规范字符串、`SetTimer` 达不到 120fps | 切换全屏未保存原 style/placement；Windows 剪贴板可能返回无 NUL 终止符缓冲；`SetTimer` 精度 ~15.6ms | 全屏切换完整保存并恢复 style/placement 与客户区 DIP 尺寸；剪贴板读入严格校验 UTF-8/NUL 并区分占用与空；高帧率渲染须待 D3D11/VSync 管线 |
| WebView2 提前关窗崩盘；`file://` 相对路径受限 | 异步创建 environment/controller 期间窗口已关闭，迟到回调若误释借用指针或访问已销毁状态会崩溃 | controller 就绪前排队 load/eval 并记录可见状态，提前关窗后安全关闭迟到 controller；本地页面优先走 `nimi://` 虚拟主机映射 |
| `zig cc` 交叉构建出的 `.exe` 无图标且 HiDPI 模糊 | 交叉构建路径跳过了 `.rc` 资源与 PerMonitorV2 Manifest 编译链接 | `cli/winres.nim` 通过 `zig rc` / `windres` / `llvm-rc` 编译 `.res` 并以 `--passL:` 链接进交叉产物 |
| MinGW 编译 `host.c` 报 `LPCWSTR id = IDC_ARROW` 指针类型不兼容 | 未定义 `UNICODE` 时 Windows 头文件将 `IDC_*` 展开为 `CHAR*`（`MAKEINTRESOURCEA`），GCC 14+ 视为硬错误 | 传系统资源 ID 时使用匹配的 `LPCTSTR` + `LoadCursor(NULL, id)`，不要混用 `LPCWSTR` 与默认 `IDC_*` 宏 |

---

## 5. Linux（GTK3 / Cairo / WebKitGTK / GStreamer）

| 问题 / 现象 | 根因 | 规避准则 / 现行做法 |
|---|---|---|
| Cairo `opImageQuad` 每次绘制穿透缓存整图读盘 | `cropImage` 在查 `cropCache` 之前即调用 `gdk_pixbuf_new_from_file` 解码文件 | 先查 `cropCache`，未命中时复用已缓存的整图 `cairo_image_surface` 裁剪，不再重读磁盘 |
| WebKitGTK `<audio>`/`<video>` 无法播放 `nimi://` 资源 | WebKitGTK 的 GStreamer 媒体加载器不支持自定义 URI scheme（WebKit #301092） | 通过 `window.nimi.fileURL` 路由到窗口专属本机 loopback `MediaServer`（128-bit 随机路径 token + `Host`/CORS 校验）代理访问 `FileServer` |
| 无头容器/Xvfb 下 WebKitGTK 或 GStreamer 音频测试失败 | 容器缺少沙盒/DMA-BUF 与真实声卡 | 容器测试自动设置 `WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1`、`WEBKIT_DISABLE_DMABUF_RENDERER=1` 与 `NIMI_AUDIO_SINK=fakesink` |
| GNOME/Wayland 下托盘不可见或全局快捷键注册失败 | `GtkStatusIcon` 在现代 GNOME 已隐藏；`XGrabKey` 仅限 X11/XWayland | 已知后端边界：后续按路线图演进至 StatusNotifier/AppIndicator 与 XDG Desktop Portal |

---

## 6. WebView 安全、IPC 与 FileServer

| 问题 / 现象 | 根因 | 规避准则 / 现行做法 |
|---|---|---|
| 把 `bindService` 闭包直接移入线程池导致数据竞争或 UI 崩溃 | Nim `gcsafe` 仅保证 GC 安全，不保证共享 `ref`/UI/AppKit 对象线程安全 | `bindService` 保持 UI 线程执行；耗时 I/O/CPU 显式使用 `bindBackground` / `bindBackgroundService`（`{.nimcall, gcsafe.}`） |
| 慢速流式 IPC 钉死常规后台工作池；Watchdog 空闲持续耗电；UI 线程二次解析 JSON | 流式 `sendChunk` 同步等页面 `ack` 占用通用 worker；`watchdogMain` 用 `sleep(20)` 忙轮询；UI 线程重复 `parseJson` | 流式调用路由到独立 `streamThreads` 通道；`watchdogMain` 无任务时阻塞于条件变量；worker 完成 JSON 校验并标 `validatedJson` 供 UI 线程零重解析透传；`pageevents` 设上限并退出释放 |
| 任意第三方网页或跳转后的 `about:blank` 可越权请求本地协议/桥接 | 协议层硬编码 `Access-Control-Allow-Origin: *`，且无条件信任 `about:blank` | `PageTrust.allowBlank` 仅对显式内联 HTML 窗口生效；三端自定义协议与媒体服务按请求 `Origin` 收紧 CORS，拒绝向外部第三方 `http(s)` 来源暴露 `*` |
| `FileServer` 高并发请求内存暴涨；`embedAssets` 写错路径打包出白屏应用 | 每请求在锁内拷贝含 `Table` 的 `mounts` 整表深拷贝 VFS；`embedAssets` 缺失目录静默返回空数组 | `MountSnapshot` 改用 CoW 不可变 `ref` 指针（O(1) 拷贝），`memoryRoot` 免锁读取；`embedAssets` 缺失目录在编译期直接 `error` |
| WebView 媒体 `seek` 测试在 CI 偶发读到 `0` 秒 | 媒体尚未达到可播放状态即断言 `currentTime` | 测试先等待媒体 `canplay` 及 `seeked` 到目标位置后再断言 |

---

## 7. 原生 UI、文本排版、缓存与 CLI

| 问题 / 现象 | 根因 | 规避准则 / 现行做法 |
|---|---|---|
| 弹出 `modal = true` 遮罩层后，鼠标悬停/点击/键盘焦点仍穿透触发底层控件 | `topModalLayer` 仅在局部滚动/Tab 校验，遗漏了命中、悬停、键盘和编辑分支 | 所有交互路径（`hitIndex`、`handleMouse*`、`handleKeyDown`、`clickKey`、`pointerIn`、`focusedInputIndex`）统一校验 `layer >= engine.topModalLayer`；每帧渲染统一重置 `hoverRects`/`hoverLayers` |
| 嵌套滚动布局指数级重测、离屏节点全量绘制、动态 key 状态表无限增长 | `arrangeScroll` 重复 `measure`、每帧无条件双遍 `arrangeRoot`、`nkScroll` 无视口裁剪、状态表永不回收 | 去除 `arrangeScroll` 重复测量，仅滚动偏移变化时跑第二遍 `arrangeRoot`；`nkScroll` 与多行选区均按可视视口裁剪；定期回收长时间未渲染的非焦点动态 key 状态 |
| 换行/省略撕裂多码点 emoji（ZWJ/组合符），大文档换行与拖拽选区卡顿 | 按 `rune` 切分破坏 grapheme 簇；逐字符拼接测宽达 $O(N^2)$；单步光标移动扫描整篇文档 | 换行/省略与行内光标命中统一走 `graphemeBoundaries` + 二分查找（$O(G \log G)$ / $O(\log G)$）；单步移动限制在当前行切片内扫描 |
| 可见图片超过 128 张时每帧触发 100% 缓存雪崩且无内存上限 | 早期图片/文本缓存达到固定条目数时全量清空，缺少 LRU 与字节预算 | 全平台图片与文本缓存统一采用 [`src/nimi/cache.nim`](../src/nimi/cache.nim) 的 O(1) 条目+字节预算 LRU（图片默认 64 MiB，可配 `setImageCacheBudget`） |
| `nimi dev` 编译报错即退出、残留孤儿 Vite/Node 进程、扫描 `.git`/`node_modules` 卡顿 | 递归全目录监听无过滤；编译失败直接退出主循环；仅杀 shell 进程未回收子进程树 | 跳过 `.git`/`.nimi`/`dist`/`node_modules`/`target`/`mygo`；编译失败保活并等待下次保存；退出按进程树清理（`pkill -TERM -P` / `taskkill /T /F`）；存在 bindings 时变更自动重跑 `generate` |
