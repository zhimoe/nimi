#!/bin/sh
# Run as root inside a disposable Ubuntu container against the release artifacts.
set -eu

packages=$1
arch=$(dpkg --print-architecture)
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y --no-install-recommends \
  "$packages/nimi-hello-linux-$arch.deb" "$packages/nimi-document-linux-$arch.deb" \
  xvfb xauth dbus-x11 fonts-dejavu-core desktop-file-utils libglib2.0-bin
useradd -m nimi-smoke
smoke_home=/home/nimi-smoke
install -d -m 700 -o nimi-smoke -g nimi-smoke "$smoke_home/runtime"
cd "$smoke_home"

run() {
  runuser -u nimi-smoke -- env -i HOME="$smoke_home" USER=nimi-smoke LOGNAME=nimi-smoke \
    PATH=/usr/local/bin:/usr/bin:/bin XDG_RUNTIME_DIR="$smoke_home/runtime" LC_ALL=C NIMI_SMOKE=install \
    NIMI_SMOKE_OUT="$smoke_home/smoke" "$@"
}

run xvfb-run -a dbus-run-session -- timeout 45 /usr/bin/hello-nimi
test "$(cat smoke)" = "first_paint hello_webview"
echo "Installed Hello opened its WebView and completed IPC"
rm smoke

run sh -c 'printf "%s\n" "Install smoke" > "Test document.nimidoc"'
test "$(run gio info -a standard::content-type 'Test document.nimidoc' |
  sed -n 's/^ *standard::content-type: //p')" = application/vnd.nimi.document
desktop-file-validate /usr/share/applications/nimi-document.desktop
run xvfb-run -a dbus-run-session -- timeout 45 sh -eu -c '
  gio launch /usr/share/applications/nimi-document.desktop "Test document.nimidoc"
  while ! test -s smoke; do sleep 1; done
  test "$(cat smoke)" = "first_paint document_opened Test document.nimidoc"
'
echo "Installed document handler opened a .nimidoc file through its desktop entry"

apt-get purge -y hello-nimi nimi-document
test ! -e /usr/bin/hello-nimi
test ! -e /usr/share/mime/packages/nimi-document.xml
