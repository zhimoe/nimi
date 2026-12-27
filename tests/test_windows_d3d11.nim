## @platforms: windows
import nimi/render/rectbatch
import nimi/scene/scene

{.compile: "../src/nimi/render/d3d11_reference.c".}
{.passL: "-ld3d11 -ldxguid".}
proc render(w, h: uint32, clear, items: pointer, count: uint32,
            pixels: pointer): cint {.importc: "nimi_d3d_reference", cdecl.}

static: doAssert sizeof(SolidRect) == 8 * sizeof(float32)
var s = Scene(width: 64, height: 48, clear: rgb(0,0,0))
s.clip(Rect(x: 6, y: 4, w: 32, h: 18))
s.rect(Rect(x: 2, y: 3, w: 22, h: 50), rgb(1,0,0))
s.restoreClip()
var batch: seq[SolidRect]
doAssert solidBatch(s, batch)
var pixels = newSeq[uint8](64*48*4)
let status = render(64, 48, addr s.clear, addr batch[0], batch.len.uint32, addr pixels[0])
doAssert status == 0, "D3D11 error " & $status
for y in 0..<48:
  for x in 0..<64:
    let i = (y*64+x)*4
    doAssert pixels[i] == (if x in 6..<24 and y in 4..<22: 255 else: 0)
    doAssert pixels[i+1] == 0 and pixels[i+2] == 0 and pixels[i+3] == 255
