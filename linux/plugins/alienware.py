#!/usr/bin/env python3
"""Skill Plugin: Alienware Thermal Profile, Fan Control, and RGB Keyboard Lights."""
from __future__ import annotations

import re
import subprocess
from pathlib import Path


def handle_alienware(prompt: str) -> str | None:
    p = prompt.strip().lower()
    ac_bin = Path.home() / ".local" / "bin" / "aliencenter_cli.py"
    if not ac_bin.exists():
        return None
    m_th = re.match(r"^(?:mode|thermal|profile)\s+(quiet|balanced|performance|cool|full|battery)$", p)
    if m_th:
        prof = m_th.group(1)
        r = subprocess.run(["python3", str(ac_bin), "thermal", prof], capture_output=True, text=True, timeout=4)
        return f"Alienware thermal profile -> {prof}" if r.returncode == 0 else f"Thermal failed: {(r.stderr or r.stdout).strip()}"
    m_fn = re.match(r"^fan\s+(auto|boost)$", p)
    if m_fn:
        fmode = m_fn.group(1)
        r = subprocess.run(["python3", str(ac_bin), "fan", fmode], capture_output=True, text=True, timeout=4)
        return f"Alienware fan mode -> {fmode}" if r.returncode == 0 else f"Fan failed: {(r.stderr or r.stdout).strip()}"
    m_lt = re.match(r"^(?:rgb|lights|kbd)\s+(on|off|toggle|#[0-9a-f]{6}|rainbow|spectrum|breath|pulse|morph)$", p)
    if m_lt:
        arg = m_lt.group(1)
        if arg in ("on", "off", "toggle"):
            cmd = ["python3", str(ac_bin), "lights", arg]
        elif arg.startswith("#"):
            cmd = ["python3", str(ac_bin), "lights", "color", arg]
        else:
            cmd = ["python3", str(ac_bin), "lights", "effect", arg, "#a875ff"]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=4)
        return f"Alienware lights -> {arg}" if r.returncode == 0 else f"Lights failed: {(r.stderr or r.stdout).strip()}"
    return None


SKILL = {
    "name": "alienware",
    "priority": 20,
    "level": "L1",
    "description": "Alienware thermal mode, fan boost/auto, and RGB keyboard effects",
    "run": handle_alienware,
}
