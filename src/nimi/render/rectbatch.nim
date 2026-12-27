## Common fast path for opaque pixel-aligned rectangles with nested clips.
## Unsupported operations require full-frame CPU fallback to keep paint order.
import std/math
import ../scene/scene

type
  SolidRect* = object
    bounds*: Rect
    color*: Color

proc intersect(a, b: Rect): Rect =
  result.x = max(a.x, b.x)
  result.y = max(a.y, b.y)
  result.w = min(a.x + a.w, b.x + b.w) - result.x
  result.h = min(a.y + a.h, b.y + b.h) - result.y

proc aligned(r: Rect): bool =
  for x in [r.x, r.y, r.w, r.h]:
    if abs(x) > 16777216 or floor(x) != x: return false
  r.w >= 0 and r.h >= 0

proc solidBatch*(s: Scene, output: var seq[SolidRect]): bool =
  output.setLen(0)
  let viewport = Rect(w: s.width, h: s.height)
  if not aligned(viewport) or s.width < 1 or s.height < 1 or s.clear.a != 1: return false
  var clips = @[viewport]
  var batch: seq[SolidRect]
  for op in s.ops:
    case op.kind
    of opClip:
      if op.clipRadius != 0 or not aligned(op.clipRect): return false
      clips.add intersect(clips[^1], op.clipRect)
    of opRestore:
      if clips.len <= 1: return false
      clips.setLen(clips.len-1)
    of opRect:
      if op.radius != 0 or op.color.a != 1 or not aligned(op.rect): return false
      let r = intersect(clips[^1], op.rect)
      if r.w > 0 and r.h > 0:
        batch.add SolidRect(bounds: r, color: op.color)
    else: return false
  if clips.len != 1: return false
  output = move(batch)
  true
