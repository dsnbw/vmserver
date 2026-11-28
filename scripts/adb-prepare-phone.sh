#!/usr/bin/env bash
# ==============================================================================
# VMServer - PC-Side Android Device Preparation Helper (Linux / macOS)
# Connects via USB ADB to optimize ANY Android 7–16+ phone/tablet for 24/7 server use:
#   1. Disables Android 12+ Phantom Process Killer (prevents OS killing Termux/PRoot!)
#   2. Whitelists Termux, Termux:Boot, Termux:API from Doze/Battery Optimization
#   3. Enables ADB over TCP/5555 so the server can read real Battery & Temp locally
#   4. Optionally enables OEM battery charging protection (Samsung protect_battery)
# ==============================================================================
set -euo pipefail

command -v adb >/dev/null 2>&1 || { echo "[ERR] Cần cài đặt 'adb' (android-tools) trên máy tính trước!"; exit 1; }

echo "========================================================================="
echo "   VMServer — Tối Ưu Thiết Bị Android Chạy Server 24/7 Qua USB ADB"
echo "========================================================================="
adb devices
DEV_COUNT="$(adb devices | awk 'NR>1 && $2=="device" {c++} END{print c+0}')"
if ((DEV_COUNT == 0)); then
    echo "[ERR] Không thấy thiết bị Android nào! Hãy bật USB Debugging và bấm 'Allow' trên điện thoại."
    exit 1
fi

MODEL="$(adb shell getprop ro.product.model | tr -d '\r')"
AND_VER="$(adb shell getprop ro.build.version.release | tr -d '\r')"
echo "[INFO] Đã kết nối: ${MODEL} (Android ${AND_VER})"

echo "[1/4] Tắt Phantom Process Killer (Android 12/13/14/15/16)..."
adb shell "/system/bin/device_config set_sync_disabled_for_tests persistent" 2>/dev/null || true
adb shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647" 2>/dev/null || true
adb shell settings put global settings_enable_monitor_phantom_procs false 2>/dev/null || true

echo "[2/4] Đưa Termux, Termux:Boot & Termux:API vào danh sách miễn trừ Doze..."
for pkg in com.termux com.termux.boot com.termux.api; do
    adb shell dumpsys deviceidle whitelist "+${pkg}" >/dev/null 2>&1 || true
    adb shell cmd appops set "$pkg" RUN_IN_BACKGROUND allow >/dev/null 2>&1 || true
    adb shell cmd appops set "$pkg" RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1 || true
done

echo "[3/4] Bật ADB nội bộ trên cổng TCP 5555 (để đọc Pin/Nhiệt độ)..."
adb tcpip 5555 || true

echo "[4/4] Kích hoạt chế độ bảo vệ pin OEM (nếu thiết bị hỗ trợ)..."
adb shell settings put global protect_battery 1 2>/dev/null || true

echo "========================================================================="
echo "[OK] Hoàn tất tối ưu Android ${AND_VER} (${MODEL})!"
echo "     Bạn có thể rút cáp USB và mở Termux chạy lệnh cài đặt VMServer."
echo "========================================================================="
