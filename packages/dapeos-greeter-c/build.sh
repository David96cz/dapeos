#!/bin/bash
set -euo pipefail
umask 022
if [ "$EUID" -ne 0 ]; then exec sudo bash "$0" "$@"; fi
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ARCH="$(dpkg --print-architecture)"
DEBARCH="$(dpkg --print-architecture)"
BUILD="$(mktemp -d)"
chmod 755 "$BUILD"
trap 'rm -rf "$BUILD"' EXIT
apt-get update -qq || true
apt-get install -y build-essential pkg-config libgtk-3-dev liblightdm-gobject-dev || {
    echo "Chybí vývojové balíčky GTK3/LightDM." >&2
    exit 1
}
pkg-config --exists gtk+-3.0 || { echo "Chybí pkg-config gtk+-3.0" >&2; exit 1; }
pkg-config --exists liblightdm-gobject-1 || { echo "Chybí pkg-config liblightdm-gobject-1" >&2; exit 1; }

command -v msgfmt >/dev/null 2>&1 || { echo "msgfmt (gettext) is required" >&2; exit 1; }
SRC_HASH="$(
  {
    cat "$HERE/src/dapeos-greeter.c"
    for po in "$HERE"/po/*.po; do
      if [ -f "$po" ]; then cat "$po"; fi
    done
  } | LC_ALL=C sha256sum | awk '{print $1}'
)"

gcc -O2 -Wall -o "$BUILD/dapeos-greeter" "$HERE/src/dapeos-greeter.c" \
  $(pkg-config --cflags gtk+-3.0 liblightdm-gobject-1) \
  $(pkg-config --libs gtk+-3.0 liblightdm-gobject-1)

PKG="$BUILD/pkg"
mkdir -p "$PKG/DEBIAN" "$PKG/usr/bin" "$PKG/usr/share/xgreeters" "$PKG/etc/lightdm"
cp "$BUILD/dapeos-greeter" "$PKG/usr/bin/"
cp "$HERE/dapeos-greeter.desktop" "$PKG/usr/share/xgreeters/"

for po in "$HERE"/po/*.po; do
  [ -f "$po" ] || continue
  lang="$(basename "$po" .po)"
  install -d -m 755 "$PKG/usr/share/locale/$lang/LC_MESSAGES"
  msgfmt -o "$PKG/usr/share/locale/$lang/LC_MESSAGES/dapeos-greeter.mo" "$po"
done
cat > "$PKG/DEBIAN/control" <<CTRL
Package: dapeos-greeter-c
Version: 1.0
Architecture: $ARCH
Maintainer: DapeOS <dapeos@localhost>
Depends: libgtk-3-0t64 | libgtk-3-0, libglib2.0-0t64 | libglib2.0-0, liblightdm-gobject-1-0
Description: DapeOS GTK LightDM greeter and lock screen
 Shared login and lock UI for DapeOS.
X-DapeOS-Source-SHA256: $SRC_HASH
CTRL
dpkg-deb --root-owner-group --build "$PKG" "$HERE/dapeos-greeter-c_1.0_${DEBARCH}.deb"
