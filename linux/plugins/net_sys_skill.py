#!/usr/bin/env python3
"""Skill Plugin: Network, Bluetooth, Top Processes, Ports & Arch Updates (inspired by hyprdesk / Mofakir)."""
from __future__ import annotations

import re
import shutil
import subprocess


def _run(cmd: list[str], timeout: float = 3.0) -> tuple[int, str]:
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return res.returncode, (res.stdout or res.stderr or "").strip()
    except Exception as exc:
        return 1, str(exc)


def handle_net_sys(prompt: str) -> str | None:
    p = prompt.strip().lower().strip(" .!?؟")
    if not p or len(p.split()) > 5:
        return None

    if p in ("wifi", "wifi status", "/wifi"):
        rc, state = _run(["nmcli", "radio", "wifi"])
        _, active = _run(["nmcli", "-t", "-f", "ACTIVE,SSID,SIGNAL", "dev", "wifi"])
        conn = [ln for ln in active.splitlines() if ln.startswith("yes:")]
        if conn:
            parts = conn[0].split(":")
            ssid = parts[1] if len(parts) > 1 else "?"
            sig = parts[2] if len(parts) > 2 else "?"
            return f"Wi-Fi: {state} · Connected to '{ssid}' ({sig}%)"
        return f"Wi-Fi: {state if rc == 0 else 'unavailable'} (not connected)"

    if p in ("wifi on", "wifi off"):
        act = p.split()[1]
        rc, out = _run(["nmcli", "radio", "wifi", act])
        return f"Wi-Fi turned {act}." if rc == 0 else f"Wi-Fi error: {out}"

    if p in ("ip", "myip", "local ip"):
        rc, out = _run(["ip", "-brief", "-4", "addr"])
        if rc != 0:
            return f"IP error: {out}"
        lines = [ln for ln in out.splitlines() if "127.0.0.1" not in ln and ln.strip()]
        return "Local IPs:\n" + ("\n".join(f"- {ln}" for ln in lines) if lines else "No active IPv4 interface.")

    if p in ("bt", "bt status", "bluetooth"):
        rc, out = _run(["bluetoothctl", "show"])
        if rc != 0:
            return f"Bluetooth error: {out}"
        powered = "yes" if "Powered: yes" in out else "no"
        _, devs = _run(["bluetoothctl", "devices", "Connected"])
        return f"Bluetooth Powered: {powered}" + (f"\nConnected:\n{devs}" if devs else "\nNo connected devices.")

    if p in ("bt on", "bt off"):
        act = p.split()[1]
        rc, out = _run(["bluetoothctl", "power", act])
        return f"Bluetooth turned {act}." if rc == 0 else f"Bluetooth error: {out}"

    if p in ("top cpu", "top ram", "top"):
        sort_key = "-%mem" if "ram" in p else "-%cpu"
        rc, out = _run(["ps", "-eo", "pid,comm,%cpu,%mem", f"--sort={sort_key}"])
        if rc != 0:
            return f"ps error: {out}"
        lines = out.splitlines()[:6]
        return "\n".join(lines)

    if p in ("ports", "open ports", "listening"):
        rc, out = _run(["ss", "-tuln"])
        if rc != 0:
            return f"ss error: {out}"
        lines = out.splitlines()[:12]
        return "\n".join(lines)

    if p in ("updates", "arch updates", "check updates"):
        cmd = ["checkupdates"] if shutil.which("checkupdates") else ["pacman", "-Qu"]
        rc, out = _run(cmd, timeout=8.0)
        if not out:
            return "System is up to date (0 pending updates)."
        lines = out.splitlines()
        preview = "\n".join(lines[:12])
        more = f"\n... +{len(lines) - 12} more" if len(lines) > 12 else ""
        return f"Pending updates ({len(lines)}):\n{preview}{more}"

    return None


SKILL = {
    "name": "net_sys",
    "priority": 36,
    "level": "L0",
    "description": "Zero-token Network/BT & Arch tools: wifi [on/off], ip, bt [on/off], top [cpu/ram], ports, updates",
    "run": handle_net_sys,
}
