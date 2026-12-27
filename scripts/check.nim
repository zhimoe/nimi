## Fast cross-platform static type & unused-import check across macOS, Linux, and Windows.
##
## Usage:
##   nim r --hints:off scripts/check.nim              # check all 3 OS targets (~2s)
##   nim r --hints:off scripts/check.nim <file.nim>   # check specific module(s)

import std/[os, osproc, strutils]

import ../src/nimi/version

const WarningFlags =
  " --hints:off" &
  " --warningAsError:UnusedImport:on"

const TargetUmbrellas = [
  (label: "darwin", flags: "--os:macosx --cpu:arm64", imports: """
import nimi
import nimi/[ui, reactive, style, cli, audio, effects, log, media, paths, shell, tasks, env, version]
import nimi/render/[cg, metal, gpu]
import nimi/platform/[accel, bridge, contract, loop, scheme, singleinstance, unsupported, loginargs]
import nimi/platform/darwin/app as darwinBackendApp
export nimi, ui, reactive, style, cli, audio, effects, log, media, paths, shell, tasks, env, version
export cg, metal, gpu, accel, bridge, contract, loop, scheme, singleinstance, unsupported, loginargs, darwinBackendApp
"""),
  (label: "linux", flags: "--os:linux --cpu:amd64", imports: """
import nimi
import nimi/[ui, reactive, style, cli, audio, effects, log, media, paths, shell, tasks, env, version]
import nimi/render/[cairo, gpu, vulkan]
import nimi/platform/[accel, bridge, contract, loop, scheme, singleinstance, unsupported, loginargs]
import nimi/platform/linux/app as linuxBackendApp
import nimi/platform/linux/gtk4
export gtk4
export nimi, ui, reactive, style, cli, audio, effects, log, media, paths, shell, tasks, env, version
export cairo, gpu, vulkan, accel, bridge, contract, loop, scheme, singleinstance, unsupported, loginargs, linuxBackendApp
"""),
  (label: "windows", flags: "--os:windows --cpu:amd64", imports: """
import nimi
import nimi/[ui, reactive, style, cli, audio, effects, log, media, paths, shell, tasks, env, version]
import nimi/render/[gdi, gpu, d3d11]
import nimi/platform/[accel, bridge, contract, loop, scheme, singleinstance, unsupported, loginargs]
import nimi/platform/windows/app as windowsBackendApp
export nimi, ui, reactive, style, cli, audio, effects, log, media, paths, shell, tasks, env, version
export gdi, gpu, d3d11, accel, bridge, contract, loop, scheme, singleinstance, unsupported, loginargs, windowsBackendApp
"""),
]

proc verifyVersionSync(repoRoot: string): bool =
  let nimblePath = repoRoot / "nimi.nimble"
  for line in lines(nimblePath):
    let trimmed = line.strip()
    if trimmed.startsWith("version") and '=' in trimmed:
      let rhs = trimmed.split('=', 1)[1].strip().strip(chars = {'"'})
      if rhs != NimiVersion:
        stderr.writeLine("Version mismatch: nimi.nimble=" & rhs &
                         " vs src/nimi/version.nim=" & NimiVersion)
        return false
      return true
  stderr.writeLine("Could not parse version in nimi.nimble")
  false

proc runCheck(nimExe, flags, filePath: string): bool =
  let cmd = quoteShell(nimExe) & " check --path:src" & WarningFlags & " " &
            flags & " " & quoteShell(filePath)
  let (output, code) = execCmdEx(cmd)
  if code != 0:
    stderr.write(output)
    return false
  true

proc main() =
  let repoRoot = parentDir(parentDir(currentSourcePath()))
  setCurrentDir(repoRoot)
  let nimExe = getEnv("NIM", "nim")
  var files: seq[string]
  for arg in commandLineParams():
    if arg != "--":
      files.add arg

  if files.len > 0:
    var ok = true
    for f in files:
      echo "=== nim check " & f & " ==="
      var osFlag = ""
      let norm = f.replace('\\', '/')
      if "/platform/linux/" in norm or norm.endsWith("/cairo.nim"):
        osFlag = "--os:linux --cpu:amd64"
      elif "/platform/windows/" in norm or norm.endsWith("/gdi.nim"):
        osFlag = "--os:windows --cpu:amd64"
      elif "/platform/darwin/" in norm or norm.endsWith("/cg.nim") or norm.endsWith("/metal.nim"):
        osFlag = "--os:macosx --cpu:arm64"
      if not runCheck(nimExe, osFlag, f):
        ok = false
    if not ok:
      quit(1)
    return

  if not verifyVersionSync(repoRoot):
    quit(1)

  let tmpDir = getTempDir() / "nimi_check"
  createDir(tmpDir)
  var failed: seq[string]
  for item in TargetUmbrellas:
    echo "=== static check [" & item.label & "] ==="
    let probe = tmpDir / ("check_" & item.label & ".nim")
    writeFile(probe, item.imports)
    if not runCheck(nimExe, item.flags, probe):
      failed.add item.label

  if failed.len > 0:
    stderr.writeLine("STATIC CHECK FAILED: " & failed.join(", "))
    quit(1)
  echo "All 3 platform targets passed static check."

when isMainModule:
  main()
