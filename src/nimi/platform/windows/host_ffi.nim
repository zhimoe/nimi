## Raw C FFI bindings to `host.c` for the Win32 platform backend.
when not defined(windows):
  {.error: "Win32 host requires Windows".}

import std/[os, strutils, widestrs]
import ../firewall

const hostHeader* = (currentSourcePath.parentDir / "host.h").replace('\\', '/')
{.compile: "host.c".}
{.compile: "drop.c".}
{.compile: "clipboard_image.c".}
{.passL: "-luser32 -lgdi32 -ladvapi32 -lshell32 -lole32 -luuid -lwindowscodecs".}

type
  Paint* {.importc: "NimiPaint", header: hostHeader, bycopy.} = object
    dc*: pointer
    width*, height*: cfloat

  NimiDisplay* {.importc: "NimiDisplay", header: hostHeader, bycopy.} = object
    id*: array[128, char]
    name*: array[128, char]
    x*, y*, width*, height*: cint
    workX*, workY*, workWidth*, workHeight*: cint
    dpi*: cint
    primary*: cint

  EventCallback* = proc(window: pointer, message: cuint, wp: uint, lp: int): int {.cdecl.}
  FileItemCallback* = proc(context: pointer, path: WideCString) {.cdecl.}
  DropCallback* = proc(window, files: pointer, url, text: WideCString): cint {.cdecl.}

proc enableDrop*(window: pointer, callback: DropCallback): cint
  {.cdecl, importc: "nimi_enable_drop", header: hostHeader.}
proc fileItems*(files: pointer, callback: FileItemCallback, context: pointer)
  {.cdecl, importc: "nimi_file_items", header: hostHeader.}
proc appendFile*(context: pointer, path: WideCString) {.cdecl.} =
  ffiFirewall("windows.host.appendFile"):
    if context != nil and not path.isNil:
      cast[ptr seq[string]](context)[].add $path

proc hostScale*(w: pointer): cfloat {.cdecl, importc: "nimi_host_scale", header: hostHeader.}
proc hostModifiers*(): cuint {.cdecl, importc: "nimi_host_modifiers", header: hostHeader.}
proc hostInvalidate*(w: pointer) {.cdecl, importc: "nimi_host_invalidate", header: hostHeader.}
proc hostStartAnimation*(w: pointer, fps: cint): cint {.cdecl, importc: "nimi_host_start_animation", header: hostHeader.}
proc hostStopAnimation*(w: pointer) {.cdecl, importc: "nimi_host_stop_animation", header: hostHeader.}
proc hostInit*(cb: EventCallback): cint {.cdecl, importc: "nimi_host_init", header: hostHeader.}
proc hostRun*(): cint {.cdecl, importc: "nimi_host_run", header: hostHeader.}
proc hostShutdown*() {.cdecl, importc: "nimi_host_shutdown", header: hostHeader.}
proc hostStep*() {.cdecl, importc: "nimi_host_step", header: hostHeader.}
proc hostQuit*() {.cdecl, importc: "nimi_host_quit", header: hostHeader.}
proc hostSignal*() {.cdecl, importc: "nimi_host_signal", header: hostHeader.}
proc hostMainThread*(): cint {.cdecl, importc: "nimi_host_main_thread", header: hostHeader.}
proc hostDispatchWindow*(): pointer {.cdecl, importc: "nimi_host_dispatch_window", header: hostHeader.}
proc hostWindow*(title: WideCString, width, height, resizable: cint): pointer {.cdecl, importc: "nimi_host_window", header: hostHeader.}
proc hostClose*(w: pointer) {.cdecl, importc: "nimi_host_close", header: hostHeader.}
proc hostDestroy*(w: pointer) {.cdecl, importc: "nimi_host_destroy", header: hostHeader.}
proc hostTitle*(w: pointer, title: WideCString) {.cdecl, importc: "nimi_host_title", header: hostHeader.}
proc hostShow*(w: pointer, mode: cint) {.cdecl, importc: "nimi_host_show", header: hostHeader.}
proc hostSize*(w: pointer, width, height: cint) {.cdecl, importc: "nimi_host_size", header: hostHeader.}
proc hostPosition*(w: pointer, x, y: cint) {.cdecl, importc: "nimi_host_position", header: hostHeader.}
proc hostFitWorkArea*(w: pointer): cint {.cdecl, importc: "nimi_host_fit_work_area", header: hostHeader.}
proc hostResizable*(w: pointer, enabled: cint) {.cdecl, importc: "nimi_host_resizable", header: hostHeader.}
proc hostFullscreen*(w: pointer, toggle: cint): cint {.cdecl, importc: "nimi_host_fullscreen", header: hostHeader.}
proc hostZoom*(w: pointer) {.cdecl, importc: "nimi_host_zoom", header: hostHeader.}
proc hostClientSize*(w: pointer, width, height: ptr cfloat) {.cdecl, importc: "nimi_host_client_size", header: hostHeader.}
proc hostCenter*(w: pointer) {.cdecl, importc: "nimi_host_center", header: hostHeader.}
proc hostTopmost*(w: pointer, enabled: cint) {.cdecl, importc: "nimi_host_topmost", header: hostHeader.}
proc hostFocused*(w: pointer): cint {.cdecl, importc: "nimi_host_focused", header: hostHeader.}
proc hostVisible*(w: pointer): cint {.cdecl, importc: "nimi_host_visible", header: hostHeader.}
proc hostMinimized*(w: pointer): cint {.cdecl, importc: "nimi_host_minimized", header: hostHeader.}
proc hostMaximized*(w: pointer): cint {.cdecl, importc: "nimi_host_maximized", header: hostHeader.}
proc hostFocus*(w: pointer) {.cdecl, importc: "nimi_host_focus", header: hostHeader.}
proc hostClipboardRead*(text: ptr WideCString): cint {.cdecl, importc: "nimi_host_clipboard_read", header: hostHeader.}
proc hostFree*(p: pointer) {.cdecl, importc: "nimi_host_free", header: hostHeader.}
proc hostClipboardWrite*(text: WideCString): cint {.cdecl, importc: "nimi_host_clipboard_write", header: hostHeader.}
proc hostClipboardReadHTML*(text: ptr cstring, length: ptr csize_t): cint {.cdecl, importc: "nimi_host_clipboard_read_html", header: hostHeader.}
proc hostClipboardWriteHTML*(text: cstring, length: csize_t): cint {.cdecl, importc: "nimi_host_clipboard_write_html", header: hostHeader.}
proc hostClipboardClear*(): cint {.cdecl, importc: "nimi_host_clipboard_clear", header: hostHeader.}
proc hostClipboardReadFiles*(callback: FileItemCallback, context: pointer): cint
  {.cdecl, importc: "nimi_host_clipboard_read_files", header: hostHeader.}
proc hostClipboardWriteFiles*(paths: ptr WideCString, count: csize_t): cint
  {.cdecl, importc: "nimi_host_clipboard_write_files", header: hostHeader.}
proc hostClipboardReadPng*(data: ptr cstring, length: ptr csize_t): cint
  {.cdecl, importc: "nimi_host_clipboard_read_png", header: hostHeader.}
proc hostClipboardWritePng*(data: cstring, length: csize_t): cint
  {.cdecl, importc: "nimi_host_clipboard_write_png", header: hostHeader.}
proc hostInputError*() {.cdecl, importc: "nimi_host_input_error", header: hostHeader.}
proc hostMessage*(title, text: WideCString, confirm: cint): cint {.cdecl, importc: "nimi_host_message", header: hostHeader.}
proc hostDisplays*(items: ptr NimiDisplay, capacity: cint): cint {.cdecl, importc: "nimi_host_displays", header: hostHeader.}
proc hostCursor*(x, y: ptr cfloat): cint {.cdecl, importc: "nimi_host_cursor", header: hostHeader.}
proc hostSetCursor*(w: pointer, shape: cint) {.cdecl, importc: "nimi_host_set_cursor", header: hostHeader.}
proc hostAppsDark*(): cint {.cdecl, importc: "nimi_host_apps_dark", header: hostHeader.}
proc hostSetTitleBarDark*(w: pointer, dark: cint): cint {.cdecl, importc: "nimi_host_set_titlebar_dark", header: hostHeader.}
proc hostTextScale*(): cdouble {.cdecl, importc: "nimi_host_text_scale", header: hostHeader.}
proc hostHighContrast*(): cint {.cdecl, importc: "nimi_host_high_contrast", header: hostHeader.}
proc hostIsElevated*(): cint {.cdecl, importc: "nimi_host_is_elevated", header: hostHeader.}
proc hostRelaunchElevated*(args: WideCString): cint {.cdecl, importc: "nimi_host_relaunch_elevated", header: hostHeader.}
proc hostRect*(w: pointer, x, y, width, height: ptr cint): cint {.cdecl, importc: "nimi_host_rect", header: hostHeader.}
proc hostAccent*(): cuint {.cdecl, importc: "nimi_host_accent", header: hostHeader.}
proc hostRegisterHotkey*(id: cint, modifiers, key: cuint): cint {.cdecl, importc: "nimi_host_register_hotkey", header: hostHeader.}
proc hostUnregisterHotkey*(id: cint): cint {.cdecl, importc: "nimi_host_unregister_hotkey", header: hostHeader.}
