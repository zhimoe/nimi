## OS shell integration: reveal files in Finder/Explorer, open files with their
## associated application, open external URLs safely, and launch editors.

import std/[locks, os, osproc, strutils, uri]
when defined(windows):
  import std/widestrs

  proc winShellExecuteW(hwnd: pointer, lpOperation, lpFile, lpParameters, lpDirectory: WideCString,
                        nShowCmd: int32): int
    {.stdcall, dynlib: "shell32.dll", importc: "ShellExecuteW".}

  proc winShellOpen(target: string, params = ""): bool =
    let op = newWideCString("open")
    let file = newWideCString(target)
    if params.len > 0:
      let p = newWideCString(params)
      winShellExecuteW(nil, op, file, p, nil, 1) > 32
    else:
      winShellExecuteW(nil, op, file, nil, nil, 1) > 32

  proc quoteCmdArg(s: string): string =
    var bs = 0
    result = "\""
    for ch in s:
      if ch == '\\':
        inc bs
        result.add ch
      else:
        bs = 0
        result.add ch
    for _ in 0 ..< bs:
      result.add '\\'
    result.add '"'

proc isSafeCmdBatchArg*(s: string): bool =
  ## Reject characters that `cmd.exe` expands or interprets even inside quotes
  ## (defense against CVE-2024-24576 / batch argument injection).
  for ch in s:
    if ord(ch) < 0x20 or ch in {'"', '%', '!', '&', '|', '<', '>', '^'}:
      return false
  true

proc formatEditorArgs*(path: string, line: int = 1, col: int = 1,
                       editorArgs: openArray[string] = []): seq[string] =
  var replaced = false
  for raw in editorArgs:
    if "{file}" in raw or "{line}" in raw or "{col}" in raw:
      result.add raw
        .replace("{file}", path)
        .replace("{line}", $max(1, line))
        .replace("{col}", $max(1, col))
      replaced = true
    else:
      result.add raw
  if not replaced:
    if path.startsWith("-") and "--" notin result:
      result.add "--"
    result.add path

var
  procLock: Lock
  spawnedProcs: seq[Process]

initLock(procLock)

proc reapSpawnedProcs*() =
  acquire(procLock)
  try:
    var alive: seq[Process]
    for p in spawnedProcs:
      try:
        if p.peekExitCode() >= 0:
          p.close()
        else:
          alive.add p
      except CatchableError:
        alive.add p
    spawnedProcs = alive
  finally:
    release(procLock)

proc trackSpawn(cmd: string, args: seq[string]): bool =
  reapSpawnedProcs()
  try:
    let p = startProcess(cmd, args = args, options = {poUsePath})
    acquire(procLock)
    spawnedProcs.add p
    release(procLock)
    true
  except CatchableError:
    false

proc revealInFolder*(path: string): bool =
  ## Highlight `path` in Finder / Windows Explorer, or open its containing
  ## directory on Linux.
  if path.len == 0 or (not fileExists(path) and not dirExists(path)):
    return false
  let full = expandFilename(absolutePath(path))
  when defined(macosx):
    if dirExists(full):
      trackSpawn("open", @[full])
    else:
      trackSpawn("open", @["-R", full])
  elif defined(windows):
    let winPath = full.replace('/', '\\')
    if dirExists(full):
      winShellOpen(winPath)
    else:
      winShellOpen("explorer.exe", "/select,\"" & winPath & "\"")
  else:
    let target = if dirExists(full): full else: full.parentDir
    trackSpawn("xdg-open", @[target])

proc openPath*(path: string): bool =
  ## Open a local file or directory with the OS default handler without
  ## shell metacharacter injection (`cmd /c start` is avoided on Windows).
  if path.len == 0 or (not fileExists(path) and not dirExists(path)):
    return false
  let full = expandFilename(absolutePath(path))
  when defined(macosx):
    trackSpawn("open", @[full])
  elif defined(windows):
    winShellOpen(full.replace('/', '\\'))
  else:
    trackSpawn("xdg-open", @[full])

proc isSafeExternalUrl*(rawUrl: string,
                        allowedSchemes: openArray[string] = ["https", "http", "mailto"]): bool =
  let trimmed = rawUrl.strip()
  if trimmed.len == 0:
    return false
  for ch in trimmed:
    if ord(ch) < 0x20 or ord(ch) == 0x7f:
      return false
  try:
    let parsed = parseUri(trimmed)
    let scheme = parsed.scheme.toLowerAscii()
    if scheme.len == 0:
      return false
    for allowed in allowedSchemes:
      if scheme == allowed.toLowerAscii():
        if scheme in ["http", "https"] and parsed.hostname.len == 0:
          return false
        return true
  except ValueError:
    return false
  false

proc openExternal*(url: string,
                   allowedSchemes: openArray[string] = ["https", "http", "mailto"]): bool =
  ## Open an external URL in the user's default browser after validating its
  ## URI scheme against `allowedSchemes` (blocks `file:`, `javascript:`, etc.).
  if not isSafeExternalUrl(url, allowedSchemes):
    return false
  let clean = url.strip()
  when defined(macosx):
    trackSpawn("open", @[clean])
  elif defined(windows):
    winShellOpen(clean)
  else:
    trackSpawn("xdg-open", @[clean])

proc openInEditor*(path: string, line: int = 1, col: int = 1,
                   editorCommand: string = "",
                   editorArgs: openArray[string] = []): bool =
  ## Launch a configured external editor (`{file}`, `{line}`, `{col}` templates)
  ## and fall back to `openPath` when no editor is configured or launch fails.
  if path.len == 0:
    return false
  let cmd = editorCommand.strip()
  if cmd.len > 0:
    let args = formatEditorArgs(path, line, col, editorArgs)
    when defined(windows):
      let resolved = if fileExists(cmd): cmd else: findExe(cmd)
      let low = resolved.toLowerAscii()
      if low.endsWith(".cmd") or low.endsWith(".bat"):
        var safe = isSafeCmdBatchArg(resolved)
        for a in args:
          if not isSafeCmdBatchArg(a):
            safe = false
            break
        if not safe:
          return openPath(path)
        var parts = @[quoteCmdArg(resolved)]
        for a in args:
          parts.add quoteCmdArg(a)
        let cmdLine = "\"" & parts.join(" ") & "\""
        try:
          let p = startProcess(getEnv("COMSPEC", "cmd.exe") & " /d /s /c " & cmdLine,
                               options = {poUsePath, poEvalCommand, poDaemon})
          acquire(procLock)
          spawnedProcs.add p
          release(procLock)
          return true
        except CatchableError:
          discard
    if trackSpawn(cmd, args):
      return true
  openPath(path)
