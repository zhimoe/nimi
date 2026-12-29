## Style-as-Data attribute values, composable bundles (`styleOf`), interactive
## state overrides, and deduplicated `StyleTable` interning.

import ../platform/contract
import ../scene/scene
import ./theme

export contract.CursorShape

type
  StyleState* = enum
    ssHover
    ssPressed
    ssFocused
    ssSelected
    ssInvalid
    ssReadOnly
    ssBusy
    ssDisabled

  StyleDirection* = enum
    sdUnset
    sdVertical
    sdHorizontal

  StyleAlign* = enum
    saUnset
    saStart
    saCenter
    saEnd
    saStretch

  StyleJustify* = enum
    sjUnset
    sjStart
    sjCenter
    sjEnd
    sjSpaceBetween

  StyleTextAlign* = enum
    staUnset
    staStart
    staCenter
    staEnd

  StyleAttrKind* = enum
    skNone
    skBundle
    skState
    skWidth
    skHeight
    skFill
    skFillWidth
    skFillHeight
    skMinWidth
    skMaxWidth
    skMinHeight
    skMaxHeight
    skGrow
    skBasis
    skGap
    skPadXY
    skPadEdges
    skMarginEdges
    skDirection
    skAlign
    skJustify
    skAlignSelf
    skCenter
    skClip
    skBackground
    skTextColor
    skBorder
    skRadius
    skFontSize
    skBold
    skFontFamily
    skTextAlign
    skWrap
    skNoWrap
    skSingleLine
    skCursor

  StyleAttr* = object
    case kind*: StyleAttrKind
    of skNone:
      discard
    of skBundle:
      items*: seq[StyleAttr]
    of skState:
      state*: StyleState
      stateItems*: seq[StyleAttr]
    of skWidth, skHeight, skMinWidth, skMaxWidth, skMinHeight, skMaxHeight,
       skGrow, skBasis, skGap, skRadius, skFontSize:
      num*: float32
    of skFill, skFillWidth, skFillHeight, skCenter, skClip, skBold,
       skWrap, skNoWrap, skSingleLine:
      flag*: bool
    of skPadXY:
      px*, py*: float32
    of skPadEdges, skMarginEdges:
      eL*, eT*, eR*, eB*: float32
    of skDirection:
      dir*: StyleDirection
    of skAlign, skAlignSelf:
      alignVal*: StyleAlign
    of skJustify:
      justifyVal*: StyleJustify
    of skBackground, skTextColor:
      colorVal*: StyleColor
    of skBorder:
      borderW*: float32
      borderCol*: StyleColor
    of skFontFamily:
      family*: string
    of skTextAlign:
      textAlignVal*: StyleTextAlign
    of skCursor:
      cursorVal*: CursorShape

  ResolvedStyle* = object
    width*, height*: float32
    fill*, fillW*, fillH*: bool
    minW*, maxW*, minH*, maxH*: float32
    grow*, basis*: float32
    basisSet*: bool
    gap*: float32
    padX*, padY*: float32
    padL*, padT*, padR*, padB*: float32
    marginL*, marginT*, marginR*, marginB*: float32
    direction*: StyleDirection
    align*: StyleAlign
    justify*: StyleJustify
    alignSelf*: StyleAlign
    center*: bool
    clip*: bool
    background*: StyleColor
    textColor*: StyleColor
    borderWidth*: float32
    borderColor*: StyleColor
    radius*: float32
    fontSize*: float32
    bold*: bool
    boldSet*: bool
    fontFamily*: string
    textAlign*: StyleTextAlign
    wrap*: bool
    noWrap*: bool
    singleLine*: bool
    cursor*: CursorShape
    cursorSet*: bool
    hasStates*: set[StyleState]
    stateAttrs*: array[StyleState, seq[StyleAttr]]

  StyleId* = uint32

  StyleTable* = object
    entries*: seq[ResolvedStyle]

proc `==`*(a, b: StyleAttr): bool {.noSideEffect.} =
  if a.kind != b.kind:
    return false
  case a.kind
  of skNone: true
  of skBundle: a.items == b.items
  of skState: a.state == b.state and a.stateItems == b.stateItems
  of skWidth, skHeight, skMinWidth, skMaxWidth, skMinHeight, skMaxHeight,
     skGrow, skBasis, skGap, skRadius, skFontSize:
    a.num == b.num
  of skFill, skFillWidth, skFillHeight, skCenter, skClip, skBold,
     skWrap, skNoWrap, skSingleLine:
    a.flag == b.flag
  of skPadXY: a.px == b.px and a.py == b.py
  of skPadEdges, skMarginEdges:
    a.eL == b.eL and a.eT == b.eT and a.eR == b.eR and a.eB == b.eB
  of skDirection: a.dir == b.dir
  of skAlign, skAlignSelf: a.alignVal == b.alignVal
  of skJustify: a.justifyVal == b.justifyVal
  of skBackground, skTextColor: a.colorVal == b.colorVal
  of skBorder: a.borderW == b.borderW and a.borderCol == b.borderCol
  of skFontFamily: a.family == b.family
  of skTextAlign: a.textAlignVal == b.textAlignVal
  of skCursor: a.cursorVal == b.cursorVal

# --- Attribute constructors ------------------------------------------------

proc styleOf*(attrs: varargs[StyleAttr]): StyleAttr =
  ## Bundle multiple style attributes into one reusable, flattened value.
  var flat: seq[StyleAttr]
  for a in attrs:
    case a.kind
    of skNone:
      discard
    of skBundle:
      for sub in a.items:
        flat.add sub
    else:
      flat.add a
  if flat.len == 0:
    StyleAttr(kind: skNone)
  elif flat.len == 1:
    flat[0]
  else:
    StyleAttr(kind: skBundle, items: flat)

proc onState*(st: StyleState, attrs: varargs[StyleAttr]): StyleAttr =
  var flat: seq[StyleAttr]
  for a in attrs:
    case a.kind
    of skNone: discard
    of skBundle:
      for sub in a.items:
        flat.add sub
    else:
      flat.add a
  StyleAttr(kind: skState, state: st, stateItems: flat)

proc hover*(attrs: varargs[StyleAttr]): StyleAttr = onState(ssHover, attrs)
proc pressed*(attrs: varargs[StyleAttr]): StyleAttr = onState(ssPressed, attrs)
proc focused*(attrs: varargs[StyleAttr]): StyleAttr = onState(ssFocused, attrs)
proc selectedStyle*(attrs: varargs[StyleAttr]): StyleAttr = onState(ssSelected, attrs)
proc invalidStyle*(attrs: varargs[StyleAttr]): StyleAttr = onState(ssInvalid, attrs)
proc readOnlyStyle*(attrs: varargs[StyleAttr]): StyleAttr = onState(ssReadOnly, attrs)
proc busyStyle*(attrs: varargs[StyleAttr]): StyleAttr = onState(ssBusy, attrs)
proc disabledStyle*(attrs: varargs[StyleAttr]): StyleAttr = onState(ssDisabled, attrs)

proc width*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skWidth, num: px)
proc height*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skHeight, num: px)
proc fill*(on = true): StyleAttr {.inline.} = StyleAttr(kind: skFill, flag: on)
proc fillWidth*(on = true): StyleAttr {.inline.} = StyleAttr(kind: skFillWidth, flag: on)
proc fillHeight*(on = true): StyleAttr {.inline.} = StyleAttr(kind: skFillHeight, flag: on)
proc minWidth*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skMinWidth, num: px)
proc maxWidth*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skMaxWidth, num: px)
proc minHeight*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skMinHeight, num: px)
proc maxHeight*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skMaxHeight, num: px)
proc grow*(factor: float32 = 1): StyleAttr {.inline.} = StyleAttr(kind: skGrow, num: factor)
proc basis*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skBasis, num: px)
proc gap*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skGap, num: px)

proc padding*(all: float32): StyleAttr {.inline.} =
  StyleAttr(kind: skPadXY, px: all, py: all)
proc padding*(x, y: float32): StyleAttr {.inline.} =
  StyleAttr(kind: skPadXY, px: x, py: y)
proc padding*(l, t, r, b: float32): StyleAttr {.inline.} =
  StyleAttr(kind: skPadEdges, eL: l, eT: t, eR: r, eB: b)

proc margin*(all: float32): StyleAttr {.inline.} =
  StyleAttr(kind: skMarginEdges, eL: all, eT: all, eR: all, eB: all)
proc margin*(x, y: float32): StyleAttr {.inline.} =
  StyleAttr(kind: skMarginEdges, eL: x, eT: y, eR: x, eB: y)
proc margin*(l, t, r, b: float32): StyleAttr {.inline.} =
  StyleAttr(kind: skMarginEdges, eL: l, eT: t, eR: r, eB: b)

proc direction*(d: StyleDirection): StyleAttr {.inline.} =
  StyleAttr(kind: skDirection, dir: d)
proc align*(a: StyleAlign): StyleAttr {.inline.} =
  StyleAttr(kind: skAlign, alignVal: a)
proc justify*(j: StyleJustify): StyleAttr {.inline.} =
  StyleAttr(kind: skJustify, justifyVal: j)
proc alignSelf*(a: StyleAlign): StyleAttr {.inline.} =
  StyleAttr(kind: skAlignSelf, alignVal: a)
proc center*(on = true): StyleAttr {.inline.} =
  StyleAttr(kind: skCenter, flag: on)
proc clip*(on = true): StyleAttr {.inline.} =
  StyleAttr(kind: skClip, flag: on)

proc background*(c: StyleColor): StyleAttr {.inline.} =
  StyleAttr(kind: skBackground, colorVal: c)
proc background*(c: Color): StyleAttr {.inline.} =
  StyleAttr(kind: skBackground, colorVal: fixed(c))
proc background*(tok: PaletteToken): StyleAttr {.inline.} =
  StyleAttr(kind: skBackground, colorVal: palette(tok))

proc textColor*(c: StyleColor): StyleAttr {.inline.} =
  StyleAttr(kind: skTextColor, colorVal: c)
proc textColor*(c: Color): StyleAttr {.inline.} =
  StyleAttr(kind: skTextColor, colorVal: fixed(c))
proc textColor*(tok: PaletteToken): StyleAttr {.inline.} =
  StyleAttr(kind: skTextColor, colorVal: palette(tok))

proc border*(w: float32, c: StyleColor): StyleAttr {.inline.} =
  StyleAttr(kind: skBorder, borderW: w, borderCol: c)
proc border*(w: float32, c: Color): StyleAttr {.inline.} =
  StyleAttr(kind: skBorder, borderW: w, borderCol: fixed(c))
proc border*(w: float32, tok: PaletteToken): StyleAttr {.inline.} =
  StyleAttr(kind: skBorder, borderW: w, borderCol: palette(tok))

proc radius*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skRadius, num: px)
proc fontSize*(px: float32): StyleAttr {.inline.} = StyleAttr(kind: skFontSize, num: px)
proc bold*(on = true): StyleAttr {.inline.} = StyleAttr(kind: skBold, flag: on)
proc fontFamily*(face: string): StyleAttr {.inline.} = StyleAttr(kind: skFontFamily, family: face)
proc mono*(): StyleAttr {.inline.} = StyleAttr(kind: skFontFamily, family: "mono")
proc textAlign*(a: StyleTextAlign): StyleAttr {.inline.} =
  StyleAttr(kind: skTextAlign, textAlignVal: a)
proc wrap*(on = true): StyleAttr {.inline.} = StyleAttr(kind: skWrap, flag: on)
proc noWrap*(on = true): StyleAttr {.inline.} = StyleAttr(kind: skNoWrap, flag: on)
proc singleLine*(on = true): StyleAttr {.inline.} = StyleAttr(kind: skSingleLine, flag: on)
proc cursor*(c: CursorShape): StyleAttr {.inline.} = StyleAttr(kind: skCursor, cursorVal: c)

# --- Resolution & StyleTable -----------------------------------------------

proc applyAttr*(dst: var ResolvedStyle, a: StyleAttr) =
  case a.kind
  of skNone: discard
  of skBundle:
    for sub in a.items:
      applyAttr(dst, sub)
  of skState:
    incl(dst.hasStates, a.state)
    for sub in a.stateItems:
      dst.stateAttrs[a.state].add sub
  of skWidth: dst.width = a.num
  of skHeight: dst.height = a.num
  of skFill: dst.fill = a.flag
  of skFillWidth: dst.fillW = a.flag
  of skFillHeight: dst.fillH = a.flag
  of skMinWidth: dst.minW = a.num
  of skMaxWidth: dst.maxW = a.num
  of skMinHeight: dst.minH = a.num
  of skMaxHeight: dst.maxH = a.num
  of skGrow: dst.grow = a.num
  of skBasis:
    dst.basis = a.num
    dst.basisSet = true
  of skGap: dst.gap = a.num
  of skPadXY:
    dst.padX = a.px
    dst.padY = a.py
  of skPadEdges:
    dst.padL = a.eL
    dst.padT = a.eT
    dst.padR = a.eR
    dst.padB = a.eB
  of skMarginEdges:
    dst.marginL = a.eL
    dst.marginT = a.eT
    dst.marginR = a.eR
    dst.marginB = a.eB
  of skDirection: dst.direction = a.dir
  of skAlign: dst.align = a.alignVal
  of skJustify: dst.justify = a.justifyVal
  of skAlignSelf: dst.alignSelf = a.alignVal
  of skCenter: dst.center = a.flag
  of skClip: dst.clip = a.flag
  of skBackground: dst.background = a.colorVal
  of skTextColor: dst.textColor = a.colorVal
  of skBorder:
    dst.borderWidth = a.borderW
    dst.borderColor = a.borderCol
  of skRadius: dst.radius = a.num
  of skFontSize: dst.fontSize = a.num
  of skBold:
    dst.bold = a.flag
    dst.boldSet = true
  of skFontFamily: dst.fontFamily = a.family
  of skTextAlign: dst.textAlign = a.textAlignVal
  of skWrap: dst.wrap = a.flag
  of skNoWrap: dst.noWrap = a.flag
  of skSingleLine: dst.singleLine = a.flag
  of skCursor:
    dst.cursor = a.cursorVal
    dst.cursorSet = true

proc applyAttrs*(dst: var ResolvedStyle, attrs: openArray[StyleAttr]) =
  for a in attrs:
    applyAttr(dst, a)

proc resolveWithStates*(base: ResolvedStyle, active: set[StyleState]): ResolvedStyle =
  result = base
  if (active * base.hasStates) == {}:
    return
  # Spec layer order: selected -> hover -> pressed -> invalid/readOnly -> focused -> busy -> disabled.
  for st in [ssSelected, ssHover, ssPressed, ssInvalid, ssReadOnly, ssFocused, ssBusy, ssDisabled]:
    if st in active and st in base.hasStates:
      for a in base.stateAttrs[st]:
        applyAttr(result, a)

proc initStyleTable*(): StyleTable =
  ## Index 0 is always the default empty ResolvedStyle.
  result.entries.add ResolvedStyle()

proc intern*(t: var StyleTable, st: ResolvedStyle): StyleId =
  if t.entries.len == 0:
    t.entries.add ResolvedStyle()
  # Linear scan over recent/small interned table (typically tens of styles).
  for i in 0 ..< t.entries.len:
    if t.entries[i] == st:
      return StyleId(i)
  result = StyleId(t.entries.len)
  t.entries.add st

proc get*(t: StyleTable, id: StyleId): ResolvedStyle {.inline.} =
  if int(id) < t.entries.len:
    t.entries[int(id)]
  else:
    ResolvedStyle()
