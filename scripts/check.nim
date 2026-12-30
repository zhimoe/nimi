## Fast cross-platform static type, boundary, security, and C/C++ check across
## macOS, Linux, and Windows.
##
## Usage:
##   nim r --hints:off scripts/check.nim              # full static gate
##   nim r --hints:off scripts/check.nim <file.nim>   # check specific module(s)

import std/[algorithm, locks, os, osproc, streams, strutils, times]

import ../src/nimi/version

const WarningFlags =
  " --hints:off" &
  " --warningAsError:UnusedImport:on" &
  " --warningAsError:Deprecated:on"

const TargetUmbrellas = [
  (label: "darwin", flags: "--os:macosx --cpu:arm64", imports: """
import nimi
import nimi/[ui, reactive, style, cli, audio, automation, effects, log, media, paths, shell, tasks, env, updater, version]
import nimi/render/[cg, metal, gpu, presenter, rectbatch, sprites]
import nimi/platform/[accel, bridge, contract, firewall, loop, pagepolicy, scheme, singleinstance, unsupported, loginargs, textmeasure, audio_backend]
import nimi/platform/darwin/app as darwinBackendApp
export nimi, ui, reactive, style, cli, audio, automation, effects, log, media, paths, shell, tasks, env, updater, version
export cg, metal, gpu, presenter, rectbatch, sprites
export accel, bridge, contract, firewall, loop, pagepolicy, scheme, singleinstance, unsupported, loginargs, textmeasure, audio_backend, darwinBackendApp
"""),
  (label: "linux", flags: "--os:linux --cpu:amd64", imports: """
import nimi
import nimi/[ui, reactive, style, cli, audio, automation, effects, log, media, paths, shell, tasks, env, updater, version]
import nimi/render/[cairo, gpu, vulkan, presenter, rectbatch, sprites]
import nimi/platform/[accel, bridge, contract, firewall, loop, pagepolicy, scheme, singleinstance, unsupported, loginargs, textmeasure, audio_backend]
import nimi/platform/linux/app as linuxBackendApp
import nimi/platform/linux/gtk4
export gtk4
export nimi, ui, reactive, style, cli, audio, automation, effects, log, media, paths, shell, tasks, env, updater, version
export cairo, gpu, vulkan, presenter, rectbatch, sprites
export accel, bridge, contract, firewall, loop, pagepolicy, scheme, singleinstance, unsupported, loginargs, textmeasure, audio_backend, linuxBackendApp
"""),
  (label: "windows", flags: "--os:windows --cpu:amd64", imports: """
import nimi
import nimi/[ui, reactive, style, cli, audio, automation, effects, log, media, paths, shell, tasks, env, updater, version]
import nimi/render/[gdi, gpu, d3d11, presenter, rectbatch, sprites]
import nimi/platform/[accel, bridge, contract, firewall, loop, pagepolicy, scheme, singleinstance, unsupported, loginargs, textmeasure, audio_backend]
import nimi/platform/windows/app as windowsBackendApp
export nimi, ui, reactive, style, cli, audio, automation, effects, log, media, paths, shell, tasks, env, updater, version
export gdi, gpu, d3d11, presenter, rectbatch, sprites
export accel, bridge, contract, firewall, loop, pagepolicy, scheme, singleinstance, unsupported, loginargs, textmeasure, audio_backend, windowsBackendApp
"""),
  (label: "darwin-cpuOnly", flags: "--os:macosx --cpu:arm64 -d:nimiCpuOnly", imports: """
import nimi
import nimi/[ui, reactive, style]
import nimi/render/[cg, gpu, presenter]
export nimi, ui, reactive, style, cg, gpu, presenter
"""),
  (label: "linux-cpuOnly", flags: "--os:linux --cpu:amd64 -d:nimiCpuOnly", imports: """
import nimi
import nimi/[ui, reactive, style]
import nimi/render/[cairo, gpu, presenter]
export nimi, ui, reactive, style, cairo, gpu, presenter
"""),
  (label: "windows-cpuOnly", flags: "--os:windows --cpu:amd64 -d:nimiCpuOnly", imports: """
import nimi
import nimi/[ui, reactive, style]
import nimi/render/[gdi, gpu, presenter]
export nimi, ui, reactive, style, gdi, gpu, presenter
"""),
  (label: "darwin-automation", flags: "--os:macosx --cpu:arm64 -d:nimiAutomation", imports: """
import nimi
import nimi/[ui, automation]
export nimi, ui, automation
"""),
  (label: "linux-automation", flags: "--os:linux --cpu:amd64 -d:nimiAutomation", imports: """
import nimi
import nimi/[ui, automation]
export nimi, ui, automation
"""),
  (label: "windows-automation", flags: "--os:windows --cpu:amd64 -d:nimiAutomation", imports: """
import nimi
import nimi/[ui, automation]
export nimi, ui, automation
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

proc stripComment(line: string): string =
  var inStr = false
  var escaped = false
  for i, ch in line:
    if escaped:
      escaped = false
      continue
    if inStr:
      if ch == '\\':
        escaped = true
      elif ch == '"':
        inStr = false
      continue
    if ch == '"':
      inStr = true
    elif ch == '#':
      return line[0 ..< i]
  line

proc collectNimFiles(dir: string): seq[string] =
  if not dirExists(dir):
    return @[]
  for path in walkDirRec(dir):
    if path.endsWith(".nim"):
      result.add path.replace('\\', '/')
  result.sort()

proc verifyStaticGates(repoRoot: string): bool =
  var errors: seq[string]

  let srcFiles = collectNimFiles(repoRoot / "src" / "nimi")
  for absPath in srcFiles:
    let rel = relativePath(absPath, repoRoot).replace('\\', '/')
    let content = readFile(absPath)
    let fileLines = content.splitLines()

    # 1. Module line-count guard (tight limit on ui/ to prevent monoliths).
    let maxLines = if rel.startsWith("src/nimi/ui/"): 600 else: 1300
    if fileLines.len > maxLines:
      errors.add rel & ": exceeds line limit (" & $fileLines.len & " > " & $maxLines & ")"

    # 2. Import layer boundaries & forbidden patterns.
    let isPlatform = rel.startsWith("src/nimi/platform/")
    let isCore = rel.startsWith("src/nimi/core/")
    let isCli = rel.startsWith("src/nimi/cli/")

    for idx, rawLine in fileLines:
      let code = stripComment(rawLine)
      let trimmed = code.strip()
      if trimmed.len == 0:
        continue
      let lineNo = idx + 1

      if trimmed.startsWith("import ") or trimmed.startsWith("from ") or trimmed.startsWith("include "):
        if isPlatform:
          for forbidden in ["core", "ui", "render", "effects", "paths"]:
            if ("/" & forbidden) in trimmed or (" " & forbidden & " ") in (trimmed & " ") or
               ("[" & forbidden) in trimmed or (", " & forbidden) in trimmed or
               (trimmed.endsWith("." & forbidden)):
              errors.add rel & ":" & $lineNo & ": platform layer must not import `" & forbidden & "` (" & trimmed & ")"
        if isCore:
          if "../render/" in trimmed or "nimi/render/" in trimmed:
            errors.add rel & ":" & $lineNo & ": core layer must not import render (" & trimmed & ")"

      if "Channel[" in code:
        errors.add rel & ":" & $lineNo & ": forbidden stdlib Channel[T]; use nimi/core/sharedqueue"

      if isCli and "--app:gui" in code:
        errors.add rel & ":" & $lineNo & ": forbidden --app:gui flag (breaks cross-compilation / stdout)"

      if isPlatform and "Access-Control-Allow-Origin: *" in code:
        errors.add rel & ":" & $lineNo & ": forbidden wildcard CORS header"

    # 3. `=destroy` hooks must catch Exception (not narrow CatchableError).
    var inDestroy = false
    for idx, rawLine in fileLines:
      let code = stripComment(rawLine)
      let trimmed = code.strip()
      if trimmed.startsWith("proc `=destroy`"):
        inDestroy = true
        continue
      if inDestroy:
        if rawLine.len > 0 and rawLine[0] != ' ' and rawLine[0] != '\t' and trimmed.len > 0:
          inDestroy = false
        elif "except CatchableError" in code and "Exception" notin code:
          errors.add rel & ":" & $(idx + 1) & ": `=destroy` must catch Exception, not only CatchableError"

    # 4. Every non-importc `{.cdecl.}` callback proc definition in src/nimi/ must have a firewall.
    var i = 0
    while i < fileLines.len:
      let line = stripComment(fileLines[i])
      let trimmed = line.strip()
      if trimmed.startsWith("proc ") and "{." in line:
        # Gather full proc header across continuation lines up to '=' or blank/next decl.
        var sig = trimmed
        var headerEnd = i
        while headerEnd + 1 < fileLines.len and not sig.endsWith("=") and
              not sig.endsWith("= discard") and "importc" notin sig and
              fileLines[headerEnd + 1].len > 0 and fileLines[headerEnd + 1][0] in {' ', '\t'}:
          inc headerEnd
          sig.add " " & stripComment(fileLines[headerEnd]).strip()
          if sig.endsWith("="):
            break
        let lastParen = sig.rfind(')')
        let pragmaPart = if lastParen >= 0: sig[lastParen .. ^1] else: sig
        if "cdecl" in pragmaPart and "importc" notin pragmaPart and sig.endsWith("="):
          # Scan body until next top-level declaration.
          var bodyHasGuard = false
          var j = headerEnd + 1
          while j < fileLines.len:
            let bLine = fileLines[j]
            if bLine.len > 0 and bLine[0] notin {' ', '\t'} and stripComment(bLine).strip().len > 0:
              break
            let bc = stripComment(bLine)
            if "ffiFirewall" in bc or "guardedGtk4" in bc or "surfaceGuard" in bc or
               "windowGuard" in bc or "except Exception" in bc:
              bodyHasGuard = true
              break
            inc j
          if not bodyHasGuard:
            errors.add rel & ":" & $(i + 1) & ": {.cdecl.} callback missing FFI exception firewall"
          i = j
          continue
      inc i

  # Also check C/C++ files in platform/ for wildcard CORS.
  for path in walkDirRec(repoRoot / "src" / "nimi" / "platform"):
    if path.endsWith(".c") or path.endsWith(".cpp") or path.endsWith(".h"):
      let rel = relativePath(path, repoRoot).replace('\\', '/')
      let cLines = readFile(path).splitLines()
      for idx, rawLine in cLines:
        if "Access-Control-Allow-Origin: *" in rawLine:
          errors.add rel & ":" & $(idx + 1) & ": forbidden wildcard CORS header"

  if errors.len > 0:
    for err in errors:
      stderr.writeLine("GATE FAIL: " & err)
    return false
  true

proc verifyCSyntax(repoRoot: string): bool =
  let cc = findExe(getEnv("CC", "cc"))
  let cxx = findExe(getEnv("CXX", "c++"))
  if cc.len == 0:
    return true
  result = true
  var cFiles: seq[string]
  var cppFiles: seq[string]

  when defined(macosx):
    cFiles.add repoRoot / "src/nimi/platform/posix_instance.c"
    cFiles.add repoRoot / "src/nimi/render/vulkan_reference.h"
    cFiles.add repoRoot / "src/nimi/render/d3d11_reference.h"
    cFiles.add repoRoot / "src/nimi/render/composition.h"
  elif defined(linux):
    cFiles.add repoRoot / "src/nimi/platform/posix_instance.c"
    cFiles.add repoRoot / "src/nimi/render/vulkan_reference.h"
    cFiles.add repoRoot / "src/nimi/render/d3d11_reference.h"
    cFiles.add repoRoot / "src/nimi/render/composition.h"
    if fileExists("/usr/include/vulkan/vulkan.h"):
      cFiles.add repoRoot / "src/nimi/render/vulkan_reference.c"
  elif defined(windows):
    for p in walkDirRec(repoRoot / "src/nimi/platform/windows"):
      if p.endsWith(".c"):
        cFiles.add p
    cFiles.add repoRoot / "src/nimi/render/d3d11_reference.c"
    cppFiles.add repoRoot / "src/nimi/render/composition.cpp"

  for f in cFiles:
    if not fileExists(f):
      continue
    let extra = if f.endsWith(".h"): "-x c " else: ""
    let cmd = quoteShell(cc) & " -fsyntax-only -Wall " & extra & quoteShell(f)
    let (outp, code) = execCmdEx(cmd)
    if code != 0:
      stderr.writeLine("C syntax check failed for " & f & ":\n" & outp)
      result = false

  if cxx.len > 0:
    for f in cppFiles:
      if not fileExists(f):
        continue
      let cmd = quoteShell(cxx) & " -fsyntax-only -std=c++17 " & quoteShell(f)
      let (outp, code) = execCmdEx(cmd)
      if code != 0:
        stderr.writeLine("C++ syntax check failed for " & f & ":\n" & outp)
        result = false

proc osFlagsForFile(path: string): string =
  let norm = path.replace('\\', '/')
  if "/platform/linux/" in norm or norm.endsWith("/cairo.nim") or
     norm.endsWith("/vulkan.nim") or "/test_linux_" in norm or
     norm.startsWith("test_linux_"):
    "--os:linux --cpu:amd64"
  elif "/platform/windows/" in norm or norm.endsWith("/gdi.nim") or
       norm.endsWith("/d3d11.nim") or "/test_windows_" in norm or
       norm.startsWith("test_windows_") or "windows.nim" in norm:
    "--os:windows --cpu:amd64"
  elif "/platform/darwin/" in norm or norm.endsWith("/cg.nim") or
       norm.endsWith("/metal.nim") or "/test_darwin_" in norm or
       norm.startsWith("test_darwin_") or norm.endsWith("/test_metal.nim") or
       norm.endsWith("/bench_metal_window.nim") or norm.endsWith("/bench_scene.nim") or
       "/shred-metal/" in norm:
    "--os:macosx --cpu:arm64"
  else:
    ""

type
  CheckJob = object
    label: string
    exe: string
    args: seq[string]

  CheckOutcome = object
    label: string
    code: int
    output: string

  CheckPool = object
    lock: Lock
    spawnLock: Lock
    nextIdx: int
    jobs: ptr seq[CheckJob]
    outcomes: ptr seq[CheckOutcome]

proc checkWorker(pool: ptr CheckPool) {.thread.} =
  while true:
    var idx = -1
    var job: CheckJob
    withLock(pool.lock):
      if pool.nextIdx >= pool.jobs[].len:
        return
      idx = pool.nextIdx
      inc pool.nextIdx
      job = pool.jobs[][idx]

    var code = 1
    var outp = ""
    try:
      var p: Process
      withLock(pool.spawnLock):
        p = startProcess(job.exe, args = job.args,
                         options = {poUsePath, poStdErrToStdOut})
      try:
        outp = p.outputStream.readAll()
        code = waitForExit(p)
      finally:
        withLock(pool.spawnLock):
          close(p)
    except Exception as e:
      code = 1
      outp = "spawn error (" & job.exe & "): " & e.msg

    withLock(pool.lock):
      pool.outcomes[][idx] = CheckOutcome(label: job.label, code: code, output: outp)

proc runJobsParallel(jobs: seq[CheckJob], maxWorkers: int): seq[string] =
  if jobs.len == 0:
    return @[]
  when defined(windows):
    # Avoid Windows multi-threaded CreateProcess pipe/handle stalls by running
    # checks sequentially via execCmdEx with real-time progress reporting.
    for i, job in jobs:
      var cmdParts = @[quoteShell(job.exe)]
      for a in job.args:
        cmdParts.add quoteShell(a)
      let (outp, code) = execCmdEx(cmdParts.join(" "))
      if code != 0:
        result.add job.label
        stderr.writeLine("=== FAIL: " & job.label & " ===")
        stderr.write(outp)
      if ((i + 1) mod 15 == 0) or (i + 1 == jobs.len):
        echo "  checked " & $(i + 1) & "/" & $jobs.len
        stdout.flushFile()
  else:
    var jobsCopy = jobs
    var outcomes = newSeq[CheckOutcome](jobsCopy.len)
    var pool = CheckPool(nextIdx: 0, jobs: addr jobsCopy, outcomes: addr outcomes)
    initLock(pool.lock)
    initLock(pool.spawnLock)
    defer:
      deinitLock(pool.spawnLock)
      deinitLock(pool.lock)

    let workers = max(1, min(maxWorkers, jobsCopy.len))
    var threads = newSeq[Thread[ptr CheckPool]](workers)
    for i in 0 ..< workers:
      createThread(threads[i], checkWorker, addr pool)
    joinThreads(threads)

    for o in outcomes:
      if o.code != 0:
        result.add o.label
        stderr.writeLine("=== FAIL: " & o.label & " ===")
        stderr.write(o.output)

proc buildCheckJob(label, nimExe, flags, filePath: string): CheckJob =
  var args = @[
    "check",
    "--path:src",
    "--hints:off",
    "--warningAsError:UnusedImport:on",
    "--warningAsError:Deprecated:on",
  ]
  for tok in flags.splitWhitespace():
    if tok.len > 0:
      args.add tok
  args.add filePath
  CheckJob(label: label, exe: nimExe, args: args)

proc main() =
  let started = epochTime()
  let repoRoot = parentDir(parentDir(currentSourcePath()))
  setCurrentDir(repoRoot)
  let rawNim = getEnv("NIM", "nim")
  let resolvedNim = findExe(rawNim)
  let nimExe = if resolvedNim.len > 0: resolvedNim else: rawNim
  let workers = max(1, countProcessors())
  var files: seq[string]
  for arg in commandLineParams():
    if arg != "--":
      files.add arg

  if files.len > 0:
    var jobs: seq[CheckJob]
    for f in files:
      echo "=== nim check " & f & " ==="
      let norm = f.replace('\\', '/')
      if norm.endsWith("/presenter.nim"):
        for (lbl, osf) in [
          ("darwin", "--os:macosx --cpu:arm64"),
          ("linux", "--os:linux --cpu:amd64"),
          ("windows", "--os:windows --cpu:amd64"),
        ]:
          jobs.add buildCheckJob(f & " [" & lbl & "]", nimExe, osf, f)
      else:
        jobs.add buildCheckJob(f, nimExe, osFlagsForFile(f), f)
    let failed = runJobsParallel(jobs, workers)
    if failed.len > 0:
      stderr.writeLine("CHECK FAILED: " & failed.join(", "))
      quit(1)
    return

  if not verifyVersionSync(repoRoot):
    quit(1)

  echo "=== static boundary, FFI firewall & policy gates ==="
  if not verifyStaticGates(repoRoot):
    quit(1)

  echo "=== C/C++ syntax check ==="
  if not verifyCSyntax(repoRoot):
    quit(1)

  let tmpDir = getTempDir() / "nimi_check"
  createDir(tmpDir)
  var jobs: seq[CheckJob]

  for item in TargetUmbrellas:
    let probe = tmpDir / ("check_" & item.label.replace('-', '_') & ".nim")
    writeFile(probe, item.imports)
    jobs.add buildCheckJob("umbrella[" & item.label & "]", nimExe, item.flags, probe)

  # Check all examples/*/main.nim, benchmarks/*.nim, and tests/test_*.nim.
  var extraTargets: seq[string]
  if dirExists(repoRoot / "examples"):
    for kind, entry in walkDir(repoRoot / "examples"):
      if kind == pcDir:
        let mainFile = entry / "main.nim"
        if fileExists(mainFile):
          extraTargets.add relativePath(mainFile, repoRoot).replace('\\', '/')
        let exTests = entry / "tests"
        if dirExists(exTests):
          for tk, tp in walkDir(exTests):
            if tk == pcFile and tp.endsWith(".nim") and splitFile(tp).name.startsWith("test_"):
              extraTargets.add relativePath(tp, repoRoot).replace('\\', '/')
  if dirExists(repoRoot / "benchmarks"):
    for kind, entry in walkDir(repoRoot / "benchmarks"):
      if kind == pcFile and entry.endsWith(".nim"):
        extraTargets.add relativePath(entry, repoRoot).replace('\\', '/')
  if dirExists(repoRoot / "tests"):
    for kind, entry in walkDir(repoRoot / "tests"):
      if kind == pcFile and entry.endsWith(".nim") and splitFile(entry).name.startsWith("test_"):
        extraTargets.add relativePath(entry, repoRoot).replace('\\', '/')
  extraTargets.sort()

  for rel in extraTargets:
    jobs.add buildCheckJob(rel, nimExe, osFlagsForFile(rel), rel)
    if rel == "examples/envman/main.nim":
      jobs.add buildCheckJob(rel & " [windows]", nimExe, "--os:windows --cpu:amd64", rel)

  echo "=== running " & $jobs.len & " nim check jobs across " & $workers & " workers ==="
  let failed = runJobsParallel(jobs, workers)
  if failed.len > 0:
    stderr.writeLine("STATIC CHECK FAILED (" & $failed.len & "): " & failed.join(", "))
    quit(1)

  let elapsed = epochTime() - started
  echo "All static gates, C/C++ checks, 3 OS targets (+cpuOnly), examples, benchmarks, and tests passed in " &
       formatFloat(elapsed, ffDecimal, 2) & "s."

when isMainModule:
  main()
