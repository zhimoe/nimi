## The application singleton, lifecycle, capability probes, single-instance lock,
## and backend bridge.

import std/[os, strutils]

when defined(nimiGpu): import ../render/presenter
import ./[content, ipc, ipcpool, log, loop, menu, pageevents, paths, window]
import ../[env, version]
import ../platform/[contract, desktopdata, loginargs, singleinstance]

when defined(macosx):
  import ../platform/darwin/app as darwinApp
  import ../platform/darwin/login as darwinLogin
  from ../platform/darwin/objc import darwinWebViewAvailable
  import ../render/cg
  import ../scene/scene
elif defined(windows):
  import ../platform/windows/app as windowsApp
  import ../platform/windows/login as windowsLogin
  import ../platform/windows/webview2 as windowsWebView2
  import ../render/gdi
  import ../scene/scene
elif defined(linux):
  when defined(nimiGtk4):
    import ../platform/linux/gtk4 as linuxApp
  else:
    import ../platform/linux/app as linuxApp
    import ../platform/linux/webview as linuxWebView
  import ../platform/linux/login as linuxLogin
  import ../render/cairo
  import ../scene/scene

type
  QuitEvent* = object
    prevented*: bool

  SecondInstanceCallback* = proc(args: seq[string], workingDir: string) {.closure.}

  App* = ref object
    name*: string
    slug*: string
    identifier*: string
    version*: string
    fixGuiPathOnStart*: bool
    quitOnLastWindowClosed*: bool
    ready*: bool
    quitting*: bool
    smokeQuitOnReady*: bool
    readyQueue*: seq[proc() {.closure.}]
    beforeQuitListeners*: seq[proc(e: var QuitEvent) {.closure.}]
    openURLListeners*: seq[proc(url: string) {.closure.}]
    openFilesListeners: seq[proc(paths: seq[string]) {.closure.}]
    secondInstanceListeners*: seq[SecondInstanceCallback]
    menu*: Menu

var app* = App(
  name: "Nimi",
  slug: "nimi",
  identifier: "com.nimi.app",
  version: NimiVersion,
  fixGuiPathOnStart: true,
  quitOnLastWindowClosed: true,
)

proc effectiveSlug*(a: App): string =
  if a.slug.len > 0 and a.slug != "nimi":
    sanitizeSlug(a.slug)
  elif a.name.len > 0:
    sanitizeSlug(a.name)
  else:
    "nimi"

proc setName*(a: App, name: string) =
  a.name = name
  if a.slug == "nimi" and name.len > 0:
    a.slug = sanitizeSlug(name)

proc setSlug*(a: App, slug: string) =
  a.slug = sanitizeSlug(slug)

proc setIdentifier*(a: App, identifier: string) =
  a.identifier = identifier

proc setVersion*(a: App, version: string) =
  a.version = version

proc dataDir*(a: App): string =
  appDataDir(a.effectiveSlug())

proc configDir*(a: App): string =
  appConfigDir(a.effectiveSlug())

proc cacheDir*(a: App): string =
  appCacheDir(a.effectiveSlug())

proc logDir*(a: App): string =
  appLogDir(a.effectiveSlug())

proc capabilities*(a: App): set[PlatformCapability] =
  if currentBackend != nil and currentBackend.capabilities != nil:
    currentBackend.capabilities()
  else:
    {}

proc supports*(a: App, cap: PlatformCapability): bool =
  cap in a.capabilities()

proc webViewAvailable*(): bool =
  ## Probe whether the OS WebView runtime is installed and usable.
  ## Safe to call before or after `app.run()`.
  if currentBackend != nil and currentBackend.webViewAvailable != nil:
    return currentBackend.webViewAvailable()
  when defined(macosx):
    darwinWebViewAvailable()
  elif defined(windows):
    windowsWebView2.webView2Available()
  elif defined(linux):
    when defined(nimiGtk4): linuxApp.tryWeb6()
    else: linuxWebView.linuxWebViewAvailable()
  else:
    false

proc webViewAvailable*(a: App): bool =
  webViewAvailable()

proc isReady*(a: App): bool =
  a.ready

proc whenReady*(a: App, fn: proc()) =
  if a.ready:
    if isMainThread():
      fn()
    else:
      discard postMain(fn)
  else:
    a.readyQueue.add fn

proc onReady*(a: App, fn: proc()) =
  a.whenReady(fn)

proc onBeforeQuit*(a: App, fn: proc(e: var QuitEvent)) =
  a.beforeQuitListeners.add fn

proc onOpenURL*(a: App, fn: proc(url: string)) =
  a.openURLListeners.add fn

proc onOpenFiles*(a: App, fn: proc(paths: seq[string])) =
  ## Handles local documents from Finder, desktop launchers and new instances.
  if fn != nil:
    a.openFilesListeners.add fn

proc deliverOpenFiles(a: App, paths: seq[string]) =
  if paths.len > 0:
    for fn in a.openFilesListeners:
      fn(paths)

proc onSecondInstance*(a: App, fn: SecondInstanceCallback) =
  if fn != nil:
    a.secondInstanceListeners.add fn

proc defaultSingleInstanceKey(a: App): string =
  let exe =
    try: expandFilename(getAppFilename())
    except CatchableError: getAppFilename()
  if a != nil and a.identifier.len > 0 and a.identifier != "com.nimi.app":
    a.identifier
  else:
    exe

proc installSingleInstanceRouting(a: App) =
  let cb: SecondInstanceHandler = proc(payload: SecondInstancePayload) =
    let win = focusedWindow()
    if win != nil and not win.isClosed():
      if win.isMinimized():
        win.deminimize()
      win.show()
      win.focus()
    if a != nil:
      let secondCallbacks = a.secondInstanceListeners
      for fn in secondCallbacks:
        if fn != nil:
          fn(payload.args, payload.workingDir)
      if a.openFilesListeners.len > 0:
        a.deliverOpenFiles(launchFiles(payload.args, payload.workingDir))
      for arg in payload.args:
        if "://" in arg and
            (a.openFilesListeners.len == 0 or not arg.startsWith("file://")):
          for urlFn in a.openURLListeners:
            if urlFn != nil:
              urlFn(arg)
  setSecondInstanceHandler(cb)

proc requestSingleInstanceLock*(a: App, key: string = "",
                                argsOverride: seq[string] = @[],
                                useArgsOverride = false): bool =
  ## Ensure only one instance of this application runs. Returns `true` in the
  ## primary instance; returns `false` in secondary launches after forwarding
  ## command-line arguments and working directory to the primary instance.
  if getEnv(EnvNimiGenerate).len > 0:
    return true
  initLoop()
  let effectiveKey = if key.len > 0: key else: defaultSingleInstanceKey(a)
  let sendArgs = if useArgsOverride: argsOverride else: commandLineParams()
  let cwd =
    try: getCurrentDir()
    except CatchableError: ""
  result = acquireSingleInstance(effectiveKey, sendArgs, cwd)
  if result:
    installSingleInstanceRouting(a)

proc releaseSingleInstanceLock*(a: App) =
  releaseSingleInstance()

proc pollSingleInstance*(a: App) =
  deliverPendingInstanceMessages()

proc setOpenAtLogin*(a: App, enabled: bool) =
  if currentBackend != nil and currentBackend.setOpenAtLogin != nil:
    currentBackend.setOpenAtLogin(enabled)
    return
  when defined(macosx):
    darwinLogin.setOpenAtLogin(enabled)
  elif defined(windows):
    windowsLogin.setOpenAtLogin(enabled, a.identifier)
  elif defined(linux):
    linuxLogin.setOpenAtLogin(enabled, a.identifier, a.name)
  else:
    raise newException(BackendError,
      "setOpenAtLogin requires a supported desktop platform")

proc openAtLogin*(a: App): bool =
  if currentBackend != nil and currentBackend.openAtLogin != nil:
    return currentBackend.openAtLogin()
  when defined(macosx):
    darwinLogin.openAtLogin()
  elif defined(windows):
    windowsLogin.openAtLogin(a.identifier)
  elif defined(linux):
    linuxLogin.openAtLogin(a.identifier)
  else:
    false

proc wasOpenedAtLogin*(a: App): bool =
  hasOpenedAtLoginArg(commandLineParams()) or
    (currentBackend != nil and currentBackend.wasOpenedAtLogin != nil and
     currentBackend.wasOpenedAtLogin())

proc installMenu*(a: App) =
  if currentBackend == nil:
    return
  when defined(windows):
    if a.menu == nil:
      currentBackend.setMenu(PlatformMenu(), MenuHandler())
      return
  when defined(linux) and defined(nimiGtk4):
    if a.menu == nil: return
  let m = if a.menu != nil: a.menu else: defaultMenu(a.name)
  let (platform, handler) = toPlatformMenu(m)
  currentBackend.setMenu(platform, handler)

proc setMenu*(a: App, m: Menu) =
  let previous = a.menu
  a.menu = m
  try:
    if a.ready and currentBackend != nil:
      onMain(proc() = installMenu(a))
  except:
    a.menu = previous
    raise

proc refreshMenu*(a: App) =
  if a.ready and currentBackend != nil:
    onMain(proc() = installMenu(a))

proc setMenuItemEnabled*(a: App, label: string, enabled: bool): bool =
  if a.menu == nil:
    return false
  result = setEnabled(a.menu, label, enabled)
  if result:
    a.refreshMenu()

proc setMenuItemChecked*(a: App, label: string, checked: bool): bool =
  if a.menu == nil:
    return false
  result = setChecked(a.menu, label, checked)
  if result:
    a.refreshMenu()

proc requestQuit*(a: App): bool =
  if a.quitting:
    return true
  let open = openWindows()
  for w in open:
    if not w.closed and not w.fireShouldClose():
      return false
  for w in open:
    if not w.closed:
      w.captureAndSaveGeometry()
  var e = QuitEvent()
  for fn in a.beforeQuitListeners:
    fn(e)
  if e.prevented:
    return false
  a.quitting = true
  if currentBackend != nil:
    currentBackend.quit()
  result = true

proc quit*(a: App) =
  discard a.requestQuit()

proc exit*(a: App, code: int) =
  releaseSingleInstance()
  if currentBackend != nil:
    currentBackend.quit()
  system.quit(code)

proc reportFirstPaint*(a: App, metadata: string = "") =
  ## Standardized first-paint smoke protocol (`--smoke` / `NIMI_SMOKE_OUT`).
  let line = if metadata.len > 0: "first_paint " & metadata else: "first_paint"
  let smokeOut = getEnv(EnvNimiSmokeOut)
  if smokeOut.len > 0:
    try:
      writeFile(smokeOut, line & "\n")
    except CatchableError:
      discard
  if a.smokeQuitOnReady or getEnv(EnvNimiSmoke) == "quit":
    discard postMain(proc() = a.quit())

proc run*(a: App) =
  ## Must be called from the process main thread.
  let generatePath = getEnv(EnvNimiGenerate)
  if generatePath.len > 0:
    if services.len > 0 or backgroundServices.len > 0:
      writeFile(generatePath, generateTypeScript())
    return

  initLoop()
  installSingleInstanceRouting(a)
  windowStateSlug = a.effectiveSlug()
  if a.fixGuiPathOnStart:
    fixGuiPath()
  for arg in commandLineParams():
    if arg in [ArgSmoke, ArgNimiSmoke]:
      a.smokeQuitOnReady = true

  when defined(macosx) or defined(windows) or defined(linux):
    if currentBackend != nil:
      raise newException(BackendError, "An application backend is already active")
    defaultContentRenderer = proc(ctx: pointer, scene: Scene) =
      when defined(nimiGpu):
        if presentScene(ctx, scene): return
      drawScene(ctx, scene)
    when defined(macosx):
      let backend = darwinApp.newDarwinBackend()
    elif defined(windows):
      let backend = windowsApp.newWindowsBackend()
    else:
      let backend = linuxApp.newLinuxBackend()
    currentBackend = backend
    setLoopHooks(backend.signal, backend.isMainThread)
    when defined(macosx):
      setWakeHook(darwinApp.wakeMain)
    elif defined(windows):
      setWakeHook(windowsApp.wakeWindowsMain)
    else:
      setWakeHook(linuxApp.wakeLinuxMain)
    allClosedHook = proc() =
      if a.quitOnLastWindowClosed and not a.quitting:
        discard a.requestQuit()

    var pendingFiles: seq[string]
    var handler = AppHandler()
    handler.ready = proc() =
      a.ready = true
      let queued = a.readyQueue
      a.readyQueue = @[]
      for fn in queued:
        fn()
      when not defined(linux):
        if a.openFilesListeners.len > 0:
          pendingFiles.add launchFiles(commandLineParams(), getCurrentDir())
      a.deliverOpenFiles(move(pendingFiles))
      deliverPendingInstanceMessages()
    handler.quitRequested = proc(): bool =
      a.requestQuit()
    handler.terminated = proc() =
      discard
    handler.openURL = proc(url: string) =
      if a.openFilesListeners.len > 0 and url.startsWith("file://"):
        a.deliverOpenFiles(launchFiles([url], ""))
      else:
        for fn in a.openURLListeners:
          fn(url)
    handler.openFiles = proc(paths: seq[string]) =
      if a.ready:
        a.deliverOpenFiles(paths)
      else:
        pendingFiles.add paths
    handler.dispatch = proc() =
      drainMain()
      drainIpcPool()
      drainPageEvents()
      deliverPendingInstanceMessages()
    try:
      backend.init(handler, AppOptions(name: a.name, identifier: a.identifier))
      installMenu(a)
      backend.run()
    except CatchableError as e:
      discard writeCrashLog("app.run", $e.name & ": " & e.msg, a.effectiveSlug())
      raise
    finally:
      try:
        if backend.shutdown != nil: backend.shutdown()
      finally:
        releaseSingleInstance()
        setIpcCompletion(nil)
        shutdownIpcPool(200)
        shutdownPageEvents()
        shutdownLoop()
        currentBackend = nil
        allClosedHook = nil
        a.ready = false
  else:
    raise newException(BackendError,
      "nimi: this platform has no application backend")
