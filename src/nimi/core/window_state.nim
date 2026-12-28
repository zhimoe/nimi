## Window geometry autosave persistence and multi-display visibility clamping.

import std/[json, os]

import ./[log, paths]
import ../platform/contract

type
  SavedWindowState* = object
    width*, height*: int
    x*, y*: int
    hasPosition*: bool
    maximized*: bool

var windowStateSlug*: string = "nimi"

proc windowStatePath*(autosaveName: string, slug: string = ""): string =
  let cleanApp = sanitizeSlug(if slug.len > 0: slug else: windowStateSlug)
  let cleanWin = sanitizeSlug(autosaveName)
  appDataDir(cleanApp) / ("window-" & cleanWin & ".json")

proc loadSavedWindowState*(autosaveName: string,
                           slug: string = ""): tuple[found: bool, state: SavedWindowState] =
  if autosaveName.len == 0:
    return (false, SavedWindowState())
  let path = windowStatePath(autosaveName, slug)
  if not fileExists(path):
    return (false, SavedWindowState())
  try:
    let node = parseFile(path)
    if node.kind != JObject:
      return (false, SavedWindowState())
    let w = node{"width"}.getInt(0)
    let h = node{"height"}.getInt(0)
    if w <= 0 or h <= 0:
      return (false, SavedWindowState())
    result.found = true
    result.state = SavedWindowState(
      width: max(200, w),
      height: max(150, h),
      x: node{"x"}.getInt(0),
      y: node{"y"}.getInt(0),
      hasPosition: node.hasKey("x") and node.hasKey("y"),
      maximized: node{"maximized"}.getBool(false))
  except CatchableError as e:
    logWarn("window.state", "failed to load saved state: " & e.msg)
    return (false, SavedWindowState())

proc saveWindowState*(autosaveName: string, state: SavedWindowState,
                      slug: string = "") =
  if autosaveName.len == 0 or state.width <= 0 or state.height <= 0:
    return
  var node = %*{
    "width": state.width,
    "height": state.height,
    "maximized": state.maximized,
  }
  if state.hasPosition:
    node["x"] = %state.x
    node["y"] = %state.y
  try:
    atomicWriteJson(windowStatePath(autosaveName, slug), node)
  except CatchableError as e:
    logWarn("window.state", "failed to save state: " & e.msg)

proc clampToDisplays*(x, y, w, h: int): tuple[ok: bool, x, y: int] =
  if w <= 0 or h <= 0:
    return (false, 0, 0)
  if currentBackend == nil or currentBackend.screens == nil:
    return (true, x, y)
  try:
    let list = currentBackend.screens()
    if list.len == 0:
      return (true, x, y)
    let reqW = min(float32(w), 80'f32)
    let reqH = min(float32(h), 24'f32)
    let headerH = min(h, 60)
    for d in list:
      let dw = if d.workWidth > 0: d.workWidth else: d.width
      let dh = if d.workHeight > 0: d.workHeight else: d.height
      let dx = if d.workWidth > 0: d.workX else: d.x
      let dy = if d.workHeight > 0: d.workY else: d.y
      # Accept if at least min(w,80)x(min(h,24)) of the window's top header strip intersects a display.
      let overlapX = min(float32(x + w), dx + dw) - max(float32(x), dx)
      let overlapY = min(float32(y + headerH), dy + dh) - max(float32(y), dy)
      if overlapX >= reqW and overlapY >= reqH:
        return (true, x, y)
  except CatchableError as e:
    logWarn("window.state", "failed to query displays: " & e.msg)
    return (true, x, y)
  (false, 0, 0)
