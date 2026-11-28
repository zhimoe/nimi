#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
exec "${NIM:-nim}" r --hints:off scripts/check.nim "$@"
