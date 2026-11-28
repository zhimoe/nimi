## Adapter binding the native `ui/context` Engine to `core/content`'s Surface contract.

import ../core/content
import ../keys
import ../platform/contract
import ../scene/scene
import ./context

export content

type
  UiContent* = ref object of Content
    view*: proc(c: Context) {.closure.}
    engine*: Engine

proc asUi(c: Content): UiContent {.inline.} =
  UiContent(c)

proc engine*(content: Content): Engine {.inline.} =
  asUi(content).engine

proc view*(content: Content): (proc(c: Context) {.closure.}) {.inline.} =
  asUi(content).view

proc renderContent*(content: Content, width, height: float32): Scene =
  let u = asUi(content)
  result = u.engine.render(u.view, width, height)

proc drawContent*(content: Content, ctx: pointer, width,
                  height: float32): bool =
  ## Render the content scene through the per-content renderer or the
  ## composition-root default. Returns false when no renderer is installed.
  let renderer =
    if content.renderer != nil: content.renderer
    else: defaultContentRenderer
  if renderer == nil:
    return false
  let u = asUi(content)
  renderer(ctx, u.engine.render(u.view, width, height))
  result = true

proc handleMouseDown*(content: Content, x, y: float32, clicks: int = 1) =
  asUi(content).engine.handleMouseDown(x, y, clicks)

proc handleMouseUp*(content: Content, x, y: float32) =
  asUi(content).engine.handleMouseUp(x, y)

proc cancelInput*(content: Content, composition: bool = true) =
  asUi(content).engine.cancelInput(composition)

proc handleMouseMove*(content: Content, x, y: float32) =
  asUi(content).engine.handleMouseMove(x, y)

proc handleScroll*(content: Content, x, y, dy: float32) =
  asUi(content).engine.handleScroll(x, y, dy)

proc handleHorizontalScroll*(content: Content, x, y, dx: float32): bool =
  asUi(content).engine.handleHorizontalScroll(x, y, dx)

proc clickKey*(content: Content, key: string): bool =
  asUi(content).engine.clickKey(key)

proc handleKeyDown*(content: Content, key: string, modifiers: uint32 = 0) =
  asUi(content).engine.handleKeyDown(key, modifiers)

proc copySelection*(content: Content) =
  asUi(content).engine.copySelection()

proc cutSelection*(content: Content) =
  asUi(content).engine.cutSelection()

proc paste*(content: Content) =
  asUi(content).engine.paste()

proc selectAll*(content: Content) =
  asUi(content).engine.selectAll()

proc undo*(content: Content) =
  asUi(content).engine.undo()

proc redo*(content: Content) =
  asUi(content).engine.redo()

proc insertText*(content: Content, text: string,
                 replacement: TextRange = NoTextRange) =
  asUi(content).engine.insertText(text, replacement)

proc setMarkedText*(content: Content, text: string,
                    selected: TextRange = NoTextRange,
                    replacement: TextRange = NoTextRange) =
  asUi(content).engine.setMarkedText(text, selected, replacement)

proc unmarkText*(content: Content) =
  asUi(content).engine.unmarkText()

proc hasMarkedText*(content: Content): bool =
  asUi(content).engine.hasMarkedText()

proc textInputActive*(content: Content): bool =
  asUi(content).engine.textInputActive()

proc markedRange*(content: Content): TextRange =
  asUi(content).engine.markedRange()

proc selectedRange*(content: Content): TextRange =
  asUi(content).engine.selectedRange()

proc attributedSubstring*(content: Content, range: TextRange): string =
  asUi(content).engine.attributedSubstring(range)

proc textLength*(content: Content): int =
  asUi(content).engine.textLength()

proc characterIndexAt*(content: Content, x, y: float32): int =
  asUi(content).engine.characterIndexAt(x, y)

proc caretRect*(content: Content): PlatformRect =
  let r = asUi(content).engine.caretRect()
  PlatformRect(x: r.x, y: r.y, w: r.w, h: r.h)

proc handleCommand*(content: Content, selector: string): bool =
  let eng = asUi(content).engine
  case selector
  of "moveLeft:", "moveBackward:": eng.handleKeyDown("left"); true
  of "moveRight:", "moveForward:": eng.handleKeyDown("right"); true
  of "moveUp:": eng.handleKeyDown("up"); true
  of "moveDown:": eng.handleKeyDown("down"); true
  of "moveLeftAndModifySelection:": eng.handleKeyDown("left", KeyShift); true
  of "moveRightAndModifySelection:": eng.handleKeyDown("right", KeyShift); true
  of "moveUpAndModifySelection:": eng.handleKeyDown("up", KeyShift); true
  of "moveDownAndModifySelection:": eng.handleKeyDown("down", KeyShift); true
  of "moveToBeginningOfLine:", "moveToBeginningOfDocument:",
     "scrollToBeginningOfDocument:": eng.handleKeyDown("home"); true
  of "moveToEndOfLine:", "moveToEndOfDocument:",
     "scrollToEndOfDocument:": eng.handleKeyDown("end"); true
  of "deleteBackward:", "deleteWordBackward:": eng.handleKeyDown("backspace"); true
  of "deleteForward:", "deleteWordForward:": eng.handleKeyDown("delete"); true
  of "insertNewline:", "insertParagraphSeparator:": eng.handleKeyDown("enter"); true
  of "pageUp:", "scrollPageUp:": eng.handleKeyDown("pageup"); true
  of "pageDown:", "scrollPageDown:": eng.handleKeyDown("pagedown"); true
  of "insertTab:", "insertBacktab:": eng.handleKeyDown("tab"); true
  of "cancelOperation:", "complete:": eng.handleKeyDown("escape"); true
  of "selectAll:": eng.selectAll(); true
  of "copy:": eng.copySelection(); true
  of "cut:": eng.cutSelection(); true
  of "paste:": eng.paste(); true
  of "undo:": eng.undo(); true
  of "redo:": eng.redo(); true
  else: false

proc uiView*(view: proc(c: Context)): UiContent =
  let u = UiContent(view: view, engine: Engine())
  u.attachSurface = proc(windowId: uint64): SurfaceHandler =
    SurfaceHandler(
      windowId: windowId,
      draw: proc(ctx: pointer, width, height: float32) =
        discard drawContent(u, ctx, width, height),
      mouseDown: proc(x, y: float32, clicks: int) =
        u.handleMouseDown(x, y, clicks),
      mouseUp: proc(x, y: float32) = u.handleMouseUp(x, y),
      mouseMoved: proc(x, y: float32) = u.handleMouseMove(x, y),
      scroll: proc(x, y, dy: float32) = u.handleScroll(x, y, dy),
      scrollHorizontal: proc(x, y, dx: float32): bool =
        u.handleHorizontalScroll(x, y, dx),
      keyDown: proc(key: string, modifiers: uint32) =
        u.handleKeyDown(key, modifiers),
      copy: proc() = u.copySelection(),
      cut: proc() = u.cutSelection(),
      paste: proc() = u.paste(),
      selectAll: proc() = u.selectAll(),
      cancelInput: proc(composition: bool) = u.cancelInput(composition),
      undo: proc() = u.undo(),
      redo: proc() = u.redo(),
      insertText: proc(text: string, replacement: TextRange) =
        u.insertText(text, replacement),
      setMarkedText: proc(text: string, selected, replacement: TextRange) =
        u.setMarkedText(text, selected, replacement),
      unmarkText: proc() = u.unmarkText(),
      hasMarkedText: proc(): bool = u.hasMarkedText(),
      textInputActive: proc(): bool = u.textInputActive(),
      markedRange: proc(): TextRange = u.markedRange(),
      selectedRange: proc(): TextRange = u.selectedRange(),
      attributedSubstring: proc(range: TextRange): string =
        u.attributedSubstring(range),
      textLength: proc(): int = u.textLength(),
      characterIndexAt: proc(x, y: float32): int =
        u.characterIndexAt(x, y),
      caretRect: proc(): PlatformRect = u.caretRect(),
      command: proc(selector: string): bool = u.handleCommand(selector),
    )
  u.bindWindow = proc(requestFrame: proc(),
                      clipboardRead: proc(): string,
                      clipboardWrite: proc(text: string)) =
    u.engine.requestFrame = requestFrame
    if clipboardRead != nil:
      u.engine.clipboardRead = clipboardRead
    if clipboardWrite != nil:
      u.engine.clipboardWrite = clipboardWrite
  result = u
