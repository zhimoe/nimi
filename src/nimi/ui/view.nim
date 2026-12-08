## Adapter binding the native `ui/context` Engine to `core/content`'s Surface contract.

import ../core/content
import ../keys
import ../platform/contract
import ../scene/scene
import ./context
import ./retained

export content

type
  UiContent* = ref object of Content
    view*: proc(c: Context) {.closure.}
    retainedView*: proc() {.closure.}
    retainedTree*: RetainedTree
    engine*: Engine

proc asUi(c: Content): UiContent {.inline.} =
  UiContent(c)

proc engine*(content: Content): Engine {.inline.} =
  asUi(content).engine

proc view*(content: Content): (proc(c: Context) {.closure.}) {.inline.} =
  asUi(content).view

proc renderContent*(content: Content, width, height: float32): Scene =
  let u = asUi(content)
  if u.retainedView != nil:
    result = u.retainedTree.render(u.retainedView, width, height)
  else:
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
  if u.retainedView != nil:
    discard u.retainedTree.renderInPlace(u.retainedView, width, height)
    renderer(ctx, u.retainedTree.cachedScene)
  else:
    renderer(ctx, u.engine.render(u.view, width, height))
  result = true

proc handleMouseDown*(content: Content, x, y: float32, clicks: int = 1,
                      button: MouseButton = mbLeft, modifiers: uint32 = 0) =
  asUi(content).engine.handleMouseDown(x, y, clicks, button, modifiers)

proc handleMouseUp*(content: Content, x, y: float32,
                    button: MouseButton = mbLeft, modifiers: uint32 = 0) =
  asUi(content).engine.handleMouseUp(x, y, button, modifiers)

proc handleMouseLeave*(content: Content) =
  asUi(content).engine.handleMouseLeave()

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

proc handleKeyUp*(content: Content, key: string, modifiers: uint32 = 0) =
  asUi(content).engine.handleKeyUp(key, modifiers)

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
  of "insertTab:": eng.handleKeyDown("tab"); true
  of "insertBacktab:": eng.handleKeyDown("tab", KeyShift); true
  of "cancelOperation:", "complete:": eng.handleKeyDown("escape"); true
  of "selectAll:": eng.selectAll(); true
  of "copy:": eng.copySelection(); true
  of "cut:": eng.cutSelection(); true
  of "paste:": eng.paste(); true
  of "undo:": eng.undo(); true
  of "redo:": eng.redo(); true
  else: false

proc wireUiContent(u: UiContent): UiContent =
  let uc {.cursor.} = u
  u.attachSurface = proc(windowId: uint64): SurfaceHandler =
    SurfaceHandler(
      windowId: windowId,
      draw: proc(ctx: pointer, width, height: float32) =
        discard drawContent(uc, ctx, width, height),
      mouseDown: proc(x, y: float32, clicks: int) =
        uc.handleMouseDown(x, y, clicks),
      mouseDownEx: proc(x, y: float32, clicks: int, button: MouseButton,
                        modifiers: uint32) =
        uc.handleMouseDown(x, y, clicks, button, modifiers),
      mouseUp: proc(x, y: float32) = uc.handleMouseUp(x, y),
      mouseUpEx: proc(x, y: float32, button: MouseButton, modifiers: uint32) =
        uc.handleMouseUp(x, y, button, modifiers),
      mouseMoved: proc(x, y: float32) = uc.handleMouseMove(x, y),
      mouseLeave: proc() = uc.handleMouseLeave(),
      scroll: proc(x, y, dy: float32) = uc.handleScroll(x, y, dy),
      scrollHorizontal: proc(x, y, dx: float32): bool =
        uc.handleHorizontalScroll(x, y, dx),
      keyDown: proc(key: string, modifiers: uint32) =
        uc.handleKeyDown(key, modifiers),
      keyUp: proc(key: string, modifiers: uint32) =
        uc.handleKeyUp(key, modifiers),
      copy: proc() = uc.copySelection(),
      cut: proc() = uc.cutSelection(),
      paste: proc() = uc.paste(),
      selectAll: proc() = uc.selectAll(),
      cancelInput: proc(composition: bool) = uc.cancelInput(composition),
      undo: proc() = uc.undo(),
      redo: proc() = uc.redo(),
      insertText: proc(text: string, replacement: TextRange) =
        uc.insertText(text, replacement),
      setMarkedText: proc(text: string, selected, replacement: TextRange) =
        uc.setMarkedText(text, selected, replacement),
      unmarkText: proc() = uc.unmarkText(),
      hasMarkedText: proc(): bool = uc.hasMarkedText(),
      textInputActive: proc(): bool = uc.textInputActive(),
      markedRange: proc(): TextRange = uc.markedRange(),
      selectedRange: proc(): TextRange = uc.selectedRange(),
      attributedSubstring: proc(range: TextRange): string =
        uc.attributedSubstring(range),
      textLength: proc(): int = uc.textLength(),
      characterIndexAt: proc(x, y: float32): int =
        uc.characterIndexAt(x, y),
      caretRect: proc(): PlatformRect = uc.caretRect(),
      command: proc(selector: string): bool = uc.handleCommand(selector),
    )
  u.bindWindow = proc(requestFrame: proc(),
                      clipboardRead: proc(): string,
                      clipboardWrite: proc(text: string)) =
    uc.engine.requestFrame = requestFrame
    if clipboardRead != nil:
      uc.engine.clipboardRead = clipboardRead
    if clipboardWrite != nil:
      uc.engine.clipboardWrite = clipboardWrite
  u.bindCursor = proc(setCursor: proc(cursor: CursorShape)) =
    uc.engine.setCursor = setCursor
  result = u

proc uiView*(view: proc(c: Context)): UiContent =
  ## Legacy immediate-mode view (runs every frame).
  wireUiContent(UiContent(view: view, engine: Engine()))

proc uiView*(view: proc() {.closure.}): UiContent =
  ## Retained signal-driven view (runs once on mount; updates only dirty nodes).
  let eng = Engine()
  let tree = newRetainedTree(eng)
  wireUiContent(UiContent(retainedView: view, retainedTree: tree, engine: eng))
