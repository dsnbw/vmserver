# ==============================================================================
# VMServer - PC-Side Android Device Preparation Helper (Windows PowerShell)
# Optimizes ANY Android 7–16+ phone/tablet via USB ADB for 24/7 server stability
# ==============================================================================
$ErrorActionPreference = "Continue"

if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
    Write-Host "[ERR] Khong tim thay 'adb'. Cai nhanh bang: winget install Google.PlatformTools" -ForegroundColor Red
    exit 1
}

Write-Host "=========================================================================" -ForegroundColor Cyan
Write-Host "   VMServer - Toi Uu Thiet Bi Android Chay Server 24/7 Qua USB ADB" -ForegroundColor Yellow
Write-Host "=========================================================================" -ForegroundColor Cyan

$devs = (adb devices) | Select-String "\tdevice$"
if (-not $devs) {
    Write-Host "[ERR] Khong thay thiet bi Android nao! Hay bat USB Debugging va chap nhan ket noi." -ForegroundColor Red
    exit 1
}

$model = (adb shell getprop ro.product.model).Trim()
$andVer = (adb shell getprop ro.build.version.release).Trim()
Write-Host "[INFO] Da ket noi: $model (Android $andVer)" -ForegroundColor Green

Write-Host "[1/4] Tat Phantom Process Killer (Android 12-16+)..." -ForegroundColor Cyan
adb shell "/system/bin/device_config set_sync_disabled_for_tests persistent" 2>$null
adb shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647" 2>$null
adb shell settings put global settings_enable_monitor_phantom_procs false 2>$null

Write-Host "[2/4] Dua Termux, Termux:Boot, Termux:API vao Whitelist Doze..." -ForegroundColor Cyan
foreach ($pkg in @("com.termux", "com.termux.boot", "com.termux.api")) {
    adb shell dumpsys deviceidle whitelist "+$pkg" 2>$null | Out-Null
    adb shell cmd appops set $pkg RUN_IN_BACKGROUND allow 2>$null | Out-Null
    adb shell cmd appops set $pkg RUN_ANY_IN_BACKGROUND allow 2>$null | Out-Null
}

Write-Host "[3/4] Bat ADB noi bo cong TCP 5555 (doc Pin & Nhiet do)..." -ForegroundColor Cyan
adb tcpip 5555

Write-Host "[4/4] Bat bao ve pin OEM (neu thiet bi ho tro)..." -ForegroundColor Cyan
adb shell settings put global protect_battery 1 2>$null

Write-Host "=========================================================================" -ForegroundColor Green
Write-Host "[OK] Hoan tat toi uu $model (Android $andVer)! Co the rut cap USB va cai VMServer." -ForegroundColor Green
Write-Host "=========================================================================" -ForegroundColor Green
