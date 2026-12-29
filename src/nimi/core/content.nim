## Window native surface content contract.
##
## `core` holds only the renderer hook and surface attachment contract so
## WebView-only applications (`import nimi`) never compile the native UI engine.
## Import `nimi/ui` for `uiView(...)` and interactive widget trees.

import ../scene/scene
import ../platform/contract

export scene.Scene

type
  SceneRenderer* = proc(ctx: pointer, scene: Scene) {.closure.}

  Content* = ref object of RootObj
    renderer*: SceneRenderer
    attachSurface*: proc(windowId: uint64): SurfaceHandler {.closure.}
    bindWindow*: proc(requestFrame: proc(),
                      clipboardRead: proc(): string,
                      clipboardWrite: proc(text: string)) {.closure.}
    bindCursor*: proc(setCursor: proc(cursor: CursorShape)) {.closure.}
    dispose*: proc() {.closure.}
    semanticSnapshotJson*: proc(windowId: uint64): string {.closure.}
    semanticDispatch*: proc(nodeId, gen: uint32, action, text: string,
                            scrollDy: float32): bool {.closure.}
    commitSeq*: proc(): uint64 {.closure.}

var defaultContentRenderer*: SceneRenderer
  ## Composition-root hook. The platform bootstrap installs the default
  ## renderer (CoreGraphics/GDI/Cairo); apps may override it per Content or
  ## globally to use a different backend.
