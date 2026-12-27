## Retained, fine-grained signal-driven native UI engine.
##
## Unlike immediate-mode views that rebuild the entire widget tree every frame,
## a retained view function (`proc()`) runs ONCE when mounted:
## - Elements live in a flat `seq[RetainedNode]` arena with generational IDs.
## - Signal bindings update only the specific property/node that changed.
## - Dual-half dirty bitmasks (`self` + `subtree`) and `dirtyKid` fast paths
##   prune clean subtrees from layout and painting.
## - Clean subtrees replay their cached `SceneOp` slices directly; completely
##   idle frames return the cached `Scene` in O(1).

import std/tables

import ../reactive
import ../scene/scene
import ../style
import ./[layout, node, paint]

export reactive, style

type
  NodeId* = uint32

const
  NoNode*: NodeId = 0
  DirtyKidMany*: NodeId = high(NodeId)

  # Low 16 bits: self dirty flags
  dfSelfLayout*:    uint32 = 1'u32 shl 0
  dfSelfPaint*:     uint32 = 1'u32 shl 1
  dfSelfStyle*:     uint32 = 1'u32 shl 2
  dfSelfHits*:      uint32 = 1'u32 shl 3
  dfSelfStructure*: uint32 = 1'u32 shl 4
  dfSelfAll*:       uint32 = dfSelfLayout or dfSelfPaint or dfSelfStyle or dfSelfHits or dfSelfStructure

  # High 16 bits: subtree dirty flags
  dfSubLayout*:     uint32 = 1'u32 shl 16
  dfSubPaint*:      uint32 = 1'u32 shl 17
  dfSubStyle*:      uint32 = 1'u32 shl 18
  dfSubHits*:       uint32 = 1'u32 shl 19
  dfSubStructure*:  uint32 = 1'u32 shl 20
  dfSubAll*:        uint32 = dfSubLayout or dfSubPaint or dfSubStyle or dfSubHits or dfSubStructure

type
  RetainedKind* = enum
    rkBox
    rkText
    rkGroup    ## Logical container for Show / For / Dynamic (display: contents)
    rkWidget   ## Interactive widget backed by a persistent live `Node`

  RetainedNode* = object
    parent*, first*, last*, prev*, next*: NodeId
    gen*: uint32
    kind*: RetainedKind
    alive*: bool
    dirty*: uint32
    dirtyKid*: NodeId
    baseStyle*, appStyle*, resolvedStyle*: StyleId
    activeStates*: set[StyleState]
    opStart*, opCount*: int32
    paintedX*, paintedY*: float32
    painted*: bool

  FrameStats* = object
    viewBuilds*: int
    framesRendered*: int
    idleHits*: int
    layoutPasses*: int
    paintPasses*: int
    replayedSubtrees*: int

  RetainedTree* = ref object
    engine*: Engine
    runtime*: ReactiveRuntime
    rootOwner*: Owner
    nodes*: seq[RetainedNode]
    liveNodes*: seq[Node]        ## Persistent `ui/node.Node` side-table by NodeId
    owners*: seq[Owner]          ## Optional per-node owner for cleanup
    freeIds*: seq[NodeId]
    rootId*: NodeId
    overlayIds*: seq[NodeId]
    parentStack*: seq[NodeId]
    styles*: StyleTable
    theme*: Theme
    themeSig*: Signal[Theme]
    sizeSig*: Signal[tuple[w, h: float32]]
    mounted*: bool
    lastWidth*, lastHeight*: float32
    lastHoveredKey*, lastPressedKey*, lastFocusedKey*: string
    lastMarkedText*: string
    lastCaretPos*, lastSelAnchor*: int
    cachedScene*: Scene
    hasCachedScene*: bool
    sceneDirty*: bool
    stats*: FrameStats
    virtualClockMs*: int64
    keySeq*: uint64

  Element* = object of RootObj
    tree*: RetainedTree
    id*: NodeId
    gen*: uint32

  TextInputElement* = object of Element
  ImageElement* = object of Element

var gActiveTree*: RetainedTree

proc currentTree*(): RetainedTree {.inline.} =
  gActiveTree

proc currentEngine*(): Engine {.inline.} =
  if gActiveTree != nil: gActiveTree.engine else: nil

proc isValid*(el: Element): bool {.inline.} =
  el.tree != nil and el.id != NoNode and int(el.id) < el.tree.nodes.len and
    el.tree.nodes[int(el.id)].alive and el.tree.nodes[int(el.id)].gen == el.gen

# --- Arena allocation & tree linking ---------------------------------------

proc newRetainedTree*(engine: Engine = nil, theme: Theme = lightTheme()): RetainedTree =
  let eng = if engine != nil: engine else: Engine()
  let rt = ReactiveRuntime()
  result = RetainedTree(
    engine: eng,
    runtime: rt,
    styles: initStyleTable(),
    theme: theme,
    virtualClockMs: 1_000_000_000'i64,
    sceneDirty: true
  )
  # Index 0 is sentinel NoNode.
  result.nodes.add RetainedNode()
  result.liveNodes.add nil
  result.owners.add nil
  let prevRt = gRuntime
  gRuntime = rt
  try:
    result.themeSig = newSignal(theme, "theme").allowOwnedWrite()
    result.sizeSig = newSignal((0.0'f32, 0.0'f32), "window.size").allowOwnedWrite()
  finally:
    gRuntime = prevRt
  let treeCursor {.cursor.} = result
  rt.onNotify = proc() =
    treeCursor.sceneDirty = true
    if treeCursor.engine != nil:
      treeCursor.engine.notifyFrame()

proc nextAutoKey(t: RetainedTree, prefix: string): string =
  inc t.keySeq
  prefix & "#" & $t.keySeq

proc markDirty*(t: RetainedTree, id: NodeId, flags: uint32) =
  if t == nil or id == NoNode or int(id) >= t.nodes.len:
    return
  t.sceneDirty = true
  t.nodes[int(id)].dirty = t.nodes[int(id)].dirty or flags
  if (flags and dfSelfLayout) != 0 and t.liveNodes[int(id)] != nil:
    t.liveNodes[int(id)].hasMeasured = false

  let subFlags = (flags and 0xFFFF'u32) shl 16
  var cur = id
  var p = t.nodes[int(id)].parent
  while p != NoNode:
    let pn = addr t.nodes[int(p)]
    let prevDirty = pn.dirty
    pn.dirty = pn.dirty or subFlags
    if (flags and dfSelfLayout) != 0:
      if pn.dirtyKid == NoNode:
        pn.dirtyKid = cur
      elif pn.dirtyKid != cur:
        pn.dirtyKid = DirtyKidMany
      if t.liveNodes[int(p)] != nil:
        t.liveNodes[int(p)].hasMeasured = false
    elif prevDirty == pn.dirty:
      break
    cur = p
    p = pn.parent

proc allocNode(t: RetainedTree, kind: RetainedKind, live: Node): NodeId =
  if t.freeIds.len > 0:
    result = t.freeIds.pop()
    let nextGen = t.nodes[int(result)].gen + 1
    t.nodes[int(result)] = RetainedNode(
      gen: nextGen,
      kind: kind,
      alive: true,
      dirty: dfSelfAll
    )
    t.liveNodes[int(result)] = live
    t.owners[int(result)] = nil
  else:
    result = NodeId(t.nodes.len)
    t.nodes.add RetainedNode(
      gen: 1,
      kind: kind,
      alive: true,
      dirty: dfSelfAll
    )
    t.liveNodes.add live
    t.owners.add nil

proc unlinkChild(t: RetainedTree, childId: NodeId) =
  let p = t.nodes[int(childId)].parent
  if p == NoNode:
    return
  let prevId = t.nodes[int(childId)].prev
  let nextId = t.nodes[int(childId)].next
  if prevId != NoNode:
    t.nodes[int(prevId)].next = nextId
  else:
    t.nodes[int(p)].first = nextId
  if nextId != NoNode:
    t.nodes[int(nextId)].prev = prevId
  else:
    t.nodes[int(p)].last = prevId
  t.nodes[int(childId)].parent = NoNode
  t.nodes[int(childId)].prev = NoNode
  t.nodes[int(childId)].next = NoNode
  t.markDirty(p, dfSelfLayout or dfSelfPaint or dfSelfHits or dfSelfStructure)

proc appendChild(t: RetainedTree, parentId, childId: NodeId) =
  if parentId == NoNode or childId == NoNode:
    return
  t.nodes[int(childId)].parent = parentId
  let lastId = t.nodes[int(parentId)].last
  t.nodes[int(childId)].prev = lastId
  t.nodes[int(childId)].next = NoNode
  if lastId != NoNode:
    t.nodes[int(lastId)].next = childId
  else:
    t.nodes[int(parentId)].first = childId
  t.nodes[int(parentId)].last = childId
  t.markDirty(parentId, dfSelfLayout or dfSelfPaint or dfSelfHits or dfSelfStructure)

proc removeSubtree(t: RetainedTree, id: NodeId) =
  if id == NoNode or int(id) >= t.nodes.len or not t.nodes[int(id)].alive:
    return
  var ch = t.nodes[int(id)].first
  while ch != NoNode:
    let nxt = t.nodes[int(ch)].next
    t.removeSubtree(ch)
    ch = nxt
  t.unlinkChild(id)
  if t.owners[int(id)] != nil:
    dispose(t.owners[int(id)])
    t.owners[int(id)] = nil
  t.nodes[int(id)].alive = false
  t.nodes[int(id)].first = NoNode
  t.nodes[int(id)].last = NoNode
  t.liveNodes[int(id)] = nil
  t.freeIds.add id

proc clearChildren(t: RetainedTree, parentId: NodeId) =
  if parentId == NoNode:
    return
  var ch = t.nodes[int(parentId)].first
  while ch != NoNode:
    let nxt = t.nodes[int(ch)].next
    t.removeSubtree(ch)
    ch = nxt
  t.nodes[int(parentId)].first = NoNode
  t.nodes[int(parentId)].last = NoNode
  t.markDirty(parentId, dfSelfLayout or dfSelfPaint or dfSelfHits or dfSelfStructure)

proc attachToCurrentParent(t: RetainedTree, id: NodeId) =
  if t.parentStack.len > 0:
    t.appendChild(t.parentStack[^1], id)
  elif t.rootId == NoNode:
    t.rootId = id

# --- Style syncing to live Node --------------------------------------------

proc syncStyleToLive(t: RetainedTree, id: NodeId) =
  let live = t.liveNodes[int(id)]
  if live == nil:
    return
  let baseSt = t.styles.get(t.nodes[int(id)].baseStyle)
  let appSt = t.styles.get(t.nodes[int(id)].appStyle)
  var merged = baseSt
  # Merge appStyle fields over baseStyle when set.
  if appSt.width > 0: merged.width = appSt.width
  if appSt.height > 0: merged.height = appSt.height
  if appSt.fill: merged.fill = true
  if appSt.fillW: merged.fillW = true
  if appSt.fillH: merged.fillH = true
  if appSt.minW > 0: merged.minW = appSt.minW
  if appSt.maxW > 0: merged.maxW = appSt.maxW
  if appSt.minH > 0: merged.minH = appSt.minH
  if appSt.maxH > 0: merged.maxH = appSt.maxH
  if appSt.grow > 0: merged.grow = appSt.grow
  if appSt.basisSet:
    merged.basis = appSt.basis
    merged.basisSet = true
  if appSt.gap > 0: merged.gap = appSt.gap
  if appSt.padX != 0 or appSt.padY != 0:
    merged.padX = appSt.padX
    merged.padY = appSt.padY
  if appSt.padL != 0 or appSt.padT != 0 or appSt.padR != 0 or appSt.padB != 0:
    merged.padL = appSt.padL
    merged.padT = appSt.padT
    merged.padR = appSt.padR
    merged.padB = appSt.padB
  if appSt.marginL != 0 or appSt.marginT != 0 or appSt.marginR != 0 or appSt.marginB != 0:
    merged.marginL = appSt.marginL
    merged.marginT = appSt.marginT
    merged.marginR = appSt.marginR
    merged.marginB = appSt.marginB
  if appSt.direction != sdUnset: merged.direction = appSt.direction
  if appSt.align != saUnset: merged.align = appSt.align
  if appSt.justify != sjUnset: merged.justify = appSt.justify
  if appSt.alignSelf != saUnset: merged.alignSelf = appSt.alignSelf
  if appSt.center: merged.center = true
  if appSt.clip: merged.clip = true
  if appSt.background.isSet(): merged.background = appSt.background
  if appSt.textColor.isSet(): merged.textColor = appSt.textColor
  if appSt.borderWidth > 0 or appSt.borderColor.isSet():
    merged.borderWidth = appSt.borderWidth
    merged.borderColor = appSt.borderColor
  if appSt.radius > 0: merged.radius = appSt.radius
  if appSt.fontSize > 0: merged.fontSize = appSt.fontSize
  if appSt.boldSet:
    merged.bold = appSt.bold
    merged.boldSet = true
  if appSt.fontFamily.len > 0: merged.fontFamily = appSt.fontFamily
  if appSt.textAlign != staUnset: merged.textAlign = appSt.textAlign
  if appSt.wrap: merged.wrap = true
  if appSt.noWrap: merged.noWrap = true
  if appSt.singleLine: merged.singleLine = true
  if appSt.cursorSet:
    merged.cursor = appSt.cursor
    merged.cursorSet = true
  for st in StyleState:
    if st in appSt.hasStates:
      incl(merged.hasStates, st)
      merged.stateAttrs[st].add appSt.stateAttrs[st]

  let active = t.nodes[int(id)].activeStates
  let resolved = resolveWithStates(merged, active)
  t.nodes[int(id)].resolvedStyle = t.styles.intern(resolved)

  # Apply resolved style fields onto persistent live `Node`.
  if resolved.direction == sdHorizontal and live.kind == nkColumn:
    live.kind = nkRow
  elif resolved.direction == sdVertical and live.kind == nkRow:
    live.kind = nkColumn
  live.fixedW = resolved.width
  live.fixedH = resolved.height
  live.fill = resolved.fill
  live.fillW = resolved.fillW
  live.fillH = resolved.fillH
  live.minW = resolved.minW
  live.maxW = resolved.maxW
  live.minH = resolved.minH
  live.maxH = resolved.maxH
  live.grow = resolved.grow
  live.basis = resolved.basis
  live.basisSet = resolved.basisSet
  live.gap = resolved.gap
  live.padX = resolved.padX
  live.padY = resolved.padY
  live.padL = resolved.padL
  live.padT = resolved.padT
  live.padR = resolved.padR
  live.padB = resolved.padB
  live.marginL = resolved.marginL
  live.marginT = resolved.marginT
  live.marginR = resolved.marginR
  live.marginB = resolved.marginB
  if resolved.align != saUnset:
    live.alignItemsSet = true
    live.alignItems = case resolved.align
      of saStart: aiStart
      of saCenter: aiCenter
      of saEnd: aiEnd
      of saStretch: aiStretch
      of saUnset: aiAuto
  if resolved.justify != sjUnset:
    live.justifySet = true
    live.justify = case resolved.justify
      of sjStart: jcStart
      of sjCenter: jcCenter
      of sjEnd: jcEnd
      of sjSpaceBetween: jcSpaceBetween
      of sjUnset: jcStart
  if resolved.alignSelf != saUnset:
    live.alignSelf = case resolved.alignSelf
      of saStart: aiStart
      of saCenter: aiCenter
      of saEnd: aiEnd
      of saStretch: aiStretch
      of saUnset: aiAuto
  live.center = resolved.center
  live.clipChildren = resolved.clip
  if resolved.background.isSet():
    live.bg = t.theme.resolve(resolved.background)
  if resolved.textColor.isSet():
    live.color = t.theme.resolve(resolved.textColor)
  if resolved.borderWidth > 0:
    live.borderWidth = resolved.borderWidth
  if resolved.borderColor.isSet():
    live.borderColor = t.theme.resolve(resolved.borderColor)
  if resolved.radius > 0:
    live.radius = resolved.radius
  if resolved.fontSize > 0:
    live.fontSize = resolved.fontSize
  if resolved.boldSet:
    live.bold = resolved.bold
  if resolved.fontFamily.len > 0:
    live.family = resolved.fontFamily
  if resolved.textAlign != staUnset:
    live.textAlign = case resolved.textAlign
      of staStart: taStart
      of staCenter: taCenter
      of staEnd: taEnd
      of staUnset: taStart
  if resolved.wrap: live.wrap = true
  if resolved.noWrap: live.noWrap = true
  if resolved.singleLine: live.singleLine = true
  if resolved.cursorSet: live.cursor = resolved.cursor

  # Map declarative hover/pressed style overrides onto Node's hoverBg/pressedBg.
  if ssHover in merged.hasStates:
    let hs = resolveWithStates(merged, {ssHover})
    if hs.background.isSet():
      live.hoverBg = t.theme.resolve(hs.background)
  if ssPressed in merged.hasStates:
    let ps = resolveWithStates(merged, {ssPressed})
    if ps.background.isSet():
      live.pressedBg = t.theme.resolve(ps.background)

proc setBaseStyle(t: RetainedTree, id: NodeId, attrs: openArray[StyleAttr]) =
  var st = t.styles.get(t.nodes[int(id)].baseStyle)
  applyAttrs(st, attrs)
  t.nodes[int(id)].baseStyle = t.styles.intern(st)
  t.syncStyleToLive(id)

# --- Element methods (generic to preserve exact subtype!) ------------------

proc style*[T: Element](el: T, attrs: varargs[StyleAttr]): T {.discardable.} =
  ## Apply one or more StyleAttrs (including `styleOf` bundles). Preserves the
  ## exact element subtype so widget methods and `.style(...)` compose in any order.
  if not el.isValid():
    return el
  var st = el.tree.styles.get(el.tree.nodes[int(el.id)].appStyle)
  applyAttrs(st, attrs)
  el.tree.nodes[int(el.id)].appStyle = el.tree.styles.intern(st)
  el.tree.syncStyleToLive(el.id)
  el.tree.markDirty(el.id, dfSelfLayout or dfSelfPaint or dfSelfStyle)
  el

proc style*[T: Element](el: T, dynFn: proc(): StyleAttr {.closure.}): T {.discardable.} =
  ## Reactive style binding: re-applies whenever signals read in `dynFn` change.
  if not el.isValid():
    return el
  let tree = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let a = dynFn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      var st: ResolvedStyle
      applyAttr(st, a)
      tree.nodes[int(id)].appStyle = tree.styles.intern(st)
      tree.syncStyleToLive(id)
      tree.markDirty(id, dfSelfLayout or dfSelfPaint or dfSelfStyle)
  , label = "style.dynamic")
  el

proc key*[T: Element](el: T, k: string): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].key = k
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc onClick*[T: Element](el: T, fn: proc() {.closure.}): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].onClick = fn
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc onRightClick*[T: Element](el: T, fn: proc(x, y: float32) {.closure.}): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].onRightClick = fn
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc onDoubleClick*[T: Element](el: T, fn: proc() {.closure.}): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].onDoubleClick = fn
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc onSubmit*[T: Element](el: T, fn: proc() {.closure.}): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].onSubmit = fn
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc disabled*[T: Element](el: T, on: bool): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].disabled = on
    if on: incl(el.tree.nodes[int(el.id)].activeStates, ssDisabled)
    else: excl(el.tree.nodes[int(el.id)].activeStates, ssDisabled)
    el.tree.syncStyleToLive(el.id)
    el.tree.markDirty(el.id, dfSelfPaint or dfSelfHits)
  el

proc disabled*[T: Element](el: T, fn: proc(): bool {.closure.}): T {.discardable.} =
  if not el.isValid():
    return el
  let tree = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let on = fn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.disabled != on:
        live.disabled = on
        if on: incl(tree.nodes[int(id)].activeStates, ssDisabled)
        else: excl(tree.nodes[int(id)].activeStates, ssDisabled)
        tree.syncStyleToLive(id)
        tree.markDirty(id, dfSelfPaint or dfSelfHits)
  , label = "disabled")
  el

proc disabled*[T: Element](el: T, sig: Signal[bool]): T {.discardable.} =
  el.disabled(proc(): bool = sig.get())

proc placeholder*(el: TextInputElement, text: string): TextInputElement {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].placeholder = text
    el.tree.markDirty(el.id, dfSelfPaint)
  el

proc focus*(el: Element, selectAll = false) =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    let k = el.tree.liveNodes[int(el.id)].key
    if k.len > 0 and el.tree.engine != nil:
      el.tree.engine.focusRequest = k
      el.tree.engine.focusSelectAll = selectAll
      el.tree.sceneDirty = true

proc children*[T: Element](el: T, body: proc()): T {.discardable.} =
  if not el.isValid():
    return el
  el.tree.parentStack.add el.id
  try:
    body()
  finally:
    discard el.tree.parentStack.pop()
  el

# --- Retained constructors (no `c: Context` parameter!) --------------------

proc box*(): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "box() must be called inside a retained uiView"
  let live = Node(kind: nkColumn)
  let id = t.allocNode(rkBox, live)
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc column*(): Element {.discardable.} =
  box()

proc row*(): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "row() must be called inside a retained uiView"
  let live = Node(kind: nkRow)
  let id = t.allocNode(rkBox, live)
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc spacer*(growFactor: float32 = 1): Element {.discardable.} =
  let el = box()
  el.style(grow(growFactor))

proc divider*(): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "divider() must be called inside a retained uiView"
  let live = Node(kind: nkDivider, color: t.theme.resolve(palette(ptBorder)))
  let id = t.allocNode(rkWidget, live)
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc text*(value: string): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "text() must be called inside a retained uiView"
  let live = Node(
    kind: nkText,
    text: value,
    fontSize: 14,
    color: t.theme.resolve(palette(ptText))
  )
  let id = t.allocNode(rkText, live)
  t.setBaseStyle(id, [fontSize(14), textColor(ptText)])
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc text*(fn: proc(): string {.closure.}): Element {.discardable.} =
  let el = text("")
  let tree = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let s = fn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.text != s:
        live.text = s
        tree.markDirty(id, dfSelfLayout or dfSelfPaint)
  , label = "text.bind")
  el

proc text*[T](sig: Signal[T]): Element {.discardable.} =
  text(proc(): string = $sig.get())

proc text*[T](m: Memo[T]): Element {.discardable.} =
  text(proc(): string = $m.get())

proc button*(label: string, key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "button() must be called inside a retained uiView"
  let k = if key.len > 0: key else: label
  let live = Node(
    kind: nkButton,
    key: k,
    text: label,
    fontSize: 14,
    color: t.theme.resolve(palette(ptText)),
    bg: t.theme.resolve(palette(ptSurface)),
    borderWidth: 1,
    borderColor: t.theme.resolve(palette(ptBorderStrong)),
    radius: 7,
    padX: 12, padY: 6,
    focusable: true, tabStop: true
  )
  let id = t.allocNode(rkWidget, live)
  t.setBaseStyle(id, [
    fontSize(14), textColor(ptText), background(ptSurface),
    border(1, ptBorderStrong), radius(7), padding(12, 6),
    hover(background(ptSurfaceHover)),
    pressed(background(ptSurfacePressed))
  ])
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc primaryButton*(label: string, key: string = ""): Element {.discardable.} =
  let el = button(label, key)
  el.tree.setBaseStyle(el.id, [
    fontSize(14), textColor(ptAccentText), background(ptAccent),
    border(0, transparent()), radius(7), padding(14, 6),
    hover(background(ptAccentHover))
  ])
  el

proc checkbox*(checked: Signal[bool], label: string, key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "checkbox() must be called inside a retained uiView"
  let k = if key.len > 0: key else: label
  let live = Node(
    kind: nkCheckbox,
    key: k,
    text: label,
    checked: checked.peek(),
    fontSize: 14,
    color: t.theme.resolve(palette(ptText)),
    boxSize: 16,
    focusable: true, tabStop: true,
    onClick: proc() = checked.set(not checked.peek())
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.setBaseStyle(id, [fontSize(14), textColor(ptText)])
  t.attachToCurrentParent(id)
  createEffect(proc() =
    let v = checked.get()
    if int(id) < t.nodes.len and t.nodes[int(id)].alive and t.nodes[int(id)].gen == gen:
      if t.liveNodes[int(id)] != nil and t.liveNodes[int(id)].checked != v:
        t.liveNodes[int(id)].checked = v
        t.markDirty(id, dfSelfPaint)
  , label = "checkbox.checked")
  Element(tree: t, id: id, gen: gen)

proc switch*(on: Signal[bool], label: string = "", key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "switch() must be called inside a retained uiView"
  let k = if key.len > 0: key elif label.len > 0: label else: t.nextAutoKey("switch")
  let live = Node(
    kind: nkSwitch,
    key: k,
    text: label,
    checked: on.peek(),
    boxSize: 22,
    bg: t.theme.resolve(palette(ptAccent)),
    focusable: true, tabStop: true,
    onClick: proc() = on.set(not on.peek())
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  createEffect(proc() =
    let v = on.get()
    if int(id) < t.nodes.len and t.nodes[int(id)].alive and t.nodes[int(id)].gen == gen:
      if t.liveNodes[int(id)] != nil and t.liveNodes[int(id)].checked != v:
        t.liveNodes[int(id)].checked = v
        t.markDirty(id, dfSelfPaint)
  , label = "switch.on")
  Element(tree: t, id: id, gen: gen)

proc slider*(value: Signal[float32], minValue: float32 = 0,
             maxValue: float32 = 1, key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "slider() must be called inside a retained uiView"
  let k = if key.len > 0: key else: t.nextAutoKey("slider")
  let lo = minValue
  let hi = maxValue
  let live = Node(
    kind: nkSlider,
    key: k,
    value: value.peek(),
    minValue: lo,
    maxValue: hi,
    bg: t.theme.resolve(palette(ptBorder)),
    color: t.theme.resolve(palette(ptAccent)),
    focusable: true, tabStop: true,
    onDrag: proc(rect: Rect, x, y: float32) =
      let span = max(rect.w, 1.0'f32)
      let frac = max(0.0'f32, min(1.0'f32, (x - rect.x) / span))
      value.set(lo + frac * (hi - lo))
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  createEffect(proc() =
    let v = value.get()
    if int(id) < t.nodes.len and t.nodes[int(id)].alive and t.nodes[int(id)].gen == gen:
      if t.liveNodes[int(id)] != nil and t.liveNodes[int(id)].value != v:
        t.liveNodes[int(id)].value = v
        t.markDirty(id, dfSelfPaint)
  , label = "slider.value")
  Element(tree: t, id: id, gen: gen)

proc progress*(value: Signal[float32], maxValue: float32 = 1,
               key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "progress() must be called inside a retained uiView"
  let k = if key.len > 0: key else: t.nextAutoKey("progress")
  let live = Node(
    kind: nkProgress,
    key: k,
    value: value.peek(),
    minValue: 0,
    maxValue: maxValue,
    bg: t.theme.resolve(palette(ptBorder)),
    color: t.theme.resolve(palette(ptAccent))
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  createEffect(proc() =
    let v = value.get()
    if int(id) < t.nodes.len and t.nodes[int(id)].alive and t.nodes[int(id)].gen == gen:
      if t.liveNodes[int(id)] != nil and t.liveNodes[int(id)].value != v:
        t.liveNodes[int(id)].value = v
        t.markDirty(id, dfSelfPaint)
  , label = "progress.value")
  Element(tree: t, id: id, gen: gen)

proc textInput*(value: Signal[string], key: string = "",
                placeholder: string = ""): TextInputElement {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "textInput() must be called inside a retained uiView"
  let k = if key.len > 0: key else: t.nextAutoKey("input")
  let live = Node(
    kind: nkInput,
    key: k,
    text: value.peek(),
    displayText: displayTextFor(t.engine, k, value.peek()).text,
    onText: proc(s: string) = value.set(s),
    placeholder: placeholder,
    fontSize: 14,
    color: t.theme.resolve(palette(ptText)),
    bg: t.theme.resolve(palette(ptSurface)),
    borderWidth: 1,
    borderColor: t.theme.resolve(palette(ptBorderStrong)),
    radius: 6,
    padX: 8, padY: 5,
    focusable: true, tabStop: true
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.setBaseStyle(id, [
    fontSize(14), textColor(ptText), background(ptSurface),
    border(1, ptBorderStrong), radius(6), padding(8, 5)
  ])
  t.attachToCurrentParent(id)
  createEffect(proc() =
    let s = value.get()
    if int(id) < t.nodes.len and t.nodes[int(id)].alive and t.nodes[int(id)].gen == gen:
      let ln = t.liveNodes[int(id)]
      if ln != nil:
        let disp = displayTextFor(t.engine, k, s).text
        if ln.text != s or ln.displayText != disp:
          ln.text = s
          ln.displayText = disp
          t.markDirty(id, dfSelfLayout or dfSelfPaint or dfSelfHits)
  , label = "textInput.value")
  TextInputElement(tree: t, id: id, gen: gen)

proc textArea*(value: Signal[string], key: string = "",
               placeholder: string = "", height: float32 = 120): TextInputElement {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "textArea() must be called inside a retained uiView"
  let k = if key.len > 0: key else: t.nextAutoKey("textarea")
  let live = Node(
    kind: nkInput,
    key: k,
    text: value.peek(),
    displayText: displayTextFor(t.engine, k, value.peek()).text,
    onText: proc(s: string) = value.set(s),
    placeholder: placeholder,
    multiline: true,
    fixedH: height,
    fontSize: 14,
    color: t.theme.resolve(palette(ptText)),
    bg: t.theme.resolve(palette(ptSurface)),
    borderWidth: 1,
    borderColor: t.theme.resolve(palette(ptBorderStrong)),
    radius: 6,
    padX: 8, padY: 6,
    focusable: true, tabStop: true
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.setBaseStyle(id, [
    height(height), fontSize(14), textColor(ptText), background(ptSurface),
    border(1, ptBorderStrong), radius(6), padding(8, 6)
  ])
  t.attachToCurrentParent(id)
  createEffect(proc() =
    let s = value.get()
    if int(id) < t.nodes.len and t.nodes[int(id)].alive and t.nodes[int(id)].gen == gen:
      let ln = t.liveNodes[int(id)]
      if ln != nil:
        let disp = displayTextFor(t.engine, k, s).text
        if ln.text != s or ln.displayText != disp:
          ln.text = s
          ln.displayText = disp
          t.markDirty(id, dfSelfLayout or dfSelfPaint or dfSelfHits)
  , label = "textArea.value")
  TextInputElement(tree: t, id: id, gen: gen)

proc scrollView*(key: string = "", height: float32 = 240): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "scrollView() must be called inside a retained uiView"
  let k = if key.len > 0: key else: t.nextAutoKey("scroll")
  let live = Node(kind: nkScroll, key: k, fixedH: if height > 0: height else: 0)
  let id = t.allocNode(rkWidget, live)
  if height > 0:
    t.setBaseStyle(id, [height(height)])
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc image*(path: string, w: float32 = 120, h: float32 = 120): ImageElement {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "image() must be called inside a retained uiView"
  let live = Node(kind: nkImage, imagePath: path, fixedW: w, fixedH: h)
  let id = t.allocNode(rkWidget, live)
  t.setBaseStyle(id, [width(w), height(h)])
  t.attachToCurrentParent(id)
  ImageElement(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc shortcut*(key: string, modifiers: uint32, fn: proc() {.closure.}) =
  let t = currentTree()
  if t != nil and t.engine != nil:
    let sk = shortcutKey(key, modifiers)
    t.engine.shortcuts[sk] = fn
    let eng {.cursor.} = t.engine
    onCleanup proc() =
      eng.shortcuts.del(sk)

# --- Reactive control flow (Show / For / Dynamic / Async boundaries) -------

proc show*(cond: proc(): bool {.closure.},
           thenBody: proc() {.closure.},
           elseBody: proc() {.closure.} = nil) =
  ## Conditionally mounts `thenBody` or `elseBody` inside a logical `rkGroup`.
  ## Re-mounts only when the boolean condition flips.
  let t = currentTree()
  doAssert t != nil, "show() must be called inside a retained uiView"
  let groupId = t.allocNode(rkGroup, nil)
  t.attachToCurrentParent(groupId)
  var hasPrev = false
  var prevVal = false
  var branchOwner: Owner = nil
  onCleanup proc() =
    if branchOwner != nil:
      dispose(branchOwner)
      branchOwner = nil
  createEffect(proc() =
    let cur = cond()
    if hasPrev and cur == prevVal:
      return
    hasPrev = true
    prevVal = cur
    untrack proc() =
      if branchOwner != nil:
        dispose(branchOwner)
        branchOwner = nil
      t.clearChildren(groupId)
      let body = if cur: thenBody else: elseBody
      if body != nil:
        branchOwner = newOwner(t.rootOwner)
        let prevTree = gActiveTree
        gActiveTree = t
        t.parentStack.add groupId
        let rt = currentRuntime()
        let prevBuild = rt.inViewBuild
        rt.inViewBuild = true
        try:
          runWithOwner(branchOwner, body)
        finally:
          rt.inViewBuild = prevBuild
          discard t.parentStack.pop()
          gActiveTree = prevTree
  , label = "show")

proc show*(cond: Signal[bool],
           thenBody: proc() {.closure.},
           elseBody: proc() {.closure.} = nil) =
  show(proc(): bool = cond.get(), thenBody, elseBody)

proc forEach*[T, K](source: proc(): seq[T] {.closure.},
                    keyFn: proc(item: T): K {.closure.},
                    rowBody: proc(item: T) {.closure.}) =
  ## Keyed reactive list: preserves mounted subtrees for unchanged keys,
  ## reorders moved items in-place, and disposes removed items cleanly.
  let t = currentTree()
  doAssert t != nil, "forEach() must be called inside a retained uiView"
  let groupId = t.allocNode(rkGroup, nil)
  t.attachToCurrentParent(groupId)

  type RowEntry = object
    slotId: NodeId
    owner: Owner

  var mounted = tables.initTable[K, RowEntry]()
  onCleanup proc() =
    for _, entry in tables.pairs(mounted):
      dispose(entry.owner)
    tables.clear(mounted)

  createEffect(proc() =
    let list = source()
    untrack proc() =
      var nextKeys = tables.initTable[K, bool]()
      var ordered: seq[NodeId] = newSeqOfCap[NodeId](list.len)
      for i in 0 ..< list.len:
        let curItem = list[i]
        let k = keyFn(curItem)
        tables.`[]=`(nextKeys, k, true)
        if tables.hasKey(mounted, k):
          ordered.add tables.`[]`(mounted, k).slotId
        else:
          let slotId = t.allocNode(rkGroup, nil)
          let rowOwner = newOwner(t.rootOwner)
          let prevTree = gActiveTree
          gActiveTree = t
          t.parentStack.add slotId
          let rt = currentRuntime()
          let prevBuild = rt.inViewBuild
          rt.inViewBuild = true
          try:
            runWithOwner(rowOwner, proc() = rowBody(curItem))
          finally:
            rt.inViewBuild = prevBuild
            discard t.parentStack.pop()
            gActiveTree = prevTree
          tables.`[]=`(mounted, k, RowEntry(slotId: slotId, owner: rowOwner))
          ordered.add slotId

      # Dispose removed keys.
      var removed: seq[K]
      for k in tables.keys(mounted):
        if not tables.hasKey(nextKeys, k):
          removed.add k
      for k in removed:
        let entry = tables.`[]`(mounted, k)
        dispose(entry.owner)
        t.removeSubtree(entry.slotId)
        tables.del(mounted, k)

      # Relink groupId's children in the exact new order.
      t.nodes[int(groupId)].first = NoNode
      t.nodes[int(groupId)].last = NoNode
      for slotId in ordered:
        t.nodes[int(slotId)].parent = groupId
        let lastId = t.nodes[int(groupId)].last
        t.nodes[int(slotId)].prev = lastId
        t.nodes[int(slotId)].next = NoNode
        if lastId != NoNode:
          t.nodes[int(lastId)].next = slotId
        else:
          t.nodes[int(groupId)].first = slotId
        t.nodes[int(groupId)].last = slotId
      t.markDirty(groupId, dfSelfLayout or dfSelfPaint or dfSelfHits or dfSelfStructure)
  , label = "forEach")

proc forEach*[T, K](items: Signal[seq[T]],
                    keyFn: proc(item: T): K {.closure.},
                    rowBody: proc(item: T) {.closure.}) =
  forEach(proc(): seq[T] = items.get(), keyFn, rowBody)

proc dynamic*(body: proc() {.closure.}) =
  ## Re-mounts its subtree whenever any signal read inside `body` changes.
  let t = currentTree()
  doAssert t != nil, "dynamic() must be called inside a retained uiView"
  let groupId = t.allocNode(rkGroup, nil)
  t.attachToCurrentParent(groupId)
  var innerOwner: Owner = nil
  onCleanup proc() =
    if innerOwner != nil:
      dispose(innerOwner)
      innerOwner = nil
  createEffect(proc() =
    if innerOwner != nil:
      dispose(innerOwner)
      innerOwner = nil
    t.clearChildren(groupId)
    innerOwner = newOwner(t.rootOwner)
    let prevTree = gActiveTree
    gActiveTree = t
    t.parentStack.add groupId
    try:
      runWithOwner(innerOwner, body)
    finally:
      discard t.parentStack.pop()
      gActiveTree = prevTree
  , label = "dynamic")

proc asyncBoundary*[T](res: Async[T],
                       loadingBody: proc() {.closure.},
                       errorBody: proc(err: string, retry: proc() {.closure.}) {.closure.},
                       readyBody: proc(val: T) {.closure.}) =
  ## Declarative Loading / Errored / Ready boundary for `Async[T]`.
  show(
    proc(): bool = res.isLoading(),
    loadingBody,
    proc() =
      show(
        proc(): bool = res.hasError(),
        proc() = errorBody(res.error(), proc() = res.reload()),
        proc() = readyBody(res.get())
      )
  )

# --- Mounting, flattening, layout, paint & Scene op-replay -----------------

proc mount*(t: RetainedTree, view: proc() {.closure.}) =
  if t.mounted:
    return
  t.mounted = true
  inc t.stats.viewBuilds
  let prevRt = gRuntime
  let prevTree = gActiveTree
  gRuntime = t.runtime
  gActiveTree = t
  t.rootOwner = newOwner(nil)
  t.runtime.inViewBuild = true
  try:
    runWithOwner(t.rootOwner, view)
  finally:
    t.runtime.inViewBuild = false
    gActiveTree = prevTree
    gRuntime = prevRt
  t.sceneDirty = true

proc dispose*(t: RetainedTree) =
  if t == nil:
    return
  let prevRt = gRuntime
  gRuntime = t.runtime
  try:
    if t.rootOwner != nil:
      dispose(t.rootOwner)
      t.rootOwner = nil
  finally:
    gRuntime = prevRt
  t.mounted = false

proc flattenChildren(t: RetainedTree, id: NodeId, dst: var seq[Node]) =
  var ch = t.nodes[int(id)].first
  while ch != NoNode:
    let k = t.nodes[int(ch)].kind
    if k == rkGroup:
      t.flattenChildren(ch, dst)
    else:
      let live = t.liveNodes[int(ch)]
      if live != nil:
        dst.add live
    ch = t.nodes[int(ch)].next

proc syncLiveTree(t: RetainedTree, id: NodeId) =
  if id == NoNode or not t.nodes[int(id)].alive:
    return
  let rn = addr t.nodes[int(id)]
  let subDirty = (rn.dirty and (dfSelfStructure or dfSubStructure or dfSelfLayout or dfSubLayout or dfSelfHits or dfSubHits)) != 0
  if not subDirty:
    return
  if rn.kind == rkGroup:
    var ch = rn.first
    while ch != NoNode:
      t.syncLiveTree(ch)
      ch = t.nodes[int(ch)].next
    return
  let live = t.liveNodes[int(id)]
  if live == nil:
    return
  if (rn.dirty and (dfSelfStructure or dfSubStructure)) != 0:
    live.children.setLen(0)
    t.flattenChildren(id, live.children)
  # Refresh live IME displayText for focused inputs.
  if live.kind == nkInput and live.key == t.engine.focusedKey:
    let disp = displayTextFor(t.engine, live.key, live.text).text
    if live.displayText != disp:
      live.displayText = disp
      t.markDirty(id, dfSelfLayout or dfSelfPaint)
  if rn.dirtyKid != NoNode and rn.dirtyKid != DirtyKidMany and
     (rn.dirty and (dfSelfStructure or dfSubStructure)) == 0:
    t.syncLiveTree(rn.dirtyKid)
  else:
    var ch = rn.first
    while ch != NoNode:
      t.syncLiveTree(ch)
      ch = t.nodes[int(ch)].next

proc translateOp(op: Op, dx, dy: float32): Op =
  result = op
  if dx == 0 and dy == 0:
    return
  case op.kind
  of opRect:
    result.rect.x += dx
    result.rect.y += dy
  of opText:
    result.x += dx
    result.y += dy
  of opClip:
    result.clipRect.x += dx
    result.clipRect.y += dy
  of opImage:
    result.imageRect.x += dx
    result.imageRect.y += dy
  of opImageQuad:
    for i in 0 .. 3:
      result.quad[i].x += dx
      result.quad[i].y += dy
  of opPolygon:
    for i in 0 ..< result.points.len:
      result.points[i].x += dx
      result.points[i].y += dy
  of opRestore, opPushOpacity, opPopOpacity, opPopTransform:
    discard
  of opPushTransform:
    result.transform.tx += dx
    result.transform.ty += dy
  of opGradient:
    result.gradRect.x += dx
    result.gradRect.y += dy
  of opStrokeRect:
    result.strokeRect.x += dx
    result.strokeRect.y += dy
  of opShadow:
    result.shadowRect.x += dx
    result.shadowRect.y += dy

proc paintRetainedNode(t: RetainedTree, id: NodeId, c: Context) =
  if id == NoNode or not t.nodes[int(id)].alive:
    return
  let rn = addr t.nodes[int(id)]
  if rn.kind == rkGroup:
    var ch = rn.first
    while ch != NoNode:
      t.paintRetainedNode(ch, c)
      ch = t.nodes[int(ch)].next
    rn.dirty = 0
    rn.dirtyKid = NoNode
    return

  let live = t.liveNodes[int(id)]
  if live == nil:
    return

  # Subtree Scene replay fast path: when neither self nor descendants are dirty
  # and we have a cached op range (and not an active focused/hovered interactive node).
  let isInteractiveActive =
    live.key.len > 0 and
    (live.key == t.engine.hoveredKey or live.key == t.engine.pressedKey or live.key == t.engine.focusedKey)
  if t.hasCachedScene and rn.painted and not isInteractiveActive and
     (rn.dirty and (dfSelfPaint or dfSubPaint or dfSelfLayout or dfSubLayout or dfSelfStyle or dfSubStyle)) == 0 and
     rn.opStart >= 0 and int(rn.opStart + rn.opCount) <= t.cachedScene.ops.len:
    let dx = live.x - rn.paintedX
    let dy = live.y - rn.paintedY
    let newStart = int32(c.scene.ops.len)
    for i in rn.opStart ..< (rn.opStart + rn.opCount):
      c.scene.ops.add translateOp(t.cachedScene.ops[i], dx, dy)
    rn.opStart = newStart
    rn.paintedX = live.x
    rn.paintedY = live.y
    inc t.stats.replayedSubtrees
    return

  # Paint this node and record its op slice.
  # For `rkBox` containers, paint container chrome then recurse via
  # `paintRetainedNode` so unchanged children replay their cached op slices!
  let startIdx = int32(c.scene.ops.len)
  if rn.kind == rkBox and live.kind in {nkColumn, nkRow}:
    live.paintContainerBox(c)
    if live.clipChildren:
      c.scene.clip(Rect(x: live.x, y: live.y, w: live.w, h: live.h), live.radius)
    var ch = rn.first
    while ch != NoNode:
      t.paintRetainedNode(ch, c)
      ch = t.nodes[int(ch)].next
    if live.clipChildren:
      c.scene.restoreClip()
  else:
    paint(live, c)
  rn.opStart = startIdx
  rn.opCount = int32(c.scene.ops.len) - startIdx
  rn.paintedX = live.x
  rn.paintedY = live.y
  rn.painted = true
  rn.dirty = 0
  rn.dirtyKid = NoNode

proc renderInPlace*(t: RetainedTree, view: proc() {.closure.},
                    width, height: float32): bool =
  ## Renders into `t.cachedScene` in place. Returns true if a new frame was
  ## produced, false when the idle O(1) fast path was hit (zero allocations).
  let prevRt = gRuntime
  gRuntime = t.runtime
  try:
    if not t.mounted:
      t.mount(view)

    inc t.stats.framesRendered
    let resized = t.lastWidth != width or t.lastHeight != height
    if resized:
      t.lastWidth = width
      t.lastHeight = height
      t.sizeSig.set((width, height))
      if t.rootId != NoNode:
        t.markDirty(t.rootId, dfSelfAll)

    # Detect engine interaction state changes (hover/press/focus/IME/caret).
    let eng = t.engine
    if eng.hoveredKey != t.lastHoveredKey or
       eng.pressedKey != t.lastPressedKey or
       eng.focusedKey != t.lastFocusedKey or
       eng.markedText != t.lastMarkedText or
       eng.caretPos != t.lastCaretPos or
       eng.selectionAnchor != t.lastSelAnchor or
       eng.focusRequest.len > 0 or
       eng.pendingKeys.len > 0 or
       eng.pendingShortcuts.len > 0:
      t.lastHoveredKey = eng.hoveredKey
      t.lastPressedKey = eng.pressedKey
      t.lastFocusedKey = eng.focusedKey
      t.lastMarkedText = eng.markedText
      t.lastCaretPos = eng.caretPos
      t.lastSelAnchor = eng.selectionAnchor
      t.sceneDirty = true
      if t.rootId != NoNode:
        t.markDirty(t.rootId, dfSelfPaint or dfSelfHits)

    # Idle O(1) fast path: nothing dirty -> zero work, zero Scene copy!
    if t.hasCachedScene and not t.sceneDirty and not resized:
      inc t.stats.idleHits
      return false

    inc eng.frameCounter
    let c = initContext(width, height, eng)
    eng.pendingKeys.setLen(0)
    eng.pendingKeyUps.setLen(0)
    eng.pendingShortcuts.setLen(0)

    if t.rootId != NoNode:
      let rootDirtyBefore = t.nodes[int(t.rootId)].dirty
      t.syncLiveTree(t.rootId)
      let rootLive = t.liveNodes[int(t.rootId)]
      if rootLive != nil:
        let needLayout = resized or
          (rootDirtyBefore and (dfSelfLayout or dfSubLayout)) != 0
        let needHits = resized or
          (rootDirtyBefore and (dfSelfHits or dfSubHits or dfSelfStructure or dfSubStructure)) != 0
        if needLayout:
          inc t.stats.layoutPasses
          measure(rootLive, width, height)
          if rootLive.fill:
            rootLive.w = width
            rootLive.h = height
          let fw = rootLive.fixedW
          let fh = rootLive.fixedH
          if rootLive.fill:
            rootLive.fixedW = 0
            rootLive.fixedH = 0
          arrange(rootLive, 0, 0, width, height)
          rootLive.fixedW = fw
          rootLive.fixedH = fh

          proc applyScroll(n: Node): bool =
            if n.kind == nkScroll:
              let maxOff = max(0.0'f32, n.contentH - n.h)
              let off = max(0.0'f32, min(eng.scrollOffsets.getOrDefault(n.key, 0), maxOff))
              if off > 0 or eng.scrollOffsets.hasKey(n.key):
                eng.scrollOffsets[n.key] = off
              if n.scrollY != off:
                n.scrollY = off
                result = true
            elif n.kind == nkInput and n.multiline:
              let vp = n.inputViewport()
              let maxOff = max(0.0'f32, vp.contentH - vp.height)
              let off = max(0.0'f32, min(eng.scrollOffsets.getOrDefault(n.key, 0), maxOff))
              if off > 0 or eng.scrollOffsets.hasKey(n.key):
                eng.scrollOffsets[n.key] = off
            for ch in n.children:
              if applyScroll(ch):
                result = true

          if applyScroll(rootLive):
            arrange(rootLive, 0, 0, width, height)

        inc t.stats.paintPasses
        t.paintRetainedNode(t.rootId, c)

        if needHits or eng.hits.len == 0:
          eng.hits.setLen(0)
          eng.scrollRegions.setLen(0)
          eng.hoverRects.clear()
          eng.hoverLayers.clear()
          eng.topModalLayer = 0
          collectHits(rootLive, eng, Rect(x: 0, y: 0, w: width, h: height), 0)

    if eng.focusRequest.len > 0:
      for hit in eng.hits:
        if hit.key == eng.focusRequest and hit.layer >= eng.topModalLayer:
          eng.focusedKey = hit.key
          eng.manuallyScrolledInput = ""
          if hit.input:
            eng.caretKey = hit.key
            eng.caretPos = hit.text.len
            eng.selectionAnchor = if eng.focusSelectAll: 0 else: hit.text.len
          break
      eng.focusRequest = ""
      eng.focusSelectAll = false
      t.sceneDirty = true
      eng.notifyFrame()
    else:
      t.sceneDirty = false

    t.cachedScene = move c.scene
    t.hasCachedScene = true
    result = true
  finally:
    gRuntime = prevRt

proc render*(t: RetainedTree, view: proc() {.closure.},
             width, height: float32): Scene =
  discard t.renderInPlace(view, width, height)
  result = t.cachedScene
