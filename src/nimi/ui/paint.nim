## Scene display-list emission and interactive hit-region collection.

import std/[strutils, tables]

import ./[node, paint_controls]
import ../style
import ../text/measure

proc paintSelection*(n: Node, c: Context,
                     engine: Engine): tuple[start, finish: int] =
  result = selectionRange(engine, n.key, n.text.len)
  if result.start >= result.finish:
    return
  let theme = effectiveTheme(engine)
  let selColor = theme.colors[ptSelected]
  if n.multiline:
    let viewport = n.inputViewport()
    let viewTop = n.y + topPad(n)
    let viewBottom = n.y + viewport.height - bottomPad(n)
    let off = if c.engine != nil: c.engine.scrollOffsets.getOrDefault(n.key, 0)
              else: 0.0'f32
    var ly = viewTop - off
    for i, line in n.lines:
      if ly + n.lineHeight < viewTop:
        ly += n.lineHeight
        continue
      if ly >= viewBottom:
        break
      let lineStart = lineOffset(n.lineStarts, i)
      let lineFinish = lineStart + line.len
      let a = max(result.start, lineStart)
      let b = min(result.finish, lineFinish)
      if a < b:
        let left = a - lineStart
        let right = b - lineStart
        let x1 = n.x + leftPad(n) + n.gutterW - n.scrollX +
          measureText(line[0 ..< min(left, line.len)], n.fontSize, false,
                      n.family).width
        let x2 = n.x + leftPad(n) + n.gutterW - n.scrollX +
          measureText(line[0 ..< min(right, line.len)], n.fontSize, false,
                      n.family).width
        c.scene.rect(Rect(x: x1, y: ly, w: max(1.0'f32, x2 - x1),
                          h: n.lineHeight), selColor)
      ly += n.lineHeight
  else:
    let shown = if n.secret: maskSecretText(n.text) else: n.text
    let sStart = min(result.start, shown.len)
    let sEnd = min(result.finish, shown.len)
    let x1 = n.x + leftPad(n) - n.scrollX +
      measureText(shown[0 ..< sStart], n.fontSize, false, n.family).width
    let x2 = n.x + leftPad(n) - n.scrollX +
      measureText(shown[0 ..< sEnd], n.fontSize, false, n.family).width
    c.scene.rect(Rect(x: x1, y: n.y + 4, w: max(1.0'f32, x2 - x1),
                      h: max(1.0'f32, n.h - 8)), selColor)

proc paintFocus*(n: Node, c: Context, radius: float32 = RadiusControl) =
  paintFocusRing(n, c, radius)

proc paintInputLine*(n: Node, c: Context, line: string, x, y: float32,
                     lineStart, markedStart, markedLen: int) =
  let theme = effectiveTheme(c.engine)
  let textCol = if n.disabled: theme.colors[ptDisabledFg]
                elif n.hasExplicitColor: n.color
                else: theme.colors[ptText]
  let compCol = theme.colors[ptAccent]
  let lineFinish = lineStart + line.len
  let markStart = max(lineStart, markedStart)
  let markFinish = min(lineFinish, markedStart + markedLen)
  if markedLen <= 0 or markStart >= markFinish:
    c.scene.text(line, x, y, n.fontSize, textCol, false, n.family)
    return
  let a = markStart - lineStart
  let b = markFinish - lineStart
  var cx = x
  if a > 0:
    let prefix = line[0 ..< a]
    c.scene.text(prefix, cx, y, n.fontSize, textCol, false, n.family)
    cx += measureText(prefix, n.fontSize, false, n.family).width
  let marked = line[a ..< b]
  c.scene.text(marked, cx, y, n.fontSize, compCol, false, n.family)
  let markedWidth = measureText(marked, n.fontSize, false, n.family).width
  let underlineY =
    y + (if n.multiline: max(1.0'f32, n.lineHeight - 2)
         else: n.fontSize + 2)
  c.scene.rect(Rect(x: cx, y: underlineY, w: markedWidth, h: 1), compCol)
  cx += markedWidth
  if b < line.len:
    c.scene.text(line[b .. ^1], cx, y, n.fontSize, textCol, false, n.family)

proc paintContainerBox*(n: Node, c: Context) =
  let theme = effectiveTheme(c.engine)
  var bg = n.bg
  var isPressed = false
  if c.engine != nil:
    if n.selected:
      if (c.engine.pressedKey == n.key or c.engine.hoveredKey == n.key) and n.key.len > 0:
        bg = theme.colors[ptSelectedHover]
        isPressed = c.engine.pressedKey == n.key
      else:
        bg = theme.colors[ptSelected]
    elif n.pressedBg.a > 0 and c.engine.pressedKey == n.key:
      bg = n.pressedBg
    elif n.hoverBg.a > 0 and
        (c.engine.hoveredKey == n.key or c.pointerIn(n.key)):
      bg = n.hoverBg
  let box = Rect(x: n.x, y: n.y, w: n.w, h: n.h)
  if bg.a > 0:
    c.scene.rect(box, bg, n.radius)
  if n.borderWidth > 0 and n.borderColor.a > 0:
    if n.radius > 0:
      c.scene.paintInnerBorder(box, n.borderColor, n.borderWidth, n.radius)
    else:
      let bw = n.borderWidth
      c.scene.rect(Rect(x: n.x, y: n.y, w: n.w, h: bw), n.borderColor)
      c.scene.rect(Rect(x: n.x, y: n.y + n.h - bw, w: n.w, h: bw), n.borderColor)
      c.scene.rect(Rect(x: n.x, y: n.y, w: bw, h: n.h), n.borderColor)
      c.scene.rect(Rect(x: n.x + n.w - bw, y: n.y, w: bw, h: n.h), n.borderColor)
  if n.selected and isPressed:
    c.scene.paintInnerBorder(box, theme.colors[ptAccent], 1.0'f32, n.radius)

proc placeholderPaintColor(n: Node, c: Context): Color =
  if n.placeholderColor.a > 0: n.placeholderColor
  else: effectiveTheme(c.engine).colors[ptMuted]

proc textLineX(n: Node, line: string): float32 =
  if n.textAlign == taStart:
    return n.x + leftPad(n)
  let inner = n.w - leftPad(n) - rightPad(n)
  let lineW = measureText(line, n.fontSize, n.bold, n.family).width
  case n.textAlign
  of taStart: n.x + leftPad(n)
  of taCenter: n.x + leftPad(n) + (inner - lineW) / 2
  of taEnd: n.x + leftPad(n) + inner - lineW

proc paintRichText*(n: Node, c: Context) =
  let inner = max(1.0'f32, n.w - leftPad(n) - rightPad(n))
  let innerH = max(1.0'f32, n.h - topPad(n) - bottomPad(n))
  let sample = measureText("Ag", n.fontSize, n.bold, n.family)
  let y = n.y + topPad(n) + (innerH - sample.height) / 2
  c.scene.clip(Rect(x: n.x + leftPad(n), y: n.y + topPad(n),
                    w: inner, h: innerH), n.radius)
  var x = n.x + leftPad(n)
  var remaining = inner
  for run in n.richRuns:
    if remaining <= 0:
      break
    let runBold = run.bold or n.bold
    let m = measureText(run.text, n.fontSize, runBold, n.family)
    var shown = run.text
    var width = m.width
    var truncated = false
    if width > remaining:
      shown = ellipsizeText(run.text, n.fontSize, runBold, n.family, remaining)
      width = measureText(shown, n.fontSize, runBold, n.family).width
      truncated = true
    if run.bg.a > 0 and shown.len > 0:
      c.scene.rect(Rect(x: x, y: y, w: width, h: m.height), run.bg, 2)
    if shown.len > 0:
      c.scene.text(shown, x, y, n.fontSize, run.color, runBold, n.family)
    x += width
    remaining -= width
    if truncated:
      break
  c.scene.restoreClip()

proc paint*(n: Node, c: Context) =
  case n.kind
  of nkText:
    if n.lines.len == 0:
      c.scene.text(n.text, n.x + leftPad(n), n.y + topPad(n),
                   n.fontSize, n.color, n.bold, n.family)
    else:
      var y = n.y + topPad(n)
      for line in n.lines:
        c.scene.text(line, n.textLineX(line), y, n.fontSize, n.color,
                     n.bold, n.family)
        y += n.lineHeight
  of nkRichText:
    paintRichText(n, c)
  of nkButton:
    paintButton(n, c)
  of nkButtonBase:
    n.paintContainerBox(c)
    if n.clipChildren:
      c.scene.clip(Rect(x: n.x, y: n.y, w: n.w, h: n.h), n.radius)
    for ch in n.children:
      paint(ch, c)
    if n.clipChildren:
      c.scene.restoreClip()
    paintFocusRing(n, c, if n.radius > 0: n.radius else: RadiusControl)
  of nkCustom:
    if n.customPaint != nil:
      n.customPaint(c, Rect(x: n.x, y: n.y, w: n.w, h: n.h))
  of nkCheckbox:
    paintCheckbox(n, c)
  of nkRadio:
    paintRadio(n, c)
  of nkSwitch:
    paintSwitch(n, c)
  of nkSlider:
    paintSlider(n, c)
  of nkProgress:
    paintProgress(n, c)
  of nkDivider:
    paintDivider(n, c)
  of nkInput:
    let theme = effectiveTheme(c.engine)
    let focused = c.engine != nil and c.engine.focusedKey == n.key and not n.disabled
    let hovered = c.engine != nil and c.engine.hoveredKey == n.key and not n.disabled
    let r = if n.hasExplicitRadius: n.radius else: RadiusControl
    let fillCol =
      if n.disabled: theme.colors[ptDisabledBg]
      elif n.readOnly: theme.colors[ptCanvas]
      elif n.hasExplicitBg: n.bg
      else: theme.colors[ptSurface]
    let borderCol =
      if n.disabled: theme.colors[ptLine]
      elif n.invalid: theme.colors[ptDangerFg]
      elif focused: theme.colors[ptAccent]
      elif hovered: theme.colors[ptMuted]
      elif n.hasExplicitBorder: n.borderColor
      else: theme.colors[ptOutline]
    let caretCol = if n.hasExplicitColor: n.color else: theme.colors[ptText]
    if not n.plain:
      let box = Rect(x: n.x, y: n.y, w: n.w, h: n.h)
      if not n.disabled and not n.readOnly:
        c.scene.paintControlShadow(box, r, theme)
      c.scene.rect(box, fillCol, r)
      c.scene.paintInnerBorder(box, borderCol, 1.0'f32, r)
    let lp = leftPad(n)
    let tp = topPad(n)
    let bp = bottomPad(n)
    let rp = rightPad(n)
    if n.multiline:
      let viewport = n.inputViewport()
      let viewBottom = n.y + viewport.height - bp
      let off = if c.engine != nil:
        c.engine.scrollOffsets.getOrDefault(n.key, 0)
      else:
        0.0'f32
      c.scene.clip(Rect(x: n.x + 1, y: n.y + 1,
                        w: max(0'f32, n.w - 2), h: max(0'f32, viewport.height - 1)))
      let composing = c.engine != nil and markedActive(c.engine, n.key)
      let info =
        if c.engine != nil: displayTextFor(c.engine, n.key, n.text)
        else: (text: n.text, markedStart: 0, markedLen: 0)
      let gutter = n.gutterW
      var hx = 0.0'f32
      if n.noWrap and c.engine != nil:
        hx = clamp(c.engine.inputOffsets.getOrDefault(n.key), 0'f32, viewport.maxX)
        if c.engine.focusedKey == n.key and c.engine.manuallyScrolledInput != n.key and
            viewport.width > 0 and n.lines.len > 0:
          let pos = displayCaretFor(c.engine, n.key, n.text,
            if c.engine.caretKey == n.key: c.engine.caretPos else: n.text.len)
          let (lineIdx, col) = caretLineCol(n.lines, n.lineStarts, pos)
          if lineIdx < n.lines.len:
            let line = n.lines[lineIdx]
            let prefix = if col > 0: line[0 ..< min(col, line.len)] else: ""
            let caretW = measureText(prefix, n.fontSize, false,
                                     n.family).width
            let visible = max(0'f32, viewport.width - 2)
            if caretW < hx: hx = caretW
            elif caretW > hx + visible: hx = caretW - visible
            hx = clamp(hx, 0'f32, viewport.maxX)
        c.engine.inputOffsets[n.key] = hx
      n.scrollX = hx
      if gutter > 0 and n.bg.a > 0:
        c.scene.rect(Rect(x: n.x + lp, y: n.y + 1,
                          w: gutter, h: max(0'f32, viewport.height - 1)), n.bg)
      let textRect = Rect(x: n.x + lp + gutter, y: n.y + 1,
                          w: viewport.width, h: max(0'f32, viewport.height - 1))
      c.scene.clip(textRect)
      if n.displayText.len == 0:
        c.scene.text(n.placeholder, n.x + lp + gutter, n.y + tp,
                     n.fontSize, placeholderPaintColor(n, c), false, n.family)
      else:
        if c.engine != nil and c.engine.focusedKey == n.key and not composing:
          discard paintSelection(n, c, c.engine)
        for i, line in n.lines:
          let ly = n.y + tp + float32(i) * n.lineHeight - off
          if ly + n.lineHeight < n.y + tp:
            continue
          if ly >= viewBottom:
            break
          paintInputLine(n, c, line, n.x + lp + gutter - hx, ly,
                         lineOffset(n.lineStarts, i),
                         info.markedStart, info.markedLen)
      if c.engine != nil and c.engine.focusedKey == n.key:
        let pos = displayCaretFor(c.engine, n.key, n.text,
          if c.engine.caretKey == n.key: c.engine.caretPos else: n.text.len)
        let (lineIdx, col) = caretLineCol(n.lines, n.lineStarts, pos)
        if lineIdx < n.lines.len:
          let line = n.lines[lineIdx]
          let prefix = if col > 0: line[0 ..< min(col, line.len)] else: ""
          let pw = measureText(prefix, n.fontSize, false, n.family).width
          let cx = n.x + lp + gutter + pw - hx
          let cy = n.y + tp + float32(lineIdx) * n.lineHeight - off
          if cy >= n.y + tp and cy < viewBottom:
            c.scene.rect(Rect(x: cx, y: cy, w: 1.5'f32,
                              h: max(1.0'f32, min(n.lineHeight - 2,
                                                 viewBottom - cy))),
                         caretCol)
      c.scene.restoreClip()
      if gutter > 0:
        let digits = max(2, ($n.lines.len).len)
        for i, _ in n.lines:
          let ly = n.y + tp + float32(i) * n.lineHeight - off
          if ly + n.lineHeight < n.y + tp:
            continue
          if ly >= viewBottom:
            break
          let number = align($(i + 1), digits)
          let metrics = measureText(number, n.fontSize, false, n.family)
          c.scene.text(number, n.x + lp + gutter - 8 - metrics.width, ly,
                       n.fontSize, n.lineNumberColor, false, n.family)
        c.scene.rect(Rect(x: n.x + lp + gutter - 4, y: n.y + tp,
                          w: 1, h: max(0'f32, viewBottom - n.y - tp)),
                     Color(r: n.lineNumberColor.r, g: n.lineNumberColor.g,
                           b: n.lineNumberColor.b, a: 0.2))
      c.scene.restoreClip()
      for horizontal, track in [viewport.vertical, viewport.horizontal]:
        if track.w <= 0 or track.h <= 0: continue
        let extent = if horizontal == 1: viewport.width else: viewport.height
        let maximum = if horizontal == 1: viewport.maxX else: viewport.contentH - extent
        let thumb = inputThumb(track, extent, maximum,
                               if horizontal == 1: hx else: off, horizontal == 1)
        c.scene.rect(thumb, theme.colors[ptOutline], 3)
    else:
      let shown = if n.secret: maskSecretText(n.displayText) else: n.displayText
      c.scene.clip(Rect(x: n.x + 1, y: n.y + 1, w: max(1'f32, n.w - 2), h: max(1'f32, n.h - 2)))
      if c.engine != nil and c.engine.focusedKey == n.key:
        let pos = displayCaretFor(c.engine, n.key, n.text,
          if c.engine.caretKey == n.key: c.engine.caretPos else: n.text.len)
        let prefix = if n.secret: maskSecretText(n.displayText[0 ..< min(pos, n.displayText.len)])
                     else: n.displayText[0 ..< min(pos, n.displayText.len)]
        let caretWidth = measureText(prefix, n.fontSize, false, n.family).width
        let visible = max(1'f32, n.w - lp - rp - 2)
        let maxOffset = max(0'f32, measureText(shown, n.fontSize,
                                               false, n.family).width - visible)
        n.scrollX = min(maxOffset, max(0'f32, c.engine.inputOffsets.getOrDefault(n.key, 0)))
        if caretWidth < n.scrollX: n.scrollX = caretWidth
        elif caretWidth > n.scrollX + visible: n.scrollX = caretWidth - visible
        c.engine.inputOffsets[n.key] = n.scrollX
      let composing = c.engine != nil and markedActive(c.engine, n.key)
      if c.engine != nil and c.engine.focusedKey == n.key and not composing:
        discard paintSelection(n, c, c.engine)
      let m = measureText(shown, n.fontSize, false, n.family)
      if shown.len == 0:
        c.scene.text(n.placeholder, n.x + lp,
                     n.y + (n.h - measureText(n.placeholder, n.fontSize,
                                               false, n.family).height) / 2,
                     n.fontSize, placeholderPaintColor(n, c), false, n.family)
      else:
        let info =
          if n.secret: (text: shown, markedStart: 0, markedLen: 0)
          elif c.engine != nil: displayTextFor(c.engine, n.key, n.text)
          else: (text: n.text, markedStart: 0, markedLen: 0)
        paintInputLine(n, c, shown, n.x + lp - n.scrollX,
                       n.y + (n.h - m.height) / 2, 0,
                       info.markedStart, info.markedLen)
      if focused and not n.readOnly:
        let pos = displayCaretFor(c.engine, n.key, n.text,
          if c.engine.caretKey == n.key: c.engine.caretPos else: n.text.len)
        let prefix =
          if pos > 0:
            if n.secret: maskSecretText(n.displayText[0 ..< min(pos, n.displayText.len)])
            else: n.displayText[0 ..< min(pos, n.displayText.len)]
          else: ""
        let pw = measureText(prefix, n.fontSize, false, n.family).width
        let cx = n.x + lp + pw - n.scrollX
        c.scene.rect(Rect(x: cx, y: n.y + 6, w: 1.5'f32, h: max(1.0'f32, n.h - 12)),
                     caretCol)
      c.scene.restoreClip()
    paintFocusRing(n, c, r)
  of nkImage:
    c.scene.image(n.imagePath, Rect(x: n.x, y: n.y, w: n.w, h: n.h))
  of nkScroll:
    n.paintContainerBox(c)
    c.scene.clip(Rect(x: n.x, y: n.y, w: n.w, h: n.h), n.radius)
    let viewTop = n.y
    let viewBottom = n.y + n.h
    for ch in n.children:
      if ch.y + ch.h <= viewTop or ch.y >= viewBottom:
        continue
      paint(ch, c)
    c.scene.restoreClip()
    paintScrollBar(n, c)
  of nkColumn, nkRow:
    n.paintContainerBox(c)
    if n.clipChildren:
      c.scene.clip(Rect(x: n.x, y: n.y, w: n.w, h: n.h), n.radius)
    for ch in n.children:
      paint(ch, c)
    if n.clipChildren:
      c.scene.restoreClip()

proc collectHits*(n: Node, engine: Engine, clip: Rect, layer: int = 0) =
  var currentClip = clip
  if n.key.len > 0:
    engine.hoverRects[n.key] = Rect(x: n.x, y: n.y, w: n.w, h: n.h)
    engine.hoverLayers[n.key] = layer
    engine.keyLastSeen[n.key] = engine.frameCounter
  if n.kind == nkScroll or n.clipChildren:
    currentClip = intersect(clip, Rect(x: n.x, y: n.y, w: n.w, h: n.h))
  if n.kind == nkScroll:
    engine.scrollRegions.add ScrollRegion(
      key: n.key,
      rect: intersect(clip, Rect(x: n.x, y: n.y, w: n.w, h: n.h)),
      contentH: n.contentH, viewportH: n.h, layer: layer)
  let viewport = if n.kind == nkInput and n.multiline: n.inputViewport()
                 else: InputViewport()
  let interactive = not n.disabled
  let canInvoke = interactive and not n.busy
  if (interactive and (n.onClick != nil or n.onRightClick != nil or n.onDrag != nil or n.kind == nkInput or n.kind == nkButton)) or
      n.blockClicks:
    let resolvedCursor =
      if not interactive or n.busy: csDefault
      elif n.cursor != csDefault: n.cursor
      elif n.kind == nkInput: csText
      elif n.onClick != nil or n.onDrag != nil: csPointer
      else: csDefault
    engine.hits.add Hit(
      rect: Rect(x: n.x, y: n.y, w: n.w, h: n.h),
      key: n.key,
      onClick: (if canInvoke: n.onClick else: nil),
      onRightClick: (if canInvoke: n.onRightClick else: nil),
      onDoubleClick: (if canInvoke: n.onDoubleClick else: nil),
      onActivate: (if canInvoke: n.onActivate else: nil),
      onSpace: (if canInvoke: n.onSpace else: nil),
      onSubmit: (if canInvoke: n.onSubmit else: nil),
      onDrag: (if canInvoke: n.onDrag else: nil),
      input: interactive and n.kind == nkInput,
      readOnly: n.readOnly,
      focusable: interactive and n.focusable,
      tabStop: interactive and n.tabStop,
      blocks: n.blockClicks,
      disabled: n.disabled,
      cursor: resolvedCursor,
      layer: layer,
      text: n.text,
      displayText: n.displayText,
      onText: (if interactive and not n.readOnly: n.onText else: nil),
      multiline: n.multiline,
      noWrap: n.noWrap,
      lineNumbers: n.lineNumbers,
      lines: n.lines,
      lineStarts: n.lineStarts,
      lineHeight: n.lineHeight,
      padX: leftPad(n) + (if n.multiline: n.gutterW else: 0.0'f32),
      padY: topPad(n),
      fontSize: n.fontSize,
      family: n.family,
      scrollX: n.scrollX,
      textViewportW: viewport.width,
      textViewportH: viewport.height - topPad(n) - bottomPad(n),
      maxScrollX: viewport.maxX,
      clip: currentClip)
  if n.kind == nkInput and n.multiline:
    if viewport.contentH > viewport.height:
      engine.scrollRegions.add ScrollRegion(
        key: n.key,
        rect: intersect(currentClip, Rect(x: n.x, y: n.y, w: n.w, h: n.h)),
        contentH: viewport.contentH, viewportH: viewport.height, layer: layer)
    for axis, track in [viewport.vertical, viewport.horizontal]:
      if track.w <= 0 or track.h <= 0: continue
      let horizontal = axis == 1
      let extent = if horizontal: viewport.width else: viewport.height
      let maximum = if horizontal: viewport.maxX else: viewport.contentH - extent
      let offset = if horizontal: n.scrollX else: engine.scrollOffsets.getOrDefault(n.key)
      engine.hits.add Hit(rect: track, layer: layer, clip: currentClip,
        key: (if horizontal: "__textscrollx:" else: "__textscroll:") & n.key,
        scrollbar: InputScrollbar(inputKey: n.key, maximum: maximum, horizontal: horizontal,
          thumb: inputThumb(track, extent, maximum, offset, horizontal)))
  for ch in n.children:
    collectHits(ch, engine, currentClip, layer)
  if n.kind == nkScroll and n.contentH > n.h and n.w > ScrollbarTrackW:
    let track = Rect(x: n.x + n.w - ScrollbarTrackW, y: n.y + 2,
                     w: ScrollbarTrackW, h: max(1.0'f32, n.h - 4))
    let maxOff = max(0.0'f32, n.contentH - n.h)
    let thumbH = max(ScrollbarMinThumb, track.h * n.h / max(n.contentH, 1))
    let travel = max(0.0'f32, track.h - thumbH)
    engine.hits.add Hit(
      rect: track,
      key: "__scroll:" & n.key,
      layer: layer,
      clip: currentClip,
      onDrag: proc(rect: Rect, x, y: float32) =
        let t = if travel > 0: max(0.0'f32, min(1.0'f32,
                      (y - rect.y - thumbH / 2) / travel)) else: 0.0'f32
        engine.scrollOffsets[n.key] = t * maxOff
        inc engine.scrollEpoch
        engine.notifyFrame())
