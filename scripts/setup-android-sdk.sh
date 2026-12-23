#!/usr/bin/env bash
set -euo pipefail

# Install the Android SDK command-line tools, platform-tools, build-tools, and
# target platform so APKs can be built and installed directly on the Mac Pro.

SDK_DIR="/opt/android-sdk"
API_LEVEL="35"
BUILD_TOOLS="35.0.0"
CMDLINE_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
TARGET_USER="${SUDO_USER:-trashcan}"

usage() {
    cat <<'EOF'
Usage: sudo bash scripts/setup-android-sdk.sh [OPTIONS]

Options:
  --sdk-dir <dir>       Android SDK root (default: /opt/android-sdk)
  --api-level <num>     Android platform API level (default: 35)
  --build-tools <ver>   Android build-tools version (default: 35.0.0)
  --cmdline-url <url>   Override commandlinetools-linux zip download URL
  --user <username>     User granted ownership of SDK dir (default: SUDO_USER or trashcan)
  -h, --help            Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --sdk-dir) SDK_DIR="$2"; shift 2 ;;
        --api-level) API_LEVEL="$2"; shift 2 ;;
        --build-tools) BUILD_TOOLS="$2"; shift 2 ;;
        --cmdline-url) CMDLINE_URL="$2"; shift 2 ;;
        --user) TARGET_USER="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root (sudo bash scripts/setup-android-sdk.sh ...)" >&2
    exit 1
fi

echo "=== Setting up Android SDK Command-Line Tools ==="
echo "SDK dir     : ${SDK_DIR}"
echo "API level   : android-${API_LEVEL}"
echo "Build tools : ${BUILD_TOOLS}"

# Use default-jdk-headless (resolves to openjdk-21-jdk-headless on Debian 13 Trixie,
# where openjdk-17 is no longer in main repositories).
if ! command -v javac >/dev/null 2>&1 || ! command -v unzip >/dev/null 2>&1 || ! command -v zip >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        default-jdk-headless unzip zip curl ca-certificates
fi

mkdir -p "${SDK_DIR}/cmdline-tools"

if [ ! -x "${SDK_DIR}/cmdline-tools/latest/bin/sdkmanager" ]; then
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "${TMP_DIR}"' EXIT
    ZIP_PATH="${TMP_DIR}/commandlinetools.zip"

    echo "[info] Downloading Android commandlinetools-linux..."
    curl -fsSL "${CMDLINE_URL}" -o "${ZIP_PATH}"

    echo "[info] Extracting to ${SDK_DIR}/cmdline-tools/latest..."
    unzip -q "${ZIP_PATH}" -d "${TMP_DIR}/extracted"
    rm -rf "${SDK_DIR}/cmdline-tools/latest"
    mv "${TMP_DIR}/extracted/cmdline-tools" "${SDK_DIR}/cmdline-tools/latest"
fi

SDKMANAGER="${SDK_DIR}/cmdline-tools/latest/bin/sdkmanager"
if [ ! -x "${SDKMANAGER}" ]; then
    echo "sdkmanager binary missing at ${SDKMANAGER}" >&2
    exit 1
fi

echo "[info] Accepting Android SDK licenses and installing packages..."
yes | "${SDKMANAGER}" --sdk_root="${SDK_DIR}" --licenses >/dev/null || true
"${SDKMANAGER}" --sdk_root="${SDK_DIR}" \
    "platform-tools" \
    "platforms;android-${API_LEVEL}" \
    "build-tools;${BUILD_TOOLS}"

chmod -R a+rX "${SDK_DIR}"
if id -u "${TARGET_USER}" >/dev/null 2>&1; then
    chown -R "${TARGET_USER}:${TARGET_USER}" "${SDK_DIR}"
fi

echo ""
echo "=== Android SDK Ready ==="
echo "SDK Root : ${SDK_DIR}"
echo "Reload your shell (or run: source /etc/profile.d/trashcan-android-sdk.sh)"
echo "Build & install an APK with: trashcan-build-apk <project-dir>"
