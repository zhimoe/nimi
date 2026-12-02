import std/[os, strutils, widestrs]
import ../../cache
export widestrs
const header = (currentSourcePath.parentDir / "graphics.h").replace('\\', '/')
{.compile: "graphics.c".}
{.passL: "-lgdi32 -lmsimg32 -lole32 -luuid -lwindowscodecs".}
type
  NimiPoint* {.importc: "NimiPoint", header: header, bycopy.} = object
    x*, y*: cint
  NimiFloatPoint* {.importc: "NimiFloatPoint", header: header, bycopy.} = object
    x*, y*: cfloat
proc gdiMeasure*(text: WideCString, count: cint, size: cfloat, bold: cint,
                 family: WideCString,
                 metrics: ptr cfloat) {.cdecl, importc: "nimi_gdi_measure", header: header.}
proc gdiText*(dc: pointer, text: WideCString, count: cint, x, y, size: cfloat,
              bold: cint, color, alpha: cuint,
              family: WideCString) {.cdecl, importc: "nimi_gdi_text", header: header.}
proc gdiRect*(dc: pointer, x, y, w, h, radius: cint, color, alpha: cuint) {.cdecl, importc: "nimi_gdi_rect", header: header.}
proc gdiPolygon*(dc: pointer, points: ptr NimiPoint, count: cint,
                 color, alpha: cuint) {.cdecl, importc: "nimi_gdi_polygon", header: header.}
proc gdiClip*(dc: pointer, x, y, w, h: cint) {.cdecl, importc: "nimi_gdi_clip", header: header.}
proc gdiClipRound*(dc: pointer, x, y, w, h, radius: cint)
  {.cdecl, importc: "nimi_gdi_clip_round", header: header.}
proc gdiRestore*(dc: pointer) {.cdecl, importc: "nimi_gdi_restore", header: header.}
proc gdiImageLoad*(path: WideCString): pointer {.cdecl, importc: "nimi_gdi_image_load", header: header.}
proc gdiImageFree*(image: pointer) {.cdecl, importc: "nimi_gdi_image_free", header: header.}
proc gdiImageWidth*(image: pointer): cint {.cdecl, importc: "nimi_gdi_image_width", header: header.}
proc gdiImageHeight*(image: pointer): cint {.cdecl, importc: "nimi_gdi_image_height", header: header.}
proc gdiImageDraw*(dc, image: pointer, x, y, w, h, sourceX, sourceY,
                   sourceWidth, sourceHeight: cint): cint
  {.cdecl, importc: "nimi_gdi_image_draw", header: header.}
proc gdiImageQuad*(dc, image: pointer, x, y, w, h: cfloat, quad: ptr NimiFloatPoint)
  {.cdecl, importc: "nimi_gdi_image_quad", header: header.}

const defaultImageCacheBytes* = 64'i64 * 1024 * 1024

var imageCache = initLruCache[string, pointer](128, defaultImageCacheBytes)

proc releaseGdiImage(image: var pointer) =
  if image != nil:
    gdiImageFree(image)
    image = nil

proc clearImageCache*() =
  ## Render-thread only. Releases every decoded image in the cache.
  imageCache.clear(releaseGdiImage)

proc setImageCacheLimit*(entries: int) =
  ## Limit the LRU cache entry count. Minimum one entry.
  imageCache.setLimits(max(1, entries), imageCache.maxBytes, releaseGdiImage)

proc setImageCacheBudget*(bytes: int64) =
  ## Limit the LRU cache decoded BGRA byte budget (<= 0 disables byte cap).
  imageCache.setLimits(imageCache.maxEntries, max(0'i64, bytes), releaseGdiImage)

proc imageCacheStats*(): tuple[images, crops: int] =
  (imageCache.len, 0)

proc imageCacheBytes*(): tuple[images, crops: int64] =
  (imageCache.bytes, 0'i64)

proc loadImage*(path: string): pointer =
  ## Decode through WIC and keep the premultiplied BGRA bitmap for painting.
  if path.len == 0:
    return nil
  if imageCache.get(path, result):
    return
  let image = gdiImageLoad(newWideCString(path))
  if image != nil:
    let decodedBytes = int64(gdiImageWidth(image)) * int64(gdiImageHeight(image)) * 4
    imageCache.put(path, image, decodedBytes, releaseGdiImage)
  result = image
