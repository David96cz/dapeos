#!/bin/bash
# Refresh DapeOS icon theme after removing the old flat folder override.
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then exec sudo bash "$0" "$@"; fi

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
USER_NAME="${SUDO_USER:-}"
if [ -z "$USER_NAME" ] || [ "$USER_NAME" = "root" ]; then
    USER_NAME="$(getent passwd | awk -F: '$3 >= 1000 && $3 < 65000 {print $1; exit}')"
fi
if [ -z "$USER_NAME" ]; then
    echo "No desktop user found." >&2
    exit 1
fi

install -m 755 "$ROOT/contents/xfce/scripts/dapeos-theme-sync" /usr/local/bin/dapeos-theme-sync
USER_ID="$(id -u "$USER_NAME")"
USER_HOME="$(getent passwd "$USER_NAME" | cut -d: -f6)"

runuser -u "$USER_NAME" -- env \
    HOME="$USER_HOME" \
    DISPLAY="${DISPLAY:-:0}" \
    XAUTHORITY="${XAUTHORITY:-$USER_HOME/.Xauthority}" \
    XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
    DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
    /usr/local/bin/dapeos-theme-sync || true
