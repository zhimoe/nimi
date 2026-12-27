import std/[os, monotimes, times]
import nimi/platform/linux/gtk4
import nimi/platform/contract
import nimi/scene/scene

template waitFor(condition: untyped) =
  let deadline = getMonoTime() + initDuration(seconds = 20)
  while not (condition):
    doAssert getMonoTime() < deadline, astToStr(condition)
    if not dispatchGtk4(): sleep(2)

var delivered = false
proc idle(data: pointer): cint {.cdecl.} =
  delivered = true

proc worker() {.thread.} =
  postGtk4(idle)

proc main() =
  try:
    discard requireLibrary("libnimi-missing-test.so")
    doAssert false
  except BackendError:
    discard
  var s = Scene(width: 320, height: 200, clear: rgb(1,1,1))
  s.rect(Rect(x: 12, y: 12, w: 90, h: 50), rgb(0,0,1), 8)
  s.text("Nimi GTK4", 16, 80, 18, rgb(0,0,0))
  let w = openScene("Nimi", s)
  defer: w.close()
  waitFor(w.frames > 0)
  var thread: Thread[void]
  createThread(thread, worker)
  waitFor(delivered)
  joinThread(thread)
  w.resize(480, 300)
  waitFor(w.scene.width >= 480)
  let before = w.frames
  w.startTicks(60)
  waitFor(w.frames >= before + 2)
  w.stopTicks()
  let clipboard = gtk4Clipboard()
  clipboard.writeText("Nimi 测试")
  doAssert clipboard.readText() == "Nimi 测试"
  clipboard.clear()
  doAssert not webLoaded()
  echo "Scene drawn and resized"
  if "--web" in commandLineParams():
    var messages: seq[string]
    w.onMessage = proc(message: string) = messages.add message
    w.showHtml("<script>window.webkit.messageHandlers.nimi.postMessage('ping')</script>")
    waitFor(messages.len > 0)
    w.evaluate("window.webkit.messageHandlers.nimi.postMessage('pong')")
    waitFor(messages.len > 1)
    doAssert messages == @["ping", "pong"]
    echo "WebKitGTK 6 JS round trip passed"
  w.close()
  w.close()
  doAssert w.closed
  let backend = newLinuxBackend()
  backend.init(AppHandler(), AppOptions())
  var closed = 0
  var allow = false
  var h = WindowHandler(windowId: 7)
  h.shouldClose = proc(id: uint64): bool = allow
  h.closed = proc(id: uint64) = inc closed
  let win = backend.newWindow(PlatformWindowOptions(content: true, width: 100, height: 100), h)
  win.close()
  doAssert closed == 0
  allow = true
  win.close()
  backend.shutdown()
  doAssert closed == 1

main()
