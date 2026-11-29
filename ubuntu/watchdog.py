#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
VMServer 24/7 Self-Healing Watchdog Daemon
Continuously supervises LEMP, Cloudflared (with HTTP/2 + /ready metrics probe),
Web NAS, Samba, Battery/Thermal Guard, and disk hygiene across Android PRoot & Linux.
"""

import os
import sys
import time
import json
import fcntl
import signal
import shutil
import subprocess
import urllib.request
from pathlib import Path

LOG_DIR = Path("/var/log/vmserver")
STATE_DIR = Path("/var/lib/vmserver")
LOG_DIR.mkdir(parents=True, exist_ok=True)
STATE_DIR.mkdir(parents=True, exist_ok=True)

CHECK_INTERVAL = 15
DISK_WARN_PCT = 90
CF_METRICS_ADDR = os.environ.get("CF_METRICS_ADDR", "127.0.0.1:20241")
CF_METRICS_URL = f"http://{CF_METRICS_ADDR}/ready"
CF_UNHEALTHY_LIMIT = 4

RESTART_HISTORY = {}
_cf_unhealthy_streak = 0


def log(msg: str):
    ts = time.strftime("%Y-%m-%d %H:%M:%S")
    print(f"[{ts}] [Watchdog] {msg}", flush=True)


def can_restart(name: str, max_in_15m: int = 5) -> bool:
    now = time.time()
    hist = [t for t in RESTART_HISTORY.get(name, []) if now - t < 900]
    if len(hist) >= max_in_15m:
        RESTART_HISTORY[name] = hist
        return False
    hist.append(now)
    RESTART_HISTORY[name] = hist
    return True


def pgrep_pids(pattern: str):
    try:
        out = subprocess.check_output(["pgrep", "-f", pattern], stderr=subprocess.DEVNULL).decode()
        me = os.getpid()
        return [int(x) for x in out.split() if x.isdigit() and int(x) != me]
    except Exception:
        return []


def is_running(pattern: str) -> bool:
    return len(pgrep_pids(pattern)) > 0


def run_cmd(cmd: str):
    subprocess.run(["bash", "-c", cmd], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def _live_cloudflared_pids():
    """Return non-zombie PIDs currently running cloudflared tunnel."""
    pids = []
    for entry in Path("/proc").glob("[0-9]*"):
        try:
            cmdline = entry.joinpath("cmdline").read_bytes().replace(b"\0", b" ").decode(errors="ignore")
            if "cloudflared tunnel run" not in cmdline:
                continue
            status = entry.joinpath("status").read_text(errors="ignore")
            if "\nState:\tZ" in status:
                continue
            pids.append(int(entry.name))
        except OSError:
            continue
    return sorted(pids)


def _cloudflared_ready(timeout: float = 3.0):
    """Return (is_ready, ready_connections) from cloudflared /ready metrics endpoint."""
    try:
        with urllib.request.urlopen(CF_METRICS_URL, timeout=timeout) as resp:
            if resp.status != 200:
                return False, 0
            data = json.loads(resp.read().decode("utf-8", errors="replace"))
            conns = int(data.get("readyConnections", 0))
            return conns >= 1, conns
    except Exception:
        return False, 0


def ensure_lemp():
    # Nginx
    if shutil.which("nginx") and not is_running("nginx: master process"):
        if can_restart("nginx"):
            log("Nginx stopped -> running syntax check & restarting...")
            res = subprocess.run(["nginx", "-t"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if res.returncode == 0:
                run_cmd("service nginx start || /usr/sbin/nginx")
            else:
                run_cmd("/etc/dsnvps/menu/inc/dsnvps-self-heal --heal")

    # PHP-FPM
    if shutil.which("php") and not is_running("php-fpm: master process"):
        if can_restart("php-fpm"):
            log("PHP-FPM stopped -> restarting...")
            run_cmd(". /etc/dsnvps/menu/inc/dsnvps-common.sh && dsnvps_svc start php")

    # MariaDB
    if (shutil.which("mariadbd") or shutil.which("mysqld")) and not is_running("mariadbd|mysqld"):
        if can_restart("mariadb"):
            log("MariaDB stopped -> restarting...")
            run_cmd("mkdir -p /run/mysqld && chown -R mysql:mysql /run/mysqld 2>/dev/null; service mariadb start || service mysql start")

    # OpenSSH (container SSH)
    if shutil.which("sshd") and not is_running("sshd:"):
        if can_restart("sshd"):
            run_cmd("mkdir -p /run/sshd && service ssh start")


def ensure_cloudflared():
    """Ensure a single healthy cloudflared process is running and connected to Cloudflare Edge."""
    global _cf_unhealthy_streak
    conf = Path("/etc/dsnvps/cloudflare-tunnel.conf")
    bin_p = Path("/usr/local/bin/cloudflared")
    if not (conf.exists() and bin_p.exists()):
        return

    pids = _live_cloudflared_pids()
    if len(pids) > 1:
        log(f"Detected {len(pids)} duplicate cloudflared instances (PIDs={pids}) -> trimming extras...")
        for p in pids[1:]:
            try:
                os.kill(p, signal.SIGTERM)
            except OSError:
                pass
        pids = pids[:1]

    if pids:
        ready, _ = _cloudflared_ready()
        if ready:
            _cf_unhealthy_streak = 0
            return
        _cf_unhealthy_streak += 1
        if _cf_unhealthy_streak < CF_UNHEALTHY_LIMIT:
            return
        if not can_restart("cloudflared"):
            return
        log(f"Cloudflare Tunnel unhealthy for {_cf_unhealthy_streak} checks (PIDs={pids}). Killing and restarting...")
        for pid in pids:
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
        time.sleep(1)
    elif not can_restart("cloudflared"):
        return

    _cf_unhealthy_streak = 0
    token = ""
    try:
        for line in conf.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.strip().startswith("TUNNEL_TOKEN="):
                token = line.split("=", 1)[1].strip().strip('"').strip("'")
    except Exception:
        pass
    if token:
        log(f"Launching 'cloudflared' (HTTP/2, metrics={CF_METRICS_ADDR})...")
        run_cmd(
            f"nohup /usr/local/bin/cloudflared tunnel run --protocol http2 "
            f"--metrics {CF_METRICS_ADDR} --token '{token}' </dev/null >/var/log/cloudflared.log 2>&1 &"
        )
        time.sleep(2)


def ensure_nas():
    nas_conf = Path("/etc/dsnvps/nas.conf")
    if not nas_conf.exists():
        return
    if Path("/usr/local/bin/filebrowser").exists() and not is_running("filebrowser"):
        if can_restart("filebrowser") and Path("/etc/dsnvps/autostart_nas.sh").exists():
            log("Web NAS (FileBrowser) stopped -> restarting...")
            run_cmd("bash /etc/dsnvps/autostart_nas.sh")
    if shutil.which("smbd") and not is_running("smbd"):
        if can_restart("smbd"):
            log("Samba (smbd) stopped -> restarting...")
            run_cmd("smbd -D")


def ensure_battery_daemon():
    bd = Path("/var/www/html/api/battery_daemon.py")
    if bd.exists() and not is_running("battery_daemon.py"):
        if can_restart("battery_daemon"):
            log("Battery telemetry daemon stopped -> starting...")
            run_cmd(f"nohup python3 -u '{bd}' </dev/null >'{LOG_DIR}/battery_daemon.log' 2>&1 &")


def ensure_disk_hygiene():
    try:
        usage = shutil.disk_usage("/")
        pct = int((usage.used / usage.total) * 100)
        if pct >= DISK_WARN_PCT:
            log(f"Disk usage critical ({pct}%) -> truncating oversized logs & cleaning apt cache...")
            for log_root in (Path("/var/log"), Path("/var/log/nginx"), LOG_DIR):
                if not log_root.exists():
                    continue
                for f in log_root.glob("*.log"):
                    try:
                        if f.stat().st_size > 50 * 1024 * 1024:
                            f.write_text("")
                    except OSError:
                        pass
            run_cmd("apt-get clean >/dev/null 2>&1 || true")
    except Exception:
        pass


def write_heartbeat():
    cf_ready, cf_conns = _cloudflared_ready(timeout=1.5)
    hb = {
        "ts": int(time.time()),
        "nginx": is_running("nginx: master process"),
        "php_fpm": is_running("php-fpm: master process"),
        "mariadb": is_running("mariadbd|mysqld"),
        "cloudflared": len(_live_cloudflared_pids()) > 0,
        "cloudflared_ready": cf_ready,
        "cloudflared_connections": cf_conns,
        "filebrowser": is_running("filebrowser"),
        "smbd": is_running("smbd"),
        "postgres": is_running("postgres -D"),
    }
    tmp = STATE_DIR / "watchdog_status.json.tmp"
    dst = STATE_DIR / "watchdog_status.json"
    tmp.write_text(json.dumps(hb, indent=2), encoding="utf-8")
    tmp.replace(dst)


def run_once():
    ensure_lemp()
    ensure_cloudflared()
    ensure_nas()
    ensure_battery_daemon()
    ensure_disk_hygiene()
    write_heartbeat()


def main():
    lock_file = open("/tmp/vmserver_watchdog.lock", "w")
    try:
        fcntl.flock(lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return

    log("VMServer 24/7 Watchdog initialized.")
    tick = 0
    while True:
        try:
            ensure_lemp()
            ensure_cloudflared()
            ensure_nas()
            ensure_battery_daemon()
            if tick % 20 == 0:
                ensure_disk_hygiene()
            write_heartbeat()
        except Exception as exc:
            log(f"Error in watchdog tick: {exc}")
        tick += 1
        time.sleep(CHECK_INTERVAL)


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--once":
        run_once()
    else:
        main()
