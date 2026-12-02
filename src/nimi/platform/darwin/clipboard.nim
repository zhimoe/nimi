## NSPasteboard implementation.

import ../contract
import ../desktopdata
import ./objc

const
  PlainText = "public.utf8-plain-text"
  HtmlType = "public.html"
  PngType = "public.png"

proc pasteboard(): Id =
  send0(loadClass("NSPasteboard"), sel("generalPasteboard"))

proc readType(typ: string): string =
  let pb = pasteboard()
  goString(sendId1(pb, sel("stringForType:"), nsString(typ)))

proc writeType(text, typ: string) =
  let pb = pasteboard()
  discard sendInt(pb, sel("clearContents"))
  discard cast[proc(a: Id, s: SEL, b: Id, c: Id): bool {.cdecl.}](msgSend)(
    pb, sel("setString:forType:"), nsString(text), nsString(typ))

proc pasteboardUrls(pb: Id): seq[string] =
  let classes = sendId1(loadClass("NSArray"), sel("arrayWithObject:"), loadClass("NSURL"))
  let urls = cast[proc(o: Id, s: SEL, classes, options: Id): Id {.cdecl.}](msgSend)(
    pb, sel("readObjectsForClasses:options:"), classes, nil)
  let count = int(sendInt(urls, sel("count")))
  for i in 0 ..< count:
    let url = sendIdUInt(urls, sel("objectAtIndex:"), NSUInteger(i))
    let value = goString(send0(url, sel("absoluteString")))
    if value.len > 0: result.add value

proc dropData*(pb: Id): DropData =
  for url in pasteboardUrls(pb):
    result.addDropUri(url)
  result.text = goString(sendId1(pb, sel("stringForType:"), nsString(PlainText)))
  if result.urls.len == 0 and result.files.len == 0:
    result.addDropUri(result.text)

proc writeFiles(paths: seq[string]) =
  let pb = pasteboard()
  let urls = send0(loadClass("NSMutableArray"), sel("array"))
  for path in paths:
    let url = sendId1(loadClass("NSURL"), sel("fileURLWithPath:"), nsString(path))
    sendVoidId(urls, sel("addObject:"), url)
  discard sendInt(pb, sel("clearContents"))
  if paths.len > 0 and not sendBoolId(pb, sel("writeObjects:"), urls):
    raise newException(ClipboardError, "Cannot write files to NSPasteboard")

proc readImage(): string =
  let pb = pasteboard()
  var data = sendId1(pb, sel("dataForType:"), nsString(PngType))
  if data == nil:
    let tiff = sendId1(pb, sel("dataForType:"), nsString("public.tiff"))
    if tiff == nil: return ""
    let image = sendId1(loadClass("NSBitmapImageRep"), sel("imageRepWithData:"), tiff)
    if image == nil: return ""
    data = cast[proc(o: Id, s: SEL, typ: NSUInteger, properties: Id): Id {.cdecl.}](msgSend)(
      image, sel("representationUsingType:properties:"), 4, send0(loadClass("NSDictionary"), sel("dictionary")))
  let count = int(sendUInt(data, sel("length")))
  if count > 0:
    result = newString(count)
    copyMem(addr result[0], send0(data, sel("bytes")), count)

proc writeImage(png: string) =
  let pb = pasteboard()
  let data = cast[MsgSendDataWithBytes](msgSend)(loadClass("NSData"),
    sel("dataWithBytes:length:"), unsafeAddr png[0], NSUInteger(png.len))
  discard sendInt(pb, sel("clearContents"))
  if not cast[proc(o: Id, s: SEL, data, typ: Id): bool {.cdecl.}](msgSend)(
      pb, sel("setData:forType:"), data, nsString(PngType)):
    raise newException(ClipboardError, "Cannot write PNG to NSPasteboard")

proc newDarwinClipboard*(): Clipboard =
  result = Clipboard()
  result.readText = proc(): string = readType(PlainText)
  result.writeText = proc(text: string) = writeType(text, PlainText)
  result.readHTML = proc(): string = readType(HtmlType)
  result.writeHTML = proc(html: string) = writeType(html, HtmlType)
  result.readFiles = proc(): seq[string] = pasteboard().dropData().files
  result.writeFiles = proc(paths: seq[string]) = writeFiles(paths)
  result.readImage = proc(): string = readImage()
  result.writeImage = proc(png: string) = writeImage(png)
  result.clear = proc() =
    discard sendInt(pasteboard(), sel("clearContents"))
