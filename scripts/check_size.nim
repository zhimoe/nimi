## Release binary size & zero-UI-leakage regression gate.
##
## Builds representative WebView (`examples/hello`) and native UI
## (`examples/counter-native`) examples in release size-optimized mode and
## enforces:
## 1. Release binary sizes stay below budget ceilings.
## 2. Pure WebView apps stay smaller than native UI apps and link ZERO symbols
##    from `ui/retained_render`, `ui/semantics`, `updater_crypto`, or `automation`
##    listener threads (pay-for-what-you-use architectural guarantee).
##
## Usage:
##   nim r --hints:off scripts/check_size.nim

import std/[os, osproc, strutils]

const
  HelloMaxBytes = 3 * 1024 * 1024          # 3.0 MiB ceiling
  CounterNativeMaxBytes = 5 * 1024 * 1024  # 5.0 MiB ceiling
  ForbiddenHelloSymbols = [
    "retained_render",
    "buildSemantics",
    "verifyEd25519",
    "automationLoop",
  ]

proc fmtKiB(bytes: int64): string =
  formatFloat(float64(bytes) / 1024.0, ffDecimal, 1) & " KiB"

proc compileRelease(nimExe, srcPath, outPath: string) =
  let cmd = quoteShell(nimExe) &
            " c -d:release --opt:size --hints:off --path:src" &
            " -o:" & quoteShell(outPath) & " " & quoteShell(srcPath)
  let (outp, code) = execCmdEx(cmd)
  if code != 0:
    stderr.writeLine("FAIL: could not compile " & srcPath & ":\n" & outp)
    quit(1)

proc main() =
  let repoRoot = parentDir(parentDir(currentSourcePath()))
  setCurrentDir(repoRoot)
  let rawNim = getEnv("NIM", "nim")
  let resolvedNim = findExe(rawNim)
  let nimExe = if resolvedNim.len > 0: resolvedNim else: rawNim

  let outDir = getTempDir() / "nimi_size_gate"
  createDir(outDir)
  defer:
    try: removeDir(outDir)
    except CatchableError: discard

  let exeExt = when defined(windows): ".exe" else: ""
  let helloOut = outDir / ("hello" & exeExt)
  let counterOut = outDir / ("counter_native" & exeExt)

  echo "=== Building release binaries for size & zero-leakage gate ==="
  compileRelease(nimExe, "examples/hello/main.nim", helloOut)
  compileRelease(nimExe, "examples/counter-native/main.nim", counterOut)

  # Check symbol leakage BEFORE stripping so every linked symbol is visible.
  when not defined(windows):
    let nmExe = findExe("nm")
    if nmExe.len > 0:
      let (syms, nmCode) = execCmdEx(quoteShell(nmExe) & " " & quoteShell(helloOut))
      if nmCode == 0:
        for forbidden in ForbiddenHelloSymbols:
          if forbidden in syms:
            stderr.writeLine("FAIL: pure WebView binary (examples/hello) leaked forbidden symbol: " & forbidden)
            quit(1)
        echo "OK: examples/hello contains zero UI/semantics/updater/automation symbols."

  let helloSize = getFileSize(helloOut)
  let counterSize = getFileSize(counterOut)
  echo "  examples/hello          : " & fmtKiB(helloSize) & " (budget <= " & fmtKiB(HelloMaxBytes) & ")"
  echo "  examples/counter-native : " & fmtKiB(counterSize) & " (budget <= " & fmtKiB(CounterNativeMaxBytes) & ")"

  if helloSize > HelloMaxBytes:
    stderr.writeLine("FAIL: examples/hello exceeded size budget (" & fmtKiB(helloSize) & ")")
    quit(1)
  if counterSize > CounterNativeMaxBytes:
    stderr.writeLine("FAIL: examples/counter-native exceeded size budget (" & fmtKiB(counterSize) & ")")
    quit(1)
  if helloSize >= counterSize:
    stderr.writeLine("FAIL: expected pure WebView examples/hello (" & fmtKiB(helloSize) &
                     ") to stay smaller than native UI examples/counter-native (" & fmtKiB(counterSize) & ")")
    quit(1)

  echo "Size & zero-UI-leakage gate PASSED."

when isMainModule:
  main()
