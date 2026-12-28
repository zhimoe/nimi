## NSApplication lifecycle and the macOS Backend implementation.

import ../[contract, firewall, unsupported]
import ./[clipboard, cookie, desktop, dialogs, login, menu, notification,
          nowplaying, objc, shortcuts, tray, types, watch, window]

const
  NimiAppDelegateClass = "NimiAppDelegate"

proc dispatchTrampoline(ctx: pointer) {.cdecl.} =
  ffiFirewall("darwin.dispatch"):
    if gState != nil and gState.handler.dispatch != nil:
      gState.handler.dispatch()

proc wakeMain*() {.nimcall, gcsafe.} =
  ## Worker-safe wake without touching the closure queue. The cast only covers
  ## dispatch_async_f's non-gcsafe function-pointer type; dispatchTrampoline
  ## itself runs later on the main queue.
  {.cast(gcsafe).}:
    dispatchAsyncMain(dispatchTrampoline)

proc postWake(state: DarwinState) =
  let event = newEventId(NSEventTypeApplicationDefined,
                         NSPoint(x: 0, y: 0), 0, 0, 0x6d67)
  if event != nil:
    sendVoidIdBool(state.nsApp, sel("postEvent:atStart:"), event, false)

proc stopApp(state: DarwinState) =
  if state == nil or state.nsApp == nil:
    return
  state.quitting = true
  sendVoidId(state.nsApp, sel("stop:"), nil)
  postWake(state)

# --- app delegate ----------------------------------------------------------

proc appDidFinishLaunching(self: Id, cmd: SEL, notification: Id) {.cdecl.} =
  ffiFirewall("darwin.appDidFinishLaunching"):
    # AppKit handles the launch Apple Event while it sends this notification,
    # so this is the first point where the login-item marker is readable.
    detectOpenedAtLogin()
    if gState != nil and gState.handler.ready != nil:
      gState.handler.ready()

proc appShouldTerminate(self: Id, cmd: SEL, sender: Id): NSUInteger {.cdecl.} =
  ffiFirewallVal("darwin.appShouldTerminate", NSTerminateNow):
    if gState == nil:
      return NSTerminateNow
    let allow =
      if gState.handler.quitRequested != nil:
        gState.handler.quitRequested()
      else:
        true
    if not allow:
      return NSTerminateCancel
    # Stop our run loop, then tell AppKit not to terminate: App.Run returns and
    # the core owns the final cleanup.
    stopApp(gState)
    NSTerminateCancel

proc appWillTerminate(self: Id, cmd: SEL, notification: Id) {.cdecl.} =
  ffiFirewall("darwin.appWillTerminate"):
    if gState != nil and gState.handler.terminated != nil:
      gState.handler.terminated()

proc appOpenURLs(self: Id, cmd: SEL, application: Id, urls: Id) {.cdecl.} =
  ffiFirewall("darwin.appOpenURLs"):
    if gState == nil or gState.handler.openURL == nil or urls == nil:
      return
    let count = int(sendInt(urls, sel("count")))
    for i in 0 ..< count:
      let url = sendIdUInt(urls, sel("objectAtIndex:"), NSUInteger(i))
      let text = goString(send0(url, sel("absoluteString")))
      if text.len > 0:
        gState.handler.openURL(text)

proc appOpenFiles(self: Id, cmd: SEL, application, filenames: Id) {.cdecl.} =
  var replied = false
  ffiFirewall("darwin.appOpenFiles"):
    if gState == nil or gState.handler.openFiles == nil:
      replied = true
      sendVoidInt(application, sel("replyToOpenOrPrint:"), 2)
      return
    var paths: seq[string]
    let count = int(sendInt(filenames, sel("count")))
    for i in 0 ..< count:
      let path = goString(sendIdUInt(filenames, sel("objectAtIndex:"), NSUInteger(i)))
      if path.len > 0: paths.add path
    gState.handler.openFiles(paths)
    replied = true
    sendVoidInt(application, sel("replyToOpenOrPrint:"), 0)
  if not replied:
    try: sendVoidInt(application, sel("replyToOpenOrPrint:"), 2)
    except Exception: discard

proc appShouldTerminateAfterLastWindowClosed(self: Id, cmd: SEL,
                                            sender: Id): bool {.cdecl.} =
  ffiFirewallVal("darwin.appShouldTerminateAfterLastWindowClosed", false):
    false

proc installMenu(state: DarwinState, appName: string) =
  let mainMenu = send0(loadClass("NSMenu"), sel("new"))
  let appItem = cast[MsgSendInitMenuItem](msgSend)(
    send0(loadClass("NSMenuItem"), sel("alloc")),
    sel("initWithTitle:action:keyEquivalent:"),
    nsString(appName), cast[SEL](nil), nsString(""))
  let appMenu = send0(loadClass("NSMenu"), sel("new"))
  sendVoidId(appItem, sel("setSubmenu:"), appMenu)
  sendVoidId(mainMenu, sel("addItem:"), appItem)

  let quitItem = cast[MsgSendInitMenuItem](msgSend)(
    send0(loadClass("NSMenuItem"), sel("alloc")),
    sel("initWithTitle:action:keyEquivalent:"),
    nsString("Quit " & appName), sel("terminate:"), nsString("q"))
  sendVoidId(quitItem, sel("setTarget:"), state.nsApp)
  sendVoidUInt(quitItem, sel("setKeyEquivalentModifierMask:"),
               NSEventModifierFlagCommand)
  sendVoidId(appMenu, sel("addItem:"), quitItem)
  sendVoidId(state.nsApp, sel("setMainMenu:"), mainMenu)

proc initApp(state: DarwinState, h: AppHandler, opts: AppOptions) =
  gState = state
  state.handler = h
  state.nsApp = send0(loadClass("NSApplication"), sel("sharedApplication"))
  if state.nsApp == nil:
    raise newException(BackendError, "cannot open NSApplication")
  sendVoidInt(state.nsApp, sel("setActivationPolicy:"),
              NSApplicationActivationPolicyRegular)

  let delegateClass = registerClass(NimiAppDelegateClass, loadClass("NSObject"), [
    ("applicationDidFinishLaunching:",
      cast[pointer](appDidFinishLaunching), "v@:@"),
    ("applicationShouldTerminate:",
      cast[pointer](appShouldTerminate), "Q@:@"),
    ("applicationWillTerminate:",
      cast[pointer](appWillTerminate), "v@:@"),
    ("application:openURLs:",
      cast[pointer](appOpenURLs), "v@:@@"),
    ("application:openFiles:",
      cast[pointer](appOpenFiles), "v@:@@"),
    ("applicationShouldTerminateAfterLastWindowClosed:",
      cast[pointer](appShouldTerminateAfterLastWindowClosed), "c@:@"),
  ])
  state.appDelegate = send0(delegateClass, sel("new"))
  sendVoidId(state.nsApp, sel("setDelegate:"), state.appDelegate)
  installDesktopObservers()

  installMenu(state, if opts.name.len > 0: opts.name else: "Nimi")
  sendVoidBool(state.nsApp, sel("activateIgnoringOtherApps:"), true)

proc newDarwinBackend*(): Backend =
  if not dispatchAvailable():
    raise newException(BackendError, "libdispatch main queue is unavailable")
  let state = DarwinState(nextWindowId: 1)
  result = newUnsupportedBackend("darwin")
  result.name = "darwin/wkwebview"
  result.shutdown = proc() = shutdownNotifications()
  result.capabilities = proc(): set[PlatformCapability] =
    {pcWebView, pcNativeUI, pcCustomScheme, pcTray, pcNotification,
     pcGlobalShortcut, pcLoginItem, pcNowPlaying, pcFileWatch,
     pcPopupMenu, pcClipboardHTML, pcSingleInstance}
  result.webViewAvailable = proc(): bool =
    darwinWebViewAvailable()
  result.clipboard = newDarwinClipboard()
  result.dialogs = newDarwinDialogs()
  installDesktopBackend(result)
  installShortcutBackend(result)
  installCookieBackend(result)
  installNowPlayingBackend(result)
  result.setMenu = proc(menu: PlatformMenu, h: MenuHandler) =
    installPlatformMenu(menu, h)
  result.newTray = proc(opts: PlatformTrayOptions): NativeTray =
    createTray(opts)
  result.watchFiles = proc(path: string,
                           h: proc(e: PlatformFileEvent)): NativeFileWatcher =
    watchFiles(path, h)
  result.notify = proc(n: PlatformNotification) = sendNotification(n)
  result.init = proc(h: AppHandler, opts: AppOptions) =
    initApp(state, h, opts)
  result.run = proc() =
    sendVoid(state.nsApp, sel("run"))
  result.quit = proc() =
    unregisterAllShortcuts()
    stopApp(state)
  result.signal = proc() =
    dispatchAsyncMain(dispatchTrampoline)
  result.step = proc() =
    discard
  result.wake = proc() =
    discard
  result.isMainThread = proc(): bool =
    isMainThread()
  result.newWindow = proc(opts: PlatformWindowOptions,
                          h: WindowHandler): NativeWindow =
    createWindow(state, opts, h)
  result.setOpenAtLogin = proc(enabled: bool) =
    login.setOpenAtLogin(enabled)
  result.openAtLogin = proc(): bool =
    login.openAtLogin()
  result.wasOpenedAtLogin = proc(): bool =
    login.wasOpenedAtLogin()
