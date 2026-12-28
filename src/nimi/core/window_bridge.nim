## Window <-> WebView bridge routing, IPC completion, and streaming/event delivery.

import std/[json, strutils, tables]

import ./[events, ipc, ipcpool, jsonfast, log, loop, pageevents, window_base]
import ../platform/bridge

proc evalBridge(w: Window, js: string) =
  w.native.eval(w.bridgeTrust.guardPageScript(js))

proc deliverEventToWindow(w: Window, name, payloadJson: string) =
  if w == nil or w.closed or w.native == nil or w.native.eval == nil:
    return
  # Payloads are already serialized JSON from host code; validate syntax
  # without allocating a JsonNode tree or re-serializing the payload.
  let body =
    if payloadJson.len == 0: "null"
    elif isValidJsonFast(payloadJson): payloadJson
    else: return
  w.evalBridge("window.__nimi?._event(" & $(%*name) & "," & body & ")")

proc deliverPageEventMain(windowId: uint64, name, payloadJson: string) =
  if windowId == 0:
    for w in windows.values:
      deliverEventToWindow(w, name, payloadJson)
  else:
    let w = windows.getOrDefault(windowId)
    deliverEventToWindow(w, name, payloadJson)

proc deliverEventBatchToWindow(w: Window, names, payloads: seq[string]) =
  if w == nil or w.closed or w.native == nil or w.native.eval == nil:
    return
  var js = "(function(){"
  var count = 0
  for i in 0 ..< min(names.len, payloads.len):
    let payload = payloads[i]
    let body =
      if payload.len == 0: "null"
      elif isValidJsonFast(payload): payload
      else: continue
    js.add "window.__nimi?._event("
    js.add $(%*names[i])
    js.add ","
    js.add body
    js.add ");"
    inc count
  if count == 0:
    return
  js.add "})()"
  w.evalBridge(js)

proc deliverPageEventBatchMain(windowId: uint64, names, payloads: seq[string]) =
  if windowId == 0:
    for w in windows.values:
      deliverEventBatchToWindow(w, names, payloads)
  else:
    let w = windows.getOrDefault(windowId)
    deliverEventBatchToWindow(w, names, payloads)

proc deliverStreamChunkMain(windowId: uint64, callId: int64,
                            requestId, chunkId: uint64, chunkJson: string) =
  let w = windows.getOrDefault(windowId)
  if w == nil or w.closed or w.native == nil or w.native.eval == nil:
    return
  let body = if chunkJson.len > 0: chunkJson else: "null"
  if requestId == 0 and w.ipcPageId.len == 0:
    w.evalBridge("window.__nimi._chunk(" & $callId & "," & body & ")")
  else:
    let pageId = activeIpcPage(windowId, requestId)
    if pageId.len > 0 and pageId == w.ipcPageId:
      w.evalBridge("window.__nimi?._chunk(" & $callId & "," & body & "," &
                   $(%pageId) & "," & $requestId & "," & $chunkId & ")")

setPageDeliveryHooks(deliverPageEventMain, deliverStreamChunkMain,
                    deliverPageEventBatchMain)

proc reply(w: Window, action: string, callId: int64, body, pageId: string) =
  if w == nil or w.closed or w.native == nil or w.native.eval == nil or
      w.ipcPageId != pageId:
    return
  let destination = if pageId.len == 0: "" else: "," & $(%pageId)
  w.evalBridge("window.__nimi?._" & action & "(" & $callId & "," & body &
               destination & ")")

proc replyReject(w: Window, callId: int64, message, pageId: string,
                 kind = "", hint = "") =
  if kind.len == 0 and hint.len == 0:
    w.reply("reject", callId, $(%message), pageId)
  else:
    var payload = %*{"message": message}
    if kind.len > 0:
      payload["kind"] = %kind
    if hint.len > 0:
      payload["hint"] = %hint
    w.reply("reject", callId, $payload, pageId)

proc completeIpcCall*(result: IpcResult) =
  ## Main thread. Page-scoped chunks are acknowledged before the worker returns.
  drainPageEvents()
  let w = windows.getOrDefault(result.windowId)
  if result.error.len > 0:
    w.replyReject(result.callId, result.error, result.pageId,
                  result.errorKind, result.errorHint)
    return
  if result.validatedJson and result.value.len > 0:
    w.reply("resolve", result.callId, result.value, result.pageId)
    return
  try:
    let value = parseJson(result.value)
    w.reply("resolve", result.callId, $value, result.pageId)
  except CatchableError:
    w.replyReject(result.callId, "invalid background IPC response", result.pageId)

setIpcCompletion(completeIpcCall)

proc handleMessage*(w: Window, msg: string) =
  if w.closed:
    return
  try:
    if w.secret.len > 0:
      if msg.len <= w.secret.len or not msg.startsWith(w.secret):
        return
    let body =
      if w.secret.len > 0: msg[w.secret.len .. ^1] else: msg
    let node = parseJson(body)
    if w.token.len > 0 and
        (node.kind != JObject or not node.hasKey("k") or
         node["k"].getStr != w.token):
      return
    if node.kind != JObject or not node.hasKey("t"):
      return
    let kind = node["t"].getStr
    let pageId = node{"p"}.getStr()
    if kind == "hello":
      if pageId.len == 32 and pageId.allCharsInSet({'0'..'9', 'a'..'f'}) and
          pageId != w.ipcPageId:
        cancelIpcWindow(w.id)
        w.ipcPageId = pageId
      return
    if pageId != w.ipcPageId or (pageId.len == 0 and w.token.len > 0):
      return
    case kind
    of "leave":
      w.ipcPageId = ""
      cancelIpcWindow(w.id)
      return
    of "ack":
      let requestId = node{"requestId"}.getBiggestInt()
      let chunkId = node{"chunkId"}.getBiggestInt()
      if requestId > 0 and chunkId > 0:
        acknowledgeIpcChunk(w.id, uint64(requestId), uint64(chunkId), pageId)
      return
    of "cancel":
      if node.hasKey("id"):
        discard cancelIpcCall(w.id, int64(node["id"].getInt), pageId)
      return
    of "jserror":
      let errMsg = node{"message"}.getStr("")
      if errMsg.len > 0:
        for fn in w.jsErrorListeners:
          fn(errMsg)
      return
    of "call":
      discard
    else:
      return

    let idNode = node{"id"}
    let methodNode = node{"method"}
    if idNode == nil or idNode.kind != JInt:
      return
    let callId = idNode.getBiggestInt
    if methodNode == nil or methodNode.kind != JString or methodNode.getStr.len == 0:
      w.replyReject(callId, "invalid IPC method name", pageId)
      return
    let target = methodNode.getStr
    let args =
      if node.hasKey("args"): node["args"] else: newJArray()
    if hasBackgroundMethod(target):
      let work = backgroundWork(target)
      if not submitIpc(w.id, callId, target, $args, work,
                       backgroundTimeout(target), pageId,
                       streaming = backgroundStreaming(target)):
        w.replyReject(callId, "IPC queue is full or worker pool is closed", pageId)
      return
    try:
      let value = dispatch(target, args)
      w.reply("resolve", callId, $value, pageId)
    except IpcAppError as e:
      w.replyReject(callId, e.msg, pageId, e.kind, e.hint)
    except CatchableError as e:
      w.replyReject(callId, e.msg, pageId)
  except CatchableError as e:
    logWarn("window.bridge", "ignoring malformed bridge message: " & e.msg)

proc emitPage*(w: Window, name: string, payload: JsonNode) =
  ## Send a typed event to the page on the UI thread (`window.nimi.on(name, fn)`).
  if isMainThread():
    if w != nil:
      deliverEventToWindow(w, name, $payload)
  else:
    if w != nil:
      queuePageEvent(w.id, name, $payload)

proc emitPage*[T](e: Event[T], w: Window, payload: T) =
  w.emitPage(e.name, e.encode(payload))

proc emitWindow*(windowId: uint64, name: string, payloadJson: string = "{}") {.gcsafe.} =
  ## Thread-safe event delivery to one window (`windowId`) from ANY thread.
  {.cast(gcsafe).}:
    if isMainThread():
      deliverPageEventMain(windowId, name, payloadJson)
      return
  queuePageEvent(windowId, name, payloadJson)

proc broadcastPage*(name: string, payloadJson: string = "{}") {.gcsafe.} =
  ## Thread-safe event broadcast to all open windows from ANY thread.
  {.cast(gcsafe).}:
    if isMainThread():
      deliverPageEventMain(0, name, payloadJson)
      return
  queuePageEvent(0, name, payloadJson)
