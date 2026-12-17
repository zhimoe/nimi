## Allocation-free JSON syntax validator for hot host->page paths.
##
## Background IPC results and pushed page events are produced by trusted host
## code as JSON strings. Before sending them to JavaScript we only need a
## syntax check (not a JsonNode tree), so this scanner validates RFC 8259
## grammar without allocations. It is used to reject malformed payloads while
## avoiding the full parse + tree allocation of `std/json`.

proc skipWs(s: string, i: var int) {.inline.} =
  while i < s.len and s[i] in {' ', '\t', '\r', '\n'}:
    inc i

proc hexVal(c: char): int {.inline.} =
  if c >= '0' and c <= '9': ord(c) - ord('0')
  elif c >= 'a' and c <= 'f': ord(c) - ord('a') + 10
  elif c >= 'A' and c <= 'F': ord(c) - ord('A') + 10
  else: -1

proc parseString(s: string, i: var int): bool =
  if i >= s.len or s[i] != '"':
    return false
  inc i
  while i < s.len:
    let c = s[i]
    if c == '"':
      inc i
      return true
    if ord(c) < 0x20:
      return false
    if c == '\\':
      inc i
      if i >= s.len:
        return false
      case s[i]
      of '"', '\\', '/', 'b', 'f', 'n', 'r', 't':
        inc i
      of 'u':
        inc i
        if i + 4 > s.len:
          return false
        for k in 0 ..< 4:
          if hexVal(s[i + k]) < 0:
            return false
        inc i, 4
      else:
        return false
    else:
      inc i
  false

proc parseNumber(s: string, i: var int): bool =
  if i < s.len and s[i] == '-':
    inc i
  if i >= s.len:
    return false
  if s[i] == '0':
    inc i
  elif s[i] in {'1'..'9'}:
    inc i
    while i < s.len and s[i] in {'0'..'9'}:
      inc i
  else:
    return false
  if i < s.len and s[i] == '.':
    inc i
    if i >= s.len or s[i] notin {'0'..'9'}:
      return false
    while i < s.len and s[i] in {'0'..'9'}:
      inc i
  if i < s.len and s[i] in {'e', 'E'}:
    inc i
    if i < s.len and s[i] in {'+', '-'}:
      inc i
    if i >= s.len or s[i] notin {'0'..'9'}:
      return false
    while i < s.len and s[i] in {'0'..'9'}:
      inc i
  true

const MaxJsonDepth = 200

proc parseValue(s: string, i: var int, depth: int): bool =
  if depth > MaxJsonDepth:
    return false
  skipWs(s, i)
  if i >= s.len:
    return false
  case s[i]
  of '{':
    inc i
    skipWs(s, i)
    if i < s.len and s[i] == '}':
      inc i
      return true
    while true:
      skipWs(s, i)
      if not parseString(s, i):
        return false
      skipWs(s, i)
      if i >= s.len or s[i] != ':':
        return false
      inc i
      if not parseValue(s, i, depth + 1):
        return false
      skipWs(s, i)
      if i >= s.len:
        return false
      if s[i] == ',':
        inc i
        continue
      if s[i] == '}':
        inc i
        return true
      return false
  of '[':
    inc i
    skipWs(s, i)
    if i < s.len and s[i] == ']':
      inc i
      return true
    while true:
      if not parseValue(s, i, depth + 1):
        return false
      skipWs(s, i)
      if i >= s.len:
        return false
      if s[i] == ',':
        inc i
        continue
      if s[i] == ']':
        inc i
        return true
      return false
  of '"':
    result = parseString(s, i)
  of 't':
    if i + 4 <= s.len and s[i .. i + 3] == "true":
      inc i, 4
      result = true
    else:
      result = false
  of 'f':
    if i + 5 <= s.len and s[i .. i + 4] == "false":
      inc i, 5
      result = true
    else:
      result = false
  of 'n':
    if i + 4 <= s.len and s[i .. i + 3] == "null":
      inc i, 4
      result = true
    else:
      result = false
  else:
    result = parseNumber(s, i)

proc isValidJsonFast*(s: string): bool =
  ## True when `s` is a single valid JSON value (optionally surrounded by
  ## whitespace). No heap allocations are performed.
  if s.len == 0:
    return false
  var i = 0
  skipWs(s, i)
  if not parseValue(s, i, 0):
    return false
  skipWs(s, i)
  i == s.len
