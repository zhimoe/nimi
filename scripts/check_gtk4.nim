import std/[os, monotimes, strutils, times]
import nimi/platform/linux/gtk4
import nimi/platform/contract
import nimi/scene/scene
import nimi/render/cairo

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
  # --- A0: missing library, missing symbol, version-too-old diagnostics ---
  try:
    discard requireLibrary("libnimi-missing-test.so")
    doAssert false
  except BackendError:
    discard
  try:
    verifyGtk4Version("GTK+ version too old (micro mismatch)".cstring)
    doAssert false
  except BackendError as e:
    doAssert "4.14" in e.msg

  # --- A1: Scene draw, cross-thread wake, resize, frame clock, scale ---
  var s = Scene(width: 320, height: 200, clear: rgb(1, 1, 1))
  s.rect(Rect(x: 12, y: 12, w: 90, h: 50), rgb(0, 0, 1), 8)
  s.linearGradient(Rect(x: 120, y: 12, w: 80, h: 50), rgb(1, 0, 0), rgb(0, 1, 0), 6)
  s.roundedStroke(Rect(x: 12, y: 80, w: 90, h: 40), rgb(0.2, 0.2, 0.2), 2, 6)
  s.text("Nimi GTK4", 16, 130, 18, rgb(0, 0, 0))
  let w = openSurface("Nimi", int(s.width), int(s.height),
                      proc(cr: pointer, width, height: float32) =
                        var cur = s
                        cur.width = width
                        cur.height = height
                        drawScene(cr, cur))
  defer: w.close()
  doAssert w.imeContext != nil, "GTK4 IME context should attach to SceneWindow"
  doAssert dmabufBuilderAvailable(), "GTK >= 4.14 should expose GdkDmabufTextureBuilder"
  waitFor(w.frames > 0)

  # A0: Missing symbol on a real loaded handle raises BackendError
  try:
    discard requireSymbol(requireLibrary("libgtk-4.so.1"), "nimi_nonexistent_gtk4_sym")
    doAssert false
  except BackendError as e:
    doAssert "missing" in e.msg

  var thread: Thread[void]
  createThread(thread, worker)
  waitFor(delivered)
  joinThread(thread)
  w.resize(480, 300)
  waitFor(w.width >= 480)
  let before = w.frames
  w.startTicks(60)
  waitFor(w.frames >= before + 2)
  w.stopTicks()

  # --- A3: Clipboard (text, HTML, PNG image, files, validation) ---
  let clipboard = gtk4Clipboard()
  clipboard.writeText("Nimi 测试")
  doAssert clipboard.readText() == "Nimi 测试"
  try:
    clipboard.writeText("bad\0nul")
    doAssert false
  except ClipboardError:
    discard
  clipboard.writeHTML("<b>Nimi GTK4</b>")
  doAssert clipboard.readHTML() == "<b>Nimi GTK4</b>"
  let pngPath = getTempDir() / "nimi_gtk4_clip_test.png"
  var smallScene = Scene(width: 16, height: 16, clear: rgb(0.2, 0.6, 0.9))
  smallScene.rect(Rect(x: 2, y: 2, w: 12, h: 12), rgb(1, 0, 0))
  doAssert renderSceneToPng(smallScene, pngPath)
  let pngBytes = readFile(pngPath)
  clipboard.writeImage(pngBytes)
  let readPng = clipboard.readImage()
  doAssert readPng.len > 8 and readPng.startsWith("\x89PNG"), "PNG clipboard round-trip failed"
  clipboard.writeFiles(@[pngPath])
  let clipFiles = clipboard.readFiles()
  doAssert clipFiles.len == 1 and clipFiles[0] == pngPath
  clipboard.clear()
  removeFile(pngPath)

  # A0: Pure native path must NOT have loaded WebKitGTK 6.0 yet
  doAssert not webLoaded(), "Native path must not load WebKitGTK 6.0"
  echo "A0/A1/A3 native scene, clipboard, IME & diagnostics passed"

  # --- Full Backend contract (A1, A3 menus/dialogs, A4 tray/screens/theme/watch) ---
  let backend = newLinuxBackend()
  backend.init(AppHandler(), AppOptions(name: "NimiCheck", identifier: "com.nimi.check"))

  doAssert {pcSingleInstance, pcGlobalShortcut, pcNowPlaying} <= backend.capabilities()
  var removed: TextRange
  var ime = SurfaceHandler()
  ime.textLength = proc(): int = 4
  ime.selectedRange = proc(): TextRange = TextRange(location: 3)
  ime.attributedSubstring = proc(r: TextRange): string = "甲🙂乙"
  ime.insertText = proc(text: string, r: TextRange) = removed = r
  doAssert deleteSurrounding(ime, -1, 1)
  doAssert removed == TextRange(location: 1, length: 2)
  doAssert not deleteSurrounding(ime, -3, 1)
  let displays = backend.screens()
  let theme = backend.themeInfo()
  echo "Displays: ", displays.len, " dark=", theme.dark

  # A3: Menus + accelerators + popupMenu
  var menuHits: seq[uint32]
  let menu = PlatformMenu(items: @[
    PlatformMenuItem(label: "File", kind: pmiSubmenu, enabled: true, submenu: @[
      PlatformMenuItem(label: "New", kind: pmiNormal, id: 101, enabled: true, accelerator: "Ctrl+N"),
      PlatformMenuItem(kind: pmiSeparator),
      PlatformMenuItem(label: "Wrap", kind: pmiCheckbox, id: 102, enabled: true, checked: false, accelerator: "Ctrl+W")
    ])
  ])
  backend.setMenu(menu, MenuHandler(select: proc(id: uint32) = menuHits.add id))

  # A1: Native window lifecycle, close veto, input hooks, states
  var closed = 0
  var allow = false
  var clicked = 0
  var typed = ""
  var h = WindowHandler(windowId: 7)
  h.shouldClose = proc(id: uint64): bool = allow
  h.closed = proc(id: uint64) = inc closed
  h.surface.mouseDownEx = proc(x, y: float32, clicks: int, btn: MouseButton, mods: uint32) =
    inc clicked
  h.surface.insertText = proc(text: string, rep: TextRange) =
    typed.add text
  let win = backend.newWindow(PlatformWindowOptions(
    title: "Contract", content: true, width: 200, height: 150, resizable: true,
    acceptDrops: true, ime: true), h)
  win.testClick(20, 20)
  win.testKeyText("你好")
  win.testMenuKey(ord('n'), KeyControl)
  win.testMenuKey(ord('w'), KeyControl)
  doAssert clicked == 1
  doAssert typed == "你好"
  doAssert menuHits == @[101'u32, 102'u32], "Menu accelerators failed: " & $menuHits
  win.popupMenu(menu, MenuHandler(select: proc(id: uint32) = menuHits.add id), 10, 10)
  discard dispatchGtk4()
  win.setAppearance(true)
  win.zoom()
  win.toggleFullScreen()
  win.toggleFullScreen()

  # A3: Async GtkAlertDialog timeout cancellation (non-blocking headless check)
  let alertRes = gtk4MessageDialog(nil, "Cancel Test", "Auto-cancels in 120ms", @["OK", "Cancel"], 120)
  doAssert alertRes == -1, "Timed-out alert dialog should return -1, got " & $alertRes

  # A4: D-Bus StatusNotifierItem Tray (graceful with or without watcher host)
  if "--with-watcher" in commandLineParams(): doAssert sniHostAvailable()
  var trayHits: seq[uint32]
  let tray = backend.newTray(PlatformTrayOptions(title: "Nimi", tooltip: "GTK4 Tray"))
  tray.setTitle("Nimi Updated")
  tray.setTooltip("Tooltip Updated")
  tray.setMenu(PlatformMenu(items: @[
    PlatformMenuItem(label: "Open", kind: pmiNormal, id: 201, enabled: true),
    PlatformMenuItem(kind: pmiSeparator),
    PlatformMenuItem(label: "Active", kind: pmiCheckbox, id: 202, enabled: true, checked: true)
  ]), MenuHandler(select: proc(id: uint32) = trayHits.add id))
  if "--with-watcher" in commandLineParams():
    doAssert sniTrayRegistered(tray.id)
    waitFor(trayHits.len > 0)
  else:
    if "--no-watcher" in commandLineParams():
      doAssert not sniHostAvailable() and not sniTrayRegistered(tray.id)
    doAssert testSniTrayItem(tray.id, "Open")
  doAssert trayHits == @[201'u32]
  tray.remove()

  # A4: File watch
  let watchDir = getTempDir() / "nimi_gtk4_watch_test"
  createDir(watchDir)
  var watchEvents: seq[PlatformFileEvent]
  let watcher = backend.watchFiles(watchDir, proc(e: PlatformFileEvent) = watchEvents.add e)
  let watchFile = watchDir / "ping.txt"
  writeFile(watchFile, "hello")
  waitFor(watchEvents.len > 0)
  watcher.close()
  removeFile(watchFile)
  removeDir(watchDir)

  # A1: Close veto & idempotent close
  win.close()
  doAssert closed == 0
  allow = true
  win.close()
  win.close()
  doAssert closed == 1
  echo "A1/A3/A4 menus, dialog cancellation, SNI tray & file watch passed"

  # --- A2: WebKitGTK 6.0 WebView, Bridge, Custom Scheme, Isolation, Eval, Cookies ---
  if "--web" in commandLineParams():
    doAssert backend.webViewAvailable()
    var bridgeMsgs: seq[string]
    var schemeHits = 0
    var pageTitle = ""
    var wh = WindowHandler(windowId: 99)
    wh.message = proc(id: uint64, msg: string) = bridgeMsgs.add msg
    wh.titleChanged = proc(id: uint64, title: string) = pageTitle = title

    let webWin = backend.newWindow(PlatformWindowOptions(
      title: "WebKit6",
      width: 360,
      height: 240,
      resizable: true,
      content: false,
      ephemeral: true,
      scheme: "nimiapp",
      serveScheme: proc(req: PlatformSchemeRequest): PlatformResource {.gcsafe.} =
        inc schemeHits
        if req.path == "/data.txt":
          PlatformResource(status: 200, mime: "text/plain", data: "scheme-ok")
        else:
          PlatformResource(
            status: 200,
            mime: "text/html",
            data: "<!doctype html><title>NimiWeb6</title><script>" &
                  "fetch('nimiapp://app/data.txt').then(r=>r.text()).then(t=>{" &
                  "window.webkit.messageHandlers.nimi.postMessage('fetched:' + t);" &
                  "});</script>"),
      url: "nimiapp://app/index.html"
    ), wh)

    waitFor("fetched:scheme-ok" in bridgeMsgs)
    doAssert bridgeMsgs.len >= 2 and "\"t\":\"hello\"" in bridgeMsgs[0],
      "Expected Nimi bridge handshake first, got: " & $bridgeMsgs
    doAssert schemeHits >= 2

    var evalResult = ""
    var evalErr = ""
    var evalDone = false
    webWin.evalWithResult("return 21 * 2;", proc(res, err: string) =
      evalResult = res
      evalErr = err
      evalDone = true)
    waitFor(evalDone)
    doAssert evalErr == "", "evalWithResult error: " & evalErr
    doAssert evalResult == "42", "evalWithResult expected 42, got " & evalResult

    # Cookie store query & clear
    var cookiesDone = false
    backend.getCookies(proc(cookies: seq[PlatformCookie]) = cookiesDone = true)
    waitFor(cookiesDone)
    var clearDone = false
    backend.clearCookies(proc() = clearDone = true)
    waitFor(clearDone)

    # Verify close cancels any in-flight eval callback cleanly
    var postCloseErr = ""
    var postCloseDone = false
    webWin.evalWithResult("return new Promise(() => {});", proc(res, err: string) =
      postCloseErr = err
      postCloseDone = true)
    webWin.close()
    doAssert postCloseDone and postCloseErr == "Window closed"
    echo "A2 WebKitGTK 6.0 bridge, custom scheme, ephemeral session, eval & cookies passed"

  w.close()
  w.close()
  doAssert w.closed
  backend.shutdown()
  echo "ALL GTK4 A0-A4 CHECKS PASSED"

main()
