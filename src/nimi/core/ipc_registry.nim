## Runtime IPC types, service registries, dispatch, and streaming/event context helpers.

import std/[atomics, json, strutils, tables]

import ./pageevents

type
  ParamDef* = object
    name*: string
    typ*: string
    tsType*: string

  TypeFieldDef* = object
    name*: string
    tsType*: string
    optional*: bool

  TypeSchemaKind* = enum
    tskInterface
    tskEnum

  TypeSchemaDef* = object
    name*: string
    kind*: TypeSchemaKind
    fields*: seq[TypeFieldDef]
    enumValues*: seq[string]

  MethodDef* = object
    name*: string
    params*: seq[ParamDef]
    resultType*: string
    tsResultType*: string
    call*: proc(args: JsonNode): JsonNode {.closure.}

  ServiceDef* = object
    name*: string
    methods*: seq[MethodDef]

  IpcCallContext* = object
    control: ptr Atomic[bool]
    flow: ptr IpcFlow
    requestId: uint64
    windowId*: uint64
    callId*: int64

  IpcWork* = proc(args: string, context: IpcCallContext): string
    {.nimcall, gcsafe.}
    ## Runs on a worker thread. The argument and result are JSON strings; the
    ## work must not touch UI state or non-thread-safe application globals.
    ## Check context.isCancelled() at safe points in long operations.

  BackgroundMethod* = object
    name*: string
    params*: seq[ParamDef]
    resultType*: string
    tsResultType*: string
    streaming*: bool
    work*: IpcWork
    timeoutMs*: int

  BackgroundService* = object
    name*: string
    methods*: seq[BackgroundMethod]

  IpcAppError* = object of CatchableError
    kind*: string
    hint*: string

var services*: seq[ServiceDef]
var backgroundServices*: seq[BackgroundService]
var backgroundMethods*: Table[string, BackgroundMethod]
var typeSchemas*: seq[TypeSchemaDef]

proc newIpcError*(kind, message: string, hint: string = ""): ref IpcAppError =
  result = newException(IpcAppError, message)
  result.kind = kind
  result.hint = hint

proc registerTypeSchema*(schema: TypeSchemaDef) =
  if schema.name.len == 0:
    return
  for existing in typeSchemas:
    if existing.name == schema.name:
      return
  typeSchemas.add schema

proc bindServiceImpl*(s: ServiceDef) =
  for existing in services:
    if existing.name == s.name:
      raise newException(ValueError, "service already bound: " & s.name)
  for m in s.methods:
    let key = s.name & "." & m.name
    if backgroundMethods.hasKey(key):
      raise newException(ValueError,
        "method already bound in the background pool: " & key)
  services.add s

proc isCancelled*(context: IpcCallContext): bool {.inline.} =
  context.control != nil and context.control[].load()

proc newIpcCallContext*(control: ptr Atomic[bool],
                        windowId: uint64 = 0,
                        callId: int64 = 0, flow: ptr IpcFlow = nil,
                        requestId: uint64 = 0): IpcCallContext =
  IpcCallContext(control: control, windowId: windowId, callId: callId,
                 flow: flow, requestId: requestId)

proc sendChunk*(context: IpcCallContext, chunkJson: string): bool {.gcsafe.} =
  ## Stream an intermediate JSON payload chunk to the calling page promise.
  ## On a page-backed request, waits for the page's chunk handler to finish.
  ## Returns false on cancellation, oversized chunks, or no window receiver.
  if context.isCancelled() or context.windowId == 0 or context.callId <= 0:
    return false
  if chunkJson.len > MaxIpcChunkBytes:
    return false
  try:
    if chunkJson.len > 0:
      discard parseJson(chunkJson)
  except JsonParsingError:
    return false
  if context.flow != nil:
    return sendStreamChunk(context.flow, context.windowId, context.callId,
                           context.requestId, chunkJson)
  queueStreamChunk(context.windowId, context.callId, chunkJson)
  true

proc emit*(context: IpcCallContext, name: string,
           payloadJson: string = "{}") {.gcsafe.} =
  ## Thread-safe event push to the window that initiated this background call.
  if context.windowId != 0:
    queuePageEvent(context.windowId, name, payloadJson)

proc broadcast*(context: IpcCallContext, name: string,
                payloadJson: string = "{}") {.gcsafe.} =
  ## Thread-safe event broadcast from a background worker to all open windows.
  queuePageEvent(0, name, payloadJson)

proc backgroundMethod*(name: string, work: IpcWork,
                       params: openArray[ParamDef] = [],
                       resultType: string = "unknown",
                       timeoutMs: int = 30_000,
                       streaming: bool = false,
                       tsResultType: string = ""): BackgroundMethod =
  BackgroundMethod(
    name: name,
    params: @params,
    resultType: resultType,
    tsResultType: tsResultType,
    streaming: streaming,
    work: work,
    timeoutMs: timeoutMs)

proc bindBackgroundService*(service: string,
                            methods: openArray[BackgroundMethod]) =
  ## Register JSON-string methods that run off the UI thread. The same
  ## service name may also have synchronous bindService methods; TypeScript
  ## generation merges both under one client object.
  if service.len == 0 or service.contains('.'):
    raise newException(ValueError, "invalid background service name: " & service)
  for existing in services:
    if existing.name == service:
      for syncMethod in existing.methods:
        for bm in methods:
          if syncMethod.name == bm.name:
            raise newException(ValueError,
              "method already bound on the UI thread: " & service & "." &
              bm.name)
  var seenNames: seq[string]
  for bm in methods:
    if bm.name.len == 0 or bm.name.contains('.'):
      raise newException(ValueError, "invalid background method name: " &
                         bm.name)
    if bm.work == nil:
      raise newException(ValueError, "background method has no work: " &
                         service & "." & bm.name)
    if bm.timeoutMs < 0:
      raise newException(ValueError, "invalid background method timeout: " &
                         service & "." & bm.name)
    let key = service & "." & bm.name
    if backgroundMethods.hasKey(key) or bm.name in seenNames:
      raise newException(ValueError, "background method already bound: " & key)
    seenNames.add bm.name
  var index = -1
  for i, existing in backgroundServices:
    if existing.name == service:
      index = i
      break
  if index < 0:
    backgroundServices.add BackgroundService(name: service)
    index = backgroundServices.high
  for bm in methods:
    let key = service & "." & bm.name
    backgroundMethods[key] = bm
    backgroundServices[index].methods.add bm

proc hasBackgroundMethod*(methodName: string): bool =
  backgroundMethods.hasKey(methodName)

proc backgroundWork*(methodName: string): IpcWork =
  if backgroundMethods.hasKey(methodName):
    backgroundMethods[methodName].work
  else:
    nil

proc backgroundTimeout*(methodName: string): int =
  if backgroundMethods.hasKey(methodName):
    backgroundMethods[methodName].timeoutMs
  else:
    0

proc backgroundStreaming*(methodName: string): bool =
  if backgroundMethods.hasKey(methodName):
    backgroundMethods[methodName].streaming
  else:
    false

proc parseArgsArray*(rawArgs: string): JsonNode =
  if rawArgs.len == 0:
    return newJArray()
  let parsed = parseJson(rawArgs)
  if parsed.kind == JArray:
    return parsed
  result = newJArray()
  result.add parsed

proc requireArgCount*(methodName: string, args: JsonNode,
                      required: int, maxArgs: int = -1) =
  if args == nil or args.kind != JArray:
    raise newException(ValueError,
      "IPC method " & methodName & " requires a JSON array of arguments")
  if args.len < required:
    raise newException(ValueError,
      "IPC method " & methodName & " expects at least " & $required &
      " argument(s), got " & $args.len)
  if maxArgs >= 0 and args.len > maxArgs:
    raise newException(ValueError,
      "IPC method " & methodName & " accepts at most " & $maxArgs &
      " argument(s), got " & $args.len)

proc argAt*(args: JsonNode, index: int, optional = false): JsonNode =
  if args != nil and args.kind == JArray and index >= 0 and index < args.len:
    return args[index]
  if optional:
    return newJNull()
  raise newException(ValueError,
    "Missing required IPC argument at index " & $index)

proc decodeArg*[T](n: JsonNode): T =
  when T is JsonNode:
    n
  else:
    n.to(T)

proc encodeResult*[T](v: T): JsonNode =
  when T is JsonNode:
    if v == nil: newJNull() else: v
  else:
    %*v

proc encodeResultStr*[T](v: T): string =
  $encodeResult(v)

proc dispatch*(methodName: string, args: JsonNode): JsonNode =
  ## Call "Service.method" with a JSON array of arguments.
  let dot = methodName.find('.')
  if dot <= 0 or dot == methodName.high:
    raise newException(ValueError, "invalid method name: " & methodName)
  let service = methodName[0 ..< dot]
  let name = methodName[dot + 1 .. ^1]
  for s in services:
    if s.name == service:
      for m in s.methods:
        if m.name == name:
          return m.call(args)
      raise newException(ValueError, "unknown method: " & methodName)
  raise newException(ValueError, "unknown service: " & service)

proc methodNames*(): seq[string] =
  ## Mostly for tests and diagnostics. UI-thread methods come first.
  for s in services:
    for m in s.methods:
      result.add s.name & "." & m.name
  for s in backgroundServices:
    for m in s.methods:
      result.add s.name & "." & m.name
