## UI data model, IME composition offset mapping, and box/scrollbar geometry.

import std/[strutils, tables]

import ../keys
import ../platform/contract
import ../scene/scene
import ../style
import ../text/measure

export scene, contract.MouseButton, contract.CursorShape

type
  AlignItem* = enum
    aiAuto, aiStart, aiCenter, aiEnd, aiStretch
  Justify* = enum
    jcStart, jcCenter, jcEnd, jcSpaceBetween
  TextAlign* = enum
    taStart, taCenter, taEnd

  NodeKind* = enum
    nkColumn
    nkRow
    nkText
    nkButton
    nkButtonBase
    nkCheckbox
    nkRadio
    nkSwitch
    nkSlider
    nkProgress
    nkDivider
    nkInput
    nkScroll
    nkImage
    nkCustom
    nkRichText

  TextRun* = object
    text*: string
    color*: Color
    bg*: Color
    bold*: bool

  InputViewport* = object
    width*, height*, maxX*, contentH*: float32
    horizontal*, vertical*: Rect

  InputScrollbar* = object
    inputKey*: string
    thumb*: Rect
    maximum*: float32
    horizontal*: bool

  InputScrollbarDrag* = object
    scrollbar*: InputScrollbar
    trackStart*, travel*, grab*: float32

  EditSnapshot* = object
    text*: string
    caret*: int
    anchor*: int

  ScrollRegion* = object
    key*: string
    rect*: Rect
    contentH*: float32
    viewportH*: float32
    layer*: int

  Node* = ref object
    kind*: NodeKind
    key*: string
    text*: string
    fontSize*: float32
    bold*: bool
    color*: Color
    bg*: Color
    radius*: float32
    padX*, padY*, gap*: float32
    padL*, padT*, padR*, padB*: float32   # additive to padX/padY
    marginL*, marginT*, marginR*, marginB*: float32
    minW*, minH*, maxW*, maxH*: float32  # <= 0 means unset
    measuredAvailW*, measuredAvailH*: float32
    hasMeasured*: bool
    grow*, basis*: float32
    basisSet*: bool
    alignItems*: AlignItem
    justify*: Justify
    alignSelf*: AlignItem
    alignItemsSet*, justifySet*: bool
    clipChildren*: bool
    borderWidth*: float32
    borderColor*: Color
    hoverBg*, pressedBg*: Color
    accent*: Color
    plain*: bool
    focusable*, tabStop*, blockClicks*: bool
    modalOverlay*: bool
    fill*: bool
    fillW*, fillH*: bool
    center*: bool
    wrap*: bool
    lines*: seq[string]
    lineStarts*: seq[int]
    lineHeight*: float32
    fixedW*, fixedH*: float32
    virtualList*: bool
    itemCount*, firstItem*: int
    itemHeight*: float32
    contentH*: float32
    scrollY*, scrollX*: float32
    imagePath*: string
    displayText*: string
    children*: seq[Node]
    onClick*: proc() {.closure.}
    onRightClick*: proc(x, y: float32) {.closure.}
    onDoubleClick*: proc() {.closure.}
    onActivate*: proc() {.closure.}
    onSpace*: proc() {.closure.}
    onSubmit*: proc() {.closure.}
    onDrag*: proc(rect: Rect, x, y: float32) {.closure.}
    onText*: proc(text: string) {.closure.}
    customPaint*: proc(c: Context, r: Rect) {.closure.}
    richRuns*: seq[TextRun]
    placeholder*: string
    placeholderColor*: Color
    multiline*: bool
    noWrap*: bool
    lineNumbers*: bool
    lineNumberColor*: Color
    gutterW*: float32
    textWidth*: float32
    singleLine*: bool
    textAlign*: TextAlign
    family*: string
    checked*: bool
    mixed*: bool
    disabled*: bool
    secret*: bool
    selected*: bool
    invalid*: bool
    readOnly*: bool
    busy*: bool
    iconOnly*: bool
    indeterminate*: bool
    buttonVariant*: ButtonVariant
    badgeTone*: BadgeTone
    controlHeight*: float32
    textRole*: TextRole
    hasTextRole*: bool
    hasExplicitBg*: bool
    hasExplicitColor*: bool
    hasExplicitBorder*: bool
    hasExplicitRadius*: bool
    cursor*: CursorShape
    value*, minValue*, maxValue*: float32
    boxSize*: float32
    x*, y*, w*, h*: float32
    prefW*, prefH*: float32

  Hit* = object
    rect*: Rect
    key*: string
    onClick*: proc() {.closure.}
    onRightClick*: proc(x, y: float32) {.closure.}
    onDoubleClick*: proc() {.closure.}
    onActivate*: proc() {.closure.}
    onSpace*: proc() {.closure.}
    onSubmit*: proc() {.closure.}
    onDrag*: proc(rect: Rect, x, y: float32) {.closure.}
    input*: bool
    readOnly*: bool
    focusable*, tabStop*, blocks*, disabled*: bool
    cursor*: CursorShape
    layer*: int
    text*: string
    displayText*: string
    onText*: proc(text: string) {.closure.}
    multiline*: bool
    noWrap*: bool
    lineNumbers*: bool
    lines*: seq[string]
    lineStarts*: seq[int]
    lineHeight*: float32
    padX*, padY*, fontSize*: float32
    family*: string
    clip*: Rect
    scrollX*: float32
    textViewportW*, textViewportH*, maxScrollX*: float32
    scrollbar*: InputScrollbar

  Engine* = ref object
    inputOffsets*: Table[string, float32]
    scrollOffsets*: Table[string, float32]
    scrollEpoch*: uint64
    scrollRegions*: seq[ScrollRegion]
    frameCounter*: uint64
    keyLastSeen*: Table[string, uint64]
    lastMouseX*, lastMouseY*: float32
    hoveredKey*: string
    hoverRects*: Table[string, Rect]
    hoverLayers*: Table[string, int]
    pressedKey*: string
    pressedDrag*: proc(rect: Rect, x, y: float32) {.closure.}
    scrollbarDrag*: InputScrollbarDrag
    pressedRect*: Rect
    focusedKey*: string
    focusVisible*: bool
    focusRequest*: string
    focusSelectAll*: bool
    caretKey*: string
    caretPos*: int
    selectionAnchor*: int
    selectingInput*: string
    manuallyScrolledInput*: string
    clipboardRead*: proc(): string {.closure.}
    clipboardWrite*: proc(text: string) {.closure.}
    undoStacks*: Table[string, seq[EditSnapshot]]
    redoStacks*: Table[string, seq[EditSnapshot]]
    markedText*: string
    markedKey*: string
    markedStart*: int
    markedEnd*: int
    markedSelectedStart*: int
    markedSelectedLen*: int
    pendingKeys*: seq[string]
    pendingKeyUps*: seq[string]
    pendingShortcuts*: seq[tuple[key: string, modifiers: uint32]]
    shortcuts*: Table[string, proc() {.closure.}]
    topModalLayer*: int
    hits*: seq[Hit]
    lastRoot*: Node
    lastOverlays*: seq[Node]
    requestFrame*: proc() {.closure.}
    setCursor*: proc(cursor: CursorShape) {.closure.}
    activeCursor*: CursorShape
    theme*: Theme
    themeSet*: bool
    density*: Density
    textScale*: float32
    windowFocused*: bool
    windowFocusSet*: bool
    reducedMotion*: bool

  Context* = ref object
    width*, height*: float32
    scene*: Scene
    engine*: Engine
    parent*, root*: Node
    overlays*: seq[Node]

const
  inputScrollbarSize* = 8.0'f32
  inputScrollbarInset* = 2.0'f32

let
  defaultText* = hexColor("#191B23")
  defaultButton* = hexColor("#4556CE")

proc effectiveTheme*(engine: Engine): Theme {.inline.} =
  if engine != nil and engine.themeSet: engine.theme
  else: lightTheme()

proc effectiveMetrics*(engine: Engine): UiMetrics {.inline.} =
  if engine != nil:
    computeMetrics(engine.density,
                   if engine.textScale > 0: engine.textScale else: 1.0'f32)
  else:
    defaultMetrics()

proc isWindowFocused*(engine: Engine): bool {.inline.} =
  if engine == nil or not engine.windowFocusSet: true
  else: engine.windowFocused

proc setTheme*(engine: Engine, theme: Theme) =
  if engine == nil: return
  engine.theme = theme
  engine.themeSet = true
  if engine.requestFrame != nil: (engine.requestFrame)()

proc setDensity*(engine: Engine, density: Density) =
  if engine == nil: return
  engine.density = density
  if engine.requestFrame != nil: (engine.requestFrame)()

proc setTextScale*(engine: Engine, scale: float32) =
  if engine == nil: return
  engine.textScale = sanitizeTextScale(scale)
  if engine.requestFrame != nil: (engine.requestFrame)()

proc setWindowFocused*(engine: Engine, focused: bool) =
  if engine == nil: return
  engine.windowFocused = focused
  engine.windowFocusSet = true
  if engine.requestFrame != nil: (engine.requestFrame)()

proc setReducedMotion*(engine: Engine, on: bool) =
  if engine == nil: return
  engine.reducedMotion = on
  if engine.requestFrame != nil: (engine.requestFrame)()

proc initContext*(width, height: float32, engine: Engine): Context =
  Context(
    width: width,
    height: height,
    engine: engine,
    scene: Scene(width: width, height: height,
                 clear: effectiveTheme(engine).colors[ptCanvas]))

proc addNode*(c: Context, n: Node): Node =
  if c.parent != nil:
    c.parent.children.add n
  else:
    c.root = n
  result = n

proc notifyFrame*(engine: Engine) =
  if engine != nil and engine.requestFrame != nil:
    (engine.requestFrame)()

proc manualScrollX*(engine: Engine, key: string, offset: float32) =
  engine.manuallyScrolledInput = key
  engine.inputOffsets[key] = offset

# --- IME composition mapping ----------------------------------------------

proc markedActive*(engine: Engine, key: string): bool =
  engine != nil and engine.markedText.len > 0 and engine.markedKey == key

proc markedDocRange*(engine: Engine, text: string): tuple[start, finish: int] =
  let start = max(0, min(engine.markedStart, text.len))
  result = (start, max(start, min(engine.markedEnd, text.len)))

proc displayTextFor*(engine: Engine, key, text: string):
                     tuple[text: string, markedStart, markedLen: int] =
  if not markedActive(engine, key):
    return (text, 0, 0)
  let (start, finish) = markedDocRange(engine, text)
  result.text = text[0 ..< start] & engine.markedText & text[finish .. ^1]
  result.markedStart = start
  result.markedLen = engine.markedText.len

proc displayCaretFor*(engine: Engine, key, text: string, docCaret: int): int =
  let caret = max(0, min(docCaret, text.len))
  if not markedActive(engine, key):
    return caret
  let (start, finish) = markedDocRange(engine, text)
  if caret <= start: caret
  elif caret >= finish: caret - (finish - start) + engine.markedText.len
  else: start + engine.markedText.len

proc displayByteToDoc*(engine: Engine, key, text: string,
                       displayOffset: int): int =
  let offset = max(0, min(displayOffset, text.len + engine.markedText.len))
  if not markedActive(engine, key):
    return max(0, min(offset, text.len))
  let (start, finish) = markedDocRange(engine, text)
  if offset <= start: offset
  elif offset >= start + engine.markedText.len:
    min(text.len, finish + (offset - start - engine.markedText.len))
  else:
    start

proc clearComposition*(engine: Engine) =
  engine.markedText.setLen(0)
  engine.markedKey = ""
  engine.markedSelectedStart = 0
  engine.markedSelectedLen = 0

proc cancelInput*(engine: Engine, composition: bool = true) =
  engine.pressedKey = ""
  engine.pressedDrag = nil
  engine.scrollbarDrag = InputScrollbarDrag()
  engine.selectingInput = ""
  if composition: engine.clearComposition()
  engine.notifyFrame()

proc shortcutKey*(key: string, modifiers: uint32): string =
  let mask = modifiers and (KeyShortcut or KeyShift or KeyAlt)
  key.toLowerAscii & "\x00" & $mask

proc pointerIn*(c: Context, key: string): bool =
  if c.engine == nil or key.len == 0:
    return false
  if c.engine.hoverLayers.getOrDefault(key, 0) < c.engine.topModalLayer:
    return false
  let r = c.engine.hoverRects.getOrDefault(key)
  if r.w <= 0 or r.h <= 0:
    return false
  c.engine.lastMouseX >= r.x and c.engine.lastMouseX < r.x + r.w and
    c.engine.lastMouseY >= r.y and c.engine.lastMouseY < r.y + r.h

# --- shared box & text geometry helpers ------------------------------------

proc leftPad*(n: Node): float32 {.inline.} = n.padX + n.padL
proc rightPad*(n: Node): float32 {.inline.} = n.padX + n.padR
proc topPad*(n: Node): float32 {.inline.} = n.padY + n.padT
proc bottomPad*(n: Node): float32 {.inline.} = n.padY + n.padB
proc innerW*(n: Node): float32 {.inline.} = n.w - leftPad(n) - rightPad(n)
proc innerH*(n: Node): float32 {.inline.} = n.h - topPad(n) - bottomPad(n)

proc applySizeLimits*(n: Node) =
  if n.minW > 0: n.w = max(n.w, n.minW)
  if n.maxW > 0: n.w = min(n.w, n.maxW)
  if n.minH > 0: n.h = max(n.h, n.minH)
  if n.maxH > 0: n.h = min(n.h, n.maxH)

proc inputGutter*(n: Node): float32 =
  if not n.lineNumbers:
    return 0
  let count = max(1, n.lines.len)
  let digits = max(2, ($count).len)
  let sample = repeat('0', digits)
  measureText(sample, n.fontSize, false, n.family).width + 10

proc layoutInput*(n: Node) =
  var wrapWidth =
    if n.noWrap: 0.0'f32
    else: max(1.0'f32, innerW(n) - n.gutterW)
  var layout = layoutText(n.displayText, n.fontSize, false, wrapWidth,
                          n.family)
  n.lines = layout.lines
  n.lineStarts = layout.lineStarts
  n.lineHeight = layout.lineHeight
  let gutter = n.inputGutter()
  n.gutterW = gutter
  if gutter > 0 and not n.noWrap:
    wrapWidth = max(1.0'f32, innerW(n) - gutter)
    layout = layoutText(n.displayText, n.fontSize, false, wrapWidth,
                        n.family)
    n.lines = layout.lines
    n.lineStarts = layout.lineStarts
    n.lineHeight = layout.lineHeight
  n.textWidth = layout.width

proc inputViewport*(n: Node): InputViewport =
  result.width = max(0'f32, innerW(n) - n.gutterW - 2)
  result.height = n.h
  result.contentH = topPad(n) + bottomPad(n) + n.lineHeight * float32(n.lines.len)
  if n.noWrap and result.width > 0:
    result.maxX = max(0'f32, n.textWidth + 2 - result.width)
    if result.maxX > 0 and n.h > 2 * inputScrollbarSize:
      result.height -= inputScrollbarSize + inputScrollbarInset
      result.horizontal = Rect(x: n.x + leftPad(n) + n.gutterW,
        y: n.y + result.height, w: result.width, h: inputScrollbarSize)
  if result.contentH > result.height and n.w > 12:
    result.vertical = Rect(x: n.x + n.w - 7, y: n.y + 2,
      w: 5, h: max(0'f32, result.height - 4))

proc inputThumb*(track: Rect, viewport, maximum, offset: float32,
                 horizontal: bool): Rect =
  if maximum <= 0'f32 or viewport + maximum <= 0'f32:
    return track
  let length = if horizontal: track.w else: track.h
  let size = min(length, max(18'f32, length * viewport / (viewport + maximum)))
  let position = max(0'f32, min(1'f32, offset / maximum)) * (length - size)
  result = track
  if horizontal:
    result.x += position
    result.w = size
  else:
    result.y += position
    result.h = size

proc caretLineCol*(lines: seq[string], starts: seq[int],
                   pos: int): tuple[line, col: int] =
  let n = min(lines.len, starts.len)
  if n == 0:
    return (0, 0)
  var lo = 0
  var hi = n - 1
  var idx = 0
  while lo <= hi:
    let mid = (lo + hi) shr 1
    if starts[mid] <= pos:
      idx = mid
      lo = mid + 1
    else:
      hi = mid - 1
  (idx, max(0, min(pos - starts[idx], lines[idx].len)))

proc lineOffset*(starts: seq[int], index: int): int =
  if starts.len == 0:
    return 0
  starts[max(0, min(index, starts.high))]

proc clampInt*(value, lo, hi: int): int =
  max(lo, min(value, hi))

proc selectionRange*(engine: Engine, key: string,
                     textLen: int): tuple[start, finish: int] =
  if engine.caretKey == key:
    let a = clampInt(engine.selectionAnchor, 0, textLen)
    let b = clampInt(engine.caretPos, 0, textLen)
    result = (min(a, b), max(a, b))
  else:
    result = (textLen, textLen)

proc intersect*(a, b: Rect): Rect =
  let x = max(a.x, b.x)
  let y = max(a.y, b.y)
  let r = min(a.x + a.w, b.x + b.w)
  let btm = min(a.y + a.h, b.y + b.h)
  if r <= x or btm <= y:
    result = Rect(x: x, y: y, w: 0, h: 0)
  else:
    result = Rect(x: x, y: y, w: r - x, h: btm - y)

proc contains*(r: Rect, x, y: float32): bool =
  x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
