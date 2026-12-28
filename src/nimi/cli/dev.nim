## `nimi dev`: source watcher, rebuild loop, and frontend devCommand supervisor.

import std/[algorithm, atomics, os, osproc, strtabs, strutils, times]

import ../env
import ./[config, generate]

const ignoredDevDirs = [".nimi", ".git", "dist", "node_modules", "target", "mygo"]

proc shouldIgnoreDevPath*(path: string): bool =
  let normalized = path.replace('\\', '/')
  for seg in normalized.split('/'):
    if seg in ignoredDevDirs:
      return true
  false

proc sourceSignature*(cfg: Config): string =
  var parts: seq[string]
  let projectDir = cfg.projectDir
  var pending = @[projectDir]
  while pending.len > 0:
    let dir = pending.pop()
    for kind, path in walkDir(dir):
      let rel = relativePath(path, projectDir)
      if shouldIgnoreDevPath(rel):
        continue
      case kind
      of pcDir:
        pending.add path
      of pcFile:
        if path.endsWith(".nim") or path.endsWith(".nims"):
          let info = getFileInfo(path)
          parts.add path & ":" & $info.lastWriteTime.toUnix & "." &
            $info.lastWriteTime.nanosecond & ":" & $info.size
      else:
        discard
  for name in ["nimi.json", "nimi.nims", "config.nims"]:
    let p = projectDir / name
    if fileExists(p):
      let info = getFileInfo(p)
      parts.add p & ":" & $info.lastWriteTime.toUnix & "." &
        $info.lastWriteTime.nanosecond & ":" & $info.size
  parts.sort()
  result = parts.join("|")

proc buildDev(cfg: Config, exe: string) =
  discard runChecked("nim c " & nimCompilerFlags(cfg, release = false) &
    " --out:" & quoteShell(exe) & " " &
    quoteShell(cfg.projectDir / cfg.main),
    workingDir = cfg.projectDir)

proc tryBuildDev(cfg: Config, exe: string): bool =
  try:
    if cfg.bindings.len > 0 and fileExists(cfg.projectDir / cfg.bindings):
      try:
        runGenerate(cfg.projectDir)
      except CatchableError as e:
        stderr.writeLine("nimi dev: generate warning: " & e.msg)
    buildDev(cfg, exe)
    true
  except CatchableError as e:
    stderr.writeLine("nimi dev: build failed (" & e.msg & "); waiting for next save…")
    false

var
  devProcess: Process
  frontendProcess: Process
  devStopping: Atomic[bool]

proc stopProcessSafe(p: var Process, killTree = false) =
  if p != nil:
    try:
      if running(p):
        let pid = processID(p)
        if killTree and pid > 0:
          when defined(windows):
            discard execCmdEx("taskkill /PID " & $pid & " /T /F")
          else:
            discard execCmdEx("pkill -TERM -P " & $pid)
        terminate(p)
        discard waitForExit(p)
      close(p)
    except CatchableError:
      discard
    p = nil

proc stopDev() {.noconv.} =
  # Signal handlers must remain async-signal-safe: only flip the atomic flag
  # and let the main loop tear down child processes cleanly.
  devStopping.store(true)

proc spawnDevApp(cfg: Config, exe: string): Process =
  var env = newStringTable()
  for k, v in envPairs():
    env[k] = v
  env[EnvNimiDev] = "1"
  if cfg.devUrl.len > 0:
    env[EnvNimiDevUrl] = cfg.devUrl
  startProcess(exe, workingDir = cfg.projectDir, env = env,
               options = {poParentStreams})

proc runDev*(dir: string) =
  let cfg = loadConfig(dir)
  let mainPath = cfg.projectDir / cfg.main
  if not fileExists(mainPath):
    raise fail("main not found: " & mainPath)
  let cacheDir = cfg.projectDir / ".nimi"
  createDir(cacheDir)
  let exe = cacheDir / (cfg.slug & "-dev")

  if cfg.devCommand.len > 0:
    echo "Starting frontend devCommand: " & cfg.devCommand
    when defined(windows):
      frontendProcess = startProcess("cmd", workingDir = cfg.projectDir,
        args = @["/c", cfg.devCommand], options = {poParentStreams, poUsePath})
    else:
      frontendProcess = startProcess("/bin/sh", workingDir = cfg.projectDir,
        args = @["-c", cfg.devCommand], options = {poParentStreams})

  echo "Building " & cfg.main & "…"
  var signature = sourceSignature(cfg)
  if tryBuildDev(cfg, exe):
    echo "Running " & exe & " (watching sources and nimi.json; Ctrl+C to stop)"
    devProcess = spawnDevApp(cfg, exe)
  else:
    echo "Watching sources and nimi.json for fixes (Ctrl+C to stop)…"
  devStopping.store(false)
  setControlCHook(stopDev)
  try:
    while not devStopping.load():
      if devProcess != nil:
        let code = peekExitCode(devProcess)
        if code != -1:
          let finalCode = waitForExit(devProcess)
          close(devProcess)
          devProcess = nil
          if finalCode != 0:
            stderr.writeLine("nimi dev: app exited with " & $finalCode &
                             "; waiting for source changes…")
          else:
            return
      sleep(400)
      let nextSignature = sourceSignature(cfg)
      if nextSignature != signature:
        signature = nextSignature
        echo "Change detected; rebuilding…"
        stopProcessSafe(devProcess)
        if tryBuildDev(cfg, exe):
          echo "Restarting…"
          devProcess = spawnDevApp(cfg, exe)
  finally:
    stopProcessSafe(devProcess)
    stopProcessSafe(frontendProcess, killTree = true)
