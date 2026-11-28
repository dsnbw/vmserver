#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# VMServer - Automated Android / Termux Provisioning Layer
# Turns any Android 7–16+ phone or tablet (ARM64 / ARMv7 / x86_64) into a
# hardened, self-healing 24/7 Linux Home & Web Server with maximum automation.
# ==============================================================================
set -Euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

DISTRO="${VMSERVER_DISTRO:-ubuntu}"
PROFILE="${VMSERVER_PROFILE:-standard}"
TERMUX_SSH_PORT="${VMSERVER_TERMUX_SSH_PORT:-2402}"
UBUNTU_SSH_PORT="${VMSERVER_UBUNTU_SSH_PORT:-2022}"
HTTP_PORT="${VMSERVER_HTTP_PORT:-8080}"
NAS_PORT="${VMSERVER_NAS_PORT:-8085}"
SMB_PORT="${VMSERVER_SMB_PORT:-4445}"
ENABLE_POSTGRES="${VMSERVER_ENABLE_POSTGRES:-0}"
AUTO_MODE="${VMSERVER_AUTO:-0}"
CF_TOKEN="${VMSERVER_CF_TOKEN:-}"

C_RESET=$'\033[0m'
C_GREEN=$'\033[1;32m'
C_YELLOW=$'\033[1;33m'
C_CYAN=$'\033[1;36m'
C_RED=$'\033[1;31m'

log()  { echo -e "${C_CYAN}[VMServer-Termux]${C_RESET} $*"; }
ok()   { echo -e "${C_GREEN}[OK]${C_RESET} $*"; }
warn() { echo -e "${C_YELLOW}[WARN]${C_RESET} $*"; }

# 1. Detect Hardware & Android Environment
ANDROID_VER="$(getprop ro.build.version.release 2>/dev/null || echo 'Unknown')"
DEV_MODEL="$(getprop ro.product.brand 2>/dev/null || true) $(getprop ro.product.model 2>/dev/null || uname -m)"
CPU_ABI="$(getprop ro.product.cpu.abi 2>/dev/null || uname -m)"
RAM_MB="$(awk '/MemTotal/ {printf "%.0f", $2/1024}' /proc/meminfo 2>/dev/null || echo 2048)"
CORES="$(nproc 2>/dev/null || echo 4)"

echo -e "${C_CYAN}=========================================================================${C_RESET}"
echo -e "${C_YELLOW}   VMServer — Mobile-to-Server Automated Setup (Android / Termux)${C_RESET}"
echo -e "${C_CYAN}=========================================================================${C_RESET}"
log "Thiết bị : ${DEV_MODEL} | Android ${ANDROID_VER} | ABI: ${CPU_ABI}"
log "Phần cứng: ${RAM_MB}MB RAM | ${CORES} CPU Cores | Profile: ${PROFILE}"

# Auto-select Debian fallback on 32-bit ARMv7 if Ubuntu rootfs is heavy/unsupported
if [[ "$CPU_ABI" == armeabi* && "$DISTRO" == "ubuntu" ]]; then
    warn "Thiết bị 32-bit (${CPU_ABI}) -> tự động chuyển sang Debian (nhẹ và tương thích ARMv7 tốt hơn)."
    DISTRO="debian"
fi

# Auto-downgrade profile on <= 2GB RAM devices unless user forced full
if ((RAM_MB <= 2200)) && [[ "$PROFILE" == "full" ]]; then
    warn "Thiết bị có ${RAM_MB}MB RAM -> tự động tối ưu về chế độ 'standard' để tránh Android OOM."
    PROFILE="standard"
fi

# 2. Acquire Wake-Lock & Request Storage Access
log "[1/6] Kích hoạt CPU Wake-Lock & cấu hình Termux..."
termux-wake-lock 2>/dev/null || true
if [[ ! -d "${HOME}/storage/shared" && "$AUTO_MODE" == "0" ]]; then
    termux-setup-storage 2>/dev/null || true
fi

# 3. Update Termux repositories & install base packages cleanly
log "[2/6] Cập nhật Termux & cài đặt các gói nền (proot-distro, openssh, tmux, android-tools)..."
export DEBIAN_FRONTEND=noninteractive
pkg update -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" || true
pkg install -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" \
    proot-distro openssh tmux curl wget git tar openssl-tool termux-api android-tools psmisc procps || \
pkg install -y proot-distro openssh tmux curl wget git tar openssl-tool psmisc procps

ok "Các gói Termux lõi đã sẵn sàng."

# 4. Harden & Configure Termux OpenSSH (non-root high port + random strong password!)
log "[3/6] Cấu hình & bảo mật OpenSSH trên Termux (Cổng ${TERMUX_SSH_PORT})..."
mkdir -p "${HOME}/.ssh"
chmod 700 "${HOME}/.ssh"

TERMUX_PASS=""
if [[ ! -f "${HOME}/.vmserver-credentials.txt" ]]; then
    TERMUX_PASS="$(openssl rand -base64 14 | tr -dc 'A-Za-z0-9' | head -c 16)"
    printf '%s\n%s\n' "$TERMUX_PASS" "$TERMUX_PASS" | passwd >/dev/null 2>&1 || true
fi

SSHD_CONF="${PREFIX}/etc/ssh/sshd_config"
if [[ -f "$SSHD_CONF" ]]; then
    cp -a "$SSHD_CONF" "${SSHD_CONF}.bak.vmserver" 2>/dev/null || true
    sed -i -E '/^(Port|PermitEmptyPasswords|MaxAuthTries|LoginGraceTime|ClientAliveInterval|ClientAliveCountMax|X11Forwarding)/d' "$SSHD_CONF"
    cat >> "$SSHD_CONF" <<SSHCFG

# VMServer Hardened Termux SSH Config
Port ${TERMUX_SSH_PORT}
PermitEmptyPasswords no
MaxAuthTries 4
LoginGraceTime 30
ClientAliveInterval 300
ClientAliveCountMax 2
X11Forwarding no
SSHCFG
fi

pkill -x sshd 2>/dev/null || true
sshd -p "$TERMUX_SSH_PORT" 2>/dev/null || sshd 2>/dev/null || true
ok "Termux SSH đang lắng nghe trên cổng ${TERMUX_SSH_PORT}."

# 5. Install Linux Distro via proot-distro
log "[4/6] Kiểm tra và cài đặt hệ điều hành Linux PRoot (${DISTRO})..."
if ! proot-distro list 2>/dev/null | grep -qE "${DISTRO}.*installed"; then
    proot-distro install "$DISTRO"
fi
ok "Linux PRoot (${DISTRO}) đã sẵn sàng."

# Save Termux-side VMServer config
cat > "${HOME}/.vmserver-termux.conf" <<TCONF
VMSERVER_DISTRO="${DISTRO}"
VMSERVER_PROFILE="${PROFILE}"
VMSERVER_TERMUX_SSH_PORT="${TERMUX_SSH_PORT}"
VMSERVER_UBUNTU_SSH_PORT="${UBUNTU_SSH_PORT}"
VMSERVER_HTTP_PORT="${HTTP_PORT}"
VMSERVER_NAS_PORT="${NAS_PORT}"
VMSERVER_SMB_PORT="${SMB_PORT}"
VMSERVER_ENABLE_POSTGRES="${ENABLE_POSTGRES}"
TCONF
chmod 600 "${HOME}/.vmserver-termux.conf"

# 6. Install Termux:Boot auto-start, PostgreSQL runner & ~/.bashrc shortcuts
log "[5/6] Thiết lập tự động khởi động 24/7 (Termux:Boot & tmux)..."
mkdir -p "${HOME}/.termux/boot"
cp -af "${SCRIPT_DIR}/boot-start-server.sh" "${HOME}/.termux/boot/start-server.sh"
cp -af "${SCRIPT_DIR}/boot-start-server.sh" "${HOME}/start-server.sh"
chmod +x "${HOME}/.termux/boot/start-server.sh" "${HOME}/start-server.sh"
cp -af "${SCRIPT_DIR}/start-pg-daemon.sh" "${PREFIX}/bin/vmserver-pg-daemon.sh"
chmod +x "${PREFIX}/bin/vmserver-pg-daemon.sh"

# Add convenient shell aliases cleanly (idempotent)
if ! grep -q "# VMSERVER-ALIASES" "${HOME}/.bashrc" 2>/dev/null; then
    cat >> "${HOME}/.bashrc" <<BASHRC

# VMSERVER-ALIASES
export PATH="/data/data/com.termux/files/usr/bin:\$PATH"
export ANDROID_SERIAL="127.0.0.1:5555"
alias server="proot-distro login ${DISTRO}"
alias ubuntu="proot-distro login ${DISTRO}"
alias dsnvps="proot-distro login ${DISTRO} -- bash /usr/bin/dsnvps"
alias d="proot-distro login ${DISTRO} -- bash /usr/bin/dsnvps"
alias vmstatus="proot-distro login ${DISTRO} -- bash /usr/bin/dsnvps status"
alias vmdoctor="proot-distro login ${DISTRO} -- bash /usr/bin/dsnvps doctor"
echo -e "\033[1;36m[VMServer]\033[0m Lenh nhanh: \033[1;33mdsnvps\033[0m (Menu) | \033[1;33mserver\033[0m (Linux Shell) | \033[1;33mvmstatus\033[0m | \033[1;33mvmdoctor\033[0m"
BASHRC
fi

# Stage VMServer source into PRoot /opt/vmserver-src and invoke Ubuntu provisioner!
log "[6/6] Chạy trình cài đặt & cấu hình máy chủ tự động bên trong ${DISTRO}..."
PROOT_ROOT="${PREFIX}/var/lib/proot-distro/installed-rootfs/${DISTRO}"
if [[ ! -d "$PROOT_ROOT" ]]; then
    PROOT_ROOT="${PREFIX}/var/lib/proot-distro/containers/${DISTRO}/rootfs"
fi

mkdir -p "${PROOT_ROOT}/opt/vmserver-src"
cp -a "${ROOT_DIR}/." "${PROOT_ROOT}/opt/vmserver-src/"

proot-distro login "$DISTRO" -- env \
    VMSERVER_PROFILE="$PROFILE" \
    VMSERVER_HTTP_PORT="$HTTP_PORT" \
    VMSERVER_TERMUX_SSH_PORT="$TERMUX_SSH_PORT" \
    VMSERVER_UBUNTU_SSH_PORT="$UBUNTU_SSH_PORT" \
    VMSERVER_NAS_PORT="$NAS_PORT" \
    VMSERVER_SMB_PORT="$SMB_PORT" \
    VMSERVER_ENABLE_POSTGRES="$ENABLE_POSTGRES" \
    VMSERVER_AUTO="$AUTO_MODE" \
    VMSERVER_CF_TOKEN="$CF_TOKEN" \
    bash /opt/vmserver-src/ubuntu/provision.sh

# Launch 24/7 background tmux server!
bash "${HOME}/start-server.sh"

# Save summary credentials securely
if [[ -n "$TERMUX_PASS" ]]; then
    cat > "${HOME}/.vmserver-credentials.txt" <<CREDS
=========================================================================
  VMServer - THÔNG TIN TRUY CẬP MÁY CHỦ (CHỈ LƯU CỤC BỘ - chmod 600)
=========================================================================
  Termux SSH  : ssh $(whoami)@<LAN_IP> -p ${TERMUX_SSH_PORT}
  Termux Pass : ${TERMUX_PASS}
  Ubuntu SSH  : ssh root@<LAN_IP> -p ${UBUNTU_SSH_PORT}
  Web Dash    : http://<LAN_IP>:${HTTP_PORT}
  Web NAS     : http://<LAN_IP>:${NAS_PORT}
  Chi tiết DB & Dashboard: xem /root/vmserver-credentials.txt trong Linux
=========================================================================
CREDS
    chmod 600 "${HOME}/.vmserver-credentials.txt"
    cat "${HOME}/.vmserver-credentials.txt"
fi

if [[ "$ANDROID_VER" =~ ^[0-9]+$ ]] && ((ANDROID_VER >= 12)); then
    warn "Phát hiện Android ${ANDROID_VER} (>= 12): Nhớ chạy script scripts/adb-prepare-phone để tắt Phantom Process Killer giúp server chạy bền bỉ 24/7!"
fi
ok "CÀI ĐẶT VMSERVER TRÊN THIẾT BỊ DI ĐỘNG HOÀN TẤT 100%!"
