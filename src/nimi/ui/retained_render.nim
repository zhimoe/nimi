## Retained tree mounting, live-tree flattening, incremental painting, op replay,
## and per-frame orchestration.

import std/tables

import ../platform/loop
import ../reactive
import ../scene/scene
import ./[frame, layout, node, paint, retained_arena]

proc mount*(t: RetainedTree, view: proc() {.closure.}) =
  requireMainThread("RetainedTree.mount")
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
  requireMainThread("RetainedTree.renderInPlace")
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

    let eng = t.engine
    let scrolled = eng.scrollEpoch != t.lastScrollEpoch
    if scrolled:
      t.lastScrollEpoch = eng.scrollEpoch
      t.hasCachedScene = false
      t.sceneDirty = true
      if t.rootId != NoNode:
        t.markDirty(t.rootId, dfSelfLayout or dfSelfPaint or dfSelfHits)
    if eng.hoveredKey != t.lastHoveredKey or
       eng.pressedKey != t.lastPressedKey or
       eng.focusedKey != t.lastFocusedKey or
       eng.focusVisible != t.lastFocusVisible or
       eng.markedText != t.lastMarkedText or
       eng.caretPos != t.lastCaretPos or
       eng.selectionAnchor != t.lastSelAnchor or
       eng.focusRequest.len > 0 or
       eng.pendingKeys.len > 0 or
       eng.pendingShortcuts.len > 0:
      t.lastHoveredKey = eng.hoveredKey
      t.lastPressedKey = eng.pressedKey
      t.lastFocusedKey = eng.focusedKey
      t.lastFocusVisible = eng.focusVisible
      t.lastMarkedText = eng.markedText
      t.lastCaretPos = eng.caretPos
      t.lastSelAnchor = eng.selectionAnchor
      t.sceneDirty = true
      if t.rootId != NoNode:
        t.markDirty(t.rootId, dfSelfPaint or dfSelfHits)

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
        let needLayout = resized or scrolled or
          (rootDirtyBefore and (dfSelfLayout or dfSubLayout)) != 0
        let needHits = resized or scrolled or eng.topModalLayer > 0 or
          (rootDirtyBefore and (dfSelfHits or dfSubHits or dfSelfStructure or dfSubStructure)) != 0
        if needLayout:
          inc t.stats.layoutPasses
          measure(rootLive, width, height)
          if rootLive.fill:
            rootLive.w = width
            rootLive.h = height
          arrangeRoot(rootLive, width, height)
          if applyScrollOffsets(rootLive, eng):
            arrangeRoot(rootLive, width, height)

        inc t.stats.paintPasses
        t.paintRetainedNode(t.rootId, c)

        if needHits or eng.hits.len == 0:
          eng.hits.setLen(0)
          eng.scrollRegions.setLen(0)
          eng.hoverRects.clear()
          eng.hoverLayers.clear()
          eng.topModalLayer = 0
          collectHits(rootLive, eng, Rect(x: 0, y: 0, w: width, h: height), 0)

    # Render & hit-collect any mounted retained overlays above the root tree.
    if t.overlayIds.len > 0:
      var layer = 0
      let ovNeedHits = resized or scrolled or eng.hits.len == 0 or
        (t.rootId != NoNode and
         (t.nodes[int(t.rootId)].dirty and (dfSelfHits or dfSubHits)) != 0) or true
      if ovNeedHits and t.rootId != NoNode and t.liveNodes[int(t.rootId)] != nil:
        eng.hits.setLen(0)
        eng.scrollRegions.setLen(0)
        eng.hoverRects.clear()
        eng.hoverLayers.clear()
        eng.topModalLayer = 0
        collectHits(t.liveNodes[int(t.rootId)], eng,
                    Rect(x: 0, y: 0, w: width, h: height), 0)
      for ovId in t.overlayIds:
        if ovId == NoNode or int(ovId) >= t.nodes.len or not t.nodes[int(ovId)].alive:
          continue
        inc layer
        t.syncLiveTree(ovId)
        let ovLive = t.liveNodes[int(ovId)]
        if ovLive == nil:
          continue
        measure(ovLive, width, height)
        ovLive.w = width
        ovLive.h = height
        arrangeRoot(ovLive, width, height)
        if ovLive.modalOverlay:
          c.scene.rect(Rect(x: 0, y: 0, w: width, h: height),
                       effectiveTheme(eng).scrimColor())
          eng.topModalLayer = layer
        t.nodes[int(ovId)].painted = false
        t.paintRetainedNode(ovId, c)
        collectHits(ovLive, eng, Rect(x: 0, y: 0, w: width, h: height), layer)

    if applyFocusRequest(eng):
      t.sceneDirty = true
    else:
      t.sceneDirty = false

    t.cachedScene = move c.scene
    t.hasCachedScene = true
    inc t.commitSeq
    result = true
  finally:
    gRuntime = prevRt

proc render*(t: RetainedTree, view: proc() {.closure.},
             width, height: float32): Scene =
  discard t.renderInPlace(view, width, height)
  result = t.cachedScene
