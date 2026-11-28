## AppKit `NimiSurfaceView`: native scene drawing, mouse/scroll/key dispatch,
## responder edit commands, and `NSTextInputClient` IME composition.

import std/tables

import ../contract
import ./[objc, types]

var imeHandled = false

proc surfaceDraw(self: Id, cmd: SEL, dirty: NSRect) {.cdecl.} =
  let id = if gState != nil: gState.surfaceToId.getOrDefault(self, 0'u64) else: 0'u64
  if id == 0:
    return
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.draw == nil:
    return
  let context = send0(loadClass("NSGraphicsContext"), sel("currentContext"))
  if context == nil:
    return
  let port = send0(context, sel("graphicsPort"))
  let bounds = sendRect(self, sel("bounds"))
  h.draw(port, float32(bounds.w), float32(bounds.h))

proc surfaceAcceptsFirstResponder(self: Id, cmd: SEL): bool {.cdecl.} =
  result = true

proc surfaceMouseEvent(self: Id, event: Id, kind: int) =
  if gState == nil:
    return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  if id == 0:
    return
  let h = gState.surfaceHandlers.getOrDefault(id)
  let p = sendPoint(event, sel("locationInWindow"))
  let bounds = sendRect(self, sel("bounds"))
  let x = float32(p.x)
  let y = float32(bounds.h - p.y)
  case kind
  of 0:
    if h.mouseDown != nil: h.mouseDown(x, y, 1)
  of 1:
    if h.mouseUp != nil: h.mouseUp(x, y)
  else:
    if h.mouseMoved != nil: h.mouseMoved(x, y)

proc surfaceAcceptsFirstMouse(self: Id, cmd: SEL, event: Id): bool {.cdecl.} =
  if gState == nil:
    return true
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  result = id == 0 or
    not gState.consumeActivationClicks.getOrDefault(id, false)

proc surfaceMouseDown(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  if gState == nil:
    return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  if id == 0:
    return
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.mouseDown == nil:
    return
  let p = sendPoint(event, sel("locationInWindow"))
  let bounds = sendRect(self, sel("bounds"))
  h.mouseDown(float32(p.x), float32(bounds.h - p.y),
              int(sendInt(event, sel("clickCount"))))

proc surfaceMouseUp(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceMouseEvent(self, event, 1)

proc surfaceMouseDragged(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceMouseEvent(self, event, 2)

proc surfaceMouseMoved(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceMouseEvent(self, event, 2)

proc surfaceScrollWheel(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  if gState == nil:
    return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  if id == 0:
    return
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.scroll == nil:
    return
  let p = sendPoint(event, sel("locationInWindow"))
  let bounds = sendRect(self, sel("bounds"))
  h.scroll(float32(p.x), float32(bounds.h - p.y),
           float32(sendDouble(event, sel("scrollingDeltaY"))))

proc keyName*(keyCode: int, chars: string): string =
  case keyCode
  of 126: "up"
  of 125: "down"
  of 123: "left"
  of 124: "right"
  of 36: "enter"
  of 49: "space"
  of 48: "tab"
  of 53: "escape"
  of 51: "backspace"
  of 117: "delete"
  of 115: "home"
  of 119: "end"
  of 116: "pageup"
  of 121: "pagedown"
  else: chars

proc surfaceHandlerFor(self: Id): SurfaceHandler =
  if gState == nil:
    return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  if id == 0:
    return
  result = gState.surfaceHandlers.getOrDefault(id)

proc imeString(obj: Id): string =
  if obj == nil:
    return ""
  let responds = cast[proc(a: Id, s: SEL, b: SEL): bool {.cdecl.}](msgSend)(
    obj, sel("respondsToSelector:"), sel("string"))
  if responds:
    goString(send0(obj, sel("string")))
  else:
    goString(obj)

proc toTextRange(r: NSRange): TextRange =
  if r.location == high(NSUInteger):
    NoTextRange
  else:
    TextRange(location: int(r.location), length: int(r.length))

proc toNSRange(r: TextRange): NSRange =
  if r.location < 0:
    NSRange(location: high(NSUInteger), length: 0)
  else:
    NSRange(location: NSUInteger(r.location),
            length: NSUInteger(max(0, r.length)))

proc surfaceInsertText(self: Id, cmd: SEL, text: Id,
                       range: NSRange) {.cdecl.} =
  imeHandled = true
  when defined(nimiImeDebug): echo "insertText: ", imeString(text)
  let h = self.surfaceHandlerFor()
  if h.insertText != nil:
    h.insertText(imeString(text), toTextRange(range))

proc surfaceSetMarkedText(self: Id, cmd: SEL, text: Id, selected: NSRange,
                          replacement: NSRange) {.cdecl.} =
  imeHandled = true
  when defined(nimiImeDebug):
    let s = toTextRange(selected)
    let r = toTextRange(replacement)
    echo "setMarkedText: ", imeString(text), " selected=", s.location, "+",
         s.length, " replacement=", r.location, "+", r.length
  let h = self.surfaceHandlerFor()
  if h.setMarkedText != nil:
    h.setMarkedText(imeString(text), toTextRange(selected),
                    toTextRange(replacement))

proc surfaceUnmarkText(self: Id, cmd: SEL) {.cdecl.} =
  imeHandled = true
  let h = self.surfaceHandlerFor()
  if h.unmarkText != nil:
    h.unmarkText()

proc surfaceHasMarkedText(self: Id, cmd: SEL): bool {.cdecl.} =
  let h = self.surfaceHandlerFor()
  result = h.hasMarkedText != nil and h.hasMarkedText()

proc surfaceMarkedRange(self: Id, cmd: SEL): NSRange {.cdecl.} =
  let h = self.surfaceHandlerFor()
  if h.markedRange != nil:
    result = toNSRange(h.markedRange())
  else:
    result = NSRange(location: high(NSUInteger), length: 0)

proc surfaceSelectedRange(self: Id, cmd: SEL): NSRange {.cdecl.} =
  let h = self.surfaceHandlerFor()
  if h.selectedRange != nil:
    result = toNSRange(h.selectedRange())
  else:
    result = NSRange(location: 0, length: 0)

proc surfaceValidAttributes(self: Id, cmd: SEL): Id {.cdecl.} =
  result = send0(loadClass("NSArray"), sel("array"))

proc surfaceAttributedSubstring(self: Id, cmd: SEL, range: NSRange,
                                actual: ptr NSRange): Id {.cdecl.} =
  let h = self.surfaceHandlerFor()
  if range.location == high(NSUInteger) or h.attributedSubstring == nil:
    return nil
  let total = if h.textLength != nil: h.textLength() else: 0
  let start = max(0, min(int(range.location), total))
  let finish = max(start, min(start + int(range.length), total))
  let text = h.attributedSubstring(
    TextRange(location: start, length: finish - start))
  if actual != nil:
    actual[] = NSRange(location: NSUInteger(start),
                       length: NSUInteger(finish - start))
  let attributed = sendId1(
    send0(loadClass("NSAttributedString"), sel("alloc")),
    sel("initWithString:"), nsString(text))
  if attributed != nil:
    autorelease(attributed)
  result = attributed

proc surfaceFirstRect(self: Id, cmd: SEL, range: NSRange,
                      actual: ptr NSRange): NSRect {.cdecl.} =
  let h = self.surfaceHandlerFor()
  if h.caretRect == nil:
    return NSRect(x: 0, y: 0, w: 1, h: 1)
  let r = h.caretRect()
  let bounds = sendRect(self, sel("bounds"))
  let viewRect = NSRect(
    x: CGFloat(r.x),
    y: CGFloat(bounds.h - r.y - r.h),
    w: CGFloat(r.w), h: CGFloat(r.h))
  let win = send0(self, sel("window"))
  var screenRect = viewRect
  if win != nil:
    let windowRect = sendRectId(self, sel("convertRect:toView:"), viewRect, nil)
    screenRect = sendRectRect(win, sel("convertRectToScreen:"), windowRect)
  if actual != nil:
    actual[] = if range.location == high(NSUInteger):
      NSRange(location: 0, length: 0)
    else:
      range
  result = screenRect

proc surfaceCharacterIndex(self: Id, cmd: SEL,
                           point: NSPoint): NSUInteger {.cdecl.} =
  let h = self.surfaceHandlerFor()
  if h.characterIndexAt == nil:
    return 0
  let bounds = sendRect(self, sel("bounds"))
  let index = h.characterIndexAt(float32(point.x),
                                 float32(bounds.h - point.y))
  result = NSUInteger(max(0, index))

proc surfaceDoCommand(self: Id, cmd: SEL, selector: SEL) {.cdecl.} =
  when defined(nimiImeDebug): echo "doCommand: ", selName(selector)
  let h = self.surfaceHandlerFor()
  imeHandled = h.command != nil and h.command(selName(selector))

proc surfaceInputContext(self: Id, cmd: SEL): Id {.cdecl.} =
  when defined(nimiImeDebug): echo "inputContext called"
  if gState == nil:
    return nil
  if gState.inputContexts.hasKey(self):
    return gState.inputContexts[self]
  let cls = loadClass("NSTextInputContext")
  let ctx = sendId1(send0(cls, sel("alloc")),
                    sel("initWithClient:"), self)
  if ctx != nil:
    retain(ctx)
    gState.inputContexts[self] = ctx
  result = ctx

proc surfaceCopy(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  when defined(nimiClipDebug): echo "surfaceCopy"
  if gState == nil: return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.copy != nil: h.copy()

proc surfaceCut(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  if gState == nil: return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.cut != nil: h.cut()

proc surfacePaste(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  when defined(nimiClipDebug): echo "surfacePaste"
  if gState == nil: return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.paste != nil: h.paste()

proc surfaceSelectAll(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  when defined(nimiClipDebug): echo "surfaceSelectAll"
  if gState == nil: return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.selectAll != nil: h.selectAll()

proc surfaceUndo(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  if gState == nil: return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.undo != nil: h.undo()

proc surfaceRedo(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  if gState == nil: return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  let h = gState.surfaceHandlers.getOrDefault(id)
  if h.redo != nil: h.redo()

proc surfaceKeyDown(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  if gState == nil:
    return
  let id = gState.surfaceToId.getOrDefault(self, 0'u64)
  if id == 0:
    return
  let h = gState.surfaceHandlers.getOrDefault(id)
  if gState.imeWindows.getOrDefault(id, false):
    when defined(nimiImeDebug): echo "ime keydown: ", goString(send0(event, sel("characters")))
    let events = sendId1(loadClass("NSArray"), sel("arrayWithObject:"), event)
    if events != nil:
      imeHandled = false
      sendVoidId(self, sel("interpretKeyEvents:"), events)
      if imeHandled:
        return
      when defined(nimiImeDebug): echo "ime fallback"
  if h.keyDown == nil:
    return
  let chars = goString(send0(event, sel("characters")))
  let code = int(sendUShort(event, sel("keyCode")))
  let flags = sendUInt(event, sel("modifierFlags"))
  var mods = 0'u32
  if (flags and NSEventModifierFlagShift) != 0: mods = mods or KeyShift
  if (flags and NSEventModifierFlagControl) != 0: mods = mods or KeyControl
  if (flags and NSEventModifierFlagOption) != 0: mods = mods or KeyAlt
  if (flags and NSEventModifierFlagCommand) != 0: mods = mods or KeyCommand
  h.keyDown(keyName(code, chars), mods)

proc surfaceClass*(): Id =
  registerClass("NimiSurfaceView", loadClass("NSView"), [
    ("drawRect:", cast[pointer](surfaceDraw),
      "v@:{CGRect={CGPoint=dd}{CGSize=dd}}"),
    ("acceptsFirstResponder:", cast[pointer](surfaceAcceptsFirstResponder), "c@:"),
    ("acceptsFirstMouse:", cast[pointer](surfaceAcceptsFirstMouse), "c@:@"),
    ("mouseDown:", cast[pointer](surfaceMouseDown), "v@:@"),
    ("mouseUp:", cast[pointer](surfaceMouseUp), "v@:@"),
    ("mouseDragged:", cast[pointer](surfaceMouseDragged), "v@:@"),
    ("mouseMoved:", cast[pointer](surfaceMouseMoved), "v@:@"),
    ("scrollWheel:", cast[pointer](surfaceScrollWheel), "v@:@"),
    ("keyDown:", cast[pointer](surfaceKeyDown), "v@:@"),
    ("copy:", cast[pointer](surfaceCopy), "v@:@"),
    ("cut:", cast[pointer](surfaceCut), "v@:@"),
    ("paste:", cast[pointer](surfacePaste), "v@:@"),
    ("selectAll:", cast[pointer](surfaceSelectAll), "v@:@"),
    ("undo:", cast[pointer](surfaceUndo), "v@:@"),
    ("redo:", cast[pointer](surfaceRedo), "v@:@"),
    ("insertText:replacementRange:",
      cast[pointer](surfaceInsertText), "v@:@{_NSRange=QQ}"),
    ("setMarkedText:selectedRange:replacementRange:",
      cast[pointer](surfaceSetMarkedText), "v@:@{_NSRange=QQ}{_NSRange=QQ}"),
    ("unmarkText", cast[pointer](surfaceUnmarkText), "v@:"),
    ("hasMarkedText", cast[pointer](surfaceHasMarkedText), "c@:"),
    ("markedRange", cast[pointer](surfaceMarkedRange), "{_NSRange=QQ}@:"),
    ("selectedRange", cast[pointer](surfaceSelectedRange), "{_NSRange=QQ}@:"),
    ("validAttributesForMarkedText",
      cast[pointer](surfaceValidAttributes), "@@:"),
    ("attributedSubstringForProposedRange:actualRange:",
      cast[pointer](surfaceAttributedSubstring),
      "@@:{_NSRange=QQ}^{_NSRange=QQ}"),
    ("firstRectForCharacterRange:actualRange:",
      cast[pointer](surfaceFirstRect),
      "{CGRect={CGPoint=dd}{CGSize=dd}}@:{_NSRange=QQ}^{_NSRange=QQ}"),
    ("characterIndexForPoint:", cast[pointer](surfaceCharacterIndex),
      "Q@:{CGPoint=dd}"),
    ("doCommandBySelector:", cast[pointer](surfaceDoCommand), "v@::"),
    ("inputContext", cast[pointer](surfaceInputContext), "@@:"),
  ])
