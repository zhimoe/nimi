## `nimi build` for Linux: executable, `.desktop` entry, and Debian `.deb` archive.

import std/[os, strutils, xmltree]

import ./config

proc requireSingleLine(field, value: string): string =
  if value.find({'\0', '\r', '\n'}) >= 0:
    raise fail("Invalid multiline or NUL metadata in " & field)
  value

proc escapeDesktopExecPath(path: string): string =
  let clean = requireSingleLine("Exec", path)
  var needsQuote = false
  for ch in clean:
    if ch in {' ', '\t', '"', '\'', '\\', '>', '<', '~', '|', '&', ';',
              '$', '*', '?', '#', '(', ')', '`', '='}:
      needsQuote = true
      break
  if not needsQuote:
    return clean
  result = "\""
  for ch in clean:
    if ch in {'"', '`', '$', '\\'}:
      result.add '\\'
    result.add ch
  result.add '"'

proc desktopEntry*(cfg: Config, execPath, iconName: string): string =
  let name = requireSingleLine("name", cfg.name)
  let execVal = requireSingleLine("Exec", execPath)
  result = "[Desktop Entry]\nType=Application\n" &
    "Name=" & name & "\n" &
    "Comment=" & name & "\n" &
    "Exec=" & execVal & "\n" &
    "Terminal=false\n" &
    "Categories=Utility;\n"
  if iconName.len > 0:
    result.add "Icon=" & requireSingleLine("icon", iconName) & "\n"
  if cfg.urlSchemes.len > 0 or cfg.fileTypes.len > 0:
    result.add "MimeType="
    for scheme in cfg.urlSchemes:
      result.add "x-scheme-handler/" & requireSingleLine("urlSchemes", scheme) & ";"
    for kind in cfg.fileTypes:
      result.add requireSingleLine("fileTypes.mime", kind.mime) & ";"
    result.add "\n"

proc mimeDefinitions(cfg: Config): string =
  result = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" &
    "<mime-info xmlns=\"http://www.freedesktop.org/standards/shared-mime-info\">\n"
  for kind in cfg.fileTypes:
    result.add "  <mime-type type=\"" & xmltree.escape(kind.mime) & "\"><comment>" &
      xmltree.escape(kind.name) & "</comment><glob pattern=\"*." & xmltree.escape(kind.extension) &
      "\"/></mime-type>\n"
  result.add "</mime-info>\n"

proc desktopArgument(cfg: Config): string =
  if cfg.fileTypes.len > 0: " %U"
  elif cfg.urlSchemes.len > 0: " %u"
  else: ""

proc packageName(value: string): string =
  for ch in value.toLowerAscii:
    if ch in {'a'..'z', '0'..'9', '+', '-', '.'}:
      result.add ch
    else:
      result.add '-'

proc normalizePackageTree(root, executable: string) =
  setFilePermissions(root, {fpUserRead, fpUserWrite, fpUserExec,
                            fpGroupRead, fpGroupExec,
                            fpOthersRead, fpOthersExec})
  for path in walkDirRec(root, yieldFilter = {pcDir, pcFile}):
    if dirExists(path):
      setFilePermissions(path, {fpUserRead, fpUserWrite, fpUserExec,
                                fpGroupRead, fpGroupExec,
                                fpOthersRead, fpOthersExec})
    elif path == executable:
      setFilePermissions(path, {fpUserRead, fpUserWrite, fpUserExec,
                                fpGroupRead, fpGroupExec,
                                fpOthersRead, fpOthersExec})
    else:
      setFilePermissions(path, {fpUserRead, fpUserWrite,
                                fpGroupRead, fpOthersRead})

proc linuxRecommends*(cfg: Config): string =
  result = "gstreamer1.0-plugins-ugly, gstreamer1.0-libav"

proc linuxDependencies*(cfg: Config): string =
  result = "libgtk-4-1 (>= 4.14), libnotify4, shared-mime-info, libgstreamer1.0-0, " &
           "gstreamer1.0-plugins-base, gstreamer1.0-plugins-good"
  if not cfg.linuxNativeOnly:
    result.add ", libwebkitgtk-6.0-4, libsoup-3.0-0"
  if "-d:nimiCpuOnly" notin cfg.nimFlags and "--define:nimiCpuOnly" notin cfg.nimFlags:
    result.add ", libvulkan1"

proc buildDeb(cfg: Config, outRoot, exeName: string, arch: string,
              iconSource: string): string =
  let dpkgDeb = findExe("dpkg-deb")
  if dpkgDeb.len == 0:
    echo "deb: dpkg-deb not found; skipping package"
    return ""
  let pkg = packageName(if cfg.slug.len > 0: cfg.slug else: cfg.name)
  if pkg.len == 0:
    echo "deb: empty package name; skipping package"
    return ""
  let stage = outRoot / ".deb-stage"
  if dirExists(stage):
    removeDir(stage)
  let appDir = stage / "opt" / exeName
  let binDir = stage / "usr" / "bin"
  let applicationsDir = stage / "usr" / "share" / "applications"
  let debianDir = stage / "DEBIAN"
  createDir(appDir)
  createDir(binDir)
  createDir(applicationsDir)
  createDir(debianDir)
  setFilePermissions(debianDir, {fpUserRead, fpUserWrite, fpUserExec,
                                 fpGroupRead, fpGroupExec,
                                 fpOthersRead, fpOthersExec})
  copyFile(outRoot / exeName, appDir / exeName)
  setFilePermissions(appDir / exeName, {fpUserRead, fpUserWrite, fpUserExec,
                                        fpGroupRead, fpGroupExec,
                                        fpOthersRead, fpOthersExec})
  let resources = outRoot / "resources"
  if dirExists(resources):
    copyDir(resources, appDir / "resources")
  var iconName = ""
  if fileExists(iconSource):
    iconName = packageName(pkg) & splitFile(iconSource).ext
    copyFile(iconSource, appDir / iconName)
    if splitFile(iconSource).ext.toLowerAscii == ".png":
      let iconDir = stage / "usr" / "share" / "icons" / "hicolor" /
        "256x256" / "apps"
      createDir(iconDir)
      copyFile(iconSource, iconDir / iconName)
  createSymlink("/opt/" & exeName & "/" & exeName, binDir / exeName)
  let desktopPath = applicationsDir / (pkg & ".desktop")
  let debExec = escapeDesktopExecPath("/opt/" & exeName & "/" & exeName) & desktopArgument(cfg)
  writeFile(desktopPath, desktopEntry(cfg, debExec, iconName))
  setFilePermissions(desktopPath, {fpUserRead, fpUserWrite,
                                   fpGroupRead, fpOthersRead})
  if cfg.fileTypes.len > 0:
    let mimeDir = stage / "usr" / "share" / "mime" / "packages"
    createDir(mimeDir)
    writeFile(mimeDir / (pkg & ".xml"), mimeDefinitions(cfg))
  let control = "Package: " & pkg & "\n" &
    "Version: " & requireSingleLine("version", cfg.version) & "\n" &
    "Section: utils\n" &
    "Priority: optional\n" &
    "Architecture: " & arch & "\n" &
    "Maintainer: Nimi contributors <noreply@nimi.zhi.moe>\n" &
    "Depends: " & linuxDependencies(cfg) & "\n" &
    "Recommends: " & linuxRecommends(cfg) & "\n" &
    "Description: " & requireSingleLine("name", cfg.name) & "\n" &
    " A desktop application built with Nimi.\n"
  let controlPath = debianDir / "control"
  writeFile(controlPath, control)
  setFilePermissions(controlPath, {fpUserRead, fpUserWrite,
                                   fpGroupRead, fpOthersRead})
  normalizePackageTree(stage, appDir / exeName)
  let debPath = outRoot / (pkg & "_" & cfg.version & "_" & arch & ".deb")
  if fileExists(debPath):
    removeFile(debPath)
  try:
    discard runChecked(quoteShell(dpkgDeb) & " --root-owner-group --build " &
      quoteShell(stage) & " " & quoteShell(debPath))
  finally:
    removeDir(stage)
  result = debPath

proc runBuildLinux*(dir: string) =
  let cfg = loadConfig(dir)
  runBeforeBuild(cfg)
  let mainPath = cfg.projectDir / cfg.main
  if not fileExists(mainPath):
    raise fail("main not found: " & mainPath)
  const arch =
    when defined(arm64): "arm64"
    else: "amd64"
  let outRoot = cfg.projectDir / cfg.outDir / ("linux-" & arch)
  createDir(outRoot)
  let resourcesDir = outRoot / "resources"
  createDir(resourcesDir)
  copyResources(cfg, resourcesDir)
  let iconSource =
    if isAbsolute(cfg.icon): cfg.icon
    else: cfg.projectDir / cfg.icon
  if fileExists(iconSource):
    copyFile(iconSource, outRoot / lastPathPart(iconSource))
  let exeName = if cfg.slug.len > 0: cfg.slug else: "app"
  let exe = outRoot / exeName
  echo "Building " & cfg.name & "…"
  discard runChecked("nim c " & nimCompilerFlags(cfg, release = true) &
    " --out:" & quoteShell(exe) & " " & quoteShell(mainPath),
    workingDir = cfg.projectDir)

  var iconName = ""
  if fileExists(iconSource):
    iconName = lastPathPart(iconSource)
  let execArg = escapeDesktopExecPath(exeName) & desktopArgument(cfg)
  writeFile(outRoot / (exeName & ".desktop"),
    desktopEntry(cfg, execArg, iconName))
  if cfg.fileTypes.len > 0:
    writeFile(outRoot / (exeName & "-mime.xml"), mimeDefinitions(cfg))
  echo "Built " & exe
  let deb = buildDeb(cfg, outRoot, exeName, arch, iconSource)
  if deb.len > 0:
    echo "Built " & deb
