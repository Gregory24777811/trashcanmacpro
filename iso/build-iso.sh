#!/usr/bin/env bash
set -euo pipefail

# Build bootable hybrid ISO (UEFI + BIOS) for Late 2013 Mac Pro (MacPro6,1)
# using Debian live-build on Debian 13 (trixie).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORK_DIR="${SCRIPT_DIR}/work"
OUT_DIR="${SCRIPT_DIR}/out"
PROFILE="${PROFILE:-macpro61-d700}"
DEBIAN_SUITE="${DEBIAN_SUITE:-trixie}"
ISO_NAME="trashcan-os-${PROFILE}-amd64.iso"

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root (sudo bash iso/build-iso.sh)" >&2
    exit 1
fi

for cmd in lb debootstrap mksquashfs xorriso; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
        echo "Missing build dependency '${cmd}'. Install live-build, debootstrap, squashfs-tools, xorriso." >&2
        exit 1
    fi
done

PROFILE_FILE="${REPO_ROOT}/profiles/${PROFILE}.conf"
# shellcheck disable=SC1090
. "${PROFILE_FILE}"

# Optional local config/remote.env for pre-baked Wi-Fi & SSH keys
HOSTNAME_VAL="trashcanos"
TARGET_USER="trashcan"
if [ -f "${REPO_ROOT}/config/remote.env" ]; then
    # shellcheck disable=SC1090
    . "${REPO_ROOT}/config/remote.env"
    HOSTNAME_VAL="${HOSTNAME:-trashcanos}"
    TARGET_USER="${TARGET_USER:-trashcan}"
fi

rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}" "${OUT_DIR}"
cd "${WORK_DIR}"

echo "=== Configuring Debian live-build (${DEBIAN_SUITE} / ${PROFILE}) ==="
lb config \
    --mode debian \
    --distribution "${DEBIAN_SUITE}" \
    --architectures amd64 \
    --archive-areas "main contrib non-free non-free-firmware" \
    --binary-images iso-hybrid \
    --bootloaders "grub-pc,grub-efi" \
    --linux-flavours amd64 \
    --iso-application "TrashCan OS" \
    --iso-volume "TRASHCANOS" \
    --bootappend-live "boot=live components quiet nottyautologin ${KERNEL_CMDLINE_EXTRA} hostname=${HOSTNAME_VAL} username=${TARGET_USER}"

# Package list for live image + install-to-disk target
mkdir -p config/package-lists
cat > config/package-lists/trashcan-os.list.chroot <<EOF
# Kernel, live boot, and EFI installation tooling
linux-image-amd64
live-boot
live-config
live-config-systemd
grub-efi-amd64
efibootmgr
parted
dosfstools
e2fsprogs
rsync
pciutils
sudo

# Minimal Wayland desktop + LightDM display manager + required session/font/EGL stack
labwc
cage
lightdm
lightdm-gtk-greeter
xserver-xorg-core
xserver-xorg-video-amdgpu
libpam-systemd
dbus-user-session
dbus-x11
seatd
polkitd
lxpolkit
fonts-dejavu-core
adwaita-icon-theme
hicolor-icon-theme
libegl-mesa0
libgbm1
libgl1
libgles2
waybar
fuzzel
foot
thunar
mako-notifier
swaybg
wlr-randr
grim
slurp
wl-clipboard
zenity
xwayland

# Audio (PipeWire)
pipewire
pipewire-pulse
wireplumber
pavucontrol

# Networking & Bluetooth
network-manager
network-manager-gnome
bluez
blueman

# GPU acceleration (Mesa / RADV Vulkan / Tahiti firmware) & MacPro6,1 hardware
mesa-vulkan-drivers
mesa-va-drivers
vulkan-tools
libgl1-mesa-dri
${EXTRA_PACKAGES}

# Remote wireless installation & debugging
openssh-server
avahi-daemon
libnss-mdns

# Waydroid & helper script prerequisites
curl
ca-certificates
git
python3
python3-venv
lzip
sqlite3

# Cylintlyne 99 worker & Android APK build prerequisites
ffmpeg
default-jdk-headless
unzip
zip
EOF

# Copy system overlay into chroot
mkdir -p config/includes.chroot/opt/trashcan-os
cp -a "${REPO_ROOT}/overlay/." config/includes.chroot/
cp -a "${REPO_ROOT}/scripts" config/includes.chroot/opt/trashcan-os/
cp -a "${REPO_ROOT}/profiles" config/includes.chroot/opt/trashcan-os/
chmod +x config/includes.chroot/usr/local/bin/trashcan-* \
         config/includes.chroot/opt/trashcan-os/scripts/*.sh
chmod 0644 config/includes.chroot/etc/profile.d/trashcan-android-sdk.sh
if [ -f config/includes.chroot/etc/ssh/authorized_keys_trashcan ]; then
    chmod 0644 config/includes.chroot/etc/ssh/authorized_keys_trashcan
fi
if [ -f config/includes.chroot/etc/ssh/sshd_config.d/00-trashcan.conf ]; then
    chmod 0644 config/includes.chroot/etc/ssh/sshd_config.d/00-trashcan.conf
fi
if [ -d config/includes.chroot/etc/skel/.ssh ]; then
    chmod 0700 config/includes.chroot/etc/skel/.ssh
    chmod 0600 config/includes.chroot/etc/skel/.ssh/authorized_keys
fi

if [ "${ENABLE_AMDGPU_MODPROBE:-false}" != "true" ]; then
    rm -f config/includes.chroot/etc/modprobe.d/amdgpu-d700.conf
fi
if [ "${ENABLE_BROADCOM_STA:-false}" != "true" ]; then
    rm -f config/includes.chroot/etc/modprobe.d/broadcom-blacklist.conf
fi
if [ "${ENABLE_MBPFAN:-false}" != "true" ]; then
    rm -f config/includes.chroot/etc/mbpfan.conf
fi

# Pre-bake optional remote.env into live image for headless Wi-Fi + SSH onboarding
if [ -f "${REPO_ROOT}/config/remote.env" ]; then
    mkdir -p config/includes.chroot/etc/trashcan-os
    install -m 600 "${REPO_ROOT}/config/remote.env" config/includes.chroot/etc/trashcan-os/remote.env
fi

# Chroot setup hook
mkdir -p config/hooks/live
cat > config/hooks/live/0100-trashcan-setup.hook.chroot <<'HOOK_EOF'
#!/usr/bin/env bash
set -euo pipefail

# Attempt optional nwg-displays install
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends nwg-displays || true

# Add official Waydroid repository and install package (skip image download to keep ISO lean)
if command -v curl >/dev/null 2>&1; then
    if curl -fsSL https://repo.waydro.id | bash -s -- -s trixie; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends waydroid || true
    fi
fi

# Ensure hostname and services are enabled
echo "trashcanos" > /etc/hostname
if [ -f /etc/trashcan-os/remote.env ]; then
    # shellcheck disable=SC1091
    . /etc/trashcan-os/remote.env
    if [ -n "${HOSTNAME:-}" ]; then
        echo "${HOSTNAME}" > /etc/hostname
    fi
fi

# Ensure default live user exists with passwordless sudo, desktop defaults, and hardware/session groups
LIVE_USER="${TARGET_USER:-trashcan}"
for grp in seat autologin nopasswdlogin; do
    groupadd -f "${grp}"
done
if ! id -u "${LIVE_USER}" >/dev/null 2>&1; then
    useradd -m -s /bin/bash -G sudo,video,render,audio,netdev,bluetooth,seat,autologin,nopasswdlogin "${LIVE_USER}"
else
    usermod -aG sudo,video,render,audio,netdev,bluetooth,seat,autologin,nopasswdlogin "${LIVE_USER}"
fi
echo "${LIVE_USER}:${TARGET_PASSWORD:-trashcan}" | chpasswd
echo "${LIVE_USER} ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/trashcan-nopasswd
chmod 0440 /etc/sudoers.d/trashcan-nopasswd

if [ -f /etc/lightdm/lightdm.conf.d/50-trashcan-os.conf ]; then
    sed -i "s/^autologin-user=.*/autologin-user=${LIVE_USER}/" /etc/lightdm/lightdm.conf.d/50-trashcan-os.conf
fi

USER_HOME="$(getent passwd "${LIVE_USER}" | cut -d: -f6)"
mkdir -p "${USER_HOME}/.config"
for dir in labwc waybar fuzzel; do
    if [ -d "/etc/skel/.config/${dir}" ] && [ ! -e "${USER_HOME}/.config/${dir}" ]; then
        cp -a "/etc/skel/.config/${dir}" "${USER_HOME}/.config/${dir}"
    fi
done
chown -R "${LIVE_USER}:${LIVE_USER}" "${USER_HOME}/.config"

if [ -f /etc/ssh/authorized_keys_trashcan ]; then
    install -d -m 700 -o "${LIVE_USER}" -g "${LIVE_USER}" "${USER_HOME}/.ssh"
    install -m 600 -o "${LIVE_USER}" -g "${LIVE_USER}" /etc/ssh/authorized_keys_trashcan "${USER_HOME}/.ssh/authorized_keys"
fi

if [ -n "${SSH_PUBLIC_KEY:-}" ]; then
    install -d -m 700 -o "${LIVE_USER}" -g "${LIVE_USER}" "${USER_HOME}/.ssh"
    echo "${SSH_PUBLIC_KEY}" >> "${USER_HOME}/.ssh/authorized_keys"
    chown "${LIVE_USER}:${LIVE_USER}" "${USER_HOME}/.ssh/authorized_keys"
    chmod 600 "${USER_HOME}/.ssh/authorized_keys"
fi

# Compile Broadcom BCM4360 (wl) DKMS module if installed, then rebuild initramfs with tahiti_*.bin firmware
if command -v dkms >/dev/null 2>&1; then
    dkms autoinstall || true
fi
update-initramfs -u -k all || true

# Prepare SSH runtime dir and host keys for self-test and first boot
install -d -m 0755 /run/sshd
ssh-keygen -A >/dev/null 2>&1 || true

systemctl set-default graphical.target
systemctl enable trashcan-gpu-bind.service trashcan-ssh-ready.service seatd.service NetworkManager.service bluetooth.service avahi-daemon.service lightdm.service cylintlyne-worker.service
systemctl enable ssh.service || systemctl enable sshd.service || true
if [ -f /etc/mbpfan.conf ]; then
    systemctl enable mbpfan.service || true
fi
if [ -f /etc/trashcan-os/remote.env ]; then
    systemctl enable trashcan-firstboot-wifi.service || true
fi

# Strict chroot self-test: never publish an ISO missing desktop/GPU/session essentials
echo "=== Running TrashCan OS ISO chroot self-test ==="
for bin in labwc cage lightdm waybar fuzzel foot dbus-run-session ffmpeg javac; do
    if ! command -v "${bin}" >/dev/null 2>&1; then
        echo "[SELF-TEST FAIL] Missing required binary: ${bin}" >&2
        exit 1
    fi
done
for req in \
    /usr/share/wayland-sessions/trashcan-desktop.desktop \
    /usr/share/wayland-sessions/trashcan-dedicated.desktop \
    /etc/lightdm/lightdm.conf.d/50-trashcan-os.conf \
    /usr/local/bin/trashcan-session-desktop \
    /usr/local/bin/trashcan-session-dedicated; do
    if [ ! -e "${req}" ]; then
        echo "[SELF-TEST FAIL] Missing required file: ${req}" >&2
        exit 1
    fi
done
if [ -f /etc/modprobe.d/amdgpu-d700.conf ] && [ ! -f /lib/firmware/amdgpu/tahiti_pfp.bin ]; then
    echo "[SELF-TEST FAIL] Missing /lib/firmware/amdgpu/tahiti_pfp.bin for FirePro D700" >&2
    exit 1
fi
if [ "$(systemctl is-enabled lightdm.service 2>/dev/null || true)" != "enabled" ]; then
    echo "[SELF-TEST FAIL] lightdm.service is not enabled" >&2
    exit 1
fi
if [ "$(systemctl is-enabled trashcan-ssh-ready.service 2>/dev/null || true)" != "enabled" ]; then
    echo "[SELF-TEST FAIL] trashcan-ssh-ready.service is not enabled" >&2
    exit 1
fi
sshd -t
SSHD_EFFECTIVE="$(sshd -T)"
echo "${SSHD_EFFECTIVE}" | grep -qx 'pubkeyauthentication yes' || { echo "[SELF-TEST FAIL] pubkeyauthentication is not yes" >&2; exit 1; }
echo "${SSHD_EFFECTIVE}" | grep -qx 'passwordauthentication yes' || { echo "[SELF-TEST FAIL] passwordauthentication is not yes" >&2; exit 1; }
echo "${SSHD_EFFECTIVE}" | grep -F '/etc/ssh/authorized_keys_%u' >/dev/null || { echo "[SELF-TEST FAIL] authorizedkeysfile missing /etc/ssh/authorized_keys_%u" >&2; exit 1; }
grep -q '^ssh-ed25519 ' /etc/ssh/authorized_keys_trashcan || { echo "[SELF-TEST FAIL] /etc/ssh/authorized_keys_trashcan missing ssh-ed25519 key" >&2; exit 1; }
echo "[SELF-TEST OK] LightDM, Wayland sessions, SSH key/config, core binaries, and firmware verified."
HOOK_EOF
chmod +x config/hooks/live/0100-trashcan-setup.hook.chroot

echo "=== Running live-build (this downloads Debian packages and takes several minutes) ==="
lb build

BUILT_ISO="$(ls -1 "${WORK_DIR}"/*.hybrid.iso "${WORK_DIR}"/*.iso 2>/dev/null | head -n 1 || true)"
if [ -z "${BUILT_ISO}" ]; then
    echo "ISO build finished but no .iso artifact was found in ${WORK_DIR}" >&2
    exit 1
fi

mv -f "${BUILT_ISO}" "${OUT_DIR}/${ISO_NAME}"
(cd "${OUT_DIR}" && sha256sum "${ISO_NAME}" > "${ISO_NAME}.sha256")

echo ""
echo "=== Bootable ISO Ready ==="
echo "ISO     : ${OUT_DIR}/${ISO_NAME}"
echo "SHA256  : ${OUT_DIR}/${ISO_NAME}.sha256"
echo "Flash to USB with Rufus (DD mode) or BalenaEtcher, boot MacPro6,1 holding Option,"
echo "then SSH in to run: sudo /opt/trashcan-os/scripts/install-to-disk.sh"
