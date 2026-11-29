## Shared custom-scheme path normalization, MIME mapping, HTTP Range parsing,
## and safe slice-based disk serving.

import std/[options, os, strutils]

import ./contract

type
  ByteRangeKind* = enum
    brNone
    brValid
    brUnsatisfiable

  ByteRange* = object
    kind*: ByteRangeKind
    first*: int64
    last*: int64

proc normalizeSchemeRelPath*(raw: string,
                             stripUrlSuffix = true): tuple[ok: bool, rel: string] =
  var stripped = raw
  if stripUrlSuffix:
    let endOfPath = stripped.find({'?', '#'})
    if endOfPath >= 0:
      stripped.setLen(endOfPath)
  if '\0' in stripped:
    return (false, "")
  stripped = stripped.replace('\\', '/').strip(chars = {'/'})
  if stripped.len == 0:
    return (true, "index.html")
  var parts: seq[string]
  for part in stripped.split('/'):
    if part.len == 0 or part == ".":
      continue
    if part == "..":
      return (false, "")
    parts.add part
  if parts.len == 0:
    return (true, "index.html")
  (true, parts.join("/"))

proc mimeFor*(ext: string): string =
  case ext.toLowerAscii
  of ".html", ".htm": "text/html"
  of ".css": "text/css"
  of ".js", ".mjs": "text/javascript"
  of ".json", ".map": "application/json"
  of ".txt", ".md": "text/plain"
  of ".xml": "application/xml"
  of ".svg": "image/svg+xml"
  of ".png": "image/png"
  of ".jpg", ".jpeg": "image/jpeg"
  of ".gif": "image/gif"
  of ".webp": "image/webp"
  of ".avif": "image/avif"
  of ".ico": "image/x-icon"
  of ".woff": "font/woff"
  of ".woff2": "font/woff2"
  of ".ttf": "font/ttf"
  of ".otf": "font/otf"
  of ".wasm": "application/wasm"
  of ".pdf": "application/pdf"
  of ".mp3": "audio/mpeg"
  of ".wav": "audio/wav"
  of ".ogg", ".oga": "audio/ogg"
  of ".opus": "audio/opus"
  of ".flac": "audio/flac"
  of ".aac": "audio/aac"
  of ".m4a": "audio/mp4"
  of ".mp4", ".m4v": "video/mp4"
  of ".webm": "video/webm"
  of ".ogv": "video/ogg"
  of ".mov": "video/quicktime"
  of ".mkv": "video/x-matroska"
  else: "application/octet-stream"

proc parseRangeOffset(s: string): int64 =
  if s.len == 0:
    return -1
  for ch in s:
    if ch notin {'0' .. '9'}:
      return -1
    let digit = int64(ord(ch) - ord('0'))
    if result > (high(int64) - digit) div 10:
      result = high(int64)
    else:
      result = result * 10 + digit

proc parseHttpByteRange*(rangeHeader: string, totalSize: int64): ByteRange =
  ## Parses an RFC 9110 `Range: bytes=...` header against a resource of
  ## `totalSize` bytes. Unknown range units or multi-part ranges fall back to
  ## `brNone` (serve 200 OK); malformed or out-of-bounds byte ranges return
  ## `brUnsatisfiable` (serve 416 with `Content-Range: bytes */<total>`).
  let trimmed = rangeHeader.strip()
  if trimmed.len == 0:
    return ByteRange(kind: brNone)
  if not trimmed.toLowerAscii().startsWith("bytes="):
    return ByteRange(kind: brNone)
  let spec = trimmed["bytes=".len .. ^1].strip()
  if spec.len == 0:
    return ByteRange(kind: brUnsatisfiable)
  if ',' in spec:
    # Multi-range requests fall back to a full 200 response rather than
    # multipart/byteranges framing.
    return ByteRange(kind: brNone)
  if totalSize <= 0:
    return ByteRange(kind: brUnsatisfiable)
  let dashIdx = spec.find('-')
  if dashIdx < 0 or spec.find('-', dashIdx + 1) >= 0:
    return ByteRange(kind: brUnsatisfiable)
  let left = spec[0 ..< dashIdx].strip()
  let right = spec[dashIdx + 1 .. ^1].strip()
  if left.len == 0:
    let suffixLen = parseRangeOffset(right)
    if suffixLen <= 0:
      return ByteRange(kind: brUnsatisfiable)
    let first = max(0'i64, totalSize - suffixLen)
    return ByteRange(kind: brValid, first: first, last: totalSize - 1)

  let first = parseRangeOffset(left)
  if first < 0 or first >= totalSize:
    return ByteRange(kind: brUnsatisfiable)
  let last = if right.len == 0: totalSize - 1 else: parseRangeOffset(right)
  if last < first:
    return ByteRange(kind: brUnsatisfiable)
  ByteRange(kind: brValid, first: first, last: min(last, totalSize - 1))

proc resourceLength*(resource: PlatformResource): int64 =
  max(resource.contentLength, int64(resource.data.len))

proc rangedResource(mime, rangeHeader, httpMethod: string,
                    total: int64): PlatformResource =
  result.mime = mime
  result.acceptRanges = true
  let range = if httpMethod.toUpperAscii() == "GET":
    parseHttpByteRange(rangeHeader, total)
  else:
    ByteRange(kind: brNone)
  case range.kind
  of brNone:
    result.status = 200
    result.contentLength = total
  of brUnsatisfiable:
    result.status = 416
    result.contentRange = "bytes */" & $total
  of brValid:
    result.status = 206
    result.fileOffset = range.first
    result.contentLength = range.last - range.first + 1
    result.contentRange = "bytes " & $range.first & "-" & $range.last & "/" & $total

proc applyRangeToBuffer*(data, mime: string, rangeHeader: string = "",
                         httpMethod: string = "GET"): PlatformResource =
  result = rangedResource(mime, rangeHeader, httpMethod, int64(data.len))
  if result.contentLength > 0 and httpMethod.toUpperAscii() != "HEAD":
    if result.status == 206:
      let first = int(result.fileOffset)
      result.data = data[first ..< first + int(result.contentLength)]
    else:
      result.data = data

proc serveDiskResource*(diskRoot, rel: string, rangeHeader: string = "",
                        httpMethod: string = "GET"): Option[PlatformResource] =
  if diskRoot.len == 0 or not dirExists(diskRoot):
    return none(PlatformResource)
  try:
    let root = expandFilename(absolutePath(diskRoot))
    var full = root / rel.replace('/', DirSep)
    if dirExists(full):
      full = full / "index.html"
    if not fileExists(full):
      return none(PlatformResource)
    let resolved = expandFilename(full)
    let prefix = if root.endsWith(DirSep): root else: root & DirSep
    if not resolved.startsWith(prefix) or getFileInfo(resolved).kind != pcFile:
      return none(PlatformResource)

    let mime = mimeFor(splitFile(full).ext)
    var resource = rangedResource(mime, rangeHeader, httpMethod, getFileSize(resolved))
    if httpMethod.toUpperAscii() != "HEAD" and resource.contentLength > 0:
      resource.filePath = resolved
    return some(resource)
  except CatchableError:
    return none(PlatformResource)

proc readDiskResource*(resource: PlatformResource): string =
  if resource.contentLength > int64(high(int)):
    raise newException(IOError, "File response exceeds maximum string size")
  var file = open(resource.filePath, fmRead)
  defer: file.close()
  file.setFilePos(resource.fileOffset)
  result = newString(int(resource.contentLength))
  var read = 0
  while read < result.len:
    let count = file.readBuffer(addr result[read], result.len - read)
    if count == 0:
      raise newException(IOError, "File changed while reading byte range")
    read += count

proc diskSchemeHandler*(diskRoot: string): PlatformSchemeHandler =
  let root = if diskRoot.len > 0: absolutePath(diskRoot) else: ""
  result = proc(req: PlatformSchemeRequest): PlatformResource {.gcsafe.} =
    let (ok, rel) = normalizeSchemeRelPath(req.path, stripUrlSuffix = false)
    if ok:
      let hit = serveDiskResource(root, rel, req.rangeHeader, req.httpMethod)
      if hit.isSome:
        return hit.get
    PlatformResource(status: 404, mime: "text/plain", data: "not found")
