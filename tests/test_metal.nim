## @platforms: darwin
import std/[os, tempfiles, unittest]

import nimi/ui
import nimi/effects/shred
import nimi/render/[cg, gpu, metal]

suite "metal layer effect":
  test "mask texture and layer effect produce a non-empty frame":
    var paper = Scene(width: 260, height: 190, clear: rgb(1, 1, 1))
    paper.text("Hello, Nimi", 76, 82, 22, rgb(0.13, 0.13, 0.15), true)
    let px = renderSceneToPixels(paper)
    let m = newMetalShred(px.pixels, px.width, px.height)
    if not m.ok:
      echo "metal unavailable: ", m.error
      skip()
    else:
      let sim = newShredSim()
      for _ in 0 ..< 160:
        sim.step(sim.config.step)
      let slot = 720.0'f32 * 0.49'f32
      let cardTop = min(slot, slot + sim.top())
      let frame = m.renderOffscreen(sim, 900, 720, slot, cardTop)
      check frame.len == 900 * 720 * 4
      var paperPixels = 0
      for i in 0 ..< 900 * 720:
        if frame[i * 4] > 180:
          inc paperPixels
      check paperPixels > 1000
      let tmpDir = createTempDir("nimi-metal-", "")
      defer: removeDir(tmpDir)
      let path = tmpDir / "test_metal.png"
      check writeRgbaPng(frame, 900, 720, path)
      check fileExists(path)
      check getFileSize(path) > 100
      m.close()
      check not m.ok

suite "Metal Scene":
  test "clipped opaque rectangles agree with CoreGraphics":
    var s = Scene(width: 64, height: 48, clear: rgb(0,0,0))
    s.clip(Rect(x: 6, y: 4, w: 32, h: 18))
    s.rect(Rect(x: 2, y: 3, w: 22, h: 50), rgb(1,0,0))
    s.restoreClip()
    var pixels: seq[uint8]
    let error = tryMetalScene(s, pixels)
    if error == "no Metal device":
      skip()
    else:
      check error == ""
      check pixels == renderSceneToPixels(s).pixels
    s.text("CPU", 0, 0, 10, rgb(1,1,1))
    check tryMetalScene(s, pixels) == "unsupported scene"
    check pixels.len == 0

  test "MetalSceneRenderer renders rounded rects, gradients, strokes, opacity, transforms and text":
    let renderer = newMetalSceneRenderer()
    if not renderer.ok:
      skip()
    else:
      defer: renderer.close()
      var s = Scene(width: 240, height: 160, clear: rgb(0.95, 0.96, 0.98))
      s.dropShadow(Rect(x: 20, y: 18, w: 120, h: 64), rgb(0, 0, 0, 0.25), Point(x: 0, y: 4), 8, 10)
      s.linearGradient(Rect(x: 20, y: 18, w: 120, h: 64), rgb(0.15, 0.45, 0.95), rgb(0.10, 0.25, 0.70), 10)
      s.roundedStroke(Rect(x: 20, y: 18, w: 120, h: 64), rgb(1, 1, 1, 0.6), 2, 10)
      s.pushTransform(translateTransform(150, 20))
      s.pushOpacity(0.5)
      s.rect(Rect(x: 0, y: 0, w: 70, h: 50), rgb(0.9, 0.2, 0.2), 8)
      s.popOpacity()
      s.popTransform()
      s.clip(Rect(x: 20, y: 100, w: 180, h: 40), 6)
      s.rect(Rect(x: 10, y: 95, w: 200, h: 50), rgb(0.12, 0.14, 0.18))
      s.restoreClip()
      s.text("Hello Metal", 32, 110, 16, rgb(1, 1, 1), bold = true)

      let refPx = renderSceneToPixels(s)
      var gpuPx: seq[uint8]
      check renderer.renderOffscreen(s, gpuPx) == geNone
      check gpuPx.len == refPx.pixels.len
      let diff = compareRgba(gpuPx, refPx.pixels, refPx.width, refPx.height, channelTolerance = 12)
      # Interiors match tightly; AA edges & soft shadow curves allow small tolerance.
      check diff.meanAbsDiff < 6.0
      check diff.psnr > 26.0

      # Identical second frame triggers dirty-rect skip (partialRedraw)
      var gpuPx2: seq[uint8]
      check renderer.renderOffscreen(s, gpuPx2) == geNone
      check renderer.stats.partialRedraw
      check gpuPx2 == gpuPx

      # Modified frame hits text texture cache
      var s2 = s
      s2.rect(Rect(x: 200, y: 100, w: 20, h: 20), rgb(0.2, 0.8, 0.3))
      check renderer.renderOffscreen(s2, gpuPx2) == geNone
      check not renderer.stats.partialRedraw
      check renderer.stats.cacheHits >= 1

      # Window rebuild / device-lost recovery succeeds cleanly
      let gpu = renderer.toGpuRenderer()
      check gpu.capabilities().path == rpMetal
      check gpu.handleDeviceLost()
      check gpu.renderOffscreen(s, gpuPx2) == geNone

      # Later opaque content must cover both the glyphs and earlier primitives.
      var covered = s
      covered.rect(Rect(w: s.width, h: s.height), rgb(1, 0, 0))
      check renderer.renderOffscreen(covered, gpuPx2) == geNone
      check gpuPx2 == renderSceneToPixels(covered).pixels
