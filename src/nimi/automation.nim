## Opt-in live window automation channel (`-d:nimiAutomation`).
##
## In normal and release builds (without `-d:nimiAutomation`), this module
## compiles to zero-cost no-ops and NEVER opens any socket or listener, even if
## `NIMI_AUTOMATION` is set in the environment.
##
## When compiled with `-d:nimiAutomation` and `NIMI_AUTOMATION=<socketPath>` is
## set (or passed explicitly to `startAutomation`), an isolated background
## thread accepts newline-delimited JSON commands from local E2E runners or
## coding agents and marshals every UI/window action onto the main thread.

import std/[json, tables]

import ./core/app as coreApp
import ./core/window_base

const AutomationEnabled* = defined(nimiAutomation)

proc selectWindow(req: JsonNode): Window =
  if req.hasKey("windowId") and req["windowId"].kind in {JInt, JFloat}:
    let wid = uint64(req["windowId"].getBiggestInt())
    let w = windows.getOrDefault(wid)
    if w != nil and not w.closed:
      return w
    return nil
  # Default to focused window, else first open window.
  for _, w in windows:
    if w != nil and not w.closed and w.isFocused():
      return w
  for _, w in windows:
    if w != nil and not w.closed:
      return w
  nil

proc handleAutomationCommand*(rawJson: string): string =
  ## Execute one automation JSON command on the main thread and return a
  ## single-line JSON response. Safe to call directly in unit tests.
  var req: JsonNode
  try:
    req = parseJson(rawJson)
  except CatchableError as e:
    return $(%*{"ok": false, "error": "invalid json: " & e.msg})
  if req.kind != JObject:
    return $(%*{"ok": false, "error": "request must be a JSON object"})

  let cmd = req{"cmd"}.getStr("")
  case cmd
  of "ping":
    return $(%*{"ok": true, "protocol": 1, "enabled": AutomationEnabled})
  of "windows":
    var arr = newJArray()
    for id, w in windows:
      if w == nil or w.closed:
        continue
      let sz = w.getSize()
      let hasUi = w.options.content != nil and w.options.content.semanticSnapshotJson != nil
      let cseq =
        if w.options.content != nil and w.options.content.commitSeq != nil:
          w.options.content.commitSeq()
        else:
          0'u64
      arr.add %*{
        "id": id,
        "title": w.options.title,
        "width": sz.width,
        "height": sz.height,
        "visible": w.isVisible(),
        "focused": w.isFocused(),
        "hasNativeUi": hasUi,
        "commitSeq": cseq,
      }
    return $(%*{"ok": true, "windows": arr})
  of "tree":
    let w = selectWindow(req)
    if w == nil:
      return $(%*{"ok": false, "error": "window not found"})
    if w.options.content == nil or w.options.content.semanticSnapshotJson == nil:
      return $(%*{"ok": false, "error": "window has no native UI semantic provider"})
    let treeJson = w.options.content.semanticSnapshotJson(w.id)
    return "{\"ok\":true,\"tree\":" & treeJson & "}"
  of "act":
    let w = selectWindow(req)
    if w == nil:
      return $(%*{"ok": false, "error": "window not found"})
    if w.options.content == nil or w.options.content.semanticDispatch == nil:
      return $(%*{"ok": false, "error": "window has no native UI action dispatcher"})
    let nodeId = uint32(req{"nodeId"}.getInt(0))
    let gen = uint32(req{"generation"}.getInt(0))
    let action = req{"action"}.getStr("")
    let text = req{"text"}.getStr("")
    let scrollDy = float32(req{"scrollDy"}.getFloat(0.0))
    let ok = w.options.content.semanticDispatch(nodeId, gen, action, text, scrollDy)
    if ok:
      w.invalidate()
    let cseq =
      if w.options.content.commitSeq != nil: w.options.content.commitSeq()
      else: 0'u64
    return $(%*{"ok": true, "dispatched": ok, "commitSeq": cseq})
  of "click":
    let w = selectWindow(req)
    if w == nil or w.native == nil or w.native.testClick == nil:
      return $(%*{"ok": false, "error": "window click unavailable"})
    let x = float32(req{"x"}.getFloat(0.0))
    let y = float32(req{"y"}.getFloat(0.0))
    w.native.testClick(x, y)
    return $(%*{"ok": true})
  of "key":
    let w = selectWindow(req)
    if w == nil or w.native == nil:
      return $(%*{"ok": false, "error": "window key unavailable"})
    let keyCode = req{"keyCode"}.getInt(0)
    let mods = uint32(req{"modifiers"}.getInt(0))
    if w.native.testKeyMods != nil:
      w.native.testKeyMods(keyCode, mods)
    elif w.native.testKey != nil:
      w.native.testKey(keyCode)
    else:
      return $(%*{"ok": false, "error": "window key dispatch unavailable"})
    return $(%*{"ok": true})
  of "type":
    let w = selectWindow(req)
    if w == nil or w.native == nil or w.native.testKeyText == nil:
      return $(%*{"ok": false, "error": "window text input unavailable"})
    w.native.testKeyText(req{"text"}.getStr(""))
    return $(%*{"ok": true})
  of "eval":
    let w = selectWindow(req)
    if w == nil or w.native == nil or w.native.eval == nil:
      return $(%*{"ok": false, "error": "window eval unavailable"})
    let js = req{"js"}.getStr("")
    w.native.eval(js)
    return $(%*{"ok": true})
  of "quit":
    coreApp.app.quit()
    return $(%*{"ok": true})
  else:
    return $(%*{"ok": false, "error": "unknown command: " & cmd})

when defined(nimiAutomation):
  import std/[atomics, nativesockets, net, os]
  import ./core/loop
  when defined(posix):
    import std/posix
  else:
    import std/[strutils, sysrand]

  var
    autoRunning: Atomic[bool]
    autoServer: Socket
    autoThread: Thread[void]
    autoEndpoint: string
    autoToken: string

  proc dispatchCommandOnMain(rawLine: string): string {.gcsafe.} =
    var reply = ""
    let lineCopy = rawLine
    {.cast(gcsafe).}:
      try:
        onMain(proc() =
          reply = handleAutomationCommand(lineCopy))
      except CatchableError as e:
        reply = $(%*{"ok": false, "error": "main loop unavailable: " & e.msg})
    reply

  proc automationLoop() {.thread.} =
    {.cast(gcsafe).}:
      while autoRunning.load():
        var ready = false
        try:
          var fds = @[autoServer.getFd()]
          ready = selectRead(fds, 100) > 0
        except CatchableError:
          if not autoRunning.load():
            break
          sleep(10)
          continue
        if not ready:
          continue
        var client: Socket
        try:
          autoServer.accept(client)
        except CatchableError:
          if not autoRunning.load():
            break
          sleep(10)
          continue
        try:
          while autoRunning.load():
            var line = ""
            try:
              line = client.recvLine(timeout = 500)
            except TimeoutError:
              continue
            if line.len == 0:
              break
            var response = ""
            when not defined(posix):
              try:
                let parsed = parseJson(line)
                if parsed{"token"}.getStr("") != autoToken:
                  response = $(%*{"ok": false, "error": "unauthorized"})
              except CatchableError:
                response = $(%*{"ok": false, "error": "invalid json"})
            if response.len == 0:
              response = dispatchCommandOnMain(line)
            client.send(response & "\n")
        except CatchableError:
          discard
        finally:
          try: client.close()
          except CatchableError: discard

  proc startAutomation*(endpoint = ""): bool =
    ## Start the local automation listener when `-d:nimiAutomation` is enabled.
    ## On POSIX, binds a 0600 Unix domain socket at `endpoint` (or `$NIMI_AUTOMATION`).
    ## On Windows, binds 127.0.0.1 ephemeral port and writes `<host:port> <token>`
    ## to `endpoint`.
    if autoRunning.load():
      return true
    let target = if endpoint.len > 0: endpoint else: getEnv("NIMI_AUTOMATION")
    if target.len == 0:
      return false
    autoEndpoint = target
    try:
      when defined(posix):
        discard unlink(target.cstring)
        createDir(parentDir(target))
        autoServer = newSocket(Domain.AF_UNIX, SockType.SOCK_STREAM, Protocol.IPPROTO_IP)
        autoServer.bindUnix(target)
        discard chmod(target.cstring, Mode(0o600))
        autoServer.listen()
      else:
        autoToken = ""
        for b in urandom(16):
          autoToken.add toHex(b, 2)
        autoServer = newSocket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        autoServer.bindAddr(Port(0), "127.0.0.1")
        autoServer.listen()
        let (_, port) = autoServer.getLocalAddr()
        createDir(parentDir(target))
        writeFile(target, "127.0.0.1:" & $int(port) & " " & autoToken & "\n")
      autoRunning.store(true)
      createThread(autoThread, automationLoop)
      return true
    except CatchableError:
      if autoServer != nil:
        try: autoServer.close()
        except CatchableError: discard
        autoServer = nil
      return false

  proc stopAutomation*() =
    if not autoRunning.load():
      return
    autoRunning.store(false)
    if autoServer != nil:
      try: autoServer.close()
      except CatchableError: discard
      autoServer = nil
    joinThread(autoThread)
    if autoEndpoint.len > 0:
      when defined(posix):
        discard unlink(autoEndpoint.cstring)
      else:
        if fileExists(autoEndpoint):
          try: removeFile(autoEndpoint)
          except CatchableError: discard
    autoEndpoint = ""
    autoToken = ""

  proc automationEndpoint*(): string =
    autoEndpoint

  proc automationToken*(): string =
    autoToken

else:
  proc startAutomation*(endpoint = ""): bool =
    ## Disabled in non-automation / production builds (compiles to a no-op).
    false

  proc stopAutomation*() =
    discard

  proc automationEndpoint*(): string =
    ""

  proc automationToken*(): string =
    ""
