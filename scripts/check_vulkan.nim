## Linux Mesa Vulkan 1.3 + DMA-BUF -> GDK reference test (B0 / B3).
## No Vulkan link dependency for normal apps.
import std/[os, strformat, strutils]
import nimi/render/[cairo, gpu, rectbatch, vulkan]
import nimi/scene/scene
import nimi/platform/linux/[ffi_glib, gtk4]

const vkHeader = (currentSourcePath.parentDir.parentDir / "src/nimi/render/vulkan_reference.h").replace('\\', '/')

proc renderRef(w, h: uint32, clear, items: pointer, count: uint32,
               pixels: pointer): cint {.importc: "nimi_vk_reference", cdecl, header: vkHeader.}

proc main() =
  # 1. Exact solid-rect ClearAttachments match against Cairo
  static: doAssert sizeof(SolidRect) == 8 * sizeof(float32)
  var s = Scene(width: 64, height: 48, clear: rgb(0, 0, 0))
  s.clip(Rect(x: 6, y: 4, w: 32, h: 18))
  s.rect(Rect(x: 2, y: 3, w: 22, h: 50), rgb(1, 0, 0))
  s.restoreClip()
  var batch: seq[SolidRect]
  doAssert solidBatch(s, batch)
  let cpu = renderSceneToPixels(s)
  var pixels = newSeq[uint8](cpu.pixels.len)
  let status = renderRef(cpu.width.uint32, cpu.height.uint32, addr s.clear,
                         addr batch[0], batch.len.uint32, addr pixels[0])
  doAssert status == 0, "Vulkan error " & $status
  doAssert pixels == cpu.pixels
  echo "1. Solid-rect Vulkan and Cairo RGBA8 frames match exactly"

  # 2. Full SDF graphics pipeline (rounded rects, gradients, strokes, shadows, opacity, transforms, rounded clip)
  let renderer = newVulkanSceneRenderer()
  doAssert renderer.info.available != 0, "Vulkan device unavailable"
  echo &"2. Vulkan driver: {renderer.driverName}, dmabufExport={renderer.info.supportsDmabufExport != 0}"

  var rich = Scene(width: 240, height: 160, clear: rgb(0.95, 0.96, 0.98))
  rich.dropShadow(Rect(x: 20, y: 18, w: 120, h: 64), rgb(0, 0, 0, 0.25), Point(x: 0, y: 4), 8, 10)
  rich.linearGradient(Rect(x: 20, y: 18, w: 120, h: 64), rgb(0.15, 0.45, 0.95), rgb(0.10, 0.25, 0.70), 10)
  rich.roundedStroke(Rect(x: 20, y: 18, w: 120, h: 64), rgb(1, 1, 1, 0.6), 2, 10)
  rich.pushTransform(translateTransform(150, 20))
  rich.pushOpacity(0.5)
  rich.rect(Rect(x: 0, y: 0, w: 70, h: 50), rgb(0.9, 0.2, 0.2), 8)
  rich.popOpacity()
  rich.popTransform()
  rich.clip(Rect(x: 20, y: 100, w: 180, h: 40), 6)
  rich.rect(Rect(x: 10, y: 95, w: 200, h: 50), rgb(0.12, 0.14, 0.18))
  rich.restoreClip()

  rich.text("GPU 中文", 24, 105, 15, rgb(1, 1, 1))
  rich.image("examples/notes/resources/icon.png", Rect(x: 168, y: 74, w: 32, h: 32))
  let cairoRef = renderSceneToPixels(rich)
  var vkPixels: seq[uint8]
  let err = renderer.renderOffscreen(rich, vkPixels)
  doAssert err == geNone, "Vulkan primitive render failed: " & $err
  let diff = compareRgba(vkPixels, cairoRef.pixels, cairoRef.width, cairoRef.height, channelTolerance = 12)
  echo &"3. Rich SDF scene vs Cairo: meanAbsDiff={diff.meanAbsDiff:.3f}, maxDiff={diff.maxChannelDiff}, psnr={diff.psnr:.2f} dB, frameTime={renderer.stats.frameTimeUs:.1f} us"
  doAssert diff.meanAbsDiff < 6.0, "Mean abs diff too high: " & $diff.meanAbsDiff
  doAssert diff.psnr > 26.0, "PSNR too low: " & $diff.psnr

  # Dirty-rect skip on identical frame
  var vkPixels2: seq[uint8]
  doAssert renderer.renderOffscreen(rich, vkPixels2) == geNone
  doAssert renderer.stats.partialRedraw, "Identical scene should skip GPU submission"
  doAssert vkPixels2 == vkPixels

  # 4. NIMI_FORCE_SOFTWARE fallback test
  putEnv("NIMI_FORCE_SOFTWARE", "1")
  doAssert renderer.renderOffscreen(rich, vkPixels2) == geUnavailable
  doAssert renderer.stats.path == rpCpuFallback
  delEnv("NIMI_FORCE_SOFTWARE")

  # 5. Vulkan -> DMA-BUF -> GDK texture import (when a display is active)
  if getEnv("DISPLAY").len > 0 or getEnv("WAYLAND_DISPLAY").len > 0:
    initGtk4()
    let gdkRes = renderer.renderToGdkTexture(rich)
    echo &"4. GDK handoff: path={gdkRes.path}, dmabufExported={gdkRes.dmabufExported}, fourcc=0x{gdkRes.dmabufFourcc:08x}, mod={gdkRes.dmabufModifier}, reason='{gdkRes.fallbackReason}'"
    doAssert gdkRes.path in {rpVulkanDmabuf, rpVulkanReadback}
    doAssert gdkRes.texture != nil
    g_object_unref(gdkRes.texture)
  echo "ALL VULKAN B0/B3 CHECKS PASSED"

main()
