## Fine-grained reactive signal graph (SolidJS 2 / MyGo 1.0 style).
##
## Signals hold state, Memos derive cached values, Effects react to changes,
## and Owners form a hierarchical disposal tree. Steady-state updates reuse
## dependency links with zero allocations and flush in owner-depth order so
## disposed subtrees never recompute.

import ../platform/[firewall, loop]

type
  NodeKind* = enum
    rnSignal
    rnMemo
    rnEffect

  NodeFlag* = enum
    nfDirty
    nfQueued
    nfRunning
    nfDisposed
    nfWritable

  DiagnosticEntry* = object
    kind*: string
    label*: string

  Link* = ref object
    source*: ReactiveNode
    reader*: ReactiveNode
    version*: uint64
    nextDep*: Link
    prevSub* {.cursor.}: Link
    nextSub*: Link

  ReactiveNode* = ref object of RootObj
    kind*: NodeKind
    flags*: set[NodeFlag]
    version*: uint64
    epoch*: uint64
    runId*: uint64
    depth*: int32
    label*: string
    owner* {.cursor.}: Owner
    inner*: Owner
    subs*: Link
    subsTail* {.cursor.}: Link
    deps*: Link
    depsTail* {.cursor.}: Link
    compute*: proc(): bool {.closure.}  ## Memo: returns true if value changed; Effect: runs side effect

  Owner* = ref object
    parent* {.cursor.}: Owner
    children*: seq[Owner]
    cleanups*: seq[proc() {.closure.}]
    nodes*: seq[ReactiveNode]
    depth*: int32
    disposed*: bool
    onLoading*: proc(pending: bool) {.closure.}
    onError*: proc(msg: string, reset: proc() {.closure.}) {.closure.}

  ReactiveRuntime* = ref object
    epoch*: uint64
    runSeq*: uint64
    batchDepth*: int
    flushing*: bool
    currentObserver*: ReactiveNode
    currentOwner*: Owner
    inViewBuild*: bool
    queue*: seq[ReactiveNode]
    onNotify*: proc() {.closure.}
    cycleOverflows*: int
    trackDiagnostics*: bool
    untrackedReads*: seq[DiagnosticEntry]
    staticEffects*: seq[DiagnosticEntry]
    ownedWrites*: seq[DiagnosticEntry]

  Signal*[T] = ref object of ReactiveNode
    val: T
    eq: proc(a, b: T): bool {.closure.}

  Memo*[T] = ref object of ReactiveNode
    val: T
    initialized: bool
    fn: proc(): T {.closure.}
    eq: proc(a, b: T): bool {.closure.}

var gRuntime* = ReactiveRuntime()

proc currentRuntime*(): ReactiveRuntime {.inline.} =
  if gRuntime == nil:
    gRuntime = ReactiveRuntime()
  gRuntime

proc resetRuntime*(rt: ReactiveRuntime = nil) =
  ## Reset the active reactive runtime (useful for isolated tests).
  gRuntime = if rt != nil: rt else: ReactiveRuntime()

proc clearDiagnostics*(rt: ReactiveRuntime = currentRuntime()) =
  rt.untrackedReads.setLen(0)
  rt.staticEffects.setLen(0)
  rt.ownedWrites.setLen(0)

# --- Internal link management ----------------------------------------------

proc detachSub(source: ReactiveNode, l: Link) {.inline.} =
  if l.prevSub != nil:
    l.prevSub.nextSub = l.nextSub
  else:
    source.subs = l.nextSub
  if l.nextSub != nil:
    l.nextSub.prevSub = l.prevSub
  else:
    source.subsTail = l.prevSub
  l.prevSub = nil
  l.nextSub = nil

proc attachSub(source: ReactiveNode, l: Link) {.inline.} =
  l.prevSub = source.subsTail
  l.nextSub = nil
  if source.subsTail != nil:
    source.subsTail.nextSub = l
  else:
    source.subs = l
  source.subsTail = l

proc unlinkTrailingDeps(reader: ReactiveNode) =
  var cur = if reader.depsTail != nil: reader.depsTail.nextDep else: reader.deps
  if reader.depsTail != nil:
    reader.depsTail.nextDep = nil
  else:
    reader.deps = nil
  while cur != nil:
    let next = cur.nextDep
    if cur.source != nil:
      detachSub(cur.source, cur)
    cur.source = nil
    cur.reader = nil
    cur.nextDep = nil
    cur = next

proc unlinkAllDeps(reader: ReactiveNode) =
  reader.depsTail = nil
  unlinkTrailingDeps(reader)

proc trackRead*(source: ReactiveNode) =
  let rt = currentRuntime()
  let obs = rt.currentObserver
  if obs == nil:
    if rt.trackDiagnostics and rt.inViewBuild and rt.currentOwner != nil:
      rt.untrackedReads.add DiagnosticEntry(
        kind: "untracked_read",
        label: if source.label.len > 0: source.label else: "signal"
      )
    return
  if nfDisposed in obs.flags or nfDisposed in source.flags:
    return

  # Fast path: reuse existing link in order for zero steady-state allocation.
  let nextExpected = if obs.depsTail != nil: obs.depsTail.nextDep else: obs.deps
  if nextExpected != nil and nextExpected.source == source:
    nextExpected.version = source.version
    obs.depsTail = nextExpected
    return

  # Check if already tracked in this run to avoid duplicate links.
  var scan = obs.deps
  while scan != nil:
    if scan.source == source:
      scan.version = source.version
      if obs.depsTail == nil:
        obs.depsTail = scan
      return
    if scan == obs.depsTail:
      break
    scan = scan.nextDep

  let l = Link(source: source, reader: obs, version: source.version)
  attachSub(source, l)
  if obs.depsTail != nil:
    l.nextDep = obs.depsTail.nextDep
    obs.depsTail.nextDep = l
  else:
    l.nextDep = obs.deps
    obs.deps = l
  obs.depsTail = l

# --- Owner & lifecycle -----------------------------------------------------

proc newOwner*(parent: Owner = nil): Owner =
  let d = if parent != nil: parent.depth + 1 else: 0'i32
  result = Owner(parent: parent, depth: d)
  if parent != nil and not parent.disposed:
    parent.children.add result

proc dispose*(owner: Owner)

proc disposeNode(n: ReactiveNode) =
  if n == nil or nfDisposed in n.flags:
    return
  incl(n.flags, nfDisposed)
  excl(n.flags, nfDirty)
  excl(n.flags, nfQueued)
  if n.inner != nil:
    dispose(n.inner)
    n.inner = nil
  unlinkAllDeps(n)
  # Detach any downstream links pointing to this node.
  var s = n.subs
  while s != nil:
    let next = s.nextSub
    s.source = nil
    s.prevSub = nil
    s.nextSub = nil
    s = next
  n.subs = nil
  n.subsTail = nil
  n.compute = nil
  n.owner = nil

proc dispose*(owner: Owner) =
  if owner == nil or owner.disposed:
    return
  owner.disposed = true
  # Dispose children in reverse order.
  for i in countdown(owner.children.high, 0):
    dispose(owner.children[i])
  owner.children.setLen(0)
  # Run cleanups in LIFO order.
  for i in countdown(owner.cleanups.high, 0):
    let fn = owner.cleanups[i]
    if fn != nil:
      fn()
  owner.cleanups.setLen(0)
  # Dispose owned reactive nodes.
  for n in owner.nodes:
    disposeNode(n)
  owner.nodes.setLen(0)
  if owner.parent != nil and not owner.parent.disposed:
    let p = owner.parent
    for i in 0 ..< p.children.len:
      if p.children[i] == owner:
        p.children.delete(i)
        break
  owner.parent = nil

proc onCleanup*(fn: proc() {.closure.}) =
  let rt = currentRuntime()
  if rt.currentOwner != nil and not rt.currentOwner.disposed and fn != nil:
    rt.currentOwner.cleanups.add fn

proc runWithOwner*[T](owner: Owner, body: proc(): T): T =
  let rt = currentRuntime()
  let prev = rt.currentOwner
  rt.currentOwner = owner
  try:
    result = body()
  finally:
    rt.currentOwner = prev

proc runWithOwner*(owner: Owner, body: proc()) =
  let rt = currentRuntime()
  let prev = rt.currentOwner
  rt.currentOwner = owner
  try:
    body()
  finally:
    rt.currentOwner = prev

proc createRoot*(body: proc(disposeFn: proc() {.closure.})) =
  let owner = newOwner(nil)
  let disposeFn = proc() = dispose(owner)
  runWithOwner(owner, proc() = body(disposeFn))

proc untrack*[T](body: proc(): T): T =
  let rt = currentRuntime()
  let prevObs = rt.currentObserver
  let prevBuild = rt.inViewBuild
  rt.currentObserver = nil
  rt.inViewBuild = false
  try:
    result = body()
  finally:
    rt.currentObserver = prevObs
    rt.inViewBuild = prevBuild

proc untrack*(body: proc()) =
  let rt = currentRuntime()
  let prevObs = rt.currentObserver
  let prevBuild = rt.inViewBuild
  rt.currentObserver = nil
  rt.inViewBuild = false
  try:
    body()
  finally:
    rt.currentObserver = prevObs
    rt.inViewBuild = prevBuild

# --- Scheduling & flush ----------------------------------------------------

proc enqueue(rt: ReactiveRuntime, n: ReactiveNode) =
  if nfDisposed in n.flags or nfQueued in n.flags:
    return
  incl(n.flags, nfQueued)
  rt.queue.add n

proc markSubscribers*(rt: ReactiveRuntime, source: ReactiveNode) =
  var l = source.subs
  while l != nil:
    let next = l.nextSub
    let r = l.reader
    if r != nil and nfDisposed notin r.flags:
      incl(r.flags, nfDirty)
      if r.kind == rnEffect:
        enqueue(rt, r)
      elif r.kind == rnMemo:
        if r.subs != nil:
          enqueue(rt, r)
        else:
          # Lazy memo with no active subscribers: propagate dirty marker only.
          markSubscribers(rt, r)
    l = next

proc depsChanged(n: ReactiveNode): bool =
  var l = n.deps
  while l != nil:
    if l.source != nil and l.source.version != l.version:
      return true
    l = l.nextDep
  false

proc runComputation(rt: ReactiveRuntime, n: ReactiveNode): bool =
  if nfDisposed in n.flags or nfRunning in n.flags:
    return false
  if n.compute == nil:
    return false
  incl(n.flags, nfRunning)
  excl(n.flags, nfDirty)
  if n.inner != nil:
    dispose(n.inner)
    n.inner = nil
  let childOwner = newOwner(n.owner)
  n.inner = childOwner
  inc rt.runSeq
  n.runId = rt.runSeq
  n.depsTail = nil

  let prevObs = rt.currentObserver
  let prevOwner = rt.currentOwner
  let prevBuild = rt.inViewBuild
  rt.currentObserver = n
  rt.currentOwner = childOwner
  rt.inViewBuild = false
  try:
    result = n.compute()
  finally:
    unlinkTrailingDeps(n)
    rt.currentObserver = prevObs
    rt.currentOwner = prevOwner
    rt.inViewBuild = prevBuild
    excl(n.flags, nfRunning)
    n.epoch = rt.epoch

proc flush*(rt: ReactiveRuntime = currentRuntime()) =
  requireMainThread("reactive.flush")
  if rt.flushing or rt.batchDepth > 0:
    return
  rt.flushing = true
  var didWork = false
  try:
    var safety = 0
    while rt.queue.len > 0:
      inc safety
      if safety > 100_000:
        for pending in rt.queue:
          if pending != nil:
            excl(pending.flags, nfQueued)
        rt.queue.setLen(0)
        inc rt.cycleOverflows
        platformLog(pllError, "reactive.flush",
          "reactive flush exceeded 100000 iterations (possible reactive cycle); cleared pending queue")
        break
      # Pick shallowest depth first (owners flush before owned children).
      var bestIdx = 0
      var bestDepth = rt.queue[0].depth
      for i in 1 ..< rt.queue.len:
        if rt.queue[i].depth < bestDepth:
          bestDepth = rt.queue[i].depth
          bestIdx = i
      let n = rt.queue[bestIdx]
      rt.queue.delete(bestIdx)
      excl(n.flags, nfQueued)
      if nfDisposed in n.flags:
        continue
      if nfDirty notin n.flags:
        continue
      if n.deps != nil and not depsChanged(n):
        excl(n.flags, nfDirty)
        continue
      didWork = true
      if n.kind == rnMemo:
        let changed = runComputation(rt, n)
        if changed:
          inc n.version
          markSubscribers(rt, n)
      elif n.kind == rnEffect:
        discard runComputation(rt, n)
  finally:
    rt.flushing = false
  if didWork and rt.onNotify != nil:
    rt.onNotify()

proc batch*(body: proc()) =
  let rt = currentRuntime()
  inc rt.batchDepth
  try:
    body()
  finally:
    dec rt.batchDepth
    if rt.batchDepth == 0:
      flush(rt)

# --- Signal[T] -------------------------------------------------------------

proc newSignal*[T](initial: T, label: string = "",
                   eq: proc(a, b: T): bool {.closure.} = nil): Signal[T] =
  requireMainThread("newSignal")
  let rt = currentRuntime()
  result = Signal[T](
    kind: rnSignal,
    version: 1,
    val: initial,
    label: label,
    eq: eq,
    owner: rt.currentOwner
  )
  if rt.currentOwner != nil and not rt.currentOwner.disposed:
    rt.currentOwner.nodes.add result

proc allowOwnedWrite*[T](s: Signal[T]): Signal[T] {.discardable.} =
  incl(s.flags, nfWritable)
  s

proc peek*[T](s: Signal[T]): T {.inline.} =
  s.val

proc get*[T](s: Signal[T]): T {.inline.} =
  trackRead(s)
  s.val

proc set*[T](s: Signal[T], value: T) =
  requireMainThread("Signal.set")
  let rt = currentRuntime()
  if rt.trackDiagnostics and nfWritable notin s.flags and
     (rt.currentObserver != nil or rt.inViewBuild):
    rt.ownedWrites.add DiagnosticEntry(
      kind: "owned_write",
      label: if s.label.len > 0: s.label else: "signal"
    )
  let same =
    if s.eq != nil: s.eq(s.val, value)
    else:
      when compiles(s.val == value):
        s.val == value
      else:
        false
  if same:
    return
  s.val = value
  inc s.version
  inc rt.epoch
  markSubscribers(rt, s)
  flush(rt)

proc update*[T](s: Signal[T], fn: proc(cur: T): T) =
  s.set(fn(s.peek()))

# --- Memo[T] ---------------------------------------------------------------

proc newMemo*[T](fn: proc(): T {.closure.}, label: string = "",
                 eq: proc(a, b: T): bool {.closure.} = nil): Memo[T] =
  let rt = currentRuntime()
  let m = Memo[T](
    kind: rnMemo,
    flags: {nfDirty},
    version: 0,
    label: label,
    fn: fn,
    eq: eq,
    owner: rt.currentOwner,
    depth: if rt.currentOwner != nil: rt.currentOwner.depth else: 0'i32
  )
  let mc {.cursor.} = m
  m.compute = proc(): bool =
    let nextVal = mc.fn()
    if not mc.initialized:
      mc.val = nextVal
      mc.initialized = true
      return true
    let same =
      if mc.eq != nil: mc.eq(mc.val, nextVal)
      else:
        when compiles(mc.val == nextVal):
          mc.val == nextVal
        else:
          false
    if same:
      return false
    mc.val = nextVal
    true
  if rt.currentOwner != nil and not rt.currentOwner.disposed:
    rt.currentOwner.nodes.add m
  m

proc ensureMemo[T](m: Memo[T]) =
  let rt = currentRuntime()
  if not m.initialized or (nfDirty in m.flags and (m.epoch != rt.epoch or depsChanged(m))):
    let changed = runComputation(rt, m)
    if changed:
      inc m.version
  elif nfDirty in m.flags:
    excl(m.flags, nfDirty)

proc peek*[T](m: Memo[T]): T =
  ensureMemo(m)
  m.val

proc get*[T](m: Memo[T]): T =
  ensureMemo(m)
  trackRead(m)
  m.val

# --- Effect & Watch --------------------------------------------------------

proc createEffect*(fn: proc() {.closure.}, label: string = ""): ReactiveNode {.discardable.} =
  requireMainThread("createEffect")
  let rt = currentRuntime()
  let e = ReactiveNode(
    kind: rnEffect,
    flags: {nfDirty},
    label: label,
    owner: rt.currentOwner,
    depth: if rt.currentOwner != nil: rt.currentOwner.depth else: 0'i32
  )
  e.compute = proc(): bool =
    fn()
    false
  if rt.currentOwner != nil and not rt.currentOwner.disposed:
    rt.currentOwner.nodes.add e
  discard runComputation(rt, e)
  if rt.trackDiagnostics and e.deps == nil:
    rt.staticEffects.add DiagnosticEntry(
      kind: "static_effect",
      label: if label.len > 0: label else: "effect"
    )
  e

proc watch*[T](source: proc(): T {.closure.},
               apply: proc(v: T) {.closure.},
               label: string = ""): ReactiveNode {.discardable.} =
  ## Track `source` reactively; run `apply` untracked whenever source changes.
  var hasPrev = false
  var prevVal: T
  createEffect(proc() =
    let nextVal = source()
    let changed =
      if not hasPrev: true
      else:
        when compiles(prevVal == nextVal):
          prevVal != nextVal
        else:
          true
    if changed:
      prevVal = nextVal
      hasPrev = true
      untrack proc() = apply(nextVal)
  , label = if label.len > 0: label else: "watch")
