# `nimi/platform` — Platform Contract & OS Backends

## Responsibility
Defines the OS-neutral `Backend` / `NativeWindow` / `SurfaceHandler` contract and implements the three desktop backends:
- `darwin/`: AppKit, WKWebView, Carbon hotkeys, FSEvents, SMAppService/LaunchAgent, MediaPlayer
- `windows/`: Win32 (`host.c`), WebView2 (`webview2.c`), IMM32, CF_HTML clipboard, `ReadDirectoryChangesW`
- `linux/`: dynamic `dlopen` bindings (`ffi_*.nim`, `gst.nim`), GTK4, WebKitGTK 6, X11 hotkeys, inotify, MPRIS2

## Shared Platform Primitives
- `contract.nim`: sole interface between `core` and platform backends
- `unsupported.nim`: explicit `UnsupportedBackendError` defaults for all backend/window callbacks
- `accel.nim`: cross-platform shortcut/accelerator tokenizer
- `bridge.nim`: WebView JS bridge script & secret/token injection
- `scheme.nim`: safe relative path normalization, MIME lookup, and disk scheme serving
- `loop.nim`: thread-safe main-loop closure queue and wake hooks

## Dependency Boundaries
- **Forbidden imports**: `platform/**` MUST NEVER import `core/*`, `ui/*`, `render/*`, or `effects/*`.
- Add new OS capabilities to `contract.nim` + `unsupported.nim` first, then wire each backend independently in its own domain file (`window.nim`, `menu.nim`, `desktop.nim`, `shortcuts.nim`, `tray.nim`, `watch.nim`).

## Independent Verification
```sh
./scripts/check.sh   # statically checks darwin, linux, and windows backends in ~2s
./scripts/test.sh test_platform_contract test_accel test_windows_input test_windows_menu_plan
```
