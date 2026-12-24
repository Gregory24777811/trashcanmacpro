#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

PROFILE="macpro61-d700"
TARGET_USER="${SUDO_USER:-trashcan}"
ARM_TRANSLATOR="libndk"
SKIP_WAYDROID_INIT="false"
SKIP_CYLINTLYNE_WORKER="false"
SKIP_ANDROID_SDK="false"
DRY_RUN="false"

usage() {
    cat <<'EOF'
Usage: sudo bash scripts/install.sh [OPTIONS]

Options:
  --profile <name>           Hardware profile: macpro61-d700 (default) or generic-x86_64
  --user <username>          Target desktop user (default: SUDO_USER or trashcan)
  --arm-translator <name>    libndk (default) or libhoudini
  --skip-waydroid-init       Install host OS + Waydroid prerequisites without downloading Android image
  --skip-cylintlyne-worker   Skip preparing the Cylintlyne 99 LAN render worker Python venv
  --skip-android-sdk         Skip downloading the Android SDK command-line tools
  --dry-run                  Print actions without modifying the system
  -h, --help                 Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --profile) PROFILE="$2"; shift 2 ;;
        --user) TARGET_USER="$2"; shift 2 ;;
        --arm-translator) ARM_TRANSLATOR="$2"; shift 2 ;;
        --skip-waydroid-init) SKIP_WAYDROID_INIT="true"; shift ;;
        --skip-cylintlyne-worker) SKIP_CYLINTLYNE_WORKER="true"; shift ;;
        --skip-android-sdk) SKIP_ANDROID_SDK="true"; shift ;;
        --dry-run) DRY_RUN="true"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

PROFILE_FILE="${REPO_ROOT}/profiles/${PROFILE}.conf"
if [ ! -f "${PROFILE_FILE}" ]; then
    echo "Hardware profile not found: ${PROFILE_FILE}" >&2
    exit 1
fi

case "${ARM_TRANSLATOR}" in
    libndk|libhoudini) ;;
    *) echo "Invalid --arm-translator '${ARM_TRANSLATOR}'. Use libndk or libhoudini." >&2; exit 1 ;;
esac

# shellcheck disable=SC1090
. "${PROFILE_FILE}"

# Load optional remote.env overrides
REMOTE_ENV_SRC="${REPO_ROOT}/config/remote.env"
if [ -f "${REMOTE_ENV_SRC}" ]; then
    # shellcheck disable=SC1090
    . "${REMOTE_ENV_SRC}"
fi

run() {
    if [ "${DRY_RUN}" = "true" ]; then
        echo "[dry-run] $*"
    else
        "$@"
    fi
}

if [ "${DRY_RUN}" != "true" ] && [ "${EUID}" -ne 0 ]; then
    echo "Please run as root (sudo bash scripts/install.sh ...)" >&2
    exit 1
fi

echo "=== TrashCan OS Installer ==="
echo "Profile        : ${PROFILE_NAME} (${PROFILE_DESCRIPTION})"
echo "Target user    : ${TARGET_USER}"
echo "ARM translator : ${ARM_TRANSLATOR}"
echo "Waydroid init  : $([ "${SKIP_WAYDROID_INIT}" = "true" ] && echo skipped || echo enabled)"
echo "Cylintlyne wrk : $([ "${SKIP_CYLINTLYNE_WORKER}" = "true" ] && echo skipped || echo enabled)"
echo "Android SDK    : $([ "${SKIP_ANDROID_SDK}" = "true" ] && echo skipped || echo enabled)"
echo "Dry run        : ${DRY_RUN}"

# Detect Debian codename
CODENAME="trixie"
if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    CODENAME="${VERSION_CODENAME:-trixie}"
fi
echo "Debian codename: ${CODENAME}"

# 1. Enable contrib non-free non-free-firmware APT components
if [ "${DRY_RUN}" = "true" ]; then
    echo "[dry-run] Enable contrib non-free non-free-firmware in APT sources"
else
    if [ -f /etc/apt/sources.list.d/debian.sources ]; then
        python3 - <<'PYEOF'
path = "/etc/apt/sources.list.d/debian.sources"
with open(path, "r", encoding="utf-8") as fh:
    text = fh.read()
lines = []
for line in text.splitlines():
    if line.startswith("Components:"):
        comps = line.split(":", 1)[1].split()
        for needed in ("main", "contrib", "non-free", "non-free-firmware"):
            if needed not in comps:
                comps.append(needed)
        lines.append("Components: " + " ".join(comps))
    else:
        lines.append(line)
with open(path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
PYEOF
    elif [ -f /etc/apt/sources.list ]; then
        sed -i -E 's/^(deb(-src)?\s+\S+\s+\S+\s+)main(\s|$)/\1main contrib non-free non-free-firmware\3/' /etc/apt/sources.list
    fi
fi

# 2. Install base desktop, audio, networking, remote debug & Waydroid deps
BASE_PACKAGES=(
    labwc cage lightdm lightdm-gtk-greeter xserver-xorg-core xserver-xorg-video-amdgpu
    libpam-systemd dbus-user-session dbus-x11 seatd polkitd lxpolkit
    fonts-dejavu-core adwaita-icon-theme hicolor-icon-theme
    libegl-mesa0 libgbm1 libgl1 libgles2
    waybar fuzzel foot thunar
    mako-notifier swaybg wlr-randr grim slurp wl-clipboard zenity
    pipewire pipewire-pulse wireplumber pavucontrol
    network-manager network-manager-gnome bluez blueman
    mesa-vulkan-drivers mesa-va-drivers vulkan-tools libgl1-mesa-dri
    openssh-server avahi-daemon libnss-mdns
    curl ca-certificates git python3 python3-venv lzip sqlite3
    ffmpeg default-jdk-headless unzip zip
    xwayland pciutils rsync parted dosfstools e2fsprogs
)

run apt-get update
# shellcheck disable=SC2086
run env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${BASE_PACKAGES[@]}" ${EXTRA_PACKAGES}

# Optional Wayland display GUI (available on Debian Trixie/testing)
if [ "${DRY_RUN}" = "true" ]; then
    echo "[dry-run] Attempt optional install: nwg-displays"
else
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends nwg-displays || \
        echo "[info] nwg-displays not available in ${CODENAME}; wlr-randr fallback is configured."
fi

# 3. Copy overlay & scripts into system
run cp -a "${REPO_ROOT}/overlay/." /
run mkdir -p /opt/trashcan-os
run cp -a "${REPO_ROOT}/scripts" /opt/trashcan-os/
run cp -a "${REPO_ROOT}/profiles" /opt/trashcan-os/
run chmod +x /usr/local/bin/trashcan-* /opt/trashcan-os/scripts/*.sh
run chmod 0644 /etc/profile.d/trashcan-android-sdk.sh

# Remove MacPro6,1-specific modprobe/mbpfan files on non-Mac profiles
if [ "${ENABLE_AMDGPU_MODPROBE:-false}" != "true" ]; then
    run rm -f /etc/modprobe.d/amdgpu-d700.conf
fi
if [ "${ENABLE_BROADCOM_STA:-false}" != "true" ]; then
    run rm -f /etc/modprobe.d/broadcom-blacklist.conf
fi
if [ "${ENABLE_MBPFAN:-false}" != "true" ]; then
    run rm -f /etc/mbpfan.conf
fi

# 4. Ensure target user exists and receives desktop defaults
if [ "${DRY_RUN}" = "true" ]; then
    echo "[dry-run] Ensure user ${TARGET_USER} exists in sudo,video,render,audio,netdev,bluetooth"
else
    for grp in seat autologin nopasswdlogin; do
        groupadd -f "${grp}"
    done
    if ! id -u "${TARGET_USER}" >/dev/null 2>&1; then
        useradd -m -s /bin/bash -G sudo,video,render,audio,netdev,bluetooth,seat,autologin,nopasswdlogin "${TARGET_USER}"
    else
        usermod -aG sudo,video,render,audio,netdev,bluetooth,seat,autologin,nopasswdlogin "${TARGET_USER}"
    fi
    if [ -f /etc/lightdm/lightdm.conf.d/50-trashcan-os.conf ]; then
        sed -i "s/^autologin-user=.*/autologin-user=${TARGET_USER}/" /etc/lightdm/lightdm.conf.d/50-trashcan-os.conf
    fi
    USER_HOME="$(getent passwd "${TARGET_USER}" | cut -d: -f6)"
    mkdir -p "${USER_HOME}/.config"
    for dir in labwc waybar fuzzel; do
        if [ ! -e "${USER_HOME}/.config/${dir}" ]; then
            cp -a "/etc/skel/.config/${dir}" "${USER_HOME}/.config/${dir}"
        fi
    done
    chown -R "${TARGET_USER}:${TARGET_USER}" "${USER_HOME}/.config"

    if [ -n "${TARGET_PASSWORD:-}" ]; then
        echo "${TARGET_USER}:${TARGET_PASSWORD}" | chpasswd
    fi
    if [ -n "${SSH_PUBLIC_KEY:-}" ]; then
        install -d -m 700 -o "${TARGET_USER}" -g "${TARGET_USER}" "${USER_HOME}/.ssh"
        AUTH_KEYS="${USER_HOME}/.ssh/authorized_keys"
        touch "${AUTH_KEYS}"
        grep -qxF "${SSH_PUBLIC_KEY}" "${AUTH_KEYS}" || echo "${SSH_PUBLIC_KEY}" >> "${AUTH_KEYS}"
        chown "${TARGET_USER}:${TARGET_USER}" "${AUTH_KEYS}"
        chmod 600 "${AUTH_KEYS}"
    fi
fi

# 5. Persist remote.env if supplied (hostname & first-boot Wi-Fi)
if [ -f "${REMOTE_ENV_SRC}" ]; then
    run install -d -m 755 /etc/trashcan-os
    run install -m 600 "${REMOTE_ENV_SRC}" /etc/trashcan-os/remote.env
    if [ -n "${HOSTNAME:-}" ] && [ "${DRY_RUN}" != "true" ]; then
        echo "${HOSTNAME}" > /etc/hostname
        hostnamectl set-hostname "${HOSTNAME}" >/dev/null 2>&1 || true
    fi
fi

# 6. Auto-tune mbpfan min/max RPM from applesmc sysfs on MacPro6,1
if [ "${ENABLE_MBPFAN:-false}" = "true" ] && [ "${DRY_RUN}" != "true" ]; then
    SMC_DIR="$(find /sys/devices/platform -maxdepth 1 -name 'applesmc.*' 2>/dev/null | head -n 1 || true)"
    if [ -n "${SMC_DIR}" ] && [ -r "${SMC_DIR}/fan1_min" ] && [ -r "${SMC_DIR}/fan1_max" ]; then
        FAN_MIN="$(cat "${SMC_DIR}/fan1_min")"
        FAN_MAX="$(cat "${SMC_DIR}/fan1_max")"
        sed -i "s/^min_fan1_speed.*/min_fan1_speed = ${FAN_MIN}/" /etc/mbpfan.conf
        sed -i "s/^max_fan1_speed.*/max_fan1_speed = ${FAN_MAX}/" /etc/mbpfan.conf
        echo "[info] Tuned /etc/mbpfan.conf fan1 range: ${FAN_MIN}-${FAN_MAX} RPM"
    fi
fi

# 7. Idempotently update GRUB kernel parameters and rebuild initramfs
if [ -n "${KERNEL_CMDLINE_EXTRA:-}" ]; then
    if [ "${DRY_RUN}" = "true" ]; then
        echo "[dry-run] Ensure GRUB_CMDLINE_LINUX_DEFAULT includes: ${KERNEL_CMDLINE_EXTRA}"
    elif [ -f /etc/default/grub ]; then
        python3 - "${KERNEL_CMDLINE_EXTRA}" <<'PYEOF'
import re
import sys

extra = sys.argv[1].split()
path = "/etc/default/grub"
with open(path, "r", encoding="utf-8") as fh:
    text = fh.read()

m = re.search(r'^GRUB_CMDLINE_LINUX_DEFAULT="([^"]*)"', text, re.MULTILINE)
if m:
    tokens = m.group(1).split()
    for tok in extra:
        if tok not in tokens:
            tokens.append(tok)
    new_line = f'GRUB_CMDLINE_LINUX_DEFAULT="{" ".join(tokens)}"'
    new_text = text[:m.start()] + new_line + text[m.end():]
else:
    new_text = text.rstrip() + f'\nGRUB_CMDLINE_LINUX_DEFAULT="quiet {" ".join(extra)}"\n'

if new_text != text:
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(new_text)
    print(f"[info] Updated {path}: {extra}")
PYEOF
        if command -v update-grub >/dev/null 2>&1; then
            update-grub
        fi
    fi
fi

if [ "${PROFILE_NAME}" = "macpro61-d700" ]; then
    run update-initramfs -u -k all
fi

# 8. Enable core systemd services
run systemctl daemon-reload
run systemctl set-default graphical.target
for svc in trashcan-gpu-bind.service trashcan-ssh-ready.service seatd.service NetworkManager.service bluetooth.service avahi-daemon.service lightdm.service cylintlyne-worker.service; do
    run systemctl enable "${svc}"
done
run systemctl enable ssh.service || run systemctl enable sshd.service || true
if [ "${ENABLE_MBPFAN:-false}" = "true" ]; then
    run systemctl enable mbpfan.service
fi
if [ -f /etc/trashcan-os/remote.env ]; then
    run systemctl enable trashcan-firstboot-wifi.service
fi

# 9. Provision Waydroid (GAPPS + ARM translation)
if [ "${SKIP_WAYDROID_INIT}" != "true" ]; then
    run bash /opt/trashcan-os/scripts/setup-waydroid.sh --arm-translator "${ARM_TRANSLATOR}"
else
    echo "[info] Skipped Waydroid initialization. Run later with: sudo /usr/local/bin/trashcan-waydroid-setup --arm-translator ${ARM_TRANSLATOR}"
fi

# 10. Prepare Cylintlyne 99 LAN render worker runtime (FFmpeg + ONNX Runtime venv)
if [ "${SKIP_CYLINTLYNE_WORKER}" != "true" ]; then
    run bash /opt/trashcan-os/scripts/setup-cylintlyne-worker.sh --user "${TARGET_USER}"
else
    echo "[info] Skipped Cylintlyne 99 worker setup. Run later with: sudo /usr/local/bin/trashcan-cylintlyne-setup --user ${TARGET_USER}"
fi

# 11. Install Android SDK command-line tools for building APKs directly on the Mac Pro
if [ "${SKIP_ANDROID_SDK}" != "true" ]; then
    run bash /opt/trashcan-os/scripts/setup-android-sdk.sh --user "${TARGET_USER}"
else
    echo "[info] Skipped Android SDK setup. Run later with: sudo /usr/local/bin/trashcan-android-sdk-setup --user ${TARGET_USER}"
fi

echo ""
echo "=== TrashCan OS Installation Complete ==="
echo "Reboot to activate amdgpu SI support, dual-GPU pinning, and the dual-mode login screen."
echo "After reboot, verify everything with: trashcan-diag"
