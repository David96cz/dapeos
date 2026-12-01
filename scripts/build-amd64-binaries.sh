#!/bin/bash
# Build and push the prebuilt AMD64 binaries used by the clean installer.
set -euo pipefail
if [ "$(dpkg --print-architecture)" != "amd64" ]; then
    echo "This script must run on amd64." >&2
    exit 1
fi
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$ROOT/packages/dapeos-greeter-c"
./build.sh
cd "$ROOT/packages/dapeos-quicksettings-c"
./build-deb.sh
cd "$ROOT/packages/dapeos-status-plugin"
./build.sh

cd "$ROOT"
echo "Hotovo. Balíčky jsou připravené:"
echo "  packages/dapeos-greeter-c/dapeos-greeter-c_1.0_amd64.deb"
echo "  packages/dapeos-quicksettings-c/dapeos-quicksettings-c_1.0_amd64.deb"
echo "  packages/dapeos-status-plugin/dapeos-status-plugin_1.0_amd64.deb"
echo "Teď je vědomě přidej a pushni sám:"
echo "  git add packages/dapeos-greeter-c/dapeos-greeter-c_1.0_amd64.deb packages/dapeos-quicksettings-c/dapeos-quicksettings-c_1.0_amd64.deb packages/dapeos-status-plugin/dapeos-status-plugin_1.0_amd64.deb"
echo "  git commit -m 'build: amd64 binaries'"
echo "  git push origin dev"
