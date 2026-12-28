## Rasterize a glyph run or decoded image at device scale, then composite it
## in painter order in the same storage buffer as the GPU primitives.
import std/math
import ../scene/scene
import ./gpu

when defined(linux):
  import ./cairo
  proc raster(s: Scene): seq[uint8] = renderSceneToPixels(s).pixels
elif defined(macosx):
  import ./cg
  proc raster(s: Scene): seq[uint8] = renderSceneToPixels(s).pixels
elif defined(windows):
  import ./gdi
  proc openDc(w,h: cint, owner, bits: ptr pointer): pointer {.cdecl, importc: "nimi_sprite_dc".}
  proc freeDc(owner: pointer) {.cdecl, importc: "nimi_sprite_free".}
  proc flush(): cint {.stdcall, importc: "GdiFlush", header: "<windows.h>".}
  proc raster(s: Scene): seq[uint8] =
    var owner, buffer: pointer
    let dc = openDc(s.width.cint, s.height.cint, addr owner, addr buffer)
    if dc == nil: return
    defer: freeDc(owner)
    var layer = s
    layer.clear = rgb(0,0,0)
    drawScene(dc, layer)
    discard flush()
    result = newSeq[uint8](s.width.int * s.height.int * 4)
    copyMem(addr result[0], buffer, result.len)
    layer.clear = rgb(1,1,1)
    drawScene(dc, layer)
    discard flush()
    let white = cast[ptr UncheckedArray[uint8]](buffer)
    for i in countup(0, result.high, 4):
      var a = 0
      for j in 0..2:
        a = max(a, 255 + int(result[i+j]) - int(white[i+j]))
      a = min(a, 255)
      swap(result[i], result[i+2])
      result[i+3] = a.uint8
      if a > 0:
        for j in 0..2:
          result[i+j] = uint8(min(255, (int(result[i+j])*255 + a div 2) div a))

proc compileSprites*(s: Scene, records: var seq[GpuPrimitive], draws: var uint32): bool =
  var payload: seq[GpuPrimitive]
  proc upload(op: Op, t: Transform2D, clip: Rect, radius, opacity: float32,
              batch: var seq[GpuPrimitive]): bool =
    if t.a <= 0 or t.d <= 0: return false
    var local = op
    var b: Rect
    if op.kind == opText:
      if op.text.len == 0: return true
      let pt = t.apply(Point(x: op.x, y: op.y))
      local.size *= t.d
      let margin = ceil(local.size * 0.25)
      b = Rect(x: floor(pt.x) - margin, y: floor(pt.y) - margin,
        w: ceil((op.text.len.float32 + 2)*local.size*1.5), h: ceil(local.size*2.5 + 4))
      local.x = pt.x - b.x
      local.y = pt.y - b.y
    elif op.kind == opImage:
      let origin = t.apply(Point(x: op.imageRect.x, y: op.imageRect.y))
      b = Rect(x: round(origin.x), y: round(origin.y), w: round(op.imageRect.w*t.a),
               h: round(op.imageRect.h*t.d))
      local.imageRect = Rect(w: b.w, h: b.h)
    else: return false
    let visible = intersectRect(b, clip)
    if visible.w <= 0 or visible.h <= 0: return true
    if op.kind == opText:
      b.w = min(b.w, ceil(clip.x + clip.w - b.x))
    if b.w > 16384 or b.h > 16384 or b.w*b.h > 8388608: return false
    let count = (b.w.int * b.h.int + 19) div 20
    if payload.len + count > 800000: return false
    let bytes = raster(Scene(width: b.w, height: b.h, ops: @[local]))
    if bytes.len != b.w.int*b.h.int*4: return false
    let first = payload.len
    payload.setLen(first + count)
    copyMem(addr payload[first], unsafeAddr bytes[0], bytes.len)
    batch.add GpuPrimitive(bounds: b, clipRect: clip, clipRadius: radius,
      color: Color(r: first.float32, a: opacity), flags: 8)
    true
  if not compileGpuBatch(s, records, sprite = upload): return false
  draws = records.len.uint32
  if payload.len > 0:
    for p in records.mitems:
      if p.flags == 8: p.color.r += draws.float32
    records.add payload
  true
