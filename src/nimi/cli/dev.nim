## `nimi dev`: source watcher, rebuild loop, and frontend devCommand supervisor.

import std/[algorithm, os, osproc, strtabs, strutils, times]

import ../env
import ./config

proc sourceSignature(cfg: Config): string =
  var parts: seq[string]
  let projectDir = cfg.projectDir
  for path in walkDirRec(projectDir):
    if path.contains(DirSep & ".nimi" & DirSep) or
       path.contains(DirSep & "dist" & DirSep) or
       path.contains(DirSep & "node_modules" & DirSep):
      continue
    if path.endsWith(".nim") or path.endsWith(".nims"):
      let info = getFileInfo(path)
      parts.add path & ":" & $info.lastWriteTime.toUnix & ":" & $info.size
  for name in ["nimi.json", "nimi.nims", "config.nims"]:
    let p = projectDir / name
    if fileExists(p):
      let info = getFileInfo(p)
      parts.add p & ":" & $info.lastWriteTime.toUnix & ":" & $info.size
  parts.sort()
  result = parts.join("|")

proc buildDev(cfg: Config, exe: string) =
  discard runChecked("nim c " & nimCompilerFlags(cfg, release = false) &
    " --out:" & quoteShell(exe) & " " &
    quoteShell(cfg.projectDir / cfg.main),
    workingDir = cfg.projectDir)

var
  devProcess: Process
  frontendProcess: Process
  devStopping = false

proc stopProcessSafe(p: var Process) =
  if p != nil:
    try:
      if running(p):
        terminate(p)
        discard waitForExit(p)
      close(p)
    except CatchableError:
      discard
    p = nil

proc stopDev() {.noconv.} =
  devStopping = true
  stopProcessSafe(devProcess)
  stopProcessSafe(frontendProcess)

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
  buildDev(cfg, exe)
  var signature = sourceSignature(cfg)
  echo "Running " & exe & " (watching src/ and nimi.json; Ctrl+C to stop)"
  devProcess = spawnDevApp(cfg, exe)
  setControlCHook(stopDev)
  try:
    while not devStopping:
      let code = peekExitCode(devProcess)
      if code != -1:
        let finalCode = waitForExit(devProcess)
        close(devProcess)
        devProcess = nil
        if finalCode != 0:
          raise fail("app exited with " & $finalCode)
        return
      sleep(400)
      let nextSignature = sourceSignature(cfg)
      if nextSignature != signature:
        signature = nextSignature
        echo "Change detected; rebuilding…"
        stopProcessSafe(devProcess)
        buildDev(cfg, exe)
        echo "Restarting…"
        devProcess = spawnDevApp(cfg, exe)
  finally:
    stopProcessSafe(devProcess)
    stopProcessSafe(frontendProcess)
