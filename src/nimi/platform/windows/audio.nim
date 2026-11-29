## Windows local audio FFI wrapper (WAV + Media Foundation + waveOut/QPC sink).
when not defined(windows):
  {.error: "Windows audio backend requires Windows".}

import std/[os, strutils, widestrs]

const header = (currentSourcePath.parentDir / "audio.h").replace('\\', '/')

{.compile: "audio.c".}
{.passL: "-lwinmm -lole32".}

type WinAudioHandle* = pointer

proc cOpen(path: WideCString, forceFakesink: cint,
           errBuf: cstring, errSize: cint): WinAudioHandle
  {.cdecl, importc: "nimi_win_audio_open", header: header.}
proc cClose*(p: WinAudioHandle)
  {.cdecl, importc: "nimi_win_audio_close", header: header.}
proc cPlay*(p: WinAudioHandle): cint
  {.cdecl, importc: "nimi_win_audio_play", header: header.}
proc cPause*(p: WinAudioHandle)
  {.cdecl, importc: "nimi_win_audio_pause", header: header.}
proc cPlaying*(p: WinAudioHandle): cint
  {.cdecl, importc: "nimi_win_audio_playing", header: header.}
proc cDuration*(p: WinAudioHandle): cdouble
  {.cdecl, importc: "nimi_win_audio_duration", header: header.}
proc cPosition*(p: WinAudioHandle): cdouble
  {.cdecl, importc: "nimi_win_audio_position", header: header.}
proc cSeek*(p: WinAudioHandle, seconds: cdouble)
  {.cdecl, importc: "nimi_win_audio_seek", header: header.}
proc cSetVolume*(p: WinAudioHandle, volume: cfloat)
  {.cdecl, importc: "nimi_win_audio_set_volume", header: header.}
proc cTakeFinished*(p: WinAudioHandle): cint
  {.cdecl, importc: "nimi_win_audio_take_finished", header: header.}

proc openWinAudio*(path: string, forceFakesink: bool): WinAudioHandle =
  if not fileExists(path):
    raise newException(IOError, "Audio file does not exist: " & path)
  let absPath = absolutePath(path)
  var errBuf = newString(256)
  result = cOpen(newWideCString(absPath), cint(forceFakesink),
                 cast[cstring](addr errBuf[0]), cint(errBuf.len))
  if result == nil:
    let msg = $cast[cstring](addr errBuf[0])
    raise newException(IOError,
      if msg.len > 0: msg else: "Unable to decode audio: " & path)
