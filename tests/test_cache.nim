import std/unittest

import nimi/cache

suite "LRU cache":
  test "evicts only least-recently-used entry on entry limit":
    var cache = initLruCache[string, int](maxEntries = 3)
    var evicted: seq[int]
    let onEvict = proc(v: var int) = evicted.add v

    cache.put("a", 1, onEvict = onEvict)
    cache.put("b", 2, onEvict = onEvict)
    cache.put("c", 3, onEvict = onEvict)
    check cache.len == 3

    # Touch "a" so "b" becomes least-recently-used.
    var got = 0
    check cache.get("a", got) and got == 1

    # Inserting "d" must evict only "b" (not clear all entries).
    cache.put("d", 4, onEvict = onEvict)
    check cache.len == 3
    check evicted == @[2]
    check not cache.get("b", got)
    check cache.get("a", got) and got == 1
    check cache.get("c", got) and got == 3
    check cache.get("d", got) and got == 4

  test "enforces decoded byte budget via LRU eviction":
    var cache = initLruCache[string, int](maxEntries = 16, maxBytes = 100)
    var evicted: seq[int]
    let onEvict = proc(v: var int) = evicted.add v

    cache.put("img1", 10, sizeBytes = 40, onEvict = onEvict)
    cache.put("img2", 20, sizeBytes = 40, onEvict = onEvict)
    check cache.bytes == 80
    check evicted.len == 0

    # Refresh img1 so img2 is oldest.
    var v = 0
    check cache.get("img1", v)

    # Adding a 50-byte item exceeds 100 bytes; only img2 should be evicted (40 + 50 = 90 <= 100).
    cache.put("img3", 30, sizeBytes = 50, onEvict = onEvict)
    check evicted == @[20]
    check cache.len == 2
    check cache.bytes == 90
    check cache.get("img1", v)
    check cache.get("img3", v)
    check not cache.get("img2", v)

    # Shrinking budget dynamically evicts oldest entries.
    cache.setLimits(16, 50, onEvict)
    check cache.len == 1
    check cache.bytes == 50
    check evicted == @[20, 10]

    cache.clear(onEvict)
    check cache.len == 0
    check cache.bytes == 0
    check evicted == @[20, 10, 30]
