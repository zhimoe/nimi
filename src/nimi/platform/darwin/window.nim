## NSWindow + WKWebView + the runtime-defined delegate that receives page
## messages and window close events.

import std/[math, monotimes, strutils, tables]

import ../[bridge, contract, firewall, pagepolicy, unsupported]
import ./[drop, menu, objc, page, protocol, surface, types]
export surface.keyName

const
  NimiMessageHandlerName = "nimi"
  NimiWindowDelegateClass = "NimiWindowDelegate"

type
  EvalBlockDescriptor {.bycopy.} = object
    reserved: uint
    size: uint

  EvalBlock {.bycopy.} = object
    isa: pointer
    flags: int32
    reserved: int32
    invoke: pointer
    descriptor: ptr EvalBlockDescriptor
    requestId: uint64

  PendingDarwinEval = object
    windowId: uint64
    cb: PlatformEvalCallback

var
  evalBlockDesc = EvalBlockDescriptor(reserved: 0, size: uint(sizeof(EvalBlock)))
  pendingDarwinEvals: Table[uint64, PendingDarwinEval]
  nextDarwinEvalId: uint64 = 0

proc wkJsErrorString(err: Id): string =
  if err == nil:
    return "JavaScript evaluation failed"
  let userInfo = send0(err, sel("userInfo"))
  if userInfo != nil:
    let jsMsg = sendId1(userInfo, sel("objectForKey:"),
                        nsString("WKJavaScriptExceptionMessage"))
    if jsMsg != nil:
      let text = goString(jsMsg)
      if text.len > 0:
        let nameObj = sendId1(userInfo, sel("objectForKey:"),
                              nsString("WKJavaScriptExceptionName"))
        let errName = if nameObj != nil: goString(nameObj) else: ""
        if errName.len > 0 and not text.startsWith(errName):
          return errName & ": " & text
        return text
  let desc = goString(send0(err, sel("localizedDescription")))
  if desc.len > 0: desc else: "JavaScript evaluation failed"

template windowGuard(body: untyped) =
  ffiFirewall("darwin.window", body)

proc evalBlockDone(blk: ptr EvalBlock, res: Id, err: Id) {.cdecl.} =
  windowGuard:
    if blk == nil:
      return
    let reqId = blk.requestId
    var item: PendingDarwinEval
    if not pendingDarwinEvals.pop(reqId, item) or item.cb == nil:
      return
    if err != nil:
      item.cb("", wkJsErrorString(err))
    elif res == nil:
      item.cb("", "")
    else:
      item.cb(goString(res), "")

proc cancelDarwinWindowEvals(windowId: uint64) =
  var ids: seq[uint64]
  for reqId, item in pendingDarwinEvals:
    if item.windowId == windowId:
      ids.add reqId
  for reqId in ids:
    var item: PendingDarwinEval
    if pendingDarwinEvals.pop(reqId, item) and item.cb != nil:
      item.cb("", "Window closed")

proc callDarwinAsyncJs(windowId: uint64, webView: Id, body: string,
                       done: PlatformEvalCallback) =
  if webView == nil:
    if done != nil: done("", "Window has no web view")
    return
  inc nextDarwinEvalId
  let reqId = nextDarwinEvalId
  var stackBlock = EvalBlock(isa: stackBlockIsa, invoke: cast[pointer](evalBlockDone),
                             descriptor: addr evalBlockDesc, requestId: reqId)
  let blk = blockCopy(addr stackBlock)
  if blk == nil:
    done("", "Cannot allocate WKWebView completion handler")
    return
  defer: blockRelease(blk)
  pendingDarwinEvals[reqId] = PendingDarwinEval(windowId: windowId, cb: done)
  withPool(proc() =
    let world = send0(loadClass("WKContentWorld"), sel("pageWorld"))
    cast[MsgSendCallAsyncJS](msgSend)(
      webView,
      sel("callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:"),
      nsString(body), nil, nil, world, cast[pointer](blk)))

proc windowLookupId(delegate: Id): uint64 =
  if gState == nil:
    return 0
  gState.delegateToId.getOrDefault(delegate, 0'u64)

# --- runtime delegate methods ---------------------------------------------

proc windowShouldClose(self: Id, cmd: SEL, sender: Id): bool {.cdecl.} =
  result = true
  windowGuard:
    let id = windowLookupId(self)
    if id == 0:
      return true
    let h = gState.windowHandlers.getOrDefault(id)
    if h.shouldClose == nil:
      return true
    result = h.shouldClose(id)

proc windowWillClose(self: Id, cmd: SEL, notification: Id) {.cdecl.} =
  windowGuard:
    let id = windowLookupId(self)
    if id == 0:
      return
    if gState.windowTimers.hasKey(id):
      let timer = gState.windowTimers[id]
      if timer != nil:
        sendVoid(timer, sel("invalidate"))
      gState.windowTimers.del(id)
    gState.animationLast.del(id)
    let surfaceView = gState.surfaceViews.getOrDefault(id)
    if surfaceView != nil:
      let ctx = gState.inputContexts.getOrDefault(surfaceView)
      if ctx != nil:
        gState.inputContexts.del(surfaceView)
        release(ctx)
    let h = gState.windowHandlers.getOrDefault(id)
    if h.closed != nil:
      ffiFirewall("darwin.window.closed"):
        h.closed(id)
    gState.windowHandlers.del(id)
    gState.delegateToId.del(self)
    let webView = gState.webViews.getOrDefault(id)
    if webView != nil:
      gState.webViewToId.del(webView)
    gState.webViews.del(id)
    gState.consumeActivationClicks.del(id)
    gState.userContentControllers.del(id)
    gState.windowDelegates.del(id)
    removePagePolicy(self)
    if surfaceView != nil:
      let sh = gState.surfaceHandlers.getOrDefault(id)
      if sh.detach != nil: sh.detach(surfaceView)
      gState.surfaceToId.del(surfaceView)
    gState.surfaceViews.del(id)
    gState.surfaceHandlers.del(id)
    gState.imeWindows.del(id)
    cancelDarwinWindowEvals(id)
    releaseSchemeHandler(id)

proc didReceiveScriptMessage(self: Id, cmd: SEL, controller: Id,
                             message: Id) {.cdecl.} =
  windowGuard:
    let id = windowLookupId(self)
    if id == 0 or not trustedMessage(self, message):
      return
    let body = send0(message, sel("body"))
    let text = goString(body)
    let h = gState.windowHandlers.getOrDefault(id)
    if h.message != nil:
      h.message(id, text)

proc windowAnimationTick(self: Id, cmd: SEL, timer: Id) {.cdecl.} =
  windowGuard:
    if gState == nil:
      return
    let id = windowLookupId(self)
    if id == 0:
      return
    let h = gState.windowHandlers.getOrDefault(id)
    if h.frame == nil:
      return
    let now = getMonoTime().ticks.float64 / 1_000_000_000.0
    let last = gState.animationLast.getOrDefault(id, now)
    gState.animationLast[id] = now
    let dt = if last <= 0: 0.0 else: now - last
    h.frame(id, now, dt)

proc windowDidBecomeKey(self: Id, cmd: SEL, notification: Id) {.cdecl.} =
  windowGuard:
    let id = windowLookupId(self)
    if id == 0:
      return
    let h = gState.windowHandlers.getOrDefault(id)
    if h.focused != nil:
      h.focused(id)

proc windowDidResignKey(self: Id, cmd: SEL, notification: Id) {.cdecl.} =
  windowGuard:
    let id = windowLookupId(self)
    if id == 0:
      return
    let h = gState.windowHandlers.getOrDefault(id)
    if h.blurred != nil:
      h.blurred(id)

proc windowDidBecomeMain(self: Id, cmd: SEL, notification: Id) {.cdecl.} =
  windowGuard: windowDidBecomeKey(self, cmd, notification)

proc windowDidResignMain(self: Id, cmd: SEL, notification: Id) {.cdecl.} =
  windowGuard: windowDidResignKey(self, cmd, notification)

proc primaryScreenFrame(): tuple[frame: NSRect, available: bool] =
  let list = send0(loadClass("NSScreen"), sel("screens"))
  if list != nil and int(sendInt(list, sel("count"))) > 0:
    let first = sendIdUInt(list, sel("objectAtIndex:"), NSUInteger(0))
    return (sendRect(first, sel("frame")), true)

proc appKitOrigin(win: Id, x, y: int): NSPoint =
  ## Nimi window coordinates are top-left relative to the primary display.
  let (primary, available) = primaryScreenFrame()
  if available:
    let frame = sendRect(win, sel("frame"))
    return NSPoint(
      x: primary.x + CGFloat(x),
      y: primary.y + primary.h - CGFloat(y) - frame.h)
  result = NSPoint(x: CGFloat(x), y: CGFloat(y))

proc webViewAcceptsFirstMouse(self: Id, cmd: SEL, event: Id): bool {.cdecl.} =
  ffiFirewallVal("darwin.webView.acceptsFirstMouse", true):
    ## The page follows its host window: by default the activation click is
    ## the page's, as it is native UI's; consumeActivationClick withholds it
    ## so it only brings the window forward.
    if gState == nil:
      return true
    let id = gState.webViewToId.getOrDefault(self, 0'u64)
    id == 0 or not gState.consumeActivationClicks.getOrDefault(id, false)

proc webViewClass(): Id =
  registerClass("NimiWebView", loadClass("WKWebView"), [
    ("acceptsFirstMouse:", cast[pointer](webViewAcceptsFirstMouse), "c@:@"),
  ])

proc delegateClass(): Id =
  registerClass(NimiWindowDelegateClass, loadClass("NSObject"), [
    ("windowShouldClose:", cast[pointer](windowShouldClose), "c@:@"),
    ("windowWillClose:", cast[pointer](windowWillClose), "v@:@"),
    ("userContentController:didReceiveScriptMessage:",
      cast[pointer](didReceiveScriptMessage), "v@:@@"),
    ("webView:decidePolicyForNavigationAction:decisionHandler:",
      cast[pointer](decideNavigation), "v@:@@@?"),
    ("webView:decidePolicyForNavigationResponse:decisionHandler:",
      cast[pointer](decideResponse), "v@:@@@?"),
    ("webView:didCommitNavigation:", cast[pointer](committedNavigation), "v@:@@"),
    ("webView:navigationAction:didBecomeDownload:", cast[pointer](becameDownload), "v@:@@@"),
    ("webView:navigationResponse:didBecomeDownload:", cast[pointer](becameDownload), "v@:@@@"),
    ("download:decideDestinationUsingResponse:suggestedFilename:completionHandler:",
      cast[pointer](decideDownload), "v@:@@@@?"),
    ("webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:",
      cast[pointer](createPopup), "@@:@@@@"),
    ("webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:",
      cast[pointer](mediaPermission), "v@:@@@q@?"),
    ("webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:",
      cast[pointer](locationPermission), "v@:@@@@?"),
    ("windowDidBecomeKey:", cast[pointer](windowDidBecomeKey), "v@:@"),
    ("windowDidResignKey:", cast[pointer](windowDidResignKey), "v@:@"),
    ("windowDidBecomeMain:", cast[pointer](windowDidBecomeMain), "v@:@"),
    ("windowDidResignMain:", cast[pointer](windowDidResignMain), "v@:@"),
    ("animationTick:", cast[pointer](windowAnimationTick), "v@:@"),
  ])

proc keyTextForCode(keyCode: int): string =
  case keyCode
  of 0: "a"
  of 1: "s"
  of 2: "d"
  of 3: "f"
  of 4: "h"
  of 5: "g"
  of 6: "z"
  of 7: "x"
  of 8: "c"
  of 9: "v"
  of 11: "b"
  of 12: "q"
  of 13: "w"
  of 14: "e"
  of 15: "r"
  of 16: "y"
  of 17: "t"
  of 31: "o"
  of 32: "u"
  of 34: "i"
  of 35: "p"
  of 37: "l"
  of 38: "j"
  of 40: "k"
  of 45: "n"
  of 46: "m"
  of 49: " "
  else: ""

# --- window creation -------------------------------------------------------

proc createWindow*(state: DarwinState, opts: PlatformWindowOptions,
                   h: WindowHandler): NativeWindow =
  if not isMainThread():
    raise newException(BackendError, "Create windows on the main thread")
  let id = h.windowId
  let trust = if opts.content: PageTrust() else: opts.pageTrust()
  var style = NSWindowStyleMaskTitled or NSWindowStyleMaskClosable or
              NSWindowStyleMaskMiniaturizable
  if opts.resizable:
    style = style or NSWindowStyleMaskResizable

  let frame = NSRect(x: 100, y: 100,
                     w: float64(if opts.width > 0: opts.width else: 800),
                     h: float64(if opts.height > 0: opts.height else: 600))
  let win = cast[MsgSendInitWindow](msgSend)(
    send0(loadClass("NSWindow"), sel("alloc")),
    sel("initWithContentRect:styleMask:backing:defer:"),
    frame, style, NSBackingStoreBuffered, false)
  if win == nil:
    raise newException(BackendError, "cannot create NSWindow")
  sendVoidBool(win, sel("setReleasedWhenClosed:"), false)
  sendVoidId(win, sel("setTitle:"), nsString(opts.title))

  let delegate = send0(delegateClass(), sel("new"))
  state.windowHandlers[id] = h
  state.imeWindows[id] = opts.ime
  state.consumeActivationClicks[id] = opts.consumeActivationClick
  state.delegateToId[delegate] = id
  state.windowDelegates[id] = delegate

  var webView: Id = nil
  var surfaceView: Id = nil

  if opts.content:
    let viewClass = surfaceClass()
    let view = cast[MsgSendInitView](msgSend)(
      send0(viewClass, sel("alloc")),
      sel("initWithFrame:"), NSRect(x: 0, y: 0, w: frame.w, h: frame.h))
    when not defined(nimiCpuOnly): sendVoidBool(view, sel("setWantsLayer:"), true)
    if opts.acceptDrops: registerDropTypes(view)
    sendVoidUInt(view, sel("setAutoresizingMask:"),
                 NSViewWidthSizable or NSViewHeightSizable)
    state.surfaceHandlers[id] = h.surface
    state.surfaceViews[id] = view
    state.surfaceToId[view] = id
    sendVoidId(win, sel("setContentView:"), view)
    sendVoidId(win, sel("makeFirstResponder:"), view)
    sendVoidBool(win, sel("setAcceptsMouseMovedEvents:"), true)
    surfaceView = view
  else:
    let config = send0(loadClass("WKWebViewConfiguration"), sel("new"))
    let dataStore =
      if opts.ephemeral:
        send0(loadClass("WKWebsiteDataStore"), sel("nonPersistentDataStore"))
      else:
        send0(loadClass("WKWebsiteDataStore"), sel("defaultDataStore"))
    if dataStore != nil:
      sendVoidId(config, sel("setWebsiteDataStore:"), dataStore)
    if opts.scheme.len > 0 and (opts.serveScheme != nil or opts.fileRoot.len > 0):
      discard attachSchemeHandler(config, opts.scheme, opts.fileRoot, id,
                                  opts.serveScheme, trust)
    let ucc = send0(config, sel("userContentController"))
    sendVoidId2(ucc, sel("addScriptMessageHandler:name:"), delegate,
                nsString(NimiMessageHandlerName))
    setPagePolicy(delegate, opts.page, trust)
    let scriptSource = trustedBridgeJs(opts, trust)
    let userScript = cast[MsgSendInitUserScript](msgSend)(
      send0(loadClass("WKUserScript"), sel("alloc")),
      sel("initWithSource:injectionTime:forMainFrameOnly:"),
      nsString(scriptSource), WKUserScriptInjectionTimeAtDocumentStart, true)
    sendVoidId(ucc, sel("addUserScript:"), userScript)
    release(userScript)

    webView = cast[MsgSendInitWebView](msgSend)(
      send0(webViewClass(), sel("alloc")),
      sel("initWithFrame:configuration:"),
      NSRect(x: 0, y: 0, w: frame.w, h: frame.h), config)
    if webView == nil:
      raise newException(BackendError, "cannot create WKWebView")
    sendVoidId(webView, sel("setNavigationDelegate:"), delegate)
    sendVoidId(webView, sel("setUIDelegate:"), delegate)
    sendVoidUInt(webView, sel("setAutoresizingMask:"),
                 NSViewWidthSizable or NSViewHeightSizable)
    sendVoidId(win, sel("setContentView:"), webView)
    state.webViews[id] = webView
    state.webViewToId[webView] = id
    state.userContentControllers[id] = ucc

    if opts.html.len > 0:
      sendVoidId2(webView, sel("loadHTMLString:baseURL:"), nsString(opts.html), nil)
    elif opts.url.len > 0:
      sendVoidId(webView, sel("loadRequest:"), nsRequest(nsURL(opts.url)))

  sendVoidId(win, sel("setDelegate:"), delegate)
  sendVoidId(win, sel("makeKeyAndOrderFront:"), nil)
  sendVoidBool(state.nsApp, sel("activateIgnoringOtherApps:"), true)

  result = newUnsupportedNativeWindow("darwin")
  result.id = id
  result.setTitle = proc(title: string) =
    sendVoidId(win, sel("setTitle:"), nsString(title))
  result.show = proc() =
    sendVoidId(win, sel("makeKeyAndOrderFront:"), nil)
    sendVoidBool(state.nsApp, sel("activateIgnoringOtherApps:"), true)
  result.close = proc() =
    sendVoid(win, sel("close"))
  result.hide = proc() =
    sendVoidId(win, sel("orderOut:"), nil)
  result.focus = proc() =
    sendVoidId(win, sel("makeKeyAndOrderFront:"), nil)
    sendVoidBool(state.nsApp, sel("activateIgnoringOtherApps:"), true)
  result.center = proc() =
    sendVoid(win, sel("center"))
  result.minimize = proc() =
    sendVoidId(win, sel("miniaturize:"), nil)
  result.deminimize = proc() =
    sendVoid(win, sel("deminiaturize:"))
  result.zoom = proc() =
    sendVoidId(win, sel("performZoom:"), nil)
  result.toggleFullScreen = proc() =
    sendVoidId(win, sel("toggleFullScreen:"), nil)
  result.isFullScreen = proc(): bool =
    result = (sendUInt(win, sel("styleMask")) and
              NSWindowStyleMaskFullScreen) != 0
  result.isFocused = proc(): bool =
    result = sendBool(win, sel("isKeyWindow"))
  result.isVisible = proc(): bool =
    sendBool(win, sel("isVisible")) and not sendBool(win, sel("isMiniaturized"))
  result.isMinimized = proc(): bool =
    sendBool(win, sel("isMiniaturized"))
  result.isMaximized = proc(): bool =
    (sendUInt(win, sel("styleMask")) and NSWindowStyleMaskFullScreen) == 0 and
      sendBool(win, sel("isZoomed"))
  result.setSize = proc(width, height: int) =
    sendVoidSize(win, sel("setContentSize:"),
                 NSSize(w: CGFloat(width), h: CGFloat(height)))
  result.setPosition = proc(x, y: int) =
    sendVoidPoint(win, sel("setFrameOrigin:"), appKitOrigin(win, x, y))
  result.getSize = proc(width, height: var int) =
    let frame = sendRect(win, sel("frame"))
    let content = sendRectRect(win, sel("contentRectForFrameRect:"), frame)
    width = int(round(content.w))
    height = int(round(content.h))
  result.getPosition = proc(x, y: var int) =
    let frame = sendRect(win, sel("frame"))
    let (primary, available) = primaryScreenFrame()
    if available:
      x = int(round(frame.x - primary.x))
      y = int(round(primary.y + primary.h - frame.y - frame.h))
    else:
      x = int(round(frame.x))
      y = int(round(frame.y))
  result.setResizable = proc(resizable: bool) =
    var mask = sendUInt(win, sel("styleMask"))
    if resizable:
      mask = mask or NSWindowStyleMaskResizable
    else:
      mask = mask and not NSWindowStyleMaskResizable
    sendVoidUInt(win, sel("setStyleMask:"), mask)
  result.setAlwaysOnTop = proc(always: bool) =
    sendVoidInt(win, sel("setLevel:"),
                if always: int(NSFloatingWindowLevel)
                else: int(NSNormalWindowLevel))
  result.setCursor = proc(cursor: CursorShape) =
    let cls = loadClass("NSCursor")
    if cls == nil:
      return
    let name =
      case cursor
      of csDefault: "arrowCursor"
      of csPointer: "pointingHandCursor"
      of csText: "IBeamCursor"
      of csMove: "openHandCursor"
      of csEwResize: "resizeLeftRightCursor"
      of csNsResize: "resizeUpDownCursor"
    let c = send0(cls, sel(name))
    if c != nil:
      sendVoid(c, sel("set"))
  result.popupMenu = proc(pm: PlatformMenu, handler: MenuHandler, x, y: int) =
    let target = newMenuTarget(handler)
    let nsMenu = buildMenu(pm.items, target)
    let anchorView = if surfaceView != nil: surfaceView else: webView
    if x >= 0 and y >= 0 and anchorView != nil:
      let bounds = sendRect(anchorView, sel("bounds"))
      let flipped = sendBool(anchorView, sel("isFlipped"))
      let py = if flipped: CGFloat(y) else: bounds.h - CGFloat(y)
      discard cast[MsgSendPopupMenu](msgSend)(
        nsMenu, sel("popUpMenuPositioningItem:atLocation:inView:"),
        nil, NSPoint(x: CGFloat(x), y: py), anchorView)
    else:
      let mouse = sendPoint(loadClass("NSEvent"), sel("mouseLocation"))
      discard cast[MsgSendPopupMenu](msgSend)(
        nsMenu, sel("popUpMenuPositioningItem:atLocation:inView:"),
        nil, mouse, nil)
    if gState != nil:
      gState.menuTargets.del(target)
    release(target)
    release(nsMenu)

  if opts.content:
    result.loadHTML = proc(html: string, baseURL: string) = discard
    result.loadURL = proc(url: string) = discard
    result.eval = proc(js: string) = discard
    result.evalWithResult = proc(js: string, cb: PlatformEvalCallback) =
      if cb != nil: cb("", "Window has no web page")
    result.requestFrame = proc() =
      sendVoidBool(surfaceView, sel("setNeedsDisplay:"), true)
    result.startAnimation = proc(fps: int) =
      if state.windowTimers.hasKey(id):
        let old = state.windowTimers[id]
        if old != nil:
          sendVoid(old, sel("invalidate"))
      state.animationLast[id] = getMonoTime().ticks.float64 / 1_000_000_000.0
      let rate = if fps > 0: fps else: 60
      let timer = scheduledTimer(1.0 / float64(rate), delegate,
                                 "animationTick:", true)
      if timer != nil:
        state.windowTimers[id] = timer
    result.stopAnimation = proc() =
      if state.windowTimers.hasKey(id):
        let timer = state.windowTimers[id]
        if timer != nil:
          sendVoid(timer, sel("invalidate"))
        state.windowTimers.del(id)
      state.animationLast.del(id)
    result.testClick = proc(x, y: float32) =
      let winNum = sendInt(win, sel("windowNumber"))
      let loc = NSPoint(x: CGFloat(x), y: CGFloat(frame.h - CGFloat(y)))
      let selector = sel("mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:")
      for typ in [NSUInteger(1), NSUInteger(2)]:
        let event = cast[MsgSendMouseEvent](msgSend)(
          loadClass("NSEvent"), selector, typ, loc, 0, 0.0, winNum, nil,
          0, 1, 1.0'f32)
        if event != nil:
          sendVoidId(state.nsApp, sel("sendEvent:"), event)
    proc sendKeyEvent(text: string, keyCode: uint16, flags: uint32 = 0) =
      let winNum = sendInt(win, sel("windowNumber"))
      let chars = nsString(text)
      var eventFlags = 0'u32
      if (flags and KeyShift) != 0: eventFlags = eventFlags or uint32(NSEventModifierFlagShift)
      if (flags and KeyControl) != 0: eventFlags = eventFlags or uint32(NSEventModifierFlagControl)
      if (flags and KeyAlt) != 0: eventFlags = eventFlags or uint32(NSEventModifierFlagOption)
      if (flags and KeyCommand) != 0: eventFlags = eventFlags or uint32(NSEventModifierFlagCommand)
      let event = cast[MsgSendKeyEvent](msgSend)(
        loadClass("NSEvent"),
        sel("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:"),
        10, NSPoint(x: 0, y: 0), NSUInteger(eventFlags), 0.0, winNum, nil,
        chars, chars, false, keyCode)
      if event != nil:
        sendVoidId(state.nsApp, sel("sendEvent:"), event)
    result.testKey = proc(keyCode: int) =
      sendKeyEvent("", uint16(keyCode))
    result.testKeyText = proc(text: string) =
      sendKeyEvent(text, 0)
    result.testKeyMods = proc(keyCode: int, modifiers: uint32) =
      sendKeyEvent(keyTextForCode(keyCode), uint16(keyCode), modifiers)
    result.testMenuKey = proc(keyCode: int, modifiers: uint32) =
      let flags = NSUInteger(
        (if (modifiers and KeyShift) != 0: NSEventModifierFlagShift else: 0) or
        (if (modifiers and KeyControl) != 0: NSEventModifierFlagControl else: 0) or
        (if (modifiers and KeyAlt) != 0: NSEventModifierFlagOption else: 0) or
        (if (modifiers and KeyCommand) != 0: NSEventModifierFlagCommand else: 0))
      let chars = nsString(keyTextForCode(keyCode))
      let event = cast[MsgSendKeyEvent](msgSend)(
        loadClass("NSEvent"),
        sel("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:"),
        10, NSPoint(x: 0, y: 0), flags, 0.0,
        sendInt(win, sel("windowNumber")), nil, chars, chars, false,
        uint16(keyCode))
      if event != nil:
        let mainMenu = send0(state.nsApp, sel("mainMenu"))
        if mainMenu != nil:
          when defined(nimiClipDebug):
            let ok = sendBoolId(mainMenu, sel("performKeyEquivalent:"), event)
            echo "performKeyEquivalent code=", keyCode, " ok=", ok,
                 " chars=", keyTextForCode(keyCode)
          else:
            discard sendBoolId(mainMenu, sel("performKeyEquivalent:"), event)
    result.destroy = proc() =
      sendVoidId(win, sel("setContentView:"), nil)
      sendVoid(win, sel("close"))
  else:
    result.updatePageTrust = proc(newTrust: PageTrust) =
      updatePagePolicyTrust(delegate, newTrust)
      updateSchemeTrust(id, newTrust)
      let u = state.userContentControllers.getOrDefault(id)
      if u != nil:
        sendVoid(u, sel("removeAllUserScripts"))
        let scriptSource = trustedBridgeJs(opts, newTrust)
        let userScript = cast[MsgSendInitUserScript](msgSend)(
          send0(loadClass("WKUserScript"), sel("alloc")),
          sel("initWithSource:injectionTime:forMainFrameOnly:"),
          nsString(scriptSource), WKUserScriptInjectionTimeAtDocumentStart, true)
        sendVoidId(u, sel("addUserScript:"), userScript)
        release(userScript)
    result.loadHTML = proc(html: string, baseURL: string) =
      let base = if baseURL.len > 0: nsURL(baseURL) else: nil
      sendVoidId2(webView, sel("loadHTMLString:baseURL:"), nsString(html), base)
    result.loadURL = proc(url: string) =
      sendVoidId(webView, sel("loadRequest:"), nsRequest(nsURL(url)))
    result.eval = proc(js: string) =
      sendVoidId2(webView, sel("evaluateJavaScript:completionHandler:"),
                 nsString(js), nil)
    result.evalWithResult = proc(js: string, cb: PlatformEvalCallback) =
      runEvalWithEnvelope(js,
        proc(asyncBody: string, done: PlatformEvalCallback) =
          callDarwinAsyncJs(id, webView, asyncBody, done),
        cb)
    result.requestFrame = proc() = discard
    result.startAnimation = proc(fps: int) = discard
    result.stopAnimation = proc() = discard
    result.destroy = proc() =
      cancelDarwinWindowEvals(id)
      let u = state.userContentControllers.getOrDefault(id)
      if u != nil:
        sendVoidId(u, sel("removeScriptMessageHandlerForName:"),
                  nsString(NimiMessageHandlerName))
      sendVoidId(webView, sel("setNavigationDelegate:"), nil)
      sendVoid(webView, sel("stopLoading"))
      sendVoidId(win, sel("setContentView:"), nil)
      sendVoid(win, sel("close"))

