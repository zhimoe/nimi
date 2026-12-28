## Project `nimi.json` configuration, compiler flags, and shared CLI helpers.

import std/[json, os, osproc, strutils]

import ../[env, paths]

type
  FileType* = object
    extension*, mime*, name*: string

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
    linuxNativeOnly*: bool
    beforeBuildCommand*: string
    devCommand*: string
    devUrl*: string
    watchDirs*: seq[string]
    resources*: seq[string]
    urlSchemes*: seq[string]
    fileTypes*: seq[FileType]
    requiresWebView2*: bool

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

const AllowedMemoryManagers* = [
  "", "atomicArc", "arc", "orc", "refc", "markAndSweep", "none"
]

proc validateMemoryManager*(mm: string) =
  if mm notin AllowedMemoryManagers:
    raise fail("Invalid memory manager (mm): " & mm &
               " (allowed: atomicArc, arc, orc, refc, markAndSweep, none)")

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
  validateMemoryManager(result.mm)
  result.nimFlags = strSeqField(node, "nimFlags")
  result.beforeBuildCommand = strField(node, "beforeBuildCommand", "")
  result.devCommand = strField(node, "devCommand", "")
  result.devUrl = strField(node, "devUrl", "")
  result.watchDirs = strSeqField(node, "watchDirs")
  let macos = node{"macos"}
  result.icon = strField(node, "icon", "resources/icon.png")
  let linuxOptions = node{"linux"}
  result.linuxNativeOnly = linuxOptions != nil and linuxOptions.kind == JObject and
    linuxOptions.hasKey("webView") and not linuxOptions["webView"].getBool(true)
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
  result.requiresWebView2 = not (windows != nil and windows.kind == JObject and
    windows.hasKey("webView2") and not windows["webView2"].getBool(true))
  let fileTypes = node{"fileTypes"}
  if fileTypes != nil:
    if fileTypes.kind != JArray:
      raise fail("fileTypes must be an array")
    var extensions: seq[string]
    for item in fileTypes:
      let extension = strField(item, "extension", "").toLowerAscii()
      let mime = strField(item, "mime", "")
      let description = strField(item, "name", result.name)
      let mimeParts = mime.split('/')
      if extension.len == 0 or not extension.allCharsInSet({'a'..'z', '0'..'9', '-', '_'}) or
          extension in extensions or mimeParts.len != 2 or mimeParts[0].len == 0 or
          mimeParts[1].len == 0 or not mime.allCharsInSet({'a'..'z', '0'..'9', '/', '.', '+', '-', '_'}) or
          description.len == 0 or description.find({'\0', '\r', '\n'}) >= 0:
        raise fail("Invalid or duplicate file type: " & extension)
      extensions.add extension
      result.fileTypes.add FileType(extension: extension, mime: mime, name: description)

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
    validateMemoryManager(cfg.mm)
    flags.add quoteShell("--mm:" & cfg.mm)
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
