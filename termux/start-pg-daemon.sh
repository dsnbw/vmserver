#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# VMServer - PostgreSQL PRoot Daemon Runner (uses libshmshim.so on Android)
# ==============================================================================
CONF_FILE="${HOME}/.vmserver-termux.conf"
[[ -f "$CONF_FILE" ]] && . "$CONF_FILE"
DISTRO="${VMSERVER_DISTRO:-ubuntu}"

while true; do
    echo "[$(date)] Starting PostgreSQL inside PRoot (${DISTRO}) with libshmshim..."
    proot-distro login "$DISTRO" --user postgres --no-kill-on-exit --no-sysvipc -- bash -c '
        PG_VER="$(ls -1 /usr/lib/postgresql 2>/dev/null | sort -V | tail -n1)"
        [[ -z "$PG_VER" ]] && { echo "PostgreSQL not installed"; sleep 30; exit 1; }
        PG_DATA="/var/lib/postgresql/${PG_VER}/main"
        rm -f /dev/shm/.shm_seg_* "${PG_DATA}/postmaster.pid"
        export LD_PRELOAD=/usr/local/lib/libshmshim.so
        exec "/usr/lib/postgresql/${PG_VER}/bin/postgres" -D "$PG_DATA"
    '
    echo "[$(date)] PostgreSQL exited, restarting in 5s..."
    sleep 5
done
