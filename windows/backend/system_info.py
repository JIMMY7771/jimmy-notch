"""System HUD metrics (CPU, RAM, Disk, Battery, Wi-Fi) via psutil + netsh."""
from __future__ import annotations

import os
import re
import subprocess
import sys
import time
from typing import Any

import psutil

IS_WINDOWS = sys.platform == "win32"


def get_wifi_ssid() -> str:
    """Return active Wi-Fi SSID on Windows via netsh, or empty string."""
    if not IS_WINDOWS:
        return ""
    try:
        out = subprocess.check_output(
            ["netsh", "wlan", "show", "interfaces"],
            stderr=subprocess.DEVNULL,
            timeout=2,
            text=True,
            errors="ignore",
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        for line in out.splitlines():
            m = re.match(r"^\s*SSID\s*:\s*(.+)$", line)
            if m and not line.strip().startswith("BSSID"):
                return m.group(1).strip()
    except Exception:
        pass
    return ""


def get_system_hud() -> dict[str, Any]:
    """Collect lightweight system metrics safe to call every ~2 seconds."""
    cpu = int(round(psutil.cpu_percent(interval=None)))
    vm = psutil.virtual_memory()
    ram_pct = int(round(vm.percent))
    ram_used_gb = round(vm.used / (1024**3), 1)
    ram_total_gb = round(vm.total / (1024**3), 1)

    root_drive = os.environ.get("SystemDrive", "C:") + "\\" if IS_WINDOWS else "/"
    try:
        du = psutil.disk_usage(root_drive)
        disk_pct = int(round(du.percent))
        disk_free_gb = round(du.free / (1024**3), 1)
    except Exception:
        disk_pct, disk_free_gb = 0, 0.0

    bat = psutil.sensors_battery()
    has_battery = bat is not None
    bat_pct = int(round(bat.percent)) if bat else 100
    plugged = bool(bat.power_plugged) if bat else True

    uptime_sec = int(max(0, time.time() - psutil.boot_time()))
    up_h, rem = divmod(uptime_sec, 3600)
    up_m = rem // 60

    return {
        "cpu": cpu,
        "ramPct": ram_pct,
        "ramText": f"{ram_used_gb}/{ram_total_gb} GB",
        "diskPct": disk_pct,
        "diskFree": f"{disk_free_gb} GB free",
        "hasBattery": has_battery,
        "batteryPct": bat_pct,
        "plugged": plugged,
        "uptime": f"{up_h}h {up_m:02d}m",
    }
