#!/usr/bin/env python3
"""Skill Plugin: Weather & Calendar (#8)."""
from __future__ import annotations

import json
import re
import time
import urllib.parse
import urllib.request

from jimmy_core.config import CACHE_DIR
from jimmy_core.db import _connect
from jimmy_core.system import salat_text

WEATHER_CACHE = CACHE_DIR / "weather.json"


def _ensure_calendar_table():
    with _connect() as conn:
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS calendar_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                when_text TEXT NOT NULL,
                created_at REAL NOT NULL
            )
            """
        )
        conn.commit()


def _fetch_weather(city: str = "Khouribga") -> str:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    c_key = city.strip().lower()
    now = time.time()
    if WEATHER_CACHE.exists():
        try:
            cached = json.loads(WEATHER_CACHE.read_text(encoding="utf-8"))
            entry = cached.get(c_key)
            if isinstance(entry, dict) and now - float(entry.get("ts", 0)) < 1800:
                return entry["text"]
        except Exception:
            pass
    try:
        url = f"https://wttr.in/{urllib.parse.quote(city.strip())}?format=j1"
        req = urllib.request.Request(url, headers={"User-Agent": "JimmyNotch/2.0"})
        with urllib.request.urlopen(req, timeout=4.0) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        cur = (data.get("current_condition") or [{}])[0]
        temp_c = cur.get("temp_C", "?")
        feels = cur.get("FeelsLikeC", "?")
        humidity = cur.get("humidity", "?")
        desc = ((cur.get("weatherDesc") or [{}])[0]).get("value", "")
        text = f"Weather {city.capitalize()}: {temp_c}°C (feels {feels}°C) · {desc} · Humidity {humidity}%"
        cached = {}
        if WEATHER_CACHE.exists():
            try:
                cached = json.loads(WEATHER_CACHE.read_text(encoding="utf-8"))
            except Exception:
                cached = {}
        cached[c_key] = {"ts": now, "text": text}
        WEATHER_CACHE.write_text(json.dumps(cached, ensure_ascii=False), encoding="utf-8")
        return text
    except Exception:
        return f"Weather {city.capitalize()}: offline / unavailable right now."


def handle_weather_calendar(prompt: str) -> str | None:
    s = prompt.strip()
    low = s.lower()

    m_w = re.match(r"^/(?:weather|meteo)(?:\s+([a-zA-Z\s-]{2,30}))?$", s, re.IGNORECASE)
    if m_w:
        return _fetch_weather((m_w.group(1) or "Khouribga").strip())

    if low in ("/briefing", "/morning", "morning briefing"):
        _ensure_calendar_table()
        w_txt = _fetch_weather("Khouribga")
        s_txt = salat_text()
        with _connect() as conn:
            rows = conn.execute("SELECT title, when_text FROM calendar_events ORDER BY id ASC LIMIT 5").fetchall()
        ev_str = ", ".join(f"{r['title']} ({r['when_text']})" for r in rows) or "0 calendar tasks"
        return (
            f"Morning Briefing · {time.strftime('%a %d %b %H:%M')}:\n"
            f"- {w_txt}\n"
            f"- {s_txt.splitlines()[0]} · {s_txt.splitlines()[1] if len(s_txt.splitlines()) > 1 else ''}\n"
            f"- Agenda: {ev_str}"
        )

    if low in ("/calendar", "/cal", "/agenda"):
        _ensure_calendar_table()
        today_str = time.strftime("%A %d %B %Y (%H:%M)")
        with _connect() as conn:
            rows = conn.execute("SELECT id, title, when_text FROM calendar_events ORDER BY id ASC LIMIT 10").fetchall()
        ev_lines = [f"  - #{r['id']} [{r['when_text']}] {r['title']}" for r in rows] or ["  - No scheduled notes (use '/calendar add <when> | <title>')"]
        return f"Calendar · {today_str}\n{salat_text()}\nUpcoming Events:\n" + "\n".join(ev_lines)

    m_cadd = re.match(r"^/calendar\s+add\s+(.+)$", s, re.IGNORECASE)
    if m_cadd:
        _ensure_calendar_table()
        raw = m_cadd.group(1).strip()
        if "|" in raw:
            when_t, title_t = [x.strip() for x in raw.split("|", 1)]
        else:
            when_t, title_t = time.strftime("%Y-%m-%d"), raw
        with _connect() as conn:
            cur = conn.execute(
                "INSERT INTO calendar_events(title, when_text, created_at) VALUES (?, ?, ?)",
                (title_t, when_t, time.time()),
            )
            conn.commit()
            ev_id = cur.lastrowid
        return f"Added to Calendar (#{ev_id}): [{when_t}] {title_t}"

    m_cdel = re.match(r"^/calendar\s+(?:del|delete|rm)\s+#?(\d+)$", low)
    if m_cdel:
        _ensure_calendar_table()
        with _connect() as conn:
            conn.execute("DELETE FROM calendar_events WHERE id = ?", (int(m_cdel.group(1)),))
            conn.commit()
        return f"Removed calendar event #{m_cdel.group(1)}."

    return None


SKILL = {
    "name": "weather_calendar",
    "version": "2.0.0",
    "category": "productivity",
    "priority": 24,
    "level": "Safe",
    "permissions": ["network_read", "local"],
    "description": "Live Weather (/weather [city]) and Calendar + Hijri/Salat Agenda (/calendar, /calendar add)",
    "run": handle_weather_calendar,
}
