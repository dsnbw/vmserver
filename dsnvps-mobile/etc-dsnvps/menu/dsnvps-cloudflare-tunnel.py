#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
=========================================================================
DSNVPS - FREE FOR ALL: Cloudflare Zero Trust Tunnel Manager
Quản lý kết nối Domain & SSH từ mạng ngoài vào Server Ubuntu điện thoại
Tùy biến tên Tunnel, tự động cấu hình Web (8080) và SSH (2402)
=========================================================================
"""

import os
import sys
import json
import time
import base64
import secrets
import subprocess
import urllib.request
import urllib.error
import re

CF_CONFIG_FILE = "/etc/dsnvps/ssl-cloudflare-api-global.conf"
TUNNEL_CONF_FILE = "/etc/dsnvps/cloudflare-tunnel.conf"
TUNNEL_LOG_FILE = "/var/log/cloudflared.log"
CLOUDFLARED_BIN = "/usr/local/bin/cloudflared"
DSNVPS_CONF = "/root/dsnvps.conf"
CF_METRICS_ADDR = os.environ.get("CF_METRICS_ADDR", "127.0.0.1:20241")

def clear_screen():
    os.system('clear')

def print_banner():
    print("\033[1;32m=========================================================================\033[0m")
    print("\033[1;33m                         DSNVPS - FREE FOR ALL                           \033[0m")
    print("\033[1;36m             QUẢN LÝ CLOUDFLARE ZERO TRUST TUNNEL (WEB & SSH)            \033[0m")
    print("\033[1;32m=========================================================================\033[0m")

def get_ssh_port():
    port = 2402
    if os.path.exists(DSNVPS_CONF):
        try:
            with open(DSNVPS_CONF, 'r', encoding='utf-8') as f:
                for line in f:
                    if line.startswith("priport="):
                        val = line.split("=", 1)[1].strip('"\'\n')
                        if val.isdigit():
                            port = int(val)
        except Exception:
            pass
    return port

def get_cf_credentials():
    email = None
    token = None
    if os.path.exists(CF_CONFIG_FILE):
        try:
            with open(CF_CONFIG_FILE, 'r', encoding='utf-8') as f:
                for line in f:
                    line = line.strip()
                    if line.startswith("global_ssl_api_email="):
                        email = line.split("=", 1)[1].strip('"\'')
                    elif line.startswith("global_ssl_api_token="):
                        token = line.split("=", 1)[1].strip('"\'')
        except Exception:
            pass
    return email, token

def cf_api_request(endpoint, method="GET", data=None):
    email, token = get_cf_credentials()
    if not email or not token:
        return None, "Chưa cấu hình Cloudflare API Email/Token trong DSNVPS!"
    
    url = f"https://api.cloudflare.com/client/v4{endpoint}"
    headers = {
        "X-Auth-Email": email,
        "X-Auth-Key": token,
        "Content-Type": "application/json"
    }
    
    body = json.dumps(data).encode('utf-8') if data else None
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            res_data = json.loads(resp.read().decode('utf-8'))
            if res_data.get("success"):
                return res_data.get("result"), None
            else:
                err_msgs = [e.get("message", "") for e in res_data.get("errors", [])]
                return None, "; ".join(err_msgs)
    except urllib.error.HTTPError as e:
        err_body = e.read().decode('utf-8', errors='replace')
        try:
            err_json = json.loads(err_body)
            err_msgs = [err.get("message", "") for err in err_json.get("errors", [])]
            return None, "; ".join(err_msgs)
        except Exception:
            return None, f"HTTP Error {e.code}: {err_body}"
    except Exception as e:
        return None, str(e)

def get_account_id():
    result, err = cf_api_request("/accounts?per_page=1")
    if err or not result:
        return None, err
    return result[0]["id"], None

def list_zones():
    result, err = cf_api_request("/zones?per_page=50&status=active")
    if err or not result:
        return [], err
    return result, None

def list_tunnels(account_id):
    result, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel?is_deleted=false&per_page=50")
    if err or not result:
        return [], err
    return result, None

def get_saved_config():
    conf = {}
    if os.path.exists(TUNNEL_CONF_FILE):
        try:
            with open(TUNNEL_CONF_FILE, 'r', encoding='utf-8') as f:
                for line in f:
                    line = line.strip()
                    if "=" in line:
                        k, v = line.split("=", 1)
                        conf[k.strip()] = v.strip('"\'')
        except Exception:
            pass
    return conf

def save_config(token=None, domain=None, ssh_domain=None, tunnel_id=None, tunnel_name=None):
    conf = get_saved_config()
    if token: conf["TUNNEL_TOKEN"] = token
    if domain: conf["TUNNEL_DOMAIN"] = domain
    if ssh_domain: conf["TUNNEL_SSH_DOMAIN"] = ssh_domain
    if tunnel_id: conf["TUNNEL_ID"] = tunnel_id
    if tunnel_name: conf["TUNNEL_NAME"] = tunnel_name
    
    os.makedirs(os.path.dirname(TUNNEL_CONF_FILE), exist_ok=True)
    with open(TUNNEL_CONF_FILE, 'w', encoding='utf-8') as f:
        for k, v in conf.items():
            f.write(f'{k}="{v}"\n')

def _live_tunnel_pids():
    pids = []
    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        try:
            with open(os.path.join(entry.path, "cmdline"), "rb") as f:
                cmd = f.read().replace(b"\0", b" ").decode(errors="ignore")
            if "cloudflared tunnel run" not in cmd:
                continue
            with open(os.path.join(entry.path, "status"), "r", encoding="utf-8", errors="ignore") as f:
                if "\nState:\tZ" in f.read():
                    continue
            pids.append(int(entry.name))
        except OSError:
            continue
    return pids

def is_tunnel_running():
    return len(_live_tunnel_pids()) > 0

def stop_tunnel():
    os.system("pkill -9 -f 'cloudflared' 2>/dev/null || true")

def start_tunnel_with_token(token):
    stop_tunnel()
    cmd = f"nohup {CLOUDFLARED_BIN} tunnel run --protocol http2 --metrics {CF_METRICS_ADDR} --token '{token}' > {TUNNEL_LOG_FILE} 2>&1 &"
    os.system(cmd)
    time.sleep(3)
    return is_tunnel_running()

def upsert_cname(zone_id, hostname, target):
    dns_records, _ = cf_api_request(f"/zones/{zone_id}/dns_records?name={hostname}&type=CNAME")
    if dns_records and len(dns_records) > 0:
        rec_id = dns_records[0]["id"]
        res, err = cf_api_request(f"/zones/{zone_id}/dns_records/{rec_id}", method="PUT", data={
            "type": "CNAME",
            "name": hostname,
            "content": target,
            "proxied": True,
            "ttl": 1
        })
        return res, err
    else:
        res, err = cf_api_request(f"/zones/{zone_id}/dns_records", method="POST", data={
            "type": "CNAME",
            "name": hostname,
            "content": target,
            "proxied": True,
            "ttl": 1
        })
        return res, err

def prompt_tunnel_name(account_id):
    saved = get_saved_config()
    default_name = saved.get("TUNNEL_NAME", "s20-server")
    
    print("\n\033[1;33m[*] CẤU HÌNH TÊN TUNNEL:\033[0m")
    tunnels, _ = list_tunnels(account_id)
    if tunnels:
        print("    Các Tunnel hiện có trên tài khoản Cloudflare:")
        for t in tunnels:
            st = "\033[1;32mhealthy\033[0m" if t.get("status") == "healthy" else "\033[1;33m" + str(t.get("status")) + "\033[0m"
            print(f"    - \033[1;36m{t['name']}\033[0m (ID: {t['id'][:8]}... | {st})")
    
    print(f"\n    Gợi ý tên mặc định: \033[1;32m{default_name}\033[0m")
    custom_name = input(f"    Nhập tên Tunnel bạn muốn đặt [Nhấn Enter để dùng '{default_name}']: ").strip()
    if not custom_name:
        custom_name = default_name
    
    # Chuẩn hóa tên (chỉ cho phép a-z, A-Z, 0-9, gạch ngang, gạch dưới)
    sanitized = re.sub(r'[^a-zA-Z0-9_-]', '-', custom_name)
    return sanitized

def auto_connect_domain():
    print_banner()
    email, token = get_cf_credentials()
    if not email or not token:
        print("\033[1;31m[LỖI] Không tìm thấy thông tin Cloudflare API trong hệ thống!\033[0m")
        print("Vui lòng vào menu DSNVPS -> Mục 26/30 để nhập email và Global API Key trước.")
        input("\nNhấn Enter để tiếp tục...")
        return

    print(f"[*] Tài khoản Cloudflare: \033[1;36m{email}\033[0m")
    print("[*] Đang tải danh sách tên miền từ Cloudflare...")
    
    account_id, err = get_account_id()
    if err:
        print(f"\033[1;31m[LỖI] Không thể kết nối Cloudflare Account: {err}\033[0m")
        input("\nNhấn Enter để tiếp tục...")
        return

    zones, err = list_zones()
    if err or not zones:
        print(f"\033[1;31m[LỖI] Không tìm thấy tên miền nào trong tài khoản: {err}\033[0m")
        input("\nNhấn Enter để tiếp tục...")
        return

    print("\n\033[1;33mDANH SÁCH TÊN MIỀN CỦA BẠN TRÊN CLOUDFLARE:\033[0m")
    for i, z in enumerate(zones, 1):
        print(f" [{i}] {z['name']}")

    try:
        idx_str = input(f"\nChọn tên miền muốn dùng [1-{len(zones)}, 0 để hủy]: ").strip()
        if not idx_str or idx_str == '0':
            return
        idx = int(idx_str) - 1
        if idx < 0 or idx >= len(zones):
            print("\033[1;31mLựa chọn không hợp lệ!\033[0m")
            time.sleep(2)
            return
    except ValueError:
        print("\033[1;31mLựa chọn không hợp lệ!\033[0m")
        time.sleep(2)
        return

    selected_zone = zones[idx]
    zone_name = selected_zone["name"]
    zone_id = selected_zone["id"]

    print(f"\nĐã chọn Domain gốc: \033[1;32m{zone_name}\033[0m")
    sub = input(f"Nhập tiền tố Subdomain cho Web [Mặc định: 'vps' -> vps.{zone_name}, hoặc '@' cho root domain]: ").strip()
    if not sub:
        sub = "vps"
    
    if sub == "@":
        full_domain = zone_name
    else:
        full_domain = f"{sub}.{zone_name}"

    # 1. Tùy chỉnh tên Tunnel
    tunnel_name = prompt_tunnel_name(account_id)

    # 2. Tùy chọn kích hoạt SSH qua tên miền
    ssh_port = get_ssh_port()
    print("\n\033[1;33m[*] CẤU HÌNH ĐỊNH TUYẾN SSH TỪ XA QUA TÊN MIỀN:\033[0m")
    enable_ssh = input(f"Bạn có muốn kích hoạt kết nối SSH (Port {ssh_port}) qua tên miền không? (Y/n) [Mặc định: y]: ").strip().lower()
    
    ssh_domain = ""
    if enable_ssh not in ['n', 'no']:
        sub_ssh = input(f"Nhập Subdomain cho SSH [Mặc định: 'ssh' -> ssh.{zone_name}]: ").strip()
        if not sub_ssh:
            sub_ssh = "ssh"
        ssh_domain = f"{sub_ssh}.{zone_name}"
        print(f"===> Tên miền SSH: \033[1;36m{ssh_domain}\033[0m (Trỏ về SSH Server nội bộ port {ssh_port})")

    print("\n\033[1;32m-------------------------------------------------------------------------\033[0m")
    print("XÁC NHẬN THÔNG TIN CẤU HÌNH:")
    print(f" - Tên Tunnel Cloudflare : \033[1;33m{tunnel_name}\033[0m")
    print(f" - Tên miền Web          : \033[1;32mhttps://{full_domain}\033[0m -> http://127.0.0.1:8080")
    if ssh_domain:
        print(f" - Tên miền SSH          : \033[1;36m{ssh_domain}\033[0m -> ssh://127.0.0.1:{ssh_port}")
    print("\033[1;32m-------------------------------------------------------------------------\033[0m")
    
    confirm = input("Xác nhận áp dụng và khởi chạy? (y/N): ").strip().lower()
    if confirm not in ['y', 'yes']:
        return

    print(f"\n[*] Đang kiểm tra/tạo Tunnel '{tunnel_name}' trên Cloudflare...")

    # Tìm tunnel cùng tên nếu có
    tunnels, _ = cf_api_request(f"/accounts/{account_id}/cfd_tunnel?name={tunnel_name}&is_deleted=false")
    tunnel_id = None
    if tunnels and len(tunnels) > 0:
        tunnel_id = tunnels[0]["id"]
        print(f"[*] Đã tìm thấy Tunnel sẵn có: {tunnel_id}")
    else:
        # Tạo tunnel mới
        secret = base64.b64encode(secrets.token_bytes(32)).decode('utf-8')
        t_res, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel", method="POST", data={
            "name": tunnel_name,
            "tunnel_secret": secret
        })
        if err or not t_res:
            print(f"\033[1;31m[LỖI] Không thể tạo Tunnel: {err}\033[0m")
            input("\nNhấn Enter để tiếp tục...")
            return
        tunnel_id = t_res["id"]
        print(f"[*] Đã tạo thành công Tunnel mới: {tunnel_id}")

    # Lấy Token của Tunnel
    tok_res, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{tunnel_id}/token")
    if err or not tok_res:
        print(f"\033[1;31m[LỖI] Không lấy được Token cho Tunnel: {err}\033[0m")
        input("\nNhấn Enter để tiếp tục...")
        return
    tunnel_token = tok_res

    # Cấu hình Ingress Rules
    print(f"[*] Đang cấu hình định tuyến Ingress cho Tunnel...")
    ingress_list = [
        {
            "hostname": full_domain,
            "service": "http://127.0.0.1:8080",
            "originRequest": {}
        }
    ]
    if ssh_domain:
        ingress_list.append({
            "hostname": ssh_domain,
            "service": f"ssh://127.0.0.1:{ssh_port}",
            "originRequest": {}
        })
    ingress_list.append({
        "service": "http_status:404"
    })
    
    ingress_config = {
        "config": {
            "ingress": ingress_list
        }
    }
    _, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{tunnel_id}/configurations", method="PUT", data=ingress_config)
    if err:
        print(f"\033[1;33m[CẢNH BÁO] Cấu hình Ingress báo lỗi: {err}\033[0m")

    # Tạo / cập nhật bản ghi DNS CNAME
    cname_target = f"{tunnel_id}.cfargotunnel.com"
    print(f"[*] Đang cập nhật DNS CNAME cho Web '{full_domain}'...")
    upsert_cname(zone_id, full_domain, cname_target)
    
    if ssh_domain:
        print(f"[*] Đang cập nhật DNS CNAME cho SSH '{ssh_domain}'...")
        upsert_cname(zone_id, ssh_domain, cname_target)

    # Lưu cấu hình vào file
    save_config(token=tunnel_token, domain=full_domain, ssh_domain=ssh_domain, tunnel_id=tunnel_id, tunnel_name=tunnel_name)

    # Khởi động dịch vụ tunnel
    print(f"[*] Đang khởi động Cloudflare Tunnel '{tunnel_name}' trên server...")
    if start_tunnel_with_token(tunnel_token):
        print("\n\033[1;32m=========================================================================\033[0m")
        print("\033[1;32m         CHÚC MỪNG: KẾT NỐI CLOUDFLARE TUNNEL THÀNH CÔNG RỰC RỠ!         \033[0m")
        print("\033[1;32m=========================================================================\033[0m")
        print(f"  Tên Tunnel : \033[1;33m{tunnel_name}\033[0m (ID: {tunnel_id})")
        print(f"  Truy cập Web: \033[1;32mhttps://{full_domain}\033[0m")
        print("  -> Không cần gõ :8080! Truy cập mạng ngoài toàn cầu chuẩn HTTPS 443.")
        
        if ssh_domain:
            print("\n  \033[1;36mKẾT NỐI SSH TỪ MẠNG NGOÀI QUA TÊN MIỀN:\033[0m")
            print(f"  Domain SSH: \033[1;36m{ssh_domain}\033[0m")
            print(f"  Lệnh kết nối từ máy tính (CMD / PowerShell / Linux / Termux):")
            print(f"  \033[1;33mssh -o \"ProxyCommand=cloudflared access ssh --hostname %h\" <username>@{ssh_domain}\033[0m")
            print("  (Hệ thống không lưu tài khoản/mật khẩu, bạn tự nhập khi đăng nhập)")
        print("\033[1;32m=========================================================================\033[0m")
    else:
        print("\033[1;31m[CẢNH BÁO] Không thể khởi động tiến trình cloudflared.\033[0m")
        print(f"Kiểm tra log tại: {TUNNEL_LOG_FILE}")

    input("\nNhấn Enter để quay lại menu...")

def show_ssh_guide():
    print_banner()
    conf = get_saved_config()
    ssh_domain = conf.get("TUNNEL_SSH_DOMAIN", "ssh.ten-mien-cua-ban.com")
    ssh_port = get_ssh_port()
    
    print("\033[1;33mHƯỚNG DẪN CHI TIẾT: KẾT NỐI SSH VÀO SERVER TỪ MẠNG NGOÀI (INTERNET)\033[0m")
    print("-------------------------------------------------------------------------")
    print("Cloudflare Tunnel bảo vệ cổng SSH tuyệt đối, không cần mở cổng Router,")
    print("vượt mọi giới hạn NAT/4G/5G bằng 2 phương pháp sau:")
    print("-------------------------------------------------------------------------")
    
    print("\n\033[1;36mCÁCH 1: DÙNG LỆNH SSH TRÊN MÁY TÍNH / LAPTOP / ĐIỆN THOẠI KHÁC\033[0m")
    print("1. Cài đặt tiện ích 'cloudflared' trên máy của bạn (chỉ làm 1 lần):")
    print("   - Trên Windows: Chạy PowerShell (Admin) gõ:")
    print("     \033[1;32mwinget install --id Cloudflare.cloudflared\033[0m")
    print("   - Trên macOS: \033[1;32mbrew install cloudflared\033[0m")
    print("   - Trên Linux / Ubuntu: \033[1;32msudo apt install cloudflared\033[0m")
    print("   - Trên Termux (điện thoại Android khác): \033[1;32mpkg install cloudflared\033[0m")
    
    print("\n2. Lệnh kết nối trực tiếp:")
    print(f"   \033[1;33mssh -o \"ProxyCommand=cloudflared access ssh --hostname %h\" <username>@{ssh_domain}\033[0m")
    
    print("\n3. MẸO: Cấu hình để chỉ cần gõ đúng 1 lệnh ngắn gọn:")
    print("   Thêm vào file ~/.ssh/config trên máy tính của bạn (Windows: C:\\Users\\<Ban>\\.ssh\\config):")
    print("   --------------------------------------------------")
    print(f"   Host {ssh_domain}")
    print(f"       HostName {ssh_domain}")
    print("       ProxyCommand cloudflared access ssh --hostname %h")
    print("   --------------------------------------------------")
    print(f"   Sau đó ở bất kỳ đâu chỉ cần gõ: \033[1;32mssh <username>@{ssh_domain}\033[0m")
    print("   (Hệ thống hoàn toàn không lưu user/pass, bạn tự nhập khi đăng nhập)")

    print("\n-------------------------------------------------------------------------")
    print("\033[1;36mCÁCH 2: SSH TRỰC TIẾP TRÊN TRÌNH DUYỆT WEB (KHÔNG CẦN CÀI GÌ TRÊN CLIENT!)\033[0m")
    print("Cloudflare Zero Trust hỗ trợ giao diện Terminal nền đen ngay trên Chrome/Safari:")
    print("1. Truy cập: \033[1;34mhttps://one.dash.cloudflare.com/\033[0m")
    print("2. Vào mục: \033[1;33mAccess\033[0m -> \033[1;33mApplications\033[0m -> Click \033[1;32mAdd an application\033[0m -> Chọn \033[1;36mSelf-hosted\033[0m.")
    print(f"3. Application name: đặt tên (ví dụ: 'SSH S20 Server')")
    print(f"   Application domain: nhập \033[1;33m{ssh_domain}\033[0m")
    print("4. Add Policy: Chọn Action = Allow, Rule = Emails, nhập email của bạn.")
    print("5. Kéo xuống mục \033[1;33mAdvanced settings\033[0m -> \033[1;33mBrowser rendering\033[0m:")
    print("   -> Tích chọn: \033[1;32mSSH\033[0m.")
    print("6. Nhấn \033[1;32mSave application\033[0m.")
    print(f"\n=> Bây giờ mở trình duyệt vào: \033[1;36mhttps://{ssh_domain}\033[0m")
    print("   Bạn sẽ có màn hình đen Terminal SSH ngay trên web, tự nhập user và mật khẩu của bạn để đăng nhập!")
    print("=========================================================================")
    input("\nNhấn Enter để quay lại menu...")

def manage_tunnels_menu():
    print_banner()
    email, token = get_cf_credentials()
    if not email or not token:
        print("\033[1;31mChưa có cấu hình Cloudflare API.\033[0m")
        time.sleep(2)
        return

    account_id, err = get_account_id()
    if err or not account_id:
        print(f"\033[1;31mLỗi lấy Account ID: {err}\033[0m")
        time.sleep(2)
        return

    tunnels, err = list_tunnels(account_id)
    if err:
        print(f"\033[1;31mLỗi lấy danh sách Tunnel: {err}\033[0m")
        time.sleep(2)
        return

    print("\033[1;33mDANH SÁCH CLOUDFLARE TUNNEL TRÊN TÀI KHOẢN:\033[0m")
    print("-------------------------------------------------------------------------")
    saved = get_saved_config()
    current_name = saved.get("TUNNEL_NAME", "")
    
    for i, t in enumerate(tunnels, 1):
        st = "\033[1;32mhealthy\033[0m" if t.get("status") == "healthy" else "\033[1;33m" + str(t.get("status")) + "\033[0m"
        is_cur = " \033[1;32m(ĐANG DÙNG TRÊN MÁY NÀY)\033[0m" if t["name"] == current_name else ""
        print(f" [{i}] Tên: \033[1;36m{t['name']}\033[0m | ID: {t['id'][:8]}... | {st}{is_cur}")
    print("-------------------------------------------------------------------------")
    print("1) Đổi tên Tunnel đang dùng thành tên mới")
    print("2) Chọn một Tunnel có sẵn ở trên để kích hoạt")
    print("3) Xóa một Tunnel không còn dùng")
    print("0) Quay lại")
    
    c = input("\nLựa chọn: ").strip()
    if c == '1':
        new_name = input("Nhập tên Tunnel mới muốn đổi: ").strip()
        if not new_name:
            return
        sanitized = re.sub(r'[^a-zA-Z0-9_-]', '-', new_name)
        saved_id = saved.get("TUNNEL_ID")
        if saved_id:
            # Update tunnel name on cloudflare
            _, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{saved_id}", method="PATCH", data={"name": sanitized})
            if err:
                print(f"\033[1;31mLỗi đổi tên trên Cloudflare: {err}\033[0m")
            else:
                save_config(tunnel_name=sanitized)
                print(f"\033[1;32mĐã đổi tên Tunnel thành: {sanitized}\033[0m")
        else:
            save_config(tunnel_name=sanitized)
            print(f"\033[1;32mĐã lưu tên Tunnel mới: {sanitized}\033[0m")
        time.sleep(2)
    elif c == '2':
        try:
            sel_idx = int(input(f"Chọn số thứ tự Tunnel muốn dùng [1-{len(tunnels)}]: ").strip()) - 1
            if 0 <= sel_idx < len(tunnels):
                t_sel = tunnels[sel_idx]
                t_id = t_sel["id"]
                t_name = t_sel["name"]
                tok_res, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{t_id}/token")
                if tok_res:
                    save_config(token=tok_res, tunnel_id=t_id, tunnel_name=t_name)
                    start_tunnel_with_token(tok_res)
                    print(f"\033[1;32mĐã chuyển và khởi chạy Tunnel: {t_name}\033[0m")
                else:
                    print(f"\033[1;31mKhông lấy được Token: {err}\033[0m")
            time.sleep(2)
        except Exception as e:
            print(f"Lỗi: {e}")
            time.sleep(2)
    elif c == '3':
        try:
            del_idx = int(input(f"Chọn số thứ tự Tunnel muốn xóa [1-{len(tunnels)}]: ").strip()) - 1
            if 0 <= del_idx < len(tunnels):
                t_del = tunnels[del_idx]
                del_name = t_del["name"]
                del_id = t_del["id"]
                confirm = input(f"Xác nhận XÓA tunnel '{del_name}' ({del_id})? (y/N): ").strip().lower()
                if confirm in ['y', 'yes']:
                    _, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{del_id}", method="DELETE")
                    if err:
                        print(f"\033[1;31mLỗi xóa: {err}\033[0m")
                    else:
                        print(f"\033[1;32mĐã xóa thành công Tunnel '{del_name}'.\033[0m")
                time.sleep(2)
        except Exception as e:
            print(f"Lỗi: {e}")
            time.sleep(2)

def manual_token_connect():
    print_banner()
    print("Nhập mã Token của Cloudflare Tunnel (lấy từ Cloudflare Zero Trust Dashboard):")
    tok = input("Token: ").strip()
    if not tok:
        print("Token không được để trống.")
        time.sleep(2)
        return
    
    tunnel_name = input("Nhập tên gợi nhớ cho Tunnel này [Mặc định: custom-tunnel]: ").strip()
    if not tunnel_name:
        tunnel_name = "custom-tunnel"

    save_config(token=tok, domain="custom-token", tunnel_name=tunnel_name)

    print("[*] Đang khởi động Cloudflare Tunnel...")
    if start_tunnel_with_token(tok):
        print("\033[1;32mCloudflare Tunnel đã khởi chạy thành công trong nền 24/7!\033[0m")
    else:
        print("\033[1;31mKhởi chạy thất bại, vui lòng kiểm tra lại token.\033[0m")
    input("\nNhấn Enter để tiếp tục...")

def quick_tunnel_test():
    print_banner()
    print("[*] Đang khởi tạo Cloudflare Quick Tunnel (không cần tài khoản, dùng ngay)...")
    stop_tunnel()
    cmd = f"nohup {CLOUDFLARED_BIN} tunnel --url http://localhost:8080 > {TUNNEL_LOG_FILE} 2>&1 &"
    os.system(cmd)
    
    print("[*] Đang lấy đường link công khai từ Cloudflare...")
    time.sleep(6)
    
    found_url = None
    if os.path.exists(TUNNEL_LOG_FILE):
        try:
            with open(TUNNEL_LOG_FILE, 'r', encoding='utf-8', errors='ignore') as f:
                for line in f:
                    if "trycloudflare.com" in line:
                        for part in line.split():
                            if "trycloudflare.com" in part:
                                found_url = part.strip('|()[]<>",')
                                break
        except Exception:
            pass

    if found_url:
        print("\033[1;32m=========================================================================\033[0m")
        print("\033[1;32m                     QUICK TUNNEL ĐÃ HOẠT ĐỘNG!                          \033[0m")
        print("\033[1;32m=========================================================================\033[0m")
        print(f" Link truy cập toàn cầu của bạn:")
        print(f" \033[1;36m{found_url}\033[0m")
        print(" Bạn có thể mở link này trên điện thoại khác hoặc từ bất kỳ đâu trên thế giới!")
        print("\033[1;32m=========================================================================\033[0m")
    else:
        print("\033[1;33mTunnel đang kết nối, vui lòng kiểm tra lại trạng thái sau vài giây.\033[0m")
    
    input("\nNhấn Enter để tiếp tục...")

def check_tunnel_status():
    print_banner()
    running = is_tunnel_running()
    conf = get_saved_config()
    print("THÔNG TIN TRẠNG THÁI CLOUDFLARE TUNNEL:")
    print("-------------------------------------------------------------------------")
    if running:
        print(" Trạng thái dịch vụ  : \033[1;32mĐANG CHẠY (ACTIVE 24/7)\033[0m")
    else:
        print(" Trạng thái dịch vụ  : \033[1;31mĐÃ DỪNG (INACTIVE)\033[0m")
    
    print(f" Tên Tunnel          : \033[1;33m{conf.get('TUNNEL_NAME', 'Chưa đặt')}\033[0m")
    print(f" Tunnel ID           : \033[1;36m{conf.get('TUNNEL_ID', 'N/A')}\033[0m")
    print(f" Tên miền Web        : \033[1;32mhttps://{conf.get('TUNNEL_DOMAIN', 'Chưa cấu hình')}\033[0m")
    if conf.get("TUNNEL_SSH_DOMAIN"):
        print(f" Tên miền SSH từ xa  : \033[1;36m{conf.get('TUNNEL_SSH_DOMAIN')}\033[0m (Port {get_ssh_port()})")
    
    if os.path.exists(TUNNEL_LOG_FILE):
        print("\nLog hoạt động gần nhất (10 dòng cuối):")
        print("-------------------------------------------------------------------------")
        os.system(f"tail -n 10 {TUNNEL_LOG_FILE} 2>/dev/null")
    print("=========================================================================")
    input("\nNhấn Enter để tiếp tục...")

def restart_or_stop_tunnel():
    print_banner()
    print("1) Khởi động lại Tunnel (Dùng cấu hình đã lưu)")
    print("2) Tắt hoàn toàn Tunnel")
    print("0) Quay lại")
    c = input("\nLựa chọn: ").strip()
    if c == '1':
        conf = get_saved_config()
        tok = conf.get("TUNNEL_TOKEN")
        if tok:
            if start_tunnel_with_token(tok):
                print("\033[1;32mĐã khởi động lại Tunnel thành công!\033[0m")
            else:
                print("\033[1;31mKhởi động lại thất bại.\033[0m")
        else:
            print("Không tìm thấy Token trong cấu hình đã lưu.")
    elif c == '2':
        stop_tunnel()
        print("\033[1;33mĐã dừng Cloudflare Tunnel.\033[0m")
    time.sleep(2)

def cli_add_domain(domain, port=8080):
    domain = domain.strip().lower()
    print(f"[*] Cloudflare Tunnel Auto-Config: Đang thêm tên miền '{domain}' (Port {port})...")
    email, token = get_cf_credentials()
    if not email or not token:
        print("[!] Bỏ qua Cloudflare Tunnel: Chưa cấu hình Email/Token trong DSNVPS.")
        return False

    account_id, err = get_account_id()
    if err or not account_id:
        print(f"[!] Lỗi kết nối tài khoản Cloudflare: {err}")
        return False

    conf = get_saved_config()
    tunnel_id = conf.get("TUNNEL_ID")
    tunnel_token = conf.get("TUNNEL_TOKEN")

    if not tunnel_id:
        tunnels, _ = list_tunnels(account_id)
        if tunnels and len(tunnels) > 0:
            tunnel_id = tunnels[0]["id"]
            tok_res, _ = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{tunnel_id}/token")
            tunnel_token = tok_res or ""
            save_config(token=tunnel_token, tunnel_id=tunnel_id, tunnel_name=tunnels[0].get("name", "s20-server"))
        else:
            print("[!] Chưa có Cloudflare Tunnel nào được tạo trên máy chủ.")
            return False

    cfg_res, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{tunnel_id}/configurations")
    ingress = []
    if cfg_res and "config" in cfg_res and "ingress" in cfg_res["config"]:
        ingress = cfg_res["config"]["ingress"]

    filtered_ingress = [r for r in ingress if r.get("service") != "http_status:404" and r.get("hostname") != domain]
    filtered_ingress.append({
        "hostname": domain,
        "service": f"http://127.0.0.1:{port}",
        "originRequest": {}
    })
    filtered_ingress.append({
        "service": "http_status:404"
    })

    _, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{tunnel_id}/configurations", method="PUT", data={"config": {"ingress": filtered_ingress}})
    if err:
        print(f"[!] Cảnh báo cấu hình Ingress: {err}")

    zones, _ = list_zones()
    matched_zone = None
    if zones:
        for z in zones:
            z_name = z["name"].lower()
            if domain == z_name or domain.endswith("." + z_name):
                if not matched_zone or len(z_name) > len(matched_zone["name"]):
                    matched_zone = z

    if matched_zone:
        cname_target = f"{tunnel_id}.cfargotunnel.com"
        print(f"[*] Đang trỏ CNAME '{domain}' -> '{cname_target}' trên Zone '{matched_zone['name']}'...")
        upsert_cname(matched_zone["id"], domain, cname_target)
        print(f"[OK] Đã tạo DNS CNAME Cloudflare cho {domain} thành công!")
    else:
        print(f"[!] Không tìm thấy Zone phù hợp trên Cloudflare cho {domain}.")

    if tunnel_token and not is_tunnel_running():
        start_tunnel_with_token(tunnel_token)

    return True

def cli_remove_domain(domain):
    domain = domain.strip().lower()
    print(f"[*] Cloudflare Tunnel Auto-Config: Đang xóa tên miền '{domain}' khỏi Tunnel...")
    email, token = get_cf_credentials()
    if not email or not token:
        return False
    account_id, err = get_account_id()
    if err or not account_id:
        return False
    conf = get_saved_config()
    tunnel_id = conf.get("TUNNEL_ID")
    if not tunnel_id:
        return False

    cfg_res, err = cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{tunnel_id}/configurations")
    if cfg_res and "config" in cfg_res and "ingress" in cfg_res["config"]:
        ingress = cfg_res["config"]["ingress"]
        filtered_ingress = [r for r in ingress if r.get("service") != "http_status:404" and r.get("hostname") != domain]
        filtered_ingress.append({"service": "http_status:404"})
        cf_api_request(f"/accounts/{account_id}/cfd_tunnel/{tunnel_id}/configurations", method="PUT", data={"config": {"ingress": filtered_ingress}})
        print(f"[OK] Đã xóa {domain} khỏi Ingress rules của Cloudflare Tunnel!")
    return True

def main():
    while True:
        clear_screen()
        print_banner()
        running_text = "\033[1;32mĐANG CHẠY (24/7)\033[0m" if is_tunnel_running() else "\033[1;31mĐANG TẮT\033[0m"
        conf = get_saved_config()
        cur_tunnel = conf.get('TUNNEL_NAME', 'Chưa chọn')
        cur_domain = conf.get('TUNNEL_DOMAIN', 'Chưa có')
        cur_ssh = conf.get('TUNNEL_SSH_DOMAIN', 'Chưa có')
        
        print(f"Trạng thái: {running_text} | Tunnel: \033[1;33m{cur_tunnel}\033[0m")
        print(f"Web Domain: \033[1;32m{cur_domain}\033[0m | SSH Domain: \033[1;36m{cur_ssh}\033[0m")
        print("-------------------------------------------------------------------------")
        print("1) Tự động kết nối Domain cho Web & SSH (Tùy chỉnh tên Tunnel)")
        print("2) Hướng dẫn & Lệnh kết nối SSH từ mạng ngoài (CLI & Web Browser)")
        print("3) Quản lý, Đổi tên & Xem danh sách Tunnel trên Cloudflare")
        print("4) Kết nối bằng mã Token thủ công (Từ Zero Trust Dashboard)")
        print("5) Tạo Quick Tunnel tạm thời (Dùng thử ngay lập tức dạng trycloudflare)")
        print("6) Kiểm tra trạng thái chi tiết & Log hoạt động Tunnel")
        print("7) Dừng / Khởi động lại Tunnel")
        print("0) Thoát ra Menu chính DSNVPS")
        print("=========================================================================")
        choice = input("Lựa chọn của bạn: ").strip()
        
        if choice == '1':
            auto_connect_domain()
        elif choice == '2':
            show_ssh_guide()
        elif choice == '3':
            manage_tunnels_menu()
        elif choice == '4':
            manual_token_connect()
        elif choice == '5':
            quick_tunnel_test()
        elif choice == '6':
            check_tunnel_status()
        elif choice == '7':
            restart_or_stop_tunnel()
        elif choice == '0':
            break

if __name__ == '__main__':
    if len(sys.argv) > 1:
        if sys.argv[1] in ['--help', '-h']:
            print("Cách dùng:")
            print("  python3 dsnvps-cloudflare-tunnel.py                        (Mở giao diện menu quản lý)")
            print("  python3 dsnvps-cloudflare-tunnel.py --add-domain <domain> [port] (Tự cấu hình Ingress & DNS CNAME)")
            print("  python3 dsnvps-cloudflare-tunnel.py --remove-domain <domain>    (Xóa domain khỏi Tunnel)")
            sys.exit(0)
        elif sys.argv[1] == '--add-domain' and len(sys.argv) > 2:
            dom = sys.argv[2]
            p = int(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3].isdigit() else 8080
            cli_add_domain(dom, p)
            sys.exit(0)
        elif sys.argv[1] == '--remove-domain' and len(sys.argv) > 2:
            dom = sys.argv[2]
            cli_remove_domain(dom)
            sys.exit(0)
    main()

