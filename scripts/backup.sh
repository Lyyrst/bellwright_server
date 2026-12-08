#!/usr/bin/env bash
set -euo pipefail

# Daily rolling backup of Bellwright SaveGames & Config (keeps last 7 archives)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"

SAVED_DIR="${PROJECT_DIR}/data/server/Bellwright/Saved"
BACKUP_DIR="${PROJECT_DIR}/backups"
RETENTION_COUNT="${RETENTION_COUNT:-7}"
TIMESTAMP="$(date +%Y-%m-%d_%H-%M-%S)"
ARCHIVE_PATH="${BACKUP_DIR}/bellwright-save-${TIMESTAMP}.tar.gz"

if [[ ! -d "${SAVED_DIR}/SaveGames" ]]; then
    echo "[backup] SaveGames directory not found (${SAVED_DIR}/SaveGames), skipping." >&2
    exit 1
fi

mkdir -p "${BACKUP_DIR}"

# Archive SaveGames and Config (ignore Logs and CrashReportClient)
tar -czf "${ARCHIVE_PATH}" \
    -C "${SAVED_DIR}" \
    --exclude="Config/CrashReportClient" \
    SaveGames Config

echo "[backup] Created: ${ARCHIVE_PATH} ($(du -h "${ARCHIVE_PATH}" | cut -f1))"

# Rotate: keep only the N most recent archives
mapfile -t OLD_BACKUPS < <(ls -1t "${BACKUP_DIR}"/bellwright-save-*.tar.gz 2>/dev/null | tail -n +"$((RETENTION_COUNT + 1))")
if (( ${#OLD_BACKUPS[@]} > 0 )); then
    rm -f "${OLD_BACKUPS[@]}"
    echo "[backup] Pruned ${#OLD_BACKUPS[@]} old archive(s) (retention=${RETENTION_COUNT})."
fi
