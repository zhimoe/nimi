import std/[json, os, strutils, unittest]

import nimi/core/[ipc, ipcpool, loop, window]
import nimi/platform/[contract, unsupported]

type
  Note = object
    id: int
    title: string

  Greeter = ref object

proc greet(self: Greeter, name: string): string =
  "Hello " & name

proc add(self: Greeter, a, b: int): int =
  a + b

proc note(self: Greeter, title: string): Note =
  Note(id: 7, title: title)

proc notify(self: Greeter, text: string) =
  discard text

let greeter = Greeter()
bindService(greeter, greet, add, note, notify)

suite "ipc":
  test "string in, string out":
    check $dispatch("Greeter.greet", %*["world"]) == "\"Hello world\""

  test "numbers":
    check dispatch("Greeter.add", %*[2, 3]).getInt == 5

  test "object result":
    let n = dispatch("Greeter.note", %*["hello"]).to(Note)
    check n.id == 7
    check n.title == "hello"

  test "void result":
    check dispatch("Greeter.notify", %*["x"]).kind == JNull

  test "method names":
    check methodNames() == @[
      "Greeter.greet", "Greeter.add", "Greeter.note", "Greeter.notify"]

  test "unknown method":
    expect ValueError:
      discard dispatch("Greeter.missing", %*[])

  test "typescript":
    let ts = generateTypeScript()
    check "greet(name: string): Promise<string>" in ts
    check "add(a: number, b: number): Promise<number>" in ts
    check "call(\"Greeter.greet\", name)" in ts

proc backgroundEcho(args: string, context: IpcCallContext): string {.gcsafe.} =
  let values = parseJson(args)
  $(%*("bg:" & values[0].getStr))

suite "background ipc registry":
  test "background methods register and generate TypeScript":
    bindBackgroundService("Background", [
      backgroundMethod("echo", backgroundEcho,
        params = [ParamDef(name: "text", typ: "string")],
        resultType = "string")
    ])
    check hasBackgroundMethod("Background.echo")
    check not hasBackgroundMethod("Background.missing")
    check backgroundWork("Background.echo") != nil
    check methodNames()[^1] == "Background.echo"
    let ts = generateTypeScript()
    check "export const Background" in ts
    check "echo(text: string): Promise<string>" in ts
    check "call(\"Background.echo\", text)" in ts

  test "background methods cannot shadow UI-thread methods":
    expect ValueError:
      bindBackgroundService("Greeter", [
        backgroundMethod("greet", backgroundEcho)
      ])
    expect ValueError:
      bindBackgroundService("Background", [
        backgroundMethod("echo", backgroundEcho)
      ])

type
  Mixed = ref object

proc ping(self: Mixed): string = "pong"

proc mixedWork(args: string, context: IpcCallContext): string {.gcsafe.} = args

suite "background ipc merging":
  test "sync and background methods share one TypeScript object":
    bindService(Mixed(), ping)
    bindBackgroundService("Mixed", [
      backgroundMethod("slow", mixedWork, resultType = "string")
    ])
    let ts = generateTypeScript()
    check ts.count("export const Mixed") == 1
    check "ping(): Promise<string>" in ts
    check "slow(): Promise<string>" in ts

type
  ErrorDemo = ref object

proc failStructured(self: ErrorDemo, code: string): string =
  raise newIpcError(code, "structured failure", "retry later")

proc bgFailStructured(args: string, ctx: IpcCallContext): string {.gcsafe.} =
  let parsed = parseArgsArray(args)
  raise newIpcError(parsed[0].getStr, "bg failure", "check network")

suite "structured IpcAppError and malformed message handling":
  test "sync and background IpcAppError propagate kind and hint to bridge":
    let prevBackend = currentBackend
    defer: currentBackend = prevBackend
    var evalScripts: seq[string]
    let fake = newUnsupportedBackend("fake")
    fake.newWindow = proc(opts: PlatformWindowOptions,
                          h: WindowHandler): NativeWindow =
      let nw = newUnsupportedNativeWindow("fake")
      nw.id = h.windowId
      nw.eval = proc(js: string) = evalScripts.add js
      nw
    currentBackend = fake

    bindService(ErrorDemo(), failStructured)
    bindBackgroundService("ErrorDemo", [
      backgroundMethod("bgFail", bgFailStructured,
        params = [ParamDef(name: "code", typ: "string")],
        resultType = "string")
    ])

    let win = newWindow(WindowOptions(title: "ErrTest", html: "<p>ok</p>"))
    defer: win.fireClosed()
    let pageId = "0123456789abcdef0123456789abcdef"
    win.handleMessage(win.secret & $(%*{"k": win.token, "p": pageId, "t": "hello"}))

    # Sync structured error
    evalScripts.setLen(0)
    win.handleMessage(win.secret & $(%*{
      "k": win.token, "p": pageId, "t": "call",
      "id": 1, "method": "ErrorDemo.failStructured", "args": ["not_found"]
    }))
    check evalScripts.len == 1
    check "\"kind\":\"not_found\"" in evalScripts[0]
    check "\"hint\":\"retry later\"" in evalScripts[0]
    check "\"message\":\"structured failure\"" in evalScripts[0]

    # Malformed calls without id or with empty method do not crash
    evalScripts.setLen(0)
    win.handleMessage(win.secret & $(%{
      "k": %win.token, "p": %pageId, "t": %"call"
    }))
    check evalScripts.len == 0
    win.handleMessage(win.secret & $(%{
      "k": %win.token, "p": %pageId, "t": %"call", "id": %2, "method": %""
    }))
    check evalScripts.len == 1
    check "invalid IPC method name" in evalScripts[0]

    # Background structured error
    initLoop()
    resetIpcPoolForTests()
    evalScripts.setLen(0)
    win.handleMessage(win.secret & $(%*{
      "k": win.token, "p": pageId, "t": "call",
      "id": 3, "method": "ErrorDemo.bgFail", "args": ["offline"]
    }))
    var tries = 0
    while evalScripts.len == 0 and tries < 200:
      drainIpcPool()
      inc tries
      if evalScripts.len == 0:
        sleep(5)
    shutdownIpcPool(500)
    resetIpcPoolForTests()
    check evalScripts.len == 1
    check "\"kind\":\"offline\"" in evalScripts[0]
    check "\"hint\":\"check network\"" in evalScripts[0]
    check "\"message\":\"bg failure\"" in evalScripts[0]
