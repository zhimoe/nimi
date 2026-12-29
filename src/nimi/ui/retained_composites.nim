## Reusable composite desktop components built on Nimi's Design System (v0.2):
## - Containers & feedback: `card`, `alert`, `formField`, `emptyState`, `avatar`, `kbd`
## - Controls: `stepper`, `segmented`, `tabs`, `sidebarItem`, `accordion`, `selectDropdown`
## - Overlays: `overlayLayer`, `modalDialog`, `toastBanner`

import ../reactive
import ../style
import ./[node, retained_arena, retained_controls, retained_flow, retained_widgets]

proc toneTokens(tone: BadgeTone): tuple[bg, fg, strip: PaletteToken] =
  case tone
  of btNeutral: (ptSidebar, ptMuted, ptOutline)
  of btAccent:  (ptSelected, ptAccentFg, ptAccent)
  of btSuccess: (ptSuccessSoft, ptSuccess, ptSuccess)
  of btWarning: (ptWarningSoft, ptWarning, ptWarning)
  of btDanger:  (ptDangerSoft, ptDangerFg, ptDanger)

proc card*(titleText = "", subtitleText = "",
           body: proc() {.closure.}): Element {.discardable.} =
  ## Surface card container (`ptSurface`, 1px `ptLine` border, 8px radius, 16px pad).
  column().style(
    background(ptSurface),
    border(1, ptLine),
    radius(RadiusPanel),
    padding(Space16),
    gap(Space12),
    fillWidth(),
  ).children do ():
    if titleText.len > 0 or subtitleText.len > 0:
      column().style(gap(Space2)).children do ():
        if titleText.len > 0:
          heading(titleText)
        if subtitleText.len > 0:
          caption(subtitleText)
    if body != nil:
      body()

proc alert*(titleText, message: string,
            tone: BadgeTone = btAccent): Element {.discardable.} =
  ## Inline status callout with left accent bar and accessible tint surface.
  let (bgTok, fgTok, stripTok) = toneTokens(tone)
  row().style(
    background(bgTok),
    border(1, ptLine),
    radius(RadiusPanel),
    padding(Space12),
    gap(Space12),
    align(saStart),
    fillWidth(),
  ).children do ():
    box().style(width(3), height(36), radius(2), background(stripTok))
    column().style(gap(Space2), grow(1), basis(0)).children do ():
      text(titleText, trAction).style(bold(true), textColor(fgTok))
      text(message, trControl).style(textColor(ptText), wrap(true))

proc formField*(label: string, hint = "",
                errorFn: proc(): string {.closure.} = nil,
                body: proc() {.closure.} = nil): Element {.discardable.} =
  ## Standardized labeled form field with optional hint and reactive error message.
  column().style(gap(Space4)).children do ():
    text(label, trControl).style(bold(true), textColor(ptText))
    if body != nil:
      body()
    if errorFn != nil:
      show(proc(): bool = errorFn().len > 0) do ():
        text(errorFn, trCaption).style(textColor(ptDangerFg))
      do ():
        if hint.len > 0:
          caption(hint)
    elif hint.len > 0:
      caption(hint)

proc formField*(label: string, body: proc() {.closure.}): Element {.discardable.} =
  formField(label, "", nil, body)

proc formField*(label, hint: string, body: proc() {.closure.}): Element {.discardable.} =
  formField(label, hint, nil, body)

proc stepper*(value: Signal[int], minVal = 0, maxVal = 100, step = 1,
              key = ""): Element {.discardable.} =
  ## Desktop numeric stepper (`[ - ] value [ + ]`) with clamped bounds.
  let baseKey = if key.len > 0: key else: currentTree().nextAutoKey("stepper")
  let lo = minVal
  let hi = maxVal
  let st = max(1, step)
  row().style(
    background(ptSurface),
    border(1, ptOutline),
    radius(RadiusControl),
    align(saCenter),
    gap(Space4),
    padding(Space2, Space2),
  ).children do ():
    iconButton("−", key = baseKey & ":dec", variant = bvGhost)
      .style(width(26), height(26))
      .disabled(proc(): bool = value.get() <= lo)
      .onClick do ():
        value.set(max(lo, value.peek() - st))
    box().style(minWidth(36), align(saCenter), justify(sjCenter)).children do ():
      text(proc(): string = $value.get(), trControl).style(bold(true))
    iconButton("+", key = baseKey & ":inc", variant = bvGhost)
      .style(width(26), height(26))
      .disabled(proc(): bool = value.get() >= hi)
      .onClick do ():
        value.set(min(hi, value.peek() + st))

proc avatar*(initials: string, size: float32 = 32,
             tone: BadgeTone = btAccent): Element {.discardable.} =
  ## Circular initials avatar chip.
  let (bgTok, fgTok, _) = toneTokens(tone)
  box().style(
    width(size),
    height(size),
    radius(size * 0.5'f32),
    background(bgTok),
    border(1, ptLine),
    center(),
  ).children do ():
    text(initials, trCaption).style(bold(true), textColor(fgTok))

proc kbd*(keys: string): Element {.discardable.} =
  ## Keyboard shortcut cap (`⌘K`, `⇧⌘P`).
  row().style(
    height(20),
    padding(Space6, 0),
    radius(RadiusBadge),
    background(ptSidebar),
    border(1, ptOutline),
    align(saCenter),
    justify(sjCenter),
  ).children do ():
    text(keys, trMono).style(fontSize(11), textColor(ptMuted))

proc emptyState*(glyph, titleText, subtitleText: string,
                 action: proc() {.closure.} = nil): Element {.discardable.} =
  ## Centered empty-state placeholder for lists, tables, and search results.
  column().style(
    padding(Space24),
    gap(Space8),
    center(),
    fillWidth(),
    background(ptCanvas),
    border(1, ptLine),
    radius(RadiusPanel),
  ).children do ():
    avatar(glyph, 40, btNeutral)
    heading(titleText)
    caption(subtitleText)
    if action != nil:
      box().style(padding(0, Space4)).children do ():
        action()

proc segmented*[T](selected: Signal[T],
                   options: openArray[tuple[value: T, label: string]],
                   key = ""): Element {.discardable.} =
  ## Segmented control (`ptSidebar` trough, 2px pad, active raised `ptSurface` pill).
  let t = currentTree()
  let baseKey = if key.len > 0: key else: t.nextAutoKey("seg")
  let opts = @options
  proc addSegment(val: T, lbl, itemKey: string) =
    discard ghostButton(lbl, key = itemKey)
      .style(proc(): StyleAttr =
        discard t.densitySig.get()
        let th = t.themeSig.get()
        let m = effectiveMetrics(t.engine)
        let h = max(22.0'f32, m.controlH - 6.0'f32)
        if selected.get() == val:
          let activeBg = if th.highContrast: ptSelected else: ptSurface
          styleOf(
            height(h),
            padding(Space12, 0),
            radius(RadiusControl),
            background(activeBg),
            border(1, ptOutline),
            textColor(ptText),
          )
        else:
          styleOf(
            height(h),
            padding(Space12, 0),
            radius(RadiusControl),
            background(transparent()),
            textColor(ptMuted),
          ))
      .onClick do ():
        selected.set(val)

  row().style(
    background(ptSidebar),
    border(1, ptLine),
    radius(RadiusControl + 2.0'f32),
    padding(Space2),
    gap(Space2),
    align(saCenter),
  ).children do ():
    for idx, opt in opts:
      addSegment(opt.value, opt.label, baseKey & ":" & $idx)

proc tabs*[T](active: Signal[T],
              items: openArray[tuple[value: T, label: string]],
              key = ""): Element {.discardable.} =
  ## Horizontal tab bar with bottom 2px `ptAccent` active indicator.
  let t = currentTree()
  let baseKey = if key.len > 0: key else: t.nextAutoKey("tabs")
  let list = @items
  proc addTab(val: T, lbl, itemKey: string) =
    column().style(align(saStretch)).children do ():
      ghostButton(lbl, key = itemKey)
        .style(proc(): StyleAttr =
          if active.get() == val:
            styleOf(padding(Space12, 0), textColor(ptText), bold(true))
          else:
            styleOf(padding(Space12, 0), textColor(ptMuted)))
        .onClick do ():
          active.set(val)
      box().style(proc(): StyleAttr =
        if active.get() == val:
          styleOf(height(2), radius(1), background(ptAccent))
        else:
          styleOf(height(2), background(transparent())))

  column().style(fillWidth()).children do ():
    row().style(gap(Space4), align(saCenter)).children do ():
      for idx, item in list:
        addTab(item.value, item.label, baseKey & ":" & $idx)
    divider()

proc sidebarItem*(label: string, active: proc(): bool {.closure.},
                  icon = "", badgeText = "", key = "",
                  onSelect: proc() {.closure.} = nil): Element {.discardable.} =
  ## Navigation sidebar row: `ptSelected` + left 3px `ptAccent` bar when active.
  let t = currentTree()
  let k = if key.len > 0: key else: t.nextAutoKey("nav")
  let el = row()
    .key(k)
    .style(proc(): StyleAttr =
      discard t.densitySig.get()
      let m = effectiveMetrics(t.engine)
      if active():
        styleOf(
          height(m.rowH - 2.0'f32),
          fillWidth(),
          padding(Space8, 0),
          gap(Space8),
          radius(RadiusControl),
          align(saCenter),
          background(ptSelected),
          hover(background(ptSelectedHover)),
        )
      else:
        styleOf(
          height(m.rowH - 2.0'f32),
          fillWidth(),
          padding(Space8, 0),
          gap(Space8),
          radius(RadiusControl),
          align(saCenter),
          background(transparent()),
          hover(background(ptHover)),
        ))
    .onClick(onSelect)
  if el.isValid() and t.liveNodes[int(el.id)] != nil:
    t.liveNodes[int(el.id)].focusable = true
    t.liveNodes[int(el.id)].tabStop = true
  el.children do ():
    box().style(proc(): StyleAttr =
      if active():
        styleOf(width(3), height(16), radius(2), background(ptAccent))
      else:
        styleOf(width(3), height(16), background(transparent())))
    if icon.len > 0:
      text(icon, trControl).style(proc(): StyleAttr =
        if active(): textColor(ptAccentFg) else: textColor(ptMuted))
    text(label, trAction).style(proc(): StyleAttr =
      if active(): styleOf(textColor(ptText), bold(true))
      else: textColor(ptMuted))
    spacer()
    if badgeText.len > 0:
      badge(badgeText, btNeutral)
  el

proc accordion*(titleText: string, open: Signal[bool], key = "",
                body: proc() {.closure.}): Element {.discardable.} =
  ## Collapsible disclosure section with `▾` / `▸` chevron.
  let t = currentTree()
  let k = if key.len > 0: key else: t.nextAutoKey("acc")
  column().style(
    background(ptSurface),
    border(1, ptLine),
    radius(RadiusPanel),
    fillWidth(),
  ).children do ():
    let hdr = row()
      .key(k)
      .style(
        padding(Space12, Space8),
        gap(Space8),
        align(saCenter),
        fillWidth(),
        hover(background(ptHover)),
      )
      .onClick do ():
        open.set(not open.peek())
    if hdr.isValid() and t.liveNodes[int(hdr.id)] != nil:
      t.liveNodes[int(hdr.id)].focusable = true
      t.liveNodes[int(hdr.id)].tabStop = true
    hdr.children do ():
      text(proc(): string = (if open.get(): "▾" else: "▸"), trControl)
        .style(textColor(ptMuted))
      text(titleText, trAction).style(bold(true), textColor(ptText))
      spacer()
      caption(proc(): string = (if open.get(): "Expanded" else: "Collapsed"))
    show(open) do ():
      divider()
      column().style(padding(Space12), gap(Space8), fillWidth()).children do ():
        if body != nil:
          body()

proc selectDropdown*[T](selected: Signal[T],
                        options: openArray[tuple[value: T, label: string]],
                        key = "", widthPx: float32 = 220): Element {.discardable.} =
  ## Desktop Select trigger with expandable menu panel and active checkmark.
  let t = currentTree()
  let baseKey = if key.len > 0: key else: t.nextAutoKey("select")
  let opts = @options
  let isOpen = newSignal(false)
  let currentLabel = newMemo(proc(): string =
    let cur = selected.get()
    for o in opts:
      if o.value == cur:
        return o.label
    "Select...")

  column().style(width(widthPx), gap(Space4)).children do ():
    let trig = row()
      .key(baseKey)
      .style(proc(): StyleAttr =
        discard t.densitySig.get()
        let m = effectiveMetrics(t.engine)
        styleOf(
          height(m.controlH),
          fillWidth(),
          padding(m.controlPadX, 0),
          radius(RadiusControl),
          align(saCenter),
          background(ptSurface),
          border(1, if isOpen.get(): ptAccent else: ptOutline),
          hover(background(ptHover)),
        ))
      .onClick do ():
        isOpen.set(not isOpen.peek())
    if trig.isValid() and t.liveNodes[int(trig.id)] != nil:
      t.liveNodes[int(trig.id)].focusable = true
      t.liveNodes[int(trig.id)].tabStop = true
    trig.children do ():
      text(currentLabel, trControl).style(textColor(ptText))
      spacer()
      text(proc(): string = (if isOpen.get(): "▴" else: "▾"), trCaption)
        .style(textColor(ptMuted))
    proc addOption(val: T, lbl, optKey: string) =
      let optRow = row()
        .key(optKey)
        .style(proc(): StyleAttr =
          discard t.densitySig.get()
          let m = effectiveMetrics(t.engine)
          let isCur = selected.get() == val
          styleOf(
            height(m.controlH - 2.0'f32),
            fillWidth(),
            padding(Space8, 0),
            gap(Space8),
            radius(RadiusControl),
            align(saCenter),
            background(if isCur: ptSelected else: ptSurface),
            hover(background(if isCur: ptSelectedHover else: ptHover)),
          ))
        .onClick do ():
          selected.set(val)
          isOpen.set(false)
      optRow.children do ():
        text(proc(): string = (if selected.get() == val: "✓" else: " "), trControl)
          .style(textColor(ptAccentFg))
        text(lbl, trControl).style(textColor(ptText))

    show(isOpen) do ():
      column().style(
        fillWidth(),
        padding(Space4),
        gap(Space2),
        background(ptSurface),
        border(1, ptOutline),
        radius(RadiusMenu),
      ).children do ():
        for idx, opt in opts:
          addOption(opt.value, opt.label, baseKey & ":opt:" & $idx)

proc overlayLayer*(modal = true, body: proc() {.closure.}): Element {.discardable.} =
  ## Mount a floating retained overlay layer above the main UI tree.
  let t = currentTree()
  doAssert t != nil, "overlayLayer() must be called inside a retained uiView"
  let live = Node(
    kind: nkRow,
    fill: true,
    center: modal,
    modalOverlay: modal,
    blockClicks: modal,
  )
  let id = t.allocNode(rkBox, live)
  t.setBaseStyle(id, [fill(true), center(modal)])
  t.overlayIds.add id
  let tc {.cursor.} = t
  onCleanup proc() =
    tc.removeSubtree(id)
    tc.hasCachedScene = false
    tc.sceneDirty = true
  let el = Element(tree: t, id: id, gen: t.nodes[int(id)].gen)
  el.children do ():
    if body != nil:
      body()
  el

proc modalDialog*(open: Signal[bool], titleText: string, subtitleText = "",
                  widthPx: float32 = 420,
                  body: proc() {.closure.},
                  footer: proc() {.closure.}) =
  ## Modal dialog overlay with translucent scrim, centered 10px-radius surface,
  ## Esc-to-close shortcut, and background click blocking.
  show(open) do ():
    shortcut("escape", 0, proc() = open.set(false))
    overlayLayer(modal = true) do ():
      column().style(
        width(widthPx),
        background(ptSurface),
        border(1, ptOutline),
        radius(RadiusDialog),
        padding(Space24),
        gap(Space16),
      ).children do ():
        column().style(gap(Space4)).children do ():
          heading(titleText)
          if subtitleText.len > 0:
            caption(subtitleText)
        if body != nil:
          column().style(gap(Space12), fillWidth()).children do ():
            body()
        if footer != nil:
          row().style(gap(Space8), justify(sjEnd), align(saCenter), fillWidth()).children do ():
            footer()

proc modalDialog*(open: Signal[bool], titleText: string, subtitleText = "",
                  body: proc() {.closure.}, footer: proc() {.closure.}) =
  modalDialog(open, titleText, subtitleText, 420.0'f32, body, footer)

proc toastBanner*(visible: Signal[bool], message: proc(): string {.closure.},
                  tone: BadgeTone = btSuccess,
                  onDismiss: proc() {.closure.} = nil) =
  ## Floating bottom-right toast banner mounted in a non-modal overlay layer.
  let (bgTok, fgTok, stripTok) = toneTokens(tone)
  show(visible) do ():
    overlayLayer(modal = false) do ():
      column().style(fill(), justify(sjEnd), align(saEnd), padding(Space20)).children do ():
        row().style(
          minWidth(260),
          maxWidth(360),
          background(ptSurface),
          border(1, ptOutline),
          radius(RadiusPanel),
          padding(Space12),
          gap(Space12),
          align(saCenter),
        ).children do ():
          box().style(width(4), height(24), radius(2), background(stripTok))
          column().style(gap(Space2), grow(1), basis(0)).children do ():
            text(message, trControl).style(bold(true), textColor(ptText))
          box().style(background(bgTok), radius(RadiusBadge), padding(Space6, Space2)).children do ():
            text(case tone
              of btSuccess: "OK"
              of btWarning: "WARN"
              of btDanger:  "ERR"
              of btAccent:  "INFO"
              of btNeutral: "NOTE", trCaption).style(textColor(fgTok))
          if onDismiss != nil:
            iconButton("×", key = "toast:close", variant = bvGhost)
              .style(width(24), height(24))
              .onClick(onDismiss)
