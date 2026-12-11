#!/usr/bin/env python3
"""Skill Plugin: Timers & Background Media/File Downloads to Shelf."""
from __future__ import annotations

import json
import re
import shlex
import subprocess
from pathlib import Path

from jimmy_core.config import BASE_DIR


def handle_timers_or_dl(prompt: str) -> str | None:
    p = prompt.strip()
    m_tm = re.match(
        r"^(?:/timer|timer|alarm|fakkarni(?:\s+mor|\s+ba3d|\s+f)?|fakarni(?:\s+mor|\s+ba3d|\s+f)?)\s+(\d+)\s*(s|sec|seconds?|taniya|m|min|minutes?|d9i9a|d9ayeq|dqayeq|h|hr|hours?|sa3a|sway3)\b(.*)$",
        p,
        re.IGNORECASE,
    )
    if m_tm:
        val = int(m_tm.group(1))
        unit = m_tm.group(2).lower()
        note = m_tm.group(3).strip(" -:.،,") or "Timer"
        if unit.startswith(("h", "sa", "sw")):
            secs, u_lbl = val * 3600, f"{val}h"
        elif unit.startswith(("m", "d")):
            secs, u_lbl = val * 60, f"{val}m"
        else:
            secs, u_lbl = val, f"{val}s"
        if secs <= 0 or secs > 86400:
            return "Timer khass ykoun bin 1s w 24h."
        title_q = shlex.quote(f"Timer · {u_lbl}")
        sub_q = shlex.quote(note)
        script = (
            f"sleep {secs}; "
            f"qs ipc -c jimmy call notch showTimer {title_q} {sub_q} >/dev/null 2>&1; "
            f"paplay /usr/share/sounds/freedesktop/stereo/complete.oga >/dev/null 2>&1 || true"
        )
        subprocess.Popen(["bash", "-c", script], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return f"Timer m-regle: {u_lbl} ({note}) — ghadi n-3lemk f Notch!"

    m_dl = re.match(r"^(?:/dl|dl|download|telechargi)\s+(https?://\S+)$", p, re.IGNORECASE)
    if m_dl:
        url = m_dl.group(1).strip()
        dl_dir = Path.home() / "Downloads" / "Jimmy"
        dl_dir.mkdir(parents=True, exist_ok=True)
        url_q = shlex.quote(url)
        dir_q = shlex.quote(str(dl_dir))
        helper_q = shlex.quote(str(BASE_DIR / "helper.py"))
        is_media = bool(re.search(r"(youtube\.com|youtu\.be|twitter\.com|x\.com|instagram\.com|tiktok\.com|twitch\.tv|reddit\.com)", url, re.IGNORECASE))
        if is_media:
            dl_cmd = f'f=$(yt-dlp --no-playlist -P {dir_q} -o "%(title).60s.%(ext)s" --print after_move:filepath {url_q} 2>/dev/null | tail -n 1)'
        else:
            dl_cmd = f'cd {dir_q} && fn=$(basename {url_q} | cut -d"?" -f1); [ -z "$fn" ] && fn="download.bin"; curl -fLsS -o "$fn" {url_q} && f="{dl_dir}/$fn"'
        script = (
            f"{dl_cmd}; "
            f'if [ -n "$f" ] && [ -f "$f" ]; then '
            f'python3 {helper_q} shelf-add "$f" >/dev/null 2>&1; '
            f'bn=$(basename "$f"); '
            f'qs ipc -c jimmy call notch showTimer "Saved to Shelf" "$bn" >/dev/null 2>&1; '
            f"else "
            f'qs ipc -c jimmy call notch showTimer "Download Failed" {url_q} >/dev/null 2>&1; '
            f"fi"
        )
        subprocess.Popen(["bash", "-c", script], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return f"Downloading to Shelf f background: {url[:60]}..."

    return None


SKILL = {
    "name": "timers_dl",
    "priority": 25,
    "level": "L1",
    "description": "Notch timers/alarms and background yt-dlp/curl downloader into Shelf",
    "run": handle_timers_or_dl,
}
