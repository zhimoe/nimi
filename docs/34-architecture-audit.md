# 架构审查、缺陷清单与能力补齐路线图

> 审查日期：2026-12-02 · 基线版本：**v0.6.8 Preview**（三端静态门禁 `./scripts/check.sh` 通过）  
> 关联文档：[架构设计](01-architecture.md)、[开发基线](28-remediation-status.md)、[MyGo 能力对照](30-mygo-alignment.md)、[Backlog](backlog/README.md)

本文记录对 Nimi 当前全栈源码（约 3.1 万行：`core`、`platform/{darwin,windows,linux}`、`ui`、`scene`、`render`、`text`、`cli`）的架构审查结论、按严重度分级的缺陷清单，以及对照本地参考实现 `mygo/` 后的分阶段能力补齐计划。

---

## 1. 总体架构评估

Nimi 保持了清晰的跨平台单向分层：

```text
nimi.nim (facade)
  └─► core (策略、生命周期、IPC、VFS、桌面宿主标准库)
        └─► platform/contract (主线程专属宿主契约)
              └─► darwin | windows | linux (三端原生翻译)

nimi/ui (按需导入，零 core 反向依赖)
  └─► scene (平台无关 display list)
        └─► render (cg | gdi | cairo | metal)
```

### 核心优势

1. **单向依赖与按需付费**：`platform/** → core/*` 与 `core/* → ui/*` 的逆向耦合已清零；纯 WebView 应用不编译原生 UI 引擎；Linux 后端通过 `dlopen` 延迟加载 WebKitGTK/X11/GStreamer。
2. **GC-Free 线程边界**：针对 `--mm:atomicArc` 下 `system.Channel` 跨线程传托管字符串的风险，[`core/sharedqueue.nim`](../src/nimi/core/sharedqueue.nim) 以 `SharedBytes`（`allocShared` 裸缓冲）承载跨线程消息，规避跨线程 ARC 堆共享。
3. **三端基线完整**：WebView（WKWebView / WebView2 / WebKitGTK）、统一 `FileServer` 与单段 HTTP Range、UTF-16 映射的跨平台 IME、单实例/深链、登录项、Now Playing、CLI 打包与三端静态门禁均已打通。

---

## 2. 架构与源码缺陷清单

### P0：正确性、内存安全与稳定性缺陷

| 编号 | 领域 | 位置 | 问题描述与影响 | 状态 |
|---|---|---|---|---|
| P0-1 | 原生 UI Modal | `src/nimi/ui/input.nim`, `src/nimi/ui/editor.nim`, `src/nimi/ui/node.nim`, `src/nimi/ui/paint.nim`, `src/nimi/ui/context.nim` | `hitIndex`、`handleMouseDown/Up/Move`、`clickKey`、`pointerIn` 及 `handleKeyDown`/`editor` 焦点分支未校验 `engine.topModalLayer`；弹出 `modal = true` 遮罩层后，点击/悬停/键盘仍会穿透触发底层控件 | 已修复 |
| P0-2 | ARC 引用环泄漏 | `src/nimi/core/document.nim` | `--mm:atomicArc` 无循环垃圾回收；`Document -> watcher (FileWatcher) -> closure -> Document` 构成强引用环，未显式调用 `close()` 时泄漏文档内容及 OS 文件监视线程/句柄 | 已修复 |
| P0-3 | Cairo 渲染缓存 | `src/nimi/render/cairo.nim` | `cropImage` 在检查 `cropCache.hasKey(key)` **之前**即调用 `gdk_pixbuf_new_from_file` 从磁盘整图解码（每次 `opImageQuad` 100% 穿透缓存读盘）；错误路径误用 `g_free(error)` 替代 `g_error_free(error)` 导致 `GError->message` 泄漏 | 已修复 |
| P0-4 | macOS 原生输入 | `src/nimi/platform/darwin/surface.nim`, `src/nimi/ui/view.nim` | `surfaceScrollWheel` 未对 `scrollingDeltaY` 取反（与 Win/Linux 符号相反）、未按 `hasPreciseScrollingDeltas` 缩放普通滚轮且丢失 `scrollingDeltaX` 横滚；`view.nim` 将 `insertBacktab:` 误映射为无 `KeyShift` 的 `"tab"` 导致 `Shift+Tab` 反向跳转 | 已修复 |
| P0-5 | IPC 宏与结构化错误 | `src/nimi/core/ipc_macros.nim`, `src/nimi/core/ipc_registry.nim`, `src/nimi/core/window_bridge.nim`, `src/nimi/core/ipcpool.nim`, `src/nimi/platform/bridge.nim` | `bindService` 宏误用 `formal[i][1]` 取参数类型，多参数声明（如 `a, b: int`）AST 错位；`handleMessage` 对缺失字段未做安全访问；`IpcAppError.kind/hint` 未序列化跨桥，前端只能收到纯字符串 | 已修复 |
| P0-6 | FFI 异常防火墙 | `src/nimi/platform/darwin/{protocol,window,surface}.nim`, `src/nimi/platform/linux/webview.nim` | Darwin/Linux 多个 `{.cdecl.}` 回调（`startURLSchemeTask`、`evalBlockDone`、`windowShouldClose`、`windowWillClose`、`didReceiveScriptMessage`、`surface*`、`onEvalWithResultDone`、`onSchemeRequest` 等）缺少 `try/except` 拦截，用户回调抛 Nim 异常将跨 C/ObjC/GTK 栈展开引发未定义行为 | 已修复 |
| P0-7 | 窗口生命周期守卫 | `src/nimi/core/window_base.nim`, `src/nimi/core/window.nim`, `src/nimi/core/app.nim` | `focus/center/minimize/deminimize/zoom/toggleFullScreen/setSize/setPosition/setResizable/setAlwaysOnTop` 未校验 `not w.closed`；`newWindow` 在注册 `windows[id]` 之前调用后端建窗可能丢失同步早期事件；`app.requestQuit` 未逐一询问打开窗口的 `onClose` 钩子；`quitOnLastWindowClosed` 不可配置，限制托盘常驻应用 | 已修复 |

### P1：性能瓶颈与架构扩展性制约

| 编号 | 领域 | 位置 | 问题描述与影响 | 状态 |
|---|---|---|---|---|
| P1-1 | 流式 IPC 线程池饥饿 | `src/nimi/core/pageevents.nim`, `src/nimi/core/ipcpool.nim`, `src/nimi/core/ipc_registry.nim`, `src/nimi/core/window_bridge.nim`, `src/nimi/core/app.nim` | `sendStreamChunk` 阻塞等待前端 `ack`，并发慢流会钉死默认工作池；`watchdogMain` 以 `sleep(20)` 持续忙轮询影响能耗；UI 线程对已序列化 JSON 二次 `parseJson` + `$`；`frameQueue` 无上限且退出未释放 | 已修复 |
| P1-2 | FileServer 拷贝与内嵌校验 | `src/nimi/core/fileserver.nim` | 每次 `serveResource` 在锁内复制 `fs.mounts`，若存在内存挂载表则每请求深拷贝全部 VFS 数据；`embedAssets` 目录不存在时静默返回 `@[]` 而非编译报错 | 已修复 |
| P1-3 | UI 帧分配与重复测量 | `src/nimi/ui/context.nim`, `src/nimi/ui/layout.nim`, `src/nimi/ui/node.nim`, `src/nimi/ui/paint.nim` | 双遍 `arrangeRoot` 叠加 `arrangeScroll` 双次 `measure` 导致嵌套滚动指数级重测；`nkScroll` 无视口裁剪；动态 key 状态表永不回收（帧级 Arena 与分层哈希 ID 归入阶段三重构） | 已修复（热点）/ 阶段三演进（Arena） |
| P1-4 | 文本排版与编辑复杂度 | `src/nimi/text/measure.nim`, `src/nimi/ui/editor.nim`, `src/nimi/text/grapheme.nim`, `src/nimi/ui/paint.nim` | 换行逐 rune 拼接测宽达 $O(N^2)$ 且切分多码点 grapheme 簇；拖拽选区 $O(G^2)$；单步移动全量扫描整篇文档；多行选区无视口裁剪（Rope 缓冲与 Bidi/RTL 归入阶段三） | 已修复（算法与簇安全）/ 阶段三演进（Rope/RTL） |
| P1-5 | 图片与文本缓存雪崩 | `src/nimi/cache.nim`, `src/nimi/render/cg.nim`, `src/nimi/render/cairo.nim`, `src/nimi/platform/windows/graphics.nim`, `src/nimi/text/measure.nim` | 三端图片缓存与文本缓存溢出时全量清空，页面可见图片 >128 张时每帧触发 100% 缓存雪崩且缺少字节预算控制 | 已修复 |

### P2：跨平台一致性、渲染抽象与工具链短板

| 编号 | 领域 | 位置 | 问题描述与影响 | 状态 |
|---|---|---|---|---|
| P2-1 | 输入与光标契约不足 | `src/nimi/platform/contract.nim`, `src/nimi/core/{content,window,window_base}.nim`, `src/nimi/ui/*`, `src/nimi/platform/{darwin,linux,windows}/*` | `SurfaceHandler` 缺少鼠标按键类型（左/中/右）、鼠标修饰键（`Shift+Click`）、`mouseLeave`、`keyUp` 与 `setCursor`；控件缺 `disabled` 状态与右键回调 | 已修复 |
| P2-2 | 渲染与字体质量断层 | `src/nimi/render/{cg,metal}.nim`, `src/nimi/text/measure.nim`, `src/nimi/platform/linux/pangohelper.nim`, `src/nimi/platform/windows/host.c` | Windows GDI 每帧重建兼容 DC/Bitmap；macOS/Linux 忽略 `.family()` 自定义字体；`render/metal.nim` 存在 `MTLLibrary` 泄漏（通用 GPU 合成器与 D3D11/VSync 归入阶段三） | 已修复（基础项）/ 阶段三演进（GPU 合成器） |
| P2-3 | WebView 协议安全细化 | `src/nimi/platform/{pagepolicy,bridge}.nim`, `src/nimi/core/window_base.nim`, `src/nimi/platform/darwin/protocol.nim`, `src/nimi/platform/linux/{webview,media_server}.nim` | 三端自定义协议与本地媒体服务硬编码 `Access-Control-Allow-Origin: *`，且 `about:blank` 信任未按显式内联 HTML 模式隔离 | 已修复 |
| P2-4 | CLI 开发与交叉构建体验 | `src/nimi/cli/{dev,winres,build_windows}.nim` | `nimi dev` 未过滤 `.git`/构建目录、编译报错直接退出并终止前端服务、易遗留孤儿进程且不自动重跑 `generate`；`zig cc` 交叉构建 Windows 未嵌入图标与 DPI Manifest | 已修复 |

---

## 3. 后续能力补齐路线图

结合 Nimi 轻量化三端桌面框架的定位与 `mygo/` 参考实现，建议按四个阶段迭代：

### 阶段一：架构止血与地基加固（v0.7.0）

- **完成全部 P0 缺陷修复并固化回归测试**（Modal 拦截、Document 引用环、Cairo 缓存与 GError、macOS 滚轮与 `Shift+Tab`、IPC 宏与结构化错误、FFI 异常防火墙、窗口生命周期守卫）。
- **扩展原生输入契约**：`SurfaceHandler` 增加鼠标按键、修饰键、`mouseLeave`、`keyUp`、`setCursor` 与控件 `disabled` 状态。
- **内存与缓存治理**：三端图片/文本缓存升级为字节预算 + LRU；`FileServer` 采用不可变挂载快照避免每请求拷贝 VFS 表；`embedAssets` 缺失目录改为编译期错误。
- **升级 `nimi dev`**：编译失败保活并等待下次保存、按进程组回收前端子进程、过滤 `.git` 并支持 IPC 变更自动重跑 `generate`。

### 阶段二：核心 IPC、桌面基础设施与分发闭环（v0.8.0）

- **IPC 演进**：实现非阻塞背压流 / 双向 `Channel[T]` 与消息批处理（避免钉死工作线程池）；`watchdogMain` 改用条件变量精确等待；`bindBackground` 支持配置 `timeoutMs`/`streaming`；TS 生成补齐变体对象（Discriminated Union）与可选参数。
- **桌面能力补齐**：
  - 独立 Session 与完整 Cookie 读写/单项删除 API。
  - 系统级 **Secrets / Keychain**、**Power**（电源/休眠抑制）、**Network / Proxy** 变更感知。
  - 文档完整闭环：Autosave、崩溃恢复副本、最近文档列表与退出前脏文档询问。
  - Linux 现代桌面适配：Wayland 全局快捷键（XDG Desktop Portal）与 StatusNotifier / AppIndicator 托盘。
- **分发与自动更新**：Ed25519 签名校验 Manifest、差分/全量更新与回滚；Windows `zig cc` 交叉构建补齐 `.res` 资源与 Manifest 嵌入；完成正式证书签名与 macOS 公证验证。

### 阶段三：原生 UI 引擎升级与 GPU 合成管线（v0.9.0+）

- **UI 内核重构**：分层哈希 ID（`parentId + ordinal/key`）+ 帧级 Arena 复用 + 脏状态裁剪；补齐 Flexbox `flex-shrink`、`min/max` 冻结循环、`flex-wrap`、`zIndex` 堆叠上下文与锚点定位（Popover / Tooltip / Dropdown 自动防溢出翻转）。
- **文本管线升级**：引入 Rope / Piece Table 缓冲、按 grapheme 换行与平台原生段落命中（CoreText / DirectWrite / Pango `xy_to_index`）、Undo 合并、选区视口裁剪与基础 Bidi/RTL。
- **统一 GPU 渲染器**：扩展 `Scene` 原语（圆角描边、阴影、渐变、图层透明度、变换矩阵、内存纹理），从 `render/metal.nim` 剥离碎纸硬编码，建设 macOS Metal / Windows D3D11+DirectComposition / Linux OpenGL（`GtkGLArea`）通用合成器与 VSync 帧循环。
- **高频桌面控件**：Tabs、Select、Radio、Table、Tree、SplitPane、Modal、Toast、Popover、可变行高虚拟列表与基础属性过渡动画。

### 阶段四：可访问性、国际化与 E2E 质量体系（v1.0+）

- **无障碍（Accessibility）**：接入 `NSAccessibility` / Windows `UIAutomation` / Linux `AT-SPI`。
- **i18n**：locale 匹配、ICU/CLDR 复数与日期数字格式化、类型化目录生成。
- **自动化与性能基线**：兼容 `MYGO_AUTOMATION` 自动化 Socket，建立真机 GUI E2E（真实多语种 IME、混合 DPI、媒体键）与输入延迟/内存/帧率回归基准。

---

## 4. P0 修复与验证记录

日期：2026-12-02

### 已落地修复

- **P0-1（Modal 遮罩层拦截）**：`hitIndex`、`hitIndexInEditor`、`focusedInputIndex`、`handleMouseMove`、`handleKeyDown`、`clickKey` 与 `pointerIn` 统一校验 `layer >= engine.topModalLayer`；`hoverRects` 与新增 `hoverLayers` 改为每帧 `Engine.render` 在 `view(c)` 之后、`collectHits` 之前统一重置，消除帧中途达到 4096 上限时清空导致的悬停丢失。
- **P0-2（`Document` ARC 引用环）**：将 `Document` 拆分为 `DocumentObj` + `ref DocumentObj`，通过弱索引表 `activeDocuments` + `=destroy` 钩子打破 `Document ↔ FileWatcher` 强引用环，未显式调用 `close()` 时离开作用域即释放文件监视器并安全忽略迟到事件。
- **P0-3（Cairo `cropImage` 与 `GError`）**：`cropImage` 直接从已缓存完整 `cairo_image_surface` 读取宽高与像素拷贝子区域，命中和未命中均不再重读磁盘；`loadImage` 错误路径改为 `g_error_free` 释放 `GError`。
- **P0-4（macOS 滚轮与 `Shift+Tab`）**：`darwin/surface.nim` 新增 `darwinScrollDeltas`，对 AppKit `scrollingDeltaX/Y` 取反，非精确滚轮按 40 DIP/line 缩放，接入横滚与 `Shift+滚轮` 水平滚动；`ui/view.nim` 将 `insertBacktab:` 正确分发为 `handleKeyDown("tab", KeyShift)`。
- **P0-5（IPC 宏与结构化错误）**：`ipc_macros.nim` 中 `bindService` / `resolveProc` 改为 `formal[i][^2]` 取参数类型；`ipc_registry.nim` 统一校验非页面作用域 `sendChunk` 的 JSON 合法性；`ipcpool.nim` / `window_bridge.nim` / `platform/bridge.nim` 全链路透传 `IpcAppError` 的 `kind` 与 `hint` 到 JS `Error` 对象，并在 `handleMessage` 中安全校验 `id`/`method`。
- **P0-6（Darwin/Linux FFI 异常防火墙）**：为 `darwin/surface.nim`、`darwin/window.nim`、`darwin/protocol.nim` 与 `linux/webview.nim` 中的 `{.cdecl.}` 回调补齐 `try/except` 拦截，避免 Nim 异常跨 C/ObjC/GTK 栈展开。
- **P0-7（窗口生命周期与退出守卫）**：为 `window_base.nim` 全部原生窗口修改方法补齐 `w != nil and not w.closed` 守卫；`core/window.nim` 改为建窗前先注册 `windows[id]`（失败回滚）以免丢失同步早期事件；`core/app.nim` 新增可配置 `quitOnLastWindowClosed`（默认 `true`），且 `requestQuit` 先逐一询问打开窗口的 `onClose` 钩子并保存几何状态。

### 自动化验证

- `./scripts/check.sh`：macOS (`darwin`)、Linux (`linux`)、Windows (`windows`) 三端静态检查全部通过。
- `./scripts/test.sh`：macOS 全量 **38 个测试文件全部通过**（含新增回归测试：`tests/test_ui.nim`、`tests/test_document.nim`、`tests/test_ipc.nim`、`tests/test_window_options.nim`）。
- 尚待 Linux 实机/容器复核：`render/cairo.nim` 的 `cropImage` 运行期行为（已通过 Linux 静态类型与 FFI 符号检查）。

---

## 5. P1 修复与验证记录

日期：2026-12-02

### 已落地修复

- **P1-1（流式 IPC 隔离、Watchdog 零空闲轮询与队列收口）**：
  - `ipcpool.nim` 新增独立流式通道（`streamRequests` + `streamThreads`），按 `backgroundStreaming(methodName)` 路由，避免慢速流式调用钉死常规后台工作池。
  - `watchdogMain` 在无定时任务时阻塞于 `shared.watch.recv`，彻底消除空闲 20ms 忙轮询；有任务时按最近 deadline 动态睡眠。
  - worker 线程完成结果 JSON 校验并标记 `validatedJson`，UI 线程 `completeIpcCall` 直接透传，免除二次 `parseJson` 与重序列化开销。
  - `pageevents.nim` 引入 `MaxPendingPageFrames = 4096` 上限与丢弃计数，新增 `shutdownPageEvents()` 并接入 `app.nim` 退出清理释放残留 `SharedBytes`。
- **P1-2（`FileServer` 零拷贝快照与 `embedAssets` 编译期校验）**：
  - `MountEntry` / `MountSnapshot` 改为不可变 Copy-on-Write 引用，每次 HTTP 请求仅在锁内复制单个 `ref` 指针（O(1)），不再深拷贝内存挂载表；不可变 `memoryRoot` 免锁读取。
  - `embedAssets` 目录不存在时直接触发编译期 `error`，避免静默打包空白应用。
- **P1-3（UI 布局去重测、视口裁剪与离线状态回收）**：
  - `arrangeScroll` 移除对每个子节点的第二次重复 `measure`；`Engine.render` 仅在 `applyScroll` 实际改变滚动偏移时才执行第二遍 `arrangeRoot`。
  - `nkScroll` 绘制路径按可视区域 `[n.y, n.y + n.h]` 跳过离屏子节点。
  - `Engine` 增加 `frameCounter` 与 `keyLastSeen`，每 60 帧在 key 数 >256 时自动回收超过 120 帧未渲染的非焦点动态 key 残留状态。
- **P1-4（文本排版、命中与选区复杂度优化）**：
  - `text/grapheme.nim` 将单步边界函数限制在所在行切片内扫描（LF 遵循 UAX #29 GB4 强边界），将大文档光标移动从 $O(\text{docLen})$ 降至 $O(\text{lineLen})$。
  - `text/measure.nim` 的 `computeLayout` 与 `ellipsizeText` 全面切换至 `graphemeBoundaries` + **二分查找**，彻底修复多码点 grapheme 簇被切分问题并将换行降至 $O(G \log G)$。
  - `ui/editor.nim` 的 `caretIndexLine` 改为二分查找（$O(\log G)$ 测宽）；`ui/paint.nim` 的 `paintSelection` 增加多行视口裁剪。
- **P1-5（统一 O(1) 字节预算 LRU 缓存）**：
  - 新增零依赖通用组件 `src/nimi/cache.nim`（`LruCache[K, V]`，O(1) 双向链表 + 哈希索引，同时支持条目数与字节预算限制）。
  - `text/measure.nim`、`render/cg.nim`、`render/cairo.nim` 与 `platform/windows/graphics.nim` 全部切换为 LRU 淘汰；三端图片缓存默认 64 MiB 解码像素预算并统一新增 `setImageCacheBudget` 与 `imageCacheBytes`（Windows 通过 `render/gdi.nim` 透传）。

### 自动化验证

- `./scripts/check.sh`：macOS (`darwin`)、Linux (`linux`)、Windows (`windows`) 三端静态检查全部通过。
- `./scripts/test.sh`：macOS 全量 **39 个测试文件全部通过**（含新增 `tests/test_cache.nim` 及 `test_render`、`test_ipc_pool`、`test_fileserver`、`test_ui`、`test_unicode` 的 P1 专项回归用例）。

---

## 6. P2 修复与验证记录

日期：2026-12-02

### 已落地修复

- **P2-1（输入、右键、光标契约与 `disabled` 控件状态）**：
  - `platform/contract.nim` 新增 `MouseButton`（左/右/中）、`CursorShape`（默认/手型/文本/移动/双向缩放）、`SurfaceHandler.{mouseDownEx, mouseUpEx, mouseLeave, keyUp}` 与 `NativeWindow.setCursor`（及 `unsupported.nim` 默认实现），并完整接入 macOS（AppKit `rightMouseDown:`/`otherMouseDown:`/`mouseExited:`/`keyUp:`/`NSCursor`）、Linux（GDK 按钮 1/2/3、`leave-notify-event`、`key-release-event`、`gdk_cursor_new_from_name`）与 Windows（`WM_RBUTTONDOWN`/`WM_MBUTTONDOWN`/`WM_MOUSELEAVE`+`TrackMouseEvent`/`WM_KEYUP`/`WM_SETCURSOR`）。
  - 原生 UI 补齐 `.disabled()`（禁交互/禁聚焦并降对比度渲染）、`.whenRightClicked()`、`.cursor()`、`Shift+Click` 文本选区扩展、`handleMouseLeave` 复位悬停与光标、`keyReleased()` 释放键查询。
- **P2-2（字体、Win32 双缓冲复用与 Metal 释放）**：
  - macOS（`render/cg.nim` + `text/measure.nim`）与 Linux（`pangohelper.nim`）支持直接转发用户 `.family()` 自定义字体名。
  - Windows `host.c` 增加每窗口持久化 `NimiBackbuffer`（`HDC` + `HBITMAP`），仅在客户区尺寸变更时重建并在 `WM_NCDESTROY` 释放，消除每帧 `WM_PAINT` 反复创建/销毁兼容位图。
  - `render/metal.nim` 在 `initMetalShred` 中补齐 `defer: release(library)` 修复 `MTLLibrary` 泄漏。
- **P2-3（WebView `about:blank` 显式隔离与 CORS 收紧）**：
  - `pagepolicy.nim` 新增 `PageTrust.allowBlank`，仅在内联 `html` / 空 URL 窗口或调用 `Window.loadHTML`（无 `baseURL`）时信任 `about:blank`，URL/FileServer 窗口不再放行 `about:blank`；`bridge.nim` 的 `guardPageScript` 同步按 `allowBlank` 裁剪脚本条件。
  - `darwin/protocol.nim`、`linux/webview.nim` 与 `linux/media_server.nim` 根据请求 `Origin` 收紧 `Access-Control-Allow-Origin`，拒绝向外部第三方 `http(s)` 来源暴露 `*`。
- **P2-4（CLI `nimi dev` 与 Windows 交叉构建资源嵌入）**：
  - `cli/dev.nim` 改为逐目录遍历并过滤 `.git`/`.nimi`/`dist`/`node_modules`/`target`/`mygo`；编译失败后保持 `nimi dev` 与前端服务存活等待下次保存；退出时通过子进程树清理（POSIX `pkill -TERM -P` / Windows `taskkill /T /F`）防止孤儿前端进程；当项目存在 bindings 时变更自动重跑 `generate`。
  - `cli/winres.nim` 新增 `compileWindowsRc`（支持 `zig rc` / `windres` / `llvm-rc`），并在 `cli/build_windows.nim` 的 `zig cc` 交叉构建路径中接入，使交叉编译的 Windows `.exe` 同样嵌入图标与 PerMonitorV2 DPI Manifest。

### 自动化验证

- `./scripts/check.sh`：macOS (`darwin`)、Linux (`linux`)、Windows (`windows`) 三端静态检查全部通过。
- `./scripts/test.sh`：macOS 全量 **39 个测试文件全部通过**（含 `test_ui.nim`、`test_desktop.nim`、`test_cli_windows.nim`（含真实 `zig rc` 生成 `.res` 校验）与 `test_platform_contract.nim`）。



