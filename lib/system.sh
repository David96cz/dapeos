#!/bin/bash
# shellcheck shell=bash
# Systémové operace: balíčky, služby, správce přihlášení, hardware.

wifi_iface() {
    local d
    for d in /sys/class/net/*; do
        [ -d "$d/wireless" ] && basename "$d" && return 0
    done
    return 1
}

networkmanager_takeover() {
    local iface_file=/etc/network/interfaces
    local ssid="" psk="" iface=""

    if [ -f "$iface_file" ]; then
        ssid=$(awk '/wpa-ssid/ {print $2}' "$iface_file" | tr -d '"' | head -n1)
        psk=$(awk '/wpa-psk/ {print $2}' "$iface_file" | tr -d '"' | head -n1)
    fi
    iface=$(wifi_iface || true)

    log "Handing Wi-Fi management over to NetworkManager..."
    if [ -f /etc/NetworkManager/NetworkManager.conf ]; then
        sed -i 's/^managed=false/managed=true/' /etc/NetworkManager/NetworkManager.conf
    fi

    if [ -n "$iface" ]; then
        sed -i -E "s/^allow-hotplug ${iface}$/#allow-hotplug ${iface}/" "$iface_file" 2>/dev/null || true
        sed -i -E "s/^auto ${iface}$/#auto ${iface}/" "$iface_file" 2>/dev/null || true
        sed -i -E "s/^iface ${iface} /#iface ${iface} /" "$iface_file" 2>/dev/null || true
        sed -i -E "s/^[[:space:]]+wpa-/# wpa-/" "$iface_file" 2>/dev/null || true
    fi

    systemctl restart networking 2>/dev/null || true
    systemctl restart NetworkManager 2>/dev/null || true
    sleep 3

    if [ -n "$iface" ]; then
        nmcli device set "$iface" managed yes >/dev/null 2>&1 || true
        nmcli radio wifi on >/dev/null 2>&1 || true
    fi

    if [ -n "$ssid" ] && [ -n "$psk" ] && [ -n "$iface" ]; then
        nmcli connection delete dapeos-wifi >/dev/null 2>&1 || true
        nmcli connection add type wifi con-name dapeos-wifi ifname "$iface" ssid "$ssid" \
            wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$psk" autoconnect yes >/dev/null 2>&1 || true
        nmcli connection up dapeos-wifi >/dev/null 2>&1 || true
    fi

    local i
    for i in {1..10}; do
        ping -c1 -W1 1.1.1.1 >/dev/null 2>&1 && break
        sleep 1
    done
}

prepare_system() {
    log "Disabling the annoying system PC speaker (beeping)..."
    echo -e "blacklist pcspkr\nblacklist snd_pcsp" > /etc/modprobe.d/nobeep.conf

    mkdir -p /usr/share/backgrounds
    cp "$CONTENTS_DIR/wallpaper.png" "/usr/share/backgrounds/wallpaper.png"
    chmod 644 "/usr/share/backgrounds/wallpaper.png"

    log "Preparing the base system..."
    
    apt-get update -qq || true
    apt-get install -y sudo curl wget dpkg-dev git dbus-x11 numlockx plymouth plymouth-themes network-manager ntfs-3g

    networkmanager_takeover
    usermod -aG sudo,audio,video,plugdev "$REAL_USER" || true

    # 2. Zakázání zabugovaného systémového ntfs3 ovladače
    echo "blacklist ntfs3" | sudo tee /etc/modprobe.d/disable-ntfs3.conf

    # 3. Propsání změn do bootovací image
    sudo update-initramfs -u
    }

# === 2. INSTALACE BALÍČKŮ A PROHLÍŽEČŮ ===

# Obal pro apt-get: opakuje a před každým novým pokusem aktualizuje indexy


apt_retry() {
    local tries=5 n=1
    while true; do
        log "apt-get %s (attempt %s/%s)" "$*" "$n" "$tries"
        if apt-get -o Acquire::Retries=2 -o Acquire::http::Timeout=20 "$@"; then
            return 0
        fi
        if [ "$n" -ge "$tries" ]; then
            return 1
        fi
        log "Failure (probably inconsistent mirror); retrying in %s s with fresh indexes..." "$((n*10))"
        sleep $((n*10))
        apt-get update -o Acquire::http::No-Cache=true || true
        n=$((n+1))
    done
}


install_dapeos_firmware() {
    local src="$BASE_DIR/contents/firmware/brcm/BCM20702A1-0b05-17cb.hcd"
    [ -f "$src" ] || return 0
    install -d -m 755 /usr/lib/firmware/brcm
    install -m 644 "$src" /usr/lib/firmware/brcm/BCM20702A1-0b05-17cb.hcd
    log "Installed Broadcom BCM20702 Bluetooth firmware."
}

install_packages() {
    log "Loading configurations and installing packages for architecture: %s..." "$SYS_ARCH"
    
    local ALL_PKGS=$(get_section "$INSTALL_CONFIG" "INSTALL")
    ALL_PKGS+=" $(get_section "$DESKTOP_CONFIG" "CORE_PACKAGES")"
    ALL_PKGS+=" $(get_section "$DESKTOP_CONFIG" "EXTRA_PACKAGES")"
    
    read -r -a PKG_ARRAY <<< "$ALL_PKGS"
    
    if [ ${#PKG_ARRAY[@]} -gt 0 ]; then
        log "Updating repository indexes..."
        apt_retry update

        log "Repairing possibly broken packages..."
        apt_retry install -f -y || true

        log "Starting package installation..."
        if ! apt_retry install -y --no-install-recommends "${PKG_ARRAY[@]}"; then
            log "ERROR: Failed to install packages even after repeated attempts."
            exit 1
        fi
        log "Package installation completed successfully."
    fi

    install_dapeos_firmware

    log "Installing browser..."
    case $BROWSER_CHOICE in
        1) 
            if command -v google-chrome &> /dev/null; then
                log "Google Chrome is already installed, skipping..."
            elif [ "$SYS_ARCH" == "arm64" ]; then
                log "Downloading Google Chrome (ARM64)..."
                if wget --timeout=20 --tries=3 -q --show-progress -O /tmp/chrome.deb \
                        https://dl.google.com/linux/direct/google-chrome-stable_current_arm64.deb \
                        && apt-get install -y /tmp/chrome.deb; then
                    rm -f /tmp/chrome.deb
                else
                    log "Failed to install Chrome ARM64, installing Chromium."
                    apt-get install -y chromium chromium-l10n || true
                fi
            else
                log "Downloading Google Chrome..."
                wget --timeout=15 --tries=3 -q --show-progress -O /tmp/chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb && apt-get install -y /tmp/chrome.deb || log "CHYBA: Server Google neodpovídá, Chrome přeskočen." 
            fi
            ;;
        2) 
            if command -v chromium &> /dev/null; then
                log "Chromium is already installed, skipping..."
            else
                apt-get install -y chromium chromium-l10n || true 
            fi
            ;;
        3) 
            if command -v brave-browser &> /dev/null; then
                log "Brave Browser is already installed, skipping..."
            else
                curl -fsS https://dl.brave.com/install.sh | sh || true 
            fi
            ;;
        4) 
            if command -v firefox &> /dev/null; then
                log "Firefox is already installed, skipping..."
            else
                apt-get install -y firefox-esr firefox-esr-l10n-cs || true 
            fi
            ;;
    esac

    log "Installing office suite..."
    case $OFFICE_CHOICE in
        1) 
            if command -v libreoffice &> /dev/null; then
                log "LibreOffice is already installed, skipping..."
            else
                apt-get install -y libreoffice libreoffice-l10n-cs || true 
            fi
            ;;
        2) 
            if command -v desktopeditors &> /dev/null; then
                log "OnlyOffice is already installed, skipping..."
            elif [ "$SYS_ARCH" == "arm64" ]; then
                log "Downloading OnlyOffice (ARM64)..."
                wget --timeout=15 --tries=3 -q --show-progress -O /tmp/onlyoffice.deb https://download.onlyoffice.com/install/desktop/editors/linux/onlyoffice-desktopeditors_arm64.deb && apt-get install -y /tmp/onlyoffice.deb || true
            else
                log "Downloading OnlyOffice (AMD64)..."
                wget --timeout=15 --tries=3 -q --show-progress -O /tmp/onlyoffice.deb https://download.onlyoffice.com/install/desktop/editors/linux/onlyoffice-desktopeditors_amd64.deb && apt-get install -y /tmp/onlyoffice.deb || true
            fi
    esac

    # -- NOVÝ BLOK PRO NEJNOVĚJŠÍ WINE (WINEHQ) A WINETRICKS --
    if [ "$WINE_REQ" == "TRUE" ]; then
        log "Processing Wine installation request..."
        if [ "$SYS_ARCH" == "arm64" ]; then
            log "WARNING: The ARM64 architecture does not support native x86 Windows applications without an emulator. Skipping Wine installation for compatibility."
        else
            log "Enabling 32-bit architecture (i386)..."
            dpkg --add-architecture i386 || true
            
            log "Adding the official WineHQ repository..."
            mkdir -p /etc/apt/keyrings
            wget --timeout=10 -O /etc/apt/keyrings/winehq-archive.key https://dl.winehq.org/wine-builds/winehq.key || true
            source /etc/os-release
            wget --timeout=10 -NP /etc/apt/sources.list.d/ "https://dl.winehq.org/wine-builds/debian/dists/${VERSION_CODENAME}/winehq-${VERSION_CODENAME}.sources" || true
             
            apt-get update -qq || true
            
            # PŘIDÁNO xvfb a cabextract (absolutní nutnost pro winetricks na pozadí)
            log "Installing the latest WineHQ Stable..."
            apt-get install -y --install-recommends winehq-stable fonts-wine xvfb cabextract || true
            
            log "Downloading the absolute latest Winetricks..."
            wget --timeout=15 -q --show-progress -O /usr/local/bin/winetricks https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks || true
            chmod +x /usr/local/bin/winetricks || true

            log "Initializing Wine profile and installing Mono on a virtual display (please wait)..."
            # Používáme xvfb-run, aby si Wine myslel, že má grafické rozhraní, jinak Mono spadne!
            su - "$REAL_USER" -c "xvfb-run -a env WINEDLLOVERRIDES=mscoree,mshtml= wineboot -u" || true
            su - "$REAL_USER" -c "xvfb-run -a winetricks -q mono" || true

            # --- SYSTÉMOVÉ POJIŠTĚNÍ WINE ---
            log "Enabling kernel support for .exe and clearing cache..."
            apt install -y binfmt-support wine-binfmt icoextract icoextract-thumbnailer || true

            /usr/sbin/update-binfmts --enable wine || true
            systemctl restart systemd-binfmt || true
            
            su - "$REAL_USER" -c "xdg-mime default wine.desktop application/x-ms-dos-executable" || true
            su - "$REAL_USER" -c "update-desktop-database ~/.local/share/applications" || true
            
            rm -rf "$USER_HOME/.cache/thumbnails/*" || true

            log "Installing the bulletproof Wine guardian (resolution and icon protection)..."

            local WINE_WRAPPER="/usr/local/bin/wine"
            
            # 1. Záhlaví a definice cest
            echo '#!/bin/bash' > "$WINE_WRAPPER"
            echo 'export XDG_CURRENT_DESKTOP="${XDG_CURRENT_DESKTOP:-XFCE}"' >> "$WINE_WRAPPER"
            echo 'export WINE_HOST_XDG_CURRENT_DESKTOP="${WINE_HOST_XDG_CURRENT_DESKTOP:-$XDG_CURRENT_DESKTOP}"' >> "$WINE_WRAPPER"
            echo 'CONF_FILE="$HOME/.config/pcmanfm-qt/lxqt/desktop-items.conf"' >> "$WINE_WRAPPER"
            echo '' >> "$WINE_WRAPPER"

            # 2. Záloha a ZAMKNUTÍ (Read-only), aby PCManFM-Qt nemohl ikony rozházet
            echo '# Záloha a zamknutí pozic před spuštěním' >> "$WINE_WRAPPER"
            echo 'if [ -f "$CONF_FILE" ]; then' >> "$WINE_WRAPPER"
            echo '    cp "$CONF_FILE" "${CONF_FILE}.stable"' >> "$WINE_WRAPPER"
            echo '    chmod 444 "$CONF_FILE"' >> "$WINE_WRAPPER"
            echo '    sync' >> "$WINE_WRAPPER"
            echo 'fi' >> "$WINE_WRAPPER"
            echo '' >> "$WINE_WRAPPER"

            # 3. Spuštění samotného Wine
            echo '/usr/bin/wine "$@"' >> "$WINE_WRAPPER"
            echo 'EXIT_CODE=$?' >> "$WINE_WRAPPER"
            echo 'command -v dapeos-wine-sync >/dev/null 2>&1 && dapeos-wine-sync >/dev/null 2>&1 || true' >> "$WINE_WRAPPER"
            echo '' >> "$WINE_WRAPPER"

            # 4. Návrat rozlišení monitoru
            echo 'xrandr -s 0 >/dev/null 2>&1 || true' >> "$WINE_WRAPPER"
            echo 'sleep 1' >> "$WINE_WRAPPER"
            echo '' >> "$WINE_WRAPPER"

            # 5. Obnova ikon (Tvrdý reset plochy a odemknutí souboru)
            echo 'if [ -f "${CONF_FILE}.stable" ]; then' >> "$WINE_WRAPPER"
            echo '    # Odstřelení plochy natvrdo, aby si neuložila bordel z paměti' >> "$WINE_WRAPPER"
            echo '    killall -9 pcmanfm-qt 2>/dev/null' >> "$WINE_WRAPPER"
            echo '    sleep 1' >> "$WINE_WRAPPER"
            echo '    # Odemknutí, vrácení stabilní verze a restart' >> "$WINE_WRAPPER"
            echo '    chmod 644 "$CONF_FILE"' >> "$WINE_WRAPPER"
            echo '    mv "${CONF_FILE}.stable" "$CONF_FILE"' >> "$WINE_WRAPPER"
            echo '    sync' >> "$WINE_WRAPPER"
            echo '    (pcmanfm-qt --desktop >/dev/null 2>&1 & disown)' >> "$WINE_WRAPPER"
            echo 'fi' >> "$WINE_WRAPPER"
            echo '' >> "$WINE_WRAPPER"

            echo 'exit $EXIT_CODE' >> "$WINE_WRAPPER"

            # Nastavení práv, aby byl wrapper spustitelný
            chmod +x "$WINE_WRAPPER"
        fi
    fi

    if [ "$RUSTDESK_REQ" == "TRUE" ]; then
        log "Installing RustDesk from the official .deb (latest version)..."

        case "$(uname -m)" in
            x86_64)  RD_ARCH="x86_64" ;;
            aarch64) RD_ARCH="aarch64" ;;
            *)       RD_ARCH="" ;;
        esac

        if [ -z "$RD_ARCH" ]; then
            warn "RustDesk .deb is not available for architecture %s – skipping." "$(uname -m)"
        else
            apt-get install -y curl ca-certificates >/dev/null 2>&1 || true
            flatpak uninstall -y com.rustdesk.RustDesk >/dev/null 2>&1 || true

            local rd_url
            rd_url=$(curl -fsSL "https://api.github.com/repos/rustdesk/rustdesk/releases/latest" \
                | grep -oE '"browser_download_url": "[^"]+"' \
                | grep -oE 'https://[^"]*rustdesk-[0-9][^"/]*-'"$RD_ARCH"'\.deb' \
                | head -n1)

            if [ -z "$rd_url" ]; then
                warn "Failed to find RustDesk .deb for %s." "$RD_ARCH"
            else
                log "Downloading: %s" "$rd_url"
                if curl -fsSL "$rd_url" -o /tmp/rustdesk.deb; then
                    apt-get install -y /tmp/rustdesk.deb || {
                        dpkg -i /tmp/rustdesk.deb || apt-get install -f -y
                    }
                    rm -f /tmp/rustdesk.deb
                    systemctl disable rustdesk >/dev/null 2>&1 || true
                    log "RustDesk installed from .deb (autostart disabled)."
                else
                    warn "Downloading RustDesk .deb failed."
                fi
            fi
        fi
    fi

    setup_printing
    setup_internal_disks
}


setup_printing() {
    log "Configuring automatic network printer discovery..."

    local conf=/etc/cups/cups-browsed.conf
    if ! dpkg -s cups-browsed >/dev/null 2>&1; then
        log "cups-browsed is not installed; skipping automatic printer discovery."
        return 0
    fi

    if [ -f "$conf" ]; then
        if grep -qE '^[[:space:]]*CreateIPPPrinterQueues' "$conf"; then
            sed -i -E 's/^[[:space:]]*CreateIPPPrinterQueues.*/CreateIPPPrinterQueues All/' "$conf"
        else
            printf '\nCreateIPPPrinterQueues All\n' >> "$conf"
        fi
        if grep -qE '^[[:space:]]*BrowseRemoteProtocols' "$conf"; then
            sed -i -E 's/^[[:space:]]*BrowseRemoteProtocols.*/BrowseRemoteProtocols dnssd/' "$conf"
        else
            printf 'BrowseRemoteProtocols dnssd\n' >> "$conf"
        fi
    fi

    systemctl enable --now cups-browsed >/dev/null 2>&1 || true
    systemctl restart cups-browsed >/dev/null 2>&1 || true
}


setup_internal_disks() {
    log "Configuring automatic and persistent mounting of internal data disks (FSTAB)..."
    python3 "$BASE_DIR/scripts/dapeos-internal-disks" --quiet "$REAL_USER" || true
}


setup_auto_updates() {
    log "Configuring professional automatic updates..."

    # 1. Likvidace notifikátorů
    log "Removing unnecessary notifiers..."
    apt-get purge -y plasma-discover-notifier packagekit 2>/dev/null || true

    # 2. Vypnutí standardních timerů, aby neblokovaly zámek /var/lib/dpkg/lock-frontend
    log "Disabling default apt timers..."
    printf 'APT::Periodic::Update-Package-Lists "0";\nAPT::Periodic::Unattended-Upgrade "0";\n' > /etc/apt/apt.conf.d/20auto-upgrades
    systemctl disable --now apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true

    # 3. Nasazení tvého skriptu
    local SRC_SCRIPT="$CONTENTS_DIR/lxqt/scripts/system-autoupdate"
    local DEST_SCRIPT="/etc/cron.daily/system-autoupdate"

    if [ -f "$SRC_SCRIPT" ]; then
        log "Installing the autoupdate script into cron.daily..."
        cp "$SRC_SCRIPT" "$DEST_SCRIPT"
        chmod +x "$DEST_SCRIPT"
        # Oprava vlastnictví na roota, aby cron neměl problém
        chown root:root "$DEST_SCRIPT"
    else
        log "ERROR: Source script not found in %s!" "$SRC_SCRIPT"
    fi
}

# === 3. KONFIGURACE DESKTOPOVÝCH PROSTŘEDÍ ===

# ==============================================================================
# KONFIGURACE LXQT + PODFUNKCE PRO KONFIGURACI
# ==============================================================================


setup_display_manager() {
    log "Setting up Display Manager (LightDM) and autologin..."
    
    # 1. Výchozí Display Manager natvrdo na LightDM
    echo "/usr/sbin/lightdm" > /etc/X11/default-display-manager 2>/dev/null || true
    systemctl disable sddm 2>/dev/null || true
    systemctl enable lightdm 2>/dev/null || true
    dpkg-reconfigure -f noninteractive lightdm 2>/dev/null || true

    # 2. Globální nastavení LightDM (Zobrazení uživatelů a Numlock)
    local LIGHTDM_CONF="/etc/lightdm/lightdm.conf"
    if [ -f "$LIGHTDM_CONF" ]; then
        # Odkomentování a nastavení zobrazení seznamu uživatelů
        sed -i 's/^#greeter-hide-users=true/greeter-hide-users=false/' "$LIGHTDM_CONF"
        sed -i 's/^#greeter-hide-users=false/greeter-hide-users=false/' "$LIGHTDM_CONF"
        
        # Zapnutí numlocku na přihlašovací obrazovce (pokud je numlockx nainstalovaný)
        sed -i 's/^#greeter-setup-script=.*/greeter-setup-script=\/usr\/bin\/numlockx on/' "$LIGHTDM_CONF" 2>/dev/null || true
    fi

    # 3. Nastavení vzhledu podle vybraného prostředí (BEZ VYNUCENÍ RELACE)
    local GREETER_CONF="/etc/lightdm/lightdm-gtk-greeter.conf"
    mkdir -p /etc/lightdm/lightdm.conf.d
    
    # Smazání zrádných souborů, kdyby tam zbyly z předchozích pokusů
    rm -f /etc/lightdm/lightdm.conf.d/50-session.conf 2>/dev/null
    
    if [ "$DESKTOP_ENV" == "PLASMA" ]; then
        log "Applying Breeze theme for LightDM (KDE Plasma)..."
        echo "[greeter]" > "$GREETER_CONF"
        echo "theme-name = Breeze" >> "$GREETER_CONF"
        echo "icon-theme-name = breeze" >> "$GREETER_CONF"
        echo "font-name = Noto Sans 10" >> "$GREETER_CONF"
        echo "background = /usr/share/backgrounds/wallpaper.png" >> "$GREETER_CONF"
        echo "indicators = ~host;~spacer;~clock;~spacer;~session;~power" >> "$GREETER_CONF"

        log "Setting a unified wallpaper for the KDE lock screen..."
        run_as_user "kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key Image \"file:///usr/share/backgrounds/wallpaper.png\" 2>/dev/null || kwriteconfig5 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key Image \"file:///usr/share/backgrounds/wallpaper.png\" 2>/dev/null"
    else
        if [ -x /usr/bin/dapeos-greeter ]; then
            log "Applying DapeOS GTK greeter..."
            mkdir -p /etc/lightdm
            tmp="$(mktemp)"
            awk -v val="dapeos-greeter-safe" '
                /^\[Seat:\*\]/ { print; if (!done) { print "greeter-session=" val; done=1 } next }
                /^greeter-session=/ { next }
                { print }
                END { if (!done) { print "[Seat:*]"; print "greeter-session=" val } }
            ' /etc/lightdm/lightdm.conf > "$tmp" 2>/dev/null || true
            [ -s "$tmp" ] && cat "$tmp" > /etc/lightdm/lightdm.conf
            rm -f "$tmp"
            rm -f /etc/lightdm/lightdm.conf.d/60-slick-greeter.conf /etc/lightdm/lightdm.conf.d/60-slick.conf
        elif [ -f /usr/share/xgreeters/slick-greeter.desktop ] || command -v lightdm-slick-greeter >/dev/null 2>&1; then
            log "Applying Slick greeter..."
            mkdir -p /etc/lightdm/lightdm.conf.d
            cat > /etc/lightdm/lightdm.conf.d/60-slick-greeter.conf <<'SLICKSEAT'
[Seat:*]
greeter-session=slick-greeter
SLICKSEAT
            cat > /etc/lightdm/slick-greeter.conf <<'SLICKCONF'
[Greeter]
background=/usr/share/backgrounds/wallpaper.png
theme-name=Adwaita-dark
icon-theme-name=Papirus-Dark
font-name=Noto Sans 11
clock-format=%H:%M
show-clock=true
show-hostname=false
show-power=true
show-keyboard=true
show-a11y=false
show-session=true
user-background=false
draw-user-backgrounds=false
SLICKCONF
            rm -f /etc/lightdm/lightdm.conf.d/60-slick.conf
        else
            log "Slick greeter is not available, using GTK greeter."
            echo "[greeter]" > "$GREETER_CONF"
            echo "background = /usr/share/backgrounds/wallpaper.png" >> "$GREETER_CONF"
        fi
    fi

    # Bezheslový účet: LightDM ho pustí bez promptu přes nopasswdlogin.
    if [ -n "$REAL_USER" ] && passwd -S "$REAL_USER" 2>/dev/null | awk '$2 == "NP" {exit 0} END {exit 1}'; then
        groupadd -r nopasswdlogin 2>/dev/null || true
        gpasswd -a "$REAL_USER" nopasswdlogin >/dev/null 2>&1 || true
    fi

    # 4. Nastavení Autologinu (Zápis i absolutní výmaz)
    if [ "$AUTOLOGIN_REQ" == "TRUE" ]; then
        log "Setting up automatic login for user %s..." "$REAL_USER"
        
        # PAM Fix (Nezbytné pro Debian)
        groupadd -r autologin 2>/dev/null || true
        gpasswd -a "$REAL_USER" autologin 2>/dev/null || true
        
        echo "[Seat:*]" > /etc/lightdm/lightdm.conf.d/autologin.conf
        echo "autologin-user=$REAL_USER" >> /etc/lightdm/lightdm.conf.d/autologin.conf
        echo "autologin-user-timeout=0" >> /etc/lightdm/lightdm.conf.d/autologin.conf
        
        # DYNAMICKÉ NALEZENÍ RELACE (Fix pro schizofrenní Plasmu)
        if [ "$DESKTOP_ENV" == "PLASMA" ]; then
            # Najde přesný název souboru (.desktop), který má Debian právě teď v sobě
            PLASMA_SESSION=$(basename $(ls /usr/share/wayland-sessions/plasma*.desktop /usr/share/xsessions/plasma*.desktop 2>/dev/null | head -n 1) .desktop)
            log "Detected Plasma session: %s" "$PLASMA_SESSION"
            
            echo "autologin-session=$PLASMA_SESSION" >> /etc/lightdm/lightdm.conf.d/autologin.conf
        elif [ "$DESKTOP_ENV" == "LXQT" ]; then
            echo "autologin-session=lxqt" >> /etc/lightdm/lightdm.conf.d/autologin.conf
        else
            echo "autologin-session=xfce" >> /etc/lightdm/lightdm.conf.d/autologin.conf
        fi
    else
        log "Disabling automatic login (password required)..."
        
        # 1. Vyhození uživatele z PAM skupiny pro automatické přihlášení
        gpasswd -d "$REAL_USER" autologin 2>/dev/null || true
        
        # 2. Fyzické smazání konfiguračního souboru, aby to LightDM nenačetlo
        rm -f /etc/lightdm/lightdm.conf.d/autologin.conf
    fi
}



admin_security() {
    log "Applying security profile: %s..." "$SEC_PROFILE"

    # Až tady na konci máme jistotu, že všechny balíčky (včetně cups) jsou nainstalované
    for g in sudo audio video plugdev lpadmin netdev dialout cdrom; do
        if getent group "$g" >/dev/null 2>&1; then
            usermod -aG "$g" "$REAL_USER" || true
        fi
    done

    # 1. ÚKLID: Čistý štít (odstranění zbytků, pokud skript běží opakovaně)
    rm -f "/etc/sudoers.d/99_nopasswd_$REAL_USER"
    rm -f /etc/sudoers.d/01-rootpw
    rm -f /etc/polkit-1/rules.d/49-nopasswd_global.rules

    case "$SEC_PROFILE" in
        "FAMILY")
            log "Setting Family PC mode (passwordless - Windows UAC style)..."
            
            # A) Terminál: Sudo nebude nikdy chtít heslo
            echo "$REAL_USER ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/99_nopasswd_$REAL_USER"
            chmod 0440 "/etc/sudoers.d/99_nopasswd_$REAL_USER"
            
            # B) GUI (Polkit): Zrušení vyskakovacích oken na heslo pro sudo skupinu
            mkdir -p /etc/polkit-1/rules.d/
            echo -e 'polkit.addRule(function(action, subject) {\n    if (subject.isInGroup("sudo")) {\n        return polkit.Result.YES;\n    }\n});' > /etc/polkit-1/rules.d/49-nopasswd_global.rules
            # C) Odstranění hesla pro rychlé přihlášení
            passwd -d "$REAL_USER"
            groupadd -r nopasswdlogin 2>/dev/null || true
            gpasswd -a "$REAL_USER" nopasswdlogin >/dev/null 2>&1 || true
            log "The system is now fully unlocked. Installation and sudo work without a password."
            ;;

        "STANDARD")
            log "Keeping standard Linux security..."
            # Není třeba nic nastavovat, Debian s tímto počítá v základu
            log "Both sudo and login require the standard user password."
            ;;

        "ADMIN")
            log "Setting strict mode (sudo requires ROOT password)..."
            
            # Absolutní bezpečnostní pojistka (kdyby náhodou)
            if grep -q '^root:[!\*]' /etc/shadow; then
                log "ERROR: Root account is locked! Security fallback returns the system to STANDARD mode."
            else
                # Sudo přesměrováno na heslo roota
                echo 'Defaults rootpw' > /etc/sudoers.d/01-rootpw
                chmod 0440 /etc/sudoers.d/01-rootpw
                log "Sudo now securely requires the ROOT password."
                
                # Umožnění vymazání hesla uživatele, pokud si to v menu zvolil
                if [ "$REMOVE_PASS" == "TRUE" ]; then
                    log "Removing password for user '%s' for easy login..." "$REAL_USER"
                    passwd -d "$REAL_USER"
                    groupadd -r nopasswdlogin 2>/dev/null || true
                    gpasswd -a "$REAL_USER" nopasswdlogin >/dev/null 2>&1 || true
                    log "User password removed. Administration is protected by ROOT."
                fi
            fi
            ;;
    esac
}


hardware_detection() {
    log "Detecting hardware for specific kernel parameters..."
    
    local GRUB_FILE="/etc/default/grub"
    local EXTRA_CMDLINE=""

    # 1. Detekce Bay Trail (Celeron/Pentium/Atom z této rodiny trpící na C-states zamrzání)
    if grep -iqE "(N28|N29|J19|N35|J29|Z37)[0-9][0-9]" /proc/cpuinfo 2>/dev/null; then
        log "Detected an Intel Bay Trail CPU. Adding the C-states fix..."
        EXTRA_CMDLINE+=" intel_idle.max_cstate=1"
    fi

    # 2. Detekce AMD Grafiky (přepnutí starých karet z radeon na amdgpu)
    if lspci -nn 2>/dev/null | grep -i vga | grep -iqE "amd|radeon"; then
        log "Detected AMD graphics. Enforcing the modern amdgpu driver for older cards..."
        EXTRA_CMDLINE+=" radeon.cik_support=0 amdgpu.cik_support=1 radeon.si_support=0 amdgpu.si_support=1"
    fi

    # Pokud jsme něco našli, bezpečně to zapíšeme do GRUBu
    if [ -n "$EXTRA_CMDLINE" ] && [ -f "$GRUB_FILE" ]; then
        local CURRENT_CMDLINE=$(grep "^GRUB_CMDLINE_LINUX_DEFAULT=" "$GRUB_FILE" | cut -d'"' -f2 | cut -d"'" -f2)
        
        for param in $EXTRA_CMDLINE; do
            if ! echo "$CURRENT_CMDLINE" | grep -q "$param"; then
                CURRENT_CMDLINE="$CURRENT_CMDLINE $param"
            fi
        done
        
        CURRENT_CMDLINE=$(echo "$CURRENT_CMDLINE" | xargs)
        sed -i "s|^GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT=\"$CURRENT_CMDLINE\"|" "$GRUB_FILE" || true
        
        log "New kernel parameters: %s" "$CURRENT_CMDLINE"
    else
        log "No specific hardware (Bay Trail/AMD) detected; kernel parameters remain unchanged."
    fi
}

# ==============================================================================
# BĚH PROGRAMU (MAIN)
# ==============================================================================

