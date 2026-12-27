## Pool-only benchmark. Run with nim r -d:release benchmarks/bench_ipc.nim
import std/[algorithm, monotimes, times, strutils, strformat]
import nimi/core/[ipc, ipcpool]

proc echoArgs(args: string, ctx: IpcCallContext): string {.gcsafe.} = args

bindBackgroundService("Bench", [
  backgroundMethod("echo", echoArgs, params = [ParamDef(name: "text", typ: "string")],
                   resultType = "string")
])

proc run() =
  const batch = 64
  let payload = "[\"" & repeat("x", 1024) & "\"]"
  let work = backgroundWork("Bench.echo")
  var sent: array[batch, MonoTime]
  var samples: seq[int64]
  when defined(benchAuto): startIpcPool(workers = 0)
  else: startIpcPool()
  defer:
    shutdownIpcPool()
    setIpcCompletion(nil)
  setIpcCompletion(proc(r: IpcResult) =
    doAssert r.error == "" and r.value == payload
    samples.add (getMonoTime() - sent[r.callId.int mod batch]).inNanoseconds)
  var start: MonoTime
  for round in 0 ..< 320:
    if round == 20:
      samples.setLen(0)
      start = getMonoTime()
    let target = samples.len + batch
    let deadline = getMonoTime() + initDuration(seconds = 5)
    for i in 0 ..< batch:
      sent[i] = getMonoTime()
      doAssert submitIpc(0, int64(round * batch + i), "Bench.echo", payload, work)
    while samples.len < target:
      drainIpcPool()
      doAssert getMonoTime() < deadline
  let elapsed = (getMonoTime() - start).inNanoseconds
  samples.sort()
  echo &"{int(samples.len.float * 1e9 / elapsed.float)} calls/s p50={samples[samples.len div 2] div 1000}us p95={samples[samples.len * 95 div 100] div 1000}us"

run()
