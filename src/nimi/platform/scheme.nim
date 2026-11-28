## Shared custom-scheme path normalization, MIME mapping, and safe disk serving.

import std/[options, os, strutils]

import ./contract

proc normalizeSchemeRelPath*(raw: string): tuple[ok: bool, rel: string] =
  var stripped = raw
  let qIdx = stripped.find('?')
  if qIdx >= 0:
    stripped = stripped[0 ..< qIdx]
  let hIdx = stripped.find('#')
  if hIdx >= 0:
    stripped = stripped[0 ..< hIdx]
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
  else: "application/octet-stream"

proc serveDiskResource*(diskRoot, rel: string): Option[PlatformResource] =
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
    if resolved != root and not resolved.startsWith(root & $DirSep):
      return none(PlatformResource)
    let content = readFile(full)
    return some(PlatformResource(
      data: content,
      mime: mimeFor(splitFile(full).ext),
      status: 200))
  except CatchableError:
    return none(PlatformResource)

proc diskSchemeHandler*(diskRoot: string): PlatformSchemeHandler =
  let root = if diskRoot.len > 0: absolutePath(diskRoot) else: ""
  result = proc(requestPath: string): PlatformResource {.gcsafe.} =
    let (ok, rel) = normalizeSchemeRelPath(requestPath)
    if ok:
      let hit = serveDiskResource(root, rel)
      if hit.isSome:
        return hit.get
    PlatformResource(status: 404, mime: "text/plain", data: "not found")
