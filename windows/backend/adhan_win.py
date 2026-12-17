"""Windows geolocation (Native Location + multi-provider HTTPS IP) and Adhan audio asset resolver."""
from __future__ import annotations

import json
import os
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

IS_WINDOWS = sys.platform == "win32"
NO_WIN = getattr(subprocess, "CREATE_NO_WINDOW", 0)
_UA = {"User-Agent": "JimmyNotch/2.0"}


def adhan_audio_path(prayer_name: str = "") -> Path | None:
    """Resolve bundled Yasser Al-Dosari Adhan MP3 (Fajr vs normal), frozen or from source."""
    base = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent.parent))
    fname = "adhan_dosari_fajr.mp3" if "fajr" in str(prayer_name or "").lower() else "adhan_dosari.mp3"
    candidates = [
        base / "assets" / "audio" / fname,
        Path(__file__).resolve().parent.parent / "assets" / "audio" / fname,
        Path.home() / ".local" / "share" / "caelestia-athan" / fname,
    ]
    for p in candidates:
        if p.is_file() and p.stat().st_size > 10_000:
            return p
    return None


def _reverse_geocode(lat: float, lon: float) -> tuple[str, str]:
    try:
        u = (
            "https://api.bigdatacloud.net/data/reverse-geocode-client"
            f"?latitude={lat:.5f}&longitude={lon:.5f}&localityLanguage=en"
        )
        req = urllib.request.Request(u, headers=_UA)
        with urllib.request.urlopen(req, timeout=4.0) as r:
            d = json.loads(r.read().decode("utf-8"))
        city = str(d.get("city") or d.get("locality") or d.get("principalSubdivision") or "").strip()
        country = str(d.get("countryName") or "").strip()
        return city, country
    except Exception:
        return "", ""


def _winrt_geolocator_coords() -> tuple[float, float] | None:
    """Query modern Windows 10/11 WinRT Geolocator (Wi-Fi BSSID triangulation / GPS) in-process."""
    if not IS_WINDOWS:
        return None

    async def _get() -> tuple[float, float] | None:
        from winrt.windows.devices.geolocation import Geolocator

        geo = Geolocator()
        pos = await geo.get_geoposition_async()
        if pos and pos.coordinate and pos.coordinate.point:
            pt = pos.coordinate.point.position
            lat, lon = float(pt.latitude), float(pt.longitude)
            if -90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0 and (abs(lat) > 0.01 or abs(lon) > 0.01):
                return lat, lon
        return None

    try:
        import asyncio

        return asyncio.run(_get())
    except Exception:
        return None


def _windows_native_coords() -> tuple[float, float] | None:
    """Query Windows Location Service (WinRT Geolocator first, then .NET GeoCoordinateWatcher)."""
    if not IS_WINDOWS:
        return None
    rt = _winrt_geolocator_coords()
    if rt is not None:
        return rt
    ps = (
        "Add-Type -AssemblyName System.Device; "
        "$w = New-Object System.Device.Location.GeoCoordinateWatcher; "
        "$w.TryStart($false, [TimeSpan]::FromMilliseconds(2200)) | Out-Null; "
        "for($i=0;$i -lt 12;$i++){"
        "  if(-not $w.Position.Location.IsUnknown){"
        "    Write-Output \"$($w.Position.Location.Latitude),$($w.Position.Location.Longitude)\"; break"
        "  }; Start-Sleep -Milliseconds 200"
        "}; $w.Stop()"
    )
    try:
        out = subprocess.check_output(
            ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command", ps],
            stderr=subprocess.DEVNULL,
            timeout=5,
            text=True,
            creationflags=NO_WIN,
        ).strip()
        if "," in out:
            lat_s, lon_s = out.splitlines()[0].split(",", 1)
            lat, lon = float(lat_s.strip()), float(lon_s.strip())
            if -90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0 and (abs(lat) > 0.01 or abs(lon) > 0.01):
                return lat, lon
    except Exception:
        pass
    return None


def detect_user_location() -> dict[str, Any]:
    """Auto-detect user's real city, country & coordinates (Windows Location -> HTTPS IP providers)."""
    if os.environ.get("JIMMY_SKIP_NET_DETECT"):
        return {"detected": False, "city": "", "country": "", "lat": None, "lon": None, "source": "skipped"}

    # 1) Windows native GPS / Wi-Fi Location Service (most accurate city when enabled in Windows)
    coords = _windows_native_coords()
    if coords is not None:
        lat, lon = coords
        city, country = _reverse_geocode(lat, lon)
        if city:
            return {"detected": True, "city": city, "country": country or "Morocco", "lat": lat, "lon": lon, "source": "win_geo"}

    # 2) Multi-provider HTTPS IP geolocation (works through firewalls & proxies without needing GPS permission)
    providers = [
        ("https://ipwho.is/", "city", "country", "latitude", "longitude", lambda d: bool(d.get("success", True))),
        ("https://ipapi.co/json/", "city", "country_name", "latitude", "longitude", lambda d: not d.get("error")),
        ("https://get.geojs.io/v1/ip/geo.json", "city", "country", "latitude", "longitude", lambda d: bool(d.get("city"))),
        ("http://ip-api.com/json/?fields=status,country,city,lat,lon", "city", "country", "lat", "lon", lambda d: d.get("status") == "success"),
    ]
    for url, k_city, k_country, k_lat, k_lon, check in providers:
        try:
            req = urllib.request.Request(url, headers=_UA)
            with urllib.request.urlopen(req, timeout=3.5) as r:
                d = json.loads(r.read().decode("utf-8"))
            if not isinstance(d, dict) or not check(d):
                continue
            city = str(d.get(k_city) or "").strip()
            country = str(d.get(k_country) or "").strip()
            if not city:
                continue
            try:
                lat = float(d[k_lat]) if d.get(k_lat) is not None else None
                lon = float(d[k_lon]) if d.get(k_lon) is not None else None
            except Exception:
                lat, lon = None, None
            return {
                "detected": True,
                "city": city,
                "country": country or "Morocco",
                "lat": lat,
                "lon": lon,
                "source": url.split("/")[2],
            }
        except Exception:
            continue

    return {"detected": False, "city": "", "country": "", "lat": None, "lon": None, "source": "none"}


def geocode_city(city: str, fallback_country: str = "Morocco") -> dict[str, Any]:
    """Resolve any city name worldwide to canonical (city, country, lat, lon) via Open-Meteo."""
    c = (city or "").strip()
    if not c or os.environ.get("JIMMY_SKIP_NET_DETECT"):
        return {"city": c or "Casablanca", "country": fallback_country, "lat": None, "lon": None}
    try:
        u = f"https://geocoding-api.open-meteo.com/v1/search?name={urllib.parse.quote(c)}&count=1&language=en"
        req = urllib.request.Request(u, headers=_UA)
        with urllib.request.urlopen(req, timeout=4.5) as r:
            d = json.loads(r.read().decode("utf-8"))
        res = (d.get("results") or [None])[0]
        if res:
            return {
                "city": str(res.get("name") or c),
                "country": str(res.get("country") or fallback_country),
                "lat": float(res["latitude"]) if res.get("latitude") is not None else None,
                "lon": float(res["longitude"]) if res.get("longitude") is not None else None,
            }
    except Exception:
        pass
    return {"city": c, "country": fallback_country, "lat": None, "lon": None}
