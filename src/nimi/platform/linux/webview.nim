## WebKitGTK page view, JS bridge injection, async evaluation, and custom URI scheme serving.
when not defined(linux):
  {.error: "The Linux WebKitGTK backend requires Linux".}

import std/[sets, strutils, tables, uri]

import ../[bridge, contract, pagepolicy, scheme]
import ./[ffi, media_server, page, state]

{.compile: "file_stream.c".}
proc openFileStream(path: cstring, offset, length: int64): cint
  {.importc: "nimi_linux_file_stream", cdecl.}

const
  WebKitUserContentInjectTopFrame = 1
  WebKitUserScriptInjectionAtDocumentStart = 0
  SoupMessageHeadersResponse = 1
  NimiMessageHandlerName = "nimi"

type
  GError = object
    domain: uint32
    code: cint
    message: cstring

  PendingLinuxEval = object
    windowId: uint64
    cb: PlatformEvalCallback

var
  schemeCallbacks: Table[pointer, PlatformSchemeHandler]
  mediaEndpoints: Table[pointer, MediaServer]
  defaultContextSchemes: HashSet[string]
  pendingLinuxEvals: Table[uint, PendingLinuxEval]
  nextLinuxEvalId: uint = 0

proc linuxWebViewAvailable*(): bool =
  try:
    ensureWebKit()
  except CatchableError:
    false

proc onWebMessage(manager, result, data: pointer) {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or result == nil or not w.pageTrust.trusts(viewUrl(w.webview)):
    return
  let value = webkit_javascript_result_get_js_value(result)
  if value == nil:
    return
  let text = jsc_value_to_string(value)
  if text == nil:
    return
  let message = $text
  g_free(cast[pointer](text))
  if w.handler.message != nil:
    try:
      w.handler.message(w.id, message)
    except CatchableError:
      discard

proc onLoadFailed(view, loadEvent, failingUri, error: pointer,
                  data: pointer): cint {.cdecl.} =
  if error != nil:
    let err = cast[ptr GError](error)
    let uri = if failingUri != nil: $cast[cstring](failingUri) else: ""
    stderr.writeLine("nimi: page load failed " & uri & ": " &
      (if err.message != nil: $err.message else: "unknown"))
  0

proc onWebTitle(widget, pspec, data: pointer) {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or w.webview == nil:
    return
  let title = webkit_web_view_get_title(w.webview)
  if title == nil:
    return
  let value = $title
  if w.handler.titleChanged != nil:
    try:
      w.handler.titleChanged(w.id, value)
    except CatchableError:
      discard

proc onEvalDone*(view, result, data: pointer) {.cdecl.} =
  if view == nil or result == nil:
    return
  let value = webkit_web_view_evaluate_javascript_finish(view, result, nil)
  if value != nil:
    g_object_unref(value)

proc extractGError(errPtr: pointer): string =
  if errPtr == nil:
    return "JavaScript evaluation failed"
  let gerr = cast[ptr GError](errPtr)
  result =
    if gerr.message != nil: $gerr.message
    else: "JavaScript evaluation failed"
  if g_error_free != nil:
    g_error_free(errPtr)

proc onEvalWithResultDone(view, result, data: pointer) {.cdecl.} =
  try:
    let reqId = cast[uint](data)
    var item: PendingLinuxEval
    if not pendingLinuxEvals.pop(reqId, item):
      if view != nil and result != nil:
        let val = webkit_web_view_call_async_javascript_function_finish(view, result, nil)
        if val != nil:
          g_object_unref(val)
      return

    if view == nil or result == nil:
      if item.cb != nil:
        item.cb("", "JavaScript evaluation failed")
      return

    var gerr: pointer = nil
    let value = webkit_web_view_call_async_javascript_function_finish(view, result, addr gerr)
    if gerr != nil:
      let errText = extractGError(gerr)
      if value != nil:
        g_object_unref(value)
      if item.cb != nil:
        item.cb("", errText)
      return

    var outStr = ""
    if value != nil:
      let ctext = jsc_value_to_string(value)
      if ctext != nil:
        outStr = $ctext
        g_free(cast[pointer](ctext))
      g_object_unref(value)
    if item.cb != nil:
      item.cb(outStr, "")
  except CatchableError as e:
    stderr.writeLine("nimi: uncaught error in linux eval callback: " & e.msg)

proc cancelLinuxWindowEvals*(windowId: uint64) =
  var ids: seq[uint]
  for reqId, item in pendingLinuxEvals:
    if item.windowId == windowId:
      ids.add reqId
  for reqId in ids:
    var item: PendingLinuxEval
    if pendingLinuxEvals.pop(reqId, item) and item.cb != nil:
      item.cb("", "Window closed")

proc evalLinuxWebView*(w: LinuxWindow, js: string, cb: PlatformEvalCallback) =
  if cb == nil:
    return
  if w == nil or w.closed or w.webview == nil:
    cb("", "Window has no web view")
    return
  let view = w.webview
  let wid = w.id
  runEvalWithEnvelope(js,
    proc(asyncBody: string, done: PlatformEvalCallback) =
      if w.closed or w.webview == nil:
        done("", "Window closed")
        return
      inc nextLinuxEvalId
      let reqId = nextLinuxEvalId
      pendingLinuxEvals[reqId] = PendingLinuxEval(windowId: wid, cb: done)
      webkit_web_view_call_async_javascript_function(
        view, asyncBody.cstring, int64(asyncBody.len), nil, nil, nil, nil,
        cast[GAsyncReadyCallback](onEvalWithResultDone), cast[pointer](reqId)),
    cb)

proc releaseWebViewScheme*(view: pointer) =
  schemeCallbacks.del(view)
  var endpoint: MediaServer
  if mediaEndpoints.pop(view, endpoint):
    endpoint.close()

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
  if request == nil:
    return
  let callback = schemeCallbacks.getOrDefault(webkit_uri_scheme_request_get_web_view(request))
  let uriText = webkit_uri_scheme_request_get_uri(request)
  if uriText == nil:
    return
  var path = "/"
  try:
    let parsed = parseUri($uriText)
    if parsed.path.len > 0:
      path = decodeUrl(parsed.path, decodePlus = false)
  except ValueError:
    discard

  var httpMethod = "GET"
  if webkit_uri_scheme_request_get_http_method != nil:
    let m = webkit_uri_scheme_request_get_http_method(request)
    if m != nil and ($m).len > 0:
      httpMethod = $m

  var rangeHeader = ""
  var originHeader = ""
  if webkit_uri_scheme_request_get_http_headers != nil and
      soup_message_headers_get_one != nil:
    let reqHdrs = webkit_uri_scheme_request_get_http_headers(request)
    if reqHdrs != nil:
      let rVal = soup_message_headers_get_one(reqHdrs, "Range".cstring)
      if rVal != nil:
        rangeHeader = $rVal
      let oVal = soup_message_headers_get_one(reqHdrs, "Origin".cstring)
      if oVal != nil:
        originHeader = $oVal

  let req = PlatformSchemeRequest(
    path: path,
    httpMethod: httpMethod,
    rangeHeader: rangeHeader)
  let missing = PlatformResource(status: 404, mime: "text/plain", data: "not found")
  var served =
    try:
      if callback != nil: callback(req) else: missing
    except CatchableError as e:
      stderr.writeLine("nimi: uncaught error in linux scheme handler: " & e.msg)
      PlatformResource(status: 500, mime: "text/plain", data: "internal error")
  let isHead = httpMethod.toUpperAscii() == "HEAD"
  var stream: pointer
  if served.filePath.len > 0 and not isHead:
    let fd = openFileStream(served.filePath.cstring, served.fileOffset,
                            served.contentLength)
    if fd >= 0:
      stream = g_unix_input_stream_new(fd, 1)
    else:
      served = missing
  if stream == nil:
    let bytes = if not isHead and served.data.len > 0:
      g_bytes_new(served.data.cstring, csize_t(served.data.len))
    else:
      g_bytes_new(nil, 0)
    stream = g_memory_input_stream_new_from_bytes(bytes)
    g_bytes_unref(bytes)

  let status = if served.status > 0: served.status else: 404
  let ct = contentTypeHeader(served.mime)
  let contentLength = served.resourceLength()
  let bodyLen = if isHead: 0'i64 else: contentLength

  if webkit_uri_scheme_response_new != nil and
      webkit_uri_scheme_request_finish_with_response != nil:
    let resp = webkit_uri_scheme_response_new(stream, bodyLen)
    if resp != nil:
      if webkit_uri_scheme_response_set_status != nil:
        let reason = reasonForStatus(status)
        webkit_uri_scheme_response_set_status(resp, cuint(status), reason.cstring)
      if webkit_uri_scheme_response_set_content_type != nil:
        webkit_uri_scheme_response_set_content_type(resp, ct.cstring)
      if soup_message_headers_new != nil and
          soup_message_headers_append != nil and
          webkit_uri_scheme_response_set_http_headers != nil:
        let hdrs = soup_message_headers_new(SoupMessageHeadersResponse)
        if hdrs != nil:
          soup_message_headers_append(hdrs, "Content-Type".cstring, ct.cstring)
          soup_message_headers_append(hdrs, "Content-Length".cstring, ($contentLength).cstring)
          let parsedUri = try: parseUri($uriText) except ValueError: Uri()
          let appOrigin = if parsedUri.scheme.len > 0: parsedUri.scheme & "://app" else: ""
          if originHeader.len == 0 or originHeader == "null" or
              (appOrigin.len > 0 and originHeader == appOrigin):
            let corsVal = if originHeader.len > 0: originHeader else: appOrigin
            if corsVal.len > 0:
              soup_message_headers_append(hdrs, "Access-Control-Allow-Origin".cstring,
                                          corsVal.cstring)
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

proc ensureScheme(view, context: pointer, scheme, fileRoot: string,
                  serveCb: PlatformSchemeHandler) =
  let target = if context != nil: context else: webkit_web_context_get_default()
  if target == nil:
    raise newException(BackendError, "WebKitGTK context is unavailable")

  schemeCallbacks[view] =
    if serveCb != nil: serveCb
    else: diskSchemeHandler(fileRoot)
  if context == nil and scheme in defaultContextSchemes:
    return

  let security = webkit_web_context_get_security_manager(target)
  if security != nil:
    webkit_security_manager_register_uri_scheme_as_secure(security, scheme.cstring)
    webkit_security_manager_register_uri_scheme_as_cors_enabled(security, scheme.cstring)
  webkit_web_context_register_uri_scheme(target, scheme.cstring,
                                         cast[pointer](onSchemeRequest), nil, nil)
  if context == nil:
    defaultContextSchemes.incl(scheme)

proc createWebView*(w: LinuxWindow, opts: PlatformWindowOptions) =
  if not ensureWebKit():
    raise newException(BackendError,
      "WebKitGTK 4.1/4.0 runtime is not installed")
  w.pageOptions = opts.page
  w.pageTrust = opts.pageTrust()
  var context, manager, view: pointer
  if opts.ephemeral:
    context = webkit_web_context_new_ephemeral()
    if context == nil:
      raise newException(BackendError,
        "Cannot create a private WebKit context")
    w.webContext = context
    view = webkit_web_view_new_with_context(context)
    if view == nil:
      raise newException(BackendError, "Cannot create a WebKit web view")
    manager = webkit_web_view_get_user_content_manager(view)
    if manager == nil:
      raise newException(BackendError,
        "WebKit view has no user content manager")
    w.userContentManager = manager
    w.ownsUserContentManager = false
  else:
    manager = webkit_user_content_manager_new()
    if manager == nil:
      raise newException(BackendError,
        "Cannot create a WebKit user content manager")
    w.userContentManager = manager
    w.ownsUserContentManager = true
    view = webkit_web_view_new_with_user_content_manager(manager)
    if view == nil:
      raise newException(BackendError, "Cannot create a WebKit web view")
    w.webview = view

  discard g_signal_connect_data(manager,
    ("script-message-received::" & NimiMessageHandlerName).cstring,
    cast[pointer](onWebMessage), cast[pointer](w), nil, 0)
  if webkit_user_content_manager_register_script_message_handler(
      manager, NimiMessageHandlerName.cstring) == 0:
    raise newException(BackendError,
      "Cannot register the WebKit nimi message handler")
  var mediaBase = ""
  if opts.scheme.len > 0 and (opts.serveScheme != nil or opts.fileRoot.len > 0):
    ensureScheme(view, context, opts.scheme, opts.fileRoot, opts.serveScheme)
    let endpoint = newMediaServer(schemeCallbacks[view])
    mediaEndpoints[view] = endpoint
    mediaBase = endpoint.baseURL
  let source = trustedBridgeJs(opts, w.pageTrust, resourceBase = mediaBase)
  let script = webkit_user_script_new(source.cstring,
    WebKitUserContentInjectTopFrame, WebKitUserScriptInjectionAtDocumentStart,
    cast[ptr cstring](nil), cast[ptr cstring](nil))
  if script != nil:
    webkit_user_content_manager_add_script(manager, script)
    webkit_user_script_unref(script)
  w.webview = view
  connectPagePolicy(w, context, view)
  discard g_signal_connect_data(view, "notify::title".cstring,
                                cast[pointer](onWebTitle),
                                cast[pointer](w), nil, 0)
  discard g_signal_connect_data(view, "load-failed".cstring,
                                cast[pointer](onLoadFailed),
                                cast[pointer](w), nil, 0)
  gtk_box_pack_start(w.box, view, 1, 1, 0)
  if opts.html.len > 0:
    let baseURL =
      if mediaBase.len > 0: opts.scheme & "://app/"
      else: ""
    webkit_web_view_load_html(view, opts.html.cstring,
                              if baseURL.len > 0: baseURL.cstring else: nil)
  elif opts.url.len > 0:
    webkit_web_view_load_uri(view, opts.url.cstring)
