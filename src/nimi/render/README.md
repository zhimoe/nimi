# `nimi/render` — Native Scene & GPU Renderers

## Responsibility
Renders `scene/scene.Scene` display lists (or GPU mask vertices) onto platform graphics contexts and offscreen pixel buffers:
- `cg.nim`: macOS CoreGraphics + CoreText + ImageIO
- `gdi.nim`: Windows GDI / AlphaBlend / WIC (`platform/windows/graphics.c`)
- `cairo.nim`: Linux Cairo + Pango + GdkPixbuf
- `metal.nim`: macOS Metal scene and mask pipelines
- `presenter.nim`: per-window damage, unchanged-frame suppression and CPU fallback
- `d3d11.nim`, `composition.cpp`, `vulkan.nim`, `sprites.nim`: DirectComposition and GDK presentation with rasterized text and image uploads

## Dependency Boundaries
- **Allowed imports**: `scene/scene` and low-level platform graphics FFI (`darwin/objc`, `windows/graphics`, `linux/[ffi, pangohelper]`).
- **Forbidden imports**: NEVER import `core/*`, `ui/*`, or `effects/*`.

## Independent Verification
```sh
./scripts/check.sh
./scripts/test.sh test_render test_metal
nim r -d:nimiGpu scripts/check_window_gpu.nim
```
