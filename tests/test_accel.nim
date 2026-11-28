import std/unittest

import nimi/platform/accel

suite "shared accelerator tokenizer":
  test "parses modifiers, single keys, and function keys":
    let a = parseAccelTokens("cmd+alt+H")
    check a.ok and a.cmd and a.alt and not a.ctrl and not a.shift
    check a.key == "h" and a.fnIndex == 0

    let f = parseAccelTokens("ctrl+shift+F12")
    check f.ok and f.ctrl and f.shift and f.fnIndex == 12

    let single = parseAccelTokens("q")
    check single.ok and single.key == "q"

  test "rejects missing keys, duplicate keys, and out-of-range function keys":
    for invalid in ["", "ctrl", "ctrl+", "ctrl+a+b", "f0", "f25"]:
      check not parseAccelTokens(invalid).ok
