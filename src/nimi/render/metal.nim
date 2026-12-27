## Metal layer-effect renderer for the paper shredder.
##
## Two passes mirror MyGo's mask + LayerEffect idea:
##   1. strip quads (and the intact card) are rendered into an RGBA8 mask;
##      the mask stores the source UV in RG and coverage in A;
##   2. a full-screen shader samples the mask and the paper texture, then the
##      slot hardware is drawn as solid geometry.
##
## This is intentionally independent of AppKit and effect simulations: callers
## pass mask `(x, y, u, v)` triangle vertices (or any simulation providing
## `shredMaskVertices`) and render to an offscreen texture or CAMetalLayer.
## All calls are main-thread only.

when defined(macosx):
  import ../platform/darwin/objc
else:
  type
    Id = pointer
    NSUInteger = uint

when defined(macosx):
  import std/[dynlib, monotimes, times]
  import ../cache
  import ../scene/scene
  import ./[cg, gpu, rectbatch]

type
  MTLOrigin {.bycopy.} = object
    x*, y*, z*: NSUInteger
  MTLSize {.bycopy.} = object
    w*, h*, d*: NSUInteger
  MTLRegion {.bycopy.} = object
    origin*: MTLOrigin
    size*: MTLSize
  MTLClearColor {.bycopy.} = object
    r*, g*, b*, a*: float64

  MetalShred* = ref object
    ok*: bool
    error*: string
    device*: Id
    queue*: Id
    maskTex*: Id
    sourceTex*: Id
    targetTex*: Id
    targetW*, targetH*: int
    maskW*, maskH*: int
    sourceW*, sourceH*: int
    maskPipeline*: Id
    layerPipeline*: Id
    solidPipeline*: Id
    maskBuffers*: array[2, Id]
    maskBufferBytes*: int
    maskBufferIndex*: int
    solidBuffer*: Id
    solidBufferBytes*: int

const
  MTLPixelFormatRGBA8Unorm = NSUInteger(70)
  MTLPixelFormatBGRA8Unorm = NSUInteger(80)
  MTLPrimitiveTypeTriangle = NSUInteger(3)
  MTLLoadActionClear = NSUInteger(2)
  MTLStoreActionStore = NSUInteger(1)
  MTLResourceStorageModeShared = NSUInteger(0)
  MTLTextureUsageShaderRead = NSUInteger(1)
  MTLTextureUsageRenderTarget = NSUInteger(4)
  MTLBlendOperationAdd = NSUInteger(0)
  MTLBlendFactorOne = NSUInteger(1)
  MTLBlendFactorSourceAlpha = NSUInteger(4)
  MTLBlendFactorOneMinusSourceAlpha = NSUInteger(5)

when defined(macosx):
  let
    metalLib = loadLib("/System/Library/Frameworks/Metal.framework/Metal")
    metalDeviceFn = cast[proc(): Id {.cdecl.}](
      symAddr(metalLib, "MTLCreateSystemDefaultDevice"))

  type
    MsgSendError = proc(a: Id, s: SEL, b: Id, c: Id,
                        e: ptr Id): Id {.cdecl.}
    MsgSendTextureDesc = proc(a: Id, s: SEL, pixelFormat: NSUInteger,
                              width, height: NSUInteger,
                              mipmapped: bool): Id {.cdecl.}
    MsgSendBufferBytes = proc(a: Id, s: SEL, bytes: pointer,
                              length, options: NSUInteger): Id {.cdecl.}
    MsgSendBufferLength = proc(a: Id, s: SEL, length,
                               options: NSUInteger): Id {.cdecl.}
    MsgSendReplaceRegion = proc(a: Id, s: SEL, region: MTLRegion,
                                level: NSUInteger, bytes: pointer,
                                bytesPerRow: NSUInteger) {.cdecl.}
    MsgSendGetBytes = proc(a: Id, s: SEL, bytes: pointer, bytesPerRow: NSUInteger,
                           region: MTLRegion,
                           level: NSUInteger) {.cdecl.}
    MsgSendSetVertexBuffer = proc(a: Id, s: SEL, buffer: Id, offset,
                                  index: NSUInteger) {.cdecl.}
    MsgSendSetVertexBytes = proc(a: Id, s: SEL, bytes: pointer, length,
                                 index: NSUInteger) {.cdecl.}
    MsgSendSetFragmentTexture = proc(a: Id, s: SEL, texture: Id,
                                     index: NSUInteger) {.cdecl.}
    MsgSendSetFragmentBytes = proc(a: Id, s: SEL, bytes: pointer, length,
                                   index: NSUInteger) {.cdecl.}
    MsgSendDraw = proc(a: Id, s: SEL, typ: NSUInteger, start,
                       count: NSUInteger) {.cdecl.}
    MsgSendSetPixelFormat = proc(a: Id, s: SEL, format: NSUInteger) {.cdecl.}
    MsgSendSetBool = proc(a: Id, s: SEL, flag: bool) {.cdecl.}
    MsgSendDrawInstanced = proc(a: Id, s: SEL, typ: NSUInteger, start,
                                count, instances: NSUInteger) {.cdecl.}
    MsgSendSetClearColor = proc(a: Id, s: SEL, color: MTLClearColor) {.cdecl.}
    MsgSendSetTexture = proc(a: Id, s: SEL, texture: Id) {.cdecl.}
    MsgSendSetPipeline = proc(a: Id, s: SEL, pipeline: Id) {.cdecl.}
    MsgSendSetFunction = proc(a: Id, s: SEL, fn: Id) {.cdecl.}

  proc mtlSel(name: string): SEL = sel(name)

  proc newTexture(device: Id, fmt: NSUInteger, w, h: int, usage: NSUInteger): Id =
    let desc = cast[MsgSendTextureDesc](msgSend)(
      loadClass("MTLTextureDescriptor"),
      mtlSel("texture2DDescriptorWithPixelFormat:width:height:mipmapped:"),
      fmt, NSUInteger(w), NSUInteger(h), false)
    if desc == nil:
      return nil
    sendVoidUInt(desc, mtlSel("setUsage:"), usage)
    sendVoidUInt(desc, mtlSel("setStorageMode:"), MTLResourceStorageModeShared)
    result = sendId1(device, mtlSel("newTextureWithDescriptor:"), desc)

  proc pipeline(device: Id, library: Id, vertexName, fragmentName: string,
                pixelFormat: NSUInteger, errorOut: var string,
                blending = false): Id =
    let vf = sendId1(library, mtlSel("newFunctionWithName:"),
                     nsString(vertexName))
    let ff = sendId1(library, mtlSel("newFunctionWithName:"),
                     nsString(fragmentName))
    if vf == nil or ff == nil:
      errorOut = "missing Metal shader function"
      return nil
    let desc = send0(loadClass("MTLRenderPipelineDescriptor"), sel("new"))
    cast[MsgSendSetFunction](msgSend)(desc, mtlSel("setVertexFunction:"), vf)
    cast[MsgSendSetFunction](msgSend)(desc, mtlSel("setFragmentFunction:"), ff)
    let atts = send0(desc, mtlSel("colorAttachments"))
    let att = sendIdUInt(atts, mtlSel("objectAtIndexedSubscript:"), 0)
    cast[MsgSendSetPixelFormat](msgSend)(att, mtlSel("setPixelFormat:"),
                                         pixelFormat)
    if blending:
      cast[MsgSendSetBool](msgSend)(att, mtlSel("setBlendingEnabled:"), true)
      sendVoidUInt(att, mtlSel("setRgbBlendOperation:"), MTLBlendOperationAdd)
      sendVoidUInt(att, mtlSel("setAlphaBlendOperation:"), MTLBlendOperationAdd)
      sendVoidUInt(att, mtlSel("setSourceRGBBlendFactor:"), MTLBlendFactorSourceAlpha)
      sendVoidUInt(att, mtlSel("setDestinationRGBBlendFactor:"), MTLBlendFactorOneMinusSourceAlpha)
      sendVoidUInt(att, mtlSel("setSourceAlphaBlendFactor:"), MTLBlendFactorOne)
      sendVoidUInt(att, mtlSel("setDestinationAlphaBlendFactor:"), MTLBlendFactorOneMinusSourceAlpha)
    var err: Id = nil
    result = cast[MsgSendError](msgSend)(
      device, mtlSel("newRenderPipelineStateWithDescriptor:error:"),
      desc, nil, addr err)
    if result == nil:
      if err != nil:
        errorOut = goString(send0(err, mtlSel("localizedDescription")))
      else:
        errorOut = "Metal pipeline creation failed"
    release(vf)
    release(ff)
    release(desc)

  const shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct MaskOut {
  float4 position [[position]];
  float2 uv;
};

vertex MaskOut vs_mask(const device float4 *verts [[buffer(0)]],
                       constant float2 &size [[buffer(1)]],
                       uint vid [[vertex_id]]) {
  float4 v = verts[vid];
  float2 p = v.xy / size;
  MaskOut o;
  o.position = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
  o.uv = v.zw;
  return o;
}

fragment float4 fs_mask(MaskOut in [[stage_in]]) {
  return float4(in.uv, 0.0, 1.0);
}

struct LayerOut {
  float4 position [[position]];
  float2 uv;
};

vertex LayerOut vs_full(uint vid [[vertex_id]]) {
  float2 p = float2((vid == 1 || vid == 2 || vid == 4) ? 1.0 : 0.0,
                    (vid == 2 || vid == 4 || vid == 5) ? 1.0 : 0.0);
  LayerOut o;
  o.position = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
  o.uv = p;
  return o;
}

fragment float4 fs_layer(LayerOut in [[stage_in]],
                         texture2d<float> mask [[texture(0)]],
                         texture2d<float> source [[texture(1)]]) {
  constexpr sampler s(coord::normalized, filter::linear,
                      address::clamp_to_edge);
  float4 m = mask.sample(s, in.uv);
  if (m.a < 0.01) {
    discard_fragment();
  }
  float2 uv = m.rg / max(m.a, 0.0001);
  return source.sample(s, uv);
}

vertex float4 vs_solid(const device float2 *pos [[buffer(0)]],
                       constant float2 &size [[buffer(1)]],
                       uint vid [[vertex_id]]) {
  float2 p = pos[vid] / size;
  return float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
}

fragment float4 fs_solid(constant float4 &color [[buffer(0)]]) {
  return color;
}
"""

  proc compileLibrary(device: Id, errorOut: var string): Id =
    var err: Id = nil
    result = cast[MsgSendError](msgSend)(
      device, mtlSel("newLibraryWithSource:options:error:"),
      nsString(shaderSource), nil, addr err)
    if result == nil:
      if err != nil:
        errorOut = goString(send0(err, mtlSel("localizedDescription")))
      else:
        errorOut = "Metal shader compilation failed"

  proc uploadSource(device: Id, pixels: seq[uint8], w, h: int): Id =
    let tex = newTexture(device, MTLPixelFormatRGBA8Unorm, w, h,
                         MTLTextureUsageShaderRead)
    if tex == nil:
      return nil
    var data = pixels
    let region = MTLRegion(
      origin: MTLOrigin(x: 0, y: 0, z: 0),
      size: MTLSize(w: NSUInteger(w), h: NSUInteger(h), d: 1))
    cast[MsgSendReplaceRegion](msgSend)(
      tex, mtlSel("replaceRegion:mipmapLevel:withBytes:bytesPerRow:"),
      region, 0, addr data[0], NSUInteger(w * 4))
    result = tex

  proc newPipelineBuffer(device: Id, size: int): Id =
    cast[MsgSendBufferLength](msgSend)(
      device, mtlSel("newBufferWithLength:options:"), NSUInteger(size),
      MTLResourceStorageModeShared)

  proc ensureTarget(m: MetalShred, w, h: int) =
    if m.targetTex != nil and m.targetW == w and m.targetH == h:
      return
    if m.targetTex != nil:
      release(m.targetTex)
    m.targetTex = newTexture(m.device, MTLPixelFormatBGRA8Unorm, w, h,
                             MTLTextureUsageShaderRead or
                             MTLTextureUsageRenderTarget)
    m.targetW = w
    m.targetH = h

  proc encodeMask(m: MetalShred, verts: openArray[float32], cb: Id) =
    var idx = 0
    if verts.len > 0:
      let bytes = verts.len * 4
      if bytes > m.maskBufferBytes:
        for i in 0 ..< 2:
          if m.maskBuffers[i] != nil:
            release(m.maskBuffers[i])
          m.maskBuffers[i] = newPipelineBuffer(m.device, bytes)
        m.maskBufferBytes = bytes
      idx = m.maskBufferIndex
      m.maskBufferIndex = 1 - idx
      if m.maskBuffers[idx] != nil:
        let dest = send0(m.maskBuffers[idx], mtlSel("contents"))
        if dest != nil:
          copyMem(dest, unsafeAddr verts[0], bytes)
        else:
          idx = -1
      else:
        idx = -1

    let pass = send0(loadClass("MTLRenderPassDescriptor"),
                     mtlSel("renderPassDescriptor"))
    let atts = send0(pass, mtlSel("colorAttachments"))
    let att = sendIdUInt(atts, mtlSel("objectAtIndexedSubscript:"), 0)
    cast[MsgSendSetTexture](msgSend)(att, mtlSel("setTexture:"), m.maskTex)
    sendVoidUInt(att, mtlSel("setLoadAction:"), MTLLoadActionClear)
    sendVoidUInt(att, mtlSel("setStoreAction:"), MTLStoreActionStore)
    cast[MsgSendSetClearColor](msgSend)(
      att, mtlSel("setClearColor:"), MTLClearColor(r: 0, g: 0, b: 0, a: 0))
    let enc = sendId1(cb, mtlSel("renderCommandEncoderWithDescriptor:"), pass)
    if enc == nil:
      return
    if idx >= 0 and verts.len > 0:
      cast[MsgSendSetPipeline](msgSend)(enc, mtlSel("setRenderPipelineState:"),
                                        m.maskPipeline)
      cast[MsgSendSetVertexBuffer](msgSend)(
        enc, mtlSel("setVertexBuffer:offset:atIndex:"),
        m.maskBuffers[idx], 0, 0)
      var size = (float32(m.maskW), float32(m.maskH))
      cast[MsgSendSetVertexBytes](msgSend)(
        enc, mtlSel("setVertexBytes:length:atIndex:"),
        addr size, 8, 1)
      cast[MsgSendDraw](msgSend)(
        enc, mtlSel("drawPrimitives:vertexStart:vertexCount:"),
        MTLPrimitiveTypeTriangle, 0, NSUInteger(verts.len div 4))
    sendVoid(enc, mtlSel("endEncoding"))

  proc encodeLayer(m: MetalShred, stageW, stageH, slot: float32, target: Id,
                   cb: Id) =
    let pass = send0(loadClass("MTLRenderPassDescriptor"),
                     mtlSel("renderPassDescriptor"))
    let atts = send0(pass, mtlSel("colorAttachments"))
    let att = sendIdUInt(atts, mtlSel("objectAtIndexedSubscript:"), 0)
    cast[MsgSendSetTexture](msgSend)(att, mtlSel("setTexture:"), target)
    sendVoidUInt(att, mtlSel("setLoadAction:"), MTLLoadActionClear)
    sendVoidUInt(att, mtlSel("setStoreAction:"), MTLStoreActionStore)
    cast[MsgSendSetClearColor](msgSend)(
      att, mtlSel("setClearColor:"),
      MTLClearColor(r: 0.125, g: 0.125, b: 0.125, a: 1))
    let enc = sendId1(cb, mtlSel("renderCommandEncoderWithDescriptor:"), pass)
    if enc == nil:
      return
    cast[MsgSendSetPipeline](msgSend)(enc, mtlSel("setRenderPipelineState:"),
                                      m.layerPipeline)
    cast[MsgSendSetFragmentTexture](msgSend)(
      enc, mtlSel("setFragmentTexture:atIndex:"), m.maskTex, 0)
    cast[MsgSendSetFragmentTexture](msgSend)(
      enc, mtlSel("setFragmentTexture:atIndex:"), m.sourceTex, 1)
    cast[MsgSendDraw](msgSend)(
      enc, mtlSel("drawPrimitives:vertexStart:vertexCount:"),
      MTLPrimitiveTypeTriangle, 0, 6)

    # Slot hardware: a gray bar and a dark slit. Keep these in stage space so
    # they line up with the mask/texture passes at any drawable resolution.
    let slotW = 370.0'f32
    let sx = stageW / 2 - slotW / 2
    var solid: seq[float32]
    proc addSolid(x, y: float32) =
      solid.add x
      solid.add y
    proc addRect(x, y, w, h: float32) =
      addSolid(x, y)
      addSolid(x + w, y)
      addSolid(x + w, y + h)
      addSolid(x, y)
      addSolid(x + w, y + h)
      addSolid(x, y + h)
    addRect(sx, slot - 10, slotW, 20)
    addRect(sx + 14, slot - 2, slotW - 28, 4)
    if solid.len > 0:
      if m.solidBuffer == nil or m.solidBufferBytes < solid.len * 4:
        if m.solidBuffer != nil:
          release(m.solidBuffer)
        m.solidBuffer = newPipelineBuffer(m.device, solid.len * 4)
        m.solidBufferBytes = solid.len * 4
      if m.solidBuffer != nil:
        let dest = send0(m.solidBuffer, mtlSel("contents"))
        if dest != nil:
          copyMem(dest, unsafeAddr solid[0], solid.len * 4)
          cast[MsgSendSetPipeline](msgSend)(
            enc, mtlSel("setRenderPipelineState:"), m.solidPipeline)
          cast[MsgSendSetVertexBuffer](msgSend)(
            enc, mtlSel("setVertexBuffer:offset:atIndex:"), m.solidBuffer, 0, 0)
          # The solid vertex shader receives stage-space pixels; use the
          # drawable size for its NDC conversion, not the mask size.
          var drawableSize = (float32(stageW), float32(stageH))
          cast[MsgSendSetVertexBytes](msgSend)(
            enc, mtlSel("setVertexBytes:length:atIndex:"), addr drawableSize, 8, 1)
          var gray = (0.333'f32, 0.333'f32, 0.333'f32, 1'f32)
          cast[MsgSendSetFragmentBytes](msgSend)(
            enc, mtlSel("setFragmentBytes:length:atIndex:"), addr gray, 16, 0)
          cast[MsgSendDraw](msgSend)(
            enc, mtlSel("drawPrimitives:vertexStart:vertexCount:"),
            MTLPrimitiveTypeTriangle, 0, 6)
          # Dark slit, second draw with a different fragment color.
          var dark = (0.067'f32, 0.067'f32, 0.067'f32, 1'f32)
          cast[MsgSendSetFragmentBytes](msgSend)(
            enc, mtlSel("setFragmentBytes:length:atIndex:"), addr dark, 16, 0)
          cast[MsgSendDraw](msgSend)(
            enc, mtlSel("drawPrimitives:vertexStart:vertexCount:"),
            MTLPrimitiveTypeTriangle, 6, 6)
    sendVoid(enc, mtlSel("endEncoding"))

  proc initMetalShred(m: MetalShred, pixels: seq[uint8], sourceW,
                      sourceH: int, maskW, maskH: int): bool =
    m.device = metalDeviceFn()
    if m.device == nil:
      m.error = "no Metal device"
      return false
    m.queue = send0(m.device, mtlSel("newCommandQueue"))
    if m.queue == nil:
      m.error = "cannot create Metal command queue"
      return false
    var err = ""
    let library = compileLibrary(m.device, err)
    if library == nil:
      m.error = err
      return false
    defer: release(library)
    m.maskPipeline = pipeline(m.device, library, "vs_mask", "fs_mask",
                              MTLPixelFormatRGBA8Unorm, err)
    if m.maskPipeline == nil:
      m.error = err
      return false
    m.layerPipeline = pipeline(m.device, library, "vs_full", "fs_layer",
                               MTLPixelFormatBGRA8Unorm, err)
    if m.layerPipeline == nil:
      m.error = err
      return false
    m.solidPipeline = pipeline(m.device, library, "vs_solid", "fs_solid",
                               MTLPixelFormatBGRA8Unorm, err)
    if m.solidPipeline == nil:
      m.error = err
      return false
    m.sourceW = sourceW
    m.sourceH = sourceH
    m.maskW = maskW
    m.maskH = maskH
    m.maskTex = newTexture(m.device, MTLPixelFormatRGBA8Unorm, maskW, maskH,
                           MTLTextureUsageShaderRead or
                           MTLTextureUsageRenderTarget)
    if m.maskTex == nil:
      m.error = "cannot allocate mask texture"
      return false
    m.sourceTex = uploadSource(m.device, pixels, sourceW, sourceH)
    if m.sourceTex == nil:
      m.error = "cannot upload paper texture"
      return false
    result = true

  proc renderMaskToTarget*(m: MetalShred, maskVerts: openArray[float32],
                           stageW, stageH, slot: float32, target: Id): bool =
    if m == nil or not m.ok or target == nil:
      return false
    let cb = send0(m.queue, mtlSel("commandBuffer"))
    if cb == nil:
      return false
    m.encodeMask(maskVerts, cb)
    m.encodeLayer(stageW, stageH, slot, target, cb)
    sendVoid(cb, mtlSel("commit"))
    sendVoid(cb, mtlSel("waitUntilCompleted"))
    result = true

  proc renderMaskToLayer*(m: MetalShred, maskVerts: openArray[float32],
                          layer: Id, stageW, stageH, slot: float32): bool =
    ## Render one frame into a CAMetalLayer's next drawable. The mask pass and
    ## the layer pass are encoded into one command buffer, then presented.
    if m == nil or not m.ok or layer == nil:
      return false
    let drawable = send0(layer, mtlSel("nextDrawable"))
    if drawable == nil:
      return false
    let target = send0(drawable, mtlSel("texture"))
    if target == nil:
      return false
    let cb = send0(m.queue, mtlSel("commandBuffer"))
    if cb == nil:
      return false
    m.encodeMask(maskVerts, cb)
    m.encodeLayer(stageW, stageH, slot, target, cb)
    sendVoidId(cb, mtlSel("presentDrawable:"), drawable)
    sendVoid(cb, mtlSel("commit"))
    result = true

  proc renderMaskOffscreen*(m: MetalShred, maskVerts: openArray[float32],
                            width, height: int, slot: float32): seq[uint8] =
    if m == nil or not m.ok:
      return
    m.ensureTarget(width, height)
    if m.targetTex == nil:
      return
    if not m.renderMaskToTarget(maskVerts, float32(width), float32(height),
                                slot, m.targetTex):
      return
    let stride = width * 4
    result = newSeq[uint8](stride * height)
    let region = MTLRegion(
      origin: MTLOrigin(x: 0, y: 0, z: 0),
      size: MTLSize(w: NSUInteger(width), h: NSUInteger(height), d: 1))
    cast[MsgSendGetBytes](msgSend)(
      m.targetTex, mtlSel("getBytes:bytesPerRow:fromRegion:mipmapLevel:"),
      addr result[0], NSUInteger(stride), region, 0)
    # The drawable-compatible target is BGRA8Unorm; expose RGBA to callers.
    for i in 0 ..< width * height:
      let p = i * 4
      let b = result[p]
      result[p] = result[p + 2]
      result[p + 2] = b

  proc renderToTarget*[S](m: MetalShred, sim: S, stageW, stageH, slot,
                          cardTop: float32, target: Id): bool =
    mixin shredMaskVertices
    if m == nil or not m.ok or target == nil:
      return false
    let verts = shredMaskVertices(sim, m.sourceW, m.sourceH, m.maskW, m.maskH,
                                  stageW, stageH, slot, cardTop)
    m.renderMaskToTarget(verts, stageW, stageH, slot, target)

  proc renderToLayer*[S](m: MetalShred, sim: S, layer: Id,
                         stageW, stageH, slot, cardTop: float32): bool =
    mixin shredMaskVertices
    if m == nil or not m.ok or layer == nil:
      return false
    let verts = shredMaskVertices(sim, m.sourceW, m.sourceH, m.maskW, m.maskH,
                                  stageW, stageH, slot, cardTop)
    m.renderMaskToLayer(verts, layer, stageW, stageH, slot)

  proc renderOffscreen*[S](m: MetalShred, sim: S, width, height: int,
                           slot, cardTop: float32): seq[uint8] =
    mixin shredMaskVertices
    if m == nil or not m.ok:
      return
    let verts = shredMaskVertices(sim, m.sourceW, m.sourceH, m.maskW, m.maskH,
                                  float32(width), float32(height), slot, cardTop)
    m.renderMaskOffscreen(verts, width, height, slot)

proc close*(m: MetalShred) =
  ## Release Metal textures, pipelines, buffers, queue, and device. Safe to
  ## call more than once. Do not render afterwards without creating a new
  ## MetalShred.
  if m == nil:
    return
  when defined(macosx):
    for tex in [m.maskTex, m.sourceTex, m.targetTex]:
      if tex != nil:
        release(tex)
    for pipe in [m.maskPipeline, m.layerPipeline, m.solidPipeline]:
      if pipe != nil:
        release(pipe)
    for buf in m.maskBuffers:
      if buf != nil:
        release(buf)
    if m.solidBuffer != nil:
      release(m.solidBuffer)
    if m.queue != nil:
      release(m.queue)
    if m.device != nil:
      release(m.device)
  m.maskTex = nil
  m.sourceTex = nil
  m.targetTex = nil
  m.maskPipeline = nil
  m.layerPipeline = nil
  m.solidPipeline = nil
  m.maskBuffers = [nil, nil]
  m.solidBuffer = nil
  m.queue = nil
  m.device = nil
  m.targetW = 0
  m.targetH = 0
  m.ok = false

proc newMetalShred*(pixels: seq[uint8], sourceW, sourceH: int,
                    maskW = 1024, maskH = 512): MetalShred =
  result = MetalShred()
  when defined(macosx):
    if pixels.len < sourceW * sourceH * 4:
      result.error = "paper pixel buffer is too small"
      return
    if not result.initMetalShred(pixels, sourceW, sourceH, maskW, maskH):
      return
    result.ok = true
  else:
    result.error = "Metal is only available on macOS"

when defined(macosx):
  const sceneShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct GpuPrim {
  float4 bounds;      // x, y, w, h
  float4 clipRect;    // x, y, w, h
  float4 color;       // r, g, b, a
  float4 endColor;    // r, g, b, a
  float4 params;      // radius, strokeWidth/blur, clipRadius, flags
};

struct PrimOut {
  float4 position [[position]];
  float2 pixelPos;
  uint idx [[flat]];
};

static float sdRoundBox(float2 p, float2 b, float r) {
  float2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vertex PrimOut vs_prim(const device GpuPrim *prims [[buffer(0)]],
                       constant float2 &viewport [[buffer(1)]],
                       uint vid [[vertex_id]],
                       uint iid [[instance_id]]) {
  GpuPrim pr = prims[iid];
  int kind = int(pr.params.w + 0.5) & 3;
  float pad = (kind == 3) ? max(pr.params.y, 1.0) : 0.0;
  float2 p0 = pr.bounds.xy - float2(pad);
  float2 sz = pr.bounds.zw + float2(pad * 2.0);
  float2 corner = float2((vid == 1 || vid == 2 || vid == 4) ? 1.0 : 0.0,
                         (vid == 2 || vid == 4 || vid == 5) ? 1.0 : 0.0);
  float2 px = p0 + corner * sz;
  float2 ndc = float2((px.x / viewport.x) * 2.0 - 1.0,
                      1.0 - (px.y / viewport.y) * 2.0);
  PrimOut o;
  o.position = float4(ndc, 0.0, 1.0);
  o.pixelPos = px;
  o.idx = iid;
  return o;
}

fragment float4 fs_prim(PrimOut in [[stage_in]],
                        const device GpuPrim *prims [[buffer(0)]]) {
  GpuPrim pr = prims[in.idx];
  float2 pos = in.pixelPos;
  float4 cl = pr.clipRect;
  if (pos.x < cl.x || pos.x >= cl.x + cl.z || pos.y < cl.y || pos.y >= cl.y + cl.w) {
    discard_fragment();
  }
  float clipCov = 1.0;
  if (pr.params.z > 0.001) {
    float2 ch = cl.zw * 0.5;
    float cr = min(pr.params.z, min(ch.x, ch.y));
    float cd = sdRoundBox(pos - (cl.xy + ch), ch, cr);
    clipCov = clamp(0.5 - cd, 0.0, 1.0);
    if (clipCov <= 0.001) discard_fragment();
  }
  float2 halfSz = pr.bounds.zw * 0.5;
  float2 center = pr.bounds.xy + halfSz;
  float rad = min(pr.params.x, min(halfSz.x, halfSz.y));
  float d = sdRoundBox(pos - center, halfSz, rad);
  int flags = int(pr.params.w + 0.5);
  int kind = flags & 3;
  float4 outCol = pr.color;
  if (kind == 0) {
    float cov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : clamp(0.5 - d, 0.0, 1.0);
    outCol.a *= cov;
  } else if (kind == 1) {
    bool horiz = (flags & 4) != 0;
    float t = horiz
      ? clamp((pos.x - pr.bounds.x) / max(pr.bounds.z, 1.0), 0.0, 1.0)
      : clamp((pos.y - pr.bounds.y) / max(pr.bounds.w, 1.0), 0.0, 1.0);
    outCol = mix(pr.color, pr.endColor, t);
    float cov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : clamp(0.5 - d, 0.0, 1.0);
    outCol.a *= cov;
  } else if (kind == 2) {
    float sw = pr.params.y;
    float outerCov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : clamp(0.5 - d, 0.0, 1.0);
    float2 innerHalf = max(halfSz - float2(sw), float2(0.0));
    float innerRad = max(0.0, rad - sw);
    float id = sdRoundBox(pos - center, innerHalf, innerRad);
    float innerCov = (innerRad <= 0.001) ? ((id <= 0.0) ? 1.0 : 0.0) : clamp(0.5 - id, 0.0, 1.0);
    outCol.a *= clamp(outerCov - innerCov, 0.0, 1.0);
  } else {
    float blur = max(pr.params.y, 1.0);
    float falloff = 1.0 - smoothstep(-blur * 0.25, blur, d);
    outCol.a *= falloff;
  }
  outCol.a *= clipCov;
  if (outCol.a <= 0.001) discard_fragment();
  return outCol;
}

struct TexVert {
  float2 pos;
  float2 uv;
};

struct TexOut {
  float4 position [[position]];
  float2 uv;
  float2 pixelPos;
};

vertex TexOut vs_tex(const device TexVert *verts [[buffer(0)]],
                     constant float2 &viewport [[buffer(1)]],
                     uint vid [[vertex_id]]) {
  TexVert v = verts[vid];
  float2 ndc = float2((v.pos.x / viewport.x) * 2.0 - 1.0,
                      1.0 - (v.pos.y / viewport.y) * 2.0);
  TexOut o;
  o.position = float4(ndc, 0.0, 1.0);
  o.uv = v.uv;
  o.pixelPos = v.pos;
  return o;
}

fragment float4 fs_tex(TexOut in [[stage_in]],
                       constant float4 &clipRect [[buffer(0)]],
                       constant float &opacity [[buffer(1)]],
                       texture2d<float> tex [[texture(0)]]) {
  if (in.pixelPos.x < clipRect.x || in.pixelPos.x >= clipRect.x + clipRect.z ||
      in.pixelPos.y < clipRect.y || in.pixelPos.y >= clipRect.y + clipRect.w) {
    discard_fragment();
  }
  constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
  float4 c = tex.sample(s, in.uv);
  // Cached CG bitmaps are premultiplied; unpremultiply for SrcOver blending.
  if (c.a > 0.001) {
    c.rgb = min(c.rgb / c.a, float3(1.0));
  }
  c.a *= opacity;
  if (c.a <= 0.001) discard_fragment();
  return c;
}
"""

  type
    MetalTexEntry = object
      tex: Id
      width, height: int

    MetalSceneRenderer* = ref object
      ok*: bool
      error*: string
      device*, queue*, lib*: Id
      primPipeline*, primBgraPipeline*: Id
      texPipeline*, texBgraPipeline*: Id
      primBuffer*: Id
      primBufferCap*: int
      front: Id
      frontW, frontH: int
      targetTex*: Id
      targetW*, targetH*: int
      scale*: float32
      texCache: LruCache[string, MetalTexEntry]
      prevScene: Scene
      hasPrevScene: bool
      lastPixels: seq[uint8]
      stats*: GpuFrameStats

  proc releaseTexEntry(entry: var MetalTexEntry) =
    if entry.tex != nil:
      release(entry.tex)
      entry.tex = nil

  proc close*(r: MetalSceneRenderer) =
    if r == nil: return
    r.texCache.clear(releaseTexEntry)
    for obj in [r.front, r.targetTex, r.primBuffer, r.primPipeline, r.primBgraPipeline,
                r.texPipeline, r.texBgraPipeline, r.lib, r.queue, r.device]:
      if obj != nil: release(obj)
    r.targetTex = nil
    r.front = nil
    r.primBuffer = nil
    r.primPipeline = nil
    r.primBgraPipeline = nil
    r.texPipeline = nil
    r.texBgraPipeline = nil
    r.lib = nil
    r.queue = nil
    r.device = nil
    r.targetW = 0
    r.targetH = 0
    r.hasPrevScene = false
    r.lastPixels.setLen(0)
    r.ok = false

  proc initMetalSceneRenderer*(r: MetalSceneRenderer): bool =
    if forceSoftwareRender():
      r.error = "forced software rendering (NIMI_FORCE_SOFTWARE)"
      return false
    if metalDeviceFn == nil:
      r.error = "no Metal framework"
      return false
    r.device = metalDeviceFn()
    if r.device == nil:
      r.error = "no Metal device"
      return false
    r.queue = send0(r.device, mtlSel("newCommandQueue"))
    if r.queue == nil:
      r.error = "cannot create Metal command queue"
      r.close()
      return false
    var err: Id = nil
    r.lib = cast[MsgSendError](msgSend)(
      r.device, mtlSel("newLibraryWithSource:options:error:"),
      nsString(sceneShaderSource), nil, addr err)
    if r.lib == nil:
      r.error = if err != nil: goString(send0(err, mtlSel("localizedDescription")))
                else: "Metal scene shader compilation failed"
      r.close()
      return false
    var pErr = ""
    r.primPipeline = pipeline(r.device, r.lib, "vs_prim", "fs_prim",
                              MTLPixelFormatRGBA8Unorm, pErr, blending = true)
    if r.primPipeline == nil:
      r.error = pErr; r.close(); return false
    r.primBgraPipeline = pipeline(r.device, r.lib, "vs_prim", "fs_prim",
                                  MTLPixelFormatBGRA8Unorm, pErr, blending = true)
    if r.primBgraPipeline == nil:
      r.error = pErr; r.close(); return false
    r.texPipeline = pipeline(r.device, r.lib, "vs_tex", "fs_tex",
                             MTLPixelFormatRGBA8Unorm, pErr, blending = true)
    if r.texPipeline == nil:
      r.error = pErr; r.close(); return false
    r.texBgraPipeline = pipeline(r.device, r.lib, "vs_tex", "fs_tex",
                                 MTLPixelFormatBGRA8Unorm, pErr, blending = true)
    if r.texBgraPipeline == nil:
      r.error = pErr; r.close(); return false
    r.ok = true
    true

  proc newMetalSceneRenderer*(): MetalSceneRenderer =
    result = MetalSceneRenderer(
      scale: 1.0'f32,
      texCache: initLruCache[string, MetalTexEntry](256, 32'i64 * 1024 * 1024))
    discard result.initMetalSceneRenderer()

  proc rebuild*(r: MetalSceneRenderer): bool =
    ## Rebuild device/pipelines/target after window recreation or GPU reset.
    if r == nil: return false
    r.close()
    r.texCache = initLruCache[string, MetalTexEntry](256, 32'i64 * 1024 * 1024)
    r.initMetalSceneRenderer()

  proc ensureSceneTarget(r: MetalSceneRenderer, w, h: int): bool =
    if r.targetTex != nil and r.targetW == w and r.targetH == h:
      return true
    if r.targetTex != nil:
      release(r.targetTex)
    r.targetTex = newTexture(r.device, MTLPixelFormatRGBA8Unorm, w, h,
                             MTLTextureUsageRenderTarget or MTLTextureUsageShaderRead)
    if r.targetTex == nil:
      r.targetW = 0; r.targetH = 0
      return false
    r.targetW = w
    r.targetH = h
    r.hasPrevScene = false
    true

  proc ensurePrimBuffer(r: MetalSceneRenderer, count: int): bool =
    let bytes = max(1, count) * sizeof(GpuPrimitive)
    if r.primBuffer != nil and r.primBufferCap >= bytes:
      return true
    if r.primBuffer != nil: release(r.primBuffer)
    r.primBuffer = newPipelineBuffer(r.device, max(bytes, 4096))
    if r.primBuffer == nil:
      r.primBufferCap = 0
      return false
    r.primBufferCap = max(bytes, 4096)
    true

  proc getOrUploadTextTexture(r: MetalSceneRenderer, op: Op): MetalTexEntry =
    let key = "txt:" & op.text & "|" & $op.size & "|" & $op.bold & "|" &
              op.family & "|" & $int(op.color.r * 255) & "," &
              $int(op.color.g * 255) & "," & $int(op.color.b * 255) & "," &
              $int(op.color.a * 255)
    if r.texCache.get(key, result):
      inc r.stats.cacheHits
      return
    inc r.stats.cacheMisses
    let estW = max(8, int(float32(op.text.len) * op.size * 0.9'f32) + int(op.size * 2))
    let estH = max(8, int(op.size * 1.6'f32) + 4)
    var mini = Scene(width: estW.float32, height: estH.float32, clear: rgb(0, 0, 0, 0))
    mini.text(op.text, 0, 0, op.size, op.color, op.bold, op.family)
    let px = renderSceneToPixels(mini)
    let tex = uploadSource(r.device, px.pixels, px.width, px.height)
    if tex != nil:
      result = MetalTexEntry(tex: tex, width: px.width, height: px.height)
      r.texCache.put(key, result, int64(px.width * px.height * 4), releaseTexEntry)

  proc getOrUploadImageTexture(r: MetalSceneRenderer, path: string, w, h: int): MetalTexEntry =
    let key = "img:" & path & "|" & $w & "x" & $h
    if r.texCache.get(key, result):
      inc r.stats.cacheHits
      return
    inc r.stats.cacheMisses
    var mini = Scene(width: max(1, w).float32, height: max(1, h).float32,
                     clear: rgb(0, 0, 0, 0))
    mini.image(path, Rect(x: 0, y: 0, w: mini.width, h: mini.height))
    let px = renderSceneToPixels(mini)
    let tex = uploadSource(r.device, px.pixels, px.width, px.height)
    if tex != nil:
      result = MetalTexEntry(tex: tex, width: px.width, height: px.height)
      r.texCache.put(key, result, int64(px.width * px.height * 4), releaseTexEntry)

  proc encodeSceneToTarget(r: MetalSceneRenderer, s: Scene, target: Id,
                           bgra: bool, cb: Id): GpuErrorKind =
    var prims: seq[GpuPrimitive]
    var textures: seq[tuple[before: int, op: Op, clip: Rect, alpha: float32]]
    let purePrims = compileGpuBatch(s, prims)
    if not purePrims:
      # Mixed scene path: support rects/gradients/strokes/shadows + text/images.
      let viewport = Rect(x: 0, y: 0, w: s.width, h: s.height)
      var clips = @[(rect: viewport, radius: 0'f32)]
      var opacities = @[1'f32]
      var transforms = @[identityTransform()]
      for op in s.ops:
        let t = transforms[^1]
        let sc = (t.a + t.d) * 0.5'f32
        let alpha = opacities[^1]
        let cl = clips[^1]
        case op.kind
        of opClip:
          let p0 = t.apply(Point(x: op.clipRect.x, y: op.clipRect.y))
          let p1 = t.apply(Point(x: op.clipRect.x + op.clipRect.w,
                                 y: op.clipRect.y + op.clipRect.h))
          let cr = Rect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                        w: abs(p1.x - p0.x), h: abs(p1.y - p0.y))
          clips.add (rect: intersectRect(cl.rect, cr), radius: op.clipRadius * sc)
        of opRestore:
          if clips.len <= 1: return geUnsupportedScene
          clips.setLen(clips.len - 1)
        of opPushOpacity:
          opacities.add(alpha * clamp(op.opacity, 0'f32, 1'f32))
        of opPopOpacity:
          if opacities.len <= 1: return geUnsupportedScene
          opacities.setLen(opacities.len - 1)
        of opPushTransform:
          let next = mul(t, op.transform)
          if not next.isAxisAligned(): return geUnsupportedScene
          transforms.add next
        of opPopTransform:
          if transforms.len <= 1: return geUnsupportedScene
          transforms.setLen(transforms.len - 1)
        of opRect:
          let p0 = t.apply(Point(x: op.rect.x, y: op.rect.y))
          let p1 = t.apply(Point(x: op.rect.x + op.rect.w, y: op.rect.y + op.rect.h))
          let b = Rect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                       w: abs(p1.x - p0.x), h: abs(p1.y - p0.y))
          var col = op.color; col.a *= alpha
          prims.add GpuPrimitive(bounds: b, clipRect: cl.rect, color: col,
                                 radius: op.radius * sc, clipRadius: cl.radius,
                                 flags: encodeFlags(gpRect))
        of opGradient:
          let p0 = t.apply(Point(x: op.gradRect.x, y: op.gradRect.y))
          let p1 = t.apply(Point(x: op.gradRect.x + op.gradRect.w, y: op.gradRect.y + op.gradRect.h))
          let b = Rect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                       w: abs(p1.x - p0.x), h: abs(p1.y - p0.y))
          var c0 = op.color; c0.a *= alpha
          var c1 = op.gradEndColor; c1.a *= alpha
          prims.add GpuPrimitive(bounds: b, clipRect: cl.rect, color: c0, endColor: c1,
                                 radius: op.gradRadius * sc, clipRadius: cl.radius,
                                 flags: encodeFlags(gpGradient, op.gradHorizontal))
        of opStrokeRect:
          let p0 = t.apply(Point(x: op.strokeRect.x, y: op.strokeRect.y))
          let p1 = t.apply(Point(x: op.strokeRect.x + op.strokeRect.w, y: op.strokeRect.y + op.strokeRect.h))
          let b = Rect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                       w: abs(p1.x - p0.x), h: abs(p1.y - p0.y))
          var col = op.color; col.a *= alpha
          prims.add GpuPrimitive(bounds: b, clipRect: cl.rect, color: col,
                                 radius: op.strokeRadius * sc, strokeWidth: op.strokeWidth * sc,
                                 clipRadius: cl.radius, flags: encodeFlags(gpStrokeRect))
        of opShadow:
          let p0 = t.apply(Point(x: op.shadowRect.x + op.shadowOffset.x,
                                 y: op.shadowRect.y + op.shadowOffset.y))
          let p1 = t.apply(Point(x: op.shadowRect.x + op.shadowOffset.x + op.shadowRect.w,
                                 y: op.shadowRect.y + op.shadowOffset.y + op.shadowRect.h))
          let b = Rect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                       w: abs(p1.x - p0.x), h: abs(p1.y - p0.y))
          var col = op.color; col.a *= alpha
          prims.add GpuPrimitive(bounds: b, clipRect: cl.rect, color: col,
                                 radius: op.shadowRadius * sc, strokeWidth: op.shadowBlur * sc,
                                 clipRadius: cl.radius, flags: encodeFlags(gpShadow))
        of opText:
          var shifted = op
          let pt = t.apply(Point(x: op.x, y: op.y))
          shifted.x = pt.x; shifted.y = pt.y; shifted.size = op.size * sc
          textures.add (before: prims.len, op: shifted, clip: cl.rect, alpha: alpha)
        of opImage:
          var shifted = op
          let p0 = t.apply(Point(x: op.imageRect.x, y: op.imageRect.y))
          let p1 = t.apply(Point(x: op.imageRect.x + op.imageRect.w, y: op.imageRect.y + op.imageRect.h))
          shifted.imageRect = Rect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                                   w: abs(p1.x - p0.x), h: abs(p1.y - p0.y))
          textures.add (before: prims.len, op: shifted, clip: cl.rect, alpha: alpha)
        else:
          return geUnsupportedScene
      if clips.len != 1 or opacities.len != 1 or transforms.len != 1:
        return geUnsupportedScene

    let pass = send0(loadClass("MTLRenderPassDescriptor"), mtlSel("renderPassDescriptor"))
    let att = sendIdUInt(send0(pass, mtlSel("colorAttachments")),
                         mtlSel("objectAtIndexedSubscript:"), 0)
    cast[MsgSendSetTexture](msgSend)(att, mtlSel("setTexture:"), target)
    sendVoidUInt(att, mtlSel("setLoadAction:"), MTLLoadActionClear)
    sendVoidUInt(att, mtlSel("setStoreAction:"), MTLStoreActionStore)
    cast[MsgSendSetClearColor](msgSend)(att, mtlSel("setClearColor:"),
      MTLClearColor(r: s.clear.r, g: s.clear.g, b: s.clear.b, a: s.clear.a))
    let enc = sendId1(cb, mtlSel("renderCommandEncoderWithDescriptor:"), pass)
    if enc == nil: return geSubmissionFailed

    var viewport = [s.width, s.height]
    var drawCalls = 0
    var buffer: Id
    if prims.len > 0:
      let bytes = prims.len * sizeof(GpuPrimitive)
      if bgra:
        # Presented frames are asynchronous. Command buffers retain their own
        # snapshot until completion, so a later draw cannot overwrite it.
        buffer = cast[MsgSendBufferBytes](msgSend)(
          r.device, mtlSel("newBufferWithBytes:length:options:"),
          unsafeAddr prims[0], NSUInteger(bytes), MTLResourceStorageModeShared)
      elif r.ensurePrimBuffer(prims.len):
        buffer = r.primBuffer
        copyMem(send0(buffer, mtlSel("contents")), unsafeAddr prims[0], bytes)
      if buffer == nil:
        sendVoid(enc, mtlSel("endEncoding"))
        return geSubmissionFailed
    defer:
      if bgra and buffer != nil: release(buffer)

    cast[MsgSendSetVertexBytes](msgSend)(enc, mtlSel("setVertexBytes:length:atIndex:"),
      addr viewport, 8, 1)
    var first = 0
    proc drawThrough(stop: int) =
      if first == stop: return
      let offset = NSUInteger(first * sizeof(GpuPrimitive))
      cast[MsgSendSetPipeline](msgSend)(enc, mtlSel("setRenderPipelineState:"),
        if bgra: r.primBgraPipeline else: r.primPipeline)
      cast[MsgSendSetVertexBuffer](msgSend)(enc, mtlSel("setVertexBuffer:offset:atIndex:"),
        buffer, offset, 0)
      cast[MsgSendSetVertexBuffer](msgSend)(enc, mtlSel("setFragmentBuffer:offset:atIndex:"),
        buffer, offset, 0)
      cast[MsgSendDrawInstanced](msgSend)(
        enc, mtlSel("drawPrimitives:vertexStart:vertexCount:instanceCount:"),
        MTLPrimitiveTypeTriangle, 0, 6, NSUInteger(stop - first))
      first = stop
      inc drawCalls

    proc drawTextured(entry: MetalTexEntry, x, y, w, h: float32, clip: Rect, opacity: float32) =
      if entry.tex == nil: return
      var verts = [
        x, y, 0'f32, 0'f32,
        x + w, y, 1'f32, 0'f32,
        x + w, y + h, 1'f32, 1'f32,
        x, y, 0'f32, 0'f32,
        x + w, y + h, 1'f32, 1'f32,
        x, y + h, 0'f32, 1'f32]
      var cl = [clip.x, clip.y, clip.w, clip.h]
      var alphaVal = opacity
      cast[MsgSendSetVertexBytes](msgSend)(enc, mtlSel("setVertexBytes:length:atIndex:"),
        addr verts[0], NSUInteger(sizeof(verts)), 0)
      cast[MsgSendSetFragmentBytes](msgSend)(enc, mtlSel("setFragmentBytes:length:atIndex:"),
        addr cl[0], 16, 0)
      cast[MsgSendSetFragmentBytes](msgSend)(enc, mtlSel("setFragmentBytes:length:atIndex:"),
        addr alphaVal, 4, 1)
      cast[MsgSendSetFragmentTexture](msgSend)(enc, mtlSel("setFragmentTexture:atIndex:"),
        entry.tex, 0)
      cast[MsgSendDraw](msgSend)(enc, mtlSel("drawPrimitives:vertexStart:vertexCount:"),
        MTLPrimitiveTypeTriangle, 0, 6)
      inc drawCalls

    # Preserve painter order across primitive batches, images and text.
    for item in textures:
      drawThrough(item.before)
      cast[MsgSendSetPipeline](msgSend)(enc, mtlSel("setRenderPipelineState:"),
        if bgra: r.texBgraPipeline else: r.texPipeline)
      if item.op.kind == opImage:
        let ir = item.op.imageRect
        let entry = r.getOrUploadImageTexture(item.op.imagePath, int(ir.w), int(ir.h))
        drawTextured(entry, ir.x, ir.y, ir.w, ir.h, item.clip, item.alpha)
      else:
        let entry = r.getOrUploadTextTexture(item.op)
        drawTextured(entry, item.op.x, item.op.y, entry.width.float32,
                     entry.height.float32, item.clip, item.alpha)
    drawThrough(prims.len)
    sendVoid(enc, mtlSel("endEncoding"))
    r.stats.drawCalls = drawCalls
    r.stats.primitiveCount = prims.len + textures.len
    geNone

  proc renderOffscreen*(r: MetalSceneRenderer, s: Scene,
                        pixels: var seq[uint8]): GpuErrorKind =
    let t0 = getMonoTime()
    if r == nil: return geUnavailable
    r.stats = GpuFrameStats(path: rpMetal)
    if forceSoftwareRender() or not r.ok:
      r.stats.path = rpCpuFallback
      r.stats.fallbackReason = if r.ok: "forced software rendering" else: r.error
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
    if not r.ensureSceneTarget(w, h):
      return geSubmissionFailed
    let cb = send0(r.queue, mtlSel("commandBuffer"))
    if cb == nil: return geSubmissionFailed
    let encErr = r.encodeSceneToTarget(s, r.targetTex, bgra = false, cb)
    if encErr != geNone:
      r.stats.path = rpCpuFallback
      r.stats.fallbackReason = "unsupported scene op"
      return encErr
    sendVoid(cb, mtlSel("commit"))
    sendVoid(cb, mtlSel("waitUntilCompleted"))
    if sendUInt(cb, mtlSel("status")) != 4:
      return geSubmissionFailed
    pixels.setLen(w * h * 4)
    let region = MTLRegion(size: MTLSize(w: w.NSUInteger, h: h.NSUInteger, d: 1))
    cast[MsgSendGetBytes](msgSend)(r.targetTex,
      mtlSel("getBytes:bytesPerRow:fromRegion:mipmapLevel:"),
      addr pixels[0], NSUInteger(w * 4), region, 0)
    r.prevScene = s
    r.hasPrevScene = true
    r.lastPixels = pixels
    r.stats.frameTimeUs = float64((getMonoTime() - t0).inNanoseconds) / 1000.0
    geNone

  proc presentToLayer*(r: MetalSceneRenderer, s: Scene, layer: Id, damage = Rect()): GpuErrorKind =
    ## Present a Scene directly into a CAMetalLayer drawable.
    let t0 = getMonoTime()
    if r == nil or not r.ok or layer == nil: return geUnavailable
    if forceSoftwareRender():
      r.stats = GpuFrameStats(path: rpCpuFallback, fallbackReason: "forced software rendering")
      return geUnavailable
    r.stats = GpuFrameStats(path: rpMetal)
    let drawable = send0(layer, mtlSel("nextDrawable"))
    if drawable == nil: return geSubmissionFailed
    let target = send0(drawable, mtlSel("texture"))
    if target == nil: return geSubmissionFailed
    let cb = send0(r.queue, mtlSel("commandBuffer"))
    if cb == nil: return geSubmissionFailed
    type CopyTexture = proc(enc: Id, cmd: SEL, src: Id, slice, level: NSUInteger,
      origin: MTLOrigin, size: MTLSize, dst: Id, dstSlice, dstLevel: NSUInteger,
      dstOrigin: MTLOrigin) {.cdecl.}
    let w = s.width.int
    let h = s.height.int
    var area = damage
    if area.w <= 0 or area.h <= 0 or area.x < 0 or area.y < 0 or
        area.x + area.w > s.width or area.y + area.h > s.height:
      area = Rect(w: s.width, h: s.height)
    if r.front == nil or r.frontW != w or r.frontH != h:
      if r.front != nil: release(r.front)
      r.front = newTexture(r.device, MTLPixelFormatBGRA8Unorm, w, h, MTLTextureUsageRenderTarget)
      if r.front == nil: return geSubmissionFailed
      r.frontW = w
      r.frontH = h
      area = Rect(w: s.width, h: s.height)
    let partial = area.w < s.width or area.h < s.height
    var patch = r.front
    if partial:
      patch = newTexture(r.device, MTLPixelFormatBGRA8Unorm, area.w.int, area.h.int,
                         MTLTextureUsageRenderTarget)
      if patch == nil: return geSubmissionFailed
    defer:
      if partial: release(patch)
    let err = r.encodeSceneToTarget(s.cropDamage(area), patch, bgra = true, cb)
    if err != geNone: return err
    let blit = send0(cb, mtlSel("blitCommandEncoder"))
    if blit == nil: return geSubmissionFailed
    let copy = mtlSel("copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:")
    if partial:
      cast[CopyTexture](msgSend)(blit, copy, patch, 0, 0, MTLOrigin(),
        MTLSize(w: area.w.uint, h: area.h.uint, d: 1), r.front, 0, 0,
        MTLOrigin(x: area.x.uint, y: area.y.uint))
    cast[CopyTexture](msgSend)(blit, copy, r.front, 0, 0, MTLOrigin(),
      MTLSize(w: w.uint, h: h.uint, d: 1), target, 0, 0, MTLOrigin())
    sendVoid(blit, mtlSel("endEncoding"))
    r.stats.partialRedraw = partial
    r.stats.dirtyRect = area
    sendVoidId(cb, mtlSel("presentDrawable:"), drawable)
    sendVoid(cb, mtlSel("commit"))
    r.stats.frameTimeUs = float64((getMonoTime() - t0).inNanoseconds) / 1000.0
    geNone

  proc toGpuRenderer*(r: MetalSceneRenderer): GpuRenderer =
    GpuRenderer(
      capabilities: proc(): GpuCapabilities =
        GpuCapabilities(
          backendName: "metal",
          path: if r != nil and r.ok: rpMetal else: rpCpuFallback,
          supportsDmabuf: false,
          supportsRoundedRects: true,
          supportsGradients: true,
          supportsText: true,
          maxTextureSize: 16384,
          driverInfo: if r != nil and r.ok: "Apple Metal" else: r.error),
      renderOffscreen: proc(s: Scene, pixels: var seq[uint8]): GpuErrorKind =
        r.renderOffscreen(s, pixels),
      resize: proc(width, height: int, scale: float32) =
        if r != nil:
          r.scale = scale
          discard r.ensureSceneTarget(max(1, width), max(1, height)),
      handleDeviceLost: proc(): bool = r.rebuild(),
      lastStats: proc(): GpuFrameStats =
        if r != nil: r.stats else: GpuFrameStats(path: rpCpuFallback),
      close: proc() = r.close())

  proc tryMetalScene*(s: Scene, pixels: var seq[uint8]): string =
    ## Synchronous RGBA8 reference path. Empty error denotes success.
    ## Callers must use the CPU renderer for rejected frames.
    var batch: seq[SolidRect]
    pixels.setLen(0)
    if not solidBatch(s, batch): return "unsupported scene"
    let r = newMetalSceneRenderer()
    if not r.ok: return r.error
    defer: r.close()
    let err = r.renderOffscreen(s, pixels)
    if err != geNone:
      pixels.setLen(0)
      return "Metal error: " & $err
    ""
