## Local-file audio playback across macOS (AVAudioPlayer), Linux (GStreamer),
## and Windows (WAV / Media Foundation + waveOut). Main-thread API; `=destroy`
## releases native handles automatically if `close()` is omitted.

import std/[math, os]
import ./env
import ./platform/audio_backend

type
  AudioPlayerObj = object
    handle: PlatformAudioHandle
    path*: string
    onFinished*: proc(success: bool) {.closure.}

  AudioPlayer* = ref AudioPlayerObj

proc `=destroy`(p: AudioPlayerObj) =
  if p.handle != nil:
    try:
      closePlatformAudio(p.handle)
    except Exception:
      discard

proc close*(p: AudioPlayer) =
  if p == nil: return
  if p.handle != nil:
    closePlatformAudio(p.handle)
    p.handle = nil
  p.path = ""
  p.onFinished = nil

proc openAudio*(path: string): AudioPlayer =
  ## Decoding failure raises IOError; the caller's previous player is untouched.
  let sinkOverride = getEnv(EnvNimiAudioSink)
  result = AudioPlayer(path: absolutePath(path))
  let captured {.cursor.} = result
  result.handle = openPlatformAudio(path, sinkOverride, proc(success: bool) =
    if captured != nil and captured.onFinished != nil:
      let cb = captured.onFinished
      cb(success))

proc playing*(p: AudioPlayer): bool =
  if p == nil: return false
  platformAudioPlaying(p.handle)

proc duration*(p: AudioPlayer): float64 =
  if p == nil: return 0.0
  platformAudioDuration(p.handle)

proc position*(p: AudioPlayer): float64 =
  if p == nil: return 0.0
  platformAudioPosition(p.handle)

proc seek*(p: AudioPlayer, seconds: float64) =
  if p == nil or classify(seconds) in {fcNan, fcInf, fcNegInf}: return
  platformAudioSeek(p.handle, seconds)

proc setVolume*(p: AudioPlayer, volume: float32) =
  if p == nil or classify(volume) in {fcNan, fcInf, fcNegInf}: return
  platformAudioSetVolume(p.handle, volume)

proc play*(p: AudioPlayer): bool =
  if p == nil: return false
  platformAudioPlay(p.handle)

proc pause*(p: AudioPlayer) =
  if p == nil: return
  platformAudioPause(p.handle)

proc pollAudio*() =
  ## Optional manual pump for headless/non-loop audio tests.
  pollPlatformAudio()
