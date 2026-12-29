## Additional design-system basic controls for retained UI:
## - Button variants (`ghostButton`, `dangerButton`, `linkButton`, `iconButton`)
## - `radio` & typed `radioOption`
## - `searchField` (with reserved clear slot & Escape-to-clear)
## - `progressIndeterminate`
## - `badge` (neutral & semantic tones)
## - Typography role helpers (`title`, `heading`, `caption`, `monoText`)

import ../reactive
import ../style
import ./[node, retained_arena, retained_flow, retained_widgets]

# --- Design-system state modifiers -----------------------------------------

proc busy*[T: Element](el: T, on: bool = true): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].busy = on
    if on: incl(el.tree.nodes[int(el.id)].activeStates, ssBusy)
    else: excl(el.tree.nodes[int(el.id)].activeStates, ssBusy)
    el.tree.markDirty(el.id, dfSelfPaint or dfSelfHits)
  el

proc busy*[T: Element](el: T, fn: proc(): bool {.closure.}): T {.discardable.} =
  if not el.isValid(): return el
  let tree {.cursor.} = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let on = fn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.busy != on:
        live.busy = on
        if on: incl(tree.nodes[int(id)].activeStates, ssBusy)
        else: excl(tree.nodes[int(id)].activeStates, ssBusy)
        tree.markDirty(id, dfSelfPaint or dfSelfHits)
  , label = "busy")
  el

proc busy*[T: Element](el: T, sig: Signal[bool]): T {.discardable.} =
  el.busy(proc(): bool = sig.get())

proc selected*[T: Element](el: T, on: bool = true): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].selected = on
    if on: incl(el.tree.nodes[int(el.id)].activeStates, ssSelected)
    else: excl(el.tree.nodes[int(el.id)].activeStates, ssSelected)
    el.tree.markDirty(el.id, dfSelfPaint)
  el

proc selected*[T: Element](el: T, fn: proc(): bool {.closure.}): T {.discardable.} =
  if not el.isValid(): return el
  let tree {.cursor.} = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let on = fn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.selected != on:
        live.selected = on
        if on: incl(tree.nodes[int(id)].activeStates, ssSelected)
        else: excl(tree.nodes[int(id)].activeStates, ssSelected)
        tree.markDirty(id, dfSelfPaint)
  , label = "selected")
  el

proc invalid*[T: Element](el: T, on: bool = true): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].invalid = on
    if on: incl(el.tree.nodes[int(el.id)].activeStates, ssInvalid)
    else: excl(el.tree.nodes[int(el.id)].activeStates, ssInvalid)
    el.tree.markDirty(el.id, dfSelfPaint)
  el

proc invalid*[T: Element](el: T, fn: proc(): bool {.closure.}): T {.discardable.} =
  if not el.isValid(): return el
  let tree {.cursor.} = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let on = fn()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.invalid != on:
        live.invalid = on
        if on: incl(tree.nodes[int(id)].activeStates, ssInvalid)
        else: excl(tree.nodes[int(id)].activeStates, ssInvalid)
        tree.markDirty(id, dfSelfPaint)
  , label = "invalid")
  el

proc invalid*[T: Element](el: T, sig: Signal[bool]): T {.discardable.} =
  el.invalid(proc(): bool = sig.get())

proc readOnly*[T: Element](el: T, on: bool = true): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].readOnly = on
    if on: incl(el.tree.nodes[int(el.id)].activeStates, ssReadOnly)
    else: excl(el.tree.nodes[int(el.id)].activeStates, ssReadOnly)
    el.tree.markDirty(el.id, dfSelfPaint or dfSelfHits)
  el

proc readOnly*[T: Element](el: T, sig: Signal[bool]): T {.discardable.} =
  if not el.isValid(): return el
  let tree {.cursor.} = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let on = sig.get()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.readOnly != on:
        live.readOnly = on
        if on: incl(tree.nodes[int(id)].activeStates, ssReadOnly)
        else: excl(tree.nodes[int(id)].activeStates, ssReadOnly)
        tree.markDirty(id, dfSelfPaint or dfSelfHits)
  , label = "readOnly")
  el

proc mixed*[T: Element](el: T, on: bool = true): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].mixed = on
    el.tree.markDirty(el.id, dfSelfPaint)
  el

proc mixed*[T: Element](el: T, sig: Signal[bool]): T {.discardable.} =
  if not el.isValid(): return el
  let tree {.cursor.} = el.tree
  let id = el.id
  let gen = el.gen
  createEffect(proc() =
    let on = sig.get()
    if int(id) < tree.nodes.len and tree.nodes[int(id)].alive and tree.nodes[int(id)].gen == gen:
      let live = tree.liveNodes[int(id)]
      if live != nil and live.mixed != on:
        live.mixed = on
        tree.markDirty(id, dfSelfPaint)
  , label = "mixed")
  el

proc variant*[T: Element](el: T, v: ButtonVariant): T {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].buttonVariant = v
    el.tree.markDirty(el.id, dfSelfLayout or dfSelfPaint)
  el

proc secret*(el: TextInputElement, on: bool = true): TextInputElement {.discardable.} =
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    el.tree.liveNodes[int(el.id)].secret = on
    el.tree.markDirty(el.id, dfSelfPaint)
  el

# --- Design-system basic controls ------------------------------------------

proc ghostButton*(label: string, key: string = ""): Element {.discardable.} =
  button(label, key, bvGhost)

proc button*(fn: proc(): string {.closure.}, key: string = "",
             variant: ButtonVariant = bvSecondary): Element {.discardable.} =
  let el = button("", key, variant)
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
  , label = "button.label")
  el

proc dangerButton*(label: string, key: string = ""): Element {.discardable.} =
  button(label, key, bvDanger)

proc linkButton*(label: string, key: string = ""): Element {.discardable.} =
  button(label, key, bvLink)

proc iconButton*(glyph: string, key: string = "",
                 variant: ButtonVariant = bvGhost): Element {.discardable.} =
  ## Square H x H icon-only button; defaults to Ghost per spec.
  let el = button(glyph, key, variant)
  if el.isValid() and el.tree.liveNodes[int(el.id)] != nil:
    let live = el.tree.liveNodes[int(el.id)]
    live.iconOnly = true
    live.padX = 0
    live.padY = 0
    el.tree.markDirty(el.id, dfSelfLayout or dfSelfPaint)
  el

proc radio*(selected: Signal[bool], label: string, key: string = ""): Element {.discardable.} =
  let t = currentTree()
  doAssert t != nil, "radio() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let spec = m.fonts[trControl]
  let k = if key.len > 0: key else: label
  let live = Node(
    kind: nkRadio,
    key: k,
    text: label,
    checked: selected.peek(),
    fontSize: spec.size,
    color: t.theme.colors[ptText],
    boxSize: RadioSize,
    controlHeight: m.controlH,
    textRole: trControl,
    hasTextRole: true,
    focusable: true,
    tabStop: true,
    onClick: proc() = selected.set(true)
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  let tc {.cursor.} = t
  createEffect(proc() =
    let v = selected.get()
    if int(id) < tc.nodes.len and tc.nodes[int(id)].alive and tc.nodes[int(id)].gen == gen:
      if tc.liveNodes[int(id)] != nil and tc.liveNodes[int(id)].checked != v:
        tc.liveNodes[int(id)].checked = v
        tc.markDirty(id, dfSelfPaint)
  , label = "radio.selected")
  Element(tree: t, id: id, gen: gen)

proc radioOption*[T](group: Signal[T], value: T, label: string,
                     key: string = ""): Element {.discardable.} =
  ## Bind a radio button directly to a group selection signal.
  let t = currentTree()
  doAssert t != nil, "radioOption() must be called inside a retained uiView"
  let m = effectiveMetrics(t.engine)
  let spec = m.fonts[trControl]
  let k = if key.len > 0: key else: label
  let targetVal = value
  let live = Node(
    kind: nkRadio,
    key: k,
    text: label,
    checked: group.peek() == targetVal,
    fontSize: spec.size,
    color: t.theme.colors[ptText],
    boxSize: RadioSize,
    controlHeight: m.controlH,
    textRole: trControl,
    hasTextRole: true,
    focusable: true,
    tabStop: true,
    onClick: proc() = group.set(targetVal)
  )
  let id = t.allocNode(rkWidget, live)
  let gen = t.nodes[int(id)].gen
  t.attachToCurrentParent(id)
  let tc {.cursor.} = t
  createEffect(proc() =
    let v = group.get() == targetVal
    if int(id) < tc.nodes.len and tc.nodes[int(id)].alive and tc.nodes[int(id)].gen == gen:
      if tc.liveNodes[int(id)] != nil and tc.liveNodes[int(id)].checked != v:
        tc.liveNodes[int(id)].checked = v
        tc.markDirty(id, dfSelfPaint)
  , label = "radioOption.selected")
  Element(tree: t, id: id, gen: gen)

proc progressIndeterminate*(key: string = ""): Element {.discardable.} =
  ## Indeterminate progress bar (1/3 moving segment; static when reducedMotion).
  let t = currentTree()
  doAssert t != nil, "progressIndeterminate() must be called inside a retained uiView"
  let k = if key.len > 0: key else: t.nextAutoKey("progress")
  let live = Node(
    kind: nkProgress,
    key: k,
    indeterminate: true,
    maxValue: 1.0'f32,
  )
  let id = t.allocNode(rkWidget, live)
  t.attachToCurrentParent(id)
  Element(tree: t, id: id, gen: t.nodes[int(id)].gen)

proc searchField*(value: Signal[string], key: string = "",
                  placeholder: string = "Search..."): Element {.discardable.} =
  ## Search input with a reserved trailing clear slot (24px) shown when non-empty.
  let t = currentTree()
  doAssert t != nil, "searchField() must be called inside a retained uiView"
  let baseKey = if key.len > 0: key else: t.nextAutoKey("search")
  let clearKey = baseKey & ":clear"
  result = row().style(align(saCenter), gap(Space4)).children do ():
    textInput(value, key = baseKey, placeholder = placeholder)
    box().style(width(24), height(24), align(saCenter), justify(sjCenter)).children do ():
      show(proc(): bool = value.get().len > 0) do ():
        iconButton("×", key = clearKey, variant = bvGhost)
          .style(width(24), height(24))
          .onClick do ():
            value.set("")

proc badge*(label: string, tone: BadgeTone = btNeutral): Element {.discardable.} =
  ## Compact status/category tag: height 20, padX 6, radius 4, caption font.
  let (bgTok, fgTok) = case tone
    of btNeutral: (ptSidebar, ptMuted)
    of btAccent:  (ptSelected, ptAccentFg)
    of btSuccess: (ptSuccessSoft, ptSuccess)
    of btWarning: (ptWarningSoft, ptWarning)
    of btDanger:  (ptDangerSoft, ptDangerFg)
  row().style(
    height(BadgeHeight),
    padding(BadgePadX, 0),
    radius(RadiusBadge),
    align(saCenter),
    justify(sjCenter),
    background(bgTok),
    border(1, ptLine),
  ).children do ():
    text(label, trCaption).style(textColor(fgTok))

proc badge*(fn: proc(): string {.closure.}, tone: BadgeTone = btNeutral): Element {.discardable.} =
  let (bgTok, fgTok) = case tone
    of btNeutral: (ptSidebar, ptMuted)
    of btAccent:  (ptSelected, ptAccentFg)
    of btSuccess: (ptSuccessSoft, ptSuccess)
    of btWarning: (ptWarningSoft, ptWarning)
    of btDanger:  (ptDangerSoft, ptDangerFg)
  row().style(
    height(BadgeHeight),
    padding(BadgePadX, 0),
    radius(RadiusBadge),
    align(saCenter),
    justify(sjCenter),
    background(bgTok),
    border(1, ptLine),
  ).children do ():
    text(fn, trCaption).style(textColor(fgTok))

proc title*(value: string): Element {.discardable.} = text(value, trTitle)
proc heading*(value: string): Element {.discardable.} = text(value, trHeading)
proc caption*(value: string): Element {.discardable.} = text(value, trCaption)
proc monoText*(value: string): Element {.discardable.} = text(value, trMono)

proc title*(fn: proc(): string {.closure.}): Element {.discardable.} = text(fn, trTitle)
proc heading*(fn: proc(): string {.closure.}): Element {.discardable.} = text(fn, trHeading)
proc caption*(fn: proc(): string {.closure.}): Element {.discardable.} = text(fn, trCaption)
proc monoText*(fn: proc(): string {.closure.}): Element {.discardable.} = text(fn, trMono)
