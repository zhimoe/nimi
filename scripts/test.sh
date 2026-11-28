#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ "$(uname -s)" = "Linux" ]; then
  exec ./scripts/test-linux.sh "$@"
fi
exec "${NIM:-nim}" r --hints:off scripts/run_tests.nim "$@"
