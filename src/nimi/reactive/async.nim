## Reactive Async resource with automatic cancellation, stale-while-revalidate,
## and Loading / Errored status tracking.

import ./graph

type
  AsyncStatus* = enum
    asPending
    asReady
    asErrored

  Async*[T] = ref object
    statusSig*: Signal[AsyncStatus]
    pendingSig*: Signal[bool]
    valueSig*: Signal[T]
    errorSig*: Signal[string]
    generation: uint64
    reloadSig: Signal[uint64]
    hasValue: bool

proc newAsync*[K, T](keyFn: proc(): K {.closure.},
                     fetchFn: proc(key: K,
                                   resolve: proc(v: T) {.closure.},
                                   reject: proc(err: string) {.closure.}) {.closure.},
                     label: string = "async"): Async[T] =
  ## Create a reactive async resource. Whenever `keyFn()` changes or `reload()`
  ## is called, `fetchFn` is invoked with `resolve` and `reject` callbacks.
  ## Older in-flight completions are automatically ignored (cancelled).
  let a = Async[T](
    statusSig: newSignal(asPending, label & ".status").allowOwnedWrite(),
    pendingSig: newSignal(true, label & ".pending").allowOwnedWrite(),
    valueSig: newSignal(default(T), label & ".value").allowOwnedWrite(),
    errorSig: newSignal("", label & ".error").allowOwnedWrite(),
    reloadSig: newSignal(0'u64, label & ".reload").allowOwnedWrite()
  )
  discard createEffect(proc() =
    let k = keyFn()
    discard a.reloadSig.get()
    inc a.generation
    let gen = a.generation
    untrack proc() =
      a.pendingSig.set(true)
      if not a.hasValue:
        a.statusSig.set(asPending)
      a.errorSig.set("")
      fetchFn(k,
        proc(v: T) =
          if a.generation != gen:
            return
          batch proc() =
            a.hasValue = true
            a.valueSig.set(v)
            a.errorSig.set("")
            a.statusSig.set(asReady)
            a.pendingSig.set(false)
        ,
        proc(err: string) =
          if a.generation != gen:
            return
          batch proc() =
            a.errorSig.set(err)
            a.statusSig.set(asErrored)
            a.pendingSig.set(false)
      )
  , label = label)
  a

proc status*[T](a: Async[T]): AsyncStatus {.inline.} =
  a.statusSig.get()

proc isPending*[T](a: Async[T]): bool {.inline.} =
  a.pendingSig.get()

proc isLoading*[T](a: Async[T]): bool {.inline.} =
  a.statusSig.get() == asPending

proc hasError*[T](a: Async[T]): bool {.inline.} =
  a.statusSig.get() == asErrored

proc error*[T](a: Async[T]): string {.inline.} =
  a.errorSig.get()

proc get*[T](a: Async[T]): T {.inline.} =
  a.valueSig.get()

proc peek*[T](a: Async[T]): T {.inline.} =
  a.valueSig.peek()

proc reload*[T](a: Async[T]) =
  a.reloadSig.update(proc(v: uint64): uint64 = v + 1)
