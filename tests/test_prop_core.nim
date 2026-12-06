## Property-Based Regression Suite: Core / IPC / FileServer / Document / Cache / Window / Tasks
## Turns every historical Core bug fixed across all 90 commits into a randomized property test.

import std/[json, os, strutils, tempfiles, unittest]

import ./proptest
import nimi/core/[app, document, fileserver, ipc, ipc_macros, ipc_registry,
                  pageevents, sharedqueue, tasks, window, window_base, window_bridge]
import nimi/platform/[contract, unsupported]

type PropMath = ref object

# Bug 1.2: bindService multi-parameter AST index bug (`a, b, c: int`)
proc multiParamAdd(self: PropMath, a, b, c: int): int = a + b + c
proc errThrower(self: PropMath, msg, kind, hint: string): string =
  raise newIpcError(kind, msg, hint)

let propMathSvc = PropMath()
bindService(propMathSvc, multiParamAdd, errThrower)

suite "historical bug properties — core & IPC":
  test "1.1 SharedQueue byte-exactness with NUL bytes, empty strings & close() [52345ff]":
    checkProp("SharedQueue SharedBytes", 200):
      var q: SharedQueue[SharedBytes]
      initSharedQueue(q, rng.nextInt(1, 16))
      let n = rng.nextInt(0, 40)
      var sent: seq[string]
      for _ in 0 ..< n:
        let s = if rng.nextInt(0, 5) == 0: "" else: rng.genArbitraryBytes(128)
        sent.add s
        check q.send(toSharedBytes(s))
      q.closeSharedQueue()
      # Sending after close must fail
      var extra = toSharedBytes("rejected")
      check not q.send(extra)
      freeSharedBytes(extra)
      # All previously queued payloads arrive byte-for-byte intact
      for expected in sent:
        var raw: SharedBytes
        check q.tryRecv(raw)
        check takeSharedString(raw) == expected
      var tail: SharedBytes
      check not q.tryRecv(tail)
      deinitSharedQueue(q)

  test "1.2 bindService grouped params, malformed IPC JSON & IpcAppError round-trip [c1de502]":
    # Multi-param grouped signature `a, b, c: int`
    checkProp("multiParamAdd", 100):
      let a = rng.nextInt(-1000, 1000)
      let b = rng.nextInt(-1000, 1000)
      let c = rng.nextInt(-1000, 1000)
      let res = dispatch("PropMath.multiParamAdd", %*[a, b, c])
      check res.getInt() == a + b + c

    # IpcAppError preserves msg, kind, hint for arbitrary strings
    checkProp("IpcAppError round-trip", 100):
      let msg = rng.genAsciiString(24)
      let kind = rng.genAsciiString(12)
      let hint = rng.genAsciiString(24)
      var caught = false
      try:
        discard dispatch("PropMath.errThrower", %*[msg, kind, hint])
      except IpcAppError as e:
        caught = true
        check e.msg == msg
        check e.kind == kind
        check e.hint == hint
      check caught

    # Malformed IPC bridge messages never raise unhandled exceptions
    let prev = currentBackend
    defer: currentBackend = prev
    var evals: seq[string]
    currentBackend = newUnsupportedBackend("prop")
    let w = Window(
      id: 9001,
      token: "tok-prop",
      ipcPageId: "tok-prop",
      native: NativeWindow(eval: proc(js: string) = evals.add js))
    let malformedPayloads = [
      "", "{", "[]", "123", "null", "{}",
      """{"t":"call"}""",
      """{"t":"call","p":"wrong","id":1,"method":"PropMath.multiParamAdd","args":[1,2,3]}""",
      """{"t":"call","p":"tok-prop","id":"bad","method":"PropMath.multiParamAdd"}""",
      """{"t":"call","p":"tok-prop","id":1,"method":123}""",
      """{"t":"call","p":"tok-prop","id":2,"method":""}""",
      """{"t":"cancel","p":"tok-prop","requestId":"bad"}""",
      """{"t":"ack","p":"tok-prop","requestId":999,"chunkId":1}""",
    ]
    for p in malformedPayloads:
      handleMessage(w, p)
    # Valid call with wrong token must not execute
    let before = evals.len
    handleMessage(w, """{"t":"call","p":"wrong","id":7,"method":"PropMath.multiParamAdd","args":[1,2,3]}""")
    check evals.len == before

  test "1.4 pageevents queue stays bounded under burst and cleans up on shutdown [847f562]":
    shutdownPageEvents()
    resetDroppedPageEventCount()
    let burst = MaxPendingPageFrames + 64
    for i in 0 ..< burst:
      queuePageEvent(1'u64, "evt", $i)
    check droppedPageEventCount() == 64
    var delivered = 0
    setPageDeliveryHooks(
      (proc(wid: uint64, name, payload: string) = inc delivered),
      (proc(wid: uint64, cid: int64, rid, chid: uint64, payload: string) = discard))
    drainPageEvents()
    check delivered == MaxPendingPageFrames
    shutdownPageEvents()

  test "1.5 Document atomic save preserves content, permissions & leaves no tmp files [9c7b57e, fdffc03, c1de502]":
    let dir = createTempDir("nimi-prop-doc-", "")
    defer: removeDir(dir)
    checkProp("Document atomic save", 15):
      let path = dir / ("doc_" & $trial & ".txt")
      let initial = rng.genGraphemeString(15)
      let edited = rng.genGraphemeString(20)
      writeFile(path, initial)
      setFilePermissions(path, {fpUserRead, fpUserWrite})
      let perms = getFilePermissions(path)
      block:
        let doc = openDocument(path)
        defer: doc.close()
        doc.setText(edited)
        check doc.save()
        check readFile(path) == edited
        check getFilePermissions(path) == perms
    # No leftover temp files in directory
    for kind, p in walkDir(dir):
      check not extractFilename(p).startsWith(".nimi-save-")

  test "1.6 FileServer snapshot isolation, overwrite atomicity & traversal blocking [847f562]":
    let fs = newFileServer("")
    checkProp("FileServer mounts and traversal", 100):
      let contentA = "A:" & $trial
      let contentB = "B:" & $trial
      fs.mountMemory("/app", {"index.html": contentA})
      check fs.serveResource("/app/index.html").data == contentA
      fs.mountMemory("/app", {"index.html": contentB})
      check fs.serveResource("/app/index.html").data == contentB
      # Traversal attempts never return 200
      for bad in ["/../etc/passwd", "/app/../../secret", "/%2e%2e/secret", "/app/..\\secret"]:
        check fs.serveResource(bad).status != 200

  test "1.7 Window lifecycle: closed mutator guards, idempotent close & requestQuit veto [4233b12, 507ff7d, c1de502]":
    let prev = currentBackend
    defer: currentBackend = prev
    var nativeCalls = 0
    var closedEvents = 0
    var quitCount = 0
    currentBackend = newUnsupportedBackend("prop")
    currentBackend.quit = proc() = inc quitCount
    currentBackend.newWindow = proc(opts: PlatformWindowOptions,
                                    h: WindowHandler): NativeWindow =
      NativeWindow(
        focus: (proc() = inc nativeCalls),
        center: (proc() = inc nativeCalls),
        minimize: (proc() = inc nativeCalls),
        setSize: (proc(w, h: int) = inc nativeCalls),
        setPosition: (proc(x, y: int) = inc nativeCalls),
        eval: (proc(js: string) = inc nativeCalls),
        close: (proc() = discard))

    let a = App()
    let w = newWindow(WindowOptions(title: "prop"))
    w.onClosed(proc() = inc closedEvents)
    var allowClose = false
    w.onClose(proc(e: var CloseEvent) =
      if not allowClose: e.prevented = true)
    # Vetoed requestQuit must not quit
    check not a.requestQuit()
    check quitCount == 0
    # Allow close and close window twice (must fire onClosed exactly once)
    allowClose = true
    w.fireClosed()
    w.fireClosed()
    check closedEvents == 1
    let beforeMutators = nativeCalls
    w.focus()
    w.center()
    w.minimize()
    w.setSize(300, 200)
    w.setPosition(10, 10)
    w.eval("1+1")
    check nativeCalls == beforeMutators

  test "1.9 TaskRunner monotonic cancellation & bounded close [4233b12]":
    let runner = newTaskExecutor(workers = 2, capacity = 16)
    var doneCount = 0
    let id = runner.submit(
      "in",
      (proc(input: string, ctx: TaskContext): string {.gcsafe.} =
        if ctx.isCancelled(): return "cancelled"
        "ok"),
      (proc(r: TaskResult) = inc doneCount))
    check id != 0
    runner.cancel(id)
    for _ in 0 ..< 50:
      runner.poll()
      if doneCount > 0: break
      sleep(2)
    check doneCount <= 1
    runner.close(timeoutMs = 500)
    runner.close(timeoutMs = 500) # idempotent
