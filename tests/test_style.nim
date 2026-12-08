## Tests for Nimi's Style-as-Data system (`nimi/style`).

import std/unittest
import nimi/style

suite "nimi/style":
  test "StyleColor distinguishes unset vs explicit transparent and resolves themes":
    var unset: StyleColor
    check not unset.isSet()
    check transparent().isSet()
    check transparent().kind == scFixed

    let light = lightTheme()
    let dark = darkTheme()
    let tok = palette(ptBackground)
    check light.resolve(tok) != dark.resolve(tok)

    let ld = lightDark(hexColor("#ffffff"), hexColor("#000000"))
    check light.resolve(ld).r > 0.99'f32
    check dark.resolve(ld).r < 0.01'f32

  test "styleOf composes bundles with later-wins override":
    let card = styleOf(
      padding(12),
      radius(8),
      background(ptSurface),
      hover(background(ptSurfaceHover)),
      pressed(background(ptSurfacePressed))
    )
    var st: ResolvedStyle
    applyAttrs(st, [card, padding(0), radius(16)])
    check st.padX == 0'f32
    check st.padY == 0'f32
    check st.radius == 16'f32
    check st.background == palette(ptSurface)
    check ssHover in st.hasStates

    let hovered = resolveWithStates(st, {ssHover})
    check hovered.background == palette(ptSurfaceHover)
    let both = resolveWithStates(st, {ssHover, ssPressed})
    check both.background == palette(ptSurfacePressed)

  test "StyleTable interns identical styles to the same StyleId":
    var tbl = initStyleTable()
    var a, b, c: ResolvedStyle
    applyAttrs(a, [padding(8, 12), radius(6)])
    applyAttrs(b, [padding(8, 12), radius(6)])
    applyAttrs(c, [padding(8, 12), radius(10)])
    let idA = tbl.intern(a)
    let idB = tbl.intern(b)
    let idC = tbl.intern(c)
    check idA == idB
    check idA != idC
    check tbl.get(idC).radius == 10'f32
