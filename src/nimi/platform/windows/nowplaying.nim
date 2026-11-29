## Windows SystemMediaTransportControls (SMTC) and `WM_APPCOMMAND` media keys.
when not defined(windows):
  {.error: "Win32 host requires Windows".}

import std/[os, strutils, widestrs]

import ../contract
import ./host_ffi

const header = (currentSourcePath.parentDir / "nowplaying.h").replace('\\', '/')

{.compile: "nowplaying.c".}
{.passL: "-lole32 -luuid".}

proc cSmtcSet(dispatchHwnd: pointer, title, artist, album: WideCString,
              artwork: pointer, artworkLen: csize_t,
              durationSec, positionSec: cdouble, playing: cint,
              commandMask: cuint): int32
  {.cdecl, importc: "nimi_smtc_set", header: header.}
proc cSmtcClear()
  {.cdecl, importc: "nimi_smtc_clear", header: header.}
proc cSmtcShutdown()
  {.cdecl, importc: "nimi_smtc_shutdown", header: header.}
proc cSmtcPopCommand(outCmd: ptr cint, outPos: ptr cdouble): cint
  {.cdecl, importc: "nimi_smtc_pop_command", header: header.}

var mediaHandler: proc(cmd: PlatformMediaCommand, position: float64) {.closure.}

proc dispatchWindowsMediaCommands*() =
  var rawCmd: cint = 0
  var pos: cdouble = 0.0
  while cSmtcPopCommand(addr rawCmd, addr pos) != 0:
    if mediaHandler != nil and rawCmd >= cint(low(PlatformMediaCommand)) and
        rawCmd <= cint(high(PlatformMediaCommand)):
      mediaHandler(PlatformMediaCommand(rawCmd), float64(pos))

proc handleAppCommandMedia*(appCmd: int): bool =
  ## Maps Win32 `WM_APPCOMMAND` media key constants to `PlatformMediaCommand`.
  if mediaHandler == nil:
    return false
  case appCmd
  of 11: # APPCOMMAND_MEDIA_NEXTTRACK
    mediaHandler(pmcNext, 0.0)
    true
  of 12: # APPCOMMAND_MEDIA_PREVIOUSTRACK
    mediaHandler(pmcPrevious, 0.0)
    true
  of 13: # APPCOMMAND_MEDIA_STOP
    mediaHandler(pmcStop, 0.0)
    true
  of 14: # APPCOMMAND_MEDIA_PLAY_PAUSE
    mediaHandler(pmcTogglePlayPause, 0.0)
    true
  of 46: # APPCOMMAND_MEDIA_PLAY
    mediaHandler(pmcPlay, 0.0)
    true
  of 47: # APPCOMMAND_MEDIA_PAUSE
    mediaHandler(pmcPause, 0.0)
    true
  else:
    false

proc shutdownWindowsNowPlaying*() =
  mediaHandler = nil
  cSmtcShutdown()

proc installNowPlayingBackend*(b: Backend,
                               requireDesktop: proc() {.closure.}) =
  b.setNowPlaying = proc(info: PlatformNowPlayingInfo) =
    requireDesktop()
    var mask: cuint = 0
    for cmd in info.commands:
      mask = mask or (1'u32 shl cuint(ord(cmd)))
    let artPtr =
      if info.artwork.len > 0: unsafeAddr info.artwork[0]
      else: nil
    let status = cSmtcSet(hostDispatchWindow(),
             newWideCString(info.title),
             newWideCString(info.artist),
             newWideCString(info.album),
             artPtr, csize_t(info.artwork.len),
             cdouble(info.duration), cdouble(info.position),
             cint(info.playing), mask)
    if status < 0:
      raise newException(BackendError,
        "Windows System Media Transport Controls failed: HRESULT 0x" &
        toHex(cast[uint32](status), 8))

  b.clearNowPlaying = proc() =
    requireDesktop()
    cSmtcClear()

  b.setMediaCommandHandler = proc(fn: proc(cmd: PlatformMediaCommand,
                                           position: float64)) =
    mediaHandler = fn
