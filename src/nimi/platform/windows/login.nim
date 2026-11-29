## Windows login items via `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`
## and Task Manager `StartupApproved\Run` status inspection.

import std/strutils

proc windowsLoginCommand*(exePath, loginArg: string): string =
  "\"" & exePath & "\" " & loginArg

proc isStartupApprovedBytes*(bytes: openArray[byte]): bool =
  ## Task Manager's Startup page writes an odd first byte when disabled.
  bytes.len == 0 or (bytes[0] and 1'u8) == 0

proc sanitizeRegistryValueName*(raw: string): string =
  for ch in raw.strip():
    if ch notin {'\\', '/', '\0', '\r', '\n'}:
      result.add ch
  if result.len == 0:
    result = "NimiApp"

when defined(windows):
  import std/[os, widestrs]
  import ../[contract, loginargs]

  const header = (currentSourcePath.parentDir / "login.h").replace('\\', '/')
  {.compile: "login.c".}
  {.passL: "-ladvapi32".}

  proc cLoginSet(valueName, command: WideCString, enabled: cint): cint
    {.cdecl, importc: "nimi_win_login_set", header: header.}
  proc cLoginGet(valueName, expectedCommand: WideCString): cint
    {.cdecl, importc: "nimi_win_login_get", header: header.}

  var configuredWinLoginId* = ""

  proc effectiveValueName(idOverride: string): string =
    let exeStem =
      try: splitFile(getAppFilename()).name
      except CatchableError: "NimiApp"
    let raw =
      if idOverride.len > 0 and idOverride != "com.nimi.app": idOverride
      elif configuredWinLoginId.len > 0 and configuredWinLoginId != "com.nimi.app":
        configuredWinLoginId
      elif exeStem.len > 0: exeStem
      else: "NimiApp"
    sanitizeRegistryValueName(raw)

  proc currentLoginCommand(): string =
    let exe =
      try: expandFilename(getAppFilename())
      except CatchableError: getAppFilename()
    if exe.len == 0:
      raise newException(BackendError,
        "cannot determine executable path for Windows login item")
    windowsLoginCommand(exe, openedAtLoginArg)

  proc setOpenAtLogin*(enabled: bool, id: string = "") =
    let valueName = effectiveValueName(id)
    let cmd = if enabled: currentLoginCommand() else: ""
    if cLoginSet(newWideCString(valueName), newWideCString(cmd),
                 cint(enabled)) == 0:
      raise newException(BackendError,
        "cannot update Windows Run registry login item")

  proc openAtLogin*(id: string = ""): bool =
    let valueName = effectiveValueName(id)
    let cmd =
      try: currentLoginCommand()
      except CatchableError: return false
    cLoginGet(newWideCString(valueName), newWideCString(cmd)) != 0

  proc wasOpenedAtLogin*(): bool =
    hasOpenedAtLoginArg(commandLineParams())
