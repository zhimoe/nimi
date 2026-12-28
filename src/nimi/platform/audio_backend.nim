## Cross-platform audio backend facade.
## Isolates OS-specific audio bindings (AVFoundation / GStreamer / Win32 waveOut)
## inside `platform/` and integrates completion polling with the main loop.

import std/os
import ./firewall

when defined(macosx):
  import std/[dynlib, tables]
  import ./darwin/objc

  let avFoundation = loadLib("/System/Library/Frameworks/AVFoundation.framework/AVFoundation")
  type InitAudio = proc(a: Id, s: SEL, url: Id, error: ptr Id): Id {.cdecl.}
  type SetFloat = proc(a: Id, s: SEL, value: float32) {.cdecl.}

  type PlatformAudioHandle* = ref object
    native: Id
    onFinishCb: proc(success: bool) {.closure.}

  var
    # Non-owning pointer map; `=destroy` / `close` always removes before free.
    activeByNative: Table[Id, pointer]
    audioDelegate: Id

  proc audioFinished(self: Id, command: SEL, native: Id, success: bool) {.cdecl.} =
    ffiFirewall("audio.darwin"):
      let raw = activeByNative.getOrDefault(native, nil)
      if raw != nil:
        let h = cast[PlatformAudioHandle](raw)
        if h.onFinishCb != nil:
          let cb = h.onFinishCb
          cb(success)

  proc ensureDelegate() =
    if audioDelegate != nil: return
    let cls = registerClass("NimiAudioDelegate", loadClass("NSObject"), @[
      ("audioPlayerDidFinishPlaying:successfully:", cast[pointer](audioFinished), "v@:@B")])
    audioDelegate = send0(send0(cls, sel("alloc")), sel("init"))

  proc closePlatformAudio*(h: PlatformAudioHandle) =
    if h == nil: return
    if h.native != nil:
      sendVoidId(h.native, sel("setDelegate:"), nil)
      activeByNative.del(h.native)
      sendVoid(h.native, sel("stop"))
      release(h.native)
      h.native = nil
    h.onFinishCb = nil

  proc openPlatformAudio*(path: string, sinkOverride: string,
                          onFinish: proc(success: bool) {.closure.}): PlatformAudioHandle =
    if avFoundation == nil: raise newException(IOError, "AVFoundation unavailable")
    if not fileExists(path): raise newException(IOError, "Audio file does not exist: " & path)
    var native: Id
    var message = "Unable to decode audio"
    withPool(proc() =
      let url = sendId1(loadClass("NSURL"), sel("fileURLWithPath:"), nsString(absolutePath(path)))
      var error: Id
      native = cast[InitAudio](msgSend)(send0(loadClass("AVAudioPlayer"), sel("alloc")),
        sel("initWithContentsOfURL:error:"), url, addr error)
      if error != nil: message = goString(send0(error, sel("localizedDescription")))
    )
    if native == nil: raise newException(IOError, message)
    result = PlatformAudioHandle(native: native, onFinishCb: onFinish)
    ensureDelegate()
    activeByNative[native] = cast[pointer](result)
    sendVoidId(native, sel("setDelegate:"), audioDelegate)

  proc platformAudioPlaying*(h: PlatformAudioHandle): bool =
    h != nil and h.native != nil and sendBool(h.native, sel("isPlaying"))

  proc platformAudioDuration*(h: PlatformAudioHandle): float64 =
    if h != nil and h.native != nil: sendDouble(h.native, sel("duration")) else: 0.0

  proc platformAudioPosition*(h: PlatformAudioHandle): float64 =
    if h != nil and h.native != nil: sendDouble(h.native, sel("currentTime")) else: 0.0

  proc platformAudioSeek*(h: PlatformAudioHandle, seconds: float64) =
    if h != nil and h.native != nil:
      sendVoidDouble(h.native, sel("setCurrentTime:"),
                     clamp(seconds, 0.0, platformAudioDuration(h)))

  proc platformAudioSetVolume*(h: PlatformAudioHandle, volume: float32) =
    if h != nil and h.native != nil:
      cast[SetFloat](msgSend)(h.native, sel("setVolume:"), clamp(volume, 0'f32, 1'f32))

  proc platformAudioPlay*(h: PlatformAudioHandle): bool =
    h != nil and h.native != nil and sendBool(h.native, sel("play"))

  proc platformAudioPause*(h: PlatformAudioHandle) =
    if h != nil and h.native != nil: sendVoid(h.native, sel("pause"))

  proc pollPlatformAudio*() = discard

elif defined(linux):
  import ./linux/[ffi_glib, gst]

  type PlatformAudioHandle* = ref object
    gstPlayer, gstBus: pointer
    finished: bool
    onFinishCb: proc(success: bool) {.closure.}

  var
    activeHandles: seq[pointer]
    pollTimerId: cuint = 0

  proc removeActive(h: PlatformAudioHandle) =
    let raw = cast[pointer](h)
    for i in countdown(activeHandles.high, 0):
      if activeHandles[i] == raw:
        activeHandles.delete(i)

  proc pollHandle*(h: PlatformAudioHandle) =
    if h == nil or h.gstBus == nil or h.finished:
      return
    let eos = gst.gst_bus_timed_pop_filtered(h.gstBus, 0, gst.GstMessageEos)
    if eos != nil:
      gst.gst_message_unref(eos)
      h.finished = true
      removeActive(h)
      discard gst.gst_element_set_state(h.gstPlayer, gst.GstStatePaused)
      if h.onFinishCb != nil:
        let cb = h.onFinishCb
        ffiFirewall("audio.linux"):
          cb(true)
      return
    let failure = gst.gst_bus_timed_pop_filtered(h.gstBus, 0, gst.GstMessageError)
    if failure != nil:
      gst.gst_message_unref(failure)
      h.finished = true
      removeActive(h)
      discard gst.gst_element_set_state(h.gstPlayer, gst.GstStateNull)
      if h.onFinishCb != nil:
        let cb = h.onFinishCb
        ffiFirewall("audio.linux"):
          cb(false)

  proc pollPlatformAudio*() =
    var snapshot = activeHandles
    for raw in snapshot:
      if raw in activeHandles:
        pollHandle(cast[PlatformAudioHandle](raw))

  proc onLinuxAudioTick(data: pointer): cint {.cdecl.} =
    ffiFirewallVal("audio.linux.tick", cint(0)):
      pollPlatformAudio()
      if activeHandles.len == 0:
        pollTimerId = 0
        return 0
      cint(1)

  proc ensureLinuxPollTimer() =
    if pollTimerId == 0 and activeHandles.len > 0 and g_timeout_add != nil:
      pollTimerId = g_timeout_add(30'u32, onLinuxAudioTick, nil)

  proc closePlatformAudio*(h: PlatformAudioHandle) =
    if h == nil: return
    removeActive(h)
    if h.gstPlayer != nil:
      discard gst.gst_element_set_state(h.gstPlayer, gst.GstStateNull)
    if h.gstBus != nil:
      gst.gst_object_unref(h.gstBus)
      h.gstBus = nil
    if h.gstPlayer != nil:
      gst.gst_object_unref(h.gstPlayer)
      h.gstPlayer = nil
    h.onFinishCb = nil

  proc openPlatformAudio*(path: string, sinkOverride: string,
                          onFinish: proc(success: bool) {.closure.}): PlatformAudioHandle =
    if not gst.ensureGst():
      raise newException(IOError,
        "GStreamer runtime is unavailable; install gstreamer1.0-plugins-base")
    if not fileExists(path):
      raise newException(IOError, "Audio file does not exist: " & path)
    var player = gst.gst_element_factory_make("playbin".cstring, nil)
    if player == nil:
      player = gst.gst_element_factory_make("playbin3".cstring, nil)
    if player == nil:
      raise newException(IOError, "GStreamer playbin is unavailable")
    let bus = gst.gst_element_get_bus(player)
    if bus == nil:
      gst.gst_object_unref(player)
      raise newException(IOError, "GStreamer bus is unavailable")
    var opened = false
    try:
      if sinkOverride.len > 0:
        let sink = gst.gst_element_factory_make(sinkOverride.cstring, nil)
        if sink != nil:
          if sinkOverride == "fakesink":
            gst.g_object_set(sink, "sync".cstring, cint(1), nil)
          gst.g_object_set(player, "audio-sink".cstring, sink, nil)
      let uri = gst.gst_filename_to_uri(absolutePath(path).cstring, nil)
      if uri == nil:
        raise newException(IOError, "Cannot build a file URI for " & path)
      gst.g_object_set(player, "uri".cstring, uri, nil)
      gst.g_free(cast[pointer](uri))
      let changed = gst.gst_element_set_state(player, gst.GstStatePaused)
      if changed == gst.GstStateChangeFailure:
        raise newException(IOError, "Unable to decode audio: " & path)
      var state: cint
      let resultState = gst.gst_element_get_state(player, addr state, nil,
                                                  5_000_000_000'u64)
      if resultState == gst.GstStateChangeFailure or
          resultState == gst.GstStateChangeAsync:
        raise newException(IOError, "Timed out opening audio: " & path)
      opened = true
    finally:
      if not opened:
        discard gst.gst_element_set_state(player, gst.GstStateNull)
        gst.gst_object_unref(bus)
        gst.gst_object_unref(player)
    PlatformAudioHandle(gstPlayer: player, gstBus: bus, onFinishCb: onFinish)

  proc platformAudioPlaying*(h: PlatformAudioHandle): bool =
    if h == nil or h.gstPlayer == nil: return false
    pollHandle(h)
    if h.gstPlayer == nil: return false
    var state: cint
    discard gst.gst_element_get_state(h.gstPlayer, addr state, nil, 0)
    state == gst.GstStatePlaying and not h.finished

  proc platformAudioDuration*(h: PlatformAudioHandle): float64 =
    if h == nil or h.gstPlayer == nil: return 0.0
    pollHandle(h)
    if h.gstPlayer == nil: return 0.0
    var nanoseconds: int64
    if gst.gst_element_query_duration(h.gstPlayer, gst.GstFormatTime,
                                      addr nanoseconds) != 0 and nanoseconds > 0:
      return float64(nanoseconds) / 1_000_000_000.0
    0.0

  proc platformAudioPosition*(h: PlatformAudioHandle): float64 =
    if h == nil or h.gstPlayer == nil: return 0.0
    pollHandle(h)
    if h.gstPlayer == nil: return 0.0
    var nanoseconds: int64
    if gst.gst_element_query_position(h.gstPlayer, gst.GstFormatTime,
                                      addr nanoseconds) != 0 and nanoseconds > 0:
      return float64(nanoseconds) / 1_000_000_000.0
    0.0

  proc platformAudioSeek*(h: PlatformAudioHandle, seconds: float64) =
    if h == nil or h.gstPlayer == nil: return
    let target = clamp(seconds, 0.0, max(0.0, platformAudioDuration(h)))
    if h.gstPlayer != nil:
      if gst.gst_element_seek_simple(h.gstPlayer, gst.GstFormatTime,
          cint(gst.GstSeekFlagFlush or gst.GstSeekFlagAccurate),
          int64(target * 1_000_000_000.0)) != 0:
        var state: cint
        discard gst.gst_element_get_state(h.gstPlayer, addr state, nil, 1_000_000_000'u64)

  proc platformAudioSetVolume*(h: PlatformAudioHandle, volume: float32) =
    if h != nil and h.gstPlayer != nil:
      gst.g_object_set(h.gstPlayer, "volume".cstring,
                       cdouble(clamp(volume, 0'f32, 1'f32)), nil)

  proc platformAudioPlay*(h: PlatformAudioHandle): bool =
    if h == nil or h.gstPlayer == nil: return false
    pollHandle(h)
    if h.gstPlayer == nil: return false
    if h.finished:
      h.finished = false
      discard gst.gst_element_seek_simple(h.gstPlayer, gst.GstFormatTime,
        cint(gst.GstSeekFlagFlush), 0)
    let changed = gst.gst_element_set_state(h.gstPlayer, gst.GstStatePlaying)
    if changed != gst.GstStateChangeFailure:
      let raw = cast[pointer](h)
      if raw notin activeHandles:
        activeHandles.add raw
      ensureLinuxPollTimer()
      return true
    false

  proc platformAudioPause*(h: PlatformAudioHandle) =
    if h == nil or h.gstPlayer == nil: return
    pollHandle(h)
    removeActive(h)
    if h.gstPlayer != nil:
      discard gst.gst_element_set_state(h.gstPlayer, gst.GstStatePaused)
      var state: cint
      discard gst.gst_element_get_state(h.gstPlayer, addr state, nil, 1_000_000_000'u64)

elif defined(windows):
  import std/[atomics, os]
  import ./loop
  import ./windows/audio as winAudio

  type PlatformAudioHandle* = ref object
    winHandle: winAudio.WinAudioHandle
    onFinishCb: proc(success: bool) {.closure.}

  var
    activeHandles: seq[pointer]
    activeCount: Atomic[int]
    pollerRunning: Atomic[bool]
    pollerThread: Thread[void]

  proc removeActive(h: PlatformAudioHandle) =
    let raw = cast[pointer](h)
    for i in countdown(activeHandles.high, 0):
      if activeHandles[i] == raw:
        activeHandles.delete(i)
    activeCount.store(activeHandles.len)

  proc pollHandle*(h: PlatformAudioHandle) =
    if h == nil or h.winHandle == nil:
      return
    let completion = winAudio.cTakeFinished(h.winHandle)
    if completion != 0:
      removeActive(h)
      if h.onFinishCb != nil:
        let cb = h.onFinishCb
        ffiFirewall("audio.windows"):
          cb(completion > 0)

  proc pollPlatformAudio*() =
    var snapshot = activeHandles
    for raw in snapshot:
      if raw in activeHandles:
        pollHandle(cast[PlatformAudioHandle](raw))

  proc winAudioPoller() {.thread.} =
    while activeCount.load() > 0:
      sleep(25)
      if activeCount.load() > 0:
        wakeMainThread()
    pollerRunning.store(false)

  proc ensureWinPoller() =
    if activeHandles.len > 0 and not pollerRunning.exchange(true):
      createThread(pollerThread, winAudioPoller)

  proc closePlatformAudio*(h: PlatformAudioHandle) =
    if h == nil: return
    removeActive(h)
    if h.winHandle != nil:
      let raw = h.winHandle
      h.winHandle = nil
      winAudio.cClose(raw)
    h.onFinishCb = nil

  proc openPlatformAudio*(path: string, sinkOverride: string,
                          onFinish: proc(success: bool) {.closure.}): PlatformAudioHandle =
    let handle = winAudio.openWinAudio(path, sinkOverride == "fakesink")
    PlatformAudioHandle(winHandle: handle, onFinishCb: onFinish)

  proc platformAudioPlaying*(h: PlatformAudioHandle): bool =
    if h == nil or h.winHandle == nil: return false
    pollHandle(h)
    h.winHandle != nil and winAudio.cPlaying(h.winHandle) != 0

  proc platformAudioDuration*(h: PlatformAudioHandle): float64 =
    if h == nil or h.winHandle == nil: return 0.0
    pollHandle(h)
    if h.winHandle == nil: 0.0 else: float64(winAudio.cDuration(h.winHandle))

  proc platformAudioPosition*(h: PlatformAudioHandle): float64 =
    if h == nil or h.winHandle == nil: return 0.0
    let pos = float64(winAudio.cPosition(h.winHandle))
    pollHandle(h)
    if h.winHandle == nil: 0.0 else: pos

  proc platformAudioSeek*(h: PlatformAudioHandle, seconds: float64) =
    if h != nil and h.winHandle != nil:
      winAudio.cSeek(h.winHandle, cdouble(clamp(seconds, 0.0, max(0.0, platformAudioDuration(h)))))

  proc platformAudioSetVolume*(h: PlatformAudioHandle, volume: float32) =
    if h != nil and h.winHandle != nil:
      winAudio.cSetVolume(h.winHandle, cfloat(clamp(volume, 0'f32, 1'f32)))

  proc platformAudioPlay*(h: PlatformAudioHandle): bool =
    if h == nil or h.winHandle == nil: return false
    pollHandle(h)
    if h.winHandle == nil: return false
    if winAudio.cPlay(h.winHandle) != 0:
      let raw = cast[pointer](h)
      if raw notin activeHandles:
        activeHandles.add raw
        activeCount.store(activeHandles.len)
      ensureWinPoller()
      return true
    false

  proc platformAudioPause*(h: PlatformAudioHandle) =
    if h == nil or h.winHandle == nil: return
    removeActive(h)
    winAudio.cPause(h.winHandle)
    pollHandle(h)

else:
  type PlatformAudioHandle* = ref object
  proc closePlatformAudio*(h: PlatformAudioHandle) = discard
  proc openPlatformAudio*(path: string, sinkOverride: string,
                          onFinish: proc(success: bool) {.closure.}): PlatformAudioHandle =
    raise newException(IOError, "No local audio backend for this platform")
  proc platformAudioPlaying*(h: PlatformAudioHandle): bool = false
  proc platformAudioDuration*(h: PlatformAudioHandle): float64 = 0.0
  proc platformAudioPosition*(h: PlatformAudioHandle): float64 = 0.0
  proc platformAudioSeek*(h: PlatformAudioHandle, seconds: float64) = discard
  proc platformAudioSetVolume*(h: PlatformAudioHandle, volume: float32) = discard
  proc platformAudioPlay*(h: PlatformAudioHandle): bool = false
  proc platformAudioPause*(h: PlatformAudioHandle) = discard
  proc pollPlatformAudio*() = discard
