## Semantic color palette, light/dark/high-contrast themes, and type-safe StyleColor.
##
## Implements the 27 opaque sRGB color roles defined in `docs/design-system/README.md`
## (verified against WCAG AA >= 4.5:1 for text and >= 3:1 for controls/focus).
## Legacy `PaletteToken` names remain available as compile-time aliases.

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
    ptAccent
    ptAccentHover
    ptAccentPress
    ptOnAccent
    ptSelected
    ptSelectedHover
    ptDanger
    ptDangerHover
    ptDangerPress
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
  ## Default Nimi Native UI light palette (docs/design-system/README.md).
  Theme(
    dark: false,
    highContrast: false,
    colors: [
      ptCanvas:        hexColor("#F7F8FA"),
      ptSidebar:       hexColor("#F0F1F4"),
      ptSurface:       hexColor("#FFFFFF"),
      ptHover:         hexColor("#EBEDF2"),
      ptPress:         hexColor("#DFE3EB"),
      ptText:          hexColor("#191B23"),
      ptMuted:         hexColor("#515865"),
      ptLine:          hexColor("#DFE2E9"),
      ptOutline:       hexColor("#747B89"),
      ptAccent:        hexColor("#4556CE"),
      ptAccentHover:   hexColor("#3949BA"),
      ptAccentPress:   hexColor("#303FA2"),
      ptOnAccent:      hexColor("#FFFFFF"),
      ptSelected:      hexColor("#E8ECFF"),
      ptSelectedHover: hexColor("#DCE2FF"),
      ptDanger:        hexColor("#B42332"),
      ptDangerHover:   hexColor("#A01B2A"),
      ptDangerPress:   hexColor("#881524"),
      ptOnDanger:      hexColor("#FFFFFF"),
      ptDangerSoft:    hexColor("#FDEBED"),
      ptWarning:       hexColor("#854900"),
      ptWarningSoft:   hexColor("#FFF2D9"),
      ptSuccess:       hexColor("#146742"),
      ptSuccessSoft:   hexColor("#E4F6ED"),
      ptDisabledBg:    hexColor("#ECEEF2"),
      ptDisabledFg:    hexColor("#777E8B"),
      ptScrim:         hexColor("#101321"),
    ]
  )

proc darkTheme*(): Theme =
  ## Default Nimi Native UI dark palette (docs/design-system/README.md).
  Theme(
    dark: true,
    highContrast: false,
    colors: [
      ptCanvas:        hexColor("#17181C"),
      ptSidebar:       hexColor("#1C1D22"),
      ptSurface:       hexColor("#222329"),
      ptHover:         hexColor("#30323A"),
      ptPress:         hexColor("#3A3D47"),
      ptText:          hexColor("#F0F1F3"),
      ptMuted:         hexColor("#BCC0CC"),
      ptLine:          hexColor("#393C46"),
      ptOutline:       hexColor("#9399A8"),
      ptAccent:        hexColor("#9CA9FF"),
      ptAccentHover:   hexColor("#AFBAFF"),
      ptAccentPress:   hexColor("#8C9AFF"),
      ptOnAccent:      hexColor("#14162A"),
      ptSelected:      hexColor("#303650"),
      ptSelectedHover: hexColor("#394164"),
      ptDanger:        hexColor("#FF989F"),
      ptDangerHover:   hexColor("#FFADB3"),
      ptDangerPress:   hexColor("#F68A94"),
      ptOnDanger:      hexColor("#291418"),
      ptDangerSoft:    hexColor("#41282F"),
      ptWarning:       hexColor("#FFCB79"),
      ptWarningSoft:   hexColor("#403320"),
      ptSuccess:       hexColor("#80DDAE"),
      ptSuccessSoft:   hexColor("#203B31"),
      ptDisabledBg:    hexColor("#2B2D34"),
      ptDisabledFg:    hexColor("#9095A3"),
      ptScrim:         hexColor("#000000"),
    ]
  )

proc highContrastTheme*(dark: bool = false): Theme =
  ## High-contrast accessible palette: solid boundaries, no translucent chrome.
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
      ptAccent:        accent,
      ptAccentHover:   accent,
      ptAccentPress:   accent,
      ptOnAccent:      onAcc,
      ptSelected:      selBg,
      ptSelectedHover: selBg,
      ptDanger:        danger,
      ptDangerHover:   danger,
      ptDangerPress:   danger,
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
  result.colors[ptOutline]       = hexColor("#827B73")
  result.colors[ptAccent]        = hexColor("#A33E23")
  result.colors[ptAccentHover]   = hexColor("#842E19")
  result.colors[ptAccentPress]   = hexColor("#6E2413")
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
  result.colors[ptOutline]       = hexColor("#9E958B")
  result.colors[ptAccent]        = hexColor("#E38462")
  result.colors[ptAccentHover]   = hexColor("#ED9A7C")
  result.colors[ptAccentPress]   = hexColor("#D47250")
  result.colors[ptOnAccent]      = hexColor("#1A1715")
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

proc scrimColor*(t: Theme): Color {.inline.} =
  ## Modal backdrop scrim with spec alpha (32% light, 48% dark, opaque in high contrast).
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
