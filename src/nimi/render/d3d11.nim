## Windows D3D11 + DirectComposition GPU Scene renderer wrapper (B2).
## Implements the portable GpuRenderer contract with hardware -> WARP fallback
## and DXGI device-lost detection.

when not defined(windows):
  {.error: "D3D11 renderer requires Windows".}

import std/[monotimes, times]
import ../scene/scene
import ./sprites
import ./[gpu, rectbatch]

{.compile: "d3d11_reference.c".}
{.passL: "-ld3d11 -ldxguid".}

const
  DxgiErrorDeviceRemoved = cint(-2005270523) # 0x887A0005
  DxgiErrorDeviceReset = cint(-2005270521)   # 0x887A0007

proc nimi_d3d_dcomp_probe(): cint {.importc, cdecl.}
proc nimi_d3d_reference(width, height: uint32, clear, items: pointer,
                        count: uint32, outPixels: pointer): cint {.importc, cdecl.}
proc nimi_d3d_render_primitives(width, height: uint32, clear, items: pointer,
                                count, draws: uint32, outPixels: pointer,
                                forceWarp: cint, usedWarpOut: ptr cint): cint {.importc, cdecl.}

type
  D3D11SceneRenderer* = ref object
    forceWarp*: bool
    dcompAvailable*: bool
    scale*: float32
    prevScene: Scene
    hasPrevScene: bool
    lastPixels: seq[uint8]
    stats*: GpuFrameStats

proc newD3D11SceneRenderer*(forceWarp = false): D3D11SceneRenderer =
  D3D11SceneRenderer(
    forceWarp: forceWarp or forceSoftwareRender(),
    dcompAvailable: nimi_d3d_dcomp_probe() != 0,
    scale: 1.0'f32)

proc renderOffscreen*(r: D3D11SceneRenderer, s: Scene,
                      pixels: var seq[uint8]): GpuErrorKind =
  let t0 = getMonoTime()
  r.stats = GpuFrameStats(path: rpD3D11)
  if forceSoftwareRender():
    r.stats.path = rpCpuFallback
    r.stats.fallbackReason = "NIMI_FORCE_SOFTWARE enabled"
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
  pixels.setLen(w * h * 4)
  var clearColor = s.clear
  var usedWarp: cint = 0
  let pPtr = if prims.len > 0: addr prims[0] else: nil
  var hr = nimi_d3d_render_primitives(
    w.uint32, h.uint32, addr clearColor, pPtr, prims.len.uint32, draws,
    addr pixels[0], cint(r.forceWarp), addr usedWarp)
  if hr != 0:
    # Fallback to ClearView solid batch if d3dcompiler_47.dll is unavailable.
    var solid: seq[SolidRect]
    if solidBatch(s, solid):
      let sPtr = if solid.len > 0: addr solid[0] else: nil
      hr = nimi_d3d_reference(w.uint32, h.uint32, addr clearColor, sPtr,
                              solid.len.uint32, addr pixels[0])
  if hr == DxgiErrorDeviceRemoved or hr == DxgiErrorDeviceReset:
    r.hasPrevScene = false
    r.stats.path = rpCpuFallback
    r.stats.fallbackReason = "DXGI device lost"
    return geDeviceLost
  if hr != 0:
    pixels.setLen(0)
    r.stats.path = rpCpuFallback
    r.stats.fallbackReason = "D3D11 error " & $hr
    return geSubmissionFailed
  r.prevScene = s
  r.hasPrevScene = true
  r.lastPixels = pixels
  r.stats.drawCalls = if prims.len > 0: 1 else: 0
  r.stats.primitiveCount = draws.int
  r.stats.frameTimeUs = float64((getMonoTime() - t0).inNanoseconds) / 1000.0
  geNone

proc toGpuRenderer*(r: D3D11SceneRenderer): GpuRenderer =
  GpuRenderer(
    capabilities: proc(): GpuCapabilities =
      GpuCapabilities(
        backendName: if r.dcompAvailable: "d3d11+dcomp" else: "d3d11",
        path: rpD3D11,
        supportsDmabuf: false,
        supportsRoundedRects: true,
        supportsGradients: true,
        supportsText: true,
        maxTextureSize: 16384,
        driverInfo: if r.forceWarp: "D3D11 WARP" else: "D3D11 Hardware/WARP"),
    renderOffscreen: proc(s: Scene, pixels: var seq[uint8]): GpuErrorKind =
      r.renderOffscreen(s, pixels),
    resize: proc(width, height: int, scale: float32) =
      r.scale = scale
      r.hasPrevScene = false,
    handleDeviceLost: proc(): bool =
      r.hasPrevScene = false
      r.lastPixels.setLen(0)
      true,
    lastStats: proc(): GpuFrameStats = r.stats,
    close: proc() =
      r.hasPrevScene = false
      r.lastPixels.setLen(0))
