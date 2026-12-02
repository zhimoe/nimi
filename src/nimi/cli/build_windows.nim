## `nimi build` for Windows (native MinGW/GCC and cross-compilation via `zig cc`).

import std/os

import ./[config, winres]

proc runBuildWindowsCross*(dir, arch: string, portable, installer: bool) =
  ## Cross-compile a Windows x64/arm64 package from macOS/Linux via `zig cc`.
  let zig = findExe("zig")
  if zig.len == 0:
    raise fail("zig is required to cross-compile Windows targets from non-Windows hosts")
  let cfg = loadConfig(dir)
  runBeforeBuild(cfg)
  let mainPath = cfg.projectDir / cfg.main
  if not fileExists(mainPath):
    raise fail("main not found: " & mainPath)
  let zigTarget = if arch == "arm64": "aarch64-windows-gnu" else: "x86_64-windows-gnu"
  let loaderArch = if arch == "arm64": "arm64" else: "x64"
  let outRoot = cfg.projectDir / cfg.outDir / ("windows-" & arch &
    (if portable: "-portable" else: ""))
  createDir(outRoot)
  let resourcesDir = outRoot / "resources"
  createDir(resourcesDir)
  copyResources(cfg, resourcesDir)
  let loader = libraryPath() / "nimi" / "platform" / "windows" / "webview2" /
    "sdk" / loaderArch / "WebView2Loader.dll"
  if cfg.requiresWebView2 and fileExists(loader):
    copyFile(loader, outRoot / "WebView2Loader.dll")
  elif cfg.requiresWebView2:
    raise fail("WebView2Loader.dll not found at " & loader)

  let workDir = cfg.projectDir / ".nimi" / ("zig-win-" & arch)
  createDir(workDir)
  let wrapper = workDir / "cc.sh"
  writeFile(wrapper, "#!/bin/sh\nexec zig cc -target " & zigTarget & " \"$@\"\n")
  setFilePermissions(wrapper, {fpUserRead, fpUserWrite, fpUserExec,
                               fpGroupRead, fpGroupExec, fpOthersRead, fpOthersExec})
  let exeName = if cfg.slug.len > 0: cfg.slug else: "app"
  let exe = outRoot / (exeName & ".exe")
  let resources = buildWindowsResources(cfg, preferZig = true)
  echo "Cross-building " & cfg.name & " (" & zigTarget & ")…"
  discard runChecked("nim c " & nimCompilerFlags(cfg, release = true) &
    " --os:windows --cpu:" & arch & " --cc:clang --app:gui" &
    " --passC:-Os --passL:-Wl,--subsystem,windows --passL:-s" & resources &
    " --clang.exe:" & quoteShell(wrapper) &
    " --clang.linkerexe:" & quoteShell(wrapper) &
    " --nimcache:" & quoteShell(workDir / "nimcache") &
    " --out:" & quoteShell(exe) & " " & quoteShell(mainPath),
    workingDir = cfg.projectDir)
  signWindowsFile(exe)
  assembleWindowsExtras(cfg, outRoot, portable, installer, arch)
  echo "Built " & exe

proc runBuildWindows*(dir: string, portable = false, installer = false) =
  let cfg = loadConfig(dir)
  runBeforeBuild(cfg)
  let mainPath = cfg.projectDir / cfg.main
  if not fileExists(mainPath):
    raise fail("main not found: " & mainPath)
  const arch =
    when defined(arm64): "arm64"
    else: "amd64"
  let outRoot = cfg.projectDir / cfg.outDir / ("windows-" & arch &
    (if portable: "-portable" else: ""))
  createDir(outRoot)
  let resourcesDir = outRoot / "resources"
  createDir(resourcesDir)
  copyResources(cfg, resourcesDir)
  let loader = libraryPath() / "nimi" / "platform" / "windows" / "webview2" /
    "sdk" / (if arch == "arm64": "arm64" else: "x64") / "WebView2Loader.dll"
  if cfg.requiresWebView2 and fileExists(loader):
    copyFile(loader, outRoot / "WebView2Loader.dll")
  elif cfg.requiresWebView2:
    raise fail("WebView2Loader.dll not found at " & loader)
  let exeName = if cfg.slug.len > 0: cfg.slug else: "app"
  let exe = outRoot / (exeName & ".exe")
  let resources = buildWindowsResources(cfg)
  echo "Building " & cfg.name & "…"
  discard runChecked("nim c " & nimCompilerFlags(cfg, release = true) &
    " --passL:-Wl,--subsystem,windows" & resources &
    " --out:" & quoteShell(exe) & " " & quoteShell(mainPath),
    workingDir = cfg.projectDir)
  signWindowsFile(exe)
  assembleWindowsExtras(cfg, outRoot, portable, installer, arch)
  echo "Built " & exe
