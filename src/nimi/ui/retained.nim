## Retained, fine-grained signal-driven native UI engine facade.
##
## Submodules:
## - `ui/retained_arena`:   generational node arena, dirty propagation, style sync
## - `ui/retained_widgets`: element modifiers and signal-bound widget constructors
## - `ui/retained_flow`:    reactive `show`, `forEach`, `dynamic`, `asyncBoundary`
## - `ui/retained_render`:  mounting, live-tree flattening, op replay, frame render

import ./[retained_arena, retained_flow, retained_render, retained_widgets]

export retained_arena, retained_widgets, retained_flow, retained_render
