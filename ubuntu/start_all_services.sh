#!/bin/bash
# ==============================================================================
# VMServer - Master 24/7 Service Orchestrator (/usr/local/bin/vmserver-start.sh)
# Launches & supervises LEMP, SSH, ADB, Cloudflare Tunnel, NAS, Dashboard & Watchdog
# ==============================================================================
set -u

[[ -f /etc/vmserver/vmserver.conf ]] && . /etc/vmserver/vmserver.conf
[[ -f /etc/dsnvps/menu/inc/dsnvps-common.sh ]] && . /etc/dsnvps/menu/inc/dsnvps-common.sh

export ANDROID_SERIAL="${ADB_SERIAL:-127.0.0.1:5555}"
LOG_DIR="/var/log/vmserver"
mkdir -p "$LOG_DIR" /run/mysqld /run/php /var/run/sshd 2>/dev/null || true

echo "[$(date '+%F %T')] [VMServer] Đang khởi động toàn bộ dịch vụ máy chủ..."

# 1. Core Stack (SSH, Nginx, PHP-FPM, MariaDB, Cron)
dsnvps_svc start ssh     || service ssh start     >/dev/null 2>&1 || true
dsnvps_svc start mariadb || service mariadb start >/dev/null 2>&1 || true
dsnvps_svc start php     || true
dsnvps_svc start nginx   || service nginx start   >/dev/null 2>&1 || true
dsnvps_svc start cron    || service cron start    >/dev/null 2>&1 || true

# 2. Local ADB connect for Android battery/thermal telemetry
if command -v adb >/dev/null 2>&1; then
    adb connect "$ANDROID_SERIAL" >/dev/null 2>&1 || true
fi

# 3. Cloudflare Zero Trust Tunnel (HTTP/2 + Metrics Readiness Probe for Self-Healing)
CF_METRICS_ADDR="${CF_METRICS_ADDR:-127.0.0.1:20241}"
if [[ -x /usr/local/bin/cloudflared && -f /etc/dsnvps/cloudflare-tunnel.conf ]]; then
    . /etc/dsnvps/cloudflare-tunnel.conf 2>/dev/null || true
    if [[ -n "${TUNNEL_TOKEN:-}" ]]; then
        pkill -9 -f "cloudflared tunnel run" 2>/dev/null || true
        sleep 1
        nohup /usr/local/bin/cloudflared tunnel run --protocol http2 --metrics "$CF_METRICS_ADDR" --token "$TUNNEL_TOKEN" </dev/null >/var/log/cloudflared.log 2>&1 &
        echo "[$(date '+%F %T')] [VMServer] Cloudflare Tunnel started (HTTP/2, metrics=${CF_METRICS_ADDR})."
    fi
fi

# 4. NAS Services (FileBrowser Web NAS + Samba LAN)
if [[ -x /etc/dsnvps/autostart_nas.sh ]]; then
    bash /etc/dsnvps/autostart_nas.sh || true
fi

# 5. Run custom user hooks if present (/etc/vmserver/startup.d/*.sh)
if [[ -d /etc/vmserver/startup.d ]]; then
    for hook in /etc/vmserver/startup.d/*.sh; do
        [[ -x "$hook" ]] && (nohup bash "$hook" </dev/null >>"${LOG_DIR}/hooks.log" 2>&1 &)
    done
fi

# 6. Start 24/7 Self-Healing Python Watchdog loop
pkill -f '/usr/local/bin/vmserver-watchdog.py' 2>/dev/null || true
echo "[$(date '+%F %T')] [VMServer] Khởi động 24/7 Self-Healing Watchdog..."
while true; do
    python3 -u /usr/local/bin/vmserver-watchdog.py
    echo "[$(date '+%F %T')] [VMServer] Watchdog exited, restarting in 5s..."
    sleep 5
done
