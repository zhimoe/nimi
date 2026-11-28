## Win32 display, cursor, theme, UAC elevation, and environment string queries.
when not defined(windows):
  {.error: "Win32 host requires Windows".}

import std/widestrs

import ../contract
import ./host_ffi

var
  displayHandler*: proc() {.closure.}
  themeHandler*: proc() {.closure.}

proc resetDesktopHandlers*() =
  displayHandler = nil
  themeHandler = nil

proc fixedString(value: array[128, char]): string =
  result = newStringOfCap(64)
  for ch in value:
    if ch == '\0':
      break
    result.add ch

proc installDesktopBackend*(b: Backend, requireDesktop: proc()) =
  b.screens = proc(): seq[PlatformDisplay] =
    requireDesktop()
    var items: array[16, NimiDisplay]
    let count = hostDisplays(addr items[0], cint(items.len))
    for i in 0 ..< int(count):
      let d = items[i]
      result.add PlatformDisplay(
        id: fixedString(d.id),
        name: fixedString(d.name),
        x: float32(d.x), y: float32(d.y),
        width: float32(d.width), height: float32(d.height),
        workX: float32(d.workX), workY: float32(d.workY),
        workWidth: float32(d.workWidth), workHeight: float32(d.workHeight),
        scale: float32(d.dpi) / 96.0,
        primary: d.primary != 0)

  b.cursorPosition = proc(): PlatformPoint =
    requireDesktop()
    var x, y: cfloat
    if hostCursor(addr x, addr y) == 0:
      raise newException(BackendError, "Cannot read the cursor position")
    PlatformPoint(x: float32(x), y: float32(y))

  b.themeInfo = proc(): PlatformTheme =
    requireDesktop()
    let accent = hostAccent()
    result.dark = hostAppsDark() == 1
    if accent == 0:
      result.accentR = 0.0
      result.accentG = 0.48
      result.accentB = 1.0
    else:
      result.accentR = float32(accent and 0xff) / 255.0
      result.accentG = float32((accent shr 8) and 0xff) / 255.0
      result.accentB = float32((accent shr 16) and 0xff) / 255.0

  b.onDisplayChanged = proc(cb: proc()) =
    displayHandler = cb
  b.onThemeChanged = proc(cb: proc()) =
    themeHandler = cb

# --- small desktop helpers shared by applications -------------------------

proc ExpandEnvironmentStringsW(lpSrc: WideCString, lpDst: ptr uint16,
                               nSize: uint32): uint32
  {.stdcall, dynlib: "kernel32.dll", importc.}

proc isElevated*(): bool =
  hostIsElevated() != 0

proc relaunchElevated*(args: string): string =
  let code = int(hostRelaunchElevated(newWideCString(args)))
  if code == 0:
    return ""
  if code == 1223:
    return "用户取消了管理员权限请求"
  "无法以管理员身份重启（Windows error " & $code & "）"

proc textScale*(): float32 =
  float32(hostTextScale())

proc highContrast*(): bool =
  hostHighContrast() != 0

proc expandEnvironment*(value: string): string =
  if value.len == 0:
    return value
  let wide = newWideCString(value)
  let size = ExpandEnvironmentStringsW(wide, nil, 0)
  if size == 0:
    return value
  var buffer = newSeq[uint16](int(size) + 1)
  let written = ExpandEnvironmentStringsW(wide, addr buffer[0], size)
  if written == 0 or written > size:
    return value
  var count = int(written) - 1
  while count > 0 and buffer[count - 1] == 0:
    dec count
  $cast[WideCString](addr buffer[0])
