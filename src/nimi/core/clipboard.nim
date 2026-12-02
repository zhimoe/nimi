## The system clipboard. The backend installs the implementation.

import std/os

import ../platform/contract

proc readText*(): string =
  if currentBackend == nil or currentBackend.clipboard == nil: return ""
  currentBackend.clipboard.readText()

proc writeText*(text: string) =
  if currentBackend != nil and currentBackend.clipboard != nil:
    currentBackend.clipboard.writeText(text)

proc readHTML*(): string =
  if currentBackend == nil or currentBackend.clipboard == nil: return ""
  currentBackend.clipboard.readHTML()

proc writeHTML*(html: string) =
  if currentBackend != nil and currentBackend.clipboard != nil:
    currentBackend.clipboard.writeHTML(html)

proc readFiles*(): seq[string] =
  if currentBackend != nil and currentBackend.clipboard != nil and
      currentBackend.clipboard.readFiles != nil:
    currentBackend.clipboard.readFiles()
  else: @[]

proc writeFiles*(paths: openArray[string]) =
  for path in paths:
    if not path.isAbsolute or '\0' in path:
      raise newException(ClipboardError, "Clipboard files require absolute paths")
  if currentBackend != nil and currentBackend.clipboard != nil and
      currentBackend.clipboard.writeFiles != nil:
    currentBackend.clipboard.writeFiles(@paths)

proc readImage*(): string =
  ## Returns PNG bytes or an empty string when the clipboard has no image.
  if currentBackend != nil and currentBackend.clipboard != nil and
      currentBackend.clipboard.readImage != nil:
    currentBackend.clipboard.readImage()
  else: ""

proc writeImage*(png: string) =
  ## Publishes PNG bytes to the system clipboard.
  if png.len < 8 or png[0 .. 7] != "\x89PNG\r\n\x1a\n":
    raise newException(ClipboardError, "Clipboard image must be PNG data")
  if currentBackend != nil and currentBackend.clipboard != nil and
      currentBackend.clipboard.writeImage != nil:
    currentBackend.clipboard.writeImage(png)

proc clear*() =
  if currentBackend != nil and currentBackend.clipboard != nil:
    currentBackend.clipboard.clear()
