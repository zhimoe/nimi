## Native Nimi Windows environment-variable editor.

import std/[os, strutils, times]

import nimi
import nimi/ui
import ./demo
when defined(windows):
  import ./win_envstore
  import nimi/platform/windows/app as winApp
import ./[service, state, storage, view]

let demoMode = not defined(windows) or "--demo" in commandLineParams()

proc dataDirFromArgs(): string =
  for arg in commandLineParams():
    if arg.startsWith("--data-dir="):
      return arg["--data-dir=".len .. ^1]
  if demoMode: return getConfigDir() / "EnvMan" / "demo"
  getEnv("LOCALAPPDATA", getHomeDir() / "AppData" / "Local") /
    "EnvMan"

proc saveWindowState(appState: AppState) =
  if appState.window == nil:
    return
  let size = appState.window.getSize()
  let position = appState.window.getPosition()
  if size.width > 0 and size.height > 0:
    appState.settings.hasWindow = true
    appState.settings.windowWidth = size.width
    appState.settings.windowHeight = size.height
    if position.x != 0 or position.y != 0:
      appState.settings.windowX = position.x
      appState.settings.windowY = position.y
  appState.saveSettings()

when isMainModule:
  let dataDir = dataDirFromArgs()
  let backups = newStore(dataDir)
  let envStore =
    when defined(windows):
      if demoMode: fixtureBackend() else: newWindowsEnvironmentStore()
    else: fixtureBackend()
  let envService = newService(envStore, backups)
  let appState = newAppState(envService, backups, dataDir)
  appState.demo = demoMode
  var win: Window

  appState.now = proc(): float64 = epochTime()
  appState.clipboardWrite = proc(text: string) = clipboard.writeText(text)
  appState.saveDialog = proc(defaultName: string): string =
    dialog.save("导出环境变量", defaultName, "env", @["env"])
  if demoMode:
    appState.elevated = proc(): bool = true
    appState.pathExists = proc(path: string): bool = "NotExist" notin path
  else:
    when defined(windows):
      appState.expandPath = proc(path: string): string =
        winApp.expandEnvironment(path)
      appState.pathExists = proc(path: string): bool = dirExists(path) or fileExists(path)
      appState.elevated = proc(): bool = winApp.isElevated()
      appState.relaunchElevated = proc(args: string): string =
        winApp.relaunchElevated(args)
  appState.quit = proc() = app.quit()

  appState.initApp()
  if not demoMode: appState.applyPending()

  onThemeChanged(proc() =
    appState.systemDark = isDark()
    when defined(windows): appState.textScale = winApp.textScale()
    when defined(windows): appState.highContrast = winApp.highContrast()
    if appState.window != nil:
      appState.window.setDarkAppearance(appState.effectiveDark())
      appState.window.invalidate())

  app.whenReady(proc() =
    appState.systemDark = isDark()
    when defined(windows): appState.textScale = winApp.textScale()
    when defined(windows): appState.highContrast = winApp.highContrast()
    let width =
      if appState.settings.hasWindow and appState.settings.windowWidth > 0:
        appState.settings.windowWidth
      else:
        1180
    let height =
      if appState.settings.hasWindow and appState.settings.windowHeight > 0:
        appState.settings.windowHeight
      else:
        780
    let viewContent = uiView(proc(c: Context) = appState.appView(c))
    win = newWindow(WindowOptions(
      title: (if demoMode: "EnvMan · 演示模式" else: "EnvMan"),
      width: width,
      height: height,
      content: viewContent,
      ime: true))
    appState.window = win
    win.setDarkAppearance(appState.effectiveDark())
    if appState.settings.hasWindow and
        (appState.settings.windowX != 0 or appState.settings.windowY != 0):
      win.setPosition(appState.settings.windowX, appState.settings.windowY)
    when defined(windows): winApp.fitWindowToWorkArea(win.id)
    win.onClose(proc(e: var CloseEvent) =
      if appState.allowClose:
        saveWindowState(appState)
        return
      if appState.hasUnsaved():
        e.prevented = true
        appState.openDiscard("退出 EnvMan", proc() =
          appState.allowClose = true
          win.close())
      else:
        saveWindowState(appState))
    win.onClosed(proc() =
      if appState.window == win:
        appState.window = nil)
    if appState.startupToast.len > 0:
      appState.showToast(appState.startupToast)
      appState.startupToast = ""
    win.invalidate()
    if existsEnv("NIMI_SMOKE"):
      discard renderContent(viewContent, float32(width), float32(height))
      appState.allowClose = true
      app.quit())

  app.run()
