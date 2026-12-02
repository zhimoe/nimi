## Window and Page types, registry, lifecycle hooks, geometry, and native operations.

import std/[asyncfutures, json, tables]

import ./[content, fileserver, ipcpool, menu, window_state]
import ../platform/contract
import ../platform/pagepolicy

export asyncfutures, json

type
  EvalError* = object of CatchableError
  EvalJsonCallback* = proc(value: JsonNode, error: string) {.closure.}
  EvalRawCallback* = PlatformEvalCallback
  SessionMode* = enum
    smPersistent
    smEphemeral

  WindowOptions* = object
    title*: string
    width*, height*: int
    fixedSize*: bool
    html*: string
    url*: string
    content*: Content
    files*: FileServer
    session*: SessionMode
    userDataDir*: string
    autosaveName*: string
    ime*: bool
    consumeActivationClick*: bool
    onJsError*: proc(message: string) {.closure.}
    page*: PageOptions
    onDrop*: proc(data: DropData): bool {.closure.}

  CloseEvent* = object
    prevented*: bool

  Window* = ref object
    id*: uint64
    options*: WindowOptions
    native*: NativeWindow
    secret*: string
    token*: string
    ipcPageId*: string
    bridgeTrust*: PageTrust
    closeListeners*: seq[proc(e: var CloseEvent)]
    closedListeners*: seq[proc()]
    titleListeners*: seq[proc(title: string)]
    focusListeners*: seq[proc(focused: bool)]
    jsErrorListeners*: seq[proc(message: string)]
    frameListeners*: seq[proc(time, dt: float64)]
    pendingEvals*: Table[uint64, EvalRawCallback]
    nextEvalId*: uint64
    animationActive*: bool
    animationFps*: int
    focused*: bool
    closed*: bool

  Page* = ref object
    window*: Window

var
  windows*: Table[uint64, Window]
  nextWindowId*: uint64 = 1
  focusedWindowId*: uint64
  allClosedHook*: proc() {.closure.}

proc fireShouldClose*(w: Window): bool =
  if w.closed:
    return false
  var e = CloseEvent()
  for fn in w.closeListeners:
    fn(e)
  result = not e.prevented

proc captureAndSaveGeometry*(w: Window) =
  if w == nil or w.closed or w.options.autosaveName.len == 0 or w.native == nil:
    return
  var width, height, x, y: int
  var maximized = false
  try:
    if w.native.isMaximized != nil:
      maximized = w.native.isMaximized()
    if w.native.getSize != nil:
      w.native.getSize(width, height)
    var hasPos = false
    if w.native.getPosition != nil:
      w.native.getPosition(x, y)
      hasPos = true
    if width > 0 and height > 0:
      saveWindowState(w.options.autosaveName, SavedWindowState(
        width: width, height: height, x: x, y: y,
        hasPosition: hasPos, maximized: maximized))
  except CatchableError:
    discard

proc fireClosed*(w: Window) =
  ## Idempotent. Runs callbacks once, then drops every per-window listener so
  ## late native events or animation ticks cannot reach application code.
  if w.closed:
    return
  w.closed = true
  cancelIpcWindow(w.id)
  if w.pendingEvals.len > 0:
    var pending: seq[EvalRawCallback]
    for cb in w.pendingEvals.values:
      if cb != nil:
        pending.add cb
    w.pendingEvals.clear()
    for cb in pending:
      cb("", "Window closed")
  let callbacks = w.closedListeners
  w.closedListeners.setLen(0)
  for fn in callbacks:
    fn()
  w.closeListeners.setLen(0)
  w.titleListeners.setLen(0)
  w.focusListeners.setLen(0)
  w.jsErrorListeners.setLen(0)
  w.frameListeners.setLen(0)
  w.animationActive = false

proc isClosed*(w: Window): bool =
  w == nil or w.closed

proc invalidate*(w: Window) =
  if not w.closed and w.native != nil and w.native.requestFrame != nil:
    w.native.requestFrame()

proc windowById*(id: uint64): Window =
  windows.getOrDefault(id, nil)

proc openWindows*(): seq[Window] =
  for w in windows.values:
    if w != nil and not w.closed:
      result.add w

proc focusedWindow*(): Window =
  if focusedWindowId != 0:
    let w = windows.getOrDefault(focusedWindowId, nil)
    if w != nil:
      return w
  for w in windows.values:
    return w
  result = nil

proc startAnimation*(w: Window, fps: int = 60,
                     fn: proc(time, dt: float64)) =
  if w.closed:
    return
  if fn != nil:
    w.frameListeners.add(fn)
  let rate = if fps > 0: fps else: 60
  let restart = w.animationActive and rate != w.animationFps
  w.animationFps = rate
  if w.native != nil:
    if restart and w.native.stopAnimation != nil:
      w.native.stopAnimation()
    if (restart or not w.animationActive) and
        w.native.startAnimation != nil:
      w.native.startAnimation(rate)
  w.animationActive = true
  w.invalidate()

proc stopAnimation*(w: Window) =
  w.frameListeners.setLen(0)
  w.animationActive = false
  if w.native != nil and w.native.stopAnimation != nil:
    w.native.stopAnimation()

proc isAnimating*(w: Window): bool =
  not w.closed and w.animationActive

proc setTitle*(w: Window, title: string) =
  if w.closed:
    return
  w.options.title = title
  if w.native != nil:
    w.native.setTitle(title)

proc title*(w: Window): string =
  w.options.title

proc show*(w: Window) =
  if not w.closed and w.native != nil:
    w.native.show()

proc hide*(w: Window) =
  if not w.closed and w.native != nil and w.native.hide != nil:
    w.native.hide()

proc focus*(w: Window) =
  if w != nil and not w.closed and w.native != nil and w.native.focus != nil:
    w.native.focus()

proc center*(w: Window) =
  if w != nil and not w.closed and w.native != nil and w.native.center != nil:
    w.native.center()

proc minimize*(w: Window) =
  if w != nil and not w.closed and w.native != nil and w.native.minimize != nil:
    w.native.minimize()

proc deminimize*(w: Window) =
  if w != nil and not w.closed and w.native != nil and w.native.deminimize != nil:
    w.native.deminimize()

proc zoom*(w: Window) =
  if w != nil and not w.closed and w.native != nil and w.native.zoom != nil:
    w.native.zoom()

proc toggleFullScreen*(w: Window) =
  if w != nil and not w.closed and w.native != nil and w.native.toggleFullScreen != nil:
    w.native.toggleFullScreen()

proc isFullScreen*(w: Window): bool =
  if w != nil and not w.closed and w.native != nil and w.native.isFullScreen != nil:
    result = w.native.isFullScreen()

proc isFocused*(w: Window): bool =
  if w != nil and not w.closed and w.native != nil and w.native.isFocused != nil:
    result = w.native.isFocused()

proc isVisible*(w: Window): bool =
  not w.isClosed() and w.native != nil and w.native.isVisible != nil and w.native.isVisible()

proc isMinimized*(w: Window): bool =
  not w.isClosed() and w.native != nil and w.native.isMinimized != nil and w.native.isMinimized()

proc isMaximized*(w: Window): bool =
  not w.isClosed() and w.native != nil and w.native.isMaximized != nil and w.native.isMaximized()

proc setSize*(w: Window, width, height: int) =
  if w != nil and not w.closed and w.native != nil and w.native.setSize != nil:
    w.native.setSize(width, height)

proc setPosition*(w: Window, x, y: int) =
  if w != nil and not w.closed and w.native != nil and w.native.setPosition != nil:
    w.native.setPosition(x, y)

proc setResizable*(w: Window, resizable: bool) =
  if w != nil and not w.closed and w.native != nil and w.native.setResizable != nil:
    w.native.setResizable(resizable)

proc getSize*(w: Window): tuple[width, height: int] =
  if w != nil and not w.closed and w.native != nil and w.native.getSize != nil:
    w.native.getSize(result.width, result.height)

proc getPosition*(w: Window): tuple[x, y: int] =
  if w != nil and not w.closed and w.native != nil and w.native.getPosition != nil:
    w.native.getPosition(result.x, result.y)

proc setDarkAppearance*(w: Window, dark: bool) =
  if w != nil and not w.closed and w.native != nil and w.native.setAppearance != nil:
    w.native.setAppearance(dark)

proc setAlwaysOnTop*(w: Window, always: bool) =
  if w != nil and not w.closed and w.native != nil and w.native.setAlwaysOnTop != nil:
    w.native.setAlwaysOnTop(always)

proc setCursor*(w: Window, cursor: CursorShape) =
  if w != nil and not w.closed and w.native != nil and w.native.setCursor != nil:
    w.native.setCursor(cursor)

proc popupMenu*(w: Window, m: Menu, x: int = -1, y: int = -1) =
  ## Open a native context menu anchored at `(x, y)` in logical client coordinates
  ## (or at the current pointer position when `x < 0` or `y < 0`).
  if w == nil or w.closed or m == nil or w.native == nil or w.native.popupMenu == nil:
    return
  let (pm, handler) = toPlatformMenu(m)
  w.native.popupMenu(pm, handler, x, y)

proc close*(w: Window) =
  if not w.closed and w.native != nil:
    w.captureAndSaveGeometry()
    w.native.close()

proc destroy*(w: Window) =
  if w.closed:
    return
  w.captureAndSaveGeometry()
  if w.native != nil:
    w.native.destroy()
  w.fireClosed()
  windows.del(w.id)

proc eval*(w: Window, js: string) =
  if w != nil and not w.closed and w.native != nil:
    w.native.eval(js)

proc evalRaw*(w: Window, js: string, cb: EvalRawCallback) =
  ## Evaluate `js` in the window's page (awaiting Promises) and deliver either
  ## `(rawJson, "")` or `("", errorMessage)` on the main thread.
  if cb == nil:
    w.eval(js)
    return
  if w == nil or w.closed or w.native == nil:
    cb("", "Window closed")
    return
  if w.options.content != nil or w.native.evalWithResult == nil:
    cb("", "Window has no web page")
    return
  inc w.nextEvalId
  let evalId = w.nextEvalId
  w.pendingEvals[evalId] = cb
  w.native.evalWithResult(js, proc(rawJson, err: string) =
    var done: EvalRawCallback
    if w.pendingEvals.pop(evalId, done) and done != nil:
      done(rawJson, err))

proc eval*(w: Window, js: string, cb: EvalJsonCallback) =
  ## Evaluate `js` in the window's page and pass the decoded `JsonNode` (or an
  ## `error` string on JS exception / navigation / window close) to `cb`.
  if cb == nil:
    w.eval(js)
    return
  w.evalRaw(js, proc(rawJson, err: string) =
    if err.len > 0:
      cb(nil, err)
      return
    var node: JsonNode
    try:
      node = parseJson(rawJson)
    except CatchableError as e:
      cb(nil, "Cannot decode JavaScript result: " & e.msg)
      return
    cb(node, ""))

proc evalAs*[T](w: Window, js: string, cb: proc(value: T, error: string) {.closure.}) =
  if cb == nil:
    w.eval(js)
    return
  w.eval(js, proc(node: JsonNode, err: string) =
    var zero: T
    if err.len > 0:
      cb(zero, err)
      return
    when T is JsonNode:
      cb(node, "")
    else:
      var value: T
      try:
        value = to(node, T)
      except CatchableError as e:
        cb(zero, "Cannot decode JavaScript result: " & e.msg)
        return
      cb(value, ""))

proc evalFuture*(w: Window, js: string): Future[JsonNode] =
  ## Return a `Future[JsonNode]` resolved on the main thread when `js` finishes
  ## (including awaited Promises) or failed with `EvalError`.
  let fut = newFuture[JsonNode]("Window.evalFuture")
  w.eval(js, proc(node: JsonNode, err: string) =
    if fut.finished:
      return
    if err.len > 0:
      fut.fail(newException(EvalError, err))
    else:
      fut.complete(node))
  fut

proc evalAsFuture*[T](w: Window, js: string): Future[T] =
  let fut = newFuture[T]("Window.evalAsFuture")
  evalAs[T](w, js, proc(val: T, err: string) =
    if fut.finished:
      return
    if err.len > 0:
      fut.fail(newException(EvalError, err))
    else:
      fut.complete(val))
  fut

proc loadHTML*(w: Window, html: string, baseURL: string = "") =
  if w != nil and not w.closed and w.native != nil:
    if baseURL.len == 0:
      w.bridgeTrust.allowBlank = true
    w.native.loadHTML(html, baseURL)

proc loadURL*(w: Window, url: string) =
  if not w.closed and w.native != nil:
    w.native.loadURL(url)

proc page*(w: Window): Page =
  Page(window: w)

proc onClose*(w: Window, fn: proc(e: var CloseEvent)) =
  if not w.closed:
    w.closeListeners.add fn

proc onClosed*(w: Window, fn: proc()) =
  if w.closed:
    fn()
  else:
    w.closedListeners.add fn

proc onTitleChanged*(w: Window, fn: proc(title: string)) =
  if not w.closed:
    w.titleListeners.add fn

proc onFocusChanged*(w: Window, fn: proc(focused: bool)) =
  if not w.closed:
    w.focusListeners.add fn

proc onJsError*(w: Window, fn: proc(message: string)) =
  if not w.closed:
    w.jsErrorListeners.add fn

proc loadURL*(p: Page, url: string) =
  p.window.loadURL(url)

proc loadHTML*(p: Page, html: string, baseURL: string = "") =
  p.window.loadHTML(html, baseURL)

proc eval*(p: Page, js: string) =
  if p != nil and p.window != nil:
    p.window.eval(js)

proc evalRaw*(p: Page, js: string, cb: EvalRawCallback) =
  if p == nil or p.window == nil:
    if cb != nil: cb("", "Page has no window")
    return
  p.window.evalRaw(js, cb)

proc eval*(p: Page, js: string, cb: EvalJsonCallback) =
  if p == nil or p.window == nil:
    if cb != nil: cb(nil, "Page has no window")
    return
  p.window.eval(js, cb)

proc evalAs*[T](p: Page, js: string, cb: proc(value: T, error: string) {.closure.}) =
  if p == nil or p.window == nil:
    if cb != nil:
      var zero: T
      cb(zero, "Page has no window")
    return
  evalAs[T](p.window, js, cb)

proc evalFuture*(p: Page, js: string): Future[JsonNode] =
  if p == nil or p.window == nil:
    result = newFuture[JsonNode]("Page.evalFuture")
    result.fail(newException(EvalError, "Page has no window"))
    return
  p.window.evalFuture(js)

proc evalAsFuture*[T](p: Page, js: string): Future[T] =
  if p == nil or p.window == nil:
    result = newFuture[T]("Page.evalAsFuture")
    result.fail(newException(EvalError, "Page has no window"))
    return
  evalAsFuture[T](p.window, js)

proc reload*(p: Page) =
  p.window.eval("location.reload()")

proc url*(p: Page): string =
  p.window.options.url
