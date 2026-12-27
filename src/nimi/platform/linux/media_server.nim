## WebKitGTK's GStreamer media loader requires a supported transport URL.
## A private loopback endpoint serves the same FileServer for media elements.
import std/[strutils, sysrand, tables]

import ../[contract, scheme]
import ./ffi_core

type
  MediaServer* = ref object
    server: pointer
    host, route: string
    baseURL*: string
    resolve: PlatformSchemeHandler

  MediaTransfer = object
    owner: pointer
    body: pointer
    file: File
    remaining: int64

  Soup2Message {.bycopy.} = object
    # Public SoupMessage layout, including its GObject parent.
    gClass: pointer
    refCount: cuint
    qdata: pointer
    httpMethod: cstring
    status: cuint
    reason: cstring
    requestBody, requestHeaders, responseBody, responseHeaders: pointer

const
  SoupListenIpv4Only = 1 shl 1
  SoupMemoryCopy = 2

var
  usingSoup3, bound: bool
  transfers: Table[pointer, MediaTransfer]
  newServer: proc(firstOption: cstring): pointer {.cdecl, varargs.}
  listenLocal: proc(server: pointer, port: cuint,
                    options: cint, error: ptr pointer): cint {.cdecl.}
  addHandler: proc(server: pointer, path: cstring, callback, data,
                   destroy: pointer) {.cdecl.}
  getUris: proc(server: pointer): ptr GSList {.cdecl.}
  disconnect: proc(server: pointer) {.cdecl.}
  uriPort: proc(uri: pointer): cint {.cdecl.}
  uriFree: proc(uri: pointer) {.cdecl.}
  setStatus: proc(message: pointer, status: cuint, reason: cstring) {.cdecl.}
  setStatus2: proc(message: pointer, status: cuint) {.cdecl.}
  getMethod: proc(message: pointer): cstring {.cdecl.}
  getRequestHeaders, getResponseHeaders, getResponseBody: proc(message: pointer): pointer {.cdecl.}
  setContentLength: proc(headers: pointer, length: int64) {.cdecl.}
  headerAppend: proc(headers: pointer, name, value: cstring) {.cdecl.}
  headerGetOne: proc(headers: pointer, name: cstring): cstring {.cdecl.}
  setAccumulate: proc(body: pointer, accumulate: cint) {.cdecl.}
  appendBody: proc(body: pointer, memoryUse: cint, data: pointer,
                   length: csize_t) {.cdecl.}
  completeBody: proc(body: pointer) {.cdecl.}

proc bindServer() =
  if bound:
    return
  let lib = soupLib.handle
  usingSoup3 = soupLib.name.startsWith("libsoup-3.")
  mustBind(newServer, lib, "soup_server_new")
  mustBind(listenLocal, lib, "soup_server_listen_local")
  mustBind(addHandler, lib, "soup_server_add_handler")
  mustBind(getUris, lib, "soup_server_get_uris")
  mustBind(disconnect, lib, "soup_server_disconnect")
  mustBind(setContentLength, lib, "soup_message_headers_set_content_length")
  mustBind(headerAppend, lib, "soup_message_headers_append")
  mustBind(headerGetOne, lib, "soup_message_headers_get_one")
  mustBind(setAccumulate, lib, "soup_message_body_set_accumulate")
  mustBind(appendBody, lib, "soup_message_body_append")
  mustBind(completeBody, lib, "soup_message_body_complete")
  if usingSoup3:
    mustBind(uriPort, glibLib.handle, "g_uri_get_port")
    mustBind(uriFree, glibLib.handle, "g_uri_unref")
    mustBind(setStatus, lib, "soup_server_message_set_status")
    mustBind(getMethod, lib, "soup_server_message_get_method")
    mustBind(getRequestHeaders, lib, "soup_server_message_get_request_headers")
    mustBind(getResponseHeaders, lib, "soup_server_message_get_response_headers")
    mustBind(getResponseBody, lib, "soup_server_message_get_response_body")
  else:
    mustBind(uriPort, lib, "soup_uri_get_port")
    mustBind(uriFree, lib, "soup_uri_free")
    mustBind(setStatus2, lib, "soup_message_set_status")
  bound = true

proc setResponseStatus(message: pointer, status: int) =
  if usingSoup3:
    setStatus(message, cuint(status), nil)
  else:
    setStatus2(message, cuint(status))

proc finishTransfer(message, data: pointer) {.cdecl.} =
  var transfer: MediaTransfer
  if transfers.pop(message, transfer):
    transfer.file.close()

proc writeChunk(message, data: pointer) {.cdecl.} =
  if message notin transfers:
    return
  let transfer = addr transfers[message]
  var bytes: array[65536, byte]
  var read = 0
  try:
    read = transfer.file.readBuffer(addr bytes[0],
      int(min(transfer.remaining, int64(bytes.len))))
  except IOError:
    discard
  if read > 0:
    appendBody(transfer.body, SoupMemoryCopy, addr bytes[0], csize_t(read))
    transfer.remaining -= read
  if read == 0 or transfer.remaining == 0:
    let body = transfer.body
    finishTransfer(message, nil)
    completeBody(body)

proc serveMedia(message: pointer, path: cstring, endpoint: MediaServer) =
  if endpoint == nil:
    setResponseStatus(message, 404)
    return
  var httpMethod: cstring
  var requestHeaders, responseHeaders, responseBody: pointer
  if usingSoup3:
    httpMethod = getMethod(message)
    requestHeaders = getRequestHeaders(message)
    responseHeaders = getResponseHeaders(message)
    responseBody = getResponseBody(message)
  else:
    let msg = cast[ptr Soup2Message](message)
    httpMethod = msg.httpMethod
    requestHeaders = msg.requestHeaders
    responseHeaders = msg.responseHeaders
    responseBody = msg.responseBody

  let urlPath = $path
  let host = headerGetOne(requestHeaders, "Host")
  if host == nil or $host != endpoint.host or not urlPath.startsWith(endpoint.route):
    setResponseStatus(message, 404)
    return
  let verb = $httpMethod
  if verb notin ["GET", "HEAD"]:
    setResponseStatus(message, 405)
    return

  let range = headerGetOne(requestHeaders, "Range")
  let res = endpoint.resolve(PlatformSchemeRequest(
    path: urlPath[endpoint.route.len .. ^1], httpMethod: verb,
    rangeHeader: (if range == nil: "" else: $range)))
  var file: File
  if res.filePath.len > 0 and verb == "GET":
    try:
      file = open(res.filePath, fmRead)
      file.setFilePos(res.fileOffset)
    except IOError, OSError:
      if file != nil: file.close()
      setResponseStatus(message, 404)
      return

  setResponseStatus(message, if res.status > 0: res.status else: 404)
  let reqOrigin = headerGetOne(requestHeaders, "Origin")
  let originStr = if reqOrigin == nil: "" else: $reqOrigin
  let isExternalHttp = (originStr.startsWith("http://") or originStr.startsWith("https://")) and
    not originStr.startsWith("http://127.0.0.1:") and
    not originStr.startsWith("http://localhost:")
  if not isExternalHttp:
    let allowOrigin = if originStr.len > 0 and originStr != "null": originStr else: "*"
    headerAppend(responseHeaders, "Access-Control-Allow-Origin", allowOrigin.cstring)
  headerAppend(responseHeaders, "Access-Control-Expose-Headers", "Accept-Ranges, Content-Range")
  headerAppend(responseHeaders, "X-Content-Type-Options", "nosniff")
  headerAppend(responseHeaders, "Cache-Control", "no-store")
  if res.mime.len > 0:
    headerAppend(responseHeaders, "Content-Type", res.mime.cstring)
  if res.acceptRanges:
    headerAppend(responseHeaders, "Accept-Ranges", "bytes")
  if res.contentRange.len > 0:
    headerAppend(responseHeaders, "Content-Range", res.contentRange.cstring)
  setContentLength(responseHeaders, res.resourceLength())
  setAccumulate(responseBody, 0)

  if file != nil:
    transfers[message] = MediaTransfer(owner: endpoint.server, body: responseBody,
                                       file: file, remaining: res.contentLength)
    discard g_signal_connect_data(message, "wrote-chunk", cast[pointer](writeChunk), nil, nil, 0)
    discard g_signal_connect_data(message, "finished", cast[pointer](finishTransfer), nil, nil, 0)
    writeChunk(message, nil)
  else:
    if verb == "GET" and res.data.len > 0:
      appendBody(responseBody, SoupMemoryCopy, unsafeAddr res.data[0], csize_t(res.data.len))
    completeBody(responseBody)

proc onMediaRequest(server, message: pointer, path: cstring,
                    query, data: pointer) {.cdecl.} =
  try:
    serveMedia(message, path, cast[MediaServer](data))
  except CatchableError:
    setResponseStatus(message, 500)

proc onMediaRequest2(server, message: pointer, path: cstring,
                     query, client, data: pointer) {.cdecl.} =
  onMediaRequest(server, message, path, query, data)

proc close*(endpoint: MediaServer) =
  if endpoint == nil or endpoint.server == nil:
    return
  let server = endpoint.server
  disconnect(server)
  var remaining: seq[pointer]
  for message, transfer in transfers:
    if transfer.owner == server:
      remaining.add message
  for message in remaining:
    finishTransfer(message, nil)
  g_object_unref(server)
  endpoint.server = nil

proc newMediaServer*(handler: PlatformSchemeHandler): MediaServer =
  bindServer()
  let entropy = urandom(16)
  if entropy.len != 16:
    raise newException(BackendError, "Cannot generate WebView media URL")
  var token = ""
  for b in entropy:
    token.add toHex(b, 2).toLowerAscii()
  let endpoint = MediaServer(server: newServer(nil), route: "/" & token & "/",
                             resolve: handler)
  if endpoint.server == nil:
    raise newException(BackendError, "Cannot create the WebView media server")
  var error: pointer
  if listenLocal(endpoint.server, 0, SoupListenIpv4Only, addr error) == 0:
    endpoint.close()
    if error != nil: g_error_free(error)
    raise newException(BackendError, "Cannot bind the WebView media server to loopback")
  let uris = getUris(endpoint.server)
  var uri = uris
  while uri != nil:
    if endpoint.host.len == 0:
      endpoint.host = "127.0.0.1:" & $uriPort(uri.data)
    uriFree(uri.data)
    uri = uri.next
  g_slist_free(uris)
  if endpoint.host.len == 0:
    endpoint.close()
    raise newException(BackendError, "The WebView media server has no listener")
  endpoint.baseURL = "http://" & endpoint.host & endpoint.route
  let callback =
    if usingSoup3: cast[pointer](onMediaRequest)
    else: cast[pointer](onMediaRequest2)
  addHandler(endpoint.server, nil, callback, cast[pointer](endpoint), nil)
  endpoint
