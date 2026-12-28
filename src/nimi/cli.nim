## The `nimi` CLI entrypoint and public packaging helpers.

import std/[os, strutils]

import ./version
import ./cli/[build_linux, build_macos, build_windows, config, dev, doctor,
              generate, init, winres]

export config, generate, winres, build_macos, build_linux

const
  Version* = NimiVersion
  HelpText = """nimi — desktop apps in Nim

Usage:
  nimi init [dir] [--native]
  nimi generate [dir]
  nimi dev [dir]
  nimi build [dir] [--target:windows-amd64|windows-arm64] [--portable] [--installer]
  nimi doctor
  nimi version
  nimi help

A project has a nimi.json at its root. See src/nimi/cli/README.md and docs/README.md.
"""

proc parseBuildArgs*(args: openArray[string]): tuple[
    target: string, portable, installer: bool] =
  var sawPositional = false
  for arg in args:
    if arg.startsWith("--target:"):
      result.target = arg["--target:".len .. ^1]
    elif arg.startsWith("--target="):
      result.target = arg["--target=".len .. ^1]
    elif arg == "--portable":
      result.portable = true
    elif arg == "--installer":
      result.installer = true
    elif arg.startsWith("-"):
      raise fail("unknown build option: " & arg)
    elif not sawPositional:
      sawPositional = true
    else:
      raise fail("unexpected build argument: " & arg)
  if result.target.len > 0 and
      result.target notin ["windows", "windows-amd64", "windows-x64", "windows-arm64"]:
    raise fail("unsupported build target: " & result.target &
               " (supported: windows-amd64, windows-arm64)")

proc runBuild(dir: string, args: seq[string]) =
  let parsed = parseBuildArgs(args)
  let target = parsed.target
  let portable = parsed.portable
  let installer = parsed.installer

  if target in ["windows", "windows-amd64", "windows-x64"]:
    when defined(windows) and defined(amd64):
      runBuildWindows(dir, portable, installer)
    else:
      runBuildWindowsCross(dir, "amd64", portable, installer)
    return
  elif target == "windows-arm64":
    when defined(windows) and defined(arm64):
      runBuildWindows(dir, portable, installer)
    else:
      runBuildWindowsCross(dir, "arm64", portable, installer)
    return

  when defined(windows):
    runBuildWindows(dir, portable, installer)
  elif defined(macosx):
    runBuildMacos(dir)
  elif defined(linux):
    runBuildLinux(dir)
  else:
    raise fail("nimi build does not support this platform")

proc main() =
  let args = commandLineParams()
  if args.len == 0 or args[0] in ["help", "--help", "-h"]:
    echo HelpText
    return
  let cmd = args[0]
  let dir = if args.len > 1 and not args[1].startsWith("-"): args[1] else: "."
  try:
    case cmd
    of "version", "--version", "-v":
      echo "nimi " & Version
    of "doctor":
      runDoctor()
    of "generate", "gen":
      runGenerate(dir)
    of "build":
      runBuild(dir, args[1 .. ^1])
    of "dev":
      runDev(dir)
    of "init":
      runInit(dir, "--native" in args)
    else:
      echo "unknown command: " & cmd
      echo HelpText
      quit(2)
  except CatchableError as e:
    stderr.writeLine("nimi: " & e.msg)
    quit(1)

when isMainModule:
  main()
