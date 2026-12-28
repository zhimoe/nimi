## Subsonic catalog adapter. Credentials stay in memory; authenticated URLs
## are sent to system curl through stdin, never command-line arguments/logs.
import std/[bitops, json, uri, strutils, sysrand, osproc, streams, os, tempfiles]

import nimi/tasks

const
  Md5Shift: array[64, uint32] = [
    7'u32, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
  ]
  Md5K: array[64, uint32] = [
    0xd76aa478'u32, 0xe8c7b756'u32, 0x242070db'u32, 0xc1bdceee'u32,
    0xf57c0faf'u32, 0x4787c62a'u32, 0xa8304613'u32, 0xfd469501'u32,
    0x698098d8'u32, 0x8b44f7af'u32, 0xffff5bb1'u32, 0x895cd7be'u32,
    0x6b901122'u32, 0xfd987193'u32, 0xa679438e'u32, 0x49b40821'u32,
    0xf61e2562'u32, 0xc040b340'u32, 0x265e5a51'u32, 0xe9b6c7aa'u32,
    0xd62f105d'u32, 0x02441453'u32, 0xd8a1e681'u32, 0xe7d3fbc8'u32,
    0x21e1cde6'u32, 0xc33707d6'u32, 0xf4d50d87'u32, 0x455a14ed'u32,
    0xa9e3e905'u32, 0xfcefa3f8'u32, 0x676f02d9'u32, 0x8d2a4c8a'u32,
    0xfffa3942'u32, 0x8771f681'u32, 0x6d9d6122'u32, 0xfde5380c'u32,
    0xa4beea44'u32, 0x4bdecfa9'u32, 0xf6bb4b60'u32, 0xbebfbc70'u32,
    0x289b7ec6'u32, 0xeaa127fa'u32, 0xd4ef3085'u32, 0x04881d05'u32,
    0xd9d4d039'u32, 0xe6db99e5'u32, 0x1fa27cf8'u32, 0xc4ac5665'u32,
    0xf4292244'u32, 0x432aff97'u32, 0xab9423a7'u32, 0xfc93a039'u32,
    0x655b59c3'u32, 0x8f0ccc92'u32, 0xffeff47d'u32, 0x85845dd1'u32,
    0x6fa87e4f'u32, 0xfe2ce6e0'u32, 0xa3014314'u32, 0x4e0811a1'u32,
    0xf7537e82'u32, 0xbd3af235'u32, 0x2ad7d2bb'u32, 0xeb86d391'u32,
  ]

proc md5Hex*(data: string): string {.gcsafe.} =
  ## RFC 1321 MD5 (required by the Subsonic 1.16.1 token authentication spec).
  let bitLen = uint64(data.len) * 8'u64
  let rem = (data.len + 1) mod 64
  let padLen = (if rem <= 56: 56 - rem else: 120 - rem)
  var msg = newSeq[uint8](data.len + 1 + padLen + 8)
  for i in 0 ..< data.len:
    msg[i] = uint8(data[i])
  msg[data.len] = 0x80'u8
  for i in 0 ..< 8:
    msg[msg.len - 8 + i] = uint8((bitLen shr (i * 8)) and 0xff'u64)

  var a0 = 0x67452301'u32
  var b0 = 0xefcdab89'u32
  var c0 = 0x98badcfe'u32
  var d0 = 0x10325476'u32

  var offset = 0
  while offset < msg.len:
    var m: array[16, uint32]
    for i in 0 ..< 16:
      let j = offset + i * 4
      m[i] = uint32(msg[j]) or (uint32(msg[j + 1]) shl 8) or
             (uint32(msg[j + 2]) shl 16) or (uint32(msg[j + 3]) shl 24)
    var a = a0; var b = b0; var c = c0; var d = d0
    for i in 0 ..< 64:
      var f, g: uint32
      if i < 16:
        f = (b and c) or ((not b) and d)
        g = uint32(i)
      elif i < 32:
        f = (d and b) or ((not d) and c)
        g = uint32((5 * i + 1) mod 16)
      elif i < 48:
        f = b xor c xor d
        g = uint32((3 * i + 5) mod 16)
      else:
        f = c xor (b or (not d))
        g = uint32((7 * i) mod 16)
      f = f + a + Md5K[i] + m[g]
      a = d; d = c; c = b
      b = b + rotateLeftBits(f, Md5Shift[i])
    a0 += a; b0 += b; c0 += c; d0 += d
    offset += 64

  const hex = "0123456789abcdef"
  result = newStringOfCap(32)
  for word in [a0, b0, c0, d0]:
    for i in 0 ..< 4:
      let byt = (word shr (i * 8)) and 0xff'u32
      result.add hex[int(byt shr 4)]
      result.add hex[int(byt and 0xf)]

proc sha1Hex*(data: string): string {.gcsafe.} =
  ## FIPS 180-4 SHA-1 uppercase hex digest for stable local cache keys.
  let bitLen = uint64(data.len) * 8'u64
  let rem = (data.len + 1) mod 64
  let padLen = (if rem <= 56: 56 - rem else: 120 - rem)
  var msg = newSeq[uint8](data.len + 1 + padLen + 8)
  for i in 0 ..< data.len:
    msg[i] = uint8(data[i])
  msg[data.len] = 0x80'u8
  for i in 0 ..< 8:
    msg[msg.len - 8 + i] = uint8((bitLen shr ((7 - i) * 8)) and 0xff'u64)

  var h0 = 0x67452301'u32
  var h1 = 0xefcdab89'u32
  var h2 = 0x98badcfe'u32
  var h3 = 0x10325476'u32
  var h4 = 0xc3d2e1f0'u32

  var offset = 0
  while offset < msg.len:
    var w: array[80, uint32]
    for i in 0 ..< 16:
      let j = offset + i * 4
      w[i] = (uint32(msg[j]) shl 24) or (uint32(msg[j + 1]) shl 16) or
             (uint32(msg[j + 2]) shl 8) or uint32(msg[j + 3])
    for i in 16 ..< 80:
      w[i] = rotateLeftBits(w[i - 3] xor w[i - 8] xor w[i - 14] xor w[i - 16], 1)
    var a = h0; var b = h1; var c = h2; var d = h3; var e = h4
    for i in 0 ..< 80:
      var f, k: uint32
      if i < 20:
        f = (b and c) or ((not b) and d); k = 0x5a827999'u32
      elif i < 40:
        f = b xor c xor d; k = 0x6ed9eba1'u32
      elif i < 60:
        f = (b and c) or (b and d) or (c and d); k = 0x8f1bbcdc'u32
      else:
        f = b xor c xor d; k = 0xca62c1d6'u32
      let temp = rotateLeftBits(a, 5) + f + e + k + w[i]
      e = d; d = c; c = rotateLeftBits(b, 30); b = a; a = temp
    h0 += a; h1 += b; h2 += c; h3 += d; h4 += e
    offset += 64

  const hex = "0123456789ABCDEF"
  result = newStringOfCap(40)
  for word in [h0, h1, h2, h3, h4]:
    for i in countdown(3, 0):
      let byt = (word shr (i * 8)) and 0xff'u32
      result.add hex[int(byt shr 4)]
      result.add hex[int(byt and 0xf)]

type
  ServerConfig* = object
    address*, username*, password*: string
  RemoteTrack* = object
    id*, title*, artist*, album*, coverId*: string
    duration*: int

proc endpoint*(config: ServerConfig, methodName: string,
               params: openArray[(string, string)] = []): string =
  var base = parseUri(config.address.strip)
  if base.scheme notin ["http", "https"] or base.hostname.len == 0 or
      base.username.len > 0 or base.password.len > 0 or base.query.len > 0 or
      base.anchor.len > 0 or config.username.len == 0 or config.password.len == 0:
    raise newException(ValueError, "Invalid music server configuration")
  if methodName notin ["ping", "search3", "getAlbumList2", "getAlbum", "stream", "getCoverArt"]:
    raise newException(ValueError, "Unsupported music server operation")
  var salt = ""
  for value in urandom(16): salt.add(toHex(value, 2))
  let token = md5Hex(config.password & salt)
  var query = @[("u", config.username), ("t", token), ("s", salt),
                ("v", "1.16.1"), ("c", "NimiMusic"), ("f", "json")]
  for pair in params:
    if pair[0] in ["u", "t", "s", "p", "v", "c", "f"]:
      raise newException(ValueError, "Reserved authentication parameter")
    query.add(pair)
  base.path = base.path.strip(trailing = true, leading = false, chars = {'/'}) &
    "/rest/" & methodName & ".view"
  base.query = encodeQuery(query)
  result = $base

proc waitCancelable(process: Process, context: TaskContext): bool =
  ## Poll so a cooperative cancellation can terminate curl. Responses are
  ## written to a file, so waiting without draining stdout cannot deadlock.
  while process.running:
    if context.isCancelled():
      process.terminate()
      sleep(50)
      if process.running:
        process.kill()
      return false
    sleep(10)
  true

proc request*(config: ServerConfig, methodName: string,
              params: openArray[(string, string)] = [],
              context: TaskContext = TaskContext()): JsonNode {.gcsafe.} =
  let url = endpoint(config, methodName, params)
  if '\n' in url or '\r' in url: raise newException(ValueError, "Invalid server URL")
  let (responseFile, temporary) = createTempFile(
    ".nimi-response-", ".json", getTempDir())
  responseFile.close()
  defer:
    if fileExists(temporary): removeFile(temporary)
  let process = startProcess("/usr/bin/curl", args = ["-q", "--silent", "--fail",
    "--max-time", "15", "--max-filesize", "8388608",
    "--output", temporary, "--write-out", "%{http_code}", "--config", "-"],
    options = {poStdErrToStdOut})
  defer: process.close()
  process.inputStream.write("url = \"" & url.replace("\\", "\\\\").replace("\"", "\\\"") & "\"\n")
  process.inputStream.close()
  let completed = waitCancelable(process, context)
  let status = process.outputStream.readAll().strip
  let code = process.waitForExit()
  if not completed or context.isCancelled():
    raise newException(IOError, "Music server request cancelled")
  if code != 0 or status != "200":
    raise newException(IOError, "Music server request failed (transport " & $code & ")")
  if not fileExists(temporary):
    raise newException(IOError, "Invalid music server response")
  let body = readFile(temporary)
  if body.len > 8_388_608: raise newException(IOError, "Music server response exceeds limit")
  try:
    result = parseJson(body)["subsonic-response"]
    if result["status"].getStr != "ok":
      # Do not echo untrusted error messages that might contain credentials.
      raise newException(IOError, "Music server rejected request")
  except JsonParsingError, KeyError:
    raise newException(IOError, "Invalid music server response")

proc searchTracks*(config: ServerConfig, query: string, offset = 0,
                   context: TaskContext = TaskContext()): seq[RemoteTrack] =
  let response = request(config, "search3", [("query", query),
    ("songCount", "100"), ("songOffset", $max(0, offset)),
    ("artistCount", "0"), ("albumCount", "0")], context)
  let songs = response{"searchResult3", "song"}
  if songs == nil: return
  if songs.kind != JArray: raise newException(IOError, "Invalid music catalog")
  for song in songs:
    let id = song{"id"}.getStr
    if id.len == 0: continue
    result.add(RemoteTrack(id: id, title: song{"title"}.getStr,
      artist: song{"artist"}.getStr, album: song{"album"}.getStr,
      coverId: song{"coverArt"}.getStr, duration: song{"duration"}.getInt))

proc searchTask*(input: string, context: TaskContext): string {.gcsafe.} =
  let data = parseJson(input)
  let config = ServerConfig(address: data["address"].getStr,
    username: data["username"].getStr, password: data["password"].getStr)
  let tracks = searchTracks(config, data["query"].getStr, context = context)
  result = $(%tracks)

proc protocolError(prefix, kind: string): bool =
  let trimmed = prefix.strip
  if trimmed.startsWith("{"):
    return true
  if kind == "Cover":
    # SVG covers are valid; an XML API error is not.
    result = trimmed.startsWith("<?xml") or trimmed.startsWith("<subsonic") or
      trimmed.startsWith("<error")
  else:
    result = trimmed.startsWith("<")

proc downloadResource(config: ServerConfig, methodName, cacheTag, id,
                      cacheDir, extension, kind: string,
                      maxTimeSec, maxBytes: int, cacheBudget: int64,
                      context: TaskContext): string {.gcsafe.} =
  ## Download one resource atomically. Cache identity includes server/account
  ## and the method tag, never credentials.
  if context.isCancelled(): raise newException(IOError, kind & " download cancelled")
  if id.len == 0: raise newException(ValueError, "Missing " & kind.toLowerAscii & " ID")
  let url = endpoint(config, methodName, [("id", id)])
  createDir(cacheDir)
  let key =
    if cacheTag.len > 0:
      sha1Hex($(%*[config.address, config.username, cacheTag, id]))
    else:
      sha1Hex($(%*[config.address, config.username, id]))
  let target = cacheDir / (key & extension)
  if fileExists(target) and getFileSize(target) > 0: return target
  let (file, temporary) = createTempFile(".download-", ".part", cacheDir)
  file.close()
  defer:
    if fileExists(temporary): removeFile(temporary)
  let process = startProcess("/usr/bin/curl", args = ["-q", "--silent", "--fail",
    "--max-time", $maxTimeSec, "--max-filesize", $maxBytes, "--output", temporary,
    "--write-out", "%{http_code}", "--config", "-"], options = {poStdErrToStdOut})
  defer: process.close()
  if '\n' in url or '\r' in url: raise newException(ValueError, "Invalid server URL")
  process.inputStream.write("url = \"" & url.replace("\\", "\\\\").replace("\"", "\\\"") & "\"\n")
  process.inputStream.close()
  let completed = waitCancelable(process, context)
  let httpStatus = process.outputStream.readAll().strip
  let code = process.waitForExit()
  if not completed or context.isCancelled():
    raise newException(IOError, kind & " download cancelled")
  if code != 0 or httpStatus != "200" or getFileSize(temporary) == 0:
    raise newException(IOError, kind & " download failed")
  if getFileSize(temporary) > maxBytes:
    raise newException(IOError, kind & " download exceeds limit")
  let stream = open(temporary, fmRead)
  var prefix = newString(64)
  prefix.setLen(stream.readChars(prefix))
  stream.close()
  if protocolError(prefix, kind):
    raise newException(IOError, "Music server returned an error instead of " &
                       kind.toLowerAscii)
  var used = getFileSize(temporary)
  for cached in walkFiles(cacheDir / ("*" & extension)):
    used += getFileSize(cached)
  if used > cacheBudget:
    raise newException(IOError, kind &
      " cache is full; remove unused cached files before downloading")
  moveFile(temporary, target)
  result = target

proc downloadTrack*(config: ServerConfig, id, cacheDir: string,
                    cacheBudget: int64 = 1_073_741_824,
                    context: TaskContext = TaskContext()): string {.gcsafe.} =
  ## Download-before-play baseline. Only successful transfers replace the
  ## cache entry; the cache key is unchanged from earlier releases.
  result = downloadResource(config, "stream", "", id, cacheDir, ".audio", "Audio",
    60, 134_217_728, cacheBudget, context)

proc downloadCover*(config: ServerConfig, coverId, cacheDir: string,
                    cacheBudget: int64 = 268_435_456,
                    context: TaskContext = TaskContext()): string {.gcsafe.} =
  ## Cover art is cached separately from audio and bounded to 8 MiB each.
  result = downloadResource(config, "getCoverArt", "getCoverArt", coverId,
    cacheDir, ".cover", "Cover", 30, 8_388_608, cacheBudget, context)

proc downloadTask*(input: string, context: TaskContext): string {.gcsafe.} =
  let data = parseJson(input)
  result = downloadTrack(ServerConfig(address: data["address"].getStr,
    username: data["username"].getStr, password: data["password"].getStr),
    data["id"].getStr, data["cacheDir"].getStr, context = context)

proc coverTask*(input: string, context: TaskContext): string {.gcsafe.} =
  let data = parseJson(input)
  result = downloadCover(ServerConfig(address: data["address"].getStr,
    username: data["username"].getStr, password: data["password"].getStr),
    data["coverId"].getStr, data["cacheDir"].getStr, context = context)
