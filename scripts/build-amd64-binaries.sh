#!/bin/bash
# Build and push the prebuilt AMD64 binaries used by the clean installer.
set -euo pipefail
if [ "$(dpkg --print-architecture)" != "amd64" ]; then
    echo "This script must run on amd64." >&2
    exit 1
fi
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$ROOT/packages/thunar-no-root"
./build.sh

# If the system already has the custom thunar-data, Debian's stock
# libthunarx-3-dev cannot be installed (it requires stock thunar-data).
# Install the matching libthunarx packages produced by the Thunar build so
# xfdesktop's build-dependencies resolve against the custom Thunar stack.
if dpkg-query -W -f='${Version}' thunar-data 2>/dev/null | grep -q '+dapeos'; then
    ARCH="$(dpkg --print-architecture)"
    LIBDEBS=()
    for pkg in libthunarx-3-0 gir1.2-thunarx-3.0 libthunarx-3-dev; do
        deb="$(find "$ROOT/packages/thunar-no-root" -maxdepth 1 \
            -name "${pkg}_*_${ARCH}.deb" -print 2>/dev/null | sort -V | tail -n1)"
        if [ -z "$deb" ]; then
            deb="$(find "$ROOT/packages/thunar-no-root" -maxdepth 1 \
                -name "${pkg}_*_all.deb" -print 2>/dev/null | sort -V | tail -n1)"
        fi
        if [ -z "$deb" ]; then
            echo "Chybí ${pkg} z Thunar buildu; xfdesktop nelze bez konfliktu sestavit." >&2
            exit 1
        fi
        LIBDEBS+=("$deb")
    done
    if [ "$EUID" -eq 0 ]; then
        apt-get install -y "${LIBDEBS[@]}"
    else
        sudo apt-get install -y "${LIBDEBS[@]}"
    fi
fi

cd "$ROOT/packages/xfdesktop-menu"
./build.sh
cd "$ROOT/packages/dapeos-greeter-c"
./build.sh
cd "$ROOT/packages/dapeos-quicksettings-c"
./build-deb.sh
cd "$ROOT/packages/dapeos-status-plugin"
./build.sh

cd "$ROOT"
echo "Hotovo. Balíčky jsou připravené:"
echo "  packages/thunar-no-root/thunar_4.20.2-1+deb13u1+dapeos10_amd64.deb"
echo "  packages/thunar-no-root/thunar-data_4.20.2-1+deb13u1+dapeos10_all.deb"
echo "  packages/xfdesktop-menu/xfdesktop4_4.20.1-1+dapeos2_amd64.deb"
echo "  packages/xfdesktop-menu/xfdesktop4-data_4.20.1-1+dapeos2_all.deb"
echo "  packages/dapeos-greeter-c/dapeos-greeter-c_1.0_amd64.deb"
echo "  packages/dapeos-quicksettings-c/dapeos-quicksettings-c_1.0_amd64.deb"
echo "  packages/dapeos-status-plugin/dapeos-status-plugin_1.0_amd64.deb"
echo "Teď je vědomě přidej a pushni sám:"
echo "  git add packages/thunar-no-root/thunar_4.20.2-1+deb13u1+dapeos10_amd64.deb packages/thunar-no-root/thunar-data_4.20.2-1+deb13u1+dapeos10_all.deb packages/thunar-no-root/libthunarx-3-0_4.20.2-1+deb13u1+dapeos10_amd64.deb packages/thunar-no-root/gir1.2-thunarx-3.0_4.20.2-1+deb13u1+dapeos10_amd64.deb packages/thunar-no-root/libthunarx-3-dev_4.20.2-1+deb13u1+dapeos10_amd64.deb packages/xfdesktop-menu/xfdesktop4_4.20.1-1+dapeos2_amd64.deb packages/xfdesktop-menu/xfdesktop4-data_4.20.1-1+dapeos2_all.deb packages/dapeos-greeter-c/dapeos-greeter-c_1.0_amd64.deb packages/dapeos-quicksettings-c/dapeos-quicksettings-c_1.0_amd64.deb packages/dapeos-status-plugin/dapeos-status-plugin_1.0_amd64.deb"
echo "  git commit -m 'build: amd64 binaries'"
echo "  git push origin dev"
