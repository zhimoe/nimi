## WebView2 host and the Nimi bridge.
##
## Custom schemes (`nimi://app/*`) are intercepted via `WebResourceRequested`
## and routed through Nim's unified `FileServer` / `serveScheme` callback,
## aligning Windows with macOS (`WKURLSchemeHandler`) and Linux (`WebKitGTK`).
when not defined(windows):
  {.error: "WebView2 requires Windows".}

import std/[json, os, strutils, tables, tempfiles, uri, widestrs]

import ../[bridge, contract, firewall, loop, pagepolicy, scheme]

const
  header = (currentSourcePath.parentDir / "webview2" / "webview2.h")
    .replace('\\', '/')
  loaderHint = currentSourcePath.parentDir / "webview2" / "sdk" /
    (when defined(arm64): "arm64" else: "x64") / "WebView2Loader.dll"

{.compile: "webview2/webview2.c".}
{.compile: "webview2/file_stream.c".}
{.passL: "-lole32 -luuid -lcrypt32".}

type
  NativeWebResource {.importc: "NimiWebResource", header: header, bycopy.} = object
    data: pointer
    length: csize_t
    file_path: pointer
    file_offset, content_length: int64
    mime: pointer
    content_range: pointer
    cors_origin: pointer
    status: cint
    accept_ranges: cint

  Callbacks {.importc: "NimiWebView2Callbacks", header: header, bycopy.} = object
    ready: proc(context: pointer) {.cdecl.}
    message: proc(context: pointer, source, text: cstring) {.cdecl.}
    navigation: proc(context: pointer, url: cstring, userInitiated, popup: cint): cint {.cdecl.}
    permission: proc(context: pointer, source, origin: cstring, kind: cint): cint {.cdecl.}
    download: proc(context: pointer, source, url, filename: cstring): cstring {.cdecl.}
    free_string: proc(text: pointer) {.cdecl.}
    error: proc(context: pointer, text: cstring) {.cdecl.}
    finalized: proc(context: pointer) {.cdecl.}
    serve_resource: proc(context: pointer, path, httpMethod, rangeHeader,
                         originHeader: cstring,
                         outRes: ptr NativeWebResource): cint {.cdecl.}
    free_resource: proc(res: ptr NativeWebResource) {.cdecl.}
    context: pointer

  NativeCookie {.importc: "NimiCookie", header: header, bycopy.} = object
    name, value, domain, path: WideCString
    secure, http_only: cint
  CookiesDone = proc(context: pointer, id: uint, list: ptr NativeCookie,
                     count: cuint, status: int32) {.cdecl.}
  EvalDone = proc(context: pointer, id: uint, resultJson: cstring,
                  errorText: cstring) {.cdecl.}
  CookieCallback = proc(cookies: seq[PlatformCookie])
  ReadyCallback = proc(view: WebView2, ready: bool)

  WebView2* = ref object
    owner: pointer
    userId: uint64
    handler: WindowHandler
    windowOpts: PlatformWindowOptions
    serveScheme: PlatformSchemeHandler
    pageOptions: PageOptions
    trust: PageTrust
    error: string
    userDataDir: string
    ephemeralDir: bool
    readyCallbacks: seq[ReadyCallback]
    cookieCallbacks: Table[uint, CookieCallback]
    evalCallbacks: Table[uint, PlatformEvalCallback]
    nextCookieId: uint
    nextEvalId: uint

var webviews: Table[pointer, WebView2]

proc cAvailable(loaderHint: WideCString): cint
  {.cdecl, importc: "nimi_webview2_available", header: header.}
proc cCreate(parent: pointer, userDataFolder, loaderHint, scheme, fileRoot,
             bridge: WideCString, callbacks: Callbacks, error: cstring,
             errorSize: cint): pointer
  {.cdecl, importc: "nimi_webview2_create", header: header.}
proc cReady(view: pointer): cint
  {.cdecl, importc: "nimi_webview2_ready", header: header.}
proc cResize(view: pointer, width, height: cint, scale: cfloat)
  {.cdecl, importc: "nimi_webview2_resize", header: header.}
proc cShow(view: pointer, visible: cint)
  {.cdecl, importc: "nimi_webview2_show", header: header.}
proc cFocus(view: pointer)
  {.cdecl, importc: "nimi_webview2_focus", header: header.}
proc cLoadHTML(view: pointer, html, baseUrl: WideCString)
  {.cdecl, importc: "nimi_webview2_load_html", header: header.}
proc cLoadURL(view: pointer, url: WideCString)
  {.cdecl, importc: "nimi_webview2_load_url", header: header.}
proc cSetBridge(view: pointer, bridge: WideCString)
  {.cdecl, importc: "nimi_webview2_set_bridge", header: header.}
proc cEval(view: pointer, js: WideCString)
  {.cdecl, importc: "nimi_webview2_eval", header: header.}
proc cEvalAsync(view: pointer, id: uint, paramsJson: WideCString,
                done: EvalDone): int32
  {.cdecl, importc: "nimi_webview2_eval_async", header: header.}
proc cReadCookies(view: pointer, id: uint, done: CookiesDone): int32
  {.cdecl, importc: "nimi_webview2_read_cookies", header: header.}
proc cClearCookies(view: pointer): int32
  {.cdecl, importc: "nimi_webview2_clear_cookies", header: header.}
proc cClose(view: pointer)
  {.cdecl, importc: "nimi_webview2_close", header: header.}

proc webView2Available*(): bool =
  cAvailable(newWideCString(loaderHint)) != 0

const webView2Shim = """
(function () {
  window.webkit = window.webkit || {};
  window.webkit.messageHandlers = window.webkit.messageHandlers || {};
  if (!window.webkit.messageHandlers.nimi) {
    window.webkit.messageHandlers.nimi = {
      postMessage: function (message) {
        if (window.chrome && window.chrome.webview) {
          window.chrome.webview.postMessage(message);
        }
      }
    };
  }
})();
"""

proc completeReadiness(view: WebView2, ok: bool) =
  let pending = move(view.readyCallbacks)
  if pending.len > 0:
    discard postMain(proc() =
      if view.owner != nil:
        for callback in pending: callback(view, ok))

proc onReady(context: pointer) {.cdecl.} =
  ffiFirewall("windows.webview2.ready"):
    let view = webviews.getOrDefault(context)
    if view != nil: completeReadiness(view, true)

proc onMessage(context: pointer, source, text: cstring) {.cdecl.} =
  ffiFirewall("windows.webview2.message"):
    let webview = cast[WebView2](context)
    if webview == nil or source == nil or text == nil or not webview.trust.trusts($source):
      return
    let message = $text
    if webview.handler.message != nil:
      webview.handler.message(webview.userId, message)

proc onNavigation(context: pointer, url: cstring,
                  userInitiated, popup: cint): cint {.cdecl.} =
  ffiFirewallVal("windows.webview2.navigation", cint(0)):
    let webview = cast[WebView2](context)
    if webview == nil or url == nil: return 0
    let request = PageNavigation(url: webview.trust.appUrl($url), userInitiated: userInitiated != 0)
    if popup != 0:
      webview.pageOptions.requestNewWindow(request)
      return 0
    cint(webview.pageOptions.allowsNavigation(request))

proc onPermission(context: pointer, source, origin: cstring, kind: cint): cint {.cdecl.} =
  ffiFirewallVal("windows.webview2.permission", cint(0)):
    let webview = cast[WebView2](context)
    if webview == nil or source == nil or origin == nil: return 0
    let permission = case kind
      of 1: ppMicrophone
      of 2: ppCamera
      of 3: ppGeolocation
      of 4: ppNotifications
      of 6: ppClipboardRead
      else: ppOther
    cint(webview.pageOptions.allowsPermission(webview.trust, $source,
      PagePermissionRequest(origin: $origin, kinds: {permission})))

proc onError(context: pointer, text: cstring) {.cdecl.} =
  ffiFirewall("windows.webview2.error"):
    let webview = cast[WebView2](context)
    if webview == nil:
      return
    webview.error = if text == nil: "WebView2 error" else: $text
    platformLog(pllError, "webview2", webview.error)
    completeReadiness(webview, false)

proc allocCStringShared(s: string): pointer =
  let buf = cast[ptr UncheckedArray[char]](allocShared(s.len + 1))
  if s.len > 0:
    copyMem(buf, unsafeAddr s[0], s.len)
  buf[s.len] = '\0'
  buf

proc onDownload(context: pointer, source, url, filename: cstring): cstring {.cdecl.} =
  ffiFirewallVal("windows.webview2.download", cstring(nil)):
    let webview = cast[WebView2](context)
    if webview == nil or source == nil or url == nil or filename == nil: return nil
    if not webview.trust.trusts($source): return nil
    let path = webview.pageOptions.downloadDestination(
      PageDownloadRequest(url: webview.trust.appUrl($url), suggestedFilename: $filename))
    if path.len > 0:
      return cast[cstring](allocCStringShared(path))
    nil

proc freeString(text: pointer) {.cdecl.} =
  ffiFirewall("windows.webview2.freeString"):
    if text != nil:
      deallocShared(text)

proc onServeResource(context: pointer, rawPath, rawMethod, rawRange,
                     rawOrigin: cstring,
                     outRes: ptr NativeWebResource): cint {.cdecl.} =
  ffiFirewallVal("windows.webview2.serveResource", cint(0)):
    if outRes == nil:
      return 0
    let webview = webviews.getOrDefault(context)
    if webview == nil or webview.serveScheme == nil:
      return 0
    let path = if rawPath == nil: "/"
      else: decodeUrl(parseUri($rawPath).path, decodePlus = false)
    let httpMethod = if rawMethod == nil or ($rawMethod).len == 0: "GET" else: $rawMethod
    let rangeHeader = if rawRange == nil: "" else: $rawRange
    let originHeader = if rawOrigin == nil: "" else: $rawOrigin
    let served = webview.serveScheme(PlatformSchemeRequest(
      path: path,
      httpMethod: httpMethod,
      rangeHeader: rangeHeader))
    outRes.status = cint(if served.status > 0: served.status else: 404)
    outRes.mime = allocCStringShared(
      if served.mime.len > 0: served.mime else: "application/octet-stream")
    outRes.accept_ranges = cint(served.acceptRanges)
    outRes.content_range =
      if served.contentRange.len > 0: allocCStringShared(served.contentRange)
      else: nil
    let corsOrigin = webview.trust.allowedCorsOrigin(originHeader, VirtualAppOrigin)
    outRes.cors_origin =
      if corsOrigin.len > 0: allocCStringShared(corsOrigin)
      else: nil
    outRes.content_length = served.resourceLength()
    if served.filePath.len > 0 and httpMethod.toUpperAscii() != "HEAD":
      outRes.file_path = allocCStringShared(served.filePath)
      outRes.file_offset = served.fileOffset
    if httpMethod.toUpperAscii() == "HEAD" or served.data.len == 0:
      outRes.length = 0
      outRes.data = nil
    else:
      outRes.length = csize_t(served.data.len)
      let body = allocShared(served.data.len)
      copyMem(body, unsafeAddr served.data[0], served.data.len)
      outRes.data = body
    cint(1)

proc onFreeResource(res: ptr NativeWebResource) {.cdecl.} =
  ffiFirewall("windows.webview2.freeResource"):
    if res == nil:
      return
    if res.data != nil:
      deallocShared(res.data)
      res.data = nil
    if res.file_path != nil:
      deallocShared(res.file_path)
      res.file_path = nil
    if res.mime != nil:
      deallocShared(res.mime)
      res.mime = nil
    if res.content_range != nil:
      deallocShared(res.content_range)
      res.content_range = nil
    if res.cors_origin != nil:
      deallocShared(res.cors_origin)
      res.cors_origin = nil
    res.length = 0

proc onFinalized(context: pointer) {.cdecl.} =
  ffiFirewall("windows.webview2.finalized"):
    let webview = webviews.getOrDefault(context)
    if webview == nil:
      return
    if webview.ephemeralDir and webview.userDataDir.len > 0:
      try:
        removeDir(webview.userDataDir)
      except CatchableError:
        discard
    webview.owner = nil
    webviews.del(context)

proc sanitizeWebViewSlug(name: string): string =
  for ch in name.toLowerAscii():
    if ch in {'a'..'z', '0'..'9', '-', '_'}:
      result.add ch
    elif ch in {' ', '.'} and result.len > 0 and result[^1] != '-':
      result.add '-'
  result = result.strip(chars = {'-'})
  if result.len == 0:
    result = "nimi"

proc resolveDefaultUserDataDir(): string =
  if getEnv("WEBVIEW2_USER_DATA_FOLDER").len > 0:
    return ""
  let slug = sanitizeWebViewSlug(
    try: splitFile(getAppFilename()).name except CatchableError: "nimi")
  let base = getEnv("LOCALAPPDATA")
  let root = if base.len > 0: base else: getTempDir()
  result = root / slug / "Cache" / "webview2"
  try:
    createDir(result)
  except CatchableError:
    result = ""

proc newWebView2*(parent: pointer, userId: uint64, handler: WindowHandler,
                  scheme, fileRoot, secret, token: string,
                  ephemeral: bool,
                  serveScheme: PlatformSchemeHandler = nil,
                  userDataDir: string = "", page = PageOptions()): WebView2 =
  if parent == nil:
    raise newException(BackendError, "WebView2 requires a parent window")
  var effectiveServe = serveScheme
  if effectiveServe == nil and scheme.len > 0 and fileRoot.len > 0:
    effectiveServe = diskSchemeHandler(fileRoot)
  let opts = PlatformWindowOptions(scheme: scheme, fileRoot: fileRoot,
    secret: secret, token: token, serveScheme: effectiveServe, page: page)
  let trust = opts.pageTrust(webView2 = true)

  result = WebView2(
    userId: userId,
    handler: handler,
    windowOpts: opts,
    serveScheme: effectiveServe, pageOptions: page, trust: trust)
  if ephemeral:
    result.userDataDir = createTempDir("nimi-webview2-", "")
    result.ephemeralDir = true
  elif userDataDir.len > 0:
    result.userDataDir = userDataDir
    try: createDir(result.userDataDir) except CatchableError: discard
  else:
    result.userDataDir = resolveDefaultUserDataDir()

  let context = cast[pointer](result)
  let callbacks = Callbacks(
    ready: onReady,
    message: onMessage,
    navigation: onNavigation,
    permission: onPermission,
    download: onDownload,
    free_string: freeString,
    error: onError,
    finalized: onFinalized,
    serve_resource: (if effectiveServe != nil: onServeResource else: nil),
    free_resource: onFreeResource,
    context: context)
  var error = newString(512)
  webviews[context] = result
  result.owner = cCreate(parent, newWideCString(result.userDataDir),
    newWideCString(loaderHint), newWideCString(scheme),
    newWideCString(fileRoot), newWideCString(trustedBridgeJs(opts, trust, webView2Shim)),
    callbacks, cast[cstring](addr error[0]), cint(error.len))
  if result.owner == nil:
    onFinalized(context)
    raise newException(BackendError,
      "WebView2: " & $cast[cstring](addr error[0]))

proc isReady*(webview: WebView2): bool =
  webview != nil and webview.owner != nil and cReady(webview.owner) != 0

proc lastError*(webview: WebView2): string =
  if webview == nil: "" else: webview.error

proc resize*(webview: WebView2, width, height: int, scale: float32) =
  if webview != nil and webview.owner != nil:
    cResize(webview.owner, cint(width), cint(height), cfloat(scale))

proc show*(webview: WebView2, visible: bool) =
  if webview != nil and webview.owner != nil:
    cShow(webview.owner, cint(visible))

proc focus*(webview: WebView2) =
  if webview != nil and webview.owner != nil:
    cFocus(webview.owner)

proc loadHTML*(webview: WebView2, html, baseUrl: string) =
  if webview != nil and webview.owner != nil:
    cLoadHTML(webview.owner, newWideCString(html), newWideCString(baseUrl))

proc loadURL*(webview: WebView2, url: string) =
  if webview != nil and webview.owner != nil:
    cLoadURL(webview.owner, newWideCString(url))

proc updatePageTrust*(webview: WebView2, trust: PageTrust) =
  if webview == nil or webview.owner == nil:
    return
  webview.trust = trust
  let js = trustedBridgeJs(webview.windowOpts, trust, webView2Shim)
  cSetBridge(webview.owner, newWideCString(js))

proc eval*(webview: WebView2, js: string) =
  if webview != nil and webview.owner != nil:
    cEval(webview.owner, newWideCString(js))

proc parseCdpEvalResult(cdpJson: string): tuple[rawValue, err: string] =
  try:
    let root = parseJson(cdpJson)
    if root.hasKey("exceptionDetails"):
      let details = root["exceptionDetails"]
      var msg = details{"text"}.getStr("")
      if details.hasKey("exception") and details["exception"].kind == JObject:
        let desc = details["exception"]{"description"}.getStr("")
        if desc.len > 0:
          msg = desc
      if msg.len == 0:
        msg = "JavaScript evaluation failed"
      return ("", msg)
    if root.hasKey("result") and root["result"].kind == JObject:
      let res = root["result"]
      if res.hasKey("value"):
        let val = res["value"]
        if val.kind == JString:
          return (val.getStr(), "")
        return ($val, "")
    return ("", "")
  except CatchableError as e:
    return ("", "Invalid DevTools Runtime.evaluate response: " & e.msg)

proc onEvalDone(context: pointer, id: uint, resultJson: cstring,
                errorText: cstring) {.cdecl.} =
  ffiFirewall("windows.webview2.evalDone"):
    let view = webviews.getOrDefault(context)
    if view == nil:
      return
    var cb: PlatformEvalCallback
    if not view.evalCallbacks.pop(id, cb) or cb == nil:
      return
    let rawCdp = if resultJson == nil: "" else: $resultJson
    let rawErr = if errorText == nil: "" else: $errorText
    discard postMain(proc() =
      if rawErr.len > 0:
        cb("", rawErr)
      else:
        let parsed = parseCdpEvalResult(rawCdp)
        cb(parsed.rawValue, parsed.err))

proc evalWithResult*(webview: WebView2, js: string, cb: PlatformEvalCallback) =
  if cb == nil:
    return
  if webview == nil or webview.owner == nil:
    cb("", "Window has no web view")
    return
  runEvalWithEnvelope(js,
    proc(asyncBody: string, done: PlatformEvalCallback) =
      if webview == nil or webview.owner == nil:
        done("", "Window closed")
        return
      inc webview.nextEvalId
      let id = webview.nextEvalId
      webview.evalCallbacks[id] = done
      let params = %*{
        "expression": "(async () => {\n" & asyncBody & "\n})()",
        "awaitPromise": true,
        "returnByValue": true
      }
      let hr = cEvalAsync(webview.owner, id, newWideCString($params), onEvalDone)
      if hr < 0:
        webview.evalCallbacks.del(id)
        done("", "WebView2 Runtime.evaluate failed: HRESULT 0x" &
                 toHex(cast[uint32](hr), 8)),
    cb)

proc whenReady(view: WebView2, callback: ReadyCallback) =
  let ready = view.isReady()
  if ready or view.lastError().len > 0:
    discard postMain(proc() =
      if view.owner != nil: callback(view, ready))
  else:
    view.readyCallbacks.add callback

proc cookieError(status: int32): string =
  "WebView2 cookie operation failed: HRESULT 0x" & toHex(cast[uint32](status), 8)

proc cookieString(value: WideCString): string =
  if value == nil: "" else: $value

proc onCookies(context: pointer, id: uint, items: ptr NativeCookie, count: cuint,
               status: int32) {.cdecl.} =
  ffiFirewall("windows.webview2.cookies"):
    let view = webviews.getOrDefault(context)
    if view == nil: return
    let callback = view.cookieCallbacks.getOrDefault(id)
    if callback == nil: return
    view.cookieCallbacks.del(id)
    var cookies: seq[PlatformCookie]
    let list = cast[ptr UncheckedArray[NativeCookie]](items)
    for i in 0..<int(count):
      let item = list[i]
      cookies.add PlatformCookie(name: cookieString(item.name), value: cookieString(item.value),
        domain: cookieString(item.domain), path: cookieString(item.path), secure: item.secure != 0,
        httpOnly: item.http_only != 0)
    discard postMain(proc() =
      if status < 0: platformLog(pllWarn, "webview2", cookieError(status))
      callback(cookies))

proc getCookies*(view: WebView2, callback: CookieCallback) =
  if callback == nil: return
  view.whenReady(proc(store: WebView2, ready: bool) =
    if not ready:
      callback(@[])
      return
    inc store.nextCookieId
    let id = store.nextCookieId
    store.cookieCallbacks[id] = callback
    let status = cReadCookies(store.owner, id, onCookies)
    if status < 0:
      onCookies(cast[pointer](store), id, nil, 0, status))

proc clearCookies*(view: WebView2, callback: proc()) =
  view.whenReady(proc(store: WebView2, ready: bool) =
    if ready:
      let status = cClearCookies(store.owner)
      if status < 0: platformLog(pllWarn, "webview2", cookieError(status))
    if callback != nil: callback())

proc close*(webview: WebView2) =
  if webview == nil or webview.owner == nil:
    return
  let owner = webview.owner
  webview.owner = nil
  webview.readyCallbacks.setLen(0)
  webview.cookieCallbacks.clear()
  var pendingEvals: seq[PlatformEvalCallback]
  for cb in webview.evalCallbacks.values:
    if cb != nil:
      pendingEvals.add cb
  webview.evalCallbacks.clear()
  cClose(owner)
  for cb in pendingEvals:
    cb("", "Window closed")
