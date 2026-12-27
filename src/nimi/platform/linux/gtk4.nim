## GTK4 + WebKitGTK 6.0 Linux backend (A0-A4).
## Native-only apps never load WebKitGTK 6.0 or libsoup 3.

when not defined(linux):
  {.error: "The Linux GTK4 backend requires Linux".}

when not defined(nimiCpuOnly): import ../../render/presenter
import std/[tables, unicode]
import ./[instance, shortcuts, nowplaying]
import ./[ffi_core, ffi_gtk4, gtk4_desktop, gtk4_webview, login, tray_sni]
import ../[contract, desktopdata, unsupported]
import ../../scene/scene
import ../../render/cairo

export requireLibrary, requireSymbol, verifyGtk4Version, initGtk4,
  webLoaded, tryWeb6, dmabufBuilderAvailable,
  gtk4Clipboard, gtk4Dialogs, gtk4MessageDialog, gtk4Screens, gtk4ThemeInfo,
  createSniTray, testSniTrayItem, sniHostAvailable, sniTrayRegistered

const
  GtkOrientationVertical = 1
  GtkEventControllerScrollBothAxes = 3'u32 # VERTICAL | HORIZONTAL
  GdkActionCopy = 1'u32
  GtkAccessiblePropertyLabel = 5

type
  SceneWindow* = ref object
    window*, box*, area*, view*, manager*, menuBar*, popup*, imeContext*: pointer
    when not defined(nimiCpuOnly):
      overlay, picture: pointer
    webHost*: Gtk4WebHost
    handler*: WindowHandler
    messageId: culong
    onMessage*: proc(message: string)
    scene*: Scene
    frames*: int
    tickId: cuint
    lastTick, interval: int64
    closed*: bool
    minimized*: bool
    consumeActivation, swallowed: bool
    lastX*, lastY*: float32
    menuActions*: seq[Gtk4MenuAction]
    onKey*: proc(key: uint32): bool
    onPress*: proc(x, y: float64)

var
  liveWindows: seq[SceneWindow]
  lastFocused: SceneWindow
  owner: int
  appHandler: AppHandler
  appName = "Nimi"
  quitting, running: bool
  currentMenu: PlatformMenu
  currentMenuHandler: MenuHandler

include ./keyboard

proc connect(obj: pointer, name: cstring, fn: pointer, w: SceneWindow) =
  discard g_signal_connect_data(obj, name, fn, cast[pointer](w), nil, 0)

# --- IME (A3) --------------------------------------------------------------

proc updateImeCursor(w: SceneWindow) =
  if w == nil or w.imeContext == nil or w.closed: return
  let surface = w.handler.surface
  if surface.caretRect == nil: return
  let caret = surface.caretRect()
  var area = GdkRectangle(
    x: cint(caret.x), y: cint(caret.y),
    width: cint(max(1.0'f32, caret.w)),
    height: cint(max(1.0'f32, caret.h)))
  gtk_im_context_set_cursor_location(w.imeContext, addr area)

proc utf16Prefix(text: string, chars: int): int =
  var seen = 0
  for r in text.runes:
    if seen >= chars: break
    inc seen
    result += (if int(r) > 0xffff: 2 else: 1)

proc byteOffsetForUtf16(text: string, units: int): int =
  var seen = 0
  for r in text.runes:
    if seen >= units: break
    let code = int(r)
    seen += (if code > 0xffff: 2 else: 1)
    result += (if code < 0x80: 1 elif code < 0x800: 2
               elif code < 0x10000: 3 else: 4)
  min(result, text.len)

proc onImeCommit(ctx: pointer, text: cstring, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w == nil or w.closed or text == nil: return
    if w.handler.surface.insertText != nil:
      w.handler.surface.insertText($text, NoTextRange)
    updateImeCursor(w)

proc onImePreeditChanged(ctx, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w == nil or w.closed: return
    var text: cstring = nil
    var cursor: cint = 0
    gtk_im_context_get_preedit_string(ctx, addr text, cast[ptr pointer](nil), addr cursor)
    if text == nil: return
    let preedit = $text
    g_free(text)
    let surface = w.handler.surface
    if preedit.len == 0:
      if surface.unmarkText != nil: surface.unmarkText()
    elif surface.setMarkedText != nil:
      surface.setMarkedText(preedit,
        TextRange(location: utf16Prefix(preedit, int(cursor)), length: 0),
        NoTextRange)
    updateImeCursor(w)

proc onImePreeditEnd(ctx, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w == nil or w.closed: return
    if w.handler.surface.unmarkText != nil:
      w.handler.surface.unmarkText()

proc onImeRetrieveSurrounding(ctx, data: pointer): cint {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w == nil or w.closed or gtk_im_context_set_surrounding_with_selection == nil:
      return 0
    let surface = w.handler.surface
    if surface.textInputActive != nil and not surface.textInputActive(): return 0
    if surface.textLength == nil or surface.attributedSubstring == nil: return 0
    let length = surface.textLength()
    if length <= 0 or length > 65535: return 0
    let text = surface.attributedSubstring(TextRange(location: 0, length: length))
    if text.len == 0: return 0
    var caretUnits = length
    if surface.selectedRange != nil:
      caretUnits = max(0, min(surface.selectedRange().location, length))
    let caretBytes = byteOffsetForUtf16(text, caretUnits)
    gtk_im_context_set_surrounding_with_selection(ctx, text.cstring,
      cint(text.len), cint(caretBytes), cint(caretBytes))
    return 1
  0

proc deleteSurrounding*(h: SurfaceHandler, offset, nChars: int): bool =
  if nChars <= 0 or h.selectedRange == nil or h.textLength == nil or
      h.attributedSubstring == nil or h.insertText == nil: return false
  if h.textInputActive != nil and not h.textInputActive(): return false
  let length = h.textLength()
  let caret = h.selectedRange().location
  if length <= 0 or caret < 0 or caret > length: return false
  let text = h.attributedSubstring(TextRange(location: 0, length: length))
  let index = runeLen(text[0 ..< byteOffsetForUtf16(text, caret)])
  let start = index + offset
  if start < 0 or start + nChars > runeLen(text): return false
  let first = utf16Prefix(text, start)
  h.insertText("", TextRange(location: first, length: utf16Prefix(text, start+nChars) - first))
  true

proc onImeDeleteSurrounding(ctx: pointer, offset, nChars: cint, data: pointer): cint {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w != nil and not w.closed:
      return cint(deleteSurrounding(w.handler.surface, offset, nChars))
  0

proc onFocusEnter(ctrl, data: pointer) {.cdecl.} =
  let w = cast[SceneWindow](data)
  if w != nil and not w.closed and w.imeContext != nil:
    gtk_im_context_focus_in(w.imeContext)

proc onFocusLeave(ctrl, data: pointer) {.cdecl.} =
  let w = cast[SceneWindow](data)
  if w != nil and not w.closed and w.imeContext != nil:
    gtk_im_context_focus_out(w.imeContext)

proc attachIme(w: SceneWindow, keysCtrl: pointer) =
  let ctx = gtk_im_multicontext_new()
  if ctx == nil: return
  w.imeContext = ctx
  gtk_im_context_set_client_widget(ctx, w.area)
  gtk_im_context_set_use_preedit(ctx, 1)
  gtk_event_controller_key_set_im_context(keysCtrl, ctx)
  connect(ctx, "commit", cast[pointer](onImeCommit), w)
  connect(ctx, "preedit-changed", cast[pointer](onImePreeditChanged), w)
  connect(ctx, "preedit-end", cast[pointer](onImePreeditEnd), w)
  connect(ctx, "retrieve-surrounding", cast[pointer](onImeRetrieveSurrounding), w)
  connect(ctx, "delete-surrounding", cast[pointer](onImeDeleteSurrounding), w)
  let focus = gtk_event_controller_focus_new()
  connect(focus, "enter", cast[pointer](onFocusEnter), w)
  connect(focus, "leave", cast[pointer](onFocusLeave), w)
  gtk_widget_add_controller(w.area, focus)

# --- Drag-and-Drop (A3) ----------------------------------------------------

proc onDropValue(target, value: pointer, x, y: cdouble, data: pointer): cint {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w == nil or w.closed or value == nil or w.handler.drop == nil: return 0
    var drop: DropData
    let fileList = g_value_get_boxed(value)
    if fileList != nil:
      let files = gdk_file_list_get_files(fileList)
      var item = files
      var guard = 0
      while item != nil and guard < 10000:
        inc guard
        if item.data != nil:
          let p = g_file_get_path(item.data)
          if p != nil:
            drop.files.add $p
            g_free(p)
        item = item.next
      if files != nil: g_slist_free(files)
    else:
      let s = g_value_get_string(value)
      if s != nil:
        drop.text = $s
        drop.addDropUri(drop.text)
    if drop.files.len > 0 or drop.urls.len > 0 or drop.text.len > 0:
      return cint(w.handler.drop(drop))
  0

proc attachDropTarget(w: SceneWindow, widget: pointer) =
  let target = gtk_drop_target_new(GTypeString, GdkActionCopy)
  if target == nil: return
  var types = [gdk_file_list_get_type(), GTypeString]
  gtk_drop_target_set_gtypes(target, addr types[0], csize_t(types.len))
  connect(target, "drop", cast[pointer](onDropValue), w)
  gtk_widget_add_controller(widget, target)

# --- Drawing & Input Controllers (A1) --------------------------------------

proc paint(area, cr: pointer, width, height: cint, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    w.scene.width = width.float32
    w.scene.height = height.float32
    if w.handler.surface.draw != nil:
      template draw() = w.handler.surface.draw(cr, width.float32, height.float32)
      when not defined(nimiCpuOnly):
        withDestination(w.picture, cr, gtk_widget_get_scale_factor(area)): draw()
      else: draw()
    else:
      drawScene(cr, w.scene)
    updateImeCursor(w)
    inc w.frames

proc motion(controller: pointer, x, y: cdouble, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    w.lastX = x.float32
    w.lastY = y.float32
    let h = w.handler.surface
    if h.mouseMoved != nil: h.mouseMoved(x.float32, y.float32)

proc leave(controller, data: pointer) {.cdecl.} =
  guardedGtk4:
    let h = cast[SceneWindow](data).handler.surface
    if h.mouseLeave != nil: h.mouseLeave()

proc onScroll(controller: pointer, dx, dy: cdouble, data: pointer): cint {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w == nil or w.closed: return 0
    let state = gtk_event_controller_get_current_event_state(controller)
    let shift = (state and GdkShiftMask) != 0
    let sdx = float32(dx * 40.0)
    let sdy = float32(dy * 40.0)
    let h = w.handler.surface
    if sdx != 0 and h.scrollHorizontal != nil:
      discard h.scrollHorizontal(w.lastX, w.lastY, sdx)
      return 1
    if sdy != 0 and shift and h.scrollHorizontal != nil:
      if h.scrollHorizontal(w.lastX, w.lastY, sdy):
        return 1
    if sdy != 0 and h.scroll != nil:
      h.scroll(w.lastX, w.lastY, sdy)
      return 1
  0

proc gdkButtonMap(btn: cuint): tuple[ok: bool, button: MouseButton] =
  case btn
  of 1: (true, mbLeft)
  of 2: (true, mbMiddle)
  of 3: (true, mbRight)
  else: (false, mbLeft)

proc keyReleased(controller: pointer, key, code, state: cuint, data: pointer) {.cdecl.} =
  guardedGtk4:
    let h = cast[SceneWindow](data).handler.surface
    let name = keyName(key)
    if name.len > 0 and h.keyUp != nil: h.keyUp(name, modifiersFrom(state))

proc keyPressed(controller: pointer, key, code, state: cuint, data: pointer): cint {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w.onKey != nil: return cint(w.onKey(key))
    let h = w.handler.surface
    let name = keyName(key)
    if name.len > 0 and h.keyDown != nil:
      h.keyDown(name, modifiersFrom(state))
      return 1

proc pressed(gesture: pointer, count: cint, x, y: cdouble, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    w.lastX = x.float32
    w.lastY = y.float32
    w.swallowed = w.consumeActivation and gtk_window_is_active(w.window) == 0
    if w.swallowed:
      gtk_window_present(w.window)
      return
    if w.area != nil: discard gtk_widget_grab_focus(w.area)
    if w.onPress != nil: w.onPress(x, y)
    let rawBtn = gtk_gesture_single_get_current_button(gesture)
    let mapped = gdkButtonMap(if rawBtn == 0: 1'u32 else: rawBtn)
    if not mapped.ok: return
    let mods = modifiersFrom(gtk_event_controller_get_current_event_state(gesture))
    let h = w.handler.surface
    if h.mouseDownEx != nil: h.mouseDownEx(x.float32, y.float32, int(count), mapped.button, mods)
    elif mapped.button == mbLeft and h.mouseDown != nil: h.mouseDown(x.float32, y.float32, int(count))
    updateImeCursor(w)

proc released(gesture: pointer, count: cint, x, y: cdouble, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w.swallowed:
      w.swallowed = false
      return
    let rawBtn = gtk_gesture_single_get_current_button(gesture)
    let mapped = gdkButtonMap(if rawBtn == 0: 1'u32 else: rawBtn)
    if not mapped.ok: return
    let mods = modifiersFrom(gtk_event_controller_get_current_event_state(gesture))
    let h = w.handler.surface
    if h.mouseUpEx != nil: h.mouseUpEx(x.float32, y.float32, mapped.button, mods)
    elif mapped.button == mbLeft and h.mouseUp != nil: h.mouseUp(x.float32, y.float32)
    updateImeCursor(w)

proc onActiveChanged(win, pspec, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w == nil or w.closed: return
    if gtk_window_is_active(win) != 0:
      lastFocused = w
      w.minimized = false
      if w.handler.focused != nil: w.handler.focused(w.handler.windowId)
    else:
      if w.handler.blurred != nil: w.handler.blurred(w.handler.windowId)

proc close*(w: SceneWindow)

proc requestClose(win, data: pointer): cint {.cdecl.} =
  let w = cast[SceneWindow](data)
  let h = w.handler
  guardedGtk4:
    if h.shouldClose == nil or h.shouldClose(h.windowId): w.close()
  return 1

# --- Window Menus & Roles (A3) ---------------------------------------------

proc invokeRole(target: SceneWindow, role: string) =
  let w = if target != nil and not target.closed: target else: lastFocused
  case role
  of "quit":
    if appHandler.quitRequested != nil and not appHandler.quitRequested():
      return
    quitting = true
  of "close":
    if w != nil and not w.closed:
      if w.handler.shouldClose == nil or w.handler.shouldClose(w.handler.windowId):
        w.close()
  of "minimize":
    if w != nil and not w.closed:
      w.minimized = true
      gtk_window_minimize(w.window)
  of "zoom":
    if w != nil and not w.closed:
      if gtk_window_is_maximized(w.window) != 0: gtk_window_unmaximize(w.window)
      else: gtk_window_maximize(w.window)
  of "fullscreen":
    if w != nil and not w.closed:
      if gtk_window_is_fullscreen(w.window) != 0: gtk_window_unfullscreen(w.window)
      else: gtk_window_fullscreen(w.window)
  of "hide":
    if w != nil and not w.closed: gtk_widget_set_visible(w.window, 0)
  of "hideOthers":
    for item in liveWindows:
      if item != w and not item.closed: gtk_widget_set_visible(item.window, 0)
  of "showAll", "bringAllToFront":
    for item in liveWindows:
      if not item.closed: gtk_window_present(item.window)
    if w != nil and not w.closed: gtk_window_present(w.window)
  of "about":
    let parent = if w != nil and not w.closed: w.window else: nil
    discard gtk4MessageDialog(parent, "About", appName & "\n\nBuilt with Nimi", @["OK"])
  of "undo":
    if w != nil and w.handler.surface.undo != nil: w.handler.surface.undo()
  of "redo":
    if w != nil and w.handler.surface.redo != nil: w.handler.surface.redo()
  of "cut":
    if w != nil and w.handler.surface.cut != nil: w.handler.surface.cut()
  of "copy":
    if w != nil and w.handler.surface.copy != nil: w.handler.surface.copy()
  of "paste":
    if w != nil and w.handler.surface.paste != nil: w.handler.surface.paste()
  of "selectAll":
    if w != nil and w.handler.surface.selectAll != nil: w.handler.surface.selectAll()
  of "delete":
    if w != nil and w.handler.surface.keyDown != nil: w.handler.surface.keyDown("delete", 0)
  else:
    discard

proc installWindowMenu(w: SceneWindow) =
  if w == nil or w.closed or w.box == nil: return
  if w.menuBar != nil:
    gtk_box_remove(w.box, w.menuBar)
    w.menuBar = nil
  w.menuActions.setLen(0)
  gtk_widget_insert_action_group(w.window, "win", nil)
  if currentMenu.items.len == 0: return
  let captured = w
  let (model, group) = buildGtk4MenuModel(currentMenu, "win", currentMenuHandler,
    proc(role: string) = invokeRole(captured, role), w.menuActions)
  gtk_widget_insert_action_group(w.window, "win", group)
  let bar = gtk_popover_menu_bar_new_from_model(model)
  g_object_unref(model)
  g_object_unref(group)
  if bar != nil:
    gtk_box_prepend(w.box, bar)
    w.menuBar = bar

# --- Public SceneWindow API ------------------------------------------------

proc openScene*(title: string, scene: sink Scene): SceneWindow =
  initGtk4()
  result = SceneWindow(
    window: gtk_window_new(),
    box: gtk_box_new(GtkOrientationVertical, 0),
    area: gtk_drawing_area_new(),
    scene: scene)
  GC_ref(result)
  gtk_window_set_title(result.window, title.cstring)
  gtk_window_set_default_size(result.window, result.scene.width.cint, result.scene.height.cint)
  gtk_widget_set_hexpand(result.area, 1)
  gtk_widget_set_vexpand(result.area, 1)
  gtk_widget_set_focusable(result.area, 1)
  if gtk_accessible_update_property != nil:
    let a11yLabel = if title.len > 0: title else: "Nimi Canvas"
    gtk_accessible_update_property(result.area, GtkAccessiblePropertyLabel,
                                   a11yLabel.cstring, cint(-1))
  when not defined(nimiCpuOnly):
    result.overlay = gtk_overlay_new()
    result.picture = gtk_picture_new()
    gtk_widget_set_can_target(result.picture, 0)
    gtk_picture_set_content_fit(result.picture, 0) # GTK_CONTENT_FIT_FILL
    gtk_overlay_set_child(result.overlay, result.area)
    gtk_overlay_add_overlay(result.overlay, result.picture)
    gtk_box_append(result.box, result.overlay)
  else:
    gtk_box_append(result.box, result.area)
  gtk_window_set_child(result.window, result.box)
  gtk_drawing_area_set_draw_func(result.area, paint, cast[pointer](result), nil)

  let keys = gtk_event_controller_key_new()
  let clicks = gtk_gesture_click_new()
  gtk_gesture_single_set_button(clicks, 0) # Accept left, middle, right buttons.
  let moves = gtk_event_controller_motion_new()
  let scroll = gtk_event_controller_scroll_new(GtkEventControllerScrollBothAxes)
  connect(moves, "motion", cast[pointer](motion), result)
  connect(moves, "leave", cast[pointer](leave), result)
  connect(scroll, "scroll", cast[pointer](onScroll), result)
  connect(keys, "key-released", cast[pointer](keyReleased), result)
  connect(keys, "key-pressed", cast[pointer](keyPressed), result)
  connect(clicks, "released", cast[pointer](released), result)
  connect(clicks, "pressed", cast[pointer](pressed), result)
  connect(result.window, "close-request", cast[pointer](requestClose), result)
  connect(result.window, "notify::is-active", cast[pointer](onActiveChanged), result)
  gtk_widget_add_controller(result.area, moves)
  gtk_widget_add_controller(result.area, scroll)
  gtk_widget_add_controller(result.area, clicks)
  gtk_widget_add_controller(result.window, keys)
  attachIme(result, keys)
  gtk_window_present(result.window)

proc redraw*(w: SceneWindow) =
  if not w.closed and w.area != nil: gtk_widget_queue_draw(w.area)

proc resize*(w: SceneWindow, width, height: int) =
  if not w.closed: gtk_window_set_default_size(w.window, width.cint, height.cint)

proc scaleFactor*(w: SceneWindow): int =
  if w == nil or w.closed or w.window == nil: 1
  else: max(1, int(gtk_widget_get_scale_factor(w.window)))

proc received(manager, value, data: pointer) {.cdecl.} =
  guardedGtk4:
    let w = cast[SceneWindow](data)
    if w.closed or w.onMessage == nil: return
    let raw = jsc_value_to_string(value)
    if raw != nil:
      defer: g_free(raw)
      w.onMessage($raw)

proc evaluate*(w: SceneWindow, script: string) =
  if w.closed: return
  if w.webHost != nil:
    w.webHost.evalJs(script)
  elif w.view != nil:
    webkit_web_view_evaluate_javascript(w.view, script.cstring, int64(script.len),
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
    guardedGtk4:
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
  ## For trusted local test content only. Reuse the manager on subsequent loads.
  if w.closed: return
  initWeb6()
  if w.view == nil:
    w.view = webkit_web_view_new()
    gtk_widget_set_hexpand(w.view, 1)
    gtk_widget_set_vexpand(w.view, 1)
    if w.area != nil and w.box != nil:
      when not defined(nimiCpuOnly):
        presenter.detach(w.picture)
        w.picture = nil
        gtk_box_remove(w.box, w.overlay)
      else: gtk_box_remove(w.box, w.area)
      w.area = nil
      gtk_box_append(w.box, w.view)
    else:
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
  pumpGtk4(wait)

proc close*(w: SceneWindow) =
  if w.window != nil:
    w.stopTicks()
    w.closed = true
    cancelActiveGtk4Dialogs()
    if w.webHost != nil:
      destroyGtk4WebHost(w.webHost)
      w.webHost = nil
    if w.messageId != 0 and w.manager != nil:
      g_signal_handler_disconnect(w.manager, w.messageId)
      w.messageId = 0
    if w.imeContext != nil:
      gtk_im_context_set_client_widget(w.imeContext, nil)
      g_object_unref(w.imeContext)
      w.imeContext = nil
    if w.popup != nil:
      gtk_popover_popdown(w.popup)
      gtk_widget_unparent(w.popup)
      w.popup = nil
    w.onMessage = nil
    w.onPress = nil
    w.onKey = nil
    w.menuActions.setLen(0)
    when not defined(nimiCpuOnly):
      if w.picture != nil: presenter.detach(w.picture)
    gtk_window_destroy(w.window)
    w.window = nil
    w.box = nil
    w.area = nil
    w.view = nil
    w.menuBar = nil
    if lastFocused == w: lastFocused = nil
    for i, item in liveWindows:
      if item == w:
        liveWindows.delete(i)
        break
    let handler = w.handler
    w.handler = WindowHandler()
    GC_unref(w)
    if handler.closed != nil: handler.closed(handler.windowId)

# --- Backend Contract Assembly (A0-A4) -------------------------------------

proc dispatchIdle(data: pointer): cint {.cdecl.} =
  guardedGtk4:
    if appHandler.dispatch != nil: appHandler.dispatch()

proc wakeLinuxMain*() {.gcsafe.} =
  if g_idle_add != nil: postGtk4(dispatchIdle)

proc requireOwner() =
  if owner == 0 or owner != getThreadId():
    raise newException(BackendError, "GTK4 requires the initializing thread")

proc activeWindowPtr(): pointer =
  if lastFocused != nil and not lastFocused.closed: return lastFocused.window
  if liveWindows.len > 0 and not liveWindows[^1].closed: return liveWindows[^1].window
  nil

proc createWindow(opts: PlatformWindowOptions, h: WindowHandler): NativeWindow =
  requireOwner()
  let width = max(1, opts.width)
  let height = max(1, opts.height)
  var w: SceneWindow
  if opts.content:
    w = openScene(opts.title, Scene(width: width.float32, height: height.float32))
    w.handler = h
    w.consumeActivation = opts.consumeActivationClick
    if opts.acceptDrops:
      attachDropTarget(w, w.area)
  else:
    initGtk4()
    let webHost = createGtk4WebHost(opts, h)
    w = SceneWindow(
      window: gtk_window_new(),
      box: gtk_box_new(GtkOrientationVertical, 0),
      view: webHost.view,
      manager: webHost.manager,
      webHost: webHost,
      handler: h,
      scene: Scene(width: width.float32, height: height.float32))
    GC_ref(w)
    gtk_window_set_title(w.window, opts.title.cstring)
    gtk_window_set_default_size(w.window, width.cint, height.cint)
    gtk_box_append(w.box, webHost.view)
    gtk_window_set_child(w.window, w.box)
    connect(w.window, "close-request", cast[pointer](requestClose), w)
    connect(w.window, "notify::is-active", cast[pointer](onActiveChanged), w)
    if opts.acceptDrops:
      attachDropTarget(w, webHost.view)
    gtk_window_present(w.window)

  liveWindows.add w
  lastFocused = w
  gtk_window_set_resizable(w.window, cint(opts.resizable))
  installWindowMenu(w)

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
    if w.closed or w.window == nil:
      width = w.scene.width.int
      height = w.scene.height.int
    else:
      let cw = int(gtk_widget_get_width(w.window))
      let ch = int(gtk_widget_get_height(w.window))
      width = if cw > 0: cw else: w.scene.width.int
      height = if ch > 0: ch else: w.scene.height.int
  result.setResizable = proc(value: bool) =
    if not w.closed: gtk_window_set_resizable(w.window, cint(value))
  result.show = proc() =
    if not w.closed:
      w.minimized = false
      gtk_window_present(w.window)
  result.focus = result.show
  result.hide = proc() =
    if not w.closed: gtk_widget_set_visible(w.window, 0)
  result.minimize = proc() =
    if not w.closed:
      w.minimized = true
      gtk_window_minimize(w.window)
  result.deminimize = proc() =
    if not w.closed:
      w.minimized = false
      gtk_window_unminimize(w.window)
      gtk_window_present(w.window)
  result.zoom = proc() =
    if not w.closed:
      if gtk_window_is_maximized(w.window) != 0: gtk_window_unmaximize(w.window)
      else: gtk_window_maximize(w.window)
  result.toggleFullScreen = proc() =
    if not w.closed:
      if gtk_window_is_fullscreen(w.window) != 0: gtk_window_unfullscreen(w.window)
      else: gtk_window_fullscreen(w.window)
  result.isFullScreen = proc(): bool =
    not w.closed and gtk_window_is_fullscreen(w.window) != 0
  result.isMaximized = proc(): bool =
    not w.closed and gtk_window_is_maximized(w.window) != 0
  result.isMinimized = proc(): bool =
    not w.closed and w.minimized
  result.isVisible = proc(): bool =
    not w.closed and gtk_widget_get_visible(w.window) != 0
  result.isFocused = proc(): bool =
    not w.closed and gtk_window_is_active(w.window) != 0
  result.setAppearance = proc(dark: bool) =
    let settings = gtk_settings_get_default()
    if settings != nil:
      g_object_set(settings, "gtk-application-prefer-dark-theme".cstring, cint(dark), nil)
  result.setCursor = proc(shape: CursorShape) =
    const names = ["default", "pointer", "text", "move", "ew-resize", "ns-resize"]
    if not w.closed: gtk_widget_set_cursor_from_name(w.window, names[ord(shape)].cstring)
  result.popupMenu = proc(menu: PlatformMenu, mh: MenuHandler, x, y: int) =
    if w.closed or menu.items.len == 0: return
    if w.popup != nil:
      gtk_popover_popdown(w.popup)
      gtk_widget_unparent(w.popup)
      w.popup = nil
    var actions: seq[Gtk4MenuAction]
    let (model, group) = buildGtk4MenuModel(menu, "popup", mh,
      proc(role: string) = invokeRole(w, role), actions)
    w.menuActions.add actions
    let pop = gtk_popover_menu_new_from_model(model)
    g_object_unref(model)
    if pop != nil:
      gtk_widget_insert_action_group(pop, "popup", group)
      let parentWidget = if w.area != nil: w.area else: w.box
      gtk_widget_set_parent(pop, parentWidget)
      var rect = GdkRectangle(x: cint(x), y: cint(y), width: 1, height: 1)
      gtk_popover_set_pointing_to(pop, addr rect)
      gtk_popover_popup(pop)
      w.popup = pop
    g_object_unref(group)

  # WebView methods (A2)
  result.loadHTML = proc(html: string, baseURL: string) =
    if w.webHost != nil: w.webHost.loadHtml(html, baseURL)
  result.loadURL = proc(url: string) =
    if w.webHost != nil: w.webHost.loadUrl(url)
  result.eval = proc(js: string) =
    if w.webHost != nil: w.webHost.evalJs(js)
  result.evalWithResult = proc(js: string, cb: PlatformEvalCallback) =
    if w.webHost != nil: w.webHost.evalJsWithResult(js, cb)
    elif cb != nil: cb("", "Window has no web view")

  # Test hooks for headless verification
  result.testClick = proc(x, y: float32) =
    if w.closed: return
    let s = w.handler.surface
    if s.mouseDownEx != nil: s.mouseDownEx(x, y, 1, mbLeft, 0)
    elif s.mouseDown != nil: s.mouseDown(x, y, 1)
    if s.mouseUpEx != nil: s.mouseUpEx(x, y, mbLeft, 0)
    elif s.mouseUp != nil: s.mouseUp(x, y)
  result.testKey = proc(keyCode: int) =
    if w.closed: return
    let name = keyName(cuint(keyCode))
    if name.len > 0 and w.handler.surface.keyDown != nil:
      w.handler.surface.keyDown(name, 0)
  result.testKeyText = proc(text: string) =
    if w.closed: return
    if w.handler.surface.insertText != nil:
      w.handler.surface.insertText(text, NoTextRange)
    elif w.handler.surface.keyDown != nil:
      for r in text.runes:
        w.handler.surface.keyDown($r, 0)
  result.testKeyMods = proc(keyCode: int, modifiers: uint32) =
    if w.closed: return
    let name = keyName(cuint(keyCode))
    if name.len > 0 and w.handler.surface.keyDown != nil:
      w.handler.surface.keyDown(name, modifiers)
  result.testMenuKey = proc(keyCode: int, modifiers: uint32) =
    if not w.closed:
      discard matchGtk4MenuKey(w.menuActions, keyCode, modifiers)

proc newLinuxBackend*(): Backend =
  result = newUnsupportedBackend("linux/gtk4")
  result.clipboard = gtk4Clipboard()
  result.dialogs = gtk4Dialogs(activeWindowPtr)
  result.capabilities = proc(): set[PlatformCapability] =
    {pcNativeUI, pcWebView, pcCustomScheme, pcTray, pcNotification,
     pcSingleInstance, pcGlobalShortcut, pcNowPlaying, pcLoginItem, pcFileWatch, pcPopupMenu, pcClipboardHTML}
  installShortcutBackend(result)
  installNowPlayingBackend(result)
  result.cursorPosition = proc(): PlatformPoint =
    requireOwner()
    if not queryCursor(result) and lastFocused != nil:
      result = PlatformPoint(x: lastFocused.lastX, y: lastFocused.lastY)
  result.webViewAvailable = proc(): bool = tryWeb6()
  result.setOpenAtLogin = proc(enabled: bool) = login.setOpenAtLogin(enabled)
  result.openAtLogin = proc(): bool = login.openAtLogin()
  result.wasOpenedAtLogin = proc(): bool = login.wasOpenedAtLogin()
  result.init = proc(h: AppHandler, opts: AppOptions) =
    if owner != 0: raise newException(BackendError, "GTK4 backend already initialized")
    initGtk4()
    owner = getThreadId()
    appHandler = h
    appName = if opts.name.len > 0: opts.name else: "Nimi"
    shortcutOwner = owner
    mprisAppName = appName
    onRaise = proc() =
      let target = activeWindowPtr()
      if target != nil: gtk_window_present(target)
    discard initInstance(h)
    configuredLoginId = opts.identifier
    configuredLoginName = opts.name
    quitting = false
    initGtk4Notifications(appName)
    hookGtk4DesktopChanges()
  result.isMainThread = proc(): bool = owner == getThreadId()
  result.newWindow = createWindow
  result.setMenu = proc(menu: PlatformMenu, h: MenuHandler) =
    requireOwner()
    currentMenu = menu
    currentMenuHandler = h
    for w in liveWindows:
      installWindowMenu(w)
  result.newTray = proc(opts: PlatformTrayOptions): NativeTray =
    requireOwner()
    createSniTray(opts)
  result.notify = proc(n: PlatformNotification) =
    sendGtk4Notification(n)
  result.screens = proc(): seq[PlatformDisplay] = gtk4Screens()
  result.themeInfo = proc(): PlatformTheme = gtk4ThemeInfo()
  result.onDisplayChanged = proc(cb: proc()) = setGtk4DisplayHandler(cb)
  result.onThemeChanged = proc(cb: proc()) = setGtk4ThemeHandler(cb)
  result.watchFiles = proc(path: string, h: proc(e: PlatformFileEvent)): NativeFileWatcher =
    gtk4WatchFiles(path, h)
  result.getCookies = proc(cb: proc(cookies: seq[PlatformCookie])) =
    getGtk4Cookies(cb)
  result.clearCookies = proc(cb: proc()) =
    clearGtk4Cookies(cb)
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
    if isSecondaryInstance(): return
    if appHandler.ready != nil: appHandler.ready()
    if appHandler.openURL != nil:
      for url in initialURLs(): appHandler.openURL(url)
    while not quitting: discard dispatchGtk4(true)
  result.quit = proc() =
    requireOwner()
    quitting = true
  result.shutdown = proc() =
    if owner == 0: return
    requireOwner()
    quitting = true
    unregisterAllShortcuts()
    closeShortcutDisplay()
    shutdownNowPlaying()
    shutdownInstance()
    cancelActiveGtk4Dialogs()
    cancelGtk4PendingCookies()
    closeAllSniTrays()
    closeAllGtk4Watches()
    while liveWindows.len > 0: liveWindows[^1].close()
    shutdownGtk4Notifications()
    currentMenu = PlatformMenu()
    currentMenuHandler = MenuHandler()
    appHandler = AppHandler()
    owner = 0
