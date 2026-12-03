# 异步 IPC 与工作池

> 2026-12-02 更新（v0.6.8+）。三平台共用 `core/sharedqueue.nim`、`core/ipcpool.nim` 与 `core/pageevents.nim`：包含文档级请求隔离、独立流式工作线程通道（不阻塞常规后台池）、条件变量零轮询 Watchdog、worker 侧 JSON 校验免 UI 二次解析及结构化 `IpcAppError(kind, hint)` 透传。

> 2026-11-07 · 对应 `src/nimi/core/ipcpool.nim`、`src/nimi/core/ipc.nim`、
> `src/nimi/core/window.nim`。本文解释“IPC 在 UI 线程同步 dispatch”的含义、
> 为什么不能把所有服务直接搬到线程池，以及现在的使用方式和边界。

---

## 页面生命周期与流控

顶层文档的 Bridge 在启动时注册唯一文档标识。页面离开或新文档注册时，宿主取消旧文档的后台请求，丢弃未投递的分块和迟到结果。响应执行时 Bridge 再核对文档标识。浏览器从返回缓存恢复页面时会建立新的文档会话。

`ctx.sendChunk(json)` 在独立流式工作线程中等待页面确认（不占用常规后台工作池）。每个请求最多有一个未确认分块，JSON 编码上限为 1 MiB。前端的 `onChunk` 可以返回 Promise，处理结束后 Bridge 确认分块，最终结果在所有分块确认后交付。参数超限、JSON 无效或请求取消时返回 `false`。页面离开、`AbortSignal`、请求超时或关窗会释放等待中的工作线程。服务可用 `timeoutMs` 限制等待时间，并在 `sendChunk` 返回 `false` 后结束工作。

独立的窗口事件和广播由 `emitWindow`、`broadcastPage` 投递。需要跟随某次请求的进度应使用 `sendChunk`。

---

## 1. “同步 dispatch”是什么意思

页面调用：

```js
const name = await Greeter.greet("Ada");
```

这条路径在修复前是：

```text
WKWebView JS
  → postMessage
  → macOS 主线程 message handler
  → Window.handleMessage
  → dispatch("Greeter.greet", args)   ← 直接在 UI 线程执行
  → window.__nimi._resolve(...)
```

`dispatch` 会立即调用绑定的 Nim proc。如果这个方法里做了：

- 网络请求；
- 大文件读写；
- 图片解码/压缩；
- SQLite 查询；
- 大量 JSON 编解码或 CPU 计算；

那么 **UI 线程（AppKit 主线程）会在整个调用期间被占住**。窗口不能重绘、
不能处理点击/键盘、菜单和动画都会卡住。页面的 `Promise` 虽然是异步 API，
但它只能等待 Nim 侧返回，不能避免主线程被阻塞。

这就是“IPC 仍在 UI 线程同步 dispatch”。

---

## 2. 为什么不能把所有 `bindService` 自动搬到工作线程

`bindService` 生成的闭包通常会捕获：

- `ref object` 应用状态；
- 控件树、窗口、剪贴板、菜单等 UI 对象；
- `Content.Engine`、场景和渲染状态。

Nim 的 `gcsafe` 只表示“不会做 GC 不安全的操作”，**不表示数据竞争安全**。
把这些闭包直接放到线程池会有两类问题：

1. 多个线程同时改同一个 `ref`/`Table`/`seq`，产生数据竞争；
2. 工作线程直接调用 AppKit/WKWebView（例如 `eval`、`invalidate`、对话框）
   会崩溃或产生未定义行为。

因此当前设计是明确的两条路径：

| 路径 | 执行线程 | 适合做什么 |
|---|---|---|
| `bindService`（已有 API） | UI 线程 | 读写应用状态、控件树、窗口、菜单、短小计算 |
| `bindBackgroundService`（新增） | IPC 工作池 | 网络/磁盘/CPU 等耗时任务，输入输出都是 JSON 字符串 |

这样既解决了 UI 卡顿，又不破坏既有代码的主线程契约。

---

## 3. 使用后台 IPC 服务

后台方法必须是顶层、`{.nimcall, gcsafe.}` 的 proc，参数和返回值都是 JSON
字符串。它不能访问 UI，也不应修改非线程安全的应用全局状态。

```nim
import std/json
import nimi

proc searchWork(args: string, context: IpcCallContext): string {.gcsafe.} =
  ## 工作线程执行。只做线程安全的 I/O/计算。
  let query = parseJson(args)[0].getStr
  for page in 0 ..< pageCount(query):
    if context.isCancelled():
      raise newException(IOError, "search cancelled")
    accumulate(searchPage(query, page))   # 必须自行保证线程安全
  $(%*results())

proc registerServices() =
  bindBackgroundService("Catalog", [
    backgroundMethod("search", searchWork,
      params = [ParamDef(name: "query", typ: "string")],
      resultType: "string",
      timeoutMs = 15_000)  # 0 表示不设超时
  ])
```

页面调用方式与普通服务完全一致：

```ts
const songs = await Catalog.search("中文");
```

生成的 TypeScript 会把同步方法和后台方法合并到同一个服务对象里：

```ts
export const Catalog = {
  search(query: string): Promise<string> { ... },
} as const;
```

### 运行时路径

```text
WKWebView JS
  → postMessage
  → UI 线程 handleMessage
  → hasBackgroundMethod? 是
  → submitIpc(...)          ← 只做入队，不执行工作
  → IPC worker 线程（或独立流式线程）执行 work(args, context) 并完成 JSON 校验
  → SharedQueue(SharedBytes) 发送 IpcResult
  → wakeMainThread()        ← 唤醒主线程
  → UI 线程 drainIpcPool()
  → completeIpcCall()       ← 透传已校验 JSON 或结构化 IpcAppError(kind, hint)
  → window.__nimi._resolve/_reject
```

UI 线程只负责解析消息、入队和最后的 `eval`，实际工作在线程池里完成。

---

## 4. 背压、错误和关闭

### 背压

工作池默认：

- 4 个 worker；
- 最多 256 个在途请求；
- 超出上限时 `submitIpc` 返回 false，页面 Promise 立即被 reject：
  `IPC queue is full or worker pool is closed`。

主线程不会因为队列满而阻塞。可以在第一次后台调用前调整：

```nim
app.whenReady(proc() =
  startIpcPool(workers = 8, maxInflight = 512)
  # ...
)
```

`startIpcPool` 必须在 UI 线程调用；重复调用不会重建已有池。

### 超时与取消

- `backgroundMethod` 的 `timeoutMs` 默认 30 秒；`0` 表示不设超时。
- 超时由池中的 watchdog 线程触发：设置 `context` 的取消标志，向 UI 线程
  投递 `IPC call timed out`，页面 Promise 立即 reject。
- 窗口关闭时 `Window.fireClosed` 调用 `cancelIpcWindow`：该窗口所有在途调用
  的取消标志被置位，watchdog 项被移除，迟到结果被丢弃。
- 工作函数必须在安全点检查 `context.isCancelled()`。池不会抢占/杀死正在
  阻塞的 work；超时只保证页面 Promise 结算和结果丢弃，不保证 work 立即结束。
- 超时/取消后，worker 仍占用一个在途名额直到 work 返回；不要用它来规避
  I/O 超时，work 内部仍应设置 curl `--max-time`、文件大小上限等。

### 错误

- `work` 抛出的 `CatchableError` 会变成 `_reject(message)`。
- 返回值不是合法 JSON 时也会 reject（`invalid background IPC response`）。
- 工作线程不会把异常直接抛到 UI 线程。

### 关闭

`App.run` 在 native loop 退出后执行：

```nim
setIpcCompletion(nil)
shutdownIpcPool(200)
shutdownLoop()
```

`shutdownIpcPool` 会停止接收新请求、唤醒 worker、有限等待并 join。超过超时
仍未退出（例如工作函数不响应取消）时，按进程退出场景放弃 worker/shared
状态，避免退出被无限阻塞。

---

## 5. 边界与后续

已实现：

- 显式后台服务注册；
- 多 worker 线程池；
- 有界在途请求和立即拒绝；
- 主线程结果投递和 Promise resolve/reject；
- per-call 超时、窗口关闭取消、迟到结果丢弃；
- 关闭时有界等待；
- TypeScript 合并生成；
- 测试 `tests/test_ipc.nim`（注册/TS）和 `tests/test_ipc_pool.nim`
  （结果、错误、背压、超时、窗口取消、窗口 resolve/reject）。

尚有限制：

- 超时/取消不会强行终止正在阻塞的 work；work 必须自行检查取消并限制 I/O
  时间（例如 curl 的 `--max-time`、文件读取大小上限）。
- 双向 Channel 和消息批处理仍待实现。单向返回使用 `ctx.sendChunk`。
- 手写 `backgroundMethod` 需要声明 `params` 和 `resultType`。`bindBackground` 可自动生成结构体、枚举、数组、`Option` 和 `Table` 的 TypeScript 类型。
- 一个进程只有一个全局 IPC 池；不同服务共享 4 个默认 worker。重 CPU 和
  慢 I/O 混在一起时，建议调大 `workers` 或拆成应用自己的 `TaskExecutor`。
- `bindService` 的同步方法仍按主线程契约执行；短小 UI 状态操作应继续用它。

如果后续要实现“所有服务自动异步”，必须先引入可序列化的服务状态或
actor 模型，并重新定义 UI 对象的所有权；不能只把闭包塞进线程池。
