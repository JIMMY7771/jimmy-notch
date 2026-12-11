#!/usr/bin/env python3
"""Skill Plugin: Hyprland Window & Workspace Control (inspired by hypr-tools / hypruse)."""
from __future__ import annotations

import json
import re
import subprocess


def _hypr(*args: str, timeout: float = 2.0) -> tuple[int, str]:
    try:
        res = subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=timeout)
        return res.returncode, (res.stdout or res.stderr or "").strip()
    except Exception as exc:
        return 1, str(exc)


def handle_hypr_wm(prompt: str) -> str | None:
    p = prompt.strip().lower().strip(" .!?؟")
    if not p or len(p.split()) > 6:
        return None

    m_ws = re.fullmatch(r"(?:ws|workspace|bureau)\s+(\d+)", p)
    if m_ws:
        n = m_ws.group(1)
        rc, out = _hypr("dispatch", "workspace", n)
        return f"Switched to workspace {n}." if rc == 0 else f"Hyprland error: {out}"

    m_mv = re.fullmatch(r"(?:move|mv)\s+(?:to\s+)?(?:ws|workspace)\s+(\d+)", p)
    if m_mv:
        n = m_mv.group(1)
        rc, out = _hypr("dispatch", "movetoworkspace", n)
        return f"Moved active window to workspace {n}." if rc == 0 else f"Hyprland error: {out}"

    if p in ("windows", "win list", "open windows", "clients"):
        rc, out = _hypr("clients", "-j")
        if rc != 0:
            return f"Hyprland error: {out}"
        try:
            clients = json.loads(out)
        except Exception:
            return "Could not parse Hyprland clients."
        lines = []
        for c in clients[:12]:
            ws = (c.get("workspace") or {}).get("name", "?")
            cls = c.get("class") or c.get("initialClass") or "?"
            title = (c.get("title") or "")[:42]
            lines.append(f"- [ws {ws}] {cls}: {title}")
        return f"Open Windows ({len(clients)}):\n" + ("\n".join(lines) if lines else "(none)")

    if p in ("float", "toggle float", "floating"):
        rc, out = _hypr("dispatch", "togglefloating")
        return "Toggled floating window." if rc == 0 else f"Hyprland error: {out}"

    if p in ("fullscreen", "full"):
        rc, out = _hypr("dispatch", "fullscreen", "0")
        return "Toggled fullscreen." if rc == 0 else f"Hyprland error: {out}"

    if p in ("pin", "pin window"):
        rc, out = _hypr("dispatch", "pin")
        return "Toggled pinned window." if rc == 0 else f"Hyprland error: {out}"

    if p in ("hypr reload", "reload hyprland"):
        rc, out = _hypr("reload")
        return "Hyprland config reloaded." if rc == 0 else f"Hyprland error: {out}"

    m_foc = re.fullmatch(r"focus\s+([a-z0-9._-]+)", p)
    if m_foc:
        target = m_foc.group(1)
        rc, out = _hypr("dispatch", "focuswindow", f"class:(?i).*{re.escape(target)}.*")
        return f"Focused '{target}'." if rc == 0 else f"Could not focus '{target}': {out}"

    return None


SKILL = {
    "name": "hypr_wm",
    "priority": 35,
    "level": "L0",
    "description": "Zero-token Hyprland control: ws <n>, move ws <n>, windows, float, fullscreen, pin, focus <app>, hypr reload",
    "run": handle_hypr_wm,
}
