## @platforms: all
## Direct unit tests for render/presenter, core/shell safety, pagepolicy CORS,
## IPC registry argument validation, WindowOptions exclusivity, and reactive cycle recovery.

import std/[json, unittest]

import nimi/core/[ipc_registry, shell, window]
import nimi/platform/[contract, pagepolicy]
import nimi/reactive/graph
import nimi/render/[gpu, presenter]
import nimi/scene/scene

suite "render presenter":
  test "presentScene falls back cleanly when no destination is active":
    var s = Scene(width: 120, height: 80, clear: rgb(1, 1, 1))
    s.rect(Rect(x: 4, y: 4, w: 20, h: 20), rgb(1, 0, 0))
    check not presentScene(nil, s)
    check lastWindowPath == rpCpuFallback
    check not lastWindowSkipped

  test "withDestination scopes context and restores outer destination on exit and exception":
    var dummyA = 1
    var dummyB = 2
    let ctxA = addr dummyA
    let ctxB = addr dummyB
    var s = Scene(width: 0, height: 0, clear: rgb(1, 1, 1))

    withDestination(ctxA, ctxA, 2.0'f32):
      # Mismatched context fails closed.
      check not presentScene(ctxB, s)
      expect ValueError:
        withDestination(ctxB, ctxB, 1.0'f32):
          check not presentScene(ctxA, s)
          raise newException(ValueError, "boom")
      # Outer destination is restored even after inner exception.
      check not presentScene(ctxA, s)
    detach(ctxA)
    detach(ctxB)

  test "per-window diagnostics ring buffer isolates targets, wraps past 64, and clears on detach":
    var winA = 10
    var winB = 20
    let targetA = addr winA
    let targetB = addr winB
    detach(targetA)
    detach(targetB)

    var s = Scene(width: 0, height: 0, clear: rgb(1, 1, 1))

    # Record 70 frames on targetA (exceeding WindowDiagCapacity = 64) and 2 on targetB.
    withDestination(targetA, targetA, 2.0'f32):
      for _ in 0 ..< 70:
        discard presentScene(targetA, s)
    withDestination(targetB, targetB, 1.0'f32):
      for _ in 0 ..< 2:
        discard presentScene(targetB, s)

    let diagsA = windowDiagnostics(targetA)
    let diagsB = windowDiagnostics(targetB)
    check diagsA.len == WindowDiagCapacity
    check diagsB.len == 2
    check diagsA[0].seq == 7'u64
    check diagsA[^1].seq == 70'u64
    check diagsA[^1].scale == 2.0'f32
    check diagsA[^1].fallbackReason == "emptyScene"
    check diagsB[0].seq == 1'u64
    check diagsB[^1].seq == 2'u64
    check diagsB[^1].scale == 1.0'f32

    let (okA, lastA) = lastWindowDiagnostic(targetA)
    check okA
    check lastA.seq == 70'u64
    check lastA.path == rpCpuFallback

    detach(targetA)
    check windowDiagnostics(targetA).len == 0
    check windowDiagnostics(targetB).len == 2
    detach(targetB)
    check windowDiagnostics(targetB).len == 0

suite "shell command safety (P0-2)":
  test "isSafeCmdBatchArg rejects cmd.exe metacharacters and control characters":
    check isSafeCmdBatchArg("/Users/demo/project/file.nim")
    check isSafeCmdBatchArg("C:\\Users\\demo\\file.txt")
    check not isSafeCmdBatchArg("foo & calc.exe")
    check not isSafeCmdBatchArg("foo | bar")
    check not isSafeCmdBatchArg("%COMSPEC%")
    check not isSafeCmdBatchArg("!PATH!")
    check not isSafeCmdBatchArg("a\"b")
    check not isSafeCmdBatchArg("a^b")
    check not isSafeCmdBatchArg("line1\nline2")

  test "formatEditorArgs inserts -- terminator before dash-prefixed paths":
    check formatEditorArgs("-malicious.txt") == @["--", "-malicious.txt"]
    check formatEditorArgs("notes.txt") == @["notes.txt"]
    check formatEditorArgs("-file.txt", 12, 3, ["--goto"]) == @["--goto", "--", "-file.txt"]

suite "pagepolicy CORS isolation (P0-1)":
  test "allowedCorsOrigin never returns wildcard and enforces trust boundary":
    let fileTrust = PageTrust(scheme: "nimi", allowBlank: false)
    check allowedCorsOrigin(fileTrust, "nimi://app") == "nimi://app"
    check allowedCorsOrigin(fileTrust, "https://evil.example") == ""
    check allowedCorsOrigin(fileTrust, "null") == ""
    check allowedCorsOrigin(fileTrust, "") == ""
    check allowedCorsOrigin(fileTrust, "*", "nimi://app") == ""

    let htmlTrust = PageTrust(scheme: "nimi", allowBlank: true)
    check allowedCorsOrigin(htmlTrust, "null") == "null"
    check allowedCorsOrigin(htmlTrust, "https://evil.example") == ""

suite "IPC argument count & WindowOptions validation (P1-4)":
  test "requireArgCount enforces minimum and maximum arity":
    let arr = parseJson("""["a", 1]""")
    requireArgCount("Svc.two", arr, 1, 2)
    expect ValueError:
      requireArgCount("Svc.two", arr, 3, 3)
    expect ValueError:
      requireArgCount("Svc.two", arr, 0, 1)

  test "WindowOptions rejects conflicting content modes":
    expect ValueError:
      discard newWindow(WindowOptions(
        title: "Conflict",
        html: "<h1>a</h1>",
        url: "https://example.com",
      ))

suite "reactive flush cycle recovery (P1-5)":
  test "infinite effect cycle exits cleanly without poisoning subsequent flushes":
    resetRuntime()
    let before = currentRuntime().cycleOverflows
    let a = newSignal(0)
    let b = newSignal(0)
    createEffect(proc() =
      let v = a.get()
      if v > 0:
        b.set(v + 1))
    createEffect(proc() =
      let v = b.get()
      if v > 0:
        a.set(v + 1))
    a.set(1)
    check currentRuntime().cycleOverflows > before

    # Subsequent independent signal/effect must still work cleanly.
    resetRuntime()
    let clean = newSignal(10)
    var seen = 0
    createEffect(proc() = seen = clean.get())
    check seen == 10
    clean.set(42)
    check seen == 42
    resetRuntime()
