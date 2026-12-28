## AppKit `NimiSurfaceView`: native scene drawing, mouse/scroll/key dispatch,
## responder edit commands, and `NSTextInputClient` IME composition.

import std/tables

import ../[contract, firewall]
import ./[drop, objc, types]

var imeHandled = false

template surfaceGuard(body: untyped) =
  ffiFirewall("darwin.surface", body)

proc darwinScrollDeltas*(rawDx, rawDy: float64,
                         precise: bool): tuple[dx, dy: float32] =
  ## Convert AppKit NSEvent scrollingDeltaX/Y into Nimi's top-left DIP scroll
  ## offsets (positive dy scrolls down, positive dx scrolls right).
  ## Non-precise (notched mouse wheel) deltas are line-based: 40 DIPs per line.
  let scale = if precise: 1.0 else: 40.0
  result.dx = float32(-rawDx * scale)
  result.dy = float32(-rawDy * scale)

proc surfaceDraw(self: Id, cmd: SEL, dirty: NSRect) {.cdecl.} =
  surfaceGuard:
    let id = if gState != nil: gState.surfaceToId.getOrDefault(self, 0'u64) else: 0'u64
    if id == 0:
      return
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.drawTarget == nil and h.draw == nil:
      return
    let context = send0(loadClass("NSGraphicsContext"), sel("currentContext"))
    if context == nil:
      return
    let port = send0(context, sel("graphicsPort"))
    let bounds = sendRect(self, sel("bounds"))
    if h.drawTarget != nil:
      let scale = sendDouble(send0(self, sel("window")), sel("backingScaleFactor"))
      h.drawTarget(SurfaceTarget(handle: self, context: port,
                                 scale: max(1'f32, float32(scale))),
                   float32(bounds.w), float32(bounds.h))
    else:
      h.draw(port, float32(bounds.w), float32(bounds.h))

proc surfaceAcceptsFirstResponder(self: Id, cmd: SEL): bool {.cdecl.} =
  ffiFirewallVal("darwin.surface.acceptsFirstResponder", true):
    true

proc surfaceMouseEvent(self: Id, event: Id, kind: int) =
  surfaceGuard:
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
  ffiFirewallVal("darwin.surface.acceptsFirstMouse", true):
    if gState == nil:
      return true
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    id == 0 or not gState.consumeActivationClicks.getOrDefault(id, false)

proc eventModifiers(event: Id): uint32 =
  let flags = sendUInt(event, sel("modifierFlags"))
  if (flags and NSEventModifierFlagShift) != 0: result = result or KeyShift
  if (flags and NSEventModifierFlagControl) != 0: result = result or KeyControl
  if (flags and NSEventModifierFlagOption) != 0: result = result or KeyAlt
  if (flags and NSEventModifierFlagCommand) != 0: result = result or KeyCommand

proc dispatchMouseDown(self: Id, event: Id, button: MouseButton) =
  surfaceGuard:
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
    let clicks = int(sendInt(event, sel("clickCount")))
    let mods = eventModifiers(event)
    if h.mouseDownEx != nil:
      h.mouseDownEx(x, y, clicks, button, mods)
    elif button == mbLeft and h.mouseDown != nil:
      h.mouseDown(x, y, clicks)

proc dispatchMouseUp(self: Id, event: Id, button: MouseButton) =
  surfaceGuard:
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
    let mods = eventModifiers(event)
    if h.mouseUpEx != nil:
      h.mouseUpEx(x, y, button, mods)
    elif button == mbLeft and h.mouseUp != nil:
      h.mouseUp(x, y)

proc surfaceMouseDown(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard: dispatchMouseDown(self, event, mbLeft)

proc surfaceRightMouseDown(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard: dispatchMouseDown(self, event, mbRight)

proc surfaceOtherMouseDown(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard: dispatchMouseDown(self, event, mbMiddle)

proc surfaceMouseUp(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard: dispatchMouseUp(self, event, mbLeft)

proc surfaceRightMouseUp(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard: dispatchMouseUp(self, event, mbRight)

proc surfaceOtherMouseUp(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard: dispatchMouseUp(self, event, mbMiddle)

proc surfaceMouseDragged(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard: surfaceMouseEvent(self, event, 2)

proc surfaceMouseMoved(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard: surfaceMouseEvent(self, event, 2)

proc surfaceMouseExited(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard:
    if gState == nil:
      return
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    if id == 0:
      return
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.mouseLeave != nil:
      h.mouseLeave()

proc surfaceScrollWheel(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard:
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
    let rawDx = sendDouble(event, sel("scrollingDeltaX"))
    let rawDy = sendDouble(event, sel("scrollingDeltaY"))
    let precise = sendBool(event, sel("hasPreciseScrollingDeltas"))
    let (dx, dy) = darwinScrollDeltas(rawDx, rawDy, precise)
    let flags = sendUInt(event, sel("modifierFlags"))
    let shift = (flags and NSEventModifierFlagShift) != 0
    if dx != 0 and h.scrollHorizontal != nil:
      discard h.scrollHorizontal(x, y, dx)
    if dy != 0:
      let handledHoriz = shift and h.scrollHorizontal != nil and
        h.scrollHorizontal(x, y, dy)
      if not handledHoriz and h.scroll != nil:
        h.scroll(x, y, dy)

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
  surfaceGuard:
    imeHandled = true
    when defined(nimiImeDebug): echo "insertText: ", imeString(text)
    let h = self.surfaceHandlerFor()
    if h.insertText != nil:
      h.insertText(imeString(text), toTextRange(range))

proc surfaceSetMarkedText(self: Id, cmd: SEL, text: Id, selected: NSRange,
                          replacement: NSRange) {.cdecl.} =
  surfaceGuard:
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
  surfaceGuard:
    imeHandled = true
    let h = self.surfaceHandlerFor()
    if h.unmarkText != nil:
      h.unmarkText()

proc surfaceHasMarkedText(self: Id, cmd: SEL): bool {.cdecl.} =
  surfaceGuard:
    let h = self.surfaceHandlerFor()
    result = h.hasMarkedText != nil and h.hasMarkedText()

proc surfaceMarkedRange(self: Id, cmd: SEL): NSRange {.cdecl.} =
  result = NSRange(location: high(NSUInteger), length: 0)
  surfaceGuard:
    let h = self.surfaceHandlerFor()
    if h.markedRange != nil:
      result = toNSRange(h.markedRange())

proc surfaceSelectedRange(self: Id, cmd: SEL): NSRange {.cdecl.} =
  result = NSRange(location: 0, length: 0)
  surfaceGuard:
    let h = self.surfaceHandlerFor()
    if h.selectedRange != nil:
      result = toNSRange(h.selectedRange())

proc surfaceValidAttributes(self: Id, cmd: SEL): Id {.cdecl.} =
  ffiFirewallVal("darwin.surface.validAttributes", Id(nil)):
    send0(loadClass("NSArray"), sel("array"))

proc surfaceAttributedSubstring(self: Id, cmd: SEL, range: NSRange,
                                actual: ptr NSRange): Id {.cdecl.} =
  surfaceGuard:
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
  result = NSRect(x: 0, y: 0, w: 1, h: 1)
  surfaceGuard:
    let h = self.surfaceHandlerFor()
    if h.caretRect == nil:
      return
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
  surfaceGuard:
    let h = self.surfaceHandlerFor()
    if h.characterIndexAt == nil:
      return 0
    let bounds = sendRect(self, sel("bounds"))
    let index = h.characterIndexAt(float32(point.x),
                                   float32(bounds.h - point.y))
    result = NSUInteger(max(0, index))

proc mapAppKitCommand(selector: string): EditCommand =
  case selector
  of "moveLeft:", "moveBackward:": ecMoveLeft
  of "moveRight:", "moveForward:": ecMoveRight
  of "moveUp:": ecMoveUp
  of "moveDown:": ecMoveDown
  of "moveLeftAndModifySelection:": ecSelectLeft
  of "moveRightAndModifySelection:": ecSelectRight
  of "moveUpAndModifySelection:": ecSelectUp
  of "moveDownAndModifySelection:": ecSelectDown
  of "moveToBeginningOfLine:", "moveToBeginningOfDocument:",
     "scrollToBeginningOfDocument:": ecMoveHome
  of "moveToEndOfLine:", "moveToEndOfDocument:",
     "scrollToEndOfDocument:": ecMoveEnd
  of "deleteBackward:", "deleteWordBackward:": ecDeleteBackward
  of "deleteForward:", "deleteWordForward:": ecDeleteForward
  of "insertNewline:", "insertParagraphSeparator:": ecInsertNewline
  of "pageUp:", "scrollPageUp:": ecPageUp
  of "pageDown:", "scrollPageDown:": ecPageDown
  of "insertTab:": ecInsertTab
  of "insertBacktab:": ecInsertBacktab
  of "cancelOperation:", "complete:": ecCancel
  of "selectAll:": ecSelectAll
  of "copy:": ecCopy
  of "cut:": ecCut
  of "paste:": ecPaste
  of "undo:": ecUndo
  of "redo:": ecRedo
  else: ecNone

proc surfaceDoCommand(self: Id, cmd: SEL, selector: SEL) {.cdecl.} =
  surfaceGuard:
    when defined(nimiImeDebug): echo "doCommand: ", selName(selector)
    let h = self.surfaceHandlerFor()
    let mapped = mapAppKitCommand(selName(selector))
    imeHandled = mapped != ecNone and h.command != nil and h.command(mapped)

proc surfaceInputContext(self: Id, cmd: SEL): Id {.cdecl.} =
  surfaceGuard:
    when defined(nimiImeDebug): echo "inputContext called"
    if gState == nil:
      return nil
    if gState.inputContexts.hasKey(self):
      return gState.inputContexts[self]
    let cls = loadClass("NSTextInputContext")
    let ctx = sendId1(send0(cls, sel("alloc")),
                      sel("initWithClient:"), self)
    if ctx != nil:
      gState.inputContexts[self] = ctx
    result = ctx

proc surfaceCopy(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  surfaceGuard:
    when defined(nimiClipDebug): echo "surfaceCopy"
    if gState == nil: return
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.copy != nil: h.copy()

proc surfaceCut(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  surfaceGuard:
    if gState == nil: return
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.cut != nil: h.cut()

proc surfacePaste(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  surfaceGuard:
    when defined(nimiClipDebug): echo "surfacePaste"
    if gState == nil: return
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.paste != nil: h.paste()

proc surfaceSelectAll(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  surfaceGuard:
    when defined(nimiClipDebug): echo "surfaceSelectAll"
    if gState == nil: return
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.selectAll != nil: h.selectAll()

proc surfaceUndo(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  surfaceGuard:
    if gState == nil: return
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.undo != nil: h.undo()

proc surfaceRedo(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  surfaceGuard:
    if gState == nil: return
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.redo != nil: h.redo()

proc surfaceKeyDown(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard:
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
    h.keyDown(keyName(code, chars), eventModifiers(event))

proc surfaceKeyUp(self: Id, cmd: SEL, event: Id) {.cdecl.} =
  surfaceGuard:
    if gState == nil:
      return
    let id = gState.surfaceToId.getOrDefault(self, 0'u64)
    if id == 0:
      return
    let h = gState.surfaceHandlers.getOrDefault(id)
    if h.keyUp == nil:
      return
    let chars = goString(send0(event, sel("characters")))
    let code = int(sendUShort(event, sel("keyCode")))
    h.keyUp(keyName(code, chars), eventModifiers(event))

proc surfaceClass*(): Id =
  registerClass("NimiSurfaceView", loadClass("NSView"), [
    ("draggingEntered:", cast[pointer](dropEntered), "Q@:@"),
    ("performDragOperation:", cast[pointer](performDrop), "c@:@"),
    ("drawRect:", cast[pointer](surfaceDraw),
      "v@:{CGRect={CGPoint=dd}{CGSize=dd}}"),
    ("acceptsFirstResponder:", cast[pointer](surfaceAcceptsFirstResponder), "c@:"),
    ("acceptsFirstMouse:", cast[pointer](surfaceAcceptsFirstMouse), "c@:@"),
    ("mouseDown:", cast[pointer](surfaceMouseDown), "v@:@"),
    ("rightMouseDown:", cast[pointer](surfaceRightMouseDown), "v@:@"),
    ("otherMouseDown:", cast[pointer](surfaceOtherMouseDown), "v@:@"),
    ("mouseUp:", cast[pointer](surfaceMouseUp), "v@:@"),
    ("rightMouseUp:", cast[pointer](surfaceRightMouseUp), "v@:@"),
    ("otherMouseUp:", cast[pointer](surfaceOtherMouseUp), "v@:@"),
    ("mouseDragged:", cast[pointer](surfaceMouseDragged), "v@:@"),
    ("mouseMoved:", cast[pointer](surfaceMouseMoved), "v@:@"),
    ("mouseExited:", cast[pointer](surfaceMouseExited), "v@:@"),
    ("scrollWheel:", cast[pointer](surfaceScrollWheel), "v@:@"),
    ("keyDown:", cast[pointer](surfaceKeyDown), "v@:@"),
    ("keyUp:", cast[pointer](surfaceKeyUp), "v@:@"),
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
