import std/[strutils, tables, unicode, unittest]

import nimi/ui
import nimi/core/[content, window]
import nimi/platform/contract
import nimi/scene/scene

suite "ui":
  test "layout and click by key":
    var n = 0
    proc view(c: Context) =
      column(c).fill().center().gap(10).children(c, proc() =
        text(c, $n).fontSize(40).bold()
        button(c, "+", (proc() = inc n), key = "inc")
      )

    let engine = Engine()
    discard engine.render(view, 320, 240)
    check engine.hits.len == 1
    check engine.hits[0].key == "inc"
    check engine.hits[0].rect.w > 0
    check engine.hits[0].rect.h > 0

    check engine.clickKey("inc")
    check n == 1
    check not engine.clickKey("missing")

  test "mouse down/up inside the button":
    var n = 0
    proc view(c: Context) =
      column(c).fill().center().children(c, proc() =
        button(c, "+", (proc() = inc n), key = "inc")
      )

    let engine = Engine()
    discard engine.render(view, 320, 240)
    let r = engine.hits[0].rect
    let cx = r.x + r.w / 2
    let cy = r.y + r.h / 2
    engine.handleMouseMove(cx, cy)
    check engine.hoveredKey == "inc"
    engine.handleMouseDown(cx, cy)
    check engine.pressedKey == "inc"
    engine.handleMouseUp(cx, cy)
    check n == 1
    check engine.pressedKey == ""

  test "mouse up outside does not click":
    var n = 0
    proc view(c: Context) =
      column(c).fill().children(c, proc() =
        button(c, "+", (proc() = inc n), key = "inc")
      )

    let engine = Engine()
    discard engine.render(view, 320, 240)
    let r = engine.hits[0].rect
    engine.handleMouseDown(r.x + 2, r.y + 2)
    engine.handleMouseUp(r.x + r.w + 50, r.y + r.h + 50)
    check n == 0

  test "key events are consumed per frame":
    var n = 0
    proc view(c: Context) =
      while c.keyPressed("up"): inc n
      while c.keyPressed("down"): dec n
      column(c).fill().children(c, proc() =
        text(c, $n)
      )

    let engine = Engine()
    engine.handleKeyDown("up")
    engine.handleKeyDown("up")
    engine.handleKeyDown("down")
    discard engine.render(view, 200, 120)
    check n == 1
    # A key not consumed in one frame does not leak into the next.
    discard engine.render(view, 200, 120)
    check n == 1

  test "tester click and text":
    var n = 0
    proc view(c: Context) =
      column(c).fill().center().gap(8).children(c, proc() =
        text(c, $n).fontSize(30)
        button(c, "+", (proc() = inc n), key = "inc")
      )

    let t = newTester(view, 200, 150)
    discard t.render()
    check t.hasText("0")
    check t.click("inc")
    check t.hasText("1")
    t.resize(240, 180)
    discard t.render()
    check t.hasText("1")

  test "tab focus and enter activate":
    var n = 0
    proc view(c: Context) =
      column(c).fill().center().gap(8).children(c, proc() =
        button(c, "-", (proc() = dec n), key = "dec")
        button(c, "+", (proc() = inc n), key = "inc")
        text(c, $n)
      )

    let t = newTester(view, 200, 150)
    discard t.render()
    t.key("tab")
    check t.engine.focusedKey == "dec"
    t.key("tab")
    check t.engine.focusedKey == "inc"
    t.key("enter")
    check n == 1
    check t.hasText("1")

  test "text wraps":
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        text(c, "one two three four five six seven eight").fontSize(16).wrap()
      )

    let t = newTester(view, 120, 200)
    discard t.render()
    check t.texts().len > 1
    check t.texts()[0].len < 40

  test "checkbox and switch":
    var checked = false
    var on = false
    proc view(c: Context) =
      column(c).fill().padding(10, 10).gap(8).children(c, proc() =
        checkbox(c, "Remember", checked, proc() = checked = not checked, key = "check")
        switch(c, on, proc() = on = not on, key = "switch")
        text(c, $checked & "/" & $on)
      )

    let t = newTester(view, 240, 160)
    discard t.render()
    check t.hasText("false/false")
    check t.click("check")
    check t.hasText("true/false")
    check t.click("switch")
    check t.hasText("true/true")

  test "slider drag":
    var v = 0.0'f32
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        slider(c, v, proc(x: float32) = v = x, key = "s").width(200)
        text(c, $int(v * 100))
      )

    let t = newTester(view, 240, 120)
    discard t.render()
    let r = t.engine.hits[0].rect
    t.clickAt(r.x + r.w * 0.75, r.y + r.h / 2)
    check abs(v - 0.75) < 0.02

  test "text area internal scrolling":
    var value = ""
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        textArea(c, value, proc(s: string) = value = s, key = "body",
                 height = 100)
      )
    let t = newTester(view, 280, 160)
    discard t.render()
    t.clickAt(20, 20)
    for i in 0 ..< 20:
      t.key("enter")
    check t.engine.scrollOffsets.getOrDefault("body", 0) > 0
    let region = t.engine.scrollRegions[0]
    check region.contentH > region.rect.h
    t.scrollAt(region.rect.x + 10, region.rect.y + 10, -10000)
    check t.engine.scrollOffsets.getOrDefault("body", 0) == 0
    var bar: Hit
    for h in t.engine.hits:
      if h.key == "__textscroll:body":
        bar = h
    check bar.rect.w > 0
    let focusBefore = t.engine.focusedKey
    t.engine.handleMouseDown(bar.rect.x + 2, bar.rect.y + 4)
    t.engine.handleMouseMove(bar.rect.x + 2, bar.rect.y + bar.rect.h - 4)
    t.engine.handleMouseUp(bar.rect.x + 2, bar.rect.y + bar.rect.h - 4)
    check t.engine.focusedKey == focusBefore
    check t.engine.scrollOffsets.getOrDefault("body", 0) > 0
    t.engine.lastMouseX = region.rect.x + 10
    t.engine.lastMouseY = region.rect.y + 10
    let beforePageUp = t.engine.scrollOffsets.getOrDefault("body", 0)
    t.key("pageup")
    check t.engine.scrollOffsets.getOrDefault("body", 0) < beforePageUp

  test "double and triple click selection":
    var value = "hello world"
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        textInput(c, value, proc(s: string) = value = s, key = "name")
      )
    let t = newTester(view, 260, 100)
    var clip = ""
    t.engine.clipboardRead = proc(): string = clip
    t.engine.clipboardWrite = proc(s: string) = clip = s
    discard t.render()
    t.clickAt(20, 20, 2)
    t.engine.copySelection()
    check clip == "hello"
    t.clickAt(20, 20, 3)
    t.engine.copySelection()
    check clip == "hello world"

  test "scroll view offsets and clips hits":
    var clicks = 0
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        scrollView(c, "list", height = 100).width(200).children(c, proc() =
          for i in 0 ..< 20:
            button(c, "item " & $i, (proc() = inc clicks), key = "item" & $i)
        )
      )

    let t = newTester(view, 260, 200)
    discard t.render()
    check t.engine.scrollRegions.len == 1
    let region = t.engine.scrollRegions[0]
    check region.contentH > region.rect.h
    t.scrollAt(region.rect.x + 10, region.rect.y + 10, 80)
    check t.engine.scrollOffsets["list"] == 80
    t.scrollAt(region.rect.x + 10, region.rect.y + 10, 10000)
    check t.engine.scrollOffsets["list"] == region.contentH - region.rect.h
    t.scrollAt(region.rect.x + 10, region.rect.y + 10, -10000)
    check t.engine.scrollOffsets["list"] == 0
    var thumb: Hit
    for h in t.engine.hits:
      if h.key == "__scroll:list":
        thumb = h
    check thumb.rect.w > 0
    t.engine.handleMouseDown(thumb.rect.x + 3, thumb.rect.y + 6)
    t.engine.handleMouseMove(thumb.rect.x + 3,
                             thumb.rect.y + thumb.rect.h - 6)
    t.engine.handleMouseUp(thumb.rect.x + 3,
                           thumb.rect.y + thumb.rect.h - 6)
    check t.engine.scrollOffsets["list"] > 0
    t.engine.lastMouseX = region.rect.x + 10
    t.engine.lastMouseY = region.rect.y + 10
    let beforePage = t.engine.scrollOffsets.getOrDefault("list", 0)
    t.key("pageup")
    check t.engine.scrollOffsets.getOrDefault("list", 0) < beforePage

  test "undo and redo":
    var value = ""
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        textInput(c, value, proc(s: string) = value = s, key = "name")
      )

    let t = newTester(view, 260, 100)
    discard t.render()
    t.clickAt(20, 20)
    t.typeText("hello")
    check value == "hello"
    t.key("z", KeyShortcut)
    check value == "hell"
    t.key("z", KeyShortcut or KeyShift)
    check value == "hello"

  test "selection and clipboard":
    var value = "hello world"
    var clip = ""
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        textInput(c, value, proc(s: string) = value = s, key = "name")
      )

    let t = newTester(view, 320, 100)
    t.engine.clipboardRead = proc(): string = clip
    t.engine.clipboardWrite = proc(s: string) = clip = s
    discard t.render()
    t.clickAt(20, 20)
    t.key("end")
    t.key("left", KeyShift)
    t.key("left", KeyShift)
    t.key("c", KeyShortcut)
    check clip == "ld"
    t.key("end")
    t.key("v", KeyShortcut)
    check value == "hello worldld"
    t.key("home")
    t.key("right", KeyShift)
    t.key("right", KeyShift)
    t.key("right", KeyShift)
    t.key("right", KeyShift)
    t.key("right", KeyShift)
    t.key("x", KeyShortcut)
    check clip == "hello"
    check value == " worldld"
    t.key("v", KeyShortcut)
    check value == "hello worldld"

  test "text area multiline typing":
    var value = ""
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        textArea(c, value, proc(s: string) = value = s, key = "body",
                 height = 100)
        text(c, value)
      )

    let t = newTester(view, 280, 180)
    discard t.render()
    t.clickAt(20, 20)
    t.typeText("hi")
    t.key("enter")
    t.typeText("there")
    check value == "hi\nthere"
    check t.hasText("hi")
    check t.hasText("there")

  test "text input typing and caret":
    var value = ""
    proc view(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        textInput(c, value, proc(s: string) = value = s, key = "name")
        text(c, value)
      )

    let t = newTester(view, 240, 120)
    discard t.render()
    t.clickAt(20, 20)
    t.typeText("hello")
    check value == "hello"
    t.key("backspace")
    check value == "hell"
    t.key("left")
    t.key("left")
    t.typeText("X")
    check value == "heXll"

suite "window animation":
  test "start, restart on fps change, and stop":
    var started, stopped, frames = 0
    let w = Window()
    w.native = NativeWindow(
      requestFrame: (proc() = inc frames),
      startAnimation: (proc(fps: int) = inc started),
      stopAnimation: (proc() = inc stopped))
    w.startAnimation(30, (proc(time, dt: float64) = discard))
    check started == 1
    check frames == 1
    check w.isAnimating
    w.startAnimation(60, (proc(time, dt: float64) = discard))
    check stopped == 1
    check started == 2
    w.stopAnimation()
    check stopped == 2
    check not w.isAnimating

suite "content renderer":
  test "per-content renderer draws the scene":
    var seenWidth = 0.0'f32
    let c = uiView(proc(c: Context) = discard)
    c.renderer = (proc(ctx: pointer, scene: Scene) =
      seenWidth = scene.width)
    check drawContent(c, nil, 120, 80)
    check seenWidth == 120

  test "draw without a renderer reports failure":
    let c = uiView(proc(c: Context) = discard)
    check not drawContent(c, nil, 10, 10)

  test "Unicode editing preserves UTF-8 code points":
    var value = ""
    proc view(c: Context) =
      textInput(c, value, proc(v: string) = value = v, key = "unicode")
    let t = newTester(view)
    discard t.click("unicode")
    t.typeText("中😀文")
    check value == "中😀文"
    t.key("left")
    t.key("backspace")
    check value == "中文"
    t.key("delete")
    check value == "中"
    t.key("backspace")
    check value == ""

  test "wrapped lines map clicks to the correct byte offset":
    var value = "abcdefghijklmnop"
    proc view(c: Context) =
      textArea(c, value, proc(v: string) = value = v,
               key = "wrapped", height = 80).width(46)
    let t = newTester(view, 120, 160)
    discard t.render()
    var hit: Hit
    for h in t.engine.hits:
      if h.key == "wrapped": hit = h
    check hit.input
    check hit.lines.len >= 2
    check hit.lineStarts.len == hit.lines.len
    check hit.lineStarts[1] == hit.lines[0].len
    let expected = value[0 ..< hit.lineStarts[1]] & "X" &
      value[hit.lineStarts[1] .. ^1]
    t.clickAt(hit.rect.x + hit.padX + 1,
              hit.rect.y + hit.padY + hit.lineHeight + 2)
    t.typeText("X")
    check value == expected

  test "editing moves over grapheme clusters, not code points":
    var value = "👨‍👩‍👧‍👦x"
    proc view(c: Context) =
      textInput(c, value, proc(v: string) = value = v, key = "grapheme")
    let t = newTester(view)
    discard t.click("grapheme")
    t.key("end")
    t.key("left")
    t.key("backspace")
    check value == "x"
    value = "e" & Rune(0x0301).toUTF8 & "x"
    discard t.render()
    t.key("end")
    t.key("left")
    t.key("backspace")
    check value == "x"

suite "window lifecycle":
  test "closing is idempotent and drops listeners":
    let w = Window(id: 900)
    var closedCount = 0
    var closeCount = 0
    var frameCount = 0
    w.onClose(proc(e: var CloseEvent) = inc closeCount)
    w.onClosed(proc() = inc closedCount)
    w.startAnimation(60, proc(time, dt: float64) = inc frameCount)
    check w.isAnimating
    fireClosed(w)
    check w.closed
    check closedCount == 1
    check closeCount == 0
    check frameCount == 0
    check w.frameListeners.len == 0
    check not w.isAnimating
    fireClosed(w)
    check closedCount == 1
    w.onClosed(proc() = inc closedCount)
    check closedCount == 2
    w.onClose(proc(e: var CloseEvent) = inc closeCount)
    check w.closeListeners.len == 0

suite "single-line horizontal scrolling":
  test "long values stay clipped and caret and hit testing follow the scroll":
    var value = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
    let t = newTester(proc(c: Context) =
      column(c).children(c, proc() =
        textInput(c, value, (proc(s: string) = value = s), key = "long").width(180)
      ), 240, 90)
    discard t.render()
    check t.click("long")
    t.key("end")
    check t.engine.inputOffsets["long"] > 0
    let caret = t.engine.caretRect()
    check caret.x > 0 and caret.x < 180
    check t.engine.hits[0].scrollX > 0
    t.clickAt(15, 15)
    check t.engine.caretPos > 0
    check t.engine.caretPos < value.len
    t.key("home")
    check t.engine.inputOffsets["long"] == 0
    check t.engine.caretPos == 0
    t.key("end")
    let before = value.len
    t.key("backspace")
    check value.len == before - 1
    var clipped = false
    for op in t.scene.ops:
      if op.kind == opClip and op.clipRect.w < 180: clipped = true
    check clipped

suite "nested scroll hit clipping":
  test "fully clipped inner controls cannot receive clicks outside their viewport":
    var clicks = 0
    let t = newTester(proc(c: Context) =
      scrollView(c, "outer", height = 50).width(240).children(c, proc() =
        text(c, "spacer").height(100)
        scrollView(c, "inner", height = 100).width(200).children(c, proc() =
          button(c, "hidden", (proc() = inc clicks), key = "hidden")
          text(c, "spacer").height(300)
        )
      ), 260, 200)
    t.engine.scrollOffsets["inner"] = 100
    discard t.render()
    t.clickAt(10, 10)
    check clicks == 0

suite "input cancellation":
  test "capture loss cancels pressed button without clicking":
    var clicks = 0
    let t = newTester(proc(c: Context) =
      button(c, "Click", (proc() = inc clicks), key = "button"), 200, 100)
    discard t.render()
    t.engine.handleMouseDown(10, 10)
    t.engine.cancelInput(false)
    t.engine.handleMouseUp(10, 10)
    check clicks == 0
    check t.engine.pressedKey == ""

  test "focus loss discards preedit and selection drag without altering saved text":
    var value = "original"
    let t = newTester(proc(c: Context) =
      textInput(c, value, (proc(s: string) = value = s), key = "input"), 240, 100)
    discard t.render()
    check t.click("input")
    t.imeSetMarkedText("中文")
    check t.engine.markedText == "中文"
    t.engine.selectingInput = "input"
    t.engine.cancelInput(true)
    check value == "original"
    check t.engine.markedText == ""
    check t.engine.selectingInput == ""
    check t.engine.focusedKey == "input"

suite "line-numbered no-wrap textarea":
  test "no-wrap lines, gutter and horizontal caret scrolling":
    var value = "short\n" & repeat("x", 100) & "\nend"
    let t = newTester(proc(c: Context) =
      column(c).fill().padding(10, 10).children(c, proc() =
        textArea(c, value, (proc(v: string) = value = v), key = "area",
                 height = 80, family = "mono").width(150).
          noWrap().lineNumbers(rgb(0.4, 0.4, 0.45))
      ), 220, 140)
    discard t.render()
    var hit: Hit
    for h in t.engine.hits:
      if h.key == "area": hit = h
    check hit.input
    check hit.lines.len == 3
    check hit.lines[1].len == 100
    check hit.padX > 8
    check t.hasText(" 1")
    check t.hasText(" 2")
    check t.hasText(" 3")
    t.clickAt(hit.rect.x + hit.padX + 5,
              hit.rect.y + hit.padY + hit.lineHeight + 5)
    t.key("end")
    for h in t.engine.hits:
      if h.key == "area": hit = h
    check hit.scrollX > 0
    let caret = t.engine.caretRect()
    check caret.x >= hit.rect.x + hit.padX - hit.scrollX
    check caret.x <= hit.rect.x + hit.rect.w
    t.typeText("Z")
    check value.split('\n')[1].endsWith("xZ")

  test "horizontal thumb scrolls the whole document without moving the caret":
    var value = "short\n" & repeat("路径X", 85) & "\nlast"
    let t = newTester(proc(c: Context) =
      textArea(c, value, proc(s: string) = value = s, key = "area", height = 65,
               family = "mono").width(190).noWrap().lineNumbers(rgb(0.3, 0.3, 0.3)),
      240, 100)
    proc bar(): Rect =
      for hit in t.engine.hits:
        if hit.key == "__textscrollx:area": return hit.rect
    proc gutterX(): float32 =
      for op in t.scene.ops:
        if op.kind == opText and op.text == " 1": return op.x
      -1
    discard t.render()
    t.clickAt(36, 11)
    let caret = t.engine.caretPos
    let gutter = gutterX()
    let track = bar()
    require track.w > 20 and gutter >= 0
    let y = track.y + 3
    t.engine.handleMouseDown(track.x + 2, y)
    check t.engine.inputOffsets.getOrDefault("area") == 0
    t.engine.handleMouseMove(track.x + track.w + 20, y)
    discard t.render()
    let endOffset = t.engine.inputOffsets.getOrDefault("area")
    check endOffset > track.w
    check gutterX() == gutter
    check t.engine.caretPos == caret
    check t.engine.focusedKey == "area"
    t.engine.cancelInput(false)
    t.engine.handleMouseMove(track.x, y)
    check t.engine.inputOffsets.getOrDefault("area") == endOffset
    t.engine.handleHorizontalScroll(track.x + 10, 20, -50)
    discard t.render()
    check t.engine.inputOffsets.getOrDefault("area") == endOffset - 50
    t.key("home")
    check t.engine.inputOffsets.getOrDefault("area") == 0
    t.engine.handleHorizontalScroll(track.x + 10, 20, 5000)
    value = "fits"
    discard t.render()
    check bar().w == 0
    check t.engine.inputOffsets.getOrDefault("area") == 0

  test "modal overlays block wheel scrolling in background editors":
    let value = repeat(repeat("x", 90) & "\n", 30)
    var modal = false
    let t = newTester(proc(c: Context) =
      textArea(c, value, nil, key = "area", height = 80).width(160).noWrap()
      if modal:
        overlay(c, "dialog").children(c, proc() = discard),
      200, 100)
    discard t.render()
    t.engine.handleHorizontalScroll(50, 20, 40)
    t.engine.handleScroll(50, 20, 40)
    check t.engine.inputOffsets.getOrDefault("area") == 40
    check t.engine.scrollOffsets.getOrDefault("area") == 40
    modal = true
    discard t.render()
    t.engine.handleHorizontalScroll(50, 20, 40)
    t.engine.handleScroll(50, 20, 40)
    t.engine.pageScroll(1)
    check t.engine.inputOffsets.getOrDefault("area") == 40
    check t.engine.scrollOffsets.getOrDefault("area") == 40

  test "modal overlays block background clicks, hover, clickKey, and focused input":
    var bgClicks = 0
    var modalClicks = 0
    var bgText = "abc"
    var modal = false
    var bgHovered = false
    let t = newTester(proc(c: Context) =
      column(c).padding(10, 10).gap(8).children(c, proc() =
        bgHovered = c.pointerIn("bg-btn")
        discard button(c, "BG", (proc() = inc bgClicks), key = "bg-btn")
        discard textInput(c, bgText, (proc(v: string) = bgText = v), key = "bg-input")
      )
      if modal:
        overlay(c, "dlg", modal = true).padding(120, 10, 10, 10).children(c, proc() =
          discard button(c, "OK", (proc() = inc modalClicks), key = "modal-ok")
        ),
      300, 200)
    discard t.render()
    # Focus background input and hover background button before modal opens
    check t.engine.clickKey("bg-input")
    t.engine.handleMouseMove(25, 20)
    discard t.render()
    check bgHovered

    # Open modal: background button is at (25, 20), outside modal-ok
    modal = true
    discard t.render()
    t.engine.handleMouseMove(25, 20)
    discard t.render()
    check not bgHovered

    # Direct pointer click on background button coordinates must not fire bgClicks
    t.engine.handleMouseDown(25, 20)
    t.engine.handleMouseUp(25, 20)
    check bgClicks == 0

    # clickKey must not bypass modal to hit background button
    check not t.engine.clickKey("bg-btn")
    check bgClicks == 0

    # Keyboard input / IME must not edit background focused input behind modal
    t.engine.handleKeyDown("backspace")
    t.engine.insertText("Z")
    check bgText == "abc"

    # Controls on the modal layer itself still work normally
    check t.engine.clickKey("modal-ok")
    check modalClicks == 1

  test "insertBacktab moves focus backward while insertTab moves forward":
    let content = uiView(proc(c: Context) =
      column(c).children(c, proc() =
        discard button(c, "One", (proc() = discard), key = "b1")
        discard button(c, "Two", (proc() = discard), key = "b2")
        discard button(c, "Three", (proc() = discard), key = "b3")
      ))
    discard content.renderContent(200, 200)
    check content.handleCommand("insertTab:")
    check content.engine.focusedKey == "b1"
    check content.handleCommand("insertTab:")
    check content.engine.focusedKey == "b2"
    check content.handleCommand("insertBacktab:")
    check content.engine.focusedKey == "b1"
    check content.handleCommand("insertBacktab:")
    check content.engine.focusedKey == "b3"

  test "nkScroll viewport culling skips painting offscreen rows":
    let t = newTester(proc(c: Context) =
      scrollView(c, "big-scroll", height = 100).children(c, proc() =
        for i in 0 ..< 400:
          discard button(c, "Row " & $i, (proc() = discard), key = "r:" & $i).height(20)
      ),
      200, 100)
    let firstScene = t.render()
    var textOps = 0
    for op in firstScene.ops:
      if op.kind == opText:
        inc textOps
    # Only ~5 visible rows should be painted instead of all 400.
    check textOps > 0 and textOps <= 12

    t.engine.handleScroll(50, 50, 1000)
    let scrolledScene = t.render()
    var sawRow50 = false
    for op in scrolledScene.ops:
      if op.kind == opText and op.text == "Row 50":
        sawRow50 = true
    check sawRow50

  test "stale dynamic key state is reaped after leaving the tree":
    var showTemp = true
    let t = newTester(proc(c: Context) =
      if showTemp:
        column(c).children(c, proc() =
          for i in 0 ..< 270:
            discard scrollView(c, "temp:" & $i, height = 10)
        )
      else:
        discard text(c, "idle"),
      200, 200)
    discard t.render()
    t.engine.scrollOffsets["temp:0"] = 42
    check t.engine.scrollOffsets.hasKey("temp:0")
    showTemp = false
    for _ in 0 ..< 185:
      discard t.render()
    check not t.engine.scrollOffsets.hasKey("temp:0")

  test "disabled controls, right-click, Shift+Click, cursor shapes, mouseLeave and keyUp":
    var leftClicks = 0
    var disabledClicks = 0
    var rightClickPt = (x: -1.0'f32, y: -1.0'f32)
    var textVal = "hello world"
    var releasedSpace = false
    var cursors: seq[CursorShape]
    let t = newTester(proc(c: Context) =
      if c.keyReleased("space"):
        releasedSpace = true
      column(c).padding(10, 10).gap(8).children(c, proc() =
        discard button(c, "Active", (proc() = inc leftClicks), key = "act")
          .whenRightClicked(proc(x, y: float32) = rightClickPt = (x, y))
        discard button(c, "Disabled", (proc() = inc disabledClicks), key = "dis")
          .disabled()
        discard textInput(c, textVal, (proc(v: string) = textVal = v), key = "inp")
          .width(180)
        discard row(c).width(40).height(20).whenClicked(proc() = discard)
          .cursor(csEwResize)
      ),
      260, 220)
    t.engine.setCursor = proc(shape: CursorShape) = cursors.add shape
    discard t.render()

    # Disabled button cannot be clicked or focused by Tab.
    check not t.engine.clickKey("dis")
    check disabledClicks == 0
    t.key("tab")
    check t.engine.focusedKey == "act"
    t.key("tab")
    check t.engine.focusedKey == "inp"

    # Right-click fires onRightClick without triggering left onClick.
    var actRect: Rect
    for hit in t.engine.hits:
      if hit.key == "act": actRect = hit.rect
    t.engine.handleMouseDown(actRect.x + 5, actRect.y + 5, 1, mbRight, 0)
    t.engine.handleMouseUp(actRect.x + 5, actRect.y + 5, mbRight, 0)
    check leftClicks == 0
    check rightClickPt.x == actRect.x + 5 and rightClickPt.y == actRect.y + 5

    # Cursor switches automatically across button, text input, custom cursor, and mouseLeave.
    cursors.setLen(0)
    t.engine.handleMouseMove(actRect.x + 5, actRect.y + 5)
    check cursors.len == 1 and cursors[^1] == csPointer
    var inpRect: Rect
    for hit in t.engine.hits:
      if hit.key == "inp": inpRect = hit.rect
    t.engine.handleMouseMove(inpRect.x + 5, inpRect.y + 5)
    check cursors[^1] == csText
    t.engine.handleMouseLeave()
    check t.engine.hoveredKey == ""
    check cursors[^1] == csDefault

    # Shift+Click extends text selection from previous caret position.
    t.engine.handleMouseDown(inpRect.x + 4, inpRect.y + 8, 1, mbLeft, 0)
    t.engine.handleMouseUp(inpRect.x + 4, inpRect.y + 8, mbLeft, 0)
    let startPos = t.engine.caretPos
    t.engine.handleMouseDown(inpRect.x + 150, inpRect.y + 8, 1, mbLeft, KeyShift)
    t.engine.handleMouseUp(inpRect.x + 150, inpRect.y + 8, mbLeft, KeyShift)
    check t.engine.selectionAnchor == startPos
    check t.engine.caretPos > startPos

    # keyUp is delivered and consumed on next frame.
    t.engine.handleKeyUp("space")
    discard t.render()
    check releasedSpace
    releasedSpace = false
    discard t.render()
    check not releasedSpace

when defined(macosx):
  import nimi/platform/darwin/surface as darwinSurface

  suite "darwin surface scroll normalization":
    test "negates AppKit deltas and scales non-precise wheel lines by 40 DIPs":
      let precise = darwinSurface.darwinScrollDeltas(-12.5, -25.0, precise = true)
      check precise.dx == 12.5'f32
      check precise.dy == 25.0'f32
      let wheel = darwinSurface.darwinScrollDeltas(0.0, -1.0, precise = false)
      check wheel.dx == 0.0'f32
      check wheel.dy == 40.0'f32
      let upWheel = darwinSurface.darwinScrollDeltas(0.5, 2.0, precise = false)
      check upWheel.dx == -20.0'f32
      check upWheel.dy == -80.0'f32
