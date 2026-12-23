#!/usr/bin/env bash
set -euo pipefail

# Provision the Cylintlyne 99 LAN Render Worker (SD-Turbo ONNX + FFmpeg)
# on TrashCan OS (port 7861 by default).

WORKER_DIR="/opt/cylintlyne-worker"
SOURCE_DIR=""
WORKER_HOST="0.0.0.0"
WORKER_PORT="7861"
TARGET_USER="${SUDO_USER:-trashcan}"
SKIP_PIP="false"

usage() {
    cat <<'EOF'
Usage: sudo bash scripts/setup-cylintlyne-worker.sh [OPTIONS]

Options:
  --source <dir>     Optional directory containing worker_node.py, sd_turbo_onnx.py, and/or models/sd-turbo-onnx
  --port <port>      Listen port (default: 7861)
  --host <addr>      Bind address (default: 0.0.0.0)
  --user <username>  Owner user for /opt/cylintlyne-worker (default: SUDO_USER or trashcan)
  --skip-pip         Skip pip install (useful offline when venv already exists)
  -h, --help         Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --source) SOURCE_DIR="$2"; shift 2 ;;
        --port) WORKER_PORT="$2"; shift 2 ;;
        --host) WORKER_HOST="$2"; shift 2 ;;
        --user) TARGET_USER="$2"; shift 2 ;;
        --skip-pip) SKIP_PIP="true"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root (sudo bash scripts/setup-cylintlyne-worker.sh ...)" >&2
    exit 1
fi

echo "=== Setting up Cylintlyne 99 LAN Render Worker ==="
echo "Install dir : ${WORKER_DIR}"
echo "Bind addr   : ${WORKER_HOST}:${WORKER_PORT}"

# Ensure ffmpeg and python3-venv exist
if ! command -v ffmpeg >/dev/null 2>&1 || ! python3 -m venv --help >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ffmpeg python3-venv python3-pip
fi

mkdir -p "${WORKER_DIR}/backend" "${WORKER_DIR}/models" /etc/trashcan-os

# Copy worker payload if --source was supplied
if [ -n "${SOURCE_DIR}" ]; then
    if [ ! -d "${SOURCE_DIR}" ]; then
        echo "Source directory not found: ${SOURCE_DIR}" >&2
        exit 1
    fi
    echo "[info] Copying Cylintlyne 99 worker files from ${SOURCE_DIR}..."
    if [ -f "${SOURCE_DIR}/worker_node.py" ]; then
        cp -a "${SOURCE_DIR}/worker_node.py" "${WORKER_DIR}/worker_node.py"
    fi
    if [ -f "${SOURCE_DIR}/backend/sd_turbo_onnx.py" ]; then
        cp -a "${SOURCE_DIR}/backend/sd_turbo_onnx.py" "${WORKER_DIR}/backend/sd_turbo_onnx.py"
    elif [ -f "${SOURCE_DIR}/sd_turbo_onnx.py" ]; then
        cp -a "${SOURCE_DIR}/sd_turbo_onnx.py" "${WORKER_DIR}/backend/sd_turbo_onnx.py"
        cp -a "${SOURCE_DIR}/sd_turbo_onnx.py" "${WORKER_DIR}/sd_turbo_onnx.py"
    fi
    if [ -d "${SOURCE_DIR}/models/sd-turbo-onnx" ]; then
        cp -a "${SOURCE_DIR}/models/sd-turbo-onnx" "${WORKER_DIR}/models/"
    elif [ -d "${SOURCE_DIR}/sd-turbo-onnx" ]; then
        cp -a "${SOURCE_DIR}/sd-turbo-onnx" "${WORKER_DIR}/models/"
    fi
    if [ -f "${SOURCE_DIR}/requirements.txt" ]; then
        cp -a "${SOURCE_DIR}/requirements.txt" "${WORKER_DIR}/requirements.txt"
    fi
fi

# Create isolated Python venv with native Linux x86_64 wheels
if [ ! -d "${WORKER_DIR}/venv" ]; then
    python3 -m venv "${WORKER_DIR}/venv"
fi

if [ "${SKIP_PIP}" != "true" ]; then
    echo "[info] Installing Linux x86_64 Python dependencies into ${WORKER_DIR}/venv..."
    "${WORKER_DIR}/venv/bin/pip" install --upgrade pip
    "${WORKER_DIR}/venv/bin/pip" install \
        flask \
        numpy \
        pillow \
        onnxruntime \
        scipy \
        requests
    if [ -f "${WORKER_DIR}/requirements.txt" ]; then
        "${WORKER_DIR}/venv/bin/pip" install -r "${WORKER_DIR}/requirements.txt" || true
    fi
fi

# Write environment configuration for cylintlyne-worker.service
cat > /etc/trashcan-os/cylintlyne-worker.env <<EOF
WORKER_HOST=${WORKER_HOST}
WORKER_PORT=${WORKER_PORT}
EOF
chmod 0644 /etc/trashcan-os/cylintlyne-worker.env

if id -u "${TARGET_USER}" >/dev/null 2>&1; then
    chown -R "${TARGET_USER}:${TARGET_USER}" "${WORKER_DIR}"
fi

systemctl daemon-reload
systemctl enable cylintlyne-worker.service

if [ -f "${WORKER_DIR}/worker_node.py" ]; then
    systemctl restart cylintlyne-worker.service
    sleep 1
    systemctl status cylintlyne-worker.service --no-pager -l | head -n 15 || true
    echo ""
    echo "Cylintlyne 99 worker is active at: http://$(hostname).local:${WORKER_PORT}"
else
    cat <<EOF

=== Cylintlyne 99 Worker Runtime Ready (Waiting for Worker Files) ===
FFmpeg and the Python ONNX Runtime venv are installed at ${WORKER_DIR}.
cylintlyne-worker.service is enabled and will start automatically once you copy:
  - worker_node.py            -> ${WORKER_DIR}/worker_node.py
  - backend/sd_turbo_onnx.py  -> ${WORKER_DIR}/backend/sd_turbo_onnx.py
  - models/sd-turbo-onnx/     -> ${WORKER_DIR}/models/sd-turbo-onnx/

From Windows, you can upload the downloaded Google Drive worker folder in one command:
  .\remote\sync-cylintlyne-worker.ps1 -WorkerDir "<path-to-downloaded-worker-folder>"

Then point Cylintlyne 99 Video Lab (on your iMac) to:
  http://$(hostname).local:${WORKER_PORT}
EOF
fi
