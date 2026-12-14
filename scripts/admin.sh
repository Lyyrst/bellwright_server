#!/usr/bin/env bash
set -euo pipefail

# CLI client for Bellwright Dedicated Server local Admin TCP JSON API (127.0.0.1:$MIST_ADMIN_PORT)
# Runs inside the container via `docker exec` so the admin port never needs to be exposed publicly.

CONTAINER_NAME="${CONTAINER_NAME:-bellwright-server}"

usage() {
    cat << 'EOF'
Usage: ./scripts/admin.sh <command> [args...]

Commands:
  status                        Show server status (players, uptime, RAM, tick, world_ready)
  settings                      List all live game settings (keys, current values, options/ranges)
  set <key> <value>             Change a game setting live and save the world
  save                          Force an immediate world save (saveworld)
  broadcast <message>           Broadcast a message to all players in-game
  countdown <seconds> [msg]     Start a shutdown/event countdown
  countdown-cancel              Cancel an active countdown
  shutdown                      Gracefully save and shut down the server
  raw <cmd> [json_args]         Send a raw admin command (e.g. raw status '{}')
EOF
}

send_admin_cmd() {
    local req_json="$1"

    docker exec -i "${CONTAINER_NAME}" bash -s -- "${req_json}" << 'INCONTAINER'
set -euo pipefail
REQ_JSON="$1"

if [[ -z "${MIST_ADMIN_PORT:-}" || -z "${MIST_ADMIN_SECRET:-}" ]]; then
    echo '{"error":"MIST_ADMIN_PORT or MIST_ADMIN_SECRET is not set in .env"}' >&2
    exit 1
fi

LOCK_FILE="/tmp/mist_admin.lock"
exec 4>"${LOCK_FILE}" 2>/dev/null || true
trap 'exec 3>&- 3<&- 4>&- 2>/dev/null || true' EXIT
flock -w 8 4 2>/dev/null || true

exec 3<>/dev/tcp/127.0.0.1/"${MIST_ADMIN_PORT}"
printf '{"secret":"%s"}\n' "${MIST_ADMIN_SECRET}" >&3

if ! IFS= read -r -t 5 HELLO <&3; then
    echo '{"error":"handshake_timeout"}' >&2
    exec 3>&-
    exit 1
fi

printf '%s\n' "${REQ_JSON}" >&3

# Read lines until we get the response matching id=1 (skipping any async events)
while IFS= read -r -t 10 LINE <&3; do
    if [[ "${LINE}" == *'"id":1'* || "${LINE}" == *'"id": 1'* ]]; then
        printf '%s\n' "${LINE}"
        exec 3>&-
        exit 0
    fi
done

echo '{"error":"response_timeout"}' >&2
exec 3>&-
exit 1
INCONTAINER
}

pretty_print() {
    if command -v jq >/dev/null 2>&1; then
        jq .
    elif command -v python3 >/dev/null 2>&1; then
        python3 -m json.tool
    else
        cat
    fi
}

json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    printf '%s' "${s}"
}

CMD="${1:-}"
shift || true

case "${CMD}" in
    status)
        send_admin_cmd '{"id":1,"cmd":"status","args":{}}' | pretty_print
        ;;
    settings)
        RESP="$(send_admin_cmd '{"id":1,"cmd":"settings_get","args":{}}')"
        if command -v python3 >/dev/null 2>&1; then
            python3 -c '
import json, sys
data = json.load(sys.stdin)
if "error" in data:
    print(json.dumps(data, indent=2, ensure_ascii=False))
    sys.exit(1)
settings = data.get("result", {}).get("settings", [])
if not settings:
    print(json.dumps(data, indent=2, ensure_ascii=False))
    sys.exit(0)
for s in settings:
    key = s.get("name") or s.get("key") or s.get("id") or "?"
    val = s.get("value")
    label = s.get("label", "")
    kind = s.get("kind", "")
    extra = ""
    if s.get("options"):
        opts = s["options"]
        extra = f" | options: {opts}"
    elif "min" in s or "max" in s:
        smin, smax = s.get("min"), s.get("max")
        extra = f" | range: [{smin} .. {smax}]"
    print(f"{key:<35} = {str(val):<12} ({label or kind}{extra})")
' <<< "${RESP}"
        else
            printf '%s\n' "${RESP}" | pretty_print
        fi
        ;;
    set)
        if (( $# < 2 )); then
            echo "Usage: $0 set <key> <value>" >&2
            exit 1
        fi
        KEY="$1"
        VAL="$2"
        # Format value as JSON number/bool if applicable, otherwise JSON string
        if [[ "${VAL}" =~ ^-?[0-9]+([.][0-9]+)?$ || "${VAL}" == "true" || "${VAL}" == "false" ]]; then
            JSON_VAL="${VAL}"
        else
            JSON_VAL="\"$(json_escape "${VAL}")\""
        fi
        ESCAPED_KEY="$(json_escape "${KEY}")"
        RESP="$(send_admin_cmd "{\"id\":1,\"cmd\":\"settings_set\",\"args\":{\"${ESCAPED_KEY}\":${JSON_VAL}}}")"
        printf '%s\n' "${RESP}" | pretty_print
        if [[ "${RESP}" != *'"error"'* ]]; then
            echo "[admin] Saving world so the new setting persists..."
            send_admin_cmd '{"id":1,"cmd":"saveworld","args":{}}' | pretty_print
        fi
        ;;
    save)
        send_admin_cmd '{"id":1,"cmd":"saveworld","args":{}}' | pretty_print
        ;;
    broadcast)
        if (( $# < 1 )); then
            echo "Usage: $0 broadcast <message>" >&2
            exit 1
        fi
        MSG="$(json_escape "$*")"
        send_admin_cmd "{\"id\":1,\"cmd\":\"broadcast\",\"args\":{\"message\":\"${MSG}\"}}" | pretty_print
        ;;
    countdown)
        if (( $# < 1 )); then
            echo "Usage: $0 countdown <seconds> [message]" >&2
            exit 1
        fi
        SECS="$1"
        shift
        MSG="$(json_escape "${*:-Server restarting soon}")"
        send_admin_cmd "{\"id\":1,\"cmd\":\"countdown\",\"args\":{\"seconds\":${SECS},\"message\":\"${MSG}\"}}" | pretty_print
        ;;
    countdown-cancel)
        send_admin_cmd '{"id":1,"cmd":"countdown_cancel","args":{}}' | pretty_print
        ;;
    shutdown)
        send_admin_cmd '{"id":1,"cmd":"shutdown","args":{"save":true}}' | pretty_print
        ;;
    raw)
        if (( $# < 1 )); then
            echo "Usage: $0 raw <cmd> [json_args]" >&2
            exit 1
        fi
        RAW_CMD="$(json_escape "$1")"
        RAW_ARGS="${2:-{}}"
        send_admin_cmd "{\"id\":1,\"cmd\":\"${RAW_CMD}\",\"args\":${RAW_ARGS}}" | pretty_print
        ;;
    -h|--help|"")
        usage
        ;;
    *)
        echo "Unknown command: ${CMD}" >&2
        usage
        exit 1
        ;;
esac
