#!/usr/bin/env bash
set -euo pipefail

SERVER_DIR="/data/server"
STEAM_APP_ID="4664430"

mkdir -p "${SERVER_DIR}" "${WINEPREFIX}"

# 1. Download or update Bellwright Dedicated Server (Win64 depot)
SHIPPING_EXE="${SERVER_DIR}/Bellwright/Binaries/Win64/BellwrightServer-Win64-Shipping.exe"
FALLBACK_EXE="${SERVER_DIR}/Bellwright/Binaries/Win64/BellwrightServer.exe"

if [[ "${UPDATE_ON_START}" == "true" ]] || [[ ! -f "${SHIPPING_EXE}" && ! -f "${FALLBACK_EXE}" ]]; then
    echo "[bellwright] Updating/downloading App ID ${STEAM_APP_ID} via SteamCMD..."
    /opt/steamcmd/steamcmd.sh \
        +@sSteamCmdForcePlatformType windows \
        +force_install_dir "${SERVER_DIR}" \
        +login anonymous \
        +app_update "${STEAM_APP_ID}" validate \
        +quit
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

# 4. Initialize Wine prefix if needed
if [[ ! -f "${WINEPREFIX}/system.reg" ]]; then
    echo "[bellwright] Initializing 64-bit Wine prefix..."
    xvfb-run --auto-servernum wineboot --init
    wineserver -w || true
fi

# 5. Silence noisy Wine SteamSockets GetAdaptersAddresses spam in Engine.ini
ENGINE_INI="${SERVER_DIR}/Bellwright/Saved/Config/WindowsServer/Engine.ini"
if [[ -f "${ENGINE_INI}" ]] && ! grep -q '^LogSteamSocketsAPI=' "${ENGINE_INI}"; then
    printf '\r\n[Core.Log]\r\nLogSteamSocketsAPI=Off\r\n' >> "${ENGINE_INI}"
fi

# 6. Build launch arguments (matching official Bellwright Server Manager)
ARGS=(
    "-log"
    "-SteamServer=1"
    "-SteamGSGameDir=Bellwright"
    "-SteamGSProductName=Bellwright"
    "-SteamGSGameDesc=Bellwright"
    "-ServerName=${SERVER_NAME}"
    "-Port=${GAME_PORT}"
    "-QueryPort=${QUERY_PORT}"
    "-PingPort=${PING_PORT}"
    "-ServerFpsCap=${SERVER_FPS_CAP}"
)

if [[ -n "${EXTRA_ARGS}" ]]; then
    # shellcheck disable=SC2206
    ARGS+=(${EXTRA_ARGS})
fi

echo "[bellwright] Starting server: ${SERVER_EXE}"
echo "[bellwright] Name='${SERVER_NAME}' GamePort=${GAME_PORT} QueryPort=${QUERY_PORT} PingPort=${PING_PORT} FpsCap=${SERVER_FPS_CAP}"

# Forward SIGTERM/SIGINT cleanly
SERVER_PID=""
shutdown() {
    echo "[bellwright] Shutting down server..."
    if [[ -n "${SERVER_PID}" ]]; then
        kill -TERM "${SERVER_PID}" 2>/dev/null || true
        wait "${SERVER_PID}" 2>/dev/null || true
    fi
    wineserver -k 2>/dev/null || true
    exit 0
}
trap shutdown SIGTERM SIGINT

cd "${SERVER_DIR}"
xvfb-run --auto-servernum wine "${SERVER_EXE}" "${ARGS[@]}" &
SERVER_PID=$!
wait "${SERVER_PID}"
