# `nimi/ui` — Retained Signal-Driven Native UI Engine

## Responsibility
Fine-grained signal-driven retained native UI engine backed by a flat `seq[RetainedNode]` arena, `Style-as-Data` (`nimi/style`), two-pass flex/scroll layout, `Scene` display-list op-replay, hit testing, text editing (selection, undo/redo, clipboard, IME composition), and headless `Tester` with reactive diagnostics.

Legacy immediate-mode `uiView(proc(c: Context))` remains supported for existing callers while `uiView(proc())` mounts the run-once retained engine.

## Entrypoints
- Public facade: `src/nimi/ui.nim` (exports `context`, `retained`, `tester`, `view`, `keys`)
- Companion modules:
  - `src/nimi/reactive.nim` (`reactive/graph`, `reactive/async`): `Signal[T]`, `Memo[T]`, `Effect`, `Owner`, `Watch`, `Async[T]`, `batch`, `untrack`, diagnostics
  - `src/nimi/style.nim` (`style/theme`, `style/attr`): `StyleAttr`, `styleOf`, `PaletteToken`, `StyleColor`, `Theme`, `StyleTable`
- Submodules:
  - `retained.nim`: flat `seq[RetainedNode]` arena, dual-half dirty bitmasks, `dirtyKid` fast path, Scene op-replay, `Show`/`For`/`Dynamic`/`asyncBoundary`, retained widgets
  - `node.nim`: live `Node`, `Hit`, `Engine`, `Context`, IME byte-offset mapping, and box/scrollbar geometry
  - `widgets.nim`: legacy immediate-mode widget constructors and fluent modifiers
  - `layout.nim`: two-pass measurement and arrangement
  - `paint.nim`: `Scene` display-list emission and hit-region collection
  - `editor.nim` / `input.nim`: text editing, IME composition, focus, and pointer/key dispatch
  - `view.nim`: `uiView(...)` adapters implementing `core/content.Content`
  - `tester.nim`: offscreen deterministic UI test driver (`untrackedReads`, `staticEffects`, `ownedWrites`, `frameStats`, virtual clock)

## Dependency Boundaries
- **Allowed imports**: `reactive`, `style`, `scene/scene`, `text/[grapheme, measure, range]`, `keys`, and `core/content` (only in `view.nim`).
- **Forbidden imports**: NEVER import `platform/{darwin,windows,linux}/*`, `render/*`, or `core/window`.

## Independent Verification
```sh
./scripts/check.sh src/nimi/ui.nim src/nimi/reactive.nim src/nimi/style.nim
./scripts/test.sh test_reactive test_style test_retained_ui test_ui test_ime test_virtual_list
```
