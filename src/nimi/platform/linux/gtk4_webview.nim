## WebKitGTK 6.0 + libsoup 3 WebView, JS bridge, custom URI scheme,
## page policy, media streaming, and cookie store for the GTK4 backend.
##
## Lazy-loaded: native-only apps never load libwebkitgtk-6.0 or libsoup-3.0.

when not defined(linux):
  {.error: "Linux WebKitGTK 6.0 backend requires Linux".}

import std/[os, sets, strutils, tables, uri]
import ../[bridge, contract, pagepolicy, scheme]
import ./[ffi_glib, ffi_gtk4, media_server]

{.compile: "file_stream.c".}
proc openGtk4FileStream(path: cstring, offset, length: int64): cint
  {.importc: "nimi_linux_file_stream", cdecl.}

const
  WebKitUserContentInjectTopFrame = 1
  WebKitUserScriptInjectionAtDocumentStart = 0
  SoupMessageHeadersResponse = 1
  WebKitWebsiteDataCookies = 1'u32 shl 7 # WEBKIT_WEBSITE_DATA_COOKIES
  NimiMessageHandlerName = "nimi"

type
  Gtk4WebHost* = ref object
    windowId*: uint64
    view*: pointer
    manager*: pointer
    networkSession*: pointer
    ownsSession*: bool
    messageSignalId*: culong
    handler*: WindowHandler
    windowOpts*: PlatformWindowOptions
    mediaBase*: string
    pageOptions*: PageOptions
    pageTrust*: PageTrust
    committedPageUrl*: string
    closed*: bool

  PendingEval = object
    windowId: uint64
    cb: PlatformEvalCallback

  CookieQuery = ref object
    id: uint64
    manager: pointer
    callback: proc(cookies: seq[PlatformCookie]) {.closure.}
    cancelled: bool

  ClearQuery = ref object
    id: uint64
    manager: pointer
    callback: proc() {.closure.}
    cancelled: bool

var
  webHosts: Table[pointer, Gtk4WebHost]
  schemeCallbacks: Table[pointer, PlatformSchemeHandler]
  mediaEndpoints: Table[pointer, MediaServer]
  registeredSchemes: HashSet[string]
  connectedDownloadSessions: HashSet[pointer]
  pendingEvals: Table[uint, PendingEval]
  nextEvalId: uint = 0
  cookieQueries: Table[uint64, CookieQuery]
  clearQueries: Table[uint64, ClearQuery]
  nextCookieQueryId = 1'u64

proc uriText(value: cstring): string =
  if value == nil: "" else: $value

proc currentViewUrl(view: pointer): string =
  if view == nil or webkit_web_view_get_uri == nil: ""
  else: uriText(webkit_web_view_get_uri(view))

proc extractGError(errPtr: pointer): string =
  if errPtr == nil:
    return "JavaScript evaluation failed"
  let gerr = cast[ptr GError](errPtr)
  result =
    if gerr.message != nil: $gerr.message
    else: "JavaScript evaluation failed"
  if g_error_free != nil:
    g_error_free(errPtr)

proc onScriptMessage(manager, value, data: pointer) {.cdecl.} =
  guardedGtk4:
    let host = cast[Gtk4WebHost](data)
    if host == nil or host.closed or value == nil: return
    if not host.pageTrust.trusts(currentViewUrl(host.view)): return
    let raw = jsc_value_to_string(value)
    if raw == nil: return
    let msg = $raw
    g_free(raw)
    if host.handler.message != nil:
      host.handler.message(host.windowId, msg)

proc onTitleChanged(view, pspec, data: pointer) {.cdecl.} =
  guardedGtk4:
    let host = cast[Gtk4WebHost](data)
    if host == nil or host.closed or host.view == nil: return
    let t = webkit_web_view_get_title(host.view)
    if t != nil and host.handler.titleChanged != nil:
      host.handler.titleChanged(host.windowId, $t)

proc onLoadFailed(view: pointer, loadEvent: cint, failingUri, error, data: pointer): cint {.cdecl.} =
  ffiFirewallVal("gtk4.webview.loadFailed", cint(0)):
    if error != nil:
      let err = cast[ptr GError](error)
      let u = if failingUri != nil: $cast[cstring](failingUri) else: ""
      platformLog(pllWarn, "gtk4.webview", "page load failed " & u & ": " &
        (if err.message != nil: $err.message else: "unknown"))
    cint(0)

proc onLoadChanged(view: pointer, loadEvent: cint, data: pointer) {.cdecl.} =
  ffiFirewall("gtk4.webview.loadChanged"):
    let host = cast[Gtk4WebHost](data)
    if host != nil and not host.closed and loadEvent == 2: # WEBKIT_LOAD_COMMITTED
      host.committedPageUrl = currentViewUrl(view)

proc navRequest(action: pointer): PageNavigation =
  if action != nil:
    let req = webkit_navigation_action_get_request(action)
    result = PageNavigation(
      url: uriText(webkit_uri_request_get_uri(req)),
      userInitiated: webkit_navigation_action_is_user_gesture(action) != 0)

proc onDecidePolicy(view, decision: pointer, kind: cint, data: pointer): cint {.cdecl.} =
  ffiFirewallVal("gtk4.webview.decidePolicy", cint(0)):
    let host = cast[Gtk4WebHost](data)
    if host == nil or host.closed: return 0
    case kind
    of 0: # WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION
      let action = webkit_navigation_policy_decision_get_navigation_action(decision)
      let req = navRequest(action)
      if req.url != "about:srcdoc" and not host.pageOptions.allowsNavigation(req):
        webkit_policy_decision_ignore(decision)
        return 1
    of 2: # WEBKIT_POLICY_DECISION_TYPE_RESPONSE
      if webkit_response_policy_decision_is_mime_type_supported(decision) == 0 and
          webkit_response_policy_decision_is_main_frame_main_resource(decision) != 0:
        if host.pageOptions.onDownload != nil and
            host.pageTrust.trusts(host.committedPageUrl):
          webkit_policy_decision_download(decision)
        else:
          webkit_policy_decision_ignore(decision)
        return 1
    else: discard
    cint(0)

proc onCreateWindow(view, action, data: pointer): pointer {.cdecl.} =
  ffiFirewallVal("gtk4.webview.createWindow", pointer(nil)):
    let host = cast[Gtk4WebHost](data)
    if host != nil and not host.closed:
      host.pageOptions.requestNewWindow(navRequest(action))
    pointer(nil)

proc onPermissionRequest(view, request, data: pointer): cint {.cdecl.} =
  var handled = false
  let res = ffiFirewallVal("gtk4.webview.permission", cint(1)):
    let host = cast[Gtk4WebHost](data)
    if host == nil or host.closed:
      handled = true
      webkit_permission_request_deny(request)
      return 1
    var kinds: set[PagePermissionKind]
    if g_type_check_instance_is_a(request, webkit_user_media_permission_request_get_type()) != 0:
      if webkit_user_media_permission_is_for_audio_device(request) != 0:
        kinds.incl ppMicrophone
      if webkit_user_media_permission_is_for_video_device(request) != 0:
        kinds.incl ppCamera
    elif g_type_check_instance_is_a(request, webkit_geolocation_permission_request_get_type()) != 0:
      kinds = {ppGeolocation}
    elif g_type_check_instance_is_a(request, webkit_notification_permission_request_get_type()) != 0:
      kinds = {ppNotifications}
    let source = host.committedPageUrl
    handled = true
    if host.pageOptions.allowsPermission(host.pageTrust, source,
        PagePermissionRequest(origin: source, kinds: kinds)):
      webkit_permission_request_allow(request)
    else:
      webkit_permission_request_deny(request)
    cint(1)
  if not handled and request != nil:
    try: webkit_permission_request_deny(request)
    except Exception: discard
  res

proc onDownloadDestination(download: pointer, filename: cstring, data: pointer): cint {.cdecl.} =
  var handled = false
  let res = ffiFirewallVal("gtk4.webview.downloadDest", cint(1)):
    let view = webkit_download_get_web_view(download)
    let host = webHosts.getOrDefault(view)
    if host != nil and not host.closed:
      let req = webkit_download_get_request(download)
      let path = host.pageOptions.downloadDestination(
        PageDownloadRequest(url: uriText(webkit_uri_request_get_uri(req)),
                            suggestedFilename: uriText(filename)))
      if path.len > 0:
        handled = true
        webkit_download_set_destination(download, path.cstring)
        return 1
    handled = true
    webkit_download_cancel(download)
    cint(1)
  if not handled and download != nil:
    try: webkit_download_cancel(download)
    except Exception: discard
  res

proc onDownloadStarted(session, download, data: pointer) {.cdecl.} =
  var handled = false
  ffiFirewall("gtk4.webview.downloadStarted"):
    let host = webHosts.getOrDefault(webkit_download_get_web_view(download))
    if host != nil and not host.closed and host.pageOptions.onDownload != nil and
        host.pageTrust.trusts(host.committedPageUrl):
      handled = true
      discard g_signal_connect_data(download, "decide-destination",
        cast[pointer](onDownloadDestination), nil, nil, 0)
    else:
      handled = true
      webkit_download_cancel(download)
  if not handled and download != nil:
    try: webkit_download_cancel(download)
    except Exception: discard

proc contentTypeHeader(mime: string): string =
  let base = if mime.len > 0: mime else: "application/octet-stream"
  if base.startsWith("text/") or base in
      ["application/json", "application/xml", "image/svg+xml"]:
    if "charset=" notin base.toLowerAscii():
      return base & "; charset=utf-8"
  base

proc reasonForStatus(status: int): string =
  case status
  of 200: "OK"
  of 206: "Partial Content"
  of 404: "Not Found"
  of 416: "Range Not Satisfiable"
  else: "Error"

proc onSchemeRequest(request, data: pointer) {.cdecl.} =
  ffiFirewall("gtk4.webview.schemeRequest"):
    if request == nil: return
    let view = webkit_uri_scheme_request_get_web_view(request)
    let callback = schemeCallbacks.getOrDefault(view)
    let rawUri = webkit_uri_scheme_request_get_uri(request)
    if rawUri == nil: return
    var path = "/"
    try:
      let parsed = parseUri($rawUri)
      if parsed.path.len > 0:
        path = decodeUrl(parsed.path, decodePlus = false)
    except ValueError:
      discard

    var httpMethod = "GET"
    let m = webkit_uri_scheme_request_get_http_method(request)
    if m != nil and ($m).len > 0:
      httpMethod = $m

    var rangeHeader = ""
    var originHeader = ""
    let reqHdrs = webkit_uri_scheme_request_get_http_headers(request)
    if reqHdrs != nil:
      let rVal = soup_message_headers_get_one(reqHdrs, "Range".cstring)
      if rVal != nil: rangeHeader = $rVal
      let oVal = soup_message_headers_get_one(reqHdrs, "Origin".cstring)
      if oVal != nil: originHeader = $oVal

    let req = PlatformSchemeRequest(
      path: path, httpMethod: httpMethod, rangeHeader: rangeHeader)
    let missing = PlatformResource(status: 404, mime: "text/plain", data: "not found")
    var served =
      try:
        if callback != nil: callback(req) else: missing
      except Exception as e:
        platformLog(pllError, "gtk4.webview", "scheme handler error: " & e.msg)
        PlatformResource(status: 500, mime: "text/plain", data: "internal error")

    let isHead = httpMethod.toUpperAscii() == "HEAD"
    var stream: pointer
    if served.filePath.len > 0 and not isHead:
      let fd = openGtk4FileStream(served.filePath.cstring, served.fileOffset,
                                  served.contentLength)
      if fd >= 0:
        stream = g_unix_input_stream_new(fd, 1)
      else:
        served = missing
    if stream == nil:
      let bytes =
        if not isHead and served.data.len > 0:
          g_bytes_new(served.data.cstring, csize_t(served.data.len))
        else:
          g_bytes_new(nil, 0)
      stream = g_memory_input_stream_new_from_bytes(bytes)
      g_bytes_unref(bytes)

    let status = if served.status > 0: served.status else: 404
    let ct = contentTypeHeader(served.mime)
    let contentLength = served.resourceLength()
    let bodyLen = if isHead: 0'i64 else: contentLength

    let resp = webkit_uri_scheme_response_new(stream, bodyLen)
    if resp != nil:
      webkit_uri_scheme_response_set_status(resp, cuint(status), reasonForStatus(status).cstring)
      webkit_uri_scheme_response_set_content_type(resp, ct.cstring)
      let hdrs = soup_message_headers_new(SoupMessageHeadersResponse)
      if hdrs != nil:
        soup_message_headers_append(hdrs, "Content-Type".cstring, ct.cstring)
        soup_message_headers_append(hdrs, "Content-Length".cstring, ($contentLength).cstring)
        let parsedUri = try: parseUri($rawUri) except ValueError: Uri()
        let appOrigin = if parsedUri.scheme.len > 0: parsedUri.scheme & "://app" else: ""
        let host = webHosts.getOrDefault(view)
        let trust = if host != nil: host.pageTrust else: PageTrust()
        let corsVal = trust.allowedCorsOrigin(originHeader, appOrigin)
        if corsVal.len > 0:
          soup_message_headers_append(hdrs, "Access-Control-Allow-Origin".cstring,
                                      corsVal.cstring)
          soup_message_headers_append(hdrs, "Vary".cstring, "Origin".cstring)
        if served.acceptRanges:
          soup_message_headers_append(hdrs, "Accept-Ranges".cstring, "bytes".cstring)
        if served.contentRange.len > 0:
          soup_message_headers_append(hdrs, "Content-Range".cstring,
                                      served.contentRange.cstring)
        webkit_uri_scheme_response_set_http_headers(resp, hdrs)
      webkit_uri_scheme_request_finish_with_response(request, resp)
      g_object_unref(resp)
      g_object_unref(stream)
      return

    webkit_uri_scheme_request_finish(request, stream, bodyLen, ct.cstring)
    g_object_unref(stream)

proc registerScheme(view: pointer, scheme, fileRoot: string,
                    serveCb: PlatformSchemeHandler) =
  let ctx = webkit_web_context_get_default()
  if ctx == nil:
    raise newException(BackendError, "WebKitGTK 6 context is unavailable")
  schemeCallbacks[view] =
    if serveCb != nil: serveCb
    else: diskSchemeHandler(fileRoot)
  if scheme in registeredSchemes:
    return
  let sec = webkit_web_context_get_security_manager(ctx)
  if sec != nil:
    webkit_security_manager_register_uri_scheme_as_secure(sec, scheme.cstring)
    webkit_security_manager_register_uri_scheme_as_cors_enabled(sec, scheme.cstring)
  webkit_web_context_register_uri_scheme(ctx, scheme.cstring,
                                         cast[pointer](onSchemeRequest), nil, nil)
  registeredSchemes.incl(scheme)

proc createGtk4WebHost*(opts: PlatformWindowOptions,
                        h: WindowHandler): Gtk4WebHost =
  initWeb6()
  let host = Gtk4WebHost(
    windowId: h.windowId,
    handler: h,
    windowOpts: opts,
    pageOptions: opts.page,
    pageTrust: opts.pageTrust())

  var session: pointer
  var ownsSession = false
  if opts.ephemeral:
    session = webkit_network_session_new_ephemeral()
    ownsSession = true
  elif opts.userDataDir.len > 0:
    let dataDir = opts.userDataDir / "data"
    let cacheDir = opts.userDataDir / "cache"
    createDir(dataDir)
    createDir(cacheDir)
    session = webkit_network_session_new(dataDir.cstring, cacheDir.cstring)
    ownsSession = true
  else:
    session = webkit_network_session_get_default()
  if session == nil:
    raise newException(BackendError, "Cannot create WebKitGTK 6 network session")

  let manager = webkit_user_content_manager_new()
  if manager == nil:
    if ownsSession: g_object_unref(session)
    raise newException(BackendError, "Cannot create WebKitGTK 6 user content manager")

  let view = g_object_new(webkit_web_view_get_type(),
    "network-session".cstring, session,
    "user-content-manager".cstring, manager,
    nil)
  if view == nil:
    g_object_unref(manager)
    if ownsSession: g_object_unref(session)
    raise newException(BackendError, "Cannot create WebKitGTK 6 web view")
  # WebView holds its own ref to manager.
  g_object_unref(manager)

  host.view = view
  host.manager = manager
  host.networkSession = session
  host.ownsSession = ownsSession
  GC_ref(host)
  webHosts[view] = host

  host.messageSignalId = g_signal_connect_data(
    manager, ("script-message-received::" & NimiMessageHandlerName).cstring,
    cast[pointer](onScriptMessage), cast[pointer](host), nil, 0)
  if webkit_user_content_manager_register_script_message_handler(
      manager, NimiMessageHandlerName.cstring, nil) == 0:
    raise newException(BackendError, "Cannot register WebKitGTK 6 nimi message handler")

  var mediaBase = ""
  if opts.scheme.len > 0 and (opts.serveScheme != nil or opts.fileRoot.len > 0):
    registerScheme(view, opts.scheme, opts.fileRoot, opts.serveScheme)
    let endpoint = newMediaServer(schemeCallbacks[view], host.pageTrust)
    mediaEndpoints[view] = endpoint
    mediaBase = endpoint.baseURL
  host.mediaBase = mediaBase

  let bridgeSource = trustedBridgeJs(opts, host.pageTrust, resourceBase = mediaBase)
  let script = webkit_user_script_new(bridgeSource.cstring,
    WebKitUserContentInjectTopFrame, WebKitUserScriptInjectionAtDocumentStart,
    cast[ptr cstring](nil), cast[ptr cstring](nil))
  if script != nil:
    webkit_user_content_manager_add_script(manager, script)
    webkit_user_script_unref(script)

  discard g_signal_connect_data(view, "load-changed", cast[pointer](onLoadChanged),
                                cast[pointer](host), nil, 0)
  discard g_signal_connect_data(view, "decide-policy", cast[pointer](onDecidePolicy),
                                cast[pointer](host), nil, 0)
  discard g_signal_connect_data(view, "create", cast[pointer](onCreateWindow),
                                cast[pointer](host), nil, 0)
  discard g_signal_connect_data(view, "permission-request", cast[pointer](onPermissionRequest),
                                cast[pointer](host), nil, 0)
  discard g_signal_connect_data(view, "notify::title", cast[pointer](onTitleChanged),
                                cast[pointer](host), nil, 0)
  discard g_signal_connect_data(view, "load-failed", cast[pointer](onLoadFailed),
                                cast[pointer](host), nil, 0)

  if session notin connectedDownloadSessions:
    discard g_signal_connect_data(session, "download-started",
                                  cast[pointer](onDownloadStarted), nil, nil, 0)
    connectedDownloadSessions.incl(session)

  gtk_widget_set_hexpand(view, 1)
  gtk_widget_set_vexpand(view, 1)

  if opts.html.len > 0:
    let baseURL = if mediaBase.len > 0: opts.scheme & "://app/" else: ""
    webkit_web_view_load_html(view, opts.html.cstring,
                              if baseURL.len > 0: baseURL.cstring else: nil)
  elif opts.url.len > 0:
    webkit_web_view_load_uri(view, opts.url.cstring)

  host

proc updatePageTrust*(host: Gtk4WebHost, trust: PageTrust) =
  if host == nil or host.closed: return
  host.pageTrust = trust
  if host.view != nil and mediaEndpoints.hasKey(host.view):
    mediaEndpoints[host.view].trust = trust
  if host.manager != nil:
    if webkit_user_content_manager_remove_all_scripts != nil:
      webkit_user_content_manager_remove_all_scripts(host.manager)
    let bridgeSource = trustedBridgeJs(host.windowOpts, trust,
                                       resourceBase = host.mediaBase)
    let script = webkit_user_script_new(bridgeSource.cstring,
      WebKitUserContentInjectTopFrame, WebKitUserScriptInjectionAtDocumentStart,
      cast[ptr cstring](nil), cast[ptr cstring](nil))
    if script != nil:
      webkit_user_content_manager_add_script(host.manager, script)
      webkit_user_script_unref(script)

proc loadHtml*(host: Gtk4WebHost, html, baseURL: string) =
  if host == nil or host.closed or host.view == nil: return
  webkit_web_view_load_html(host.view, html.cstring,
                            if baseURL.len > 0: baseURL.cstring else: nil)

proc loadUrl*(host: Gtk4WebHost, url: string) =
  if host == nil or host.closed or host.view == nil: return
  webkit_web_view_load_uri(host.view, url.cstring)

proc onEvalDone(view, res, data: pointer) {.cdecl.} =
  ffiFirewall("gtk4.webview.evalDone"):
    if view == nil or res == nil: return
    let value = webkit_web_view_evaluate_javascript_finish(view, res, nil)
    if value != nil:
      g_object_unref(value)

proc evalJs*(host: Gtk4WebHost, js: string) =
  if host == nil or host.closed or host.view == nil: return
  webkit_web_view_evaluate_javascript(host.view, js.cstring, int64(js.len),
    nil, nil, nil, cast[pointer](onEvalDone), nil)

proc onEvalWithResultDone(view, res, data: pointer) {.cdecl.} =
  guardedGtk4:
    let reqId = cast[uint](data)
    var item: PendingEval
    if not pendingEvals.pop(reqId, item):
      if view != nil and res != nil:
        let val = webkit_web_view_call_async_javascript_function_finish(view, res, nil)
        if val != nil: g_object_unref(val)
      return
    if view == nil or res == nil:
      if item.cb != nil: item.cb("", "JavaScript evaluation failed")
      return
    var gerr: pointer = nil
    let value = webkit_web_view_call_async_javascript_function_finish(view, res, addr gerr)
    if gerr != nil:
      let msg = extractGError(gerr)
      if value != nil: g_object_unref(value)
      if item.cb != nil: item.cb("", msg)
      return
    var outStr = ""
    if value != nil:
      let ctext = jsc_value_to_string(value)
      if ctext != nil:
        outStr = $ctext
        g_free(ctext)
      g_object_unref(value)
    if item.cb != nil:
      item.cb(outStr, "")

proc cancelWindowEvals*(windowId: uint64) =
  var ids: seq[uint]
  for reqId, item in pendingEvals:
    if item.windowId == windowId: ids.add reqId
  for reqId in ids:
    var item: PendingEval
    if pendingEvals.pop(reqId, item) and item.cb != nil:
      item.cb("", "Window closed")

proc evalJsWithResult*(host: Gtk4WebHost, js: string, cb: PlatformEvalCallback) =
  if cb == nil: return
  if host == nil or host.closed or host.view == nil:
    cb("", "Window has no web view")
    return
  let view = host.view
  let wid = host.windowId
  runEvalWithEnvelope(js,
    proc(asyncBody: string, done: PlatformEvalCallback) =
      if host.closed or host.view == nil:
        done("", "Window closed")
        return
      inc nextEvalId
      let reqId = nextEvalId
      pendingEvals[reqId] = PendingEval(windowId: wid, cb: done)
      webkit_web_view_call_async_javascript_function(
        view, asyncBody.cstring, int64(asyncBody.len), nil, nil, nil, nil,
        cast[GAsyncReadyCallback](onEvalWithResultDone), cast[pointer](reqId)),
    cb)

proc destroyGtk4WebHost*(host: Gtk4WebHost) =
  if host == nil or host.closed: return
  host.closed = true
  cancelWindowEvals(host.windowId)
  if host.messageSignalId != 0 and host.manager != nil:
    g_signal_handler_disconnect(host.manager, host.messageSignalId)
    host.messageSignalId = 0
  if host.view != nil:
    discard g_signal_handlers_disconnect_matched(host.view, 16'u32,
      0, 0, nil, nil, cast[pointer](host))
    webHosts.del(host.view)
    schemeCallbacks.del(host.view)
    var endpoint: MediaServer
    if mediaEndpoints.pop(host.view, endpoint):
      endpoint.close()
    host.view = nil
  if host.ownsSession and host.networkSession != nil:
    connectedDownloadSessions.excl(host.networkSession)
    g_object_unref(host.networkSession)
    host.networkSession = nil
  host.handler = WindowHandler()
  GC_unref(host)

# --- WebKitGTK 6.0 Cookie Store --------------------------------------------

proc onAllCookies(source, res, data: pointer) {.cdecl.} =
  guardedGtk4:
    let q = cast[CookieQuery](data)
    if q == nil: return
    cookieQueries.del(q.id)
    var cookies: seq[PlatformCookie]
    let list = webkit_cookie_manager_get_all_cookies_finish(q.manager, res, nil)
    var node = list
    var guard = 0
    while node != nil and guard < 100000:
      inc guard
      let c = node.data
      if c != nil:
        cookies.add PlatformCookie(
          name: uriText(soup_cookie_get_name(c)),
          value: uriText(soup_cookie_get_value(c)),
          domain: uriText(soup_cookie_get_domain(c)),
          path: uriText(soup_cookie_get_path(c)),
          secure: soup_cookie_get_secure(c) != 0,
          httpOnly: soup_cookie_get_http_only(c) != 0)
        soup_cookie_free(c)
      node = node.next
    if list != nil:
      g_list_free(list)
    let cb = q.callback
    let cancelled = q.cancelled
    q.callback = nil
    GC_unref(q)
    if not cancelled and cb != nil:
      cb(cookies)

proc getGtk4Cookies*(callback: proc(cookies: seq[PlatformCookie])) =
  if not tryWeb6():
    if callback != nil: callback(@[])
    return
  let session = webkit_network_session_get_default()
  if session == nil:
    if callback != nil: callback(@[])
    return
  let mgr = webkit_network_session_get_cookie_manager(session)
  if mgr == nil:
    if callback != nil: callback(@[])
    return
  let q = CookieQuery(id: nextCookieQueryId, manager: mgr, callback: callback)
  inc nextCookieQueryId
  GC_ref(q)
  cookieQueries[q.id] = q
  webkit_cookie_manager_get_all_cookies(mgr, nil, onAllCookies, cast[pointer](q))

proc onClearDone(source, res, data: pointer) {.cdecl.} =
  guardedGtk4:
    let q = cast[ClearQuery](data)
    if q == nil: return
    clearQueries.del(q.id)
    discard webkit_website_data_manager_clear_finish(q.manager, res, nil)
    let cb = q.callback
    let cancelled = q.cancelled
    q.callback = nil
    GC_unref(q)
    if not cancelled and cb != nil:
      cb()

proc clearGtk4Cookies*(callback: proc() = nil) =
  if not tryWeb6():
    if callback != nil: callback()
    return
  let session = webkit_network_session_get_default()
  if session == nil:
    if callback != nil: callback()
    return
  let dataMgr = webkit_network_session_get_website_data_manager(session)
  if dataMgr == nil:
    if callback != nil: callback()
    return
  let q = ClearQuery(id: nextCookieQueryId, manager: dataMgr, callback: callback)
  inc nextCookieQueryId
  GC_ref(q)
  clearQueries[q.id] = q
  webkit_website_data_manager_clear(dataMgr, WebKitWebsiteDataCookies, 0,
    nil, onClearDone, cast[pointer](q))

proc cancelGtk4PendingCookies*() =
  for q in cookieQueries.values:
    q.cancelled = true
    q.callback = nil
  for q in clearQueries.values:
    q.cancelled = true
    q.callback = nil
