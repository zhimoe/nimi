# `nimi/ui` — Immediate-Mode Native UI Engine

## Responsibility
Retained-state, immediate-mode native UI widget tree, two-pass flex/scroll layout, scene emission, hit testing, text input editing (selection, undo/redo, clipboard, IME composition), and headless `Tester`.

## Entrypoints
- Public facade: `src/nimi/ui.nim` (exports `context`, `tester`, `view`, `keys`)
- Submodules:
  - `node.nim`: `Node`, `Hit`, `Engine`, `Context`, IME byte-offset mapping, and box/scrollbar geometry
  - `widgets.nim`: widget constructors (`column`, `row`, `button`, `textInput`, `virtualList`, …) and fluent style modifiers
  - `layout.nim`: two-pass measurement and arrangement
  - `paint.nim`: `Scene` display-list emission and hit-region collection
  - `editor.nim` / `input.nim`: text editing, IME composition, focus, and pointer/key dispatch
  - `view.nim`: `uiView(...)` adapter implementing `core/content.Content`
  - `tester.nim`: offscreen deterministic UI test driver

## Dependency Boundaries
- **Allowed imports**: `scene/scene`, `text/[grapheme, measure, range]`, `keys`, and `core/content` (only in `view.nim`).
- **Forbidden imports**: NEVER import `platform/{darwin,windows,linux}/*`, `render/*`, or `core/window`.

## Independent Verification
```sh
./scripts/check.sh src/nimi/ui.nim
./scripts/test.sh test_ui test_ime test_virtual_list test_layout_legacy
```
