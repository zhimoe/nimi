## Unified read-only semantic snapshot for native UI trees.
##
## Shared by headless `Tester`, opt-in live window automation (`-d:nimiAutomation`),
## and future OS accessibility bridges (NSAccessibility / UIA / AT-SPI).
## Dispatched actions validate node ID + generation so disposed or recycled nodes
## are rejected deterministically.

import std/[json, os, strutils]

import ./[input, node, retained_arena]
import ../scene/scene

type
  SemanticRole* = enum
    srRoot = "root"
    srGroup = "group"
    srText = "text"
    srButton = "button"
    srCheckbox = "checkbox"
    srRadio = "radio"
    srSwitch = "switch"
    srSlider = "slider"
    srProgress = "progress"
    srTextInput = "textInput"
    srTextArea = "textArea"
    srImage = "image"
    srScroll = "scroll"
    srOverlay = "overlay"

  SemanticAction* = enum
    saClick = "click"
    saFocus = "focus"
    saSetValue = "setValue"
    saScroll = "scroll"

  SemanticNode* = object
    id*: uint32
    generation*: uint32
    parentId*: uint32
    role*: SemanticRole
    key*: string
    name*: string
    value*: string
    bounds*: Rect
    focused*: bool
    disabled*: bool
    checked*: bool
    mixed*: bool
    selected*: bool
    invalid*: bool
    readOnly*: bool
    busy*: bool
    modal*: bool
    secret*: bool
    valueNum*: float32
    minValue*: float32
    maxValue*: float32
    actions*: set[SemanticAction]

  SemanticTree* = object
    commitSeq*: uint64
    windowId*: uint64
    focusedNodeId*: uint32
    nodes*: seq[SemanticNode]

proc roleForNode(n: Node): SemanticRole =
  if n == nil:
    return srGroup
  if n.modalOverlay:
    return srOverlay
  case n.kind
  of nkColumn, nkRow, nkCustom, nkDivider: srGroup
  of nkText, nkRichText: srText
  of nkButton, nkButtonBase: srButton
  of nkCheckbox: srCheckbox
  of nkRadio: srRadio
  of nkSwitch: srSwitch
  of nkSlider: srSlider
  of nkProgress: srProgress
  of nkInput:
    if n.multiline: srTextArea else: srTextInput
  of nkImage: srImage
  of nkScroll: srScroll

proc isSecretInput(n: Node): bool =
  if n == nil or n.kind != nkInput:
    return false
  if n.secret:
    return true
  # Heuristic fallback: masked displayText (e.g., bullets) distinct from raw text.
  n.displayText.len > 0 and n.text.len > 0 and n.displayText != n.text

proc nameForNode(n: Node): string =
  if n == nil:
    return ""
  case n.kind
  of nkText, nkButton, nkButtonBase, nkCheckbox, nkRadio, nkSwitch:
    n.text
  of nkRichText:
    var parts: seq[string]
    for r in n.richRuns:
      parts.add r.text
    parts.join("")
  of nkInput:
    if n.placeholder.len > 0: n.placeholder else: n.key
  of nkImage:
    if n.imagePath.len > 0: extractFilename(n.imagePath) else: n.key
  else:
    n.key

proc makeSemanticNode(id, gen, parentId: uint32, n: Node,
                      engine: Engine, occluded: bool): SemanticNode =
  let role = roleForNode(n)
  let secret = isSecretInput(n)
  let focused = engine != nil and n.key.len > 0 and engine.focusedKey == n.key
  var actions: set[SemanticAction]
  if not n.disabled and not occluded:
    if not n.busy and (n.onClick != nil or n.onActivate != nil or
        n.kind in {nkButton, nkButtonBase, nkCheckbox, nkRadio, nkSwitch}):
      actions.incl saClick
    if n.focusable or n.tabStop or n.kind == nkInput:
      actions.incl saFocus
    if n.kind == nkInput and not n.readOnly and n.onText != nil:
      actions.incl saSetValue
    if n.kind == nkScroll or (n.kind == nkInput and n.multiline):
      actions.incl saScroll

  var val = ""
  if n.kind == nkInput:
    val = if secret: "" else: n.text
  elif n.kind in {nkSlider, nkProgress}:
    val = $n.value

  SemanticNode(
    id: id,
    generation: gen,
    parentId: parentId,
    role: role,
    key: n.key,
    name: nameForNode(n),
    value: val,
    bounds: Rect(x: n.x, y: n.y, w: n.w, h: n.h),
    focused: focused,
    disabled: n.disabled,
    checked: n.checked,
    mixed: n.mixed,
    selected: n.selected,
    invalid: n.invalid,
    readOnly: n.readOnly,
    busy: n.busy,
    modal: n.modalOverlay,
    secret: secret,
    valueNum: n.value,
    minValue: n.minValue,
    maxValue: n.maxValue,
    actions: actions,
  )

proc collectRetained(tree: RetainedTree, id, parentId: uint32,
                     occluded: bool, outTree: var SemanticTree) =
  if id == NoNode or int(id) >= tree.nodes.len:
    return
  let rn = tree.nodes[int(id)]
  if not rn.alive:
    return
  var nextParent = parentId
  var nextOccluded = occluded
  if rn.kind != rkGroup:
    let live = tree.liveNodes[int(id)]
    if live != nil:
      if live.modalOverlay:
        nextOccluded = false
      var sn = makeSemanticNode(id, rn.gen, parentId, live, tree.engine, nextOccluded)
      if id == tree.rootId:
        sn.role = srRoot
      if sn.focused:
        outTree.focusedNodeId = id
      outTree.nodes.add sn
      nextParent = id
  var child = rn.first
  while child != NoNode:
    collectRetained(tree, child, nextParent, nextOccluded, outTree)
    child = tree.nodes[int(child)].next

proc buildSemantics*(tree: RetainedTree, windowId: uint64 = 0): SemanticTree =
  ## Export a read-only semantic snapshot of the retained UI tree.
  result = SemanticTree(windowId: windowId)
  if tree == nil or tree.rootId == NoNode:
    return
  result.commitSeq = tree.commitSeq
  let topModal = if tree.engine != nil: tree.engine.topModalLayer else: 0
  collectRetained(tree, tree.rootId, NoNode, topModal > 0, result)
  var layer = 0
  for ovId in tree.overlayIds:
    if ovId == NoNode or int(ovId) >= tree.nodes.len or not tree.nodes[int(ovId)].alive:
      continue
    inc layer
    collectRetained(tree, ovId, NoNode, layer < topModal, result)

proc collectImmediate(n: Node, parentId: uint32, gen: uint32,
                      engine: Engine, occluded: bool,
                      nextId: var uint32, outTree: var SemanticTree) =
  if n == nil:
    return
  inc nextId
  let myId = nextId
  var sn = makeSemanticNode(myId, gen, parentId, n, engine, occluded)
  if parentId == NoNode and not n.modalOverlay:
    sn.role = srRoot
  if sn.focused:
    outTree.focusedNodeId = myId
  outTree.nodes.add sn
  for ch in n.children:
    collectImmediate(ch, myId, gen, engine, occluded, nextId, outTree)

proc buildSemantics*(root: Node, overlays: seq[Node], engine: Engine,
                     windowId: uint64 = 0): SemanticTree =
  ## Export a read-only semantic snapshot of an immediate-mode UI tree.
  let seqNo = if engine != nil: engine.frameCounter else: 0'u64
  result = SemanticTree(commitSeq: seqNo, windowId: windowId)
  let gen = uint32(seqNo and 0xFFFF_FFFF'u64)
  let topModal = if engine != nil: engine.topModalLayer else: 0
  var nextId = 0'u32
  if root != nil:
    collectImmediate(root, NoNode, gen, engine, topModal > 0, nextId, result)
  var layer = 0
  for ov in overlays:
    inc layer
    collectImmediate(ov, NoNode, gen, engine, layer < topModal, nextId, result)

proc findByKey*(tree: SemanticTree, key: string): int =
  if key.len == 0:
    return -1
  for i, n in tree.nodes:
    if n.key == key:
      return i
  -1

proc findByName*(tree: SemanticTree, name: string,
                 role: SemanticRole = srRoot): int =
  for i, n in tree.nodes:
    if n.name == name and (role == srRoot or n.role == role):
      return i
  -1

proc findById*(tree: SemanticTree, id: uint32): int =
  for i, n in tree.nodes:
    if n.id == id:
      return i
  -1

proc toJson*(n: SemanticNode): JsonNode =
  var acts = newJArray()
  for a in SemanticAction:
    if a in n.actions:
      acts.add %($a)
  result = %*{
    "id": n.id,
    "generation": n.generation,
    "parentId": n.parentId,
    "role": $n.role,
    "key": n.key,
    "name": n.name,
    "value": n.value,
    "bounds": {"x": n.bounds.x, "y": n.bounds.y, "w": n.bounds.w, "h": n.bounds.h},
    "focused": n.focused,
    "disabled": n.disabled,
    "checked": n.checked,
    "mixed": n.mixed,
    "selected": n.selected,
    "invalid": n.invalid,
    "readOnly": n.readOnly,
    "busy": n.busy,
    "modal": n.modal,
    "secret": n.secret,
    "actions": acts,
  }

proc toJson*(tree: SemanticTree): JsonNode =
  var arr = newJArray()
  for n in tree.nodes:
    arr.add n.toJson()
  %*{
    "commitSeq": tree.commitSeq,
    "windowId": tree.windowId,
    "focusedNodeId": tree.focusedNodeId,
    "nodes": arr,
  }

proc performActionOnLive(engine: Engine, live: Node, action: SemanticAction,
                         text: string, scrollDy: float32): bool =
  if engine == nil or live == nil or live.disabled:
    return false
  case action
  of saClick:
    if live.key.len > 0 and engine.clickKey(live.key):
      return true
    if live.w > 0 and live.h > 0:
      let cx = live.x + live.w * 0.5'f32
      let cy = live.y + live.h * 0.5'f32
      engine.handleMouseDown(cx, cy)
      engine.handleMouseUp(cx, cy)
      return true
    if live.onClick != nil:
      live.onClick()
      return true
    if live.onActivate != nil:
      live.onActivate()
      return true
    false
  of saFocus:
    if live.key.len == 0:
      return false
    engine.focusRequest = live.key
    engine.focusedKey = live.key
    if live.kind == nkInput:
      engine.caretKey = live.key
      engine.caretPos = live.text.len
      engine.selectionAnchor = live.text.len
    notifyFrame(engine)
    true
  of saSetValue:
    if live.kind != nkInput or live.readOnly or live.onText == nil:
      return false
    if live.key.len > 0:
      engine.focusRequest = live.key
      engine.focusedKey = live.key
      engine.caretKey = live.key
    live.text = text
    live.onText(text)
    engine.caretPos = text.len
    engine.selectionAnchor = text.len
    notifyFrame(engine)
    true
  of saScroll:
    let cx = live.x + live.w * 0.5'f32
    let cy = live.y + live.h * 0.5'f32
    engine.handleScroll(cx, cy, scrollDy)
    true

proc dispatchSemanticAction*(tree: RetainedTree, nodeId, generation: uint32,
                             action: SemanticAction, text = "",
                             scrollDy = 0'f32): bool =
  ## Execute a semantic action against a retained node, rejecting stale generations
  ## or actions disallowed by the current snapshot (e.g. disabled / modal-occluded).
  if tree == nil or nodeId == NoNode or int(nodeId) >= tree.nodes.len:
    return false
  let rn = tree.nodes[int(nodeId)]
  if not rn.alive or rn.gen != generation:
    return false
  let snap = buildSemantics(tree)
  let idx = snap.findById(nodeId)
  if idx < 0 or action notin snap.nodes[idx].actions:
    return false
  let live = tree.liveNodes[int(nodeId)]
  performActionOnLive(tree.engine, live, action, text, scrollDy)

proc findNodeByDfsId(n: Node, targetId: uint32, curId: var uint32): Node =
  if n == nil:
    return nil
  inc curId
  if curId == targetId:
    return n
  for ch in n.children:
    let hit = findNodeByDfsId(ch, targetId, curId)
    if hit != nil:
      return hit
  nil

proc dispatchSemanticAction*(engine: Engine, nodeId, generation: uint32,
                             action: SemanticAction, text = "",
                             scrollDy = 0'f32): bool =
  ## Execute a semantic action against the latest immediate-mode frame.
  if engine == nil or nodeId == NoNode:
    return false
  let curGen = uint32(engine.frameCounter and 0xFFFF_FFFF'u64)
  if generation != curGen:
    return false
  let snap = buildSemantics(engine.lastRoot, engine.lastOverlays, engine)
  let idx = snap.findById(nodeId)
  if idx < 0 or action notin snap.nodes[idx].actions:
    return false
  var curId = 0'u32
  var live = findNodeByDfsId(engine.lastRoot, nodeId, curId)
  if live == nil:
    for ov in engine.lastOverlays:
      live = findNodeByDfsId(ov, nodeId, curId)
      if live != nil:
        break
  performActionOnLive(engine, live, action, text, scrollDy)
