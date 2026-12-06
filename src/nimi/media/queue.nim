## Playback order is independent of audio output and UI.
import std/[os, random, sets]

type
  Track* = object
    path*: string
    title*: string
    artist*: string
    album*: string
    source*: string
      ## "local" or a remote service such as "subsonic".
    remoteId*: string
    coverId*: string
    coverPath*: string
    duration*: float64

  RepeatMode* = enum repeatOff, repeatAll, repeatOne

  PlaybackQueue* = object
    tracks*: seq[Track]
    selected*: int = -1
    repeatMode*: RepeatMode
    shuffle*: bool
    history: seq[int]
    identities: HashSet[string]
    random: Rand
    randomInit: bool

proc identity*(track: Track): string =
  ## Stable queue identity: remote tracks by service and ID, local by path.
  if track.source.len > 0 and track.remoteId.len > 0:
    track.source & ":" & track.remoteId
  else:
    track.path

proc displayTitle*(track: Track): string =
  if track.title.len > 0: track.title
  elif track.path.len > 0: splitFile(track.path).name
  else: "Untitled"

proc displaySubtitle*(track: Track): string =
  if track.artist.len > 0 and track.album.len > 0:
    track.artist & " — " & track.album
  elif track.artist.len > 0:
    track.artist
  else:
    track.album

proc localTrack*(path: string): Track =
  let title = splitFile(path).name
  Track(path: path, title: if title.len > 0: title else: extractFilename(path),
        source: "local")

proc initPlaybackQueue*(seed: int64 = 1): PlaybackQueue =
  PlaybackQueue(selected: -1, random: initRand(seed), randomInit: true)

proc add*(q: var PlaybackQueue, track: Track) =
  let key = track.identity
  if key.len == 0:
    return
  if q.identities.len < q.tracks.len:
    for existing in q.tracks:
      let ek = existing.identity
      if ek.len > 0:
        q.identities.incl(ek)
  if key in q.identities:
    return
  q.identities.incl(key)
  q.tracks.add track

proc add*(q: var PlaybackQueue, path: string) =
  q.add(localTrack(path))

proc select*(q: var PlaybackQueue, index: int): bool =
  if index < 0 or index >= q.tracks.len: return false
  if q.selected >= 0 and q.selected != index: q.history.add(q.selected)
  q.selected = index
  true

proc nextIndex*(q: var PlaybackQueue, automatic = false): int =
  ## Resolve a candidate; selection commits only after the track opens.
  if q.tracks.len == 0: return -1
  if q.selected < 0: return 0
  if automatic and q.repeatMode == repeatOne: return q.selected
  if q.shuffle and q.tracks.len > 1:
    if not q.randomInit:
      q.random = initRand(1)
      q.randomInit = true
    let candidate = q.random.rand(q.tracks.len - 2)
    return if candidate >= q.selected: candidate + 1 else: candidate
  if q.selected + 1 < q.tracks.len: return q.selected + 1
  if q.repeatMode == repeatAll: return 0
  -1

proc previousIndex*(q: PlaybackQueue): int =
  if q.shuffle and q.history.len > 0: return q.history[^1]
  if q.selected > 0: return q.selected - 1
  if q.repeatMode == repeatAll and q.tracks.len > 0: return q.tracks.high
  -1

proc selectPrevious*(q: var PlaybackQueue, index: int) =
  ## Commit a successfully opened previous track without creating a history loop.
  if index < 0 or index >= q.tracks.len: return
  if q.shuffle and q.history.len > 0 and q.history[^1] == index:
    q.history.setLen(q.history.len - 1)
  q.selected = index

proc restoreSelection*(q: var PlaybackQueue, index: int) =
  ## Restoring a session does not create navigation history.
  q.history.setLen(0)
  q.selected = if index >= 0 and index < q.tracks.len: index else: -1
