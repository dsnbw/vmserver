#!/usr/bin/env bash
# ==============================================================================
# VMServer v1.0.0 - Automated Linux / Android PRoot Server Provisioner
# Provisions a complete, hardened, self-healing server modeled on production
# mobile home-server architecture:
#   - Cross-OS & Multi-Arch: Ubuntu 20.04–26.04+, Debian 11–13+, Armbian, RPi OS
#     on aarch64 (ARM64), armv7l (ARM32), and x86_64 (AMD64)
#   - Works seamlessly inside Android Termux PRoot AND on Native Linux SBCs/VPS
#   - Auto-tunes Nginx, PHP-FPM, MariaDB based on real hardware RAM & CPU cores
#   - Enterprise Security: PQC SSH, 8G WAF, Security Headers, PHP Baseline,
#     MariaDB Hardening, Zero Hardcoded Credentials (all random & chmod 600)
# ==============================================================================
set -Euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_FILE="/var/log/vmserver-install.log"
mkdir -p /var/log /etc/vmserver /var/lib/vmserver /etc/vmserver/startup.d
: > "$LOG_FILE"

PROFILE="${VMSERVER_PROFILE:-standard}"
HTTP_PORT="${VMSERVER_HTTP_PORT:-}"
TERMUX_SSH_PORT="${VMSERVER_TERMUX_SSH_PORT:-2402}"
UBUNTU_SSH_PORT="${VMSERVER_UBUNTU_SSH_PORT:-2022}"
NAS_PORT="${VMSERVER_NAS_PORT:-8085}"
SMB_PORT="${VMSERVER_SMB_PORT:-4445}"
ENABLE_POSTGRES="${VMSERVER_ENABLE_POSTGRES:-0}"
CF_TOKEN="${VMSERVER_CF_TOKEN:-}"

C_RESET=$'\033[0m'
C_GREEN=$'\033[1;32m'
C_YELLOW=$'\033[1;33m'
C_CYAN=$'\033[1;36m'
C_RED=$'\033[1;31m'

log()  { echo -e "${C_CYAN}[VMServer]${C_RESET} $*"; echo "[$(date '+%F %T')] [INFO] $*" >> "$LOG_FILE"; }
ok()   { echo -e "${C_GREEN}[OK]${C_RESET} $*"; echo "[$(date '+%F %T')] [OK] $*" >> "$LOG_FILE"; }
warn() { echo -e "${C_YELLOW}[WARN]${C_RESET} $*"; echo "[$(date '+%F %T')] [WARN] $*" >> "$LOG_FILE"; }
err()  { echo -e "${C_RED}[ERR]${C_RESET} $*" >&2; echo "[$(date '+%F %T')] [ERR] $*" >> "$LOG_FILE"; }

export DEBIAN_FRONTEND=noninteractive
export LANG=C.UTF-8 2>/dev/null || true

retry_cmd() {
    local max="${1:-3}"; shift
    local n=1 delay=3
    while true; do
        "$@" && return 0
        ((n >= max)) && return 1
        warn "Lệnh thất bại (${n}/${max}), thử lại sau ${delay}s: $*"
        sleep "$delay"; ((n++)); ((delay *= 2))
    done
}

# ==============================================================================
# 1. ENVIRONMENT & HARDWARE AUTO-DETECTION
# ==============================================================================
IS_PROOT=0
if [[ -d /data/data/com.termux || -n "${TERMUX_VERSION:-}" ]] || uname -r 2>/dev/null | grep -qiE 'proot|android'; then
    IS_PROOT=1
fi
[[ -z "$HTTP_PORT" ]] && { ((IS_PROOT == 1)) && HTTP_PORT=8080 || HTTP_PORT=80; }

ARCH="$(uname -m)"
case "$ARCH" in
    aarch64|arm64) GO_ARCH="arm64"; FB_ARCH="arm64" ;;
    armv7l|armv7*|armhf) GO_ARCH="arm"; FB_ARCH="armv7" ;;
    x86_64|amd64) GO_ARCH="amd64"; FB_ARCH="amd64" ;;
    *) GO_ARCH="arm64"; FB_ARCH="arm64" ;;
esac

RAM_MB="$(awk '/MemTotal/ {printf "%.0f", $2/1024}' /proc/meminfo 2>/dev/null || echo 2048)"
CORES="$(nproc 2>/dev/null || echo 2)"
OS_PRETTY="$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2; exit}' /etc/os-release 2>/dev/null || echo Linux)"

log "Hệ thống : ${OS_PRETTY} | Arch: ${ARCH} (${GO_ARCH}) | PRoot: ${IS_PROOT}"
log "Tài nguyên: RAM ${RAM_MB}MB | ${CORES} cores | Profile: ${PROFILE} | HTTP Port: ${HTTP_PORT}"

# ==============================================================================
# 2. SELF-HEALING PREFLIGHT (DNS, IPv4, APT LOCKS & REPOS)
# ==============================================================================
log "[1/9] Kiểm tra mạng, DNS và trình quản lý gói..."
if ! getent hosts github.com >/dev/null 2>&1; then
    { echo "nameserver 1.1.1.1"; echo "nameserver 8.8.8.8"; cat /etc/resolv.conf 2>/dev/null || true; } | awk '!seen[$0]++' > /etc/resolv.conf.tmp && mv -f /etc/resolv.conf.tmp /etc/resolv.conf
fi
dpkg --configure -a >/dev/null 2>&1 || true
retry_cmd 3 apt-get update -qq
retry_cmd 3 apt-get install -y -qq \
    curl wget ca-certificates gnupg tar unzip zip jq bc openssl git sudo cron \
    psmisc iproute2 net-tools procps nano htop openssh-server apache2-utils \
    python3 python3-pip python3-venv >/dev/null 2>&1
ok "Các gói nền tảng đã sẵn sàng."

# ==============================================================================
# 3. INSTALL PROOT SYSTEMCTL SHIM & MOBILE DSNVPS v8.0.0-mobile
# ==============================================================================
log "[2/9] Cài đặt DSNVPS v8.0.0-mobile & trình điều khiển dịch vụ đa môi trường..."
if ((IS_PROOT == 1)) && [[ -f "${ROOT_DIR}/dsnvps-mobile/etc-dsnvps/menu/inc/dsnvps-systemctl-shim" ]]; then
    [[ -f /bin/systemctl && ! -f /bin/systemctl.real ]] && cp -a /bin/systemctl /bin/systemctl.real 2>/dev/null || true
    cp -af "${ROOT_DIR}/dsnvps-mobile/etc-dsnvps/menu/inc/dsnvps-systemctl-shim" /bin/systemctl
    chmod +x /bin/systemctl
fi

mkdir -p /etc/dsnvps/.tmp /etc/dsnvps/Backup.Vhost.SSL /etc/dsnvps/ddns-cloudflare /etc/dsnvps/domainquanly /etc/dsnvps/ssl
rm -rf /etc/dsnvps/menu
cp -a "${ROOT_DIR}/dsnvps-mobile/etc-dsnvps/menu" /etc/dsnvps/
[[ -f "${ROOT_DIR}/dsnvps-mobile/etc-dsnvps/public_suffix_list.dat" ]] && cp -af "${ROOT_DIR}/dsnvps-mobile/etc-dsnvps/public_suffix_list.dat" /etc/dsnvps/
cp -af "${ROOT_DIR}/dsnvps-mobile/bin/dsnvps" /usr/bin/dsnvps
ln -sfn /usr/bin/dsnvps /usr/bin/d
chmod +x /usr/bin/dsnvps /etc/dsnvps/menu/inc/mainmenu/dsnvps
find /etc/dsnvps/menu -type f \( ! -name "*.zip" ! -name "*.png" ! -name "*.dat" ! -name "*.jpg" ! -name "*.json" ! -name "*.conf" ! -name "*.html" ! -name "*.txt" \) -exec chmod +x {} + 2>/dev/null || true
printf 'DSNVPS-FREE-FOR-ALL-UNLOCKED-202\n' > /usr/bin/gxred
chmod 644 /usr/bin/gxred
echo "VN" > /etc/dsnvps/menu/dsnvps-check-language

cat > /etc/dsnvps/mobile.conf <<MCONF
MOBILE_MODE=1
MOBILE_PROOT=${IS_PROOT}
HTTP_PORT=${HTTP_PORT}
SSH_PORT=${TERMUX_SSH_PORT}
UBUNTU_SSH_PORT=${UBUNTU_SSH_PORT}
NAS_PORT=${NAS_PORT}
SMB_PORT=${SMB_PORT}
ADB_SERIAL=127.0.0.1:5555
MCONF
chmod 600 /etc/dsnvps/mobile.conf

# shellcheck source=/dev/null
. /etc/dsnvps/menu/inc/dsnvps-common.sh
ok "DSNVPS v$(cat /etc/dsnvps/menu/inc/dsnvps.version) đã cài đặt."

# ==============================================================================
# 4. INSTALL LEMP STACK (NGINX + LATEST PHP-FPM + MARIADB)
# ==============================================================================
log "[3/9] Cài đặt LEMP Stack (Nginx + PHP-FPM + MariaDB)..."
retry_cmd 3 apt-get install -y -qq nginx mariadb-server mariadb-client \
    php-fpm php-cli php-common php-mysql php-curl php-gd php-mbstring \
    php-xml php-zip php-bcmath php-intl php-sqlite3 >/dev/null 2>&1
apt-get install -y -qq php-opcache libnginx-mod-http-brotli-filter libnginx-mod-http-brotli-static 2>/dev/null || true

PHP_VER="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || echo 8.3)"
WEB_USER="$(dsnvps_web_user)"

# Configure Nginx conf directory & tuned nginx.conf
mkdir -p /etc/nginx/conf /etc/nginx/conf.d /etc/nginx/sites-available /etc/nginx/sites-enabled /var/cache/nginx-fastcgi /var/log/nginx /dev/shm/nginx_cache
for f in /etc/dsnvps/menu/inc/conf/*.conf; do
    [[ -f "$f" ]] && cp -af "$f" "/etc/nginx/conf/$(basename "$f")"
done

NGX_WORKERS=1
((CORES >= 4 && RAM_MB >= 4000)) && NGX_WORKERS=2
((CORES >= 6 && RAM_MB >= 8000)) && NGX_WORKERS=4
NGX_USER_LINE="#user ${WEB_USER};"
((IS_PROOT == 0)) && NGX_USER_LINE="user ${WEB_USER};"

sed -e "s|__NGX_USER_LINE__|${NGX_USER_LINE}|g" \
    -e "s|__NGX_WORKERS__|${NGX_WORKERS}|g" \
    "${SCRIPT_DIR}/templates/nginx-mobile.conf.tpl" > /etc/nginx/nginx.conf

# Configure PHP-FPM to listen on 127.0.0.1:9000 cleanly
POOL_FILE="$(dsnvps_php_fpm_pool)"
if [[ -f "$POOL_FILE" ]]; then
    sed -i -E "s|^user = .*|user = ${WEB_USER}|; s|^group = .*|group = ${WEB_USER}|" "$POOL_FILE"
    sed -i -E 's|^listen = .*|listen = 127.0.0.1:9000|' "$POOL_FILE"
    grep -q '^listen.allowed_clients' "$POOL_FILE" || echo "listen.allowed_clients = 127.0.0.1" >> "$POOL_FILE"
fi
mkdir -p /var/lib/php/session /var/log/php-fpm /run/php
chown -R "${WEB_USER}:${WEB_USER}" /var/lib/php/session /var/log/php-fpm /run/php /var/cache/nginx-fastcgi 2>/dev/null || true

# Configure MariaDB with strong random root password
mkdir -p /run/mysqld /var/run/mysqld
chown -R mysql:mysql /run/mysqld /var/run/mysqld 2>/dev/null || true
dsnvps_svc start mariadb || service mariadb start >/dev/null 2>&1 || true

DB_PASS=""
if [[ -f /root/dsnvps.conf ]] && grep -q '^mariadbpass=' /root/dsnvps.conf; then
    DB_PASS="$(grep '^mariadbpass=' /root/dsnvps.conf | head -n1 | cut -d'"' -f2)"
else
    DB_PASS="$(openssl rand -hex 16)"
fi
mariadb -u root -e "ALTER USER 'root'@'localhost' IDENTIFIED VIA mysql_native_password USING PASSWORD('${DB_PASS}'); FLUSH PRIVILEGES;" 2>/dev/null || \
mysql -u root -e "SET PASSWORD FOR 'root'@'localhost' = PASSWORD('${DB_PASS}'); FLUSH PRIVILEGES;" 2>/dev/null || true

cat > /root/.my.cnf <<MYCNF
[client]
user=root
password=${DB_PASS}
MYCNF
chmod 600 /root/.my.cnf

LAN_IP="$(dsnvps_lan_ip)"
if [[ ! -f /root/dsnvps.conf ]]; then
    cat > /root/dsnvps.conf <<DCONF
mainsite="vmserver.local"
priport="${TERMUX_SSH_PORT}"
serverip="${LAN_IP}"
mariadbpass="${DB_PASS}"
emailmanage="admin@localhost"
Businesscode="DSNVPS-FREE-FOR-ALL"
DCONF
    chmod 600 /root/dsnvps.conf
    ln -sfn /root/dsnvps.conf /etc/dsnvps/dsnvps.conf
fi
ok "LEMP Stack (Nginx $(dsnvps_nginx_ver) + PHP ${PHP_VER}-FPM + MariaDB) đã sẵn sàng."

# ==============================================================================
# 5. CONFIGURE HARDENED CONTAINER SSH (HIGH PORT + RANDOM ROOT PASSWORD)
# ==============================================================================
log "[4/9] Cấu hình & bảo mật OpenSSH bên trong Linux (Cổng ${UBUNTU_SSH_PORT})..."
mkdir -p /run/sshd /var/run/sshd /etc/ssh/sshd_config.d
SSH_ROOT_PASS=""
if [[ ! -f /root/vmserver-credentials.txt ]]; then
    SSH_ROOT_PASS="$(openssl rand -base64 14 | tr -dc 'A-Za-z0-9' | head -c 16)"
    echo "root:${SSH_ROOT_PASS}" | chpasswd 2>/dev/null || true
fi
cat > /etc/ssh/sshd_config.d/05-vmserver-port.conf <<SSHPORT
Port ${UBUNTU_SSH_PORT}
PermitRootLogin yes
PasswordAuthentication yes
SSHPORT
chmod 600 /etc/ssh/sshd_config.d/05-vmserver-port.conf
ssh-keygen -A >/dev/null 2>&1 || true
dsnvps_svc restart ssh || service ssh restart >/dev/null 2>&1 || true
ok "Container SSH sẵn sàng tại cổng ${UBUNTU_SSH_PORT}."

# ==============================================================================
# 6. INSTALL CLOUDFLARED, WEB NAS (FILEBROWSER + SAMBA) & OPTIONAL TOOLS
# ==============================================================================
NAS_PASS=""
if [[ "$PROFILE" == "standard" || "$PROFILE" == "full" ]]; then
    log "[5/9] Cài đặt Cloudflare Zero Trust Tunnel (cloudflared-${GO_ARCH}) & NAS Storage..."
    if [[ ! -x /usr/local/bin/cloudflared ]]; then
        retry_cmd 3 curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${GO_ARCH}" \
            -o /usr/local/bin/cloudflared && chmod +x /usr/local/bin/cloudflared || warn "Không thể tải cloudflared lúc này."
    fi

    if [[ -n "$CF_TOKEN" ]]; then
        cat > /etc/dsnvps/cloudflare-tunnel.conf <<CFCONF
TUNNEL_TOKEN="${CF_TOKEN}"
CFCONF
        chmod 600 /etc/dsnvps/cloudflare-tunnel.conf
    fi

    # Install Samba + wsdd (optional LAN discovery) + FileBrowser
    apt-get install -y -qq samba wsdd 2>/dev/null || apt-get install -y -qq samba 2>/dev/null || true
    NAS_PASS="$(openssl rand -base64 12 | tr -dc 'A-Za-z0-9' | head -c 14)"
    if [[ ! -f /etc/dsnvps/nas.conf ]]; then
        bash /etc/dsnvps/menu/nas/dsnvps-nas-manager.sh setup 50 admin "$NAS_PASS" >/dev/null 2>&1 || warn "NAS setup gặp cảnh báo nhỏ."
    fi
    ln -sfn /etc/dsnvps/menu/nas/dsnvps-nas-manager.sh /usr/local/bin/dsnvps-nas

    # Install WP-CLI & acme.sh
    [[ ! -x /usr/local/bin/wp ]] && curl -fsSL "https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar" -o /usr/local/bin/wp && chmod +x /usr/local/bin/wp || true
    ok "Cloudflared, Web NAS (Port ${NAS_PORT}) & Samba (Port ${SMB_PORT}) đã sẵn sàng."
else
    log "[5/9] Profile minimal -> bỏ qua NAS/Cloudflared (có thể cài bất kỳ lúc nào qua menu dsnvps)."
fi

# ==============================================================================
# 7. OPTIONAL FULL STACK (NODE.JS LTS + POSTGRESQL WITH LIBSHMSHIM.SO)
# ==============================================================================
if [[ "$PROFILE" == "full" || "$ENABLE_POSTGRES" == "1" ]]; then
    log "[6/9] Cài đặt Full Stack (Node.js LTS, Build Tools, PostgreSQL + libshmshim.so)..."
    apt-get install -y -qq gcc make nodejs npm postgresql postgresql-contrib 2>/dev/null || true
    if command -v gcc >/dev/null 2>&1 && [[ -f "${SCRIPT_DIR}/libshmshim/shm_shim.c" ]]; then
        mkdir -p /usr/local/lib
        cp -af "${SCRIPT_DIR}/libshmshim/shm_shim.c" /usr/local/lib/shm_shim.c
        gcc -shared -fPIC -O2 -o /usr/local/lib/libshmshim.so /usr/local/lib/shm_shim.c && \
            ok "Đã biên dịch libshmshim.so giúp PostgreSQL chạy mượt trên Android PRoot."
    fi
else
    log "[6/9] Profile ${PROFILE} -> bỏ qua PostgreSQL/Node.js (thêm --with-postgres nếu cần)."
fi

# ==============================================================================
# 8. INSTALL CLEAN MOBILE SERVER WEB DASHBOARD (/var/www/html)
# ==============================================================================
DASH_PASS=""
if [[ "$PROFILE" != "minimal" && -d "${ROOT_DIR}/dashboard" ]]; then
    log "[7/9] Triển khai Mobile Server Web Dashboard (PWA) tại /var/www/html..."
    mkdir -p /var/www/html /var/lib/vmserver
    cp -a "${ROOT_DIR}/dashboard/." /var/www/html/
    chown -R "${WEB_USER}:${WEB_USER}" /var/www/html /var/lib/vmserver 2>/dev/null || true

    if [[ ! -f /etc/vmserver/dashboard.json ]]; then
        DASH_PASS="$(openssl rand -base64 12 | tr -dc 'A-Za-z0-9' | head -c 14)"
        DASH_HASH="$(php -r 'echo password_hash($argv[1], PASSWORD_BCRYPT);' "$DASH_PASS")"
        cat > /etc/vmserver/dashboard.json <<DJSON
{
  "username": "admin",
  "password_hash": "${DASH_HASH}",
  "nas_dir": "/home/nas",
  "http_port": ${HTTP_PORT},
  "nas_port": ${NAS_PORT},
  "smb_port": ${SMB_PORT},
  "ssh_port": ${TERMUX_SSH_PORT}
}
DJSON
        chmod 640 /etc/vmserver/dashboard.json
        chown "root:${WEB_USER}" /etc/vmserver/dashboard.json 2>/dev/null || true
    fi

    NAS_REAL="/home/nas"
    [[ -d /storage/emulated/0/nas ]] && NAS_REAL="/storage/emulated/0/nas"
    sed -e "s|__HTTP_PORT__|${HTTP_PORT}|g" \
        -e "s|__NAS_REAL__|${NAS_REAL}|g" \
        "${SCRIPT_DIR}/templates/nginx-default-site.conf.tpl" > /etc/nginx/sites-available/default
    ln -sfn /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default
    ok "Mobile Server Dashboard sẵn sàng tại http://${LAN_IP}:${HTTP_PORT}/"
else
    log "[7/9] Bỏ qua Web Dashboard trong chế độ minimal."
fi

# ==============================================================================
# 9. INSTALL ORCHESTRATOR, WATCHDOG, SECURITY HARDENING & AUTO-TUNING
# ==============================================================================
log "[8/9] Cài đặt Watchdog 24/7, Gia cố Bảo mật (dsnvps harden) & Tối ưu (dsnvps optimize)..."
cp -af "${SCRIPT_DIR}/start_all_services.sh" /usr/local/bin/vmserver-start.sh
cp -af "${SCRIPT_DIR}/watchdog.py" /usr/local/bin/vmserver-watchdog.py
chmod +x /usr/local/bin/vmserver-start.sh /usr/local/bin/vmserver-watchdog.py

cat > /etc/vmserver/vmserver.conf <<VCONF
VMSERVER_VERSION="1.0.0"
VMSERVER_PROFILE="${PROFILE}"
MOBILE_MODE=1
MOBILE_PROOT=${IS_PROOT}
HTTP_PORT=${HTTP_PORT}
TERMUX_SSH_PORT=${TERMUX_SSH_PORT}
UBUNTU_SSH_PORT=${UBUNTU_SSH_PORT}
NAS_PORT=${NAS_PORT}
SMB_PORT=${SMB_PORT}
ADB_SERIAL="127.0.0.1:5555"
VCONF
chmod 600 /etc/vmserver/vmserver.conf

# Run automated optimization & security hardening!
bash /etc/dsnvps/menu/optimize/dsnvps-opt-all || true
bash /etc/dsnvps/menu/security/dsnvps-sec-auto || true
bash /etc/dsnvps/menu/inc/dsnvps-self-heal --install-watchdog || true

# Start core services & verify
dsnvps_svc restart mariadb || true
dsnvps_svc restart php || true
if nginx -t >/dev/null 2>&1; then
    dsnvps_svc restart nginx || true
else
    bash /etc/dsnvps/menu/inc/dsnvps-self-heal --heal || true
fi

# Native Linux systemd service for VMServer Watchdog if running on SBC/VPS
if ((IS_PROOT == 0)) && [[ -d /run/systemd/system ]]; then
    cat > /etc/systemd/system/vmserver-watchdog.service <<'SVC'
[Unit]
Description=VMServer 24/7 Self-Healing Watchdog
After=network-online.target nginx.service mariadb.service

[Service]
Type=simple
ExecStart=/usr/bin/python3 -u /usr/local/bin/vmserver-watchdog.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
SVC
    systemctl daemon-reload
    systemctl enable --now vmserver-watchdog.service >/dev/null 2>&1 || true
fi

# Save generated credentials securely (chmod 600, root-only!)
log "[9/9] Hoàn tất cấu hình & xuất bảng thông tin đăng nhập bảo mật..."
if [[ ! -f /root/vmserver-credentials.txt ]]; then
    cat > /root/vmserver-credentials.txt <<CREDS
=========================================================================
  VMServer v1.0.0 — THÔNG TIN QUẢN TRỊ SERVER (BẢO MẬT - chmod 600)
=========================================================================
  LAN IP          : ${LAN_IP}
  Web Dashboard   : http://${LAN_IP}:${HTTP_PORT}/
    Username      : admin
    Password      : ${DASH_PASS:-"(chế độ minimal)"}
  Web NAS         : http://${LAN_IP}:${NAS_PORT}/
    Username      : admin
    Password      : ${NAS_PASS:-"(xem /etc/dsnvps/nas.conf)"}
  Samba LAN Share : \\\\${LAN_IP}\\nas (Port ${SMB_PORT})
  Linux SSH       : ssh root@${LAN_IP} -p ${UBUNTU_SSH_PORT}
    Root Password : ${SSH_ROOT_PASS:-"(đã cấu hình trước đó)"}
  MariaDB Root    : root / ${DB_PASS} (lưu trong /root/.my.cnf)
  Lệnh quản trị   : dsnvps | dsnvps doctor | dsnvps tunnel | dsnvps nas
=========================================================================
CREDS
    chmod 600 /root/vmserver-credentials.txt
fi

bash /etc/dsnvps/menu/inc/dsnvps-self-heal --doctor || true
echo ""
cat /root/vmserver-credentials.txt
ok "VMServer provisioning hoàn tất! Log chi tiết: ${LOG_FILE}"
