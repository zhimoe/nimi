## Tests for Nimi's fine-grained reactive signal graph (`nimi/reactive`).

import std/unittest
import nimi/reactive

suite "nimi/reactive":
  setup:
    resetRuntime()

  test "signal get/set/peek/update and equality dedup":
    var runs = 0
    createRoot proc(dispose: proc()) =
      let count = newSignal(0, "count")
      createEffect proc() =
        discard count.get()
        inc runs
      check runs == 1
      count.set(0)
      check runs == 1 # same value -> no re-run
      count.set(1)
      check runs == 2
      count.update(proc(v: int): int = v + 5)
      check count.peek() == 6
      check runs == 3
      dispose()
      count.set(7)
      check runs == 3 # disposed -> no longer runs

  test "signal works seamlessly with seq without separate constructor":
    var lastLen = -1
    createRoot proc(dispose: proc()) =
      let items = newSignal(@["a", "b"], "items")
      createEffect proc() =
        lastLen = items.get().len
      check lastLen == 2
      items.set(@["a", "b"])
      check lastLen == 2
      items.update(proc(xs: seq[string]): seq[string] = xs & @["c"])
      check lastLen == 3
      dispose()

  test "diamond dependency is glitch-free and memo short-circuits equal outputs":
    var effectRuns = 0
    var seen: seq[string]
    createRoot proc(dispose: proc()) =
      let n = newSignal(1, "n")
      let isEven = newMemo(proc(): bool = (n.get() mod 2) == 0, "isEven")
      let label = newMemo(proc(): string = (if isEven.get(): "even" else: "odd"), "label")
      createEffect proc() =
        inc effectRuns
        seen.add($isEven.get() & ":" & label.get())
      check effectRuns == 1
      check seen == @["false:odd"]

      # 1 -> 3: parity unchanged, memo stops propagation completely!
      n.set(3)
      check effectRuns == 1

      # 3 -> 4: both isEven and label change, effect must run ONCE (no glitch)
      n.set(4)
      check effectRuns == 2
      check seen == @["false:odd", "true:even"]
      dispose()

  test "batch coalesces multiple signal writes into a single flush":
    var runs = 0
    var sum = 0
    createRoot proc(dispose: proc()) =
      let a = newSignal(1)
      let b = newSignal(2)
      createEffect proc() =
        inc runs
        sum = a.get() + b.get()
      check runs == 1
      check sum == 3

      batch proc() =
        a.set(10)
        b.set(20)
      check runs == 2
      check sum == 30
      dispose()

  test "owner depth ordering disposes child before stale child effect runs":
    var childRuns = 0
    var cleanups: seq[string]
    createRoot proc(dispose: proc()) =
      let show = newSignal(true, "show")
      let value = newSignal(1, "value")
      createEffect proc() =
        if show.get():
          onCleanup proc() = cleanups.add("outer")
          createEffect proc() =
            discard value.get()
            inc childRuns
            onCleanup proc() = cleanups.add("inner")
      check childRuns == 1

      # Flip show=false AND mutate value in same batch: outer runs first, disposes inner!
      batch proc() =
        value.set(2)
        show.set(false)
      check childRuns == 1
      check cleanups == @["inner", "outer"]
      dispose()

  test "watch tracks source and runs apply untracked":
    var applied: seq[int]
    createRoot proc(dispose: proc()) =
      let a = newSignal(1)
      let b = newSignal(100)
      watch(
        proc(): int = a.get(),
        proc(v: int) = applied.add(v + b.get()) # reading b here must NOT subscribe
      )
      check applied == @[101]
      b.set(200)
      check applied == @[101] # b change did not re-trigger watch
      a.set(2)
      check applied == @[101, 202]
      dispose()

  test "async cancels stale responses and keeps stale value while reloading":
    var callbacks: seq[proc(v: string)]
    var rejects: seq[proc(err: string)]
    createRoot proc(dispose: proc()) =
      let id = newSignal(1, "id")
      let res = newAsync[int, string](
        proc(): int = id.get(),
        proc(k: int, resolve: proc(v: string), reject: proc(err: string)) =
          callbacks.add resolve
          rejects.add reject
      )
      check res.isLoading()
      check res.isPending()
      check callbacks.len == 1

      # Change key before first completes
      id.set(2)
      check callbacks.len == 2

      # Resolve stale request 1 -> must be ignored
      callbacks[0]("stale-1")
      check res.isLoading()
      check res.peek() == ""

      # Resolve current request 2 -> ready!
      callbacks[1]("fresh-2")
      check not res.isLoading()
      check not res.isPending()
      check res.get() == "fresh-2"

      # Reload -> keeps stale value visible while pending
      res.reload()
      check res.isPending()
      check not res.isLoading()
      check res.peek() == "fresh-2"
      check rejects.len == 3

      # Reject reload -> errored
      rejects[2]("network error")
      check res.hasError()
      check res.error() == "network error"
      dispose()

  test "diagnostics catch untracked reads, static effects, and owned writes":
    let rt = currentRuntime()
    rt.trackDiagnostics = true
    createRoot proc(dispose: proc()) =
      let s = newSignal(1, "counter")

      # 1. Untracked read during view build
      rt.inViewBuild = true
      discard s.get()
      rt.inViewBuild = false
      check rt.untrackedReads.len == 1

      # 2. Static effect (reads zero signals)
      createEffect(proc() = discard, label = "noop")
      check rt.staticEffects.len == 1

      # 3. Owned write inside effect
      let target = newSignal(0, "target")
      createEffect proc() =
        let v = s.get()
        target.set(v)
      check rt.ownedWrites.len == 1
      dispose()
