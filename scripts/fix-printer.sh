#!/bin/bash
# Enable automatic discovery/creation of network printer queues.
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then exec sudo bash "$0" "$@"; fi

DEBIAN_FRONTEND=noninteractive apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y cups-browsed

CONF=/etc/cups/cups-browsed.conf
if [ -f "$CONF" ]; then
    if grep -qE '^[[:space:]]*CreateIPPPrinterQueues' "$CONF"; then
        sed -i -E 's/^[[:space:]]*CreateIPPPrinterQueues.*/CreateIPPPrinterQueues All/' "$CONF"
    else
        printf '\nCreateIPPPrinterQueues All\n' >> "$CONF"
    fi
    if grep -qE '^[[:space:]]*BrowseRemoteProtocols' "$CONF"; then
        sed -i -E 's/^[[:space:]]*BrowseRemoteProtocols.*/BrowseRemoteProtocols dnssd/' "$CONF"
    else
        printf 'BrowseRemoteProtocols dnssd\n' >> "$CONF"
    fi
fi

systemctl enable --now cups avahi-daemon cups-browsed
systemctl restart cups-browsed
echo "Hotovo. Síťová tiskárna se má objevit automaticky; WPS tlačítko na tiskárně nemusíš používat."
