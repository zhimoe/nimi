## Pure-Nim cryptographic verification primitives for `nimi/updater`:
## - FIPS 180-4 SHA-256 (file & payload integrity)
## - FIPS 180-4 SHA-512 (Ed25519 digest)
## - RFC 8032 Ed25519 signature verification (TweetNaCl 16-limb GF(2^255-19))
##
## Zero external C/OpenSSL dependencies; identical across macOS, Windows, Linux.

import std/[bitops, os, strutils]

const
  Sha256K: array[64, uint32] = [
    0x428a2f98'u32, 0x71374491'u32, 0xb5c0fbcf'u32, 0xe9b5dba5'u32,
    0x3956c25b'u32, 0x59f111f1'u32, 0x923f82a4'u32, 0xab1c5ed5'u32,
    0xd807aa98'u32, 0x12835b01'u32, 0x243185be'u32, 0x550c7dc3'u32,
    0x72be5d74'u32, 0x80deb1fe'u32, 0x9bdc06a7'u32, 0xc19bf174'u32,
    0xe49b69c1'u32, 0xefbe4786'u32, 0x0fc19dc6'u32, 0x240ca1cc'u32,
    0x2de92c6f'u32, 0x4a7484aa'u32, 0x5cb0a9dc'u32, 0x76f988da'u32,
    0x983e5152'u32, 0xa831c66d'u32, 0xb00327c8'u32, 0xbf597fc7'u32,
    0xc6e00bf3'u32, 0xd5a79147'u32, 0x06ca6351'u32, 0x14292967'u32,
    0x27b70a85'u32, 0x2e1b2138'u32, 0x4d2c6dfc'u32, 0x53380d13'u32,
    0x650a7354'u32, 0x766a0abb'u32, 0x81c2c92e'u32, 0x92722c85'u32,
    0xa2bfe8a1'u32, 0xa81a664b'u32, 0xc24b8b70'u32, 0xc76c51a3'u32,
    0xd192e819'u32, 0xd6990624'u32, 0xf40e3585'u32, 0x106aa070'u32,
    0x19a4c116'u32, 0x1e376c08'u32, 0x2748774c'u32, 0x34b0bcb5'u32,
    0x391c0cb3'u32, 0x4ed8aa4a'u32, 0x5b9cca4f'u32, 0x682e6ff3'u32,
    0x748f82ee'u32, 0x78a5636f'u32, 0x84c87814'u32, 0x8cc70208'u32,
    0x90befffa'u32, 0xa4506ceb'u32, 0xbef9a3f7'u32, 0xc67178f2'u32,
  ]

  Sha512K: array[80, uint64] = [
    0x428a2f98d728ae22'u64, 0x7137449123ef65cd'u64, 0xb5c0fbcfec4d3b2f'u64, 0xe9b5dba58189dbbc'u64,
    0x3956c25bf348b538'u64, 0x59f111f1b605d019'u64, 0x923f82a4af194f9b'u64, 0xab1c5ed5da6d8118'u64,
    0xd807aa98a3030242'u64, 0x12835b0145706fbe'u64, 0x243185be4ee4b28c'u64, 0x550c7dc3d5ffb4e2'u64,
    0x72be5d74f27b896f'u64, 0x80deb1fe3b1696b1'u64, 0x9bdc06a725c71235'u64, 0xc19bf174cf692694'u64,
    0xe49b69c19ef14ad2'u64, 0xefbe4786384f25e3'u64, 0x0fc19dc68b8cd5b5'u64, 0x240ca1cc77ac9c65'u64,
    0x2de92c6f592b0275'u64, 0x4a7484aa6ea6e483'u64, 0x5cb0a9dcbd41fbd4'u64, 0x76f988da831153b5'u64,
    0x983e5152ee66dfab'u64, 0xa831c66d2db43210'u64, 0xb00327c898fb213f'u64, 0xbf597fc7beef0ee4'u64,
    0xc6e00bf33da88fc2'u64, 0xd5a79147930aa725'u64, 0x06ca6351e003826f'u64, 0x142929670a0e6e70'u64,
    0x27b70a8546d22ffc'u64, 0x2e1b21385c26c926'u64, 0x4d2c6dfc5ac42aed'u64, 0x53380d139d95b3df'u64,
    0x650a73548baf63de'u64, 0x766a0abb3c77b2a8'u64, 0x81c2c92e47edaee6'u64, 0x92722c851482353b'u64,
    0xa2bfe8a14cf10364'u64, 0xa81a664bbc423001'u64, 0xc24b8b70d0f89791'u64, 0xc76c51a30654be30'u64,
    0xd192e819d6ef5218'u64, 0xd69906245565a910'u64, 0xf40e35855771202a'u64, 0x106aa07032bbd1b8'u64,
    0x19a4c116b8d2d0c8'u64, 0x1e376c085141ab53'u64, 0x2748774cdf8eeb99'u64, 0x34b0bcb5e19b48a8'u64,
    0x391c0cb3c5c95a63'u64, 0x4ed8aa4ae3418acb'u64, 0x5b9cca4f7763e373'u64, 0x682e6ff3d6b2b8a3'u64,
    0x748f82ee5defb2fc'u64, 0x78a5636f43172f60'u64, 0x84c87814a1f0ab72'u64, 0x8cc702081a6439ec'u64,
    0x90befffa23631e28'u64, 0xa4506cebde82bde9'u64, 0xbef9a3f7b2c67915'u64, 0xc67178f2e372532b'u64,
    0xca273eceea26619c'u64, 0xd186b8c721c0c207'u64, 0xeada7dd6cde0eb1e'u64, 0xf57d4f7fee6ed178'u64,
    0x06f067aa72176fba'u64, 0x0a637dc5a2c898a6'u64, 0x113f9804bef90dae'u64, 0x1b710b35131c471b'u64,
    0x28db77f523047d84'u64, 0x32caab7b40c72493'u64, 0x3c9ebe0a15c9bebc'u64, 0x431d67c49c100d4c'u64,
    0x4cc5d4becb3e42b6'u64, 0x597f299cfc657e2a'u64, 0x5fcb6fab3ad6faec'u64, 0x6c44198c4a475817'u64,
  ]

# --- SHA-256 ---------------------------------------------------------------

proc sha256Bytes*(data: openArray[uint8]): array[32, uint8] =
  var h: array[8, uint32] = [
    0x6a09e667'u32, 0xbb67ae85'u32, 0x3c6ef372'u32, 0xa54ff53a'u32,
    0x510e527f'u32, 0x9b05688c'u32, 0x1f83d9ab'u32, 0x5be0cd19'u32,
  ]
  let bitLen = uint64(data.len) * 8'u64
  let rem = (data.len + 1) mod 64
  let padLen = if rem <= 56: 56 - rem else: 120 - rem
  var msg = newSeq[uint8](data.len + 1 + padLen + 8)
  if data.len > 0:
    copyMem(addr msg[0], unsafeAddr data[0], data.len)
  msg[data.len] = 0x80'u8
  for i in 0 ..< 8:
    msg[msg.len - 8 + i] = uint8((bitLen shr ((7 - i) * 8)) and 0xff'u64)

  var offset = 0
  while offset < msg.len:
    var w: array[64, uint32]
    for i in 0 ..< 16:
      let j = offset + i * 4
      w[i] = (uint32(msg[j]) shl 24) or (uint32(msg[j + 1]) shl 16) or
             (uint32(msg[j + 2]) shl 8) or uint32(msg[j + 3])
    for i in 16 ..< 64:
      let s0 = rotateRightBits(w[i - 15], 7) xor rotateRightBits(w[i - 15], 18) xor (w[i - 15] shr 3)
      let s1 = rotateRightBits(w[i - 2], 17) xor rotateRightBits(w[i - 2], 19) xor (w[i - 2] shr 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    var a = h[0]; var b = h[1]; var c = h[2]; var d = h[3]
    var e = h[4]; var f = h[5]; var g = h[6]; var hv = h[7]
    for i in 0 ..< 64:
      let S1 = rotateRightBits(e, 6) xor rotateRightBits(e, 11) xor rotateRightBits(e, 25)
      let ch = (e and f) xor ((not e) and g)
      let t1 = hv + S1 + ch + Sha256K[i] + w[i]
      let S0 = rotateRightBits(a, 2) xor rotateRightBits(a, 13) xor rotateRightBits(a, 22)
      let maj = (a and b) xor (a and c) xor (b and c)
      let t2 = S0 + maj
      hv = g; g = f; f = e; e = d + t1
      d = c; c = b; b = a; a = t1 + t2
    h[0] += a; h[1] += b; h[2] += c; h[3] += d
    h[4] += e; h[5] += f; h[6] += g; h[7] += hv
    offset += 64

  for i in 0 ..< 8:
    result[i * 4]     = uint8((h[i] shr 24) and 0xff'u32)
    result[i * 4 + 1] = uint8((h[i] shr 16) and 0xff'u32)
    result[i * 4 + 2] = uint8((h[i] shr 8) and 0xff'u32)
    result[i * 4 + 3] = uint8(h[i] and 0xff'u32)

proc bytesToHex*(bytes: openArray[uint8]): string =
  const hex = "0123456789abcdef"
  result = newStringOfCap(bytes.len * 2)
  for b in bytes:
    result.add hex[int(b shr 4)]
    result.add hex[int(b and 0x0f)]

proc hexToBytes*(hexStr: string, outBytes: var seq[uint8]): bool =
  let clean = hexStr.strip()
  if (clean.len and 1) != 0:
    return false
  outBytes = newSeq[uint8](clean.len div 2)
  proc nib(ch: char): int =
    if ch in {'0'..'9'}: ord(ch) - ord('0')
    elif ch in {'a'..'f'}: ord(ch) - ord('a') + 10
    elif ch in {'A'..'F'}: ord(ch) - ord('A') + 10
    else: -1
  for i in 0 ..< outBytes.len:
    let hi = nib(clean[i * 2])
    let lo = nib(clean[i * 2 + 1])
    if hi < 0 or lo < 0:
      return false
    outBytes[i] = uint8((hi shl 4) or lo)
  true

proc sha256Hex*(data: string): string =
  var bytes = newSeq[uint8](data.len)
  if data.len > 0:
    copyMem(addr bytes[0], unsafeAddr data[0], data.len)
  bytesToHex(sha256Bytes(bytes))

proc sha256File*(path: string): string =
  if not fileExists(path):
    return ""
  sha256Hex(readFile(path))

# --- SHA-512 ---------------------------------------------------------------

proc sha512Bytes*(data: openArray[uint8]): array[64, uint8] =
  var h: array[8, uint64] = [
    0x6a09e667f3bcc908'u64, 0xbb67ae8584caa73b'u64,
    0x3c6ef372fe94f82b'u64, 0xa54ff53a5f1d36f1'u64,
    0x510e527fade682d1'u64, 0x9b05688c2b3e6c1f'u64,
    0x1f83d9abfb41bd6b'u64, 0x5be0cd19137e2179'u64,
  ]
  let bitLen = uint64(data.len) * 8'u64
  let rem = (data.len + 1) mod 128
  let padLen = if rem <= 112: 112 - rem else: 240 - rem
  var msg = newSeq[uint8](data.len + 1 + padLen + 16)
  if data.len > 0:
    copyMem(addr msg[0], unsafeAddr data[0], data.len)
  msg[data.len] = 0x80'u8
  # High 64 bits of 128-bit length stay 0; low 64 bits at end.
  for i in 0 ..< 8:
    msg[msg.len - 8 + i] = uint8((bitLen shr ((7 - i) * 8)) and 0xff'u64)

  var offset = 0
  while offset < msg.len:
    var w: array[80, uint64]
    for i in 0 ..< 16:
      let j = offset + i * 8
      w[i] = (uint64(msg[j]) shl 56) or (uint64(msg[j + 1]) shl 48) or
             (uint64(msg[j + 2]) shl 40) or (uint64(msg[j + 3]) shl 32) or
             (uint64(msg[j + 4]) shl 24) or (uint64(msg[j + 5]) shl 16) or
             (uint64(msg[j + 6]) shl 8) or uint64(msg[j + 7])
    for i in 16 ..< 80:
      let s0 = rotateRightBits(w[i - 15], 1) xor rotateRightBits(w[i - 15], 8) xor (w[i - 15] shr 7)
      let s1 = rotateRightBits(w[i - 2], 19) xor rotateRightBits(w[i - 2], 61) xor (w[i - 2] shr 6)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    var a = h[0]; var b = h[1]; var c = h[2]; var d = h[3]
    var e = h[4]; var f = h[5]; var g = h[6]; var hv = h[7]
    for i in 0 ..< 80:
      let S1 = rotateRightBits(e, 14) xor rotateRightBits(e, 18) xor rotateRightBits(e, 41)
      let ch = (e and f) xor ((not e) and g)
      let t1 = hv + S1 + ch + Sha512K[i] + w[i]
      let S0 = rotateRightBits(a, 28) xor rotateRightBits(a, 34) xor rotateRightBits(a, 39)
      let maj = (a and b) xor (a and c) xor (b and c)
      let t2 = S0 + maj
      hv = g; g = f; f = e; e = d + t1
      d = c; c = b; b = a; a = t1 + t2
    h[0] += a; h[1] += b; h[2] += c; h[3] += d
    h[4] += e; h[5] += f; h[6] += g; h[7] += hv
    offset += 128

  for i in 0 ..< 8:
    for b in 0 ..< 8:
      result[i * 8 + b] = uint8((h[i] shr ((7 - b) * 8)) and 0xff'u64)

# --- Ed25519 Verification (RFC 8032 / TweetNaCl GF(2^255-19)) --------------

type
  Gf = array[16, int64]
  Pt = array[4, Gf]

const
  Gf0: Gf = [0'i64, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
  Gf1: Gf = [1'i64, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
  GfD: Gf = [0x78a3'i64, 0x1359, 0x4dca, 0x75eb, 0xd8ab, 0x4141, 0x0a4d, 0x0070,
             0xe898, 0x7779, 0x4079, 0x8cc7, 0xfe73, 0x2b6f, 0x6cee, 0x5203]
  GfD2: Gf = [0xf159'i64, 0x26b2, 0x9b94, 0xebd6, 0xb156, 0x8283, 0x149a, 0x00e0,
              0xd130, 0xeef3, 0x80f2, 0x198e, 0xfce7, 0x56df, 0xd9dc, 0x2406]
  GfX: Gf = [0xd51a'i64, 0x8f25, 0x2d60, 0xc956, 0xa7b2, 0x9525, 0xc760, 0x692c,
             0xdc5c, 0xfdd6, 0xe231, 0xc0a4, 0x53fe, 0xcd6e, 0x36d3, 0x2169]
  GfY: Gf = [0x6658'i64, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666,
             0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666]
  GfI: Gf = [0xa0b0'i64, 0x4a0e, 0x1b27, 0xc4ee, 0xe478, 0xad2f, 0x1806, 0x2f43,
             0xd7a7, 0x3dfb, 0x0099, 0x2b4d, 0xdf0b, 0x4fc1, 0x2480, 0x2b83]
  EdL: array[32, uint8] = [
    0xed'u8, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58,
    0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10,
  ]

proc car25519(o: var Gf) =
  for i in 0 ..< 16:
    o[i] += 1'i64 shl 16
    let c = ashr(o[i], 16)
    o[(i + 1) * (if i < 15: 1 else: 0)] += c - 1 + 37 * (c - 1) * (if i == 15: 1 else: 0)
    o[i] -= c shl 16

proc sel25519(p, q: var Gf, b: int) =
  let c = -(b.int64)
  for i in 0 ..< 16:
    let t = c and (p[i] xor q[i])
    p[i] = p[i] xor t
    q[i] = q[i] xor t

proc pack25519(o: var array[32, uint8], n: Gf) =
  var m, t: Gf
  t = n
  car25519(t); car25519(t); car25519(t)
  for _ in 0 ..< 2:
    m[0] = t[0] - 0xffed
    for i in 1 ..< 15:
      m[i] = t[i] - 0xffff - (ashr(m[i - 1], 16) and 1)
      m[i - 1] = m[i - 1] and 0xffff
    m[15] = t[15] - 0x7fff - (ashr(m[14], 16) and 1)
    let b = int(ashr(m[15], 16) and 1)
    m[14] = m[14] and 0xffff
    sel25519(t, m, 1 - b)
  for i in 0 ..< 16:
    o[2 * i] = uint8(t[i] and 0xff)
    o[2 * i + 1] = uint8((t[i] shr 8) and 0xff)

proc neq25519(a, b: Gf): int =
  var c, d: array[32, uint8]
  pack25519(c, a)
  pack25519(d, b)
  var diff = 0'u8
  for i in 0 ..< 32:
    diff = diff or (c[i] xor d[i])
  if diff != 0'u8: 1 else: 0

proc par25519(a: Gf): uint8 =
  var d: array[32, uint8]
  pack25519(d, a)
  d[0] and 1'u8

proc unpack25519(o: var Gf, n: openArray[uint8]) =
  for i in 0 ..< 16:
    o[i] = int64(n[2 * i]) + (int64(n[2 * i + 1]) shl 8)
  o[15] = o[15] and 0x7fff

proc gfAdd(o: var Gf, a, b: Gf) =
  for i in 0 ..< 16: o[i] = a[i] + b[i]

proc gfSub(o: var Gf, a, b: Gf) =
  for i in 0 ..< 16: o[i] = a[i] - b[i]

proc gfMul(o: var Gf, a, b: Gf) =
  var t: array[31, int64]
  for i in 0 ..< 16:
    for j in 0 ..< 16:
      t[i + j] += a[i] * b[j]
  for i in 0 ..< 15:
    t[i] += 38 * t[i + 16]
  for i in 0 ..< 16:
    o[i] = t[i]
  car25519(o)
  car25519(o)

proc gfSq(o: var Gf, a: Gf) =
  gfMul(o, a, a)

proc inv25519(o: var Gf, i: Gf) =
  var c = i
  for a in countdown(253, 0):
    gfSq(c, c)
    if a != 2 and a != 4:
      gfMul(c, c, i)
  o = c

proc pow2523(o: var Gf, i: Gf) =
  var c = i
  for a in countdown(250, 0):
    gfSq(c, c)
    if a != 1:
      gfMul(c, c, i)
  o = c

proc ptAdd(p: var Pt, q: Pt) =
  var a, b, c, d, t, e, f, g, h: Gf
  gfSub(a, p[1], p[0])
  gfSub(t, q[1], q[0])
  gfMul(a, a, t)
  gfAdd(b, p[0], p[1])
  gfAdd(t, q[0], q[1])
  gfMul(b, b, t)
  gfMul(c, p[3], q[3])
  gfMul(c, c, GfD2)
  gfMul(d, p[2], q[2])
  gfAdd(d, d, d)
  gfSub(e, b, a)
  gfSub(f, d, c)
  gfAdd(g, d, c)
  gfAdd(h, b, a)
  gfMul(p[0], e, f)
  gfMul(p[1], h, g)
  gfMul(p[2], g, f)
  gfMul(p[3], e, h)

proc cswap(p, q: var Pt, b: int) =
  for i in 0 ..< 4:
    sel25519(p[i], q[i], b)

proc ptPack(r: var array[32, uint8], p: Pt) =
  var tx, ty, zi: Gf
  inv25519(zi, p[2])
  gfMul(tx, p[0], zi)
  gfMul(ty, p[1], zi)
  pack25519(r, ty)
  r[31] = r[31] xor (par25519(tx) shl 7)

proc scalarmult(p: var Pt, q: Pt, s: openArray[uint8]) =
  var qCopy = q
  p[0] = Gf0; p[1] = Gf1; p[2] = Gf1; p[3] = Gf0
  for i in countdown(255, 0):
    let b = int((s[i shr 3] shr (i and 7)) and 1'u8)
    cswap(p, qCopy, b)
    ptAdd(qCopy, p)
    ptAdd(p, p)
    cswap(p, qCopy, b)

proc scalarbase(p: var Pt, s: openArray[uint8]) =
  var q: Pt
  q[0] = GfX; q[1] = GfY; q[2] = Gf1
  gfMul(q[3], GfX, GfY)
  scalarmult(p, q, s)

proc modL(r: var array[32, uint8], x: var array[64, int64]) =
  for i in countdown(63, 32):
    var carry = 0'i64
    let jMax = i - 12
    for j in (i - 32) ..< jMax:
      x[j] += carry - 16 * x[i] * int64(EdL[j - (i - 32)])
      carry = ashr(x[j] + 128, 8)
      x[j] -= carry shl 8
    x[jMax] += carry
    x[i] = 0
  var carry = 0'i64
  for j in 0 ..< 32:
    x[j] += carry - ashr(x[31], 4) * int64(EdL[j])
    carry = ashr(x[j], 8)
    x[j] = x[j] and 255
  for j in 0 ..< 32:
    x[j] -= carry * int64(EdL[j])
  for i in 0 ..< 32:
    x[i + 1] += ashr(x[i], 8)
    r[i] = uint8(x[i] and 255)

proc reduceScalar(r: var array[64, uint8]) =
  var x: array[64, int64]
  for i in 0 ..< 64: x[i] = int64(r[i])
  var reduced: array[32, uint8]
  modL(reduced, x)
  for i in 0 ..< 32: r[i] = reduced[i]

proc unpackneg(r: var Pt, p: openArray[uint8]): bool =
  var t, chk, num, den, den2, den4, den6: Gf
  r[2] = Gf1
  unpack25519(r[1], p)
  gfSq(num, r[1])
  gfMul(den, num, GfD)
  gfSub(num, num, r[2])
  gfAdd(den, r[2], den)

  gfSq(den2, den)
  gfSq(den4, den2)
  gfMul(den6, den4, den2)
  gfMul(t, den6, num)
  gfMul(t, t, den)

  pow2523(t, t)
  gfMul(t, t, num)
  gfMul(t, t, den)
  gfMul(t, t, den)
  gfMul(r[0], t, den)

  gfSq(chk, r[0])
  gfMul(chk, chk, den)
  if neq25519(chk, num) != 0:
    gfMul(r[0], r[0], GfI)

  gfSq(chk, r[0])
  gfMul(chk, chk, den)
  if neq25519(chk, num) != 0:
    return false

  if par25519(r[0]) == (p[31] shr 7):
    gfSub(r[0], Gf0, r[0])

  gfMul(r[3], r[0], r[1])
  true

proc isCanonicalS(s: openArray[uint8]): bool =
  ## RFC 8032 requires 0 <= S < L to reject malleable signatures.
  for i in countdown(31, 0):
    if s[i] < EdL[i]:
      return true
    if s[i] > EdL[i]:
      return false
  false

proc verifyEd25519Bytes*(pubKey: openArray[uint8], message: openArray[uint8],
                         signature: openArray[uint8]): bool =
  ## Verify an RFC 8032 Ed25519 signature over `message`.
  if pubKey.len != 32 or signature.len != 64:
    return false
  if not isCanonicalS(signature.toOpenArray(32, 63)):
    return false
  var q: Pt
  if not unpackneg(q, pubKey):
    return false

  # h = SHA-512(R || A || M) mod L
  var hashBuf = newSeq[uint8](64 + message.len)
  for i in 0 ..< 32:
    hashBuf[i] = signature[i]
    hashBuf[32 + i] = pubKey[i]
  if message.len > 0:
    copyMem(addr hashBuf[64], unsafeAddr message[0], message.len)
  var h = sha512Bytes(hashBuf)
  reduceScalar(h)

  var p, rPt: Pt
  scalarmult(p, q, h)
  scalarbase(rPt, signature.toOpenArray(32, 63))
  ptAdd(p, rPt)

  var t: array[32, uint8]
  ptPack(t, p)
  var diff = 0'u8
  for i in 0 ..< 32:
    diff = diff or (t[i] xor signature[i])
  diff == 0'u8

proc verifyEd25519*(pubKeyHex, message, sigHex: string): bool =
  ## Verify a hex-encoded 32-byte Ed25519 public key and 64-byte signature.
  var pk, sig: seq[uint8]
  if not hexToBytes(pubKeyHex, pk) or pk.len != 32:
    return false
  if not hexToBytes(sigHex, sig) or sig.len != 64:
    return false
  var msgBytes = newSeq[uint8](message.len)
  if message.len > 0:
    copyMem(addr msgBytes[0], unsafeAddr message[0], message.len)
  verifyEd25519Bytes(pk, msgBytes, sig)
