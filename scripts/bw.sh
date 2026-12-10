#!/usr/bin/env bash
set -euo pipefail

# Unified management CLI for Bellwright Dedicated Server
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
GAME_LOG="${PROJECT_DIR}/data/server/Bellwright/Saved/Logs/Bellwright.log"

usage() {
    cat << 'EOF'
Bellwright Server CLI

Usage: bw <command> [args...]

Commands:
  admin <subcmd> [args...]   Live server admin (status, settings, set, save, broadcast, countdown, shutdown)
  backup                     Create an immediate backup (7-day rolling retention)
  restore [archive]          Restore a backup (interactive if no archive given)
  restart                    Save world (best-effort) and restart the server container
  start                      Start the server container
  stop                       Save world (best-effort) and stop the server container
  logs [docker|raw]          Follow game logs filtered (or 'raw' unfiltered / 'docker' container logs)
  help                       Show this help message

Examples:
  bw admin status
  bw admin settings
  bw admin set <key> <value>
  bw backup
  bw restore
  bw restart
  bw logs
EOF
}

CMD="${1:-}"
shift || true

case "${CMD}" in
    admin)
        exec "${SCRIPT_DIR}/admin.sh" "$@"
        ;;
    backup)
        exec "${SCRIPT_DIR}/backup.sh" "$@"
        ;;
    restore)
        exec "${SCRIPT_DIR}/restore.sh" "$@"
        ;;
    start)
        cd "${PROJECT_DIR}"
        docker compose up -d
        ;;
    stop)
        echo "[bw] Saving world before stopping (if reachable)..."
        "${SCRIPT_DIR}/admin.sh" save >/dev/null 2>&1 || true
        cd "${PROJECT_DIR}"
        docker compose down
        ;;
    restart)
        echo "[bw] Saving world before restarting (if reachable)..."
        "${SCRIPT_DIR}/admin.sh" save >/dev/null 2>&1 || true
        cd "${PROJECT_DIR}"
        docker compose restart
        ;;
    logs)
        if [[ "${1:-}" == "docker" ]]; then
            cd "${PROJECT_DIR}"
            docker compose logs -f --tail=100
        elif [[ "${1:-}" == "raw" ]]; then
            if [[ ! -f "${GAME_LOG}" ]]; then
                echo "[bw] Game log not found yet: ${GAME_LOG}" >&2
                exit 1
            fi
            tail -n 50 -f "${GAME_LOG}"
        else
            if [[ ! -f "${GAME_LOG}" ]]; then
                echo "[bw] Game log not found yet: ${GAME_LOG}" >&2
                exit 1
            fi
            tail -n 200 -f "${GAME_LOG}" | grep --line-buffered -v 'GetAdaptersAddresses'
        fi
        ;;
    help|-h|--help|"")
        usage
        ;;
    *)
        echo "[bw] Unknown command: ${CMD}" >&2
        echo "" >&2
        usage
        exit 1
        ;;
esac
