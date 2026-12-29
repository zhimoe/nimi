## UI frame orchestration facade.
##
## Submodules:
## - `ui/node`:    data model, IME offsets, and box/scrollbar geometry
## - `ui/widgets`: widget constructors, fluent style modifiers, virtualList
## - `ui/layout`:  two-pass flex, scroll, and text measurement & arrangement
## - `ui/paint`:   scene display-list emission and hit-region collection
## - `ui/editor`:  text editing, undo/redo, clipboard, and IME composition
## - `ui/input`:   pointer, wheel, focus traversal, shortcut, and key dispatch

import std/tables

import ./[editor, frame, input, layout, node, paint, widgets]

export node, widgets, layout, paint, editor, input

proc render*(engine: Engine, view: proc(c: Context),
             width, height: float32): Scene =
  inc engine.frameCounter
  let c = initContext(width, height, engine)
  engine.shortcuts.clear()
  view(c)
  engine.pendingKeys.setLen(0)
  engine.pendingKeyUps.setLen(0)
  engine.pendingShortcuts.setLen(0)

  engine.hits.setLen(0)
  engine.scrollRegions.setLen(0)
  engine.hoverRects.clear()
  engine.hoverLayers.clear()
  engine.topModalLayer = 0
  if c.root != nil:
    measure(c.root, width, height)
    if c.root.fill:
      c.root.w = width
      c.root.h = height
    arrangeRoot(c.root, width, height)
    if applyScrollOffsets(c.root, engine):
      arrangeRoot(c.root, width, height)
    paint(c.root, c)
    collectHits(c.root, engine, Rect(x: 0, y: 0, w: width, h: height), 0)
  var layer = 0
  for o in c.overlays:
    inc layer
    measure(o, width, height)
    o.w = width
    o.h = height
    arrangeRoot(o, width, height)
    if applyScrollOffsets(o, engine):
      arrangeRoot(o, width, height)
    paint(o, c)
    collectHits(o, engine, Rect(x: 0, y: 0, w: width, h: height), layer)
    if o.modalOverlay:
      engine.topModalLayer = layer
  reapStaleKeyStates(engine)
  discard applyFocusRequest(engine)
  engine.lastRoot = c.root
  engine.lastOverlays = c.overlays
  result = c.scene
