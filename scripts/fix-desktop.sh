#!/bin/bash
# Fix the already installed DapeOS desktop: latest Thunar, status plugin and
# quick settings from the current source tree.
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then exec sudo bash "$0" "$@"; fi

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
ARCH="$(dpkg --print-architecture)"
TROOT="$ROOT/packages/thunar-no-root"
TDEB="$(find "$TROOT" -maxdepth 1 -name "thunar_*_${ARCH}.deb" -print 2>/dev/null | sort -V | tail -n1)"
DDEB="$(find "$TROOT" -maxdepth 1 -name "thunar-data_*_all.deb" -print 2>/dev/null | sort -V | tail -n1)"
if [ -z "$TDEB" ] || [ -z "$DDEB" ]; then
    echo "Thunar packages not found for $ARCH." >&2
    exit 1
fi

apt-mark unhold thunar thunar-data >/dev/null 2>&1 || true
apt-get install -y "$TDEB" "$DDEB"
apt-mark hold thunar thunar-data >/dev/null 2>&1 || true

( cd "$ROOT/packages/dapeos-status-plugin" && ./build.sh )
apt-get install -y "$ROOT/packages/dapeos-status-plugin/dapeos-status-plugin_1.0_${ARCH}.deb"

( cd "$ROOT/packages/dapeos-quicksettings-c" && ./build-deb.sh )
apt-get install -y "$ROOT/packages/dapeos-quicksettings-c/dapeos-quicksettings-c_1.0_${ARCH}.deb"

# Restart the panel if we know the desktop user and a display.
if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && [ -n "${DISPLAY:-}" ]; then
    USER_ID="$(id -u "$SUDO_USER")"
    runuser -u "$SUDO_USER" -- env \
        DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        /usr/local/bin/dapeos-panel-restart >/dev/null 2>&1 || true
fi

# The running Thunar daemon would keep the old binary; let the next window start fresh.
if [ -n "${SUDO_USER:-}" ]; then
    pkill -u "$SUDO_USER" -x thunar 2>/dev/null || true
fi

echo "Hotovo. Thunar je aktualizovaný; panel byl restartován. Nové quick settings se načtou při dalším otevření."
