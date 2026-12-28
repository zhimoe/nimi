## @platforms: darwin,linux,windows
import std/[unittest, os, tempfiles, monotimes, times]
import nimi/audio
when defined(macosx):
  import nimi/platform/darwin/objc
when defined(linux) or defined(windows):
  # Decode without requiring a physical audio device in CI/containers.
  putEnv("NIMI_AUDIO_SINK", "fakesink")

proc wav(): string =
  # 0.15 seconds of silent mono 8 kHz 16-bit PCM (1200 samples = 2400 bytes).
  proc le(value, bytes: int): string =
    for i in 0 ..< bytes: result.add(char((value shr (8 * i)) and 255))
  const dataBytes = 2400
  result = "RIFF" & le(dataBytes + 36, 4) & "WAVEfmt " & le(16, 4) &
    le(1, 2) & le(1, 2) & le(8000, 4) & le(16000, 4) &
    le(2, 2) & le(16, 2) & "data" & le(dataBytes, 4) & newString(dataBytes)

suite "local audio":
  test "decode, seek, pause and close a real WAV":
    let directory = createTempDir("nimi-audio-", "")
    defer: removeDir(directory)
    let path = directory / "silence.wav"
    writeFile(path, wav())
    let p = openAudio(path)
    defer: p.close()
    check abs(p.duration - 0.15) < 0.01
    p.seek(0.08)
    check abs(p.position - 0.08) < 0.01
    p.seek(-1)
    check p.position == 0
    p.seek(NaN)
    check p.position == 0
    p.setVolume(0)
    check p.play()
    p.pause()
    check not p.playing
    p.close()
    check not p.play()
    check p.duration == 0
    p.close()

  test "invalid files report decoding failure":
    let directory = createTempDir("nimi-audio-bad-", "")
    defer: removeDir(directory)
    let path = directory / "bad.wav"
    writeFile(path, "invalid")
    expect IOError: discard openAudio(path)
    expect IOError: discard openAudio(directory / "missing")

  test "native completion fires once and permits closing from callback":
    let directory = createTempDir("nimi-audio-end-", "")
    defer: removeDir(directory)
    let path = directory / "silence.wav"
    writeFile(path, wav())
    let p = openAudio(path)
    defer: p.close()
    var completions = 0
    p.onFinished = proc(success: bool) =
      check success
      inc completions
      p.close()
    p.setVolume(0)
    check p.play()
    let deadline = getMonoTime() + initDuration(seconds = 10)
    while completions == 0 and getMonoTime() < deadline:
      when defined(macosx):
        withPool(proc() =
          let date = sendIdDouble(loadClass("NSDate"), sel("dateWithTimeIntervalSinceNow:"), 0.01)
          sendVoidId(send0(loadClass("NSRunLoop"), sel("currentRunLoop")), sel("runUntilDate:"), date)
        )
      else:
        discard p.position()
        sleep(10)
    check completions == 1
    check not p.playing

  when defined(windows):
    test "Media Foundation decodes MP3 and the default sink completes playback":
      let directory = createTempDir("nimi-audio-mp3-", "")
      defer: removeDir(directory)
      let path = directory / "静音.mp3"
      const silentMp3 = staticRead("fixtures/silent.mp3")
      writeFile(path, silentMp3)
      delEnv("NIMI_AUDIO_SINK")
      defer: putEnv("NIMI_AUDIO_SINK", "fakesink")

      let player = openAudio(path)
      defer: player.close()
      check player.duration in 0.25 .. 0.40
      player.seek(0.10)
      check abs(player.position - 0.10) < 0.01
      var finished = 0
      player.onFinished = proc(success: bool) =
        check success
        inc finished
      check player.play()
      let deadline = getMonoTime() + initDuration(seconds = 5)
      while finished == 0 and getMonoTime() < deadline:
        discard player.position()
        sleep(10)
      check finished == 1
