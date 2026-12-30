## Document controller demo: TextArea + save/reload + external change events.
##
##   nim c -r --path:src examples/document-native/main.nim
##   NIMI_SMOKE=document nim c -r --path:src examples/document-native/main.nim

import std/[os, strutils]

import nimi
import nimi/ui

type
  State = ref object
    doc: Document
    message: string
    win: Window

let path = getEnv("NIMI_DOC_PATH",
                  getTempDir() / "nimi-document-demo.txt")
let doc = if fileExists(path): openDocument(path) else: newDocument(path)
if not fileExists(path):
  doc.text = "# Nimi document\n\nDrop a .nimidoc file here, or edit and save this document."

let state = State(doc: doc, message: "ready")

proc saveDoc(s: State) =
  if s.doc.save():
    s.message = "saved " & s.doc.path
  else:
    s.message = "save failed"
  if s.win != nil: s.win.invalidate()

proc reloadDoc(s: State) =
  s.doc.reload()
  s.message = "reloaded"
  if s.win != nil: s.win.invalidate()

proc watchChanges(s: State) =
  s.doc.onChanged(proc(d: Document) =
    s.message = "external change detected"
    if s.win != nil: s.win.invalidate())
  s.doc.onConflict(proc(d: Document) =
    s.message = "external change conflicts with unsaved edit"
    if s.win != nil: s.win.invalidate())

proc openPath(s: State, path: string): bool =
  if not fileExists(path): return false
  if s.doc.dirty and not dialog.confirm("Discard changes?",
      "Opening another document discards your unsaved edits."):
    return false
  try:
    let next = openDocument(path)
    s.doc.close()
    s.doc = next
    s.watchChanges()
    s.message = "opened " & path.lastPathPart
    if s.win != nil:
      s.win.setTitle("Nimi Document · " & path.lastPathPart)
      s.win.invalidate()
    result = true
  except CatchableError as error:
    s.message = error.msg
    if s.win != nil: s.win.invalidate()

proc openPaths(s: State, paths: seq[string]): bool =
  for path in paths:
    if path.toLowerAscii.endsWith(".nimidoc") and s.openPath(path):
      return true

proc view(s: State, c: Context) =
  let muted = rgb(0.55, 0.55, 0.60)
  let accent = rgb(0.88, 0.48, 0.33)
  column(c).fill().padding(20, 20).gap(10).children(c, proc() =
    text(c, "Document").fontSize(26).bold()
    text(c, s.doc.path).fontSize(11).color(muted)
    textArea(c, s.doc.text, proc(t: string) =
      s.doc.setText(t)
      s.message = if s.doc.dirty: "unsaved" else: "saved"
      if s.win != nil: s.win.invalidate(),
      key = "body", height = 260)
    row(c).gap(8).children(c, proc() =
      button(c, "Open…", proc() =
        discard s.openPaths(dialog.open("Open a Nimi document", filters = @["nimidoc"])),
        key = "open")
      button(c, "Save", proc() = saveDoc(s), key = "save")
      button(c, "Reload", proc() = reloadDoc(s), key = "reload")
    )
    text(c, s.message).fontSize(12).color(
      if s.doc.conflict: accent else: muted)
  )

let content = uiView(proc(c: Context) = view(state, c))

app.name = "Nimi Document"
app.identifier = "com.example.nimi-document"
app.version = "0.1.0"
app.onOpenFiles(proc(paths: seq[string]) =
  if state.openPaths(paths) and getEnv("NIMI_SMOKE") == "install":
    app.reportFirstPaint("document_opened " & state.doc.path.lastPathPart)
    discard postMain(proc() = app.quit()))

when not defined(linux):
  if not app.requestSingleInstanceLock():
    quit(0)

app.whenReady(proc() =
  let w = newWindow(WindowOptions(
    title: "Nimi Document",
    width: 720,
    height: 560,
    content: content,
    ime: true,
    onDrop: proc(data: DropData): bool = state.openPaths(data.files)
  ))
  state.win = w
  state.watchChanges()
  w.onClosed(proc() = state.doc.close())
  w.invalidate()
  if getEnv("NIMI_SMOKE") in ["1", "document"]:
    state.doc.setText("# Smoke\n\nline two")
    echo "document saved: ", state.doc.save()
    echo "document text: ", state.doc.text.replace("\n", " / ")
    echo "dirty: ", state.doc.dirty, " conflict: ", state.doc.conflict
    app.quit()
)

app.run()
