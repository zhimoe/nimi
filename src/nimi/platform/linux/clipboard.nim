## GTK clipboard: UTF-8 text and text/html via the standard selection.

import std/[strutils, unicode]

import ../[contract, desktopdata]
import ./[ffi, state]

const
  GdkSelectionClipboard = 69
  GtkTargetSameApp = 1'u32

var
  htmlContent = ""
  htmlTargets: ptr GtkTargetEntry
  htmlAtom: pointer
  fileUris: string
  fileTargets = [
    GtkTargetEntry(target: "text/uri-list", info: 0),
    GtkTargetEntry(target: "x-special/gnome-copied-files", info: 1)]

proc selection(): pointer =
  gtk_clipboard_get(cast[pointer](GdkSelectionClipboard))

proc requireClipboard(): pointer =
  if not ffi.gtkLoaded or linuxState == nil or not linuxState.initialized:
    raise newException(ClipboardError,
      "Clipboard requires an initialized GTK backend")
  result = selection()
  if result == nil:
    raise newException(ClipboardError, "GTK clipboard is unavailable")

proc validateText(text: string) =
  if '\0' in text or validateUtf8(text) != -1:
    raise newException(ClipboardError,
      "Clipboard text must be valid UTF-8 without NUL")

proc getHTML(clipboard, data: pointer, info: cuint,
             userData: pointer) {.cdecl.} =
  if data == nil:
    return
  if htmlAtom == nil:
    htmlAtom = gdk_atom_intern("text/html", 0)
  let text = htmlContent
  var bytes: ptr uint8
  if text.len > 0:
    bytes = cast[ptr uint8](text[0].addr)
  discard gtk_selection_data_set(data, htmlAtom, 8, bytes, cint(text.len))

proc clearHTML(clipboard, userData: pointer) {.cdecl.} =
  if htmlTargets != nil:
    g_free(cast[pointer](htmlTargets))
    htmlTargets = nil

proc getFiles(clipboard, selection: pointer, info: cuint, userData: pointer) {.cdecl.} =
  let target = gdk_atom_intern(fileTargets[int(info)].target, 0)
  let value = if info == 0: fileUris else: "copy\n" & fileUris.replace("\r\n", "\n")
  if value.len > 0:
    discard gtk_selection_data_set(selection, target, 8, cast[ptr uint8](unsafeAddr value[0]),
                                   cint(value.len))

proc clearFiles(clipboard, userData: pointer) {.cdecl.} =
  fileUris.setLen(0)

proc selectionDropData*(selection: pointer, uris: bool): DropData =
  if selection == nil: return
  if uris:
    let values = gtk_selection_data_get_uris(selection)
    if values == nil: return
    defer: g_strfreev(values)
    var i = 0
    while values[i] != nil:
      result.addDropUri($values[i])
      inc i
  else:
    let value = gtk_selection_data_get_text(selection)
    if value != nil:
      result.text = $value
      result.addDropUri(result.text)
      g_free(cast[pointer](value))

proc readFiles(): seq[string] =
  let clipboard = requireClipboard()
  let data = gtk_clipboard_wait_for_contents(clipboard, gdk_atom_intern(fileTargets[0].target, 0))
  if data != nil:
    defer: gtk_selection_data_free(data)
    result = selectionDropData(data, true).files
  if result.len == 0:
    let legacy = gtk_clipboard_wait_for_contents(clipboard, gdk_atom_intern(fileTargets[1].target, 0))
    if legacy == nil: return
    defer: gtk_selection_data_free(legacy)
    let length = int(gtk_selection_data_get_length(legacy))
    let bytes = gtk_selection_data_get_data(legacy)
    if length <= 0 or bytes == nil: return
    var text = newString(length)
    copyMem(addr text[0], bytes, length)
    var drop: DropData
    for line in text.splitLines(): drop.addDropUri(line.strip(chars = {'\0'}))
    result = move(drop.files)

proc writeFiles(paths: seq[string]) =
  let clipboard = requireClipboard()
  gtk_clipboard_clear(clipboard)
  if paths.len == 0: return
  for path in paths:
    fileUris.add localFileUri(path) & "\r\n"
  if gtk_clipboard_set_with_data(clipboard, addr fileTargets[0], cuint(fileTargets.len),
      cast[pointer](getFiles), cast[pointer](clearFiles), nil) == 0:
    fileUris.setLen(0)
    raise newException(ClipboardError, "Cannot write files to the GTK clipboard")

proc readImage(): string =
  let image = gtk_clipboard_wait_for_image(requireClipboard())
  if image == nil: return ""
  defer: g_object_unref(image)
  var data: cstring
  var size: csize_t
  if gdk_pixbuf_save_to_buffer(image, addr data, addr size, "png", nil, nil) != 0:
    defer: g_free(cast[pointer](data))
    if size > 0:
      result = newString(int(size))
      copyMem(addr result[0], data, size)

proc writeImage(png: string) =
  let clipboard = requireClipboard()
  let loader = gdk_pixbuf_loader_new_with_type("png", nil)
  if loader == nil:
    raise newException(ClipboardError, "GTK cannot load PNG images")
  defer: g_object_unref(loader)
  let written = gdk_pixbuf_loader_write(loader, unsafeAddr png[0], csize_t(png.len), nil)
  let complete = gdk_pixbuf_loader_close(loader, nil)
  let image = gdk_pixbuf_loader_get_pixbuf(loader)
  if written == 0 or complete == 0 or image == nil:
    raise newException(ClipboardError, "Invalid PNG clipboard image")
  gtk_clipboard_set_image(clipboard, image)

proc readText*(): string =
  let clipboard = requireClipboard()
  let text = gtk_clipboard_wait_for_text(clipboard)
  if text == nil:
    return ""
  defer: g_free(cast[pointer](text))
  $text

proc writeText*(text: string) =
  validateText(text)
  let clipboard = requireClipboard()
  gtk_clipboard_set_text(clipboard, text.cstring, cint(text.len))

proc readHTML*(): string =
  let clipboard = requireClipboard()
  if htmlAtom == nil:
    htmlAtom = gdk_atom_intern("text/html", 0)
  if htmlAtom == nil:
    return ""
  let data = gtk_clipboard_wait_for_contents(clipboard, htmlAtom)
  if data == nil:
    return ""
  defer: gtk_selection_data_free(data)
  let length = int(gtk_selection_data_get_length(data))
  let bytes = gtk_selection_data_get_data(data)
  if length <= 0 or bytes == nil:
    return ""
  result = newString(length)
  copyMem(addr result[0], bytes, length)

proc writeHTML*(html: string) =
  validateText(html)
  let clipboard = requireClipboard()
  if htmlAtom == nil:
    htmlAtom = gdk_atom_intern("text/html", 0)
  htmlContent = html
  # Release any previous ownership first: GTK may invoke the old clear
  # callback synchronously, which frees the target array we are about to use.
  gtk_clipboard_clear(clipboard)
  if htmlTargets == nil:
    htmlTargets = cast[ptr GtkTargetEntry](g_malloc0(csize_t(sizeof(GtkTargetEntry))))
    htmlTargets[] = GtkTargetEntry(target: "text/html".cstring,
                                   flags: GtkTargetSameApp, info: 0)
  if gtk_clipboard_set_with_data(clipboard, htmlTargets, 1,
                                 cast[pointer](getHTML),
                                 cast[pointer](clearHTML), nil) == 0:
    raise newException(ClipboardError, "Cannot own the GTK clipboard")

proc clear*() =
  let clipboard = requireClipboard()
  gtk_clipboard_clear(clipboard)
  htmlContent = ""

proc newLinuxClipboard*(): Clipboard =
  result = Clipboard()
  result.readText = proc(): string = readText()
  result.writeText = proc(text: string) = writeText(text)
  result.readHTML = proc(): string = readHTML()
  result.writeHTML = proc(html: string) = writeHTML(html)
  result.readFiles = proc(): seq[string] = readFiles()
  result.writeFiles = proc(paths: seq[string]) = writeFiles(paths)
  result.readImage = proc(): string = readImage()
  result.writeImage = proc(png: string) = writeImage(png)
  result.clear = proc() = clear()
