## NSDraggingDestination for native Nimi surfaces.

import std/tables

import ../firewall
import ./[clipboard, objc, types]

proc registerDropTypes*(view: Id) =
  let types = send0(loadClass("NSMutableArray"), sel("array"))
  for name in ["public.file-url", "public.url", "public.utf8-plain-text"]:
    sendVoidId(types, sel("addObject:"), nsString(name))
  sendVoidId(view, sel("registerForDraggedTypes:"), types)

proc dropEntered*(self: Id, cmd: SEL, sender: Id): NSUInteger {.cdecl.} =
  ffiFirewallVal("darwin.drop.entered", NSUInteger(0)):
    let mask = sendUInt(sender, sel("draggingSourceOperationMask"))
    mask and 1  # NSDragOperationCopy

proc performDrop*(self: Id, cmd: SEL, sender: Id): bool {.cdecl.} =
  ffiFirewallVal("darwin.drop.perform", false):
    if gState == nil: return false
    let id = gState.surfaceToId.getOrDefault(self)
    let callback = gState.windowHandlers.getOrDefault(id).drop
    if callback != nil:
      let data = dropData(send0(sender, sel("draggingPasteboard")))
      if data.files.len > 0 or data.urls.len > 0 or data.text.len > 0:
        return callback(data)
    false
