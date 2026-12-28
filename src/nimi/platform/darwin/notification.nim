## UserNotifications for app bundles and the AppKit fallback for CLI launches.

import std/[dynlib, strutils, tables]

import ../[contract, firewall]
import ./objc

type
  BlockDesc {.bycopy.} = object
    reserved, size: uint
  NativeBlock {.bycopy.} = object
    isa: pointer
    flags, reserved: int32
    invoke: pointer
    descriptor: ptr BlockDesc
    generation: uint

var
  framework: LibHandle
  center, delegate: Id
  nextId, generation: uint
  modern, authorizationPending, authorizationKnown, authorized: bool
  waiting: seq[PlatformNotification]
  clicks: OrderedTable[string, proc() {.closure.}]
  authDescriptor = BlockDesc(size: uint(sizeof(NativeBlock)))

proc invokeClick(identifier: Id) =
  var callback: proc() {.closure.}
  if clicks.pop(goString(identifier), callback):
    ffiFirewall("darwin.notification.click"):
      callback()

proc legacyActivated(self: Id, cmd: SEL, manager, note: Id) {.cdecl.} =
  ffiFirewall("darwin.notification.legacyActivated"):
    invokeClick(send0(note, sel("identifier")))

proc showLegacy(self: Id, cmd: SEL, manager, note: Id): bool {.cdecl.} =
  ffiFirewallVal("darwin.notification.showLegacy", true):
    true

proc deliverClick(context: pointer) {.cdecl.} =
  ffiFirewall("darwin.notification.deliverClick"):
    let identifier = cast[Id](context)
    defer: release(identifier)
    invokeClick(identifier)

proc activated(self: Id, cmd: SEL, manager, response: Id,
               completion: ptr NativeBlock) {.cdecl.} =
  ffiFirewall("darwin.notification.activated"):
    let note = send0(response, sel("notification"))
    let request = send0(note, sel("request"))
    let identifier = send0(request, sel("identifier"))
    if identifier != nil:
      discard send0(identifier, sel("retain"))
      dispatchAsyncMain(deliverClick, identifier)
  if completion != nil and completion.invoke != nil:
    cast[proc(blockPtr: pointer) {.cdecl.}](completion.invoke)(completion)

proc present(self: Id, cmd: SEL, manager, note: Id, completion: ptr NativeBlock) {.cdecl.} =
  ffiFirewall("darwin.notification.present"):
    # UNNotificationPresentationOptionSound | List | Banner
    if completion != nil and completion.invoke != nil:
      cast[proc(blockPtr: pointer, options: NSUInteger) {.cdecl.}](completion.invoke)(
        completion, 2 or 8 or 16)

proc initialize(): bool =
  if center != nil: return true
  let bundle = send0(loadClass("NSBundle"), sel("mainBundle"))
  let location = goString(send0(bundle, sel("bundlePath")))
  if location.endsWith(".app") and send0(bundle, sel("bundleIdentifier")) != nil:
    if framework == nil:
      framework = loadLib("/System/Library/Frameworks/UserNotifications.framework/UserNotifications")
    if framework != nil:
      center = send0(loadClass("UNUserNotificationCenter"), sel("currentNotificationCenter"))
      modern = center != nil
  if center == nil:
    center = send0(loadClass("NSUserNotificationCenter"), sel("defaultUserNotificationCenter"))
  if center == nil: return false
  let cls = registerClass("NimiNotificationDelegate", loadClass("NSObject"), [
    ("userNotificationCenter:didActivateNotification:", cast[pointer](legacyActivated), "v@:@@"),
    ("userNotificationCenter:shouldPresentNotification:", cast[pointer](showLegacy), "c@:@@"),
    ("userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:",
      cast[pointer](activated), "v@:@@@?"),
    ("userNotificationCenter:willPresentNotification:withCompletionHandler:",
      cast[pointer](present), "v@:@@@?")])
  delegate = send0(cls, sel("new"))
  sendVoidId(center, sel("setDelegate:"), delegate)
  true

proc deliver(note: PlatformNotification) =
  inc nextId
  let id = "nimi-" & $nextId
  if note.onClick != nil:
    if clicks.len >= 64:
      var oldest = ""
      for key in clicks.keys:
        oldest = key
        break
      clicks.del(oldest)
    clicks[id] = note.onClick
  if modern:
    let content = send0(loadClass("UNMutableNotificationContent"), sel("new"))
    defer: release(content)
    sendVoidId(content, sel("setTitle:"), nsString(note.title))
    sendVoidId(content, sel("setSubtitle:"), nsString(note.subtitle))
    sendVoidId(content, sel("setBody:"), nsString(note.body))
    let request = cast[proc(o: Id, s: SEL, id, content, trigger: Id): Id {.cdecl.}](msgSend)(
      loadClass("UNNotificationRequest"), sel("requestWithIdentifier:content:trigger:"),
      nsString(id), content, nil)
    sendVoidId2(center, sel("addNotificationRequest:withCompletionHandler:"), request, nil)
  else:
    let content = send0(loadClass("NSUserNotification"), sel("new"))
    defer: release(content)
    sendVoidId(content, sel("setIdentifier:"), nsString(id))
    sendVoidId(content, sel("setTitle:"), nsString(note.title))
    sendVoidId(content, sel("setSubtitle:"), nsString(note.subtitle))
    sendVoidId(content, sel("setInformativeText:"), nsString(note.body))
    sendVoidId(center, sel("deliverNotification:"), content)

proc finishAuthorization(context: pointer, granted: bool) =
  if generation != cast[uint](context) or center == nil:
    return
  authorizationPending = false
  authorizationKnown = true
  authorized = granted
  let queued = move(waiting)
  if granted:
    for note in queued: deliver(note)

proc authGranted(context: pointer) {.cdecl.} =
  ffiFirewall("darwin.notification.authGranted"):
    finishAuthorization(context, true)

proc authDenied(context: pointer) {.cdecl.} =
  ffiFirewall("darwin.notification.authDenied"):
    finishAuthorization(context, false)

proc authDone(blk: ptr NativeBlock, granted: bool, error: Id) {.cdecl.} =
  ffiFirewall("darwin.notification.authDone"):
    let callback = if granted: authGranted else: authDenied
    dispatchAsyncMain(callback, cast[pointer](blk.generation))

proc sendNotification*(note: PlatformNotification) =
  try:
    if not initialize(): return
  except ValueError:
    return
  if not modern or authorized:
    deliver(note)
  elif not authorizationKnown:
    waiting.add note
    if authorizationPending: return
    authorizationPending = true
    inc generation
    var blockValue = NativeBlock(isa: stackBlockIsa,
      invoke: cast[pointer](authDone), descriptor: addr authDescriptor, generation: generation)
    let callback = blockCopy(addr blockValue)
    if callback == nil:
      finishAuthorization(cast[pointer](generation), false)
      return
    # UNAuthorizationOptionBadge | Sound | Alert
    cast[proc(o: Id, s: SEL, options: NSUInteger, completion: pointer) {.cdecl.}](msgSend)(
      center, sel("requestAuthorizationWithOptions:completionHandler:"), 7, callback)
    blockRelease(callback)

proc shutdownNotifications*() =
  if center != nil: sendVoidId(center, sel("setDelegate:"), nil)
  release(delegate)
  delegate = nil
  center = nil
  waiting.setLen(0)
  clicks.clear()
  authorizationKnown = false
  authorizationPending = false
  authorized = false
