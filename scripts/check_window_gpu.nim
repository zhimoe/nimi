## Real window, resize, forced CPU, recovery, and recreation.
import std/[os, strutils]
import nimi
import nimi/platform/contract
import nimi/render/[gpu, presenter]
when defined(macosx):
  import nimi/render/cg
elif defined(windows):
  import nimi/render/gdi
elif defined(linux):
  import nimi/render/cairo
import nimi/scene/scene

when defined(macosx):
  import nimi/render/metal
  let probe = newMetalSceneRenderer()
  if probe.error == "no Metal device":
    if getEnv("NIMI_ALLOW_NO_GPU") == "1":
      echo "::warning::Runner has no Metal device; skipped (exit 77)."
      quit(77)
    stderr.writeLine("Metal GPU check failed: no Metal device")
    quit(1)
  doAssert probe.ok, probe.error
  probe.close()

let cycles = parseInt(getEnv("NIMI_WINDOW_CYCLES", "2"))
var completed = 0
var w: Window
var phase = 0
var before: float32
var pending = false

proc openTestWindow()

proc advance() =
  if phase == 0:
    inc phase
    w.setSize(460, 300)
  elif phase == 1:
    inc phase
    putEnv("NIMI_FORCE_SOFTWARE", "1")
  elif phase == 2:
    inc phase
    delEnv("NIMI_FORCE_SOFTWARE")
  elif phase < 5:
    inc phase
  else:
    inc completed
    w.close()
    if completed >= cycles:
      app.quit()
      return
    phase = 0
    openTestWindow()
  pending = false
  w.invalidate()

proc draw(ctx: pointer, width, height: float32) =
  var s = Scene(width: width, height: height, clear: rgb(1, 1, 1))
  s.linearGradient(Rect(x: 8, y: 8, w: width-16, h: height-16),
                   rgb(0.2, 0.6, 1), rgb(0.1, 0.1, 0.3), 10)
  s.roundedStroke(Rect(x: 20, y: 20, w: 90, h: 60), rgb(1, 1, 1), 3, 6)
  s.text("Nimi", 35, 34, 16, rgb(1, 1, 1))
  s.image("examples/notes/resources/icon.png", Rect(x: 125, y: 24, w: 40, h: 40))
  s.rect(Rect(x: (if phase == 5: 190'f32 else: 175'f32), y: 15, w: 12, h: 12), rgb(1,0,0))
  if not presentScene(ctx, s):
    drawScene(ctx, s)
  if pending or (phase == 1 and width == before): return
  if phase == 0: before = width
  echo "cycle=", completed, " phase=", phase, " width=", width, " path=", lastWindowPath
  if phase == 4: doAssert lastWindowSkipped
  if phase == 5:
    doAssert not lastWindowSkipped
    doAssert lastWindowDamage.w > 0 and lastWindowDamage.w < width
  if phase == 2:
    doAssert lastWindowPath == rpCpuFallback
  else:
    when defined(macosx): doAssert lastWindowPath == rpMetal
    elif defined(windows): doAssert lastWindowPath == rpD3D11
    else: doAssert lastWindowPath in {rpVulkanReadback, rpVulkanDmabuf}
  pending = true
  doAssert postMain(advance)

proc openTestWindow() =
  let content = Content(attachSurface: proc(id: uint64): SurfaceHandler =
    SurfaceHandler(
      windowId: id,
      drawTarget: proc(target: SurfaceTarget, width, height: float32) =
        withDestination(target.handle, target.context, target.scale):
          draw(target.context, width, height),
      detach: proc(handle: pointer) =
        detach(handle)))
  w = newWindow(WindowOptions(title: "Nimi GPU acceptance", width: 320,
    height: 240, content: content))
  w.invalidate()

app.quitOnLastWindowClosed = false
app.whenReady(openTestWindow)
app.run()
doAssert completed == cycles
