#!/bin/bash
# ==============================================================================
# DSNVPS v8.0.0-mobile - QUẢN LÝ NAS STORAGE (SAMBA LAN & WEB FILE BROWSER)
# Tự động nhận diện kiến trúc (ARM64/ARMv7/AMD64), IP LAN động, bảo mật chuẩn
# ==============================================================================
[[ -f /etc/dsnvps/menu/inc/dsnvps-common.sh ]] && . /etc/dsnvps/menu/inc/dsnvps-common.sh

NAS_CONF="/etc/dsnvps/nas.conf"
NAS_DIR="/home/nas"
NAS_DB="/etc/dsnvps/filebrowser.db"
NAS_PORT=8085
SMB_PORT=4445

if [[ -f "$NAS_CONF" ]]; then
    . "$NAS_CONF"
fi

NAS_SIZE_GB=${NAS_SIZE_GB:-50}
NAS_USER=${NAS_USER:-"admin"}
NAS_PASS=${NAS_PASS:-""}
NAS_PORT=${NAS_PORT:-8085}
SMB_PORT=${SMB_PORT:-4445}
NAS_DOMAIN=${NAS_DOMAIN:-""}

mkdir -p /etc/dsnvps /etc/dsnvps/.tmp

lan_ip() {
    if declare -F dsnvps_lan_ip >/dev/null 2>&1; then
        dsnvps_lan_ip
    else
        hostname -I 2>/dev/null | awk '{print $1}' || echo "127.0.0.1"
    fi
}

arch_fb() {
    case "$(uname -m)" in
        aarch64|arm64) echo "arm64" ;;
        armv7l|armv7*|armhf) echo "armv7" ;;
        x86_64|amd64) echo "amd64" ;;
        i386|i686) echo "386" ;;
        *) echo "arm64" ;;
    esac
}

get_nas_status() {
    if pgrep -f "filebrowser.*${NAS_PORT}" >/dev/null 2>&1; then
        echo "Đang BẬT"
    else
        echo "Đang TẮT"
    fi
}

get_used_space() {
    if [[ -d "$NAS_DIR" ]]; then
        du -shL "$NAS_DIR" 2>/dev/null | awk '{print $1}'
    else
        echo "0B"
    fi
}

save_config() {
    cat <<EOF > "$NAS_CONF"
NAS_ENABLED=1
NAS_DIR="$NAS_DIR"
NAS_SIZE_GB=$NAS_SIZE_GB
NAS_USER="$NAS_USER"
NAS_PASS="$NAS_PASS"
NAS_PORT=$NAS_PORT
SMB_PORT=$SMB_PORT
NAS_DOMAIN="$NAS_DOMAIN"
EOF
    chmod 600 "$NAS_CONF"
}

setup_nas() {
    local size="${1:-$NAS_SIZE_GB}"
    local user="${2:-$NAS_USER}"
    local pass="${3:-$NAS_PASS}"
    [[ -z "$pass" ]] && pass="$(openssl rand -base64 12 | tr -dc 'A-Za-z0-9' | head -c 14)"
    local ip; ip="$(lan_ip)"
    local fb_arch; fb_arch="$(arch_fb)"

    echo "========================================================================="
    echo "       TIẾN HÀNH CÀI ĐẶT VÀ CẤU HÌNH HỆ THỐNG NAS TỰ ĐỘNG               "
    echo "========================================================================="
    echo "[1/5] Khởi tạo thư mục lưu trữ NAS (${size} GB)..."
    if [[ -d "/storage/emulated/0" && ! -d "/storage/emulated/0/nas" ]]; then
        mkdir -p "/storage/emulated/0/nas" 2>/dev/null || true
    fi
    if [[ -d "/storage/emulated/0/nas" && ! -L "$NAS_DIR" ]]; then
        [[ -d "$NAS_DIR" && -z "$(ls -A "$NAS_DIR" 2>/dev/null)" ]] && rmdir "$NAS_DIR" 2>/dev/null || true
        [[ ! -e "$NAS_DIR" ]] && ln -s "/storage/emulated/0/nas" "$NAS_DIR"
    fi
    mkdir -p "$NAS_DIR" 2>/dev/null || true
    chmod 775 "$NAS_DIR" 2>/dev/null || true

    echo "[2/5] Cài đặt Web NAS (FileBrowser - linux-${fb_arch})..."
    if [[ ! -x /usr/local/bin/filebrowser ]]; then
        curl -fsSL "https://github.com/filebrowser/filebrowser/releases/latest/download/linux-${fb_arch}-filebrowser.tar.gz" -o /tmp/fb.tar.gz 2>/dev/null && \
            tar -xzf /tmp/fb.tar.gz -C /usr/local/bin/ filebrowser 2>/dev/null && \
            rm -f /tmp/fb.tar.gz
    fi
    chmod +x /usr/local/bin/filebrowser 2>/dev/null || true

    echo "[3/5] Cấu hình cơ sở dữ liệu và tài khoản quản trị..."
    if [[ -x /usr/local/bin/filebrowser ]]; then
        /usr/local/bin/filebrowser config init --database "$NAS_DB" --root "$NAS_DIR" --port "$NAS_PORT" --address "0.0.0.0" >/dev/null 2>&1 || true
        /usr/local/bin/filebrowser config set --database "$NAS_DB" --root "$NAS_DIR" --port "$NAS_PORT" --address "0.0.0.0" --minimumPasswordLength 8 >/dev/null 2>&1 || true
        /usr/local/bin/filebrowser users add "$user" "$pass" --perm.admin=true --database "$NAS_DB" >/dev/null 2>&1 || \
        /usr/local/bin/filebrowser users update "$user" --password "$pass" --perm.admin=true --database "$NAS_DB" >/dev/null 2>&1 || true
        chmod 600 "$NAS_DB" 2>/dev/null || true
    fi

    echo "[4/5] Cấu hình chia sẻ mạng Samba (SMB LAN - SMB2/SMB3 an toàn)..."
    if command -v smbd >/dev/null 2>&1; then
        local smb_mb=$(( size * 1024 ))
        mkdir -p /etc/samba
        cat <<EOF > /etc/samba/smb.conf
[global]
   workgroup = WORKGROUP
   netbios name = VMSERVER-NAS
   server string = Mobile Home NAS
   security = user
   map to guest = Never
   server min protocol = SMB2
   server max protocol = SMB3
   load printers = no
   printing = bsd
   printcap name = /dev/null
   disable spoolss = yes
   dns proxy = no
   smb ports = ${SMB_PORT} 445

[nas]
   comment = Mobile Home Storage (${size} GB)
   path = ${NAS_DIR}
   valid users = ${user}
   read only = no
   browseable = yes
   guest ok = no
   create mask = 0664
   directory mask = 0775
   max disk size = ${smb_mb}
EOF
        id -u "$user" >/dev/null 2>&1 || useradd -M -s /sbin/nologin "$user" 2>/dev/null || true
        (echo "$pass"; echo "$pass") | smbpasswd -a -s "$user" >/dev/null 2>&1 || true
    fi

    echo "[5/5] Khởi chạy dịch vụ NAS Background..."
    if [[ -x /usr/local/bin/filebrowser ]]; then
        pkill -f "filebrowser.*${NAS_PORT}" 2>/dev/null || true
        nohup /usr/local/bin/filebrowser --database "$NAS_DB" --root "$NAS_DIR" --port "$NAS_PORT" --address "0.0.0.0" </dev/null >/var/log/nas_web.log 2>&1 &
    fi
    if command -v smbd >/dev/null 2>&1; then
        pkill -x smbd 2>/dev/null || true
        smbd -D 2>/dev/null || true
    fi

    NAS_SIZE_GB="$size"
    NAS_USER="$user"
    NAS_PASS="$pass"
    save_config

    cat <<BOOT > /etc/dsnvps/autostart_nas.sh
#!/bin/bash
if [[ -x /usr/local/bin/filebrowser ]] && ! pgrep -f "filebrowser.*${NAS_PORT}" >/dev/null 2>&1; then
    nohup /usr/local/bin/filebrowser --database "${NAS_DB}" --root "${NAS_DIR}" --port "${NAS_PORT}" --address 0.0.0.0 </dev/null >/var/log/nas_web.log 2>&1 &
fi
if command -v smbd >/dev/null 2>&1 && ! pgrep -x smbd >/dev/null 2>&1; then
    smbd -D 2>/dev/null || true
fi
BOOT
    chmod +x /etc/dsnvps/autostart_nas.sh

    echo "========================================================================="
    echo "           ĐÃ CÀI ĐẶT & KÍCH HOẠT NAS THÀNH CÔNG!                       "
    echo "========================================================================="
    echo " - Thư mục NAS:       $NAS_DIR"
    echo " - Hạn ngạch (Quota): $size GB"
    echo " - Web NAS LAN:       http://${ip}:${NAS_PORT}"
    echo " - Tài khoản:         $user"
    echo " - Mật khẩu:          $pass"
    echo " - Chia sẻ Samba:     \\\\${ip}\\nas (Port ${SMB_PORT})"
    echo "========================================================================="
}

resize_nas() {
    local new_size="${1:-}"
    if [[ -z "$new_size" ]]; then
        read -r -p "Nhập dung lượng mới cho NAS (GB, ví dụ: 50, 80, 100): " new_size || return 1
    fi
    if ! [[ "$new_size" =~ ^[0-9]+$ ]] || ((new_size <= 0)); then
        echo "Lỗi: Dung lượng không hợp lệ!"
        return 1
    fi
    if [[ -f /etc/samba/smb.conf ]]; then
        local smb_mb=$(( new_size * 1024 ))
        sed -i "s/max disk size = .*/max disk size = ${smb_mb}/" /etc/samba/smb.conf
        pkill -x smbd 2>/dev/null || true
        command -v smbd >/dev/null 2>&1 && smbd -D 2>/dev/null || true
    fi
    NAS_SIZE_GB="$new_size"
    save_config
    echo "✓ Đã cập nhật dung lượng NAS thành ${new_size} GB!"
}

show_status() {
    local status used ip
    status="$(get_nas_status)"
    used="$(get_used_space)"
    ip="$(lan_ip)"
    echo "========================================================================="
    echo "                      THÔNG TIN TRẠNG THÁI NAS                           "
    echo "========================================================================="
    echo " - Trạng thái hoạt động:  $status"
    echo " - Thư mục dữ liệu:       $NAS_DIR"
    echo " - Dung lượng đã dùng:    $used / ${NAS_SIZE_GB} GB"
    echo " - Web NAS Nội Bộ:        http://${ip}:${NAS_PORT}"
    [[ -n "$NAS_DOMAIN" ]] && echo " - Web NAS Từ Xa (SSL):   https://${NAS_DOMAIN}"
    echo " - Tài khoản:             $NAS_USER"
    echo " - Kết nối mạng SMB/LAN:  \\\\${ip}\\nas (Port ${SMB_PORT})"
    echo "========================================================================="
}

restart_nas() {
    echo "Đang khởi động lại dịch vụ NAS..."
    if [[ -x /usr/local/bin/filebrowser ]]; then
        pkill -f "filebrowser.*${NAS_PORT}" 2>/dev/null || true
        nohup /usr/local/bin/filebrowser --database "$NAS_DB" --root "$NAS_DIR" --port "$NAS_PORT" --address "0.0.0.0" </dev/null >/var/log/nas_web.log 2>&1 &
    fi
    if command -v smbd >/dev/null 2>&1; then
        pkill -x smbd 2>/dev/null || true
        smbd -D 2>/dev/null || true
    fi
    sleep 1
    echo "✓ Đã khởi động lại dịch vụ NAS thành công!"
}

stop_nas() {
    echo "Đang dừng dịch vụ NAS..."
    pkill -f "filebrowser.*${NAS_PORT}" 2>/dev/null || true
    pkill -x smbd 2>/dev/null || true
    echo "✓ Đã dừng dịch vụ NAS!"
}

case "${1:-}" in
    setup)   setup_nas "${2:-}" "${3:-}" "${4:-}"; exit 0 ;;
    resize)  resize_nas "${2:-}"; exit 0 ;;
    domain)
        dinput="${2:-}"
        [[ -z "$dinput" ]] && read -r -p "Nhập tên miền gắn cho NAS (VD: nas.yourdomain.com): " dinput
        [[ -n "$dinput" ]] && python3 /etc/dsnvps/menu/nas/nas_domain_cf.py set "$dinput"
        exit 0
        ;;
    status)  show_status; exit 0 ;;
    restart|start) restart_nas; exit 0 ;;
    stop)    stop_nas; exit 0 ;;
esac

show_menu() {
    clear
    local stt used ip
    stt="$(get_nas_status)"
    used="$(get_used_space)"
    ip="$(lan_ip)"
    echo "========================================================================="
    echo "             DSNVPS - HỆ THỐNG QUẢN LÝ LƯU TRỮ NAS SERVER                "
    echo "========================================================================="
    echo " Trạng Thái: $stt | Dung Lượng: $used / ${NAS_SIZE_GB} GB | Port: $NAS_PORT"
    echo " Web LAN: http://${ip}:${NAS_PORT} | User: $NAS_USER"
    [[ -n "$NAS_DOMAIN" ]] && echo " Web SSL: https://${NAS_DOMAIN}"
    echo "========================================================================="
    echo " 1) Cài đặt & Tạo mới NAS tự động"
    echo " 2) Thay đổi hạn ngạch dung lượng NAS (Quota)"
    echo " 3) Đổi mật khẩu tài khoản NAS"
    echo " 4) Khởi động lại dịch vụ NAS"
    echo " 5) Bật / Tắt dịch vụ NAS"
    echo " 6) Xem chi tiết trạng thái & Hướng dẫn kết nối"
    echo " 7) Cấu hình / Thay đổi Domain từ xa (Cloudflare Tunnel)"
    echo " 8) Dừng dịch vụ NAS"
    echo " 0) Thoát về Menu chính DSNVPS"
    echo "========================================================================="
}

while true; do
    show_menu
    read -r -p "Nhập lựa chọn của bạn [0-8]: " opt || exit 0
    case "$opt" in
        1)
            read -r -p "Nhập dung lượng NAS muốn cấp (Mặc định: 50 GB): " sz
            sz="${sz:-50}"
            read -r -p "Nhập tên tài khoản (Mặc định: admin): " usr
            usr="${usr:-admin}"
            read -r -p "Nhập mật khẩu (Enter để tạo ngẫu nhiên an toàn): " pwd
            setup_nas "$sz" "$usr" "$pwd"
            read -r -p "Nhấn [Enter] để tiếp tục..." || true
            ;;
        2) resize_nas; read -r -p "Nhấn [Enter] để tiếp tục..." || true ;;
        3)
            read -r -p "Nhập mật khẩu mới cho user ${NAS_USER}: " newpwd
            if [[ -n "$newpwd" ]]; then
                /usr/local/bin/filebrowser users update "$NAS_USER" --password "$newpwd" --database "$NAS_DB" >/dev/null 2>&1 || true
                (echo "$newpwd"; echo "$newpwd") | smbpasswd -a -s "$NAS_USER" >/dev/null 2>&1 || true
                NAS_PASS="$newpwd"
                save_config
                echo "✓ Đã cập nhật mật khẩu mới!"
            fi
            read -r -p "Nhấn [Enter] để tiếp tục..." || true
            ;;
        4) restart_nas; read -r -p "Nhấn [Enter] để tiếp tục..." || true ;;
        5)
            if [[ "$(get_nas_status)" == "Đang BẬT" ]]; then stop_nas; else restart_nas; fi
            read -r -p "Nhấn [Enter] để tiếp tục..." || true
            ;;
        6) show_status; read -r -p "Nhấn [Enter] để tiếp tục..." || true ;;
        7)
            read -r -p "Nhập domain muốn gán cho Web NAS (VD: nas.example.com): " dinput
            if [[ -n "$dinput" ]]; then
                python3 /etc/dsnvps/menu/nas/nas_domain_cf.py set "$dinput"
                NAS_DOMAIN="$dinput"
                save_config
            fi
            read -r -p "Nhấn [Enter] để tiếp tục..." || true
            ;;
        8)
            read -r -p "Bạn có chắc chắn muốn dừng dịch vụ NAS? (y/N): " confirm
            [[ "$confirm" == "y" || "$confirm" == "Y" ]] && stop_nas
            read -r -p "Nhấn [Enter] để tiếp tục..." || true
            ;;
        0) exit 0 ;;
        *) echo "Lựa chọn không hợp lệ!"; sleep 1 ;;
    esac
done
