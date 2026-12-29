## Retained UI element modifiers and core widget constructors.
## All reactive effect closures capture `{.cursor.}` references to `RetainedTree`
## so `--mm:atomicArc` never forms strong tree <-> effect cycles.

import std/tables

import ../reactive
import ../scene/scene
import ../style
import ./[node, retained_arena]

# --- Element methods (generic to preserve exact subtype!) ------------------

proc style*[T: Element](el: T, attrs: varargs[StyleAttr]): T {.discardable.} =
  if not el.isValid():
    return el
  var st = el.tree.styles.get(el.tree.nodes[int(el.id)].appStyle)
  applyAttrs(st, attrs)
  el.tree.nodes[int(el.id)].appStyle = el.tree.styles.intern(st)
  el.tree.syncStyleToLive(el.id)
  el.tree.markDirty(el.id, dfSelfLayout or dfSelfPaint or dfSelfStyle)
  el

proc style*[T: Element](el: T, dynFn: proc(): StyleAttr {.closure.}): T {.discardable.} =
  if not el.isValid():
    return el
  let tree {.cursor.} = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let a = dynFn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      var st: ResolvedStyle
      applyAttr(st, a)
      tree.nodes[int(id)].appStyle = tree.styles.intern(st)
      tree.syncStyleToLive(id)
      tree.markDirty(id, dfSelfLayout or dfSelfPaint or dfSelfStyle)
  , label = "style.dynamic")
  el

proc key*[T: Element](el: T, k: string): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].key = k
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc onClick*[T: Element](el: T, fn: proc() {.closure.}): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].onClick = fn
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc onRightClick*[T: Element](el: T, fn: proc(x, y: float32) {.closure.}): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].onRightClick = fn
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc onDoubleClick*[T: Element](el: T, fn: proc() {.closure.}): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].onDoubleClick = fn
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc onSubmit*[T: Element](el: T, fn: proc() {.closure.}): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].onSubmit = fn
    el.tree.markDirty(el.id, dfSelfHits)
  el

proc disabled*[T: Element](el: T, on: bool): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].disabled = on
    if on: incl(el.tree.nodes[int(el.id)].activeStates, ssDisabled)
    else: excl(el.tree.nodes[int(el.id)].activeStates, ssDisabled)
    el.tree.syncStyleToLive(el.id)
    el.tree.markDirty(el.id, dfSelfPaint or dfSelfHits)
  el

proc disabled*[T: Element](el: T, fn: proc(): bool {.closure.}): T {.discardable.} =
  if not el.isValid():
    return el
  let tree {.cursor.} = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let on = fn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.disabled != on:
        live.disabled = on
        if on: incl(tree.nodes[int(id)].activeStates, ssDisabled)
        else: excl(tree.nodes[int(id)].activeStates, ssDisabled)
        tree.syncStyleToLive(id)
        tree.markDirty(id, dfSelfPaint or dfSelfHits)
  , label = "disabled")
  el

proc disabled*[T: Element](el: T, sig: Signal[bool]): T {.discardable.} =
  el.disabled(proc(): bool = sig.get())

proc placeholder*(el: TextInputElement, text: string): TextInputElement {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].placeholder = text
    el.tree.markDirty(el.id, dfSelfPaint)
  el

proc focus*(el: Element, selectAll = false) =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    let k = el.tree.liveNodes[int(el.id)].key
    if k.len > 0 and el.tree.engine != nil:
      el.tree.engine.focusRequest = k
      el.tree.engine.focusSelectAll = selectAll
      el.tree.sceneDirty = true

proc children*[T: Element](el: T, body: proc()): T {.discardable.} =
  if not el.isValid():
    return el
  el.tree.parentStack.add el.id
  try:
    body()
  finally:
    discard el.tree.parentStack.pop()
  el

# --- Retained constructors (no `c: Context` parameter) ---------------------

proc box*(): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "box() must be called inside a retained uiView"
  let live = Node(kind: nkColumn)
  let id = t.allocNode(rkBox, live)
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc column*(): Element {.discardable.} =
  box()

proc row*(): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "row() must be called inside a retained uiView"
  let live = Node(kind: nkRow)
  let id = t.allocNode(rkBox, live)
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc spacer*(growFactor: float32 = 1): Element {.discardable.} =
  box().style(grow(growFactor))

proc divider*(): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "divider() must be called inside a retained uiView"
  let live = Node(kind: nkDivider, color: t.theme.colors[ptLine])
  let id = t.allocNode(rkWidget, live)
  t.setBaseStyle(id, [textColor(ptLine)])
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc text*(value: string, role: TextRole = trBody): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "text() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let spec = m.fonts[role]
  let tok = if role == trCaption: ptMuted else: ptText
  let live = Node(
    kind: nkText,
    text: value,
    fontSize: spec.size,
    bold: spec.bold,
    family: (if spec.mono: "mono" else: ""),
    color: t.theme.colors[tok],
    textRole: role,
    hasTextRole: true,
  )
  let id = t.allocNode(rkText, live)
  t.setBaseStyle(id, [textColor(tok)])
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc text*(fn: proc(): string {.closure.}, role: TextRole = trBody): Element {.discardable.} =
  let el = text("", role)
  let tree {.cursor.} = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let s = fn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.text != s:
        live.text = s
        tree.markDirty(id, dfSelfLayout or dfSelfPaint)
  , label = "text.bind")
  el

proc text*[T](sig: Signal[T], role: TextRole = trBody): Element {.discardable.} =
  text(proc(): string = $sig.get(), role)

proc text*[T](m: Memo[T], role: TextRole = trBody): Element {.discardable.} =
  text(proc(): string = $m.get(), role)

proc button*(label: string, key: string = "",
             variant: ButtonVariant = bvSecondary): Element {.discardable.} =
  ## Default button variant is `bvSecondary` per `docs/design-system/README.md`.
  let t = currentTree()
  doAssert t != nil, "button() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let spec = m.fonts[trAction]
  let k = if key.len > 0: key else: label
  let live = Node(
    kind: nkButton,
    key: k,
    text: label,
    fontSize: spec.size,
    bold: spec.bold,
    buttonVariant: variant,
    controlHeight: m.controlH,
    textRole: trAction,
    hasTextRole: true,
    radius: RadiusControl,
    padX: m.controlPadX,
    padY: 0,
    focusable: true,
    tabStop: true,
  )
  let id = t.allocNode(rkWidget, live)
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc primaryButton*(label: string, key: string = ""): Element {.discardable.} =
  button(label, key, bvPrimary)

proc checkbox*(checked: Signal[bool], label: string, key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "checkbox() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let spec = m.fonts[trControl]
  let k = if key.len > 0: key else: label
  let live = Node(
    kind: nkCheckbox,
    key: k,
    text: label,
    checked: checked.peek(),
    fontSize: spec.size,
    color: t.theme.colors[ptText],
    boxSize: CheckboxSize,
    controlHeight: m.controlH,
    textRole: trControl,
    hasTextRole: true,
    focusable: true,
    tabStop: true,
    onClick: proc() = checked.set(not checked.peek())
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  let tc {.cursor.} = t
  createEffect(proc() =
    let v = checked.get()
    if int(id) < tc.nodes.len and tc.nodes[int(id)].alive and tc.nodes[int(id)].gen == gen:
      if tc.liveNodes[int(id)] != nil and tc.liveNodes[int(id)].checked != v:
        tc.liveNodes[int(id)].checked = v
        tc.markDirty(id, dfSelfPaint)
  , label = "checkbox.checked")
  Element(tree: t, id: id, gen: gen)

proc switch*(on: Signal[bool], label: string = "", key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "switch() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let spec = m.fonts[trControl]
  let k = if key.len > 0: key elif label.len > 0: label else: t.nextAutoKey("switch")
  let live = Node(
    kind: nkSwitch,
    key: k,
    text: label,
    checked: on.peek(),
    fontSize: spec.size,
    color: t.theme.colors[ptText],
    boxSize: SwitchTrackH,
    controlHeight: m.controlH,
    textRole: trControl,
    hasTextRole: true,
    focusable: true,
    tabStop: true,
    onClick: proc() = on.set(not on.peek())
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  let tc {.cursor.} = t
  createEffect(proc() =
    let v = on.get()
    if int(id) < tc.nodes.len and tc.nodes[int(id)].alive and tc.nodes[int(id)].gen == gen:
      if tc.liveNodes[int(id)] != nil and tc.liveNodes[int(id)].checked != v:
        tc.liveNodes[int(id)].checked = v
        tc.markDirty(id, dfSelfPaint)
  , label = "switch.on")
  Element(tree: t, id: id, gen: gen)

proc slider*(value: Signal[float32], minValue: float32 = 0,
             maxValue: float32 = 1, key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "slider() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let k = if key.len > 0: key else: t.nextAutoKey("slider")
  let lo = minValue
  let hi = maxValue
  let live = Node(
    kind: nkSlider,
    key: k,
    value: value.peek(),
    minValue: lo,
    maxValue: hi,
    controlHeight: m.controlH,
    focusable: true,
    tabStop: true,
    onDrag: proc(rect: Rect, x, y: float32) =
      let halfKnob = SliderKnobSize * 0.5'f32
      let span = max(rect.w - SliderKnobSize, 1.0'f32)
      let frac = max(0.0'f32, min(1.0'f32, (x - (rect.x + halfKnob)) / span))
      value.set(lo + frac * (hi - lo))
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  let tc {.cursor.} = t
  createEffect(proc() =
    let v = value.get()
    if int(id) < tc.nodes.len and tc.nodes[int(id)].alive and tc.nodes[int(id)].gen == gen:
      if tc.liveNodes[int(id)] != nil and tc.liveNodes[int(id)].value != v:
        tc.liveNodes[int(id)].value = v
        tc.markDirty(id, dfSelfPaint)
  , label = "slider.value")
  Element(tree: t, id: id, gen: gen)

proc progress*(value: Signal[float32], maxValue: float32 = 1,
               key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "progress() must be called inside a retained uiView"
  let k = if key.len > 0: key else: t.nextAutoKey("progress")
  let live = Node(
    kind: nkProgress,
    key: k,
    value: value.peek(),
    minValue: 0,
    maxValue: maxValue,
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  let tc {.cursor.} = t
  createEffect(proc() =
    let v = value.get()
    if int(id) < tc.nodes.len and tc.nodes[int(id)].alive and tc.nodes[int(id)].gen == gen:
      if tc.liveNodes[int(id)] != nil and tc.liveNodes[int(id)].value != v:
        tc.liveNodes[int(id)].value = v
        tc.markDirty(id, dfSelfPaint)
  , label = "progress.value")
  Element(tree: t, id: id, gen: gen)

proc textInput*(value: Signal[string], key: string = "",
                placeholder: string = ""): TextInputElement {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "textInput() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let spec = m.fonts[trControl]
  let k = if key.len > 0: key else: t.nextAutoKey("input")
  let live = Node(
    kind: nkInput,
    key: k,
    text: value.peek(),
    displayText: displayTextFor(t.engine, k, value.peek()).text,
    onText: proc(s: string) = value.set(s),
    placeholder: placeholder,
    fontSize: spec.size,
    controlHeight: m.controlH,
    textRole: trControl,
    hasTextRole: true,
    radius: RadiusControl,
    padX: m.controlPadX,
    padY: 0,
    focusable: true,
    tabStop: true,
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  let tc {.cursor.} = t
  createEffect(proc() =
    let s = value.get()
    if int(id) < tc.nodes.len and tc.nodes[int(id)].alive and tc.nodes[int(id)].gen == gen:
      let ln = tc.liveNodes[int(id)]
      if ln != nil:
        let disp = displayTextFor(tc.engine, k, s).text
        if ln.text != s or ln.displayText != disp:
          ln.text = s
          ln.displayText = disp
          tc.markDirty(id, dfSelfLayout or dfSelfPaint or dfSelfHits)
  , label = "textInput.value")
  TextInputElement(tree: t, id: id, gen: gen)

proc textArea*(value: Signal[string], key: string = "",
               placeholder: string = "", height: float32 = 0): TextInputElement {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "textArea() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let spec = m.fonts[trBody]
  let k = if key.len > 0: key else: t.nextAutoKey("textarea")
  # Spec: multiline default 4 lines of body + 8px vertical padding each side.
  let h = if height > 0: height else: spec.lineHeight * 4.0'f32 + Space8 * 2.0'f32
  let live = Node(
    kind: nkInput,
    key: k,
    text: value.peek(),
    displayText: displayTextFor(t.engine, k, value.peek()).text,
    onText: proc(s: string) = value.set(s),
    placeholder: placeholder,
    multiline: true,
    fixedH: h,
    fontSize: spec.size,
    controlHeight: m.controlH,
    textRole: trBody,
    hasTextRole: true,
    radius: RadiusControl,
    padX: m.controlPadX,
    padY: Space8,
    focusable: true,
    tabStop: true,
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.setBaseStyle(id, [height(h)])
  t.attachToCurrentParent(id)
  let tc {.cursor.} = t
  createEffect(proc() =
    let s = value.get()
    if int(id) < tc.nodes.len and tc.nodes[int(id)].alive and tc.nodes[int(id)].gen == gen:
      let ln = tc.liveNodes[int(id)]
      if ln != nil:
        let disp = displayTextFor(tc.engine, k, s).text
        if ln.text != s or ln.displayText != disp:
          ln.text = s
          ln.displayText = disp
          tc.markDirty(id, dfSelfLayout or dfSelfPaint or dfSelfHits)
  , label = "textArea.value")
  TextInputElement(tree: t, id: id, gen: gen)

proc scrollView*(key: string = "", height: float32 = 240): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "scrollView() must be called inside a retained uiView"
  let k = if key.len > 0: key else: t.nextAutoKey("scroll")
  let live = Node(kind: nkScroll, key: k, fixedH: if height > 0: height else: 0)
  let id = t.allocNode(rkWidget, live)
  if height > 0:
    t.setBaseStyle(id, [height(height)])
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc image*(path: string, w: float32 = 120, h: float32 = 120): ImageElement {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "image() must be called inside a retained uiView"
  let live = Node(kind: nkImage, imagePath: path, fixedW: w, fixedH: h)
  let id = t.allocNode(rkWidget, live)
  t.setBaseStyle(id, [width(w), height(h)])
  t.attachToCurrentParent(id)
  ImageElement(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc shortcut*(key: string, modifiers: uint32, fn: proc() {.closure.}) =
  let t = currentTree()
  if t != nil and t.engine != nil:
    let sk = shortcutKey(key, modifiers)
    t.engine.shortcuts[sk] = fn
    let eng {.cursor.} = t.engine
    onCleanup proc() =
      eng.shortcuts.del(sk)
