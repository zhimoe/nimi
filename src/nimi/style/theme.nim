## Semantic color palette, light/dark themes, and type-safe StyleColor.
##
## Unlike raw RGBA structs where zero values are ambiguous or palette tokens can
## accidentally be mixed before resolution, `StyleColor` is a tagged variant:
## unresolved palette tokens cannot be mixed until resolved against a `Theme`.

import std/strutils
import ../scene/scene

export scene.Color, scene.rgb

proc rgba*(r, g, b, a: float32): Color {.inline.} =
  rgb(r, g, b, a)

type
  PaletteToken* = enum
    ptBackground
    ptSurface
    ptSurfaceHover
    ptSurfacePressed
    ptText
    ptTextMuted
    ptAccent
    ptAccentHover
    ptAccentText
    ptBorder
    ptBorderStrong
    ptDanger
    ptSuccess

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
    colors*: array[PaletteToken, Color]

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

proc hexColor*(s: string): Color =
  ## Parse `#RGB`, `#RRGGBB`, or `#RRGGBBAA` hex color strings.
  var h = s.strip()
  if h.startsWith("#"):
    h = h[1 .. ^1]
  if h.len == 3:
    let r = parseHexInt($h[0] & $h[0]).float32 / 255.0'f32
    let g = parseHexInt($h[1] & $h[1]).float32 / 255.0'f32
    let b = parseHexInt($h[2] & $h[2]).float32 / 255.0'f32
    return rgb(r, g, b)
  elif h.len == 6:
    let r = parseHexInt(h[0..1]).float32 / 255.0'f32
    let g = parseHexInt(h[2..3]).float32 / 255.0'f32
    let b = parseHexInt(h[4..5]).float32 / 255.0'f32
    return rgb(r, g, b)
  elif h.len == 8:
    let r = parseHexInt(h[0..1]).float32 / 255.0'f32
    let g = parseHexInt(h[2..3]).float32 / 255.0'f32
    let b = parseHexInt(h[4..5]).float32 / 255.0'f32
    let a = parseHexInt(h[6..7]).float32 / 255.0'f32
    return rgba(r, g, b, a)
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

proc lightTheme*(): Theme =
  Theme(
    dark: false,
    colors: [
      ptBackground:     hexColor("#fcfbf8"),
      ptSurface:        hexColor("#ffffff"),
      ptSurfaceHover:   hexColor("#f6f4ef"),
      ptSurfacePressed: hexColor("#ebe6de"),
      ptText:           hexColor("#211e1b"),
      ptTextMuted:      hexColor("#5f5953"),
      ptAccent:         hexColor("#a33e23"),
      ptAccentHover:    hexColor("#842e19"),
      ptAccentText:     hexColor("#ffffff"),
      ptBorder:         hexColor("#e6e1d9"),
      ptBorderStrong:   hexColor("#d8d0c6"),
      ptDanger:         hexColor("#c6362b"),
      ptSuccess:        hexColor("#287044"),
    ]
  )

proc darkTheme*(): Theme =
  Theme(
    dark: true,
    colors: [
      ptBackground:     hexColor("#1a1715"),
      ptSurface:        hexColor("#231f1c"),
      ptSurfaceHover:   hexColor("#2d2824"),
      ptSurfacePressed: hexColor("#38322d"),
      ptText:           hexColor("#eee8df"),
      ptTextMuted:      hexColor("#9e958b"),
      ptAccent:         hexColor("#df7652"),
      ptAccentHover:    hexColor("#eb8c6a"),
      ptAccentText:     hexColor("#1a1715"),
      ptBorder:         hexColor("#332d28"),
      ptBorderStrong:   hexColor("#47403a"),
      ptDanger:         hexColor("#e06c62"),
      ptSuccess:        hexColor("#73ad6c"),
    ]
  )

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
