## Theme-aware painting for Nimi Native UI default controls (v0.2).
##
## Implements `docs/design-system/README.md` (v0.2):
## - Soft neutral borders (`ptOutline`) + subtle 1px control shadow (no dark wireframes)
## - Translucent 3px macOS-style keyboard focus halo + 1px accent inner border
## - 100% GPU-compatible primitives (zero `opPolygon` CPU fallbacks)
## - Clean Light, Dark, Neutral, Warm, and HighContrast appearance.

import std/unicode

import ../style
import ../text/measure
import ./node

proc maskSecretText*(text: string): string =
  ## Replace each Unicode rune with a bullet (`•`) for masked password rendering.
  if text.len == 0:
    return ""
  var count = 0
  for _ in text.runes:
    inc count
  result = newStringOfCap(count * 3)
  for _ in 0 ..< count:
    result.add "\xE2\x80\xA2"

proc paintInnerBorder*(s: var Scene, r: Rect, color: Color,
                       width: float32 = 1.0'f32, radius: float32 = 0.0'f32) =
  ## Draw an inner-aligned rounded border matching the spec's inner-stroke rule.
  if width <= 0 or color.a <= 0 or r.w <= width or r.h <= width:
    return
  let half = width * 0.5'f32
  s.roundedStroke(
    Rect(x: r.x + half, y: r.y + half,
         w: max(0.0'f32, r.w - width), h: max(0.0'f32, r.h - width)),
    color, width, max(0.0'f32, radius - half))

proc paintControlShadow*(s: var Scene, r: Rect, radius: float32, theme: Theme) =
  let sh = theme.controlShadowColor()
  if sh.a > 0:
    s.dropShadow(r, sh, Point(x: 0.0'f32, y: 1.0'f32), 2.0'f32, radius)

proc paintFocusRing*(n: Node, c: Context, radius: float32 = RadiusControl) =
  ## Draw a macOS-style translucent 3px outer focus halo + crisp 1px accent edge.
  ## Shown only for keyboard focus (`focusVisible`); hidden when disabled or unfocused.
  if c.engine == nil or n.disabled or not isWindowFocused(c.engine) or
      not c.engine.focusVisible:
    return
  if c.engine.focusedKey.len == 0 or c.engine.focusedKey != n.key:
    return
  let theme = effectiveTheme(c.engine)
  let halo = if n.accent.a > 0: rgba(n.accent.r, n.accent.g, n.accent.b, 0.32'f32)
             else: theme.focusHaloColor()
  let half = FocusRingWidth * 0.5'f32
  let outset = FocusRingOffset + half
  c.scene.roundedStroke(
    Rect(x: n.x - outset, y: n.y - outset,
         w: n.w + outset * 2.0'f32, h: n.h + outset * 2.0'f32),
    halo, FocusRingWidth, radius + outset)

proc isHovered(n: Node, c: Context): bool {.inline.} =
  not n.disabled and c.engine != nil and n.key.len > 0 and c.engine.hoveredKey == n.key

proc isPressed(n: Node, c: Context): bool {.inline.} =
  not n.disabled and c.engine != nil and n.key.len > 0 and c.engine.pressedKey == n.key

proc paintButton*(n: Node, c: Context) =
  let theme = effectiveTheme(c.engine)
  let r = if n.hasExplicitRadius: n.radius
          elif n.radius > 0: n.radius
          else: RadiusControl
  let hovered = isHovered(n, c)
  let pressed = isPressed(n, c) and not n.busy
  let keyFocused = c.engine != nil and c.engine.focusVisible and
                   isWindowFocused(c.engine) and c.engine.focusedKey == n.key and
                   not n.disabled

  var bg = rgba(0, 0, 0, 0)
  var fg = theme.colors[ptText]
  var borderCol = rgba(0, 0, 0, 0)
  var borderW = 0.0'f32
  var drawUnderline = false
  var withShadow = false

  if n.disabled:
    fg = theme.colors[ptDisabledFg]
    case n.buttonVariant
    of bvPrimary, bvSecondary, bvDanger:
      bg = theme.colors[ptDisabledBg]
      if n.buttonVariant == bvSecondary or theme.highContrast:
        borderCol = theme.colors[ptLine]
        borderW = 1.0'f32
    of bvGhost, bvLink:
      bg = rgba(0, 0, 0, 0)
  else:
    case n.buttonVariant
    of bvPrimary:
      bg = if pressed: theme.colors[ptAccentPress]
           elif hovered: theme.colors[ptAccentHover]
           else: theme.colors[ptAccent]
      fg = theme.colors[ptOnAccent]
      withShadow = not pressed
      if theme.highContrast:
        borderCol = theme.colors[ptOutline]
        borderW = 1.0'f32
    of bvSecondary:
      bg = if pressed: theme.colors[ptPress]
           elif hovered: theme.colors[ptHover]
           else: theme.colors[ptSurface]
      fg = theme.colors[ptText]
      borderCol = if keyFocused: theme.colors[ptAccent] else: theme.colors[ptOutline]
      borderW = 1.0'f32
      withShadow = not pressed
    of bvGhost:
      bg = if pressed: theme.colors[ptPress]
           elif hovered: theme.colors[ptHover]
           else: rgba(0, 0, 0, 0)
      fg = theme.colors[ptText]
    of bvDanger:
      bg = if pressed: theme.colors[ptDangerPress]
           elif hovered: theme.colors[ptDangerHover]
           else: theme.colors[ptDanger]
      fg = theme.colors[ptOnDanger]
      withShadow = not pressed
      if theme.highContrast:
        borderCol = theme.colors[ptOutline]
        borderW = 1.0'f32
    of bvLink:
      bg = rgba(0, 0, 0, 0)
      fg = theme.colors[ptAccentFg]
      drawUnderline = hovered or pressed

    if n.hasExplicitBg:
      bg = if pressed and n.pressedBg.a > 0: n.pressedBg
           elif hovered and n.hoverBg.a > 0: n.hoverBg
           else: n.bg
    if n.hasExplicitColor:
      fg = n.color
    if n.hasExplicitBorder:
      borderCol = n.borderColor
      borderW = n.borderWidth

  let box = Rect(x: n.x, y: n.y, w: n.w, h: n.h)
  if withShadow and bg.a > 0:
    c.scene.paintControlShadow(box, r, theme)
  if bg.a > 0:
    c.scene.rect(box, bg, r)
  if borderW > 0 and borderCol.a > 0:
    c.scene.paintInnerBorder(box, borderCol, borderW, r)

  if n.busy:
    let indW = min(max(16.0'f32, n.w * 0.35'f32), 28.0'f32)
    let indH = 4.0'f32
    let ix = n.x + (n.w - indW) * 0.5'f32
    let iy = n.y + (n.h - indH) * 0.5'f32
    c.scene.rect(Rect(x: ix, y: iy, w: indW, h: indH),
                 rgba(fg.r, fg.g, fg.b, 0.30'f32), indH * 0.5'f32)
    let phase = if c.engine != nil and not c.engine.reducedMotion:
                  float32((c.engine.frameCounter mod 30'u64)) / 30.0'f32
                else: 0.35'f32
    let segW = indW * 0.45'f32
    c.scene.rect(Rect(x: ix + (indW - segW) * phase, y: iy, w: segW, h: indH),
                 fg, indH * 0.5'f32)
  else:
    let m = measureText(n.text, n.fontSize, n.bold, n.family)
    let tx = n.x + (n.w - m.width) * 0.5'f32
    let ty = n.y + (n.h - m.height) * 0.5'f32
    c.scene.text(n.text, tx, ty, n.fontSize, fg, n.bold, n.family)
    if drawUnderline and m.width > 0:
      c.scene.rect(Rect(x: tx, y: ty + m.height, w: m.width, h: 1.0'f32), fg)

  paintFocusRing(n, c, r)

proc paintCheckbox*(n: Node, c: Context) =
  let theme = effectiveTheme(c.engine)
  let box = if n.boxSize > 0: n.boxSize else: CheckboxSize
  let bx = n.x + leftPad(n)
  let by = n.y + (n.h - box) * 0.5'f32
  let hovered = isHovered(n, c)
  let pressed = isPressed(n, c)
  let on = n.checked or n.mixed

  let fillCol =
    if n.disabled:
      theme.colors[ptDisabledBg]
    elif on:
      if pressed: theme.colors[ptAccentPress]
      elif hovered: theme.colors[ptAccentHover]
      elif n.accent.a > 0: n.accent
      else: theme.colors[ptAccent]
    else:
      if pressed: theme.colors[ptPress]
      elif hovered: theme.colors[ptHover]
      else: theme.colors[ptSurface]

  let borderCol =
    if n.disabled: theme.colors[ptLine]
    elif on: fillCol
    elif hovered or pressed: theme.colors[ptAccent]
    else: theme.colors[ptOutline]

  let markCol =
    if n.disabled: theme.colors[ptDisabledFg]
    else: theme.colors[ptOnAccent]

  let labelCol =
    if n.disabled: theme.colors[ptDisabledFg]
    elif n.hasExplicitColor: n.color
    else: theme.colors[ptText]

  let boxRect = Rect(x: bx, y: by, w: box, h: box)
  if not n.disabled and not on:
    c.scene.paintControlShadow(boxRect, RadiusCheckbox, theme)
  c.scene.rect(boxRect, fillCol, RadiusCheckbox)
  if not on or n.disabled or theme.highContrast:
    c.scene.paintInnerBorder(boxRect, borderCol, 1.0'f32, RadiusCheckbox)

  if n.checked:
    let glyphSize = max(10.0'f32, box * 0.72'f32)
    let cm = measureText("✓", glyphSize, true)
    c.scene.text("✓", bx + (box - cm.width) * 0.5'f32,
                 by + (box - cm.height) * 0.5'f32,
                 glyphSize, markCol, true)
  elif n.mixed:
    let dashW = box * 0.5'f32
    c.scene.rect(Rect(x: bx + (box - dashW) * 0.5'f32,
                      y: by + box * 0.5'f32 - 1.0'f32,
                      w: dashW, h: 2.0'f32), markCol, 1.0'f32)

  if n.text.len > 0:
    let m = measureText(n.text, n.fontSize, false, n.family)
    c.scene.text(n.text, bx + box + Space8, n.y + (n.h - m.height) * 0.5'f32,
                 n.fontSize, labelCol, false, n.family)

  paintFocusRing(n, c, RadiusControl)

proc paintRadio*(n: Node, c: Context) =
  let theme = effectiveTheme(c.engine)
  let size = if n.boxSize > 0: n.boxSize else: RadioSize
  let rx = n.x + leftPad(n)
  let ry = n.y + (n.h - size) * 0.5'f32
  let hovered = isHovered(n, c)
  let pressed = isPressed(n, c)
  let radius = size * 0.5'f32

  let fillCol =
    if n.disabled:
      theme.colors[ptDisabledBg]
    elif n.checked:
      if pressed: theme.colors[ptAccentPress]
      elif hovered: theme.colors[ptAccentHover]
      elif n.accent.a > 0: n.accent
      else: theme.colors[ptAccent]
    else:
      if pressed: theme.colors[ptPress]
      elif hovered: theme.colors[ptHover]
      else: theme.colors[ptSurface]

  let borderCol =
    if n.disabled: theme.colors[ptLine]
    elif n.checked: fillCol
    elif hovered or pressed: theme.colors[ptAccent]
    else: theme.colors[ptOutline]

  let dotCol =
    if n.disabled: theme.colors[ptDisabledFg]
    else: theme.colors[ptOnAccent]

  let labelCol =
    if n.disabled: theme.colors[ptDisabledFg]
    elif n.hasExplicitColor: n.color
    else: theme.colors[ptText]

  let circleRect = Rect(x: rx, y: ry, w: size, h: size)
  if not n.disabled and not n.checked:
    c.scene.paintControlShadow(circleRect, radius, theme)
  c.scene.rect(circleRect, fillCol, radius)
  if not n.checked or n.disabled or theme.highContrast:
    c.scene.paintInnerBorder(circleRect, borderCol, 1.0'f32, radius)

  if n.checked:
    let dot = RadioDotSize
    c.scene.rect(Rect(x: rx + (size - dot) * 0.5'f32,
                      y: ry + (size - dot) * 0.5'f32,
                      w: dot, h: dot), dotCol, dot * 0.5'f32)

  if n.text.len > 0:
    let m = measureText(n.text, n.fontSize, false, n.family)
    c.scene.text(n.text, rx + size + Space8, n.y + (n.h - m.height) * 0.5'f32,
                 n.fontSize, labelCol, false, n.family)

  paintFocusRing(n, c, RadiusControl)

proc paintSwitch*(n: Node, c: Context) =
  let theme = effectiveTheme(c.engine)
  let hovered = isHovered(n, c)
  let pressed = isPressed(n, c)

  let trackW = SwitchTrackW
  let trackH = SwitchTrackH
  let tx = n.x + leftPad(n)
  let ty = n.y + (n.h - trackH) * 0.5'f32
  let trackRadius = trackH * 0.5'f32

  let trackCol =
    if n.disabled:
      theme.colors[ptDisabledBg]
    elif n.checked:
      if pressed: theme.colors[ptAccentPress]
      elif hovered: theme.colors[ptAccentHover]
      elif n.accent.a > 0: n.accent
      else: theme.colors[ptAccent]
    else:
      if pressed: theme.colors[ptOutline]
      elif hovered: theme.colors[ptOutline]
      else: theme.colors[ptTrack]

  let knobCol =
    if n.disabled: theme.colors[ptDisabledFg]
    else: rgb(1.0'f32, 1.0'f32, 1.0'f32)

  let trackRect = Rect(x: tx, y: ty, w: trackW, h: trackH)
  c.scene.rect(trackRect, trackCol, trackRadius)
  if n.disabled or theme.highContrast:
    c.scene.paintInnerBorder(trackRect, theme.colors[ptLine], 1.0'f32, trackRadius)

  let knob = SwitchKnobSize
  let kx = if n.checked: tx + trackW - knob - SwitchKnobInset
           else: tx + SwitchKnobInset
  let ky = ty + SwitchKnobInset
  let knobRect = Rect(x: kx, y: ky, w: knob, h: knob)
  if not n.disabled:
    c.scene.paintControlShadow(knobRect, knob * 0.5'f32, theme)
  c.scene.rect(knobRect, knobCol, knob * 0.5'f32)

  if n.text.len > 0:
    let labelCol = if n.disabled: theme.colors[ptDisabledFg]
                   elif n.hasExplicitColor: n.color
                   else: theme.colors[ptText]
    let m = measureText(n.text, n.fontSize, false, n.family)
    c.scene.text(n.text, tx + trackW + Space8, n.y + (n.h - m.height) * 0.5'f32,
                 n.fontSize, labelCol, false, n.family)

  paintFocusRing(n, c, trackRadius)

proc paintSlider*(n: Node, c: Context) =
  let theme = effectiveTheme(c.engine)
  let span =
    if n.maxValue > n.minValue:
      (n.value - n.minValue) / (n.maxValue - n.minValue)
    else: 0.0'f32
  let t = max(0.0'f32, min(1.0'f32, span))
  let hovered = isHovered(n, c)
  let pressed = isPressed(n, c)

  let trackH = SliderTrackH
  let trackR = trackH * 0.5'f32
  let cy = n.y + n.h * 0.5'f32
  let ty = cy - trackR
  let halfKnob = SliderKnobSize * 0.5'f32
  let minCx = n.x + halfKnob
  let maxCx = max(minCx, n.x + n.w - halfKnob)
  let cx = minCx + (maxCx - minCx) * t

  if (hovered or pressed) and not n.disabled:
    let haloD = SliderHaloRadius * 2.0'f32
    c.scene.rect(Rect(x: cx - SliderHaloRadius, y: cy - SliderHaloRadius,
                      w: haloD, h: haloD),
                 theme.focusHaloColor(), SliderHaloRadius)

  let unfilledCol = if n.disabled: theme.colors[ptDisabledBg] else: theme.colors[ptTrack]
  let filledCol = if n.disabled: theme.colors[ptDisabledFg]
                  elif n.accent.a > 0: n.accent
                  else: theme.colors[ptAccent]
  let knobFill = if n.disabled: theme.colors[ptDisabledBg] else: rgb(1.0'f32, 1.0'f32, 1.0'f32)
  let knobBorder = if n.disabled: theme.colors[ptDisabledFg]
                   elif hovered or pressed: filledCol
                   else: theme.colors[ptOutline]

  c.scene.rect(Rect(x: n.x, y: ty, w: n.w, h: trackH), unfilledCol, trackR)
  let fillW = max(0.0'f32, cx - n.x)
  if fillW > 0:
    c.scene.rect(Rect(x: n.x, y: ty, w: fillW, h: trackH), filledCol, trackR)

  let knobRect = Rect(x: cx - halfKnob, y: cy - halfKnob,
                      w: SliderKnobSize, h: SliderKnobSize)
  if not n.disabled:
    c.scene.paintControlShadow(knobRect, halfKnob, theme)
  c.scene.rect(knobRect, knobFill, halfKnob)
  c.scene.paintInnerBorder(knobRect, knobBorder,
                           if hovered or pressed or theme.highContrast: 1.5'f32 else: 1.0'f32,
                           halfKnob)

  paintFocusRing(n, c, RadiusControl)

proc paintProgress*(n: Node, c: Context) =
  let theme = effectiveTheme(c.engine)
  let trackH = min(n.h, ProgressTrackH)
  let ty = n.y + (n.h - trackH) * 0.5'f32
  let trackR = trackH * 0.5'f32
  let filledCol = if n.accent.a > 0: n.accent else: theme.colors[ptAccent]
  let unfilledCol = theme.colors[ptTrack]

  if n.indeterminate:
    c.scene.rect(Rect(x: n.x, y: ty, w: n.w, h: trackH), unfilledCol, trackR)
    let segW = n.w / 3.0'f32
    let frac = if c.engine != nil and not c.engine.reducedMotion:
                 float32(c.engine.frameCounter mod 72'u64) / 72.0'f32
               else: 0.33'f32
    let sx = n.x + (n.w - segW) * frac
    c.scene.rect(Rect(x: sx, y: ty, w: segW, h: trackH), filledCol, trackR)
    return

  if n.maxValue <= 0:
    c.scene.rect(Rect(x: n.x, y: ty, w: n.w, h: trackH), unfilledCol, trackR)
    return

  let t = max(0.0'f32, min(1.0'f32, n.value / n.maxValue))
  if t <= 0.0'f32:
    c.scene.rect(Rect(x: n.x, y: ty, w: n.w, h: trackH), unfilledCol, trackR)
    return

  let fillW = n.w * t
  c.scene.rect(Rect(x: n.x, y: ty, w: fillW, h: trackH), filledCol, trackR)
  let rem = n.w - fillW
  if rem >= ProgressGap + 1.0'f32:
    c.scene.rect(Rect(x: n.x + fillW + ProgressGap, y: ty,
                      w: rem - ProgressGap, h: trackH),
                 unfilledCol, trackR)

proc paintDivider*(n: Node, c: Context) =
  let theme = effectiveTheme(c.engine)
  let col = if n.hasExplicitColor: n.color else: theme.colors[ptLine]
  c.scene.rect(Rect(x: n.x, y: n.y, w: n.w, h: max(1.0'f32, n.h)), col)

proc paintScrollBar*(n: Node, c: Context) =
  if n.contentH <= n.h or n.w <= ScrollbarTrackW:
    return
  let theme = effectiveTheme(c.engine)
  let scrollKey = "__scroll:" & n.key
  let hovered = c.engine != nil and c.engine.hoveredKey == scrollKey
  let dragged = c.engine != nil and c.engine.pressedKey == scrollKey
  let thumbW = if hovered or dragged: ScrollbarThumbHoverW else: ScrollbarThumbW
  let thumbCol = if dragged: theme.colors[ptMuted]
                 elif hovered: theme.colors[ptMuted]
                 else: theme.colors[ptOutline]
  let trackX = n.x + n.w - ScrollbarTrackW
  let trackH = max(1.0'f32, n.h - 4.0'f32)
  let maxOff = max(0.0'f32, n.contentH - n.h)
  let thumbH = max(ScrollbarMinThumb, trackH * n.h / max(n.contentH, 1.0'f32))
  let travel = max(0.0'f32, trackH - thumbH)
  let t = if maxOff > 0: clamp(n.scrollY / maxOff, 0.0'f32, 1.0'f32) else: 0.0'f32
  let tx = trackX + (ScrollbarTrackW - thumbW) * 0.5'f32
  c.scene.rect(Rect(x: tx, y: n.y + 2.0'f32 + t * travel,
                    w: thumbW, h: thumbH),
               thumbCol, thumbW * 0.5'f32)
