## The platform owns the destination and scopes it to a single paint callback.
## Recursive draws restore the outer destination. Never retain a borrowed DC.
import ../scene/scene
import ./gpu
import std/math

when defined(macosx):
  import std/tables
  import ../platform/darwin/objc
  import ./metal
  type MetalWindow = object
    layer: Id
    renderer: MetalSceneRenderer
  var windows: Table[pointer, MetalWindow]

  proc detach*(view: pointer) =
    var state: MetalWindow
    if windows.pop(view, state):
      sendVoid(state.layer, sel("removeFromSuperlayer"))
      state.renderer.close()

  proc hide(view: pointer) =
    if view in windows:
      sendVoidBool(windows[view].layer, sel("setHidden:"), true)

  proc submit(view: pointer, s: Scene, scale: float32): RenderPath =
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
    if state.renderer.presentToLayer(s, state.layer) == geNone:
      sendVoidBool(state.layer, sel("setHidden:"), false)
      return rpMetal

elif defined(windows):
  import ./d3d11
  {.compile: "composition.cpp".}
  {.passL: "-ldcomp -ldxgi -lstdc++".}
  proc detach*(window: pointer) {.importc: "nimi_detach", cdecl.}
  proc hide(window: pointer) = detach(window)
  proc present(window: pointer, width, height: uint32, clear, items: pointer,
               count: uint32): cint {.importc: "nimi_present", cdecl.}
  proc submit(window: pointer, s: Scene, scale: float32): RenderPath =
    var items: seq[GpuPrimitive]
    if not compileGpuBatch(s, items): return
    let data = if items.len > 0: addr items[0] else: nil
    if present(window, s.width.uint32, s.height.uint32, unsafeAddr s.clear,
               data, items.len.uint32) == 0:
      return rpD3D11

elif defined(linux):
  when not defined(nimiGtk4): {.error: "-d:nimiGpu on Linux requires -d:nimiGtk4".}
  import ../platform/linux/[ffi_core, ffi_gtk4]
  import ./vulkan
  var renderer: VulkanSceneRenderer
  # Changing a GtkPicture during its parent's snapshot invalidates the
  # allocation. Transfer the texture only after GTK finishes the paint.
  type PendingFrame = object
    picture, texture: pointer

  proc applyFrame(data: pointer): cint {.cdecl.} =
    let frame = cast[ptr PendingFrame](data)
    gtk_picture_set_paintable(frame.picture, frame.texture)
    if frame.texture != nil: g_object_unref(frame.texture)
    g_object_unref(frame.picture)
    dealloc(frame)
    return 0

  proc enqueue(picture, texture: pointer) =
    let frame = create(PendingFrame)
    frame.picture = g_object_ref(picture)
    frame.texture = texture
    discard g_idle_add(applyFrame, frame)

  proc hide(picture: pointer) = enqueue(picture, nil)
  proc submit(picture: pointer, s: Scene, scale: float32): RenderPath =
    if renderer == nil: renderer = newVulkanSceneRenderer()
    let frame = renderer.renderToGdkTexture(s)
    if frame.texture != nil:
      enqueue(picture, frame.texture)
      result = frame.path

type Paint = object
  target, context: pointer
  scale: float32
  path: RenderPath

var active {.threadvar.}: Paint
var lastWindowPath*: RenderPath

template withDestination*(dest, ctx, factor, body: untyped) =
  block:
    let outer = active
    active = Paint(target: dest, context: ctx, scale: max(1'f32, float32(factor)))
    try:
      body
    finally:
      if active.path == rpCpuFallback: hide(active.target)
      active = outer

proc presentScene*(ctx: pointer, s: Scene): bool =
  lastWindowPath = rpCpuFallback
  if active.target == nil or active.context != ctx or forceSoftwareRender() or
      s.width <= 0 or s.height <= 0: return
  let scale = active.scale
  if scale == 1:
    active.path = submit(active.target, s, scale)
  else:
    var pixels = s.transformed(Point(), scale)
    pixels.width = round(s.width * scale)
    pixels.height = round(s.height * scale)
    active.path = submit(active.target, pixels, scale)
  lastWindowPath = active.path
  active.path != rpCpuFallback
