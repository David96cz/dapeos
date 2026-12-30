#!/bin/bash
# Pick the highest-versioned prebuilt package (e.g. dapeos10 over dapeos3).
latest_prebuilt() {
    local dir="$1" pattern="$2"
    find "$dir" -maxdepth 1 -name "$pattern" -print 2>/dev/null | sort -V | tail -n1
}

# A prebuilt C component is only used when it was built from the same source
# and translations as the tree being installed.
dapeos_source_hash() {
    local src="$1" podir="$2"
    {
        cat "$src"
        for po in "$podir"/*.po; do
            if [ -f "$po" ]; then cat "$po"; fi
        done
    } | LC_ALL=C sha256sum | awk '{print $1}'
}

prebuilt_matches_source() {
    local deb="$1" src="$2" podir="$3" expected actual
    [ -f "$deb" ] || return 1
    expected="$(dapeos_source_hash "$src" "$podir")"
    actual="$(dpkg-deb -f "$deb" X-DapeOS-Source-SHA256 2>/dev/null || true)"
    [ -n "$actual" ] && [ "$actual" = "$expected" ]
}

# shellcheck shell=bash
# Aplikace: nasazení skriptů, .desktop soubory, akce, autostart.

dapeos_greeter_c_setup() {
    local srcdir="$BASE_DIR/packages/dapeos-greeter-c"
    local arch deb
    [ -d "$srcdir" ] || return 0
    arch="$(dpkg --print-architecture)"
    deb="$srcdir/dapeos-greeter-c_1.0_${arch}.deb"
    if ! prebuilt_matches_source "$deb" "$srcdir/src/dapeos-greeter.c" "$srcdir/po"; then
        log "Compiling the DapeOS greeter..."
        ( cd "$srcdir" && ./build.sh ) || { log "VAROVÁNÍ: greeter build selhal."; return 0; }
    else
        log "Using the prebuilt DapeOS greeter for %s." "$arch"
    fi
    [ -f "$deb" ] && apt-get install -y "$deb" || log "VAROVÁNÍ: greeter deb se nenainstaloval."
    cat > /usr/local/bin/dapeos-greeter-safe <<'SAFE'
#!/bin/sh
rm -f /tmp/dapeos-greeter-ready
/usr/bin/dapeos-greeter
rc=$?
[ "$rc" -eq 0 ] && exit 0
exec /usr/sbin/lightdm-gtk-greeter
SAFE
    chmod 755 /usr/local/bin/dapeos-greeter-safe
    cat > /usr/share/xgreeters/dapeos-greeter-safe.desktop <<'SAFEDESK'
[Desktop Entry]
Type=Application
Name=DapeOS Greeter (safe)
Exec=/usr/local/bin/dapeos-greeter-safe
SAFEDESK
    chmod 644 /usr/share/xgreeters/dapeos-greeter-safe.desktop
    if [ ! -f /etc/lightdm/dapeos-greeter.conf ]; then
        cat > /etc/lightdm/dapeos-greeter.conf <<'GREETERCONF'
[Greeter]
background=/usr/share/backgrounds/wallpaper.png
show-clock=true
clock-size=112
clock-weight=500
clock-format=auto
cursor-theme=Breeze_Light
cursor-size=24
GREETERCONF
    fi
}

dapeos_quicksettings_c_setup() {
    local pkg="$CONTENTS_DIR/../packages/dapeos-quicksettings-c"
    [ -d "$pkg" ] || return 0
    local arch deb
    arch="$(dpkg --print-architecture)"
    deb="$pkg/dapeos-quicksettings-c_1.0_${arch}.deb"
    if ! prebuilt_matches_source "$deb" "$pkg/src/dapeos-quicksettings.c" "$pkg/po"; then
        command -v gcc >/dev/null 2>&1 || { log "VAROVÁNÍ: gcc není k dispozici, C quicksettings se nepřeloží."; return 0; }
        pkg-config --exists gtk+-3.0 || { log "VAROVÁNÍ: chybí GTK3 development balíčky."; return 0; }
        ( cd "$pkg" && ./build-deb.sh ) || { log "VAROVÁNÍ: C quicksettings build selhal."; return 0; }
    else
        log "Using the prebuilt DapeOS quicksettings for %s." "$arch"
    fi
    [ -f "$deb" ] && apt-get install -y "$deb" || log "VAROVÁNÍ: C quicksettings deb se nenainstaloval."
}

xfce_deploy_scripts() {
    local SCRIPTS_SRC="$CONTENTS_DIR/xfce/scripts"
    local f

    [ -d "$SCRIPTS_SRC" ] || { log "VAROVÁNÍ: $SCRIPTS_SRC nenalezeno"; return 0; }

    for f in "$SCRIPTS_SRC"/*; do
        [ -f "$f" ] || continue
        install -m 755 -o root -g root "$f" /usr/local/bin/
    done
}


chrome_no_keyring() {
    local bin="/opt/google/chrome/google-chrome"
    [ -x "$bin" ] || return 0

    local name
    for name in google-chrome google-chrome-stable; do
        cat > "/usr/local/bin/$name" <<EOF
#!/bin/sh
unset GTK_THEME
exec $bin --password-store=basic --no-default-browser-check "\$@"
EOF
        chmod 755 "/usr/local/bin/$name"
    done

    local f
    for f in /usr/share/applications/google-chrome.desktop \
             "$USER_HOME/.local/share/applications/google-chrome.desktop"; do
        [ -f "$f" ] || continue
        sed -i 's|/usr/bin/google-chrome-stable|google-chrome-stable|g' "$f" || true
        sed -i 's|google-chrome-stable %U|google-chrome-stable --password-store=basic %U|g' "$f" || true
    done
}

flameshot_setup() {
    command -v flameshot >/dev/null 2>&1 || return 0

    # Flameshot 12 v trixie nenacita preklady pro CLI (flameshot gui).
    # 13.3 v trixie-backports to uz opravuje.
    if ! grep -q 'trixie-backports' /etc/apt/sources.list.d/dapeos-backports.list 2>/dev/null; then
        echo 'deb http://deb.debian.org/debian trixie-backports main' \
            > /etc/apt/sources.list.d/dapeos-backports.list
        apt-get update -qq || true
    fi

    if apt-cache policy flameshot 2>/dev/null | grep -q 'trixie-backports'; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y -t trixie-backports flameshot \
            || log "VAROVÁNÍ: Flameshot z backports se nepodařilo nainstalovat."
    fi

    local dir="$USER_HOME/.config/flameshot"
    local ini="$dir/flameshot.ini"
    install -d -m 755 "$dir"
    if [ ! -f "$ini" ]; then
        install -m 644 "$CONTENTS_DIR/xfce/config/flameshot.conf" "$ini"
    else
        sed -i '/^disabledTrayIcon=/d;/^showStartupLaunchMessage=/d' "$ini" || true
        if grep -q '^\[General\]' "$ini"; then
            sed -i '/^\[General\]/a disabledTrayIcon=true' "$ini" || true
            sed -i '/^\[General\]/a showStartupLaunchMessage=false' "$ini" || true
        else
            printf '[General]\ndisabledTrayIcon=true\nshowStartupLaunchMessage=false\n' >> "$ini"
        fi
    fi
    chown -R "$REAL_USER:$REAL_USER" "$dir" 2>/dev/null || true
}

xfce_default_apps() {
    command -v gthumb >/dev/null 2>&1 || return 0
    local mimes="image/png image/jpeg image/gif image/webp image/bmp image/tiff image/x-icon image/svg+xml image/heic image/avif"
    sudo -u "$REAL_USER" xdg-mime default gthumb.desktop $mimes 2>/dev/null || true
    sudo -u "$REAL_USER" xdg-mime default dapeos-installer.desktop application/vnd.debian.binary-package 2>/dev/null || true
    sudo -u "$REAL_USER" xdg-mime default wine.desktop application/vnd.microsoft.portable-executable application/x-msdownload application/x-ms-dos-executable application/x-msdos-program 2>/dev/null || true
    sudo -u "$REAL_USER" xdg-mime default dapeos-installer.desktop application/x-dapeos-appimage application/x-pie-executable application/x-appimage 2>/dev/null || true
    sudo -u "$REAL_USER" xdg-mime default dapeos-installer.desktop application/x-compressed-tar application/gzip application/x-xz application/x-lzma application/x-bzip2 application/x-zstd application/zstd application/x-tar application/x-dapeos-tar application/x-xz-compressed-tar application/x-gzip-compressed-tar application/x-bzip-compressed-tar application/x-lzma-compressed-tar application/x-zstd-compressed-tar application/vnd.flatpak.ref 2>/dev/null || true
    sudo -u "$REAL_USER" dconf write /org/gnome/file-roller/dialogs/new/default-extension "'zip'" 2>/dev/null || true
}

xfce_setup_apps_and_defaults() {
    log "Setting up application behavior, hiding bloatware and setting XFCE icons..."
    chrome_no_keyring

    # VLC: bez prvotního dotazu a bez síťového metadata
    install -d -m 755 "$USER_HOME/.config/vlc"
    if [ ! -f "$USER_HOME/.config/vlc/vlcrc" ]; then
        cat > "$USER_HOME/.config/vlc/vlcrc" <<'EOF'
[qt]
qt-privacy-ask=0
[core]
metadata-network-access=0
EOF
        chown "$REAL_USER:$REAL_USER" "$USER_HOME/.config/vlc/vlcrc" 2>/dev/null || true
    fi
    
    local LOCAL_APPS="$USER_HOME/.local/share/applications"
    mkdir -p "$LOCAL_APPS"
    
    # 1. Zkopírování vybraných systémových spouštěčů do uživatelského prostoru,
    # aby je bylo možné bezpečně upravit (skrýt) bez zásahu do celého systému.
    for app in /usr/share/applications/*.desktop; do
        [ -e "$app" ] || continue
        app_name=$(basename "$app")
        # Kopírujeme jen pokud už tam není, nebo jej chceme přepsat
        if [ ! -f "$LOCAL_APPS/$app_name" ]; then
            cp "$app" "$LOCAL_APPS/" || true
        fi
    done

    # Chrome/Chromium bez dotazu na klíčenku (gnome-keyring)
    local chrome_desktop="$LOCAL_APPS/google-chrome.desktop"
    if [ -f "$chrome_desktop" ]; then
        sed -i 's|google-chrome-stable %U|google-chrome-stable --password-store=basic --no-default-browser-check %U|g' "$chrome_desktop" || true
    fi
    local chromium_desktop="$LOCAL_APPS/chromium.desktop"
    if [ -f "$chromium_desktop" ]; then
        sed -i 's|chromium %U|chromium --password-store=basic --no-default-browser-check %U|g' "$chromium_desktop" || true
    fi

    # 2. Skrytí aplikací definovaných v sekci [APPS_TO_HIDE] v xfce/config.txt
    local APPS_TO_HIDE_STR
    APPS_TO_HIDE_STR=$(get_section "$DESKTOP_CONFIG" "APPS_TO_HIDE" | tr -d '\r')

    for app in $APPS_TO_HIDE_STR; do
        local target_desktop="$LOCAL_APPS/$app"
        # Pokud soubor není v lokální složce, zkusíme ho vzít ze systémové
        if [ ! -f "$target_desktop" ] && [ -f "/usr/share/applications/$app" ]; then
            cp "/usr/share/applications/$app" "$target_desktop"
        fi

        if [ -f "$target_desktop" ]; then
            desktop_hide "$target_desktop"
            log "Hidden application: %s" "$app"
        else
            log "WARNING: Application %s not found for cleanup." "$app"
        fi
    done

    # Some apps (Steam) pull in xterm/uxterm after DapeOS setup.  Keep hidden
    # local stubs so those entries can never show up in the menu.
    for app in debian-xterm.desktop debian-uxterm.desktop xterm.desktop uxterm.desktop; do
        if [ ! -f "$LOCAL_APPS/$app" ]; then
            cat > "$LOCAL_APPS/$app" <<EOF
[Desktop Entry]
Type=Application
Name=${app%.desktop}
Exec=${app%.desktop}
Icon=utilities-terminal
NoDisplay=true
Hidden=true
X-DapeOS-Custom=true
EOF
            chown "$REAL_USER:$REAL_USER" "$LOCAL_APPS/$app" 2>/dev/null || true
        fi
    done

    # 3. Autostart podle sekce [AUTORUN] v config.txt
    autostart_sync "$DESKTOP_CONFIG"

    # 3.5 Doplnění StartupNotify=true (pokud v souboru chybí)
    local f
    for f in "$LOCAL_APPS"/*.desktop; do
        [ -f "$f" ] || continue
        grep -q '^\[Desktop Entry\]' "$f" || continue
        desktop_ensure_key "$f" StartupNotify true
    done
    log "Added StartupNotify=true where it was missing."
    
    command -v dapeos-mime-defaults >/dev/null 2>&1 && dapeos-mime-defaults >/dev/null 2>&1 || true

    # 4. Aktualizace desktopové databáze, aby menu (Whisker) okamžitě reflektovalo změny
    chown -R "$REAL_USER:$REAL_USER" "$LOCAL_APPS" 2>/dev/null || true
    su - "$REAL_USER" -c "update-desktop-database ~/.local/share/applications" || true

        # Zamezení možnosti odinstalace
    echo ">> Ukládám seznam neodstranitelných aplikací..."
    
    # Použití tvé elegantní funkce pro vytažení sekce (taháme z DESKTOP_CONFIG pro LXQt!)
    LOCAL_UNREMOVABLE=$(get_section "$DESKTOP_CONFIG" "UNREMOVABLE")
    
    if [ -n "$LOCAL_UNREMOVABLE" ]; then
        # Vezmeme výstup, smažeme Windows znaky (\r) a nahradíme mezery novým řádkem (\n)
        echo "$LOCAL_UNREMOVABLE" | tr -d '\r' | tr ' ' '\n' > /etc/dapeos-unremovable.txt
        
        chmod 644 /etc/dapeos-unremovable.txt
        echo ">> Obsah uloženého blacklistu:"
        cat /etc/dapeos-unremovable.txt
    else
        echo ">> Seznam [UNREMOVABLE] je prázdný, soubor nebyl vytvořen."
        # Vytvoření prázdného souboru pro jistotu, aby systém neřval, že chybí
        touch /etc/dapeos-unremovable.txt
        chmod 644 /etc/dapeos-unremovable.txt
    fi

    # Kategorie pro tiskárny, aby se zobrazily v nastavení XFCE
    DESKTOP_FILE="$LOCAL_APPS/system-config-printer.desktop"
    if [ -f "$DESKTOP_FILE" ]; then
        desktop_add_category "$DESKTOP_FILE" XFCE X-XFCE-SettingsDialog X-XFCE-HardwareSettings
    else
        log "WARNING: %s not found." "$DESKTOP_FILE"
    fi
}


xfce_actions_config() {
    # Zástupci z actions.conf - OPRAVENÁ VERZE (Custom Filenames)
    local LOCAL_APPS_DIR="$USER_HOME/.local/share/applications"
    mkdir -p "$LOCAL_APPS_DIR"

    if [ "$DESKTOP_ENV" == "XFCE" ]; then
        local SRC_ACTIONS="$CONTENTS_DIR/xfce/config/actions.conf"
    else
        local SRC_ACTIONS="$CONTENTS_DIR/lxqt/config/actions.conf"
    fi
    
    
    if [ -f "$SRC_ACTIONS" ]; then
        local BLOCK=""
        local APP_NAME=""
        local CUSTOM_FILENAME=""
        
        # Načítáme soubor řádek po řádku
        while IFS= read -r line || [ -n "$line" ]; do
            # Oříznutí bílých znaků (včetně neviditelných \r z Windows)
            trimmed=$(echo "$line" | tr -d '\r' | xargs)
            
            # 1. Zachycení našeho vlastního jména souboru
            if [[ "$trimmed" == \[FileName=*\] ]]; then
                # Pokud už máme uložený předchozí blok, zapíšeme ho
                if [ -n "$BLOCK" ]; then
                    local TARGET_FILE="${CUSTOM_FILENAME:-$(echo "$APP_NAME" | tr '[:upper:]' '[:lower:]' | sed -e 's/ /-/g' -e 's/[^a-z0-9-]//g')}"
                    [ -z "$TARGET_FILE" ] && TARGET_FILE="unknown-app-$(date +%s%N)"
                    
                    echo -e "$BLOCK" > "$LOCAL_APPS_DIR/${TARGET_FILE}.desktop"
                    chmod +x "$LOCAL_APPS_DIR/${TARGET_FILE}.desktop"
                fi
                
                # Vytažení samotného jména (odstranění [FileName= a ])
                CUSTOM_FILENAME="${trimmed#\[FileName=}"
                CUSTOM_FILENAME="${CUSTOM_FILENAME%\]}"
                
                # Resetujeme buffer, protože hned po tomhle by mělo následovat [Desktop Entry]
                BLOCK=""
                APP_NAME=""
                continue
            fi
            
            # 2. Zachycení začátku bloku zástupce (Pokud tam není FileName)
            if [[ "$trimmed" == "[Desktop Entry]" ]]; then
                # Zápis předchozího bloku (pojistka, pokud někdo vynechal [FileName=])
                if [ -n "$BLOCK" ]; then
                    local TARGET_FILE="${CUSTOM_FILENAME:-$(echo "$APP_NAME" | tr '[:upper:]' '[:lower:]' | sed -e 's/ /-/g' -e 's/[^a-z0-9-]//g')}"
                    [ -z "$TARGET_FILE" ] && TARGET_FILE="unknown-app-$(date +%s%N)"
                    
                    echo -e "$BLOCK" > "$LOCAL_APPS_DIR/${TARGET_FILE}.desktop"
                    chmod +x "$LOCAL_APPS_DIR/${TARGET_FILE}.desktop"
                    CUSTOM_FILENAME=""
                fi
                BLOCK="[Desktop Entry]"
                APP_NAME=""
                
            # 3. Zpracování vnitřku bloku
            elif [ -n "$BLOCK" ] && [ -n "$trimmed" ]; then
                local processed_line="${line//~\/.local/$USER_HOME\/.local}"
                BLOCK="${BLOCK}\n${processed_line}"
                
                if [[ "$processed_line" == Name=* ]]; then
                    APP_NAME="${processed_line#Name=}"
                fi
            fi
        done < "$SRC_ACTIONS"
        
        # Nezapomenout uložit úplně poslední blok ze souboru!
        if [ -n "$BLOCK" ]; then
            local TARGET_FILE="${CUSTOM_FILENAME:-$(echo "$APP_NAME" | tr '[:upper:]' '[:lower:]' | sed -e 's/ /-/g' -e 's/[^a-z0-9-]//g')}"
            [ -z "$TARGET_FILE" ] && TARGET_FILE="unknown-app-$(date +%s%N)"
            
            echo -e "$BLOCK" > "$LOCAL_APPS_DIR/${TARGET_FILE}.desktop"
            chmod +x "$LOCAL_APPS_DIR/${TARGET_FILE}.desktop"
        fi
    fi
}



panel_systray_gap_setup() {
    local arch deb
    arch="$(dpkg --print-architecture)"
    deb="$(latest_prebuilt "$BASE_DIR/packages/panel-systray-gap" "xfce4-panel_*_${arch}.deb")"
    if [ -z "$deb" ]; then
        log "Patched xfce4-panel for %s is not available; keeping stock." "$arch"
        return 0
    fi
    log "Installing xfce4-panel with DapeOS systray spacing."
    apt-mark unhold xfce4-panel >/dev/null 2>&1 || true
    apt-get install -y --reinstall "$deb" || return 0
    apt-mark hold xfce4-panel >/dev/null 2>&1 || true
}


whiskermenu_no_run_setup() {
    local arch deb
    arch="$(dpkg --print-architecture)"
    deb="$(latest_prebuilt "$BASE_DIR/packages/whiskermenu-no-run" "xfce4-whiskermenu-plugin_*_${arch}.deb")"
    if [ -z "$deb" ]; then
        log "Patched WhiskerMenu for %s is not available; keeping stock." "$arch"
        return 0
    fi
    log "Installing WhiskerMenu without the Run action: %s" "$(basename "$deb")"
    apt-mark unhold xfce4-whiskermenu-plugin >/dev/null 2>&1 || true
    apt-get install -y "$deb" || return 0
    apt-mark hold xfce4-whiskermenu-plugin >/dev/null 2>&1 || true
}


thunar_no_root_setup() {
    local arch tdeb ddeb ldeb
    arch="$(dpkg --print-architecture)"
    tdeb="$(latest_prebuilt "$BASE_DIR/packages/thunar-no-root" "thunar_*_${arch}.deb")"
    ddeb="$(latest_prebuilt "$BASE_DIR/packages/thunar-no-root" "thunar-data_*_all.deb")"
    ldeb="$(latest_prebuilt "$BASE_DIR/packages/thunar-no-root" "libthunarx-3-0_*_${arch}.deb")"
    if [ -z "$ddeb" ]; then
        ddeb="$(latest_prebuilt "$BASE_DIR/packages/thunar-no-root" "thunar-data_*_${arch}.deb")"
    fi
    if [ -z "$tdeb" ] || [ -z "$ddeb" ]; then
        log "Patched Thunar for %s is not available; keeping stock." "$arch"
        return 0
    fi
    log "Installing Thunar without the File System entry: %s" "$(basename "$tdeb")"
    apt-mark unhold thunar thunar-data >/dev/null 2>&1 || true
    apt-get install -y "$tdeb" "$ddeb" ${ldeb:+"$ldeb"} || return 0
    apt-mark hold thunar thunar-data >/dev/null 2>&1 || true
}


xfdesktop_menu_setup() {
    local arch xdeb ddeb
    arch="$(dpkg --print-architecture)"
    xdeb="$(find "$BASE_DIR/packages/xfdesktop-menu" -maxdepth 1 \
        -name "xfdesktop4_*_${arch}.deb" 2>/dev/null | head -n1)"
    ddeb="$(find "$BASE_DIR/packages/xfdesktop-menu" -maxdepth 1 \
        -name "xfdesktop4-data_*_all.deb" 2>/dev/null | head -n1)"
    if [ -z "$xdeb" ] || [ -z "$ddeb" ]; then
        log "Patched xfdesktop for %s is not available; keeping stock." "$arch"
        return 0
    fi
    log "Installing xfdesktop with the modified menu: %s" "$(basename "$xdeb")"
    apt-mark unhold xfdesktop4 xfdesktop4-data >/dev/null 2>&1 || true
    apt-get install -y "$xdeb" "$ddeb" || return 0
    apt-mark hold xfdesktop4 xfdesktop4-data >/dev/null 2>&1 || true
}


xfce_theme_cleanup() {
    apt-get install -y gnome-themes-extra >/dev/null 2>&1 || true
    apt-get purge -y arc-theme >/dev/null 2>&1 || true
    rm -rf /usr/share/themes/Arc /usr/share/themes/Arc-Dark \
           /usr/share/themes/Arc-Darker /usr/share/themes/Arc-Lighter \
           /usr/share/themes/HighContrast /usr/share/themes/HighContrastInverse 2>/dev/null || true

    local idx
    for pair in "Adwaita:Light Mode" "Adwaita-dark:Dark Mode"; do
        idx="/usr/share/themes/${pair%%:*}/index.theme"
        [ -f "$idx" ] || continue
        sed -i "s/^Name=.*/Name=${pair##*:}/" "$idx"
        sed -i "s/^Name\[cs\]=.*/Name[cs]=${pair##*:}/" "$idx" 2>/dev/null || true
    done
}


clipman16_setup() {
    local arch deb
    arch="$(dpkg --print-architecture)"
    deb="$(latest_prebuilt "$BASE_DIR/packages/clipman-16" "xfce4-clipman-plugin_*_${arch}.deb")"
    if [ -z "$deb" ]; then
        log "Patched clipman for %s is not available; keeping stock." "$arch"
        return 0
    fi
    log "Installing clipman with a 16px icon: %s" "$(basename "$deb")"
    apt-mark unhold xfce4-clipman-plugin >/dev/null 2>&1 || true
    apt-get install -y "$deb" || return 0
    apt-mark hold xfce4-clipman-plugin >/dev/null 2>&1 || true
}


templates_setup() {
    local src="$CONTENTS_DIR/xfce/Templates/en" f
    case "$SYS_LANG_CODE" in cs*) src="$CONTENTS_DIR/xfce/Templates/cs" ;; esac
    if [ "${DAPEOS_LANG:-}" = "cs" ]; then
        src="$CONTENTS_DIR/xfce/Templates/cs"
    fi
    [ -d "$src" ] || return 0
    install -d -m 755 "$USER_HOME/Templates"
    for f in "$src"/*; do
        [ -f "$f" ] || continue
        if [ ! -e "$USER_HOME/Templates/$(basename "$f")" ]; then
            install -m 644 "$f" "$USER_HOME/Templates/$(basename "$f")"
        fi
    done
    chown -R "$REAL_USER:$REAL_USER" "$USER_HOME/Templates" 2>/dev/null || true
}


panel_noenv_setup() {
    local arch deb lib
    arch="$(dpkg --print-architecture)"
    deb="$(find "$BASE_DIR/packages/panel-no-gtk-env" -maxdepth 1 \
        -name "xfce4-panel_*_${arch}.deb" 2>/dev/null | head -n1)"
    lib="$(find "$BASE_DIR/packages/panel-no-gtk-env" -maxdepth 1 \
        -name "libxfce4panel-2.0-4_*_${arch}.deb" 2>/dev/null | head -n1)"
    if [ -z "$deb" ] || [ -z "$lib" ]; then
        log "Patched xfce4-panel for %s is not available; keeping stock." "$arch"
        return 0
    fi
    log "Installing xfce4-panel without inheriting GTK_THEME."
    apt-mark unhold xfce4-panel libxfce4panel-2.0-4 >/dev/null 2>&1 || true
    apt-get install -y "$lib" "$deb" || return 0
    apt-mark hold xfce4-panel libxfce4panel-2.0-4 >/dev/null 2>&1 || true
}


dapeos_status_plugin_setup() {
    local arch deb srcdir
    arch="$(dpkg --print-architecture)"
    srcdir="$BASE_DIR/packages/dapeos-status-plugin"
    deb="$(latest_prebuilt "$srcdir" "dapeos-status-plugin_*_${arch}.deb")"
    if [ ! -d "$srcdir" ] || ! prebuilt_matches_source "$deb" "$srcdir/src/dapeos-status.c" "$srcdir/po"; then
        log "Compiling the DapeOS status plugin for %s..." "$arch"
        ( cd "$srcdir" && ./build.sh ) || true
        deb="$(latest_prebuilt "$srcdir" "dapeos-status-plugin_*_${arch}.deb")"
    else
        [ -n "$deb" ] && log "Používám hotový DapeOS status plugin pro $arch."
    fi
    if [ -z "$deb" ]; then
        log "C status plugin for %s is not available; keeping GenMon." "$arch"
        return 0
    fi
    log "Installing the DapeOS status plugin: %s" "$(basename "$deb")"
    apt-get install -y "$deb" || return 0

    local xml="$USER_HOME/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
    if [ -f "$xml" ]; then
        sed -i 's|name="plugin-12" type="string" value="genmon"|name="plugin-12" type="string" value="dapeos-status"|' "$xml"
    fi
}

genmon_event_setup() {
    local arch deb
    arch="$(dpkg --print-architecture)"
    deb="$(find "$BASE_DIR/packages/genmon-event" -maxdepth 1 \
        -name "xfce4-genmon-plugin_*_${arch}.deb" 2>/dev/null | head -n1)"
    if [ -z "$deb" ]; then
        log "Event GenMon for %s is not available; keeping stock." "$arch"
        return 0
    fi
    log "Installing event GenMon: %s" "$(basename "$deb")"
    apt-mark unhold xfce4-genmon-plugin >/dev/null 2>&1 || true
    apt-get install -y "$deb" || return 0
    apt-mark hold xfce4-genmon-plugin >/dev/null 2>&1 || true
}
