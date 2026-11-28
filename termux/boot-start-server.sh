#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# VMServer - Termux:Boot 24/7 Auto-Start Script (~/.termux/boot/start-server.sh)
# Automatically starts Wake-Lock, SSHD, ADB keepalive, and Linux PRoot Server
# ==============================================================================
export PATH="/data/data/com.termux/files/usr/bin:${PATH}"
export TMPDIR="/data/data/com.termux/files/usr/tmp"

CONF_FILE="${HOME}/.vmserver-termux.conf"
[[ -f "$CONF_FILE" ]] && . "$CONF_FILE"

DISTRO="${VMSERVER_DISTRO:-ubuntu}"
TERMUX_SSH_PORT="${VMSERVER_TERMUX_SSH_PORT:-2402}"
ENABLE_POSTGRES="${VMSERVER_ENABLE_POSTGRES:-0}"

# 1. Acquire Android CPU Wake-Lock so server stays awake with screen off
termux-wake-lock 2>/dev/null || true

# 2. Start Termux OpenSSH daemon (high port for unrooted Android)
if ! pgrep -x sshd >/dev/null 2>&1; then
    sshd -p "$TERMUX_SSH_PORT" 2>/dev/null || sshd 2>/dev/null || true
fi

# 3. Attempt local ADB keepalive (optional telemetry if Wireless/TCP ADB enabled)
if command -v adb >/dev/null 2>&1; then
    (
        sleep 5
        adb connect 127.0.0.1:5555 >/dev/null 2>&1 || true
    ) &
fi

# 4. Launch Linux Server 24/7 inside persistent tmux session
if command -v tmux >/dev/null 2>&1 && command -v proot-distro >/dev/null 2>&1; then
    if ! tmux has-session -t vmserver 2>/dev/null; then
        tmux new-session -d -s vmserver \
            "proot-distro login ${DISTRO} -- bash /usr/local/bin/vmserver-start.sh"
        if [[ "$ENABLE_POSTGRES" == "1" && -x "${PREFIX:-/data/data/com.termux/files/usr}/bin/vmserver-pg-daemon.sh" ]]; then
            tmux new-window -t vmserver -n postgres \
                "bash ${PREFIX:-/data/data/com.termux/files/usr}/bin/vmserver-pg-daemon.sh"
        fi
    fi
fi
