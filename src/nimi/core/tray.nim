## System tray. Tray and application menus share the same item model.

import ./menu
import ../platform/contract

type
  TrayOptions* = object
    title*: string
    tooltip*: string
    menu*: Menu

  Tray* = ref object
    id*: uint64
    native*: NativeTray
    menu*: Menu

var tray*: Tray

proc applyMenu(t: Tray, m: Menu) =
  if t == nil or t.native == nil:
    return
  let (menu, handler) = toPlatformMenu(m)
  t.native.setMenu(menu, handler)
  t.menu = m

proc remove*(t: Tray)

proc newTray*(opts: TrayOptions): Tray =
  if currentBackend == nil or currentBackend.newTray == nil:
    raise newException(BackendError, "tray is not supported by this backend")
  if tray != nil:
    tray.remove()
  let t = Tray()
  t.native = currentBackend.newTray(PlatformTrayOptions(
    title: opts.title, tooltip: opts.tooltip))
  if t.native == nil:
    raise newException(BackendError, "cannot create status bar item")
  t.id = t.native.id
  try:
    t.applyMenu(opts.menu)
  except:
    t.native.remove()
    raise
  tray = t
  result = t

proc setTitle*(t: Tray, title: string) =
  if t != nil and t.native != nil:
    t.native.setTitle(title)

proc setTooltip*(t: Tray, tooltip: string) =
  if t != nil and t.native != nil:
    t.native.setTooltip(tooltip)

proc setMenu*(t: Tray, m: Menu) =
  if t == nil:
    return
  if t.native == nil: t.menu = m
  else: t.applyMenu(m)

proc remove*(t: Tray) =
  if t == nil:
    return
  if t.native != nil:
    t.native.remove()
    t.native = nil
  if tray == t:
    tray = nil
