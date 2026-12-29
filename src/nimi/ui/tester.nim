## Headless UI driver for tests and screenshots. It wraps the same Engine
## (and RetainedTree for signal-driven views) the window uses, so layout,
## hit testing, painting, and reactive diagnostics are identical.

import std/unicode
import ./context
import ./retained
import ./semantics
import ../reactive
import ../scene/scene
import ../text/range

type
  Tester* = ref object
    engine*: Engine
    view*: proc(c: Context) {.closure.}
    retainedView*: proc() {.closure.}
    retainedTree*: RetainedTree
    width*, height*: float32
    scene*: Scene

proc newTester*(view: proc(c: Context),
                width: float32 = 640, height: float32 = 480): Tester =
  Tester(engine: Engine(), view: view, width: width, height: height)

proc newTester*(view: proc() {.closure.},
                width: float32 = 640, height: float32 = 480): Tester =
  let eng = Engine()
  let tree = newRetainedTree(eng)
  tree.runtime.trackDiagnostics = true
  Tester(engine: eng, retainedView: view, retainedTree: tree,
         width: width, height: height)

proc render*(t: Tester): Scene =
  if t.retainedView != nil:
    if t.retainedTree.renderInPlace(t.retainedView, t.width, t.height):
      t.scene = t.retainedTree.cachedScene
  else:
    t.scene = t.engine.render(t.view, t.width, t.height)
  result = t.scene

proc step*(t: Tester) =
  ## Advance one frame in-place without copying the Scene (zero-copy idle fast path).
  if t.retainedView != nil:
    if t.retainedTree.renderInPlace(t.retainedView, t.width, t.height):
      t.scene = t.retainedTree.cachedScene
  else:
    t.scene = t.engine.render(t.view, t.width, t.height)

proc dispose*(t: Tester) =
  if t.retainedTree != nil:
    t.retainedTree.dispose()

proc frameStats*(t: Tester): FrameStats =
  if t.retainedTree != nil: t.retainedTree.stats else: FrameStats()

proc untrackedReads*(t: Tester): seq[DiagnosticEntry] =
  if t.retainedTree != nil: t.retainedTree.runtime.untrackedReads else: @[]

proc staticEffects*(t: Tester): seq[DiagnosticEntry] =
  if t.retainedTree != nil: t.retainedTree.runtime.staticEffects else: @[]

proc ownedWrites*(t: Tester): seq[DiagnosticEntry] =
  if t.retainedTree != nil: t.retainedTree.runtime.ownedWrites else: @[]

proc nowMs*(t: Tester): int64 =
  if t.retainedTree != nil: t.retainedTree.virtualClockMs else: 0

proc advance*(t: Tester, ms: int64) =
  if t.retainedTree != nil:
    t.retainedTree.virtualClockMs += ms
  discard t.render()

proc click*(t: Tester, key: string): bool =
  if t.engine.hits.len == 0:
    discard t.render()
  result = t.engine.clickKey(key)
  if t.retainedTree != nil:
    t.retainedTree.virtualClockMs += 16
  discard t.render()

proc clickAt*(t: Tester, x, y: float32, clicks: int = 1) =
  if t.engine.hits.len == 0:
    discard t.render()
  t.engine.handleMouseDown(x, y, clicks)
  t.engine.handleMouseUp(x, y)
  if t.retainedTree != nil:
    t.retainedTree.virtualClockMs += 16
  discard t.render()

proc key*(t: Tester, key: string, modifiers: uint32 = 0) =
  t.engine.handleKeyDown(key, modifiers)
  if t.retainedTree != nil:
    t.retainedTree.virtualClockMs += 16
  discard t.render()

proc typeText*(t: Tester, text: string) =
  for ch in text.runes:
    t.engine.handleKeyDown($ch)
  if t.retainedTree != nil:
    t.retainedTree.virtualClockMs += 16
  discard t.render()

proc imeInsertText*(t: Tester, text: string,
                    replacement: TextRange = NoTextRange) =
  t.engine.insertText(text, replacement)
  discard t.render()

proc imeSetMarkedText*(t: Tester, text: string,
                       selected: TextRange = NoTextRange,
                       replacement: TextRange = NoTextRange) =
  t.engine.setMarkedText(text, selected, replacement)
  discard t.render()

proc imeUnmarkText*(t: Tester) =
  t.engine.unmarkText()
  discard t.render()

proc imeMarkedRange*(t: Tester): TextRange =
  t.engine.markedRange()

proc imeSelectedRange*(t: Tester): TextRange =
  t.engine.selectedRange()

proc imeAttributedSubstring*(t: Tester, range: TextRange): string =
  t.engine.attributedSubstring(range)

proc imeTextLength*(t: Tester): int =
  t.engine.textLength()

proc imeCharacterIndexAt*(t: Tester, x, y: float32): int =
  t.engine.characterIndexAt(x, y)

proc scrollAt*(t: Tester, x, y, dy: float32) =
  t.engine.handleScroll(x, y, dy)
  discard t.render()

proc resize*(t: Tester, width, height: float32) =
  t.width = width
  t.height = height

proc setTheme*(t: Tester, theme: Theme) =
  if t.retainedTree != nil:
    t.retainedTree.setTheme(theme)
  else:
    t.engine.setTheme(theme)

proc setDensity*(t: Tester, density: Density) =
  if t.retainedTree != nil:
    t.retainedTree.setDensity(density)
  else:
    t.engine.setDensity(density)

proc setTextScale*(t: Tester, scale: float32) =
  if t.retainedTree != nil:
    t.retainedTree.setTextScale(scale)
  else:
    t.engine.setTextScale(scale)

proc setWindowFocused*(t: Tester, focused: bool) =
  if t.retainedTree != nil:
    t.retainedTree.setWindowFocused(focused)
  else:
    t.engine.setWindowFocused(focused)

proc setReducedMotion*(t: Tester, on: bool) =
  if t.retainedTree != nil:
    t.retainedTree.setReducedMotion(on)
  else:
    t.engine.setReducedMotion(on)

proc texts*(t: Tester): seq[string] =
  for op in t.scene.ops:
    if op.kind == opText:
      result.add op.text

proc hasText*(t: Tester, text: string): bool =
  text in t.texts()

proc semantics*(t: Tester, windowId: uint64 = 0): SemanticTree =
  ## Export the read-only semantic tree for the latest rendered frame.
  if t.retainedTree != nil:
    if not t.retainedTree.hasCachedScene:
      discard t.render()
    return buildSemantics(t.retainedTree, windowId)
  if t.engine.lastRoot == nil:
    discard t.render()
  buildSemantics(t.engine.lastRoot, t.engine.lastOverlays, t.engine, windowId)

proc act*(t: Tester, nodeId, generation: uint32, action: SemanticAction,
          text = "", scrollDy = 0'f32): bool =
  ## Execute a semantic action and advance one frame if accepted.
  if t.retainedTree != nil:
    result = dispatchSemanticAction(t.retainedTree, nodeId, generation,
                                    action, text, scrollDy)
    if result:
      t.retainedTree.virtualClockMs += 16
      discard t.render()
  else:
    result = dispatchSemanticAction(t.engine, nodeId, generation,
                                    action, text, scrollDy)
    if result:
      discard t.render()
