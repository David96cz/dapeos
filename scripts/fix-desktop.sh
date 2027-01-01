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
LDEB="$(find "$TROOT" -maxdepth 1 -name "libthunarx-3-0_*_${ARCH}.deb" -print 2>/dev/null | sort -V | tail -n1)"
if [ -z "$TDEB" ] || [ -z "$DDEB" ]; then
    echo "Thunar packages not found for $ARCH." >&2
    exit 1
fi

apt-mark unhold thunar thunar-data >/dev/null 2>&1 || true
apt-get install -y "$TDEB" "$DDEB" ${LDEB:+"$LDEB"}
apt-mark hold thunar thunar-data >/dev/null 2>&1 || true

apt-get install -y xcape rfkill firmware-brcm80211 mate-polkit libfuse2t64 x11-xserver-utils
if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
    pkill -u "$SUDO_USER" -x lxpolkit 2>/dev/null || true
    pkill -u "$SUDO_USER" -x inotifywait 2>/dev/null || true
    pkill -u "$SUDO_USER" -f "[a]pp-uninstaller" 2>/dev/null || true
    lxhome="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
    rm -f "$lxhome/.config/autostart/lxpolkit.desktop"
fi

( cd "$ROOT/packages/dapeos-status-plugin" && ./build.sh )
apt-get install -y --reinstall "$ROOT/packages/dapeos-status-plugin/dapeos-status-plugin_1.0_${ARCH}.deb"

( cd "$ROOT/packages/dapeos-quicksettings-c" && ./build-deb.sh )
apt-get install -y --reinstall "$ROOT/packages/dapeos-quicksettings-c/dapeos-quicksettings-c_1.0_${ARCH}.deb"
if [ -f "$ROOT/contents/firmware/brcm/BCM20702A1-0b05-17cb.hcd" ]; then
    install -d -m 755 /usr/lib/firmware/brcm
    install -m 644 "$ROOT/contents/firmware/brcm/BCM20702A1-0b05-17cb.hcd" /usr/lib/firmware/brcm/
    modprobe -r btusb 2>/dev/null || true
    modprobe btusb 2>/dev/null || true
    systemctl restart bluetooth 2>/dev/null || true
fi
( cd "$ROOT/packages/dapeos-greeter-c" && ./build.sh )
apt-get install -y --reinstall "$ROOT/packages/dapeos-greeter-c/dapeos-greeter-c_1.0_${ARCH}.deb"
WDEB="$(find "$ROOT/packages/whiskermenu-no-run" -maxdepth 1 -name "xfce4-whiskermenu-plugin_*_${ARCH}.deb" -print 2>/dev/null | sort -V | tail -n1)"
PDEB="$(find "$ROOT/packages/panel-systray-gap" -maxdepth 1 -name "xfce4-panel_*_${ARCH}.deb" -print 2>/dev/null | sort -V | tail -n1)"

# Keep Wine's XDG integration working even when the session does not export
# XDG_CURRENT_DESKTOP, and publish new .exe shortcuts after the installer exits.
if [ -f /usr/local/bin/wine ]; then
    python3 - <<'PYWRAP'
from pathlib import Path
p = Path("/usr/local/bin/wine")
lines = p.read_text(encoding="utf-8").splitlines()
if not any(line.startswith("export XDG_CURRENT_DESKTOP=") for line in lines):
    lines.insert(1, 'export XDG_CURRENT_DESKTOP="${XDG_CURRENT_DESKTOP:-XFCE}"')
if not any(line.startswith("export WINE_HOST_XDG_CURRENT_DESKTOP=") for line in lines):
    idx = 2 if len(lines) > 1 and lines[1].startswith("export XDG_CURRENT_DESKTOP=") else 1
    lines.insert(idx, 'export WINE_HOST_XDG_CURRENT_DESKTOP="${WINE_HOST_XDG_CURRENT_DESKTOP:-$XDG_CURRENT_DESKTOP}"')
if not any("dapeos-wine-sync" in line for line in lines):
    sync = "command -v dapeos-wine-sync >/dev/null 2>&1 && dapeos-wine-sync >/dev/null 2>&1 || true"
    for i, line in enumerate(lines):
        if line.strip() == '/usr/bin/wine "$@"':
            lines.insert(i + 1, sync)
            break
p.write_text("\n".join(lines) + "\n", encoding="utf-8")
PYWRAP
fi

# Older DapeOS installs disabled Wine's winemenubuilder. That suppressed both
# menu entries and desktop shortcuts for Windows applications, so re-enable it.
if [ -f /etc/environment ]; then
    sed -i '/WINEDLLOVERRIDES=.*winemenubuilder.exe=d/d' /etc/environment
fi

# Applications such as Bambu Studio request en_GB even when the session is Czech.
if command -v localedef >/dev/null 2>&1 && [ ! -d /usr/lib/locale/en_GB.utf8 ]; then
    localedef -i en_GB -f UTF-8 en_GB.UTF-8 2>/dev/null || true
fi

if [ -n "$PDEB" ]; then
    apt-mark unhold xfce4-panel >/dev/null 2>&1 || true
    apt-get install -y --reinstall "$PDEB"
    apt-mark hold xfce4-panel >/dev/null 2>&1 || true
    if [ -f "$ROOT/contents/xfce/scripts/xfce4-panel" ]; then
        install -m 755 "$ROOT/contents/xfce/scripts/xfce4-panel" /usr/bin/xfce4-panel
    fi
fi
if [ -n "$WDEB" ]; then
    apt-mark unhold xfce4-whiskermenu-plugin >/dev/null 2>&1 || true
    apt-get install -y --reinstall "$WDEB"
    apt-mark hold xfce4-whiskermenu-plugin >/dev/null 2>&1 || true
fi

# Install and refresh the corrected icon theme if present in this tree.
if [ -f "$ROOT/contents/xfce/scripts/dapeos-theme-sync" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-theme-sync" /usr/local/bin/dapeos-theme-sync
fi
if [ -x /usr/bin/xfce4-panel.distrib ] && [ -f "$ROOT/contents/xfce/scripts/xfce4-panel" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/xfce4-panel" /usr/bin/xfce4-panel
    install -d -m 755 /usr/local/bin
    install -m 755 "$ROOT/contents/xfce/scripts/xfce4-panel" /usr/local/bin/xfce4-panel
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-touchpad" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-touchpad" /usr/local/bin/dapeos-touchpad
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-lockscreen" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-lockscreen" /usr/local/bin/dapeos-lockscreen
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-lock-timers" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-lock-timers" /usr/local/bin/dapeos-lock-timers
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-media" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-media" /usr/local/bin/dapeos-media
fi
if [ -f "$ROOT/contents/xfce/scripts/shortcut-manager" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/shortcut-manager" /usr/local/bin/shortcut-manager
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-wine-sync" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-wine-sync" /usr/local/bin/dapeos-wine-sync
fi
rm -f /usr/local/bin/dapeos-lock-idle
if [ -f "$ROOT/contents/xfce/scripts/lightdm-settings" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/lightdm-settings" /usr/local/bin/lightdm-settings
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-panel-watch" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-panel-watch" /usr/local/bin/dapeos-panel-watch
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-network-watch" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-network-watch" /usr/local/bin/dapeos-network-watch
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-panel-restart" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-panel-restart" /usr/local/bin/dapeos-panel-restart
fi
if [ -f "$ROOT/contents/xfce/scripts/cad-menu" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/cad-menu" /usr/local/bin/cad-menu
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-show-desktop" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-show-desktop" /usr/local/bin/dapeos-show-desktop
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-superkey" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-superkey" /usr/local/bin/dapeos-superkey
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-appimage" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-appimage" /usr/local/bin/dapeos-appimage
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-appimage-update" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-appimage-update" /usr/local/bin/dapeos-appimage-update
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-update" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-update" /usr/local/bin/dapeos-update
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-tar" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-tar" /usr/local/bin/dapeos-tar
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-tar-run" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-tar-run" /usr/local/bin/dapeos-tar-run
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-installer" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-installer" /usr/local/bin/dapeos-installer
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-install-deb" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-install-deb" /usr/local/bin/dapeos-install-deb
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-install-spotify" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-install-spotify" /usr/local/bin/dapeos-install-spotify
fi
if [ -f "$ROOT/contents/xfce/scripts/xdg-open" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/xdg-open" /usr/local/bin/xdg-open
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-appimage-run" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-appimage-run" /usr/local/bin/dapeos-appimage-run
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-tray-settings" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-tray-settings" /usr/local/bin/dapeos-tray-settings
fi
if [ -f "$ROOT/contents/xfce/scripts/app-uninstaller" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/app-uninstaller" /usr/local/bin/app-uninstaller
fi
if [ -f "$ROOT/contents/xfce/scripts/dapeos-mime-defaults" ]; then
    install -m 755 "$ROOT/contents/xfce/scripts/dapeos-mime-defaults" /usr/local/bin/dapeos-mime-defaults
fi
if [ -f "$ROOT/contents/xfce/config/dapeos-installer.desktop" ]; then
    install -m 644 "$ROOT/contents/xfce/config/dapeos-installer.desktop" /usr/share/applications/dapeos-installer.desktop
fi
if [ -f "$ROOT/contents/xfce/icons/dapeos-installer.svg" ]; then
    install -d -m 755 /usr/share/icons/hicolor/scalable/apps
    install -m 644 "$ROOT/contents/xfce/icons/dapeos-installer.svg" \
        /usr/share/icons/hicolor/scalable/apps/dapeos-installer.svg
    gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi
rm -f /usr/share/applications/dapeos-appimage.desktop /usr/share/applications/dapeos-tar.desktop
if [ -f "$ROOT/contents/xfce/config/mime/dapeos-appimage.xml" ]; then
    install -d -m 755 /usr/share/mime/packages
    install -m 644 "$ROOT/contents/xfce/config/mime/dapeos-appimage.xml" /usr/share/mime/packages/90-dapeos-appimage.xml
    update-mime-database /usr/share/mime >/dev/null 2>&1 || true
fi
if [ -f "$ROOT/contents/locale/cs/LC_MESSAGES/dapeos.mo" ]; then
    install -d -m 755 /usr/share/locale/cs/LC_MESSAGES
    install -m 644 "$ROOT/contents/locale/cs/LC_MESSAGES/dapeos.mo" /usr/share/locale/cs/LC_MESSAGES/dapeos.mo
fi

# Restart the panel if we know the desktop user and a display.
if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && [ -n "${DISPLAY:-}" ]; then
    USER_ID="$(id -u "$SUDO_USER")"
    USER_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
    runuser -u "$SUDO_USER" -- env \
        DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        /usr/local/bin/dapeos-panel-restart >/dev/null 2>&1 || true
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" \
        DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        /usr/local/bin/dapeos-theme-sync >/dev/null 2>&1 || true
    # Super+D is an xfwm4 action; remove the old invalid command entry.
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        sh -c 'for p in $(xfconf-query -c xfce4-keyboard-shortcuts -l 2>/dev/null | grep -E "/(Super_L|Super_R)$"); do xfconf-query -c xfce4-keyboard-shortcuts -p "$p" -r >/dev/null 2>&1 || true; done; xfconf-query -c xfce4-keyboard-shortcuts -p "/xfwm4/custom/<Super>d" -r >/dev/null 2>&1 || true; xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/Menu" -r >/dev/null 2>&1 || true; xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/<Super>F1" -r >/dev/null 2>&1 || true; xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/<Alt>F1" -n -t string -s xfce4-popup-whiskermenu >/dev/null 2>&1 || xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/<Alt>F1" -s xfce4-popup-whiskermenu >/dev/null 2>&1 || true; xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/<Super>d" -n -t string -s dapeos-show-desktop >/dev/null 2>&1 || xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/<Super>d" -s dapeos-show-desktop >/dev/null 2>&1 || true'
    runuser -u "$SUDO_USER" -- env HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        xdg-mime default wine.desktop application/vnd.microsoft.portable-executable application/x-msdownload application/x-ms-dos-executable application/x-msdos-program >/dev/null 2>&1 || true; xdg-mime default dapeos-installer.desktop application/vnd.debian.binary-package application/x-dapeos-appimage application/x-pie-executable application/x-appimage application/x-compressed-tar application/gzip application/x-xz application/x-lzma application/x-bzip2 application/x-zstd application/zstd application/x-tar application/x-dapeos-tar application/x-xz-compressed-tar application/x-gzip-compressed-tar application/x-bzip-compressed-tar application/x-lzma-compressed-tar application/x-zstd-compressed-tar application/vnd.flatpak.ref >/dev/null 2>&1 || true
    rm -f "$USER_HOME/.local/share/applications/gdebi.desktop"
    runuser -u "$SUDO_USER" -- env HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        /usr/local/bin/dapeos-mime-defaults >/dev/null 2>&1 || true
    runuser -u "$SUDO_USER" -- env HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        xdg-mime default dapeos-installer.desktop application/vnd.debian.binary-package application/x-dapeos-appimage application/x-pie-executable application/x-appimage application/x-compressed-tar application/gzip application/x-xz application/x-lzma application/x-bzip2 application/x-zstd application/zstd application/x-tar application/x-dapeos-tar application/x-xz-compressed-tar application/x-gzip-compressed-tar application/x-bzip-compressed-tar application/x-lzma-compressed-tar application/x-zstd-compressed-tar application/vnd.flatpak.ref >/dev/null 2>&1 || true
    # Keep WhiskerMenu on colored app icons, not symbolic monochrome ones.
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        sh -c 'for p in $(xfconf-query -c xfce4-panel -l 2>/dev/null | grep "/symbolic-icons$"); do xfconf-query -c xfce4-panel -p "$p" -s false >/dev/null 2>&1 || true; done; xfconf-query -c xfce4-panel -p /plugins/plugin-1/symbolic-icons -n -t bool -s false >/dev/null 2>&1 || true'
    # Restart the watcher so the new quick-settings binary gets preloaded now.
    pkill -u "$SUDO_USER" -f '[d]apeos-panel-watch' 2>/dev/null || true
    pkill -u "$SUDO_USER" -f '[d]apeos-quicksettings' 2>/dev/null || true
    # Orphaned xfconf monitors inherit the watcher's flock fd and block restarts.
    pkill -u "$SUDO_USER" -f '[x]fconf-query -c xfce4-panel -m' 2>/dev/null || true
    pkill -u "$SUDO_USER" -f '[x]fconf-query -c xsettings -m' 2>/dev/null || true
    sleep 0.3
    pkill -u "$SUDO_USER" -f '[d]apeos-network-watch' 2>/dev/null || true
    sleep 0.3
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" \
        DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        setsid /usr/local/bin/dapeos-panel-watch >/dev/null 2>&1 < /dev/null &
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" \
        DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        setsid /usr/local/bin/dapeos-network-watch >/dev/null 2>&1 < /dev/null &
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        /usr/local/bin/dapeos-touchpad >/dev/null 2>&1 || true
    for d in "$USER_HOME/Stažené" "$USER_HOME/Downloads"; do
        for f in "$d"/*.AppImage; do
            [ -f "$f" ] && chmod -x "$f" || true
        done
    done
    # Install the DapeOS Thunar actions without dropping user-defined ones.
    if [ -f "$ROOT/contents/xfce/config/Thunar/uca.xml" ]; then
        install -d -m 755 "$USER_HOME/.config/Thunar"
        if [ ! -f "$USER_HOME/.config/Thunar/uca.xml" ]; then
            install -m 644 "$ROOT/contents/xfce/config/Thunar/uca.xml" "$USER_HOME/.config/Thunar/uca.xml"
        else
            python3 - "$USER_HOME/.config/Thunar/uca.xml" "$ROOT/contents/xfce/config/Thunar/uca.xml" <<'PYMERGE'
import shutil, sys, xml.etree.ElementTree as ET
target, template = sys.argv[1], sys.argv[2]
try:
    tree = ET.parse(target)
    root = tree.getroot()
    by_id = {a.findtext("unique-id"): a for a in root.findall("action")}
    for action in ET.parse(template).getroot().findall("action"):
        uid = action.findtext("unique-id")
        old = by_id.get(uid)
        if old is not None:
            index = list(root).index(old)
            root.remove(old)
            root.insert(index, action)
        else:
            root.append(action)
    tree.write(target, encoding="UTF-8", xml_declaration=True)
except Exception:
    shutil.copy2(template, target)
PYMERGE
        fi
        chown -R "$SUDO_USER:$SUDO_USER" "$USER_HOME/.config/Thunar" 2>/dev/null || true
    fi
    # Hide xterm/uxterm even when they are pulled in later by Steam.
    for app in debian-xterm.desktop debian-uxterm.desktop xterm.desktop uxterm.desktop; do
        target="$USER_HOME/.local/share/applications/$app"
        if [ -f "$target" ]; then
            grep -q '^NoDisplay=' "$target" || echo 'NoDisplay=true' >> "$target"
            grep -q '^Hidden=' "$target" || echo 'Hidden=true' >> "$target"
        else
            install -d -m 755 "$USER_HOME/.local/share/applications"
            cat > "$target" <<EOF
[Desktop Entry]
Type=Application
Name=${app%.desktop}
Exec=${app%.desktop}
Icon=utilities-terminal
NoDisplay=true
Hidden=true
X-DapeOS-Custom=true
EOF
            chown "$SUDO_USER:$SUDO_USER" "$target" 2>/dev/null || true
        fi
    done
    rm -f "$USER_HOME/.config/autostart/lxpolkit.desktop"
    rm -f "$USER_HOME/.local/share/applications/dapeos-appimage.desktop" "$USER_HOME/.local/share/applications/dapeos-tar.desktop"
    for _f in "$USER_HOME"/.local/share/applications/dapeos-appimage-*.desktop; do
        [ -f "$_f" ] || continue
        _slug="${_f##*/dapeos-appimage-}"; _slug="${_slug%.desktop}"
        sed -i "s|^Exec=.*|Exec=/usr/local/bin/dapeos-appimage-run ${_slug} %U|" "$_f"
        sed -i '/^Path=/d' "$_f"
    done
    if [ -f "$ROOT/contents/xfce/config/gtk-3.0/gtk.css" ]; then
        mkdir -p "$USER_HOME/.config/gtk-3.0"
        if [ -f "$USER_HOME/.config/gtk-3.0/gtk.css" ]; then
            sed -i '/XfdesktopIconView-cell-text-width-proportion/d' "$USER_HOME/.config/gtk-3.0/gtk.css" 2>/dev/null || true
        fi
        if ! grep -q 'XfdesktopIconView-ellipsize-icon-labels' "$USER_HOME/.config/gtk-3.0/gtk.css" 2>/dev/null; then
            cat "$ROOT/contents/xfce/config/gtk-3.0/gtk.css" >> "$USER_HOME/.config/gtk-3.0/gtk.css"
        fi
        chown -R "$SUDO_USER:$SUDO_USER" "$USER_HOME/.config/gtk-3.0" 2>/dev/null || true
    fi
    mkdir -p "$USER_HOME/.config/autostart"
    cat > "$USER_HOME/.config/autostart/light-locker.desktop" <<'DESK'
[Desktop Entry]
Type=Application
Name=Screen Locker
Hidden=true
DESK
    cat > "$USER_HOME/.config/autostart/dapeos-lockscreen.desktop" <<'DESK'
[Desktop Entry]
Type=Application
Name=DapeOS Screen Locker
Exec=/usr/local/bin/dapeos-lockscreen
Terminal=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
DESK
    cat > "$USER_HOME/.config/autostart/dapeos-superkey.desktop" <<'DESK'
[Desktop Entry]
Type=Application
Name=DapeOS Super Key
Exec=/usr/local/bin/dapeos-superkey
OnlyShowIn=XFCE;
NoDisplay=true
X-GNOME-Autostart-enabled=true
DESK
    pkill -u "$SUDO_USER" -f '/usr/local/bin/dapeos-media' 2>/dev/null || true
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        setsid /usr/local/bin/dapeos-media >/dev/null 2>&1 < /dev/null &
    pkill -u "$SUDO_USER" -f '/usr/local/bin/dapeos-wine-sync --watch' 2>/dev/null || true
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        setsid /usr/local/bin/dapeos-wine-sync --watch >/dev/null 2>&1 < /dev/null &
    pkill -u "$SUDO_USER" -x dapeos-lock-idle 2>/dev/null || true
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        /usr/local/bin/dapeos-lockscreen >/dev/null 2>&1 || true
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        /usr/local/bin/dapeos-wine-sync >/dev/null 2>&1 || true
    chown -R "$SUDO_USER:$SUDO_USER" "$USER_HOME/.config/autostart"
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        sh -c 'pgrep -f "^/usr/libexec/polkit-mate-authentication-agent-1" >/dev/null 2>&1 || setsid /usr/libexec/polkit-mate-authentication-agent-1 >/dev/null 2>&1 < /dev/null &'
    if [ -f "$ROOT/contents/xfce/config/app-names.conf" ]; then
        install -m 644 "$ROOT/contents/xfce/config/app-names.conf" /usr/share/dapeos/app-names.conf
    if [ -f "$ROOT/contents/xfce/config/flatpak-map.conf" ]; then
        install -m 644 "$ROOT/contents/xfce/config/flatpak-map.conf" /usr/share/dapeos/flatpak-map.conf
    fi
        runuser -u "$SUDO_USER" -- env HOME="$USER_HOME" DISPLAY="$DISPLAY" \
            XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
            XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
            DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
            dapeos-app-names >/dev/null 2>&1 || true
    fi
    pkill -u "$SUDO_USER" -x lxpolkit 2>/dev/null || true
    pkill -u "$SUDO_USER" -x xcape 2>/dev/null || true
    runuser -u "$SUDO_USER" -- env \
        HOME="$USER_HOME" DISPLAY="$DISPLAY" \
        XAUTHORITY="${XAUTHORITY:-/home/$SUDO_USER/.Xauthority}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$USER_ID}" \
        DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$USER_ID/bus}" \
        setsid /usr/local/bin/dapeos-superkey >/dev/null 2>&1 < /dev/null &
fi

# The running Thunar daemon would keep the old binary; let the next window start fresh.
if [ -n "${SUDO_USER:-}" ]; then
    pkill -u "$SUDO_USER" -x thunar 2>/dev/null || true
fi

echo "Hotovo. Thunar je aktualizovaný; panel byl restartován. Nové quick settings se načtou při dalším otevření."
