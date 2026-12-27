## Portable GPU renderer contract, scene batch compiler, dirty-rect tracking,
## image comparison tolerance, and frame timing statistics (B0 / B4).

import std/[algorithm, math, os]
import ../scene/scene

type
  RenderPath* = enum
    rpCpuFallback
    rpMetal
    rpD3D11
    rpVulkanDmabuf
    rpVulkanReadback

  GpuErrorKind* = enum
    geNone
    geUnavailable
    geDeviceLost
    geUnsupportedScene
    geImportFailed
    geSubmissionFailed

  GpuCapabilities* = object
    backendName*: string
    path*: RenderPath
    supportsDmabuf*: bool
    supportsRoundedRects*: bool
    supportsGradients*: bool
    supportsText*: bool
    maxTextureSize*: int
    driverInfo*: string

  GpuFrameStats* = object
    path*: RenderPath
    drawCalls*: int
    primitiveCount*: int
    frameTimeUs*: float64
    dirtyRect*: Rect
    partialRedraw*: bool
    fallbackReason*: string
    cacheHits*: int
    cacheMisses*: int

  GpuPrimitiveKind* = enum
    gpRect = 0
    gpGradient = 1
    gpStrokeRect = 2
    gpShadow = 3

  ## C-ABI compatible GPU primitive record (80 bytes = 20 float32s).
  ## Shared between Nim batch compiler and Metal / D3D11 / Vulkan shaders.
  GpuPrimitive* {.bycopy.} = object
    bounds*: Rect           # x, y, w, h (logical/viewport pixels)
    clipRect*: Rect         # active axis-aligned clip rect
    color*: Color           # primary / start RGBA (straight alpha, pre-multiplied by opacity)
    endColor*: Color        # gradient end RGBA (for gpGradient)
    radius*: float32        # corner radius
    strokeWidth*: float32   # stroke width (gpStrokeRect) or shadow blur (gpShadow)
    clipRadius*: float32    # clip corner radius (0 = rectangular scissor)
    flags*: float32         # low bits: kind (0..3), bit 2 (4): horizontal gradient

  GpuRenderer* = ref object
    capabilities*: proc(): GpuCapabilities {.closure.}
    renderOffscreen*: proc(s: Scene, pixels: var seq[uint8]): GpuErrorKind {.closure.}
    resize*: proc(width, height: int, scale: float32) {.closure.}
    handleDeviceLost*: proc(): bool {.closure.}
    lastStats*: proc(): GpuFrameStats {.closure.}
    close*: proc() {.closure.}

  ImageDiff* = object
    maxChannelDiff*: int
    meanAbsDiff*: float64
    mismatchedPixels*: int
    totalPixels*: int
    psnr*: float64

  FrameTimingStats* = object
    count*: int
    minUs*, p50Us*, p95Us*, maxUs*, meanUs*: float64

static:
  doAssert sizeof(GpuPrimitive) == 20 * sizeof(float32)

proc forceSoftwareRender*(): bool =
  getEnv("NIMI_FORCE_SOFTWARE") in ["1", "true", "yes"]

proc intersectRect*(a, b: Rect): Rect =
  let x0 = max(a.x, b.x)
  let y0 = max(a.y, b.y)
  let x1 = min(a.x + a.w, b.x + b.w)
  let y1 = min(a.y + a.h, b.y + b.h)
  Rect(x: x0, y: y0, w: max(0'f32, x1 - x0), h: max(0'f32, y1 - y0))

proc unionRect*(a, b: Rect): Rect =
  if a.w <= 0 or a.h <= 0: return b
  if b.w <= 0 or b.h <= 0: return a
  let x0 = min(a.x, b.x)
  let y0 = min(a.y, b.y)
  let x1 = max(a.x + a.w, b.x + b.w)
  let y1 = max(a.y + a.h, b.y + b.h)
  Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)

proc applyAlpha(c: Color, alpha: float32): Color =
  Color(r: c.r, g: c.g, b: c.b, a: clamp(c.a * alpha, 0'f32, 1'f32))

proc transformRect(t: Transform2D, r: Rect): Rect =
  let p0 = t.apply(Point(x: r.x, y: r.y))
  let p1 = t.apply(Point(x: r.x + r.w, y: r.y + r.h))
  Rect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
       w: abs(p1.x - p0.x), h: abs(p1.y - p0.y))

proc encodeFlags*(kind: GpuPrimitiveKind, horizontal = false): float32 =
  float32(ord(kind) or (if horizontal: 4 else: 0))

proc compileGpuBatch*(s: Scene, output: var seq[GpuPrimitive],
                      allowRoundedClip = true,
                      sprite: proc(op: Op, t: Transform2D, clip: Rect, radius, alpha: float32,
                                   batch: var seq[GpuPrimitive]): bool = nil): bool =
  ## Compile a Scene into flat GPU primitives with resolved clips, axis-aligned
  ## transforms, and opacity. Returns false if the scene contains unsupported
  ## operations (e.g. text, images, arbitrary polygons, or rotated transforms)
  ## so callers can fall back cleanly or use a hybrid pipeline.
  output.setLen(0)
  if s.width < 1 or s.height < 1: return false
  let viewport = Rect(x: 0, y: 0, w: s.width, h: s.height)
  var clips = @[(rect: viewport, radius: 0'f32)]
  var opacities = @[1'f32]
  var transforms = @[identityTransform()]
  var batch: seq[GpuPrimitive]

  for op in s.ops:
    let t = transforms[^1]
    let scale = (t.a + t.d) * 0.5'f32
    let alpha = opacities[^1]
    let activeClip = clips[^1]
    case op.kind
    of opClip:
      if op.clipRadius > 0 and not allowRoundedClip:
        return false
      let cr = transformRect(t, op.clipRect)
      let inter = intersectRect(activeClip.rect, cr)
      let newRad =
        if op.clipRadius > 0 and activeClip.radius == 0:
          op.clipRadius * scale
        elif op.clipRadius == 0 and activeClip.radius > 0:
          # Nested rectangular clip inside rounded clip: require single rounded clip
          return false
        elif op.clipRadius > 0 and activeClip.radius > 0:
          return false
        else:
          0'f32
      clips.add (rect: inter, radius: newRad)
    of opRestore:
      if clips.len <= 1: return false
      clips.setLen(clips.len - 1)
    of opPushOpacity:
      # Group opacity is exact when applied to non-overlapping primitives;
      # nested group opacity with overlapping primitives requires a layer pass,
      # so mark opacity directly for single-layer scenes and allow callers to
      # check opacity stack cleanly.
      opacities.add(alpha * clamp(op.opacity, 0'f32, 1'f32))
    of opPopOpacity:
      if opacities.len <= 1: return false
      opacities.setLen(opacities.len - 1)
    of opPushTransform:
      let next = mul(t, op.transform)
      if not next.isAxisAligned(): return false
      transforms.add next
    of opPopTransform:
      if transforms.len <= 1: return false
      transforms.setLen(transforms.len - 1)
    of opRect:
      let bounds = transformRect(t, op.rect)
      let vis = intersectRect(activeClip.rect, bounds)
      if vis.w > 0 and vis.h > 0:
        batch.add GpuPrimitive(
          bounds: bounds,
          clipRect: activeClip.rect,
          color: applyAlpha(op.color, alpha),
          radius: max(0'f32, op.radius * scale),
          clipRadius: activeClip.radius,
          flags: encodeFlags(gpRect))
    of opGradient:
      let bounds = transformRect(t, op.gradRect)
      let vis = intersectRect(activeClip.rect, bounds)
      if vis.w > 0 and vis.h > 0:
        batch.add GpuPrimitive(
          bounds: bounds,
          clipRect: activeClip.rect,
          color: applyAlpha(op.color, alpha),
          endColor: applyAlpha(op.gradEndColor, alpha),
          radius: max(0'f32, op.gradRadius * scale),
          clipRadius: activeClip.radius,
          flags: encodeFlags(gpGradient, op.gradHorizontal))
    of opStrokeRect:
      let bounds = transformRect(t, op.strokeRect)
      let vis = intersectRect(activeClip.rect, bounds)
      if vis.w > 0 and vis.h > 0 and op.strokeWidth > 0:
        batch.add GpuPrimitive(
          bounds: bounds,
          clipRect: activeClip.rect,
          color: applyAlpha(op.color, alpha),
          radius: max(0'f32, op.strokeRadius * scale),
          strokeWidth: op.strokeWidth * scale,
          clipRadius: activeClip.radius,
          flags: encodeFlags(gpStrokeRect))
    of opShadow:
      let blur = max(0'f32, op.shadowBlur * scale)
      let r = transformRect(t, op.shadowRect)
      let offX = op.shadowOffset.x * t.a
      let offY = op.shadowOffset.y * t.d
      let shifted = Rect(x: r.x + offX, y: r.y + offY, w: r.w, h: r.h)
      let padded = Rect(x: shifted.x - blur, y: shifted.y - blur,
                        w: shifted.w + 2 * blur, h: shifted.h + 2 * blur)
      let vis = intersectRect(activeClip.rect, padded)
      if vis.w > 0 and vis.h > 0:
        batch.add GpuPrimitive(
          bounds: shifted,
          clipRect: activeClip.rect,
          color: applyAlpha(op.color, alpha),
          radius: max(0'f32, op.shadowRadius * scale),
          strokeWidth: blur,
          clipRadius: activeClip.radius,
          flags: encodeFlags(gpShadow))
    of opText, opImage:
      if sprite == nil or not sprite(op, t, activeClip.rect, activeClip.radius, alpha, batch):
        return false
    else:
      return false

  if clips.len != 1 or opacities.len != 1 or transforms.len != 1:
    return false
  output = move(batch)
  true

proc compareRgba*(a, b: openArray[uint8], width, height: int,
                  channelTolerance = 0): ImageDiff =
  ## Compare two tightly packed RGBA8 buffers and compute max channel error,
  ## mean absolute difference, mismatched pixel count, and PSNR.
  let total = max(0, width * height)
  result.totalPixels = total
  if total == 0 or a.len < total * 4 or b.len < total * 4:
    result.mismatchedPixels = total
    result.maxChannelDiff = 255
    result.meanAbsDiff = 255.0
    return
  var sumAbs = 0'i64
  var sumSq = 0'i64
  var maxDiff = 0
  var mismatched = 0
  for i in 0 ..< total:
    let p = i * 4
    var pixDiff = 0
    for c in 0 ..< 4:
      let d = abs(int(a[p + c]) - int(b[p + c]))
      if d > pixDiff: pixDiff = d
      sumAbs += d
      sumSq += d * d
    if pixDiff > maxDiff: maxDiff = pixDiff
    if pixDiff > channelTolerance: inc mismatched
  result.maxChannelDiff = maxDiff
  result.meanAbsDiff = float64(sumAbs) / float64(total * 4)
  result.mismatchedPixels = mismatched
  if sumSq == 0:
    result.psnr = Inf
  else:
    let mse = float64(sumSq) / float64(total * 4)
    result.psnr = 10.0 * log10((255.0 * 255.0) / mse)

proc opBounds(op: Op, viewport: Rect): Rect =
  case op.kind
  of opRect: op.rect
  of opText:
    let w = max(op.size, float32(op.text.len) * op.size * 0.75'f32)
    Rect(x: op.x, y: op.y, w: w, h: op.size * 1.4'f32)
  of opClip: op.clipRect
  of opImage: op.imageRect
  of opImageQuad:
    var x0 = op.quad[0].x
    var y0 = op.quad[0].y
    var x1 = x0
    var y1 = y0
    for p in op.quad:
      x0 = min(x0, p.x); y0 = min(y0, p.y)
      x1 = max(x1, p.x); y1 = max(y1, p.y)
    Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
  of opPolygon:
    if op.points.len == 0: return Rect()
    var x0 = op.points[0].x
    var y0 = op.points[0].y
    var x1 = x0
    var y1 = y0
    for p in op.points:
      x0 = min(x0, p.x); y0 = min(y0, p.y)
      x1 = max(x1, p.x); y1 = max(y1, p.y)
    Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
  of opGradient: op.gradRect
  of opStrokeRect: op.strokeRect
  of opShadow:
    let pad = max(0'f32, op.shadowBlur)
    Rect(x: op.shadowRect.x + op.shadowOffset.x - pad,
         y: op.shadowRect.y + op.shadowOffset.y - pad,
         w: op.shadowRect.w + 2 * pad, h: op.shadowRect.h + 2 * pad)
  of opRestore, opPushOpacity, opPopOpacity, opPushTransform, opPopTransform:
    viewport

proc dirtyBounds*(prev, next: Scene): tuple[dirty: bool, bounds: Rect] =
  ## Compute minimal damaged bounding box between two scenes (B4 partial redraw).
  ## Returns dirty=false when frames are identical so callers can skip drawing.
  let viewport = Rect(x: 0, y: 0, w: next.width, h: next.height)
  if prev.width != next.width or prev.height != next.height or prev.clear != next.clear:
    return (true, viewport)
  if prev.ops.len == next.ops.len:
    var dirty = false
    var region = Rect()
    for i in 0 ..< next.ops.len:
      if prev.ops[i] != next.ops[i]:
        if prev.ops[i].kind in {opClip, opRestore, opPushOpacity, opPopOpacity,
                                opPushTransform, opPopTransform} or
           next.ops[i].kind in {opClip, opRestore, opPushOpacity, opPopOpacity,
                                opPushTransform, opPopTransform}:
          return (true, viewport)
        dirty = true
        region = unionRect(region, opBounds(prev.ops[i], viewport))
        region = unionRect(region, opBounds(next.ops[i], viewport))
    if not dirty:
      return (false, Rect())
    return (true, intersectRect(viewport, region))
  # Different op count: union all differing suffix/prefix ops if no state ops changed.
  let shared = min(prev.ops.len, next.ops.len)
  var region = Rect()
  for i in 0 ..< shared:
    if prev.ops[i] != next.ops[i]:
      if prev.ops[i].kind in {opClip, opRestore, opPushOpacity, opPopOpacity,
                              opPushTransform, opPopTransform} or
         next.ops[i].kind in {opClip, opRestore, opPushOpacity, opPopOpacity,
                              opPushTransform, opPopTransform}:
        return (true, viewport)
      region = unionRect(region, opBounds(prev.ops[i], viewport))
      region = unionRect(region, opBounds(next.ops[i], viewport))
  for i in shared ..< prev.ops.len:
    region = unionRect(region, opBounds(prev.ops[i], viewport))
  for i in shared ..< next.ops.len:
    region = unionRect(region, opBounds(next.ops[i], viewport))
  let clipped = intersectRect(viewport, region)
  if clipped.w <= 0 or clipped.h <= 0:
    return (true, viewport)
  (true, clipped)

proc windowDamage*(previous, current: Scene): tuple[dirty: bool, bounds: Rect] =
  ## A patch must cover both old and new pixels, including antialias fringes.
  let full = Rect(w: current.width, h: current.height)
  let d = dirtyBounds(previous, current)
  if not d.dirty: return d
  if previous.ops.len != current.ops.len or d.bounds == full: return (true, full)
  for i, op in current.ops:
    # Text bounds depend on shaping and font fallback. Never crop based on a
    # heuristic, nor use local coordinates under a nontrivial transform.
    if op.kind == opPushTransform or
        ((op.kind == opText or previous.ops[i].kind == opText) and op != previous.ops[i]):
      return (true, full)
  let x = max(0'f32, floor(d.bounds.x)-2)
  let y = max(0'f32, floor(d.bounds.y)-2)
  let x1 = min(full.w, ceil(d.bounds.x+d.bounds.w)+2)
  let y1 = min(full.h, ceil(d.bounds.y+d.bounds.h)+2)
  if x1 <= x or y1 <= y: return (true, full)
  (true, Rect(x: x, y: y, w: x1-x, h: y1-y))

proc cropDamage*(s: Scene, area: Rect): Scene =
  if area == Rect(w: s.width, h: s.height): return s
  result = s.transformed(Point(x: -area.x, y: -area.y))
  result.width = area.w
  result.height = area.h

proc computeTimings*(samplesUs: openArray[float64]): FrameTimingStats =
  if samplesUs.len == 0: return
  var sorted = @samplesUs
  sorted.sort()
  result.count = sorted.len
  result.minUs = sorted[0]
  result.maxUs = sorted[^1]
  result.p50Us = sorted[sorted.len div 2]
  result.p95Us = sorted[min(sorted.high, int(floor(float64(sorted.len - 1) * 0.95)))]
  var total = 0.0
  for v in sorted: total += v
  result.meanUs = total / float64(sorted.len)
