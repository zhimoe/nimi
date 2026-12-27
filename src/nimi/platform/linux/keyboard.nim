## Shared GDK key translation. Included by both GTK backends.
const
  GdkShiftMask = 1'u32 shl 0
  GdkControlMask = 1'u32 shl 2
  GdkMod1Mask = 1'u32 shl 3
  GdkSuperMask = 1'u32 shl 26
  GdkMetaMask = 1'u32 shl 28

let keyNames = {
  0xff08'u32: "backspace",
  0xff09'u32: "tab",
  0xff0d'u32: "enter",
  0xff8d'u32: "enter",
  0xff1b'u32: "escape",
  0x0020'u32: "space",
  0xff55'u32: "pageup",
  0xff56'u32: "pagedown",
  0xff57'u32: "end",
  0xff50'u32: "home",
  0xff51'u32: "left",
  0xff52'u32: "up",
  0xff53'u32: "right",
  0xff54'u32: "down",
  0xff63'u32: "insert",
  0xffff'u32: "delete",
}.toTable

proc keyName(keyval: cuint): string =
  if keyNames.hasKey(uint32(keyval)):
    return keyNames[uint32(keyval)]
  if keyval >= 0xffbe'u32 and keyval <= 0xffd7'u32:
    return "f" & $(int(keyval) - 0xffbe + 1)
  let unicode = gdk_keyval_to_unicode(keyval)
  if unicode >= 32 and unicode != 127 and unicode <= 0x10ffff:
    try:
      result = $Rune(unicode)
    except ValueError:
      result = ""

proc modifiersFrom(state: cuint): uint32 =
  if (state and GdkShiftMask) != 0: result = result or KeyShift
  if (state and GdkControlMask) != 0: result = result or KeyControl
  if (state and GdkMod1Mask) != 0: result = result or KeyAlt
  if (state and (GdkSuperMask or GdkMetaMask)) != 0:
    result = result or KeyCommand
