## Cross-platform test discovery and parallel runner for Nimi.
##
## Convention (overridable via `## @platforms:` in the first 15 lines):
## - `test_darwin_*.nim`  -> darwin
## - `test_linux_*.nim`   -> linux
## - `test_windows_*.nim` -> windows
## - `test_*.nim`         -> darwin,linux,windows
## Optional `## @fixture: <cmd>` compiles the test binary without `-r` and runs
## `<cmd>` in the test file's directory with `NIMI_TEST_BIN` set to the binary.
##
## Options:
##   --list            List matching test files without running
##   --core-only       Only run tests under `tests/` (skip `examples/*/tests`)
##   --target:<os>     Override target platform (darwin|linux|windows)
##   --jobs:<N>        Max parallel compile/test workers (default: CPU count)
##   --timeout:<sec>   Per-test execution timeout in seconds (default: 60)

import std/[algorithm, os, osproc, strtabs, strutils, times]

proc hostTarget(): string =
  when defined(macosx): "darwin"
  elif defined(linux): "linux"
  elif defined(windows): "windows"
  else: "unknown"

proc defaultPlatforms(stem: string): seq[string] =
  if stem.startsWith("test_darwin_"): @["darwin"]
  elif stem.startsWith("test_linux_"): @["linux"]
  elif stem.startsWith("test_windows_"): @["windows"]
  else: @["darwin", "linux", "windows"]

type
  TestSpec = object
    path: string
    stem: string
    platforms: seq[string]
    fixture: string
    serial: bool

  RunResult = object
    spec: TestSpec
    ok: bool
    timedOut: bool
    skippedCases: int
    durationSec: float
    output: string

proc needsSerialExecution(stem, fixture: string): bool =
  ## Tests that interact with shared desktop/window-server/clipboard/audio/D-Bus
  ## globals run sequentially after parallel compilation to avoid host interference.
  if fixture.len > 0:
    return true
  if stem.startsWith("test_darwin_") or stem.startsWith("test_linux_") or
     stem.startsWith("test_windows_"):
    return true
  stem in [
    "test_eval_and_range_webview",
    "test_metal",
    "test_audio",
    "test_login_and_single_instance",
  ]

proc parseSpec(absPath, relPath: string): TestSpec =
  let stem = splitFile(relPath).name
  result = TestSpec(path: relPath.replace('\\', '/'), stem: stem,
                    platforms: defaultPlatforms(stem))
  var lineCount = 0
  for line in lines(absPath):
    inc lineCount
    if lineCount > 15:
      break
    let trimmed = line.strip()
    if trimmed.startsWith("## @platforms:"):
      let raw = trimmed["## @platforms:".len .. ^1].strip().toLowerAscii()
      if raw == "all":
        result.platforms = @["darwin", "linux", "windows"]
      else:
        result.platforms = @[]
        for item in raw.split(','):
          let p = item.strip()
          if p.len > 0:
            result.platforms.add p
    elif trimmed.startsWith("## @fixture:"):
      result.fixture = trimmed["## @fixture:".len .. ^1].strip()
  result.serial = needsSerialExecution(result.stem, result.fixture)

proc discoverTests(repoRoot: string, coreOnly: bool): seq[TestSpec] =
  var dirs = @[repoRoot / "tests"]
  if not coreOnly:
    let examplesDir = repoRoot / "examples"
    if dirExists(examplesDir):
      var exampleTestDirs: seq[string]
      for kind, entry in walkDir(examplesDir):
        if kind == pcDir and dirExists(entry / "tests"):
          exampleTestDirs.add(entry / "tests")
      exampleTestDirs.sort()
      dirs.add exampleTestDirs

  for dir in dirs:
    if not dirExists(dir):
      continue
    var files: seq[string]
    for kind, path in walkDir(dir):
      if kind == pcFile:
        let (_, name, ext) = splitFile(path)
        if ext == ".nim" and name.startsWith("test_"):
          files.add relativePath(path, repoRoot)
    files.sort()
    for rel in files:
      result.add parseSpec(repoRoot / rel, rel)

proc matchesFilters(spec: TestSpec, filters: seq[string]): bool =
  if filters.len == 0:
    return true
  let hay = spec.path.toLowerAscii()
  for f in filters:
    if f.toLowerAscii() in hay:
      return true
  false

proc countSkipped(output: string): int =
  for line in output.splitLines():
    if "[SKIPPED]" in line:
      inc result

proc binaryPathFor(outDir: string, spec: TestSpec): string =
  let exeExt = when defined(windows): ".exe" else: ""
  outDir / ("nimi_" & spec.stem & exeExt)

proc compileTestsParallel(nimExe, outDir, target: string,
                          specs: seq[TestSpec], maxWorkers: int): seq[string] =
  ## Compile all tests in parallel using one persistent nimcache per worker slot
  ## so stdlib and nimi modules stay warm without concurrent cache corruption.
  let workers = max(1, min(maxWorkers, specs.len))
  var freeSlots: seq[int]
  for i in 0 ..< workers:
    freeSlots.add i

  type ActiveCompile = object
    spec: TestSpec
    slot: int
    procObj: Process
    logPath: string
    started: float

  var active: seq[ActiveCompile]
  var nextIdx = 0
  let logDir = outDir / "compile_logs"
  createDir(logDir)

  while nextIdx < specs.len or active.len > 0:
    while freeSlots.len > 0 and nextIdx < specs.len:
      let slot = freeSlots.pop()
      let spec = specs[nextIdx]
      inc nextIdx
      let cacheDir = outDir / ("nimcache_" & target & "_" & $slot)
      let binPath = binaryPathFor(outDir, spec)
      let logPath = logDir / (spec.stem & ".log")
      let cmd = quoteShell(nimExe) & " c --hints:off --path:src" &
                " --nimcache:" & quoteShell(cacheDir) &
                " -o:" & quoteShell(binPath) & " " & quoteShell(spec.path) &
                " > " & quoteShell(logPath) & " 2>&1"
      let p = startProcess(cmd, options = {poEvalCommand})
      active.add ActiveCompile(spec: spec, slot: slot, procObj: p,
                               logPath: logPath, started: epochTime())

    var still: seq[ActiveCompile]
    var progressed = false
    for item in active:
      if running(item.procObj):
        still.add item
      else:
        let code = waitForExit(item.procObj)
        close(item.procObj)
        freeSlots.add item.slot
        progressed = true
        if code != 0:
          result.add item.spec.path
          stderr.writeLine("=== COMPILE FAILED: " & item.spec.path & " ===")
          if fileExists(item.logPath):
            stderr.write(readFile(item.logPath))
        if fileExists(item.logPath):
          removeFile(item.logPath)
    active = still
    if not progressed and active.len > 0:
      sleep(15)

proc runBatch(repoRoot, outDir: string, specs: seq[TestSpec],
              maxWorkers, timeoutSec: int): seq[RunResult] =
  if specs.len == 0:
    return @[]
  let workers = max(1, min(maxWorkers, specs.len))
  let logDir = outDir / "run_logs"
  createDir(logDir)

  type ActiveRun = object
    spec: TestSpec
    procObj: Process
    logPath: string
    started: float

  var active: seq[ActiveRun]
  var nextIdx = 0

  while nextIdx < specs.len or active.len > 0:
    while active.len < workers and nextIdx < specs.len:
      let spec = specs[nextIdx]
      inc nextIdx
      let binPath = binaryPathFor(outDir, spec)
      let logPath = logDir / (spec.stem & ".log")
      var p: Process
      if spec.fixture.len == 0:
        let cmd = quoteShell(binPath) & " > " & quoteShell(logPath) & " 2>&1"
        p = startProcess(cmd, workingDir = repoRoot, options = {poEvalCommand})
      else:
        var env = newStringTable()
        for k, v in envPairs():
          env[k] = v
        env["NIMI_TEST_BIN"] = binPath
        let testDir = repoRoot / parentDir(spec.path)
        let cmd = spec.fixture & " > " & quoteShell(logPath) & " 2>&1"
        p = startProcess(cmd, workingDir = testDir, env = env, options = {poEvalCommand})
      active.add ActiveRun(spec: spec, procObj: p, logPath: logPath,
                           started: epochTime())

    var still: seq[ActiveRun]
    var progressed = false
    let now = epochTime()
    for item in active:
      if running(item.procObj):
        if now - item.started >= float(timeoutSec):
          try: terminate(item.procObj)
          except Exception: discard
          sleep(100)
          if running(item.procObj):
            try: kill(item.procObj)
            except Exception: discard
          discard waitForExit(item.procObj)
          close(item.procObj)
          progressed = true
          let outText = if fileExists(item.logPath): readFile(item.logPath) else: ""
          if fileExists(item.logPath): removeFile(item.logPath)
          let elapsed = epochTime() - item.started
          let res = RunResult(spec: item.spec, ok: false, timedOut: true,
                              skippedCases: countSkipped(outText),
                              durationSec: elapsed, output: outText)
          echo "[TIMEOUT " & formatFloat(elapsed, ffDecimal, 2) & "s] " & item.spec.path
          stdout.flushFile()
          result.add res
        else:
          still.add item
      else:
        let code = waitForExit(item.procObj)
        close(item.procObj)
        progressed = true
        let outText = if fileExists(item.logPath): readFile(item.logPath) else: ""
        if fileExists(item.logPath): removeFile(item.logPath)
        let elapsed = epochTime() - item.started
        let skipped = countSkipped(outText)
        let ok = code == 0
        let skipTag = if skipped > 0: " (" & $skipped & " skipped)" else: ""
        let statusTag = if ok: "PASS" else: "FAIL"
        echo "[" & statusTag & " " & formatFloat(elapsed, ffDecimal, 2) & "s] " &
             item.spec.path & skipTag
        stdout.flushFile()
        result.add RunResult(spec: item.spec, ok: ok, timedOut: false,
                             skippedCases: skipped, durationSec: elapsed,
                             output: outText)
    active = still
    if not progressed and active.len > 0:
      sleep(10)

proc main() =
  let totalStarted = epochTime()
  let repoRoot = parentDir(parentDir(currentSourcePath()))
  setCurrentDir(repoRoot)
  let nimExe = getEnv("NIM", "nim")
  var target = hostTarget()
  var listOnly = false
  var coreOnly = false
  var jobs = max(1, countProcessors())
  var timeoutSec = parseInt(getEnv("NIMI_TEST_TIMEOUT", "60"))
  var filters: seq[string]

  for arg in commandLineParams():
    if arg == "--list":
      listOnly = true
    elif arg == "--core-only":
      coreOnly = true
    elif arg.startsWith("--target:"):
      target = arg["--target:".len .. ^1].toLowerAscii()
    elif arg.startsWith("--target="):
      target = arg["--target=".len .. ^1].toLowerAscii()
    elif arg.startsWith("--jobs:"):
      jobs = max(1, parseInt(arg["--jobs:".len .. ^1]))
    elif arg.startsWith("--jobs="):
      jobs = max(1, parseInt(arg["--jobs=".len .. ^1]))
    elif arg.startsWith("-j:"):
      jobs = max(1, parseInt(arg["-j:".len .. ^1]))
    elif arg.startsWith("-j="):
      jobs = max(1, parseInt(arg["-j=".len .. ^1]))
    elif arg.startsWith("--timeout:"):
      timeoutSec = max(1, parseInt(arg["--timeout:".len .. ^1]))
    elif arg.startsWith("--timeout="):
      timeoutSec = max(1, parseInt(arg["--timeout=".len .. ^1]))
    elif arg == "--":
      discard
    else:
      filters.add arg

  let allSpecs = discoverTests(repoRoot, coreOnly)
  var selected: seq[TestSpec]
  for spec in allSpecs:
    if target in spec.platforms and matchesFilters(spec, filters):
      selected.add spec

  if listOnly:
    for spec in selected:
      echo spec.path
    return

  if selected.len == 0:
    stderr.writeLine("No matching tests found for target=" & target)
    quit(1)

  let outDir = getTempDir() / "nimi_tests"
  createDir(outDir)

  echo "=== compiling " & $selected.len & " test(s) across " & $min(jobs, selected.len) & " worker(s) ==="
  stdout.flushFile()
  let compileStarted = epochTime()
  let compileFailed = compileTestsParallel(nimExe, outDir, target, selected, jobs)
  let compileElapsed = epochTime() - compileStarted
  echo "Compiled in " & formatFloat(compileElapsed, ffDecimal, 2) & "s."

  var parallelSpecs: seq[TestSpec]
  var serialSpecs: seq[TestSpec]
  for spec in selected:
    if spec.path in compileFailed:
      continue
    if spec.serial:
      serialSpecs.add spec
    else:
      parallelSpecs.add spec

  var results: seq[RunResult]
  if parallelSpecs.len > 0:
    results.add runBatch(repoRoot, outDir, parallelSpecs, jobs, timeoutSec)
  if serialSpecs.len > 0:
    results.add runBatch(repoRoot, outDir, serialSpecs, 1, timeoutSec)

  var failed = compileFailed
  var totalSkipped = 0
  for r in results:
    totalSkipped += r.skippedCases
    if not r.ok:
      failed.add r.spec.path
      stderr.writeLine("=== OUTPUT: " & r.spec.path &
        (if r.timedOut: " (TIMED OUT after " & $timeoutSec & "s)" else: "") & " ===")
      stderr.write(r.output)

  let totalElapsed = epochTime() - totalStarted
  if failed.len > 0:
    stderr.writeLine("FAILED TESTS (" & $failed.len & "): " & failed.join(", "))
    quit(1)
  let skipSummary = if totalSkipped > 0: ", " & $totalSkipped & " skipped case(s)" else: ""
  echo "All " & $selected.len & " test files passed (" & target & skipSummary & ") in " &
       formatFloat(totalElapsed, ffDecimal, 2) & "s."

when isMainModule:
  main()
