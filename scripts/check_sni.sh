#!/bin/sh
# Invoke inside an isolated dbus-run-session and a graphical session.
set -eu
"$1" &
watcher=$!
trap 'kill "$watcher" 2>/dev/null || true' EXIT
gdbus wait --session --timeout 5 org.kde.StatusNotifierWatcher
"$2" --with-watcher
wait "$watcher"
trap - EXIT
