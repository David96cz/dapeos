#!/bin/bash
# Repair DapeOS autologin and install the primary-monitor-only greeter.
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then exec sudo bash "$0" "$@"; fi

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
AUTOLOGIN="/etc/lightdm/lightdm.conf.d/autologin.conf"

# If autologin is enabled, make sure LightDM starts the XFCE session.
if [ -f "$AUTOLOGIN" ]; then
    user="$(sed -n 's/^autologin-user=//p' "$AUTOLOGIN" | head -n1)"
    if [ -n "$user" ]; then
        printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\nautologin-session=xfce\n' \
            "$user" > "$AUTOLOGIN"
    fi
elif grep -q '^autologin-user=' /etc/lightdm/lightdm.conf 2>/dev/null; then
    user="$(sed -n 's/^autologin-user=//p' /etc/lightdm/lightdm.conf | head -n1)"
    if [ -n "$user" ]; then
        printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\nautologin-session=xfce\n' \
            "$user" > "$AUTOLOGIN"
    fi
fi

# Build and install the updated greeter, then restart LightDM to apply both.
bash "$ROOT/scripts/dapeos-greeter-install.sh"
systemctl restart lightdm
