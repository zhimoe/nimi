import std/unittest
import nimi/scene/scene

suite "Scene geometry":
  test "transform preserves source pixels and original scene":
    var s = Scene(width: 100, height: 100)
    let r = Rect(x: 2, y: 3, w: 12, h: 18)
    s.clip(r, 1)
    s.text("x", 1, 2, 10, rgb(1,1,1))
    s.polygon(@[Point(x: 1), Point(y: 4), Point()], rgb(1,0,0))
    s.imageQuad("x", r, default(array[4, Point]))
    s.restoreClip()
    let t = s.transformed(Point(x: 3, y: 5), 2)
    check t.ops[0].clipRect == Rect(x: 7, y: 11, w: 24, h: 36)
    check t.ops[0].clipRadius == 2
    check t.ops[1].size == 20
    check t.ops[2].points[0].x == 5
    check s.ops[2].points[0].x == 1
    check t.ops[3].sourceRect == r
    check t.ops[3].quad[0] == Point(x: 3, y: 5)
    expect ValueError: discard s.transformed(Point(), 0)

  test "gradient endpoints, alpha, clipping and bounded command count":
    var s: Scene
    let a = rgb(1,0,0,0.5)
    let b = rgb(0,1,0)
    s.verticalGradient(Rect(w: 30, h: 1000), a, b, 4)
    check s.ops.len == 258
    check s.ops[0].clipRadius == 4
    check s.ops[1].color == a
    check s.ops[^2].color == b
    check s.ops[^1].kind == opRestore
    var y = 0'f32
    for op in s.ops:
      if op.kind == opRect:
        check op.rect.y == y
        y += op.rect.h
    check y == 1000

  test "stroke and shadow bounds":
    var s: Scene
    let box = Rect(x: 10, y: 10, w: 30, h: 30)
    s.boxShadow(box, rgb(0,0,0,0.5), Point(y: 2), 6, 4)
    check s.ops.len == 6
    check s.ops[0].rect == Rect(x: 4, y: 6, w: 42, h: 42)
    s.strokeRect(box, rgb(0,0,1), 2, 4)
    check s.ops[^1].kind == opPolygon
    s.strokeRect(box, rgb(0,0,1), 15, 4)
    check s.ops[^1].kind == opRect

import nimi/render/rectbatch

suite "GPU rectangle selection":
  test "intersect nested clips and reject an entire mixed frame":
    var s = Scene(width: 50, height: 50, clear: rgb(0,0,0))
    s.clip(Rect(x: 2, y: 2, w: 30, h: 30))
    s.clip(Rect(x: 4, y: 6, w: 10, h: 10))
    s.rect(Rect(x: 0, y: 0, w: 8, h: 30), rgb(1,0,0))
    s.restoreClip()
    s.restoreClip()
    var batch: seq[SolidRect]
    check solidBatch(s, batch)
    check batch.len == 1
    check batch[0].bounds == Rect(x: 4, y: 6, w: 4, h: 10)
    s.rect(Rect(w: 10, h: 10), rgb(0,0,1,0.5))
    check not solidBatch(s, batch)
    check batch.len == 0
