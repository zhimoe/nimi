## Main-thread dispatch queue.
##
## The platform backend installs two hooks: one that wakes the native run loop
## (dispatch_async on the main queue on macOS) and one that answers whether the
## current thread is the UI thread. Everything that touches UI state goes
## through postMain/onMain; bound background IPC methods run on a worker pool.

import std/[atomics, deques, locks]

import ./firewall

type
  QueueItem = object
    fn: proc() {.closure.}
    onCancel: proc() {.closure.}

var
  queue: Deque[QueueItem]
  queueLock: Lock
  signalHook: proc() {.closure.}
  mainHook: proc(): bool {.closure.}
  wakeHook: proc() {.nimcall, gcsafe.}
  wakePending: Atomic[bool]
  initialized = false
  shuttingDown = false

proc initLoop*() =
  if not initialized:
    initLock(queueLock)
    initialized = true
    shuttingDown = false

# Eagerly initialize on module load so wakeMainThread() -> drainMain() never
# races an uninitialized Win32 CRITICAL_SECTION before the first postMain().
initLoop()

proc setLoopHooks*(signal: proc(), isMain: proc(): bool) =
  ## Called once by the backend after it starts.
  initLoop()
  signalHook = signal
  mainHook = isMain

proc setWakeHook*(hook: proc() {.nimcall, gcsafe.}) =
  ## Thread-safe wake primitive for workers that only touch shared queues. It
  ## must not capture GC-managed state. Called once by the backend bootstrap.
  initLoop()
  wakeHook = hook

proc wakeMainThread*() {.gcsafe.} =
  ## Safe from worker threads: signals the native main queue without touching
  ## the closure queue. Repeated wakes before the main thread starts draining
  ## are coalesced into one native wakeup (dispatch_async / PostMessage /
  ## g_idle_add), preventing wake storms from worker results or page events.
  if wakeHook == nil:
    return
  if wakePending.exchange(true):
    return
  try:
    wakeHook()
  except CatchableError:
    wakePending.store(false)

proc isMainThread*(): bool =
  if mainHook == nil:
    return true
  mainHook()

proc requireMainThread*(op: string = "") {.inline.} =
  if not isMainThread():
    let detail = if op.len > 0: op & " must be called on the main thread"
                 else: "Nimi UI/platform API must be called on the main thread"
    raise newException(AssertionDefect, detail)

proc postMainItem(fn: proc(), onCancel: proc() = nil): bool =
  initLoop()
  acquire(queueLock)
  if shuttingDown:
    release(queueLock)
    return false
  queue.addLast(QueueItem(fn: fn, onCancel: onCancel))
  release(queueLock)
  if wakeHook != nil:
    wakeMainThread()
  elif signalHook != nil:
    signalHook()
  true

proc postMain*(fn: proc()): bool =
  ## Queue fn and wake the native loop. Returns false after shutdown.
  postMainItem(fn, nil)

proc resetMainWake*() {.gcsafe, inline.} =
  ## Main thread only: clear the coalescing latch at the start of a dispatch
  ## cycle, before any queue is drained, so work enqueued during or after the
  ## drain schedules the next wakeup.
  wakePending.store(false)

proc drainMain*() =
  ## Run queued functions on the main thread. Re-entrant: a callback may post
  ## more work, and nested native loops must keep draining.
  if not initialized:
    initLoop()
  resetMainWake()
  while initialized:
    var item: QueueItem
    acquire(queueLock)
    if queue.len == 0:
      release(queueLock)
      break
    item = queue.popFirst()
    release(queueLock)
    if item.fn != nil:
      try:
        item.fn()
      except CatchableError as e:
        platformLog(pllError, "loop.drainMain", "uncaught error: " & e.msg)
      except Exception as e:
        platformLog(pllError, "loop.drainMain",
                    "uncaught defect (" & $e.name & "): " & e.msg)

proc onMain*(fn: proc()) =
  ## Run on the main thread and wait when called elsewhere.
  if isMainThread():
    fn()
    return

  type Waiter = ref object
    done: bool
    aborted: bool
    lock: Lock
    cond: Cond

  let w = Waiter()
  initLock(w.lock)
  initCond(w.cond)
  let cancelWaiter = proc() =
    acquire(w.lock)
    w.aborted = true
    w.done = true
    signal(w.cond)
    release(w.lock)
  if not postMainItem(proc() =
      try:
        fn()
      finally:
        acquire(w.lock)
        w.done = true
        signal(w.cond)
        release(w.lock), cancelWaiter):
    deinitCond(w.cond)
    deinitLock(w.lock)
    raise newException(CatchableError, "nimi: main loop is shut down")

  acquire(w.lock)
  while not w.done:
    wait(w.cond, w.lock)
  let wasAborted = w.aborted
  release(w.lock)
  deinitCond(w.cond)
  deinitLock(w.lock)
  if wasAborted:
    raise newException(CatchableError, "nimi: main loop is shut down")

proc shutdownLoop*() =
  if not initialized:
    return
  var cancelled: seq[proc() {.closure.}]
  acquire(queueLock)
  shuttingDown = true
  while queue.len > 0:
    let item = queue.popFirst()
    if item.onCancel != nil:
      cancelled.add item.onCancel
  release(queueLock)
  for cb in cancelled:
    cb()
  deinitLock(queueLock)
  initialized = false
