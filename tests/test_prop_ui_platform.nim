## Property-Based Regression Suite: UI / Text / Platform / Render / CLI
## Turns historical UI, Text, Platform, Policy, and CLI bugs into property tests.

import std/[math, os, strutils, tables, tempfiles, unicode, unittest]

import ./proptest
import nimi/cli/[config, dev]
import nimi/platform/[contract, pagepolicy, unsupported]
import nimi/scene/scene
import nimi/text/[grapheme, measure]
import nimi/ui/[context, input, node, widgets]

when defined(macosx):
  import nimi/platform/darwin/surface

suite "historical bug properties — UI & Text":
  test "2.1 Modal overlay blocks all hit/hover/clickKey/keyboard behind topModalLayer [c1de502]":
    checkProp("modal isolation", 40):
      let eng = Engine()
      var behindClicks = 0
      var modalClicks = 0
      let modalLayer = rng.nextInt(1, 2)
      let build = proc(c: Context) =
        discard button(c, "Behind", (proc() = inc behindClicks), key = "behind")
          .width(200).height(80)
        for lvl in 1 .. modalLayer:
          let ov = overlay(c, "ov" & $lvl, modal = true)
          ov.children(c, proc() =
            discard button(c, "Modal" & $lvl, (proc() = inc modalClicks), key = "m" & $lvl)
              .width(100).height(40))
      discard eng.render(build, 400, 300)
      check eng.topModalLayer == modalLayer
      # Clicking behind button via clickKey must be blocked
      check not eng.clickKey("behind")
      check behindClicks == 0
      # Pointer over behind button must not hover it
      eng.handleMouseMove(150, 60)
      check eng.hoveredKey != "behind"

  test "2.3 ScrollView viewport culling & stale key reaping preserves focused key [847f562]":
    let eng = Engine()
    let buildScrolled = proc(c: Context) =
      let sv = scrollView(c, "list", height = 100).width(200)
      sv.children(c, proc() =
        for i in 0 ..< 40:
          discard text(c, "row-" & $i).height(30))
    let sc = eng.render(buildScrolled, 300, 200)
    # Offscreen rows (well past y > 150) should be culled from scene ops
    check sc.ops.len < 40
    # Stale key reaping preserves focused key while reclaiming >256 ephemeral keys
    eng.focusedKey = "keep-me"
    eng.scrollOffsets["keep-me"] = 12
    eng.keyLastSeen["keep-me"] = 0
    for f in 0 ..< 130:
      discard eng.render(proc(c: Context) =
        discard textInput(c, "v", (proc(s: string) = discard), key = "keep-me")
        let eph = "eph-" & $(f * 3)
        discard scrollView(c, eph, height = 20)
        discard scrollView(c, eph & "b", height = 20)
        discard scrollView(c, eph & "c", height = 20)
      , 300, 200)
    check eng.scrollOffsets.hasKey("keep-me")
    check eng.keyLastSeen.len < 390

  test "2.4 Disabled controls never fire onClick and mouseLeave resets hover & cursor [5bf1e57]":
    checkProp("disabled and mouseLeave", 30):
      let eng = Engine()
      var fired = 0
      let build = proc(c: Context) =
        discard button(c, "Off", (proc() = inc fired), key = "off")
          .disabled(true).width(120).height(40)
      discard eng.render(build, 300, 200)
      eng.handleMouseMove(40, 20)
      eng.handleMouseDown(40, 20)
      eng.handleMouseUp(40, 20)
      check not eng.clickKey("off")
      check fired == 0
      eng.handleMouseLeave()
      check eng.hoveredKey == ""
      check eng.activeCursor == csDefault

  test "3.1-3.3 Editor caret & edit ops preserve UTF-8 validity and grapheme boundaries [9c7b57e, 4233b12, 847f562]":
    checkProp("editor UTF-8 & grapheme invariant", 60):
      let eng = Engine()
      var doc = rng.genGraphemeString(12)
      let build = proc(c: Context) =
        discard textArea(c, doc, (proc(s: string) = doc = s), key = "ed", height = 120)
          .width(240)
      discard eng.render(build, 300, 200)
      eng.focusedKey = "ed"
      eng.caretKey = "ed"
      eng.caretPos = doc.len
      eng.selectionAnchor = doc.len
      let ops = ["left", "right", "backspace", "delete", "home", "end", "up", "down"]
      for _ in 0 ..< 15:
        let k = ops[rng.nextInt(0, ops.high)]
        eng.handleKeyDown(k, 0'u32)
        discard eng.render(build, 300, 200)
        check validateUtf8(doc) == -1
        check eng.caretPos >= 0 and eng.caretPos <= doc.len
        check graphemeStartAt(doc, eng.caretPos) == eng.caretPos

  test "3.2-3.3 layoutText lineStarts & ellipsizeText never split grapheme clusters [4233b12, 847f562]":
    checkProp("layoutText & ellipsizeText", 100):
      let s = rng.genGraphemeString(18)
      let maxW = if rng.nextBool(): 0'f32 else: rng.nextFloat32(30'f32, 220'f32)
      let lay = layoutText(s, 14, false, maxW)
      check lay.lines.len == lay.lineStarts.len
      check lay.lines.len >= 1
      let fullBounds = graphemeBoundaries(s)
      for i in 0 ..< lay.lines.len:
        if i > 0:
          check lay.lineStarts[i - 1] <= lay.lineStarts[i]
        let st = lay.lineStarts[i]
        check st in fullBounds
        check st + lay.lines[i].len <= s.len
        check s[st ..< st + lay.lines[i].len] == lay.lines[i]
      # ellipsizeText never splits a grapheme cluster and respects maxW when ellipsis fits
      let single = s.replace("\n", " ").replace("\r", "")
      let ellW = rng.nextFloat32(25'f32, 180'f32)
      let ell = ellipsizeText(single, 14, false, "", ellW)
      check validateUtf8(ell) == -1
      if measureText("…", 14, false).width <= ellW:
        check measureText(ell, 14, false).width <= ellW + 0.5'f32

suite "historical bug properties — platform, policy, render & CLI":
  when defined(macosx):
    test "4.1 darwinScrollDeltas negates both axes and scales non-precise by 40 [c1de502]":
      checkProp("darwinScrollDeltas", 200):
        let dx = rng.nextFloat32(-50'f32, 50'f32)
        let dy = rng.nextFloat32(-50'f32, 50'f32)
        let precise = rng.nextBool()
        let (ox, oy) = darwinScrollDeltas(dx, dy, precise)
        let scale = if precise: 1.0'f32 else: 40.0'f32
        check abs(ox - (-dx * scale)) < 1e-3'f32
        check abs(oy - (-dy * scale)) < 1e-3'f32

  test "4.4 pagepolicy about:blank trust matches allowBlank only [5bf1e57]":
    checkProp("pagepolicy about:blank", 100):
      let hasHtml = rng.nextBool()
      let hasUrl = rng.nextBool()
      let hasScheme = rng.nextBool()
      let opts = PlatformWindowOptions(
        html: if hasHtml: "<p>hi</p>" else: "",
        url: if hasUrl: "https://example.com" else: "",
        scheme: if hasScheme: "nimi" else: "",
        fileRoot: if hasScheme: "/tmp" else: "")
      let trust = pageTrust(opts)
      let expectedBlank = hasHtml or (not hasUrl and not hasScheme)
      check trust.allowBlank == expectedBlank
      check trust.trusts("about:blank") == expectedBlank
      # Third-party origins are never trusted unless explicitly listed
      check not trust.trusts("https://evil.example.org/page")

  test "4.8 unsupportedBackend has zero nil proc fields [9b2be27, c1de502, 5bf1e57]":
    let b = newUnsupportedBackend("prop")
    for name, val in fieldPairs(b[]):
      when compiles(val == nil):
        check val != nil

  test "5.4 custom font family never crashes or produces NaN metrics [5bf1e57]":
    let families = ["", "mono", "Helvetica", "NonExistentFontXYZ_123", "Font With Spaces"]
    for fam in families:
      for bold in [false, true]:
        let m = measureText("Hello 世界 🚀", 14, bold, fam)
        check m.width >= 0 and m.height > 0
        check classify(m.width) notin {fcNan, fcInf, fcNegInf}
        check classify(m.height) notin {fcNan, fcInf, fcNegInf}

  test "5.5 nimi dev directory ignore filter excludes VCS/build/vendor dirs [5bf1e57]":
    let dir = createTempDir("nimi-prop-dev-", "")
    defer: removeDir(dir)
    for ignored in [".git", ".nimi", "dist", "node_modules", "target", "mygo"]:
      check shouldIgnoreDevPath(ignored & "/junk.nim")
      check shouldIgnoreDevPath("sub/" & ignored & "/junk.nim")
      createDir(dir / ignored)
      writeFile(dir / ignored / "junk.nim", "discard")
    createDir(dir / "src")
    writeFile(dir / "src" / "app.nim", "discard")
    let sig = sourceSignature(Config(projectDir: dir))
    check "app.nim" in sig
    check "junk.nim" notin sig
