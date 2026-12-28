import std/[os, osproc, streams, strutils, times, unittest]

import nimi/platform/contract

when defined(linux):
  import nimi/platform/linux/app
  import nimi/platform/linux/nowplaying

  proc pump(backend: Backend, condition: proc(): bool,
            timeoutMs = 3000): bool =
    let deadline = epochTime() + float64(timeoutMs) / 1000.0
    while epochTime() < deadline:
      backend.step()
      if condition():
        return true
      sleep(5)
    backend.step()
    condition()

  suite "linux MPRIS":
    test "publishes metadata and receives media commands":
      if getEnv("DBUS_SESSION_BUS_ADDRESS").len == 0 or
          findExe("gdbus").len == 0:
        if getEnv("CI") == "true" or getEnv("GITHUB_ACTIONS") == "true":
          fail()
        else:
          skip()
      else:
        let backend = newLinuxBackend()
        backend.init(AppHandler(), AppOptions(name: "Nimi MPRIS Test"))
        try:
          var commands: seq[PlatformMediaCommand]
          var positions: seq[float64]
          backend.setMediaCommandHandler(proc(cmd: PlatformMediaCommand,
                                              position: float64) =
            commands.add cmd
            positions.add position)
          var artwork: seq[byte]
          let iconPath = "examples/notes/resources/icon.png"
          if fileExists(iconPath):
            let iconData = readFile(iconPath)
            artwork = newSeq[byte](iconData.len)
            if artwork.len > 0:
              copyMem(addr artwork[0], unsafeAddr iconData[0], artwork.len)
          backend.setNowPlaying(PlatformNowPlayingInfo(
            title: "Song", artist: "Artist", album: "Album",
            duration: 180.0, position: 12.0, playing: true,
            artwork: artwork,
            commands: {pmcPlay, pmcPause, pmcTogglePlayPause, pmcStop,
                       pmcNext, pmcPrevious, pmcSeek}))
          check mprisActive()
          discard pump(backend, proc(): bool = false, 400)

          proc gdbusCall(args: seq[string]): tuple[stdout, stderr: string, code: int] =
            let process = startProcess("gdbus", args = args,
                                       options = {poUsePath})
            while running(process):
              backend.step()
              sleep(5)
            result.stdout = process.outputStream.readAll()
            result.stderr = process.errorStream.readAll()
            result.code = waitForExit(process)
            close(process)

          let base = @["call", "--session", "--dest",
                       "org.mpris.MediaPlayer2.nimi", "--object-path",
                       "/org/mpris/MediaPlayer2", "--method"]

          let status = gdbusCall(base & @[
            "org.freedesktop.DBus.Properties.Get",
            "org.mpris.MediaPlayer2.Player", "PlaybackStatus"])
          check status.code == 0
          check "Playing" in status.stdout

          let metadata = gdbusCall(base & @[
            "org.freedesktop.DBus.Properties.Get",
            "org.mpris.MediaPlayer2.Player", "Metadata"])
          check metadata.code == 0
          check "Song" in metadata.stdout
          check "Artist" in metadata.stdout
          check "Album" in metadata.stdout
          if artwork.len > 0:
            check "file://" in metadata.stdout

          let play = gdbusCall(base & @["org.mpris.MediaPlayer2.Player.Play"])
          check play.code == 0
          check pmcPlay in commands

          let seek = gdbusCall(base & @["org.mpris.MediaPlayer2.Player.Seek",
                                        "5000000"])
          check seek.code == 0
          check commands.len >= 2
          check commands[^1] == pmcSeek
          check abs(positions[^1] - 17.0) < 0.01

          backend.clearNowPlaying()
          discard pump(backend, proc(): bool = false, 100)
          let stopped = gdbusCall(base & @[
            "org.freedesktop.DBus.Properties.Get",
            "org.mpris.MediaPlayer2.Player", "PlaybackStatus"])
          check stopped.code == 0
          check "Stopped" in stopped.stdout
        finally:
          backend.shutdown()

else:
  suite "linux MPRIS":
    test "requires Linux":
      skip()
