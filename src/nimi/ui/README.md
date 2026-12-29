# `nimi/ui` — Retained Signal-Driven Native UI Engine

## Responsibility
Fine-grained signal-driven retained native UI engine backed by a flat `seq[RetainedNode]` arena, `Style-as-Data` (`nimi/style`), two-pass flex/scroll layout, `Scene` display-list op-replay, hit testing, text editing (selection, undo/redo, clipboard, IME composition), and headless `Tester` with reactive diagnostics.

Legacy immediate-mode `uiView(proc(c: Context))` remains supported for existing callers while `uiView(proc())` mounts the run-once retained engine.

## Entrypoints
- Public facade: `src/nimi/ui.nim` (exports `context`, `retained`, `tester`, `view`, `keys`)
- Companion modules:
  - `src/nimi/reactive.nim` (`reactive/graph`, `reactive/async`): `Signal[T]`, `Memo[T]`, `Effect`, `Owner`, `Watch`, `Async[T]`, `batch`, `untrack`, diagnostics
  - `src/nimi/style.nim` (`style/theme`, `style/tokens`, `style/attr`): Design System v0.2 palettes (`lightTheme`, `darkTheme`, `neutralLightTheme`/`Dark`, `warmLightTheme`/`Dark`, `highContrastTheme`), density metrics & 7-step typography (`UiMetrics`), `StyleAttr`, `styleOf`, `StyleTable`
- Submodules:
  - `retained.nim`: facade over `retained_arena` (flat arena, dirty propagation, style/theme/density sync), `retained_widgets` (core modifiers & widgets), `retained_controls` (button variants, `radioOption`, `searchField`, `badge`, typography helpers), `retained_composites` (`card`, `alert`, `formField`, `stepper`, `avatar`, `kbd`, `emptyState`, `segmented`, `tabs`, `sidebarItem`, `accordion`, `selectDropdown`, `overlayLayer`, `modalDialog`, `toastBanner`), `retained_flow` (`show`/`forEach`/`dynamic`/`asyncBoundary`), and `retained_render` (mounting, flattening, op-replay, overlay layers)
  - `node.nim` / `frame.nim`: live `Node`, `Hit`, `Engine`, `Context`, IME byte-offset mapping, scroll clamping, and focus application
  - `widgets.nim`: legacy immediate-mode widget constructors and fluent modifiers
  - `layout.nim`: two-pass measurement and arrangement
  - `paint.nim` / `paint_controls.nim`: `Scene` display-list emission, GPU-native theme-aware control painting (zero `opPolygon` fallback), `:focus-visible` halo, and hit-region collection
  - `semantics.nim`: unified read-only semantic snapshot and generational action dispatch
  - `editor.nim` / `input.nim`: text editing, IME composition, focus, and pointer/key dispatch
  - `view.nim`: `uiView(...)` adapters implementing `core/content.Content`
  - `tester.nim`: offscreen deterministic UI test driver (`untrackedReads`, `staticEffects`, `ownedWrites`, `frameStats`, virtual clock)

## Dependency Boundaries
- **Allowed imports**: `reactive`, `style`, `scene/scene`, `text/[grapheme, measure, range]`, `keys`, and `core/content` (only in `view.nim`).
- **Forbidden imports**: NEVER import `platform/{darwin,windows,linux}/*`, `render/*`, or `core/window`.

## Independent Verification
```sh
./scripts/check.sh src/nimi/ui.nim src/nimi/reactive.nim src/nimi/style.nim
./scripts/test.sh test_reactive test_style test_design_system test_semantics test_retained_ui test_ui test_ime test_virtual_list
```
