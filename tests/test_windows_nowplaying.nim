import std/[unittest, widestrs]

import nimi/platform/contract
import nimi/platform/windows/[app, host_ffi]

proc sendMessage(hwnd: pointer, message: cuint, wParam: uint, lParam: int): int
  {.stdcall, importc: "SendMessageW", dynlib: "user32.dll".}

suite "Windows System Media Transport Controls":
  test "publishes metadata, enables media keys, and shuts down cleanly":
    let backend = newWindowsBackend()
    backend.init(AppHandler(), AppOptions(name: "Nimi Now Playing test"))
    defer: backend.shutdown()
    check pcNowPlaying in backend.capabilities()

    let window = hostWindow(newWideCString("Nimi Media Keys"), 320, 200, 0)
    require window != nil
    defer: hostDestroy(window)

    var received: seq[PlatformMediaCommand]
    backend.setMediaCommandHandler(proc(cmd: PlatformMediaCommand, position: float64) =
      check backend.isMainThread()
      check position == 0
      received.add cmd)

    let info = PlatformNowPlayingInfo(title: "Nimi test track",
      artist: "Nimi", album: "Windows tests", duration: 60, position: 5,
      playing: true, commands: {pmcPlay, pmcPause, pmcTogglePlayPause,
                                 pmcStop, pmcNext, pmcPrevious, pmcSeek})
    backend.setNowPlaying(info)
    for command in [11, 12, 13, 14, 46, 47]:
      check sendMessage(window, 0x0319, 0, command shl 16) == 1
    check received == @[pmcNext, pmcPrevious, pmcStop, pmcTogglePlayPause,
                         pmcPlay, pmcPause]

    backend.clearNowPlaying()
    backend.setNowPlaying(info)
    backend.setMediaCommandHandler(nil)
    discard sendMessage(window, 0x0319, 0, 14 shl 16)
    check received.len == 6
