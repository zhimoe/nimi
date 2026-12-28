## Cross-platform single-instance OS lock & command-line/deep-link IPC transport.
##
## - macOS & Linux: `flock` lock file + `AF_UNIX` domain socket
## - Windows: `Local\...` Named Mutex + Named Pipe (with `AllowSetForegroundWindow`)
##
## Incoming payloads are buffered in a pure C mutex-guarded queue so the
## listener worker thread never touches Nim GC/ARC strings or closures; it only
## signals `wakeMainThread()` and `deliverPendingInstanceMessages()` drains on
## the main thread.

import std/[json, locks, os, strutils]

import ./[contract, loop]

type
  SecondInstancePayload* = object
    args*: seq[string]
    workingDir*: string

  SecondInstanceHandler* = proc(payload: SecondInstancePayload) {.closure.}

proc instanceHash*(key: string): string =
  ## Deterministic 64-bit FNV-1a hex digest (12 hex chars) safe for short
  ## Unix socket `<100` byte paths and Windows kernel object names.
  var h: uint64 = 0xcbf29ce484222325'u64
  for ch in key:
    h = (h xor uint64(ord(ch))) * 0x100000001b3'u64
  toHex(h, 16).toLowerAscii()[0 .. 11]

proc encodeInstancePayload*(args: openArray[string], workingDir: string): string =
  let node = %*{
    "args": @args,
    "workingDir": workingDir
  }
  $node

proc decodeInstancePayload*(line: string): tuple[ok: bool, payload: SecondInstancePayload] =
  if line.strip().len == 0:
    return (false, SecondInstancePayload())
  try:
    let node = parseJson(line)
    if node.kind != JObject:
      return (false, SecondInstancePayload())
    var outArgs: seq[string]
    if node.hasKey("args") and node["args"].kind == JArray:
      for item in node["args"]:
        if item.kind == JString:
          outArgs.add item.getStr()
    let wd = node{"workingDir"}.getStr("")
    (true, SecondInstancePayload(args: outArgs, workingDir: wd))
  except CatchableError:
    (false, SecondInstancePayload())

var
  instanceLock: Lock
  activeHandler: SecondInstanceHandler
  activeKeyHash = ""
  activeThread: ptr Thread[pointer] = nil
  messageBuffer = newString(65536)

initLock(instanceLock)

proc onInstanceWake() {.cdecl.} =
  {.cast(gcsafe).}:
    try:
      wakeMainThread()
    except Exception:
      discard

when defined(windows):
  import std/widestrs
  const winHeader = (currentSourcePath.parentDir / "windows" / "instance.h").replace('\\', '/')
  {.compile: "windows/instance.c".}

  type
    WinInstance {.importc: "NimiWinInstance", header: winHeader, incompleteStruct.} = object
    OsInstancePtr = ptr WinInstance
    OsEndpoints = tuple[lockOrMutex, pipeOrSock: string]

  {.push cdecl, header: winHeader.}
  proc cWinAcquire(mutexName, pipeName: WideCString, outHandle: ptr OsInstancePtr): cint {.importc: "nimi_win_instance_acquire".}
  proc cWinListen(handle: OsInstancePtr, wake: proc() {.cdecl.}) {.importc: "nimi_win_instance_listen".}
  proc cWinStop(handle: OsInstancePtr) {.importc: "nimi_win_instance_stop".}
  proc cWinPop(handle: OsInstancePtr, outBuf: cstring, cap: csize_t): cint {.importc: "nimi_win_instance_pop".}
  proc cWinForward(pipeName: WideCString, payload: cstring, len: csize_t): cint {.importc: "nimi_win_instance_forward".}
  proc cWinSession(): cuint {.importc: "nimi_win_instance_session".}
  proc cWinRelease(handle: OsInstancePtr) {.importc: "nimi_win_instance_release".}
  {.pop.}

  proc osEndpoints(hash: string): OsEndpoints =
    ("Local\\NimiSingleInstanceMutex_" & hash,
     "\\\\.\\pipe\\NimiSingleInstancePipe_" & $cWinSession() & "_" & hash)
  proc osAcquire(ep: OsEndpoints, outH: ptr OsInstancePtr): cint =
    cWinAcquire(newWideCString(ep.lockOrMutex), newWideCString(ep.pipeOrSock), outH)
  proc osListen(h: OsInstancePtr) = cWinListen(h, onInstanceWake)
  proc osStop(h: OsInstancePtr) = cWinStop(h)
  proc osPop(h: OsInstancePtr, buf: cstring, cap: csize_t): cint = cWinPop(h, buf, cap)
  proc osForward(ep: OsEndpoints, payload: string): cint =
    cWinForward(newWideCString(ep.pipeOrSock), payload.cstring, csize_t(payload.len))
  proc osRelease(h: OsInstancePtr) = cWinRelease(h)
  const osLockErrMsg = "Cannot create the Windows single-instance lock"

else:
  const posixHeader = (currentSourcePath.parentDir / "posix_instance.h").replace('\\', '/')
  {.compile: "posix_instance.c".}

  type
    PosixInstance {.importc: "NimiPosixInstance", header: posixHeader, incompleteStruct.} = object
    OsInstancePtr = ptr PosixInstance
    OsEndpoints = tuple[lockOrMutex, pipeOrSock: string]

  {.push cdecl, header: posixHeader.}
  proc cPosixAcquire(lockPath, sockPath: cstring, outHandle: ptr OsInstancePtr): cint {.importc: "nimi_posix_instance_acquire".}
  proc cPosixListen(handle: OsInstancePtr, wake: proc() {.cdecl.}) {.importc: "nimi_posix_instance_listen".}
  proc cPosixStop(handle: OsInstancePtr) {.importc: "nimi_posix_instance_stop".}
  proc cPosixPop(handle: OsInstancePtr, outBuf: cstring, cap: csize_t): cint {.importc: "nimi_posix_instance_pop".}
  proc cPosixForward(sockPath, payload: cstring, len: csize_t): cint {.importc: "nimi_posix_instance_forward".}
  proc cPosixRelease(handle: OsInstancePtr) {.importc: "nimi_posix_instance_release".}
  proc cPosixUid(): cuint {.importc: "nimi_posix_uid".}
  proc cPosixInstanceDir(path: cstring): cint {.importc: "nimi_posix_instance_dir".}
  {.pop.}

  proc osEndpoints(hash: string): OsEndpoints =
    let directory = "/tmp/nimi-instance-" & $cPosixUid()
    if cPosixInstanceDir(directory.cstring) == 0:
      raise newException(BackendError, "Cannot access the private single-instance directory")
    (directory / (hash & ".lock"), directory / (hash & ".sock"))
  proc osAcquire(ep: OsEndpoints, outH: ptr OsInstancePtr): cint =
    cPosixAcquire(ep.lockOrMutex.cstring, ep.pipeOrSock.cstring, outH)
  proc osListen(h: OsInstancePtr) = cPosixListen(h, onInstanceWake)
  proc osStop(h: OsInstancePtr) = cPosixStop(h)
  proc osPop(h: OsInstancePtr, buf: cstring, cap: csize_t): cint = cPosixPop(h, buf, cap)
  proc osForward(ep: OsEndpoints, payload: string): cint =
    cPosixForward(ep.pipeOrSock.cstring, payload.cstring, csize_t(payload.len))
  proc osRelease(h: OsInstancePtr) = cPosixRelease(h)
  const osLockErrMsg = "Cannot create the single-instance lock"

var activeHandle: OsInstancePtr = nil

proc instanceWorkerMain(handle: pointer) {.thread.} =
  osListen(cast[OsInstancePtr](handle))

proc deliverPendingInstanceMessages*() =
  var lines: seq[string]
  var handler: SecondInstanceHandler
  acquire(instanceLock)
  handler = activeHandler
  if handler != nil and activeHandle != nil:
    let buffer = cast[cstring](addr messageBuffer[0])
    while osPop(activeHandle, buffer, csize_t(messageBuffer.len)) != 0:
      lines.add($buffer)
  release(instanceLock)
  if handler == nil:
    return
  for raw in lines:
    let (ok, decoded) = decodeInstancePayload(raw)
    if ok:
      handler(decoded)

proc setSecondInstanceHandler*(h: SecondInstanceHandler) =
  acquire(instanceLock)
  activeHandler = h
  let hasHandle = activeHandle != nil
  release(instanceLock)
  if hasHandle and h != nil:
    discard postMain(proc() = deliverPendingInstanceMessages())

proc acquireSingleInstance*(key: string, args: openArray[string],
                            workingDir: string): bool =
  let hash = instanceHash(key)
  acquire(instanceLock)
  if activeHandle != nil:
    let sameKey = activeKeyHash == hash
    release(instanceLock)
    if sameKey:
      return true
    raise newException(BackendError, "This process already holds a single-instance lock")
  release(instanceLock)

  let ep = osEndpoints(hash)
  let payload = encodeInstancePayload(args, workingDir)

  for _ in 0 ..< 40:
    var handle: OsInstancePtr = nil
    let status = osAcquire(ep, addr handle)
    if status < 0:
      raise newException(BackendError, osLockErrMsg)
    if status > 0:
      let thr = createShared(Thread[pointer], 1)
      createThread(thr[], instanceWorkerMain, handle)
      acquire(instanceLock)
      activeHandle = handle
      activeThread = thr
      activeKeyHash = hash
      release(instanceLock)
      return true
    if payload.len >= 65535:
      raise newException(BackendError, "Single-instance launch arguments exceed 64 KiB")
    if osForward(ep, payload) != 0:
      return false
    sleep(25)
  raise newException(BackendError, "The primary instance did not accept the launch arguments")

proc releaseSingleInstance*() =
  var handle: OsInstancePtr = nil
  var thr: ptr Thread[pointer] = nil
  acquire(instanceLock)
  handle = activeHandle
  thr = activeThread
  activeHandle = nil
  activeThread = nil
  activeKeyHash = ""
  activeHandler = nil
  release(instanceLock)
  if handle != nil:
    osStop(handle)
  if thr != nil:
    joinThread(thr[])
    freeShared(thr)
  if handle != nil:
    osRelease(handle)
