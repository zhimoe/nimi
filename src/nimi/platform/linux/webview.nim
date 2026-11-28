## WebKitGTK page view, JS bridge injection, and custom URI scheme serving.
when not defined(linux):
  {.error: "The Linux WebKitGTK backend requires Linux".}

import std/[tables, uri]

import ../[bridge, contract, scheme]
import ./[ffi, state]

const
  WebKitUserContentInjectAllFrames = 0
  WebKitUserScriptInjectionAtDocumentStart = 0
  NimiMessageHandlerName = "nimi"

type
  SchemeRoot = ref object
    scheme: string
    callback: PlatformSchemeHandler

  GError = object
    domain: uint32
    code: cint
    message: cstring

var
  schemeRoots: Table[string, SchemeRoot]
  registeredSchemes: Table[string, bool]

proc onWebMessage(manager, result, data: pointer) {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or result == nil:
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

proc onSchemeRequest(request, data: pointer) {.cdecl.} =
  let info = cast[SchemeRoot](data)
  if info == nil or request == nil:
    return
  let uriText = webkit_uri_scheme_request_get_uri(request)
  if uriText == nil:
    return
  var path = "/"
  try:
    let parsed = parseUri($uriText)
    if parsed.path.len > 0:
      path = parsed.path
  except ValueError:
    discard
  let served =
    if info.callback != nil:
      info.callback(path)
    else:
      PlatformResource(status: 404, mime: "text/plain", data: "not found")
  var bytes: pointer
  if served.data.len > 0:
    bytes = g_bytes_new(served.data.cstring, csize_t(served.data.len))
  else:
    bytes = g_bytes_new(nil, 0)
  if bytes == nil:
    return
  let stream = g_memory_input_stream_new_from_bytes(bytes)
  g_bytes_unref(bytes)
  if stream == nil:
    return
  webkit_uri_scheme_request_finish(request, stream, int64(served.data.len),
                                   served.mime.cstring)
  g_object_unref(stream)

proc ensureScheme(context: pointer, scheme, fileRoot: string,
                  serveCb: PlatformSchemeHandler = nil) =
  if scheme.len == 0 or (serveCb == nil and fileRoot.len == 0):
    return
  let target =
    if context != nil: context
    else: webkit_web_context_get_default()
  if target == nil:
    raise newException(BackendError, "WebKitGTK context is unavailable")
  let key = $cast[uint](target) & ":" & scheme
  let effectiveCb =
    if serveCb != nil: serveCb
    elif fileRoot.len > 0: diskSchemeHandler(fileRoot)
    else: nil
  if registeredSchemes.hasKey(key):
    let existing = schemeRoots.getOrDefault(key)
    if existing != nil:
      existing.callback = effectiveCb
    return
  let security = webkit_web_context_get_security_manager(target)
  if security != nil:
    webkit_security_manager_register_uri_scheme_as_secure(security,
                                                          scheme.cstring)
    webkit_security_manager_register_uri_scheme_as_cors_enabled(security,
                                                                scheme.cstring)
  let info = SchemeRoot(scheme: scheme, callback: effectiveCb)
  schemeRoots[key] = info
  webkit_web_context_register_uri_scheme(target, scheme.cstring,
                                         cast[pointer](onSchemeRequest),
                                         cast[pointer](info), nil)
  registeredSchemes[key] = true

proc createWebView*(w: LinuxWindow, opts: PlatformWindowOptions) =
  if not ensureWebKit():
    raise newException(BackendError,
      "WebKitGTK 4.1/4.0 runtime is not installed")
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
  let source = renderBridgeJs(opts.secret, opts.token)
  let script = webkit_user_script_new(source.cstring,
    WebKitUserContentInjectAllFrames, WebKitUserScriptInjectionAtDocumentStart,
    cast[ptr cstring](nil), cast[ptr cstring](nil))
  if script != nil:
    webkit_user_content_manager_add_script(manager, script)
    webkit_user_script_unref(script)
  w.webview = view
  discard g_signal_connect_data(view, "notify::title".cstring,
                                cast[pointer](onWebTitle),
                                cast[pointer](w), nil, 0)
  discard g_signal_connect_data(view, "load-failed".cstring,
                                cast[pointer](onLoadFailed),
                                cast[pointer](w), nil, 0)
  gtk_box_pack_start(w.box, view, 1, 1, 0)
  if opts.scheme.len > 0 and (opts.serveScheme != nil or opts.fileRoot.len > 0):
    ensureScheme(context, opts.scheme, opts.fileRoot, opts.serveScheme)
  if opts.html.len > 0:
    webkit_web_view_load_html(view, opts.html.cstring, nil)
  elif opts.url.len > 0:
    webkit_web_view_load_uri(view, opts.url.cstring)
