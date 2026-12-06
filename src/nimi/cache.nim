## Generic O(1) LRU cache with entry-count and optional byte-budget limits.
##
## Used by text measurement/layout caches and all three CPU image renderers
## (`render/cg`, `render/cairo`, `platform/windows/graphics`) so evictions
## drop only the least-recently-used entries instead of flushing the whole cache.

import std/tables

type
  LruNode[K, V] = object
    key: K
    val: V
    sizeBytes: int64
    prev, next: int
    alive: bool

  LruCache*[K, V] = object
    index: Table[K, int]
    nodes: seq[LruNode[K, V]]
    freeSlots: seq[int]
    head: int            ## Most-recently-used slot (-1 when empty)
    tail: int            ## Least-recently-used slot (-1 when empty)
    maxEntries*: int
    maxBytes*: int64     ## <= 0 disables byte budget
    totalBytes*: int64
    initialized: bool

proc initLruCache*[K, V](maxEntries: int, maxBytes: int64 = 0): LruCache[K, V] =
  LruCache[K, V](
    head: -1,
    tail: -1,
    maxEntries: max(1, maxEntries),
    maxBytes: max(0'i64, maxBytes),
    initialized: true)

proc ensureInit[K, V](c: var LruCache[K, V], defaultEntries = 128,
                      defaultBytes: int64 = 0) {.inline.} =
  if not c.initialized:
    c.head = -1
    c.tail = -1
    c.maxEntries = max(1, defaultEntries)
    c.maxBytes = max(0'i64, defaultBytes)
    c.initialized = true

proc len*[K, V](c: LruCache[K, V]): int {.inline.} =
  c.index.len

proc bytes*[K, V](c: LruCache[K, V]): int64 {.inline.} =
  c.totalBytes

proc unlink[K, V](c: var LruCache[K, V], slot: int) {.inline.} =
  let p = c.nodes[slot].prev
  let n = c.nodes[slot].next
  if p >= 0: c.nodes[p].next = n
  else: c.head = n
  if n >= 0: c.nodes[n].prev = p
  else: c.tail = p
  c.nodes[slot].prev = -1
  c.nodes[slot].next = -1

proc linkHead[K, V](c: var LruCache[K, V], slot: int) {.inline.} =
  c.nodes[slot].prev = -1
  c.nodes[slot].next = c.head
  if c.head >= 0:
    c.nodes[c.head].prev = slot
  else:
    c.tail = slot
  c.head = slot

proc evictTail[K, V](c: var LruCache[K, V],
                     onEvict: proc(v: var V) {.closure.}) =
  if c.tail < 0:
    return
  let slot = c.tail
  c.unlink(slot)
  c.index.del(c.nodes[slot].key)
  c.totalBytes = max(0'i64, c.totalBytes - c.nodes[slot].sizeBytes)
  if onEvict != nil:
    onEvict(c.nodes[slot].val)
  c.nodes[slot].alive = false
  c.nodes[slot].key = default(K)
  c.nodes[slot].val = default(V)
  c.nodes[slot].sizeBytes = 0
  c.freeSlots.add slot

proc get*[K, V](c: var LruCache[K, V], key: K, outVal: var V): bool =
  if not c.initialized:
    return false
  let slot = c.index.getOrDefault(key, -1)
  if slot < 0:
    return false
  if slot != c.head:
    c.unlink(slot)
    c.linkHead(slot)
  outVal = c.nodes[slot].val
  true

proc enforceLimits*[K, V](c: var LruCache[K, V],
                          onEvict: proc(v: var V) {.closure.} = nil) =
  if not c.initialized:
    return
  while c.index.len > c.maxEntries and c.tail >= 0:
    c.evictTail(onEvict)
  if c.maxBytes > 0:
    while c.totalBytes > c.maxBytes and c.index.len > 1 and c.tail >= 0:
      c.evictTail(onEvict)

proc put*[K, V](c: var LruCache[K, V], key: K, val: V, sizeBytes: int64 = 0,
                onEvict: proc(v: var V) {.closure.} = nil) =
  c.ensureInit()
  let itemBytes = max(0'i64, sizeBytes)
  let existingSlot = c.index.getOrDefault(key, -1)
  if existingSlot >= 0:
    let slot = existingSlot
    c.totalBytes = max(0'i64, c.totalBytes - c.nodes[slot].sizeBytes)
    if onEvict != nil:
      onEvict(c.nodes[slot].val)
    c.nodes[slot].val = val
    c.nodes[slot].sizeBytes = itemBytes
    c.totalBytes += itemBytes
    if slot != c.head:
      c.unlink(slot)
      c.linkHead(slot)
    c.enforceLimits(onEvict)
    return

  # Make room before inserting so the cache never temporarily exceeds limits.
  while c.index.len >= c.maxEntries and c.tail >= 0:
    c.evictTail(onEvict)
  if c.maxBytes > 0:
    while c.totalBytes + itemBytes > c.maxBytes and c.tail >= 0:
      c.evictTail(onEvict)

  var slot: int
  if c.freeSlots.len > 0:
    slot = c.freeSlots.pop()
    c.nodes[slot] = LruNode[K, V](
      key: key, val: val, sizeBytes: itemBytes, prev: -1, next: -1, alive: true)
  else:
    slot = c.nodes.len
    c.nodes.add LruNode[K, V](
      key: key, val: val, sizeBytes: itemBytes, prev: -1, next: -1, alive: true)
  c.index[key] = slot
  c.totalBytes += itemBytes
  c.linkHead(slot)

proc clear*[K, V](c: var LruCache[K, V],
                  onEvict: proc(v: var V) {.closure.} = nil) =
  if not c.initialized:
    return
  while c.tail >= 0:
    c.evictTail(onEvict)
  c.nodes.setLen(0)
  c.freeSlots.setLen(0)
  c.head = -1
  c.tail = -1
  c.totalBytes = 0

proc setLimits*[K, V](c: var LruCache[K, V], maxEntries: int, maxBytes: int64,
                      onEvict: proc(v: var V) {.closure.} = nil) =
  c.ensureInit(maxEntries, maxBytes)
  c.maxEntries = max(1, maxEntries)
  c.maxBytes = max(0'i64, maxBytes)
  c.enforceLimits(onEvict)
