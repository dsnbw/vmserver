# Tương Thích Phần Cứng & Hệ Điều Hành

VMServer được thiết kế để hoạt động tự động trên dải thiết bị rộng nhất có thể mà không cần chỉnh sửa thủ công.

## 1. Phân Tầng Phần Cứng Tự Động (RAM / CPU Auto-Scaling)

Trong quá trình cài đặt (`ubuntu/provision.sh`) và tối ưu (`dsnvps optimize`), VMServer tự động đo tổng RAM và số nhân CPU:

| Mức RAM Thiết Bị | PHP-FPM `max_children` | MariaDB `innodb_buffer_pool` | PHP OPcache + JIT | Khuyến nghị Profile |
|---|---|---|---|---|
| **<= 2.5 GB** (Máy đời cũ 2016–2019) | 6 | 64 MB | OPcache chuẩn (tắt JIT để bảo vệ RAM) | `minimal` |
| **3 – 4 GB** (Máy tầm trung) | 12 | 128 MB | OPcache 64M + JIT 32M | `standard` |
| **6 – 8 GB** (Máy cận cao cấp / Tablet) | 20 | 256 MB | OPcache 128M + JIT 64M | `standard` / `full` |
| **>= 10 GB** (Flagship / Mini-PC) | 30 | 512 MB | OPcache 192M + JIT 128M | `full` |

## 2. Tương Thích Theo Phiên Bản Android & Hãng Sản Xuất (OEM)

| Phiên bản Android / OEM | Điểm cần lưu ý | Giải pháp tự động của VMServer |
|---|---|---|
| **Android 7 – 11** | Hoạt động mượt ngay, ít giết tiến trình nền | `termux-wake-lock` + miễn trừ tối ưu pin cho Termux |
| **Android 12 – 16+** | Có cơ chế **Phantom Process Killer** giới hạn 32 tiến trình con (dễ kill PRoot) | Chạy `scripts/adb-prepare-phone.ps1` (Windows) hoặc `.sh` (Linux/macOS) 1 lần duy nhất qua USB ADB |
| **Samsung (OneUI)** | Hỗ trợ `protect_battery` (giới hạn sạc 80–85%) qua ADB | `dsnvps mobile protect-on` kích hoạt bảo vệ pin 24/7 |
| **Xiaomi / Redmi / POCO (MIUI / HyperOS)** | Quản lý chạy nền gắt (MIUI Battery Saver) | Cài đặt > Ứng dụng > Termux > Bật "Tự khởi chạy" + Tiết kiệm pin: "Không hạn chế" + Khóa app trong màn hình đa nhiệm |
| **Oppo / Realme / OnePlus (ColorOS / OxygenOS)** | Tự đóng app nền sau nhiều giờ | Cho phép chạy nền + tắt tối ưu hóa pin cho Termux & Termux:Boot |
| **Thiết bị 32-bit (`armeabi-v7a`)** | Một số gói Ubuntu mới chỉ hỗ trợ 64-bit | `termux/setup-termux.sh` tự động phát hiện ABI 32-bit và chuyển sang **Debian** + tải binary `arm` / `armv7` |

## 3. Tương Thích Hệ Điều Hành Linux Bản Địa (SBC / Laptop / VPS)

Khi chạy `install.sh` trực tiếp trên Linux bản địa (không phải Termux):
- Tự nhận diện môi trường **Native Linux** (`IS_PROOT=0`).
- Tự sử dụng cổng chuẩn **HTTP 80 / HTTPS 443**, cài đặt `systemd` service cho `vmserver-watchdog` và bật đầy đủ **Kernel Sysctl BBR, ZRAM, NFTables Firewall & Fail2ban**.
- Hỗ trợ: Ubuntu 20.04–26.04+, Debian 11–13+, Armbian, Raspberry Pi OS (32/64-bit), các máy chủ VPS x86_64 & ARM64.
