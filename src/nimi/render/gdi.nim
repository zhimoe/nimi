## Windows CPU scene slice: rectangles, text, images, polygons and clipping.
import std/math
import ../scene/scene
import ../platform/windows/graphics

proc clearImageCache*() =
  ## Render-thread only; mirrors the CoreGraphics cache controls.
  graphics.clearImageCache()

proc setImageCacheLimit*(entries: int) =
  graphics.setImageCacheLimit(entries)

proc setImageCacheBudget*(bytes: int64) =
  graphics.setImageCacheBudget(bytes)

proc imageCacheStats*(): tuple[images, crops: int] =
  graphics.imageCacheStats()

proc imageCacheBytes*(): tuple[images, crops: int64] =
  graphics.imageCacheBytes()

proc component(v: float32): cuint = cuint(max(0'f32, min(1'f32, v)) * 255)
proc color(c: Color): cuint = component(c.r) or (component(c.g) shl 8) or (component(c.b) shl 16)
proc fill(dc: pointer, r: Rect, c: Color, radius: float32 = 0) =
  gdiRect(dc, cint(r.x), cint(r.y), cint(r.w), cint(r.h), cint(radius), color(c), component(c.a))
proc drawScene*(dc: pointer, scene: Scene) =
  fill(dc, Rect(w: scene.width, h: scene.height), scene.clear)
  var clips = 0
  var opacityStack = @[1'f32]
  var transformStack = @[identityTransform()]
  template curAlpha(): float32 = opacityStack[^1]
  template curTransform(): Transform2D = transformStack[^1]
  proc applyAlpha(c: Color, alpha: float32): Color =
    Color(r: c.r, g: c.g, b: c.b, a: c.a * alpha)
  proc xformRect(t: Transform2D, r: Rect): Rect =
    let p0 = t.apply(Point(x: r.x, y: r.y))
    let p1 = t.apply(Point(x: r.x + r.w, y: r.y + r.h))
    Rect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
         w: abs(p1.x - p0.x), h: abs(p1.y - p0.y))
  defer:
    while clips > 0:
      gdiRestore(dc)
      dec clips
  for op in scene.ops:
    let alpha = curAlpha()
    let t = curTransform()
    let scale = max(abs(t.a), abs(t.d))
    case op.kind
    of opRect: fill(dc, xformRect(t, op.rect), applyAlpha(op.color, alpha), op.radius * scale)
    of opText:
      let pt = t.apply(Point(x: op.x, y: op.y))
      let wide = newWideCString(op.text)
      let family = newWideCString(op.family)
      let c = applyAlpha(op.color, alpha)
      gdiText(dc, wide, cint(wide.len), pt.x, pt.y, op.size * scale, cint(op.bold),
              color(c), component(c.a), family)
    of opClip:
      let r = xformRect(t, op.clipRect)
      if op.clipRadius > 0:
        gdiClipRound(dc, cint(r.x), cint(r.y), cint(r.w), cint(r.h),
                     cint(op.clipRadius * scale))
      else:
        gdiClip(dc, cint(r.x), cint(r.y), cint(r.w), cint(r.h))
      inc clips
    of opRestore:
      if clips > 0:
        gdiRestore(dc)
        dec clips
    of opImage:
      let image = loadImage(op.imagePath)
      if image != nil:
        let r = xformRect(t, op.imageRect)
        discard gdiImageDraw(dc, image, cint(r.x), cint(r.y),
          cint(r.w), cint(r.h), 0, 0, gdiImageWidth(image),
          gdiImageHeight(image))
    of opImageQuad:
      let image = loadImage(op.imagePath)
      if image != nil:
        let source = op.sourceRect
        var quad: array[4, NimiFloatPoint]
        for i, point in op.quad:
          let pt = t.apply(point)
          quad[i] = NimiFloatPoint(x: pt.x, y: pt.y)
        gdiImageQuad(dc, image, source.x, source.y, source.w, source.h, addr quad[0])
    of opPolygon:
      if op.points.len >= 3:
        var points = newSeq[NimiPoint](op.points.len)
        for i, point in op.points:
          let pt = t.apply(point)
          points[i] = NimiPoint(x: cint(pt.x), y: cint(pt.y))
        let c = applyAlpha(op.color, alpha)
        gdiPolygon(dc, addr points[0], cint(points.len), color(c),
                   component(c.a))
    of opPushOpacity:
      opacityStack.add(alpha * clamp(op.opacity, 0'f32, 1'f32))
    of opPopOpacity:
      if opacityStack.len > 1: opacityStack.setLen(opacityStack.len - 1)
    of opPushTransform:
      transformStack.add(mul(t, op.transform))
    of opPopTransform:
      if transformStack.len > 1: transformStack.setLen(transformStack.len - 1)
    of opGradient:
      let r = xformRect(t, op.gradRect)
      let rad = op.gradRadius * scale
      if rad > 0:
        gdiClipRound(dc, cint(r.x), cint(r.y), cint(r.w), cint(r.h), cint(rad))
      else:
        gdiClip(dc, cint(r.x), cint(r.y), cint(r.w), cint(r.h))
      let span = max(1, int(ceil(if op.gradHorizontal: r.w else: r.h)))
      let bands = min(span, 128)
      let sCol = applyAlpha(op.color, alpha)
      let eCol = applyAlpha(op.gradEndColor, alpha)
      for i in 0 ..< bands:
        let f = i.float32 / max(1, bands - 1).float32
        let c = rgb(sCol.r * (1 - f) + eCol.r * f,
                    sCol.g * (1 - f) + eCol.g * f,
                    sCol.b * (1 - f) + eCol.b * f,
                    sCol.a * (1 - f) + eCol.a * f)
        let start = i * span div bands
        let stop = (i + 1) * span div bands
        if op.gradHorizontal:
          fill(dc, Rect(x: r.x + start.float32, y: r.y, w: (stop - start).float32, h: r.h), c)
        else:
          fill(dc, Rect(x: r.x, y: r.y + start.float32, w: r.w, h: (stop - start).float32), c)
      gdiRestore(dc)
    of opStrokeRect:
      var tmp: Scene
      tmp.strokeRect(xformRect(t, op.strokeRect), applyAlpha(op.color, alpha),
                     op.strokeWidth * scale, op.strokeRadius * scale)
      for sub in tmp.ops:
        if sub.kind == opRect:
          fill(dc, sub.rect, sub.color, sub.radius)
        elif sub.kind == opPolygon and sub.points.len >= 3:
          var points = newSeq[NimiPoint](sub.points.len)
          for i, point in sub.points:
            points[i] = NimiPoint(x: cint(point.x), y: cint(point.y))
          gdiPolygon(dc, addr points[0], cint(points.len), color(sub.color),
                     component(sub.color.a))
    of opShadow:
      var tmp: Scene
      let off = Point(x: op.shadowOffset.x * scale, y: op.shadowOffset.y * scale)
      tmp.boxShadow(xformRect(t, op.shadowRect), applyAlpha(op.color, alpha),
                    off, op.shadowBlur * scale, op.shadowRadius * scale)
      for sub in tmp.ops:
        if sub.kind == opRect:
          fill(dc, sub.rect, sub.color, sub.radius)
