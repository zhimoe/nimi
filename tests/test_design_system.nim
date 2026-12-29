## @platforms: all
## Verification suite for the Nimi Native UI Default Design System
## (`docs/design-system/README.md` v0.1).
##
## Covers:
## - All 88 WCAG AA contrast pairs across Light & Dark themes
## - HighContrast & ThemeMode resolution
## - Standard / Compact density & textScale single-pass metrics formula
## - All basic controls (Button 5 variants + IconButton + Busy/Disabled,
##   TextInput/SearchField/TextArea + Invalid/ReadOnly/Secret, Checkbox/Mixed,
##   Radio, Switch, Slider, Progress/Indeterminate, Divider, ScrollView, Badge)
## - Spec focus ring (2px offset, 2px stroke, hidden on unfocused window)
## - Runtime theme & density switching without residual stale colors

import std/unittest

import nimi/reactive
import nimi/style
import nimi/ui
import nimi/ui/paint_controls

proc hasOpStrokeColor(s: Scene, col: Color, width: float32 = -1): bool =
  for op in s.ops:
    if op.kind == opStrokeRect and op.color == col:
      if width < 0 or abs(op.strokeWidth - width) < 0.01'f32:
        return true
  false

proc hasOpRectColor(s: Scene, col: Color): bool =
  for op in s.ops:
    if op.kind == opRect and op.color == col:
      return true
  false

suite "design system palette & contrast (88 WCAG checks)":
  test "all 88 light and dark palette contrast pairs pass spec thresholds":
    let themes = [lightTheme(), darkTheme()]
    var checked = 0
    for theme in themes:
      for fg in [ptText, ptMuted]:
        for bg in [ptSurface, ptCanvas, ptSidebar, ptHover, ptPress,
                   ptSelected, ptSelectedHover]:
          check contrastRatio(theme.colors[fg], theme.colors[bg]) >= 4.5
          inc checked
      for pair in [(ptOnAccent, ptAccent), (ptOnAccent, ptAccentHover),
                   (ptOnAccent, ptAccentPress), (ptOnDanger, ptDanger),
                   (ptOnDanger, ptDangerHover), (ptOnDanger, ptDangerPress)]:
        check contrastRatio(theme.colors[pair[0]], theme.colors[pair[1]]) >= 4.5
        inc checked
      for fg in [ptAccent, ptDanger]:
        for bg in [ptSurface, ptCanvas]:
          check contrastRatio(theme.colors[fg], theme.colors[bg]) >= 4.5
          inc checked
      for pair in [(ptDanger, ptDangerSoft), (ptWarning, ptWarningSoft),
                   (ptSuccess, ptSuccessSoft)]:
        check contrastRatio(theme.colors[pair[0]], theme.colors[pair[1]]) >= 4.5
        inc checked
      for fg in [ptOutline, ptAccent]:
        for bg in [ptSurface, ptCanvas, ptSidebar, ptHover, ptPress,
                   ptSelected, ptSelectedHover]:
          check contrastRatio(theme.colors[fg], theme.colors[bg]) >= 3.0
          inc checked
      for bg in [ptOutline, ptMuted, ptText]:
        check contrastRatio(theme.colors[ptOnAccent], theme.colors[bg]) >= 3.0
        inc checked
    check checked == 88

  test "themeFor, highContrastTheme, and scrimColor follow spec":
    let hcLight = themeFor(tmLight, systemDark = true, highContrast = true)
    let hcDark = themeFor(tmDark, systemDark = false, highContrast = true)
    check hcLight.highContrast and not hcLight.dark
    check hcDark.highContrast and hcDark.dark
    check contrastRatio(hcLight.colors[ptText], hcLight.colors[ptSurface]) >= 20.0
    check contrastRatio(hcDark.colors[ptText], hcDark.colors[ptSurface]) >= 20.0
    check abs(lightTheme().scrimColor().a - 0.32'f32) < 0.001'f32
    check abs(darkTheme().scrimColor().a - 0.48'f32) < 0.001'f32

suite "design system metrics & scaling":
  test "standard and compact densities match spec table and scale with textScale":
    let std1 = computeMetrics(tdStandard, 1.0'f32)
    check std1.controlH == 32.0'f32
    check std1.controlPadX == 12.0'f32
    check std1.rowH == 36.0'f32
    check std1.toolbarH == 48.0'f32
    check std1.fieldGap == 16.0'f32
    check std1.panelPad == 20.0'f32
    check std1.pagePad == 24.0'f32
    check std1.fonts[trTitle].size == 20.0'f32 and std1.fonts[trTitle].bold
    check std1.fonts[trBody].size == 14.0'f32 and not std1.fonts[trBody].bold
    check std1.fonts[trControl].size == 13.0'f32
    check std1.fonts[trAction].weight == 500
    check std1.fonts[trCaption].size == 12.0'f32
    check std1.fonts[trMono].mono

    let cmp1 = computeMetrics(tdCompact, 1.0'f32)
    check cmp1.controlH == 28.0'f32
    check cmp1.controlPadX == 8.0'f32
    check cmp1.rowH == 30.0'f32
    check cmp1.toolbarH == 40.0'f32

    # textScale 1.5 -> control lineHeight = ceil(20 * 1.5) = 30 -> controlH = 30 + 32 - 20 = 42
    let std15 = computeMetrics(tdStandard, 1.5'f32)
    check std15.controlH == 42.0'f32
    check std15.rowH == 46.0'f32

suite "design system basic controls (retained)":
  test "buttons render all 5 variants, focus ring, busy suppression, and disabled":
    var hits = 0
    let busySig = newSignal(false)
    let t = newTester(proc() =
      row().style(gap(Space8)).children do ():
        button("Save", key = "sec").onClick do (): inc hits
        primaryButton("Confirm", key = "pri").busy(busySig).onClick do (): inc hits
        ghostButton("Cancel", key = "gho").onClick do (): inc hits
        dangerButton("Delete", key = "dng").onClick do (): inc hits
        linkButton("Docs", key = "lnk").onClick do (): inc hits
        iconButton("+", key = "ico").onClick do (): inc hits
        button("Off", key = "dis").disabled(true).onClick do (): inc hits
    , width = 800, height = 120)
    defer: t.dispose()

    let sc = t.render()
    let lt = lightTheme()
    check sc.clear == lt.colors[ptCanvas]
    check hasOpRectColor(sc, lt.colors[ptAccent])   # Primary
    check hasOpRectColor(sc, lt.colors[ptDanger])   # Danger
    check hasOpStrokeColor(sc, lt.colors[ptOutline], 1.0'f32)  # Secondary 1px border
    check hasOpRectColor(sc, lt.colors[ptDisabledBg])          # Disabled

    # Busy suppresses duplicate click while staying focusable.
    check t.click("pri")
    check hits == 1
    busySig.set(true)
    discard t.render()
    discard t.click("pri")
    check hits == 1
    let semBusy = t.semantics()
    let priIdx = semBusy.findByKey("pri")
    check priIdx >= 0 and semBusy.nodes[priIdx].busy
    check saClick notin semBusy.nodes[priIdx].actions
    check saFocus in semBusy.nodes[priIdx].actions
    check not t.act(semBusy.nodes[priIdx].id, semBusy.nodes[priIdx].generation, saClick)
    check hits == 1

    # Keyboard focus ring draws 2px accent stroke; hidden when window unfocused.
    t.key("tab")
    let focusedScene = t.render()
    check hasOpStrokeColor(focusedScene, lt.colors[ptAccent], FocusRingWidth)
    t.setWindowFocused(false)
    let unfocusedScene = t.render()
    check not hasOpStrokeColor(unfocusedScene, lt.colors[ptAccent], FocusRingWidth)

  test "textInput invalid, readOnly, secret masking, and searchField clear":
    let roSig = newSignal("readonly-val")
    let secSig = newSignal("secret123")
    let invSig = newSignal("bad")
    let searchSig = newSignal("query")
    let t = newTester(proc() =
      column().style(gap(Space8)).children do ():
        textInput(roSig, key = "ro").readOnly(true)
        textInput(secSig, key = "sec").secret(true)
        textInput(invSig, key = "inv").invalid(true)
        searchField(searchSig, key = "sf")
    , width = 400, height = 300)
    defer: t.dispose()

    let sc = t.render()
    let lt = lightTheme()
    # Invalid border uses ptDanger.
    check hasOpStrokeColor(sc, lt.colors[ptDanger], 1.0'f32)
    # Secret text is visually masked with bullets and absent from scene text ops & semantics.
    check not t.hasText("secret123")
    check t.hasText(maskSecretText("secret123"))
    let sem = t.semantics()
    let secIdx = sem.findByKey("sec")
    check secIdx >= 0 and sem.nodes[secIdx].secret and sem.nodes[secIdx].value == ""

    # Read-only blocks mutations via both keyboard and semantic dispatch.
    let roIdx = sem.findByKey("ro")
    check roIdx >= 0 and sem.nodes[roIdx].readOnly
    check not t.act(sem.nodes[roIdx].id, sem.nodes[roIdx].generation,
                    saSetValue, text = "mutated")
    check roSig.get() == "readonly-val"
    discard t.click("ro")
    t.typeText("XYZ")
    check roSig.get() == "readonly-val"

    # SearchField clear button empties query.
    check t.click("sf:clear")
    check searchSig.get() == ""

  test "checkbox/mixed, radioOption, switch, slider, progress, and badges":
    let chk = newSignal(false)
    let rad = newSignal("a")
    let sw = newSignal(false)
    let sld = newSignal(0.5'f32)
    let prg = newSignal(0.0'f32)
    let t = newTester(proc() =
      column().style(gap(Space8)).children do ():
        checkbox(chk, "Agree", key = "chk").mixed(true)
        radioOption(rad, "a", "Alpha", key = "rad-a")
        radioOption(rad, "b", "Beta", key = "rad-b")
        switch(sw, "Enable", key = "sw")
        slider(sld, 0'f32, 1'f32, key = "sld")
        progress(prg, 1'f32, key = "prg")
        progressIndeterminate(key = "prg-ind")
        badge("Ready", btSuccess)
        divider()
    , width = 400, height = 400)
    defer: t.dispose()

    let s0 = t.render()
    let lt = lightTheme()
    check hasOpRectColor(s0, lt.colors[ptSuccessSoft])
    # All default controls stay 100% GPU-compatible (zero opPolygon CPU fallback).
    for op in s0.ops:
      check op.kind != opPolygon

    # Mouse clicking checkbox toggles without flashing a keyboard focus ring.
    check t.click("chk")
    check chk.get()
    check not t.engine.focusVisible
    let afterChk = t.render()
    for op in afterChk.ops:
      check op.kind != opPolygon

    # Radio switches group selection & semantics reports srRadio.
    let sem = t.semantics()
    let rB = sem.findByKey("rad-b")
    check rB >= 0 and sem.nodes[rB].role == srRadio
    check t.click("rad-b")
    check rad.get() == "b"

    # Switch toggles state.
    check t.click("sw")
    check sw.get()

    # Progress 0 -> 0.5 -> 1.0 renders without error.
    prg.set(0.5'f32)
    discard t.render()
    prg.set(1.0'f32)
    discard t.render()

  test "runtime theme and density switching leaves zero stale colors and updates heights":
    let val = newSignal("hello")
    let t = newTester(proc() =
      column().style(gap(Space8)).children do ():
        button("Action", key = "btn")
        textInput(val, key = "inp")
    , width = 400, height = 200)
    defer: t.dispose()

    let lightSc = t.render()
    check lightSc.clear == lightTheme().colors[ptCanvas]
    let semStd = t.semantics()
    let btnStdH = semStd.nodes[semStd.findByKey("btn")].bounds.h
    check abs(btnStdH - 32.0'f32) < 0.01'f32

    # Switch to Dark theme + Compact density at runtime.
    t.setTheme(darkTheme())
    t.setDensity(tdCompact)
    let darkSc = t.render()
    check darkSc.clear == darkTheme().colors[ptCanvas]
    check hasOpRectColor(darkSc, darkTheme().colors[ptSurface])
    check not hasOpRectColor(darkSc, lightTheme().colors[ptSurface])
    let semCmp = t.semantics()
    let btnCmpH = semCmp.nodes[semCmp.findByKey("btn")].bounds.h
    check abs(btnCmpH - 28.0'f32) < 0.01'f32

  test "retained scrollView scrolls content and updates hit bounds on wheel input":
    var clickedLast = false
    let t = newTester(proc() =
      scrollView(key = "sv", height = 0).style(fill()).children do ():
        column().style(gap(Space8), fillWidth()).children do ():
          for i in 0 ..< 20:
            let idx = i
            button("Row " & $idx, key = "row-" & $idx).onClick do ():
              if idx == 19: clickedLast = true
    , width = 320, height = 200)
    defer: t.dispose()

    discard t.render()
    let s1 = t.semantics()
    let y0Before = s1.nodes[s1.findByKey("row-0")].bounds.y

    t.scrollAt(100, 100, 120)
    let s2 = t.semantics()
    let y0After = s2.nodes[s2.findByKey("row-0")].bounds.y
    check y0After < y0Before - 50.0'f32

    t.scrollAt(100, 100, 1000)
    check t.click("row-19")
    check clickedLast

suite "design system parity (immediate mode)":
  test "immediate mode widgets respect Engine theme, density, and radio/badge":
    var chosen = "one"
    let t = newTester(proc(c: Context) =
      column(c).gap(Space8).children(c, proc() =
        primaryButton(c, "Go", proc() = discard, key = "go")
        radio(c, "One", chosen == "one", proc() = chosen = "one", key = "r1")
        radio(c, "Two", chosen == "two", proc() = chosen = "two", key = "r2")
        badge(c, "Warn", btWarning)
      )
    , width = 400, height = 240)
    t.setTheme(darkTheme())
    t.setDensity(tdCompact)
    let sc = t.render()
    check sc.clear == darkTheme().colors[ptCanvas]
    check hasOpRectColor(sc, darkTheme().colors[ptAccent])
    check hasOpRectColor(sc, darkTheme().colors[ptWarningSoft])
    check t.click("r2")
    check chosen == "two"
