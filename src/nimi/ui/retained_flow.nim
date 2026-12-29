## Reactive control-flow primitives (`show`, `forEach`, `dynamic`, `asyncBoundary`).

import std/tables

import ../reactive
import ./retained_arena

proc show*(cond: proc(): bool {.closure.},
           thenBody: proc() {.closure.},
           elseBody: proc() {.closure.} = nil) =
  ## Conditionally mounts `thenBody` or `elseBody` inside a logical `rkGroup`.
  ## Re-mounts only when the boolean condition flips.
  let t = currentTree()
  doAssert t != nil, "show() must be called inside a retained uiView"
  let groupId = t.allocNode(rkGroup, nil)
  t.attachToCurrentParent(groupId)
  let tc {.cursor.} = t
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
      tc.clearChildren(groupId)
      let body = if cur: thenBody else: elseBody
      if body != nil:
        branchOwner = newOwner(tc.rootOwner)
        let prevTree = gActiveTree
        gActiveTree = tc
        tc.parentStack.add groupId
        let rt = currentRuntime()
        let prevBuild = rt.inViewBuild
        rt.inViewBuild = true
        try:
          runWithOwner(branchOwner, body)
        finally:
          rt.inViewBuild = prevBuild
          discard tc.parentStack.pop()
          gActiveTree = prevTree
  , label = "show")

proc show*(cond: Signal[bool],
           thenBody: proc() {.closure.},
           elseBody: proc() {.closure.} = nil) =
  show(proc(): bool = cond.get(), thenBody, elseBody)

proc show*(cond: Memo[bool],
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
  let tc {.cursor.} = t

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
          let slotId = tc.allocNode(rkGroup, nil)
          let rowOwner = newOwner(tc.rootOwner)
          let prevTree = gActiveTree
          gActiveTree = tc
          tc.parentStack.add slotId
          let rt = currentRuntime()
          let prevBuild = rt.inViewBuild
          rt.inViewBuild = true
          try:
            runWithOwner(rowOwner, proc() = rowBody(curItem))
          finally:
            rt.inViewBuild = prevBuild
            discard tc.parentStack.pop()
            gActiveTree = prevTree
          tables.`[]=`(mounted, k, RowEntry(slotId: slotId, owner: rowOwner))
          ordered.add slotId

      var removed: seq[K]
      for k in tables.keys(mounted):
        if not tables.hasKey(nextKeys, k):
          removed.add k
      for k in removed:
        let entry = tables.`[]`(mounted, k)
        dispose(entry.owner)
        tc.removeSubtree(entry.slotId)
        tables.del(mounted, k)

      tc.nodes[int(groupId)].first = NoNode
      tc.nodes[int(groupId)].last = NoNode
      for slotId in ordered:
        tc.nodes[int(slotId)].parent = groupId
        let lastId = tc.nodes[int(groupId)].last
        tc.nodes[int(slotId)].prev = lastId
        tc.nodes[int(slotId)].next = NoNode
        if lastId != NoNode:
          tc.nodes[int(lastId)].next = slotId
        else:
          tc.nodes[int(groupId)].first = slotId
        tc.nodes[int(groupId)].last = slotId
      tc.markDirty(groupId, dfSelfLayout or dfSelfPaint or dfSelfHits or dfSelfStructure)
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
  let tc {.cursor.} = t
  var innerOwner: Owner = nil
  onCleanup proc() =
    if innerOwner != nil:
      dispose(innerOwner)
      innerOwner = nil
  createEffect(proc() =
    if innerOwner != nil:
      dispose(innerOwner)
      innerOwner = nil
    tc.clearChildren(groupId)
    innerOwner = newOwner(tc.rootOwner)
    let prevTree = gActiveTree
    gActiveTree = tc
    tc.parentStack.add groupId
    try:
      runWithOwner(innerOwner, body)
    finally:
      discard tc.parentStack.pop()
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
