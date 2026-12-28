## UTF-8 decoding helpers, UTF-16 offset conversion, and a pragmatic UAX #29
## grapheme-cluster subset. The subset covers combining marks, variation
## selectors, emoji modifiers, ZWJ sequences, regional-indicator pairs, and
## CRLF. It deliberately avoids a full Unicode property database.

type
  DecodedRune = object
    code: int32
    size: int

proc decodeRune(text: string, index: int): DecodedRune =
  ## Invalid bytes decode as a one-byte rune with code -1 so callers never
  ## split at a byte that does not begin a code point.
  if index < 0 or index >= text.len:
    return
  let b0 = uint8(text[index])
  if b0 < 0x80'u8:
    return DecodedRune(code: int32(b0), size: 1)
  if b0 >= 0xC2'u8 and b0 <= 0xDF'u8:
    if index + 1 < text.len and (uint8(text[index + 1]) and 0xC0'u8) == 0x80'u8:
      return DecodedRune(
        code: (int32(b0 and 0x1F'u8) shl 6) or
              int32(uint8(text[index + 1]) and 0x3F'u8),
        size: 2)
  elif b0 >= 0xE0'u8 and b0 <= 0xEF'u8:
    if index + 2 < text.len and
        (uint8(text[index + 1]) and 0xC0'u8) == 0x80'u8 and
        (uint8(text[index + 2]) and 0xC0'u8) == 0x80'u8:
      let code = (int32(b0 and 0x0F'u8) shl 12) or
                 (int32(uint8(text[index + 1]) and 0x3F'u8) shl 6) or
                 int32(uint8(text[index + 2]) and 0x3F'u8)
      if code >= 0x800 and not (code >= 0xD800 and code <= 0xDFFF):
        return DecodedRune(code: code, size: 3)
  elif b0 >= 0xF0'u8 and b0 <= 0xF4'u8:
    if index + 3 < text.len and
        (uint8(text[index + 1]) and 0xC0'u8) == 0x80'u8 and
        (uint8(text[index + 2]) and 0xC0'u8) == 0x80'u8 and
        (uint8(text[index + 3]) and 0xC0'u8) == 0x80'u8:
      let code = (int32(b0 and 0x07'u8) shl 18) or
                 (int32(uint8(text[index + 1]) and 0x3F'u8) shl 12) or
                 (int32(uint8(text[index + 2]) and 0x3F'u8) shl 6) or
                 int32(uint8(text[index + 3]) and 0x3F'u8)
      if code >= 0x10000 and code <= 0x10FFFF:
        return DecodedRune(code: code, size: 4)
  DecodedRune(code: -1, size: 1)

proc between(value: int32, low, high: int32): bool {.inline.} =
  value >= low and value <= high

const
  ExtendRanges = [
    (0x0300'i32, 0x036F'i32), (0x0483'i32, 0x0489'i32), (0x0591'i32, 0x05BD'i32),
    (0x05BF'i32, 0x05BF'i32), (0x05C1'i32, 0x05C2'i32), (0x05C4'i32, 0x05C5'i32),
    (0x05C7'i32, 0x05C7'i32), (0x0610'i32, 0x061A'i32), (0x064B'i32, 0x065F'i32),
    (0x0670'i32, 0x0670'i32), (0x06D6'i32, 0x06DC'i32), (0x06DF'i32, 0x06E4'i32),
    (0x06E7'i32, 0x06E8'i32), (0x06EA'i32, 0x06ED'i32), (0x0711'i32, 0x0711'i32),
    (0x0730'i32, 0x074A'i32), (0x07A6'i32, 0x07B0'i32), (0x07EB'i32, 0x07F3'i32),
    (0x0816'i32, 0x0819'i32), (0x081B'i32, 0x0823'i32), (0x0825'i32, 0x0827'i32),
    (0x0829'i32, 0x082D'i32), (0x0859'i32, 0x085B'i32), (0x08D3'i32, 0x08E1'i32),
    (0x08E3'i32, 0x0902'i32), (0x093A'i32, 0x093A'i32), (0x093C'i32, 0x093C'i32),
    (0x0941'i32, 0x0948'i32), (0x094D'i32, 0x094D'i32), (0x0951'i32, 0x0957'i32),
    (0x0962'i32, 0x0963'i32), (0x0981'i32, 0x0981'i32), (0x09BC'i32, 0x09BC'i32),
    (0x09C1'i32, 0x09C4'i32), (0x09CD'i32, 0x09CD'i32), (0x09E2'i32, 0x09E3'i32),
    (0x0A01'i32, 0x0A02'i32), (0x0A3C'i32, 0x0A3C'i32), (0x0A41'i32, 0x0A42'i32),
    (0x0A47'i32, 0x0A48'i32), (0x0A4B'i32, 0x0A4D'i32), (0x0A51'i32, 0x0A51'i32),
    (0x0A70'i32, 0x0A71'i32), (0x0A75'i32, 0x0A75'i32), (0x0A81'i32, 0x0A82'i32),
    (0x0ABC'i32, 0x0ABC'i32), (0x0AC1'i32, 0x0AC5'i32), (0x0AC7'i32, 0x0AC8'i32),
    (0x0ACD'i32, 0x0ACD'i32), (0x0AE2'i32, 0x0AE3'i32), (0x0B01'i32, 0x0B01'i32),
    (0x0B3C'i32, 0x0B3C'i32), (0x0B3F'i32, 0x0B3F'i32), (0x0B41'i32, 0x0B44'i32),
    (0x0B4D'i32, 0x0B4D'i32), (0x0B56'i32, 0x0B56'i32), (0x0B62'i32, 0x0B63'i32),
    (0x0B82'i32, 0x0B82'i32), (0x0BC0'i32, 0x0BC0'i32), (0x0BCD'i32, 0x0BCD'i32),
    (0x0C00'i32, 0x0C00'i32), (0x0C04'i32, 0x0C04'i32), (0x0C3E'i32, 0x0C40'i32),
    (0x0C46'i32, 0x0C48'i32), (0x0C4A'i32, 0x0C4D'i32), (0x0C55'i32, 0x0C56'i32),
    (0x0C62'i32, 0x0C63'i32), (0x0C81'i32, 0x0C81'i32), (0x0CBC'i32, 0x0CBC'i32),
    (0x0CBF'i32, 0x0CBF'i32), (0x0CC6'i32, 0x0CC6'i32), (0x0CCC'i32, 0x0CCD'i32),
    (0x0CE2'i32, 0x0CE3'i32), (0x0D00'i32, 0x0D01'i32), (0x0D3B'i32, 0x0D3C'i32),
    (0x0D41'i32, 0x0D44'i32), (0x0D4D'i32, 0x0D4D'i32), (0x0D62'i32, 0x0D63'i32),
    (0x0D81'i32, 0x0D81'i32), (0x0DCA'i32, 0x0DCA'i32), (0x0DD2'i32, 0x0DD4'i32),
    (0x0DD6'i32, 0x0DD6'i32), (0x0E31'i32, 0x0E31'i32), (0x0E34'i32, 0x0E3A'i32),
    (0x0E47'i32, 0x0E4E'i32), (0x0EB1'i32, 0x0EB1'i32), (0x0EB4'i32, 0x0EBC'i32),
    (0x0EC8'i32, 0x0ECD'i32), (0x0F18'i32, 0x0F19'i32), (0x0F35'i32, 0x0F35'i32),
    (0x0F37'i32, 0x0F37'i32), (0x0F39'i32, 0x0F39'i32), (0x0F71'i32, 0x0F7E'i32),
    (0x0F80'i32, 0x0F84'i32), (0x0F86'i32, 0x0F87'i32), (0x0F8D'i32, 0x0F97'i32),
    (0x0F99'i32, 0x0FBC'i32), (0x0FC6'i32, 0x0FC6'i32), (0x102D'i32, 0x1030'i32),
    (0x1032'i32, 0x1037'i32), (0x1039'i32, 0x103A'i32), (0x103D'i32, 0x103E'i32),
    (0x1058'i32, 0x1059'i32), (0x105E'i32, 0x1060'i32), (0x1071'i32, 0x1074'i32),
    (0x1082'i32, 0x1082'i32), (0x1085'i32, 0x1086'i32), (0x108D'i32, 0x108D'i32),
    (0x109D'i32, 0x109D'i32), (0x135D'i32, 0x135F'i32), (0x1712'i32, 0x1714'i32),
    (0x1732'i32, 0x1734'i32), (0x1752'i32, 0x1753'i32), (0x1772'i32, 0x1773'i32),
    (0x17B4'i32, 0x17B5'i32), (0x17B7'i32, 0x17BD'i32), (0x17C6'i32, 0x17C6'i32),
    (0x17C9'i32, 0x17D3'i32), (0x17DD'i32, 0x17DD'i32), (0x180B'i32, 0x180D'i32),
    (0x18A9'i32, 0x18A9'i32), (0x1920'i32, 0x1922'i32), (0x1927'i32, 0x1928'i32),
    (0x1932'i32, 0x1932'i32), (0x1939'i32, 0x193B'i32), (0x1A17'i32, 0x1A18'i32),
    (0x1A1B'i32, 0x1A1B'i32), (0x1A56'i32, 0x1A56'i32), (0x1A58'i32, 0x1A5E'i32),
    (0x1A60'i32, 0x1A60'i32), (0x1A62'i32, 0x1A62'i32), (0x1A65'i32, 0x1A6C'i32),
    (0x1A73'i32, 0x1A7C'i32), (0x1A7F'i32, 0x1A7F'i32), (0x1AB0'i32, 0x1AFF'i32),
    (0x1B00'i32, 0x1B03'i32), (0x1B34'i32, 0x1B34'i32), (0x1B36'i32, 0x1B3A'i32),
    (0x1B3C'i32, 0x1B3C'i32), (0x1B42'i32, 0x1B42'i32), (0x1B6B'i32, 0x1B73'i32),
    (0x1B80'i32, 0x1B81'i32), (0x1BA2'i32, 0x1BA5'i32), (0x1BA8'i32, 0x1BA9'i32),
    (0x1BAB'i32, 0x1BAD'i32), (0x1BE6'i32, 0x1BE6'i32), (0x1BE8'i32, 0x1BE9'i32),
    (0x1BED'i32, 0x1BED'i32), (0x1BEF'i32, 0x1BF1'i32), (0x1C2C'i32, 0x1C33'i32),
    (0x1C36'i32, 0x1C37'i32), (0x1CD0'i32, 0x1CD2'i32), (0x1CD4'i32, 0x1CE0'i32),
    (0x1CE2'i32, 0x1CE8'i32), (0x1CED'i32, 0x1CED'i32), (0x1CF4'i32, 0x1CF4'i32),
    (0x1CF8'i32, 0x1CF9'i32), (0x1DC0'i32, 0x1DFF'i32), (0x200C'i32, 0x200C'i32),
    (0x20D0'i32, 0x20F0'i32), (0x2CEF'i32, 0x2CF1'i32), (0x2D7F'i32, 0x2D7F'i32),
    (0x2DE0'i32, 0x2DFF'i32), (0x302A'i32, 0x302D'i32), (0x3099'i32, 0x309A'i32),
    (0xA66F'i32, 0xA66F'i32), (0xA674'i32, 0xA67D'i32), (0xA69E'i32, 0xA69F'i32),
    (0xA6F0'i32, 0xA6F1'i32), (0xA802'i32, 0xA802'i32), (0xA806'i32, 0xA806'i32),
    (0xA80B'i32, 0xA80B'i32), (0xA825'i32, 0xA826'i32), (0xA8C4'i32, 0xA8C5'i32),
    (0xA8E0'i32, 0xA8F1'i32), (0xA926'i32, 0xA92D'i32), (0xA947'i32, 0xA951'i32),
    (0xA980'i32, 0xA982'i32), (0xA9B3'i32, 0xA9B3'i32), (0xA9B6'i32, 0xA9B9'i32),
    (0xA9BC'i32, 0xA9BC'i32), (0xA9E5'i32, 0xA9E5'i32), (0xAA29'i32, 0xAA2E'i32),
    (0xAA31'i32, 0xAA32'i32), (0xAA35'i32, 0xAA36'i32), (0xAA43'i32, 0xAA43'i32),
    (0xAA4C'i32, 0xAA4C'i32), (0xAAB0'i32, 0xAAB0'i32), (0xAAB2'i32, 0xAAB4'i32),
    (0xAAB7'i32, 0xAAB8'i32), (0xAABE'i32, 0xAABF'i32), (0xAAC1'i32, 0xAAC1'i32),
    (0xAAEC'i32, 0xAAED'i32), (0xAAF6'i32, 0xAAF6'i32), (0xABE5'i32, 0xABE5'i32),
    (0xABE8'i32, 0xABE8'i32), (0xABED'i32, 0xABED'i32), (0xFB1E'i32, 0xFB1E'i32),
    (0xFE00'i32, 0xFE0F'i32), (0xFE20'i32, 0xFE2F'i32), (0x101FD'i32, 0x101FD'i32),
    (0x102E0'i32, 0x102E0'i32), (0x10376'i32, 0x1037A'i32), (0x10A01'i32, 0x10A03'i32),
    (0x10A05'i32, 0x10A06'i32), (0x10A0C'i32, 0x10A0F'i32), (0x10A38'i32, 0x10A3A'i32),
    (0x10A3F'i32, 0x10A3F'i32), (0x10AE5'i32, 0x10AE6'i32), (0x10D24'i32, 0x10D27'i32),
    (0x10EAB'i32, 0x10EAC'i32), (0x10F46'i32, 0x10F50'i32), (0x11001'i32, 0x11001'i32),
    (0x11038'i32, 0x11046'i32), (0x1107F'i32, 0x11081'i32), (0x110B3'i32, 0x110B6'i32),
    (0x110B9'i32, 0x110BA'i32), (0x110C2'i32, 0x110C2'i32), (0x11100'i32, 0x11102'i32),
    (0x11127'i32, 0x1112B'i32), (0x1112D'i32, 0x11134'i32), (0x11173'i32, 0x11173'i32),
    (0x11180'i32, 0x11181'i32), (0x111B6'i32, 0x111BE'i32), (0x111C9'i32, 0x111CC'i32),
    (0x111CF'i32, 0x111CF'i32), (0x1122F'i32, 0x11231'i32), (0x11234'i32, 0x11234'i32),
    (0x11236'i32, 0x11237'i32), (0x1123E'i32, 0x1123E'i32), (0x112DF'i32, 0x112DF'i32),
    (0x112E3'i32, 0x112EA'i32), (0x11300'i32, 0x11301'i32), (0x1133B'i32, 0x1133C'i32),
    (0x11340'i32, 0x11340'i32), (0x11366'i32, 0x1136C'i32), (0x11370'i32, 0x11374'i32),
    (0x11438'i32, 0x1143F'i32), (0x11442'i32, 0x11444'i32), (0x11446'i32, 0x11446'i32),
    (0x1145E'i32, 0x1145E'i32), (0x114B3'i32, 0x114B8'i32), (0x114BA'i32, 0x114BA'i32),
    (0x114BF'i32, 0x114C0'i32), (0x114C2'i32, 0x114C3'i32), (0x115B2'i32, 0x115B5'i32),
    (0x115BC'i32, 0x115BD'i32), (0x115BF'i32, 0x115C0'i32), (0x115DC'i32, 0x115DD'i32),
    (0x11633'i32, 0x1163A'i32), (0x1163D'i32, 0x1163D'i32), (0x1163F'i32, 0x11640'i32),
    (0x116AB'i32, 0x116AB'i32), (0x116AD'i32, 0x116AD'i32), (0x116B0'i32, 0x116B5'i32),
    (0x116B7'i32, 0x116B7'i32), (0x1171D'i32, 0x1171F'i32), (0x11722'i32, 0x11725'i32),
    (0x11727'i32, 0x1172B'i32), (0x1182F'i32, 0x11837'i32), (0x11839'i32, 0x1183A'i32),
    (0x1193B'i32, 0x1193C'i32), (0x1193E'i32, 0x1193E'i32), (0x11943'i32, 0x11943'i32),
    (0x119D4'i32, 0x119D7'i32), (0x119DA'i32, 0x119DB'i32), (0x119E0'i32, 0x119E0'i32),
    (0x11A01'i32, 0x11A0A'i32), (0x11A33'i32, 0x11A38'i32), (0x11A3B'i32, 0x11A3E'i32),
    (0x11A47'i32, 0x11A47'i32), (0x11A51'i32, 0x11A56'i32), (0x11A59'i32, 0x11A5B'i32),
    (0x11A8A'i32, 0x11A96'i32), (0x11A98'i32, 0x11A99'i32), (0x11C30'i32, 0x11C36'i32),
    (0x11C38'i32, 0x11C3D'i32), (0x11C3F'i32, 0x11C3F'i32), (0x11C92'i32, 0x11CA7'i32),
    (0x11CAA'i32, 0x11CB0'i32), (0x11CB2'i32, 0x11CB3'i32), (0x11CB5'i32, 0x11CB6'i32),
    (0x11D31'i32, 0x11D36'i32), (0x11D3A'i32, 0x11D3A'i32), (0x11D3C'i32, 0x11D3D'i32),
    (0x11D3F'i32, 0x11D45'i32), (0x11D47'i32, 0x11D47'i32), (0x11D90'i32, 0x11D91'i32),
    (0x11D95'i32, 0x11D95'i32), (0x11D97'i32, 0x11D97'i32), (0x11EF3'i32, 0x11EF4'i32),
    (0x16AF0'i32, 0x16AF4'i32), (0x16B30'i32, 0x16B36'i32), (0x16F4F'i32, 0x16F4F'i32),
    (0x16F8F'i32, 0x16F92'i32), (0x16FE4'i32, 0x16FE4'i32), (0x1BC9D'i32, 0x1BC9E'i32),
    (0x1D165'i32, 0x1D169'i32), (0x1D16D'i32, 0x1D172'i32), (0x1D17B'i32, 0x1D182'i32),
    (0x1D185'i32, 0x1D18B'i32), (0x1D1AA'i32, 0x1D1AD'i32), (0x1D242'i32, 0x1D244'i32),
    (0x1DA00'i32, 0x1DA36'i32), (0x1DA3B'i32, 0x1DA6C'i32), (0x1DA75'i32, 0x1DA75'i32),
    (0x1DA84'i32, 0x1DA84'i32), (0x1DA9B'i32, 0x1DA9F'i32), (0x1DAA1'i32, 0x1DAAF'i32),
    (0x1E000'i32, 0x1E02A'i32), (0x1E130'i32, 0x1E136'i32), (0x1E2EC'i32, 0x1E2EF'i32),
    (0x1E8D0'i32, 0x1E8D6'i32), (0x1E944'i32, 0x1E94A'i32), (0x1F3FB'i32, 0x1F3FF'i32),
    (0xE0020'i32, 0xE007F'i32), (0xE0100'i32, 0xE01EF'i32),
  ]

static:
  for i in 0 ..< ExtendRanges.len:
    doAssert ExtendRanges[i][0] <= ExtendRanges[i][1]
    if i + 1 < ExtendRanges.len:
      doAssert ExtendRanges[i][1] < ExtendRanges[i + 1][0]

proc isExtend(cp: int32): bool =
  ## Extend + ZWNJ + emoji modifiers + variation selectors via binary search.
  if cp < 0x0300:
    return false
  var lo = 0
  var hi = ExtendRanges.high
  while lo <= hi:
    let mid = (lo + hi) shr 1
    let r = ExtendRanges[mid]
    if cp < r[0]:
      hi = mid - 1
    elif cp > r[1]:
      lo = mid + 1
    else:
      return true
  false

proc isRegionalIndicator(cp: int32): bool =
  between(cp, 0x1F1E6, 0x1F1FF)

proc isPictographic(cp: int32): bool =
  between(cp, 0x1F000, 0x1FAFF) or between(cp, 0x2600, 0x27BF) or
  between(cp, 0x2B00, 0x2BFF) or between(cp, 0x2190, 0x21FF) or
  between(cp, 0x2300, 0x23FF) or between(cp, 0x25A0, 0x25FF) or
  between(cp, 0x2900, 0x297F) or cp == 0x00A9 or cp == 0x00AE or
  cp == 0x203C or cp == 0x2049 or cp == 0x2122 or cp == 0x2139 or
  cp == 0x3030 or cp == 0x303D or cp == 0x3297 or cp == 0x3299

proc isControl(cp: int32): bool =
  cp >= 0 and (cp <= 0x1F or between(cp, 0x7F, 0x9F) or
    cp == 0x2028 or cp == 0x2029)

proc graphemeBoundaries*(text: string): seq[int] =
  ## Byte offsets where a new grapheme cluster starts, always including 0 and
  ## text.len. Invalid UTF-8 bytes each form their own cluster.
  if text.len == 0:
    return @[0]
  result = newSeqOfCap[int](text.len + 1)
  result.add 0
  var index = 0
  var previous: DecodedRune
  var hasPrevious = false
  var regionalRun = 0
  while index < text.len:
    let b0 = uint8(text[index])
    if b0 < 0x80'u8:
      if hasPrevious:
        if not (previous.code == 0x0D and b0 == 0x0A'u8):
          result.add index
      regionalRun = 0
      previous = DecodedRune(code: int32(b0), size: 1)
      hasPrevious = true
      inc index
      continue
    let current = decodeRune(text, index)
    var boundary = true
    if hasPrevious:
      let prev = previous.code
      if prev == 0x0D and current.code == 0x0A:
        boundary = false
      elif isControl(prev) or isControl(current.code):
        boundary = true
      elif isExtend(current.code) or current.code == 0x200D:
        boundary = false
      elif prev == 0x200D and
          (isExtend(current.code) or isPictographic(current.code)):
        boundary = false
      elif isRegionalIndicator(prev) and isRegionalIndicator(current.code):
        boundary = regionalRun mod 2 == 0
    if boundary and index > 0:
      result.add index
    if isRegionalIndicator(current.code):
      inc regionalRun
    else:
      regionalRun = 0
    previous = current
    hasPrevious = true
    index += max(1, current.size)
  if result[^1] != text.len:
    result.add text.len

proc localLineSlice(text: string, offset: int): tuple[start, finish: int] =
  ## Restrict single-step grapheme boundary scans to the enclosing line(s)
  ## around `offset`. LF (`\n`) always breaks a grapheme cluster after itself
  ## (UAX #29 GB4), so boundaries inside the slice match full-text boundaries
  ## identically while avoiding O(docLen) scans on large documents.
  let limit = max(0, min(offset, text.len))
  var lineStart = 0
  if limit > 0:
    var i = limit - 1
    if text[i] == '\n':
      dec i
    while i >= 0:
      if text[i] == '\n':
        lineStart = i + 1
        break
      dec i
  var lineEnd = text.len
  var j = limit
  while j < text.len:
    if text[j] == '\n':
      lineEnd = j + 1
      break
    inc j
  (lineStart, lineEnd)

proc graphemeStartAt*(text: string, offset: int): int =
  ## Largest cluster boundary at or before `offset`.
  let limit = max(0, min(offset, text.len))
  if limit == 0 or limit == text.len:
    return limit
  let cur = uint8(text[limit])
  let prev = uint8(text[limit - 1])
  if cur < 0x80'u8 and prev < 0x80'u8 and not (prev == 0x0D'u8 and cur == 0x0A'u8):
    return limit
  let (lineStart, lineEnd) = localLineSlice(text, limit)
  let localLimit = limit - lineStart
  result = lineStart
  for boundary in graphemeBoundaries(text[lineStart ..< lineEnd]):
    if boundary <= localLimit: result = lineStart + boundary
    else: break

proc graphemeStartBefore*(text: string, offset: int): int =
  ## Largest cluster boundary strictly before `offset`.
  let limit = max(0, min(offset, text.len))
  if limit == 0:
    return 0
  let prev = uint8(text[limit - 1])
  if prev < 0x80'u8:
    if prev == 0x0A'u8 and limit >= 2 and uint8(text[limit - 2]) == 0x0D'u8:
      return limit - 2
    return limit - 1
  let (lineStart, lineEnd) = localLineSlice(text, limit)
  let localLimit = limit - lineStart
  result = lineStart
  for boundary in graphemeBoundaries(text[lineStart ..< lineEnd]):
    if boundary < localLimit: result = lineStart + boundary
    else: break

proc graphemeEndAfter*(text: string, offset: int): int =
  ## Smallest cluster boundary strictly after `offset`.
  let limit = max(0, min(offset, text.len))
  if limit >= text.len:
    return text.len
  let cur = uint8(text[limit])
  if cur < 0x80'u8:
    if cur == 0x0D'u8 and limit + 1 < text.len and uint8(text[limit + 1]) == 0x0A'u8:
      return limit + 2
    if limit + 1 == text.len or uint8(text[limit + 1]) < 0x80'u8:
      return limit + 1
  let (lineStart, lineEnd) = localLineSlice(text, limit)
  let localLimit = limit - lineStart
  for boundary in graphemeBoundaries(text[lineStart ..< lineEnd]):
    if boundary > localLimit:
      return lineStart + boundary
  lineEnd

proc graphemeCeil*(text: string, offset: int): int =
  ## Smallest cluster boundary at or after `offset`.
  let limit = max(0, min(offset, text.len))
  if limit == 0 or limit == text.len:
    return limit
  let cur = uint8(text[limit])
  let prev = uint8(text[limit - 1])
  if cur < 0x80'u8 and prev < 0x80'u8 and not (prev == 0x0D'u8 and cur == 0x0A'u8):
    return limit
  let (lineStart, lineEnd) = localLineSlice(text, limit)
  let localLimit = limit - lineStart
  for boundary in graphemeBoundaries(text[lineStart ..< lineEnd]):
    if boundary >= localLimit:
      return lineStart + boundary
  lineEnd

proc utf16Length*(text: string): int =
  ## UTF-16 code units, matching AppKit's NSRange coordinates.
  var index = 0
  while index < text.len:
    let rune = decodeRune(text, index)
    result += (if rune.code > 0xFFFF: 2 else: 1)
    index += max(1, rune.size)

proc utf8OffsetForUtf16*(text: string, location: int): int =
  ## Round down when a UTF-16 offset falls inside a surrogate pair.
  if location <= 0:
    return 0
  var index = 0
  var units = 0
  while index < text.len:
    let rune = decodeRune(text, index)
    let width = if rune.code > 0xFFFF: 2 else: 1
    if units + width > location:
      return index
    units += width
    index += max(1, rune.size)
    if units == location:
      return index
  text.len

proc utf16OffsetForUtf8*(text: string, offset: int): int =
  ## Round down when `offset` points inside a multi-byte code point.
  let limit = max(0, min(offset, text.len))
  var index = 0
  while index < text.len:
    let rune = decodeRune(text, index)
    let width = max(1, rune.size)
    if index + width > limit:
      return result
    result += (if rune.code > 0xFFFF: 2 else: 1)
    index += width
  result
