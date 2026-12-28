## Bounded background executor built on `SharedQueue` (ARC/atomicArc safe).
##
## Workers exchange raw `SharedBytes` buffers rather than GC/ARC strings; UI
## callbacks stay on the owning thread and run only from `poll()`.
## Cancellation is cooperative: work receives a `TaskContext` and should stop at
## the next safe point. A close with a timeout may abandon a stuck worker so
## application shutdown never waits indefinitely.

import std/[atomics, monotimes, os, tables, times]

import ./[loop, sharedqueue]

type
  TaskContext* = object
    control: ptr Atomic[bool]

  TaskWork* = proc(input: string, context: TaskContext): string
    {.nimcall, gcsafe.}

  TaskResult* = object
    id*: uint64
    value*, error*: string

  RawTaskRequest = object
    id: uint64
    input: SharedBytes
    work: TaskWork
    control: ptr Atomic[bool]

  RawTaskResult = object
    id: uint64
    value: SharedBytes
    error: SharedBytes

  Pending = object
    callback: proc(result: TaskResult)
    control: ptr Atomic[bool]
    deadline: MonoTime
    hasDeadline, timedOut: bool

  Shared = object
    requests: SharedQueue[RawTaskRequest]
    results: SharedQueue[RawTaskResult]
    finished: Atomic[int]
    wakeMain: bool

  TaskExecutor* = ref object
    shared: ptr Shared
    workers: seq[Thread[ptr Shared]]
    pending: Table[uint64, Pending]
    nextId: uint64
    outstanding: int
    capacity: int
    closing: bool

proc freeRawTaskRequest(req: var RawTaskRequest) {.nimcall, gcsafe.} =
  freeSharedBytes(req.input)

proc freeRawTaskResult(res: var RawTaskResult) {.nimcall, gcsafe.} =
  freeSharedBytes(res.value)
  freeSharedBytes(res.error)

proc sendRawTaskRequest(q: var SharedQueue[RawTaskRequest],
                        req: sink RawTaskRequest): bool {.gcsafe.} =
  var copy = req
  if not q.send(copy):
    freeRawTaskRequest(copy)
    return false
  true

proc sendRawTaskResult(q: var SharedQueue[RawTaskResult],
                       res: sink RawTaskResult): bool {.gcsafe.} =
  var copy = res
  if not q.send(copy):
    freeRawTaskResult(copy)
    return false
  true

proc isCancelled*(context: TaskContext): bool {.inline.} =
  context.control != nil and context.control[].load()

proc newControl(): ptr Atomic[bool] =
  result = createShared(Atomic[bool])
  result[].store(false)

proc workerMain(shared: ptr Shared) {.thread.} =
  defer:
    discard shared.finished.fetchAdd(1)
  while true:
    var request: RawTaskRequest
    if not shared.requests.recv(request):
      break
    if request.work == nil:
      freeRawTaskRequest(request)
      break
    let input = takeSharedString(request.input)
    if request.control != nil and request.control[].load():
      discard sendRawTaskResult(shared.results, RawTaskResult(
        id: request.id,
        error: toSharedBytes("Task cancelled")))
      if shared.wakeMain:
        wakeMainThread()
      continue
    var value, error: string
    try:
      value = request.work(input, TaskContext(control: request.control))
    except CatchableError as err:
      error = err.msg
    except Exception as err:
      value = ""
      error = $err.name & ": " & err.msg
    discard sendRawTaskResult(shared.results, RawTaskResult(
      id: request.id,
      value: toSharedBytes(value),
      error: toSharedBytes(error)))
    if shared.wakeMain:
      wakeMainThread()

proc newTaskExecutor*(capacity = 64, workers = 1,
                      wakeOnComplete = false): TaskExecutor =
  ## Create on the UI thread; close explicitly before application shutdown.
  let workerCount = max(1, workers)
  result = TaskExecutor(capacity: max(1, capacity))
  result.shared = cast[ptr Shared](allocShared0(sizeof(Shared)))
  initSharedQueue(result.shared.requests, max(8, capacity))
  initSharedQueue(result.shared.results, max(8, capacity))
  result.shared.finished.store(0)
  result.shared.wakeMain = wakeOnComplete
  result.workers.setLen(workerCount)
  for i in 0 ..< workerCount:
    createThread(result.workers[i], workerMain, result.shared)

proc submit*(executor: TaskExecutor, input: string, work: TaskWork,
             callback: proc(result: TaskResult),
             timeoutMs: int = 0): uint64 =
  ## Returns zero when closed/full. No UI closure is passed to the worker.
  if executor == nil or executor.shared == nil or executor.closing or
      work == nil or executor.outstanding >= executor.capacity:
    return 0
  inc executor.nextId
  result = executor.nextId
  let control = newControl()
  if timeoutMs > 0:
    executor.pending[result] = Pending(
      callback: callback, control: control,
      deadline: getMonoTime() + initDuration(milliseconds = timeoutMs),
      hasDeadline: true)
  else:
    executor.pending[result] = Pending(callback: callback, control: control)
  inc executor.outstanding
  if not sendRawTaskRequest(executor.shared.requests, RawTaskRequest(
      id: result, input: toSharedBytes(input), work: work, control: control)):
    dec executor.outstanding
    executor.pending.del(result)
    deallocShared(control)
    return 0

proc cancel*(executor: TaskExecutor, id: uint64) =
  ## Suppresses delivery and asks the worker to stop. Capacity is released
  ## only when the worker returns the cancelled result.
  if executor == nil or executor.shared == nil: return
  if executor.pending.hasKey(id):
    var pending = executor.pending[id]
    if pending.control != nil:
      pending.control[].store(true)
    pending.callback = nil
    executor.pending[id] = pending

proc pending*(executor: TaskExecutor): int =
  if executor != nil: executor.outstanding else: 0

proc poll*(executor: TaskExecutor) =
  ## Owning-thread only. Safe if a callback submits, cancels, or closes executor.
  if executor == nil or executor.shared == nil: return
  while executor.shared != nil:
    var raw: RawTaskResult
    if not executor.shared.results.tryRecv(raw):
      break
    let result = TaskResult(
      id: raw.id,
      value: takeSharedString(raw.value),
      error: takeSharedString(raw.error))
    if executor.outstanding > 0:
      dec executor.outstanding
    if executor.pending.hasKey(result.id):
      let pending = executor.pending[result.id]
      executor.pending.del(result.id)
      let expired = pending.hasDeadline and getMonoTime() > pending.deadline
      let callback = pending.callback
      if pending.control != nil:
        deallocShared(pending.control)
      if pending.timedOut:
        discard
      elif expired:
        if callback != nil:
          callback(TaskResult(id: result.id, error: "Task timed out"))
      elif callback != nil:
        callback(result)
  if executor.shared == nil:
    return
  var expired: seq[uint64]
  let now = getMonoTime()
  for id, item in executor.pending:
    if item.hasDeadline and not item.timedOut and now >= item.deadline:
      expired.add id
  for id in expired:
    if executor.shared == nil:
      return
    if not executor.pending.hasKey(id):
      continue
    var item = executor.pending[id]
    if item.timedOut:
      continue
    item.timedOut = true
    if item.control != nil:
      item.control[].store(true)
    let callback = item.callback
    item.callback = nil
    executor.pending[id] = item
    if callback != nil:
      callback(TaskResult(id: id, error: "Task timed out"))

proc close*(executor: TaskExecutor, timeoutMs: int = 1000) =
  ## Drops callbacks, cancels pending work, and joins workers. If a stuck
  ## task ignores cancellation past `timeoutMs`, the executor abandons the
  ## worker (and its shared state) instead of blocking shutdown forever.
  if executor == nil or executor.shared == nil:
    return
  executor.closing = true
  var ids: seq[uint64]
  for id in executor.pending.keys:
    ids.add id
  for id in ids:
    var item = executor.pending[id]
    if item.control != nil:
      item.control[].store(true)
    item.callback = nil
    executor.pending[id] = item
  for _ in 0 ..< executor.workers.len:
    executor.shared.requests.send(RawTaskRequest())
  closeSharedQueue(executor.shared.requests)
  let deadline = getMonoTime() + initDuration(milliseconds = max(0, timeoutMs))
  while executor.shared != nil and
      executor.shared.finished.load() < executor.workers.len and
      getMonoTime() < deadline:
    executor.poll()
    sleep(1)
  if executor.shared == nil:
    return
  if executor.shared.finished.load() >= executor.workers.len:
    for w in executor.workers:
      joinThread(w)
    executor.poll()
    deinitSharedQueue(executor.shared.requests, freeRawTaskRequest)
    deinitSharedQueue(executor.shared.results, freeRawTaskResult)
    deallocShared(executor.shared)
    executor.shared = nil
    for _, item in executor.pending:
      if item.control != nil:
        deallocShared(item.control)
    executor.pending.clear()
  else:
    executor.shared = nil
    executor.pending.clear()
  executor.outstanding = 0
