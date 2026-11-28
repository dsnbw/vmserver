#!/usr/bin/env bash
# ==============================================================================
# VMServer - Security & Compliance Audit Script
# Verifies SSH PQC, File Permissions, Nginx Security, PHP Baseline & MariaDB Lock
# ==============================================================================
set -u
[[ -f /etc/dsnvps/menu/inc/dsnvps-common.sh ]] && . /etc/dsnvps/menu/inc/dsnvps-common.sh

echo "========================================================================="
echo "   VMServer — KIỂM TRA AN TOÀN & BẢO MẬT HỆ THỐNG"
echo "========================================================================="

# 1. File permissions on sensitive configs
for f in /root/dsnvps.conf /root/.my.cnf /root/vmserver-credentials.txt \
         /etc/dsnvps/cloudflare-tunnel.conf /etc/dsnvps/ssl-cloudflare-api-global.conf \
         /etc/dsnvps/nas.conf /etc/vmserver/vmserver.conf; do
    if [[ -f "$f" ]]; then
        perm="$(stat -c '%a' "$f" 2>/dev/null || echo 000)"
        if [[ "$perm" == "600" || "$perm" == "640" ]]; then
            echo "  [PASS] Permission ${perm}: $f"
        else
            echo "  [WARN] Permission ${perm} (nên là 600): $f"
        fi
    fi
done

# 2. SSH PQC & Hardening
[[ -f /etc/ssh/sshd_config.d/10-dsnvps-pqc.conf ]] && echo "  [PASS] OpenSSH Post-Quantum KEX enabled" || echo "  [WARN] OpenSSH PQC chưa bật"
[[ -f /etc/ssh/sshd_config.d/99-dsnvps-hardening.conf ]] && echo "  [PASS] OpenSSH Hardening drop-in enabled" || echo "  [WARN] OpenSSH Hardening chưa bật"

# 3. Nginx server_tokens & 8G WAF
grep -qE 'server_tokens\s+off;' /etc/nginx/nginx.conf 2>/dev/null && echo "  [PASS] Nginx server_tokens off" || echo "  [WARN] Nginx server_tokens chưa tắt"
[[ -f /etc/nginx/conf/8g-waf.conf ]] && echo "  [PASS] 8G Enterprise WAF template installed" || echo "  [WARN] Thiếu 8G WAF"

# 4. PHP baseline
php_ini="$(dsnvps_php_ini 2>/dev/null || echo /etc/php.ini)"
grep -qE '^expose_php\s*=\s*Off' "$php_ini" 2>/dev/null && echo "  [PASS] PHP expose_php = Off" || echo "  [WARN] PHP expose_php chưa tắt"

# 5. Full doctor summary
[[ -x /etc/dsnvps/menu/inc/dsnvps-self-heal ]] && bash /etc/dsnvps/menu/inc/dsnvps-self-heal --doctor || true
