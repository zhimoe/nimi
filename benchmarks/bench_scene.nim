## B4 Scene Rendering Benchmark: CPU reference vs GPU renderer.
## Reports p50/p95 frame time, dirty-rect skip latency, peak RSS, and pixel diff.
##
## Usage:
##   macOS: nim r -d:release benchmarks/bench_scene.nim
##   Linux: nim r -d:release benchmarks/bench_scene.nim

import std/[monotimes, strformat, times]
import nimi/scene/scene
import nimi/render/gpu

when defined(macosx):
  import nimi/render/[cg, metal]
elif defined(linux):
  import nimi/render/[cairo, vulkan]

when defined(posix):
  type
    Rusage {.importc: "struct rusage", header: "<sys/resource.h>".} = object
      ru_maxrss*: clong
  proc getrusage(who: cint, usage: ptr Rusage): cint
    {.importc: "getrusage", header: "<sys/resource.h>".}
  proc peakRssMiB(): float64 =
    var r: Rusage
    if getrusage(0, addr r) != 0: return 0.0
    when defined(macosx): float64(r.ru_maxrss) / (1024.0 * 1024.0)
    else: float64(r.ru_maxrss) / 1024.0
else:
  proc peakRssMiB(): float64 = 0.0

proc buildUiScene(w, h, cards: int, frame: int): Scene =
  result = Scene(width: w.float32, height: h.float32, clear: rgb(0.95, 0.96, 0.98))
  let cols = 4
  let pad = 16.0'f32
  let cw = (w.float32 - pad * float32(cols + 1)) / cols.float32
  let ch = 84.0'f32
  for i in 0 ..< cards:
    let col = i mod cols
    let row = i div cols
    let x = pad + col.float32 * (cw + pad)
    let y = pad + row.float32 * (ch + pad)
    let pulse = float32((frame + i) mod 20) / 20.0'f32
    result.dropShadow(Rect(x: x, y: y, w: cw, h: ch),
                      rgb(0, 0, 0, 0.16), Point(x: 0, y: 3), 6, 10)
    result.linearGradient(Rect(x: x, y: y, w: cw, h: ch),
                          rgb(0.18 + pulse * 0.15, 0.42, 0.88),
                          rgb(0.12, 0.28, 0.65), 10)
    result.roundedStroke(Rect(x: x, y: y, w: cw, h: ch),
                         rgb(1, 1, 1, 0.45), 1.5, 10)

proc main() =
  const W = 800
  const H = 600
  const Cards = 24
  const Warmup = 5
  const Iters = 30

  var cpuTimes: seq[float64]
  var gpuTimes: seq[float64]
  var skipTimes: seq[float64]
  var cpuRef: seq[uint8]
  var gpuRef: seq[uint8]

  when defined(macosx):
    let gpu = newMetalSceneRenderer()
    defer: gpu.close()
    let gpuLabel = "Metal"
    let cpuLabel = "CoreGraphics"
  elif defined(linux):
    let gpu = newVulkanSceneRenderer()
    let gpuLabel = "Vulkan (" & gpu.driverName & ")"
    let cpuLabel = "Cairo"
  else:
    echo "Scene benchmark currently supports macOS (Metal) and Linux (Vulkan)."
    quit(0)

  # Warmup
  for i in 0 ..< Warmup:
    let s = buildUiScene(W, H, Cards, i)
    discard renderSceneToPixels(s)
    var px: seq[uint8]
    discard gpu.renderOffscreen(s, px)

  # Measure CPU vs GPU across dynamic frames
  for i in 0 ..< Iters:
    let s = buildUiScene(W, H, Cards, i)
    let t0 = getMonoTime()
    let cpx = renderSceneToPixels(s)
    let t1 = getMonoTime()
    cpuTimes.add float64((t1 - t0).inNanoseconds) / 1000.0

    var gpx: seq[uint8]
    let g0 = getMonoTime()
    let err = gpu.renderOffscreen(s, gpx)
    let g1 = getMonoTime()
    doAssert err == geNone, "GPU error: " & $err
    gpuTimes.add float64((g1 - g0).inNanoseconds) / 1000.0

    # Identical-frame dirty-rect skip
    var spx: seq[uint8]
    let s0 = getMonoTime()
    discard gpu.renderOffscreen(s, spx)
    let s1 = getMonoTime()
    skipTimes.add float64((s1 - s0).inNanoseconds) / 1000.0

    if i == Iters - 1:
      cpuRef = cpx.pixels
      gpuRef = gpx

  let cpuStats = computeTimings(cpuTimes)
  let gpuStats = computeTimings(gpuTimes)
  let skipStats = computeTimings(skipTimes)
  let diff = compareRgba(gpuRef, cpuRef, W, H, channelTolerance = 12)

  echo &"Scene benchmark ({W}x{H}, {Cards} cards, {Iters} frames)"
  echo &"  {cpuLabel:24} p50={cpuStats.p50Us:8.1f} us  p95={cpuStats.p95Us:8.1f} us  mean={cpuStats.meanUs:8.1f} us"
  echo &"  {gpuLabel:24} p50={gpuStats.p50Us:8.1f} us  p95={gpuStats.p95Us:8.1f} us  mean={gpuStats.meanUs:8.1f} us"
  let skipLabel = "GPU dirty-skip"
  echo &"  {skipLabel:24} p50={skipStats.p50Us:8.1f} us  p95={skipStats.p95Us:8.1f} us"
  echo &"  Image diff vs CPU:       meanAbsDiff={diff.meanAbsDiff:.3f}, maxDiff={diff.maxChannelDiff}, psnr={diff.psnr:.2f} dB"
  echo &"  Peak RSS:                {peakRssMiB():.1f} MiB"

main()
