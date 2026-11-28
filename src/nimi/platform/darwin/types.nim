## Shared Darwin backend state. Single-domain state (shortcuts, file watch,
## tray, custom schemes, desktop observers) lives privately in its own module;
## `DarwinState` holds only state shared across `app`, `window`, `surface`,
## `menu`, and `login`.

import std/tables

import ../contract
import ./objc

type
  DarwinState* = ref object
    nsApp*: Id
    appDelegate*: Id
    handler*: AppHandler
    quitting*: bool
    nextWindowId*: uint64
    windowHandlers*: Table[uint64, WindowHandler]
    surfaceHandlers*: Table[uint64, SurfaceHandler]
    surfaceViews*: Table[uint64, Id]
    surfaceToId*: Table[pointer, uint64]
    delegateToId*: Table[pointer, uint64]
    webViews*: Table[uint64, Id]
    userContentControllers*: Table[uint64, Id]
    windowDelegates*: Table[uint64, Id]
    webViewToId*: Table[pointer, uint64]
    consumeActivationClicks*: Table[uint64, bool]
    openedAtLogin*: bool
    menuTargets*: Table[pointer, MenuHandler]
    appMenuTarget*: Id
    imeWindows*: Table[uint64, bool]
    inputContexts*: Table[pointer, Id]
    windowTimers*: Table[uint64, Id]
    animationLast*: Table[uint64, float64]

var gState*: DarwinState
