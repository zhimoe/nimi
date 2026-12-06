## Screen/display information. Coordinates use a top-left origin relative to
## the primary display, matching the native UI scene convention.

import ../platform/contract

type
  Display* = PlatformDisplay
  ScreenPoint* = PlatformPoint

var screenListeners: seq[proc() {.closure.}]
var screenHooked = false

proc ensureHook() =
  if screenHooked or currentBackend == nil:
    return
  screenHooked = true
  if currentBackend.onDisplayChanged != nil:
    currentBackend.onDisplayChanged(proc() =
      for fn in screenListeners:
        fn())

proc screens*(): seq[Display] =
  ensureHook()
  if currentBackend == nil or currentBackend.screens == nil:
    return @[]
  currentBackend.screens()

proc primaryDisplay*(): Display =
  let all = screens()
  for d in all:
    if d.primary:
      return d
  if all.len > 0:
    result = all[0]

proc cursorPosition*(): ScreenPoint =
  ensureHook()
  if currentBackend != nil and currentBackend.cursorPosition != nil:
    result = currentBackend.cursorPosition()

proc onScreensChanged*(fn: proc()) =
  ensureHook()
  screenListeners.add fn
