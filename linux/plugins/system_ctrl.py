#!/usr/bin/env python3
"""Skill Plugin: System Telemetry, Salat, Volume, Brightness, Cache Clean, Power, and Plugin Listing."""
from __future__ import annotations

import re
import subprocess
from pathlib import Path

from jimmy_core.config import format_size
from jimmy_core.media import run_spotify_action
from jimmy_core.security import request_notch_approval
from jimmy_core.system import brightness_action, disk_line, salat_text, stats_text, volume_action

CACHE_CLEAN_PATHS = [
    ".cache/pip",
    ".cache/yay",
    ".cache/go-build",
    ".cache/mise",
    ".cache/node-gyp",
    ".cache/thumbnails",
    ".npm/_cacache",
    ".local/share/Trash/files",
]


def _dir_bytes(p: Path) -> int:
    if not p.exists():
        return 0
    try:
        out = subprocess.run(["du", "-sb", str(p)], capture_output=True, text=True, timeout=2).stdout.split()
        return int(out[0]) if out else 0
    except Exception:
        return 0


def _clean_ask() -> str:
    home = Path.home()
    total_b = sum(_dir_bytes(home / rel) for rel in CACHE_CLEAN_PATHS)
    size_str = format_size(total_b)
    request_notch_approval(
        req_prefix="clean",
        label="Storage L2",
        project=f"Free ~{size_str}",
        tool="clean-caches",
        preview=f"Clean caches & Trash (~{size_str})?",
        action="clean",
    )
    return f"Reclaimable cache/Trash: ~{size_str} ({disk_line()}) — confirm f notch."


def _power_ask(action: str) -> str:
    request_notch_approval(
        req_prefix=f"power:{action}",
        label="Power L2",
        project=action.capitalize(),
        tool="systemctl",
        preview=f"{action.capitalize()} this computer?",
        action=action,
    )
    return f"{action.capitalize()} — confirm f notch."


def handle_system_ctrl(prompt: str) -> str | None:
    raw = prompt.strip()
    if raw.lower().startswith("/spotify"):
        sp_parts = raw[len("/spotify") :].strip().split()
        return run_spotify_action(sp_parts[0] if sp_parts else "status", sp_parts[1:])

    pl = raw.lower().strip(" .!?؟")
    # Natural phrasing never reaches the model: "play song X", "dir liya play l song X", "play it in spotify".
    if len(pl.split()) <= 14 and not re.search(r"\b(pause|stop|sedd|tfi|7ayed|close|kill|quit)\b", pl):
        m = re.match(r"^(?:dir\s+liya\s+|3tini\s+|fteh\s+liya\s+)?(?:play|tlaq|tla9|lleq)\s+(?:l\s+)?(?:song|chanson|music|track)?\s*(.+)$", pl)
        if not m:
            m = re.match(r"^song\s+(?:name\s+)?(.+)$", pl)
        song = re.sub(r"\s+(?:in|on|f)\s+spotify\b", "", m.group(1).strip()).strip(" .!?؟") if m else ""
        song = re.sub(r"^name\s+", "", song)
        if song and song not in ("the music", "music", "chi music", "song", "it", "ha", "liya"):
            return run_spotify_action("play", [song])  # searches and plays that track
        if "spotify" in pl or re.match(r"^(play|tlaq|tla9|lleq)\b", pl):
            result = run_spotify_action("launch", [])
            run_spotify_action("play", [])  # cold start can leave it paused
            return result

    if raw.lower() in ("/plugins", "/skills"):
        from jimmy_core.plugins import list_plugins
        items = list_plugins()
        return "Active Skills (" + str(len(items)) + "):\n" + "\n".join(f"- [{x['level']}] {x['name']}: {x['description']}" for x in items)

    if raw.lower() in ("/undo", "undo"):
        from jimmy_core.security import undo_last_operation
        res = undo_last_operation()
        return f"Restored {res['restored']} (from {res['id']})" if res.get("ok") else f"Undo: {res.get('error')}"

    p = raw.lower().strip(" .!?؟")
    words = p.split()
    if not p or len(words) > 6:
        return None

    if re.fullmatch(r"/?(clean|clean cache|clean disk|nqi disk|n9i disk|msse7 cache|disk clean)", p):
        return _clean_ask()

    if re.fullmatch(r"/?(salat|awqat salat|prayer|adhan|athan|salah)", p) or re.fullmatch(
        r"(chhal|ch7al|waqt|awqat) (ba9i l |baqi l )?(salat|adhan|athan|fajr|dhuhr|asr|maghrib|isha)", p
    ):
        return salat_text()

    if (
        re.fullmatch(r"/?(stats|sysinfo|systeme|system|resources|usage)", p)
        or re.fullmatch(r"(chhal|ch7al|ch3al|3tini|3tini l|chouf) (stats|cpu|ram|gpu|disk|systeme|system)", p)
        or re.fullmatch(r"(cpu|ram|gpu|disk)( (w|et) (cpu|ram|gpu|disk))+", p)
        or p.startswith("/sys")
    ):
        return stats_text()

    if re.match(r"^(volume|vol|sawt|son|sound|mute|unmute|/vol)\b", p):
        return volume_action(words[1:])

    if re.match(r"^(brightness|bright|luminosite|lum|/bright)\b", p):
        return brightness_action(words[1:])

    pm = re.fullmatch(r"/?(shutdown|poweroff|restart|reboot|sleep|suspend)", p)
    if pm:
        return _power_ask(pm.group(1))
    if re.fullmatch(r"(sedd|tfi|eteindre|7ayed) (pc|ordinateur|systeme|linux)", p):
        return _power_ask("shutdown")
    if re.fullmatch(r"(3awd|redemarre|rebooti) (pc|ordinateur|systeme|linux)", p):
        return _power_ask("restart")
    return None


SKILL = {
    "name": "system_ctrl",
    "priority": 30,
    "level": "L0",
    "description": "Zero-token system stats, Salat, volume, brightness, Spotify, cache clean, and power control",
    "run": handle_system_ctrl,
}
