## Portable scene display list shared by desktop renderers.
import std/math

type
  Color* = object
    r*, g*, b*, a*: float32

  Rect* = object
    x*, y*, w*, h*: float32

  Point* = object
    x*, y*: float32

  Transform2D* = object
    ## 2D affine matrix: x' = a*x + c*y + tx, y' = b*x + d*y + ty.
    a*, b*, c*, d*, tx*, ty*: float32

  OpKind* = enum
    opRect
    opText
    opClip
    opRestore
    opImage
    opImageQuad
    opPolygon
    opPushOpacity
    opPopOpacity
    opPushTransform
    opPopTransform
    opGradient
    opStrokeRect
    opShadow

  Op* = object
    color*: Color
    imagePath*: string
    case kind*: OpKind
    of opRect:
      rect*: Rect
      radius*: float32
    of opText:
      text*: string
      x*, y*: float32
      size*: float32
      bold*: bool
      family*: string
    of opClip:
      clipRect*: Rect
      clipRadius*: float32
    of opRestore:
      discard
    of opImage:
      imageRect*: Rect
    of opImageQuad:
      sourceRect*: Rect
      quad*: array[4, Point]
    of opPolygon:
      points*: seq[Point]
    of opPushOpacity:
      opacity*: float32
    of opPopOpacity:
      discard
    of opPushTransform:
      transform*: Transform2D
    of opPopTransform:
      discard
    of opGradient:
      gradRect*: Rect
      gradEndColor*: Color
      gradRadius*: float32
      gradHorizontal*: bool
    of opStrokeRect:
      strokeRect*: Rect
      strokeWidth*: float32
      strokeRadius*: float32
    of opShadow:
      shadowRect*: Rect
      shadowOffset*: Point
      shadowBlur*: float32
      shadowRadius*: float32

  Scene* = object
    width*, height*: float32
    clear*: Color
    ops*: seq[Op]

proc rgb*(r, g, b: float32, a: float32 = 1.0): Color =
  Color(r: r, g: g, b: b, a: a)

proc `==`*(a, b: Op): bool =
  if a.kind != b.kind or a.color != b.color or a.imagePath != b.imagePath:
    return false
  case a.kind
  of opRect: a.rect == b.rect and a.radius == b.radius
  of opText:
    a.text == b.text and a.x == b.x and a.y == b.y and a.size == b.size and
      a.bold == b.bold and a.family == b.family
  of opClip: a.clipRect == b.clipRect and a.clipRadius == b.clipRadius
  of opRestore, opPopOpacity, opPopTransform: true
  of opImage: a.imageRect == b.imageRect
  of opImageQuad: a.sourceRect == b.sourceRect and a.quad == b.quad
  of opPolygon: a.points == b.points
  of opPushOpacity: a.opacity == b.opacity
  of opPushTransform: a.transform == b.transform
  of opGradient:
    a.gradRect == b.gradRect and a.gradEndColor == b.gradEndColor and
      a.gradRadius == b.gradRadius and a.gradHorizontal == b.gradHorizontal
  of opStrokeRect:
    a.strokeRect == b.strokeRect and a.strokeWidth == b.strokeWidth and
      a.strokeRadius == b.strokeRadius
  of opShadow:
    a.shadowRect == b.shadowRect and a.shadowOffset == b.shadowOffset and
      a.shadowBlur == b.shadowBlur and a.shadowRadius == b.shadowRadius

proc identityTransform*(): Transform2D =
  Transform2D(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

proc translateTransform*(tx, ty: float32): Transform2D =
  Transform2D(a: 1, b: 0, c: 0, d: 1, tx: tx, ty: ty)

proc scaleTransform*(sx, sy: float32): Transform2D =
  Transform2D(a: sx, b: 0, c: 0, d: sy, tx: 0, ty: 0)

proc rotateTransform*(radians: float32): Transform2D =
  let co = cos(radians)
  let si = sin(radians)
  Transform2D(a: co, b: si, c: -si, d: co, tx: 0, ty: 0)

proc mul*(lhs, rhs: Transform2D): Transform2D =
  Transform2D(
    a: lhs.a * rhs.a + lhs.c * rhs.b,
    b: lhs.b * rhs.a + lhs.d * rhs.b,
    c: lhs.a * rhs.c + lhs.c * rhs.d,
    d: lhs.b * rhs.c + lhs.d * rhs.d,
    tx: lhs.a * rhs.tx + lhs.c * rhs.ty + lhs.tx,
    ty: lhs.b * rhs.tx + lhs.d * rhs.ty + lhs.ty)

proc apply*(t: Transform2D, p: Point): Point =
  Point(x: t.a * p.x + t.c * p.y + t.tx,
        y: t.b * p.x + t.d * p.y + t.ty)

proc isAxisAligned*(t: Transform2D): bool =
  abs(t.b) < 1e-6'f32 and abs(t.c) < 1e-6'f32 and t.a > 0 and t.d > 0

proc pushOpacity*(s: var Scene, opacity: float32) =
  s.ops.add Op(kind: opPushOpacity, opacity: clamp(opacity, 0'f32, 1'f32))

proc popOpacity*(s: var Scene) =
  s.ops.add Op(kind: opPopOpacity)

proc pushTransform*(s: var Scene, transform: Transform2D) =
  s.ops.add Op(kind: opPushTransform, transform: transform)

proc popTransform*(s: var Scene) =
  s.ops.add Op(kind: opPopTransform)

proc linearGradient*(s: var Scene, r: Rect, startColor, endColor: Color,
                     radius: float32 = 0, horizontal: bool = false) =
  if r.w <= 0 or r.h <= 0: return
  s.ops.add Op(kind: opGradient, color: startColor, gradRect: r,
               gradEndColor: endColor, gradRadius: radius,
               gradHorizontal: horizontal)

proc roundedStroke*(s: var Scene, r: Rect, color: Color, width: float32,
                    radius: float32 = 0) =
  if width <= 0 or r.w <= 0 or r.h <= 0: return
  s.ops.add Op(kind: opStrokeRect, color: color, strokeRect: r,
               strokeWidth: width, strokeRadius: radius)

proc dropShadow*(s: var Scene, r: Rect, color: Color, offset: Point,
                 blur: float32, radius: float32 = 0) =
  if r.w <= 0 or r.h <= 0 or color.a <= 0: return
  s.ops.add Op(kind: opShadow, color: color, shadowRect: r,
               shadowOffset: offset, shadowBlur: max(0'f32, blur),
               shadowRadius: max(0'f32, radius))

proc rect*(s: var Scene, r: Rect, color: Color, radius: float32 = 0) =
  s.ops.add Op(kind: opRect, rect: r, color: color, radius: radius)

proc text*(s: var Scene, text: string, x, y: float32, size: float32,
           color: Color, bold: bool = false, family: string = "") =
  ## x is the left edge; y is the top of the line (not the baseline).
  ## `family` is "" for the platform UI font or "mono" for its monospace font.
  s.ops.add Op(kind: opText, text: text, x: x, y: y, size: size,
               bold: bold, family: family, color: color)

proc clip*(s: var Scene, r: Rect, radius: float32 = 0) =
  s.ops.add Op(kind: opClip, clipRect: r, clipRadius: radius)

proc restoreClip*(s: var Scene) =
  s.ops.add Op(kind: opRestore)

proc image*(s: var Scene, path: string, r: Rect) =
  s.ops.add Op(kind: opImage, imagePath: path, imageRect: r)

proc polygon*(s: var Scene, points: seq[Point], color: Color) =
  s.ops.add Op(kind: opPolygon, points: points, color: color)

proc imageQuad*(s: var Scene, path: string, source: Rect,
                quad: array[4, Point]) =
  ## Draw a source rectangle from an image into an arbitrary quad. The quad is
  ## ordered top-left, top-right, bottom-right, bottom-left. `source` is in
  ## image pixels, top-left origin. The CPU renderer splits the quad into two
  ## textured triangles; a future Metal renderer can consume the same op.
  s.ops.add Op(kind: opImageQuad, imagePath: path, sourceRect: source,
               quad: quad)

proc transformed*(s: Scene, offset: Point, scale: float32 = 1): Scene =
  ## Uniform scale about the origin followed by translation in the same viewport.
  ## Texture source coordinates remain in image pixels.
  if scale <= 0: raise newException(ValueError, "scale must be positive")
  proc movePoint(p: Point): Point =
    Point(x: offset.x + scale*p.x, y: offset.y + scale*p.y)
  proc moveRect(r: Rect): Rect =
    Rect(x: offset.x + scale*r.x, y: offset.y + scale*r.y,
         w: scale*r.w, h: scale*r.h)
  result = s
  for op in result.ops.mitems:
    case op.kind
    of opRect:
      op.rect = moveRect(op.rect)
      op.radius *= scale
    of opText:
      op.x = offset.x + scale*op.x
      op.y = offset.y + scale*op.y
      op.size *= scale
    of opClip:
      op.clipRect = moveRect(op.clipRect)
      op.clipRadius *= scale
    of opRestore: discard
    of opImage: op.imageRect = moveRect(op.imageRect)
    of opImageQuad:
      for p in op.quad.mitems: p = movePoint(p)
    of opPolygon:
      for p in op.points.mitems: p = movePoint(p)
    of opPushOpacity, opPopOpacity, opPopTransform:
      discard
    of opPushTransform:
      op.transform.tx *= scale
      op.transform.ty *= scale
    of opGradient:
      op.gradRect = moveRect(op.gradRect)
      op.gradRadius *= scale
    of opStrokeRect:
      op.strokeRect = moveRect(op.strokeRect)
      op.strokeWidth *= scale
      op.strokeRadius *= scale
    of opShadow:
      op.shadowRect = moveRect(op.shadowRect)
      op.shadowOffset = Point(x: scale * op.shadowOffset.x,
                              y: scale * op.shadowOffset.y)
      op.shadowBlur *= scale
      op.shadowRadius *= scale

proc verticalGradient*(s: var Scene, r: Rect, top, bottom: Color,
                       radius: float32 = 0) =
  ## CPU fallback using integer-aligned bands to avoid seams between rows.
  if r.w <= 0 or r.h <= 0: return
  s.clip(r, radius)
  let origin = floor(r.y)
  let rows = max(1, int(ceil(r.y + r.h) - origin))
  let bands = min(rows, 256)
  for i in 0 ..< bands:
    let t = i.float32 / max(1, bands - 1).float32
    template blend(field: untyped): float32 =
      top.field * (1 - t) + bottom.field * t
    let start = i * rows div bands
    let stop = (i + 1) * rows div bands
    s.rect(Rect(x: r.x, y: origin + start.float32, w: r.w, h: (stop-start).float32),
           rgb(blend(r), blend(g), blend(b), blend(a)))
  s.restoreClip()

proc strokeRect*(s: var Scene, r: Rect, color: Color, width: float32,
                 radius: float32 = 0) =
  ## Inset border. Join two oppositely wound contours, leaving the interior clear.
  if width <= 0 or r.w <= 0 or r.h <= 0: return
  let limit = min(r.w, r.h) / 2
  let outer = clamp(radius, 0'f32, limit)
  if width >= limit:
    s.rect(r, color, outer)
    return
  var path: seq[Point]
  proc contour(inset, rad: float32, reverse: bool) =
    let start = path.len
    let steps = if rad == 0: 0 else: 12
    for corner in 0..3:
      let cx = if corner in {0, 3}: r.x + inset + rad else: r.x + r.w - inset - rad
      let cy = if corner < 2: r.y + inset + rad else: r.y + r.h - inset - rad
      for i in 0..steps:
        let angle = (corner.float32 + 2 + i.float32 / max(1, steps).float32) * (PI.float32/2)
        path.add Point(x: cx + rad*cos(angle), y: cy + rad*sin(angle))
    path.add path[start]
    if reverse:
      for i in 0 ..< (path.len-start) div 2:
        swap(path[start+i], path[^(i+1)])
  contour(0, outer, false)
  contour(width, max(0'f32, outer-width), true)
  s.polygon(path, color)

proc boxShadow*(s: var Scene, r: Rect, color: Color, offset: Point,
                blur, radius: float32) =
  ## Approximate falloff with nested rounded fills. Draw before the foreground.
  if r.w <= 0 or r.h <= 0 or color.a <= 0: return
  let layers = int(clamp(ceil(blur), 1'f32, 32'f32))
  var tint = color
  tint.a = 1 - pow(1 - min(1'f32, color.a), 1'f32 / layers.float32)
  for i in countdown(layers - 1, 0):
    let pad = max(0'f32, blur) * i.float32 / max(1, layers-1).float32
    s.rect(Rect(x: r.x + offset.x - pad, y: r.y + offset.y - pad,
                w: r.w + 2*pad, h: r.h + 2*pad), tint, radius + pad)
