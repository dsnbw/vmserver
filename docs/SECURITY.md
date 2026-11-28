# Mô Hình An Toàn & Bảo Mật VMServer

## 1. Nguyên Tắc Bảo Mật Mặc Định (Secure by Default)

1. **Tuyệt đối không có mật khẩu cố định**:
   - Mọi mật khẩu (Termux SSH, Linux root SSH, MariaDB root, Web Dashboard, Web NAS / Samba) được sinh ngẫu nhiên bằng `openssl rand` trong lần cài đặt đầu tiên.
   - Mật khẩu Dashboard lưu dưới dạng băm **bcrypt** (`password_hash(..., PASSWORD_BCRYPT)`) trong `/etc/vmserver/dashboard.json` (`chmod 640`).
   - Toàn bộ file chứa bí mật (`/root/dsnvps.conf`, `/root/.my.cnf`, `/root/vmserver-credentials.txt`, `/etc/dsnvps/cloudflare-tunnel.conf`, `/etc/dsnvps/nas.conf`, `/etc/vmserver/vmserver.conf`) đều bị khóa `chmod 600`.
2. **Bảo mật SSH Kháng Lượng Tử (Post-Quantum Cryptography)**:
   - `dsnvps harden` tự động kiểm tra OpenSSH và ưu tiên thuật toán trao đổi khóa hậu lượng tử `mlkem768x25519-sha256` và `sntrup761x25519-sha512`.
   - Khóa mật khẩu rỗng, giới hạn `MaxAuthTries 4`, `LoginGraceTime 30`, tắt `X11Forwarding`, có `sshd -t` kiểm tra và tự rollback tránh khóa nhầm quản trị viên.
3. **Zero-Trust Public Access qua Cloudflare Tunnel**:
   - Không cần mở port trên Router gia đình (NAT/DMZ = 0 cổng mở ra ngoài).
   - Mọi lưu lượng công khai đều đi qua Cloudflare Edge (chống DDoS L3/L4/L7, TLS 1.3 tự động, ẩn hoàn toàn IP nhà).
4. **Phòng Thủ Web & Ứng Dụng**:
   - **Nginx**: `server_tokens off`, tích hợp sẵn **8G Enterprise WAF**, Security Headers (`X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy`), AI Bot Blocker, chặn truy cập trực tiếp tệp cấu hình/backup (`.env`, `.git`, `.py`, `.json`, `.log`, `.sql`, `.bak`).
   - **PHP**: Mặc định tắt `expose_php`, `allow_url_include`, bật `session.cookie_httponly = 1`.
   - **Dashboard & Web NAS**: Chống CSRF trên mọi POST, giới hạn số lần đăng nhập sai (8 lần / 10 phút), danh sách trắng (allowlist) cho khởi động lại dịch vụ, chống Path Traversal (`realpath()` jail) và tải file qua `X-Accel-Redirect` nội bộ.
   - **Samba LAN**: Mặc định yêu cầu xác thực (`guest ok = no`) và chỉ bật **SMB2/SMB3** (tắt SMBv1 yếu kém).
5. **An Toàn Vật Lý & Pin Thiết Bị Di Động**:
   - Cảm biến nhiệt độ pin liên tục qua `battery_daemon.py` & `dsnvps doctor` (cảnh báo khi nhiệt độ >= 44°C).
   - Khuyến nghị bật giới hạn sạc OEM (`protect_battery=1`) hoặc dùng ổ cắm thông minh qua webhook tự ngắt sạc khi pin đạt 80% hoặc nhiệt độ cao.

## 2. Kiểm Tra Bảo Mật Định Kỳ

Chạy lệnh kiểm tra toàn diện bất cứ lúc nào:
```bash
dsnvps doctor
bash /opt/vmserver-src/scripts/security-audit.sh
```
