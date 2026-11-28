# `nimi/cli` — Build, Dev & Packaging Toolchain

## Responsibility
Implements the `nimi` command-line tool (`src/nimi/cli.nim` dispatcher):
- `config.nim`: `nimi.json` loader, compiler flags, and resource copying
- `init.nim`: WebView and native UI project scaffolding
- `generate.nim`: compile-and-run TypeScript IPC client generation
- `dev.nim`: file-signature watcher, auto-rebuild, and `devCommand` process supervisor
- `doctor.nim`: host compiler, SDK, and runtime shared-library checks
- `build_macos.nim`: `.app` bundle, `.dylib` rebasing, codesign, `.dmg`, notarization
- `build_windows.nim` / `winres.nim`: native Win32 & `zig cc` cross-build, PNG→ICO, Manifest, Inno Setup
- `build_linux.nim`: Linux binary, `.desktop` entry, and `.deb` package

## Dependency Boundaries
- Standalone CLI tool: imports only `nimi/[env, paths, version]` and `std/*` (never links GUI backends).

## Independent Verification
```sh
./scripts/check.sh src/nimi/cli.nim
./scripts/test.sh test_cli_windows
```
