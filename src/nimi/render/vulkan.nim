## Linux Vulkan 1.3 + DMA-BUF -> GDK Scene renderer with automatic fallback (B3).
##
## Render path hierarchy:
##   1. Vulkan -> DMA-BUF fd export -> GdkDmabufTextureBuilder (zero-copy when supported)
##   2. Vulkan -> RGBA8 readback -> GdkMemoryTexture (when DMA-BUF import fails)
##   3. Cairo CPU fallback (when Vulkan is unavailable, NIMI_FORCE_SOFTWARE=1,
##      or scene contains ops outside the GPU primitive pipeline)
##
## Note: Importing this module links `-lvulkan`. Normal Nimi apps do not import
## it unless opting into Vulkan rendering / verification.

when not defined(linux):
  {.error: "Linux Vulkan renderer requires Linux".}

import std/[monotimes, os, posix, strutils, times]
import ../platform/firewall
import ../scene/scene
import ./sprites
import ./gpu
import ../platform/linux/[ffi_glib, ffi_gtk4]

const vkHeader = (currentSourcePath.parentDir / "vulkan_reference.h").replace('\\', '/')
{.compile: "vulkan_reference.c".}
{.passL: "-lvulkan".}

const
  GdkMemoryR8G8B8A8 = cint(2) # GDK_MEMORY_R8G8B8A8

type
  VkDeviceInfo* {.importc: "NimiVkDeviceInfo", header: vkHeader, bycopy.} = object
    deviceName*: array[256, char]
    deviceType*: uint32
    apiVersion*: uint32
    supportsDmabufExport*: cint
    available*: cint

  VkDmabufExport* {.importc: "NimiVkDmabufExport", header: vkHeader, bycopy.} = object
    fd*: cint
    width*, height*, stride*, offset*, fourcc*: uint32
    modifier*: uint64
    exported*: cint

  VulkanSceneRendererObj = object
    ctx: pointer
    info*: VkDeviceInfo
    driverName*: string
    scale*: float32
    prevScene: Scene
    hasPrevScene: bool
    lastPixels: seq[uint8]
    windowPixels: seq[uint8]
    stats*: GpuFrameStats

  VulkanSceneRenderer* = ref VulkanSceneRendererObj

  GdkFrameResult* = object
    texture*: pointer
    path*: RenderPath
    fallbackReason*: string
    dmabufExported*: bool
    dmabufFourcc*: uint32
    dmabufModifier*: uint64

proc nimi_vk_probe(outInfo: ptr VkDeviceInfo): cint {.importc, cdecl, header: vkHeader.}
proc nimi_vk_context_init(enableDmabuf: cint, outInfo: ptr VkDeviceInfo): pointer {.importc, cdecl, header: vkHeader.}
proc nimi_vk_context_destroy(ctx: pointer) {.importc, cdecl, header: vkHeader.}
proc nimi_vk_context_render(ctx: pointer, width, height: uint32, clear, items: pointer,
                            count, draws: uint32, outPixels: pointer,
                            tryDmabufExport: cint,
                            dmabufOut: ptr VkDmabufExport): cint {.importc, cdecl, header: vkHeader.}

proc `=destroy`(r: VulkanSceneRendererObj) =
  if r.ctx != nil:
    nimi_vk_context_destroy(r.ctx)

proc close*(r: VulkanSceneRenderer) =
  if r == nil: return
  if r.ctx != nil:
    nimi_vk_context_destroy(r.ctx)
    r.ctx = nil
  r.hasPrevScene = false
  r.lastPixels.setLen(0)
  r.windowPixels.setLen(0)

proc ensureVkContext(r: VulkanSceneRenderer): bool =
  if r == nil: return false
  if r.ctx != nil: return true
  if r.info.available == 0: return false
  var info: VkDeviceInfo
  r.ctx = nimi_vk_context_init(cint(r.info.supportsDmabufExport != 0), addr info)
  if r.ctx != nil:
    r.info = info
    return true
  false

proc cstrFromBuf(buf: openArray[char]): string =
  for ch in buf:
    if ch == '\0': break
    result.add ch

proc deviceTypeName*(t: uint32): string =
  case t
  of 1: "Integrated GPU"
  of 2: "Discrete GPU"
  of 3: "Virtual GPU"
  of 4: "CPU (Software)"
  else: "Other"

proc probeVulkan*(): VkDeviceInfo =
  discard nimi_vk_probe(addr result)

proc newVulkanSceneRenderer*(): VulkanSceneRenderer =
  let info = probeVulkan()
  VulkanSceneRenderer(
    info: info,
    driverName: cstrFromBuf(info.deviceName) & " (" & deviceTypeName(info.deviceType) & ")",
    scale: 1.0'f32)

proc renderOffscreen*(r: VulkanSceneRenderer, s: Scene,
                      pixels: var seq[uint8]): GpuErrorKind =
  let t0 = getMonoTime()
  r.stats = GpuFrameStats(path: rpVulkanReadback)
  if forceSoftwareRender():
    r.stats.path = rpCpuFallback
    r.stats.fallbackReason = "NIMI_FORCE_SOFTWARE enabled"
    return geUnavailable
  if r == nil or r.info.available == 0:
    r.stats.path = rpCpuFallback
    r.stats.fallbackReason = "Vulkan device unavailable"
    return geUnavailable
  let w = max(1, int(s.width))
  let h = max(1, int(s.height))
  if r.hasPrevScene and r.lastPixels.len == w * h * 4:
    let d = dirtyBounds(r.prevScene, s)
    r.stats.dirtyRect = d.bounds
    if not d.dirty:
      pixels = r.lastPixels
      r.stats.partialRedraw = true
      r.stats.frameTimeUs = float64((getMonoTime() - t0).inNanoseconds) / 1000.0
      return geNone
  var prims: seq[GpuPrimitive]
  var draws: uint32
  if not compileSprites(s, prims, draws):
    r.stats.path = rpCpuFallback
    r.stats.fallbackReason = "unsupported scene op"
    return geUnsupportedScene
  if r == nil or not r.ensureVkContext():
    r.stats.path = rpCpuFallback
    r.stats.fallbackReason = "Vulkan device unavailable"
    return geUnavailable
  pixels.setLen(w * h * 4)
  var clearCol = s.clear
  let pPtr = if prims.len > 0: addr prims[0] else: nil
  let st = nimi_vk_context_render(r.ctx,
    w.uint32, h.uint32, addr clearCol, pPtr, prims.len.uint32, draws,
    addr pixels[0], 0, nil)
  if st != 0:
    pixels.setLen(0)
    r.stats.path = rpCpuFallback
    r.stats.fallbackReason = "Vulkan error " & $st
    return geSubmissionFailed
  r.prevScene = s
  r.hasPrevScene = true
  r.lastPixels = pixels
  r.stats.drawCalls = if prims.len > 0: 1 else: 0
  r.stats.primitiveCount = draws.int
  r.stats.frameTimeUs = float64((getMonoTime() - t0).inNanoseconds) / 1000.0
  geNone

proc closeFdDestroy(data: pointer) {.cdecl.} =
  ffiFirewall("render.vulkan.closeFd"):
    let fd = cint(cast[int](data))
    if fd >= 0: discard posix.close(fd)

proc memoryTexture(pixels: var seq[uint8], w, h: int): pointer =
  if gtk4Loaded and gdk_memory_texture_new != nil:
    let bytes = g_bytes_new(addr pixels[0], csize_t(pixels.len))
    result = gdk_memory_texture_new(cint(w), cint(h), GdkMemoryR8G8B8A8,
                                    bytes, csize_t(w * 4))
    g_bytes_unref(bytes)

proc renderToGdkTexture*(r: VulkanSceneRenderer, s: Scene, damage = Rect()): GdkFrameResult =
  ## Attempt Vulkan -> DMA-BUF -> GdkDmabufTextureBuilder; fall back to
  ## Vulkan readback -> GdkMemoryTexture, or report Cairo fallback cleanly.
  let t0 = getMonoTime()
  if forceSoftwareRender():
    result.path = rpCpuFallback
    result.fallbackReason = "NIMI_FORCE_SOFTWARE enabled"
    r.stats = GpuFrameStats(path: rpCpuFallback, fallbackReason: result.fallbackReason)
    return
  if r == nil or r.info.available == 0:
    result.path = rpCpuFallback
    result.fallbackReason = "Vulkan device unavailable"
    return
  let fullWidth = int(s.width)
  let fullHeight = int(s.height)
  if damage.w > 0 and damage.h > 0 and damage.x >= 0 and damage.y >= 0 and
      damage.x + damage.w <= s.width and damage.y + damage.h <= s.height and
      (damage.w < s.width or damage.h < s.height) and
      r.windowPixels.len == fullWidth * fullHeight * 4:
    var patch: seq[uint8]
    if r.renderOffscreen(s.cropDamage(damage), patch) == geNone:
      let rowBytes = damage.w.int * 4
      for y in 0 ..< damage.h.int:
        let offset = ((damage.y.int+y)*fullWidth+damage.x.int)*4
        copyMem(addr r.windowPixels[offset], addr patch[y*rowBytes], rowBytes)
      result.texture = memoryTexture(r.windowPixels, fullWidth, fullHeight)
      if result.texture != nil:
        result.path = rpVulkanReadback
        r.stats.partialRedraw = true
        r.stats.dirtyRect = damage
        return
  var prims: seq[GpuPrimitive]
  var draws: uint32
  if not compileSprites(s, prims, draws):
    result.path = rpCpuFallback
    result.fallbackReason = "unsupported scene op"
    r.stats = GpuFrameStats(path: rpCpuFallback, fallbackReason: result.fallbackReason)
    return
  if not r.ensureVkContext():
    result.path = rpCpuFallback
    result.fallbackReason = "Vulkan context initialization failed"
    r.stats = GpuFrameStats(path: rpCpuFallback, fallbackReason: result.fallbackReason)
    return
  let w = max(1, int(s.width))
  let h = max(1, int(s.height))
  var pixels = newSeq[uint8](w * h * 4)
  var clearCol = s.clear
  var dmabuf: VkDmabufExport
  let wantDmabuf = cint(r.info.supportsDmabufExport != 0 and dmabufBuilderAvailable())
  let pPtr = if prims.len > 0: addr prims[0] else: nil
  let st = nimi_vk_context_render(r.ctx,
    w.uint32, h.uint32, addr clearCol, pPtr, prims.len.uint32, draws,
    addr pixels[0], wantDmabuf, addr dmabuf)
  if st != 0:
    result.path = rpCpuFallback
    result.fallbackReason = "Vulkan submission failed (" & $st & ")"
    r.stats = GpuFrameStats(path: rpCpuFallback, fallbackReason: result.fallbackReason)
    return

  result.dmabufExported = dmabuf.exported != 0
  result.dmabufFourcc = dmabuf.fourcc
  result.dmabufModifier = dmabuf.modifier

  if dmabuf.exported != 0 and dmabuf.fd >= 0 and dmabufBuilderAvailable():
    let display = gdk_display_get_default()
    let builder = gdk_dmabuf_texture_builder_new()
    if display != nil and builder != nil:
      gdk_dmabuf_texture_builder_set_display(builder, display)
      gdk_dmabuf_texture_builder_set_width(builder, dmabuf.width)
      gdk_dmabuf_texture_builder_set_height(builder, dmabuf.height)
      gdk_dmabuf_texture_builder_set_fourcc(builder, dmabuf.fourcc)
      gdk_dmabuf_texture_builder_set_modifier(builder, dmabuf.modifier)
      gdk_dmabuf_texture_builder_set_premultiplied(builder, 0)
      gdk_dmabuf_texture_builder_set_n_planes(builder, 1)
      gdk_dmabuf_texture_builder_set_fd(builder, 0, dmabuf.fd)
      gdk_dmabuf_texture_builder_set_stride(builder, 0, dmabuf.stride)
      gdk_dmabuf_texture_builder_set_offset(builder, 0, dmabuf.offset)
      var gerr: pointer = nil
      let tex = gdk_dmabuf_texture_builder_build(
        builder, cast[pointer](closeFdDestroy), cast[pointer](int(dmabuf.fd)), addr gerr)
      g_object_unref(builder)
      if tex != nil:
        result.texture = tex
        r.windowPixels.setLen(0)
        result.path = rpVulkanDmabuf
        r.stats = GpuFrameStats(
          path: rpVulkanDmabuf, drawCalls: 1, primitiveCount: draws.int,
          frameTimeUs: float64((getMonoTime() - t0).inNanoseconds) / 1000.0)
        return
      else:
        if gerr != nil:
          let err = cast[ptr GError](gerr)
          result.fallbackReason =
            if err.message != nil: "DMA-BUF import failed: " & $err.message
            else: "DMA-BUF import failed"
          if g_error_free != nil: g_error_free(gerr)
        else:
          result.fallbackReason = "DMA-BUF import returned nil"
        discard posix.close(dmabuf.fd)
    else:
      result.fallbackReason = "GDK display or DMA-BUF builder unavailable"
      discard posix.close(dmabuf.fd)
  else:
    result.fallbackReason =
      if r.info.supportsDmabufExport == 0: "Vulkan driver lacks DMA-BUF export"
      elif not dmabufBuilderAvailable(): "GTK4 GdkDmabufTextureBuilder unavailable"
      else: "Vulkan DMA-BUF export skipped or failed"

  # Fallback 2: Vulkan readback -> GdkMemoryTexture
  if gtk4Loaded and gdk_memory_texture_new != nil:
    r.windowPixels = move(pixels)
    let tex = memoryTexture(r.windowPixels, w, h)
    if tex != nil:
      result.texture = tex
      result.path = rpVulkanReadback
      r.stats = GpuFrameStats(
        path: rpVulkanReadback, drawCalls: 1, primitiveCount: draws.int,
        fallbackReason: result.fallbackReason,
        frameTimeUs: float64((getMonoTime() - t0).inNanoseconds) / 1000.0)
      return

  result.path = rpCpuFallback
  r.stats = GpuFrameStats(path: rpCpuFallback, fallbackReason: result.fallbackReason)

proc toGpuRenderer*(r: VulkanSceneRenderer): GpuRenderer =
  GpuRenderer(
    capabilities: proc(): GpuCapabilities =
      GpuCapabilities(
        backendName: "vulkan",
        path: if r != nil and r.info.available != 0: rpVulkanReadback else: rpCpuFallback,
        supportsDmabuf: r != nil and r.info.supportsDmabufExport != 0,
        supportsRoundedRects: true,
        supportsGradients: true,
        supportsText: true,
        maxTextureSize: 8192,
        driverInfo: if r != nil: r.driverName else: "unavailable"),
    renderOffscreen: proc(s: Scene, pixels: var seq[uint8]): GpuErrorKind =
      r.renderOffscreen(s, pixels),
    resize: proc(width, height: int, scale: float32) =
      if r != nil:
        r.scale = scale
        r.hasPrevScene = false,
    handleDeviceLost: proc(): bool =
      if r == nil: return false
      r.close()
      r.info = probeVulkan()
      r.ensureVkContext(),
    lastStats: proc(): GpuFrameStats =
      if r != nil: r.stats else: GpuFrameStats(path: rpCpuFallback),
    close: proc() =
      if r != nil:
        r.close())
