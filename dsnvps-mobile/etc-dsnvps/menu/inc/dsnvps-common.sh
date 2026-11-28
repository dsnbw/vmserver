#!/bin/bash
# ==============================================================================
# DSNVPS v8.0.0-mobile - Universal Cross-OS & Mobile PRoot Helper Library
# Supports:
#   - Mobile Devices (Android Termux + PRoot Ubuntu/Debian/Alpine, ARM64/ARMv7/x86_64)
#   - Debian/Ubuntu, RHEL/Alma/Rocky/Oracle/CentOS/Fedora/Amazon, openSUSE, Arch, Alpine
# Init Systems: systemd, OpenRC, SysVinit, PRoot/Container Direct
# ==============================================================================

[[ -f /root/dsnvps.conf ]] && . /root/dsnvps.conf 2>/dev/null || true
[[ -f /etc/dsnvps/mobile.conf ]] && . /etc/dsnvps/mobile.conf 2>/dev/null || true
[[ -f /etc/vmserver/vmserver.conf ]] && . /etc/vmserver/vmserver.conf 2>/dev/null || true

C_RESET=$'\033[0m'
C_RED=$'\033[1;31m'
C_GREEN=$'\033[1;32m'
C_YELLOW=$'\033[1;33m'
C_CYAN=$'\033[1;36m'
C_WHITE=$'\033[1;37m'
C_DIM=$'\033[2m'
C_MAGENTA=$'\033[1;35m'

DSNVPS_LOG_FILE="/var/log/dsnvps.log"

dsnvps_log() {
    local level="${1:-INFO}"; shift
    mkdir -p "$(dirname "$DSNVPS_LOG_FILE")" 2>/dev/null || true
    printf '[%s] [%s] %s\n' "$(date '+%F %T')" "$level" "$*" >> "$DSNVPS_LOG_FILE" 2>/dev/null || true
}

# ------------------------------------------------------------------------------
# Mobile / PRoot / Container Detection & Hardware Abstraction
# ------------------------------------------------------------------------------
dsnvps_is_proot() {
    if [[ "${MOBILE_PROOT:-}" == "1" || -f /etc/dsnvps/mobile.conf ]]; then
        return 0
    fi
    if [[ -n "${TERMUX_VERSION:-}" || -d /data/data/com.termux || -d /system/bin ]]; then
        return 0
    fi
    if uname -r 2>/dev/null | grep -qiE 'proot|android'; then
        return 0
    fi
    if [[ -r /proc/1/cmdline ]] && tr '\0' ' ' < /proc/1/cmdline 2>/dev/null | grep -qi 'proot'; then
        return 0
    fi
    return 1
}

dsnvps_is_mobile() {
    dsnvps_is_proot && return 0
    [[ "${MOBILE_MODE:-0}" == "1" ]] && return 0
    [[ -d /sys/class/power_supply/battery && -d /system/framework ]] && return 0
    return 1
}

dsnvps_can_bind_low_port() {
    # Unprivileged Termux/PRoot cannot bind ports < 1024 on Android kernel
    if dsnvps_is_proot; then
        # Unless explicitly configured with native root port binding
        [[ "${ALLOW_PRIVILEGED_PORTS:-0}" == "1" ]] && return 0
        return 1
    fi
    [[ "$(id -u)" == "0" ]] && return 0
    return 1
}

dsnvps_http_port() {
    if [[ -n "${HTTP_PORT:-}" ]]; then
        echo "$HTTP_PORT"
    elif dsnvps_can_bind_low_port; then
        echo "80"
    else
        echo "8080"
    fi
}

dsnvps_web_user() {
    # Prefer the actual user configured in PHP-FPM or Nginx
    local pool u=""
    pool="$(dsnvps_php_fpm_pool 2>/dev/null || true)"
    if [[ -f "$pool" ]]; then
        u="$(awk -F= '/^[[:space:]]*user[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); print $2; exit}' "$pool" 2>/dev/null || true)"
    fi
    if [[ -n "$u" ]] && id -u "$u" >/dev/null 2>&1; then
        echo "$u"
        return 0
    fi
    if id -u www-data >/dev/null 2>&1; then
        echo "www-data"
    elif id -u nginx >/dev/null 2>&1; then
        echo "nginx"
    else
        echo "root"
    fi
}

dsnvps_arch_go() {
    case "$(uname -m)" in
        aarch64|arm64) echo "arm64" ;;
        armv7l|armv7*|armhf|armv6l) echo "arm" ;;
        x86_64|amd64) echo "amd64" ;;
        i386|i686) echo "386" ;;
        *) echo "arm64" ;;
    esac
}

dsnvps_lan_ip() {
    local ip=""
    if command -v ip >/dev/null 2>&1; then
        ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}')"
        [[ -z "$ip" ]] && ip="$(ip -4 addr show scope global 2>/dev/null | awk '/inet / {split($2,a,"/"); print a[1]; exit}')"
    fi
    if [[ -z "$ip" ]] && command -v hostname >/dev/null 2>&1; then
        ip="$(hostname -I 2>/dev/null | tr ' ' '\n' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | grep -v '^127\.' | head -n1)"
    fi
    if [[ -z "$ip" ]] && command -v ifconfig >/dev/null 2>&1; then
        ip="$(ifconfig 2>/dev/null | awk '/inet / && !/127\.0\.0\.1/ {gsub(/addr:/,"",$2); print $2; exit}')"
    fi
    echo "${ip:-127.0.0.1}"
}

dsnvps_mobile_device_model() {
    local m=""
    if command -v getprop >/dev/null 2>&1; then
        local brand model
        brand="$(getprop ro.product.brand 2>/dev/null || true)"
        model="$(getprop ro.product.model 2>/dev/null || true)"
        [[ -n "$model" ]] && m="${brand:+${brand} }${model}"
    fi
    if [[ -z "$m" && -x /system/bin/getprop ]]; then
        local brand model
        brand="$(/system/bin/getprop ro.product.brand 2>/dev/null || true)"
        model="$(/system/bin/getprop ro.product.model 2>/dev/null || true)"
        [[ -n "$model" ]] && m="${brand:+${brand} }${model}"
    fi
    if [[ -z "$m" && -r /sys/firmware/devicetree/base/model ]]; then
        m="$(tr -d '\0' < /sys/firmware/devicetree/base/model 2>/dev/null || true)"
    fi
    if [[ -z "$m" && -r /sys/class/dmi/id/product_name ]]; then
        m="$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)"
    fi
    echo "${m:-Generic Device}"
}

dsnvps_mobile_android_ver() {
    local v=""
    if command -v getprop >/dev/null 2>&1; then
        v="$(getprop ro.build.version.release 2>/dev/null || true)"
    elif [[ -x /system/bin/getprop ]]; then
        v="$(/system/bin/getprop ro.build.version.release 2>/dev/null || true)"
    fi
    echo "$v"
}

# Outputs: "level|temp_c|status_str|source" (e.g., "95|29.2|Not charging (AC)|adb")
dsnvps_mobile_battery_info() {
    local lvl="" temp_c="" status_s="" src="none"
    local adb_ser="${ANDROID_SERIAL:-127.0.0.1:5555}"

    # 1. Try cached battery_state.json from battery_daemon (zero latency!)
    local st_file
    for st_file in /var/www/html/data/battery_state.json /var/lib/vmserver/battery_state.json; do
        if [[ -r "$st_file" ]] && command -v python3 >/dev/null 2>&1; then
            local parsed
            parsed="$(python3 - "$st_file" <<'PY' 2>/dev/null || true
import json, sys, time, os
p = sys.argv[1]
if time.time() - os.path.getmtime(p) > 300:
    sys.exit(0)
d = json.load(open(p))
lvl = d.get('level', d.get('percentage', ''))
temp = d.get('temperature', d.get('temp_c', ''))
st = d.get('status_text', d.get('status', ''))
if lvl != '' and lvl is not None:
    print(f"{lvl}|{temp}|{st}|daemon")
PY
)"
            if [[ -n "$parsed" ]]; then
                echo "$parsed"
                return 0
            fi
        fi
    done

    # 2. Try ADB dumpsys battery
    if command -v adb >/dev/null 2>&1; then
        local out
        out="$(timeout 3 adb -s "$adb_ser" shell dumpsys battery 2>/dev/null || true)"
        if echo "$out" | grep -q "level:"; then
            lvl="$(echo "$out" | awk '/level:/ {print $2; exit}')"
            local traw
            traw="$(echo "$out" | awk '/temperature:/ {print $2; exit}')"
            [[ "$traw" =~ ^[0-9]+$ ]] && temp_c="$(awk -v t="$traw" 'BEGIN{printf "%.1f", t/10}')"
            local st_code ac usb
            st_code="$(echo "$out" | awk '/status:/ {print $2; exit}')"
            ac="$(echo "$out" | awk '/AC powered:/ {print $3; exit}')"
            usb="$(echo "$out" | awk '/USB powered:/ {print $3; exit}')"
            case "$st_code" in
                2) status_s="Charging" ;;
                3) status_s="Discharging" ;;
                4) status_s="Not charging" ;;
                5) status_s="Full" ;;
                *) status_s="Unknown" ;;
            esac
            [[ "$ac" == "true" ]] && status_s="${status_s} (AC)"
            [[ "$usb" == "true" ]] && status_s="${status_s} (USB)"
            echo "${lvl}|${temp_c:-N/A}|${status_s}|adb"
            return 0
        fi
    fi

    # 3. Try termux-battery-status (if bound into PATH)
    local tb_bin=""
    command -v termux-battery-status >/dev/null 2>&1 && tb_bin="termux-battery-status"
    [[ -z "$tb_bin" && -x /data/data/com.termux/files/usr/bin/termux-battery-status ]] && tb_bin="/data/data/com.termux/files/usr/bin/termux-battery-status"
    if [[ -n "$tb_bin" ]] && command -v python3 >/dev/null 2>&1; then
        local jout
        jout="$(timeout 3 "$tb_bin" 2>/dev/null || true)"
        if [[ "$jout" == *"percentage"* ]]; then
            python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(f"{d.get(\"percentage\",\"\")}|{round(float(d.get(\"temperature\",0)),1)}|{d.get(\"status\",\"\")}|termux-api")' "$jout" 2>/dev/null && return 0
        fi
    fi

    # 4. Try Linux /sys/class/power_supply/battery or BAT0
    local ps_dir
    for ps_dir in /sys/class/power_supply/battery /sys/class/power_supply/BAT0 /sys/class/power_supply/BAT1; do
        if [[ -r "${ps_dir}/capacity" ]]; then
            lvl="$(cat "${ps_dir}/capacity" 2>/dev/null || true)"
            status_s="$(cat "${ps_dir}/status" 2>/dev/null || echo Unknown)"
            if [[ -r "${ps_dir}/temp" ]]; then
                local tr2; tr2="$(cat "${ps_dir}/temp" 2>/dev/null || true)"
                [[ "$tr2" =~ ^[0-9]+$ ]] && temp_c="$(awk -v t="$tr2" 'BEGIN{printf "%.1f", t/10}')"
            fi
            echo "${lvl}|${temp_c:-N/A}|${status_s}|sysfs"
            return 0
        fi
    done

    echo "N/A|N/A|N/A|none"
}

# ------------------------------------------------------------------------------
# OS & Architecture Detection
# ------------------------------------------------------------------------------
dsnvps_os_id() {
    local id="unknown"
    if [[ -r /etc/os-release ]]; then
        id="$(awk -F= '/^ID=/{gsub(/"/,"",$2); print tolower($2); exit}' /etc/os-release)"
    elif [[ -f /etc/alpine-release ]]; then
        id="alpine"
    elif [[ -f /etc/redhat-release ]]; then
        id="rhel"
    elif [[ -f /etc/debian_version ]]; then
        id="debian"
    fi
    echo "$id"
}

dsnvps_os_ver() {
    if [[ -r /etc/os-release ]]; then
        awk -F= '/^VERSION_ID=/{gsub(/"/,"",$2); print $2; exit}' /etc/os-release
    elif [[ -f /etc/alpine-release ]]; then
        cat /etc/alpine-release
    elif [[ -f /etc/debian_version ]]; then
        cat /etc/debian_version
    else
        echo "0"
    fi
}

dsnvps_os_codename() {
    if [[ -r /etc/os-release ]]; then
        awk -F= '/^VERSION_CODENAME=/{gsub(/"/,"",$2); print tolower($2); exit}' /etc/os-release
    fi
}

dsnvps_os_family() {
    local id like=""
    id="$(dsnvps_os_id)"
    [[ -r /etc/os-release ]] && like="$(awk -F= '/^ID_LIKE=/{gsub(/"/,"",$2); print tolower($2); exit}' /etc/os-release)"
    case "$id" in
        ubuntu|debian|linuxmint|pop|kali|raspbian|armbian|devuan|elementary|zorin|mx)
            echo "debian" ;;
        almalinux|rocky|rhel|ol|oracle|centos|fedora|amzn|eurolinux|cloudlinux|scientific|vzlinux)
            echo "rhel" ;;
        opensuse*|sles|sled|suse)
            echo "suse" ;;
        arch|manjaro|endeavouros|garuda|artix|cachyos)
            echo "arch" ;;
        alpine)
            echo "alpine" ;;
        *)
            if [[ "$like" == *"debian"* || "$like" == *"ubuntu"* ]]; then
                echo "debian"
            elif [[ "$like" == *"rhel"* || "$like" == *"fedora"* || "$like" == *"centos"* ]]; then
                echo "rhel"
            elif [[ "$like" == *"suse"* ]]; then
                echo "suse"
            elif [[ "$like" == *"arch"* ]]; then
                echo "arch"
            elif command -v apt-get >/dev/null 2>&1; then
                echo "debian"
            elif command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; then
                echo "rhel"
            elif command -v zypper >/dev/null 2>&1; then
                echo "suse"
            elif command -v pacman >/dev/null 2>&1; then
                echo "arch"
            elif command -v apk >/dev/null 2>&1; then
                echo "alpine"
            else
                echo "unknown"
            fi
            ;;
    esac
}

dsnvps_init_system() {
    if dsnvps_is_proot; then
        if command -v service >/dev/null 2>&1; then
            echo "proot-sysv"
        else
            echo "proot-direct"
        fi
        return 0
    fi
    if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
        echo "systemd"
    elif command -v rc-service >/dev/null 2>&1; then
        echo "openrc"
    elif command -v service >/dev/null 2>&1; then
        echo "sysv"
    else
        echo "direct"
    fi
}

dsnvps_ram_mb() {
    awk '/MemTotal/ {printf "%.0f", $2 / 1024}' /proc/meminfo 2>/dev/null || echo 1024
}

dsnvps_cpu_cores() {
    nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo 2>/dev/null || echo 1
}

# ------------------------------------------------------------------------------
# PHP / Database / Service Detection (Systemd + OpenRC + SysV + PRoot!)
# ------------------------------------------------------------------------------
dsnvps_php_ver() {
    php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || echo "8.4"
}

dsnvps_php_ini() {
    local ver
    ver="$(dsnvps_php_ver)"
    local ver_nodot="${ver/./}"
    for cand in \
        "/etc/php/${ver}/fpm/php.ini" \
        "/etc/php${ver_nodot}/php.ini" \
        "/etc/php8/fpm/php.ini" \
        "/etc/php/php.ini" \
        "/etc/php.ini"; do
        if [[ -f "$cand" ]]; then
            readlink -f "$cand" 2>/dev/null || echo "$cand"
            return 0
        fi
    done
    echo "/etc/php.ini"
}

dsnvps_php_confd() {
    local ver
    ver="$(dsnvps_php_ver)"
    local ver_nodot="${ver/./}"
    for cand in \
        "/etc/php/${ver}/fpm/conf.d" \
        "/etc/php${ver_nodot}/conf.d" \
        "/etc/php8/conf.d" \
        "/etc/php/conf.d" \
        "/etc/php.d"; do
        if [[ -d "$cand" ]]; then
            readlink -f "$cand" 2>/dev/null || echo "$cand"
            return 0
        fi
    done
    echo "/etc/php.d"
}

dsnvps_php_fpm_pool() {
    local ver
    ver="$(dsnvps_php_ver)"
    local ver_nodot="${ver/./}"
    for cand in \
        "/etc/php/${ver}/fpm/pool.d/www.conf" \
        "/etc/php-fpm.d/www.conf" \
        "/etc/php${ver_nodot}/php-fpm.d/www.conf" \
        "/etc/php8/fpm/php-fpm.d/www.conf" \
        "/etc/php/php-fpm.d/www.conf"; do
        if [[ -f "$cand" ]]; then
            echo "$cand"
            return 0
        fi
    done
    echo "/etc/php-fpm.d/www.conf"
}

dsnvps_php_service() {
    local ver ver_nodot init u
    ver="$(dsnvps_php_ver)"
    ver_nodot="${ver/./}"
    init="$(dsnvps_init_system)"
    if [[ "$init" == "systemd" ]]; then
        for u in "php${ver}-fpm" "php-fpm" "php-fpm${ver_nodot}" "php8-fpm"; do
            if systemctl list-unit-files "${u}.service" 2>/dev/null | grep -q "${u}\.service"; then
                echo "$u"
                return 0
            fi
        done
    else
        # OpenRC, SysVinit, and PRoot: inspect /etc/init.d/ directly!
        for u in "php${ver}-fpm" "php-fpm${ver_nodot}" "php-fpm" "php8-fpm"; do
            if [[ -x "/etc/init.d/${u}" ]]; then
                echo "$u"
                return 0
            fi
        done
        local found
        found="$(ls /etc/init.d/php*-fpm 2>/dev/null | head -n1)"
        if [[ -n "$found" ]]; then
            basename "$found"
            return 0
        fi
    fi
    echo "php${ver}-fpm"
}

dsnvps_mariadb_service() {
    local init u
    init="$(dsnvps_init_system)"
    if [[ "$init" == "systemd" ]]; then
        for u in mariadb mysql mysqld; do
            if systemctl list-unit-files "${u}.service" 2>/dev/null | grep -q "^${u}\.service"; then
                echo "$u"
                return 0
            fi
        done
    else
        for u in mariadb mysql mysqld; do
            [[ -x "/etc/init.d/${u}" ]] && { echo "$u"; return 0; }
        done
    fi
    echo "mariadb"
}

dsnvps_redis_service() {
    local init u
    init="$(dsnvps_init_system)"
    if [[ "$init" == "systemd" ]]; then
        for u in valkey-server valkey redis-server redis; do
            if systemctl list-unit-files "${u}.service" 2>/dev/null | grep -q "^${u}\.service"; then
                echo "$u"
                return 0
            fi
        done
    else
        for u in valkey-server valkey redis-server redis; do
            [[ -x "/etc/init.d/${u}" ]] && { echo "$u"; return 0; }
        done
    fi
    echo "redis-server"
}

dsnvps_cron_service() {
    local init u
    init="$(dsnvps_init_system)"
    if [[ "$init" == "systemd" ]]; then
        for u in cron crond cronie; do
            if systemctl list-unit-files "${u}.service" 2>/dev/null | grep -q "^${u}\.service"; then
                echo "$u"
                return 0
            fi
        done
    elif [[ "$init" == "openrc" ]]; then
        echo "crond"
        return 0
    else
        for u in cron crond cronie; do
            [[ -x "/etc/init.d/${u}" ]] && { echo "$u"; return 0; }
        done
    fi
    echo "cron"
}

dsnvps_ssh_service() {
    local init u
    init="$(dsnvps_init_system)"
    if [[ "$init" == "systemd" ]]; then
        for u in ssh sshd; do
            if systemctl list-unit-files "${u}.service" 2>/dev/null | grep -q "^${u}\.service"; then
                echo "$u"
                return 0
            fi
        done
    else
        for u in ssh sshd; do
            [[ -x "/etc/init.d/${u}" ]] && { echo "$u"; return 0; }
        done
    fi
    echo "ssh"
}

# Process pattern lookup for PRoot / direct status checks
_dsnvps_proc_pattern() {
    case "$1" in
        nginx) echo "nginx: master process|nginx: worker" ;;
        php|php-fpm|php*-fpm) echo "php-fpm: master process" ;;
        db|mariadb|mysql|mysqld) echo "mariadbd|mysqld" ;;
        redis|valkey|redis-server|valkey-server) echo "redis-server|valkey-server" ;;
        cron|crond|cronie) echo "/usr/sbin/cron|/usr/sbin/crond" ;;
        ssh|sshd) echo "sshd:" ;;
        cloudflared) echo "cloudflared tunnel" ;;
        filebrowser) echo "filebrowser" ;;
        smbd|samba) echo "smbd" ;;
        postgres|postgresql) echo "postgres -D|postmaster" ;;
        fail2ban) echo "fail2ban-server" ;;
        pure-ftpd) echo "pure-ftpd" ;;
        *) echo "$1" ;;
    esac
}

# Unified Service Control across systemd / OpenRC / SysVinit / PRoot
# Usage: dsnvps_svc <start|stop|restart|reload|enable|disable|enable-now|is-active> <logical-or-real-name>
dsnvps_svc() {
    local action="$1"
    local name="$2"
    local unit="$name"
    case "$name" in
        php|php-fpm) unit="$(dsnvps_php_service)" ;;
        db|mariadb|mysql|mysqld) unit="$(dsnvps_mariadb_service)" ;;
        redis|valkey) unit="$(dsnvps_redis_service)" ;;
        cron|crond) unit="$(dsnvps_cron_service)" ;;
        ssh|sshd) unit="$(dsnvps_ssh_service)" ;;
    esac

    local init
    init="$(dsnvps_init_system)"
    case "$init" in
        systemd)
            case "$action" in
                is-active) systemctl is-active --quiet "$unit" 2>/dev/null ;;
                enable-now) systemctl enable --now "$unit" >/dev/null 2>&1 ;;
                reload) systemctl reload "$unit" >/dev/null 2>&1 || systemctl restart "$unit" >/dev/null 2>&1 ;;
                *) systemctl "$action" "$unit" >/dev/null 2>&1 ;;
            esac
            ;;
        openrc)
            case "$action" in
                is-active) rc-service "$unit" status >/dev/null 2>&1 ;;
                enable) rc-update add "$unit" default >/dev/null 2>&1 ;;
                enable-now) rc-update add "$unit" default >/dev/null 2>&1; rc-service "$unit" start >/dev/null 2>&1 ;;
                disable) rc-update del "$unit" default >/dev/null 2>&1 ;;
                reload) rc-service "$unit" reload >/dev/null 2>&1 || rc-service "$unit" restart >/dev/null 2>&1 ;;
                *) rc-service "$unit" "$action" >/dev/null 2>&1 ;;
            esac
            ;;
        proot-sysv|sysv|proot-direct|direct)
            local pat
            pat="$(_dsnvps_proc_pattern "$name")"
            case "$action" in
                is-active)
                    pgrep -f "$pat" >/dev/null 2>&1
                    ;;
                enable|disable)
                    return 0
                    ;;
                enable-now|start)
                    if pgrep -f "$pat" >/dev/null 2>&1; then
                        return 0
                    fi
                    service "$unit" start >/dev/null 2>&1 || /etc/init.d/"$unit" start >/dev/null 2>&1 || {
                        case "$name" in
                            nginx) /usr/sbin/nginx >/dev/null 2>&1 ;;
                            php|php-fpm)
                                local ver; ver="$(dsnvps_php_ver)"
                                [[ -x "/usr/sbin/php-fpm${ver}" ]] && "/usr/sbin/php-fpm${ver}" --daemonize --fpm-config "/etc/php/${ver}/fpm/php-fpm.conf" >/dev/null 2>&1
                                ;;
                            smbd) smbd -D >/dev/null 2>&1 ;;
                            *) return 1 ;;
                        esac
                    }
                    ;;
                reload)
                    case "$name" in
                        nginx)
                            if pgrep -f "nginx: master" >/dev/null 2>&1; then
                                nginx -s reload >/dev/null 2>&1 || service nginx reload >/dev/null 2>&1 || service nginx restart >/dev/null 2>&1
                            else
                                service nginx start >/dev/null 2>&1 || /usr/sbin/nginx >/dev/null 2>&1
                            fi
                            ;;
                        php|php-fpm)
                            local fpid
                            fpid="$(pgrep -f 'php-fpm: master' | head -n1 || true)"
                            if [[ -n "$fpid" ]]; then
                                kill -USR2 "$fpid" 2>/dev/null || service "$unit" reload >/dev/null 2>&1 || service "$unit" restart >/dev/null 2>&1
                            else
                                service "$unit" start >/dev/null 2>&1
                            fi
                            ;;
                        *)
                            service "$unit" reload >/dev/null 2>&1 || service "$unit" restart >/dev/null 2>&1 || /etc/init.d/"$unit" restart >/dev/null 2>&1
                            ;;
                    esac
                    ;;
                restart)
                    case "$name" in
                        nginx)
                            service nginx restart >/dev/null 2>&1 || /etc/init.d/nginx restart >/dev/null 2>&1 || {
                                nginx -s stop >/dev/null 2>&1 || pkill -x nginx 2>/dev/null || true
                                sleep 1
                                /usr/sbin/nginx >/dev/null 2>&1
                            }
                            ;;
                        php|php-fpm)
                            service "$unit" restart >/dev/null 2>&1 || /etc/init.d/"$unit" restart >/dev/null 2>&1 || {
                                local fpid; fpid="$(pgrep -f 'php-fpm: master' | head -n1 || true)"
                                [[ -n "$fpid" ]] && kill -USR2 "$fpid" 2>/dev/null
                            }
                            ;;
                        *)
                            service "$unit" restart >/dev/null 2>&1 || /etc/init.d/"$unit" restart >/dev/null 2>&1
                            ;;
                    esac
                    ;;
                stop)
                    service "$unit" stop >/dev/null 2>&1 || /etc/init.d/"$unit" stop >/dev/null 2>&1 || pkill -f "$pat" 2>/dev/null || true
                    ;;
                *)
                    service "$unit" "$action" >/dev/null 2>&1 || /etc/init.d/"$unit" "$action" >/dev/null 2>&1
                    ;;
            esac
            ;;
    esac
}

# ------------------------------------------------------------------------------
# Nginx Version Detection & Safe Config / Reload Helpers
# ------------------------------------------------------------------------------
dsnvps_nginx_ver() {
    nginx -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || echo "1.18.0"
}

dsnvps_ver_ge() {
    local v1="$1" v2="$2"
    [[ "$(printf '%s\n%s\n' "$v1" "$v2" | sort -V | head -n1)" == "$v2" ]]
}

dsnvps_nginx_has_http2_directive() {
    dsnvps_ver_ge "$(dsnvps_nginx_ver)" "1.25.1"
}

dsnvps_nginx_has_http3() {
    nginx -V 2>&1 | grep -q -- '--with-http_v3_module'
}

dsnvps_nginx_has_ssl_reject() {
    dsnvps_ver_ge "$(dsnvps_nginx_ver)" "1.19.4"
}

dsnvps_nginx_ssl_listen_lines() {
    local extra="${1:-}"
    [[ -n "$extra" ]] && extra=" ${extra}"
    if dsnvps_nginx_has_http2_directive; then
        echo "    listen 443 ssl${extra};"
        echo "    listen [::]:443 ssl${extra};"
        echo "    http2 on;"
    else
        echo "    listen 443 ssl http2${extra};"
        echo "    listen [::]:443 ssl http2${extra};"
    fi
}

dsnvps_nginx_sanitize_file() {
    local f="$1"
    [[ -f "$f" ]] || return 0
    if ! dsnvps_nginx_has_http3; then
        sed -i '/^[[:space:]]*http3[[:space:]]\+on;/d' "$f"
    fi
    if ! dsnvps_nginx_has_http2_directive; then
        if grep -qE '^[[:space:]]*http2[[:space:]]+on;' "$f"; then
            sed -i -E 's|^([[:space:]]*listen[[:space:]]+(\[::\]:)?443[[:space:]]+ssl)([[:space:]]+default_server)?;| \1 http2\3;|g' "$f"
            sed -i '/^[[:space:]]*http2[[:space:]]\+on;/d' "$f"
        fi
    fi
    # On mobile non-root PRoot, convert privileged listen 80 to HTTP_PORT (8080)
    if ! dsnvps_can_bind_low_port; then
        local hp; hp="$(dsnvps_http_port)"
        sed -i -E "s|^([[:space:]]*listen[[:space:]]+)80([[:space:];])|\1${hp}\2|g" "$f"
        sed -i -E "s|^([[:space:]]*listen[[:space:]]+\[::\]:)80([[:space:];])|\1${hp}\2|g" "$f"
    fi
}

dsnvps_nginx_safe_reload() {
    if nginx -t >/dev/null 2>&1; then
        dsnvps_svc reload nginx
        return $?
    fi
    return 1
}

# ------------------------------------------------------------------------------
# Universal Cross-OS Package Installer (with Retry)
# ------------------------------------------------------------------------------
dsnvps_pkg_install() {
    local fam
    fam="$(dsnvps_os_family)"
    case "$fam" in
        debian)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -qq >/dev/null 2>&1 || true
            apt-get install -y -qq "$@"
            ;;
        rhel)
            if command -v dnf >/dev/null 2>&1; then
                dnf install -y -q "$@"
            else
                yum install -y -q "$@"
            fi
            ;;
        suse)
            zypper --non-interactive install -y "$@"
            ;;
        arch)
            pacman -Sy --noconfirm --needed "$@"
            ;;
        alpine)
            apk add --no-cache "$@"
            ;;
        *)
            return 1
            ;;
    esac
}

# ------------------------------------------------------------------------------
# Telegram Notification (if configured by user)
# ------------------------------------------------------------------------------
dsnvps_notify_telegram() {
    local msg="$1"
    local token="" chat_id=""
    for cfg in /etc/dsnvps/telegram.conf /etc/dsnvps/tele-auto-check.conf /etc/vmserver/telegram.conf /root/dsnvps.conf; do
        [[ -f "$cfg" ]] || continue
        [[ -z "$token" ]] && token="$(grep -E '^(TELEGRAM_BOT_TOKEN|bot_token|tele_token)=' "$cfg" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d "\"' ")"
        [[ -z "$chat_id" ]] && chat_id="$(grep -E '^(TELEGRAM_CHAT_ID|chat_id|tele_chat_id)=' "$cfg" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d "\"' ")"
    done
    if [[ -n "$token" && -n "$chat_id" ]]; then
        curl -s --max-time 5 -X POST "https://api.telegram.org/bot${token}/sendMessage" \
            -d "chat_id=${chat_id}" \
            --data-urlencode "text=${msg}" >/dev/null 2>&1 || true
    fi
}

# ------------------------------------------------------------------------------
# Domain & WordPress Helpers
# ------------------------------------------------------------------------------
dsnvps_list_domains() {
    local f d
    for f in /etc/nginx/conf.d/*.conf; do
        [[ -f "$f" ]] || continue
        d="${f##*/}"
        d="${d%.conf}"
        case "$d" in
            php-fpm|omml-map|00-default-ssl-reject|dsnvps.demo|dsnvps.local|"${mainsite:-dsnvps.demo}") continue ;;
        esac
        if [[ -d "/home/$d/public_html" ]] || grep -q "server_name" "$f" 2>/dev/null; then
            echo "$d"
        fi
    done | sort -u
}

dsnvps_list_wp_domains() {
    local d
    for d in $(dsnvps_list_domains); do
        [[ -f "/home/$d/public_html/wp-config.php" ]] && echo "$d"
    done
}

dsnvps_pick_domain() {
    local mode="${1:-all}"
    local domains=()
    local d
    if [[ "$mode" == "wp" ]]; then
        while IFS= read -r d; do [[ -n "$d" ]] && domains+=("$d"); done < <(dsnvps_list_wp_domains)
    else
        while IFS= read -r d; do [[ -n "$d" ]] && domains+=("$d"); done < <(dsnvps_list_domains)
    fi
    if [[ ${#domains[@]} -eq 0 ]]; then
        echo -e "${C_RED}[!] Không tìm thấy website nào phù hợp trong /home/.${C_RESET}" >&2
        return 1
    fi
    echo -e "${C_CYAN}Danh sách website hiện có:${C_RESET}" >&2
    local i=1
    for d in "${domains[@]}"; do
        printf "  %2d) %s\n" "$i" "$d" >&2
        ((i++))
    done
    echo "   0) Quay lại" >&2
    local pick
    read -r -p "Chọn số website [0-${#domains[@]}]: " pick || return 1
    [[ "$pick" == "0" || -z "$pick" ]] && return 1
    if [[ "$pick" =~ ^[0-9]+$ ]] && ((pick >= 1 && pick <= ${#domains[@]})); then
        echo "${domains[$((pick-1))]}"
        return 0
    fi
    echo -e "${C_RED}Lựa chọn không hợp lệ!${C_RESET}" >&2
    return 1
}

dsnvps_wp() {
    local domain="$1"
    shift
    local wp_path="/home/${domain}/public_html"
    local wuser; wuser="$(dsnvps_web_user)"
    if [[ ! -f "${wp_path}/wp-config.php" ]]; then
        echo -e "${C_RED}[!] Không tìm thấy wp-config.php tại ${wp_path}${C_RESET}" >&2
        return 1
    fi
    sudo -u "$wuser" -- /usr/local/bin/wp --path="$wp_path" "$@" 2>/dev/null || /usr/local/bin/wp --allow-root --path="$wp_path" "$@"
}

# ------------------------------------------------------------------------------
# Unicode Box-Drawing UI Helpers (POSIX/BusyBox-safe fallback for wc -L)
# ------------------------------------------------------------------------------
dsnvps_pad_col() {
    local text="$1"
    local width="${2:-35}"
    local plain disp_len pad
    plain="$(printf '%b' "$text" | sed -E 's/\x1B\[[0-9;]*[mK]//g')"
    disp_len="$(printf '%s' "$plain" | wc -L 2>/dev/null || printf '%s' "$plain" | wc -m 2>/dev/null || echo "${#plain}")"
    pad=$(( width - disp_len ))
    ((pad < 0)) && pad=0
    printf '%b%*s' "$text" "$pad" ""
}

dsnvps_menu_top() {
    echo -e " ${C_CYAN}╭───────────────────────────────────────────────────────────────────────────╮${C_RESET}"
}

dsnvps_menu_sep() {
    echo -e " ${C_CYAN}├─────────────────────────────────────┬─────────────────────────────────────┤${C_RESET}"
}

dsnvps_menu_full_sep() {
    echo -e " ${C_CYAN}├─────────────────────────────────────┴─────────────────────────────────────┤${C_RESET}"
}

dsnvps_menu_bot() {
    echo -e " ${C_CYAN}╰─────────────────────────────────────┴─────────────────────────────────────╯${C_RESET}"
}

dsnvps_menu_section() {
    local title="$1"
    printf " ${C_CYAN}│${C_RESET} %s ${C_CYAN}│${C_RESET}\n" "$(dsnvps_pad_col "${C_YELLOW}▸ ${title}${C_RESET}" 73)"
}

dsnvps_menu_row() {
    local left="$1"
    local right="$2"
    printf " ${C_CYAN}│${C_RESET} %s ${C_CYAN}│${C_RESET} %s ${C_CYAN}│${C_RESET}\n" \
        "$(dsnvps_pad_col "$left" 35)" \
        "$(dsnvps_pad_col "$right" 35)"
}
