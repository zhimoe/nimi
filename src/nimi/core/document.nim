## A small document model: path, text, dirty state, save/reload, and external
## change detection via the file watcher. UI policy stays in the application;
## this layer owns the file lifecycle.

import std/[locks, os, strutils, tables, times, tempfiles]

import ./watch

const RecoverySuffix* = ".nimi-recovery"

type
  DocumentObj* = object
    id: uint64
    path*: string
    text*: string
    dirty*: bool
    conflict*: bool
    modifiedAt*: int64
    modifiedNs*: int64
    fileSize*: int64
    autosaveIntervalMs*: int
    lastRecoveryMs*: int64
    lastRecoveryText: string
    recoveryDir*: string
    watcher*: FileWatcher
    changeListeners*: seq[proc(doc: Document) {.closure.}]
    conflictListeners*: seq[proc(doc: Document) {.closure.}]
    saveListeners*: seq[proc(doc: Document) {.closure.}]

  Document* = ref DocumentObj

var
  docLock: Lock
  activeDocuments: Table[uint64, pointer]
  nextDocumentId: uint64

initLock(docLock)

proc `=destroy`(doc: var DocumentObj) =
  if doc.id != 0:
    acquire(docLock)
    activeDocuments.del(doc.id)
    release(docLock)
    doc.id = 0
  if doc.watcher != nil:
    try:
      doc.watcher.close()
    except Exception:
      discard
    doc.watcher = nil
  `=destroy`(doc.path)
  `=destroy`(doc.text)
  `=destroy`(doc.lastRecoveryText)
  `=destroy`(doc.recoveryDir)
  `=destroy`(doc.changeListeners)
  `=destroy`(doc.conflictListeners)
  `=destroy`(doc.saveListeners)

proc stamp(path: string): tuple[modifiedAt, modifiedNs, fileSize: int64] =
  if not fileExists(path):
    return (0'i64, 0'i64, 0'i64)
  let info = getFileInfo(path)
  let sec = info.lastWriteTime.toUnix
  let ns = int64(info.lastWriteTime.nanosecond)
  (sec, sec * 1_000_000_000'i64 + ns, info.size.int64)

proc notifyChanged(doc: Document) =
  for fn in doc.changeListeners:
    fn(doc)

proc notifyConflict(doc: Document) =
  for fn in doc.conflictListeners:
    fn(doc)

proc notifySaved(doc: Document) =
  for fn in doc.saveListeners:
    fn(doc)

proc onChanged*(doc: Document, fn: proc(doc: Document)) =
  doc.changeListeners.add fn

proc onConflict*(doc: Document, fn: proc(doc: Document)) =
  doc.conflictListeners.add fn

proc onSaved*(doc: Document, fn: proc(doc: Document)) =
  doc.saveListeners.add fn

proc isRecoveryFile*(path: string): bool =
  ## True when `path` is a Nimi crash-recovery sidecar or staging file
  ## (recent-document lists should filter these out).
  let name = extractFilename(path)
  name.endsWith(RecoverySuffix) or name.startsWith(".nimi-save-")

proc recoveryPathFor*(path: string, recoveryDir = ""): string =
  if path.len == 0:
    return ""
  let absPath = absolutePath(path)
  let base = extractFilename(absPath)
  let dir = if recoveryDir.len > 0: absolutePath(recoveryDir) else: parentDir(absPath)
  dir / ("." & base & RecoverySuffix)

proc recoveryPath*(doc: Document): string =
  if doc == nil:
    return ""
  recoveryPathFor(doc.path, doc.recoveryDir)

proc hasRecoveryFor*(path: string, recoveryDir = ""): bool =
  let p = recoveryPathFor(path, recoveryDir)
  p.len > 0 and fileExists(p)

proc hasRecovery*(doc: Document): bool =
  if doc == nil:
    return false
  let p = doc.recoveryPath()
  p.len > 0 and fileExists(p)

proc readRecovery*(doc: Document): string =
  let p = doc.recoveryPath()
  if p.len == 0 or not fileExists(p):
    return ""
  readFile(p)

proc clearRecovery*(doc: Document) =
  if doc == nil:
    return
  let p = doc.recoveryPath()
  if p.len > 0 and fileExists(p):
    try: removeFile(p)
    except CatchableError: discard
  doc.lastRecoveryText = ""
  doc.lastRecoveryMs = 0

proc writeRecovery*(doc: Document): bool =
  ## Atomically persist the current dirty text to the crash-recovery sidecar
  ## without touching the target document on disk.
  if doc == nil or not doc.dirty:
    return false
  let target = doc.recoveryPath()
  if target.len == 0:
    return false
  try:
    let dir = parentDir(target)
    createDir(dir)
    let (file, temporary) = createTempFile(".nimi-save-", ".tmp", dir)
    var closed = false
    defer:
      if not closed: file.close()
      if fileExists(temporary): removeFile(temporary)
    file.write(doc.text)
    file.flushFile()
    file.close()
    closed = true
    moveFile(temporary, target)
    doc.lastRecoveryText = doc.text
    result = true
  except CatchableError:
    result = false

proc recover*(doc: Document): bool =
  ## Restore unsaved text from an existing crash-recovery sidecar into memory.
  ## Leaves `doc.dirty = true` until the user explicitly calls `save()`.
  if doc == nil or not doc.hasRecovery():
    return false
  try:
    let recovered = readFile(doc.recoveryPath())
    doc.text = recovered
    doc.dirty = true
    doc.lastRecoveryText = recovered
    doc.notifyChanged()
    result = true
  except CatchableError:
    result = false

proc setAutosaveInterval*(doc: Document, intervalMs: int) =
  if doc != nil:
    doc.autosaveIntervalMs = max(0, intervalMs)

proc tickAutosave*(doc: Document, nowMs: int64 = 0): bool =
  ## Poll-friendly autosave trigger that writes a recovery draft at most once
  ## per `autosaveIntervalMs` when the document has unsaved changes.
  if doc == nil or not doc.dirty or doc.autosaveIntervalMs <= 0:
    return false
  let ts = if nowMs > 0: nowMs else: int64(epochTime() * 1000.0)
  if doc.lastRecoveryMs > 0 and (ts - doc.lastRecoveryMs) < int64(doc.autosaveIntervalMs):
    return false
  if doc.lastRecoveryMs > 0 and doc.text == doc.lastRecoveryText and doc.hasRecovery():
    return false
  if doc.writeRecovery():
    doc.lastRecoveryMs = ts
    return true
  false

proc diskText*(doc: Document): string =
  ## Read the current on-disk contents (useful when `doc.conflict` is true so
  ## callers can inspect both in-memory `doc.text` and disk contents).
  if doc == nil or doc.path.len == 0 or not fileExists(doc.path):
    return ""
  readFile(doc.path)

proc checkExternal*(doc: Document) =
  if doc == nil or doc.path.len == 0:
    return
  if not fileExists(doc.path):
    if (doc.modifiedAt != 0 or doc.fileSize != 0) and not doc.conflict:
      doc.conflict = true
      doc.notifyConflict()
    return
  let s = stamp(doc.path)
  if s.modifiedNs == doc.modifiedNs and s.fileSize == doc.fileSize:
    return
  if doc.dirty:
    if not doc.conflict:
      doc.conflict = true
      doc.notifyConflict()
  else:
    try:
      doc.text = readFile(doc.path)
      doc.modifiedAt = s.modifiedAt
      doc.modifiedNs = s.modifiedNs
      doc.fileSize = s.fileSize
      doc.conflict = false
      doc.notifyChanged()
    except CatchableError:
      doc.conflict = true
      doc.notifyConflict()

proc watchDocument(doc: Document) =
  if doc.path.len == 0:
    return
  acquire(docLock)
  if doc.id == 0:
    inc nextDocumentId
    doc.id = nextDocumentId
  let docId = doc.id
  activeDocuments[docId] = cast[pointer](doc)
  release(docLock)
  let parent = parentDir(doc.path)
  let target = doc.path
  doc.watcher = watch(parent, proc(e: FileEvent) =
    acquire(docLock)
    let raw = activeDocuments.getOrDefault(docId, nil)
    release(docLock)
    if raw == nil:
      return
    let targetDoc {.cursor.} = cast[Document](raw)
    if isRecoveryFile(e.path):
      return
    if e.path == target or e.kind in {feCreated, feRemoved, feRenamed}:
      targetDoc.checkExternal())

proc openDocument*(path: string): Document =
  let doc = Document(path: absolutePath(path))
  let s = stamp(doc.path)
  doc.text = readFile(doc.path)
  doc.modifiedAt = s.modifiedAt
  doc.modifiedNs = s.modifiedNs
  doc.fileSize = s.fileSize
  doc.watchDocument()
  result = doc

proc newDocument*(path: string = ""): Document =
  result = Document(path: if path.len > 0: absolutePath(path) else: "")
  if result.path.len > 0:
    result.watchDocument()

proc setText*(doc: Document, text: string) =
  if doc == nil or doc.text == text:
    return
  doc.text = text
  doc.dirty = true
  doc.notifyChanged()

proc save*(doc: Document, path: string = ""): bool =
  if doc == nil:
    return false
  let target = if path.len > 0: absolutePath(path) else: doc.path
  if target.len == 0:
    return false
  try:
    # Stage beside the destination so replacement stays on the same volume.
    let (file, temporary) = createTempFile(".nimi-save-", ".tmp", parentDir(target))
    var closed = false
    defer:
      if not closed: file.close()
      if fileExists(temporary): removeFile(temporary)
    file.write(doc.text)
    file.flushFile()
    file.close()
    closed = true
    if fileExists(target):
      setFilePermissions(temporary, getFilePermissions(target))
    moveFile(temporary, target)
  except CatchableError:
    return false
  if doc.path != target:
    doc.clearRecovery()
    doc.path = target
    if doc.watcher != nil:
      doc.watcher.close()
      doc.watcher = nil
    doc.watchDocument()
  let s = stamp(target)
  doc.modifiedAt = s.modifiedAt
  doc.modifiedNs = s.modifiedNs
  doc.fileSize = s.fileSize
  doc.dirty = false
  doc.conflict = false
  doc.clearRecovery()
  doc.notifySaved()
  result = true

proc reload*(doc: Document) =
  if doc == nil or doc.path.len == 0 or not fileExists(doc.path):
    return
  doc.text = readFile(doc.path)
  let s = stamp(doc.path)
  doc.modifiedAt = s.modifiedAt
  doc.modifiedNs = s.modifiedNs
  doc.fileSize = s.fileSize
  doc.dirty = false
  doc.conflict = false
  doc.clearRecovery()
  doc.notifyChanged()

proc close*(doc: Document) =
  if doc == nil:
    return
  if doc.id != 0:
    acquire(docLock)
    activeDocuments.del(doc.id)
    release(docLock)
    doc.id = 0
  if doc.watcher != nil:
    doc.watcher.close()
    doc.watcher = nil
