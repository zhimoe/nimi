import std/[strutils, unicode, unittest]

import nimi/text/grapheme
import nimi/text/measure
import nimi/text/range

suite "grapheme boundaries":
  test "combining marks stay with their base":
    let text = "e" & Rune(0x0301).toUTF8
    check graphemeBoundaries(text) == @[0, text.len]
    check graphemeStartBefore(text, text.len) == 0
    check graphemeEndAfter(text, 0) == text.len
    check graphemeStartAt(text, 1) == 0

  test "ZWJ emoji sequences and skin tones are single clusters":
    let family = "👨‍👩‍👧‍👦"
    check graphemeBoundaries(family) == @[0, family.len]
    let thumb = "👍🏽"
    check graphemeBoundaries(thumb) == @[0, thumb.len]

  test "regional indicators pair into flags":
    let flags = "🇨🇳🇺🇸"
    check graphemeBoundaries(flags) == @[0, 8, 16]
    check graphemeStartBefore(flags, 16) == 8
    check graphemeEndAfter(flags, 0) == 8

  test "variation selectors extend the previous cluster":
    let heart = "❤️"
    check graphemeBoundaries(heart) == @[0, heart.len]

  test "CRLF is one cluster and controls break separately":
    check graphemeBoundaries("a\r\nb") == @[0, 1, 3, 4]
    check graphemeBoundaries("\n") == @[0, 1]

  test "invalid UTF-8 bytes do not get swallowed":
    let text = "a" & "\xFF" & "b"
    check graphemeBoundaries(text) == @[0, 1, 2, 3]

  test "empty text has one boundary":
    check graphemeBoundaries("") == @[0]

suite "UTF-16 offsets":
  test "ASCII, CJK, and emoji lengths":
    check utf16Length("abc") == 3
    check utf16Length("中文") == 2
    check utf16Length("a😀b") == 4
    check utf16Length("👨‍👩‍👧‍👦") == 11

  test "byte and UTF-16 offsets round-trip":
    let text = "a😀中b"
    check utf16OffsetForUtf8(text, 0) == 0
    check utf16OffsetForUtf8(text, 1) == 1
    check utf16OffsetForUtf8(text, 5) == 3
    check utf16OffsetForUtf8(text, 8) == 4
    check utf16OffsetForUtf8(text, text.len) == 5
    check utf8OffsetForUtf16(text, 0) == 0
    check utf8OffsetForUtf16(text, 1) == 1
    check utf8OffsetForUtf16(text, 3) == 5
    check utf8OffsetForUtf16(text, 4) == 8
    check utf8OffsetForUtf16(text, 5) == text.len

  test "offsets inside a surrogate pair round down":
    let text = "a😀b"
    check utf8OffsetForUtf16(text, 2) == 1
    check utf8OffsetForUtf16(text, 4) == text.len
    check utf16OffsetForUtf8(text, 2) == 1

  test "negative and oversized offsets clamp":
    check utf16OffsetForUtf8("abc", -4) == 0
    check utf16OffsetForUtf8("abc", 99) == 3
    check utf8OffsetForUtf16("abc", -2) == 0
    check utf8OffsetForUtf16("abc", 99) == 3

suite "text ranges":
  test "validity and finish":
    check NoTextRange.valid == false
    check TextRange(location: 2, length: 3).valid
    check TextRange(location: 2, length: 3).finish == 5
    check TextRange(location: -1, length: 3).valid == false

suite "local grapheme stepping and cluster-safe wrapping":
  test "local line stepping matches full graphemeBoundaries across multiline CRLF + emoji":
    let sample = "line1\r\ne" & Rune(0x0301).toUTF8 & "👨‍👩‍👧‍👦\n🇨🇳🇺🇸\r\nend"
    let all = graphemeBoundaries(sample)
    for pos in 0 .. sample.len:
      var expectAt = 0
      var expectBefore = 0
      var expectAfter = sample.len
      var expectCeil = sample.len
      for b in all:
        if b <= pos: expectAt = b
        if b < pos: expectBefore = b
      for b in all:
        if b > pos:
          expectAfter = b
          break
      for b in all:
        if b >= pos:
          expectCeil = b
          break
      check graphemeStartAt(sample, pos) == expectAt
      check graphemeStartBefore(sample, pos) == expectBefore
      check graphemeEndAfter(sample, pos) == expectAfter
      check graphemeCeil(sample, pos) == expectCeil

  test "layoutText and ellipsizeText never split multi-codepoint grapheme clusters":
    let family = "👨‍👩‍👧‍👦"
    let combining = "e" & Rune(0x0301).toUTF8
    let text = family & combining & family
    let layout = layoutText(text, 14, false, maxWidth = 10)
    # Every wrapped line must keep intact grapheme clusters (concatenation equals input).
    var joined = ""
    for line in layout.lines:
      check line.len > 0
      let b = graphemeBoundaries(line)
      check b[^1] == line.len
      joined.add line
    check joined == text
    check layout.lines[0] == family

    let singleW = measureText(family, 14, false).width
    let ellW = measureText("…", 14, false).width
    let truncated = ellipsizeText(text, 14, false, "", singleW + ellW + 1)
    check truncated.endsWith("…")
    let prefix = truncated[0 ..< truncated.len - "…".len]
    # Prefix must end on a valid grapheme cluster boundary of `text`.
    check prefix.len in graphemeBoundaries(text)
