#!/bin/sh
# Linux regression suite. Without a display it re-executes itself under
# xvfb-run + dbus-run-session when those tools are available.
set -eu
cd "$(dirname "$0")/.."
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] &&
    command -v xvfb-run >/dev/null 2>&1 &&
    command -v dbus-run-session >/dev/null 2>&1; then
  exec xvfb-run -a dbus-run-session -- "$0" "$@"
fi
exec "${NIM:-nim}" r --hints:off scripts/run_tests.nim --target:linux "$@"
