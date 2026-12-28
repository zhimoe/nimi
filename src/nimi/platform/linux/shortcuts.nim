## Global shortcuts through X11 XGrabKey. Wayland sessions have no portable
## global grab without the XDG desktop portal, so registration returns false
## there instead of failing at runtime.

import std/tables

import ../contract
import ./[ffi_glib, ffi_gtk4, gtk4_desktop]

const
  XKeyPress = 2
  XLockMask = 1'u32 shl 1
  XMod2Mask = 1'u32 shl 4
  GrabModeAsync = 1

type
  XKeyEvent {.bycopy.} = object
    kind: cint
    serial: culong
    sendEvent: cint
    display: pointer
    window, root, subwindow: culong
    time: culong
    x, y, xRoot, yRoot: cint
    state, keycode: cuint
    sameScreen: cint

  KeyIdentity = tuple[keycode: cuint, modifiers: cuint]
  GrabInfo = object
    keycode: cint
    modifiers: cuint

var
  callbacks: Table[KeyIdentity, proc() {.closure.}]
  grabs: Table[string, GrabInfo]
  source: cuint
  x11ErrorOccurred = false
  display: pointer
  shortcutOwner*: int
  xType: proc(): culong {.cdecl.}
  XOpenDisplay: proc(name: cstring): pointer {.cdecl.}
  XDefaultRootWindow: proc(d: pointer): culong {.cdecl.}
  XConnectionNumber, XPending, XCloseDisplay: proc(d: pointer): cint {.cdecl.}
  XNextEvent: proc(d, event: pointer): cint {.cdecl.}
  XQueryPointer: proc(d: pointer, window: culong, root, child: ptr culong,
    x, y, localX, localY: ptr cint, mask: ptr cuint): cint {.cdecl.}
  XKeysymToKeycode*: proc(display: pointer, keysym: culong): uint8 {.cdecl.}
  XGrabKey*: proc(display: pointer, keycode: cint, modifiers: cuint,
                  grabWindow: culong, ownerEvents: cint,
                  pointerMode, keyboardMode: cint): cint {.cdecl.}
  XUngrabKey*: proc(display: pointer, keycode: cint, modifiers: cuint,
                    grabWindow: culong): cint {.cdecl.}
  XSync*: proc(display: pointer, discardEvents: cint): cint {.cdecl.}
  XSetErrorHandler*: proc(handler: pointer): pointer {.cdecl.}
  XTestFakeKeyEvent*: proc(display: pointer, keycode: cuint, isPress: cint,
                           delay: culong): cint {.cdecl.}


proc ensureX11*(): bool =
  if shortcutOwner == 0 or getThreadId() != shortcutOwner: return false
  if display != nil: return true
  bindOptional(xType, gtk4Lib, "gdk_x11_display_get_type")
  if xType == nil or g_type_check_instance_is_a(gdk_display_get_default(), xType()) == 0:
    return false
  if x11Lib.handle == nil:
    x11Lib = openGroup("libX11.so.6")
    if x11Lib.handle == nil: return false
    bindAll(x11Lib.handle, XOpenDisplay, XDefaultRootWindow, XConnectionNumber,
      XPending, XNextEvent, XCloseDisplay, XQueryPointer, XKeysymToKeycode,
      XGrabKey, XUngrabKey, XSync, XSetErrorHandler)
    xtstLib = openGroup("libXtst.so.6")
    if xtstLib.handle != nil:
      bindOptional(XTestFakeKeyEvent, xtstLib.handle, "XTestFakeKeyEvent")
  display = XOpenDisplay(nil)
  display != nil

proc rootHandle(): culong = XDefaultRootWindow(display)
proc displayHandle(): pointer = display
proc queryCursor*(p: var PlatformPoint): bool =
  if not ensureX11(): return false
  var root, child: culong
  var x, y, localX, localY: cint
  var mask: cuint
  if XQueryPointer(display, rootHandle(), addr root, addr child, addr x, addr y,
      addr localX, addr localY, addr mask) == 0: return false
  p = PlatformPoint(x: x.float32, y: y.float32)
  true

proc x11ErrorHandler(display, event: pointer): cint {.cdecl.} =
  ffiFirewallVal("linux.shortcuts.x11Error", cint(0)):
    x11ErrorOccurred = true
    cint(0)

proc eventFilter(xevent, event, data: pointer): cint {.cdecl.} =
  ffiFirewallVal("linux.shortcuts.eventFilter", cint(0)):
    if xevent == nil:
      return 0
    let key = cast[ptr XKeyEvent](xevent)
    if key.kind == XKeyPress:
      let modifiers = key.state and not cuint(XLockMask or XMod2Mask)
      let callback = callbacks.getOrDefault((cuint(key.keycode), modifiers))
      if callback != nil:
        callback()
        return 2 # GDK_FILTER_REMOVE
    cint(0)

proc readEvents(fd, condition: cint, data: pointer): cint {.cdecl.} =
  ffiFirewallVal("linux.shortcuts.readEvents", cint(0)):
    var event: array[24, clong]
    while display != nil and XPending(display) > 0:
      discard XNextEvent(display, addr event)
      discard eventFilter(addr event, nil, nil)
    cint(source != 0)

proc ensureFilter() =
  if source == 0:
    source = g_unix_fd_add(XConnectionNumber(display), 1, readEvents, nil)

proc removeFilter() =
  if source != 0:
    discard g_source_remove(source)
    source = 0

proc closeShortcutDisplay*() =
  removeFilter()
  if display != nil:
    discard XCloseDisplay(display)
    display = nil
  shortcutOwner = 0

proc modifierCombos(modifiers: cuint): array[4, cuint] =
  [modifiers, modifiers or XLockMask, modifiers or XMod2Mask,
   modifiers or XLockMask or XMod2Mask]

proc registerShortcut*(accel: string, fn: proc()): bool =
  if fn == nil or not ensureX11():
    return false
  if grabs.hasKey(accel):
    return false
  let parsed = parseGtk4Accel(accel)
  if not parsed.ok:
    return false
  let display = displayHandle()
  let root = rootHandle()
  if display == nil or root == 0:
    return false
  let keycode = int(XKeysymToKeycode(display, culong(parsed.keyval)))
  if keycode == 0 or callbacks.hasKey((keycode.cuint, parsed.mods)):
    return false

  x11ErrorOccurred = false
  let previous = XSetErrorHandler(cast[pointer](x11ErrorHandler))
  for combo in modifierCombos(parsed.mods):
    discard XGrabKey(display, cint(keycode), combo, root, 0,
                     GrabModeAsync, GrabModeAsync)
  discard XSync(display, 0)
  discard XSetErrorHandler(previous)
  if x11ErrorOccurred:
    # Another client owns this combination; undo any partial grabs.
    let restore = XSetErrorHandler(cast[pointer](x11ErrorHandler))
    for combo in modifierCombos(parsed.mods):
      discard XUngrabKey(display, cint(keycode), combo, root)
    discard XSync(display, 0)
    discard XSetErrorHandler(restore)
    return false

  callbacks[(cuint(keycode), parsed.mods)] = fn
  grabs[accel] = GrabInfo(keycode: cint(keycode),
                          modifiers: parsed.mods)
  ensureFilter()
  true

proc unregisterShortcut*(accel: string): bool =
  let info = grabs.getOrDefault(accel)
  if info.keycode == 0:
    return false
  if ensureX11():
    let display = displayHandle()
    let root = rootHandle()
    if display != nil and root != 0:
      for combo in modifierCombos(info.modifiers):
        discard XUngrabKey(display, info.keycode, combo, root)
      discard XSync(display, 0)
  callbacks.del((cuint(info.keycode), info.modifiers))
  grabs.del(accel)
  if grabs.len == 0:
    removeFilter()
  true

proc unregisterAllShortcuts*() =
  if display == nil:
    grabs.clear()
    callbacks.clear()
    removeFilter()
    return
  let display = displayHandle()
  let root = rootHandle()
  for info in grabs.values:
    if display != nil and root != 0:
      for combo in modifierCombos(info.modifiers):
        discard XUngrabKey(display, info.keycode, combo, root)
  if display != nil:
    discard XSync(display, 0)
  grabs.clear()
  callbacks.clear()
  removeFilter()

proc testShortcut*(accel: string): bool =
  ## Test-only hook: synthesizes the key combination with XTest.
  if XTestFakeKeyEvent == nil or not ensureX11():
    return false
  let display = displayHandle()
  if display == nil:
    return false
  let parsed = parseGtk4Accel(accel)
  if not parsed.ok:
    return false
  let keycode = XKeysymToKeycode(display, culong(parsed.keyval))
  if keycode == 0:
    return false
  var modifierKeys: seq[cuint]
  if (parsed.mods and 1'u32) != 0: # Shift
    modifierKeys.add cuint(XKeysymToKeycode(display, 0xffe1)) # Shift_L
  if (parsed.mods and 4'u32) != 0: # Control
    modifierKeys.add cuint(XKeysymToKeycode(display, 0xffe3)) # Control_L
  if (parsed.mods and 8'u32) != 0: # Mod1
    modifierKeys.add cuint(XKeysymToKeycode(display, 0xffe9)) # Alt_L
  for key in modifierKeys:
    if key != 0:
      discard XTestFakeKeyEvent(display, key, 1, 0)
  discard XTestFakeKeyEvent(display, cuint(keycode), 1, 0)
  discard XTestFakeKeyEvent(display, cuint(keycode), 0, 0)
  for key in modifierKeys:
    if key != 0:
      discard XTestFakeKeyEvent(display, key, 0, 0)
  discard XSync(display, 0)
  discard readEvents(0, 1, nil)
  true

proc installShortcutBackend*(b: Backend) =
  if b == nil:
    return
  b.registerShortcut = proc(accel: string, fn: proc()): bool =
    registerShortcut(accel, fn)
  b.unregisterShortcut = proc(accel: string): bool =
    unregisterShortcut(accel)
  b.unregisterAllShortcuts = proc() =
    unregisterAllShortcuts()
