## Reproducible performance benchmark suite for Nimi hot paths.
## Run with: nim r -d:release --hints:off benchmarks/bench_nimi.nim

import std/[monotimes, strformat, strutils, tables, times]

import nimi/cache
import nimi/effects/shred
import nimi/media/queue
import nimi/scene/scene
import nimi/text/[grapheme, measure]
import nimi/ui
import nimi/ui/[context, editor, node, widgets]

proc bench(name: string, body: proc()) =
  let t0 = getMonoTime()
  body()
  let dt = (getMonoTime() - t0).inMicroseconds.float64 / 1000.0
  echo fmt"{name:<48} {dt:>10.2f} ms"

proc buildNestedFlex(c: Context, depth: int) =
  if depth == 0:
    discard text(c, "leaf-item")
    return
  let box = (if (depth and 1) == 0: column(c).fill() else: row(c).grow(1))
  box.children(c, proc() =
    buildNestedFlex(c, depth - 1)
    discard text(c, "sib-" & $depth))

echo "=== Nimi Hot-Path Benchmarks (-d:release) ==="

# 1. Nested Flex Layout (depth=12) + scrolled list
bench("1. ui/layout nested flex D=12 (20 frames)", proc() =
  let eng = Engine()
  eng.scrollOffsets["sv"] = 200
  let view = proc(c: Context) =
    buildNestedFlex(c, 12)
    let sv = scrollView(c, "sv", height = 200).width(400)
    sv.children(c, proc() =
      for i in 0 ..< 200:
        discard text(c, "row-" & $i).height(24))
  for _ in 0 ..< 20:
    discard eng.render(view, 1280, 800))

# 2. Multiline Editor: 1,000-line doc undo stack snapshot + render
bench("2. ui/editor 1000-line undo+keystroke (50 ops)", proc() =
  let eng = Engine()
  var doc = repeat("const value = compute(alpha, beta, gamma) + 42;\n", 1000)
  let view = proc(c: Context) =
    discard textArea(c, doc, (proc(s: string) = doc = s), key = "ed", height = 400)
      .width(600).lineNumbers(rgb(0.5, 0.5, 0.5))
  discard eng.render(view, 800, 600)
  eng.focusedKey = "ed"
  eng.caretKey = "ed"
  eng.caretPos = doc.len
  eng.selectionAnchor = doc.len
  for _ in 0 ..< 50:
    eng.insertText("x")
    discard eng.render(view, 800, 600))

# 3a. Grapheme boundaries (10 KB ASCII x 200)
bench("3a. text/grapheme boundaries 10KB ASCII (x200)", proc() =
  let s = repeat("hello world 0123456789 ", 450)
  var acc = 0
  for _ in 0 ..< 200:
    acc += graphemeBoundaries(s).len
  doAssert acc > 0)

# 3b. Single-step graphemeStartBefore on 4KB line (x2000)
bench("3b. text/grapheme StartBefore 4KB line (x2000)", proc() =
  let line = repeat("abcdefghij", 400)
  var pos = line.len
  for _ in 0 ..< 2000:
    pos = graphemeStartBefore(line, pos)
  doAssert pos >= 0)

# 4a. Paragraph wrapping (6 KB prose x 10)
bench("4a. text/measure wrapParagraph 6KB prose (x10)", proc() =
  let para = repeat("The quick brown fox jumps over the lazy dog while testing typography. ", 90)
  var lines = 0
  for _ in 0 ..< 10:
    lines += layoutText(para, 14, false, maxWidth = 420).lines.len
  doAssert lines > 0)

# 4b. measureText cache hits (50,000 calls)
bench("4b. text/measure cache hits (50,000 calls)", proc() =
  discard measureText("Hello Nimi Benchmark", 14, false, "")
  var w = 0'f32
  for _ in 0 ..< 50_000:
    w += measureText("Hello Nimi Benchmark", 14, false, "").width
  doAssert w > 0)

# 5. PlaybackQueue bulk add (5,000 remote tracks)
bench("5. media/queue add 5,000 remote tracks", proc() =
  var q = initPlaybackQueue()
  for i in 0 ..< 5_000:
    q.add(Track(source: "subsonic", remoteId: $i, title: "Song"))
  doAssert q.tracks.len == 5_000)

# 6. LruCache.get hits (500,000 calls)
bench("6. cache/LruCache.get hits (500,000 calls)", proc() =
  var c = initLruCache[string, int](256)
  for i in 0 ..< 64:
    c.put("key-" & $i, i)
  var v = 0
  var sum = 0
  for i in 0 ..< 500_000:
    if c.get("key-7", v): sum += v
  doAssert sum > 0)

# 7. ShredSim step + mask vertices (500 frames)
bench("7. effects/shred step+vertices (500 frames)", proc() =
  let sim = newShredSim(defaultShredConfig())
  var count = 0
  for _ in 0 ..< 500:
    sim.step(1.0'f32 / 120.0'f32)
    count += sim.shredMaskVertices(300, 400, 600, 800, 600, 800, 200, 50).len
  doAssert count > 0)

# 8a. Immediate-mode 1,000 labels idle (100 frames)
bench("8a. immediate 1,000 labels idle (100 frames)", proc() =
  let eng = Engine()
  let view = proc(c: Context) =
    column(c).fill().gap(2).children(c, proc() =
      for i in 0 ..< 1000:
        discard text(c, "Label #" & $i))
  for _ in 0 ..< 100:
    discard eng.render(view, 800, 600))

# 8b. Retained-signal 1,000 labels idle (100 frames)
bench("8b. retained 1,000 labels idle (100 frames)", proc() =
  let t = newTester(proc() =
    column().style(fill(), gap(2)).children do ():
      for i in 0 ..< 1000:
        text("Label #" & $i)
  , 800, 600)
  t.step()
  for _ in 0 ..< 100:
    t.step()
  doAssert t.frameStats().idleHits == 100
  t.dispose())

# 8c. Retained-signal 1,000 labels, 1 changes (100 frames)
bench("8c. retained 1,000 labels 1-dirty (100 frames)", proc() =
  let liveVal = newSignal(0, "liveVal")
  let t = newTester(proc() =
    column().style(fill(), gap(2)).children do ():
      for i in 0 ..< 999:
        text("Static #" & $i)
      text(liveVal)
  , 800, 600)
  t.step()
  for i in 1 .. 100:
    liveVal.set(i)
    t.step()
  doAssert t.frameStats().viewBuilds == 1
  t.dispose())
