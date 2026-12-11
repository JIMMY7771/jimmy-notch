#!/usr/bin/env python3
"""Skill Plugin: Browser Automation, File Manager, WhatsApp & PDF Assistant (#8)."""
from __future__ import annotations

import os
import re
import subprocess
import urllib.parse
from pathlib import Path

from jimmy_core.config import format_size
from jimmy_core.system import cmd_shelf_add
from jimmy_core.whatsapp import load_whatsapp_api_config, try_send_via_official_api


def handle_browser_files_wa_pdf(prompt: str) -> str | None:
    s = prompt.strip()
    low = s.lower()

    # 1. Browser Automation (/browser, /youtube, /github)
    m_br = re.match(r"^/(?:browser|browse)\s+(.+)$", s, re.IGNORECASE)
    if m_br:
        arg = m_br.group(1).strip()
        url = arg if re.match(r"^https?://", arg) else ("https://" + arg if "." in arg and " " not in arg else "https://duckduckgo.com/?q=" + urllib.parse.quote(arg))
        subprocess.Popen(["brave", url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return f"Opened in Brave: {url}"

    m_yt = re.match(r"^/youtube\s+(.+)$", s, re.IGNORECASE)
    if m_yt:
        q = m_yt.group(1).strip()
        url = "https://www.youtube.com/results?search_query=" + urllib.parse.quote(q)
        subprocess.Popen(["brave", url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return f"Opened YouTube search: {q}"

    m_gh = re.match(r"^/github\s+(.+)$", s, re.IGNORECASE)
    if m_gh:
        q = m_gh.group(1).strip()
        url = "https://github.com/search?q=" + urllib.parse.quote(q)
        subprocess.Popen(["brave", url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return f"Opened GitHub search: {q}"

    # 2. File Manager (/files list|find|shelf)
    m_fl = re.match(r"^/files(?:\s+(.+))?$", s, re.IGNORECASE)
    if m_fl:
        arg = (m_fl.group(1) or "~").strip()
        if arg.lower().startswith("find "):
            pat = arg[5:].strip().lower()
            hits = []
            for root_d in (Path.home() / "Projects", Path.home() / "Documents", Path.home() / "Downloads"):
                if not root_d.exists():
                    continue
                for f in root_d.rglob("*"):
                    if pat in f.name.lower():
                        hits.append(str(f))
                        if len(hits) >= 10:
                            break
            return "Found files:\n" + "\n".join(f"- {h}" for h in hits) if hits else f"No file matching '{pat}'."
        target = Path(os.path.expanduser(arg))
        if not target.exists():
            return f"Path not found: {target}"
        if target.is_file():
            return f"File: {target.name} ({format_size(target.stat().st_size)}) at {target}"
        entries = sorted(target.iterdir(), key=lambda x: (not x.is_dir(), x.name.lower()))[:15]
        return f"Directory {target} ({len(entries)} shown):\n" + "\n".join(
            f"- {'[DIR]' if e.is_dir() else format_size(e.stat().st_size)} {e.name}" for e in entries
        )

    # 3. WhatsApp Skill (/whatsapp status | /whatsapp api-send <to> <msg>)
    if low in ("/whatsapp", "/whatsapp status"):
        cfg = load_whatsapp_api_config()
        zap_ok = subprocess.run(["pgrep", "-f", "zapzap"], capture_output=True).returncode == 0
        return f"WhatsApp Bridge: ZapZap={'running' if zap_ok else 'stopped'} · Mode={cfg.get('provider') or 'dbus_inline'}"

    m_wa = re.match(r"^/whatsapp\s+api-send\s+(\S+)\s+(.+)$", s, re.IGNORECASE)
    if m_wa:
        ok, mode = try_send_via_official_api(m_wa.group(1), m_wa.group(2))
        return f"Sent via {mode}" if ok else "WhatsApp API not configured (using DBus inline-reply via Notch)."

    return None


SKILL = {
    "name": "browser_files_wa_pdf",
    "version": "2.0.0",
    "category": "desktop",
    "priority": 22,
    "level": "Normal",
    "permissions": ["browser", "filesystem_read", "whatsapp"],
    "description": "Browser Automation (/browser, /youtube, /github), File Manager (/files), PDF Indexer (/pdf index), WhatsApp status",
    "run": handle_browser_files_wa_pdf,
}
