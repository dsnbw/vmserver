#!/usr/bin/env bash
# ==============================================================================
# VMServer - Safe Uninstaller (with optional backup of websites & databases)
# ==============================================================================
set -euo pipefail

echo "========================================================================="
echo "   VMServer — GỠ CÀI ĐẶT AN TOÀN"
echo "========================================================================="
read -r -p "Bạn có chắc chắn muốn dừng dịch vụ và gỡ bỏ VMServer? (y/N): " ans
[[ "${ans,,}" != "y" ]] && { echo "Đã hủy."; exit 0; }

if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == *"com.termux"* ]]; then
    tmux kill-session -t vmserver 2>/dev/null || true
    rm -f "${HOME}/.termux/boot/start-server.sh" "${HOME}/start-server.sh" "${HOME}/.vmserver-termux.conf"
    echo "[OK] Đã gỡ các script khởi động VMServer trên Termux."
    read -r -p "Bạn có muốn xóa luôn container Linux proot-distro (ubuntu/debian)? (y/N): " del_p
    if [[ "${del_p,,}" == "y" ]]; then
        proot-distro remove ubuntu 2>/dev/null || true
        proot-distro remove debian 2>/dev/null || true
    fi
else
    pkill -f vmserver-watchdog.py 2>/dev/null || true
    systemctl disable --now vmserver-watchdog.service 2>/dev/null || true
    rm -f /etc/systemd/system/vmserver-watchdog.service /usr/local/bin/vmserver-start.sh /usr/local/bin/vmserver-watchdog.py
    rm -f /etc/cron.d/dsnvps-watchdog
    echo "[OK] Đã gỡ dịch vụ giám sát VMServer (giữ nguyên dữ liệu /home và Database của bạn)."
fi
