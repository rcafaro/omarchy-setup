#!/usr/bin/env bash
# Section 9 — Waydroid (container + bindfs + JW Library URL handler)
# Standalone: bash sections/09-waydroid.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_lib.sh"

section "9 — Waydroid"

try omarchy pkg aur add waydroid

# ── Binder nodes (kernel-aware) ───────────────────────────────────────────
# Kernel 7.x+ ships native rust binder (CONFIG_ANDROID_BINDER_IPC_RUST=y): no static
# /dev/binder, and binder_linux-dkms MUST NOT be installed (freezes kernel, omarchy#16625).
if [ -e /dev/binderfs ] \
   || zcat /proc/config.gz 2>/dev/null | grep -q "CONFIG_ANDROID_BINDER_IPC_RUST=y" \
   || [ -d /sys/module/rust_binder ]; then
    echo "   native rust binder — provisioning nodes via binderfs oneshot"
    cat > /tmp/waydroid-binder-setup.sh << 'BINDER_SETUP'
#!/bin/sh
# waydroid-binder-setup.sh — provision plain-named binder nodes for Waydroid.
mount -t binder binder /dev/binderfs 2>/dev/null
python3 - <<'PY'
import fcntl, struct, sys
BINDER_CTL_ADD = (3 << 30) | (264 << 16) | (98 << 8) | 1   # _IOWR('b', 1, 264)
with open("/dev/binderfs/binder-control", "rb") as fd:
    for name in (b"binder", b"vndbinder", b"hwbinder"):
        try:
            fcntl.ioctl(fd.fileno(), BINDER_CTL_ADD, struct.pack("256sII", name, 0, 0))
        except OSError as e:
            if e.errno != 17:  # EEXIST is fine
                print(f"warn: {name!r}: {e}", file=sys.stderr)
PY
for n in binder vndbinder hwbinder; do
    chmod 666 "/dev/binderfs/$n" 2>/dev/null
    ln -sf "/dev/binderfs/$n" "/dev/$n"
done
BINDER_SETUP
    sudo install -m 0755 /tmp/waydroid-binder-setup.sh /usr/local/bin/waydroid-binder-setup.sh
    rm -f /tmp/waydroid-binder-setup.sh

    cat > /tmp/waydroid-binder.service << 'BINDER_UNIT'
[Unit]
Description=Provision binder nodes for Waydroid (native rust binder)
DefaultDependencies=no
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/waydroid-binder-setup.sh

[Install]
WantedBy=multi-user.target
BINDER_UNIT
    sudo install -m 0644 /tmp/waydroid-binder.service /etc/systemd/system/waydroid-binder.service
    rm -f /tmp/waydroid-binder.service

    sudo systemctl daemon-reload
    sudo systemctl enable --now waydroid-binder.service
else
    echo "   legacy kernel — using binder_linux-dkms"
    try omarchy pkg aur add binder_linux-dkms
    sudo modprobe binder_linux devices="binder,hwbinder,vndbinder"
    echo "binder_linux" | sudo tee /etc/modules-load.d/waydroid.conf >/dev/null
    echo 'options binder_linux devices="binder,hwbinder,vndbinder"' \
        | sudo tee /etc/modprobe.d/waydroid.conf >/dev/null
fi

sudo systemctl restart waydroid-container
sudo waydroid init -s GAPPS

# Multi-window mode (run as the desktop user — root cannot Hello on the user session bus)
waydroid session start
waydroid prop set persist.waydroid.multi_windows true

# Firewall for Waydroid (DHCP + DNS + FORWARD)
sudo ufw allow 67
sudo ufw allow 53
sudo ufw default allow FORWARD

# ── Bindfs mount: Waydroid Download → /mnt/waydroid ────────────────────────
DOWNLOAD_SRC="${HOME}/.local/share/waydroid/data/media/0/Download"
CURRENT_UID=$(id -u)
FSTAB_LINE="${DOWNLOAD_SRC}\t/mnt/waydroid\tfuse.bindfs\tmirror=${CURRENT_UID},nofail,x-systemd.automount\t0\t0"

sudo mkdir -p /mnt/waydroid
if ! grep -qF "/mnt/waydroid" /etc/fstab 2>/dev/null; then
    echo "$FSTAB_LINE" | sudo tee -a /etc/fstab >/dev/null
    echo "   fstab entry added (UID ${CURRENT_UID})"
else
    echo "   /mnt/waydroid already in fstab — skipping."
fi

# ── JW Library URL handler ────────────────────────────────────────────────
cat > /tmp/waydroid-jwlibrary-handler << 'JW_HANDLER'
#!/bin/bash
URL="$1"
waydroid app intent android.intent.action.VIEW "$URL"
JW_HANDLER
sudo install -m 0755 /tmp/waydroid-jwlibrary-handler /usr/local/bin/waydroid-jwlibrary-handler
rm -f /tmp/waydroid-jwlibrary-handler

cat > ~/.local/share/applications/jwlibrary-url-handler.desktop << 'JW_DESKTOP'
[Desktop Entry]
Name=JW Library URL Handler
Exec=/usr/local/bin/waydroid-jwlibrary-handler %u
Type=Application
Terminal=false
MimeType=x-scheme-handler/jwlibrary;
JW_DESKTOP

xdg-mime default jwlibrary-url-handler.desktop x-scheme-handler/jwlibrary || true
VERIFIED=$(xdg-mime query default x-scheme-handler/jwlibrary 2>/dev/null || echo "<não verificado>")
echo "   JW handler verification: ${VERIFIED}"

mark_section_done "$(basename "${BASH_SOURCE[0]}" .sh)"
