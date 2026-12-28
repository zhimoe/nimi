## Cross-platform native font measurement facade.
## Isolates OS-specific font backends (GDI / Pango) inside `platform/`.

type
  PlatformTextMetrics* = object
    width*, height*, ascent*, descent*, leading*: float32

when defined(windows):
  import std/widestrs
  import ./windows/graphics

  proc measurePlatformText*(text: string, size: float32, bold: bool,
                            family: string): PlatformTextMetrics =
    let wide = newWideCString(text)
    let face = newWideCString(family)
    var m: array[5, cfloat]
    gdiMeasure(wide, cint(wide.len), max(1'f32, size), cint(bold), face, addr m[0])
    PlatformTextMetrics(width: m[0], height: m[1], ascent: m[2],
                        descent: m[3], leading: m[4])
elif defined(linux):
  import ./linux/pangohelper

  proc measurePlatformText*(text: string, size: float32, bold: bool,
                            family: string): PlatformTextMetrics =
    let metrics = measurePango(text, max(1'f32, size), bold, family)
    PlatformTextMetrics(width: metrics.width, height: metrics.height,
                        ascent: metrics.ascent, descent: metrics.descent,
                        leading: 0'f32)
