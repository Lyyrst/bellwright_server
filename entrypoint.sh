#!/usr/bin/env bash
set -euo pipefail

SERVER_DIR="/data/server"
STEAM_APP_ID="4664430"

is_true() {
    case "${1:-}" in
        1|true|TRUE|True|yes|YES|Yes|on|ON|On) return 0 ;;
        *) return 1 ;;
    esac
}

mkdir -p "${SERVER_DIR}" "${WINEPREFIX}"

# Startup diagnostics (CPU AVX2 & Wine sync mode)
WINE_VER="$(wine --version 2>/dev/null || echo unknown)"
WINE_SYNC_MODE="WINEFSYNC=${WINEFSYNC:-0}"
if [[ -c /dev/ntsync && -r /dev/ntsync && -w /dev/ntsync ]]; then
    WINE_SYNC_MODE="ntsync (/dev/ntsync active)"
fi
if [[ -r /proc/cpuinfo ]]; then
    CPU_FLAGS="$(awk -F: '/^flags[[:space:]]*:/ { print $2; exit }' /proc/cpuinfo 2>/dev/null || true)"
    if [[ -n "${CPU_FLAGS}" && " ${CPU_FLAGS} " != *" avx2 "* ]]; then
        echo "[bellwright] WARNING: Host CPU flags are missing AVX2; UE5 requires x86-64-v3." >&2
    fi
fi
echo "[bellwright] Runtime: ${WINE_VER} | Sync: ${WINE_SYNC_MODE} | vCores: $(nproc 2>/dev/null || echo '?')"

# 1. Download or update Bellwright Dedicated Server (Win64 depot)
SHIPPING_EXE="${SERVER_DIR}/Bellwright/Binaries/Win64/BellwrightServer-Win64-Shipping.exe"
FALLBACK_EXE="${SERVER_DIR}/Bellwright/Binaries/Win64/BellwrightServer.exe"

FRESH_INSTALL=false
if [[ ! -f "${SHIPPING_EXE}" && ! -f "${FALLBACK_EXE}" ]]; then
    FRESH_INSTALL=true
fi

if is_true "${UPDATE_ON_START:-true}" || [[ "${FRESH_INSTALL}" == "true" ]]; then
    STEAM_UPDATE_ARGS=(
        +@sSteamCmdForcePlatformType windows
        +force_install_dir "${SERVER_DIR}"
        +login anonymous
        +app_update "${STEAM_APP_ID}"
    )
    if [[ "${FRESH_INSTALL}" == "true" ]] || is_true "${VALIDATE_ON_UPDATE:-false}"; then
        STEAM_UPDATE_ARGS+=(validate)
        echo "[bellwright] Updating/validating App ID ${STEAM_APP_ID} via SteamCMD..."
    else
        echo "[bellwright] Checking/updating App ID ${STEAM_APP_ID} via SteamCMD (fast, no validate)..."
    fi
    STEAM_UPDATE_ARGS+=(+quit)

    if ! /opt/steamcmd/steamcmd.sh "${STEAM_UPDATE_ARGS[@]}"; then
        if [[ "${FRESH_INSTALL}" == "true" ]]; then
            echo "[bellwright] ERROR: Initial SteamCMD download failed." >&2
            exit 1
        fi
        echo "[bellwright] WARNING: SteamCMD update failed; continuing with existing installation." >&2
    fi
fi

# Optional: reclaim ~2.2 GiB by stripping .pdb debug symbols
if is_true "${STRIP_PDB_SYMBOLS:-false}" && [[ -d "${SERVER_DIR}/Bellwright" ]]; then
    find "${SERVER_DIR}/Bellwright" -type f -name '*.pdb' -delete 2>/dev/null || true
    echo "[bellwright] Stripped .pdb debug symbols (STRIP_PDB_SYMBOLS=true)."
fi

# 2. Locate server binary
if [[ -f "${SHIPPING_EXE}" ]]; then
    SERVER_EXE="${SHIPPING_EXE}"
elif [[ -f "${FALLBACK_EXE}" ]]; then
    SERVER_EXE="${FALLBACK_EXE}"
else
    echo "[bellwright] ERROR: Could not find BellwrightServer executable under ${SERVER_DIR}" >&2
    find "${SERVER_DIR}" -maxdepth 4 -iname "*.exe" >&2 || true
    exit 1
fi

# 3. Ensure steam_appid.txt exists next to the binary (1812450 = Bellwright)
BIN_DIR="$(dirname "${SERVER_EXE}")"
if [[ ! -f "${BIN_DIR}/steam_appid.txt" ]]; then
    echo "1812450" > "${BIN_DIR}/steam_appid.txt"
fi

# 4. Initialize (or cleanly upgrade) 64-bit Wine prefix without Xvfb
WINE_MAJOR="${WINE_VER%%.*}"
WINE_MARKER="${WINEPREFIX}/.wine-version"
PREV_WINE_MAJOR=""
if [[ -r "${WINE_MARKER}" ]]; then
    PREV_WINE_MAJOR="$(cat "${WINE_MARKER}" 2>/dev/null || true)"
fi

if [[ -f "${WINEPREFIX}/system.reg" && "${PREV_WINE_MAJOR}" != "${WINE_MAJOR}" ]]; then
    echo "[bellwright] Wine version changed (${PREV_WINE_MAJOR:-legacy} -> ${WINE_MAJOR}); recreating clean Wine prefix at ${WINEPREFIX}..."
    rm -rf "${WINEPREFIX:?}"/* "${WINEPREFIX:?}"/.[!.]* 2>/dev/null || true
fi

if [[ ! -f "${WINEPREFIX}/system.reg" ]]; then
    echo "[bellwright] Initializing 64-bit Wine prefix..."
    wineboot --init
    wineserver -w || true
    printf '%s\n' "${WINE_MAJOR}" > "${WINE_MARKER}"
fi

# Disable Wine crash dialog so crashes exit cleanly for Docker restart instead of hanging
if ! grep -q '"ShowCrashDialog"=dword:00000000' "${WINEPREFIX}/user.reg" 2>/dev/null; then
    echo "[bellwright] Disabling Wine crash dialog (ShowCrashDialog=0)..."
    wine reg add 'HKCU\Software\Wine\WineDbg' /v ShowCrashDialog /t REG_DWORD /d 0 /f >/dev/null || true
    wineserver -w || true
fi

# 5. Build UE5 launch arguments
PLATFORM_MODE="${PLATFORM_MODE:-Steam}"
MAX_PLAYERS="${MAX_PLAYERS:-8}"
ARGS=(
    "Karvenia_08?listen?MaxSessionPlayers=${MAX_PLAYERS}"
    "-PlatformMode=${PLATFORM_MODE}"
    "-ServerName=${SERVER_NAME}"
    "-Port=${GAME_PORT}"
    "-QueryPort=${QUERY_PORT}"
    "-PingPort=${PING_PORT}"
    "-ServerFpsCap=${SERVER_FPS_CAP}"
    "-nullrhi"
    "-unattended"
    "-log"
)

if [[ "${PLATFORM_MODE,,}" == "steam" ]]; then
    ARGS+=(
        "-SteamServer=1"
        "-SteamGSGameDir=Bellwright"
        "-SteamGSProductName=Bellwright"
        "-SteamGSGameDesc=Bellwright"
    )
fi

if ! is_true "${PAUSE_WHEN_EMPTY:-true}"; then
    ARGS+=("-NoPauseWhenEmpty")
fi

if is_true "${UE_PERF_THREADS:-true}"; then
    ARGS+=(
        "-useperfthreads"
        "-NoAsyncLoadingThread"
        "-UseMultithreadForDS"
    )
fi

if [[ -n "${UE_WORKER_THREADS:-}" ]]; then
    ARGS+=("-NumberOfWorkerThreadsServer=${UE_WORKER_THREADS}")
fi

if [[ -n "${UE_LOG_CMDS:-}" ]]; then
    ARGS+=("-LogCmds=${UE_LOG_CMDS}")
    while IFS= read -r raw_log_cmd; do
        log_entry="${raw_log_cmd//$'\r'/}"
        log_entry="${log_entry#"${log_entry%%[![:space:]]*}"}"
        log_entry="${log_entry%"${log_entry##*[![:space:]]}"}"
        [[ -n "${log_entry}" ]] || continue
        if [[ "${log_entry}" =~ ^([A-Za-z0-9_]+)[[:space:]]+([A-Za-z]+)$ ]]; then
            ARGS+=("-ini:Engine:[Core.Log]:${BASH_REMATCH[1]}=${BASH_REMATCH[2]}")
        fi
    done < <(printf '%s\n' "${UE_LOG_CMDS}" | tr ',;' '\n')
fi

if [[ -n "${UE_INI_OVERRIDES:-}" ]]; then
    while IFS= read -r raw_ini; do
        entry="${raw_ini//$'\r'/}"
        entry="${entry#"${entry%%[![:space:]]*}"}"
        entry="${entry%"${entry##*[![:space:]]}"}"
        [[ -n "${entry}" ]] || continue
        entry="${entry#-ini:}"
        ARGS+=("-ini:${entry}")
    done < <(printf '%s\n' "${UE_INI_OVERRIDES}" | tr ';' '\n')
fi

if [[ -n "${EXTRA_ARGS:-}" ]]; then
    # shellcheck disable=SC2206
    ARGS+=(${EXTRA_ARGS})
fi

echo "[bellwright] Starting server: ${SERVER_EXE}"
echo "[bellwright] Name='${SERVER_NAME}' Mode=${PLATFORM_MODE} MaxPlayers=${MAX_PLAYERS} FpsCap=${SERVER_FPS_CAP} PerfThreads=${UE_PERF_THREADS:-true} WorkerThreads=${UE_WORKER_THREADS:-auto}"

# 6. Graceful shutdown via local Mist Admin TCP API (fallback to SIGTERM/SIGKILL)
admin_shutdown() {
    [[ -n "${MIST_ADMIN_PORT:-}" && -n "${MIST_ADMIN_SECRET:-}" ]] || return 1
    local lock_file="/tmp/mist_admin.lock"
    exec 4>"${lock_file}" 2>/dev/null || true
    flock -w 10 4 2>/dev/null || true
    if ! exec 3<>"/dev/tcp/127.0.0.1/${MIST_ADMIN_PORT}" 2>/dev/null; then
        exec 4>&- 2>/dev/null || true
        return 1
    fi
    local auth_req
    auth_req="$(jq -nc --arg s "${MIST_ADMIN_SECRET}" '{secret: $s}')"
    printf '%s\n' "${auth_req}" >&3
    IFS= read -r -t 5 -u 3 _ || true
    printf '{"id":1,"cmd":"shutdown","args":{"save":true}}\n' >&3
    IFS= read -r -t 5 -u 3 _ || true
    exec 3>&- 3<&- 4>&- 2>/dev/null || true
}

SERVER_PID=""
shutdown() {
    echo "[bellwright] SIGTERM/SIGINT received; shutting down..."
    if [[ -n "${SERVER_PID}" ]]; then
        if admin_shutdown; then
            echo "[bellwright] Requesting graceful Mist admin shutdown (waiting up to 35s)..."
        else
            echo "[bellwright] Mist admin socket unavailable; sending SIGTERM to PID ${SERVER_PID}..." >&2
            kill -TERM "${SERVER_PID}" 2>/dev/null || true
        fi
        for _ in $(seq 1 35); do
            kill -0 "${SERVER_PID}" 2>/dev/null || break
            sleep 1
        done
        if kill -0 "${SERVER_PID}" 2>/dev/null; then
            echo "[bellwright] Server did not exit within 35s; forcing shutdown..." >&2
            kill -KILL "${SERVER_PID}" 2>/dev/null || true
            wineserver -k 2>/dev/null || true
        fi
    fi
    wineserver -w 2>/dev/null || true
    exit 0
}
trap shutdown SIGTERM SIGINT

cd "${BIN_DIR}"
SERVER_BIN="./$(basename "${SERVER_EXE}")"
if is_true "${SUPPRESS_STEAMSOCKETS_ADAPTER_SPAM:-true}"; then
    wine "${SERVER_BIN}" "${ARGS[@]}" > >(grep --line-buffered -vF 'GetAdaptersAddresses failed - Invalid data.') 2>&1 &
else
    wine "${SERVER_BIN}" "${ARGS[@]}" &
fi
SERVER_PID=$!
wait "${SERVER_PID}"
