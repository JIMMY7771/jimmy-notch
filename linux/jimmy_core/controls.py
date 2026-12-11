#!/usr/bin/env python3
"""Feature 2: Quick Settings & Hardware/Audio/Bluetooth Controls Backend."""
from __future__ import annotations

import json
import re
import subprocess
from pathlib import Path

from .config import PREFS_FILE, validate_prefs
from .personalization import get_personalization, update_personalization


def list_audio_sinks() -> list[dict]:
    """Parse PipeWire audio sinks cleanly via wpctl status."""
    sinks: list[dict] = []
    try:
        out = subprocess.run(["wpctl", "status"], capture_output=True, text=True, timeout=2.0).stdout or ""
    except Exception:
        return sinks
    in_audio = False
    in_sinks = False
    for raw in out.splitlines():
        if raw.startswith("Audio"):
            in_audio = True
            continue
        if in_audio and raw and not raw.startswith((" ", "├", "│", "└")):
            break
        if not in_audio:
            continue
        if "Sinks:" in raw:
            in_sinks = True
            continue
        if in_sinks and any(h in raw for h in ("Sources:", "Filters:", "Streams:", "Sink endpoints:")):
            break
        if in_sinks:
            m = re.search(r"(\*)?\s*(\d+)\.\s+(.+?)(?:\s+\[vol:\s*([\d.]+)(.*?)\])?$", raw)
            if m:
                sid = int(m.group(2))
                name = m.group(3).strip()
                # Shorten verbose PipeWire sink labels cleanly
                short = name.replace("500 Series Chipset Family HD Audio ", "Laptop ")
                short = short.replace("GA104 High Definition Audio Controller ", "HDMI ")
                short = short.replace("Controller ", "")
                vol = round(float(m.group(4)) * 100) if m.group(4) else 100
                muted = "MUTED" in (m.group(5) or "")
                sinks.append({
                    "id": sid,
                    "name": short[:32],
                    "fullName": name,
                    "isDefault": bool(m.group(1)),
                    "vol": vol,
                    "muted": muted,
                })
    return sinks[:6]


def set_audio_sink(sink_id: int) -> dict:
    try:
        r = subprocess.run(["wpctl", "set-default", str(int(sink_id))], capture_output=True, text=True, timeout=2.0)
        return {"ok": r.returncode == 0, "sinkId": int(sink_id), "sinks": list_audio_sinks()}
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def list_bt_devices() -> list[dict]:
    """List paired Bluetooth devices and their connected status."""
    devices: list[dict] = []
    try:
        r_all = subprocess.run(["bluetoothctl", "devices"], capture_output=True, text=True, timeout=2.0)
        r_con = subprocess.run(["bluetoothctl", "devices", "Connected"], capture_output=True, text=True, timeout=2.0)
        conn_macs = set()
        for ln in (r_con.stdout or "").splitlines():
            m = re.match(r"Device\s+([0-9A-Fa-f:]{17})\s+(.+)", ln.strip())
            if m:
                conn_macs.add(m.group(1).upper())
        for ln in (r_all.stdout or "").splitlines():
            m = re.match(r"Device\s+([0-9A-Fa-f:]{17})\s+(.+)", ln.strip())
            if m:
                mac = m.group(1).upper()
                devices.append({
                    "mac": mac,
                    "name": m.group(2).strip()[:28],
                    "connected": mac in conn_macs,
                })
    except Exception:
        pass
    devices.sort(key=lambda d: (not d["connected"], d["name"].lower()))
    return devices[:6]


def toggle_bt_device(mac: str) -> dict:
    clean_mac = mac.strip().upper()
    if not re.fullmatch(r"[0-9A-F:]{17}", clean_mac):
        return {"ok": False, "error": "Invalid Bluetooth MAC"}
    devs = list_bt_devices()
    is_conn = any(d["mac"] == clean_mac and d["connected"] for d in devs)
    action = "disconnect" if is_conn else "connect"
    try:
        r = subprocess.run(["bluetoothctl", action, clean_mac], capture_output=True, text=True, timeout=8.0)
        return {"ok": r.returncode == 0, "mac": clean_mac, "action": action, "devices": list_bt_devices()}
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def get_alienware_state() -> dict:
    ac_bin = Path.home() / ".local" / "bin" / "aliencenter_cli.py"
    if not ac_bin.exists():
        return {"available": False, "thermal": "balanced", "fan": "auto"}
    try:
        raw = subprocess.run(["python3", str(ac_bin), "state", "--json"], capture_output=True, text=True, timeout=2.0).stdout
        st = json.loads(raw or "{}")
        ctl = st.get("control") or {}
        return {
            "available": True,
            "thermal": str(ctl.get("thermal_profile") or "balanced"),
            "fan": str(ctl.get("fan_mode") or "auto"),
        }
    except Exception:
        return {"available": True, "thermal": "balanced", "fan": "auto"}


def set_alienware_control(kind: str, val: str) -> dict:
    ac_bin = Path.home() / ".local" / "bin" / "aliencenter_cli.py"
    if not ac_bin.exists():
        return {"ok": False, "error": "aliencenter_cli.py not found"}
    k = kind.lower().strip()
    v = val.lower().strip()
    if k == "thermal" and v in ("quiet", "balanced", "performance", "cool", "full", "battery"):
        cmd = ["python3", str(ac_bin), "thermal", v]
    elif k == "fan" and v in ("auto", "boost"):
        cmd = ["python3", str(ac_bin), "fan", v]
    elif k == "lights" and v in ("on", "off", "toggle"):
        cmd = ["python3", str(ac_bin), "lights", v]
    else:
        return {"ok": False, "error": f"Invalid Alienware control: {k}={v}"}
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=4.0)
    return {"ok": r.returncode == 0, "state": get_alienware_state()}


def get_quick_settings_state() -> dict:
    prefs = {}
    if PREFS_FILE.exists():
        try:
            prefs = json.loads(PREFS_FILE.read_text(encoding="utf-8"))
        except Exception:
            prefs = {}
    prefs = validate_prefs(prefs)
    pers = get_personalization()
    return {
        "prefs": prefs,
        "persona": {
            "quiet_mode": bool(pers.get("quiet_mode", False)),
            "focus_mode": bool(pers.get("focus_mode", False)),
            "personality": pers.get("personality", "default"),
            "language": pers.get("language", "darija"),
            "prefer_local_stt": bool(pers.get("prefer_local_stt", False)),
        },
        "alienware": get_alienware_state(),
        "sinks": list_audio_sinks(),
        "bt": list_bt_devices(),
    }


def apply_quick_setting(key: str, val: str) -> dict:
    k = key.lower().strip()
    bval = val.lower().strip() in ("1", "true", "on", "yes")
    if k == "quiet":
        update_personalization({"quiet_mode": bval})
    elif k == "focus":
        update_personalization({"focus_mode": bval})
    elif k == "sink":
        return set_audio_sink(int(val))
    elif k == "bt":
        return toggle_bt_device(val)
    elif k in ("thermal", "fan", "lights"):
        return set_alienware_control(k, val)
    return {"ok": True, "state": get_quick_settings_state()}
