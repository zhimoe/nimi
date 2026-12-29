import std/[os, unittest, tempfiles]

import nimi/core/document
import nimi/platform/contract

suite "document":
  test "open, edit, save, reload":
    let path = getTempDir() / "nimi_doc_test.txt"
    if fileExists(path): removeFile(path)
    writeFile(path, "hello")
    defer:
      if fileExists(path): removeFile(path)
    let doc = openDocument(path)
    defer: doc.close()
    check doc.text == "hello"
    check not doc.dirty
    doc.setText("hello world")
    check doc.dirty
    check doc.save()
    check not doc.dirty
    check readFile(path) == "hello world"
    doc.setText("draft")
    doc.reload()
    check doc.text == "hello world"
    check not doc.dirty

  test "external conflict detection":
    let path = getTempDir() / "nimi_doc_conflict.txt"
    if fileExists(path): removeFile(path)
    writeFile(path, "v1")
    defer:
      if fileExists(path): removeFile(path)
    let doc = openDocument(path)
    defer: doc.close()
    doc.setText("local draft")
    writeFile(path, "external v2")
    doc.checkExternal()
    check doc.conflict
    check doc.text == "local draft"
    check doc.save()
    check not doc.conflict
    check readFile(path) == "local draft"

  test "new document save":
    let path = getTempDir() / "nimi_doc_new.txt"
    if fileExists(path): removeFile(path)
    defer:
      if fileExists(path): removeFile(path)
    let doc = newDocument()
    defer: doc.close()
    doc.setText("born in memory")
    check doc.save(path)
    check fileExists(path)
    check readFile(path) == "born in memory"

  test "failed save keeps draft and destination intact":
    let directory = createTempDir("nimi-save-test-", "")
    defer: removeDir(directory)
    let doc = newDocument()
    doc.setText("unsaved draft")
    check not doc.save(directory)
    check doc.dirty
    check doc.path == ""
    check dirExists(directory)
    var leftovers = 0
    for entry in walkDir(directory): inc leftovers
    check leftovers == 0

  test "replacement preserves permissions":
    let directory = createTempDir("nimi-save-mode-", "")
    let path = directory / "private.txt"
    defer: removeDir(directory)
    writeFile(path, "old")
    setFilePermissions(path, {fpUserRead, fpUserWrite})
    let expected = getFilePermissions(path)
    when not defined(windows):
      check expected == {fpUserRead, fpUserWrite}
    let doc = openDocument(path)
    defer: doc.close()
    doc.setText("new")
    check doc.save()
    check readFile(path) == "new"
    check getFilePermissions(path) == expected

  test "dropping Document without close() releases watcher under atomicArc":
    let prevBackend = currentBackend
    defer: currentBackend = prevBackend
    var closedCount = 0
    var firedCallback: proc(e: PlatformFileEvent)
    currentBackend = Backend(
      watchFiles: proc(path: string,
                       h: proc(e: PlatformFileEvent)): NativeFileWatcher =
        firedCallback = h
        NativeFileWatcher(
          id: 1,
          close: proc() = inc closedCount))
    let directory = createTempDir("nimi-doc-arc-", "")
    let path = directory / "ephemeral.txt"
    defer: removeDir(directory)
    writeFile(path, "initial")

    proc openAndDrop() =
      let doc = openDocument(path)
      check doc.text == "initial"
      # Intentionally omit doc.close() to verify =destroy breaks the cycle.

    openAndDrop()
    check closedCount == 1
    # A late file event delivered after destruction must safely be ignored.
    if firedCallback != nil:
      firedCallback(PlatformFileEvent(path: path, kind: pfeModified))

  test "autosave interval and crash recovery lifecycle":
    let directory = createTempDir("nimi-doc-recovery-", "")
    let path = directory / "notes.md"
    defer: removeDir(directory)
    writeFile(path, "original content")

    let doc = openDocument(path)
    defer: doc.close()
    doc.setAutosaveInterval(5000)
    check not doc.hasRecovery()
    check isRecoveryFile(doc.recoveryPath())

    # Clean document does not write a recovery file.
    check not doc.tickAutosave(nowMs = 10_000)
    check not doc.hasRecovery()

    # Dirty edit writes recovery once interval elapses.
    doc.setText("unsaved crash draft")
    check doc.tickAutosave(nowMs = 10_000)
    check doc.hasRecovery()
    check doc.readRecovery() == "unsaved crash draft"
    # Before next interval elapses, tickAutosave is a no-op.
    doc.setText("second edit before interval")
    check not doc.tickAutosave(nowMs = 12_000)
    check doc.readRecovery() == "unsaved crash draft"
    # After interval elapses, recovery updates.
    check doc.tickAutosave(nowMs = 15_000)
    check doc.readRecovery() == "second edit before interval"
    doc.close()

    # Simulate restart after crash: original file intact, recovery sidecar present.
    check readFile(path) == "original content"
    check hasRecoveryFor(path)
    let reopened = openDocument(path)
    defer: reopened.close()
    check reopened.text == "original content"
    check reopened.hasRecovery()
    check reopened.recover()
    check reopened.text == "second edit before interval"
    check reopened.dirty

    # Saving clears the recovery file.
    check reopened.save()
    check not reopened.hasRecovery()
    check readFile(path) == "second edit before interval"

    # Reload also clears stale recovery.
    reopened.setText("temp draft")
    check reopened.writeRecovery()
    check reopened.hasRecovery()
    reopened.reload()
    check not reopened.hasRecovery()
    check reopened.text == "second edit before interval"

  test "diskText exposes external version during conflict":
    let directory = createTempDir("nimi-doc-disktext-", "")
    let path = directory / "conflict.txt"
    defer: removeDir(directory)
    writeFile(path, "v1")
    let doc = openDocument(path)
    defer: doc.close()
    doc.setText("local edit")
    writeFile(path, "remote edit")
    doc.checkExternal()
    check doc.conflict
    check doc.text == "local edit"
    check doc.diskText() == "remote edit"
