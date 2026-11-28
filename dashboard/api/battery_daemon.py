#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
VMServer - Cross-OEM Battery & Thermal Telemetry Daemon
Reads real battery percentage, temperature, and charging state from:
  1. Android ADB (127.0.0.1:5555) dumpsys battery
  2. Termux:API (termux-battery-status)
  3. Linux sysfs (/sys/class/power_supply/battery or BAT0/BAT1)
Supports optional Smart Plug webhook control for 24/7 battery longevity!
"""

import os
import re
import json
import time
import shutil
import subprocess
import urllib.request
from pathlib import Path

STATE_DIR = Path("/var/lib/vmserver")
STATE_DIR.mkdir(parents=True, exist_ok=True)
STATE_FILE = STATE_DIR / "battery_state.json"
CONFIG_FILE = Path("/etc/vmserver/battery_config.json")
ADB_SERIAL = os.environ.get("ANDROID_SERIAL", "127.0.0.1:5555")


def read_adb_battery():
    if not shutil.which("adb"):
        return None
    try:
        out = subprocess.check_output(
            ["adb", "-s", ADB_SERIAL, "shell", "dumpsys", "battery"],
            stderr=subprocess.DEVNULL,
            timeout=4,
        ).decode("utf-8", errors="ignore")
        if "level:" not in out:
            return None
        m_lvl = re.search(r"level:\s*(\d+)", out)
        m_tmp = re.search(r"temperature:\s*(\d+)", out)
        m_st = re.search(r"status:\s*(\d+)", out)
        ac = "AC powered: true" in out
        usb = "USB powered: true" in out
        st_map = {"2": "Charging", "3": "Discharging", "4": "Not charging", "5": "Full"}
        st = st_map.get(m_st.group(1) if m_st else "", "Unknown")
        if ac:
            st += " (AC)"
        elif usb:
            st += " (USB)"
        return {
            "level": int(m_lvl.group(1)) if m_lvl else None,
            "temperature": round(int(m_tmp.group(1)) / 10.0, 1) if m_tmp else None,
            "status": st,
            "ac_powered": ac,
            "source": "adb",
        }
    except Exception:
        return None


def read_termux_battery():
    tb = shutil.which("termux-battery-status") or "/data/data/com.termux/files/usr/bin/termux-battery-status"
    if not os.path.exists(tb):
        return None
    try:
        out = subprocess.check_output([tb], stderr=subprocess.DEVNULL, timeout=4).decode("utf-8", errors="ignore")
        d = json.loads(out)
        return {
            "level": d.get("percentage"),
            "temperature": round(float(d.get("temperature", 0)), 1) if "temperature" in d else None,
            "status": d.get("status", "Unknown"),
            "ac_powered": d.get("plugged", "UNPLUGGED") != "UNPLUGGED",
            "source": "termux-api",
        }
    except Exception:
        return None


def read_sysfs_battery():
    for base in ("/sys/class/power_supply/battery", "/sys/class/power_supply/BAT0", "/sys/class/power_supply/BAT1"):
        cap = Path(base) / "capacity"
        if cap.exists():
            try:
                lvl = int(cap.read_text().strip())
                st_p = Path(base) / "status"
                st = st_p.read_text().strip() if st_p.exists() else "Unknown"
                tmp_p = Path(base) / "temp"
                tmp = round(int(tmp_p.read_text().strip()) / 10.0, 1) if tmp_p.exists() else None
                return {"level": lvl, "temperature": tmp, "status": st, "ac_powered": st == "Charging", "source": "sysfs"}
            except Exception:
                continue
    return None


def maybe_trigger_webhook(state: dict):
    if not CONFIG_FILE.exists():
        return
    try:
        cfg = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
        if not cfg.get("webhook_enabled"):
            return
        lvl = state.get("level")
        tmp = state.get("temperature") or 0
        min_pct = int(cfg.get("charge_min_pct", 30))
        max_pct = int(cfg.get("charge_max_pct", 80))
        max_temp = float(cfg.get("max_temp_c", 43.0))
        url = None
        if tmp >= max_temp or (lvl is not None and lvl >= max_pct):
            url = cfg.get("webhook_off_url")
        elif lvl is not None and lvl <= min_pct:
            url = cfg.get("webhook_on_url")
        if url and url.startswith(("http://", "https://")):
            urllib.request.urlopen(urllib.request.Request(url, method="POST"), timeout=5).read()
    except Exception:
        pass


def main():
    while True:
        data = read_adb_battery() or read_termux_battery() or read_sysfs_battery() or {
            "level": None, "temperature": None, "status": "Unavailable", "ac_powered": None, "source": "none"
        }
        data["ts"] = int(time.time())
        tmp = STATE_FILE.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
        tmp.replace(STATE_FILE)
        maybe_trigger_webhook(data)
        time.sleep(30)


if __name__ == "__main__":
    main()
