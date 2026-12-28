import std/[atomics, json, monotimes, os, strutils, tables, times, unittest]

import nimi/core/[ipc, ipcpool, pageevents, window]
import nimi/platform/contract

proc poolEcho(args: string, context: IpcCallContext): string {.gcsafe.} =
  let values = parseJson(args)
  $(%*("bg:" & values[0].getStr))

proc poolFail(args: string, context: IpcCallContext): string {.gcsafe.} =
  raise newException(ValueError, "boom")

proc poolInvalidJson(args: string, context: IpcCallContext): string {.gcsafe.} =
  "not json"

var timeoutWorkDone: Atomic[bool]

proc poolSlow(args: string, context: IpcCallContext): string {.gcsafe.} =
  sleep(25)
  poolEcho(args, context)

proc poolTimeoutWork(args: string, context: IpcCallContext): string {.gcsafe.} =
  sleep(60)
  timeoutWorkDone.store(true)
  poolEcho(args, context)

var waitCancelled: Atomic[bool]

proc poolWait(args: string, context: IpcCallContext): string {.gcsafe.} =
  while not context.isCancelled():
    sleep(5)
  waitCancelled.store(true)
  "cancelled"

bindBackgroundService("PoolTest", [
  backgroundMethod("echo", poolEcho,
    params = [ParamDef(name: "text", typ: "string")], resultType = "string"),
  backgroundMethod("slow", poolSlow,
    params = [ParamDef(name: "text", typ: "string")], resultType = "string"),
  backgroundMethod("fail", poolFail,
    params = [ParamDef(name: "text", typ: "string")], resultType = "string"),
  backgroundMethod("invalidJson", poolInvalidJson,
    params = [ParamDef(name: "text", typ: "string")], resultType = "string"),
  backgroundMethod("timeout", poolTimeoutWork,
    params = [ParamDef(name: "text", typ: "string")], resultType = "string",
    timeoutMs = 20),
  backgroundMethod("wait", poolWait,
    params = [ParamDef(name: "text", typ: "string")], resultType = "string",
    timeoutMs = 0)
])

proc waitFor(results: var seq[IpcResult], count: int, timeoutMs = 3000): bool =
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  while results.len < count and getMonoTime() < deadline:
    drainIpcPool()
    sleep(1)
  results.len >= count

suite "background IPC pool":
  test "window calls resolve through the main-thread completion hook":
    var evals: seq[string]
    let w = Window(id: 501, secret: "", token: "",
                   native: NativeWindow(eval: proc(js: string) = evals.add js))
    windows[501'u64] = w
    let msg = $(%*{"t": "call", "id": 7,
                   "method": "PoolTest.echo", "args": ["hi"]})
    w.handleMessage(msg)
    check evals.len == 0
    let deadline = getMonoTime() + initDuration(seconds = 3)
    while evals.len == 0 and getMonoTime() < deadline:
      drainIpcPool()
      sleep(1)
    check evals.len == 1
    check "_resolve(7" in evals[0]
    check "bg:hi" in evals[0]
    windows.del(501'u64)
    shutdownIpcPool()

  test "worker results and errors reach the completion handler":
    startIpcPool(workers = 2, maxInflight = 8)
    var results: seq[IpcResult]
    setIpcCompletion(proc(result: IpcResult) = results.add result)
    check submitIpc(0, 1, "PoolTest.echo", "[\"a\"]",
                    backgroundWork("PoolTest.echo"))
    check submitIpc(0, 2, "PoolTest.fail", "[\"a\"]",
                    backgroundWork("PoolTest.fail"))
    check waitFor(results, 2)
    var value, error: string
    for result in results:
      if result.callId == 1: value = result.value
      if result.callId == 2: error = result.error
    check value == "\"bg:a\""
    check error == "boom"
    shutdownIpcPool()
    check not submitIpc(0, 3, "PoolTest.echo", "[\"a\"]",
                        backgroundWork("PoolTest.echo"))

  test "in-flight admission is bounded without blocking the caller":
    startIpcPool(workers = 1, maxInflight = 1)
    var results: seq[IpcResult]
    setIpcCompletion(proc(result: IpcResult) = results.add result)
    check submitIpc(0, 1, "PoolTest.slow", "[\"slow\"]",
                    backgroundWork("PoolTest.slow"))
    check not submitIpc(0, 2, "PoolTest.echo", "[\"rejected\"]",
                        backgroundWork("PoolTest.echo"))
    check waitFor(results, 1)
    check results[0].value == "\"bg:slow\""
    check submitIpc(0, 3, "PoolTest.echo", "[\"after\"]",
                    backgroundWork("PoolTest.echo"))
    check waitFor(results, 2)
    check results[1].value == "\"bg:after\""
    shutdownIpcPool()

  test "a background error rejects the page promise":
    startIpcPool()
    setIpcCompletion(completeIpcCall)
    var evals: seq[string]
    let w = Window(id: 502, secret: "", token: "",
                   native: NativeWindow(eval: proc(js: string) = evals.add js))
    windows[502'u64] = w
    let msg = $(%*{"t": "call", "id": 9,
                   "method": "PoolTest.fail", "args": ["x"]})
    w.handleMessage(msg)
    let deadline = getMonoTime() + initDuration(seconds = 3)
    while evals.len == 0 and getMonoTime() < deadline:
      drainIpcPool()
      sleep(1)
    check evals.len == 1
    check "_reject(9" in evals[0]
    check "boom" in evals[0]
    windows.del(502'u64)
    shutdownIpcPool()

  test "a deadline rejects the promise and drops the late result":
    startIpcPool(workers = 1, maxInflight = 4)
    setIpcCompletion(completeIpcCall)
    var evals: seq[string]
    let w = Window(id: 503, secret: "", token: "",
                   native: NativeWindow(eval: proc(js: string) = evals.add js))
    windows[503'u64] = w
    timeoutWorkDone.store(false)
    let msg = $(%*{"t": "call", "id": 12,
                   "method": "PoolTest.timeout", "args": ["slow"]})
    w.handleMessage(msg)
    let deadline = getMonoTime() + initDuration(seconds = 3)
    while evals.len == 0 and getMonoTime() < deadline:
      drainIpcPool()
      sleep(1)
    check evals.len == 1
    check "_reject(12" in evals[0]
    check "timed out" in evals[0]
    let finishDeadline = getMonoTime() + initDuration(seconds = 3)
    while not timeoutWorkDone.load() and getMonoTime() < finishDeadline:
      drainIpcPool()
      sleep(2)
    check timeoutWorkDone.load()
    sleep(10)
    drainIpcPool()
    check evals.len == 1
    windows.del(503'u64)
    shutdownIpcPool()

  test "closing a window cancels its background work":
    startIpcPool(workers = 1, maxInflight = 4)
    setIpcCompletion(completeIpcCall)
    waitCancelled.store(false)
    var evals: seq[string]
    let w = Window(id: 504, secret: "", token: "",
                   native: NativeWindow(eval: proc(js: string) = evals.add js))
    windows[504'u64] = w
    let msg = $(%*{"t": "call", "id": 13,
                   "method": "PoolTest.wait", "args": ["wait"]})
    w.handleMessage(msg)
    sleep(20)
    fireClosed(w)
    windows.del(504'u64)
    let deadline = getMonoTime() + initDuration(seconds = 3)
    while not waitCancelled.load() and getMonoTime() < deadline:
      drainIpcPool()
      sleep(1)
    check waitCancelled.load()
    sleep(30)
    drainIpcPool()
    check evals.len == 0
    shutdownIpcPool()

  test "streaming lane saturation does not starve regular background IPC":
    startIpcPool(workers = 1, maxInflight = 8, streamWorkers = 1)
    var results: seq[IpcResult]
    setIpcCompletion(proc(result: IpcResult) = results.add result)
    # Occupy the sole streaming worker with a blocking stream call.
    check submitIpc(505, 1, "PoolTest.wait", "[\"stream\"]",
                    backgroundWork("PoolTest.wait"), streaming = true)
    sleep(15)
    # Regular non-streaming background call still completes promptly.
    check submitIpc(505, 2, "PoolTest.echo", "[\"fast\"]",
                    backgroundWork("PoolTest.echo"), streaming = false)
    check waitFor(results, 1, timeoutMs = 1500)
    check results[0].callId == 2
    check results[0].value == "\"bg:fast\""
    check results[0].validatedJson
    cancelIpcWindow(505)
    shutdownIpcPool()

  test "invalid background JSON responses are rejected without reaching the page":
    startIpcPool(workers = 1, maxInflight = 4)
    var results: seq[IpcResult]
    setIpcCompletion(proc(result: IpcResult) = results.add result)
    check submitIpc(0, 1, "PoolTest.invalidJson", "[\"x\"]",
                    backgroundWork("PoolTest.invalidJson"))
    check waitFor(results, 1)
    check results[0].value.len == 0
    check results[0].error == "invalid background IPC response"
    check not results[0].validatedJson
    shutdownIpcPool()

  test "large valid JSON responses validate without a JsonNode parse":
    startIpcPool(workers = 1, maxInflight = 4)
    var results: seq[IpcResult]
    setIpcCompletion(proc(result: IpcResult) = results.add result)
    # Large response containing escapes, unicode, nested arrays and numbers.
    check submitIpc(0, 1, "PoolTest.echo", "[\"large\"]",
                    proc(args: string, ctx: IpcCallContext): string {.gcsafe.} =
                      var items: seq[string]
                      for i in 0 ..< 2000:
                        items.add "{\"i\":" & $i & ",\"t\":\"line\\n" & $i & " \u4f60\u597d\"}"
                      "[{\"items\":[" & items.join(",") & "],\"ok\":true}]")
    check waitFor(results, 1)
    check results[0].error.len == 0
    check results[0].validatedJson
    check results[0].value.startsWith("[{\"items\":[")
    shutdownIpcPool()

  test "burst page events batch into one host evaluation":
    shutdownPageEvents()
    var evals: seq[string]
    let w = Window(id: 506, secret: "", token: "",
                   native: NativeWindow(eval: proc(js: string) = evals.add js))
    windows[506'u64] = w
    defer:
      windows.del(506'u64)
      shutdownPageEvents()
    for i in 1 .. 5:
      queuePageEvent(506, "tick", "{\"n\":" & $i & "}")
    queuePageEvent(506, "bad", "not-json")
    queuePageEvent(506, "tail", "{}")
    drainPageEvents()
    check evals.len == 1
    check "window.__nimi?._event(\"tick\",{\"n\":1})" in evals[0]
    check "window.__nimi?._event(\"tick\",{\"n\":5})" in evals[0]
    check "window.__nimi?._event(\"tail\",{})" in evals[0]
    check "not-json" notin evals[0]

  test "burst page events preserve strict FIFO order and drop closed-window frames":
    shutdownPageEvents()
    var evals: seq[string]
    let w = Window(id: 707, secret: "", token: "",
                   native: NativeWindow(eval: proc(js: string) = evals.add js))
    windows[707'u64] = w
    defer:
      windows.del(707'u64)
      shutdownPageEvents()
    for i in 1 .. 10:
      queuePageEvent(707, "seq", "{\"idx\":" & $i & "}")
    # Queue for a closed/missing window ID 999 as well.
    queuePageEvent(999, "ghost", "{\"idx\":0}")
    drainPageEvents()
    check evals.len == 1
    var lastPos = -1
    for i in 1 .. 10:
      let needle = "{\"idx\":" & $i & "}"
      let pos = evals[0].find(needle)
      check pos > lastPos
      lastPos = pos
    # Removing the window before drain discards queued events cleanly.
    queuePageEvent(707, "afterClose", "{\"ok\":true}")
    windows.del(707'u64)
    evals.setLen(0)
    drainPageEvents()
    check evals.len == 0

  test "page event queue enforces MaxPendingPageFrames and cleans up on shutdown":
    shutdownPageEvents()
    resetDroppedPageEventCount()
    for i in 0 ..< MaxPendingPageFrames + 5:
      queuePageEvent(1, "tick", "{}")
    check droppedPageEventCount() == 5
    shutdownPageEvents()
    # Re-usable after shutdown.
    var delivered = 0
    setPageDeliveryHooks(
      (proc(windowId: uint64, name, payloadJson: string) = inc delivered),
      nil)
    queuePageEvent(1, "tick", "{}")
    drainPageEvents()
    check delivered == 1
    shutdownPageEvents()
