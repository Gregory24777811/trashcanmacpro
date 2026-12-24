#!/usr/bin/env bash
set -euo pipefail

# Bare-metal disk installer for TrashCan OS (designed to run over SSH from the Live USB).
# Installs the live system onto the internal MacPro6,1 SSD with Apple EFI-safe GRUB (--removable).

TARGET=""
CONFIRM_TOKEN=""
PROFILE="macpro61-d700"
HOSTNAME_VAL="trashcanos"
MNT="/mnt/trashcan-install"

usage() {
    cat <<'EOF'
Usage: sudo bash /opt/trashcan-os/scripts/install-to-disk.sh --target /dev/DISK [OPTIONS]

Options:
  --target /dev/DISK       Target disk to wipe and install onto (e.g., /dev/nvme0n1 or /dev/sda)
  --profile <name>         Hardware profile: macpro61-d700 (default) or generic-x86_64
  --hostname <name>        Hostname for installed OS (default: trashcanos)
  --yes-wipe-token <tok>   Non-interactive confirmation token (must equal WIPE-<disk-basename>)
  -h, --help               Show this help

Run without --target to list available drives.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --target) TARGET="$2"; shift 2 ;;
        --profile) PROFILE="$2"; shift 2 ;;
        --hostname) HOSTNAME_VAL="$2"; shift 2 ;;
        --yes-wipe-token) CONFIRM_TOKEN="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root (sudo bash /opt/trashcan-os/scripts/install-to-disk.sh ...)" >&2
    exit 1
fi

if [ -z "${TARGET}" ]; then
    echo "=== Available Block Devices ==="
    lsblk -o NAME,SIZE,TYPE,TRAN,MODEL,MOUNTPOINTS
    echo ""
    echo "Re-run with: sudo bash $0 --target /dev/<disk>"
    exit 0
fi

if [ ! -b "${TARGET}" ]; then
    echo "Target is not a valid block device: ${TARGET}" >&2
    exit 1
fi

PROFILE_FILE="/opt/trashcan-os/profiles/${PROFILE}.conf"
if [ ! -f "${PROFILE_FILE}" ]; then
    echo "Profile not found: ${PROFILE_FILE}" >&2
    exit 1
fi
# shellcheck disable=SC1090
. "${PROFILE_FILE}"

DISK_BASE="$(basename "${TARGET}")"
EXPECTED_TOKEN="WIPE-${DISK_BASE}"

# Refuse to target the currently mounted root device
ROOT_SRC="$(findmnt -no SOURCE / || true)"
if [[ "${ROOT_SRC}" == "${TARGET}"* ]]; then
    echo "Refusing to wipe ${TARGET}: it appears to back the running root filesystem (${ROOT_SRC})." >&2
    exit 1
fi

echo "=== WARNING: ALL DATA ON ${TARGET} WILL BE ERASED ==="
lsblk -o NAME,SIZE,TYPE,TRAN,MODEL,MOUNTPOINTS "${TARGET}"
echo ""
if [ -n "${CONFIRM_TOKEN}" ]; then
    if [ "${CONFIRM_TOKEN}" != "${EXPECTED_TOKEN}" ]; then
        echo "Invalid --yes-wipe-token. Expected: ${EXPECTED_TOKEN}" >&2
        exit 1
    fi
else
    read -r -p "Type ${EXPECTED_TOKEN} to continue: " USER_TOKEN
    if [ "${USER_TOKEN}" != "${EXPECTED_TOKEN}" ]; then
        echo "Aborted."
        exit 1
    fi
fi

# Determine partition naming convention
if [[ "${TARGET}" =~ (nvme|mmcblk|loop) ]]; then
    EFI_PART="${TARGET}p1"
    ROOT_PART="${TARGET}p2"
else
    EFI_PART="${TARGET}1"
    ROOT_PART="${TARGET}2"
fi

cleanup() {
    set +e
    for d in boot/efi dev/pts dev proc sys/firmware/efi/efivars sys run; do
        mountpoint -q "${MNT}/${d}" && umount -lf "${MNT}/${d}"
    done
    mountpoint -q "${MNT}" && umount -lf "${MNT}"
}
trap cleanup EXIT

echo "[1/6] Partitioning ${TARGET} (GPT: 512 MiB EFI + ext4 root)..."
wipefs -af "${TARGET}"
parted --script "${TARGET}" \
    mklabel gpt \
    mkpart ESP fat32 1MiB 513MiB \
    set 1 esp on \
    mkpart primary ext4 513MiB 100%
partprobe "${TARGET}" || true
udevadm settle || sleep 2

echo "[2/6] Formatting filesystems..."
mkfs.vfat -F32 -n TRASHCANEFI "${EFI_PART}"
mkfs.ext4 -F -L TRASHCANOS "${ROOT_PART}"

echo "[3/6] Mounting target at ${MNT}..."
mkdir -p "${MNT}"
mount "${ROOT_PART}" "${MNT}"
mkdir -p "${MNT}/boot/efi"
mount "${EFI_PART}" "${MNT}/boot/efi"

echo "[4/6] Copying live OS filesystem to ${ROOT_PART}..."
rsync -aHAX --one-file-system --info=progress2 \
    --exclude='/dev/*' \
    --exclude='/proc/*' \
    --exclude='/sys/*' \
    --exclude='/tmp/*' \
    --exclude='/run/*' \
    --exclude='/mnt/*' \
    --exclude='/media/*' \
    --exclude='/lost+found' \
    --exclude='/cdrom/*' \
    --exclude='/lib/live/mount/*' \
    / "${MNT}/"

# Ensure mountpoint directories exist in target
mkdir -p "${MNT}"/{dev,proc,sys,tmp,run,mnt,media,boot/efi}
chmod 1777 "${MNT}/tmp"

# Write UUID-based /etc/fstab
ROOT_UUID="$(blkid -s UUID -o value "${ROOT_PART}")"
EFI_UUID="$(blkid -s UUID -o value "${EFI_PART}")"
cat > "${MNT}/etc/fstab" <<EOF
UUID=${ROOT_UUID} / ext4 errors=remount-ro 0 1
UUID=${EFI_UUID} /boot/efi vfat umask=0077 0 1
EOF

echo "${HOSTNAME_VAL}" > "${MNT}/etc/hostname"
if ! grep -q "127.0.1.1" "${MNT}/etc/hosts" 2>/dev/null; then
    echo "127.0.1.1 ${HOSTNAME_VAL}" >> "${MNT}/etc/hosts"
fi

echo "[5/6] Configuring bootloader (GRUB EFI + Apple --removable fallback)..."
mount --bind /dev "${MNT}/dev"
mount --bind /dev/pts "${MNT}/dev/pts"
mount --bind /proc "${MNT}/proc"
mount --bind /sys "${MNT}/sys"
if [ -d /sys/firmware/efi/efivars ] && mountpoint -q /sys/firmware/efi/efivars; then
    mount --bind /sys/firmware/efi/efivars "${MNT}/sys/firmware/efi/efivars"
fi
mount --bind /run "${MNT}/run"

chroot "${MNT}" env CMDLINE_EXTRA="${KERNEL_CMDLINE_EXTRA:-}" bash -s <<'CHROOT_EOF'
set -euo pipefail

# Remove live-boot packages if present so the installed system boots normally
if dpkg -s live-boot >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get purge -y live-boot live-boot-initramfs-tools live-config live-config-systemd || true
fi

# Ensure EFI GRUB and SSH/network tooling exist
if ! dpkg -s grub-efi-amd64 >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y grub-efi-amd64 efibootmgr
fi

if [ -n "${CMDLINE_EXTRA}" ] && [ -f /etc/default/grub ]; then
    python3 - "${CMDLINE_EXTRA}" <<'PYEOF'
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
    new_text = text[:m.start()] + f'GRUB_CMDLINE_LINUX_DEFAULT="{" ".join(tokens)}"' + text[m.end():]
else:
    new_text = text.rstrip() + f'\nGRUB_CMDLINE_LINUX_DEFAULT="quiet {" ".join(extra)}"\n'
with open(path, "w", encoding="utf-8") as fh:
    fh.write(new_text)
PYEOF
fi

# Standard UEFI entry (best-effort on Apple NVRAM) + --removable --no-nvram (EFI/BOOT/BOOTX64.EFI) for MacPro6,1
grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=trashcanos --recheck || true
grub-install --target=x86_64-efi --efi-directory=/boot/efi --removable --no-nvram --recheck
update-grub
update-initramfs -u -k all

# Re-enable key services on the installed system (preserving SSH/Wi-Fi remote access)
systemctl set-default graphical.target || true
systemctl enable trashcan-gpu-bind.service trashcan-ssh-ready.service seatd.service NetworkManager.service avahi-daemon.service lightdm.service cylintlyne-worker.service || true
systemctl enable ssh.service || systemctl enable sshd.service || true
if [ -f /etc/mbpfan.conf ]; then
    systemctl enable mbpfan.service || true
fi
if [ -f /etc/trashcan-os/remote.env ]; then
    systemctl enable trashcan-firstboot-wifi.service || true
fi
CHROOT_EOF

echo "[6/6] Syncing disks..."
sync

echo ""
echo "=== Install to ${TARGET} Complete ==="
echo "Remove the USB stick and reboot. Your Mac Pro will boot TrashCan OS with SSH"
echo "and mDNS (${HOSTNAME_VAL}.local) active immediately."
echo "Once booted from SSD, finish optional runtime setup remotely over SSH:"
echo "  sudo /usr/local/bin/trashcan-waydroid-setup"
echo "  sudo /usr/local/bin/trashcan-cylintlyne-setup"
echo "  sudo /usr/local/bin/trashcan-android-sdk-setup"
