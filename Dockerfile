FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

# Enable i386 for steamcmd & 32-bit Wine dependencies
RUN dpkg --add-architecture i386 \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        lib32gcc-s1 \
        lib32stdc++6 \
        wine \
        wine64 \
        wine32:i386 \
        xvfb \
        xauth \
        procps \
    && rm -rf /var/lib/apt/lists/*

# Create non-root steam user (UID/GID 1000 to match default debian user on VPS)
RUN useradd -m -s /bin/bash steam \
    && mkdir -p /opt/steamcmd /data \
    && chown -R steam:steam /opt/steamcmd /data

# Install SteamCMD directly from Valve
USER steam
WORKDIR /opt/steamcmd
RUN curl -sqL "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz" | tar zxvf -

COPY --chown=steam:steam entrypoint.sh /opt/entrypoint.sh
RUN chmod +x /opt/entrypoint.sh

ENV WINEARCH=win64 \
    WINEPREFIX=/data/wineprefix \
    WINEDEBUG=-all \
    SERVER_NAME="Bellwright Coop" \
    GAME_PORT=7777 \
    QUERY_PORT=27015 \
    PING_PORT=27016 \
    SERVER_FPS_CAP=60 \
    UPDATE_ON_START=true \
    EXTRA_ARGS=""

WORKDIR /data
VOLUME ["/data"]

ENTRYPOINT ["/opt/entrypoint.sh"]
