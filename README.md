# VMServer — Biến Điện Thoại, Máy Tính Bảng Cũ Thành Server Hoàn Chỉnh 24/7

**VMServer** là bộ mã nguồn & trình cài đặt tự động hóa toàn diện (1 dòng lệnh) giúp tận dụng **điện thoại Android, máy tính bảng cũ** (không cần Root!) hoặc **mini-PC / Raspberry Pi / SBC / laptop cũ** thành một máy chủ gia đình & web server thực thụ hoạt động bền bỉ 24/7:

- **LEMP Stack đầy đủ**: Nginx + PHP-FPM (tự nhận bản mới nhất 8.x) + MariaDB, tự động tinh chỉnh theo RAM/CPU thực tế của từng thiết bị.
- **DSNVPS v8.0.0-mobile tích hợp sẵn**: Menu quản trị 46 nhóm tính năng & CLI (`dsnvps doctor`, `dsnvps heal`, `dsnvps harden`, `dsnvps optimize`, `dsnvps tunnel`, `dsnvps nas`, `dsnvps mobile`, `dsnvps top`).
- **Cloudflare Zero Trust Tunnel**: Public website & SSH ra Internet qua HTTPS chuẩn (443) **không cần mở port router, không cần IP tĩnh, không cần quyền Root Android**.
- **Web NAS & Samba LAN**: Truy cập bộ nhớ máy qua trình duyệt (FileBrowser + Web Dashboard X-Accel-Redirect) và chia sẻ mạng nội bộ SMB2/SMB3.
- **Web Dashboard PWA**: Giao diện điều khiển hiện đại theo dõi CPU/RAM/Disk, Pin & Nhiệt độ thiết bị, trạng thái dịch vụ và trình duyệt tệp NAS tích hợp.
- **PostgreSQL trên Android PRoot**: Tích hợp sẵn `libshmshim.so` giả lập SysV Shared Memory giúp chạy PostgreSQL mượt mà trên Android không Root.
- **Tự phục hồi 24/7 (Self-Healing Watchdog)** & **Bảo mật cấp doanh nghiệp**: Giám sát LEMP + **tự sửa lỗi Cloudflare Tunnel** qua metrics readiness probe (`127.0.0.1:20241/ready`, tự phát hiện treo/mất kết nối Edge/zombie để khởi động lại), SSH kháng lượng tử (Post-Quantum KEX), 8G WAF, PHP Security Baseline, MariaDB lock, 100% mật khẩu sinh ngẫu nhiên an toàn (`chmod 600`).

---

## 1. Cài Đặt Nhanh (1 Dòng Lệnh — Tự Động Hóa Tối Đa)

### Trên Điện Thoại / Máy Tính Bảng Android (qua Termux — Không cần Root)

1. Cài **Termux** (khuyến nghị bản [F-Droid / GitHub](https://github.com/termux/termux-app/releases), không dùng bản cũ trên Play Store) và **Termux:Boot** (để tự khởi động lại server khi máy bật nguồn).
2. *(Khuyên dùng cho Android 12–16)* Cắm cáp USB vào máy tính và chạy 1 lần script tối ưu Android (tắt Phantom Process Killer, miễn trừ Doze, bật ADB nội bộ 5555 để đọc Pin/Nhiệt độ):
   - **Windows PowerShell**: `.\scripts\adb-prepare-phone.ps1`
   - **Linux / macOS**: `bash scripts/adb-prepare-phone.sh`
3. Mở **Termux** trên điện thoại và dán 1 dòng lệnh duy nhất:

```bash
pkg install -y curl && curl -sSL https://raw.githubusercontent.com/dsnbw/vmserver/main/install.sh | bash
```

Hoặc cài đặt **Zero-Touch 100% tự động** với tùy chọn tùy biến:

```bash
curl -sSL https://raw.githubusercontent.com/dsnbw/vmserver/main/install.sh | bash -s -- --auto --profile standard
```

### Trên Linux SBC / Raspberry Pi / Armbian / Laptop Cũ / VPS

```bash
curl -sSL https://raw.githubusercontent.com/dsnbw/vmserver/main/install.sh | sudo bash -s -- --auto
```

---

## 2. Chế Độ Cài Đặt Theo Cấu Hình Phần Cứng (Profiles)

| Profile | Phần cứng phù hợp | Thành phần cài đặt |
|---|---|---|
| `--profile minimal` | Điện thoại / Tablet cũ **1–2 GB RAM**, ARMv7/ARM64 | LEMP (Nginx + PHP-FPM + MariaDB) + DSNVPS v8.0.0-mobile + Watchdog 24/7 |
| `--profile standard` *(mặc định)* | Thiết bị **3–6 GB RAM**, ARM64/x86_64 | Minimal + Web Dashboard PWA + Web NAS (FileBrowser) + Samba LAN + Cloudflared |
| `--profile full` | Flagship / Tablet / Mini-PC **6–12+ GB RAM** | Standard + Node.js LTS + Python3 + PostgreSQL (kèm `libshmshim.so` cho PRoot) |

Các tùy chọn dòng lệnh khác:
```text
--distro ubuntu|debian     Hệ điều hành Linux PRoot trên Android (tự chọn Debian cho máy 32-bit ARMv7)
--http-port <port>         Cổng HTTP nội bộ (mặc định 8080 trên Mobile PRoot, 80 trên Linux gốc)
--ssh-port <port>          Cổng SSH Termux (mặc định 2402)
--ubuntu-ssh-port <port>   Cổng SSH bên trong Linux container (mặc định 2022)
--nas-port <port>          Cổng Web NAS FileBrowser (mặc định 8085)
--smb-port <port>          Cổng Samba chia sẻ mạng LAN (mặc định 4445)
--with-postgres            Cài thêm PostgreSQL + biên dịch libshmshim.so
--cf-token <token>         Cấu hình sẵn Cloudflare Zero Trust Tunnel Token
```

---

## 3. Tương Thích Phần Cứng & Hệ Điều Hành

| Nền tảng | Phiên bản hỗ trợ | Kiến trúc CPU | Ghi chú |
|---|---|---|---|
| **Android (Unrooted / Rooted)** | Android 7.0 – 16+ | `arm64-v8a` (`aarch64`), `armeabi-v7a` (`armhf`), `x86_64` | Samsung, Xiaomi/Redmi/POCO, Pixel, Oppo/OnePlus, Vivo, Huawei, Android TV Box |
| **Ubuntu / Debian / Armbian / RPi OS** | Ubuntu 20.04–26.04+, Debian 11–13+ | `aarch64`, `armv7l`, `x86_64` | Tự động dùng cổng chuẩn 80/443 và systemd trên Linux gốc |

Xem chi tiết tương thích theo từng hãng điện thoại tại [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

---

## 4. Lệnh Quản Trị Nhanh Sau Khi Cài Đặt

Sau khi cài xong, toàn bộ mật khẩu sinh ngẫu nhiên được lưu an toàn (`chmod 600`) tại:
- Termux: `~/.vmserver-credentials.txt`
- Linux: `/root/vmserver-credentials.txt`

Các lệnh quản trị nhanh (dùng được ngay từ Termux hoặc bên trong shell Linux):

```bash
dsnvps               # Mở Menu quản trị toàn diện (46 nhóm tính năng)
dsnvps doctor        # Khám sức khỏe, pin/nhiệt độ & kiểm tra bảo mật toàn hệ thống
dsnvps heal          # Tự động sửa lỗi dịch vụ, Nginx, MariaDB, Tunnel, dọn tiến trình treo
dsnvps harden        # Gia cố bảo mật 1-Click (SSH PQC, 8G WAF, PHP Baseline, MariaDB Lock)
dsnvps optimize      # Tối ưu tự động theo RAM/CPU thực tế (Mobile-safe & VPS Turbo)
dsnvps tunnel        # Quản lý Cloudflare Zero Trust Tunnel (gắn tên miền HTTPS & SSH từ xa)
dsnvps nas           # Quản lý NAS Storage (FileBrowser Web NAS + Samba LAN + Quota)
dsnvps mobile        # Xem Pin, Nhiệt độ, ADB 5555 & Bảo vệ pin OEM
dsnvps status        # Xem nhanh trạng thái tài nguyên & dịch vụ
dsnvps top           # Giám sát tài nguyên Real-time (WTOP)
dsnvps list          # Liệt kê danh sách website đang chạy
dsnvps help          # Xem toàn bộ lệnh CLI
```

---

## 5. Bảo Mật & Kiến Trúc

- **Không có mật khẩu mặc định / không cứng hóa bí mật**: Mọi tài khoản (Termux SSH, Linux root SSH, MariaDB root, Web Dashboard bcrypt, Web NAS/Samba) đều được sinh ngẫu nhiên mật mã học (`openssl rand`) khi cài đặt và khóa quyền `chmod 600`.
- **An toàn mạng không cần mở cổng Router**: Dịch vụ web lắng nghe trên cổng cao (`8080`) và public qua **Cloudflare Zero Trust Tunnel (HTTP/2)** với TLS 1.3 tự động tại Edge.
- **Chống tấn công & gia cố chuẩn**: OpenSSH Post-Quantum KEX (`mlkem768x25519-sha256` / `sntrup761x25519-sha512`), 8G Enterprise WAF, CSRF & rate-limit đăng nhập Dashboard, phòng chống Path Traversal trên NAS (`realpath` jail + `X-Accel-Redirect`).
- **Bảo vệ phần cứng & pin 24/7**: Tự giới hạn RAM cho PHP-FPM & MariaDB tránh Android LMKD giết tiến trình, dọn log tự động giảm hao mòn bộ nhớ Flash, hỗ trợ `protect_battery` OEM & webhook ổ cắm thông minh tự ngắt sạc khi nóng/đầy.

Xem thêm:
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — Kiến trúc hệ thống 2 lớp & cơ chế Self-Healing
- [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) — Tương thích thiết bị & xử lý đặc thù Android OEM
- [docs/SECURITY.md](docs/SECURITY.md) — Mô hình bảo mật & khuyến nghị vận hành 24/7

---

## Giấy Phép

Phát hành theo giấy phép **MIT License**. Xem tệp [LICENSE](LICENSE).
