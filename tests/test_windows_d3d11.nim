## @platforms: windows
import nimi/render/[d3d11, gpu, rectbatch]
import nimi/scene/scene

proc renderRef(w, h: uint32, clear, items: pointer, count: uint32,
               pixels: pointer): cint {.importc: "nimi_d3d_reference", cdecl.}

# 1. Legacy ClearView solid-rect exact pixel check
static: doAssert sizeof(SolidRect) == 8 * sizeof(float32)
var s = Scene(width: 64, height: 48, clear: rgb(0, 0, 0))
s.clip(Rect(x: 6, y: 4, w: 32, h: 18))
s.rect(Rect(x: 2, y: 3, w: 22, h: 50), rgb(1, 0, 0))
s.restoreClip()
var batch: seq[SolidRect]
doAssert solidBatch(s, batch)
var pixels = newSeq[uint8](64 * 48 * 4)
let status = renderRef(64, 48, addr s.clear, addr batch[0], batch.len.uint32, addr pixels[0])
doAssert status == 0, "D3D11 error " & $status
for y in 0 ..< 48:
  for x in 0 ..< 64:
    let i = (y * 64 + x) * 4
    doAssert pixels[i] == (if x in 6 ..< 24 and y in 4 ..< 22: 255 else: 0)
    doAssert pixels[i + 1] == 0 and pixels[i + 2] == 0 and pixels[i + 3] == 255

# 2. Full B2 D3D11SceneRenderer (SDF rounded rects, gradient, stroke, shadow, dirty-skip)
let renderer = newD3D11SceneRenderer(forceWarp = true)
var rich = Scene(width: 128, height: 96, clear: rgb(0.95, 0.96, 0.98))
rich.dropShadow(Rect(x: 12, y: 12, w: 80, h: 48), rgb(0, 0, 0, 0.25), Point(x: 0, y: 3), 6, 8)
rich.linearGradient(Rect(x: 12, y: 12, w: 80, h: 48), rgb(0.15, 0.45, 0.95), rgb(0.10, 0.25, 0.70), 8)
rich.roundedStroke(Rect(x: 12, y: 12, w: 80, h: 48), rgb(1, 1, 1, 0.6), 2, 8)
rich.text("Nimi", 16, 24, 14, rgb(1, 1, 1))
rich.image("examples/notes/resources/icon.png", Rect(x: 94, y: 18, w: 28, h: 28))
var gpuPx: seq[uint8]
doAssert renderer.renderOffscreen(rich, gpuPx) == geNone
doAssert gpuPx.len == 128 * 96 * 4
var gpuPx2: seq[uint8]
doAssert renderer.renderOffscreen(rich, gpuPx2) == geNone
doAssert renderer.stats.partialRedraw
doAssert gpuPx2 == gpuPx
let iface = renderer.toGpuRenderer()
doAssert iface.handleDeviceLost()
doAssert iface.capabilities().path == rpD3D11

# Compare against GDI independently, including the shadow and gradient edges.
import nimi/render/gdi
import std/os
proc createDC(dc: pointer): pointer {.stdcall, importc: "CreateCompatibleDC", header: "<windows.h>".}
proc createBitmap(w,h: cint, planes,bits: cuint, data: pointer): pointer {.stdcall, importc: "CreateBitmap", header: "<windows.h>".}
proc selectObject(dc, obj: pointer): pointer {.stdcall, importc: "SelectObject", header: "<windows.h>".}
proc deleteObject(obj: pointer): cint {.stdcall, importc: "DeleteObject", header: "<windows.h>".}
proc deleteDC(dc: pointer): cint {.stdcall, importc: "DeleteDC", header: "<windows.h>".}
proc getPixel(dc: pointer, x, y: cint): uint32 {.stdcall, importc: "GetPixel", header: "<windows.h>".}

proc reference(s: Scene): seq[uint8] =
  let dc = createDC(nil)
  let bmp = createBitmap(s.width.cint, s.height.cint, 1, 32, nil)
  doAssert dc != nil and bmp != nil
  let old = selectObject(dc, bmp)
  doAssert old != nil
  defer:
    discard selectObject(dc, old)
    discard deleteObject(bmp)
    discard deleteDC(dc)
  drawScene(dc, s)
  for y in 0 ..< s.height.int:
    for x in 0 ..< s.width.int:
      let c = getPixel(dc, x.cint, y.cint)
      doAssert c != high(uint32)
      result.add [uint8(c and 255), uint8((c shr 8) and 255),
                  uint8((c shr 16) and 255), 255'u8]

let cpuPx = reference(rich)
let diff = compareRgba(gpuPx, cpuPx, 128, 96)
for area in [Rect(x: 16,y: 24,w: 66,h: 26), Rect(x: 94,y: 18,w: 28,h: 28)]:
  var actual, expected: seq[uint8]
  for row in area.y.int ..< int(area.y+area.h):
    let first = (row*128 + area.x.int)*4
    actual.add gpuPx[first ..< first + area.w.int*4]
    expected.add cpuPx[first ..< first + area.w.int*4]
  echo area, " ", compareRgba(actual, expected, area.w.int, area.h.int)
  for i in countup(0, actual.high, 4):
    if abs(actual[i].int-expected[i].int) > 120:
      echo "outlier ", i div 4, " ", actual[i..i+3], " expected ", expected[i..i+3]
      break
echo "D3D11 vs GDI ", diff
doAssert diff.meanAbsDiff < 6 and diff.psnr > 26
doAssert iface.renderOffscreen(rich, gpuPx2) == geNone and gpuPx2 == gpuPx
putEnv("NIMI_FORCE_SOFTWARE", "1")
doAssert iface.renderOffscreen(rich, gpuPx2) == geUnavailable
doAssert renderer.stats.path == rpCpuFallback
delEnv("NIMI_FORCE_SOFTWARE")
iface.close()
