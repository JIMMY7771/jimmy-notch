#!/usr/bin/env python3
"""Skill Plugin: Open & Close Desktop Apps Safely."""
from __future__ import annotations

import json
import re
import subprocess
from pathlib import Path

from jimmy_core.media import run_spotify_action

SAFE_PROTECTED_PROCS = {
    "hyprland",
    "qs",
    "quickshell",
    "systemd",
    "pipewire",
    "wireplumber",
    "dbus-broker",
    "sddm",
    "uwsm",
    "omniroute",
    "waybar",
    "foot",
    "kitty",
}


def try_direct_openapp(prompt: str) -> str | None:
    m = re.match(
        r"^(?:/open|open|launch|start|fteh(?:\s+liya)?|ftah(?:\s+liya)?|7el(?:\s+liya)?|7ell(?:\s+liya)?|chghl|shghl|dkhel(?:\s+liya)?|d5l(?:\s+liya)?)\s+(?:l\s+)?(?:app(?:lication)?\s+)?([a-zA-Z0-9 ._-]{2,40})$",
        prompt.strip(),
        re.IGNORECASE,
    )
    if not m:
        return None
    target = m.group(1).strip()
    if target.lower() in ("spotify",):
        return run_spotify_action("launch", [])
    if target.lower() in ("whatsapp", "whatapp", "watsap", "zapzap"):
        zbin = Path.home() / ".local" / "bin" / "zapzap"
        if not zbin.exists():
            zbin = Path("/usr/bin/zapzap")
        if zbin.exists():
            subprocess.Popen([str(zbin)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            return "Opened WhatsApp (ZapZap)"
    openapp_bin = Path.home() / ".local" / "bin" / "openapp"
    if not openapp_bin.exists():
        return None
    chk = subprocess.run([str(openapp_bin), "--print", target], capture_output=True, text=True, timeout=3)
    if chk.returncode != 0:
        return None
    res = subprocess.run([str(openapp_bin), target], capture_output=True, text=True, timeout=4)
    if res.returncode == 0:
        return res.stdout.strip() or f"Opened {target}"
    return None


def try_direct_closeapp(prompt: str) -> str | None:
    m = re.match(
        r"^(?:/close|close|kill|quit|sedd(?:\s+liya)?|tfi(?:\s+liya)?|7ayed(?:\s+liya)?)\s+([a-zA-Z0-9 ._-]{2,40})$",
        prompt.strip(),
        re.IGNORECASE,
    )
    if not m:
        return None
    target = m.group(1).strip().lower()
    if target in ("pc", "ordinateur", "systeme", "linux", "computer", "laptop"):
        return None
    if target in SAFE_PROTECTED_PROCS:
        return f"Protected system process: {target}"
    alias_map = {"whatsapp": "zapzap", "whatapp": "zapzap", "watsap": "zapzap", "browser": "brave"}
    cls_target = alias_map.get(target, target)
    closed = 0
    try:
        clients = json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=2).stdout or "[]")
        for c in clients:
            cls = str(c.get("class") or "").lower()
            tit = str(c.get("title") or "").lower()
            addr = str(c.get("address") or "")
            if addr and (cls_target in cls or cls_target in tit):
                subprocess.run(["hyprctl", "dispatch", "closewindow", f"address:{addr}"], capture_output=True, timeout=1.5)
                closed += 1
    except Exception:
        pass
    if closed > 0:
        return f"Closed {target} ({closed} window)"
    if re.fullmatch(r"[a-z0-9_-]{2,30}", cls_target) and cls_target not in SAFE_PROTECTED_PROCS:
        r = subprocess.run(["pkill", "-i", "-x", cls_target], capture_output=True, timeout=2)
        if r.returncode == 0:
            return f"Closed {target}"
    return None


def handle_apps(prompt: str) -> str | None:
    opened = try_direct_openapp(prompt)
    if opened is not None:
        return opened
    return try_direct_closeapp(prompt)


SKILL = {
    "name": "apps",
    "priority": 35,
    "level": "L1",
    "description": "Launch and close desktop GUI applications with protected system process guard",
    "run": handle_apps,
}
