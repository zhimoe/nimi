## WKURLSchemeHandler for local & VFS assets (nimi://...) with HTTP Range support.

import std/[strutils, tables]

import ../[contract, firewall, pagepolicy, scheme]
import ./[objc, types]

const NimiSchemeHandlerClass = "NimiSchemeHandler"

type SchemeStream = ref object
  handler, task: Id
  file: File
  remaining: int64

var
  streams: Table[uint, SchemeStream]
  taskStreams: Table[Id, uint]
  nextStreamId: uint
  schemeRoots: Table[pointer, string]
  schemeCallbacks: Table[pointer, PlatformSchemeHandler]
  schemeTrusts: Table[pointer, PageTrust]
  schemeHandlers: Table[uint64, Id]

proc headerValueCi(headers: Id, targetName: string): string =
  if headers == nil:
    return ""
  let direct = sendId1(headers, sel("objectForKey:"), nsString(targetName))
  if direct != nil:
    return goString(direct)
  let keys = send0(headers, sel("allKeys"))
  if keys == nil:
    return ""
  let count = int(sendInt(keys, sel("count")))
  let targetLower = targetName.toLowerAscii()
  for i in 0 ..< count:
    let k = sendIdUInt(keys, sel("objectAtIndex:"), NSUInteger(i))
    let kStr = goString(k)
    if kStr.toLowerAscii() == targetLower:
      return goString(sendId1(headers, sel("objectForKey:"), k))
  ""

proc contentTypeHeader(mime: string): string =
  let base = if mime.len > 0: mime else: "application/octet-stream"
  if base.startsWith("text/") or base in
      ["application/json", "application/xml", "image/svg+xml"]:
    if "charset=" notin base.toLowerAscii():
      return base & "; charset=utf-8"
  base

proc closeStream(id: uint) =
  var stream: SchemeStream
  if streams.pop(id, stream):
    taskStreams.del(stream.task)
    stream.file.close()
    release(stream.task)

proc streamChunk(context: pointer) {.cdecl.} =
  ffiFirewall("darwin.protocol.streamChunk"):
    let id = cast[uint](context)
    let stream = streams.getOrDefault(id)
    if stream == nil:
      return
    withPool(proc() =
      try:
        var chunk = newString(int(min(stream.remaining, 131072'i64)))
        let count = stream.file.readBuffer(addr chunk[0], chunk.len)
        if count == 0:
          raise newException(IOError, "File changed during response")
        chunk.setLen(count)
        stream.remaining -= count
        sendVoidId(stream.task, sel("didReceiveData:"), nsData(chunk))
        if id notin streams:
          return
        if stream.remaining == 0:
          sendVoid(stream.task, sel("didFinish"))
          closeStream(id)
        else:
          dispatchAsyncMain(streamChunk, context)
      except Exception:
        if id in streams:
          sendVoidId(stream.task, sel("didFailWithError:"), nsError("NimiFileServer", 500))
          closeStream(id))

proc startURLSchemeTask(self: Id, cmd: SEL, webView: Id,
                        task: Id) {.cdecl.} =
  if gState == nil or task == nil:
    return
  let cb = schemeCallbacks.getOrDefault(self, nil)
  let root = schemeRoots.getOrDefault(self)
  if cb == nil and root.len == 0:
    return
  try:
    withPool(proc() =
      let request = send0(task, sel("request"))
      let url = if request != nil: send0(request, sel("URL")) else: nil
      let path = if url != nil: goString(send0(url, sel("path"))) else: "/"
      var httpMethod =
        if request != nil: goString(send0(request, sel("HTTPMethod"))) else: "GET"
      if httpMethod.len == 0:
        httpMethod = "GET"
      let reqHeaders =
        if request != nil: send0(request, sel("allHTTPHeaderFields")) else: nil
      var rangeHeader = headerValueCi(reqHeaders, "Range")
      if rangeHeader.len == 0 and request != nil:
        rangeHeader = goString(sendId1(request, sel("valueForHTTPHeaderField:"),
                                       nsString("Range")))

      let req = PlatformSchemeRequest(
        path: path,
        httpMethod: httpMethod,
        rangeHeader: rangeHeader)
      var served =
        try:
          if cb != nil:
            cb(req)
          else:
            diskSchemeHandler(root)(req)
        except CatchableError:
          PlatformResource(status: 500, mime: "text/plain", data: "internal error")
      let isHead = httpMethod.toUpperAscii() == "HEAD"
      var file: File
      if served.filePath.len > 0 and not isHead:
        try:
          file = open(served.filePath, fmRead)
          file.setFilePos(served.fileOffset)
        except IOError, OSError:
          if file != nil:
            file.close()
            file = nil
          served = PlatformResource(status: 404, mime: "text/plain", data: "not found")

      let status = if served.status > 0: served.status else: 404
      let respHeaders = send0(loadClass("NSMutableDictionary"), sel("dictionary"))
      if respHeaders != nil:
        sendVoidId2(respHeaders, sel("setObject:forKey:"),
                    nsString(contentTypeHeader(served.mime)),
                    nsString("Content-Type"))
        sendVoidId2(respHeaders, sel("setObject:forKey:"),
                    nsString($served.resourceLength()),
                    nsString("Content-Length"))
        let reqOrigin = headerValueCi(reqHeaders, "Origin")
        let reqScheme = if url != nil: goString(send0(url, sel("scheme"))) else: ""
        let appOrigin = if reqScheme.len > 0: reqScheme & "://app" else: ""
        let trust = schemeTrusts.getOrDefault(self)
        let corsVal = trust.allowedCorsOrigin(reqOrigin, appOrigin)
        if corsVal.len > 0:
          sendVoidId2(respHeaders, sel("setObject:forKey:"),
                      nsString(corsVal),
                      nsString("Access-Control-Allow-Origin"))
          sendVoidId2(respHeaders, sel("setObject:forKey:"),
                      nsString("Origin"),
                      nsString("Vary"))
        if served.acceptRanges:
          sendVoidId2(respHeaders, sel("setObject:forKey:"),
                      nsString("bytes"),
                      nsString("Accept-Ranges"))
        if served.contentRange.len > 0:
          sendVoidId2(respHeaders, sel("setObject:forKey:"),
                      nsString(served.contentRange),
                      nsString("Content-Range"))

      var response = initHTTPURLResponse(url, status, respHeaders)
      if response == nil:
        let textEncoding =
          if served.mime.startsWith("text/") or served.mime in
              ["application/json", "application/xml", "image/svg+xml"]:
            nsString("utf-8")
          else:
            nil
        response = initURLResponse(url, nsString(served.mime),
                                   served.resourceLength(), textEncoding)
      if response == nil:
        if file != nil: file.close()
        sendVoidId(task, sel("didFailWithError:"), nsError("NimiFileServer", 500))
        return
      defer: release(response)

      if file != nil:
        inc nextStreamId
        let id = nextStreamId
        retain(task)
        streams[id] = SchemeStream(handler: self, task: task, file: file,
                                   remaining: served.contentLength)
        taskStreams[task] = id
        sendVoidId(task, sel("didReceiveResponse:"), response)
        dispatchAsyncMain(streamChunk, cast[pointer](id))
      else:
        sendVoidId(task, sel("didReceiveResponse:"), response)
        if not isHead and served.data.len > 0:
          sendVoidId(task, sel("didReceiveData:"), nsData(served.data))
        sendVoid(task, sel("didFinish")))
  except Exception as e:
    platformLog(pllError, "darwin.protocol", "uncaught error in scheme task: " & e.msg)
    try:
      withPool(proc() =
        sendVoidId(task, sel("didFailWithError:"), nsError("NimiFileServer", 500)))
    except Exception:
      discard

proc stopURLSchemeTask(self: Id, cmd: SEL, webView: Id,
                       task: Id) {.cdecl.} =
  ffiFirewall("darwin.protocol.stopTask"):
    let id = taskStreams.getOrDefault(task)
    if id != 0:
      closeStream(id)

proc schemeHandlerClass(): Id =
  registerClass(NimiSchemeHandlerClass, loadClass("NSObject"), [
    ("webView:startURLSchemeTask:",
      cast[pointer](startURLSchemeTask), "v@:@@"),
    ("webView:stopURLSchemeTask:",
      cast[pointer](stopURLSchemeTask), "v@:@@"),
  ])

proc attachSchemeHandler*(config: Id, scheme, root: string,
                          windowId: uint64,
                          serveCb: PlatformSchemeHandler = nil,
                          trust: PageTrust = PageTrust()): Id =
  if gState == nil or config == nil or scheme.len == 0 or
      (serveCb == nil and root.len == 0):
    return nil
  let handler = send0(schemeHandlerClass(), sel("new"))
  if handler == nil:
    return nil
  if root.len > 0:
    schemeRoots[handler] = root
  if serveCb != nil:
    schemeCallbacks[handler] = serveCb
  schemeTrusts[handler] = trust
  sendVoidId2(config, sel("setURLSchemeHandler:forURLScheme:"),
              handler, nsString(scheme))
  schemeHandlers[windowId] = handler
  result = handler

proc updateSchemeTrust*(windowId: uint64, trust: PageTrust) =
  let handler = schemeHandlers.getOrDefault(windowId)
  if handler != nil:
    schemeTrusts[handler] = trust

proc releaseSchemeHandler*(windowId: uint64) =
  let handler = schemeHandlers.getOrDefault(windowId)
  if handler != nil:
    var pending: seq[uint]
    for id, stream in streams:
      if stream.handler == handler:
        pending.add id
    for id in pending:
      closeStream(id)
    schemeRoots.del(handler)
    schemeCallbacks.del(handler)
    schemeTrusts.del(handler)
    schemeHandlers.del(windowId)
    release(handler)
