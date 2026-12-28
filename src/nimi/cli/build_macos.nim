## `nimi build` for macOS: `.app` bundle, dylib rebasing, codesign, DMG, notarization.

import std/[os, osproc, strutils, tables, tempfiles, xmltree]

import ./config

proc makeIcns(cfg: Config, resourcesDir: string): string =
  let iconPath = absolutePath(cfg.projectDir / cfg.icon)
  if not fileExists(iconPath):
    return ""
  if iconPath.endsWith(".icns"):
    let dst = resourcesDir / "AppIcon.icns"
    copyFile(iconPath, dst)
    return "AppIcon.icns"
  if not iconPath.endsWith(".png"):
    echo "icon: unsupported format, skipping: " & iconPath
    return ""
  let iconset = cfg.projectDir / ".nimi" / "AppIcon.iconset"
  removeDir(iconset)
  createDir(iconset)
  let sizes = [16, 32, 64, 128, 256, 512]
  for sz in sizes:
    for scale in [1, 2]:
      let px = sz * scale
      let name =
        if scale == 1: "icon_" & $sz & "x" & $sz & ".png"
        else: "icon_" & $sz & "x" & $sz & "@2x.png"
      let (sipsOut, sipsCode) = execCmdEx("sips -z " & $px & " " & $px & " " &
        quoteShell(iconPath) & " --out " & quoteShell(iconset / name))
      if sipsCode != 0:
        echo "icon: sips failed (" & $sipsCode & "): " & sipsOut.strip()
        return ""
  let icns = cfg.projectDir / ".nimi" / "AppIcon.icns"
  let (output, code) = execCmdEx("iconutil -c icns " & quoteShell(iconset) &
    " -o " & quoteShell(icns))
  if code != 0:
    echo "icon: iconutil failed: " & output.strip()
    return ""
  let dst = resourcesDir / "AppIcon.icns"
  copyFile(icns, dst)
  result = "AppIcon.icns"

proc otoolNonSystemDeps(binaryPath: string): seq[string] =
  let (outText, code) = execCmdEx("otool -L " & quoteShell(binaryPath))
  if code != 0:
    return @[]
  let lines = outText.splitLines()
  for i in 1 ..< lines.len:
    let trimmed = lines[i].strip()
    if trimmed.len == 0:
      continue
    let dep = trimmed.split(' ')[0]
    if dep.len == 0 or
        dep.startsWith("/System/") or
        dep.startsWith("/usr/lib/") or
        dep.startsWith("@executable_path/") or
        dep.startsWith("@loader_path/") or
        dep.startsWith("@rpath/"):
      continue
    if fileExists(dep):
      result.add dep

proc bundleMacosDylibs*(exePath, frameworksDir: string): seq[string] =
  ## Recursively copy non-system Homebrew / local `.dylib` dependencies into
  ## `Contents/Frameworks` and rewrite install names so `.app` is self-contained.
  var queue = @[exePath]
  var visited: seq[string]
  var bundledByBase = initOrderedTable[string, string]()
  while queue.len > 0:
    let current = queue[0]
    queue.delete(0)
    if current in visited:
      continue
    visited.add current
    let deps = otoolNonSystemDeps(current)
    for dep in deps:
      createDir(frameworksDir)
      let base = lastPathPart(dep)
      let dest = frameworksDir / base
      if not bundledByBase.hasKey(base):
        copyFile(dep, dest)
        setFilePermissions(dest, {fpUserRead, fpUserWrite, fpUserExec,
                                  fpGroupRead, fpGroupExec,
                                  fpOthersRead, fpOthersExec})
        discard runChecked("install_name_tool -id " &
          quoteShell("@executable_path/../Frameworks/" & base) & " " &
          quoteShell(dest))
        bundledByBase[base] = dest
        queue.add dest
        result.add dest
      discard runChecked("install_name_tool -change " & quoteShell(dep) & " " &
        quoteShell("@executable_path/../Frameworks/" & base) & " " &
        quoteShell(current))

proc signApp(cfg: Config, appPath: string, dylibs: openArray[string] = []) =
  let identity = cfg.signingIdentity
  var commonFlags = "--force --sign " & quoteShell(identity)
  if identity != "-":
    commonFlags.add " --options runtime --timestamp"
  # Sign embedded dylibs inside-out before signing the outer bundle.
  for lib in dylibs:
    if fileExists(lib):
      discard runChecked("codesign " & commonFlags & " " & quoteShell(lib))
  var appCmd = "codesign " & commonFlags
  if identity != "-" and cfg.entitlements.len > 0:
    let ent = cfg.projectDir / cfg.entitlements
    if fileExists(ent):
      appCmd.add " --entitlements " & quoteShell(ent)
    else:
      echo "warning: entitlements not found: " & ent
  appCmd.add " " & quoteShell(appPath)
  discard runChecked(appCmd)
  echo "Signed (" & identity & ")."

proc makeDmg(cfg: Config, appPath, outRoot: string): string =
  let dmg = outRoot / (cfg.slug & "-" & cfg.version & ".dmg")
  if fileExists(dmg):
    removeFile(dmg)
  let staging = cfg.projectDir / ".nimi" / "dmg-staging"
  if dirExists(staging):
    removeDir(staging)
  createDir(staging)
  try:
    copyDir(appPath, staging / lastPathPart(appPath))
    try:
      createSymlink("/Applications", staging / "Applications")
    except CatchableError:
      discard
    let createCmd = "hdiutil create -volname " & quoteShell(cfg.dmgTitle) &
      " -srcfolder " & quoteShell(staging) & " -ov -format UDZO " & quoteShell(dmg)
    for attempt in 0 .. 2:
      let (outText, code) = execCmdEx(createCmd)
      if code == 0:
        break
      if attempt == 2:
        stderr.write(outText)
        raise fail("command failed (" & $code & "): " & createCmd)
      sleep(1000 * (attempt + 1))
  finally:
    try: removeDir(staging) except CatchableError: discard
  if cfg.signingIdentity != "-":
    discard runChecked("codesign --force --sign " & quoteShell(cfg.signingIdentity) &
      " " & quoteShell(dmg))
  result = dmg

proc documentTypes(cfg: Config): string =
  if cfg.fileTypes.len == 0: return
  var declarations: string
  result = "  <key>CFBundleDocumentTypes</key><array>\n"
  for kind in cfg.fileTypes:
    let identifier = xmltree.escape(cfg.identifier & "." & kind.extension)
    let name = xmltree.escape(kind.name)
    result.add "    <dict><key>CFBundleTypeName</key><string>" & name &
      "</string><key>CFBundleTypeRole</key><string>Editor</string>" &
      "<key>LSHandlerRank</key><string>Alternate</string>" &
      "<key>LSItemContentTypes</key><array><string>" & identifier &
      "</string></array></dict>\n"
    declarations.add "    <dict><key>UTTypeIdentifier</key><string>" & identifier &
      "</string><key>UTTypeDescription</key><string>" & name &
      "</string><key>UTTypeConformsTo</key><array><string>public.data</string></array>" &
      "<key>UTTypeTagSpecification</key><dict>" &
      "<key>public.filename-extension</key><array><string>" & xmltree.escape(kind.extension) &
      "</string></array><key>public.mime-type</key><string>" & xmltree.escape(kind.mime) &
      "</string></dict></dict>\n"
  result.add "  </array>\n  <key>UTExportedTypeDeclarations</key><array>\n" &
    declarations & "  </array>\n"

proc infoPlist*(cfg: Config, iconFile = ""): string =
  let name = xmltree.escape(cfg.name)
  let ident = xmltree.escape(cfg.identifier)
  let version = xmltree.escape(cfg.version)
  result = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>""" & name & """</string>
  <key>CFBundleDisplayName</key><string>""" & name & """</string>
  <key>CFBundleIdentifier</key><string>""" & ident & """</string>
  <key>CFBundleExecutable</key><string>""" & name & """</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>""" & version & """</string>
  <key>CFBundleVersion</key><string>""" & version & """</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
"""
  if iconFile.len > 0:
    result = result.replace("</dict>\n</plist>",
      "  <key>CFBundleIconFile</key><string>" & xmltree.escape(iconFile) &
      "</string>\n</dict>\n</plist>")
  if cfg.urlSchemes.len > 0:
    var urlTypes = "  <key>CFBundleURLTypes</key>\n  <array>\n    <dict>\n" &
      "      <key>CFBundleURLName</key><string>" & ident &
      "</string>\n      <key>CFBundleURLSchemes</key>\n      <array>\n"
    for scheme in cfg.urlSchemes:
      urlTypes.add "        <string>" & xmltree.escape(scheme) & "</string>\n"
    urlTypes.add "      </array>\n    </dict>\n  </array>\n"
    result = result.replace("</dict>\n</plist>", urlTypes & "</dict>\n</plist>")
  result = result.replace("</dict>\n</plist>", documentTypes(cfg) & "</dict>\n</plist>")

proc notarize(cfg: Config, submitted, stapleTarget: string) =
  discard runChecked("xcrun notarytool submit " & quoteShell(submitted) &
    " --keychain-profile " & quoteShell(cfg.keychainProfile) & " --wait")
  discard runChecked("xcrun stapler staple " & quoteShell(stapleTarget))
  discard runChecked("xcrun stapler validate " & quoteShell(stapleTarget))

proc runBuildMacos*(dir: string) =
  var cfg = loadConfig(dir)
  cfg.signingIdentity = getEnv("NIMI_MACOS_SIGNING_IDENTITY", cfg.signingIdentity)
  cfg.keychainProfile = getEnv("NIMI_MACOS_NOTARY_PROFILE", cfg.keychainProfile)
  cfg.notarize = cfg.notarize or cfg.keychainProfile.len > 0
  if cfg.notarize and (cfg.signingIdentity == "-" or cfg.signingIdentity.len == 0 or
                       cfg.keychainProfile.len == 0):
    raise fail("macOS notarization requires a Developer ID identity and a notarytool profile")
  runBeforeBuild(cfg)
  let mainPath = cfg.projectDir / cfg.main
  if not fileExists(mainPath):
    raise fail("main not found: " & mainPath)
  const macArch =
    when defined(arm64): "arm64"
    elif defined(amd64): "amd64"
    else: "unknown"
  let outRoot = cfg.projectDir / cfg.outDir / ("darwin-" & macArch)
  let appPath = outRoot / (cfg.name & ".app")
  let macosDir = appPath / "Contents" / "MacOS"
  let resourcesDir = appPath / "Contents" / "Resources"
  let frameworksDir = appPath / "Contents" / "Frameworks"
  createDir(macosDir)
  createDir(resourcesDir)
  copyResources(cfg, resourcesDir)

  echo "Building " & cfg.name & "…"
  let exe = macosDir / cfg.name
  discard runChecked("nim c " & nimCompilerFlags(cfg, release = true) &
    " --out:" & quoteShell(exe) & " " & quoteShell(mainPath),
    workingDir = cfg.projectDir)

  let bundledDylibs = bundleMacosDylibs(exe, frameworksDir)
  let iconFile = makeIcns(cfg, resourcesDir)
  let plist = infoPlist(cfg, iconFile)
  writeFile(appPath / "Contents" / "Info.plist", plist)
  writeFile(appPath / "Contents" / "PkgInfo", "APPL????")

  signApp(cfg, appPath, bundledDylibs)
  echo "Built " & appPath

  if cfg.notarize:
    let temporary = createTempDir("nimi-notary-", "")
    defer: removeDir(temporary)
    let archive = temporary / "app.zip"
    discard runChecked("ditto -c -k --keepParent " & quoteShell(appPath) & " " & quoteShell(archive))
    notarize(cfg, archive, appPath)

  let dmg = makeDmg(cfg, appPath, outRoot)
  echo "Built " & dmg

  if cfg.notarize:
    notarize(cfg, dmg, dmg)
