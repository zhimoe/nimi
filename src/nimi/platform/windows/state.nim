## Shared state for the Win32 backend, aligned with `darwin/types` and `linux/state`.
when not defined(windows):
  {.error: "Win32 host requires Windows".}

import std/tables

import ../contract
import ./[host_ffi, input, menuplan, webview2]

type
  WindowState* = ref object
    handle*: pointer
    handler*: WindowHandler
    webview*: WebView2
    textInput*: Utf16Input
    imeEnabled*, imeActive*, composing*, syncingIme*: bool
    animating*: bool
    lastFrameTime*: float64
    menuPlan*: MenuPlan
    menuHandler*: MenuHandler

var
  windowStates*: Table[pointer, WindowState]
  lastFocusedWindow*: pointer
  cookieParent*: pointer
  cookieStore*: WebView2
  appHandler*: AppHandler
  callbackError*: string
  initialized*, hostRunning*, shuttingDown*: bool
  currentMenuPlan*: MenuPlan
  currentMenuHandler*: MenuHandler

proc failCallback*(error: string) =
  if callbackError.len == 0:
    callbackError = error
  if not shuttingDown:
    hostQuit()

proc requireLive*(state: WindowState) =
  if hostMainThread() == 0:
    raise newException(BackendError, "Window operation must run on main thread")
  if state.handle == nil:
    raise newException(BackendError, "Window has been destroyed")
