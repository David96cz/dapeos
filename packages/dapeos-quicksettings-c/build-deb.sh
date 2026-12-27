#!/bin/bash
set -euo pipefail
umask 022
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ARCH="$(dpkg --print-architecture)"
BUILD="$(mktemp -d)"
chmod 755 "$BUILD"
trap 'rm -rf "$BUILD"' EXIT

command -v msgfmt >/dev/null 2>&1 || { echo "msgfmt (gettext) is required" >&2; exit 1; }
SRC_HASH="$(
  {
    cat "$HERE/src/dapeos-quicksettings.c"
    for po in "$HERE"/po/*.po; do
      if [ -f "$po" ]; then cat "$po"; fi
    done
  } | LC_ALL=C sha256sum | awk '{print $1}'
)"

gcc -O2 -Wall -o "$BUILD/dapeos-quicksettings-c" "$HERE/src/dapeos-quicksettings.c" \
  $(pkg-config --cflags gtk+-3.0 gio-2.0) \
  $(pkg-config --libs gtk+-3.0 gio-2.0) -lm

PKG="$BUILD/pkg"
mkdir -p "$PKG/DEBIAN" "$PKG/usr/local/bin"
cp "$BUILD/dapeos-quicksettings-c" "$PKG/usr/local/bin/"

for po in "$HERE"/po/*.po; do
  [ -f "$po" ] || continue
  lang="$(basename "$po" .po)"
  install -d -m 755 "$PKG/usr/share/locale/$lang/LC_MESSAGES"
  msgfmt -o "$PKG/usr/share/locale/$lang/LC_MESSAGES/dapeos-quicksettings.mo" "$po"
done
cat > "$PKG/DEBIAN/control" <<CTRL
Package: dapeos-quicksettings-c
Version: 1.0
Architecture: $ARCH
Maintainer: DapeOS <dapeos@localhost>
Depends: libgtk-3-0t64 | libgtk-3-0, libglib2.0-0t64 | libglib2.0-0, libpango-1.0-0t64 | libpango-1.0-0, libcairo2, libgdk-pixbuf-2.0-0t64 | libgdk-pixbuf-2.0-0
Description: DapeOS C quick settings
 Lightweight GTK quick settings for DapeOS.
X-DapeOS-Source-SHA256: $SRC_HASH
CTRL
dpkg-deb --root-owner-group --build "$PKG" "$HERE/dapeos-quicksettings-c_1.0_${ARCH}.deb"
