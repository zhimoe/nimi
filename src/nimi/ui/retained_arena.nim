## Retained UI arena, generational node table, dirty-bit propagation, and style sync.

import ../reactive
import ../scene/scene
import ../style
import ./[frame, node]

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
    densitySig*: Signal[Density]
    sizeSig*: Signal[tuple[w, h: float32]]
    mounted*: bool
    lastWidth*, lastHeight*: float32
    lastHoveredKey*, lastPressedKey*, lastFocusedKey*: string
    lastFocusVisible*: bool
    lastMarkedText*: string
    lastCaretPos*, lastSelAnchor*: int
    lastScrollEpoch*: uint64
    cachedScene*: Scene
    hasCachedScene*: bool
    sceneDirty*: bool
    stats*: FrameStats
    commitSeq*: uint64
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

proc newRetainedTree*(engine: Engine = nil, theme: Theme = lightTheme(),
                      density: Density = tdStandard,
                      textScale: float32 = 1.0'f32): RetainedTree =
  let eng = if engine != nil: engine else: Engine()
  eng.theme = theme
  eng.themeSet = true
  eng.density = density
  eng.textScale = sanitizeTextScale(textScale)
  if not eng.windowFocusSet:
    eng.windowFocused = true
    eng.windowFocusSet = true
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
    result.densitySig = newSignal(density, "density").allowOwnedWrite()
    result.sizeSig = newSignal((0.0'f32, 0.0'f32), "window.size").allowOwnedWrite()
  finally:
    gRuntime = prevRt
  let treeCursor {.cursor.} = result
  rt.onNotify = proc() =
    treeCursor.sceneDirty = true
    if treeCursor.engine != nil:
      treeCursor.engine.notifyFrame()

proc nextAutoKey*(t: RetainedTree, prefix: string): string =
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

proc allocNode*(t: RetainedTree, kind: RetainedKind, live: Node): NodeId =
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

proc unlinkChild*(t: RetainedTree, childId: NodeId) =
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

proc appendChild*(t: RetainedTree, parentId, childId: NodeId) =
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

proc removeSubtree*(t: RetainedTree, id: NodeId) =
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
  let live = t.liveNodes[int(id)]
  if live != nil and live.key.len > 0:
    reapKeyState(t.engine, live.key)
  var oi = 0
  while oi < t.overlayIds.len:
    if t.overlayIds[oi] == id:
      t.overlayIds.delete(oi)
    else:
      inc oi
  t.nodes[int(id)].alive = false
  t.nodes[int(id)].first = NoNode
  t.nodes[int(id)].last = NoNode
  t.liveNodes[int(id)] = nil
  t.freeIds.add id

proc clearChildren*(t: RetainedTree, parentId: NodeId) =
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

proc attachToCurrentParent*(t: RetainedTree, id: NodeId) =
  if t.parentStack.len > 0:
    t.appendChild(t.parentStack[^1], id)
  elif t.rootId == NoNode:
    t.rootId = id

proc syncStyleToLive*(t: RetainedTree, id: NodeId) =
  let live = t.liveNodes[int(id)]
  if live == nil:
    return
  let baseSt = t.styles.get(t.nodes[int(id)].baseStyle)
  let appSt = t.styles.get(t.nodes[int(id)].appStyle)
  var merged = baseSt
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
  else:
    live.alignItemsSet = false
    live.alignItems = aiAuto
  if resolved.justify != sjUnset:
    live.justifySet = true
    live.justify = case resolved.justify
      of sjStart: jcStart
      of sjCenter: jcCenter
      of sjEnd: jcEnd
      of sjSpaceBetween: jcSpaceBetween
      of sjUnset: jcStart
  else:
    live.justifySet = false
    live.justify = jcStart
  if resolved.alignSelf != saUnset:
    live.alignSelf = case resolved.alignSelf
      of saStart: aiStart
      of saCenter: aiCenter
      of saEnd: aiEnd
      of saStretch: aiStretch
      of saUnset: aiAuto
  else:
    live.alignSelf = aiAuto
  live.center = resolved.center
  live.clipChildren = resolved.clip
  live.hasExplicitBg = appSt.background.isSet()
  live.hasExplicitColor = appSt.textColor.isSet()
  live.hasExplicitBorder = appSt.borderWidth > 0 or appSt.borderColor.isSet()
  live.hasExplicitRadius = appSt.radius > 0
  let metrics = effectiveMetrics(t.engine)
  live.controlHeight = metrics.controlH
  live.bg = if resolved.background.isSet(): t.theme.resolve(resolved.background)
            else: rgba(0, 0, 0, 0)
  if resolved.textColor.isSet():
    live.color = t.theme.resolve(resolved.textColor)
  if resolved.borderWidth > 0:
    live.borderWidth = resolved.borderWidth
  else:
    live.borderWidth = 0.0'f32
  if resolved.borderColor.isSet():
    live.borderColor = t.theme.resolve(resolved.borderColor)
  else:
    live.borderColor = rgba(0, 0, 0, 0)
  if resolved.radius > 0:
    live.radius = resolved.radius
  elif live.kind in {nkButton, nkInput}:
    live.radius = RadiusControl
  else:
    live.radius = 0.0'f32
  if resolved.fontSize > 0:
    live.fontSize = resolved.fontSize
  elif live.hasTextRole:
    live.fontSize = metrics.fonts[live.textRole].size
  if resolved.boldSet:
    live.bold = resolved.bold
  elif live.hasTextRole:
    live.bold = metrics.fonts[live.textRole].bold
  else:
    live.bold = false
  if resolved.fontFamily.len > 0:
    live.family = resolved.fontFamily
  elif live.hasTextRole:
    live.family = if metrics.fonts[live.textRole].mono: "mono" else: ""
  if live.kind in {nkButton, nkInput} and appSt.padX == 0 and appSt.padY == 0 and not live.iconOnly:
    live.padX = metrics.controlPadX
    if live.kind == nkInput and live.multiline:
      live.padY = Space8
  if resolved.textAlign != staUnset:
    live.textAlign = case resolved.textAlign
      of staStart: taStart
      of staCenter: taCenter
      of staEnd: taEnd
      of staUnset: taStart
  else:
    live.textAlign = taStart
  live.wrap = resolved.wrap
  live.noWrap = resolved.noWrap
  live.singleLine = resolved.singleLine
  if resolved.cursorSet: live.cursor = resolved.cursor

  live.hoverBg = rgba(0, 0, 0, 0)
  if ssHover in merged.hasStates:
    let hs = resolveWithStates(merged, {ssHover})
    if hs.background.isSet():
      live.hoverBg = t.theme.resolve(hs.background)
  live.pressedBg = rgba(0, 0, 0, 0)
  if ssPressed in merged.hasStates:
    let ps = resolveWithStates(merged, {ssPressed})
    if ps.background.isSet():
      live.pressedBg = t.theme.resolve(ps.background)

proc setBaseStyle*(t: RetainedTree, id: NodeId, attrs: openArray[StyleAttr]) =
  var st = t.styles.get(t.nodes[int(id)].baseStyle)
  applyAttrs(st, attrs)
  t.nodes[int(id)].baseStyle = t.styles.intern(st)
  t.syncStyleToLive(id)

proc refreshAllNodes(t: RetainedTree, flags: uint32) =
  if t == nil: return
  for i in 1 ..< t.nodes.len:
    if t.nodes[i].alive:
      t.syncStyleToLive(NodeId(i))
      t.nodes[i].dirty = t.nodes[i].dirty or flags
      t.nodes[i].painted = false
      if t.liveNodes[i] != nil:
        t.liveNodes[i].hasMeasured = false
  t.hasCachedScene = false
  t.sceneDirty = true
  notifyFrame(t.engine)

proc setTheme*(t: RetainedTree, theme: Theme) =
  ## Switch theme at runtime and re-resolve every live node with zero stale colors.
  if t == nil: return
  t.theme = theme
  if t.engine != nil:
    t.engine.theme = theme
    t.engine.themeSet = true
  if t.themeSig != nil:
    let prevRt = gRuntime
    gRuntime = t.runtime
    try: t.themeSig.set(theme)
    finally: gRuntime = prevRt
  t.refreshAllNodes(dfSelfPaint or dfSelfStyle)

proc setDensity*(t: RetainedTree, density: Density) =
  ## Switch between Standard and Compact density at runtime, preserving focus & scroll.
  if t == nil or t.engine == nil: return
  t.engine.density = density
  if t.densitySig != nil:
    let prevRt = gRuntime
    gRuntime = t.runtime
    try: t.densitySig.set(density)
    finally: gRuntime = prevRt
  t.refreshAllNodes(dfSelfAll)

proc setTextScale*(t: RetainedTree, scale: float32) =
  ## Update system text scale (single-pass spec scaling) and relayout.
  if t == nil or t.engine == nil: return
  t.engine.textScale = sanitizeTextScale(scale)
  t.refreshAllNodes(dfSelfAll)

proc setWindowFocused*(t: RetainedTree, focused: bool) =
  ## Update window focus state and repaint so focus rings hide/show immediately.
  if t == nil or t.engine == nil: return
  t.engine.setWindowFocused(focused)
  t.refreshAllNodes(dfSelfPaint)

proc setReducedMotion*(t: RetainedTree, on: bool) =
  ## Update reduced-motion preference and repaint animated indicators.
  if t == nil or t.engine == nil: return
  t.engine.setReducedMotion(on)
  t.refreshAllNodes(dfSelfPaint)
