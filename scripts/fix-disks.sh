#!/bin/bash
# Pin all internal non-system data disks into fstab and mount them now.
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then exec sudo bash "$0" "$@"; fi

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
USER_NAME="${SUDO_USER:-}"
if [ -z "$USER_NAME" ] || [ "$USER_NAME" = "root" ]; then
    USER_NAME="$(getent passwd | awk -F: '$3 >= 1000 && $3 < 65000 {print $1; exit}')"
fi
python3 "$ROOT/scripts/dapeos-internal-disks" "$USER_NAME"
systemctl daemon-reload
mount -a
