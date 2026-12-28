## Core window creation, composing geometry persistence, native surface, and bridge.

import std/[strutils, sysrand, tables]

import ./[content, fileserver, loop, window_base, window_bridge, window_state]
import ../platform/[contract, pagepolicy]

export window_state, window_base, window_bridge

proc randomHex(n: int): string =
  for b in urandom(n):
    result.add toHex(b, 2)

proc newWindow*(opts: WindowOptions): Window =
  requireMainThread("newWindow")
  var o = opts
  if o.content != nil and (o.html.len > 0 or o.url.len > 0 or o.files != nil):
    raise newException(ValueError,
      "WindowOptions cannot combine native `content` with WebView `html`, `url`, or `files`")
  if o.html.len > 0 and o.url.len > 0:
    raise newException(ValueError,
      "WindowOptions cannot specify both `html` and `url`")
  if currentBackend == nil:
    raise newException(BackendError, "newWindow called before App.Run")
  let (hasSaved, saved) = loadSavedWindowState(o.autosaveName)
  if hasSaved and not o.fixedSize:
    o.width = saved.width
    o.height = saved.height
  if o.width <= 0: o.width = 800
  if o.height <= 0: o.height = 600
  if o.title.len == 0: o.title = "Nimi"
  if o.files != nil and o.url.len == 0 and o.html.len == 0:
    o.url = o.files.scheme & "://app/index.html"

  let id = nextWindowId
  inc nextWindowId
  let win = Window(id: id, options: o,
                   secret: randomHex(16), token: randomHex(8))
  if o.onJsError != nil:
    win.jsErrorListeners.add o.onJsError

  let surface =
    if o.content != nil and o.content.attachSurface != nil:
      o.content.attachSurface(id)
    else:
      SurfaceHandler(windowId: id)

  let h = WindowHandler(
    windowId: id,
    shouldClose: proc(wid: uint64): bool =
      let w = windows.getOrDefault(wid)
      if w == nil:
        result = true
      else:
        result = w.fireShouldClose()
        if result:
          w.captureAndSaveGeometry(),
    closed: proc(wid: uint64) =
      let w = windows.getOrDefault(wid)
      if w != nil:
        if focusedWindowId == wid:
          focusedWindowId = 0
        w.focused = false
        w.fireClosed()
        windows.del(wid)
        if windows.len == 0 and allClosedHook != nil:
          allClosedHook(),
    message: proc(wid: uint64, msg: string) =
      let w = windows.getOrDefault(wid)
      if w != nil:
        w.handleMessage(msg),
    titleChanged: proc(wid: uint64, title: string) =
      let w = windows.getOrDefault(wid)
      if w != nil:
        for fn in w.titleListeners:
          fn(title),
    focused: proc(wid: uint64) =
      let w = windows.getOrDefault(wid)
      if w != nil and not w.focused:
        focusedWindowId = wid
        w.focused = true
        for fn in w.focusListeners:
          fn(true),
    blurred: proc(wid: uint64) =
      let w = windows.getOrDefault(wid)
      if w != nil and w.focused:
        if focusedWindowId == wid:
          focusedWindowId = 0
        w.focused = false
        for fn in w.focusListeners:
          fn(false),
    frame: proc(wid: uint64, time, dt: float64) =
      let w = windows.getOrDefault(wid)
      if w != nil:
        let count = w.frameListeners.len
        for i in 0 ..< count:
          if i < w.frameListeners.len:
            w.frameListeners[i](time, dt)
        w.invalidate(),
    drop: o.onDrop,
    surface: surface
  )

  var schemeCallback: PlatformSchemeHandler = nil
  if o.files != nil:
    let fs = o.files
    schemeCallback = proc(req: PlatformSchemeRequest): PlatformResource {.gcsafe.} =
      fs.serveResource(req.path, req.rangeHeader, req.httpMethod)

  let popts = PlatformWindowOptions(
    title: o.title,
    width: o.width,
    height: o.height,
    resizable: not o.fixedSize,
    html: o.html,
    url: o.url,
    secret: win.secret,
    token: win.token,
    content: o.content != nil,
    scheme: if o.files != nil: o.files.scheme else: "",
    fileRoot: if o.files != nil: o.files.root else: "",
    serveScheme: schemeCallback,
    userDataDir: o.userDataDir,
    ephemeral: o.session == smEphemeral,
    ime: o.ime,
    consumeActivationClick: o.consumeActivationClick,
    page: o.page,
    acceptDrops: o.onDrop != nil)
  if o.content == nil:
    win.bridgeTrust = popts.pageTrust(webView2 = defined(windows))
  # Register before backend creation so synchronous native callbacks
  # (e.g. initial focus/title events) can look up this window immediately.
  windows[id] = win
  try:
    win.native = currentBackend.newWindow(popts, h)
  except CatchableError:
    windows.del(id)
    raise
  if hasSaved:
    if saved.hasPosition and win.native != nil and win.native.setPosition != nil:
      let clamped = clampToDisplays(saved.x, saved.y, o.width, o.height)
      if clamped.ok:
        try: win.native.setPosition(clamped.x, clamped.y)
        except CatchableError: discard
    if saved.maximized and not o.fixedSize and win.native != nil and win.native.zoom != nil:
      try: win.native.zoom()
      except CatchableError: discard
  if o.content != nil and o.content.bindWindow != nil:
    let wid = win.id
    let reqFrame = proc() =
      let w = windows.getOrDefault(wid)
      if w != nil:
        w.invalidate()
    let clipRead =
      if currentBackend.clipboard != nil:
        (proc(): string = currentBackend.clipboard.readText())
      else: nil
    let clipWrite =
      if currentBackend.clipboard != nil:
        (proc(text: string) = currentBackend.clipboard.writeText(text))
      else: nil
    o.content.bindWindow(reqFrame, clipRead, clipWrite)
  if o.content != nil and o.content.bindCursor != nil:
    let wid = win.id
    let applyCursor = proc(cursor: CursorShape) =
      let w = windows.getOrDefault(wid)
      if w != nil:
        w.setCursor(cursor)
    o.content.bindCursor(applyCursor)
  focusedWindowId = id
  win.focused = true
  result = win
