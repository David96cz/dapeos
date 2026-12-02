#!/bin/bash
# Install the DapeOS shared login/lock greeter on an existing system.
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then exec sudo bash "$0" "$@"; fi

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
ARCH="$(dpkg --print-architecture)"

cd "$ROOT/packages/dapeos-greeter-c"
./build.sh
dpkg -i "$ROOT/packages/dapeos-greeter-c/dapeos-greeter-c_1.0_${ARCH}.deb"

install -m755 "$ROOT/contents/xfce/scripts/lightdm-settings" /usr/local/bin/lightdm-settings

cat > /usr/local/bin/dapeos-greeter-safe <<'SAFE'
#!/bin/sh
/usr/bin/dapeos-greeter
rc=$?
[ "$rc" -eq 0 ] && exit 0
exec /usr/sbin/lightdm-gtk-greeter
SAFE
chmod 755 /usr/local/bin/dapeos-greeter-safe

cat > /usr/share/xgreeters/dapeos-greeter-safe.desktop <<'DESK'
[Desktop Entry]
Type=Application
Name=DapeOS Greeter (safe)
Exec=/usr/local/bin/dapeos-greeter-safe
DESK
chmod 644 /usr/share/xgreeters/dapeos-greeter-safe.desktop

groupadd -r nopasswdlogin 2>/dev/null || true
if [ -n "${SUDO_USER:-}" ] && passwd -S "$SUDO_USER" 2>/dev/null | awk '$2 == "NP" {exit 0} END {exit 1}'; then
    gpasswd -a "$SUDO_USER" nopasswdlogin >/dev/null 2>&1 || true
fi

if ! grep -q '^greeter-session=dapeos-greeter-safe' /etc/lightdm/lightdm.conf 2>/dev/null; then
    sed -i '/^greeter-session=/d' /etc/lightdm/lightdm.conf
    printf '\n[Seat:*]\ngreeter-session=dapeos-greeter-safe\n' >> /etc/lightdm/lightdm.conf
fi
rm -f /etc/lightdm/lightdm.conf.d/60-slick.conf \
      /etc/lightdm/lightdm.conf.d/60-slick-greeter.conf \
      /etc/lightdm/lightdm.conf.d/60-dapeos-greeter.conf

if [ ! -f /etc/lightdm/dapeos-greeter.conf ]; then
    cat > /etc/lightdm/dapeos-greeter.conf <<'CONF'
[Greeter]
background=/usr/share/backgrounds/wallpaper.png
show-clock=true
clock-size=72
clock-weight=300
clock-format=auto
cursor-theme=Breeze_Light
cursor-size=24
CONF
fi

echo "DapeOS greeter nainstalován. Spusť: dm-tool lock"
