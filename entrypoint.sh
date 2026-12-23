#!/bin/bash
# Start order: sv_websrv (VPN backend) -> TigerVNC desktop
# -> TopSAP Electron GUI. A watcher brings up SOCKS5 once tun0 appears
# (i.e. after you finish logging in, including the SMS code, via VNC).
set -u

APP=/opt/apps/cn.com.topvpn/files
export DISPLAY=:1
export LD_LIBRARY_PATH="$APP${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

log() { echo "[topsap-vnc] $*"; }

if [ -z "${VNC_PASSWORD:-}" ]; then
    log "ERROR: VNC_PASSWORD is not set. Set it in .env (see .env.example)."
    exit 1
fi
if [ "${#VNC_PASSWORD}" -gt 8 ]; then
    log "NOTE: VNC passwords are truncated to 8 characters by the protocol."
fi
if [ ! -e /dev/net/tun ]; then
    log "WARNING: /dev/net/tun not found; VPN tunnel cannot be created."
    log "         Run with: --device /dev/net/tun --cap-add NET_ADMIN"
fi

# Vendor config files the client expects to exist and be writable.
mkdir -p /opt/sslvpn/config /tmp/TopSAP_ELE
for f in vpnclient-sysconfig resinfo-config spa_dateconfig spaconfig .sysconfig; do
    touch "/opt/sslvpn/config/$f"
done
chmod -R a+rwX /opt/sslvpn /tmp/TopSAP_ELE

cleanup() {
    log "Shutting down..."
    kill "${GUI_PID:-}" "${WATCHER_PID:-}" "${BACKEND_PID:-}" "${VNC_PID:-}" 2>/dev/null
    tigervncserver -kill :1 >/dev/null 2>&1
    exit 0
}
trap cleanup INT TERM

# --- VPN backend -------------------------------------------------------------
log "Starting sv_websrv (backend)..."
(cd "$APP" && exec ./sv_websrv) >/var/log/sv_websrv.log 2>&1 &
BACKEND_PID=$!
# Newer clients listen on a Unix socket, older ones on 127.0.0.1:7443.
backend_ready() {
    [ -S /tmp/TopSAP_ELE/topsap.sock ] && return 0
    (exec 3<>/dev/tcp/127.0.0.1/7443) 2>/dev/null
}
for _ in $(seq 1 30); do
    backend_ready && break
    kill -0 "$BACKEND_PID" 2>/dev/null || break
    sleep 0.5
done
if backend_ready; then
    log "Backend ready."
else
    log "WARNING: backend not ready yet; see /var/log/sv_websrv.log"
fi

# --- VNC desktop -------------------------------------------------------------
mkdir -p "$HOME/.vnc"
printf %s "$VNC_PASSWORD" | tigervncpasswd -f > "$HOME/.vnc/passwd"
chmod 600 "$HOME/.vnc/passwd"
rm -f /tmp/.X1-lock /tmp/.X11-unix/X1
log "Starting VNC desktop on :1 (${VNC_GEOMETRY:-1280x800})..."
# Background it: on Debian bookworm tigervncserver stays in the foreground
# monitoring the session instead of returning after startup.
tigervncserver :1 \
    -geometry "${VNC_GEOMETRY:-1280x800}" -depth 24 \
    -localhost no -passwd "$HOME/.vnc/passwd" \
    -xstartup /usr/local/bin/xstartup &
VNC_PID=$!
for _ in $(seq 1 20); do
    [ -e /tmp/.X11-unix/X1 ] && break
    sleep 0.5
done

# --- SOCKS5 watcher ----------------------------------------------------------
# Dante can only bind to tun0 once it exists; restart it if the tunnel
# drops and comes back (e.g. re-login after a disconnect).
watch_tun() {
    local socks_up=0
    while true; do
        if [ -d /sys/class/net/tun0 ]; then
            if [ "$socks_up" -eq 0 ]; then
                ip link set dev tun0 mtu "${VPN_MTU:-1300}" 2>/dev/null
                iptables -t nat -C POSTROUTING -o tun0 -j MASQUERADE 2>/dev/null \
                    || iptables -t nat -A POSTROUTING -o tun0 -j MASQUERADE 2>/dev/null
                if danted -D -f /etc/danted.conf 2>>/var/log/danted.log; then
                    log "tun0 is up. SOCKS5 proxy ready on port 1080."
                    socks_up=1
                else
                    log "danted failed to start; see /var/log/danted.log"
                    sleep 5
                fi
            fi
        elif [ "$socks_up" -eq 1 ]; then
            log "tun0 disappeared (VPN disconnected?). Stopping SOCKS5."
            pkill -x danted 2>/dev/null
            socks_up=0
        fi
        sleep 2
    done
}
watch_tun &
WATCHER_PID=$!

# --- GUI ---------------------------------------------------------------------
log "Starting TopSAP GUI. Connect a VNC client to port 5901 and log in"
log "(server address, username, password, then the SMS code)."
(cd "$APP/ele" && exec ./TopSAP \
    --no-sandbox --disable-gpu --disable-dev-shm-usage \
    --user-data-dir="$HOME/.config/topsap-profile") \
    >/var/log/topsap-gui.log 2>&1 &
GUI_PID=$!

wait "$GUI_PID"
status=$?
log "TopSAP GUI exited with status $status."
kill "${WATCHER_PID:-}" "${BACKEND_PID:-}" 2>/dev/null
tigervncserver -kill :1 >/dev/null 2>&1
exit "$status"
