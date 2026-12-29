## Adapter binding the native `ui/context` Engine to `core/content`'s Surface contract.

import std/json
import ../core/content
import ../keys
import ../platform/contract
import ../scene/scene
when not defined(nimiCpuOnly):
  import ../render/presenter
when defined(macosx):
  import ../render/cg
elif defined(windows):
  import ../render/gdi
elif defined(linux):
  import ../render/cairo
import ./context
import ./retained
import ./semantics

export content, scene

proc ensureDefaultUiRenderer() =
  if defaultContentRenderer != nil:
    return
  when defined(macosx) or defined(windows) or defined(linux):
    defaultContentRenderer = proc(ctx: pointer, scene: Scene) =
      when not defined(nimiCpuOnly):
        if presentScene(ctx, scene): return
      drawScene(ctx, scene)

type
  UiContent* = ref object of Content
    view*: proc(c: Context) {.closure.}
    retainedView*: proc() {.closure.}
    retainedTree*: RetainedTree
    engine*: Engine

proc asUi(c: Content): UiContent {.inline.} =
  UiContent(c)

template withTreeRuntime(u: UiContent, body: untyped) =
  if u.retainedTree != nil:
    let prevRt = gRuntime
    gRuntime = u.retainedTree.runtime
    try:
      body
    finally:
      gRuntime = prevRt
  else:
    body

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
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.handleMouseDown(x, y, clicks, button, modifiers)

proc handleMouseUp*(content: Content, x, y: float32,
                    button: MouseButton = mbLeft, modifiers: uint32 = 0) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.handleMouseUp(x, y, button, modifiers)

proc handleMouseLeave*(content: Content) =
  asUi(content).engine.handleMouseLeave()

proc cancelInput*(content: Content, composition: bool = true) =
  asUi(content).engine.cancelInput(composition)

proc handleMouseMove*(content: Content, x, y: float32) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.handleMouseMove(x, y)

proc handleScroll*(content: Content, x, y, dy: float32) =
  asUi(content).engine.handleScroll(x, y, dy)

proc handleHorizontalScroll*(content: Content, x, y, dx: float32): bool =
  asUi(content).engine.handleHorizontalScroll(x, y, dx)

proc clickKey*(content: Content, key: string): bool =
  let u = asUi(content)
  withTreeRuntime(u):
    result = u.engine.clickKey(key)

proc handleKeyDown*(content: Content, key: string, modifiers: uint32 = 0) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.handleKeyDown(key, modifiers)

proc handleKeyUp*(content: Content, key: string, modifiers: uint32 = 0) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.handleKeyUp(key, modifiers)

proc copySelection*(content: Content) =
  asUi(content).engine.copySelection()

proc cutSelection*(content: Content) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.cutSelection()

proc paste*(content: Content) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.paste()

proc selectAll*(content: Content) =
  asUi(content).engine.selectAll()

proc undo*(content: Content) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.undo()

proc redo*(content: Content) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.redo()

proc insertText*(content: Content, text: string,
                 replacement: TextRange = NoTextRange) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.insertText(text, replacement)

proc setMarkedText*(content: Content, text: string,
                    selected: TextRange = NoTextRange,
                    replacement: TextRange = NoTextRange) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.setMarkedText(text, selected, replacement)

proc unmarkText*(content: Content) =
  let u = asUi(content)
  withTreeRuntime(u):
    u.engine.unmarkText()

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

proc handleCommand*(content: Content, cmd: EditCommand): bool =
  let eng = asUi(content).engine
  case cmd
  of ecNone: false
  of ecMoveLeft: eng.handleKeyDown("left"); true
  of ecMoveRight: eng.handleKeyDown("right"); true
  of ecMoveUp: eng.handleKeyDown("up"); true
  of ecMoveDown: eng.handleKeyDown("down"); true
  of ecSelectLeft: eng.handleKeyDown("left", KeyShift); true
  of ecSelectRight: eng.handleKeyDown("right", KeyShift); true
  of ecSelectUp: eng.handleKeyDown("up", KeyShift); true
  of ecSelectDown: eng.handleKeyDown("down", KeyShift); true
  of ecMoveHome: eng.handleKeyDown("home"); true
  of ecMoveEnd: eng.handleKeyDown("end"); true
  of ecDeleteBackward: eng.handleKeyDown("backspace"); true
  of ecDeleteForward: eng.handleKeyDown("delete"); true
  of ecInsertNewline: eng.handleKeyDown("enter"); true
  of ecPageUp: eng.handleKeyDown("pageup"); true
  of ecPageDown: eng.handleKeyDown("pagedown"); true
  of ecInsertTab: eng.handleKeyDown("tab"); true
  of ecInsertBacktab: eng.handleKeyDown("tab", KeyShift); true
  of ecCancel: eng.handleKeyDown("escape"); true
  of ecSelectAll: eng.selectAll(); true
  of ecCopy: eng.copySelection(); true
  of ecCut: eng.cutSelection(); true
  of ecPaste: eng.paste(); true
  of ecUndo: eng.undo(); true
  of ecRedo: eng.redo(); true

proc semanticSnapshot*(content: Content, windowId: uint64 = 0): SemanticTree =
  let u = asUi(content)
  if u.retainedTree != nil:
    buildSemantics(u.retainedTree, windowId)
  else:
    buildSemantics(u.engine.lastRoot, u.engine.lastOverlays, u.engine, windowId)

proc dispatchSemanticAction*(content: Content, nodeId, generation: uint32,
                             action: SemanticAction, text = "",
                             scrollDy = 0'f32): bool =
  let u = asUi(content)
  withTreeRuntime(u):
    if u.retainedTree != nil:
      result = dispatchSemanticAction(u.retainedTree, nodeId, generation, action, text, scrollDy)
    else:
      result = dispatchSemanticAction(u.engine, nodeId, generation, action, text, scrollDy)

proc setTheme*(content: Content, theme: Theme) =
  let u = asUi(content)
  if u.retainedTree != nil: u.retainedTree.setTheme(theme)
  else: u.engine.setTheme(theme)

proc setDensity*(content: Content, density: Density) =
  let u = asUi(content)
  if u.retainedTree != nil: u.retainedTree.setDensity(density)
  else: u.engine.setDensity(density)

proc setTextScale*(content: Content, scale: float32) =
  let u = asUi(content)
  if u.retainedTree != nil: u.retainedTree.setTextScale(scale)
  else: u.engine.setTextScale(scale)

proc setWindowFocused*(content: Content, focused: bool) =
  let u = asUi(content)
  if u.retainedTree != nil: u.retainedTree.setWindowFocused(focused)
  else: u.engine.setWindowFocused(focused)

proc setReducedMotion*(content: Content, on: bool) =
  let u = asUi(content)
  if u.retainedTree != nil: u.retainedTree.setReducedMotion(on)
  else: u.engine.setReducedMotion(on)

proc parseSemanticAction(name: string): tuple[ok: bool, action: SemanticAction] =
  case name
  of "click": (true, saClick)
  of "focus": (true, saFocus)
  of "setValue": (true, saSetValue)
  of "scroll": (true, saScroll)
  else: (false, saClick)

proc wireUiContent(u: UiContent): UiContent =
  let uc {.cursor.} = u
  u.attachSurface = proc(windowId: uint64): SurfaceHandler =
    ensureDefaultUiRenderer()
    SurfaceHandler(
      windowId: windowId,
      draw: proc(ctx: pointer, width, height: float32) =
        discard drawContent(uc, ctx, width, height),
      drawTarget: proc(target: SurfaceTarget, width, height: float32) =
        when not defined(nimiCpuOnly):
          withDestination(target.handle, target.context, target.scale):
            discard drawContent(uc, target.context, width, height)
        else:
          discard drawContent(uc, target.context, width, height),
      detach: proc(targetHandle: pointer) =
        when not defined(nimiCpuOnly):
          if targetHandle != nil:
            presenter.detach(targetHandle),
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
      command: proc(cmd: EditCommand): bool = uc.handleCommand(cmd),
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
  u.dispose = proc() =
    if uc.retainedTree != nil:
      uc.retainedTree.dispose()
  u.semanticSnapshotJson = proc(windowId: uint64): string =
    $semanticSnapshot(uc, windowId).toJson()
  u.semanticDispatch = proc(nodeId, gen: uint32, action, text: string,
                            scrollDy: float32): bool =
    let parsed = parseSemanticAction(action)
    if not parsed.ok:
      return false
    result = dispatchSemanticAction(uc, nodeId, gen, parsed.action, text, scrollDy)
  u.commitSeq = proc(): uint64 =
    if uc.retainedTree != nil: uc.retainedTree.commitSeq
    else: uc.engine.frameCounter
  result = u

proc uiView*(view: proc(c: Context)): UiContent =
  ## Legacy immediate-mode view (runs every frame).
  wireUiContent(UiContent(view: view, engine: Engine()))

proc uiView*(view: proc() {.closure.}): UiContent =
  ## Retained signal-driven view (runs once on mount; updates only dirty nodes).
  let eng = Engine()
  let tree = newRetainedTree(eng)
  wireUiContent(UiContent(retainedView: view, retainedTree: tree, engine: eng))
