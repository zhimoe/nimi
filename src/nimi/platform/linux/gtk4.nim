## GTK4 Scene host. Use in a separate process from the legacy GTK3 backend.
import std/[dynlib, tables, unicode]
import ./ffi_core
import ../[contract, unsupported]
import ../../scene/scene
import ../../render/cairo

type
  Tick = proc(widget, clock, data: pointer): cint {.cdecl.}
  TextRead = ref object
    done: bool
    value: string
  Draw = proc(area, cr: pointer, w, h: cint, data: pointer) {.cdecl.}
  SceneWindow* = ref object
    window, area, view, manager: pointer
    handler: WindowHandler
    messageId: culong
    onMessage*: proc(message: string)
    scene*: Scene
    frames*: int
    tickId: cuint
    lastTick, interval: int64
    closed*: bool
    onKey*: proc(key: uint32): bool
    onPress*: proc(x, y: float64)

var
  callbackFailure: ref CatchableError
  liveWindows: seq[SceneWindow]
  gtk4, web6, soup3: LibHandle
  gdk_keyval_to_unicode: proc(key: cuint): cuint {.cdecl.}
  gtk_event_controller_motion_new: proc(): pointer {.cdecl.}
  gtk_widget_add_tick_callback: proc(widget: pointer, fn: Tick, data, notify: pointer): cuint {.cdecl.}
  gtk_widget_remove_tick_callback: proc(widget: pointer, id: cuint) {.cdecl.}
  gdk_frame_clock_get_frame_time: proc(clock: pointer): int64 {.cdecl.}
  gdk_display_get_default: proc(): pointer {.cdecl.}
  gdk_display_get_clipboard: proc(display: pointer): pointer {.cdecl.}
  gdk_clipboard_set_text: proc(board: pointer, text: cstring) {.cdecl.}
  gdk_clipboard_set_content: proc(board, provider: pointer): cint {.cdecl.}
  gdk_clipboard_read_text_async: proc(board, cancel: pointer, fn: GAsyncReadyCallback, data: pointer) {.cdecl.}
  gdk_clipboard_read_text_finish: proc(board, res: pointer, error: ptr pointer): cstring {.cdecl.}
  g_main_context_find_source_by_id: proc(ctx: pointer, id: cuint): pointer {.cdecl.}
  gtk_init_check: proc(): cint {.cdecl.}
  gtk_check_version: proc(major, minor, micro: cuint): cstring {.cdecl.}
  gtk_window_new, gtk_drawing_area_new, gtk_event_controller_key_new,
    gtk_gesture_click_new: proc(): pointer {.cdecl.}
  gtk_window_set_resizable, gtk_widget_set_visible: proc(widget: pointer, value: cint) {.cdecl.}
  gtk_widget_get_visible, gtk_window_is_active: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_set_cursor_from_name: proc(widget: pointer, name: cstring) {.cdecl.}
  gtk_window_set_title: proc(win: pointer, title: cstring) {.cdecl.}
  gtk_window_set_default_size: proc(win: pointer, w, h: cint) {.cdecl.}
  gtk_window_set_child, gtk_widget_add_controller: proc(widget, child: pointer) {.cdecl.}
  gtk_drawing_area_set_draw_func: proc(area: pointer, fn: Draw, data, destroy: pointer) {.cdecl.}
  gtk_window_present, gtk_window_destroy, gtk_widget_queue_draw: proc(widget: pointer) {.cdecl.}
  webkit_web_view_get_user_content_manager: proc(view: pointer): pointer {.cdecl.}
  webkit_user_content_manager_register_script_message_handler:
    proc(manager: pointer, name, world: cstring): cint {.cdecl.}
  webkit_web_view_evaluate_javascript: proc(view: pointer, script: cstring,
    length: int, world, uri: cstring, cancel, callback, data: pointer) {.cdecl.}
  jsc_value_to_string: proc(value: pointer): cstring {.cdecl.}
  g_signal_handler_disconnect: proc(obj: pointer, id: culong) {.cdecl.}
  webkit_web_view_new: proc(): pointer {.cdecl.}
  webkit_web_view_load_html: proc(view: pointer, html, base: cstring) {.cdecl.}
  soup_message_new: proc(verb, uri: cstring): pointer {.cdecl.}

proc requireLibrary*(name: string): LibHandle =
  result = loadLib(name)
  if result == nil:
    raise newException(BackendError, "Linux backend: cannot load " & name)

proc initGtk4*() =
  if gtk4 != nil: return
  if gtkLib.handle != nil:
    raise newException(BackendError, "GTK3 already loaded")
  ensureCore()
  let lib = requireLibrary("libgtk-4.so.1")
  try:
    bindAll(lib, gdk_keyval_to_unicode, gtk_event_controller_motion_new, gtk_check_version, gtk_init_check)
    let err = gtk_check_version(4, 14, 0)
    if err != nil:
      raise newException(BackendError, "GTK >= 4.14 required: " & $err)
    bindAll(lib, gtk_widget_add_tick_callback, gtk_widget_remove_tick_callback,
      gdk_frame_clock_get_frame_time, gdk_display_get_default, gdk_display_get_clipboard,
      gdk_clipboard_set_text, gdk_clipboard_set_content, gdk_clipboard_read_text_async,
      gdk_clipboard_read_text_finish)
    bindAll(lib, gtk_window_set_resizable, gtk_widget_set_visible, gtk_widget_get_visible,
      gtk_window_is_active, gtk_widget_set_cursor_from_name, gtk_window_new, gtk_drawing_area_new, gtk_event_controller_key_new,
      gtk_gesture_click_new, gtk_window_set_title, gtk_window_set_default_size,
      gtk_window_set_child, gtk_widget_add_controller, gtk_drawing_area_set_draw_func,
      gtk_window_present, gtk_window_destroy, gtk_widget_queue_draw)
    bindAll(glibLib.handle, g_main_context_iteration, g_idle_add, g_timeout_add, g_source_remove,
      g_main_context_find_source_by_id)
    bindAll(gobjectLib.handle, g_signal_connect_data, g_signal_handler_disconnect)
    if gtk_init_check() == 0:
      raise newException(BackendError, "GTK4: cannot open display")
    gtk4 = lib
    gtk4Loaded = true
  except:
    unloadLib(lib)
    raise

proc webLoaded*(): bool = web6 != nil

proc initWeb6() =
  if webLoaded(): return
  if soup3 == nil:
    soup3 = requireLibrary("libsoup-3.0.so.0")
  bindAll(soup3, soup_message_new)
  let lib = requireLibrary("libwebkitgtk-6.0.so.4")
  try:
    bindAll(lib, webkit_web_view_new, webkit_web_view_load_html,
      webkit_web_view_get_user_content_manager, webkit_web_view_evaluate_javascript,
      webkit_user_content_manager_register_script_message_handler, jsc_value_to_string)
    web6 = lib
  except:
    unloadLib(lib)
    raise

proc connect(obj: pointer, name: cstring, fn: pointer, w: SceneWindow) =
  discard g_signal_connect_data(obj, name, fn, cast[pointer](w), nil, 0)

template guarded(body: untyped) =
  ## Keep Nim exceptions inside the callback until GLib finishes dispatching.
  try:
    body
  except CatchableError as error:
    if callbackFailure == nil: callbackFailure = error

proc paint(area, cr: pointer, width, height: cint, data: pointer) {.cdecl.} =
  guarded:
    let w = cast[SceneWindow](data)
    w.scene.width = width.float32
    w.scene.height = height.float32
    if w.handler.surface.draw != nil:
      w.handler.surface.draw(cr, width.float32, height.float32)
    else:
      drawScene(cr, w.scene)
    inc w.frames

include ./keyboard

proc motion(controller: pointer, x, y: cdouble, data: pointer) {.cdecl.} =
  guarded:
    let h = cast[SceneWindow](data).handler.surface
    if h.mouseMoved != nil: h.mouseMoved(x.float32, y.float32)

proc leave(controller, data: pointer) {.cdecl.} =
  guarded:
    let h = cast[SceneWindow](data).handler.surface
    if h.mouseLeave != nil: h.mouseLeave()

proc keyReleased(controller: pointer, key, code, state: cuint, data: pointer) {.cdecl.} =
  guarded:
    let h = cast[SceneWindow](data).handler.surface
    if h.keyUp != nil: h.keyUp(keyName(key), modifiersFrom(state))

proc keyPressed(controller: pointer, key, code, state: cuint, data: pointer): cint {.cdecl.} =
  guarded:
    let w = cast[SceneWindow](data)
    if w.onKey != nil: return cint(w.onKey(key))
    let h = w.handler.surface
    let name = keyName(key)
    if name.len > 0 and h.keyDown != nil:
      h.keyDown(name, modifiersFrom(state))
      return 1

proc pressed(gesture: pointer, count: cint, x, y: cdouble, data: pointer) {.cdecl.} =
  guarded:
    let w = cast[SceneWindow](data)
    if w.onPress != nil: w.onPress(x, y)
    let h = w.handler.surface
    if h.mouseDownEx != nil: h.mouseDownEx(x.float32, y.float32, count, mbLeft, 0)
    elif h.mouseDown != nil: h.mouseDown(x.float32, y.float32, count)

proc released(gesture: pointer, count: cint, x, y: cdouble, data: pointer) {.cdecl.} =
  guarded:
    let h = cast[SceneWindow](data).handler.surface
    if h.mouseUpEx != nil: h.mouseUpEx(x.float32, y.float32, mbLeft, 0)
    elif h.mouseUp != nil: h.mouseUp(x.float32, y.float32)

proc close*(w: SceneWindow)

proc requestClose(win, data: pointer): cint {.cdecl.} =
  let w = cast[SceneWindow](data)
  let h = w.handler
  guarded:
    if h.shouldClose == nil or h.shouldClose(h.windowId): w.close()
  return 1

proc openScene*(title: string, scene: sink Scene): SceneWindow =
  initGtk4()
  result = SceneWindow(window: gtk_window_new(), area: gtk_drawing_area_new(), scene: scene)
  GC_ref(result)
  gtk_window_set_title(result.window, title.cstring)
  gtk_window_set_default_size(result.window, result.scene.width.cint, result.scene.height.cint)
  gtk_window_set_child(result.window, result.area)
  gtk_drawing_area_set_draw_func(result.area, paint, cast[pointer](result), nil)
  let keys = gtk_event_controller_key_new()
  let clicks = gtk_gesture_click_new()
  let moves = gtk_event_controller_motion_new()
  connect(moves, "motion", cast[pointer](motion), result)
  connect(moves, "leave", cast[pointer](leave), result)
  gtk_widget_add_controller(result.area, moves)
  connect(keys, "key-released", cast[pointer](keyReleased), result)
  connect(keys, "key-pressed", cast[pointer](keyPressed), result)
  connect(clicks, "released", cast[pointer](released), result)
  connect(clicks, "pressed", cast[pointer](pressed), result)
  connect(result.window, "close-request", cast[pointer](requestClose), result)
  gtk_widget_add_controller(result.window, keys)
  gtk_widget_add_controller(result.area, clicks)
  gtk_window_present(result.window)

proc redraw*(w: SceneWindow) =
  if not w.closed and w.area != nil: gtk_widget_queue_draw(w.area)

proc resize*(w: SceneWindow, width, height: int) =
  if not w.closed: gtk_window_set_default_size(w.window, width.cint, height.cint)

proc received(manager, value, data: pointer) {.cdecl.} =
  guarded:
    let w = cast[SceneWindow](data)
    if w.closed or w.onMessage == nil: return
    let raw = jsc_value_to_string(value)
    if raw != nil:
      defer: g_free(raw)
      w.onMessage($raw)

proc evaluate*(w: SceneWindow, script: string) =
  if w.closed or w.view == nil: return
  webkit_web_view_evaluate_javascript(w.view, script.cstring, script.len,
    nil, nil, nil, nil, nil)

proc stopTicks*(w: SceneWindow) =
  if w.tickId != 0:
    gtk_widget_remove_tick_callback(w.window, w.tickId)
    w.tickId = 0

proc tick(widget, clock, data: pointer): cint {.cdecl.} =
  let w = cast[SceneWindow](data)
  let now = gdk_frame_clock_get_frame_time(clock)
  let elapsed = now - w.lastTick
  if w.lastTick == 0 or elapsed + 500 >= w.interval:
    let dt = if w.lastTick == 0: w.interval else: elapsed
    w.lastTick = now
    let h = w.handler
    guarded:
      if h.frame != nil: h.frame(h.windowId, now.float64 / 1e6, dt.float64 / 1e6)
    w.redraw()
  return cint(not w.closed and w.tickId != 0)

proc startTicks*(w: SceneWindow, fps: int) =
  if w.closed: return
  w.stopTicks()
  w.interval = 1_000_000 div clamp(fps, 1, 240)
  w.lastTick = 0
  w.tickId = gtk_widget_add_tick_callback(w.window, tick, cast[pointer](w), nil)

proc showHtml*(w: SceneWindow, html: string) =
  ## For trusted local content only. Reuse the manager on subsequent loads.
  if w.closed: return
  initWeb6()
  if w.view == nil:
    w.view = webkit_web_view_new()
    w.area = nil
    gtk_window_set_child(w.window, w.view)
    w.manager = webkit_web_view_get_user_content_manager(w.view)
    w.messageId = g_signal_connect_data(w.manager, "script-message-received::nimi",
      cast[pointer](received), cast[pointer](w), nil, 0)
    if webkit_user_content_manager_register_script_message_handler(w.manager, "nimi", nil) == 0:
      raise newException(BackendError, "WebKitGTK: cannot register nimi channel")
  webkit_web_view_load_html(w.view, html.cstring, nil)

proc postGtk4*(callback: GSourceFunc, data: pointer = nil) {.gcsafe.} =
  ## After initGtk4, queue a C callback from another thread. Return 0 to remove.
  {.cast(gcsafe).}:
    discard g_idle_add(callback, data)

proc dispatchGtk4*(wait = false): bool =
  result = g_main_context_iteration(nil, cint(wait)) != 0
  if callbackFailure != nil:
    let error = callbackFailure
    callbackFailure = nil
    raise error

proc close*(w: SceneWindow) =
  if w.window != nil:
    w.stopTicks()
    w.closed = true
    if w.messageId != 0:
      g_signal_handler_disconnect(w.manager, w.messageId)
      w.messageId = 0
    w.onMessage = nil
    w.onPress = nil
    w.onKey = nil
    gtk_window_destroy(w.window)
    w.window = nil
    w.area = nil
    for i, item in liveWindows:
      if item == w:
        liveWindows.delete(i)
        break
    let handler = w.handler
    w.handler = WindowHandler()
    GC_unref(w)
    if handler.closed != nil: handler.closed(handler.windowId)

var
  owner: int
  appHandler: AppHandler
  quitting, running: bool

proc dispatchIdle(data: pointer): cint {.cdecl.} =
  guarded:
    if appHandler.dispatch != nil: appHandler.dispatch()

proc wakeLinuxMain*() {.gcsafe.} =
  if g_idle_add != nil: postGtk4(dispatchIdle)

proc requireOwner() =
  if owner == 0 or owner != getThreadId():
    raise newException(BackendError, "GTK4 requires the initializing thread")

proc createWindow(opts: PlatformWindowOptions, h: WindowHandler): NativeWindow =
  requireOwner()
  if not opts.content:
    raise newException(UnsupportedBackendError, "nimiGtk4 currently supports native content only")
  let w = openScene(opts.title, Scene(width: opts.width.float32, height: opts.height.float32))
  w.handler = h
  liveWindows.add w
  gtk_window_set_resizable(w.window, cint(opts.resizable))
  result = newUnsupportedNativeWindow("linux/gtk4")
  result.id = h.windowId
  result.startAnimation = proc(fps: int) = w.startTicks(fps)
  result.stopAnimation = proc() = w.stopTicks()
  result.requestFrame = proc() = w.redraw()
  result.close = proc() =
    if not w.closed and (h.shouldClose == nil or h.shouldClose(h.windowId)):
      w.close()
  result.destroy = proc() = w.close()
  result.setTitle = proc(title: string) =
    if not w.closed: gtk_window_set_title(w.window, title.cstring)
  result.setSize = proc(width, height: int) = w.resize(width, height)
  result.getSize = proc(width, height: var int) =
    width = w.scene.width.int
    height = w.scene.height.int
  result.setResizable = proc(value: bool) =
    if not w.closed: gtk_window_set_resizable(w.window, cint(value))
  result.show = proc() =
    if not w.closed: gtk_window_present(w.window)
  result.focus = result.show
  result.hide = proc() =
    if not w.closed: gtk_widget_set_visible(w.window, 0)
  result.isVisible = proc(): bool = not w.closed and gtk_widget_get_visible(w.window) != 0
  result.isFocused = proc(): bool = not w.closed and gtk_window_is_active(w.window) != 0
  result.setCursor = proc(shape: CursorShape) =
    const names = ["default", "pointer", "text", "move", "ew-resize", "ns-resize"]
    if not w.closed: gtk_widget_set_cursor_from_name(w.window, names[ord(shape)].cstring)

proc clipboardHandle(): pointer =
  gdk_display_get_clipboard(gdk_display_get_default())

proc textReady(board, res, data: pointer) {.cdecl.} =
  let read = cast[TextRead](data)
  let raw = gdk_clipboard_read_text_finish(board, res, nil)
  if raw != nil:
    read.value = $raw
    g_free(raw)
  read.done = true
  GC_unref(read)

proc readTimeout(data: pointer): cint {.cdecl.} =
  cast[TextRead](data).done = true

proc gtk4Clipboard*(): Clipboard =
  result = newUnsupportedClipboard("linux/gtk4")
  result.writeText = proc(text: string) =
    initGtk4()
    gdk_clipboard_set_text(clipboardHandle(), text.cstring)
  result.clear = proc() =
    initGtk4()
    discard gdk_clipboard_set_content(clipboardHandle(), nil)
  result.readText = proc(): string =
    initGtk4()
    let read = TextRead()
    GC_ref(read)
    gdk_clipboard_read_text_async(clipboardHandle(), nil, textReady, cast[pointer](read))
    let timer = g_timeout_add(3000, readTimeout, cast[pointer](read))
    try:
      while not read.done: discard dispatchGtk4(true)
    finally:
      if timer != 0:
        let source = g_main_context_find_source_by_id(nil, timer)
        if source != nil: discard g_source_remove(timer)
    read.value

proc newLinuxBackend*(): Backend =
  result = newUnsupportedBackend("linux/gtk4")
  result.clipboard = gtk4Clipboard()
  result.capabilities = proc(): set[PlatformCapability] = {pcNativeUI}
  result.init = proc(h: AppHandler, opts: AppOptions) =
    if owner != 0: raise newException(BackendError, "GTK4 backend already initialized")
    initGtk4()
    owner = getThreadId()
    appHandler = h
    quitting = false
  result.isMainThread = proc(): bool = owner == getThreadId()
  result.newWindow = createWindow
  result.wake = wakeLinuxMain
  result.signal = wakeLinuxMain
  result.step = proc() =
    requireOwner()
    discard dispatchGtk4()
  result.run = proc() =
    requireOwner()
    if running: raise newException(BackendError, "GTK4 loop already active")
    running = true
    defer: running = false
    if appHandler.ready != nil: appHandler.ready()
    while not quitting: discard dispatchGtk4(true)
  result.quit = proc() =
    requireOwner()
    quitting = true
  result.shutdown = proc() =
    if owner == 0: return
    requireOwner()
    quitting = true
    while liveWindows.len > 0: liveWindows[^1].close()
    appHandler = AppHandler()
    owner = 0
