FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

# Enable i386 solely for SteamCMD 32-bit runtime (Wine stays pure 64-bit amd64)
RUN dpkg --add-architecture i386 \
    && apt-get update \
    && apt-get install -y --no-install-recommends --no-install-suggests \
        ca-certificates \
        curl \
        jq \
        procps \
        lib32gcc-s1 \
        lib32stdc++6 \
        libfontconfig1 \
        libfreetype6 \
        libgnutls30t64 \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://dl.winehq.org/wine-builds/winehq.key -o /etc/apt/keyrings/winehq-archive.key \
    && echo "d965d646defe94b3dfba6d5b4406900ac6c81065428bf9d9303ad7a72ee8d1b8  /etc/apt/keyrings/winehq-archive.key" | sha256sum -c - \
    && chmod 0644 /etc/apt/keyrings/winehq-archive.key \
    && printf 'Types: deb\nURIs: https://dl.winehq.org/wine-builds/debian\nSuites: trixie\nComponents: main\nArchitectures: amd64\nSigned-By: /etc/apt/keyrings/winehq-archive.key\n' \
        > /etc/apt/sources.list.d/winehq-trixie.sources \
    && apt-get update \
    && apt-get install -y --no-install-recommends --no-install-suggests wine-stable-amd64 \
    && (cd /tmp && apt-get download wine-stable && dpkg-deb -x wine-stable_*.deb / && rm -f /tmp/wine-stable_*.deb) \
    && for b in wine wineboot wineserver regedit winecfg winepath; do \
        [ -e "/opt/wine-stable/bin/${b}" ] && ln -sf "/opt/wine-stable/bin/${b}" "/usr/local/bin/${b}"; \
    done \
    && ln -sf /opt/wine-stable/bin/wine /usr/local/bin/wine64 \
    && /usr/local/bin/wine --version | grep -q '^wine-11\.' \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Create non-root steam user (UID/GID 1000 to match default debian user on VPS)
RUN useradd -m -s /bin/bash steam \
    && mkdir -p /opt/steamcmd /data \
    && chown -R steam:steam /opt/steamcmd /data

# Install SteamCMD directly from Valve
USER steam
WORKDIR /opt/steamcmd
RUN curl -sqL "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz" | tar zxvf -

COPY --chown=steam:steam entrypoint.sh /opt/entrypoint.sh
COPY --chown=steam:steam healthcheck.sh /opt/healthcheck.sh
RUN chmod +x /opt/entrypoint.sh /opt/healthcheck.sh

ENV WINEARCH=win64 \
    WINEPREFIX=/data/wineprefix \
    WINEDEBUG=-all \
    WINEFSYNC=1 \
    WINEDLLOVERRIDES="mscoree,mshtml=" \
    SERVER_NAME="Bellwright Coop" \
    PLATFORM_MODE=Steam \
    MAX_PLAYERS=8 \
    GAME_PORT=7777 \
    QUERY_PORT=27015 \
    PING_PORT=27016 \
    SERVER_FPS_CAP=60 \
    PAUSE_WHEN_EMPTY=true \
    UPDATE_ON_START=true \
    VALIDATE_ON_UPDATE=false \
    STRIP_PDB_SYMBOLS=false \
    UE_PERF_THREADS=true \
    UE_WORKER_THREADS=4 \
    UE_LOG_CMDS="LogSteamSocketsAPI Off, LogNet Warning" \
    SUPPRESS_STEAMSOCKETS_ADAPTER_SPAM=true \
    UE_INI_OVERRIDES="" \
    MAX_HEARTBEAT_AGE_MS=30000 \
    EXTRA_ARGS=""

WORKDIR /data
VOLUME ["/data"]

HEALTHCHECK --interval=300s --timeout=10s --start-period=300s --retries=3 \
    CMD ["/opt/healthcheck.sh"]

ENTRYPOINT ["/opt/entrypoint.sh"]
