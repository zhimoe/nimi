## Project `nimi.json` configuration, compiler flags, and shared CLI helpers.

import std/[json, os, osproc, strutils]

import ../[env, paths]

type
  Config* = object
    name*: string
    slug*: string
    identifier*: string
    version*: string
    main*: string
    bindings*: string
    outDir*: string
    projectDir*: string
    icon*: string
    windowsIcon*: string
    signingIdentity*: string
    dmgTitle*: string
    notarize*: bool
    keychainProfile*: string
    entitlements*: string
    mm*: string
    nimFlags*: seq[string]
    beforeBuildCommand*: string
    devCommand*: string
    devUrl*: string
    watchDirs*: seq[string]
    resources*: seq[string]
    urlSchemes*: seq[string]

proc fail*(msg: string): ref CatchableError =
  newException(CatchableError, msg)

proc libraryPath*(): string =
  let fromEnv = getEnv(EnvNimiLib)
  if fromEnv.len > 0:
    return absolutePath(fromEnv)
  let local = getAppDir() / "src"
  if dirExists(local):
    return local
  result = "src"

proc runChecked*(cmd: string, workingDir: string = ""): string =
  let (output, code) = execCmdEx(cmd, workingDir = workingDir)
  if code != 0:
    stderr.write(output)
    raise fail("command failed (" & $code & "): " & cmd)
  result = output

proc strSeqField(node: JsonNode, key: string): seq[string] =
  let arr = node{key}
  if arr != nil and arr.kind == JArray:
    for item in arr:
      if item.kind == JString and item.getStr.len > 0:
        result.add item.getStr

proc loadConfig*(dir: string): Config =
  result.projectDir = absolutePath(dir)
  let path = result.projectDir / "nimi.json"
  if not fileExists(path):
    raise fail("nimi.json not found in " & result.projectDir)
  let node = parseFile(path)
  proc strField(n: JsonNode, key, default: string): string =
    if n != nil and n.kind == JObject and n.hasKey(key) and n[key].kind == JString:
      n[key].getStr(default)
    else:
      default
  result.name = strField(node, "name", "Nimi")
  result.slug = strField(node, "slug",
    sanitizeSlug(result.name, allowExtra = {}, fallback = ""))
  result.identifier = strField(node, "identifier", "com.example." & result.slug)
  result.version = strField(node, "version", "0.1.0")
  result.main = strField(node, "main", "src/main.nim")
  result.bindings = strField(node, "bindings", "frontend/nimi.ts")
  result.outDir = strField(node, "out", "dist")
  result.mm = strField(node, "mm", "")
  result.nimFlags = strSeqField(node, "nimFlags")
  result.beforeBuildCommand = strField(node, "beforeBuildCommand", "")
  result.devCommand = strField(node, "devCommand", "")
  result.devUrl = strField(node, "devUrl", "")
  result.watchDirs = strSeqField(node, "watchDirs")
  let macos = node{"macos"}
  result.icon = strField(node, "icon", "resources/icon.png")
  let windows = node{"windows"}
  result.windowsIcon = strField(windows, "icon", result.icon)
  result.signingIdentity = strField(macos, "signingIdentity", "-")
  result.dmgTitle = strField(macos, "dmgTitle", result.name)
  result.notarize = macos != nil and macos.kind == JObject and
    macos.hasKey("notarize") and macos["notarize"].getBool(false)
  result.keychainProfile = strField(macos, "keychainProfile", "")
  result.entitlements = strField(macos, "entitlements", "")
  result.resources = strSeqField(node, "resources")
  result.urlSchemes = strSeqField(node, "urlSchemes")

proc nimCompilerFlags*(cfg: Config, release: bool): string =
  var flags: seq[string]
  if release:
    flags.add "-d:release"
  flags.add "--hints:off"
  flags.add "--threads:on"
  # Respect explicit `mm` in nimi.json or project `config.nims` if it sets `--mm:`.
  var projectSetsMm = false
  let nimsPath = cfg.projectDir / "config.nims"
  if fileExists(nimsPath):
    try:
      let body = readFile(nimsPath)
      if "--mm:" in body:
        projectSetsMm = true
    except CatchableError:
      discard
  if cfg.mm.len > 0:
    flags.add "--mm:" & cfg.mm
  elif not projectSetsMm:
    flags.add "--mm:atomicArc"
  for extra in cfg.nimFlags:
    flags.add quoteShell(extra)
  flags.add "--path:" & quoteShell(libraryPath())
  flags.join(" ")

proc runBeforeBuild*(cfg: Config) =
  if cfg.beforeBuildCommand.len > 0:
    echo "Running beforeBuildCommand: " & cfg.beforeBuildCommand
    discard runChecked(cfg.beforeBuildCommand, workingDir = cfg.projectDir)

proc copyResources*(cfg: Config, dstDir: string) =
  for res in cfg.resources:
    let src = if isAbsolute(res): res else: cfg.projectDir / res
    let dst = dstDir / lastPathPart(src)
    if dirExists(src):
      if dirExists(dst):
        removeDir(dst)
      copyDir(src, dst)
    elif fileExists(src):
      copyFile(src, dst)
