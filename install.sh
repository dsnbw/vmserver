#!/usr/bin/env bash
# ==============================================================================
# VMServer v1.0.0 - Universal Mobile-to-Server One-Line Installer
# Repository: https://github.com/dsnbw/vmserver
#
# Automatically detects your environment and provisions a complete, hardened,
# self-healing home & web server on:
#   - Android Phones & Tablets (Android 7–16+, ARM64 / ARMv7 / x86_64) via Termux
#   - Linux PRoot / Containers (Ubuntu, Debian, Alpine)
#   - Native Linux SBCs / Mini-PCs / Old Laptops / VPS (Ubuntu, Debian, Armbian, RPi OS)
#
# Usage:
#   curl -sSL https://raw.githubusercontent.com/dsnbw/vmserver/main/install.sh | bash
#   bash install.sh --auto --profile standard --http-port 8080 --ssh-port 2402
# ==============================================================================
set -Euo pipefail

REPO_TAR_URL="https://github.com/dsnbw/vmserver/archive/refs/heads/main.tar.gz"
REPO_GIT_URL="https://github.com/dsnbw/vmserver.git"

export VMSERVER_PROFILE="standard"
export VMSERVER_DISTRO="ubuntu"
export VMSERVER_HTTP_PORT=""
export VMSERVER_TERMUX_SSH_PORT="2402"
export VMSERVER_UBUNTU_SSH_PORT="2022"
export VMSERVER_NAS_PORT="8085"
export VMSERVER_SMB_PORT="4445"
export VMSERVER_ENABLE_POSTGRES="0"
export VMSERVER_AUTO="0"
export VMSERVER_CF_TOKEN=""

C_RESET=$'\033[0m'
C_GREEN=$'\033[1;32m'
C_YELLOW=$'\033[1;33m'
C_CYAN=$'\033[1;36m'
C_RED=$'\033[1;31m'

show_help() {
    cat <<'HELP'
VMServer v1.0.0 — Universal Mobile & Linux Automated Home Server Installer

Usage:
  curl -sSL https://raw.githubusercontent.com/dsnbw/vmserver/main/install.sh | bash
  bash install.sh [OPTIONS]

Options:
  -y, --auto                 Zero-touch unattended install with optimal auto-detected settings
  --profile <mode>           Install profile:
                               minimal  : LEMP (Nginx+PHP+MariaDB) + DSNVPS + Watchdog (<=2GB RAM)
                               standard : minimal + Web Dashboard + Web NAS + Samba + Cloudflared (default)
                               full     : standard + Node.js LTS + Python3 + PostgreSQL (with libshmshim)
  --distro <name>            Termux PRoot Linux distro: ubuntu (default) | debian
  --http-port <port>         HTTP port (default: 8080 on mobile PRoot, 80 on native Linux)
  --ssh-port <port>          Termux SSH port (default: 2402)
  --ubuntu-ssh-port <port>   Linux container SSH port (default: 2022)
  --nas-port <port>          Web NAS (FileBrowser) port (default: 8085)
  --smb-port <port>          Samba LAN share port (default: 4445)
  --with-postgres            Install PostgreSQL + PRoot SysV SHM shim (libshmshim.so)
  --cf-token <token>         Pre-configure Cloudflare Zero Trust Tunnel token
  -h, --help                 Show this help message
HELP
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -y|--auto) VMSERVER_AUTO="1" ;;
        --profile) VMSERVER_PROFILE="${2:-standard}"; shift ;;
        --distro) VMSERVER_DISTRO="${2:-ubuntu}"; shift ;;
        --http-port) VMSERVER_HTTP_PORT="${2:-}"; shift ;;
        --ssh-port) VMSERVER_TERMUX_SSH_PORT="${2:-2402}"; shift ;;
        --ubuntu-ssh-port) VMSERVER_UBUNTU_SSH_PORT="${2:-2022}"; shift ;;
        --nas-port) VMSERVER_NAS_PORT="${2:-8085}"; shift ;;
        --smb-port) VMSERVER_SMB_PORT="${2:-4445}"; shift ;;
        --with-postgres) VMSERVER_ENABLE_POSTGRES="1" ;;
        --cf-token) VMSERVER_CF_TOKEN="${2:-}"; shift ;;
        -h|--help) show_help; exit 0 ;;
        *) echo -e "${C_YELLOW}[WARN] Tham số không hợp lệ: $1${C_RESET}" ;;
    esac
    shift
done

[[ ! -t 0 ]] && VMSERVER_AUTO="1"
[[ "$VMSERVER_PROFILE" == "full" ]] && VMSERVER_ENABLE_POSTGRES="1"

# Detect local repo or download tarball from GitHub
SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

WORK_DIR=""
SRC_DIR=""
cleanup() { [[ -n "$WORK_DIR" ]] && rm -rf "$WORK_DIR" 2>/dev/null || true; }
trap cleanup EXIT

if [[ -n "$SCRIPT_DIR" && -f "${SCRIPT_DIR}/ubuntu/provision.sh" && -d "${SCRIPT_DIR}/dsnvps-mobile" ]]; then
    SRC_DIR="$SCRIPT_DIR"
    echo -e "${C_GREEN}[OK] Sử dụng bộ mã nguồn VMServer cục bộ: ${SRC_DIR}${C_RESET}"
else
    WORK_DIR="${TMPDIR:-/tmp}/vmserver-install.$$"
    mkdir -p "${WORK_DIR}/src"
    echo -e "${C_CYAN}[INFO] Đang tải bộ cài đặt VMServer mới nhất từ github.com/dsnbw/vmserver...${C_RESET}"
    if command -v curl >/dev/null 2>&1 && curl -fsSL "$REPO_TAR_URL" -o "${WORK_DIR}/vmserver.tar.gz"; then
        tar -xzf "${WORK_DIR}/vmserver.tar.gz" -C "${WORK_DIR}/src" --strip-components=1
        SRC_DIR="${WORK_DIR}/src"
    elif command -v git >/dev/null 2>&1 && git clone --depth 1 "$REPO_GIT_URL" "${WORK_DIR}/src"; then
        SRC_DIR="${WORK_DIR}/src"
    else
        echo -e "${C_RED}[ERR] Không thể tải mã nguồn VMServer! Vui lòng kiểm tra kết nối mạng.${C_RESET}" >&2
        exit 1
    fi
fi

# Interactive quick prompt if interactive TTY & not --auto
if [[ "$VMSERVER_AUTO" == "0" ]]; then
    echo -e "${C_CYAN}=========================================================================${C_RESET}"
    echo -e "${C_YELLOW}     VMServer v1.0.0 — CHUYỂN THIẾT BỊ THÀNH SERVER TOÀN DIỆN 24/7${C_RESET}"
    echo -e "${C_CYAN}=========================================================================${C_RESET}"
    echo "  Chọn cấu hình cài đặt:"
    echo "    1) Minimal  (<= 2GB RAM: LEMP + DSNVPS Mobile + Watchdog)"
    echo "    2) Standard (3-6GB RAM : LEMP + Dashboard + NAS + Cloudflared + DSNVPS) [Khuyên dùng]"
    echo "    3) Full     (6GB+ RAM  : Standard + Node.js LTS + Python3 + PostgreSQL)"
    read -r -p "  Lựa chọn [1-3] (Enter = 2): " p_choice || true
    case "${p_choice:-2}" in
        1) VMSERVER_PROFILE="minimal" ;;
        3) VMSERVER_PROFILE="full"; VMSERVER_ENABLE_POSTGRES="1" ;;
        *) VMSERVER_PROFILE="standard" ;;
    esac
fi

# Route to Termux (Android) OR Native Linux / PRoot!
if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == *"com.termux"* ]]; then
    [[ -z "$VMSERVER_HTTP_PORT" ]] && export VMSERVER_HTTP_PORT="8080"
    exec bash "${SRC_DIR}/termux/setup-termux.sh"
else
    if [[ "$(id -u)" != "0" ]]; then
        echo -e "${C_RED}[ERR] Trên Linux cần chạy với quyền root (sudo bash install.sh)!${C_RESET}" >&2
        exit 1
    fi
    if [[ -z "$VMSERVER_HTTP_PORT" ]]; then
        if [[ -d /data/data/com.termux ]] || uname -r 2>/dev/null | grep -qiE 'proot|android'; then
            export VMSERVER_HTTP_PORT="8080"
        else
            export VMSERVER_HTTP_PORT="80"
        fi
    fi
    exec bash "${SRC_DIR}/ubuntu/provision.sh"
fi
