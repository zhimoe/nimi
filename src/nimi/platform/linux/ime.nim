## GTK3 `GtkIMMulticontext` IME composition, surrounding text, and cursor location.
when not defined(linux):
  {.error: "The Linux IME backend requires Linux".}

import std/unicode

import ../contract
import ./[ffi, state]

proc updateImeCursor*(w: LinuxWindow) =
  if w == nil or w.imeContext == nil or w.closed:
    return
  let surface = w.handler.surface
  if surface.caretRect == nil:
    return
  let caret = surface.caretRect()
  var area = GdkRectangle(x: cint(caret.x), y: cint(caret.y),
                          width: cint(max(1.0'f32, caret.w)),
                          height: cint(max(1.0'f32, caret.h)))
  gtk_im_context_set_cursor_location(w.imeContext, addr area)

proc utf16Prefix(text: string, characters: int): int =
  var seen = 0
  for rune in text.runes:
    if seen >= characters:
      break
    inc seen
    result += (if int(rune) > 0xffff: 2 else: 1)

proc byteOffsetForUtf16(text: string, units: int): int =
  var seen = 0
  for rune in text.runes:
    if seen >= units:
      break
    let code = int(rune)
    seen += (if code > 0xffff: 2 else: 1)
    result += (if code < 0x80: 1 elif code < 0x800: 2
               elif code < 0x10000: 3 else: 4)
  result = min(result, text.len)

proc onImeCommit(context: pointer, text: cstring, data: pointer) {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or text == nil:
    return
  if w.handler.surface.insertText != nil:
    try:
      w.handler.surface.insertText($text, NoTextRange)
    except CatchableError:
      discard
  updateImeCursor(w)

proc onImePreeditChanged(context, data: pointer) {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return
  var text: cstring
  var cursor: cint
  gtk_im_context_get_preedit_string(context, addr text,
                                    cast[ptr pointer](nil), addr cursor)
  if text == nil:
    return
  let preedit = $text
  g_free(cast[pointer](text))
  let surface = w.handler.surface
  if preedit.len == 0:
    if surface.unmarkText != nil:
      try:
        surface.unmarkText()
      except CatchableError:
        discard
  elif surface.setMarkedText != nil:
    try:
      surface.setMarkedText(preedit,
        TextRange(location: utf16Prefix(preedit, int(cursor)), length: 0),
        NoTextRange)
    except CatchableError:
      discard
  updateImeCursor(w)

proc onImePreeditEnd(context, data: pointer) {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return
  if w.handler.surface.unmarkText != nil:
    try:
      w.handler.surface.unmarkText()
    except CatchableError:
      discard

proc onImeRetrieveSurrounding(context, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed:
    return 0
  let surface = w.handler.surface
  if surface.textInputActive != nil and not surface.textInputActive():
    return 0
  if surface.textLength == nil or surface.attributedSubstring == nil:
    return 0
  let length = surface.textLength()
  if length <= 0 or length > 65535:
    return 0
  let text = surface.attributedSubstring(TextRange(location: 0, length: length))
  if text.len == 0:
    return 0
  var caretUnits = length
  if surface.selectedRange != nil:
    caretUnits = max(0, min(surface.selectedRange().location, length))
  let caretBytes = byteOffsetForUtf16(text, caretUnits)
  gtk_im_context_set_surrounding(context, text.cstring, cint(text.len),
                                 cint(caretBytes))
  1

proc onImeDeleteSurrounding(context, offset, nChars: cint,
                            data: pointer): cint {.cdecl.} =
  0

proc onRealize(widget, data: pointer) {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w == nil or w.closed or w.imeContext == nil:
    return
  gtk_im_context_set_client_window(w.imeContext, gtk_widget_get_window(widget))

proc attachLinuxIme*(w: LinuxWindow, drawing: pointer) =
  w.imeContext = gtk_im_multicontext_new()
  if w.imeContext != nil:
    gtk_im_context_set_use_preedit(w.imeContext, 1)
    discard g_signal_connect_data(w.imeContext, "commit".cstring,
      cast[pointer](onImeCommit), cast[pointer](w), nil, 0)
    discard g_signal_connect_data(w.imeContext, "preedit-changed".cstring,
      cast[pointer](onImePreeditChanged), cast[pointer](w), nil, 0)
    discard g_signal_connect_data(w.imeContext, "preedit-end".cstring,
      cast[pointer](onImePreeditEnd), cast[pointer](w), nil, 0)
    discard g_signal_connect_data(w.imeContext,
      "retrieve-surrounding".cstring,
      cast[pointer](onImeRetrieveSurrounding), cast[pointer](w), nil, 0)
    discard g_signal_connect_data(w.imeContext,
      "delete-surrounding".cstring,
      cast[pointer](onImeDeleteSurrounding), cast[pointer](w), nil, 0)
    discard g_signal_connect_data(drawing, "realize".cstring,
      cast[pointer](onRealize), cast[pointer](w), nil, 0)
