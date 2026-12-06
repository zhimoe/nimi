## Lightweight, zero-dependency, deterministic property-based testing helper for Nimi.

import std/random

type
  PropRng* = object
    rng*: Rand
    seed*: int64

proc initPropRng*(seed: int64 = 0x5EED1234'i64): PropRng =
  PropRng(rng: initRand(seed), seed: seed)

proc nextInt*(r: var PropRng, lo, hi: int): int =
  if lo >= hi: return lo
  lo + r.rng.rand(hi - lo)

proc nextBool*(r: var PropRng): bool =
  r.rng.rand(1) == 1

proc nextFloat32*(r: var PropRng, lo, hi: float32): float32 =
  lo + float32(r.rng.rand(1.0)) * (hi - lo)

const graphemeAtoms* = [
  "a", "Z", " ", "\n", "\r\n", "\t", "0", "+", "/",
  "é", "中", "日", "🚀",
  "e\xCC\x81",                     # combining acute accent
  " \xCC\x81",                     # space + combining mark
  "\xF0\x9F\x87\xBA\xF0\x9F\x87\xB8", # US flag regional indicator pair
  "\xF0\x9F\x91\xA8\xE2\x80\x8D\xF0\x9F\x91\xA9\xE2\x80\x8D\xF0\x9F\x91\xA7", # ZWJ family
  "\xF0\x9F\x91\x8D\xF0\x9F\x8F\xBD", # thumbs up + skin tone modifier
]

proc genGraphemeString*(r: var PropRng, maxAtoms = 20): string =
  let n = r.nextInt(0, maxAtoms)
  for _ in 0 ..< n:
    result.add graphemeAtoms[r.nextInt(0, graphemeAtoms.high)]

proc genArbitraryBytes*(r: var PropRng, maxLen = 64): string =
  let n = r.nextInt(0, maxLen)
  result = newString(n)
  for i in 0 ..< n:
    result[i] = char(r.nextInt(0, 255))

proc genAsciiString*(r: var PropRng, maxLen = 32): string =
  const alphabet = "abcdefghijklmnopqrstuvwxyz0123456789_-./ ?#&:+=\t\n"
  let n = r.nextInt(0, maxLen)
  result = newString(n)
  for i in 0 ..< n:
    result[i] = alphabet[r.nextInt(0, alphabet.high)]

proc shrinkString*(s: string, fails: proc(x: string): bool): string =
  ## Delta-debugging style minimal failing string shrinker.
  result = s
  var changed = true
  while changed and result.len > 0:
    changed = false
    let half = result.len div 2
    if half > 0:
      if fails(result[0 ..< half]):
        result = result[0 ..< half]
        changed = true
        continue
      if fails(result[half .. ^1]):
        result = result[half .. ^1]
        changed = true
        continue
    for i in 0 ..< result.len:
      let cand = result[0 ..< i] & result[i + 1 .. ^1]
      if fails(cand):
        result = cand
        changed = true
        break

template checkProp*(name: string, trials: int, body: untyped) =
  block:
    var rng {.inject.} = initPropRng(0x20261206'i64)
    for trial {.inject.} in 0 ..< trials:
      body
