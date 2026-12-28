## Worker pool for background IPC methods.
##
## Requests and responses cross the thread boundary as `SharedBytes` (raw
## `allocShared` UTF-8 buffers) inside `SharedQueue`, completely avoiding
## GC/ARC heap sharing across threads.

import std/[atomics, monotimes, os, osproc, tables, times]

import ./[ipc_registry, jsonfast, loop, pageevents, sharedqueue]

type
  RawIpcRequest = object
    requestId: uint64
    windowId: uint64
    callId: int64
    args: SharedBytes
    work: IpcWork
    flow: ptr IpcFlow
    pageScoped: bool

  RawIpcResult = object
    requestId: uint64
    value: SharedBytes
    error: SharedBytes
    errorKind: SharedBytes
    errorHint: SharedBytes
    timedOut: bool
    validatedJson: bool

  IpcResult* = object
    requestId*: uint64
    windowId*: uint64
    callId*: int64
    pageId*: string
    value*, error*: string
    errorKind*, errorHint*: string
    timedOut*: bool
    validatedJson*: bool

  WatchKind = enum
    wkAdd, wkRemove, wkStop

  WatchCommand = object
    kind: WatchKind
    requestId: uint64
    deadline: MonoTime
    flow: ptr IpcFlow

  Shared = object
    requests: SharedQueue[RawIpcRequest]
    streamRequests: SharedQueue[RawIpcRequest]
    results: SharedQueue[RawIpcResult]
    watch: SharedQueue[WatchCommand]
    finished: Atomic[int]
    stopping: Atomic[bool]

  WorkerArg = object
    shared: ptr Shared
    streaming: bool

  PendingCall = object
    windowId: uint64
    callId: int64
    pageId: string
    flow: ptr IpcFlow
    cancelled, timedOut: bool

  Pool = ref object
    shared: ptr Shared
    threads: seq[Thread[WorkerArg]]
    streamThreads: seq[Thread[WorkerArg]]
    watchdog: Thread[ptr Shared]
    pending: Table[uint64, PendingCall]
    byWindow: Table[uint64, seq[uint64]]
    maxInflight: int
    closing: bool

var
  pool: Pool
  poolStopped = false
  lastRequestId: uint64
  completion: proc(result: IpcResult) {.closure.}

proc freeRawRequest(req: var RawIpcRequest) {.nimcall, gcsafe.} =
  freeSharedBytes(req.args)

proc freeRawResult(res: var RawIpcResult) {.nimcall, gcsafe.} =
  freeSharedBytes(res.value)
  freeSharedBytes(res.error)
  freeSharedBytes(res.errorKind)
  freeSharedBytes(res.errorHint)

proc sendRawRequest(q: var SharedQueue[RawIpcRequest],
                    req: sink RawIpcRequest): bool {.gcsafe.} =
  var copy = req
  if not q.send(copy):
    freeRawRequest(copy)
    return false
  true

proc sendRawResult(q: var SharedQueue[RawIpcResult],
                   res: sink RawIpcResult): bool {.gcsafe.} =
  var copy = res
  if not q.send(copy):
    freeRawResult(copy)
    return false
  true

proc setIpcCompletion*(fn: proc(result: IpcResult) {.closure.}) =
  ## Set from the UI thread. Pass nil on shutdown to drop late completions.
  completion = fn

proc drainIpcPool*() =
  ## UI thread only. Delivers completed results; workers and the watchdog wake
  ## the main thread.
  if pool == nil or pool.shared == nil:
    return
  while pool != nil and pool.shared != nil:
    var raw: RawIpcResult
    if not pool.shared.results.tryRecv(raw):
      break
    if not pool.pending.hasKey(raw.requestId):
      freeRawResult(raw)
      continue
    var pending = pool.pending[raw.requestId]
    let result = IpcResult(
      requestId: raw.requestId,
      windowId: pending.windowId,
      callId: pending.callId,
      pageId: pending.pageId,
      value: takeSharedString(raw.value),
      error: takeSharedString(raw.error),
      errorKind: takeSharedString(raw.errorKind),
      errorHint: takeSharedString(raw.errorHint),
      timedOut: raw.timedOut,
      validatedJson: raw.validatedJson)
    if result.timedOut:
      if not pending.cancelled and not pending.timedOut:
        pending.timedOut = true
        pending.flow.cancel()
        pool.pending[result.requestId] = pending
        if completion != nil:
          completion(result)
      continue
    pool.pending.del(result.requestId)
    pool.shared.watch.send(WatchCommand(kind: wkRemove, requestId: result.requestId))
    if pool.byWindow.hasKey(pending.windowId):
      var ids = pool.byWindow[pending.windowId]
      for i, id in ids:
        if id == result.requestId:
          ids.delete(i)
          break
      if ids.len == 0: pool.byWindow.del(pending.windowId)
      else: pool.byWindow[pending.windowId] = ids
    releaseIpcFlow(pending.flow)
    if not pending.cancelled and not pending.timedOut and completion != nil:
      completion(result)

proc watchdogMain(shared: ptr Shared) {.thread.} =
  var items: Table[uint64, WatchCommand]
  while true:
    var command: WatchCommand
    if items.len == 0:
      # Block on condition variable with zero wakeups while no timed calls exist.
      if not shared.watch.recv(command):
        return
      case command.kind
      of wkAdd:
        items[command.requestId] = command
      of wkRemove:
        var item: WatchCommand
        if items.pop(command.requestId, item):
          releaseIpcFlow(item.flow)
      of wkStop:
        return
    while shared.watch.tryRecv(command):
      case command.kind
      of wkAdd:
        items[command.requestId] = command
      of wkRemove:
        var item: WatchCommand
        if items.pop(command.requestId, item):
          releaseIpcFlow(item.flow)
      of wkStop:
        for item in items.values:
          releaseIpcFlow(item.flow)
        return
    if items.len == 0:
      continue
    let now = getMonoTime()
    var expired: seq[uint64]
    var hasEarliest = false
    var earliest: MonoTime
    for id, item in items:
      if now >= item.deadline:
        expired.add id
      elif not hasEarliest or item.deadline < earliest:
        earliest = item.deadline
        hasEarliest = true
    for id in expired:
      let flow = items[id].flow
      items.del(id)
      discard sendRawResult(shared.results, RawIpcResult(
        requestId: id,
        error: toSharedBytes("IPC call timed out"),
        timedOut: true))
      flow.cancel()
      releaseIpcFlow(flow)
      wakeMainThread()
    if items.len > 0 and hasEarliest:
      let remainingMs = (earliest - now).inMilliseconds
      sleep(int(clamp(remainingMs, 1'i64, 20'i64)))

proc workerMain(arg: WorkerArg) {.thread.} =
  let shared = arg.shared
  defer:
    discard shared.finished.fetchAdd(1)
  while true:
    var request: RawIpcRequest
    let ok =
      if arg.streaming: shared.streamRequests.recv(request)
      else: shared.requests.recv(request)
    if not ok:
      break
    if request.work == nil:
      freeRawRequest(request)
      break
    let argsStr = takeSharedString(request.args)
    var value, error, errorKind, errorHint: string
    var validatedJson = false
    if shared.stopping.load():
      error = "IPC worker pool is shutting down"
    elif request.flow.cancelled.load():
      error = "IPC call cancelled"
    else:
      try:
        let flow = if request.pageScoped: request.flow else: nil
        value = request.work(argsStr, newIpcCallContext(addr request.flow.cancelled,
          request.windowId, request.callId, flow, request.requestId))
        if value.len == 0:
          value = "null"
          validatedJson = true
        elif isValidJsonFast(value):
          validatedJson = true
        else:
          value = ""
          error = "invalid background IPC response"
      except IpcAppError as e:
        error = e.msg
        errorKind = e.kind
        errorHint = e.hint
      except CatchableError as e:
        error = e.msg
      except Exception as e:
        value = ""
        validatedJson = false
        error = $e.name & ": " & e.msg
    discard sendRawResult(shared.results, RawIpcResult(
      requestId: request.requestId,
      value: toSharedBytes(value),
      error: toSharedBytes(error),
      errorKind: toSharedBytes(errorKind),
      errorHint: toSharedBytes(errorHint),
      validatedJson: validatedJson))
    wakeMainThread()
    if shared.stopping.load():
      break

proc defaultIpcWorkers(): int =
  let cpus =
    try:
      countProcessors()
    except CatchableError:
      0
  if cpus <= 0:
    4
  else:
    max(4, min(12, cpus))

proc startIpcPool*(workers = 4, maxInflight = 256, streamWorkers = 4) =
  ## UI thread only. Default to four for short requests. Explicit `workers = 0` scales to the machine's CPU count
  ## (4..12) so concurrent background requests do not queue behind slow ones.
  ## Safe to call repeatedly; later calls do not resize.
  if pool != nil:
    return
  let count = max(1, if workers > 0: workers else: defaultIpcWorkers())
  let streamCount = max(1, streamWorkers)
  let instance = Pool(maxInflight: max(1, maxInflight))
  instance.shared = cast[ptr Shared](allocShared0(sizeof(Shared)))
  initSharedQueue(instance.shared.requests, max(16, maxInflight))
  initSharedQueue(instance.shared.streamRequests, max(16, maxInflight))
  initSharedQueue(instance.shared.results, max(16, maxInflight))
  initSharedQueue(instance.shared.watch, 64)
  instance.shared.finished.store(0)
  instance.shared.stopping.store(false)
  instance.threads.setLen(count)
  for i in 0 ..< count:
    createThread(instance.threads[i], workerMain,
                 WorkerArg(shared: instance.shared, streaming: false))
  instance.streamThreads.setLen(streamCount)
  for i in 0 ..< streamCount:
    createThread(instance.streamThreads[i], workerMain,
                 WorkerArg(shared: instance.shared, streaming: true))
  createThread(instance.watchdog, watchdogMain, instance.shared)
  pool = instance
  poolStopped = false

proc submitIpc*(windowId: uint64, callId: int64, methodName, args: string,
                work: IpcWork, timeoutMs: int = 0, pageId = "",
                streaming = false): bool =
  ## Returns false when the pool is closed/not on the UI thread or the
  ## in-flight limit is reached. Callers should reject the page promise.
  if work == nil or not isMainThread() or poolStopped:
    return false
  if pool == nil:
    startIpcPool()
  let instance = pool
  if instance == nil or instance.closing or instance.pending.len >= instance.maxInflight:
    return false
  inc lastRequestId
  let requestId = lastRequestId
  let flow = newIpcFlow()
  instance.pending[requestId] = PendingCall(windowId: windowId,
    callId: callId, pageId: pageId, flow: flow)
  var ids = instance.byWindow.getOrDefault(windowId)
  ids.add requestId
  instance.byWindow[windowId] = ids
  if timeoutMs > 0:
    retainIpcFlow(flow)
    instance.shared.watch.send(WatchCommand(kind: wkAdd, requestId: requestId,
      deadline: getMonoTime() + initDuration(milliseconds = timeoutMs), flow: flow))
  let req = RawIpcRequest(
    requestId: requestId,
    windowId: windowId,
    callId: callId,
    args: toSharedBytes(args),
    work: work,
    flow: flow,
    pageScoped: pageId.len > 0)
  let sent =
    if streaming:
      sendRawRequest(instance.shared.streamRequests, req)
    else:
      sendRawRequest(instance.shared.requests, req)
  if not sent:
    instance.pending.del(requestId)
    if instance.byWindow.hasKey(windowId):
      var wids = instance.byWindow[windowId]
      for i, id in wids:
        if id == requestId:
          wids.delete(i)
          break
      if wids.len == 0: instance.byWindow.del(windowId)
      else: instance.byWindow[windowId] = wids
    if timeoutMs > 0:
      discard instance.shared.watch.send(WatchCommand(kind: wkRemove, requestId: requestId))
    releaseIpcFlow(flow)
    return false
  true

proc activeIpcPage*(windowId, requestId: uint64): string =
  ## UI thread only. An empty result also drops chunks queued before cancellation.
  if pool != nil:
    let pending = pool.pending.getOrDefault(requestId)
    if pending.windowId == windowId and not pending.cancelled and not pending.timedOut:
      return pending.pageId

proc acknowledgeIpcChunk*(windowId, requestId, chunkId: uint64, pageId: string) =
  if pool == nil or pageId.len == 0 or activeIpcPage(windowId, requestId) != pageId:
    return
  pool.pending[requestId].flow.acknowledge(chunkId)

proc cancelIpcCall*(windowId: uint64, callId: int64, pageId = ""): bool =
  ## UI thread only. Marks one in-flight call cancelled and rejects its promise.
  if pool == nil or not pool.byWindow.hasKey(windowId):
    return false
  let instance = pool
  for id in instance.byWindow[windowId]:
    if not instance.pending.hasKey(id):
      continue
    var pending = instance.pending[id]
    if pending.callId == callId and pending.pageId == pageId and
        not pending.cancelled and not pending.timedOut:
      pending.cancelled = true
      pending.flow.cancel()
      instance.pending[id] = pending
      instance.shared.watch.send(WatchCommand(kind: wkRemove, requestId: id))
      if completion != nil:
        completion(IpcResult(requestId: id, windowId: windowId, callId: callId,
          pageId: pageId, error: "IPC call cancelled"))
      return true
  false

proc cancelIpcWindow*(windowId: uint64) =
  ## UI thread only. Stops delivery and asks all in-flight work for this
  ## window to stop; late results are discarded when they arrive.
  if pool == nil or not pool.byWindow.hasKey(windowId):
    return
  let instance = pool
  let ids = instance.byWindow[windowId]
  instance.byWindow.del(windowId)
  for id in ids:
    if not instance.pending.hasKey(id):
      continue
    var pending = instance.pending[id]
    if pending.cancelled:
      continue
    pending.cancelled = true
    pending.flow.cancel()
    instance.pending[id] = pending
    instance.shared.watch.send(WatchCommand(kind: wkRemove, requestId: id))

proc shutdownIpcPool*(timeoutMs: int = 1000) =
  ## UI thread only. Stops admission, cancels pending work, wakes idle workers,
  ## and joins them. A worker still stuck past timeoutMs is abandoned like
  ## TaskExecutor.
  if pool == nil or pool.closing:
    return
  let instance = pool
  instance.closing = true
  instance.shared.stopping.store(true)
  var ids: seq[uint64]
  for id in instance.pending.keys:
    ids.add id
  for id in ids:
    var pending = instance.pending[id]
    pending.cancelled = true
    pending.flow.cancel()
    instance.pending[id] = pending
    instance.shared.watch.send(WatchCommand(kind: wkRemove, requestId: id))
  instance.shared.watch.send(WatchCommand(kind: wkStop))
  closeSharedQueue(instance.shared.watch)
  joinThread(instance.watchdog)
  for _ in 0 ..< instance.threads.len:
    instance.shared.requests.send(RawIpcRequest())
  closeSharedQueue(instance.shared.requests)
  for _ in 0 ..< instance.streamThreads.len:
    instance.shared.streamRequests.send(RawIpcRequest())
  closeSharedQueue(instance.shared.streamRequests)
  let totalWorkers = instance.threads.len + instance.streamThreads.len
  let deadline = getMonoTime() +
    initDuration(milliseconds = max(0, timeoutMs))
  while instance.shared.finished.load() < totalWorkers and
      getMonoTime() < deadline:
    drainIpcPool()
    sleep(1)
  if instance.shared.finished.load() >= totalWorkers:
    for thread in instance.threads:
      joinThread(thread)
    for thread in instance.streamThreads:
      joinThread(thread)
    drainIpcPool()
    for _, pending in instance.pending:
      releaseIpcFlow(pending.flow)
    instance.pending.clear()
    instance.byWindow.clear()
    deinitSharedQueue(instance.shared.requests, freeRawRequest)
    deinitSharedQueue(instance.shared.streamRequests, freeRawRequest)
    deinitSharedQueue(instance.shared.results, freeRawResult)
    deinitSharedQueue(instance.shared.watch)
    deallocShared(instance.shared)
    instance.shared = nil
  pool = nil
  poolStopped = true

proc resetIpcPoolForTests*() =
  ## Allows test suites to restart the pool cleanly after `shutdownIpcPool()`.
  if pool == nil:
    poolStopped = false
