## NSMenu construction from the platform menu description.

import std/tables

import ../[accel, contract, firewall]
import ./[objc, types]

const
  NimiMenuTargetClass = "NimiMenuTarget"
  ModShift = NSUInteger(1 shl 17)
  ModControl = NSUInteger(1 shl 18)
  ModOption = NSUInteger(1 shl 19)
  ModCommand = NSUInteger(1 shl 20)

proc menuClicked(self: Id, cmd: SEL, sender: Id) {.cdecl.} =
  ffiFirewall("darwin.menu.clicked"):
    if gState == nil:
      return
    let handler = gState.menuTargets.getOrDefault(self)
    if handler.select == nil:
      return
    let tag = int(sendInt(sender, sel("tag")))
    handler.select(uint32(tag))

proc validateMenuItem(self: Id, cmd: SEL, item: Id): bool {.cdecl.} =
  ffiFirewallVal("darwin.menu.validate", false):
    sendBool(item, sel("isEnabled"))

proc newMenuTarget*(handler: MenuHandler): Id =
  let cls = registerClass(NimiMenuTargetClass, loadClass("NSObject"), [
    ("nimiMenuClicked:", cast[pointer](menuClicked), "v@:@"),
    ("validateMenuItem:", cast[pointer](validateMenuItem), "c@:@"),
  ])
  let target = send0(cls, sel("new"))
  gState.menuTargets[target] = handler
  result = target

proc roleSelector(role: MenuRole): SEL =
  case role
  of mrNone: default(SEL)
  of mrQuit: sel("terminate:")
  of mrAbout: sel("orderFrontStandardAboutPanel:")
  of mrHide: sel("hide:")
  of mrHideOthers: sel("hideOtherApplications:")
  of mrShowAll: sel("unhideAllApplications:")
  of mrUndo: sel("undo:")
  of mrRedo: sel("redo:")
  of mrCut: sel("cut:")
  of mrCopy: sel("copy:")
  of mrPaste: sel("paste:")
  of mrSelectAll: sel("selectAll:")
  of mrDelete: sel("delete:")
  of mrMinimize: sel("performMiniaturize:")
  of mrZoom: sel("performZoom:")
  of mrClose: sel("performClose:")
  of mrFullScreen: sel("toggleFullScreen:")
  of mrBringAllToFront: sel("arrangeInFront:")

proc parseAccel(acc: string): tuple[key: string, mods: NSUInteger] =
  let parsed = parseAccelTokens(acc)
  if not parsed.ok:
    return ("", NSUInteger(0))
  var mods = NSUInteger(0)
  if parsed.cmd: mods = mods or ModCommand
  if parsed.shift: mods = mods or ModShift
  if parsed.alt: mods = mods or ModOption
  if parsed.ctrl: mods = mods or ModControl
  result = (parsed.key, mods)

const appRoles = {mrQuit, mrAbout, mrHide, mrHideOthers, mrShowAll,
                  mrBringAllToFront}

proc buildMenu*(items: seq[PlatformMenuItem], target: Id): Id =
  let menu = send0(loadClass("NSMenu"), sel("new"))
  sendVoidBool(menu, sel("setAutoenablesItems:"), false)
  for item in items:
    if item.kind == pmiSeparator:
      sendVoidId(menu, sel("addItem:"),
                 send0(loadClass("NSMenuItem"), sel("separatorItem")))
      continue

    if item.kind == pmiSubmenu:
      let mi = cast[MsgSendInitMenuItem](msgSend)(
        send0(loadClass("NSMenuItem"), sel("alloc")),
        sel("initWithTitle:action:keyEquivalent:"),
        nsString(item.label), cast[SEL](nil), nsString(""))
      let sub = buildMenu(item.submenu, target)
      sendVoidId(mi, sel("setSubmenu:"), sub)
      release(sub)
      sendVoidId(menu, sel("addItem:"), mi)
      release(mi)
      continue

    let custom = item.role == mrNone
    let action = if custom: sel("nimiMenuClicked:") else: roleSelector(item.role)
    let accel = parseAccel(item.accelerator)
    let mi = cast[MsgSendInitMenuItem](msgSend)(
      send0(loadClass("NSMenuItem"), sel("alloc")),
      sel("initWithTitle:action:keyEquivalent:"),
      nsString(item.label), action, nsString(accel.key))
    if accel.key.len > 0:
      sendVoidUInt(mi, sel("setKeyEquivalentModifierMask:"), accel.mods)
    if custom:
      sendVoidId(mi, sel("setTarget:"), target)
      sendVoidInt(mi, sel("setTag:"), int(item.id))
      if not item.enabled:
        sendVoidBool(mi, sel("setEnabled:"), false)
      if item.checked:
        sendVoidInt(mi, sel("setState:"), 1)
    elif item.role in appRoles:
      sendVoidId(mi, sel("setTarget:"), gState.nsApp)
    sendVoidId(menu, sel("addItem:"), mi)
    release(mi)
  result = menu

proc installPlatformMenu*(menu: PlatformMenu, h: MenuHandler) =
  if gState == nil:
    return
  let target = newMenuTarget(h)
  let main = buildMenu(menu.items, target)
  sendVoidId(gState.nsApp, sel("setMainMenu:"), main)
  release(main)
  if gState.appMenuTarget != nil:
    gState.menuTargets.del(gState.appMenuTarget)
    release(gState.appMenuTarget)
  gState.appMenuTarget = target
