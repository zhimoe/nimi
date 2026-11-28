## Win32 UTF-16 and CF_HTML clipboard implementation.
when not defined(windows):
  {.error: "Win32 host requires Windows".}

import std/[unicode, widestrs]

import ../[contract, unsupported]
import ./[clipboardhtml, host_ffi, state]

proc newWindowsClipboard*(ownsHost: proc(): bool): Clipboard =
  proc requireClipboard() =
    if not ownsHost() or not initialized or hostMainThread() == 0:
      raise newException(ClipboardError, "Clipboard requires the initialized owning thread")

  result = newUnsupportedClipboard("windows")
  result.readText = proc(): string =
    requireClipboard()
    var data: WideCString
    let status = hostClipboardRead(addr data)
    if status < 0:
      raise newException(ClipboardError, "Cannot read Windows clipboard")
    if status == 0:
      return ""
    defer: hostFree(cast[pointer](data))
    $data

  result.writeText = proc(text: string) =
    requireClipboard()
    if '\0' in text or validateUtf8(text) != -1:
      raise newException(ClipboardError, "Clipboard text must be valid UTF-8 without NUL")
    if hostClipboardWrite(newWideCString(text)) == 0:
      raise newException(ClipboardError, "Cannot write Windows clipboard")

  result.clear = proc() =
    requireClipboard()
    if hostClipboardClear() == 0:
      raise newException(ClipboardError, "Cannot clear Windows clipboard")

  result.readHTML = proc(): string =
    requireClipboard()
    var data: cstring
    var length: csize_t
    let status = hostClipboardReadHTML(addr data, addr length)
    if status < 0:
      raise newException(ClipboardError, "Cannot read Windows HTML clipboard")
    if status == 0:
      return ""
    defer: hostFree(cast[pointer](data))
    var payload = newString(int(length))
    copyMem(addr payload[0], data, payload.len)
    decodeClipboardHTML(payload)

  result.writeHTML = proc(html: string) =
    requireClipboard()
    let payload = encodeClipboardHTML(html)
    if hostClipboardWriteHTML(payload.cstring, csize_t(payload.len)) == 0:
      raise newException(ClipboardError, "Cannot write Windows HTML clipboard")
