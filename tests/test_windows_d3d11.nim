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
