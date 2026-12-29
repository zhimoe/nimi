## Semantic color palette, light/dark/neutral/high-contrast themes, and type-safe StyleColor.
##
## Implements `docs/design-system/README.md` (v0.2):
## - Neutral Slate/Zinc foundation with restrained classic Desktop Blue accent
##   (universally pleasing across macOS, Windows, and Linux — inspired by Arc-theme,
##   macOS HIG, Fluent 2, and Linear; zero neon greens or heavy wireframe borders).
## - Separates filled accent/danger surfaces (`ptAccent`/`ptDanger` + white text)
##   from surface-readable foregrounds (`ptAccentFg`/`ptDangerFg`) so both light
##   and dark themes satisfy WCAG AA >= 4.5:1 without washed-out dark buttons.
## - Ships optional `neutralLightTheme`/`neutralDarkTheme` (monochrome graphite),
##   `warmLightTheme`/`warmDarkTheme`, and `highContrastTheme`.

import std/[math, strutils]
import ../scene/scene

export scene.Color, scene.rgb

proc rgba*(r, g, b, a: float32): Color {.inline.} =
  rgb(r, g, b, a)

type
  ThemeMode* = enum
    tmSystem
    tmLight
    tmDark

  PaletteToken* = enum
    ptCanvas
    ptSidebar
    ptSurface
    ptHover
    ptPress
    ptText
    ptMuted
    ptLine
    ptOutline
    ptTrack
    ptAccent
    ptAccentHover
    ptAccentPress
    ptAccentFg
    ptOnAccent
    ptSelected
    ptSelectedHover
    ptDanger
    ptDangerHover
    ptDangerPress
    ptDangerFg
    ptOnDanger
    ptDangerSoft
    ptWarning
    ptWarningSoft
    ptSuccess
    ptSuccessSoft
    ptDisabledBg
    ptDisabledFg
    ptScrim

  StyleColorKind* = enum
    scUnset
    scFixed
    scPalette
    scLightDark

  StyleColor* = object
    case kind*: StyleColorKind
    of scUnset:
      discard
    of scFixed:
      color*: Color
    of scPalette:
      token*: PaletteToken
      alpha*: float32
    of scLightDark:
      light*: Color
      dark*: Color

  Theme* = object
    dark*: bool
    highContrast*: bool
    colors*: array[PaletteToken, Color]

# Backward-compatible token aliases from v0.8 / v0.9.0.
const
  ptBackground* = ptCanvas
  ptSurfaceHover* = ptHover
  ptSurfacePressed* = ptPress
  ptTextMuted* = ptMuted
  ptAccentText* = ptOnAccent
  ptBorder* = ptLine
  ptBorderStrong* = ptOutline

proc `==`*(a, b: StyleColor): bool =
  if a.kind != b.kind:
    return false
  case a.kind
  of scUnset: true
  of scFixed: a.color == b.color
  of scPalette: a.token == b.token and a.alpha == b.alpha
  of scLightDark: a.light == b.light and a.dark == b.dark

proc isSet*(c: StyleColor): bool {.inline.} =
  c.kind != scUnset

proc fixed*(c: Color): StyleColor {.inline.} =
  StyleColor(kind: scFixed, color: c)

proc palette*(tok: PaletteToken, alpha: float32 = 1.0'f32): StyleColor {.inline.} =
  StyleColor(kind: scPalette, token: tok, alpha: alpha)

proc lightDark*(light, dark: Color): StyleColor {.inline.} =
  StyleColor(kind: scLightDark, light: light, dark: dark)

proc transparent*(): StyleColor {.inline.} =
  StyleColor(kind: scFixed, color: rgba(0, 0, 0, 0))

proc hexColor*(s: string, alpha: float32 = 1.0'f32): Color =
  ## Parse `#RGB`, `#RRGGBB`, or `#RRGGBBAA` hex color strings.
  var h = s.strip()
  if h.startsWith("#"):
    h = h[1 .. ^1]
  if h.len == 3:
    let r = parseHexInt($h[0] & $h[0]).float32 / 255.0'f32
    let g = parseHexInt($h[1] & $h[1]).float32 / 255.0'f32
    let b = parseHexInt($h[2] & $h[2]).float32 / 255.0'f32
    return rgba(r, g, b, alpha)
  elif h.len == 6:
    let r = parseHexInt(h[0..1]).float32 / 255.0'f32
    let g = parseHexInt(h[2..3]).float32 / 255.0'f32
    let b = parseHexInt(h[4..5]).float32 / 255.0'f32
    return rgba(r, g, b, alpha)
  elif h.len == 8:
    let r = parseHexInt(h[0..1]).float32 / 255.0'f32
    let g = parseHexInt(h[2..3]).float32 / 255.0'f32
    let b = parseHexInt(h[4..5]).float32 / 255.0'f32
    let a = parseHexInt(h[6..7]).float32 / 255.0'f32
    return rgba(r, g, b, a * alpha)
  rgba(0, 0, 0, 0)

proc hex*(s: string): StyleColor {.inline.} =
  fixed(hexColor(s))

proc mix*(a, b: Color, t: float32): Color {.inline.} =
  ## Linear blend between two concrete resolved colors.
  let k = max(0.0'f32, min(1.0'f32, t))
  rgba(
    a.r + (b.r - a.r) * k,
    a.g + (b.g - a.g) * k,
    a.b + (b.b - a.b) * k,
    a.a + (b.a - a.a) * k
  )

proc relativeLuminance*(c: Color): float64 =
  ## WCAG 2.x relative luminance for an sRGB color.
  proc lin(v: float32): float64 =
    let f = clamp(float64(v), 0.0, 1.0)
    if f <= 0.04045: f / 12.92
    else: pow((f + 0.055) / 1.055, 2.4)
  0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)

proc contrastRatio*(a, b: Color): float64 =
  ## WCAG 2.x contrast ratio between two opaque sRGB colors (1.0 .. 21.0).
  let la = relativeLuminance(a)
  let lb = relativeLuminance(b)
  let hi = max(la, lb)
  let lo = min(la, lb)
  (hi + 0.05) / (lo + 0.05)

proc lightTheme*(): Theme =
  ## Default Nimi Native UI light palette (v0.2 Desktop Blue + Neutral Slate).
  Theme(
    dark: false,
    highContrast: false,
    colors: [
      ptCanvas:        hexColor("#F4F5F7"),
      ptSidebar:       hexColor("#ECEEF2"),
      ptSurface:       hexColor("#FFFFFF"),
      ptHover:         hexColor("#EFF1F5"),
      ptPress:         hexColor("#E4E7EE"),
      ptText:          hexColor("#181A20"),
      ptMuted:         hexColor("#575E6E"),
      ptLine:          hexColor("#E4E7EE"),
      ptOutline:       hexColor("#CDD2DC"),
      ptTrack:         hexColor("#DDE1EA"),
      ptAccent:        hexColor("#2563EB"),
      ptAccentHover:   hexColor("#1D4ED8"),
      ptAccentPress:   hexColor("#1E40AF"),
      ptAccentFg:      hexColor("#1D4ED8"),
      ptOnAccent:      hexColor("#FFFFFF"),
      ptSelected:      hexColor("#EBF2FF"),
      ptSelectedHover: hexColor("#DCE8FF"),
      ptDanger:        hexColor("#C92A2A"),
      ptDangerHover:   hexColor("#B02222"),
      ptDangerPress:   hexColor("#961B1B"),
      ptDangerFg:      hexColor("#C02424"),
      ptOnDanger:      hexColor("#FFFFFF"),
      ptDangerSoft:    hexColor("#FEF2F2"),
      ptWarning:       hexColor("#9A5B00"),
      ptWarningSoft:   hexColor("#FFF7ED"),
      ptSuccess:       hexColor("#15703D"),
      ptSuccessSoft:   hexColor("#ECFDF3"),
      ptDisabledBg:    hexColor("#ECEEF2"),
      ptDisabledFg:    hexColor("#8C93A3"),
      ptScrim:         hexColor("#0F172A"),
    ]
  )

proc darkTheme*(): Theme =
  ## Default Nimi Native UI dark palette (v0.2 Arc-Dark / macOS Slate + Desktop Blue).
  Theme(
    dark: true,
    highContrast: false,
    colors: [
      ptCanvas:        hexColor("#181A1F"),
      ptSidebar:       hexColor("#1E2027"),
      ptSurface:       hexColor("#23262E"),
      ptHover:         hexColor("#2D313B"),
      ptPress:         hexColor("#363B47"),
      ptText:          hexColor("#ECEEF2"),
      ptMuted:         hexColor("#A2AAB9"),
      ptLine:          hexColor("#2E323C"),
      ptOutline:       hexColor("#3E4452"),
      ptTrack:         hexColor("#343946"),
      ptAccent:        hexColor("#2563EB"),
      ptAccentHover:   hexColor("#316FF0"),
      ptAccentPress:   hexColor("#1D4ED8"),
      ptAccentFg:      hexColor("#6BA6FF"),
      ptOnAccent:      hexColor("#FFFFFF"),
      ptSelected:      hexColor("#1D2C49"),
      ptSelectedHover: hexColor("#25385C"),
      ptDanger:        hexColor("#C92A2A"),
      ptDangerHover:   hexColor("#B52323"),
      ptDangerPress:   hexColor("#9B1C1C"),
      ptDangerFg:      hexColor("#FF808A"),
      ptOnDanger:      hexColor("#FFFFFF"),
      ptDangerSoft:    hexColor("#3A1D22"),
      ptWarning:       hexColor("#F5B041"),
      ptWarningSoft:   hexColor("#3A2B14"),
      ptSuccess:       hexColor("#4ADE80"),
      ptSuccessSoft:   hexColor("#173324"),
      ptDisabledBg:    hexColor("#282B34"),
      ptDisabledFg:    hexColor("#6B7285"),
      ptScrim:         hexColor("#000000"),
    ]
  )

proc neutralLightTheme*(): Theme =
  ## Optional monochrome Neutral/Zinc light preset (inspired by shadcn/ui).
  result = lightTheme()
  result.colors[ptCanvas]        = hexColor("#FAFAFA")
  result.colors[ptSidebar]       = hexColor("#F4F4F5")
  result.colors[ptHover]         = hexColor("#F4F4F5")
  result.colors[ptPress]         = hexColor("#E4E4E7")
  result.colors[ptLine]          = hexColor("#E4E4E7")
  result.colors[ptOutline]       = hexColor("#D4D4D8")
  result.colors[ptTrack]         = hexColor("#E4E4E7")
  result.colors[ptAccent]        = hexColor("#18181B")
  result.colors[ptAccentHover]   = hexColor("#27272A")
  result.colors[ptAccentPress]   = hexColor("#09090B")
  result.colors[ptAccentFg]      = hexColor("#18181B")
  result.colors[ptOnAccent]      = hexColor("#FAFAFA")
  result.colors[ptSelected]      = hexColor("#F4F4F5")
  result.colors[ptSelectedHover] = hexColor("#E4E4E7")

proc neutralDarkTheme*(): Theme =
  ## Optional monochrome Neutral/Zinc dark preset.
  result = darkTheme()
  result.colors[ptCanvas]        = hexColor("#141417")
  result.colors[ptSidebar]       = hexColor("#18181B")
  result.colors[ptSurface]       = hexColor("#1F1F23")
  result.colors[ptHover]         = hexColor("#27272A")
  result.colors[ptPress]         = hexColor("#323238")
  result.colors[ptLine]          = hexColor("#2B2B31")
  result.colors[ptOutline]       = hexColor("#3F3F46")
  result.colors[ptTrack]         = hexColor("#34343B")
  result.colors[ptAccent]        = hexColor("#ECECEE")
  result.colors[ptAccentHover]   = hexColor("#FFFFFF")
  result.colors[ptAccentPress]   = hexColor("#D4D4D8")
  result.colors[ptAccentFg]      = hexColor("#F4F4F5")
  result.colors[ptOnAccent]      = hexColor("#18181B")
  result.colors[ptSelected]      = hexColor("#27272E")
  result.colors[ptSelectedHover] = hexColor("#32323A")

proc highContrastTheme*(dark: bool = false): Theme =
  ## High-contrast accessible palette: solid boundaries, zero translucent chrome.
  let bg = if dark: hexColor("#000000") else: hexColor("#FFFFFF")
  let fg = if dark: hexColor("#FFFFFF") else: hexColor("#000000")
  let accent = if dark: hexColor("#FFFF00") else: hexColor("#0000A0")
  let onAcc = if dark: hexColor("#000000") else: hexColor("#FFFFFF")
  let danger = if dark: hexColor("#FF6B6B") else: hexColor("#A80000")
  let success = if dark: hexColor("#66FF99") else: hexColor("#006622")
  let warn = if dark: hexColor("#FFD84D") else: hexColor("#7A4400")
  let disFg = if dark: hexColor("#A8A8A8") else: hexColor("#595959")
  let disBg = if dark: hexColor("#1A1A1A") else: hexColor("#E8E8E8")
  let hoverBg = if dark: hexColor("#1F1F1F") else: hexColor("#E6E6E6")
  let pressBg = if dark: hexColor("#333333") else: hexColor("#D4D4D4")
  let selBg = if dark: hexColor("#292900") else: hexColor("#D9E2FF")
  Theme(
    dark: dark,
    highContrast: true,
    colors: [
      ptCanvas:        bg,
      ptSidebar:       bg,
      ptSurface:       bg,
      ptHover:         hoverBg,
      ptPress:         pressBg,
      ptText:          fg,
      ptMuted:         fg,
      ptLine:          fg,
      ptOutline:       fg,
      ptTrack:         fg,
      ptAccent:        accent,
      ptAccentHover:   accent,
      ptAccentPress:   accent,
      ptAccentFg:      accent,
      ptOnAccent:      onAcc,
      ptSelected:      selBg,
      ptSelectedHover: selBg,
      ptDanger:        danger,
      ptDangerHover:   danger,
      ptDangerPress:   danger,
      ptDangerFg:      danger,
      ptOnDanger:      onAcc,
      ptDangerSoft:    bg,
      ptWarning:       warn,
      ptWarningSoft:   bg,
      ptSuccess:       success,
      ptSuccessSoft:   bg,
      ptDisabledBg:    disBg,
      ptDisabledFg:    disFg,
      ptScrim:         bg,
    ]
  )

proc warmLightTheme*(): Theme =
  ## Optional warm paper & terracotta preset matching nimi.zhi.moe branding.
  result = lightTheme()
  result.colors[ptCanvas]        = hexColor("#FCFBF8")
  result.colors[ptSidebar]       = hexColor("#F6F4EF")
  result.colors[ptSurface]       = hexColor("#FFFFFF")
  result.colors[ptHover]         = hexColor("#F2EFE8")
  result.colors[ptPress]         = hexColor("#E8E3DA")
  result.colors[ptText]          = hexColor("#211E1B")
  result.colors[ptMuted]         = hexColor("#5F5953")
  result.colors[ptLine]          = hexColor("#E6E1D9")
  result.colors[ptOutline]       = hexColor("#D5CEC4")
  result.colors[ptTrack]         = hexColor("#E3DDD4")
  result.colors[ptAccent]        = hexColor("#A33E23")
  result.colors[ptAccentHover]   = hexColor("#842E19")
  result.colors[ptAccentPress]   = hexColor("#6E2413")
  result.colors[ptAccentFg]      = hexColor("#A33E23")
  result.colors[ptOnAccent]      = hexColor("#FFFFFF")
  result.colors[ptSelected]      = hexColor("#F9E9E0")
  result.colors[ptSelectedHover] = hexColor("#F2D9CC")

proc warmDarkTheme*(): Theme =
  ## Optional dark warm terracotta preset.
  result = darkTheme()
  result.colors[ptCanvas]        = hexColor("#1A1715")
  result.colors[ptSidebar]       = hexColor("#201C19")
  result.colors[ptSurface]       = hexColor("#26221F")
  result.colors[ptHover]         = hexColor("#322D29")
  result.colors[ptPress]         = hexColor("#3D3732")
  result.colors[ptText]          = hexColor("#EEE8DF")
  result.colors[ptMuted]         = hexColor("#BDB4AA")
  result.colors[ptLine]          = hexColor("#38322D")
  result.colors[ptOutline]       = hexColor("#4C453F")
  result.colors[ptTrack]         = hexColor("#3D3732")
  result.colors[ptAccent]        = hexColor("#C24D2C")
  result.colors[ptAccentHover]   = hexColor("#D45B38")
  result.colors[ptAccentPress]   = hexColor("#A33E23")
  result.colors[ptAccentFg]      = hexColor("#F09A7B")
  result.colors[ptOnAccent]      = hexColor("#FFFFFF")
  result.colors[ptSelected]      = hexColor("#422A22")
  result.colors[ptSelectedHover] = hexColor("#50342A")

proc effectiveDark*(mode: ThemeMode, systemDark: bool): bool {.inline.} =
  case mode
  of tmSystem: systemDark
  of tmLight: false
  of tmDark: true

proc themeFor*(mode: ThemeMode, systemDark: bool,
               highContrast: bool = false): Theme =
  let dark = effectiveDark(mode, systemDark)
  if highContrast:
    highContrastTheme(dark)
  elif dark:
    darkTheme()
  else:
    lightTheme()

proc focusHaloColor*(t: Theme): Color {.inline.} =
  ## Soft macOS-style translucent outer focus halo (opaque in high contrast).
  let c = if t.dark: t.colors[ptAccentFg] else: t.colors[ptAccent]
  if t.highContrast:
    rgba(c.r, c.g, c.b, 1.0'f32)
  elif t.dark:
    rgba(c.r, c.g, c.b, 0.38'f32)
  else:
    rgba(c.r, c.g, c.b, 0.28'f32)

proc controlShadowColor*(t: Theme): Color {.inline.} =
  ## Crisp 1px subtle drop shadow for elevated solid controls (disabled in HC).
  if t.highContrast:
    rgba(0, 0, 0, 0)
  elif t.dark:
    rgba(0, 0, 0, 0.28'f32)
  else:
    rgba(0.06'f32, 0.09'f32, 0.16'f32, 0.06'f32)

proc scrimColor*(t: Theme): Color {.inline.} =
  ## Modal backdrop scrim with spec alpha (32% light, 48% dark, opaque in HC).
  let c = t.colors[ptScrim]
  if t.highContrast:
    rgba(c.r, c.g, c.b, 0.85'f32)
  elif t.dark:
    rgba(c.r, c.g, c.b, 0.48'f32)
  else:
    rgba(c.r, c.g, c.b, 0.32'f32)

proc resolve*(t: Theme, c: StyleColor): Color {.inline.} =
  case c.kind
  of scUnset:
    rgba(0, 0, 0, 0)
  of scFixed:
    c.color
  of scPalette:
    var col = t.colors[c.token]
    col.a = col.a * c.alpha
    col
  of scLightDark:
    if t.dark: c.dark else: c.light
