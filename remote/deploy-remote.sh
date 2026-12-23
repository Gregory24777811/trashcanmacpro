#!/usr/bin/env bash
set -euo pipefail

HOST_NAME="trashcanos.local"
TARGET_USER="trashcan"
PROFILE="macpro61-d700"
ARM_TRANSLATOR="libndk"
SKIP_WAYDROID_INIT=""

usage() {
    cat <<'EOF'
Usage: bash remote/deploy-remote.sh [OPTIONS]

Options:
  --host <host>            Hostname or IP (default: trashcanos.local)
  --user <user>            SSH user (default: trashcan)
  --profile <name>         macpro61-d700 (default) or generic-x86_64
  --arm-translator <name>  libndk (default) or libhoudini
  --skip-waydroid-init     Skip downloading Android image during install
  -h, --help               Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --host) HOST_NAME="$2"; shift 2 ;;
        --user) TARGET_USER="$2"; shift 2 ;;
        --profile) PROFILE="$2"; shift 2 ;;
        --arm-translator) ARM_TRANSLATOR="$2"; shift 2 ;;
        --skip-waydroid-init) SKIP_WAYDROID_INIT="--skip-waydroid-init"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TARGET="${TARGET_USER}@${HOST_NAME}"

echo "=== Deploying TrashCan OS to ${TARGET} ==="
tar -czf - \
    --exclude='iso/work' \
    --exclude='iso/out' \
    --exclude='logs' \
    --exclude='__pycache__' \
    -C "${REPO_ROOT}" . | \
    ssh "${TARGET}" "set -e; rm -rf /tmp/trashcan-os && mkdir -p /tmp/trashcan-os && tar -xzf - -C /tmp/trashcan-os"

ssh -t "${TARGET}" "sudo bash /tmp/trashcan-os/scripts/install.sh --profile '${PROFILE}' --user '${TARGET_USER}' --arm-translator '${ARM_TRANSLATOR}' ${SKIP_WAYDROID_INIT} && /usr/local/bin/trashcan-diag"
