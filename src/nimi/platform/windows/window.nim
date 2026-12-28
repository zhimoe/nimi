## Win32 window creation, WndProc event routing, IMM32 sync, and NativeWindow vtable.
when not defined(windows):
  {.error: "Win32 host requires Windows".}

import std/[monotimes, tables, widestrs]

import ../[contract, desktopdata, firewall, unsupported]
import ./[desktop, host_ffi, ime, input, menuplan, nowplaying, shortcuts, state, watch, webview2]
import ./menu as winMenu

proc frameNow(): float64 =
  getMonoTime().ticks.float64 / 1_000_000_000.0

proc receiveDrop(window, files: pointer, url, text: WideCString): cint {.cdecl.} =
  ffiFirewallVal("windows.window.drop", cint(0)):
    let state = windowStates.getOrDefault(window)
    if state != nil and state.handler.drop != nil:
      var drop: DropData
      fileItems(files, appendFile, addr drop.files)
      if not url.isNil: drop.addDropUri($url)
      if not text.isNil:
        drop.text = $text
        if drop.urls.len == 0 and drop.files.len == 0: drop.addDropUri(drop.text)
      if drop.files.len > 0 or drop.urls.len > 0 or drop.text.len > 0:
        return cint(state.handler.drop(drop))
    cint(0)

proc syncIme*(state: WindowState) =
  if state.handle == nil or not state.imeEnabled or state.syncingIme:
    return
  # IMM positioning can synchronously send WM_IME_NOTIFY back to this window.
  state.syncingIme = true
  defer: state.syncingIme = false
  let surface = state.handler.surface
  let active = surface.textInputActive == nil or surface.textInputActive()
  if active != state.imeActive:
    state.imeActive = active
    if not active:
      cancelIme(state.handle)
      state.composing = false
      if surface.unmarkText != nil:
        surface.unmarkText()
    if state.handle != nil:
      enableIme(state.handle, cint(active))
  if active and state.handle != nil:
    placeIme(state.handle, surface)

proc runMenuCommand*(item: MenuCommand, handler: MenuHandler, state: WindowState) =
  if not item.enabled:
    return
  case item.role
  of mrNone:
    if handler.select != nil:
      handler.select(item.callbackId)
    return
  of mrQuit:
    if appHandler.quitRequested == nil or appHandler.quitRequested():
      hostQuit()
    return
  of mrShowAll, mrBringAllToFront:
    var windows: seq[WindowState]
    for window in windowStates.values:
      windows.add window
    for window in windows:
      if window.handle != nil:
        hostShow(window.handle, 5)
    if state != nil and state.handle != nil:
      hostFocus(state.handle)
    return
  of mrAbout:
    discard hostMessage(newWideCString("About"), newWideCString("Nimi application"), 0)
    return
  of mrHideOthers:
    # Hide other application windows (Windows equivalent of macOS Hide Others).
    var others: seq[WindowState]
    for window in windowStates.values:
      if window != state: others.add window
    for window in others:
      if window.handle != nil:
        hostShow(window.handle, 0)
    return
  else:
    discard
  if state == nil or state.handle == nil:
    return
  let h = state.handler.surface
  case item.role
  of mrClose: hostClose(state.handle)
  of mrMinimize: hostShow(state.handle, 6)
  of mrZoom: hostZoom(state.handle)
  of mrFullScreen:
    if hostFullscreen(state.handle, 1) < 0:
      raise newException(BackendError, "Cannot toggle fullscreen")
  of mrHide: hostShow(state.handle, 0)
  of mrUndo:
    if h.undo != nil: h.undo()
  of mrRedo:
    if h.redo != nil: h.redo()
  of mrCut:
    if h.cut != nil: h.cut()
  of mrCopy:
    if h.copy != nil: h.copy()
  of mrPaste:
    if h.paste != nil: h.paste()
  of mrSelectAll:
    if h.selectAll != nil: h.selectAll()
  of mrDelete:
    if h.keyDown != nil: h.keyDown("delete", 0)
  else:
    discard

proc menuCommand(state: WindowState, command: uint16) =
  if command != 0 and int(command) <= state.menuPlan.commands.len:
    runMenuCommand(state.menuPlan.commands[int(command) - 1], state.menuHandler, state)

proc windowsEvent*(window: pointer, message: cuint, wp: uint, lp: int): int {.cdecl.} =
  # Never unwind Nim exceptions through a Windows callback frame.
  try:
    if message == 0x8001:
      if appHandler.dispatch != nil:
        appHandler.dispatch()
      return 0
    if message == 0x8004: # NIMI_HOTKEY from the dispatch window.
      dispatchHotkey(int(wp))
      return 0
    if message == 0x8005: # NIMI_WATCH_READY from the dispatch window.
      dispatchWatch(wp)
      return 0
    if message == 0x8006: # NIMI_MEDIA_READY from SMTC worker callbacks.
      dispatchWindowsMediaCommands()
      return 0
    if message == 0x0319: # WM_APPCOMMAND hardware media keys.
      let appCmd = int((uint(lp) shr 16) and 0x0fff'u)
      return int(handleAppCommandMedia(appCmd))
    let state = windowStates.getOrDefault(window)
    if state == nil:
      return 0
    let h = state.handler
    let surface = h.surface
    defer:
      if state.handle != nil and state.imeEnabled and message in
          [0x8002'u32, 0x0201, 0x0202, 0x0203, 0x0200, 0x020a, 0x0100,
           0x0102, 0x0109, 0x010d, 0x010e, 0x010f, 0x0281, 0x0051, 0x0007]:
        syncIme(state)
    let scale = hostScale(window)
    let x = float32(cast[int16](uint16(lp and 0xffff))) / scale
    let y = float32(cast[int16](uint16((lp shr 16) and 0xffff))) / scale
    case message
    of 0x8002:
      let paint = cast[ptr Paint](lp)
      if surface.drawTarget != nil:
        surface.drawTarget(SurfaceTarget(handle: window, context: paint.dc,
                                         scale: max(1'f32, float32(scale))),
                           paint.width, paint.height)
      elif surface.draw != nil:
        surface.draw(paint.dc, paint.width, paint.height)
    of 0x0201, 0x0203:
      if state.composing:
        cancelIme(window)
        state.composing = false
        if surface.unmarkText != nil:
          surface.unmarkText()
      let clicks = if message == 0x0203: 2 else: 1
      let mods = uint32(hostModifiers())
      if surface.mouseDownEx != nil:
        surface.mouseDownEx(x, y, clicks, mbLeft, mods)
      elif surface.mouseDown != nil:
        surface.mouseDown(x, y, clicks)
    of 0x0204, 0x0207: # WM_RBUTTONDOWN / WM_MBUTTONDOWN
      let btn = if message == 0x0204: mbRight else: mbMiddle
      if surface.mouseDownEx != nil:
        surface.mouseDownEx(x, y, 1, btn, uint32(hostModifiers()))
    of 0x0202:
      if surface.mouseUpEx != nil:
        surface.mouseUpEx(x, y, mbLeft, uint32(hostModifiers()))
      elif surface.mouseUp != nil:
        surface.mouseUp(x, y)
    of 0x0205, 0x0208: # WM_RBUTTONUP / WM_MBUTTONUP
      let btn = if message == 0x0205: mbRight else: mbMiddle
      if surface.mouseUpEx != nil:
        surface.mouseUpEx(x, y, btn, uint32(hostModifiers()))
    of 0x0200:
      if surface.mouseMoved != nil:
        surface.mouseMoved(x, y)
    of 0x02A3: # WM_MOUSELEAVE
      if surface.mouseLeave != nil:
        surface.mouseLeave()
    of 0x020a:
      let delta = float32(cast[int16](uint16((wp shr 16) and 0xffff))) / 120 * 40
      let horizontal = (wp and 4) != 0 and surface.scrollHorizontal != nil and
        surface.scrollHorizontal(x, y, -delta) # MK_SHIFT
      if not horizontal and surface.scroll != nil:
        surface.scroll(x, y, -delta)
    of 0x020e: # WM_MOUSEHWHEEL uses a positive delta when tilting right.
      let delta = float32(cast[int16](uint16((wp shr 16) and 0xffff))) / 120 * 40
      if surface.scrollHorizontal != nil:
        discard surface.scrollHorizontal(x, y, delta)
    of 0x0100:
      if state.composing:
        return 0
      let mods = uint32(hostModifiers())
      let key = keyName(wp, mods)
      if wp == 32 and surface.textInputActive != nil and surface.textInputActive():
        return 0
      if key.len > 0 and surface.keyDown != nil:
        surface.keyDown(key, mods)
    of 0x0101: # WM_KEYUP
      if not state.composing and surface.keyUp != nil:
        let mods = uint32(hostModifiers())
        let key = keyName(wp, mods)
        if key.len > 0:
          surface.keyUp(key, mods)
    of 0x0102, 0x0109:
      if state.composing:
        return 0
      let textSpace = wp == 32 and (message == 0x0109 or
        (surface.textInputActive != nil and surface.textInputActive()))
      if (wp > 32 or textSpace) and wp != 127 and
          ((hostModifiers() and 2) == 0 or (hostModifiers() and 4) != 0):
        let text = state.textInput.feed(uint32(wp))
        if text.len > 0 and surface.insertText != nil:
          surface.insertText(text, NoTextRange)
      else:
        state.textInput.reset()
    of 0x0281, 0x0286: # SETCONTEXT / IME_CHAR: custom preedit, no duplicate commit.
      return int(state.imeEnabled)
    of 0x0282:
      if wp in [3'u, 5'u]:
        syncIme(state)
    of 0x010d:
      if state.imeEnabled:
        state.textInput.reset()
        state.composing = true
        return 1
    of 0x010f:
      if state.imeEnabled:
        updateComposition(window, uint(lp), surface)
        return 1
    of 0x010e:
      if state.imeEnabled:
        state.composing = false
        if surface.unmarkText != nil:
          surface.unmarkText()
        return 1
    of 0x0111:
      menuCommand(state, uint16(wp and 0xffff))
    of 0x001A: # WM_SETTINGCHANGE
      if lp != 0:
        let setting = $cast[WideCString](lp)
        if setting == "ImmersiveColorSet":
          if themeHandler != nil: themeHandler()
        elif setting == "WindowMetrics":
          if displayHandler != nil: displayHandler()
          if themeHandler != nil: themeHandler()
    of 0x007E, 0x02E0, 0x031A: # WM_DISPLAYCHANGE / WM_DPICHANGED / WM_THEMECHANGED
      if message == 0x031A:
        if themeHandler != nil: themeHandler()
      elif displayHandler != nil:
        displayHandler()
    of 0x8003: # NIMI_FRAME: the Win32 animation timer.
      if state.animating:
        let now = frameNow()
        var dt = now - state.lastFrameTime
        state.lastFrameTime = now
        if dt < 0: dt = 0
        elif dt > 0.25: dt = 0.25
        if h.frame != nil:
          h.frame(h.windowId, now, dt)
    of 0x0005: # WM_SIZE: keep the WebView2 controller on the client area.
      if state.webview != nil:
        let width = int(lp and 0xffff)
        let height = int((lp shr 16) and 0xffff)
        state.webview.resize(width, height, float32(hostScale(window)))
        state.webview.show(hostVisible(window) != 0)
    of 0x0018: # WM_SHOWWINDOW also covers show/hide before controller creation.
      if state.webview != nil:
        state.webview.show(wp != 0 and hostMinimized(window) == 0)
    of 0x0010:
      return int(h.shouldClose == nil or h.shouldClose(h.windowId))
    of 0x0002:
      if window == lastFocusedWindow:
        lastFocusedWindow = nil
      state.animating = false
      hostStopAnimation(state.handle)
      if state.webview != nil:
        state.webview.close()
        state.webview = nil
      state.handle = nil
      if surface.detach != nil: surface.detach(window)
      windowStates.del(window)
      state.handler = WindowHandler()
      state.menuHandler = MenuHandler()
      state.menuPlan = MenuPlan()
      if h.closed != nil:
        h.closed(h.windowId)
    of 0x0007:
      lastFocusedWindow = window
      if state.webview != nil:
        state.webview.focus()
      if h.focused != nil:
        h.focused(h.windowId)
    of 0x0215, 0x001f:
      if surface.cancelInput != nil:
        surface.cancelInput(false)
    of 0x0008:
      state.textInput.reset()
      if state.imeEnabled:
        cancelIme(window)
      state.composing = false
      if surface.cancelInput != nil:
        surface.cancelInput(true)
      if h.blurred != nil:
        h.blurred(h.windowId)
    else:
      discard
  except ClipboardError:
    hostInputError()
  except Exception as e:
    failCallback(e.msg)

proc createWindowsWindow*(opts: PlatformWindowOptions, handler: WindowHandler,
                          ownsHost: bool): NativeWindow =
  if not ownsHost or not initialized or shuttingDown or hostMainThread() == 0:
    raise newException(BackendError, "Create windows on the main thread")
  let usesWebView = not opts.content and
    (opts.html.len > 0 or opts.url.len > 0 or opts.scheme.len > 0)
  let handle = hostWindow(newWideCString(opts.title), cint(max(1, opts.width)),
                          cint(max(1, opts.height)), cint(opts.resizable))
  if handle == nil:
    raise newException(BackendError, "CreateWindowExW failed")
  let state = WindowState(handle: handle, handler: handler,
                          imeEnabled: opts.ime and not usesWebView,
                          imeActive: true)
  windowStates[handle] = state
  try:
    if usesWebView:
      state.webview = newWebView2(handle, handler.windowId, handler,
        opts.scheme, opts.fileRoot, opts.secret, opts.token, opts.ephemeral,
        opts.serveScheme, opts.userDataDir, opts.page)
    elif opts.acceptDrops and enableDrop(handle, receiveDrop) == 0:
      raise newException(BackendError, "Cannot register Windows drag and drop")
    winMenu.installMenu(handle, currentMenuPlan)
    state.menuPlan = currentMenuPlan
    state.menuHandler = currentMenuHandler
  except:
    if state.webview != nil:
      state.webview.close()
      state.webview = nil
    windowStates.del(handle)
    hostDestroy(handle)
    raise

  result = newUnsupportedNativeWindow("windows")
  result.id = handler.windowId
  result.testMenuKey = proc(keyCode: int, modifiers: uint32) =
    requireLive(state)
    winMenu.testMenuKey(state.handle, cuint(keyCode), cuint(modifiers))
  result.requestFrame = proc() =
    requireLive(state)
    hostInvalidate(state.handle)
  result.startAnimation = proc(fps: int) =
    requireLive(state)
    let rate = max(1, fps)
    if hostStartAnimation(state.handle, cint(rate)) == 0:
      raise newException(BackendError, "Cannot start the Windows animation timer")
    state.animating = true
    state.lastFrameTime = frameNow()
  result.stopAnimation = proc() =
    if state.handle != nil:
      hostStopAnimation(state.handle)
    state.animating = false
  result.setResizable = proc(enabled: bool) =
    requireLive(state)
    hostResizable(state.handle, cint(enabled))
  result.setAppearance = proc(dark: bool) =
    requireLive(state)
    discard hostSetTitleBarDark(state.handle, cint(dark))
  result.getSize = proc(width, height: var int) =
    requireLive(state)
    var w, h: cfloat
    hostClientSize(state.handle, addr w, addr h)
    width = int(w + 0.5)
    height = int(h + 0.5)
  result.getPosition = proc(x, y: var int) =
    requireLive(state)
    var px, py, pw, ph: cint
    if hostRect(state.handle, addr px, addr py, addr pw, addr ph) != 0:
      x = int(px)
      y = int(py)
  result.toggleFullScreen = proc() =
    requireLive(state)
    if hostFullscreen(state.handle, 1) < 0:
      raise newException(BackendError, "Cannot change fullscreen state")
  result.isFullScreen = proc(): bool =
    requireLive(state)
    hostFullscreen(state.handle, 0) != 0
  result.show = proc() =
    requireLive(state)
    hostShow(state.handle, 5)
  result.hide = proc() =
    requireLive(state)
    hostShow(state.handle, 0)
  result.close = proc() =
    if state.handle != nil:
      requireLive(state)
      hostClose(state.handle)
  result.destroy = proc() =
    if state.handle != nil:
      requireLive(state)
      if state.webview != nil:
        state.webview.close()
        state.webview = nil
      hostDestroy(state.handle)
  result.setTitle = proc(title: string) =
    requireLive(state)
    hostTitle(state.handle, newWideCString(title))
    if state.handler.titleChanged != nil:
      state.handler.titleChanged(state.handler.windowId, title)
  result.setSize = proc(w, h: int) =
    requireLive(state)
    hostSize(state.handle, cint(max(1, w)), cint(max(1, h)))
  result.setPosition = proc(x, y: int) =
    requireLive(state)
    hostPosition(state.handle, cint(x), cint(y))
  result.center = proc() =
    requireLive(state)
    hostCenter(state.handle)
  result.focus = proc() =
    requireLive(state)
    hostFocus(state.handle)
    if state.webview != nil:
      state.webview.focus()
  result.isFocused = proc(): bool =
    requireLive(state)
    hostFocused(state.handle) != 0
  result.isVisible = proc(): bool =
    requireLive(state)
    hostVisible(state.handle) != 0
  result.isMinimized = proc(): bool =
    requireLive(state)
    hostMinimized(state.handle) != 0
  result.isMaximized = proc(): bool =
    requireLive(state)
    hostMaximized(state.handle) != 0
  result.setAlwaysOnTop = proc(on: bool) =
    requireLive(state)
    hostTopmost(state.handle, cint(on))
  result.setCursor = proc(cursor: CursorShape) =
    requireLive(state)
    hostSetCursor(state.handle, cint(ord(cursor)))
  result.popupMenu = proc(pm: PlatformMenu, pmHandler: MenuHandler, x, y: int) =
    requireLive(state)
    if pm.items.len == 0:
      return
    let plan = planMenu(pm)
    let popup = winMenu.buildPopup(plan)
    try:
      let scale = hostScale(state.handle)
      let cmd = winMenu.popupMenuNative(state.handle, popup, cint(x), cint(y), cfloat(scale))
      if cmd > 0 and int(cmd) <= plan.commands.len:
        runMenuCommand(plan.commands[int(cmd) - 1], pmHandler, state)
    finally:
      winMenu.freeMenu(popup)
  result.minimize = proc() =
    requireLive(state)
    hostShow(state.handle, 6)
  result.deminimize = proc() =
    requireLive(state)
    hostShow(state.handle, 9)
  result.zoom = proc() =
    requireLive(state)
    hostZoom(state.handle)
  result.evalWithResult = proc(js: string, cb: PlatformEvalCallback) =
    if cb != nil:
      cb("", "Window has no web page")

  hostShow(handle, 5)
  syncIme(state)
  if state.webview != nil:
    let webview = state.webview
    result.updatePageTrust = proc(trust: PageTrust) =
      webview.updatePageTrust(trust)
    result.loadHTML = proc(html: string, baseURL: string) =
      webview.loadHTML(html, baseURL)
    result.loadURL = proc(url: string) =
      webview.loadURL(url)
    result.eval = proc(js: string) =
      webview.eval(js)
    result.evalWithResult = proc(js: string, cb: PlatformEvalCallback) =
      webview.evalWithResult(js, cb)
    result.requestFrame = proc() = discard
    webview.focus()
    if opts.html.len > 0:
      webview.loadHTML(opts.html, "")
    elif opts.url.len > 0:
      webview.loadURL(opts.url)

proc clientSizeDip*(id: uint64): PlatformPoint =
  for state in windowStates.values:
    if state.handler.windowId == id:
      requireLive(state)
      hostClientSize(state.handle, addr result.x, addr result.y)
      return
  raise newException(BackendError, "Unknown Windows window")

proc fitWindowToWorkArea*(id: uint64) =
  ## Clamp a normal window's physical frame to the nearest monitor's work area.
  for state in windowStates.values:
    if state.handler.windowId == id:
      requireLive(state)
      if hostFitWorkArea(state.handle) == 0:
        raise newException(BackendError, "Cannot fit the Windows window to its work area")
      return
  raise newException(BackendError, "Unknown Windows window")
