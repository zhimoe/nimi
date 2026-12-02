## @platforms: darwin,linux
import std/[os, unittest]

import nimi/ui
when defined(linux):
  import nimi/render/cairo
else:
  import nimi/render/cg

suite "render":
  test "offscreen png":
    var n = 3
    proc view(c: Context) =
      column(c).fill().center().gap(8).padding(12, 12).children(c, proc() =
        text(c, $n).fontSize(40).bold()
        button(c, "+", (proc() = inc n), key = "inc")
      )

    let t = newTester(view, 240, 180)
    discard t.render()
    let path = "/tmp/nimi_test_render.png"
    if fileExists(path):
      removeFile(path)
    check renderSceneToPng(t.scene, path)
    check fileExists(path)
    check getFileSize(path) > 100

  test "image png":
    let icon = "examples/notes/resources/icon.png"
    if fileExists(icon):
      proc view(c: Context) =
        column(c).fill().padding(12, 12).children(c, proc() =
          image(c, icon, 64, 64)
          text(c, "image")
        )

      let t = newTester(view, 160, 120)
      discard t.render()
      let path = "/tmp/nimi_test_image.png"
      if fileExists(path):
        removeFile(path)
      check renderSceneToPng(t.scene, path)
      check fileExists(path)
      check getFileSize(path) > 100

  test "image quad png":
    let icon = "examples/notes/resources/icon.png"
    if fileExists(icon):
      var s = Scene(width: 240, height: 180, clear: rgb(0.9, 0.9, 0.9))
      s.imageQuad(icon, Rect(x: 0, y: 0, w: 32, h: 32), [
        Point(x: 40, y: 30),
        Point(x: 180, y: 10),
        Point(x: 200, y: 150),
        Point(x: 30, y: 120),
      ])
      let path = "/tmp/nimi_test_image_quad.png"
      if fileExists(path):
        removeFile(path)
      check renderSceneToPng(s, path)
      check fileExists(path)
      check getFileSize(path) > 100

  test "wrapped text png":
    proc view(c: Context) =
      column(c).fill().padding(12, 12).children(c, proc() =
        text(c, "The quick brown fox jumps over the lazy dog. 你好世界,这是自动换行。").fontSize(16).wrap()
      )

    let t = newTester(view, 220, 160)
    discard t.render()
    let path = "/tmp/nimi_test_wrap.png"
    if fileExists(path):
      removeFile(path)
    check renderSceneToPng(t.scene, path)
    check fileExists(path)
    check getFileSize(path) > 100

  test "image cache is bounded and explicitly releasable":
    let source = "examples/notes/resources/icon.png"
    let copy = "/tmp/nimi_cache_second.png"
    copyFile(source, copy)
    defer:
      removeFile(copy)
      setImageCacheLimit(128)
    setImageCacheLimit(1)
    for path in [source, copy, source]:
      let current = path
      proc view(c: Context) =
        image(c, current, 32, 32)
      let t = newTester(view, 32, 32)
      discard t.render()
      check renderSceneToPng(t.scene, "/tmp/nimi_cache_render.png")
      check imageCacheStats().images == 1
    clearImageCache()
    check imageCacheStats() == (0, 0)

  test "image cache uses LRU eviction and tracks decoded bytes":
    let source = "examples/notes/resources/icon.png"
    let copy1 = "/tmp/nimi_cache_lru_1.png"
    let copy2 = "/tmp/nimi_cache_lru_2.png"
    copyFile(source, copy1)
    copyFile(source, copy2)
    defer:
      if fileExists(copy1): removeFile(copy1)
      if fileExists(copy2): removeFile(copy2)
      setImageCacheLimit(128)
      setImageCacheBudget(defaultImageCacheBytes)
      clearImageCache()
    clearImageCache()
    setImageCacheLimit(2)
    setImageCacheBudget(defaultImageCacheBytes)
    for path in [source, copy1, copy2]:
      var s = Scene(width: 32, height: 32, clear: rgb(1, 1, 1))
      s.image(path, Rect(x: 0, y: 0, w: 32, h: 32))
      check renderSceneToPng(s, "/tmp/nimi_cache_lru_out.png")
    # LRU keeps the 2 most recent entries rather than flushing all entries to 1.
    check imageCacheStats().images == 2
    check imageCacheBytes().images > 0
    clearImageCache()
    check imageCacheBytes().images == 0
