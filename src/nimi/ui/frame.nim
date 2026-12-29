## Shared layout finalization, scroll clamping, key-state reaping, and focus
## application used by both `ui/context` (immediate) and `ui/retained_render`.

import std/tables

import ./[layout, node]

proc arrangeRoot*(n: Node, w, h: float32) =
  ## Arrange a root or overlay node while temporarily clearing `fixedW`/`fixedH`
  ## for `fill` nodes so they fill the exact viewport.
  let fw = n.fixedW
  let fh = n.fixedH
  if n.fill:
    n.fixedW = 0
    n.fixedH = 0
  arrange(n, 0, 0, w, h)
  n.fixedW = fw
  n.fixedH = fh

proc applyScrollOffsets*(n: Node, engine: Engine): bool =
  ## Clamp persisted scroll offsets against measured content dimensions and
  ## return true if any scroll viewport's `scrollY` changed (requiring re-arrange).
  if n == nil or engine == nil:
    return false
  if n.kind == nkScroll:
    let maxOff = max(0.0'f32, n.contentH - n.h)
    let off = max(0.0'f32, min(engine.scrollOffsets.getOrDefault(n.key, 0), maxOff))
    if off > 0 or engine.scrollOffsets.hasKey(n.key):
      engine.scrollOffsets[n.key] = off
    if n.scrollY != off:
      n.scrollY = off
      result = true
  elif n.kind == nkInput and n.multiline:
    let viewport = n.inputViewport()
    let maxOff = max(0.0'f32, viewport.contentH - viewport.height)
    let off = max(0.0'f32, min(engine.scrollOffsets.getOrDefault(n.key, 0), maxOff))
    if off > 0 or engine.scrollOffsets.hasKey(n.key):
      engine.scrollOffsets[n.key] = off
  for ch in n.children:
    if applyScrollOffsets(ch, engine):
      result = true

proc reapKeyState*(engine: Engine, key: string) =
  ## Release engine state tables associated with a removed dynamic widget key.
  if engine == nil or key.len == 0:
    return
  if key == engine.focusedKey or key == engine.caretKey:
    return
  engine.keyLastSeen.del(key)
  engine.scrollOffsets.del(key)
  engine.inputOffsets.del(key)
  engine.undoStacks.del(key)
  engine.redoStacks.del(key)

proc reapStaleKeyStates*(engine: Engine) =
  ## Periodically reap retained state for dynamic keys absent >120 frames.
  if engine == nil:
    return
  if engine.frameCounter mod 60 == 0 and engine.keyLastSeen.len > 256:
    let cutoff = if engine.frameCounter > 120: engine.frameCounter - 120 else: 0'u64
    var stale: seq[string]
    for k, seen in engine.keyLastSeen:
      if seen < cutoff and k != engine.focusedKey and k != engine.caretKey:
        stale.add k
    for k in stale:
      reapKeyState(engine, k)

proc applyFocusRequest*(engine: Engine): bool =
  ## Apply any pending `focusRequest` against the freshly collected hit regions.
  if engine == nil or engine.focusRequest.len == 0:
    return false
  for hit in engine.hits:
    if hit.key == engine.focusRequest and hit.layer >= engine.topModalLayer:
      engine.focusedKey = hit.key
      engine.focusVisible = true
      engine.manuallyScrolledInput = ""
      if hit.input:
        engine.caretKey = hit.key
        engine.caretPos = hit.text.len
        engine.selectionAnchor =
          if engine.focusSelectAll: 0 else: hit.text.len
      break
  engine.focusRequest = ""
  engine.focusSelectAll = false
  engine.notifyFrame()
  true
