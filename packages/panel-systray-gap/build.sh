#!/bin/bash
# Build xfce4-panel with configurable DapeOS systray icon spacing.
set -euo pipefail

if [ "$EUID" -ne 0 ]; then
    exec sudo --preserve-env=WORK bash "$0" "$@"
fi

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WORK="${WORK:-/tmp/dapeos-panel-systray-build}"
ARCH="$(dpkg --print-architecture)"
OUT="$HERE"

apt-get update
apt-get install -y --no-install-recommends \
    build-essential dpkg-dev devscripts fakeroot ca-certificates

if ! grep -Rqs '^deb-src' /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null; then
    cat > /etc/apt/sources.list.d/dapeos-deb-src.list <<'SRC'
deb-src http://deb.debian.org/debian trixie main contrib non-free non-free-firmware
deb-src http://deb.debian.org/debian trixie-updates main contrib non-free non-free-firmware
deb-src http://security.debian.org/debian-security trixie-security main contrib non-free non-free-firmware
SRC
    apt-get update
fi

apt-get build-dep -y xfce4-panel

rm -rf "$WORK"
mkdir -p "$WORK"
cd "$WORK"
apt-get source xfce4-panel
SRCDIR="$(find "$WORK" -maxdepth 1 -type d -name 'xfce4-panel-*' | head -n1)"
[ -n "$SRCDIR" ] || { echo "Source directory not found" >&2; exit 1; }
cd "$SRCDIR"

patch -p1 --forward < "$HERE/systray-gap.patch"

BASEVER="$(dpkg-parsechangelog -SVersion)"
NEWVER="${BASEVER}+dapeos1"
export DEBEMAIL="dapeos@localhost"
export DEBFULLNAME="DapeOS"
dch --newversion "$NEWVER" --distribution trixie \
    "Add configurable DapeOS system tray spacing."

dpkg-buildpackage -b -uc -us -j"$(nproc)"

DEB="$(find "$WORK" -maxdepth 1 -name "xfce4-panel_${NEWVER}_${ARCH}.deb" | head -n1)"
[ -n "$DEB" ] || DEB="$(find "$WORK" -maxdepth 1 -name "xfce4-panel_*_${ARCH}.deb" | head -n1)"
[ -n "$DEB" ] || { echo "Built xfce4-panel .deb not found" >&2; exit 1; }
cp -v "$DEB" "$OUT/"
echo
echo "Hotovo: $OUT/$(basename "$DEB")"
