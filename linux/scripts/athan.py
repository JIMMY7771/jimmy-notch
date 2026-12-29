#!/usr/bin/env python3
"""Portable Prayer Times, Geolocation & Adhan Audio backend for Jimmy Notch."""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import urllib.parse
import urllib.request
from datetime import datetime, date, timedelta
from pathlib import Path

BASE = Path(os.environ.get("XDG_DATA_HOME") or (Path.home() / ".local" / "share")) / "jimmy" / "athan"
CONFIG_FILE = BASE / "config.json"
TIMINGS_FILE = BASE / "timings.json"
BAR_FILE = BASE / "bar.json"
PID_FILE = BASE / "play.pid"
ADHAN_MP3 = BASE / "adhan.mp3"
CAELESTIA_ADHAN = Path.home() / ".local" / "share" / "caelestia-athan" / "adhan_dosari.mp3"
ADHAN_CDN_URL = "https://cdn.aladhan.com/audio/adhans/a1.mp3"
PRAYERS = ("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")


def _http_json(url: str, timeout: float = 6.0) -> dict:
    req = urllib.request.Request(url, headers={"User-Agent": "JimmyNotch/2.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8", errors="ignore"))


def geocode_city(city_name: str) -> dict | None:
    q = (city_name or "").strip()
    if not q:
        return None
    for lang in ("en", "fr"):
        try:
            url = f"https://geocoding-api.open-meteo.com/v1/search?name={urllib.parse.quote(q)}&count=1&language={lang}&format=json"
            res = (_http_json(url, timeout=5.0).get("results") or [])
            if res:
                r = res[0]
                return {
                    "city": str(r.get("name") or q).strip(),
                    "country": str(r.get("country") or "").strip(),
                    "lat": float(r["latitude"]),
                    "lon": float(r["longitude"]),
                }
        except Exception:
            continue
    try:
        url = f"https://nominatim.openstreetmap.org/search?q={urllib.parse.quote(q)}&format=json&limit=1"
        res = _http_json(url, timeout=5.0)
        if isinstance(res, list) and res:
            r = res[0]
            disp = str(r.get("name") or q).strip()
            return {
                "city": disp,
                "country": "",
                "lat": float(r["lat"]),
                "lon": float(r["lon"]),
            }
    except Exception:
        pass
    return None


def detect_location() -> dict:
    for geo_url in (
        "https://ipwho.is/",
        "https://ipapi.co/json/",
        "http://ip-api.com/json/?fields=status,city,country,lat,lon",
    ):
        try:
            g = _http_json(geo_url, timeout=4.0)
            if g.get("success") is False or g.get("error"):
                continue
            city = str(g.get("city") or "").strip()
            country = str(g.get("country") or g.get("country_name") or "").strip()
            lat = g.get("latitude") if g.get("latitude") is not None else g.get("lat")
            lon = g.get("longitude") if g.get("longitude") is not None else g.get("lon")
            if city and lat is not None and lon is not None:
                return {"city": city, "country": country, "lat": float(lat), "lon": float(lon)}
        except Exception:
            continue
    return {"city": "Casablanca", "country": "Morocco", "lat": 33.5731, "lon": -7.5898}


def load_config() -> dict:
    BASE.mkdir(parents=True, exist_ok=True)
    if CONFIG_FILE.is_file():
        try:
            d = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
            if isinstance(d, dict) and d.get("city"):
                return d
        except Exception:
            pass
    loc = detect_location()
    cfg = {**loc, "muted": False, "preMin": 5}
    save_config(cfg)
    return cfg


def save_config(cfg: dict) -> None:
    BASE.mkdir(parents=True, exist_ok=True)
    tmp = CONFIG_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(cfg, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(CONFIG_FILE)


def clean_hhmm(raw: str) -> str:
    m = re.search(r"(\d{1,2}:\d{2})", str(raw or ""))
    if not m:
        return "--:--"
    h, mn = m.group(1).split(":")
    return f"{int(h):02d}:{int(mn):02d}"


def is_playing() -> bool:
    if not PID_FILE.is_file():
        return False
    try:
        pid = int(PID_FILE.read_text().strip())
        os.kill(pid, 0)
        return True
    except Exception:
        PID_FILE.unlink(missing_ok=True)
        return False


def stop_adhan() -> None:
    if PID_FILE.is_file():
        try:
            pid = int(PID_FILE.read_text().strip())
            os.kill(pid, signal.SIGTERM)
        except Exception:
            pass
        PID_FILE.unlink(missing_ok=True)
    subprocess.run(["pkill", "-f", "JimmyNotchAdhan"], capture_output=True)


def _ensure_adhan_audio() -> str | None:
    BASE.mkdir(parents=True, exist_ok=True)
    for cand in (ADHAN_MP3, CAELESTIA_ADHAN):
        if cand.is_file() and cand.stat().st_size > 10000:
            return str(cand)
    # Cache in background for offline playback next time; stream immediately via mpv
    subprocess.Popen(
        [
            sys.executable, "-c",
            "import urllib.request, sys; from pathlib import Path\n"
            "dst = Path(sys.argv[1]); tmp = dst.with_suffix('.dl')\n"
            "try:\n"
            "    req = urllib.request.Request(sys.argv[2], headers={'User-Agent': 'JimmyNotch/2.0'})\n"
            "    with urllib.request.urlopen(req, timeout=25) as r:\n"
            "        tmp.write_bytes(r.read())\n"
            "    if tmp.stat().st_size > 10000: tmp.replace(dst)\n"
            "except Exception: tmp.unlink(missing_ok=True)\n",
            str(ADHAN_MP3),
            ADHAN_CDN_URL,
        ],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return ADHAN_CDN_URL


def play_adhan(prayer_name: str = "Adhan") -> bool:
    stop_adhan()
    src = _ensure_adhan_audio()
    if not src:
        return False
    title = f"Adhan {prayer_name}".strip() if not str(prayer_name).lower().startswith("adhan") else str(prayer_name)
    mpv_bin = shutil.which("mpv")
    if mpv_bin:
        cmd = [
            mpv_bin,
            "--no-video",
            "--no-terminal",
            "--idle=no",
            f"--force-media-title={title}",
            f"--title={title}",
            "--audio-client-name=JimmyNotchAdhan",
        ]
        mpris_so = Path("/usr/lib/mpv-mpris/mpris.so")
        if mpris_so.is_file() and not Path("/etc/mpv/scripts/mpris.so").exists():
            cmd.append(f"--script={mpris_so}")
        cmd.append(src)
    elif shutil.which("ffplay"):
        cmd = ["ffplay", "-nodisp", "-autoexit", "-loglevel", "quiet", src]
    elif shutil.which("pw-play") and Path(src).is_file():
        cmd = ["pw-play", src]
    else:
        return False

    proc = subprocess.Popen(
        cmd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    BASE.mkdir(parents=True, exist_ok=True)
    PID_FILE.write_text(str(proc.pid), encoding="utf-8")

    # Spawn a lightweight waiter to refresh bar.json when adhan audio finishes
    subprocess.Popen(
        [
            sys.executable, "-c",
            "import os, subprocess, sys, time\n"
            "pid = int(sys.argv[1])\n"
            "while True:\n"
            "    try:\n"
            "        os.kill(pid, 0)\n"
            "        time.sleep(1.0)\n"
            "    except OSError:\n"
            "        break\n"
            "subprocess.run([sys.executable, sys.argv[2], '--once'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n",
            str(proc.pid),
            str(Path(__file__).resolve()),
        ],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return True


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
    if lat is None or lon is None:
        geo = geocode_city(city)
        if geo:
            cfg.update(geo)
            save_config(cfg)
            city, lat, lon = cfg["city"], cfg["lat"], cfg["lon"]

    if lat is not None and lon is not None:
        url = f"https://api.aladhan.com/v1/timings/{d_str}?latitude={lat}&longitude={lon}"
    else:
        url = f"https://api.aladhan.com/v1/timingsByAddress/{d_str}?address={urllib.parse.quote(city)}"

    data = _http_json(url, timeout=8.0).get("data") or {}
    t = data.get("timings") or {}
    sched = {k: clean_hhmm(t.get(k, "--:--")) for k in PRAYERS}
    hij = (data.get("date") or {}).get("hijri") or {}
    hij_str = ""
    if hij.get("day") and (hij.get("month") or {}).get("en"):
        hij_str = f"{hij['day']} {hij['month']['en']} {hij.get('year', '')}".strip()

    res = {"date": today, "city": city, "hijri": hij_str, "all": sched}
    BASE.mkdir(parents=True, exist_ok=True)
    tmp = TIMINGS_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(res, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(TIMINGS_FILE)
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
        "country": cfg.get("country", ""),
        "lat": cfg.get("lat"),
        "lon": cfg.get("lon"),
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
        "playing": is_playing(),
        "preMin": pre_min,
        "headsUp": heads_up,
        "headsPrayer": next_name if heads_up else "",
        "headsTime": f"in {max(1, rem_sec // 60)} min" if heads_up else "",
        "all": sched,
    }
    BASE.mkdir(parents=True, exist_ok=True)
    tmp = BAR_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(bar, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(BAR_FILE)
    return bar


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--once", action="store_true")
    p.add_argument("--auto-city", action="store_true")
    p.add_argument("--set-city", metavar="CITY")
    p.add_argument("--set-pre", type=int)
    p.add_argument("--toggle-mute", action="store_true")
    p.add_argument("--stop", action="store_true")
    p.add_argument("--test", nargs="?", const="Adhan", metavar="PRAYER")
    p.add_argument("--test-adhan", action="store_true")
    args = p.parse_args()

    cfg = load_config()
    force = False

    if args.auto_city:
        loc = detect_location()
        cfg.update(loc)
        save_config(cfg)
        force = True

    if args.set_city:
        geo = geocode_city(args.set_city)
        if geo:
            cfg.update(geo)
        else:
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

    if args.stop:
        stop_adhan()
    elif args.test is not None or args.test_adhan:
        play_adhan(args.test or "Adhan")

    try:
        data = fetch_timings(cfg, force=force)
    except Exception:
        data = {"date": date.today().isoformat(), "city": cfg.get("city", ""), "hijri": "", "all": {}}
    bar = build_bar(cfg, data)
    print(json.dumps(bar, ensure_ascii=False))


if __name__ == "__main__":
    main()
