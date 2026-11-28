## Win32 system-wide hotkeys (`RegisterHotKey` / `UnregisterHotKey`).
when not defined(windows):
  {.error: "Win32 host requires Windows".}

import std/tables

import ../contract
import ./[host_ffi, menuplan, state]

var
  hotkeyCallbacks: Table[int, proc() {.closure.}]
  hotkeyIds: Table[string, int]
  nextHotkeyId = 100

proc dispatchHotkey*(id: int) =
  let fn = hotkeyCallbacks.getOrDefault(id)
  if fn != nil:
    fn()

proc unregisterAllWindowsShortcuts*() =
  var ids: seq[int]
  for id in hotkeyCallbacks.keys:
    ids.add id
  for id in ids:
    discard hostUnregisterHotkey(cint(id))
    hotkeyCallbacks.del(id)
  hotkeyIds.clear()

proc installShortcutBackend*(b: Backend, ownsHost: proc(): bool) =
  b.registerShortcut = proc(accel: string, fn: proc()): bool =
    if not ownsHost() or not initialized or hostMainThread() == 0 or fn == nil:
      return false
    if hotkeyIds.hasKey(accel) or nextHotkeyId > 0xBFFF:
      return false
    var shortcut: MenuShortcut
    try:
      shortcut = parseShortcut(accel)
    except CatchableError:
      return false
    var modifiers = 0'u32
    if (shortcut.flags and 8) != 0: modifiers = modifiers or 2  # MOD_CONTROL
    if (shortcut.flags and 4) != 0: modifiers = modifiers or 4  # MOD_SHIFT
    if (shortcut.flags and 16) != 0: modifiers = modifiers or 1 # MOD_ALT
    let id = nextHotkeyId
    inc nextHotkeyId
    if hostRegisterHotkey(cint(id), cuint(modifiers), cuint(shortcut.key)) == 0:
      return false
    hotkeyCallbacks[id] = fn
    hotkeyIds[accel] = id
    result = true

  b.unregisterShortcut = proc(accel: string): bool =
    let id = hotkeyIds.getOrDefault(accel, 0)
    if id == 0:
      return false
    discard hostUnregisterHotkey(cint(id))
    hotkeyCallbacks.del(id)
    hotkeyIds.del(accel)
    result = true

  b.unregisterAllShortcuts = proc() =
    unregisterAllWindowsShortcuts()
