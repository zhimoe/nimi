## Window <-> WebView bridge routing, IPC completion, and streaming/event delivery.

import std/[json, strutils, tables]

import ./[events, ipc, ipcpool, loop, pageevents, window_base]

proc deliverEventToWindow(w: Window, name, payloadJson: string) =
  if w == nil or w.closed or w.native == nil or w.native.eval == nil:
    return
  let body = if payloadJson.len > 0: payloadJson else: "null"
  w.native.eval("window.__nimi._event(" & $(%*name) & "," & body & ")")

proc deliverPageEventMain(windowId: uint64, name, payloadJson: string) =
  if windowId == 0:
    for w in windows.values:
      deliverEventToWindow(w, name, payloadJson)
  else:
    let w = windows.getOrDefault(windowId)
    deliverEventToWindow(w, name, payloadJson)

proc deliverStreamChunkMain(windowId: uint64, callId: int64, chunkJson: string) =
  let w = windows.getOrDefault(windowId)
  if w == nil or w.closed or w.native == nil or w.native.eval == nil:
    return
  let body = if chunkJson.len > 0: chunkJson else: "null"
  w.native.eval("window.__nimi._chunk(" & $callId & "," & body & ")")

setPageDeliveryHooks(deliverPageEventMain, deliverStreamChunkMain)

proc completeIpcCall*(result: IpcResult) =
  ## Main thread. Flush any pending stream chunks first so chunks always arrive
  ## before `_resolve` / `_reject`.
  drainPageEvents()
  let w = windows.getOrDefault(result.windowId)
  if w == nil or w.closed or w.native == nil or w.native.eval == nil:
    return
  if result.error.len > 0:
    w.native.eval("window.__nimi._reject(" & $result.callId & "," &
                  $(%*result.error) & ")")
    return
  try:
    let value = parseJson(result.value)
    w.native.eval("window.__nimi._resolve(" & $result.callId & "," &
                  $value & ")")
  except CatchableError:
    w.native.eval("window.__nimi._reject(" & $result.callId & "," &
                  $(%*"invalid background IPC response") & ")")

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
    case kind
    of "cancel":
      if node.hasKey("id"):
        discard cancelIpcCall(w.id, int64(node["id"].getInt))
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

    let callId = node["id"].getInt
    let target = node["method"].getStr
    let args =
      if node.hasKey("args"): node["args"] else: newJArray()
    if hasBackgroundMethod(target):
      let work = backgroundWork(target)
      if not submitIpc(w.id, int64(callId), target, $args, work,
                       backgroundTimeout(target)):
        w.native.eval("window.__nimi._reject(" & $callId & "," &
                      $(%*"IPC queue is full or worker pool is closed") & ")")
      return
    try:
      let value = dispatch(target, args)
      w.native.eval("window.__nimi._resolve(" & $callId & "," & $value & ")")
    except CatchableError as e:
      let encoded = %*e.msg
      w.native.eval("window.__nimi._reject(" & $callId & "," & $encoded & ")")
  except CatchableError:
    discard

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
