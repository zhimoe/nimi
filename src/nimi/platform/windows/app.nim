## Win32 backend lifecycle, menu installation, cookie store, and Backend vtable.
when not defined(windows):
  {.error: "Win32 host requires Windows".}

import std/[tables, widestrs]

import ../[contract, unsupported]
import ./[clipboard, desktop, dialogs, host_ffi, login, menuplan, nowplaying, shortcuts, state, watch, webview2, window]
import ./menu as winMenu
import ./tray as winTray

export desktop, window

proc wakeWindowsMain*() {.gcsafe.} =
  hostSignal()

proc shutdownWindows() =
  if not initialized or shuttingDown:
    return
  if hostMainThread() == 0:
    raise newException(BackendError, "Shutdown must run on the initializing thread")
  shuttingDown = true
  try:
    var remaining: seq[WindowState]
    for state in windowStates.values:
      remaining.add state
    for state in remaining:
      if state.handle != nil:
        hostDestroy(state.handle)
    if appHandler.terminated != nil:
      appHandler.terminated()
  finally:
    if cookieStore != nil:
      cookieStore.close()
      cookieStore = nil
    if cookieParent != nil:
      hostDestroy(cookieParent)
      cookieParent = nil
    windowStates.clear()
    lastFocusedWindow = nil
    appHandler = AppHandler()
    currentMenuHandler = MenuHandler()
    currentMenuPlan = MenuPlan()
    unregisterAllWindowsShortcuts()
    shutdownWindowsNowPlaying()
    resetDesktopHandlers()
    winTray.closeTray()
    closeWatches()
    hostShutdown()
    initialized = false
    hostRunning = false
    shuttingDown = false

proc defaultCookieStore(): WebView2 =
  if cookieStore == nil:
    let parent = hostWindow(newWideCString(""), 1, 1, 0)
    if parent == nil:
      raise newException(BackendError, "Cannot create the WebView2 cookie host")
    try:
      cookieStore = newWebView2(parent, 0, WindowHandler(), "", "", "", "", false)
      cookieStore.show(false)
      cookieParent = parent
    except:
      hostDestroy(parent)
      raise
  cookieStore

proc newWindowsBackend*(): Backend =
  var ownsHost = false
  let ownsHostFn = proc(): bool = ownsHost
  let requireDesktop = proc() =
    if not ownsHost or not initialized or hostMainThread() == 0:
      raise newException(BackendError, "Desktop API requires the initialized owning thread")

  result = newUnsupportedBackend("windows")
  result.clipboard = newWindowsClipboard(ownsHostFn)
  result.dialogs = newUnsupportedDialogs("windows")
  result.capabilities = proc(): set[PlatformCapability] =
    {pcWebView, pcNativeUI, pcCustomScheme, pcTray, pcNotification,
     pcGlobalShortcut, pcLoginItem, pcNowPlaying, pcFileWatch,
     pcPopupMenu, pcClipboardHTML, pcSingleInstance}
  result.webViewAvailable = proc(): bool =
    webView2Available()
  result.setOpenAtLogin = proc(enabled: bool) =
    login.setOpenAtLogin(enabled)
  result.openAtLogin = proc(): bool =
    login.openAtLogin()
  result.wasOpenedAtLogin = proc(): bool =
    login.wasOpenedAtLogin()

  installFileDialogs(result.dialogs)
  result.dialogs.message = proc(title, text: string): int =
    requireDesktop()
    if hostMessage(newWideCString(title), newWideCString(text), 0) == 0:
      raise newException(BackendError, "MessageBoxW failed")
    0
  result.dialogs.messageWith = proc(title, text: string, buttons: seq[string]): int =
    requireDesktop()
    if buttons.len == 0:
      if hostMessage(newWideCString(title), newWideCString(text), 0) == 0:
        raise newException(BackendError, "MessageBoxW failed")
      return 0
    if buttons != @["OK", "Cancel"]:
      return customMessage(title, text, buttons)
    let answer = hostMessage(newWideCString(title), newWideCString(text), 1)
    if answer == 0:
      raise newException(BackendError, "MessageBoxW failed")
    if answer == 1: 0 else: 1

  result.init = proc(h: AppHandler, opts: AppOptions) =
    if initialized or hostInit(windowsEvent) == 0:
      raise newException(BackendError, "Cannot initialize Win32 host (or already initialized)")
    initialized = true
    ownsHost = true
    appHandler = h
    configuredWinLoginId = opts.identifier
    callbackError = ""

  result.shutdown = proc() =
    if ownsHost:
      try:
        shutdownWindows()
      finally:
        ownsHost = false

  result.run = proc() =
    if not ownsHost or not initialized or hostRunning or hostMainThread() == 0:
      raise newException(BackendError, "Run requires initialized, idle host on its owning thread")
    hostRunning = true
    try:
      if appHandler.ready != nil:
        appHandler.ready()
      let status = hostRun()
      if callbackError.len > 0:
        raise newException(BackendError, callbackError)
      if status < 0:
        raise newException(BackendError, "GetMessageW failed")
    finally:
      try:
        shutdownWindows()
      finally:
        ownsHost = false

  result.quit = proc() =
    if ownsHost and initialized:
      if hostMainThread() == 0:
        raise newException(BackendError, "Quit must run on the owning thread; use postMain")
      if not shuttingDown:
        hostQuit()

  result.signal = proc() = hostSignal()
  result.wake = proc() = hostSignal()
  result.step = proc() = hostStep()
  result.isMainThread = proc(): bool = hostMainThread() != 0

  result.watchFiles = proc(path: string, handler: proc(e: PlatformFileEvent)): NativeFileWatcher =
    requireDesktop()
    watch.watchFiles(path, handler)

  result.newTray = proc(options: PlatformTrayOptions): NativeTray =
    requireDesktop()
    winTray.createTray(options, proc(item: MenuCommand, handler: MenuHandler) =
      runMenuCommand(item, handler, windowStates.getOrDefault(lastFocusedWindow)),
      failCallback)

  result.notify = proc(notification: PlatformNotification) =
    requireDesktop()
    winTray.notify(notification)

  result.getCookies = proc(cb: proc(cookies: seq[PlatformCookie])) =
    requireDesktop()
    defaultCookieStore().getCookies(cb)

  result.clearCookies = proc(cb: proc()) =
    requireDesktop()
    defaultCookieStore().clearCookies(cb)

  installDesktopBackend(result, requireDesktop)
  installShortcutBackend(result, ownsHostFn)
  installNowPlayingBackend(result, requireDesktop)

  result.setMenu = proc(menu: PlatformMenu, handler: MenuHandler) =
    if not ownsHost or not initialized or hostMainThread() == 0:
      raise newException(BackendError, "Install menus on the initialized owning thread")
    let plan = planMenu(menu)
    var changed: seq[WindowState]
    try:
      for state in windowStates.values:
        winMenu.installMenu(state.handle, plan)
        changed.add state
    except:
      # Leave the old command routing in force; restore prior native menus.
      for state in changed:
        try:
          winMenu.installMenu(state.handle, state.menuPlan)
        except CatchableError:
          # Never leave a new native command mapped to an old callback.
          state.menuPlan = MenuPlan()
          state.menuHandler = MenuHandler()
      raise
    for state in changed:
      state.menuPlan = plan
      state.menuHandler = handler
    currentMenuPlan = plan
    currentMenuHandler = handler

  result.newWindow = proc(opts: PlatformWindowOptions, handler: WindowHandler): NativeWindow =
    createWindowsWindow(opts, handler, ownsHost)
