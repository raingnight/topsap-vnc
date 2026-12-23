# TopSAP (天融信 SSL VPN) GUI in Docker, login via VNC (supports SMS 2FA).
# The vendor client is downloaded from Topsec's official site at build time
# and verified against a pinned SHA256; it is not redistributed in this repo.

FROM debian:bookworm-slim AS package

ARG TARGETARCH
# Optional overrides, e.g. a mirror or a newer client version.
# If you override the URL, also set the matching SHA256 (empty = skip check).
ARG TOPSAP_DEB_URL=""
ARG TOPSAP_DEB_SHA256=""
# Optional apt mirror host, e.g. mirrors.aliyun.com (faster in mainland China).
ARG APT_MIRROR=""

RUN if [ -n "$APT_MIRROR" ]; then sed -i "s|deb.debian.org|$APT_MIRROR|g" /etc/apt/sources.list.d/debian.sources; fi \
 && apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*

# Optional: drop a manually downloaded client package at packages/topsap.deb
# and it will be used instead of downloading (useful if the official site
# is unreachable from your build network).
COPY packages/ /tmp/packages/

RUN set -eu; \
    arch="${TARGETARCH:-$(dpkg --print-architecture)}"; \
    case "$arch" in \
      amd64) \
        url="https://app.topsec.com.cn/linux/general/x86_64/deb/TopSAP-3.6.3.33.2.22375_amd64.deb"; \
        sha="29007133ddcae0804d484fa10d57dce06b6dbae7d9dece2d6f20ddb96e5bc233" ;; \
      arm64) \
        url="https://app.topsec.com.cn/linux/general/aarch64/TopSAP-3.6.3.33.2.22375_arm64.deb"; \
        sha="9f54a94cc70c5a21b6581b909dcabcd741384112539125e5329965ec632ac87f" ;; \
      *) echo "Unsupported architecture: $arch" >&2; exit 1 ;; \
    esac; \
    if [ -f /tmp/packages/topsap.deb ]; then \
        echo "Using local packages/topsap.deb"; \
        cp /tmp/packages/topsap.deb /tmp/topsap.deb; \
        sha="$TOPSAP_DEB_SHA256"; \
    else \
        if [ -n "$TOPSAP_DEB_URL" ]; then url="$TOPSAP_DEB_URL"; sha="$TOPSAP_DEB_SHA256"; fi; \
        echo "Downloading $url"; \
        curl -fL --retry 5 --retry-delay 3 -o /tmp/topsap.deb "$url"; \
    fi; \
    if [ -n "$sha" ]; then echo "$sha  /tmp/topsap.deb" | sha256sum -c -; \
    else echo "WARNING: SHA256 check skipped" >&2; fi; \
    mkdir -p /payload /tmp/extract; \
    dpkg-deb -x /tmp/topsap.deb /tmp/extract; \
    cp -a /tmp/extract/opt/apps/cn.com.topvpn /payload/; \
    chmod 0755 /payload/cn.com.topvpn/files/sv_websrv \
               /payload/cn.com.topvpn/files/ele/TopSAP; \
    rm -rf /tmp/topsap.deb /tmp/extract

FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    DISPLAY=:1 \
    VNC_GEOMETRY=1280x800 \
    VPN_MTU=1300

ARG APT_MIRROR=""

# Runtime libraries for the Electron GUI (proven set), TigerVNC + a tiny
# window manager, Chinese fonts, and Dante for the SOCKS5 proxy.
RUN if [ -n "$APT_MIRROR" ]; then sed -i "s|deb.debian.org|$APT_MIRROR|g" /etc/apt/sources.list.d/debian.sources; fi \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      iproute2 iptables dante-server \
      tigervnc-standalone-server tigervnc-tools flwm \
      fonts-wqy-microhei \
      libasound2 libatk-bridge2.0-0 libatk1.0-0 libatspi2.0-0 \
      libcairo2 libcups2 libdbus-1-3 libdrm2 libexpat1 libfontconfig1 \
      libgbm1 libglib2.0-0 libgtk-3-0 libnspr4 libnss3 \
      libpango-1.0-0 libpangocairo-1.0-0 libudev1 \
      libx11-xcb1 libxcomposite1 libxcursor1 libxdamage1 libxfixes3 \
      libxi6 libxkbcommon0 libxrandr2 libxrender1 libxshmfence1 \
      libxss1 libxtst6 libusb-1.0-0 libuuid1 \
 && rm -rf /var/lib/apt/lists/*

COPY --from=package /payload/ /opt/apps/
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY xstartup /usr/local/bin/xstartup
COPY sudo /usr/local/bin/sudo
COPY danted.conf /etc/danted.conf
RUN chmod 0755 /usr/local/bin/entrypoint.sh /usr/local/bin/xstartup /usr/local/bin/sudo \
 && mkdir -p /opt/sslvpn/config /root/.vnc

# 5901 = VNC desktop (login GUI), 1080 = SOCKS5 (available after VPN login)
EXPOSE 5901 1080

# Healthy = VNC desktop is up. It does not mean the VPN is logged in.
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s --retries=3 \
  CMD bash -c '</dev/tcp/127.0.0.1/5901'

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
