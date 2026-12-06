## Static & virtual-filesystem (VFS) asset server used by custom WebView schemes
## (`nimi://app/...`) across macOS, Windows, and Linux.
##
## Supports:
## - Disk directory roots with path-traversal protection (`newFileServer`)
## - Zero-extraction compile-time embedded VFS (`embedAssets` + `newMemoryFileServer`)
## - Thread-safe runtime multi-mount prefixes (`mount` / `mountMemory`, e.g. `/blobs`)
## - HTTP `Range` requests (`206 Partial Content`, `416 Range Not Satisfiable`,
##   `Content-Range`, `Accept-Ranges: bytes`, slice-only disk reads for large media)
## - Optional SPA fallback (`spaFallback = true`) and custom route handlers

import std/[locks, macros, options, os, strutils, tables]

import ../platform/[contract, scheme]

export options
export scheme.mimeFor, scheme.ByteRangeKind, scheme.ByteRange, scheme.parseHttpByteRange

type
  VirtualFile* = tuple[path: string, data: string]

  FileResult* = object
    data*: string
    mime*: string
    status*: int
    contentLength*: int64
    contentRange*: string
    acceptRanges*: bool

  MountEntry = ref object
    prefix: string
    diskRoot: string
    memoryFiles: Table[string, string]
    isMemory: bool

  MountSnapshot = ref object
    entries: seq[MountEntry]

  CustomRouteHandler* = proc(requestPath: string): Option[FileResult] {.closure, gcsafe.}

  FileServer* = ref object
    root*: string
    scheme*: string
    spaFallback*: bool
    lock: Lock
    memoryRoot: Table[string, string]
    hasMemoryRoot: bool
    mounts: MountSnapshot
    customHandler: CustomRouteHandler

const reservedSchemes = ["http", "https", "file", "about", "data", "blob",
                         "javascript", "ws", "wss", "ftp", "mailto", "tel"]

proc sanitizeScheme*(scheme: string): string =
  result = scheme.toLowerAscii()
  if result.len == 0 or
      not result.allCharsInSet({'a'..'z', '0'..'9', '+', '-', '.'}) or
      result in reservedSchemes:
    result = "nimi"

proc normalizePrefix(prefix: string): string =
  var parts: seq[string]
  for seg in prefix.replace('\\', '/').split('/'):
    if seg.len == 0 or seg == "." or seg == "..":
      continue
    parts.add seg
  parts.join("/")

proc notFound*(): FileResult =
  FileResult(data: "not found", mime: "text/plain", status: 404)

proc toFileResult(r: PlatformResource): FileResult =
  FileResult(
    data: r.data,
    mime: r.mime,
    status: r.status,
    contentLength: r.resourceLength(),
    contentRange: r.contentRange,
    acceptRanges: r.acceptRanges)

proc newFileServer*(root: string, scheme: string = "nimi",
                    spaFallback: bool = false): FileServer =
  result = FileServer(
    root: if root.len > 0: absolutePath(root) else: "",
    scheme: sanitizeScheme(scheme),
    spaFallback: spaFallback)
  initLock(result.lock)

proc newMemoryFileServer*(files: openArray[VirtualFile],
                          scheme: string = "nimi",
                          spaFallback: bool = false): FileServer =
  ## Serve compile-time embedded or in-memory assets directly without extracting
  ## temporary files to disk.
  result = FileServer(
    root: "",
    scheme: sanitizeScheme(scheme),
    spaFallback: spaFallback,
    hasMemoryRoot: true)
  initLock(result.lock)
  for (rawPath, content) in files:
    let (ok, norm) = normalizeSchemeRelPath(rawPath)
    if ok and norm.len > 0:
      result.memoryRoot[norm] = content

proc replaceOrAppendMount(fs: FileServer, entry: MountEntry) =
  ## Copy-on-write snapshot update so request handlers only copy one ref pointer
  ## under `fs.lock` instead of deep-copying in-memory VFS tables on every read.
  var nextEntries: seq[MountEntry]
  var replaced = false
  if fs.mounts != nil:
    nextEntries = newSeqOfCap[MountEntry](fs.mounts.entries.len + 1)
    for existing in fs.mounts.entries:
      if existing.prefix == entry.prefix:
        nextEntries.add entry
        replaced = true
      else:
        nextEntries.add existing
  if not replaced:
    nextEntries.add entry
  fs.mounts = MountSnapshot(entries: nextEntries)

proc mount*(fs: FileServer, prefix: string, diskRoot: string) =
  ## Dynamically mount an additional disk directory at `prefix` (e.g. `"/blobs"`).
  ## Safe to call at runtime before or after window creation.
  if fs == nil or diskRoot.len == 0:
    return
  let cleanPrefix = normalizePrefix(prefix)
  let absRoot = absolutePath(diskRoot)
  let entry = MountEntry(prefix: cleanPrefix, diskRoot: absRoot)
  acquire(fs.lock)
  try:
    fs.replaceOrAppendMount(entry)
  finally:
    release(fs.lock)

proc mountMemory*(fs: FileServer, prefix: string,
                  files: openArray[VirtualFile]) =
  ## Mount an in-memory file map under `prefix`.
  if fs == nil:
    return
  let cleanPrefix = normalizePrefix(prefix)
  var table = initTable[string, string]()
  for (rawPath, content) in files:
    let (ok, norm) = normalizeSchemeRelPath(rawPath)
    if ok and norm.len > 0:
      table[norm] = content
  let entry = MountEntry(prefix: cleanPrefix, memoryFiles: move(table), isMemory: true)
  acquire(fs.lock)
  try:
    fs.replaceOrAppendMount(entry)
  finally:
    release(fs.lock)

proc setCustomHandler*(fs: FileServer, handler: CustomRouteHandler) =
  if fs == nil:
    return
  acquire(fs.lock)
  fs.customHandler = handler
  release(fs.lock)

proc serveFromMemory(mem: Table[string, string], rel, rangeHeader,
                     httpMethod: string): Option[PlatformResource] =
  if mem.hasKey(rel):
    return some(applyRangeToBuffer(
      mem[rel], mimeFor(splitFile(rel).ext), rangeHeader, httpMethod))
  let asIndex = rel & "/index.html"
  if mem.hasKey(asIndex):
    return some(applyRangeToBuffer(
      mem[asIndex], "text/html", rangeHeader, httpMethod))
  none(PlatformResource)

proc serveResource*(fs: FileServer, requestPath: string, rangeHeader: string = "",
                    httpMethod: string = "GET",
                    stripUrlSuffix = false): PlatformResource =
  let missing = PlatformResource(status: 404, mime: "text/plain", data: "not found")
  if fs == nil:
    return missing
  let (ok, rel) = normalizeSchemeRelPath(requestPath, stripUrlSuffix)
  if not ok:
    return missing

  var handler: CustomRouteHandler
  var mountsSnapshot: MountSnapshot
  acquire(fs.lock)
  handler = fs.customHandler
  mountsSnapshot = fs.mounts
  release(fs.lock)

  if handler != nil:
    let custom = handler("/" & rel)
    if custom.isSome:
      let res = custom.get
      if res.status == 200 and res.contentRange.len == 0 and
          (rangeHeader.len > 0 or httpMethod.toUpperAscii() == "HEAD"):
        return applyRangeToBuffer(res.data, res.mime, rangeHeader, httpMethod)
      return PlatformResource(status: res.status, mime: res.mime, data: res.data,
        contentLength: res.contentLength, contentRange: res.contentRange,
        acceptRanges: res.acceptRanges)

  # 1. Check mounted sub-prefixes (longest prefix match wins).
  if mountsSnapshot != nil and mountsSnapshot.entries.len > 0:
    var bestIdx = -1
    var bestLen = -1
    for i, m in mountsSnapshot.entries:
      if m.prefix.len == 0:
        if bestLen < 0:
          bestIdx = i
          bestLen = 0
      elif rel == m.prefix or rel.startsWith(m.prefix & "/"):
        if m.prefix.len > bestLen:
          bestIdx = i
          bestLen = m.prefix.len
    if bestIdx >= 0:
      let m = mountsSnapshot.entries[bestIdx]
      let subRel =
        if m.prefix.len == 0: rel
        elif rel.len == m.prefix.len: "index.html"
        else: rel[m.prefix.len + 1 .. ^1]
      if m.isMemory:
        let hit = serveFromMemory(m.memoryFiles, subRel, rangeHeader, httpMethod)
        if hit.isSome:
          return hit.get
      else:
        let hit = serveDiskResource(m.diskRoot, subRel, rangeHeader, httpMethod)
        if hit.isSome:
          return hit.get

  # 2. Check primary in-memory VFS root (immutable after construction).
  if fs.hasMemoryRoot:
    let hit = serveFromMemory(fs.memoryRoot, rel, rangeHeader, httpMethod)
    if hit.isSome:
      return hit.get

  # 3. Check primary disk root.
  if fs.root.len > 0:
    let hit = serveDiskResource(fs.root, rel, rangeHeader, httpMethod)
    if hit.isSome:
      return hit.get

  # 4. Optional SPA history fallback for extensionless client routes.
  if fs.spaFallback and splitFile(rel).ext.len == 0:
    if fs.hasMemoryRoot:
      let hit = serveFromMemory(fs.memoryRoot, "index.html", rangeHeader, httpMethod)
      if hit.isSome:
        return hit.get
    if fs.root.len > 0:
      let hit = serveDiskResource(fs.root, "index.html", rangeHeader, httpMethod)
      if hit.isSome:
        return hit.get

  missing

proc serve*(fs: FileServer, requestPath: string, rangeHeader: string = "",
            httpMethod: string = "GET"): FileResult =
  let resource = fs.serveResource(requestPath, rangeHeader, httpMethod,
                                  stripUrlSuffix = true)
  result = toFileResult(resource)
  if httpMethod.toUpperAscii() == "HEAD":
    result.data = ""
  elif resource.filePath.len > 0:
    try:
      result.data = readDiskResource(resource)
    except IOError, OSError:
      result = notFound()

macro embedAssets*(dirPath: untyped): seq[VirtualFile] =
  ## Compile-time directory walker that embeds an entire frontend build folder
  ## (e.g. `embedAssets("../web/dist")`) into a `seq[VirtualFile]` via `staticRead`.
  if dirPath.kind notin {nnkStrLit, nnkRStrLit, nnkTripleStrLit}:
    error("embedAssets expects a string literal directory path", dirPath)
  # The compiler VM walks the host filesystem, even when DirSep describes a
  # different target. Forward slashes also work with the Windows host APIs.
  let rawDir = dirPath.strVal.replace('\\', '/')
  let callerFile = dirPath.lineInfoObj.filename.replace('\\', '/')
  let slash = callerFile.rfind('/')
  let callerDir = if slash >= 0: callerFile[0 ..< slash] else: "."
  let absolute = rawDir.startsWith("/") or
    (rawDir.len >= 3 and rawDir[1] == ':' and rawDir[2] == '/')
  let resolvedRoot = if absolute: rawDir else: callerDir & "/" & rawDir
  let root = resolvedRoot.strip(leading = false, chars = {'/'}) & "/"
  var entries = newNimNode(nnkBracket)
  if not dirExists(root):
    error("embedAssets: directory does not exist: " & root, dirPath)
  var pending = @[""]
  while pending.len > 0:
    let subdir = pending.pop()
    for kind, name in walkDir(root & subdir, relative = true):
      if name.startsWith("."):
        continue
      let rel = subdir & name
      case kind
      of pcDir:
        pending.add rel & "/"
      of pcFile:
        entries.add newTree(nnkTupleConstr, newLit(rel),
          newCall(bindSym"staticRead", newLit(root & rel)))
      else:
        discard
  result = newTree(nnkPrefix, ident("@"), entries)
