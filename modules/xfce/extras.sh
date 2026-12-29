#!/bin/bash
# shellcheck shell=bash
# Doplňky: Albert, správce aktualizací, uvítací okno.

albert_install_arm64_local() {
    local SRC="$CONTENTS_DIR/xfce/albert"
    install -d -m 755 /usr/local/bin /usr/local/lib/albert
    install -m 755 -o root -g root "$SRC/bin/albert" /usr/local/bin/albert
    if [ -d "$SRC/lib/albert" ]; then
        cp -a "$SRC/lib/albert/." /usr/local/lib/albert/
        chown -R root:root /usr/local/lib/albert
        find /usr/local/lib/albert -type f -name '*.so*' -exec chmod 755 {} +
    fi
    printf '/usr/local/lib/albert\n' > /etc/ld.so.conf.d/albert.conf
    /sbin/ldconfig 2>/dev/null || ldconfig
}

albert_install_arm64_release() {
    local url="$1" sha="$2" tmp
    command -v curl >/dev/null 2>&1 || {
        DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates xz-utils
    }
    tmp="$(mktemp -d)"
    log "Downloading Albert (ARM64) from GitHub Releases…"
    if ! curl -fsSL "$url" -o "$tmp/albert.tar.xz"; then
        rm -rf "$tmp"
        warn "Downloading Albert failed: %s" "$url"
        return 1
    fi
    if [ -n "$sha" ]; then
        if ! printf '%s  %s\n' "$sha" "$tmp/albert.tar.xz" | sha256sum -c - >/dev/null 2>&1; then
            rm -rf "$tmp"
            warn "Albert checksum does not match."
            return 1
        fi
    fi
    mkdir -p "$tmp/out"
    tar -xJf "$tmp/albert.tar.xz" -C "$tmp/out"
    install -d -m 755 /usr/local/bin /usr/local/lib/albert
    install -m 755 "$tmp/out/bin/albert" /usr/local/bin/albert
    if [ -d "$tmp/out/lib/albert" ]; then
        cp -a "$tmp/out/lib/albert/." /usr/local/lib/albert/
    fi
    chown -R root:root /usr/local/lib/albert
    find /usr/local/lib/albert -type f -name '*.so*' -exec chmod 755 {} +
    printf '/usr/local/lib/albert\n' > /etc/ld.so.conf.d/albert.conf
    /sbin/ldconfig 2>/dev/null || ldconfig
    rm -rf "$tmp"
}

albert_install_amd64_repo() {
    DEBIAN_FRONTEND=noninteractive apt-get install -y curl gnupg ca-certificates >/dev/null 2>&1 || true

    local key_url="https://download.opensuse.org/repositories/home:manuelschneid3r/Debian_13/Release.key"
    if ! curl -fsSL --connect-timeout 10 --retry 3 "$key_url" \
            | gpg --dearmor > /etc/apt/trusted.gpg.d/home_manuelschneid3r.gpg; then
        warn "Failed to download the GPG key for Albert."
        return 1
    fi

    echo 'deb http://download.opensuse.org/repositories/home:/manuelschneid3r/Debian_13/ /' \
        > /etc/apt/sources.list.d/albert.list
    apt-get update -qq || true

    if DEBIAN_FRONTEND=noninteractive apt-get install -y albert; then
        return 0
    fi

    local base="https://download.opensuse.org/repositories/home:/manuelschneid3r/Debian_13/amd64/"
    local file
    file=$(curl -fsSL "$base" | grep -oE 'albert_[^"]+_amd64\.deb' | head -n1)
    if [ -n "$file" ]; then
        if curl -fsSL "${base}${file}" -o "/tmp/${file}"; then
            dpkg -i "/tmp/${file}" || apt-get install -f -y
            rm -f "/tmp/${file}"
            command -v albert >/dev/null 2>&1 && return 0
        fi
    fi
    return 1
}

albert_setup() {
    log "Installing and configuring Albert..."

    if apt-cache policy albert 2>/dev/null | grep -q 'Candidate: [0-9]'; then
        log "Using the albert package from the repository."
        DEBIAN_FRONTEND=noninteractive apt-get install -y albert \
            || log "VAROVÁNÍ: instalace balíčku albert selhala."
    elif [ "$(uname -m)" = "x86_64" ]; then
        log "Adding the openSUSE Albert repository (amd64)..."
        albert_install_amd64_repo || warn "Albert (amd64) se nepodařilo nainstalovat."
    elif [ -x "$CONTENTS_DIR/xfce/albert/bin/albert" ]; then
        log "Using the bundled ARM64 binary."
        albert_install_arm64_local
    else
        albert_install_arm64_release \
            "https://github.com/David96cz/dapeos/releases/download/albert-arm64/albert-arm64.tar.xz" \
            "" || warn "Albert nebyl nainstalován."
    fi

    rm -f /usr/share/applications/albert.desktop
    rm -f "$USER_HOME/.local/share/applications/albert.desktop"
    update-desktop-database /usr/share/applications 2>/dev/null || true

    local ALBERT_SRC="$CONTENTS_DIR/xfce/config/albert.conf"
    local ALBERT_DEST="$USER_HOME/.config/albert/config"

    if [ -f "$ALBERT_SRC" ]; then
        install -d -m 755 "$(dirname "$ALBERT_DEST")"
        install -m 600 "$ALBERT_SRC" "$ALBERT_DEST"
        sed -i "s|/home/david|$USER_HOME|g" "$ALBERT_DEST"
        sed -i "s|home\\\\david|home\\\\$REAL_USER|g" "$ALBERT_DEST"
        chown "$REAL_USER:$REAL_USER" "$ALBERT_DEST"
    else
        log "WARNING: %s not found." "$ALBERT_SRC"
    fi

    local ALBERT_DISKS="$USER_HOME/.local/share/albert_disks"
    install -d -m 755 "$ALBERT_DISKS"
    ln -sfn /media "$ALBERT_DISKS/media"
    ln -sfn /mnt   "$ALBERT_DISKS/mnt"
    chown -R "$REAL_USER:$REAL_USER" "$ALBERT_DISKS" 2>/dev/null || true

    local ALBERT_STATE_DIR="$USER_HOME/.local/share/albert"
    install -d -m 700 "$ALBERT_STATE_DIR"

    local AV=""
    AV="$(su - "$REAL_USER" -c 'albert --version 2>/dev/null' | awk '{print $NF}')"
    [ -n "$AV" ] || AV="35.0.0"

    printf '[General]\nlast_used_version=%s\n' "$AV" > "$ALBERT_STATE_DIR/state"
    chown -R "$REAL_USER:$REAL_USER" "$ALBERT_STATE_DIR"
}


update_manager_setup() {
    log "Deploying the update manager (dapeos-update)..."

    local HELPER_SRC="$CONTENTS_DIR/xfce/scripts/dapeos-update-helper"
    local POLICY_SRC="$CONTENTS_DIR/xfce/config/polkit/cz.dapeos.update.policy"
    local RULES_SRC="$CONTENTS_DIR/xfce/config/polkit/49-dapeos-update.rules"
    local DESKTOP_SRC="$CONTENTS_DIR/xfce/config/dapeos-update.desktop"

    # závislosti
    DEBIAN_FRONTEND=noninteractive apt-get install -y python3-pyqt5 pkexec 2>/dev/null \
        || DEBIAN_FRONTEND=noninteractive apt-get install -y python3-pyqt5 policykit-1

    if [ -f "$HELPER_SRC" ]; then
        install -d -m 755 /usr/local/lib/dapeos
        install -m 755 -o root -g root "$HELPER_SRC" /usr/local/lib/dapeos/dapeos-update-helper
    else
        log "WARNING: %s not found." "$HELPER_SRC"
    fi
    if [ -f "$CONTENTS_DIR/xfce/scripts/dapeos-appimage-update" ]; then
        install -m 755 -o root -g root "$CONTENTS_DIR/xfce/scripts/dapeos-appimage-update" /usr/local/bin/dapeos-appimage-update
    fi

    if [ -f "$POLICY_SRC" ]; then
        install -d -m 755 /usr/share/polkit-1/actions
        install -m 644 -o root -g root "$POLICY_SRC" /usr/share/polkit-1/actions/
    fi
    if [ -f "$RULES_SRC" ]; then
        install -d -m 755 /etc/polkit-1/rules.d
        install -m 644 -o root -g root "$RULES_SRC" /etc/polkit-1/rules.d/
    fi
    if [ -f "$DESKTOP_SRC" ]; then
        install -m 644 -o root -g root "$DESKTOP_SRC" /usr/share/applications/
        update-desktop-database /usr/share/applications 2>/dev/null || true
    fi

    log "Update manager installed."
}


welcome_setup() {
    log "Deploying the welcome window (dapeos-welcome)..."

    local LOGO_SRC="$CONTENTS_DIR/xfce/icons/dapeos-logo.svg"
    local DESKTOP_SRC="$CONTENTS_DIR/xfce/config/dapeos-welcome.desktop"

    if [ -f "$LOGO_SRC" ]; then
        install -d -m 755 /usr/share/icons/hicolor/scalable/apps
        install -m 644 -o root -g root "$LOGO_SRC" \
            /usr/share/icons/hicolor/scalable/apps/dapeos-logo.svg
        if [ -f "$CONTENTS_DIR/xfce/icons/dapeos-installer.svg" ]; then
            install -m 644 -o root -g root "$CONTENTS_DIR/xfce/icons/dapeos-installer.svg" \
                /usr/share/icons/hicolor/scalable/apps/dapeos-installer.svg
        fi
        gtk-update-icon-cache -f -t /usr/share/icons/hicolor 2>/dev/null || true
    fi

    if [ -f "$DESKTOP_SRC" ]; then
        install -m 644 -o root -g root "$DESKTOP_SRC" /usr/share/applications/
        update-desktop-database /usr/share/applications 2>/dev/null || true
    fi

}

