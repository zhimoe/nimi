## Linux login items following the XDG Desktop Application Autostart spec
## (`$XDG_CONFIG_HOME/autostart/<id>.desktop`).

import std/[os, strutils, tempfiles]

import ../[contract, loginargs]

var
  configuredLoginId* = ""
  configuredLoginName* = ""

proc desktopEntrySafeId*(raw: string): string =
  for ch in raw.strip():
    if ch in {'A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-'}:
      result.add ch
    else:
      result.add '-'
  result = result.strip(chars = {'-', '.'})
  if result.len == 0:
    result = "nimi-app"

proc escapeDesktopString*(value: string): string =
  for ch in value:
    case ch
    of '\\': result.add "\\\\"
    of '\n': result.add "\\n"
    of '\r': result.add "\\r"
    of '\t': result.add "\\t"
    else: result.add ch

proc escapeDesktopExecArg*(arg: string): string =
  if arg.len == 0:
    return "\"\""
  const needsQuoting = {' ', '\t', '\n', '"', '\'', '\\', '>', '<', '~', '|',
                        '&', ';', '$', '*', '?', '#', '(', ')', '`'}
  var mustQuote = false
  for ch in arg:
    if ch in needsQuoting:
      mustQuote = true
      break
  if not mustQuote and '%' notin arg:
    return arg
  result.add '"'
  for ch in arg:
    case ch
    of '"', '`', '$', '\\':
      result.add '\\'
      result.add ch
    of '%':
      result.add "%%"
    else:
      result.add ch
  result.add '"'

proc autostartDesktopEntry*(name, exePath, loginArg: string): string =
  let cleanName = if name.strip().len > 0: name.strip() else: "Nimi"
  "[Desktop Entry]\n" &
    "Type=Application\n" &
    "Name=" & escapeDesktopString(cleanName) & "\n" &
    "Exec=" & escapeDesktopString(
      escapeDesktopExecArg(exePath) & " " & escapeDesktopExecArg(loginArg)) & "\n" &
    "Terminal=false\n" &
    "X-GNOME-Autostart-enabled=true\n"

proc isAutostartEnabledContent*(content: string): bool =
  var inEntry = false
  var hasCommand = false
  for line in content.splitLines():
    let trimmed = line.strip()
    if trimmed.startsWith("["):
      inEntry = trimmed == "[Desktop Entry]"
    if not inEntry or '=' notin trimmed:
      continue
    let pair = trimmed.split('=', maxsplit = 1)
    let key = pair[0].strip()
    let value = pair[1].strip()
    if (key == "Hidden" and value == "true") or
        (key == "X-GNOME-Autostart-enabled" and value == "false"):
      return false
    if key == "Exec":
      hasCommand = value.len > 0
  hasCommand

proc autostartFilePath*(id: string, configHomeOverride: string = ""): string =
  let configHome = getEnv("XDG_CONFIG_HOME")
  let baseDir =
    if configHomeOverride.len > 0: configHomeOverride
    elif configHome.isAbsolute: configHome
    else: getHomeDir() / ".config"
  baseDir / "autostart" / (desktopEntrySafeId(id) & ".desktop")

proc effectiveLoginIdentity(idOverride, nameOverride: string): tuple[id, name: string] =
  let exeStem =
    try: splitFile(getAppFilename()).name
    except CatchableError: "nimi-app"
  let chosenName =
    if nameOverride.len > 0: nameOverride
    elif configuredLoginName.len > 0: configuredLoginName
    elif exeStem.len > 0: exeStem
    else: "Nimi"
  let chosenId =
    if idOverride.len > 0 and idOverride != "com.nimi.app": idOverride
    elif configuredLoginId.len > 0 and configuredLoginId != "com.nimi.app":
      configuredLoginId
    elif exeStem.len > 0: exeStem
    else: chosenName
  (chosenId, chosenName)

proc setOpenAtLogin*(enabled: bool, id: string = "", name: string = "",
                     configHomeOverride: string = "") =
  let ident = effectiveLoginIdentity(id, name)
  let path = autostartFilePath(ident.id, configHomeOverride)
  if not enabled:
    try:
      if fileExists(path):
        removeFile(path)
    except CatchableError as e:
      raise newException(BackendError,
        "cannot remove XDG autostart entry: " & e.msg)
    return

  let exe =
    try: expandFilename(getAppFilename())
    except CatchableError: getAppFilename()
  if exe.len == 0:
    raise newException(BackendError, "cannot determine executable path for login item")
  try:
    let dir = path.parentDir
    createDir(dir)
    let (tmpFile, tmpPath) = createTempFile(".nimi-autostart-", ".tmp", dir)
    var closed = false
    defer:
      if not closed: tmpFile.close()
      if fileExists(tmpPath): removeFile(tmpPath)
    tmpFile.write(autostartDesktopEntry(ident.name, exe, openedAtLoginArg))
    tmpFile.flushFile()
    tmpFile.close()
    closed = true
    moveFile(tmpPath, path)
  except CatchableError as e:
    raise newException(BackendError,
      "cannot write XDG autostart entry: " & e.msg)

proc openAtLogin*(id: string = "", configHomeOverride: string = ""): bool =
  let ident = effectiveLoginIdentity(id, "")
  let path = autostartFilePath(ident.id, configHomeOverride)
  if not fileExists(path):
    return false
  try:
    isAutostartEnabledContent(readFile(path))
  except CatchableError:
    false

proc wasOpenedAtLogin*(): bool =
  hasOpenedAtLoginArg(commandLineParams())
