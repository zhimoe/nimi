## A small document model: path, text, dirty state, save/reload, and external
## change detection via the file watcher. UI policy stays in the application;
## this layer owns the file lifecycle.

import std/[locks, os, tables, times, tempfiles]

import ./watch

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
