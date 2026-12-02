#!/bin/sh
set -eu

packages=$(cd "$1" && pwd)
work=$(mktemp -d)
mountpoint="$work/mounted"
trap 'hdiutil detach "$mountpoint" -quiet 2>/dev/null || :; rm -rf "$work"' EXIT
mkdir -p "$mountpoint" "$work/Applications"
cd "$work"

install_app() {
  archive=$1
  name=$2
  hdiutil verify "$archive" -quiet
  hdiutil attach "$archive" -mountpoint "$mountpoint" -readonly -nobrowse -quiet
  ditto "$mountpoint/$name.app" "$work/Applications/$name.app"
  hdiutil detach "$mountpoint" -quiet
  codesign --verify --deep --strict "$work/Applications/$name.app"
  if codesign -dv "$work/Applications/$name.app" 2>&1 | rg -q '^Authority=Developer ID'; then
    xcrun stapler validate "$archive"
    xcrun stapler validate "$work/Applications/$name.app"
    spctl --assess --type execute "$work/Applications/$name.app"
  fi
}

wait_marker() {
  expected=$1
  for _ in $(seq 1 60); do
    if test -f "$work/smoke" && test "$(cat "$work/smoke")" = "$expected"; then
      rm "$work/smoke"
      return
    fi
    sleep 1
  done
  echo "Installed app did not report $expected" >&2
  exit 1
}

install_app "$packages/nimi-hello-darwin-arm64.dmg" "Hello Nimi"
open -n -a "$work/Applications/Hello Nimi.app" \
  --env NIMI_SMOKE=install --env "NIMI_SMOKE_OUT=$work/smoke"
wait_marker "first_paint hello_webview"

install_app "$packages/nimi-document-darwin-arm64.dmg" "Nimi Document"
type=$(plutil -extract CFBundleDocumentTypes.0.LSItemContentTypes.0 raw \
  "$work/Applications/Nimi Document.app/Contents/Info.plist")
test "$type" = com.example.nimi-document.nimidoc
printf '%s\n' "Install smoke" > "$work/Test document.nimidoc"
open -n -a "$work/Applications/Nimi Document.app" "$work/Test document.nimidoc" \
  --env NIMI_SMOKE=install --env "NIMI_SMOKE_OUT=$work/smoke"
wait_marker "first_paint document_opened Test document.nimidoc"
