## Paper-shredding simulation, ported from MyGo's Verlet strip model.
##
## This is renderer-independent: a native scene/Metal renderer or a WebView
## canvas can consume `ShredSim.strips`. Coordinates are in a local paper
## space; x spans 0..width, y is measured downward from the slot.

import std/math

type
  ShredPoint* = object
    x*, y*: float32
    px*, py*: float32

  ShredStrip* = object
    nodes*: seq[ShredPoint]
    center*: float32

  ShredConfig* = object
    width*: float32
    height*: float32
    lead*: float32
    speed*: float32
    count*: int
    segments*: int
    gravity*: float32
    damping*: float32
    step*: float32

  ShredSim* = ref object
    config*: ShredConfig
    strips*: seq[ShredStrip]
    elapsed*: float32
    lag*: float32

proc defaultShredConfig*(): ShredConfig =
  ShredConfig(
    width: 260.0,
    height: 190.0,
    lead: 24.0,
    speed: 175.0,
    count: 36,
    segments: 24,
    gravity: 700.0,
    damping: 0.994,
    step: 1.0 / 120.0,
  )

proc newShredSim*(config = defaultShredConfig()): ShredSim =
  result = ShredSim(config: config)
  result.strips.setLen(config.count)
  for i in 0 ..< config.count:
    result.strips[i].center =
      (float32(i) + 0.5) * config.width / float32(config.count)

proc reset*(sim: ShredSim) =
  for strip in sim.strips.mitems:
    strip.nodes.setLen(0)
  sim.elapsed = 0
  sim.lag = 0

proc top*(sim: ShredSim): float32 =
  -sim.config.height - sim.config.lead + sim.config.speed * sim.elapsed

proc windAt*(x, y, t: float32): tuple[x, y: float32] =
  result.x = 280.0 * sin(t * 1.8) +
    180.0 * sin(y * 0.018 - t * 2.4) +
    70.0 * sin(x * 0.025 + t * 3.1) +
    58.0 * sin(x * 0.23 + t * 4.6)
  result.y = 85.0 * sin(x * 0.018 + y * 0.009 + t * 2.2)

proc constrainAnchor(n: var ShredPoint, x, length: float32) {.inline.} =
  let dx = n.x - x
  let dy = n.y
  let d = sqrt(dx * dx + dy * dy)
  if d < 0.0001'f32:
    n.x = x
    n.y = length
  else:
    let scale = length / d
    n.x = x + dx * scale
    n.y = dy * scale

proc constrainPair(a, b: var ShredPoint, length: float32) {.inline.} =
  var dx = b.x - a.x
  var dy = b.y - a.y
  var d = sqrt(dx * dx + dy * dy)
  if d < 0.0001'f32:
    dx = 0
    dy = 1
    d = 1
  let correction = (d - length) / (2.0'f32 * d)
  a.x += dx * correction
  a.y += dy * correction
  b.x -= dx * correction
  b.y -= dy * correction

proc step*(sim: ShredSim, dt: float32) =
  ## Advance one fixed physics step. Callers normally use `advance`.
  let c = sim.config
  if c.count <= 0 or c.segments <= 0 or dt <= 0:
    return
  sim.elapsed += dt
  let t = sim.elapsed
  let dt2 = dt * dt
  let baseWindX = 280.0'f32 * sin(t * 1.8'f32)
  let t24 = t * 2.4'f32
  let t31 = t * 3.1'f32
  let t46 = t * 4.6'f32
  let t22 = t * 2.2'f32
  let t77 = t * 7.7'f32
  let top = sim.top()
  let attached = top < 0
  let segH = c.height / float32(c.segments)
  for i in 0 ..< min(c.count, sim.strips.len):
    let strip = addr sim.strips[i]
    let center = strip.center
    while strip.nodes.len < c.segments + 1 and
        top + c.height - float32(strip.nodes.len) * segH >= 0:
      let flutter = sin(float32(i) * 1.71'f32 +
                        float32(strip.nodes.len) * 0.53'f32) * 30.0'f32
      strip.nodes.add ShredPoint(
        x: center,
        y: 0,
        px: center - flutter * dt,
        py: -c.speed * dt,
      )
    let stripWindX =
      if not attached:
        baseWindX + sin(t31 + float32(i) * 0.9'f32) * 160.0'f32 +
          sin(t77 + float32(i) * 2.3'f32) * 55.0'f32
      else:
        baseWindX
    for n in strip.nodes.mitems:
      let vx = (n.x - n.px) * c.damping
      let vy = (n.y - n.py) * c.damping
      n.px = n.x
      n.py = n.y
      let wx = stripWindX +
        180.0'f32 * sin(n.y * 0.018'f32 - t24) +
        70.0'f32 * sin(n.x * 0.025'f32 + t31) +
        58.0'f32 * sin(n.x * 0.23'f32 + t46)
      let wy = 85.0'f32 * sin(n.x * 0.018'f32 + n.y * 0.009'f32 + t22)
      n.x += vx + wx * dt2
      n.y += vy + (c.gravity + wy) * dt2
    for pass in 0 ..< 7:
      if attached and strip.nodes.len > 0:
        let tail = min(segH, max(0.0'f32,
          top + c.height - float32(strip.nodes.len - 1) * segH))
        constrainAnchor(strip.nodes[^1], center, tail)
      for k in countdown(strip.nodes.len - 1, 1):
        constrainPair(strip.nodes[k], strip.nodes[k - 1], segH)

proc advance*(sim: ShredSim, dt: float32): int =
  ## Accumulate wall-clock time and run fixed 120 Hz substeps (bounded per call).
  if sim == nil or sim.config.step <= 0.0'f32:
    return 0
  if dt > 0:
    sim.lag += min(dt, 0.25'f32)
  const maxSubsteps = 60
  while sim.lag >= sim.config.step and result < maxSubsteps:
    sim.step(sim.config.step)
    sim.lag -= sim.config.step
    inc result
  if result == maxSubsteps and sim.lag >= sim.config.step:
    sim.lag = 0.0'f32

proc pushMaskVert(v: var seq[float32], x, y, u, vv: float32) {.inline.} =
  v.add x
  v.add y
  v.add u
  v.add vv

proc pushMaskQuad(v: var seq[float32],
                  ax, ay, bx, by, cx, cy, dx, dy: float32,
                  u0, v0, u1, v1: float32) =
  pushMaskVert(v, ax, ay, u0, v0)
  pushMaskVert(v, bx, by, u1, v0)
  pushMaskVert(v, cx, cy, u1, v1)
  pushMaskVert(v, ax, ay, u0, v0)
  pushMaskVert(v, cx, cy, u1, v1)
  pushMaskVert(v, dx, dy, u0, v1)

proc shredMaskVertices*(sim: ShredSim, sourceW, sourceH, maskW, maskH: int,
                        stageW, stageH, slot, cardTop: float32): seq[float32] =
  ## Build `(x, y, u, v)` triangle vertices in mask-texture space for GPU mask passes.
  if sim == nil or sourceH <= 0 or maskW <= 0 or maskH <= 0:
    return
  let c = sim.config
  if c.count <= 0 or c.segments <= 0:
    return
  let sxScale = float32(maskW) / max(stageW, 1)
  let syScale = float32(maskH) / max(stageH, 1)
  let paperX = stageW / 2 - float32(sourceW) / 2
  let stripW = c.width / float32(c.count)
  let segH = c.height / float32(c.segments)

  let stripCount = min(c.count, sim.strips.len)
  result = newSeqOfCap[float32](24 + stripCount * c.segments * 24)
  var left, right: seq[tuple[x, y: float32]]
  if cardTop < slot:
    let visibleH = min(float32(sourceH), slot - cardTop)
    if visibleH > 0.5:
      let v1 = visibleH / float32(sourceH)
      pushMaskQuad(result,
                   paperX * sxScale, cardTop * syScale,
                   (paperX + c.width) * sxScale, cardTop * syScale,
                   (paperX + c.width) * sxScale, (cardTop + visibleH) * syScale,
                   paperX * sxScale, (cardTop + visibleH) * syScale,
                   0, 0, 1, v1)

  let half = stripW * 0.46'f32
  let invCount = 1.0'f32 / float32(c.count)
  let invSourceH = 1.0'f32 / float32(sourceH)
  for i in 0 ..< stripCount:
    let nodes = addr sim.strips[i].nodes
    let nlen = nodes[].len
    if nlen < 2:
      continue
    left.setLen(nlen)
    right.setLen(nlen)
    for k in 0 ..< nlen:
      let before = nodes[][max(0, k - 1)]
      let after = nodes[][min(nlen - 1, k + 1)]
      var tx = after.x - before.x
      var ty = after.y - before.y
      let tl = max(0.0001'f32, sqrt(tx * tx + ty * ty))
      let invTl = half / tl
      let dx = ty * invTl
      let dy = tx * invTl
      let nx = paperX + nodes[][k].x
      let ny = slot + nodes[][k].y
      left[k] = (x: nx - dx, y: ny + dy)
      right[k] = (x: nx + dx, y: ny - dy)
    let u0 = float32(i) * invCount
    let u1 = float32(i + 1) * invCount
    for k in 0 ..< nlen - 1:
      let sy = float32(c.segments - 1 - k) * segH
      let v0 = sy * invSourceH
      let v1 = (sy + segH) * invSourceH
      pushMaskQuad(result,
                   left[k + 1].x * sxScale, left[k + 1].y * syScale,
                   right[k + 1].x * sxScale, right[k + 1].y * syScale,
                   right[k].x * sxScale, right[k].y * syScale,
                   left[k].x * sxScale, left[k].y * syScale,
                   u0, v0, u1, v1)
