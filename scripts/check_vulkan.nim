## Linux Mesa reference test only. No Vulkan link dependency for normal apps.
import nimi/render/[cairo, rectbatch]
import nimi/scene/scene

{.compile: "../src/nimi/render/vulkan_reference.c".}
{.passL: "-lvulkan".}

proc render(w, h: uint32, clear, items: pointer, count: uint32,
            pixels: pointer): cint {.importc: "nimi_vk_reference", cdecl.}

static: doAssert sizeof(SolidRect) == 8 * sizeof(float32)
var s = Scene(width: 64, height: 48, clear: rgb(0,0,0))
s.clip(Rect(x: 6, y: 4, w: 32, h: 18))
s.rect(Rect(x: 2, y: 3, w: 22, h: 50), rgb(1,0,0))
s.restoreClip()
var batch: seq[SolidRect]
doAssert solidBatch(s, batch)
let cpu = renderSceneToPixels(s)
var pixels = newSeq[uint8](cpu.pixels.len)
let status = render(cpu.width.uint32, cpu.height.uint32, addr s.clear,
                    addr batch[0], batch.len.uint32, addr pixels[0])
doAssert status == 0, "Vulkan error " & $status
doAssert pixels == cpu.pixels
echo "Vulkan and Cairo RGBA8 frames match"
