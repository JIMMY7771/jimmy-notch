"""Extra desktop utilities: Weather, Prayer times, Screenshot, Quick PowerShell."""
from __future__ import annotations

import datetime as dt
import json
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

IS_WINDOWS = sys.platform == "win32"


def fetch_weather(city: str = "Casablanca") -> dict[str, Any]:
    """Fetch current temperature and condition via Open-Meteo (no API key required)."""
    try:
        q = urllib.parse.quote(city)
        geo_url = f"https://geocoding-api.open-meteo.com/v1/search?name={q}&count=1&language=en&format=json"
        with urllib.request.urlopen(geo_url, timeout=6) as r:
            geo = json.loads(r.read().decode("utf-8"))
        results = geo.get("results") or []
        if not results:
            return {"ok": False, "text": f"{city}: not found"}
        lat, lon, name = results[0]["latitude"], results[0]["longitude"], results[0]["name"]

        w_url = (
            f"https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}"
            "&current=temperature_2m,weather_code&timezone=auto"
        )
        with urllib.request.urlopen(w_url, timeout=6) as r:
            w = json.loads(r.read().decode("utf-8"))
        cur = w.get("current", {})
        temp = round(float(cur.get("temperature_2m", 0)))
        code = int(cur.get("weather_code", 0))
        cond = _wmo_label(code)
        return {"ok": True, "city": name, "temp": f"{temp}°C", "cond": cond, "text": f"{name} · {temp}°C {cond}"}
    except Exception:
        return {"ok": False, "city": city, "temp": "--°C", "cond": "Offline", "text": "Weather unavailable"}


def _wmo_label(code: int) -> str:
    if code == 0:
        return "Clear"
    if code in (1, 2, 3):
        return "Cloudy"
    if code in (45, 48):
        return "Fog"
    if code in (51, 53, 55, 61, 63, 65, 80, 81, 82):
        return "Rain"
    if code in (71, 73, 75, 85, 86):
        return "Snow"
    if code >= 95:
        return "Storm"
    return "Fair"


def fetch_prayer_times(city: str = "Casablanca", country: str = "Morocco") -> dict[str, Any]:
    """Fetch daily prayer times from Aladhan API and compute next prayer."""
    try:
        c_q = urllib.parse.quote(city)
        co_q = urllib.parse.quote(country)
        url = f"https://api.aladhan.com/v1/timingsByCity?city={c_q}&country={co_q}&method=21"
        with urllib.request.urlopen(url, timeout=8) as r:
            data = json.loads(r.read().decode("utf-8"))
        timings = data.get("data", {}).get("timings", {})
        order = ["Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"]
        items = [{"name": k, "time": str(timings.get(k, "--:--"))[:5]} for k in order]

        now_hm = dt.datetime.now().strftime("%H:%M")
        next_name, next_time = items[0]["name"], items[0]["time"]
        for it in items:
            if it["time"] > now_hm:
                next_name, next_time = it["name"], it["time"]
                break

        return {
            "ok": True,
            "city": city,
            "nextName": next_name,
            "nextTime": next_time,
            "items": items,
        }
    except Exception:
        return {
            "ok": False,
            "city": city,
            "nextName": "--",
            "nextTime": "--:--",
            "items": [],
        }


def take_screenshot() -> dict[str, Any]:
    """Capture desktop screenshot into Pictures\\JimmyNotch."""
    try:
        from PIL import ImageGrab

        out_dir = Path.home() / "Pictures" / "JimmyNotch"
        out_dir.mkdir(parents=True, exist_ok=True)
        fname = f"notch_{dt.datetime.now().strftime('%Y%m%d_%H%M%S')}.png"
        path = out_dir / fname
        img = ImageGrab.grab(all_screens=True)
        img.save(path)
        return {"ok": True, "path": str(path), "name": fname}
    except Exception as e:
        return {"ok": False, "error": str(e)}


def run_shell_command(cmd: str) -> str:
    """Run a short non-interactive PowerShell (Windows) or sh (Linux) command."""
    text = (cmd or "").strip()
    if not text:
        return ""
    if IS_WINDOWS:
        argv = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command", text]
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    else:
        argv = ["sh", "-c", text]
        flags = 0
    try:
        proc = subprocess.run(
            argv,
            capture_output=True,
            text=True,
            timeout=15,
            errors="ignore",
            creationflags=flags,
        )
        out = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")
        out = out.strip() or f"(exit {proc.returncode})"
        return out[:3000]
    except subprocess.TimeoutExpired:
        return "Timed out after 15s."
    except Exception as e:
        return f"Error: {e}"
