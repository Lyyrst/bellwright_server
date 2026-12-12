#!/usr/bin/env bash
set -euo pipefail

# Nightly maintenance: in-game save -> clean stop -> cold backup -> restart
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"

echo "[nightly] === Starting nightly maintenance ($(date '+%Y-%m-%d %H:%M:%S %Z')) ==="

cd "${PROJECT_DIR}"

# Always ensure the server is brought back up even if backup.sh fails
ensure_started() {
    echo "[nightly] Starting server container..."
    docker compose up -d
    echo "[nightly] === Nightly maintenance finished ($(date '+%Y-%m-%d %H:%M:%S %Z')) ==="
}
trap ensure_started EXIT

if docker inspect -f '{{.State.Running}}' bellwright-server 2>/dev/null | grep -qx 'true'; then
    echo "[nightly] Broadcasting restart notice..."
    "${SCRIPT_DIR}/admin.sh" broadcast "Maintenance quotidienne : sauvegarde et redemarrage dans 10 secondes..." >/dev/null 2>&1 || true
    sleep 10

    echo "[nightly] Saving world via admin API..."
    "${SCRIPT_DIR}/admin.sh" save >/dev/null 2>&1 || true
    sleep 2

    echo "[nightly] Stopping server cleanly for cold backup..."
    docker compose stop
else
    echo "[nightly] Container not running, proceeding directly to backup."
fi

echo "[nightly] Running backup script..."
"${SCRIPT_DIR}/backup.sh"
