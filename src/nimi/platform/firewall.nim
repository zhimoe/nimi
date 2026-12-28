## Unified FFI exception firewall and console-safe platform diagnostics.
##
## Every C / Objective-C / GTK / Win32 / COM `{.cdecl.}` callback boundary must
## prevent both `CatchableError` and `Defect` (i.e. `Exception`) from unwinding
## across C ABI frames. This module lives in `platform/` with zero dependencies
## on `core/*`, `ui/*`, or `render/*`; `core` optionally attaches its structured
## logger via `setPlatformLogHook`.

type
  PlatformLogLevel* = enum
    pllError = 0
    pllWarn = 1
    pllInfo = 2

  PlatformLogHook* = proc(level: PlatformLogLevel, scope, message: string) {.closure.}

var platformLogHook: PlatformLogHook

proc setPlatformLogHook*(hook: PlatformLogHook) =
  platformLogHook = hook

proc safeStderrLine*(message: string) {.gcsafe.} =
  ## Write to stderr without ever raising IOError in GUI-only processes
  ## (such as Windows `--subsystem,windows`) that have no attached console.
  try:
    stderr.writeLine(message)
  except CatchableError:
    discard

proc platformLog*(level: PlatformLogLevel, scope, message: string) =
  if platformLogHook != nil:
    try:
      platformLogHook(level, scope, message)
      return
    except Exception:
      discard
  if level == pllError or level == pllWarn:
    safeStderrLine("nimi(" & scope & "): " & message)

template ffiFirewall*(scope: static[string], body: untyped) =
  ## Prevent any Nim exception (including `Defect`) from crossing a C ABI frame.
  try:
    body
  except CatchableError as e:
    platformLog(pllError, scope, "uncaught error: " & e.msg)
  except Exception as e:
    platformLog(pllError, scope, "uncaught defect (" & $e.name & "): " & e.msg)

template ffiFirewallVal*[T](scope: static[string], fallback: T, body: untyped): T =
  ## Expression-form FFI firewall returning `fallback` if `body` raises.
  var firewallRes: T = fallback
  try:
    firewallRes = body
  except CatchableError as e:
    platformLog(pllError, scope, "uncaught error: " & e.msg)
  except Exception as e:
    platformLog(pllError, scope, "uncaught defect (" & $e.name & "): " & e.msg)
  firewallRes
