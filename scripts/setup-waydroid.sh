#!/usr/bin/env bash
set -euo pipefail

ARM_TRANSLATOR="libndk"
ANDROID_FLAVOR="GAPPS"

usage() {
    cat <<'EOF'
Usage: sudo bash scripts/setup-waydroid.sh [OPTIONS]

Options:
  --arm-translator <name>  libndk (default) or libhoudini
  --flavor <name>          GAPPS (default) or VANILLA
  -h, --help               Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --arm-translator) ARM_TRANSLATOR="$2"; shift 2 ;;
        --flavor) ANDROID_FLAVOR="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

case "${ARM_TRANSLATOR}" in
    libndk|libhoudini) ;;
    *) echo "Invalid --arm-translator '${ARM_TRANSLATOR}'. Use libndk or libhoudini." >&2; exit 1 ;;
esac

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root (sudo bash /opt/trashcan-os/scripts/setup-waydroid.sh)" >&2
    exit 1
fi

CODENAME="trixie"
if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    CODENAME="${VERSION_CODENAME:-trixie}"
fi

echo "=== Setting up Waydroid (${ANDROID_FLAVOR} + ${ARM_TRANSLATOR}) on Debian ${CODENAME} ==="

# 1. Add official Waydroid repository and install package
if ! command -v waydroid >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends curl ca-certificates
    case "${CODENAME}" in
        bookworm|trixie|sid|forky)
            curl -fsSL https://repo.waydro.id | bash -s -- -s "${CODENAME}"
            ;;
        *)
            curl -fsSL https://repo.waydro.id | bash
            ;;
    esac
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends waydroid
fi

# 2. Load Android binder kernel module
modprobe binder_linux devices=binder,hwbinder,vndbinder || \
    echo "[warn] modprobe binder_linux failed; verify kernel supports binder_linux/binderfs."

# 3. Initialize Waydroid image with Google Apps
waydroid init -s "${ANDROID_FLAVOR}" -f

# 4. Bind Waydroid to the display-connected primary FirePro D700 render node
if [ -x /usr/local/bin/trashcan-gpu-bind ]; then
    /usr/local/bin/trashcan-gpu-bind
fi

# 5. Install ARM translation layer (libndk or libhoudini) via casualsnek/waydroid_script
WS_DIR="/opt/trashcan-os/waydroid_script"
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends git python3 python3-venv lzip sqlite3
mkdir -p /opt/trashcan-os
if [ ! -d "${WS_DIR}/.git" ]; then
    git clone https://github.com/casualsnek/waydroid_script.git "${WS_DIR}"
else
    git -C "${WS_DIR}" pull --ff-only || true
fi

if [ ! -d "${WS_DIR}/venv" ]; then
    python3 -m venv "${WS_DIR}/venv"
fi
"${WS_DIR}/venv/bin/pip" install -q -r "${WS_DIR}/requirements.txt"

systemctl stop waydroid-container >/dev/null 2>&1 || true
"${WS_DIR}/venv/bin/python3" "${WS_DIR}/main.py" install "${ARM_TRANSLATOR}"

# 6. Enable & start container and set multi-window default for Desktop Mode
systemctl enable --now waydroid-container
sleep 2
waydroid prop set persist.waydroid.multi_windows true >/dev/null 2>&1 || true

cat <<EOF

=== Waydroid Setup Complete ===
Flavor         : ${ANDROID_FLAVOR}
ARM Translator : ${ARM_TRANSLATOR}
Default Mode   : multi_windows=true (Desktop Mode)

Important one-time step for Google Play Store:
  1. Launch Android once (Desktop taskbar "Android" button or Dedicated Mode).
  2. Run: trashcan-play-cert
  3. Register the printed Android ID at https://www.google.com/android/uncertified
  4. Restart Waydroid and wait a few minutes before signing in to Google Play.
EOF
