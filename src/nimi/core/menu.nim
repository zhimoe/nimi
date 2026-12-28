## Menu model. The backend translates PlatformMenu to NSMenu/Win32/GTK.

import std/tables

import ../platform/contract

export MenuRole, parseMenuRole

type
  MenuItemKind* = enum
    miNormal
    miSeparator
    miSubmenu
    miCheckbox

  MenuItem* = ref object
    label*: string
    kind*: MenuItemKind
    role*: MenuRole
    accelerator*: string
    checked*: bool
    enabled*: bool
    onSelect*: proc() {.closure.}
    submenu*: seq[MenuItem]

  Menu* = ref object
    items*: seq[MenuItem]

proc menuItem*(label: string, onSelect: proc() = nil,
               accelerator: string = "", role: MenuRole = mrNone): MenuItem =
  MenuItem(label: label, kind: miNormal, role: role,
           accelerator: accelerator, enabled: true, onSelect: onSelect)

proc menuItem*(label: string, onSelect: proc() = nil,
               accelerator: string = "", role: string): MenuItem =
  menuItem(label, onSelect, accelerator, parseMenuRole(role))

proc separator*(): MenuItem =
  MenuItem(kind: miSeparator, enabled: true)

proc submenu*(label: string, items: seq[MenuItem], role: MenuRole = mrNone): MenuItem =
  MenuItem(label: label, kind: miSubmenu, submenu: items, role: role, enabled: true)

proc submenu*(label: string, items: seq[MenuItem], role: string): MenuItem =
  submenu(label, items, parseMenuRole(role))

proc checkItem*(label: string, checked: bool, onSelect: proc() = nil,
                accelerator: string = ""): MenuItem =
  MenuItem(label: label, kind: miCheckbox, checked: checked,
           accelerator: accelerator, enabled: true, onSelect: onSelect)

proc newMenu*(items: seq[MenuItem]): Menu =
  Menu(items: items)

proc defaultMenu*(appName: string): Menu =
  newMenu(@[
    submenu(appName, @[
      menuItem("About " & appName, role = mrAbout),
      separator(),
      menuItem("Hide " & appName, role = mrHide, accelerator = "cmd+h"),
      menuItem("Hide Others", role = mrHideOthers, accelerator = "cmd+alt+h"),
      menuItem("Show All", role = mrShowAll),
      separator(),
      menuItem("Quit " & appName, role = mrQuit, accelerator = "cmd+q"),
    ]),
    submenu("File", @[
      menuItem("Close", role = mrClose, accelerator = "cmd+w"),
    ]),
    submenu("Edit", @[
      menuItem("Undo", role = mrUndo, accelerator = "cmd+z"),
      menuItem("Redo", role = mrRedo, accelerator = "shift+cmd+z"),
      separator(),
      menuItem("Cut", role = mrCut, accelerator = "cmd+x"),
      menuItem("Copy", role = mrCopy, accelerator = "cmd+c"),
      menuItem("Paste", role = mrPaste, accelerator = "cmd+v"),
      menuItem("Select All", role = mrSelectAll, accelerator = "cmd+a"),
    ]),
    submenu("Window", @[
      menuItem("Minimize", role = mrMinimize, accelerator = "cmd+m"),
      menuItem("Zoom", role = mrZoom),
      separator(),
      menuItem("Bring All to Front", role = mrBringAllToFront),
    ]),
  ])

proc findItem*(items: seq[MenuItem], label: string): MenuItem =
  for item in items:
    if item.label == label:
      return item
    if item.kind == miSubmenu:
      let nested = findItem(item.submenu, label)
      if nested != nil:
        return nested
  result = nil

proc findItem*(m: Menu, label: string): MenuItem =
  if m == nil:
    return nil
  findItem(m.items, label)

proc setEnabled*(m: Menu, label: string, enabled: bool): bool =
  let item = findItem(m, label)
  if item == nil:
    return false
  item.enabled = enabled
  result = true

proc setChecked*(m: Menu, label: string, checked: bool): bool =
  let item = findItem(m, label)
  if item == nil:
    return false
  item.checked = checked
  result = true

proc toPlatformKind(k: MenuItemKind): PlatformMenuItemKind =
  case k
  of miNormal: pmiNormal
  of miSeparator: pmiSeparator
  of miSubmenu: pmiSubmenu
  of miCheckbox: pmiCheckbox

proc buildPlatformItems(items: seq[MenuItem],
                        nextId: var uint32,
                        callbacks: var Table[uint32, proc()]): seq[PlatformMenuItem] =
  for item in items:
    var p = PlatformMenuItem(
      label: item.label,
      kind: toPlatformKind(item.kind),
      role: item.role,
      accelerator: item.accelerator,
      checked: item.checked,
      enabled: item.enabled)
    if item.kind == miSubmenu:
      p.submenu = buildPlatformItems(item.submenu, nextId, callbacks)
    elif item.onSelect != nil:
      inc nextId
      p.id = nextId
      callbacks[p.id] = item.onSelect
    result.add p

proc toPlatformMenu*(m: Menu): tuple[menu: PlatformMenu, handler: MenuHandler] =
  if m == nil:
    return (PlatformMenu(), MenuHandler())
  var nextId = 0'u32
  var callbacks: Table[uint32, proc()]
  let platform = PlatformMenu(items: buildPlatformItems(m.items, nextId, callbacks))
  let handler = MenuHandler(select: proc(id: uint32) =
    let cb = callbacks.getOrDefault(id)
    if cb != nil:
      cb())
  (platform, handler)
