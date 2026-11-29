# Kiến Trúc Hệ Thống VMServer

VMServer sử dụng kiến trúc **2 lớp cô lập (Dual-Layer Architecture)** trên Android (và tự động chuyển sang **1 lớp bản địa** trên Linux SBC/VPS) để mang lại trải nghiệm máy chủ Linux hoàn chỉnh mà **không cần Root điện thoại**.

```mermaid
flowchart TD
    Internet["Internet / User Browser"] --> CF["Cloudflare Zero Trust Edge (TLS 1.3 / WAF)"]
    CF <-->|HTTP/2 Outbound Tunnel| CFD["cloudflared (PRoot Linux)"]
    LAN["Mạng LAN nội bộ"] -->|Port 8080 / 8085 / 4445 / 2402| Termux

    subgraph Android["Thiết Bị Android (Unrooted / Rooted)"]
        Boot["Termux:Boot (~/.termux/boot/start-server.sh)"] --> Termux["Termux Host Layer\n• termux-wake-lock\n• OpenSSH (Port 2402)\n• tmux session: vmserver\n• ADB TCP 127.0.0.1:5555"]
        Termux --> PRoot["proot-distro Linux (Ubuntu / Debian)"]
        subgraph PRoot["Linux PRoot Container"]
            CFD --> Nginx["Nginx (Port 8080)\n8G WAF + Gzip/Brotli"]
            Nginx --> PHP["PHP-FPM 8.x (127.0.0.1:9000)\nOPcache + Mobile JIT"]
            PHP --> MariaDB["MariaDB (127.0.0.1:3306)\nRAM-Scaled Buffer Pool"]
            PHP --> Dash["VMServer Web Dashboard & NAS API"]
            NAS["FileBrowser (8085) + Samba (4445)"] --> Storage["/home/nas -> /storage/emulated/0/nas"]
            PG["PostgreSQL (Optional)\nLD_PRELOAD=libshmshim.so"]
            WD["24/7 Self-Healing Watchdog\n+ DSNVPS v8.0.0-mobile"]
        end
    end
```

## Các Cơ Chế Kỹ Thuật Cốt Lõi

1. **Non-Root High-Port Mapping**:
   - Android không cho tiến trình người dùng bind cổng `< 1024`. VMServer tự động cấu hình Nginx trên `8080`, Termux SSH trên `2402`, Linux SSH trên `2022`, Web NAS trên `8085`, Samba trên `4445`.
   - `dsnvps-mobile` tự động chuyển đổi `listen 80` sang `HTTP_PORT` (8080) mỗi khi tạo website mới.
2. **PRoot Init Abstraction (`dsnvps-common.sh` + `dsnvps-systemctl-shim`)**:
   - Android PRoot không chạy `systemd` PID 1. Mọi thao tác quản lý dịch vụ đi qua `dsnvps_svc` với fallback `service` -> `/etc/init.d/` -> điều khiển tiến trình trực tiếp (`nginx -s reload`, `kill -USR2` cho PHP-FPM) và kiểm tra trạng thái bằng `pgrep`.
3. **SysV Shared Memory Shim (`libshmshim.so`)**:
   - Kernel Android hạn chế SysV `shmget/shmat` bên trong PRoot. `ubuntu/libshmshim/shm_shim.c` được biên dịch tự động thành `/usr/local/lib/libshmshim.so` ánh xạ bộ nhớ chia sẻ qua `mmap` trong `/dev/shm`, giúp PostgreSQL chạy ổn định trên điện thoại không Root.
4. **24/7 Self-Healing Watchdog (`ubuntu/watchdog.py` + `dsnvps-self-heal`)**:
   - Giám sát liên tục Nginx, PHP-FPM, MariaDB, SSH, Cloudflared, FileBrowser, Samba, Battery Daemon và dung lượng đĩa (`>= 90%` tự cắt log phình to & dọn cache apt).
   - **Tự sửa lỗi Cloudflare Tunnel (`/ready` Readiness Probe)**: Khởi chạy `cloudflared` với `--protocol http2 --metrics 127.0.0.1:20241`. Watchdog quét `/proc` (loại bỏ tiến trình zombie), kiểm tra endpoint `http://127.0.0.1:20241/ready` (`readyConnections >= 1`), tự dọn tiến trình trùng lặp và tự `SIGKILL` + khởi động lại nếu mất kết nối Edge quá 4 chu kỳ liên tiếp.
   - Cơ chế chống crash-loop (giới hạn tối đa 5 lần khởi động lại trong 15 phút) kèm khóa `fcntl.flock` chống chạy trùng Watchdog.
