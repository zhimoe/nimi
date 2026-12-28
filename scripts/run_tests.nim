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

import std/[algorithm, locks, os, osproc, streams, strtabs, strutils, times]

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

type
  CompilePool = object
    lock: Lock
    spawnLock: Lock
    nextIdx: int
    nimExe: string
    outDir: string
    target: string
    specs: ptr seq[TestSpec]
    failed: ptr seq[string]

  CompileWorkerArg = object
    pool: ptr CompilePool
    slot: int

proc compileWorker(arg: CompileWorkerArg) {.thread.} =
  let pool = arg.pool
  let cacheDir = pool.outDir / ("nimcache_" & pool.target & "_" & $arg.slot)
  while true:
    var spec: TestSpec
    withLock(pool.lock):
      if pool.nextIdx >= pool.specs[].len:
        return
      spec = pool.specs[][pool.nextIdx]
      inc pool.nextIdx

    let binPath = binaryPathFor(pool.outDir, spec)
    let args = @[
      "c",
      "--hints:off",
      "--path:src",
      "--nimcache:" & cacheDir,
      "-o:" & binPath,
      spec.path,
    ]
    var code = 1
    var outp = ""
    try:
      var p: Process
      withLock(pool.spawnLock):
        p = startProcess(pool.nimExe, args = args,
                         options = {poUsePath, poStdErrToStdOut})
      try:
        outp = p.outputStream.readAll()
        code = waitForExit(p)
      finally:
        withLock(pool.spawnLock):
          close(p)
    except Exception as e:
      code = 1
      outp = "compile spawn error (" & pool.nimExe & "): " & e.msg
    if code != 0:
      withLock(pool.lock):
        pool.failed[].add spec.path
        stderr.writeLine("=== COMPILE FAILED: " & spec.path & " ===")
        stderr.write(outp)

proc compileTestsParallel(nimExe, outDir, target: string,
                          specs: seq[TestSpec], maxWorkers: int): seq[string] =
  ## Compile all tests in parallel using one persistent nimcache per worker slot
  ## so stdlib and nimi modules stay warm without concurrent cache corruption.
  if specs.len == 0:
    return @[]
  when defined(windows):
    # Share one warm nimcache sequentially on Windows to avoid CreateProcess
    # multi-threaded pipe stalls while keeping stdlib/nimi modules cached.
    let cacheDir = outDir / ("nimcache_" & target & "_0")
    for i, spec in specs:
      let binPath = binaryPathFor(outDir, spec)
      let cmd = quoteShell(nimExe) & " c --hints:off --path:src" &
                " --nimcache:" & quoteShell(cacheDir) &
                " -o:" & quoteShell(binPath) & " " & quoteShell(spec.path)
      let (outp, code) = execCmdEx(cmd)
      if code != 0:
        result.add spec.path
        stderr.writeLine("=== COMPILE FAILED: " & spec.path & " ===")
        stderr.write(outp)
      if ((i + 1) mod 10 == 0) or (i + 1 == specs.len):
        echo "  compiled " & $(i + 1) & "/" & $specs.len
        stdout.flushFile()
  else:
    var specsCopy = specs
    var failed: seq[string]
    var pool = CompilePool(
      nextIdx: 0,
      nimExe: nimExe,
      outDir: outDir,
      target: target,
      specs: addr specsCopy,
      failed: addr failed,
    )
    initLock(pool.lock)
    initLock(pool.spawnLock)
    defer:
      deinitLock(pool.spawnLock)
      deinitLock(pool.lock)

    let workers = max(1, min(maxWorkers, specsCopy.len))
    var threads = newSeq[Thread[CompileWorkerArg]](workers)
    for i in 0 ..< workers:
      createThread(threads[i], compileWorker, CompileWorkerArg(pool: addr pool, slot: i))
    joinThreads(threads)
    result = failed

type
  DrainArg = object
    stream: Stream
    buf: ptr string

proc drainStreamWorker(arg: DrainArg) {.thread.} =
  try:
    arg.buf[] = arg.stream.readAll()
  except Exception:
    discard

proc runSingleTest(repoRoot, outDir: string, spec: TestSpec,
                   timeoutSec: int, spawnLock: ptr Lock): RunResult =
  let binPath = binaryPathFor(outDir, spec)
  let started = epochTime()
  var p: Process
  try:
    withLock(spawnLock[]):
      if spec.fixture.len == 0:
        p = startProcess(binPath, workingDir = repoRoot, options = {poStdErrToStdOut})
      else:
        var env = newStringTable()
        for k, v in envPairs():
          env[k] = v
        env["NIMI_TEST_BIN"] = binPath
        let testDir = repoRoot / parentDir(spec.path)
        p = startProcess(spec.fixture, workingDir = testDir, env = env,
                         options = {poStdErrToStdOut, poEvalCommand})
  except Exception as e:
    return RunResult(
      spec: spec,
      ok: false,
      timedOut: false,
      skippedCases: 0,
      durationSec: epochTime() - started,
      output: "run spawn error: " & e.msg,
    )

  var outText = ""
  var drainer: Thread[DrainArg]
  createThread(drainer, drainStreamWorker, DrainArg(stream: p.outputStream, buf: addr outText))

  var timedOut = false
  while running(p):
    if epochTime() - started >= float(timeoutSec):
      timedOut = true
      try: terminate(p)
      except Exception: discard
      sleep(100)
      if running(p):
        try: kill(p)
        except Exception: discard
      break
    sleep(10)

  let code = waitForExit(p)
  joinThread(drainer)
  withLock(spawnLock[]):
    close(p)

  let elapsed = epochTime() - started
  let skipped = countSkipped(outText)
  result = RunResult(
    spec: spec,
    ok: (not timedOut) and (code == 0),
    timedOut: timedOut,
    skippedCases: skipped,
    durationSec: elapsed,
    output: outText,
  )

type
  RunPool = object
    lock: Lock
    spawnLock: Lock
    nextIdx: int
    repoRoot: string
    outDir: string
    timeoutSec: int
    specs: ptr seq[TestSpec]
    results: ptr seq[RunResult]

proc runWorker(pool: ptr RunPool) {.thread.} =
  while true:
    acquire(pool.lock)
    let idx = pool.nextIdx
    if idx >= pool.specs[].len:
      release(pool.lock)
      return
    inc pool.nextIdx
    let spec = pool.specs[][idx]
    release(pool.lock)

    let res = runSingleTest(pool.repoRoot, pool.outDir, spec, pool.timeoutSec,
                            addr pool.spawnLock)
    acquire(pool.lock)
    pool.results[][idx] = res
    if res.timedOut:
      echo "[TIMEOUT " & formatFloat(res.durationSec, ffDecimal, 2) & "s] " & res.spec.path
    else:
      let skipTag = if res.skippedCases > 0: " (" & $res.skippedCases & " skipped)" else: ""
      let statusTag = if res.ok: "PASS" else: "FAIL"
      echo "[" & statusTag & " " & formatFloat(res.durationSec, ffDecimal, 2) & "s] " &
           res.spec.path & skipTag
    stdout.flushFile()
    release(pool.lock)

proc runBatch(repoRoot, outDir: string, specs: seq[TestSpec],
              maxWorkers, timeoutSec: int): seq[RunResult] =
  if specs.len == 0:
    return @[]
  var specsCopy = specs
  var results = newSeq[RunResult](specsCopy.len)
  var pool = RunPool(
    nextIdx: 0,
    repoRoot: repoRoot,
    outDir: outDir,
    timeoutSec: timeoutSec,
    specs: addr specsCopy,
    results: addr results,
  )
  initLock(pool.lock)
  initLock(pool.spawnLock)
  defer:
    deinitLock(pool.spawnLock)
    deinitLock(pool.lock)

  let workers = max(1, min(maxWorkers, specsCopy.len))
  var threads = newSeq[Thread[ptr RunPool]](workers)
  for i in 0 ..< workers:
    createThread(threads[i], runWorker, addr pool)
  joinThreads(threads)
  result = results

proc main() =
  let totalStarted = epochTime()
  let repoRoot = parentDir(parentDir(currentSourcePath()))
  setCurrentDir(repoRoot)
  let rawNim = getEnv("NIM", "nim")
  let resolvedNim = findExe(rawNim)
  let nimExe = if resolvedNim.len > 0: resolvedNim else: rawNim
  var target = hostTarget()
  var listOnly = false
  var coreOnly = false
  var jobs =
    when defined(windows): 1
    else: max(1, countProcessors())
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
