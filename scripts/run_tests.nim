## Cross-platform test discovery and runner for Nimi.
##
## Convention (overridable via `## @platforms:` in the first 15 lines):
## - `test_darwin_*.nim`  -> darwin
## - `test_linux_*.nim`   -> linux
## - `test_windows_*.nim` -> windows
## - `test_*.nim`         -> darwin,linux,windows
## Optional `## @fixture: <cmd>` compiles the test binary without `-r` and runs
## `<cmd>` in the test file's directory with `NIMI_TEST_BIN` set to the binary.

import std/[algorithm, os, osproc, strtabs, strutils]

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

type TestSpec = object
  path: string
  stem: string
  platforms: seq[string]
  fixture: string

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

proc main() =
  let repoRoot = parentDir(parentDir(currentSourcePath()))
  setCurrentDir(repoRoot)
  let nimExe = getEnv("NIM", "nim")
  var target = hostTarget()
  var listOnly = false
  var coreOnly = false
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
  var failed: seq[string]

  for spec in selected:
    echo "=== " & spec.path & " ==="
    stdout.flushFile()
    let exeExt = when defined(windows): ".exe" else: ""
    let binPath =
      if spec.fixture.len > 0 and not defined(windows):
        "/tmp" / ("nimi_" & spec.stem)
      else:
        outDir / ("nimi_" & spec.stem & exeExt)
    if spec.fixture.len == 0:
      let cmd = quoteShell(nimExe) & " c -r --hints:off --path:src -o:" &
                quoteShell(binPath) & " " & quoteShell(spec.path)
      let code = execCmd(cmd)
      if code != 0:
        failed.add spec.path
    else:
      let compileCmd = quoteShell(nimExe) & " c --hints:off --path:src -o:" &
                       quoteShell(binPath) & " " & quoteShell(spec.path)
      if execCmd(compileCmd) != 0:
        failed.add spec.path
        continue
      var env = newStringTable()
      for k, v in envPairs():
        env[k] = v
      env["NIMI_TEST_BIN"] = binPath
      let testDir = repoRoot / parentDir(spec.path)
      let p = startProcess(spec.fixture, workingDir = testDir, env = env,
                           options = {poParentStreams, poEvalCommand})
      let code = waitForExit(p)
      close(p)
      if code != 0:
        failed.add spec.path

  if failed.len > 0:
    stderr.writeLine("FAILED TESTS (" & $failed.len & "): " & failed.join(", "))
    quit(1)
  echo "All " & $selected.len & " test files passed (" & target & ")."

when isMainModule:
  main()
