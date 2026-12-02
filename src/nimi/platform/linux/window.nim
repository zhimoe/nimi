## GTK3 window, native drawing surface, input and WebKitGTK pages.

when not defined(linux):
  {.error: "The Linux window backend requires Linux".}

import std/[monotimes, tables, unicode]

import ../[contract, unsupported]
import ./[drop, ffi, ime, menu, page, state, webview]

const
  GdkEventPropagate = 0
  GdkEventStop = 1
  Gdk2ButtonPress = 5
  Gdk3ButtonPress = 6

  GdkShiftMask = 1'u32 shl 0
  GdkControlMask = 1'u32 shl 2
  GdkMod1Mask = 1'u32 shl 3
  GdkSuperMask = 1'u32 shl 26
  GdkMetaMask = 1'u32 shl 28

  GdkPointerMotionMask = 1 shl 2
  GdkButtonPressMask = 1 shl 8
  GdkButtonReleaseMask = 1 shl 9
  GdkScrollMask = 1 shl 21
  GdkSmoothScrollMask = 1 shl 23
  GdkKeyPressMask = 1 shl 0
  GdkKeyReleaseMask = 1 shl 1
  GdkLeaveNotifyMask = 1 shl 13

  GdkWindowStateIconified = 1 shl 1
  GdkWindowStateMaximized = 1 shl 2
  GdkWindowStateFullscreen = 1 shl 4

  GdkScrollUp = 0
  GdkScrollDown = 1
  GdkScrollLeft = 2
  GdkScrollRight = 3

var
  lastClickTime = 0.0
  lastClickX, lastClickY: float32
  lastClickCount = 0

proc nowSeconds(): float64 =
  getMonoTime().ticks.float64 / 1_000_000_000.0

# --- keyboard --------------------------------------------------------------

let keyNames = {
  0xff08'u32: "backspace",
  0xff09'u32: "tab",
  0xff0d'u32: "enter",
  0xff8d'u32: "enter",
  0xff1b'u32: "escape",
  0x0020'u32: "space",
  0xff55'u32: "pageup",
  0xff56'u32: "pagedown",
  0xff57'u32: "end",
  0xff50'u32: "home",
  0xff51'u32: "left",
  0xff52'u32: "up",
  0xff53'u32: "right",
  0xff54'u32: "down",
  0xff63'u32: "insert",
  0xffff'u32: "delete",
}.toTable

proc keyName(keyval: cuint): string =
  if keyNames.hasKey(uint32(keyval)):
    return keyNames[uint32(keyval)]
  if keyval >= 0xffbe'u32 and keyval <= 0xffd7'u32:
    return "f" & $(int(keyval) - 0xffbe + 1)
  let unicode = gdk_keyval_to_unicode(keyval)
  if unicode >= 32 and unicode != 127 and unicode <= 0x10ffff:
    try:
      result = $Rune(unicode)
    except ValueError:
      result = ""

proc modifiersFrom(state: cuint): uint32 =
  if (state and GdkShiftMask) != 0: result = result or KeyShift
  if (state and GdkControlMask) != 0: result = result or KeyControl
  if (state and GdkMod1Mask) != 0: result = result or KeyAlt
  if (state and (GdkSuperMask or GdkMetaMask)) != 0:
    result = result or KeyCommand

# --- events ----------------------------------------------------------------

proc eventCoords(event: pointer): tuple[x, y: float32] =
  var x, y: cdouble
  if gdk_event_get_coords(event, addr x, addr y) != 0:
    result = (float32(x), float32(y))

proc onDraw(widget, cr, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or w.handler.surface.draw == nil:
    return GdkEventStop
  try:
    let width = float32(max(1, int(gtk_widget_get_allocated_width(widget))))
    let height = float32(max(1, int(gtk_widget_get_allocated_height(widget))))
    w.handler.surface.draw(cr, width, height)
    updateImeCursor(w)
  except CatchableError:
    discard
  GdkEventStop

proc onKeyPress(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return GdkEventPropagate
  let surface = w.handler.surface
  if w.imeContext != nil and
      (surface.textInputActive == nil or surface.textInputActive()):
    if gtk_im_context_filter_keypress(w.imeContext, event) != 0:
      updateImeCursor(w)
      return GdkEventStop
  var keyval: cuint
  var state: cuint
  if gdk_event_get_keyval(event, addr keyval) == 0:
    return GdkEventPropagate
  discard gdk_event_get_state(event, addr state)
  let key = keyName(keyval)
  if key.len == 0:
    return GdkEventPropagate
  if surface.keyDown != nil:
    try:
      surface.keyDown(key, modifiersFrom(state))
    except CatchableError:
      discard
  GdkEventStop

proc gdkMouseButton(btn: cuint): tuple[ok: bool, button: MouseButton] =
  case btn
  of 1: (true, mbLeft)
  of 2: (true, mbMiddle)
  of 3: (true, mbRight)
  else: (false, mbLeft)

proc onButtonPress(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return GdkEventPropagate
  # GTK emits a plain BUTTON_PRESS before 2BUTTON_PRESS/3BUTTON_PRESS for
  # the same physical click; only handle the first to avoid duplicates.
  let eventType = gdk_event_get_event_type(event)
  if eventType == Gdk2ButtonPress or eventType == Gdk3ButtonPress:
    return GdkEventStop
  var rawBtn: cuint
  if gdk_event_get_button(event, addr rawBtn) == 0:
    return GdkEventPropagate
  let mapped = gdkMouseButton(rawBtn)
  if not mapped.ok:
    return GdkEventPropagate
  let (x, y) = eventCoords(event)
  var state: cuint
  discard gdk_event_get_state(event, addr state)
  let mods = modifiersFrom(state)
  let now = nowSeconds()
  if mapped.button == mbLeft and now - lastClickTime <= 0.4 and
      abs(x - lastClickX) < 4 and abs(y - lastClickY) < 4:
    lastClickCount = min(3, lastClickCount + 1)
  else:
    lastClickCount = 1
  if mapped.button == mbLeft:
    lastClickTime = now
    lastClickX = x
    lastClickY = y
  if w.drawing != nil:
    gtk_widget_grab_focus(w.drawing)
  let surface = w.handler.surface
  if surface.mouseDownEx != nil:
    try:
      surface.mouseDownEx(x, y, lastClickCount, mapped.button, mods)
    except CatchableError:
      discard
  elif mapped.button == mbLeft and surface.mouseDown != nil:
    try:
      surface.mouseDown(x, y, lastClickCount)
    except CatchableError:
      discard
  updateImeCursor(w)
  GdkEventStop

proc onButtonRelease(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return GdkEventPropagate
  var rawBtn: cuint
  if gdk_event_get_button(event, addr rawBtn) == 0:
    return GdkEventPropagate
  let mapped = gdkMouseButton(rawBtn)
  if not mapped.ok:
    return GdkEventPropagate
  let (x, y) = eventCoords(event)
  var state: cuint
  discard gdk_event_get_state(event, addr state)
  let mods = modifiersFrom(state)
  let surface = w.handler.surface
  if surface.mouseUpEx != nil:
    try:
      surface.mouseUpEx(x, y, mapped.button, mods)
    except CatchableError:
      discard
  elif mapped.button == mbLeft and surface.mouseUp != nil:
    try:
      surface.mouseUp(x, y)
    except CatchableError:
      discard
  updateImeCursor(w)
  GdkEventStop

proc onMotion(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return GdkEventPropagate
  let (x, y) = eventCoords(event)
  if w.handler.surface.mouseMoved != nil:
    try:
      w.handler.surface.mouseMoved(x, y)
    except CatchableError:
      discard
  GdkEventPropagate

proc onLeaveNotify(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return GdkEventPropagate
  if w.handler.surface.mouseLeave != nil:
    try:
      w.handler.surface.mouseLeave()
    except CatchableError:
      discard
  GdkEventPropagate

proc onKeyRelease(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or w.handler.surface.keyUp == nil:
    return GdkEventPropagate
  var keyval: cuint
  if gdk_event_get_keyval(event, addr keyval) == 0:
    return GdkEventPropagate
  var state: cuint
  discard gdk_event_get_state(event, addr state)
  let name = keyName(keyval)
  if name.len > 0:
    try:
      w.handler.surface.keyUp(name, modifiersFrom(state))
    except CatchableError:
      discard
  GdkEventPropagate

proc onScroll(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return GdkEventPropagate
  let (x, y) = eventCoords(event)
  var state: cuint
  discard gdk_event_get_state(event, addr state)
  var dx, dy: cdouble
  var direction: cint
  if gdk_event_get_scroll_deltas(event, addr dx, addr dy) != 0:
    dx = dx * 40.0
    dy = dy * 40.0
  elif gdk_event_get_scroll_direction(event, addr direction) != 0:
    case direction
    of GdkScrollUp: dy = -40
    of GdkScrollDown: dy = 40
    of GdkScrollLeft: dx = -40
    of GdkScrollRight: dx = 40
    else: discard
  let shift = (state and GdkShiftMask) != 0
  let surface = w.handler.surface
  if dx != 0 and surface.scrollHorizontal != nil:
    try:
      discard surface.scrollHorizontal(x, y, float32(dx))
    except CatchableError:
      discard
    return GdkEventStop
  if dy != 0 and shift and surface.scrollHorizontal != nil:
    let handled =
      try: surface.scrollHorizontal(x, y, float32(dy))
      except CatchableError: false
    if handled:
      return GdkEventStop
  if dy != 0 and surface.scroll != nil:
    try:
      surface.scroll(x, y, float32(dy))
    except CatchableError:
      discard
    return GdkEventStop
  GdkEventPropagate

proc onFocusIn(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return GdkEventPropagate
  lastFocusedWindow = w
  if w.imeContext != nil:
    gtk_im_context_focus_in(w.imeContext)
  if w.handler.focused != nil:
    try:
      w.handler.focused(w.id)
    except CatchableError:
      discard
  GdkEventPropagate

proc onFocusOut(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return GdkEventPropagate
  if w.imeContext != nil:
    gtk_im_context_focus_out(w.imeContext)
    gtk_im_context_reset(w.imeContext)
  if w.handler.surface.cancelInput != nil:
    try:
      w.handler.surface.cancelInput(true)
    except CatchableError:
      discard
  if w.handler.blurred != nil:
    try:
      w.handler.blurred(w.id)
    except CatchableError:
      discard
  if lastFocusedWindow == w:
    lastFocusedWindow = nil
  GdkEventPropagate

proc onDelete(widget, event, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or w.handler.shouldClose == nil:
    return GdkEventPropagate
  try:
    if w.handler.shouldClose(w.id):
      GdkEventPropagate
    else:
      GdkEventStop
  except CatchableError:
    GdkEventStop

proc onDestroy(widget, data: pointer) {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return
  w.closed = true
  disconnectPagePolicy(w.webview)
  cancelLinuxWindowEvals(w.id)
  if w.animationSource != 0:
    discard g_source_remove(w.animationSource)
    w.animationSource = 0
  w.animating = false
  if w.imeContext != nil:
    gtk_im_context_set_client_window(w.imeContext, nil)
    g_object_unref(w.imeContext)
    w.imeContext = nil
  if w.userContentManager != nil and w.ownsUserContentManager:
    g_object_unref(w.userContentManager)
  w.userContentManager = nil
  w.ownsUserContentManager = false
  if w.webContext != nil:
    g_object_unref(w.webContext)
    w.webContext = nil
  releaseWebViewScheme(w.webview)
  w.webview = nil
  w.drawing = nil
  w.content = nil
  w.menuBar = nil
  w.menuActions.setLen(0)
  linuxWindows.del(w.window)
  linuxWindowsById.del(w.id)
  if lastFocusedWindow == w:
    lastFocusedWindow = nil
  let handler = w.handler
  w.handler = WindowHandler()
  w.window = nil
  if handler.closed != nil:
    try:
      handler.closed(w.id)
    except CatchableError:
      discard

proc onAnimationTick(data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or not w.animating:
    return 0
  let now = nowSeconds()
  var dt = now - w.lastFrame
  w.lastFrame = now
  if dt < 0: dt = 0
  elif dt > 0.25: dt = 0.25
  if w.handler.frame != nil:
    try:
      w.handler.frame(w.id, now, dt)
    except CatchableError:
      discard
  if not w.closed:
    updateImeCursor(w)
    if w.drawing != nil:
      gtk_widget_queue_draw(w.drawing)
    elif w.webview != nil:
      gtk_widget_queue_draw(w.webview)
  if w.animating and not w.closed: 1 else: 0

# --- native window methods -------------------------------------------------

proc requireLive(w: LinuxWindow) =
  if w == nil or w.closed or w.window == nil:
    raise newException(BackendError, "Window has been destroyed")
  if linuxState != nil and getThreadId() != linuxState.mainThreadId:
    raise newException(BackendError, "Window operation must run on the main thread")

proc requireWebView(w: LinuxWindow): pointer =
  requireLive(w)
  if w.webview == nil:
    raise newException(BackendError, "Window has no web view")
  result = w.webview

proc frameNow(): float64 = nowSeconds()

proc keyNameForTest(code: int): string =
  case code
  of 8: "backspace"
  of 9: "tab"
  of 13: "enter"
  of 27: "escape"
  of 32: "space"
  of 0x21: "pageup"
  of 0x22: "pagedown"
  of 0x23: "end"
  of 0x24: "home"
  of 0x25: "left"
  of 0x26: "up"
  of 0x27: "right"
  of 0x28: "down"
  of 0x2d: "insert"
  of 0x2e: "delete"
  of 112 .. 135: "f" & $(code - 111)
  else:
    if code >= 32 and code <= 0x10ffff:
      try:
        $Rune(code)
      except ValueError:
        ""
    else:
      ""

proc createLinuxWindow*(opts: PlatformWindowOptions,
                        handler: WindowHandler): NativeWindow =
  if linuxState == nil or not linuxState.initialized or linuxState.shuttingDown:
    raise newException(BackendError, "Create windows after backend initialization")
  if getThreadId() != linuxState.mainThreadId:
    raise newException(BackendError, "Create windows on the main thread")

  let usesWebView = not opts.content and
    (opts.html.len > 0 or opts.url.len > 0 or opts.scheme.len > 0)
  let window = gtk_window_new(0)
  if window == nil:
    raise newException(BackendError, "Cannot create a GTK window")
  let box = gtk_box_new(1, 0)
  if box == nil:
    gtk_widget_destroy(window)
    raise newException(BackendError, "Cannot create the GTK window layout")
  gtk_container_add(window, box)

  let w = LinuxWindow(id: handler.windowId, window: window, box: box,
                      handler: handler, scheme: opts.scheme,
                      fileRoot: opts.fileRoot, usesWebView: usesWebView)
  linuxWindows[window] = w
  linuxWindowsById[handler.windowId] = w

  try:
    gtk_window_set_title(window, opts.title.cstring)
    gtk_window_set_default_size(window, cint(max(1, opts.width)),
                                cint(max(1, opts.height)))
    gtk_window_set_resizable(window, cint(opts.resizable))
    gtk_widget_add_events(window, GdkKeyPressMask or GdkKeyReleaseMask)
    discard g_signal_connect_data(window, "delete-event".cstring,
                                  cast[pointer](onDelete), cast[pointer](w),
                                  nil, 0)
    discard g_signal_connect_data(window, "destroy".cstring,
                                  cast[pointer](onDestroy), cast[pointer](w),
                                  nil, 0)
    discard g_signal_connect_data(window, "focus-in-event".cstring,
                                  cast[pointer](onFocusIn), cast[pointer](w),
                                  nil, 0)
    discard g_signal_connect_data(window, "focus-out-event".cstring,
                                  cast[pointer](onFocusOut), cast[pointer](w),
                                  nil, 0)
    if not usesWebView:
      discard g_signal_connect_data(window, "key-press-event".cstring,
                                    cast[pointer](onKeyPress),
                                    cast[pointer](w), nil, 0)
      discard g_signal_connect_data(window, "key-release-event".cstring,
                                    cast[pointer](onKeyRelease),
                                    cast[pointer](w), nil, 0)

    installMenu(w)

    if usesWebView:
      createWebView(w, opts)
    else:
      let drawing = gtk_drawing_area_new()
      if drawing == nil:
        raise newException(BackendError, "Cannot create the GTK drawing area")
      w.drawing = drawing
      w.content = drawing
      if opts.acceptDrops: connectDrop(w, drawing)
      gtk_widget_set_can_focus(drawing, 1)
      gtk_widget_add_events(drawing, GdkPointerMotionMask or
        GdkLeaveNotifyMask or GdkButtonPressMask or GdkButtonReleaseMask or
        GdkScrollMask or GdkSmoothScrollMask)
      discard g_signal_connect_data(drawing, "draw".cstring,
                                    cast[pointer](onDraw), cast[pointer](w),
                                    nil, 0)
      discard g_signal_connect_data(drawing, "button-press-event".cstring,
                                    cast[pointer](onButtonPress),
                                    cast[pointer](w), nil, 0)
      discard g_signal_connect_data(drawing, "button-release-event".cstring,
                                    cast[pointer](onButtonRelease),
                                    cast[pointer](w), nil, 0)
      discard g_signal_connect_data(drawing, "motion-notify-event".cstring,
                                    cast[pointer](onMotion),
                                    cast[pointer](w), nil, 0)
      discard g_signal_connect_data(drawing, "leave-notify-event".cstring,
                                    cast[pointer](onLeaveNotify),
                                    cast[pointer](w), nil, 0)
      discard g_signal_connect_data(drawing, "scroll-event".cstring,
                                    cast[pointer](onScroll),
                                    cast[pointer](w), nil, 0)
      if opts.ime:
        attachLinuxIme(w, drawing)
      gtk_box_pack_start(box, drawing, 1, 1, 0)

    gtk_widget_show_all(window)
    gtk_window_present(window)
    if w.drawing != nil:
      gtk_widget_grab_focus(w.drawing)
      if w.imeContext != nil:
        gtk_im_context_set_client_window(w.imeContext,
                                         gtk_widget_get_window(w.drawing))
    elif w.webview != nil:
      gtk_widget_grab_focus(w.webview)
    lastFocusedWindow = w
  except:
    if w.window != nil:
      gtk_widget_destroy(window)
    raise

  result = newUnsupportedNativeWindow("linux")
  result.id = handler.windowId
  result.setTitle = proc(title: string) =
    requireLive(w)
    gtk_window_set_title(w.window, title.cstring)
    if w.handler.titleChanged != nil:
      w.handler.titleChanged(w.id, title)
  result.show = proc() =
    requireLive(w)
    gtk_widget_show_all(w.window)
    gtk_window_present(w.window)
  result.hide = proc() =
    requireLive(w)
    gtk_widget_hide(w.window)
  result.focus = proc() =
    requireLive(w)
    gtk_window_present(w.window)
    if w.drawing != nil:
      gtk_widget_grab_focus(w.drawing)
    elif w.webview != nil:
      gtk_widget_grab_focus(w.webview)
  result.close = proc() =
    if not w.closed and w.window != nil:
      gtk_window_close(w.window)
  result.center = proc() =
    requireLive(w)
    var width, height, x, y: cint
    gtk_window_get_size(w.window, addr width, addr height)
    let screen = gdk_screen_get_default()
    if screen != nil and gdk_screen_get_n_monitors(screen) > 0:
      var work: GdkRectangle
      let monitor =
        if gdk_screen_get_primary_monitor(screen) >= 0:
          gdk_screen_get_primary_monitor(screen)
        else: 0
      gdk_screen_get_monitor_workarea(screen, monitor, addr work)
      x = work.x + max(0, (work.width - width) div 2)
      y = work.y + max(0, (work.height - height) div 2)
    else:
      x = max(0, (1400 - width) div 2)
      y = max(0, (900 - height) div 2)
    gtk_window_move(w.window, x, y)
  result.minimize = proc() =
    requireLive(w)
    gtk_window_iconify(w.window)
  result.deminimize = proc() =
    requireLive(w)
    gtk_window_deiconify(w.window)
    gtk_window_present(w.window)
  result.zoom = proc() =
    requireLive(w)
    if gtk_window_is_maximized(w.window) != 0:
      gtk_window_unmaximize(w.window)
    else:
      gtk_window_maximize(w.window)
  result.toggleFullScreen = proc() =
    requireLive(w)
    let gdkWindow = gtk_widget_get_window(w.window)
    if gdkWindow != nil and
        (gdk_window_get_state(gdkWindow) and GdkWindowStateFullscreen) != 0:
      gtk_window_unfullscreen(w.window)
    else:
      gtk_window_fullscreen(w.window)
  result.isFullScreen = proc(): bool =
    requireLive(w)
    let gdkWindow = gtk_widget_get_window(w.window)
    gdkWindow != nil and
      (gdk_window_get_state(gdkWindow) and GdkWindowStateFullscreen) != 0
  result.isFocused = proc(): bool =
    requireLive(w)
    gtk_window_is_active(w.window) != 0
  result.isVisible = proc(): bool =
    if w == nil or w.closed or w.window == nil:
      return false
    if gtk_widget_get_visible(w.window) == 0:
      return false
    let gdkWindow = gtk_widget_get_window(w.window)
    not (gdkWindow != nil and
         (gdk_window_get_state(gdkWindow) and GdkWindowStateIconified) != 0)
  result.isMinimized = proc(): bool =
    requireLive(w)
    let gdkWindow = gtk_widget_get_window(w.window)
    gdkWindow != nil and
      (gdk_window_get_state(gdkWindow) and GdkWindowStateIconified) != 0
  result.isMaximized = proc(): bool =
    requireLive(w)
    if gtk_window_is_maximized(w.window) != 0:
      return true
    let gdkWindow = gtk_widget_get_window(w.window)
    gdkWindow != nil and
      (gdk_window_get_state(gdkWindow) and GdkWindowStateMaximized) != 0
  result.setSize = proc(width, height: int) =
    requireLive(w)
    gtk_window_resize(w.window, cint(max(1, width)), cint(max(1, height)))
  result.setPosition = proc(x, y: int) =
    requireLive(w)
    gtk_window_move(w.window, cint(x), cint(y))
  result.getSize = proc(width, height: var int) =
    requireLive(w)
    var ww, hh: cint
    gtk_window_get_size(w.window, addr ww, addr hh)
    width = int(ww)
    height = int(hh)
  result.getPosition = proc(x, y: var int) =
    requireLive(w)
    var xx, yy: cint
    gtk_window_get_position(w.window, addr xx, addr yy)
    x = int(xx)
    y = int(yy)
  result.setAppearance = proc(dark: bool) =
    ## GTK3 has no per-window dark switch; this changes the application-wide
    ## prefer-dark setting. The system theme still decides when unset.
    let settings = gtk_settings_get_default()
    if settings != nil:
      g_object_set(settings, "gtk-application-prefer-dark-theme".cstring,
                   cint(dark), nil)
  result.setResizable = proc(enabled: bool) =
    requireLive(w)
    gtk_window_set_resizable(w.window, cint(enabled))
  result.setAlwaysOnTop = proc(always: bool) =
    requireLive(w)
    gtk_window_set_keep_above(w.window, cint(always))
  result.setCursor = proc(cursor: CursorShape) =
    if w == nil or w.closed or w.drawing == nil:
      return
    if gdk_window_set_cursor == nil or gdk_cursor_new_from_name == nil:
      return
    let gdkWin = gtk_widget_get_window(w.drawing)
    let display = gdk_display_get_default()
    if gdkWin == nil or display == nil:
      return
    let name =
      case cursor
      of csDefault: "default"
      of csPointer: "pointer"
      of csText: "text"
      of csMove: "move"
      of csEwResize: "ew-resize"
      of csNsResize: "ns-resize"
    let cur = gdk_cursor_new_from_name(display, name.cstring)
    gdk_window_set_cursor(gdkWin, cur)
    if cur != nil:
      g_object_unref(cur)
  result.popupMenu = proc(pm: PlatformMenu, h: MenuHandler, x, y: int) =
    requireLive(w)
    popupWindowMenu(w, pm, h)
  result.loadHTML = proc(html: string, baseURL: string) =
    let view = requireWebView(w)
    if baseURL.len > 0:
      webkit_web_view_load_html(view, html.cstring, baseURL.cstring)
    else:
      webkit_web_view_load_html(view, html.cstring, nil)
  result.loadURL = proc(url: string) =
    webkit_web_view_load_uri(requireWebView(w), url.cstring)
  result.eval = proc(js: string) =
    let view = requireWebView(w)
    webkit_web_view_evaluate_javascript(view, js.cstring, int64(js.len),
                                        nil, nil, nil,
                                        cast[GAsyncReadyCallback](onEvalDone),
                                        view)
  result.evalWithResult = proc(js: string, cb: PlatformEvalCallback) =
    if w == nil or w.closed or w.window == nil:
      if cb != nil: cb("", "Window closed")
      return
    if not w.usesWebView or w.webview == nil:
      if cb != nil: cb("", "Window has no web page")
      return
    evalLinuxWebView(w, js, cb)
  result.requestFrame = proc() =
    if w == nil or w.closed:
      return
    if w.drawing != nil:
      gtk_widget_queue_draw(w.drawing)
    elif w.webview != nil:
      gtk_widget_queue_draw(w.webview)
  result.startAnimation = proc(fps: int) =
    requireLive(w)
    if w.animationSource != 0:
      discard g_source_remove(w.animationSource)
      w.animationSource = 0
    let rate = max(1, fps)
    let interval = cuint(max(1, 1000 div rate))
    w.lastFrame = frameNow()
    w.animating = true
    w.animationSource = g_timeout_add(interval,
      cast[GTimeoutFunc](onAnimationTick), cast[pointer](w))
    if w.animationSource == 0:
      w.animating = false
      raise newException(BackendError, "Cannot start the GTK animation timer")
  result.stopAnimation = proc() =
    if w != nil and w.animationSource != 0:
      discard g_source_remove(w.animationSource)
      w.animationSource = 0
    if w != nil:
      w.animating = false
  result.testClick = proc(x, y: float32) =
    requireLive(w)
    let surface = w.handler.surface
    if surface.mouseDown != nil:
      surface.mouseDown(x, y, 1)
    if surface.mouseUp != nil:
      surface.mouseUp(x, y)
    if w.drawing != nil:
      gtk_widget_queue_draw(w.drawing)
  result.testKey = proc(keyCode: int) =
    requireLive(w)
    let key = keyNameForTest(keyCode)
    if key.len > 0 and w.handler.surface.keyDown != nil:
      w.handler.surface.keyDown(key, 0)
  result.testKeyText = proc(text: string) =
    requireLive(w)
    if w.handler.surface.insertText != nil:
      w.handler.surface.insertText(text, NoTextRange)
  result.testKeyMods = proc(keyCode: int, modifiers: uint32) =
    requireLive(w)
    let key = keyNameForTest(keyCode)
    if key.len > 0 and w.handler.surface.keyDown != nil:
      w.handler.surface.keyDown(key, modifiers)
  result.testMenuKey = proc(keyCode: int, modifiers: uint32) =
    requireLive(w)
    testMenuKey(w, keyCode, modifiers)
  result.destroy = proc() =
    if w != nil and not w.closed and w.window != nil:
      gtk_widget_destroy(w.window)
