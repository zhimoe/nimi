# `nimi/core` — Application & Host Policy Layer

## Responsibility
Platform-independent desktop application policy, window lifecycle, typed/background/streaming IPC, VFS `FileServer`, desktop APIs (menus, tray, dialogs, clipboard, shortcuts, file watching, notifications, Now Playing), and host utilities (`paths`, `log`, `shell`, `tasks`, `document`).

## Entrypoints
- Public default facade: `src/nimi.nim`
- Opt-in host facades: `src/nimi/log.nim`, `src/nimi/paths.nim`, `src/nimi/shell.nim`, `src/nimi/tasks.nim`
- Key submodules:
  - `app.nim`: application singleton, lifecycle, and platform bootstrap composition root
  - `window.nim` / `window_base.nim` / `window_bridge.nim` / `window_state.nim`: window creation, geometry autosave, and WebView IPC bridge
  - `ipc.nim` / `ipc_registry.nim` / `ipc_macros.nim` / `ipc_tsgen.nim` / `ipcpool.nim`: UI-thread & worker-pool IPC, streaming chunks, and TypeScript generation

## Dependency Boundaries & Threading Rules
- Host operations use `platform/contract` and shared helpers such as `platform/[loop, scheme, singleinstance, loginargs]`. Native UI stays opt-in via `nimi/ui`.
- `app.nim` selects the backend, wake hook and default renderer. It also calls the backend-specific WebView and login-item implementations before startup.
- **Threading**: UI/window/menu APIs are main-thread only; cross-thread work must exchange `SharedBytes` via `sharedqueue.nim` (`ipcpool.nim`, `pageevents.nim`, `tasks.nim`) without sharing GC/ARC refs across threads.

## Independent Verification
```sh
./scripts/check.sh
./scripts/test.sh --core-only ipc loop host_foundation fileserver window_options menu_callbacks
```
