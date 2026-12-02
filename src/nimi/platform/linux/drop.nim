## GTK selection-based drag destination.

import std/tables

import ./[clipboard, ffi, state]

proc onDrop(widget, context: pointer, x, y: cint,
            time: cuint, data: pointer): cint {.cdecl.} =
  let target = gtk_drag_dest_find_target(widget, context, nil)
  if target == nil: return 0
  gtk_drag_get_data(widget, context, target, time)
  1

proc onData(widget, context: pointer, x, y: cint, selection: pointer,
            info, time: cuint, data: pointer) {.cdecl.} =
  let w = linuxWindowsById.getOrDefault(uint64(cast[uint](data)))
  var accepted = false
  if w != nil and not w.closed and w.handler.drop != nil:
    let drop = selectionDropData(selection, info == 1)
    if drop.text.len > 0 or drop.files.len > 0 or drop.urls.len > 0:
      try: accepted = w.handler.drop(drop)
      except CatchableError: discard
  gtk_drag_finish(context, cint(accepted), 0, time)

proc connectDrop*(w: LinuxWindow, drawing: pointer) =
  var targets = [
    GtkTargetEntry(target: "text/uri-list", info: 1),
    GtkTargetEntry(target: "UTF8_STRING", info: 2),
    GtkTargetEntry(target: "text/plain;charset=utf-8", info: 2),
    GtkTargetEntry(target: "text/plain", info: 2)]
  gtk_drag_dest_set(drawing, 3, addr targets[0], cint(targets.len), 2) # Motion/highlight, copy.
  discard g_signal_connect_data(drawing, "drag-drop", cast[pointer](onDrop),
                               cast[pointer](w), nil, 0)
  discard g_signal_connect_data(drawing, "drag-data-received", cast[pointer](onData),
                               cast[pointer](w.id), nil, 0)
