## The platform owns the destination and scopes it to a single paint callback.
## Recursive draws restore the outer destination. Never retain a borrowed DC.
import ../scene/scene
import ./gpu
import std/[math, monotimes, tables, times]

const WindowDiagCapacity* = 64

type
  WindowFrameDiag* = object
    seq*: uint64
    path*: RenderPath
    fallbackReason*: string
    damage*: Rect
    width*, height*, scale*: float32
    skipped*: bool
    submitUs*: float64

  DiagRing = object
    entries: array[WindowDiagCapacity, WindowFrameDiag]
    head: int
    count: int
    nextSeq: uint64

  LastFrame = object
    scene: Scene
    path: RenderPath

var frames: Table[pointer, LastFrame]
var windowDiags: Table[pointer, DiagRing]
var lastWindowDamage*: Rect
var lastWindowSkipped*: bool

proc recordWindowDiag(target: pointer, path: RenderPath, reason: string,
                      damage: Rect, width, height, scale: float32,
                      skipped: bool, submitUs: float64) =
  if target == nil:
    return
  if not windowDiags.hasKey(target):
    windowDiags[target] = DiagRing()
  var ring = addr windowDiags[target]
  inc ring.nextSeq
  let entry = WindowFrameDiag(
    seq: ring.nextSeq,
    path: path,
    fallbackReason: reason,
    damage: damage,
    width: width,
    height: height,
    scale: scale,
    skipped: skipped,
    submitUs: submitUs,
  )
  let slot = (ring.head + ring.count) mod WindowDiagCapacity
  ring.entries[slot] = entry
  if ring.count < WindowDiagCapacity:
    inc ring.count
  else:
    ring.head = (ring.head + 1) mod WindowDiagCapacity

proc windowDiagnostics*(target: pointer): seq[WindowFrameDiag] =
  ## Return per-window presentation diagnostics in chronological order.
  if target == nil or not windowDiags.hasKey(target):
    return @[]
  let ring = addr windowDiags[target]
  result = newSeqOfCap[WindowFrameDiag](ring.count)
  for i in 0 ..< ring.count:
    result.add ring.entries[(ring.head + i) mod WindowDiagCapacity]

proc lastWindowDiagnostic*(target: pointer): tuple[found: bool, diag: WindowFrameDiag] =
  if target == nil or not windowDiags.hasKey(target):
    return (false, WindowFrameDiag())
  let ring = addr windowDiags[target]
  if ring.count == 0:
    return (false, WindowFrameDiag())
  let idx = (ring.head + ring.count - 1) mod WindowDiagCapacity
  (true, ring.entries[idx])

proc clearWindowDiagnostics*(target: pointer) =
  if target != nil:
    windowDiags.del(target)

when defined(macosx):
  import ../platform/darwin/objc
  import ./metal
  type MetalWindow = object
    layer: Id
    renderer: MetalSceneRenderer
  var windows: Table[pointer, MetalWindow]

  proc detach*(view: pointer) =
    frames.del(view)
    windowDiags.del(view)
    var state: MetalWindow
    if windows.pop(view, state):
      sendVoid(state.layer, sel("removeFromSuperlayer"))
      state.renderer.close()

  proc hide(view: pointer) =
    if view in windows:
      sendVoidBool(windows[view].layer, sel("setHidden:"), true)

  proc submit(view: pointer, s: Scene, scale: float32, area: Rect): RenderPath =
    type SetFrame = proc(o: Id, cmd: SEL, frame: NSRect) {.cdecl.}
    let parent = send0(view, sel("layer"))
    if parent == nil: return
    if view notin windows:
      let r = newMetalSceneRenderer()
      let layer = send0(loadClass("CAMetalLayer"), sel("layer"))
      if not r.ok or layer == nil:
        r.close()
        return
      sendVoidId(layer, sel("setDevice:"), r.device)
      sendVoidBool(layer, sel("setFramebufferOnly:"), false)
      sendVoidId(parent, sel("addSublayer:"), layer)
      windows[view] = MetalWindow(layer: layer, renderer: r)
    let state = windows[view]
    let transaction = loadClass("CATransaction")
    sendVoid(transaction, sel("begin"))
    defer: sendVoid(transaction, sel("commit"))
    sendVoidBool(transaction, sel("setDisableActions:"), true)
    cast[SetFrame](msgSend)(state.layer, sel("setFrame:"), sendRect(view, sel("bounds")))
    sendVoidDouble(state.layer, sel("setContentsScale:"), scale)
    sendVoidSize(state.layer, sel("setDrawableSize:"), NSSize(w: s.width, h: s.height))
    if state.renderer.presentToLayer(s, state.layer, area) == geNone:
      sendVoidBool(state.layer, sel("setHidden:"), false)
      return rpMetal

elif defined(windows):
  import std/[os, strutils]
  import ./[d3d11, sprites]
  const compHeader = (currentSourcePath.parentDir / "composition.h").replace('\\', '/')
  {.compile: "composition.cpp".}
  {.passL: "-ldcomp -ldxgi -lstdc++".}
  proc releaseSurface(window: pointer) {.importc: "nimi_detach", cdecl, header: compHeader.}
  proc detach*(window: pointer) =
    frames.del(window)
    windowDiags.del(window)
    releaseSurface(window)
  proc hide(window: pointer) = detach(window)
  proc present(window: pointer, width, height: uint32, clear, items: pointer,
               count, draws, x, y, w, h: uint32): cint {.importc: "nimi_present", cdecl, header: compHeader.}
  proc submit(window: pointer, s: Scene, scale: float32, area: Rect): RenderPath =
    var items: seq[GpuPrimitive]
    var draws: uint32
    let patch = s.cropDamage(area)
    if not compileSprites(patch, items, draws): return
    let data = if items.len > 0: addr items[0] else: nil
    if present(window, s.width.uint32, s.height.uint32, unsafeAddr s.clear,
               data, items.len.uint32, draws, area.x.uint32, area.y.uint32,
               area.w.uint32, area.h.uint32) == 0:
      return rpD3D11

elif defined(linux):
  import ../platform/firewall
  import ../platform/linux/[ffi_glib, ffi_gtk4]
  import ./vulkan
  var renderers: Table[pointer, VulkanSceneRenderer]
  proc detach*(picture: pointer) =
    frames.del(picture)
    windowDiags.del(picture)
    var r: VulkanSceneRenderer
    if renderers.pop(picture, r) and r != nil:
      r.close()
  # Changing a GtkPicture during its parent's snapshot invalidates the
  # allocation. Transfer the texture only after GTK finishes the paint.
  type PendingFrame = object
    picture, texture: pointer

  proc applyFrame(data: pointer): cint {.cdecl.} =
    ffiFirewall("render.presenter.applyFrame"):
      if data == nil: return 0
      let frame = cast[ptr PendingFrame](data)
      defer:
        if frame.texture != nil: g_object_unref(frame.texture)
        if frame.picture != nil: g_object_unref(frame.picture)
        dealloc(frame)
      if frame.picture != nil:
        gtk_picture_set_paintable(frame.picture, frame.texture)
    return 0

  proc enqueue(picture, texture: pointer) =
    let frame = create(PendingFrame)
    frame.picture = g_object_ref(picture)
    frame.texture = texture
    discard g_idle_add(applyFrame, frame)

  proc hide(picture: pointer) = enqueue(picture, nil)
  proc submit(picture: pointer, s: Scene, scale: float32, area: Rect): RenderPath =
    if picture notin renderers: renderers[picture] = newVulkanSceneRenderer()
    let renderer = renderers[picture]
    when not defined(nimiGpu):
      if renderer.info.deviceType == 4: return # software Vulkan costs more than Cairo
    let frame = renderer.renderToGdkTexture(s, area)
    if frame.texture != nil:
      enqueue(picture, frame.texture)
      result = frame.path

type Paint = object
  target, context: pointer
  scale: float32
  path: RenderPath

var active {.threadvar.}: Paint
var lastWindowPath*: RenderPath

proc finishDestination(outer: Paint) =
  if active.path == rpCpuFallback and frames.hasKey(active.target):
    frames.del(active.target)
    hide(active.target)
  active = outer

template withDestination*(dest, ctx, factor, body: untyped) =
  block:
    let outer = active
    active = Paint(target: dest, context: ctx, scale: max(1'f32, float32(factor)))
    try:
      body
    finally:
      finishDestination(outer)

proc submitChanged(target: pointer, s: Scene, scale: float32): RenderPath =
  var area = Rect(w: s.width, h: s.height)
  if target in frames:
    let damage = windowDamage(frames[target].scene, s)
    if not damage.dirty:
      lastWindowSkipped = true
      return frames[target].path
    area = damage.bounds
  lastWindowDamage = area
  result = submit(target, s, scale, area)
  if result != rpCpuFallback:
    frames[target] = LastFrame(scene: s, path: result)
  else:
    when defined(linux):
      # Keep the probe until the picture is destroyed. A CPU-only host has
      # no overlay to clear and must not reprobe Vulkan on every paint.
      if target notin frames and target in renderers:
        let info = renderers[target].info
        if info.available == 0 or (not defined(nimiGpu) and info.deviceType == 4):
          return
    # A device or swap-chain failure must not leave a stale overlay visible.
    hide(target)
    detach(target)

proc presentScene*(ctx: pointer, s: Scene): bool =
  let started = getMonoTime()
  lastWindowSkipped = false
  lastWindowDamage = Rect()
  lastWindowPath = rpCpuFallback
  let target = active.target
  let scale = active.scale
  if target == nil or active.context != ctx:
    return
  if s.width <= 0 or s.height <= 0:
    let elapsedUs = float64((getMonoTime() - started).inNanoseconds) / 1000.0
    recordWindowDiag(target, rpCpuFallback, "emptyScene", Rect(),
                     s.width, s.height, scale, false, elapsedUs)
    return
  if forceSoftwareRender():
    let elapsedUs = float64((getMonoTime() - started).inNanoseconds) / 1000.0
    recordWindowDiag(target, rpCpuFallback, "forceSoftware",
                     Rect(w: s.width, h: s.height),
                     s.width, s.height, scale, false, elapsedUs)
    return
  if scale == 1:
    active.path = submitChanged(target, s, scale)
  else:
    var pixels = s.transformed(Point(), scale)
    pixels.width = round(s.width * scale)
    pixels.height = round(s.height * scale)
    active.path = submitChanged(target, pixels, scale)
  lastWindowPath = active.path
  let elapsedUs = float64((getMonoTime() - started).inNanoseconds) / 1000.0
  let reason = if active.path == rpCpuFallback: "submitFallback" else: ""
  recordWindowDiag(target, active.path, reason, lastWindowDamage,
                   s.width, s.height, scale, lastWindowSkipped, elapsedUs)
  active.path != rpCpuFallback
