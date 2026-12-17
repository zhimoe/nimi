## Thread-safe host -> page event & streaming chunk queue.
##
## Worker threads push raw `SharedBytes` frames into an `allocShared`-backed
## queue and signal `wakeMainThread()`. The UI thread drains and delivers them
## through the window bridge during main-loop dispatch, eliminating any need for
## applications to hand-roll shared ring buffers or `pollEvents` RPCs.

import std/[atomics, locks]

import ./[loop, sharedqueue]

type
  PageFrameKind = enum
    pfkEvent
    pfkStreamChunk

  RawPageFrame = object
    kind: PageFrameKind
    windowId: uint64    ## 0 = broadcast to all open windows (for pfkEvent)
    callId: int64       ## used by pfkStreamChunk
    requestId, chunkId: uint64
    name: SharedBytes
    payload: SharedBytes

  EventDeliveryHook* = proc(windowId: uint64, name, payloadJson: string) {.closure.}
  EventBatchDeliveryHook* = proc(windowId: uint64, names, payloads: seq[string]) {.closure.}
  ChunkDeliveryHook* = proc(windowId: uint64, callId: int64,
                            requestId, chunkId: uint64, chunkJson: string) {.closure.}

  IpcFlow* = object
    cancelled*: Atomic[bool]
    references: Atomic[int]
    lock: Lock
    ready: Cond
    nextChunk, awaiting: uint64

const
  MaxIpcChunkBytes* = 1024 * 1024
  MaxPendingPageFrames* = 4096

var
  initOnceLock: Lock
  frameQueueReady = false
  frameQueue: SharedQueue[RawPageFrame]
  pendingFrames: Atomic[int]
  droppedEvents: Atomic[int]
  deliverEventHook: EventDeliveryHook
  deliverEventBatchHook: EventBatchDeliveryHook
  deliverChunkHook: ChunkDeliveryHook

initLock(initOnceLock)

proc freeRawPageFrame(frame: var RawPageFrame) {.nimcall, gcsafe.} =
  freeSharedBytes(frame.name)
  freeSharedBytes(frame.payload)

proc ensureFrameQueue() {.gcsafe.} =
  acquire(initOnceLock)
  if not frameQueueReady:
    initSharedQueue(frameQueue, 128)
    pendingFrames.store(0)
    frameQueueReady = true
  release(initOnceLock)

proc setPageDeliveryHooks*(onEvent: EventDeliveryHook,
                           onChunk: ChunkDeliveryHook,
                           onEventBatch: EventBatchDeliveryHook = nil) =
  ## Installed by `core/window_bridge.nim` on the main thread. Passing only
  ## `onEvent` disables batching (used by tests/embedders that want one
  ## callback per event).
  ensureFrameQueue()
  deliverEventHook = onEvent
  deliverEventBatchHook = onEventBatch
  deliverChunkHook = onChunk

proc droppedPageEventCount*(): int =
  droppedEvents.load()

proc resetDroppedPageEventCount*() =
  droppedEvents.store(0)

proc queuePageEvent*(windowId: uint64, name, payloadJson: string) {.gcsafe.} =
  ## Safe from ANY thread (UI thread, IPC worker pool, file watcher thread).
  ## `windowId == 0` broadcasts to every open window.
  ## Drops newest events once `MaxPendingPageFrames` is reached to bound memory.
  acquire(initOnceLock)
  if not frameQueueReady:
    initSharedQueue(frameQueue, 128)
    pendingFrames.store(0)
    frameQueueReady = true
  if pendingFrames.load() >= MaxPendingPageFrames:
    release(initOnceLock)
    discard droppedEvents.fetchAdd(1)
    return
  discard pendingFrames.fetchAdd(1)
  var frame = RawPageFrame(
    kind: pfkEvent,
    windowId: windowId,
    name: toSharedBytes(name),
    payload: toSharedBytes(payloadJson))
  let sent = frameQueue.send(frame)
  release(initOnceLock)
  if not sent:
    freeRawPageFrame(frame)
    discard pendingFrames.fetchSub(1)
    return
  wakeMainThread()

proc queueStreamChunk*(windowId: uint64, callId: int64, chunkJson: string,
                       requestId = 0'u64, chunkId = 0'u64): bool {.discardable, gcsafe.} =
  ## Safe from ANY thread. Pushes one streaming chunk to an in-flight call.
  if windowId == 0 or callId <= 0:
    return false
  acquire(initOnceLock)
  if not frameQueueReady:
    initSharedQueue(frameQueue, 128)
    pendingFrames.store(0)
    frameQueueReady = true
  discard pendingFrames.fetchAdd(1)
  var frame = RawPageFrame(
    kind: pfkStreamChunk,
    windowId: windowId,
    callId: callId,
    requestId: requestId,
    chunkId: chunkId,
    payload: toSharedBytes(chunkJson))
  let sent = frameQueue.send(frame)
  release(initOnceLock)
  if not sent:
    freeRawPageFrame(frame)
    discard pendingFrames.fetchSub(1)
    return false
  wakeMainThread()
  true

proc newIpcFlow*(): ptr IpcFlow =
  result = createShared(IpcFlow)
  result.references.store(1)
  result.cancelled.store(false)
  initLock(result.lock)
  initCond(result.ready)

proc retainIpcFlow*(flow: ptr IpcFlow) =
  discard flow.references.fetchAdd(1)

proc releaseIpcFlow*(flow: ptr IpcFlow) =
  if flow.references.fetchSub(1) == 1:
    deinitCond(flow.ready)
    deinitLock(flow.lock)
    deallocShared(flow)

proc cancel*(flow: ptr IpcFlow) =
  acquire(flow.lock)
  flow.cancelled.store(true)
  signal(flow.ready)
  release(flow.lock)

proc acknowledge*(flow: ptr IpcFlow, chunkId: uint64) =
  acquire(flow.lock)
  if flow.awaiting == chunkId:
    flow.awaiting = 0
    signal(flow.ready)
  release(flow.lock)

proc sendStreamChunk*(flow: ptr IpcFlow, windowId: uint64, callId: int64,
                      requestId: uint64, chunkJson: string): bool {.gcsafe.} =
  acquire(flow.lock)
  if flow.cancelled.load() or flow.awaiting != 0:
    release(flow.lock)
    return false
  inc flow.nextChunk
  let chunkId = flow.nextChunk
  flow.awaiting = chunkId
  release(flow.lock)
  if not queueStreamChunk(windowId, callId, chunkJson, requestId, chunkId):
    acquire(flow.lock)
    if flow.awaiting == chunkId:
      flow.awaiting = 0
    release(flow.lock)
    return false
  acquire(flow.lock)
  while flow.awaiting == chunkId and not flow.cancelled.load():
    wait(flow.ready, flow.lock)
  result = not flow.cancelled.load()
  release(flow.lock)

proc drainPageEvents*() =
  ## UI thread only. Drains queued events and streaming chunks in FIFO order.
  ## Consecutive events for the same window are delivered as one batch when a
  ## batch hook is installed, avoiding one WebView eval per event in bursts.
  var batching = false
  var batchWindowId = 0'u64
  var batchNames: seq[string] = @[]
  var batchPayloads: seq[string] = @[]
  proc flushBatch() =
    if not batching:
      return
    batching = false
    if deliverEventBatchHook != nil and batchNames.len > 0:
      try:
        deliverEventBatchHook(batchWindowId, batchNames, batchPayloads)
      except CatchableError:
        discard
    elif deliverEventHook != nil:
      for i in 0 ..< batchNames.len:
        try:
          deliverEventHook(batchWindowId, batchNames[i], batchPayloads[i])
        except CatchableError:
          discard
    batchNames.setLen(0)
    batchPayloads.setLen(0)

  while true:
    var raw: RawPageFrame
    acquire(initOnceLock)
    let got = frameQueueReady and frameQueue.tryRecv(raw)
    release(initOnceLock)
    if not got:
      break
    discard pendingFrames.fetchSub(1)
    let name = takeSharedString(raw.name)
    let payload = takeSharedString(raw.payload)
    case raw.kind
    of pfkEvent:
      if deliverEventBatchHook != nil:
        if not batching or batchWindowId != raw.windowId:
          flushBatch()
          batching = true
          batchWindowId = raw.windowId
        batchNames.add name
        batchPayloads.add payload
        if batchNames.len >= 256:
          flushBatch()
      elif deliverEventHook != nil:
        try:
          deliverEventHook(raw.windowId, name, payload)
        except CatchableError:
          discard
    of pfkStreamChunk:
      flushBatch()
      if deliverChunkHook != nil:
        try:
          deliverChunkHook(raw.windowId, raw.callId, raw.requestId, raw.chunkId, payload)
        except CatchableError:
          discard
  flushBatch()

proc shutdownPageEvents*() =
  ## UI thread only. Drains and frees any undelivered SharedBytes on shutdown.
  acquire(initOnceLock)
  if frameQueueReady:
    deinitSharedQueue(frameQueue, freeRawPageFrame)
    frameQueueReady = false
    pendingFrames.store(0)
  release(initOnceLock)
