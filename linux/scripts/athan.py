#!/usr/bin/env python3
"""Portable Prayer Times backend for Jimmy Notch (Aladhan API + auto geolocation)."""
from __future__ import annotations

import argparse
import json
import os
import re
import urllib.parse
import urllib.request
from datetime import datetime, date, timedelta
from pathlib import Path

BASE = Path(os.environ.get("XDG_DATA_HOME") or (Path.home() / ".local" / "share")) / "jimmy" / "athan"
CONFIG_FILE = BASE / "config.json"
TIMINGS_FILE = BASE / "timings.json"
BAR_FILE = BASE / "bar.json"
PRAYERS = ("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")


def _http_json(url: str, timeout: float = 6.0) -> dict:
    req = urllib.request.Request(url, headers={"User-Agent": "JimmyNotch/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8", errors="ignore"))


def load_config() -> dict:
    BASE.mkdir(parents=True, exist_ok=True)
    if CONFIG_FILE.is_file():
        try:
            d = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
            if isinstance(d, dict) and d.get("city"):
                return d
        except Exception:
            pass
    cfg = {"city": "Casablanca", "country": "Morocco", "lat": None, "lon": None, "muted": False, "preMin": 5}
    for geo_url in ("http://ip-api.com/json/?fields=status,city,country,lat,lon", "https://ipwho.is/"):
        try:
            g = _http_json(geo_url, timeout=3.5)
            city = str(g.get("city") or "").strip()
            country = str(g.get("country") or "").strip()
            if city:
                cfg["city"] = city
                cfg["country"] = country or ""
                cfg["lat"] = g.get("lat") or g.get("latitude")
                cfg["lon"] = g.get("lon") or g.get("longitude")
                break
        except Exception:
            continue
    save_config(cfg)
    return cfg


def save_config(cfg: dict) -> None:
    BASE.mkdir(parents=True, exist_ok=True)
    CONFIG_FILE.write_text(json.dumps(cfg, indent=2, ensure_ascii=False), encoding="utf-8")


def clean_hhmm(raw: str) -> str:
    m = re.search(r"(\d{1,2}:\d{2})", str(raw or ""))
    if not m:
        return "--:--"
    h, mn = m.group(1).split(":")
    return f"{int(h):02d}:{int(mn):02d}"


def fetch_timings(cfg: dict, force: bool = False) -> dict:
    today = date.today().isoformat()
    city = str(cfg.get("city") or "Casablanca")
    if not force and TIMINGS_FILE.is_file():
        try:
            cached = json.loads(TIMINGS_FILE.read_text(encoding="utf-8"))
            if cached.get("date") == today and cached.get("city") == city and cached.get("all"):
                return cached
        except Exception:
            pass

    d_str = datetime.now().strftime("%d-%m-%Y")
    lat, lon = cfg.get("lat"), cfg.get("lon")
    if lat is not None and lon is not None and not force:
        url = f"https://api.aladhan.com/v1/timings/{d_str}?latitude={lat}&longitude={lon}"
    else:
        q_city = urllib.parse.quote(city)
        q_country = urllib.parse.quote(str(cfg.get("country") or ""))
        if q_country:
            url = f"https://api.aladhan.com/v1/timingsByCity/{d_str}?city={q_city}&country={q_country}"
        else:
            url = f"https://api.aladhan.com/v1/timingsByAddress/{d_str}?address={q_city}"

    data = _http_json(url, timeout=8.0).get("data") or {}
    t = data.get("timings") or {}
    sched = {k: clean_hhmm(t.get(k, "--:--")) for k in PRAYERS}
    hij = (data.get("date") or {}).get("hijri") or {}
    hij_str = ""
    if hij.get("day") and (hij.get("month") or {}).get("en"):
        hij_str = f"{hij['day']} {hij['month']['en']} {hij.get('year', '')}".strip()

    res = {"date": today, "city": city, "hijri": hij_str, "all": sched}
    BASE.mkdir(parents=True, exist_ok=True)
    TIMINGS_FILE.write_text(json.dumps(res, indent=2, ensure_ascii=False), encoding="utf-8")
    return res


def build_bar(cfg: dict, data: dict) -> dict:
    now = datetime.now()
    sched = data.get("all") or {}
    parsed = []
    for k in PRAYERS:
        hhmm = sched.get(k, "--:--")
        if ":" in hhmm and hhmm != "--:--":
            h, m = map(int, hhmm.split(":"))
            parsed.append((k, hhmm, now.replace(hour=h, minute=m, second=0, microsecond=0)))

    prev_name, prev_time = "Isha", sched.get("Isha", "--:--")
    next_name, next_time = "Fajr", sched.get("Fajr", "--:--")
    rem_sec = 0
    progress = 0.0

    if parsed:
        prev_dt = parsed[-1][2] - timedelta(days=1)
        next_dt = parsed[0][2] + timedelta(days=1)
        for i, (k, hhmm, dt) in enumerate(parsed):
            if dt > now:
                next_name, next_time, next_dt = k, hhmm, dt
                if i > 0:
                    prev_name, prev_time, prev_dt = parsed[i - 1]
                else:
                    prev_name, prev_time = parsed[-1][0], parsed[-1][1]
                    prev_dt = parsed[-1][2] - timedelta(days=1)
                break
        else:
            prev_name, prev_time, prev_dt = parsed[-1]
            next_name, next_time = parsed[0][0], parsed[0][1]
            next_dt = parsed[0][2] + timedelta(days=1)

        rem_sec = max(0, int((next_dt - now).total_seconds()))
        span = max(1.0, (next_dt - prev_dt).total_seconds())
        progress = max(0.0, min(1.0, (now - prev_dt).total_seconds() / span))

    h, rem = divmod(rem_sec, 3600)
    m, s = divmod(rem, 60)
    rem_str = f"{h}h {m:02d}m" if h > 0 else f"{m}m {s:02d}s"
    pre_min = int(cfg.get("preMin", 5))
    heads_up = pre_min > 0 and 0 < rem_sec <= pre_min * 60

    bar = {
        "city": data.get("city") or cfg.get("city", ""),
        "hijri": data.get("hijri", ""),
        "gregorian": date.today().isoformat(),
        "prev": prev_name,
        "prevTime": prev_time,
        "next": next_name,
        "nextTime": next_time,
        "remaining": rem_str,
        "remainingSec": rem_sec,
        "progress": round(progress, 4),
        "muted": bool(cfg.get("muted", False)),
        "playing": False,
        "preMin": pre_min,
        "headsUp": heads_up,
        "headsPrayer": next_name if heads_up else "",
        "headsTime": f"in {max(1, rem_sec // 60)} min" if heads_up else "",
        "all": sched,
    }
    BASE.mkdir(parents=True, exist_ok=True)
    BAR_FILE.write_text(json.dumps(bar, indent=2, ensure_ascii=False), encoding="utf-8")
    return bar


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--once", action="store_true")
    p.add_argument("--set-city", metavar="CITY")
    p.add_argument("--set-pre", type=int)
    p.add_argument("--toggle-mute", action="store_true")
    p.add_argument("--stop", action="store_true")
    p.add_argument("--test-adhan", action="store_true")
    args = p.parse_args()

    cfg = load_config()
    force = False
    if args.set_city:
        cfg["city"] = args.set_city.strip()
        cfg["country"] = ""
        cfg["lat"] = None
        cfg["lon"] = None
        save_config(cfg)
        force = True
    if args.set_pre is not None:
        cfg["preMin"] = max(0, min(60, args.set_pre))
        save_config(cfg)
    if args.toggle_mute:
        cfg["muted"] = not bool(cfg.get("muted", False))
        save_config(cfg)

    try:
        data = fetch_timings(cfg, force=force)
    except Exception:
        data = {"date": date.today().isoformat(), "city": cfg.get("city", ""), "hijri": "", "all": {}}
    bar = build_bar(cfg, data)
    print(json.dumps(bar, ensure_ascii=False))


if __name__ == "__main__":
    main()
