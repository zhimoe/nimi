## Widget constructors, fluent layout/style modifiers, virtual lists, and direct drawing.

import std/[math, tables]

import ../scene/scene
import ../style
import ./node

# --- constructors ----------------------------------------------------------

proc column*(c: Context): Node {.discardable.} =
  addNode(c, Node(kind: nkColumn))

proc row*(c: Context): Node {.discardable.} =
  addNode(c, Node(kind: nkRow))

proc text*(c: Context, text: string, size: float32 = 0,
           color: Color = Color(), bold: bool = false): Node {.discardable.} =
  let theme = effectiveTheme(c.engine)
  let metrics = effectiveMetrics(c.engine)
  let sz = if size > 0: size else: metrics.fonts[trBody].size
  let explicitCol = color.a > 0
  let col = if explicitCol: color else: theme.colors[ptText]
  addNode(c, Node(kind: nkText, text: text, fontSize: sz,
                  color: col, bold: bold, hasExplicitColor: explicitCol))

proc button*(c: Context, label: string, onClick: proc(),
             key: string = "", size: float32 = 0,
             variant: ButtonVariant = bvSecondary): Node {.discardable.} =
  let metrics = effectiveMetrics(c.engine)
  let sz = if size > 0: size else: metrics.fonts[trAction].size
  addNode(c, Node(
    kind: nkButton,
    key: if key.len > 0: key else: label,
    text: label,
    fontSize: sz,
    buttonVariant: variant,
    controlHeight: metrics.controlH,
    radius: RadiusControl,
    padX: metrics.controlPadX, padY: 0,
    focusable: true, tabStop: true,
    onClick: onClick))

proc primaryButton*(c: Context, label: string, onClick: proc(),
                    key: string = "", size: float32 = 0): Node {.discardable.} =
  button(c, label, onClick, key, size, bvPrimary)

proc ghostButton*(c: Context, label: string, onClick: proc(),
                  key: string = "", size: float32 = 0): Node {.discardable.} =
  button(c, label, onClick, key, size, bvGhost)

proc dangerButton*(c: Context, label: string, onClick: proc(),
                   key: string = "", size: float32 = 0): Node {.discardable.} =
  button(c, label, onClick, key, size, bvDanger)

proc linkButton*(c: Context, label: string, onClick: proc(),
                 key: string = "", size: float32 = 0): Node {.discardable.} =
  button(c, label, onClick, key, size, bvLink)

proc iconButton*(c: Context, glyph: string, onClick: proc(),
                 key: string = "", variant: ButtonVariant = bvGhost): Node {.discardable.} =
  let n = button(c, glyph, onClick, key, 0, variant)
  n.iconOnly = true
  n.padX = 0
  n.padY = 0
  n

proc buttonBase*(c: Context, key: string, onClick: proc() {.closure.} = nil): Node {.discardable.} =
  addNode(c, Node(
    kind: nkButtonBase,
    key: key,
    center: true,
    focusable: true, tabStop: true,
    onClick: onClick))

proc spacer*(c: Context, grow: float32 = 1): Node {.discardable.} =
  addNode(c, Node(kind: nkColumn, grow: grow, w: 0, h: 0))

proc custom*(c: Context, key: string, w, h: float32,
             onPaint: proc(c: Context, r: Rect) {.closure.},
             onClick: proc() {.closure.} = nil): Node {.discardable.} =
  addNode(c, Node(
    kind: nkCustom,
    key: key,
    fixedW: w, fixedH: h,
    customPaint: onPaint,
    onClick: onClick,
    focusable: onClick != nil,
    tabStop: false))

proc checkbox*(c: Context, label: string, checked: bool, onToggle: proc(),
               key: string = ""): Node {.discardable.} =
  let theme = effectiveTheme(c.engine)
  let metrics = effectiveMetrics(c.engine)
  addNode(c, Node(
    kind: nkCheckbox,
    key: if key.len > 0: key else: label,
    text: label,
    checked: checked,
    fontSize: metrics.fonts[trControl].size,
    color: theme.colors[ptText],
    boxSize: CheckboxSize,
    controlHeight: metrics.controlH,
    focusable: true, tabStop: true,
    onClick: onToggle))

proc radio*(c: Context, label: string, checked: bool, onSelect: proc(),
            key: string = ""): Node {.discardable.} =
  let theme = effectiveTheme(c.engine)
  let metrics = effectiveMetrics(c.engine)
  addNode(c, Node(
    kind: nkRadio,
    key: if key.len > 0: key else: label,
    text: label,
    checked: checked,
    fontSize: metrics.fonts[trControl].size,
    color: theme.colors[ptText],
    boxSize: RadioSize,
    controlHeight: metrics.controlH,
    focusable: true, tabStop: true,
    onClick: onSelect))

proc switch*(c: Context, on: bool, onToggle: proc(),
             key: string = "", label: string = ""): Node {.discardable.} =
  let theme = effectiveTheme(c.engine)
  let metrics = effectiveMetrics(c.engine)
  addNode(c, Node(
    kind: nkSwitch,
    key: if key.len > 0: key else: "switch",
    text: label,
    checked: on,
    fontSize: metrics.fonts[trControl].size,
    color: theme.colors[ptText],
    boxSize: SwitchTrackH,
    controlHeight: metrics.controlH,
    focusable: true, tabStop: true,
    onClick: onToggle))

proc slider*(c: Context, value: float32, onInput: proc(v: float32),
             minValue: float32 = 0, maxValue: float32 = 1,
             key: string = ""): Node {.discardable.} =
  let metrics = effectiveMetrics(c.engine)
  let lo = minValue
  let hi = maxValue
  let cb = onInput
  addNode(c, Node(
    kind: nkSlider,
    key: if key.len > 0: key else: "slider",
    value: value,
    minValue: lo,
    maxValue: hi,
    controlHeight: metrics.controlH,
    focusable: true, tabStop: true,
    onDrag: proc(rect: Rect, x, y: float32) =
      let halfKnob = SliderKnobSize * 0.5'f32
      let span = max(rect.w - SliderKnobSize, 1.0'f32)
      let t = max(0.0'f32, min(1.0'f32, (x - (rect.x + halfKnob)) / span))
      cb(lo + t * (hi - lo))))

proc progress*(c: Context, value: float32, maxValue: float32 = 1,
               key: string = ""): Node {.discardable.} =
  addNode(c, Node(
    kind: nkProgress,
    key: if key.len > 0: key else: "progress",
    value: value,
    minValue: 0,
    maxValue: maxValue))

proc divider*(c: Context): Node {.discardable.} =
  addNode(c, Node(kind: nkDivider, color: effectiveTheme(c.engine).colors[ptLine]))

proc textInput*(c: Context, value: string, onText: proc(text: string),
                key: string = "", placeholder: string = "",
                size: float32 = 0, family: string = ""): Node {.discardable.} =
  let theme = effectiveTheme(c.engine)
  let metrics = effectiveMetrics(c.engine)
  let sz = if size > 0: size else: metrics.fonts[trControl].size
  let name = if key.len > 0: key else: "input"
  addNode(c, Node(
    kind: nkInput,
    key: name,
    text: value,
    displayText: displayTextFor(c.engine, name, value).text,
    onText: onText,
    placeholder: placeholder,
    fontSize: sz,
    family: family,
    color: theme.colors[ptText],
    bg: theme.colors[ptSurface],
    controlHeight: metrics.controlH,
    radius: RadiusControl,
    padX: metrics.controlPadX, padY: 0,
    focusable: true, tabStop: true))

proc scrollView*(c: Context, key: string, height: float32 = 240): Node {.discardable.} =
  addNode(c, Node(kind: nkScroll, key: key,
                  fixedH: if height > 0: height else: 0))

proc overlay*(c: Context, key: string, modal = true): Node {.discardable.} =
  var n = Node(kind: nkRow, key: key, fill: true, modalOverlay: modal)
  c.overlays.add n
  n

proc image*(c: Context, path: string, width: float32 = 120,
            height: float32 = 120): Node {.discardable.} =
  addNode(c, Node(kind: nkImage, imagePath: path,
                  fixedW: width, fixedH: height))

proc richText*(c: Context, runs: openArray[TextRun], size: float32 = 0,
               family: string = "", bold: bool = false): Node {.discardable.} =
  let metrics = effectiveMetrics(c.engine)
  let sz = if size > 0: size else: metrics.fonts[trBody].size
  addNode(c, Node(
    kind: nkRichText,
    richRuns: @runs,
    fontSize: sz,
    family: family,
    bold: bold))

proc textArea*(c: Context, value: string, onText: proc(text: string),
               key: string = "", placeholder: string = "",
               size: float32 = 0, height: float32 = 0,
               family: string = ""): Node {.discardable.} =
  let theme = effectiveTheme(c.engine)
  let metrics = effectiveMetrics(c.engine)
  let sz = if size > 0: size else: metrics.fonts[trBody].size
  let h = if height > 0: height else: metrics.fonts[trBody].lineHeight * 4.0'f32 + Space8 * 2.0'f32
  let name = if key.len > 0: key else: "textarea"
  addNode(c, Node(
    kind: nkInput,
    key: name,
    text: value,
    displayText: displayTextFor(c.engine, name, value).text,
    onText: onText,
    placeholder: placeholder,
    multiline: true,
    fixedH: h,
    fontSize: sz,
    family: family,
    color: theme.colors[ptText],
    bg: theme.colors[ptSurface],
    controlHeight: metrics.controlH,
    radius: RadiusControl,
    padX: metrics.controlPadX, padY: Space8,
    focusable: true, tabStop: true))

proc badge*(c: Context, label: string, tone: BadgeTone = btNeutral): Node {.discardable.} =
  let theme = effectiveTheme(c.engine)
  let metrics = effectiveMetrics(c.engine)
  let (bgTok, fgTok) = case tone
    of btNeutral: (ptSidebar, ptMuted)
    of btAccent:  (ptSelected, ptAccentFg)
    of btSuccess: (ptSuccessSoft, ptSuccess)
    of btWarning: (ptWarningSoft, ptWarning)
    of btDanger:  (ptDangerSoft, ptDangerFg)
  let box = addNode(c, Node(
    kind: nkRow,
    fixedH: BadgeHeight,
    padX: BadgePadX,
    radius: RadiusBadge,
    center: true,
    bg: theme.colors[bgTok],
    borderWidth: 1.0'f32,
    borderColor: theme.colors[ptLine],
    hasExplicitBg: true,
    hasExplicitBorder: true,
    hasExplicitRadius: true,
  ))
  let prev = c.parent
  c.parent = box
  try:
    discard text(c, label, metrics.fonts[trCaption].size, theme.colors[fgTok])
  finally:
    c.parent = prev
  box

# --- fluent options --------------------------------------------------------

proc fill*(n: Node): Node {.discardable.} = (n.fill = true; n)
proc fillWidth*(n: Node): Node {.discardable.} = (n.fillW = true; n)
proc fillHeight*(n: Node): Node {.discardable.} = (n.fillH = true; n)
proc center*(n: Node): Node {.discardable.} = (n.center = true; n)
proc gap*(n: Node, px: float32): Node {.discardable.} = (n.gap = px; n)
proc padding*(n: Node, x, y: float32): Node {.discardable.} = (n.padX = x; n.padY = y; n)
proc width*(n: Node, px: float32): Node {.discardable.} = (n.fixedW = px; n)
proc height*(n: Node, px: float32): Node {.discardable.} = (n.fixedH = px; n)
proc fontSize*(n: Node, size: float32): Node {.discardable.} = (n.fontSize = size; n)
proc bold*(n: Node): Node {.discardable.} = (n.bold = true; n)
proc wrap*(n: Node): Node {.discardable.} = (n.wrap = true; n)
proc color*(n: Node, c: Color): Node {.discardable.} =
  n.color = c; n.hasExplicitColor = true; n
proc background*(n: Node, c: Color): Node {.discardable.} =
  n.bg = c; n.hasExplicitBg = true; n
proc radius*(n: Node, px: float32): Node {.discardable.} =
  n.radius = px; n.hasExplicitRadius = true; n
proc key*(n: Node, k: string): Node {.discardable.} = (n.key = k; n)
proc border*(n: Node, width: float32, color: Color): Node {.discardable.} =
  n.borderWidth = width; n.borderColor = color; n.hasExplicitBorder = true; n
proc variant*(n: Node, v: ButtonVariant): Node {.discardable.} = (n.buttonVariant = v; n)
proc invalid*(n: Node, on = true): Node {.discardable.} = (n.invalid = on; n)
proc readOnly*(n: Node, on = true): Node {.discardable.} = (n.readOnly = on; n)
proc busy*(n: Node, on = true): Node {.discardable.} = (n.busy = on; n)
proc selected*(n: Node, on = true): Node {.discardable.} = (n.selected = on; n)
proc mixed*(n: Node, on = true): Node {.discardable.} = (n.mixed = on; n)
proc secret*(n: Node, on = true): Node {.discardable.} = (n.secret = on; n)
proc indeterminate*(n: Node, on = true): Node {.discardable.} = (n.indeterminate = on; n)
proc margin*(n: Node, x, y: float32): Node {.discardable.} =
  n.marginL = x; n.marginR = x; n.marginT = y; n.marginB = y; n
proc margin*(n: Node, l, t, r, b: float32): Node {.discardable.} =
  n.marginL = l; n.marginT = t; n.marginR = r; n.marginB = b; n
proc marginLeft*(n: Node, px: float32): Node {.discardable.} = (n.marginL = px; n)
proc marginRight*(n: Node, px: float32): Node {.discardable.} = (n.marginR = px; n)
proc padding*(n: Node, l, t, r, b: float32): Node {.discardable.} =
  n.padL = l; n.padT = t; n.padR = r; n.padB = b; n
proc paddingLeft*(n: Node, px: float32): Node {.discardable.} = (n.padL = px; n)
proc paddingTop*(n: Node, px: float32): Node {.discardable.} = (n.padT = px; n)
proc paddingRight*(n: Node, px: float32): Node {.discardable.} = (n.padR = px; n)
proc paddingBottom*(n: Node, px: float32): Node {.discardable.} = (n.padB = px; n)
proc grow*(n: Node, factor: float32 = 1): Node {.discardable.} = (n.grow = factor; n)
proc basis*(n: Node, px: float32): Node {.discardable.} = (n.basis = px; n.basisSet = true; n)
proc minWidth*(n: Node, px: float32): Node {.discardable.} = (n.minW = px; n)
proc maxWidth*(n: Node, px: float32): Node {.discardable.} = (n.maxW = px; n)
proc minHeight*(n: Node, px: float32): Node {.discardable.} = (n.minH = px; n)
proc maxHeight*(n: Node, px: float32): Node {.discardable.} = (n.maxH = px; n)
proc alignItems*(n: Node, a: AlignItem): Node {.discardable.} =
  n.alignItems = a; n.alignItemsSet = true; n
proc justifyContent*(n: Node, j: Justify): Node {.discardable.} =
  n.justify = j; n.justifySet = true; n
proc alignSelf*(n: Node, a: AlignItem): Node {.discardable.} = (n.alignSelf = a; n)
proc clipChildren*(n: Node): Node {.discardable.} = (n.clipChildren = true; n)
proc whenClicked*(n: Node, fn: proc() {.closure.}): Node {.discardable.} = (n.onClick = fn; n)
proc whenRightClicked*(n: Node, fn: proc(x, y: float32) {.closure.}): Node {.discardable.} =
  (n.onRightClick = fn; n)
proc whenDoubleClicked*(n: Node, fn: proc() {.closure.}): Node {.discardable.} = (n.onDoubleClick = fn; n)
proc disabled*(n: Node, on = true): Node {.discardable.} = (n.disabled = on; n)
proc cursor*(n: Node, shape: CursorShape): Node {.discardable.} = (n.cursor = shape; n)
proc whenActivated*(n: Node, fn: proc() {.closure.}): Node {.discardable.} = (n.onActivate = fn; n)
proc whenSpacePressed*(n: Node, fn: proc() {.closure.}): Node {.discardable.} = (n.onSpace = fn; n)
proc whenSubmitted*(n: Node, fn: proc() {.closure.}): Node {.discardable.} = (n.onSubmit = fn; n)
proc hoverBg*(n: Node, c: Color): Node {.discardable.} = (n.hoverBg = c; n)
proc accent*(n: Node, c: Color): Node {.discardable.} = (n.accent = c; n)
proc plain*(n: Node): Node {.discardable.} = (n.plain = true; n)
proc placeholderColor*(n: Node, c: Color): Node {.discardable.} = (n.placeholderColor = c; n)
proc pressedBg*(n: Node, c: Color): Node {.discardable.} = (n.pressedBg = c; n)
proc focusable*(n: Node, on = true): Node {.discardable.} = (n.focusable = on; n)
proc tabStop*(n: Node, on = true): Node {.discardable.} = (n.tabStop = on; n)
proc blockClicks*(n: Node): Node {.discardable.} = (n.blockClicks = true; n)
proc mono*(n: Node): Node {.discardable.} = (n.family = "mono"; n)
proc family*(n: Node, face: string): Node {.discardable.} = (n.family = face; n)
proc textAlign*(n: Node, align: TextAlign): Node {.discardable.} = (n.textAlign = align; n)
proc singleLine*(n: Node): Node {.discardable.} = (n.singleLine = true; n)
proc noWrap*(n: Node): Node {.discardable.} = (n.noWrap = true; n)
proc lineNumbers*(n: Node, color: Color): Node {.discardable.} =
  n.lineNumbers = true; n.lineNumberColor = color; n

proc children*(n: Node, c: Context, body: proc()) =
  let prev = c.parent
  c.parent = n
  try:
    body()
  finally:
    c.parent = prev

proc registerShortcut*(c: Context, key: string, modifiers: uint32,
                       fn: proc() {.closure.}) =
  if c.engine != nil:
    c.engine.shortcuts[shortcutKey(key, modifiers)] = fn

proc requestFocus*(c: Context, key: string, selectAll = false) =
  if c.engine == nil:
    return
  c.engine.focusRequest = key
  c.engine.focusSelectAll = selectAll
  c.engine.notifyFrame()

proc revealListRow*(engine: Engine, key: string, index, count: int,
                    rowHeight, viewportHeight: float32) =
  if engine == nil or index < 0 or index >= count or rowHeight <= 0 or
      viewportHeight <= 0: return
  if classify(rowHeight) in {fcNan, fcInf, fcNegInf} or
      classify(viewportHeight) in {fcNan, fcInf, fcNegInf}: return
  let top = float32(index) * rowHeight
  let bottom = top + rowHeight
  let current = engine.scrollOffsets.getOrDefault(key, 0)
  var offset = current
  if top < current: offset = top
  elif bottom > current + viewportHeight: offset = bottom - viewportHeight
  engine.scrollOffsets[key] = clamp(offset, 0'f32,
    max(0'f32, float32(count) * rowHeight - viewportHeight))
  inc engine.scrollEpoch
  engine.notifyFrame()

proc virtualList*(c: Context, key: string, count: int, rowHeight, viewportHeight: float32,
                  buildRow: proc(c: Context, index: int), overscan: int = 2): Node {.discardable.} =
  if count < 0 or rowHeight <= 0 or viewportHeight <= 0 or
      classify(rowHeight) in {fcNan, fcInf, fcNegInf} or
      classify(viewportHeight) in {fcNan, fcInf, fcNegInf}:
    raise newException(ValueError, "Invalid virtual list dimensions")
  let extent = float32(count) * rowHeight
  if classify(extent) in {fcInf, fcNan}:
    raise newException(ValueError, "Virtual list extent overflow")
  var offset = 0'f32
  if c.engine != nil:
    offset = clamp(c.engine.scrollOffsets.getOrDefault(key, 0),
                   0'f32, max(0'f32, extent - viewportHeight))
    c.engine.scrollOffsets[key] = offset
  let extra = clamp(overscan, 0, 100)
  let first = max(0, int(floor(offset / rowHeight)) - extra)
  let last = min(count, int(ceil((offset + viewportHeight) / rowHeight)) + extra)
  result = scrollView(c, key, viewportHeight)
  result.virtualList = true
  result.itemCount = count
  result.firstItem = first
  result.itemHeight = rowHeight
  let previous = c.parent
  c.parent = result
  defer: c.parent = previous
  for index in first ..< last:
    let row = column(c).fill().height(rowHeight)
    c.parent = row
    try: buildRow(c, index)
    finally: c.parent = result

# --- direct painting (custom views) ---------------------------------------

proc drawRect*(c: Context, x, y, w, h: float32, color: Color,
               radius: float32 = 0) =
  c.scene.rect(Rect(x: x, y: y, w: w, h: h), color, radius)

proc drawText*(c: Context, text: string, x, y: float32, size: float32,
               color: Color, bold: bool = false) =
  c.scene.text(text, x, y, size, color, bold)
