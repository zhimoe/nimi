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
    wakeMainThread()

when defined(windows):
  import std/widestrs
  const winHeader = (currentSourcePath.parentDir / "windows" / "instance.h").replace('\\', '/')
  {.compile: "windows/instance.c".}

  type
    WinInstance {.importc: "NimiWinInstance", header: winHeader, incompleteStruct.} = object
    WinInstancePtr = ptr WinInstance
  proc cWinAcquire(mutexName, pipeName: WideCString,
                   outHandle: ptr WinInstancePtr): cint
    {.cdecl, importc: "nimi_win_instance_acquire", header: winHeader.}
  proc cWinListen(handle: WinInstancePtr, wake: proc() {.cdecl.})
    {.cdecl, importc: "nimi_win_instance_listen", header: winHeader.}
  proc cWinStop(handle: WinInstancePtr)
    {.cdecl, importc: "nimi_win_instance_stop", header: winHeader.}
  proc cWinPop(handle: WinInstancePtr, outBuf: cstring, cap: csize_t): cint
    {.cdecl, importc: "nimi_win_instance_pop", header: winHeader.}
  proc cWinForward(pipeName: WideCString, payload: cstring, len: csize_t): cint
    {.cdecl, importc: "nimi_win_instance_forward", header: winHeader.}
  proc cWinSession(): cuint
    {.cdecl, importc: "nimi_win_instance_session", header: winHeader.}
  proc cWinRelease(handle: WinInstancePtr)
    {.cdecl, importc: "nimi_win_instance_release", header: winHeader.}

  var activeWinHandle: WinInstancePtr = nil

  proc winWorkerMain(handle: pointer) {.thread.} =
    cWinListen(cast[WinInstancePtr](handle), onInstanceWake)

  proc deliverPendingInstanceMessages*() =
    var lines: seq[string]
    var handler: SecondInstanceHandler
    acquire(instanceLock)
    handler = activeHandler
    if handler != nil and activeWinHandle != nil:
      let buffer = cast[cstring](addr messageBuffer[0])
      while cWinPop(activeWinHandle, buffer, csize_t(messageBuffer.len)) != 0:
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
    let hasHandle = activeWinHandle != nil
    release(instanceLock)
    if hasHandle and h != nil:
      discard postMain(proc() = deliverPendingInstanceMessages())

  proc acquireSingleInstance*(key: string, args: openArray[string],
                              workingDir: string): bool =
    let hash = instanceHash(key)
    acquire(instanceLock)
    if activeWinHandle != nil:
      let sameKey = activeKeyHash == hash
      release(instanceLock)
      if sameKey:
        return true
      raise newException(BackendError, "This process already holds a single-instance lock")
    release(instanceLock)

    let mutexName = "Local\\NimiSingleInstanceMutex_" & hash
    let pipeName = "\\\\.\\pipe\\NimiSingleInstancePipe_" & $cWinSession() & "_" & hash
    let payload = encodeInstancePayload(args, workingDir)

    for _ in 0 ..< 40:
      var handle: WinInstancePtr = nil
      let status = cWinAcquire(newWideCString(mutexName),
                               newWideCString(pipeName),
                               addr handle)
      if status < 0:
        raise newException(BackendError, "Cannot create the Windows single-instance lock")
      if status > 0:
        let thr = createShared(Thread[pointer], 1)
        createThread(thr[], winWorkerMain, handle)
        acquire(instanceLock)
        activeWinHandle = handle
        activeThread = thr
        activeKeyHash = hash
        release(instanceLock)
        return true
      if payload.len >= 65535:
        raise newException(BackendError, "Single-instance launch arguments exceed 64 KiB")
      if cWinForward(newWideCString(pipeName), payload.cstring,
                     csize_t(payload.len)) != 0:
        return false
      sleep(25)
    raise newException(BackendError, "The primary instance did not accept the launch arguments")

  proc releaseSingleInstance*() =
    var handle: WinInstancePtr = nil
    var thr: ptr Thread[pointer] = nil
    acquire(instanceLock)
    handle = activeWinHandle
    thr = activeThread
    activeWinHandle = nil
    activeThread = nil
    activeKeyHash = ""
    activeHandler = nil
    release(instanceLock)
    if handle != nil:
      cWinStop(handle)
    if thr != nil:
      joinThread(thr[])
      freeShared(thr)
    if handle != nil:
      cWinRelease(handle)

else:
  const posixHeader = (currentSourcePath.parentDir / "posix_instance.h").replace('\\', '/')
  {.compile: "posix_instance.c".}

  type
    PosixInstance {.importc: "NimiPosixInstance", header: posixHeader, incompleteStruct.} = object
    PosixInstancePtr = ptr PosixInstance
  proc cPosixAcquire(lockPath, sockPath: cstring,
                     outHandle: ptr PosixInstancePtr): cint
    {.cdecl, importc: "nimi_posix_instance_acquire", header: posixHeader.}
  proc cPosixListen(handle: PosixInstancePtr, wake: proc() {.cdecl.})
    {.cdecl, importc: "nimi_posix_instance_listen", header: posixHeader.}
  proc cPosixStop(handle: PosixInstancePtr)
    {.cdecl, importc: "nimi_posix_instance_stop", header: posixHeader.}
  proc cPosixPop(handle: PosixInstancePtr, outBuf: cstring, cap: csize_t): cint
    {.cdecl, importc: "nimi_posix_instance_pop", header: posixHeader.}
  proc cPosixForward(sockPath, payload: cstring, len: csize_t): cint
    {.cdecl, importc: "nimi_posix_instance_forward", header: posixHeader.}
  proc cPosixRelease(handle: PosixInstancePtr)
    {.cdecl, importc: "nimi_posix_instance_release", header: posixHeader.}
  proc cPosixUid(): cuint
    {.cdecl, importc: "nimi_posix_uid", header: posixHeader.}
  proc cPosixInstanceDir(path: cstring): cint
    {.cdecl, importc: "nimi_posix_instance_dir", header: posixHeader.}

  var activePosixHandle: PosixInstancePtr = nil

  proc posixWorkerMain(handle: pointer) {.thread.} =
    cPosixListen(cast[PosixInstancePtr](handle), onInstanceWake)

  proc posixSocketBase(hash: string): tuple[lockPath, sockPath: string] =
    let directory = "/tmp/nimi-instance-" & $cPosixUid()
    if cPosixInstanceDir(directory.cstring) == 0:
      raise newException(BackendError, "Cannot access the private single-instance directory")
    (directory / (hash & ".lock"), directory / (hash & ".sock"))

  proc deliverPendingInstanceMessages*() =
    var lines: seq[string]
    var handler: SecondInstanceHandler
    acquire(instanceLock)
    handler = activeHandler
    if handler != nil and activePosixHandle != nil:
      let buffer = cast[cstring](addr messageBuffer[0])
      while cPosixPop(activePosixHandle, buffer, csize_t(messageBuffer.len)) != 0:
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
    let hasHandle = activePosixHandle != nil
    release(instanceLock)
    if hasHandle and h != nil:
      discard postMain(proc() = deliverPendingInstanceMessages())

  proc acquireSingleInstance*(key: string, args: openArray[string],
                              workingDir: string): bool =
    let hash = instanceHash(key)
    acquire(instanceLock)
    if activePosixHandle != nil:
      let sameKey = activeKeyHash == hash
      release(instanceLock)
      if sameKey:
        return true
      raise newException(BackendError, "This process already holds a single-instance lock")
    release(instanceLock)

    let paths = posixSocketBase(hash)
    let payload = encodeInstancePayload(args, workingDir)

    for _ in 0 ..< 40:
      var handle: PosixInstancePtr = nil
      let status = cPosixAcquire(paths.lockPath.cstring, paths.sockPath.cstring,
                                 addr handle)
      if status < 0:
        raise newException(BackendError, "Cannot create the single-instance lock")
      if status > 0:
        let thr = createShared(Thread[pointer], 1)
        createThread(thr[], posixWorkerMain, handle)
        acquire(instanceLock)
        activePosixHandle = handle
        activeThread = thr
        activeKeyHash = hash
        release(instanceLock)
        return true
      if payload.len >= 65535:
        raise newException(BackendError, "Single-instance launch arguments exceed 64 KiB")
      if cPosixForward(paths.sockPath.cstring, payload.cstring,
                       csize_t(payload.len)) != 0:
        return false
      sleep(25)
    raise newException(BackendError, "The primary instance did not accept the launch arguments")

  proc releaseSingleInstance*() =
    var handle: PosixInstancePtr = nil
    var thr: ptr Thread[pointer] = nil
    acquire(instanceLock)
    handle = activePosixHandle
    thr = activeThread
    activePosixHandle = nil
    activeThread = nil
    activeKeyHash = ""
    activeHandler = nil
    release(instanceLock)
    if handle != nil:
      cPosixStop(handle)
    if thr != nil:
      joinThread(thr[])
      freeShared(thr)
    if handle != nil:
      cPosixRelease(handle)
