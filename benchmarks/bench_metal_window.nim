## macOS only. Keep the window visible until the idle interval finishes.
## Times CPU submission in microseconds, excluding GPU completion.
import std/[os, monotimes, times]
import nimi
import nimi/platform/contract
import nimi/render/[cg, gpu, presenter]
import nimi/scene/scene

var w: Window
var frame, paints = 0
var elapsed: seq[float64]
var worker: Thread[void]
proc finish() {.thread.} =
  sleep(15000)
  {.cast(gcsafe).}:
    doAssert postMain(proc() = app.quit())
proc draw(ctx: pointer, width, height: float32) =
  var s = Scene(width: width, height: height, clear: rgb(0.95, 0.96, 0.98))
  for i in 0 ..< 24:
    let bounds = Rect(x: 8 + (i mod 4).float32*113, y: 6 + (i div 4).float32*50,
        w: 104, h: 42)
    let pulse = ((frame+i) mod 100).float32 / 100
    s.dropShadow(bounds, rgb(0, 0, 0, 0.16), Point(y: 2), 5, 8)
    s.linearGradient(bounds, rgb(0.1+pulse*0.2, 0.4, 0.8), rgb(0.12, 0.28,
        0.65), 8)
    s.text("Nimi " & $i, bounds.x+10, bounds.y+8, 14, rgb(1, 1, 1))
  let t = getMonoTime()
  if not presentScene(ctx, s):
    drawScene(ctx, s)
  elapsed.add (getMonoTime()-t).inNanoseconds.float64 / 1000
  if elapsed[^1] >= 16667:
    echo "over 60 Hz frame budget, paint=", paints + 1, " us=", elapsed[^1]
  doAssert lastWindowPath == rpMetal
  inc paints
app.whenReady do ():
  w = newWindow(WindowOptions(title: "Nimi Metal test", width: 460, height: 306,
    content: Content(
    attachSurface: proc(id: uint64): SurfaceHandler = SurfaceHandler(
        windowId: id,
        drawTarget: proc(target: SurfaceTarget, width, height: float32) =
          withDestination(target.handle, target.context, target.scale):
            draw(target.context, width, height),
        detach: proc(handle: pointer) =
          detach(handle)))))
  w.startAnimation(60, proc(t, dt: float64) =
    inc frame
    if frame mod 600 == 0: echo frame, " ", paints, " ", computeTimings(elapsed)
    if frame == 5400:
      w.stopAnimation()
      echo "idle"
      createThread(worker, finish))
app.run()
if frame >= 5400: joinThread(worker)
echo "done ", paints, " ", computeTimings(elapsed)
