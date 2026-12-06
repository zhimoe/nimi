## Shared accelerator / shortcut string tokenizer used across all platform backends.

import std/strutils

type
  ParsedAccel* = object
    ok*: bool
    error*: string
    cmd*, ctrl*, shift*, alt*: bool
    key*: string
    fnIndex*: int ## 1..24 for F1..F24; -1 when F<n> is out of range; 0 otherwise.

proc parseAccelTokens*(text: string): ParsedAccel =
  if text.len == 1 and text[0] != '+':
    result.key = text.toLowerAscii()
    result.ok = true
    return

  var found = false
  var work = text
  var trailingPlus = false
  if work.len >= 3 and work.endsWith("++"):
    work = work[0 ..< work.len - 2]
    trailingPlus = true
  for rawToken in work.split('+'):
    let part = rawToken.strip().toLowerAscii()
    case part
    of "cmd", "command", "super", "meta":
      result.cmd = true
    of "ctrl", "control":
      result.ctrl = true
    of "shift":
      result.shift = true
    of "alt", "option":
      result.alt = true
    else:
      if found or part.len == 0:
        result.error = "Invalid menu shortcut: " & text
        result.ok = false
        return
      found = true
      result.key = part
      if part.len >= 2 and part[0] == 'f':
        var allDigits = true
        for i in 1 ..< part.len:
          if part[i] notin {'0'..'9'}:
            allDigits = false
            break
        if allDigits:
          var n = 0
          try: n = parseInt(part[1 .. ^1])
          except ValueError: n = -1
          if n in 1 .. 24:
            result.fnIndex = n
          else:
            result.fnIndex = -1
            result.error = "Invalid function key: " & text
            result.ok = false
            return

  if trailingPlus:
    if found:
      result.error = "Invalid menu shortcut: " & text
      result.ok = false
      return
    found = true
    result.key = "+"

  if not found:
    result.error = "Shortcut has no key: " & text
    result.ok = false
    return
  result.ok = true
