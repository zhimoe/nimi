## Shared layout with platform font measurement: CoreText on macOS, GDI on
## Windows. Each platform renderer uses the same font and size as its
## measurement path.
##
## `family` is "" for the platform UI font or "mono" for its monospace font.
## Bounded caches keep per-frame table rendering from repeating expensive
## platform measurement calls.

import std/[hashes, strutils, tables]

import ../cache
import ./grapheme

when defined(macosx):
  import std/dynlib

type
  TextMetrics* = object
    width*, height*, ascent*, descent*, leading*: float32

  TextLayout* = object
    lines*: seq[string]
    lineStarts*: seq[int]
      ## Byte offset of each line in the source text. Wrapped lines are
      ## adjacent (no separator byte), unlike lines split at newlines.
    width*, height*, lineHeight*, ascent*: float32

const
  measureCacheLimit = 4096
  layoutCacheLimit = 2048
  layoutCacheTextLimit = 4096

proc monoFamily*(): string =
  ## The platform monospace face. Measurement and rendering both map the
  ## "mono" family marker to this face (and to CJK-capable fallbacks).
  when defined(windows): "Consolas"
  elif defined(linux): "Monospace"
  else: "Menlo"

type
  MeasureKey = object
    text: string
    sizeBits: uint32
    bold: bool
    family: string

  FontKey = object
    sizeBits: uint32
    bold: bool
    family: string

proc hash(k: MeasureKey): Hash {.inline.} =
  var h: Hash = 0
  h = h !& hash(k.text)
  h = h !& hash(k.sizeBits)
  h = h !& hash(k.bold)
  h = h !& hash(k.family)
  !$h

proc hash(k: FontKey): Hash {.inline.} =
  var h: Hash = 0
  h = h !& hash(k.sizeBits)
  h = h !& hash(k.bold)
  h = h !& hash(k.family)
  !$h

proc makeMeasureKey(text: string, size: float32, bold: bool,
                    family: string): MeasureKey {.inline.} =
  let normalizedSize = max(1'f32, size)
  MeasureKey(text: text, sizeBits: cast[uint32](normalizedSize),
             bold: bold, family: family)

var measureCache = initLruCache[MeasureKey, TextMetrics](measureCacheLimit)

when defined(windows):
  import ../platform/textmeasure

  proc measureText*(text: string, size: float32, bold: bool,
                    family: string = ""): TextMetrics =
    let key = makeMeasureKey(text, size, bold, family)
    if measureCache.get(key, result):
      return
    let m = measurePlatformText(text, max(1'f32, size), bold, family)
    result = TextMetrics(width: m.width, height: m.height, ascent: m.ascent,
                         descent: m.descent, leading: m.leading)
    measureCache.put(key, result)
elif defined(macosx):
  type CFRef = pointer

  let
    cf = loadLib("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    ct = loadLib("/System/Library/Frameworks/CoreText.framework/CoreText")

  template fn(lib: LibHandle, name: string, T: untyped): untyped =
    cast[T](symAddr(lib, name))

  let
    CFStringCreateWithCString = fn(cf, "CFStringCreateWithCString",
      proc(a: CFRef, s: cstring, e: uint32): CFRef {.cdecl.})
    CFDictionaryCreateMutable = fn(cf, "CFDictionaryCreateMutable",
      proc(a: CFRef, cap: int, k: pointer, v: pointer): CFRef {.cdecl.})
    CFDictionaryAddValue = fn(cf, "CFDictionaryAddValue",
      proc(d: CFRef, k, v: CFRef) {.cdecl.})
    CFAttributedStringCreate = fn(cf, "CFAttributedStringCreate",
      proc(a: CFRef, s: CFRef, attrs: CFRef): CFRef {.cdecl.})
    CFRelease = fn(cf, "CFRelease", proc(x: CFRef) {.cdecl.})

    CTFontCreateWithName = fn(ct, "CTFontCreateWithName",
      proc(n: CFRef, size: float64, m: pointer): CFRef {.cdecl.})
    CTFontCreateUIFontForLanguage = fn(ct, "CTFontCreateUIFontForLanguage",
      proc(uiType: uint32, size: float64, language: CFRef): CFRef {.cdecl.})
    CTLineCreateWithAttributedString = fn(ct, "CTLineCreateWithAttributedString",
      proc(s: CFRef): CFRef {.cdecl.})
    CTLineGetTypographicBounds = fn(ct, "CTLineGetTypographicBounds",
      proc(l: CFRef, ascent, descent, leading: ptr float64): float64 {.cdecl.})

  let
    kCTFontAttributeName = cast[ptr CFRef](
      symAddr(ct, "kCTFontAttributeName"))[]
    kCFTypeDictionaryKeyCallBacks = cast[pointer](
      symAddr(cf, "kCFTypeDictionaryKeyCallBacks"))
    kCFTypeDictionaryValueCallBacks = cast[pointer](
      symAddr(cf, "kCFTypeDictionaryValueCallBacks"))

  proc sanitizeUtf8(s: string): string =
    result = newStringOfCap(s.len)
    var i = 0
    while i < s.len:
      let b0 = uint8(s[i])
      if b0 < 0x80'u8:
        result.add s[i]
        inc i
      elif b0 >= 0xC2'u8 and b0 <= 0xDF'u8 and i + 1 < s.len and
          (uint8(s[i + 1]) and 0xC0'u8) == 0x80'u8:
        result.add s[i]; result.add s[i + 1]
        i += 2
      elif b0 >= 0xE0'u8 and b0 <= 0xEF'u8 and i + 2 < s.len and
          (uint8(s[i + 1]) and 0xC0'u8) == 0x80'u8 and
          (uint8(s[i + 2]) and 0xC0'u8) == 0x80'u8:
        let cp = (int32(b0 and 0x0F'u8) shl 12) or
                 (int32(uint8(s[i + 1]) and 0x3F'u8) shl 6) or
                 int32(uint8(s[i + 2]) and 0x3F'u8)
        if cp >= 0x800 and not (cp >= 0xD800 and cp <= 0xDFFF):
          result.add s[i]; result.add s[i + 1]; result.add s[i + 2]
          i += 3
        else:
          result.add "\xEF\xBF\xBD"
          inc i
      elif b0 >= 0xF0'u8 and b0 <= 0xF4'u8 and i + 3 < s.len and
          (uint8(s[i + 1]) and 0xC0'u8) == 0x80'u8 and
          (uint8(s[i + 2]) and 0xC0'u8) == 0x80'u8 and
          (uint8(s[i + 3]) and 0xC0'u8) == 0x80'u8:
        let cp = (int32(b0 and 0x07'u8) shl 18) or
                 (int32(uint8(s[i + 1]) and 0x3F'u8) shl 12) or
                 (int32(uint8(s[i + 2]) and 0x3F'u8) shl 6) or
                 int32(uint8(s[i + 3]) and 0x3F'u8)
        if cp >= 0x10000 and cp <= 0x10FFFF:
          result.add s[i]; result.add s[i + 1]; result.add s[i + 2]; result.add s[i + 3]
          i += 4
        else:
          result.add "\xEF\xBF\xBD"
          inc i
      else:
        result.add "\xEF\xBF\xBD"
        inc i

  proc cfstr(s: string): CFRef =
    result = CFStringCreateWithCString(nil, s.cstring, 0x08000100'u32)
    if result == nil:
      let clean = sanitizeUtf8(s)
      result = CFStringCreateWithCString(nil, clean.cstring, 0x08000100'u32)
      if result == nil:
        result = CFStringCreateWithCString(nil, "".cstring, 0x08000100'u32)

  proc faceName(family: string, bold: bool): string =
    if family == "mono":
      if bold: "Menlo-Bold" else: "Menlo"
    elif family.len > 0:
      family
    else:
      if bold: "Helvetica-Bold" else: "Helvetica"

  var ctAttrsCache: Table[FontKey, CFRef]

  proc cachedFontAttrs(size: float32, bold: bool, family: string): CFRef =
    let fk = FontKey(sizeBits: cast[uint32](max(size, 1.0'f32)), bold: bold, family: family)
    let existing = ctAttrsCache.getOrDefault(fk, nil)
    if existing != nil:
      return existing
    var font: CFRef = nil
    if family.len == 0 and CTFontCreateUIFontForLanguage != nil:
      let uiType = if bold: 3'u32 else: 2'u32
      font = CTFontCreateUIFontForLanguage(uiType, float64(max(size, 1.0'f32)), nil)
    if font == nil:
      let fontName = cfstr(faceName(family, bold))
      defer: CFRelease(fontName)
      font = CTFontCreateWithName(fontName, float64(max(size, 1.0'f32)), nil)
    defer: CFRelease(font)
    let attrs = CFDictionaryCreateMutable(nil, 1,
      kCFTypeDictionaryKeyCallBacks, kCFTypeDictionaryValueCallBacks)
    CFDictionaryAddValue(attrs, kCTFontAttributeName, font)
    if ctAttrsCache.len >= 128:
      for v in ctAttrsCache.values:
        CFRelease(v)
      ctAttrsCache.clear()
    ctAttrsCache[fk] = attrs
    attrs

  proc measureText*(text: string, size: float32, bold: bool,
                    family: string = ""): TextMetrics =
    ## Advance width and line metrics for one line.
    let key = makeMeasureKey(text, size, bold, family)
    if measureCache.get(key, result):
      return

    let attrs = cachedFontAttrs(size, bold, family)
    let str = cfstr(text)
    defer: CFRelease(str)
    let attrStr = CFAttributedStringCreate(nil, str, attrs)
    defer: CFRelease(attrStr)
    let line = CTLineCreateWithAttributedString(attrStr)
    defer: CFRelease(line)

    var ascent, descent, leading: float64
    let width = CTLineGetTypographicBounds(line, addr ascent, addr descent,
                                          addr leading)
    result = TextMetrics(
      width: float32(width),
      height: float32(ascent + descent + leading),
      ascent: float32(ascent),
      descent: float32(descent),
      leading: float32(leading))
    measureCache.put(key, result)

else:
  import ../platform/textmeasure

  proc measureText*(text: string, size: float32, bold: bool,
                    family: string = ""): TextMetrics =
    ## Advance width and line metrics for one line.
    let key = makeMeasureKey(text, size, bold, family)
    if measureCache.get(key, result):
      return
    let metrics = measurePlatformText(text, max(1'f32, size), bold, family)
    result = TextMetrics(
      width: metrics.width,
      height: metrics.height,
      ascent: metrics.ascent,
      descent: metrics.descent,
      leading: metrics.leading)
    measureCache.put(key, result)

var layoutCache = initLruCache[string, TextLayout](layoutCacheLimit)

proc layoutKey(text: string, size: float32, bold: bool,
               maxWidth: float32, family: string): string =
  text & "\x00" & $size & "\x00" & $bold & "\x00" & $maxWidth & "\x00" & family

proc wrapParagraph(para: string, paraStart: int, size: float32, bold: bool,
                   maxWidth: float32, family: string,
                   lines: var seq[string], lineStarts: var seq[int]) =
  ## Grapheme-aware O(G log G) line wrapping for a single newline-free paragraph.
  if para.len == 0 or measureText(para, size, bold, family).width <= maxWidth:
    lines.add para
    lineStarts.add paraStart
    return
  let bounds = graphemeBoundaries(para)
  var curIdx = 0
  var estStep = max(8, int(maxWidth / max(4.0'f32, size * 0.55'f32)))
  while curIdx < bounds.high:
    let curByte = bounds[curIdx]
    # Exponential/galloping bracket starting near estimated line length so we
    # never measure the full O(N) remaining tail on long paragraphs.
    var lo = curIdx + 1
    var hi = min(bounds.high, curIdx + estStep)
    var fitIdx = curIdx + 1
    if measureText(para[curByte ..< bounds[hi]], size, bold, family).width <= maxWidth:
      fitIdx = hi
      if hi == bounds.high:
        lines.add para[curByte .. ^1]
        lineStarts.add paraStart + curByte
        break
      lo = hi + 1
      var step = max(4, estStep shr 1)
      while hi < bounds.high:
        let nextHi = min(bounds.high, hi + step)
        if measureText(para[curByte ..< bounds[nextHi]], size, bold, family).width <= maxWidth:
          fitIdx = nextHi
          lo = nextHi + 1
          hi = nextHi
          if hi == bounds.high:
            break
          step = step shl 1
        else:
          hi = nextHi - 1
          break
      if fitIdx == bounds.high:
        lines.add para[curByte .. ^1]
        lineStarts.add paraStart + curByte
        break
    else:
      hi = hi - 1
    while lo <= hi:
      let mid = (lo + hi) shr 1
      let w = measureText(para[curByte ..< bounds[mid]], size, bold, family).width
      if w <= maxWidth:
        fitIdx = mid
        lo = mid + 1
      else:
        hi = mid - 1
    estStep = max(4, fitIdx - curIdx)
    let endByte = bounds[fitIdx]
    if fitIdx < bounds.high:
      let chunk = para[curByte ..< endByte]
      let cut = chunk.rfind(' ')
      if cut > 0:
        let nextByte = curByte + cut + 1
        # Only break at ASCII space if nextByte is a grapheme boundary
        # (so combining marks attached to the space are never dropped).
        var nextIdx = curIdx
        while nextIdx < bounds.high and bounds[nextIdx] < nextByte:
          inc nextIdx
        if bounds[nextIdx] == nextByte:
          lines.add chunk[0 ..< cut]
          lineStarts.add paraStart + curByte
          curIdx = nextIdx
          continue
    lines.add para[curByte ..< endByte]
    lineStarts.add paraStart + curByte
    curIdx = fitIdx

proc computeLayout(text: string, size: float32, bold: bool,
                   maxWidth: float32, family: string): TextLayout =
  ## Split on newlines, then wrap each paragraph on grapheme boundaries with
  ## binary-searched line breaks (preserving word boundaries at ASCII spaces).
  let sample = measureText("Ag", size, bold, family)
  result.lineHeight = sample.height
  result.ascent = sample.ascent

  if maxWidth <= 0:
    var start = 0
    for line in text.split('\n'):
      result.lines.add line
      result.lineStarts.add start
      start += line.len + 1
    if result.lines.len == 0:
      result.lines.add ""
      result.lineStarts.add 0
  else:
    var start = 0
    for para in text.split('\n'):
      wrapParagraph(para, start, size, bold, maxWidth, family,
                    result.lines, result.lineStarts)
      start += para.len + 1
    if result.lines.len == 0:
      result.lines.add ""
      result.lineStarts.add 0

  result.width = 0
  for line in result.lines:
    result.width = max(result.width, measureText(line, size, bold, family).width)
  result.height = result.lineHeight * float32(result.lines.len)

proc layoutText*(text: string, size: float32, bold: bool,
                 maxWidth: float32 = 0, family: string = ""): TextLayout =
  if text.len <= layoutCacheTextLimit:
    let key = layoutKey(text, size, bold, maxWidth, family)
    if layoutCache.get(key, result):
      return
    result = computeLayout(text, size, bold, maxWidth, family)
    layoutCache.put(key, result)
  else:
    result = computeLayout(text, size, bold, maxWidth, family)

proc ellipsizeText*(text: string, size: float32, bold: bool,
                    family: string, maxWidth: float32): string =
  ## Grapheme-aware single-line truncation using binary search. Returns `text`
  ## unchanged when it fits; otherwise the longest grapheme prefix plus U+2026.
  if maxWidth <= 0:
    return text
  if measureText(text, size, bold, family).width <= maxWidth:
    return text
  const ellipsis = "…"
  let ellWidth = measureText(ellipsis, size, bold, family).width
  if ellWidth >= maxWidth:
    return ellipsis
  let budget = maxWidth - ellWidth
  let bounds = graphemeBoundaries(text)
  var lo = 0
  var hi = bounds.high
  var best = 0
  while lo <= hi:
    let mid = (lo + hi) shr 1
    let w =
      if bounds[mid] == 0: 0.0'f32
      else: measureText(text[0 ..< bounds[mid]], size, bold, family).width
    if w <= budget:
      best = bounds[mid]
      lo = mid + 1
    else:
      hi = mid - 1
  text[0 ..< best] & ellipsis
