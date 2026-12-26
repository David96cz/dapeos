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
echo "  git add packages/thunar-no-root/thunar_4.20.2-1+deb13u1+dapeos10_amd64.deb packages/thunar-no-root/thunar-data_4.20.2-1+deb13u1+dapeos10_all.deb packages/xfdesktop-menu/xfdesktop4_4.20.1-1+dapeos2_amd64.deb packages/xfdesktop-menu/xfdesktop4-data_4.20.1-1+dapeos2_all.deb packages/dapeos-greeter-c/dapeos-greeter-c_1.0_amd64.deb packages/dapeos-quicksettings-c/dapeos-quicksettings-c_1.0_amd64.deb packages/dapeos-status-plugin/dapeos-status-plugin_1.0_amd64.deb"
echo "  git commit -m 'build: amd64 binaries'"
echo "  git push origin dev"
