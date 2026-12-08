#!/usr/bin/env bash
set -euo pipefail

# Safely restore a Bellwright backup archive (stops container, saves safety snapshot, restores, restarts)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"

SAVED_DIR="${PROJECT_DIR}/data/server/Bellwright/Saved"
BACKUP_DIR="${PROJECT_DIR}/backups"

AUTO_CONFIRM=false
ARCHIVE_PATH=""

for arg in "$@"; do
    case "${arg}" in
        -y|--yes)
            AUTO_CONFIRM=true
            ;;
        -h|--help)
            echo "Usage: $0 [-y|--yes] [backup-archive.tar.gz]"
            echo "  Without an archive argument, lists available backups interactively."
            exit 0
            ;;
        *)
            ARCHIVE_PATH="${arg}"
            ;;
    esac
done

# Interactive selection if no archive was passed
if [[ -z "${ARCHIVE_PATH}" ]]; then
    mapfile -t BACKUPS < <(ls -1t "${BACKUP_DIR}"/bellwright-save-*.tar.gz 2>/dev/null || true)
    if (( ${#BACKUPS[@]} == 0 )); then
        echo "[restore] No backups found in ${BACKUP_DIR}." >&2
        exit 1
    fi

    echo "Available backups (newest first):"
    for i in "${!BACKUPS[@]}"; do
        SIZE="$(du -h "${BACKUPS[$i]}" | cut -f1)"
        printf "  [%d] %s (%s)\n" "$((i + 1))" "$(basename "${BACKUPS[$i]}")" "${SIZE}"
    done

    read -rp "Select backup number to restore [1-${#BACKUPS[@]}]: " CHOICE
    if ! [[ "${CHOICE}" =~ ^[0-9]+$ ]] || (( CHOICE < 1 || CHOICE > ${#BACKUPS[@]} )); then
        echo "[restore] Invalid selection." >&2
        exit 1
    fi
    ARCHIVE_PATH="${BACKUPS[$((CHOICE - 1))]}"
fi

if [[ ! -f "${ARCHIVE_PATH}" ]]; then
    echo "[restore] Archive not found: ${ARCHIVE_PATH}" >&2
    exit 1
fi

# Verify archive integrity and expected structure (avoid SIGPIPE with pipefail + grep -q)
ARCHIVE_LIST="$(tar -tzf "${ARCHIVE_PATH}")"
if ! grep -qE "^(\./)?SaveGames/" <<< "${ARCHIVE_LIST}"; then
    echo "[restore] ERROR: Archive does not contain SaveGames/: ${ARCHIVE_PATH}" >&2
    exit 1
fi

echo "[restore] Target archive : ${ARCHIVE_PATH}"
echo "[restore] Target folder  : ${SAVED_DIR}"

if [[ "${AUTO_CONFIRM}" != "true" ]]; then
    read -rp "This will stop the server and overwrite current saves. Continue? [y/N] " CONFIRM
    if [[ ! "${CONFIRM}" =~ ^[yYoO]$ ]]; then
        echo "[restore] Aborted."
        exit 0
    fi
fi

cd "${PROJECT_DIR}"

echo "[restore] Stopping Bellwright container..."
docker compose down

# Safety snapshot of current saves before overwriting
if [[ -d "${SAVED_DIR}/SaveGames" ]]; then
    mkdir -p "${BACKUP_DIR}"
    SAFETY_ARCHIVE="${BACKUP_DIR}/pre-restore-$(date +%Y-%m-%d_%H-%M-%S).tar.gz"
    tar -czf "${SAFETY_ARCHIVE}" \
        -C "${SAVED_DIR}" \
        --exclude="Config/CrashReportClient" \
        SaveGames Config 2>/dev/null || true
    echo "[restore] Safety snapshot created: ${SAFETY_ARCHIVE}"
fi

# Clean current SaveGames to avoid mixing old and new .sav files, then extract
mkdir -p "${SAVED_DIR}"
rm -rf "${SAVED_DIR}/SaveGames"
tar -xzf "${ARCHIVE_PATH}" -C "${SAVED_DIR}"
echo "[restore] Backup extracted successfully."

echo "[restore] Starting Bellwright container..."
docker compose up -d
echo "[restore] Done! Check logs with: docker compose logs -f"
