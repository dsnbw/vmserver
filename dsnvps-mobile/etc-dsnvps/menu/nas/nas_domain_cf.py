#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
DSNVPS NAS - Cloudflare Tunnel Domain Manager for Web NAS
Automates Ingress rule addition/removal and DNS CNAME management
"""

import os
import sys
import json
import urllib.request
import urllib.error

CF_CONFIG_FILE = "/etc/dsnvps/ssl-cloudflare-api-global.conf"
TUNNEL_CONF_FILE = "/etc/dsnvps/cloudflare-tunnel.conf"
NAS_CONF_FILE = "/etc/dsnvps/nas.conf"

def get_cf_credentials():
    email = None
    token = None
    if os.path.exists(CF_CONFIG_FILE):
        with open(CF_CONFIG_FILE, 'r', encoding='utf-8') as f:
            for line in f:
                line = line.strip()
                if line.startswith("global_ssl_api_email="):
                    email = line.split("=", 1)[1].strip('"\'')
                elif line.startswith("global_ssl_api_token="):
                    token = line.split("=", 1)[1].strip('"\'')
    return email, token

def cf_api_request(endpoint, method="GET", data=None):
    email, token = get_cf_credentials()
    if not email or not token:
        return None, "Chưa cấu hình Cloudflare API Email/Token trong DSNVPS (/etc/dsnvps/ssl-cloudflare-api-global.conf)!"
    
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

def get_tunnel_info():
    conf = {}
    if os.path.exists(TUNNEL_CONF_FILE):
        with open(TUNNEL_CONF_FILE, 'r', encoding='utf-8') as f:
            for line in f:
                line = line.strip()
                if "=" in line:
                    k, v = line.split("=", 1)
                    conf[k.strip()] = v.strip('"\'')
    return conf

def get_account_id():
    res, err = cf_api_request("/accounts?per_page=1")
    if err or not res:
        return None, err
    return res[0]["id"], None

def list_zones():
    res, err = cf_api_request("/zones?per_page=50&status=active")
    if err or not res:
        return [], err
    return res, None

def find_zone_for_domain(domain, zones):
    parts = domain.lower().split('.')
    for i in range(len(parts) - 1):
        candidate = '.'.join(parts[i:])
        for z in zones:
            if z['name'].lower() == candidate:
                return z
    return None

def set_nas_domain(domain, nas_port=8085):
    domain = domain.strip().lower()
    if not domain:
        print("Lỗi: Domain không được để trống!")
        return False

    tunnel_info = get_tunnel_info()
    tunnel_id = tunnel_info.get("TUNNEL_ID")
    if not tunnel_id:
        print("Lỗi: Không tìm thấy Tunnel ID trong /etc/dsnvps/cloudflare-tunnel.conf!")
        return False

    acc_id, err = get_account_id()
    if err or not acc_id:
        print(f"Lỗi: Không kết nối được tài khoản Cloudflare: {err}")
        return False

    zones, err = list_zones()
    if err or not zones:
        print(f"Lỗi: Không lấy được danh sách Zone từ Cloudflare: {err}")
        return False

    zone = find_zone_for_domain(domain, zones)
    if not zone:
        print(f"Lỗi: Tên miền '{domain}' không thuộc bất kỳ Zone nào trên tài khoản Cloudflare của bạn!")
        return False

    zone_id = zone['id']
    print(f"[*] Zone tìm thấy: {zone['name']} (ID: {zone_id})")

    # 1. Update Ingress configuration
    print(f"[*] Cập nhật Ingress Rule cho Tunnel {tunnel_id} -> {domain} : {nas_port}...")
    cfg_res, err = cf_api_request(f"/accounts/{acc_id}/cfd_tunnel/{tunnel_id}/configurations")
    if err or not cfg_res:
        print(f"Lỗi: Không lấy được cấu hình Tunnel Ingress: {err}")
        return False

    cfg = cfg_res.get("config", {})
    ingress = cfg.get("ingress", [])

    new_ingress = [r for r in ingress if r.get("hostname") != domain and r.get("service") != "http_status:404"]

    new_ingress.append({
        "hostname": domain,
        "service": f"http://127.0.0.1:{nas_port}",
        "originRequest": {}
    })

    new_ingress.append({
        "service": "http_status:404"
    })

    cfg["ingress"] = new_ingress
    _, err = cf_api_request(f"/accounts/{acc_id}/cfd_tunnel/{tunnel_id}/configurations", method="PUT", data={"config": cfg})
    if err:
        print(f"Lỗi: Không thể cập nhật Ingress: {err}")
        return False

    # 2. Upsert CNAME DNS record
    cname_target = f"{tunnel_id}.cfargotunnel.com"
    print(f"[*] Đang cập nhật bản ghi DNS CNAME {domain} -> {cname_target} (Proxied)...")
    records, _ = cf_api_request(f"/zones/{zone_id}/dns_records?name={domain}&type=CNAME")

    if records and len(records) > 0:
        rec_id = records[0]["id"]
        _, err = cf_api_request(f"/zones/{zone_id}/dns_records/{rec_id}", method="PUT", data={
            "type": "CNAME",
            "name": domain,
            "content": cname_target,
            "proxied": True,
            "ttl": 1
        })
    else:
        _, err = cf_api_request(f"/zones/{zone_id}/dns_records", method="POST", data={
            "type": "CNAME",
            "name": domain,
            "content": cname_target,
            "proxied": True,
            "ttl": 1
        })

    if err:
        print(f"Cảnh báo DNS: {err}")

    # 3. Update nas.conf
    conf_lines = []
    has_domain = False
    if os.path.exists(NAS_CONF_FILE):
        with open(NAS_CONF_FILE, 'r', encoding='utf-8') as f:
            for line in f:
                if line.startswith("NAS_DOMAIN="):
                    conf_lines.append(f'NAS_DOMAIN="{domain}"\n')
                    has_domain = True
                else:
                    conf_lines.append(line)
    if not has_domain:
        conf_lines.append(f'NAS_DOMAIN="{domain}"\n')

    with open(NAS_CONF_FILE, 'w', encoding='utf-8') as f:
        f.writelines(conf_lines)

    print(f"=========================================================================")
    print(f"✓ THIẾT LẬP DOMAIN NAS THÀNH CÔNG: https://{domain}")
    print(f" - Địa chỉ truy cập từ xa: https://{domain}")
    print(f" - Cổng nội bộ:            http://127.0.0.1:{nas_port}")
    print(f" - Bảo mật SSL:            Cloudflare Universal SSL (Tự động)")
    print(f"=========================================================================")
    return True

if __name__ == '__main__':
    if len(sys.argv) > 2 and sys.argv[1] == "set":
        set_nas_domain(sys.argv[2])
    elif len(sys.argv) > 1 and sys.argv[1] == "get":
        if os.path.exists(NAS_CONF_FILE):
            with open(NAS_CONF_FILE, 'r', encoding='utf-8') as f:
                for line in f:
                    if line.startswith("NAS_DOMAIN="):
                        print(line.split("=", 1)[1].strip('"\'\n'))
                        sys.exit(0)
        print("Chưa cấu hình")
    else:
        print("Sử dụng: python3 nas_domain_cf.py set <domain> | get")
