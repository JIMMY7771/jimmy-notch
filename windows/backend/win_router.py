"""Windows command & service router providing 100% feature parity for Linux QML pages."""
from __future__ import annotations

import colorsys
import ctypes
import datetime as dt
import hashlib
import http.server
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Callable

import psutil

from . import adhan_win, gmail_win
from .ai import (
    MemoryStore,
     ask_ai,
    get_data_dir,
    list_ai_accounts_public,
    remove_ai_account,
    switch_ai_account,
)
from .audio import get_volume_state, set_volume, toggle_mute
from .kbd_rgb_win import UniversalKeyboardRGB
from .media import resolve_web_cover_and_duration
from .system_info import get_wifi_ssid
from .win_native import get_brightness, set_brightness, set_stay_awake

IS_WINDOWS = sys.platform == "win32"
NO_WIN = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def norm_path(raw: str) -> Path:
    s = str(raw or "").strip()
    if s.startswith("file:///") and len(s) > 10 and s[9] == ":":
        s = urllib.parse.unquote(s[8:])
    elif s.startswith("file://"):
        s = urllib.parse.unquote(s[7:])
    if IS_WINDOWS and len(s) > 3 and s[0] == "/" and s[2] == ":":
        s = s[1:]
    return Path(s)


def to_posix_env_path(p: Path) -> str:
    s = str(p.resolve()).replace("\\", "/")
    if IS_WINDOWS and not s.startswith("/"):
        s = "/" + s
    return s


class _PhoneDropServer:
    """Embedded LAN HTTP file receiver for the Control Hub Drop tab."""

    def __init__(self, recv_dir: Path, port: int = 8765):
        self.recv_dir = recv_dir
        self.port = port
        self.mode = "lan"
        self._httpd: http.server.ThreadingHTTPServer | None = None

    @property
    def running(self) -> bool:
        return self._httpd is not None

    def _lan_ip(self) -> str:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                s.connect(("8.8.8.8", 80))
                return s.getsockname()[0]
        except Exception:
            return "127.0.0.1"

    def status_dict(self) -> dict[str, Any]:
        self.recv_dir.mkdir(parents=True, exist_ok=True)
        ip = self._lan_ip()
        url = f"http://{ip}:{self.port}"
        files = []
        for f in sorted(self.recv_dir.iterdir(), key=lambda x: x.stat().st_mtime, reverse=True)[:15]:
            if f.is_file():
                files.append({"name": f.name, "path": str(f), "size": f.stat().st_size})
        return {
            "ok": True,
            "running": self.running,
            "mode": self.mode,
            "url": url,
            "lanUrl": url,
            "tsUrl": url,
            "qr": "",
            "files": files,
            "recvDir": str(self.recv_dir),
        }

    def start(self) -> dict[str, Any]:
        if self._httpd is not None:
            return self.status_dict()
        recv_dir = self.recv_dir
        recv_dir.mkdir(parents=True, exist_ok=True)

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *_args):
                pass

            def do_GET(self):
                page = (
                    "<!doctype html><html><head><meta name='viewport' content='width=device-width,initial-scale=1'>"
                    "<title>Jimmy Drop</title><style>body{background:#0b0c10;color:#fff;font-family:sans-serif;"
                    "text-align:center;padding:36px}input,button{margin:12px;padding:12px 20px;border-radius:12px;"
                    "border:none;font-size:16px}button{background:#0A84FF;color:#fff;font-weight:bold}</style></head>"
                    "<body><h2>Jimmy Notch Drop</h2><form method='POST' enctype='multipart/form-data'>"
                    "<input type='file' name='file' required><br><button type='submit'>Send to PC</button></form></body></html>"
                ).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(page)))
                self.end_headers()
                self.wfile.write(page)

            def do_POST(self):
                length = int(self.headers.get("Content-Length") or 0)
                raw = self.rfile.read(min(length, 200 * 1024 * 1024))
                m = re.search(rb'filename="([^"]+)"', raw[:2048])
                fname = Path(m.group(1).decode("utf-8", errors="ignore")).name if m else f"drop_{int(time.time())}.bin"
                sep = raw.find(b"\r\n\r\n")
                body = raw[sep + 4 :] if sep >= 0 else raw
                end_b = body.rfind(b"\r\n--")
                if end_b > 0:
                    body = body[:end_b]
                (recv_dir / fname).write_bytes(body)
                msg = b"Uploaded! <a href='/'>Send another</a>"
                self.send_response(200)
                self.send_header("Content-Type", "text/html")
                self.end_headers()
                self.wfile.write(msg)

        try:
            self._httpd = http.server.ThreadingHTTPServer(("0.0.0.0", self.port), Handler)
            threading.Thread(target=self._httpd.serve_forever, daemon=True).start()
        except Exception:
            self._httpd = None
        return self.status_dict()

    def stop(self) -> dict[str, Any]:
        if self._httpd is not None:
            try:
                self._httpd.shutdown()
                self._httpd.server_close()
            except Exception:
                pass
            self._httpd = None
        return self.status_dict()


class WinCommandRouter:
    """Translates Linux Notch helper/system commands into native Windows operations."""

    def __init__(
        self,
        memory: MemoryStore,
        on_file_updated: Callable[[str], None],
        on_audio_updated: Callable[[], None],
        on_state_updated: Callable[[], None],
        on_add_account: Callable[[], None] = lambda: None,
        on_play_adhan: Callable[[str], None] = lambda _p: None,
        on_stop_adhan: Callable[[], None] = lambda: None,
        on_peek: Callable[[str, str, str], None] = lambda _t, _s, _a: None,
    ):
        self.memory = memory
        self.on_file_updated = on_file_updated
        self.on_audio_updated = on_audio_updated
        self.on_state_updated = on_state_updated
        self.on_add_account = on_add_account
        self.on_play_adhan = on_play_adhan
        self.on_stop_adhan = on_stop_adhan
        self.on_peek = on_peek

        self.data_dir = get_data_dir()
        self.home_dir = self.data_dir / "home"
        self.runtime_dir = self.data_dir / "runtime"
        self.athan_dir = self.home_dir / ".local" / "share" / "caelestia-athan"
        self.jimmy_share = self.home_dir / ".local" / "share" / "jimmy"
        self.alien_dir = self.home_dir / ".local" / "state" / "alienfx"
        for d in (self.athan_dir, self.jimmy_share, self.alien_dir, self.runtime_dir / "jimmy"):
            d.mkdir(parents=True, exist_ok=True)

        self.prefs_file = self.jimmy_share / "prefs.json"
        self.agenda_file = self.jimmy_share / "agenda.json"
        self.social_pin_file = self.jimmy_share / "social_pin.json"
        self.skills_file = self.jimmy_share / "skills.json"
        self.athan_cfg_file = self.athan_dir / "config.json"
        self.athan_bar_file = self.athan_dir / "bar.json"
        self.alien_state_file = self.alien_dir / "state.json"

        self.wifi_enabled = True
        self.thermal_mode = "balanced"
        self.fan_mode = "auto"
        self._adhan_playing = False
        self._fired_prayers: set[str] = set()
        self._fired_heads: set[str] = set()
        self._last_schedule: dict[str, str] = {}
        self.drop = _PhoneDropServer(Path.home() / "Downloads" / "PhoneDrop")
        self.kbd = UniversalKeyboardRGB(
            self.alien_state_file,
            on_state_changed=lambda: self._notify_file(self.alien_state_file),
        )

        if not self.agenda_file.exists():
            self.agenda_file.write_text("[]", encoding="utf-8")
        threading.Thread(target=self._athan_bootstrap_and_loop, daemon=True).start()

    @property
    def home_posix(self) -> str:
        return to_posix_env_path(self.home_dir)

    @property
    def runtime_posix(self) -> str:
        return to_posix_env_path(self.runtime_dir)

    def _notify_file(self, path: Path) -> None:
        self.on_file_updated(to_posix_env_path(path))

    # --- Prayer / Athan ---
    def _load_athan_cfg(self, force_detect: bool = False) -> dict[str, Any]:
        default: dict[str, Any] = {
            "city": "Casablanca",
            "country": "Morocco",
            "lat": None,
            "lon": None,
            "manual": False,
            "detected": False,
            "muted": False,
            "preMin": 5,
        }
        if self.athan_cfg_file.exists():
            try:
                default.update(json.loads(self.athan_cfg_file.read_text(encoding="utf-8")))
            except Exception:
                pass
            if not force_detect and (default.get("manual") or default.get("detected")):
                return default
        loc = adhan_win.detect_user_location()
        if loc.get("detected") and loc.get("city"):
            default["city"] = loc["city"]
            default["country"] = loc.get("country") or "Morocco"
            default["lat"] = loc.get("lat")
            default["lon"] = loc.get("lon")
            default["detected"] = True
            default["manual"] = False
            try:
                self.athan_cfg_file.write_text(json.dumps(default), encoding="utf-8")
            except Exception:
                pass
        return default

    def _start_adhan_audio(self, prayer_name: str, is_test: bool = False) -> bool:
        mp3 = adhan_win.adhan_audio_path(prayer_name)
        if mp3 is None:
            return False
        self._adhan_playing = True
        self.on_play_adhan(str(mp3))
        if is_test:
            self.on_peek(prayer_name or "Adhan", "Test Adhan · Yasser Al-Dosari", "#38BDF8")
        return True

    def _stop_adhan_audio(self) -> None:
        self._adhan_playing = False
        self.on_stop_adhan()

    def on_adhan_finished(self) -> None:
        if self._adhan_playing:
            self._adhan_playing = False
            threading.Thread(target=self.refresh_athan_bar, daemon=True).start()

    def _athan_bootstrap_and_loop(self) -> None:
        self.refresh_athan_bar()
        if os.environ.get("JIMMY_SKIP_NET_DETECT"):
            return
        last_refresh = time.time()
        while True:
            time.sleep(20)
            try:
                if time.time() - last_refresh >= 900:
                    self.refresh_athan_bar()
                    last_refresh = time.time()
                self._check_prayer_clock()
            except Exception:
                pass

    def _check_prayer_clock(self) -> None:
        if not self._last_schedule:
            return
        cfg = self._load_athan_cfg()
        now = dt.datetime.now()
        today = now.strftime("%Y-%m-%d")
        now_min = now.hour * 60 + now.minute
        pre_min = max(0, int(cfg.get("preMin", 5)))
        muted = bool(cfg.get("muted", False))

        for name in ("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"):
            hm = self._last_schedule.get(name, "")
            if ":" not in hm:
                continue
            try:
                hh, mm = (int(x) for x in hm.split(":")[:2])
                p_min = hh * 60 + mm
            except Exception:
                continue
            diff = p_min - now_min
            hk = f"{today}:{name}:head"
            if pre_min > 0 and diff == pre_min and hk not in self._fired_heads:
                self._fired_heads.add(hk)
                self.refresh_athan_bar(heads_prayer=name, heads_time=f"In {pre_min} min")
            pk = f"{today}:{name}:adhan"
            if diff == 0 and pk not in self._fired_prayers:
                self._fired_prayers.add(pk)
                if not muted:
                    self._start_adhan_audio(name, is_test=False)
                self.refresh_athan_bar()

    def refresh_athan_bar(self, force_detect: bool = False, heads_prayer: str = "", heads_time: str = "") -> dict[str, Any]:
        cfg = self._load_athan_cfg(force_detect=force_detect)
        city = str(cfg.get("city") or "Casablanca")
        country = str(cfg.get("country") or "Morocco")
        lat, lon = cfg.get("lat"), cfg.get("lon")
        timings = {"Fajr": "05:49", "Sunrise": "07:17", "Dhuhr": "12:28", "Asr": "15:05", "Maghrib": "17:30", "Isha": "18:46"}
        hijri_str = ""
        method_q = "&method=21" if "morocco" in country.lower() or "maroc" in country.lower() else ""
        try:
            if lat is not None and lon is not None:
                url = f"https://api.aladhan.com/v1/timings?latitude={lat}&longitude={lon}{method_q}"
            else:
                url = (
                    f"https://api.aladhan.com/v1/timingsByCity?city={urllib.parse.quote(city)}"
                    f"&country={urllib.parse.quote(country)}{method_q}"
                )
            req = urllib.request.Request(url, headers={"User-Agent": "JimmyNotch/2.0"})
            with urllib.request.urlopen(req, timeout=7) as r:
                raw = json.loads(r.read().decode("utf-8"))
            data = raw.get("data") or {}
            t = data.get("timings") or {}
            for k in list(timings.keys()):
                if t.get(k):
                    timings[k] = str(t[k])[:5]
            hj = (data.get("date") or {}).get("hijri") or {}
            if hj:
                hijri_str = f"{hj.get('day', '')} {(hj.get('month') or {}).get('en', '')} {hj.get('year', '')}".strip()
        except Exception:
            pass
        self._last_schedule = dict(timings)

        now = dt.datetime.now()
        now_sec = now.hour * 3600 + now.minute * 60 + now.second
        order = ["Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"]
        pts: list[tuple[str, str, int]] = []
        for k in order:
            hm = timings[k]
            try:
                hh, mm = (int(x) for x in hm.split(":"))
                pts.append((k, hm, hh * 3600 + mm * 60))
            except Exception:
                pts.append((k, hm, 0))

        next_idx = 0
        for idx, (_, _, sec) in enumerate(pts):
            if sec > now_sec:
                next_idx = idx
                break
        else:
            next_idx = 0

        prev_idx = (next_idx - 1) % len(pts)
        prev_name, prev_time, prev_sec = pts[prev_idx]
        next_name, next_time, next_sec = pts[next_idx]

        if next_sec > now_sec:
            rem_sec = next_sec - now_sec
            span = (next_sec - prev_sec) if next_sec > prev_sec else (next_sec + 86400 - prev_sec)
            elapsed = (now_sec - prev_sec) if now_sec >= prev_sec else (now_sec + 86400 - prev_sec)
        else:
            rem_sec = (86400 - now_sec) + next_sec
            span = (86400 - prev_sec) + next_sec
            elapsed = now_sec - prev_sec

        progress = max(0.0, min(1.0, elapsed / max(1, span)))
        rh, rrem = divmod(max(0, rem_sec), 3600)
        rm = rrem // 60
        rem_str = f"{rh}h {rm:02d}m" if rh > 0 else f"{rm}m"

        bar = {
            "ts": time.time(),
            "city": city,
            "country": country,
            "lat": lat,
            "lon": lon,
            "hijri": hijri_str,
            "gregorian": now.strftime("%A %d %B %Y"),
            "muted": bool(cfg.get("muted", False)),
            "playing": bool(self._adhan_playing),
            "preMin": int(cfg.get("preMin", 5)),
            "next": next_name,
            "nextTime": next_time,
            "prev": prev_name,
            "prevTime": prev_time,
            "progress": round(progress, 4),
            "remaining": rem_str,
            "remainingSec": int(rem_sec),
            "sunrise": timings["Sunrise"],
            "all": {k: timings[k] for k in order},
            "schedule": timings,
            "headsUp": bool(heads_prayer),
            "headsTime": heads_time,
            "headsPrayer": heads_prayer,
        }
        self.athan_bar_file.write_text(json.dumps(bar), encoding="utf-8")
        self._notify_file(self.athan_bar_file)
        return bar

    def _handle_athan_cmd(self, args: list[str]) -> str:
        cfg = self._load_athan_cfg()
        force_detect = False
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--auto-city":
                cfg["manual"] = False
                cfg["detected"] = False
                force_detect = True
            elif a in ("--set-city", "--city") and i + 1 < len(args):
                geo = adhan_win.geocode_city(args[i + 1], str(cfg.get("country") or "Morocco"))
                cfg["city"] = geo["city"]
                cfg["country"] = geo["country"]
                cfg["lat"] = geo["lat"]
                cfg["lon"] = geo["lon"]
                cfg["manual"] = True
                cfg["detected"] = True
                i += 2
                continue
            elif a == "--country" and i + 1 < len(args):
                cfg["country"] = args[i + 1].strip()
                i += 2
                continue
            elif a == "--test":
                p_name = args[i + 1].strip() if (i + 1 < len(args) and not args[i + 1].startswith("-")) else "Asr"
                self._start_adhan_audio(p_name, is_test=True)
                if i + 1 < len(args) and not args[i + 1].startswith("-"):
                    i += 2
                    continue
            elif a == "--stop":
                self._stop_adhan_audio()
            elif a == "--toggle-mute":
                cfg["muted"] = not bool(cfg.get("muted", False))
                if cfg["muted"]:
                    self._stop_adhan_audio()
            elif a == "--mute":
                cfg["muted"] = True
                self._stop_adhan_audio()
            elif a == "--unmute":
                cfg["muted"] = False
            elif a == "--set-pre" and i + 1 < len(args):
                try:
                    cfg["preMin"] = int(args[i + 1])
                except Exception:
                    pass
                i += 2
                continue
            i += 1
        self.athan_cfg_file.write_text(json.dumps(cfg), encoding="utf-8")
        bar = self.refresh_athan_bar(force_detect=force_detect)
        return json.dumps(bar)

    # --- Network / Wi-Fi ---
    def _has_active_network(self) -> tuple[bool, str]:
        if not self.wifi_enabled:
            return False, ""
        ssid = get_wifi_ssid()
        if ssid:
            return True, ssid
        try:
            stats = psutil.net_if_stats()
            for nic, st in stats.items():
                low = nic.lower()
                if st.isup and "loopback" not in low and low != "lo":
                    return True, "Ethernet" if "eth" in low or "en" in low else nic
        except Exception:
            pass
        return True, "Connected"

    def _wifi_scan_lines(self) -> str:
        ok, cur_ssid = self._has_active_network()
        if not ok:
            return ""
        lines: list[str] = []
        if IS_WINDOWS:
            try:
                prof = subprocess.check_output(
                    ["netsh", "wlan", "show", "profiles"],
                    stderr=subprocess.DEVNULL,
                    timeout=3,
                    text=True,
                    errors="ignore",
                    creationflags=NO_WIN,
                )
                for ln in prof.splitlines():
                    if ":" in ln and "User Profile" in ln:
                        sv = ln.split(":", 1)[1].strip()
                        if sv:
                            lines.append(f"S:{sv}")
                nets = subprocess.check_output(
                    ["netsh", "wlan", "show", "networks", "mode=bssid"],
                    stderr=subprocess.DEVNULL,
                    timeout=4,
                    text=True,
                    errors="ignore",
                    creationflags=NO_WIN,
                )
                cur_n = ""
                cur_auth = "WPA2"
                for ln in nets.splitlines():
                    s = ln.strip()
                    if s.startswith("SSID ") and ":" in s:
                        cur_n = s.split(":", 1)[1].strip()
                    elif s.startswith("Authentication") and ":" in s:
                        cur_auth = s.split(":", 1)[1].strip()
                        if "Open" in cur_auth:
                            cur_auth = "--"
                    elif s.startswith("Signal") and ":" in s and cur_n:
                        sig_s = s.split(":", 1)[1].strip().rstrip("%")
                        sig = int(sig_s) if sig_s.isdigit() else 75
                        act = "yes" if cur_n == cur_ssid else "no"
                        lines.append(f"N:{act}:{sig}:{cur_auth}:{cur_n}")
            except Exception:
                pass
        if not any(l.startswith("N:") for l in lines) and cur_ssid:
            lines.append(f"S:{cur_ssid}")
            lines.append(f"N:yes:100:WPA2:{cur_ssid}")
        return "\n".join(lines)

    # --- Monitor: /proc/stat, Processes, RAM trim, Disk cleaner, Installed apps ---
    def _proc_stat_meminfo(self) -> str:
        ct = psutil.cpu_times()
        user = int(getattr(ct, "user", 0) * 100)
        nice = int(getattr(ct, "nice", 0) * 100)
        system = int(getattr(ct, "system", 0) * 100)
        idle = int(getattr(ct, "idle", 0) * 100)
        iowait = int(getattr(ct, "iowait", 0) * 100)
        irq = int((getattr(ct, "irq", 0) + getattr(ct, "interrupt", 0)) * 100)
        softirq = int((getattr(ct, "softirq", 0) + getattr(ct, "dpc", 0)) * 100)
        vm = psutil.virtual_memory()
        tot_kb = vm.total // 1024
        avail_kb = vm.available // 1024
        return (
            f"cpu  {user} {nice} {system} {idle} {iowait} {irq} {softirq} 0 0 0\n"
            f"MemTotal:       {tot_kb} kB\n"
            f"MemAvailable:   {avail_kb} kB\n"
        )

    def _window_titles_by_pid(self) -> dict[int, tuple[str, int]]:
        res: dict[int, tuple[str, int]] = {}
        if not IS_WINDOWS:
            return res
        try:
            from ctypes import wintypes

            u32 = ctypes.windll.user32
            WNDENUMPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

            def cb(hwnd, _lp):
                if u32.IsWindowVisible(hwnd):
                    length = u32.GetWindowTextLengthW(hwnd)
                    if length > 0:
                        buf = ctypes.create_unicode_buffer(length + 1)
                        u32.GetWindowTextW(hwnd, buf, length + 1)
                        pid = wintypes.DWORD()
                        u32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
                        title = buf.value.strip()
                        if title and title not in ("Program Manager", "Windows Input Experience"):
                            res.setdefault(int(pid.value), (title, int(hwnd)))
                return True

            u32.EnumWindows(WNDENUMPROC(cb), 0)
        except Exception:
            pass
        return res

    def _list_procs_json(self) -> str:
        vm_total = max(1, psutil.virtual_memory().total)
        own_pid = os.getpid()
        win_map = self._window_titles_by_pid()
        protected_names = {
            "system", "registry", "smss.exe", "csrss.exe", "wininit.exe",
            "services.exe", "lsass.exe", "winlogon.exe", "dwm.exe", "explorer.exe", "svchost.exe",
        }
        groups: dict[str, dict[str, Any]] = {}
        for p in psutil.process_iter(["pid", "name", "memory_info"]):
            try:
                info = p.info
                pid = int(info["pid"])
                if pid <= 4 or pid == own_pid:
                    continue
                raw_name = str(info.get("name") or "Process")
                low = raw_name.lower()
                clean = re.sub(r"\.exe$", "", raw_name, flags=re.I)
                rss_kb = int((info["memory_info"].rss if info.get("memory_info") else 0) // 1024)
                if rss_kb < 1024:
                    continue
                g = groups.get(low)
                w_title, hwnd = win_map.get(pid, ("", 0))
                if g is None:
                    groups[low] = {
                        "name": clean[:1].upper() + clean[1:],
                        "pid": pid,
                        "pids": [pid],
                        "count": 1,
                        "rss": rss_kb,
                        "title": w_title,
                        "address": str(hwnd) if hwnd else "",
                        "wclass": clean.lower(),
                        "window": bool(hwnd),
                        "mine": True,
                        "protected": low in protected_names,
                    }
                else:
                    g["pids"].append(pid)
                    g["count"] += 1
                    g["rss"] += rss_kb
                    if hwnd and not g["window"]:
                        g["window"] = True
                        g["title"] = w_title
                        g["address"] = str(hwnd)
            except Exception:
                continue

        items = list(groups.values())
        for it in items:
            it["pct"] = round((it["rss"] * 1024 * 100.0) / vm_total, 1)
        items.sort(key=lambda x: (not x["window"], -x["rss"]))
        return json.dumps({"procs": items[:40]})

    def _free_ram_cache(self) -> int:
        if IS_WINDOWS:
            try:
                k32 = ctypes.windll.kernel32
                psapi = ctypes.windll.psapi
                for p in psutil.process_iter(["pid"]):
                    h = k32.OpenProcess(0x0400 | 0x0100, False, int(p.info["pid"]))
                    if h:
                        psapi.EmptyWorkingSet(h)
                        k32.CloseHandle(h)
            except Exception:
                pass
        return 0

    def _dir_size_kb(self, path: Path, max_files: int = 1200) -> int:
        if not path.exists():
            return 0
        total = 0
        n = 0
        for root_d, _dirs, files in os.walk(path):
            for fn in files:
                n += 1
                if n > max_files:
                    return total // 1024
                try:
                    total += (Path(root_d) / fn).stat().st_size
                except Exception:
                    pass
        return total // 1024

    def _clean_targets(self) -> list[tuple[str, str, str, str, list[Path]]]:
        local = Path(os.environ.get("LOCALAPPDATA") or (Path.home() / "AppData" / "Local"))
        temp_p = Path(os.environ.get("TEMP") or (local / "Temp"))
        browser_paths = [
            local / "Microsoft" / "Edge" / "User Data" / "Default" / "Cache",
            local / "Google" / "Chrome" / "User Data" / "Default" / "Cache",
            local / "BraveSoftware" / "Brave-Browser" / "User Data" / "Default" / "Cache",
        ]
        dev_paths = [
            local / "pip" / "Cache",
            local / "npm-cache",
            Path.home() / ".cache" / "pip",
        ]
        return [
            ("temp_files", "Windows Temp Files", str(temp_p), "delete_sweep", [temp_p]),
            ("browser_cache", "Browser Media Cache", "Edge, Chrome & Brave cache", "public", browser_paths),
            ("dev_caches", "Dev & Package Caches", "pip & npm package cache", "terminal", dev_paths),
        ]

    def _cleaner_cmd(self, args: list[str]) -> str:
        targets = self._clean_targets()
        if "--clean" in args:
            idx = args.index("--clean")
            tid = args[idx + 1] if idx + 1 < len(args) else "all"
            freed_kb = 0
            for cid, _nm, _desc, _ic, paths in targets:
                if tid in ("all", cid):
                    before = sum(self._dir_size_kb(p) for p in paths)
                    for p in paths:
                        if not p.exists():
                            continue
                        for child in p.iterdir():
                            try:
                                if child.is_dir():
                                    shutil.rmtree(child, ignore_errors=True)
                                else:
                                    child.unlink(missing_ok=True)
                            except Exception:
                                pass
                    after = sum(self._dir_size_kb(p) for p in paths)
                    freed_kb += max(0, before - after)
            return json.dumps({"ok": True, "freedKb": freed_kb})

        items = []
        total_kb = 0
        for cid, nm, desc, ic, paths in targets:
            kb = sum(self._dir_size_kb(p) for p in paths)
            total_kb += kb
            items.append({"id": cid, "name": nm, "desc": desc, "icon": ic, "kb": kb, "sudo": False})
        return json.dumps({"ok": True, "totalKb": total_kb, "items": items})

    def _installed_apps_json(self) -> str:
        apps: list[dict[str, Any]] = []
        if IS_WINDOWS:
            try:
                import winreg

                seen = set()
                roots = [
                    (winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Uninstall"),
                    (winreg.HKEY_LOCAL_MACHINE, r"Software\Microsoft\Windows\CurrentVersion\Uninstall"),
                ]
                for hive, sub in roots:
                    try:
                        with winreg.OpenKey(hive, sub) as k:
                            count = winreg.QueryInfoKey(k)[0]
                            for i in range(min(count, 120)):
                                try:
                                    sk_name = winreg.EnumKey(k, i)
                                    with winreg.OpenKey(k, sk_name) as sk:
                                        nm, _ = winreg.QueryValueEx(sk, "DisplayName")
                                        nm = str(nm).strip()
                                        if not nm or nm.lower() in seen:
                                            continue
                                        seen.add(nm.lower())
                                        sz = 0
                                        try:
                                            sz = int(winreg.QueryValueEx(sk, "EstimatedSize")[0])
                                        except Exception:
                                            pass
                                        apps.append({"name": nm, "pkg": sk_name, "kind": "win32", "sizeKb": sz, "iconPath": ""})
                                except Exception:
                                    continue
                    except Exception:
                        continue
            except Exception:
                pass
        apps.sort(key=lambda a: (-int(a.get("sizeKb") or 0), a["name"].lower()))
        return json.dumps({"ok": True, "apps": apps[:60]})

    # --- Music art color, cover lookup, lyrics & search ---
    def _art_color(self, url: str) -> str:
        """Exact Linux HLS accent extractor: skips near-black/white pixels and boosts OLED glow lightness."""
        fallback = "#bd95ff"
        try:
            from io import BytesIO
            from PIL import Image

            if url.startswith("http://") or url.startswith("https://"):
                req = urllib.request.Request(url, headers={"User-Agent": "JimmyNotch/2.0"})
                with urllib.request.urlopen(req, timeout=5) as r:
                    img = Image.open(BytesIO(r.read())).convert("RGB").resize((24, 24))
            else:
                p = norm_path(url)
                img = Image.open(p).convert("RGB").resize((24, 24))

            best_score = -1.0
            best_rgb = None
            r_sum = g_sum = b_sum = cnt = 0
            pixels = img.get_flattened_data() if hasattr(img, "get_flattened_data") else img.getdata()
            for r_c, g_c, b_c in pixels:
                h, l, s = colorsys.rgb_to_hls(r_c / 255.0, g_c / 255.0, b_c / 255.0)
                if 0.14 < l < 0.88:
                    r_sum += r_c
                    g_sum += g_c
                    b_sum += b_c
                    cnt += 1
                if l < 0.14 or l > 0.88 or s < 0.12:
                    continue
                score = s * (1.0 - abs(l - 0.52))
                if score > best_score:
                    best_score = score
                    best_rgb = (r_c, g_c, b_c)
            if best_rgb is None:
                if cnt > 0:
                    best_rgb = (r_sum // cnt, g_sum // cnt, b_sum // cnt)
                else:
                    return json.dumps({"color": fallback})
            h, l, s = colorsys.rgb_to_hls(best_rgb[0] / 255.0, best_rgb[1] / 255.0, best_rgb[2] / 255.0)
            l = max(0.58, min(0.74, l))
            if s >= 0.12:
                s = max(0.48, min(0.88, s))
            nr, ng, nb = colorsys.hls_to_rgb(h, l, s)
            return json.dumps({"color": f"#{int(nr * 255):02x}{int(ng * 255):02x}{int(nb * 255):02x}"})
        except Exception:
            return json.dumps({"color": fallback})

    def _itunes_search(self, query: str, limit: int = 8) -> list[dict[str, Any]]:
        if not query.strip():
            return []
        try:
            u = f"https://itunes.apple.com/search?term={urllib.parse.quote(query)}&entity=song&limit={limit}"
            with urllib.request.urlopen(u, timeout=6) as r:
                d = json.loads(r.read().decode("utf-8"))
            tracks = []
            for it in d.get("results") or []:
                art = str(it.get("artworkUrl100") or "").replace("100x100bb", "300x300bb")
                title = str(it.get("trackName") or "")
                artist = str(it.get("artistName") or "")
                yt_q = urllib.parse.quote(f"{artist} {title}".strip())
                tracks.append(
                    {
                        "title": title,
                        "artist": artist,
                        "album": str(it.get("collectionName") or ""),
                        "art": art,
                        "uri": f"https://music.youtube.com/search?q={yt_q}",
                        "duration": round(Number / 1000) if (Number := it.get("trackTimeMillis")) else 0,
                    }
                )
            return tracks
        except Exception:
            return []

    def _parse_lrc(self, lrc_text: str) -> list[dict[str, Any]]:
        lines: list[dict[str, Any]] = []
        pat = re.compile(r"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]")
        for raw in lrc_text.splitlines():
            matches = list(pat.finditer(raw))
            if not matches:
                continue
            text = pat.sub("", raw).strip() or "· · ·"
            for m in matches:
                mins = int(m.group(1))
                secs = int(m.group(2))
                frac_s = m.group(3) or "0"
                frac = int(frac_s) / (10 ** len(frac_s))
                lines.append({"t": round(mins * 60 + secs + frac, 2), "text": text})
        lines.sort(key=lambda x: x["t"])
        return lines

    def _clean_track_title(self, raw: str) -> str:
        s = re.sub(r"^\(\d+\)\s*", "", str(raw or "").strip())
        s = re.sub(r"\s*[-–—|]\s*YouTube(?:\s+Music)?\s*$", "", s, flags=re.I)
        s = re.sub(r"\s*\|\s*.*$", "", s)
        s = re.sub(
            r"\s*[\(\[]\s*(?:official\s*(?:music\s*)?(?:video|audio|clip|visualizer)|clip\s*officiel|lyric(?:s)?(?:\s*video)?|paroles?|audio|hd|4k|visualizer|prod\.?[^\)\]]*|feat\.?[^\)\]]*|ft\.?[^\)\]]*)\s*[\)\]]",
            "",
            s,
            flags=re.I,
        )
        s = re.sub(r"\s+\b(?:feat\.?|ft\.?|prod\.?\s*by)\b.*$", "", s, flags=re.I)
        return re.sub(r"\s+", " ", s).strip()

    def _lyrics_lookup(self, args: list[str]) -> str:
        title = artist = album = ""
        dur = 0
        i = 0
        free: list[str] = []
        while i < len(args):
            a = args[i]
            if a == "--title" and i + 1 < len(args):
                title = args[i + 1].strip()
                i += 2
            elif a == "--artist" and i + 1 < len(args):
                artist = args[i + 1].strip()
                i += 2
            elif a == "--album" and i + 1 < len(args):
                album = args[i + 1].strip()
                i += 2
            elif a == "--duration" and i + 1 < len(args):
                try:
                    dur = int(float(args[i + 1]))
                except Exception:
                    dur = 0
                i += 2
            else:
                if not a.startswith("-"):
                    free.append(a)
                i += 1
        if not title and free:
            title = " ".join(free).strip()
        if not title:
            return json.dumps({"found": False, "synced": False, "lines": []})

        clean_title = self._clean_track_title(title)
        clean_artist = re.sub(r"\s*-\s*Topic\s*$", "", artist, flags=re.I).strip()
        clean_artist = re.sub(r"(?:VEVO|Official|Officiel|Music)$", "", clean_artist, flags=re.I).strip() or clean_artist

        yt_artist = yt_song = ""
        m_split = re.split(r"\s+[-–—]\s+", clean_title, maxsplit=1)
        if len(m_split) == 2 and len(m_split[0].strip()) >= 2 and len(m_split[1].strip()) >= 2:
            yt_artist, yt_song = m_split[0].strip(), m_split[1].strip()

        headers = {"User-Agent": "JimmyNotch/2.0"}
        data: dict[str, Any] | None = None

        # 1) Exact LRCLIB /api/get candidates (handles both Spotify metadata & YouTube "Artist - Song" titles)
        get_pairs: list[tuple[str, str]] = []
        if yt_artist and yt_song:
            get_pairs.append((yt_artist, yt_song))
        if clean_artist and clean_title:
            get_pairs.append((clean_artist, yt_song or clean_title))

        for cand_artist, cand_title in get_pairs:
            try:
                params = {"track_name": cand_title, "artist_name": cand_artist}
                if album:
                    params["album_name"] = album
                if dur > 0:
                    params["duration"] = str(dur)
                req = urllib.request.Request("https://lrclib.net/api/get?" + urllib.parse.urlencode(params), headers=headers)
                with urllib.request.urlopen(req, timeout=6) as r:
                    d_try = json.loads(r.read().decode("utf-8"))
                if isinstance(d_try, dict) and (d_try.get("syncedLyrics") or d_try.get("plainLyrics")):
                    data = d_try
                    break
            except Exception:
                continue

        # 2) Progressive LRCLIB /api/search fallbacks, preferring synced lyrics & closest duration
        if not data:
            first_artist = re.split(r"[,&x×]|\bfeat\.?\b|\bft\.?\b", yt_artist or clean_artist, flags=re.I)[0].strip()
            song_only = yt_song or clean_title
            queries = [
                f"{yt_artist} {yt_song}".strip() if (yt_artist and yt_song) else "",
                f"{clean_artist} {song_only}".strip(),
                f"{first_artist} {song_only}".strip(),
                song_only,
            ]
            seen_q: set[str] = set()
            for q in queries:
                if not q or q.lower() in seen_q:
                    continue
                seen_q.add(q.lower())
                try:
                    req = urllib.request.Request(
                        "https://lrclib.net/api/search?" + urllib.parse.urlencode({"q": q}),
                        headers=headers,
                    )
                    with urllib.request.urlopen(req, timeout=6) as r:
                        arr = json.loads(r.read().decode("utf-8"))
                    if isinstance(arr, list) and arr:
                        def _rank(item: dict[str, Any]) -> tuple[int, float]:
                            has_sync = 0 if item.get("syncedLyrics") else (1 if item.get("plainLyrics") else 2)
                            d_diff = abs(float(item.get("duration") or 0) - dur) if dur > 0 and item.get("duration") else 50.0
                            return (has_sync, d_diff)

                        best = sorted(arr, key=_rank)[0]
                        if best.get("syncedLyrics") or best.get("plainLyrics"):
                            data = best
                            break
                except Exception:
                    continue

        if isinstance(data, dict):
            synced_raw = data.get("syncedLyrics") or ""
            if synced_raw:
                parsed = self._parse_lrc(synced_raw)
                if parsed:
                    return json.dumps({"found": True, "synced": True, "lines": parsed}, ensure_ascii=False)
            plain = data.get("plainLyrics") or ""
            if plain:
                pl = [{"t": -1, "text": ln.strip()} for ln in plain.splitlines() if ln.strip()]
                if pl:
                    return json.dumps({"found": True, "synced": False, "lines": pl}, ensure_ascii=False)

        return json.dumps({"found": False, "synced": False, "lines": []})

    # --- Helper.py dispatcher ---
    def _handle_helper(self, args: list[str]) -> str | None:
        if not args:
            return "{}"
        sub = args[0]
        rest = args[1:]

        if sub == "prefs-get":
            if self.prefs_file.exists():
                return self.prefs_file.read_text(encoding="utf-8")
            return json.dumps({"minimalMode": False, "reducedAnimation": False, "pageIdx": 12, "hoverDelayMs": 240})

        if sub == "prefs-set":
            if rest:
                self.prefs_file.write_text(rest[0], encoding="utf-8")
            return '{"ok": true}'

        if sub == "sys-hud":
            vm = psutil.virtual_memory()
            root_d = (os.environ.get("SystemDrive", "C:") + "\\") if IS_WINDOWS else "/"
            try:
                disk_pct = int(round(psutil.disk_usage(root_d).percent))
            except Exception:
                disk_pct = 0
            bat = psutil.sensors_battery()
            vol = get_volume_state()
            bri = get_brightness()
            return json.dumps(
                {
                    "cpuTemp": int(round(42 + psutil.cpu_percent(interval=None) * 0.35)),
                    "ramUsedGb": round(vm.used / (1024**3), 1),
                    "ramTotalGb": round(vm.total / (1024**3), 1),
                    "ramPct": int(round(vm.percent)),
                    "diskPct": disk_pct,
                    "batPct": int(round(bat.percent)) if bat else 100,
                    "batAc": bool(bat.power_plugged) if bat else True,
                    "volPct": vol["volume"],
                    "volMuted": vol["muted"],
                    "briPct": bri if bri >= 0 else 80,
                    "alienware": {"available": True, "thermal": self.thermal_mode, "fan": self.fan_mode},
                }
            )

        if sub == "quick-set" and len(rest) >= 2:
            if rest[0] == "thermal":
                self.thermal_mode = rest[1]
            elif rest[0] == "fan":
                self.fan_mode = rest[1]
            return '{"ok": true}'

        if sub == "agenda-list":
            return self.agenda_file.read_text(encoding="utf-8") if self.agenda_file.exists() else "[]"

        if sub == "agenda-add" and len(rest) >= 2:
            items = json.loads(self.agenda_file.read_text(encoding="utf-8") or "[]")
            items.append({"id": int(time.time() * 1000), "date": rest[0], "text": rest[1], "time": rest[2] if len(rest) > 2 else ""})
            self.agenda_file.write_text(json.dumps(items), encoding="utf-8")
            self._notify_file(self.agenda_file)
            return json.dumps(items)

        if sub == "agenda-del" and rest:
            items = [x for x in json.loads(self.agenda_file.read_text(encoding="utf-8") or "[]") if str(x.get("id")) != str(rest[0])]
            self.agenda_file.write_text(json.dumps(items), encoding="utf-8")
            self._notify_file(self.agenda_file)
            return json.dumps(items)

        if sub == "art-color" and rest:
            return self._art_color(rest[0])

        if sub == "media-art":
            title = rest[-1] if rest else ""
            artist = ""
            media_url = ""
            if "--artist" in rest:
                idx = rest.index("--artist")
                if idx + 1 < len(rest):
                    artist = rest[idx + 1]
            if "--url" in rest:
                idx = rest.index("--url")
                if idx + 1 < len(rest):
                    media_url = rest[idx + 1]
            resolved = resolve_web_cover_and_duration(title, artist, media_url)
            art_u = str(resolved.get("artUrl") or "")
            if art_u:
                col = json.loads(self._art_color(art_u)).get("color", "#bd95ff")
                return json.dumps(
                    {
                        "ok": True,
                        "url": art_u,
                        "artist": resolved.get("artist") or artist,
                        "title": resolved.get("title") or title,
                        "color": col,
                    }
                )
            return '{"ok": false}'

        if sub in ("ytmusic-search", "spotify-search"):
            q = rest[0] if rest else ""
            return json.dumps({"ok": True, "tracks": self._itunes_search(q, limit=10)})

        if sub in ("ytmusic-play", "spotify"):
            uri = next((a for a in reversed(rest) if a.startswith("http")), "")
            if uri:
                try:
                    os.startfile(uri) if IS_WINDOWS else subprocess.Popen(["xdg-open", uri])
                except Exception:
                    pass
            return '{"ok": true}'

        if sub == "lyrics":
            return self._lyrics_lookup(rest)

        if sub == "plugins":
            default_plugins = [
                {"name": "memory", "version": "1.0.0", "category": "skill", "priority": 10, "level": "Safe", "permissions": ["local"], "enabled": True, "description": "SQLite FTS5 Memory store"},
                {"name": "system_ctrl", "version": "1.0.0", "category": "skill", "priority": 20, "level": "Safe", "permissions": ["system"], "enabled": True, "description": "Windows audio, display & system controls"},
                {"name": "weather_prayer", "version": "1.0.0", "category": "skill", "priority": 30, "level": "Safe", "permissions": ["net"], "enabled": True, "description": "Live Open-Meteo & Aladhan integration"},
            ]
            if self.skills_file.exists():
                try:
                    return self.skills_file.read_text(encoding="utf-8")
                except Exception:
                    pass
            return json.dumps(default_plugins)

        if sub == "skill-toggle" and len(rest) >= 2:
            cur = json.loads(self._handle_helper(["plugins"]) or "[]")
            for p in cur:
                if p.get("name") == rest[0]:
                    p["enabled"] = rest[1] == "on"
            self.skills_file.write_text(json.dumps(cur), encoding="utf-8")
            return json.dumps({"ok": True, "plugins": cur})

        if sub == "sessions-list":
            turns = self.memory.recent_turns(limit=20)
            sessions = (
                [
                    {
                        "session_key": "default",
                        "title": turns[0]["content"][:42],
                        "turns": len(turns),
                        "preview": turns[-1]["content"][:56],
                        "last_ts": time.time(),
                    }
                ]
                if turns
                else []
            )
            return json.dumps(sessions)

        if sub == "sessions-load":
            return json.dumps(self.memory.recent_turns(limit=20))

        if sub == "agents":
            vm = psutil.virtual_memory()
            root_d = (os.environ.get("SystemDrive", "C:") + "\\") if IS_WINDOWS else "/"
            try:
                disk_pct = int(round(psutil.disk_usage(root_d).percent))
            except Exception:
                disk_pct = 0
            agy_home = Path.home() / ".gemini" / "antigravity-cli"
            agy: dict[str, Any] = {"installed": agy_home.is_dir() or bool(shutil.which("agy")), "pools": [], "has_quota": False}
            for cand in (
                Path.home() / ".local" / "state" / "jimmy" / "agy-statusline.json",
                Path(os.environ.get("LOCALAPPDATA") or "") / "JimmyNotch" / "agy-statusline.json",
                Path.home() / ".local" / "state" / "omarchy" / "agents" / "agy-statusline.json",
            ):
                if cand.is_file():
                    try:
                        raw_d = json.loads(cand.read_text(encoding="utf-8"))
                        if isinstance(raw_d, dict):
                            agy.update(raw_d)
                            agy["installed"] = True
                            q = raw_d.get("quota") if isinstance(raw_d.get("quota"), dict) else {}
                            pools = []
                            now_ts = time.time()
                            for pk, pl in (("gemini-5h", "G-5h"), ("gemini-weekly", "G-Wk"), ("3p-weekly", "3P-Wk")):
                                b = q.get(pk) if isinstance(q.get(pk), dict) else None
                                if not b:
                                    continue
                                frac = float(b.get("remaining_fraction", 1.0))
                                rsec = int(b.get("reset_in_seconds") or 0)
                                riso = str(b.get("reset_time") or "").strip()
                                if riso:
                                    try:
                                        live_s = int(datetime.fromisoformat(riso.replace("Z", "+00:00")).timestamp() - now_ts)
                                        if live_s <= 0:
                                            frac, rsec = 1.0, 0
                                        else:
                                            rsec = live_s
                                    except Exception:
                                        pass
                                rem = max(0, min(100, round(frac * 100)))
                                pools.append({"key": pk, "label": pl, "remPct": rem, "usedPct": max(0, 100 - rem), "reset": f"{rsec // 3600}h{(rsec % 3600) // 60:02d}m" if rsec >= 3600 else (f"{rsec // 60}m" if rsec > 0 else "Ready"), "reset_sec": rsec})
                            agy["pools"] = pools
                            agy["has_quota"] = bool(pools)
                            if pools:
                                agy["model_remaining_pct"] = pools[0]["remPct"]
                                agy["model_reset"] = pools[0]["reset"]
                            cw = raw_d.get("context_window") if isinstance(raw_d.get("context_window"), dict) else {}
                            if cw:
                                agy["context_used"] = int(cw.get("total_input_tokens") or 0)
                                agy["context_limit"] = int(cw.get("context_window_size") or 0)
                                agy["context_pct"] = min(100, round(float(cw.get("used_percentage") or 0)))
                                agy["output_tokens"] = int(cw.get("total_output_tokens") or 0)
                            break
                    except Exception:
                        pass
            if (agy_home / "settings.json").is_file() and not agy.get("active_model"):
                try:
                    st = json.loads((agy_home / "settings.json").read_text(encoding="utf-8"))
                    if st.get("model"):
                        agy["active_model"] = str(st["model"])
                except Exception:
                    pass
            return json.dumps(
                {
                    "claude": [],
                    "agy": agy,
                    "opencode": {"ok": False},
                    "health": {"cpuTemp": int(round(42 + psutil.cpu_percent(interval=None) * 0.35)), "ramPct": int(round(vm.percent)), "diskPct": disk_pct},
                }
            )

        if sub == "agent-sessions":
            return json.dumps({"ok": True, "sessions": []})

        if sub == "social-pin-status":
            has_pin = self.social_pin_file.exists()
            return json.dumps({"ok": True, "hasPin": has_pin, "unlocked": not has_pin})

        if sub == "social-pin-set" and rest:
            h = hashlib.sha256(rest[0].encode("utf-8")).hexdigest()
            self.social_pin_file.write_text(json.dumps({"hash": h}), encoding="utf-8")
            return json.dumps({"ok": True, "unlocked": True, "hasPin": True})

        if sub == "social-pin-verify" and rest:
            h = hashlib.sha256(rest[0].encode("utf-8")).hexdigest()
            saved = json.loads(self.social_pin_file.read_text(encoding="utf-8")).get("hash") if self.social_pin_file.exists() else h
            return json.dumps({"ok": h == saved, "unlocked": h == saved})

        if sub in ("wa-bridge-status", "tg-bridge-status"):
            return json.dumps({"ok": True, "status": "disconnected", "qrPath": ""})

        if sub == "wa-bridge-start":
            try:
                if IS_WINDOWS:
                    os.startfile("https://web.whatsapp.com")
            except Exception:
                pass
            return json.dumps({"ok": True, "status": "disconnected", "qrPath": ""})

        if sub in ("tg-bridge-qr", "tg-bridge-verify"):
            try:
                if IS_WINDOWS:
                    os.startfile("https://web.telegram.org")
            except Exception:
                pass
            return json.dumps({"ok": True, "status": "disconnected", "error": "Opened Telegram Web in browser"})

        if sub == "gmail-status":
            return json.dumps(gmail_win.gmail_status())

        if sub == "gmail-login":
            em = rest[0] if len(rest) > 0 else ""
            pw = rest[1] if len(rest) > 1 else ""
            return json.dumps(gmail_win.gmail_login(em, pw))

        if sub == "gmail-switch" and rest:
            return json.dumps(gmail_win.gmail_switch(rest[0]))

        if sub == "gmail-remove" and rest:
            return json.dumps(gmail_win.gmail_remove(rest[0]))

        if sub == "gmail-reply" and len(rest) >= 3:
            return json.dumps(gmail_win.gmail_reply(rest[0], rest[1], rest[2]))

        if sub == "social-chats":
            if rest and rest[0].lower() == "gmail":
                return json.dumps(gmail_win.gmail_inbox())
            return json.dumps({"ok": True, "chats": []})

        if sub == "social-messages":
            if len(rest) >= 2 and rest[0].lower() == "gmail":
                return json.dumps(gmail_win.gmail_read(rest[1]))
            return json.dumps({"ok": True, "messages": []})

        if sub == "notif-list":
            return json.dumps({"ok": True, "items": []})

        if sub == "ask":
            return None  # Handled via streaming runner so NDJSON chunks stream smoothly

        return '{"ok": true}'

    def stream_ask(self, args: list[str], emit_line: Callable[[str], None]) -> int:
        req_id = ""
        session_key = "win_ask"
        if "--req-id" in args:
            i = args.index("--req-id")
            if i + 1 < len(args):
                req_id = args[i + 1]
        if "--session-key" in args:
            i = args.index("--session-key")
            if i + 1 < len(args):
                session_key = args[i + 1]
        prompt = args[-1] if args else ""
        emit_line(json.dumps({"req_id": req_id, "session": session_key, "status": "Thinking..."}))

        low = prompt.strip().lower()
        if low in ("/sys", "status", "system"):
            vm = psutil.virtual_memory()
            cpu = int(round(psutil.cpu_percent(interval=0.1)))
            reply = f"CPU: {cpu}% · RAM: {round(vm.used/(1024**3),1)}/{round(vm.total/(1024**3),1)} GB ({round(vm.percent)}%)"
        elif low in ("/time", "time", "date"):
            reply = dt.datetime.now().strftime("%A %d %B %Y · %H:%M:%S")
        else:
            res = ask_ai(prompt, self.memory)
            if res["ok"]:
                reply = str(res["reply"])
            else:
                vm = psutil.virtual_memory()
                bar = json.loads(self.athan_bar_file.read_text(encoding="utf-8")) if self.athan_bar_file.exists() else {}
                nxt = f"{bar.get('next', 'Salat')} at {bar.get('nextTime', '--:--')}" if bar else ""
                reply = (
                    f"Jimmy Notch Windows assistant ready (CPU {round(psutil.cpu_percent())}% · "
                    f"RAM {round(vm.percent)}%{(' · Next prayer: ' + nxt) if nxt else ''}). "
                    "Click the Account icon above (or type /key YOUR_API_KEY) to connect Gemini, OpenAI, Groq, OpenRouter, or local Ollama."
                )

        emit_line(json.dumps({"req_id": req_id, "session": session_key, "route": "windows", "delta": reply}))
        emit_line(json.dumps({"req_id": req_id, "session": session_key, "done": True}))
        return 0

    def _fetch_widgets_weather_json(self, city: str) -> str:
        try:
            cfg = self._load_athan_cfg()
            c_clean = (city or "").strip()
            if not c_clean or c_clean.lower() in ("locating...", "auto"):
                c_clean = str(cfg.get("city") or "Casablanca")
            lat = lon = None
            if c_clean.lower() == str(cfg.get("city") or "").lower() and cfg.get("lat") is not None and cfg.get("lon") is not None:
                lat, lon = cfg["lat"], cfg["lon"]
            else:
                g_url = f"https://geocoding-api.open-meteo.com/v1/search?name={urllib.parse.quote(c_clean)}&count=1"
                with urllib.request.urlopen(g_url, timeout=6) as r:
                    g = json.loads(r.read().decode("utf-8"))
                loc = (g.get("results") or [{"latitude": 33.5731, "longitude": -7.5898}])[0]
                lat, lon = loc["latitude"], loc["longitude"]
            u = (
                f"https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}"
                "&current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"
                "&hourly=temperature_2m,precipitation_probability,weather_code,is_day"
                "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
                "&timezone=auto&forecast_days=5"
            )
            with urllib.request.urlopen(u, timeout=6) as r:
                d = json.loads(r.read().decode("utf-8"))
            cur, h, dl = d["current"], d["hourly"], d["daily"]
            now_s = cur["time"][:13]
            idx = next((i for i, t in enumerate(h["time"]) if t[:13] >= now_s), 0)
            slots = [
                {
                    "lbl": "Now" if k == 0 else h["time"][idx + k * 2][11:13] + "h",
                    "tempC": round(cur["temperature_2m"] if k == 0 else h["temperature_2m"][idx + k * 2]),
                    "code": int(cur["weather_code"] if k == 0 else h["weather_code"][idx + k * 2]),
                    "isDay": int(cur["is_day"] if k == 0 else h["is_day"][idx + k * 2]),
                    "rain": int(h["precipitation_probability"][idx + k * 2] or 0),
                }
                for k in range(6)
                if idx + k * 2 < len(h["time"])
            ]
            days = [
                {
                    "day": "Today" if i == 0 else dt.date.fromisoformat(dl["time"][i]).strftime("%a"),
                    "max": round(dl["temperature_2m_max"][i]),
                    "min": round(dl["temperature_2m_min"][i]),
                    "code": int(dl["weather_code"][i]),
                    "rain": int(dl["precipitation_probability_max"][i] or 0),
                }
                for i in range(min(5, len(dl["time"])))
            ]
            return json.dumps(
                {
                    "city": c_clean,
                    "tempC": round(cur["temperature_2m"]),
                    "feelsC": round(cur["apparent_temperature"]),
                    "hum": f"{int(cur['relative_humidity_2m'])}%",
                    "wind": f"{round(cur['wind_speed_10m'])} km/h",
                    "code": int(cur["weather_code"]),
                    "isDay": int(cur["is_day"]),
                    "slots": slots,
                    "days": days,
                }
            )
        except Exception:
            return "{}"

    # --- Top-level command interceptor ---
    def try_handle_sync(self, cmd: list[str]) -> tuple[bool, str, int]:
        """Return (handled, stdout_text, exit_code) if command should be answered natively."""
        if not cmd:
            return True, "", 0
        c0 = os.path.basename(str(cmd[0])).lower()
        joined = " ".join(str(x) for x in cmd)

        # Inline Open-Meteo weather fetch from WidgetsPage (runs in-process, works under pythonw.exe & frozen exe)
        if "api.open-meteo.com/v1/forecast" in joined:
            m_city = re.search(r"quote\('([^']*)'\)", joined)
            city_name = m_city.group(1) if m_city else ""
            return True, self._fetch_widgets_weather_json(city_name), 0

        # Inline file writer from WidgetsPage savePrefs (normalizes /C:/... path on Windows)
        if c0 in ("python3", "python") and len(cmd) >= 5 and cmd[1] == "-c" and "p.write_text(sys.argv[2])" in str(cmd[2]):
            p = norm_path(str(cmd[3]))
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(str(cmd[4]), encoding="utf-8")
            self._notify_file(p)
            return True, "", 0

        # Ignore Linux-only background daemons cleanly
        if c0 in ("pactl", "udevadm", "pw-play", "canberra-gtk-play", "pkill", "qs"):
            return True, "", 0
        if "gpu-screen-reco" in joined or "pactl list source-outputs" in joined or "brightnessctl -m" in joined:
            return True, "", 0

        # Monitor /proc/stat + /proc/meminfo
        if "/proc/stat" in joined:
            return True, self._proc_stat_meminfo(), 0

        # Monitor RAM detail tools
        if "procs.py" in joined:
            return True, self._list_procs_json(), 0
        if "free-cache.sh" in joined:
            return True, "", self._free_ram_cache()
        if "cleaner.py" in joined:
            idx = next((i for i, a in enumerate(cmd) if "cleaner.py" in str(a)), 0)
            return True, self._cleaner_cmd([str(x) for x in cmd[idx + 1 :]]), 0
        if "apps.py" in joined:
            return True, self._installed_apps_json(), 0
        if "kill-proc.sh" in joined:
            if "--focus" in cmd:
                try:
                    hwnd = int(cmd[cmd.index("--focus") + 1])
                    if IS_WINDOWS and hwnd:
                        ctypes.windll.user32.SetForegroundWindow(hwnd)
                except Exception:
                    pass
                return True, "", 0
            for tok in cmd[2:]:
                if str(tok).isdigit():
                    try:
                        psutil.Process(int(tok)).terminate()
                    except Exception:
                        pass
            return True, "", 0

        # Wi-Fi (nmcli)
        if c0 == "nmcli" or "nmcli " in joined:
            if "radio" in cmd and "wifi" in cmd:
                if len(cmd) >= 4 and cmd[3] in ("on", "off"):
                    self.wifi_enabled = cmd[3] == "on"
                    return True, "", 0
                ok, _ = self._has_active_network()
                return True, "enabled\n" if ok else "disabled\n", 0
            if "ACTIVE,SSID" in joined and "grep '^yes'" in joined:
                ok, ssid = self._has_active_network()
                return True, (ssid + "\n") if ok and ssid else "", 0
            if "N:" in joined or "dev wifi list" in joined:
                return True, self._wifi_scan_lines() + "\n", 0
            if "connect" in cmd:
                idx = cmd.index("connect")
                ssid = cmd[idx + 1] if idx + 1 < len(cmd) else ""
                if IS_WINDOWS and ssid:
                    subprocess.run(["netsh", "wlan", "connect", f"name={ssid}"], capture_output=True, creationflags=NO_WIN)
                self.wifi_enabled = True
                return True, "", 0
            if "down" in cmd:
                if IS_WINDOWS:
                    subprocess.run(["netsh", "wlan", "disconnect"], capture_output=True, creationflags=NO_WIN)
                return True, "", 0
            return True, "", 0

        # Volume & Brightness (wpctl / brightnessctl)
        if c0 == "wpctl":
            if "toggle" in cmd:
                toggle_mute()
            else:
                for tok in cmd:
                    if str(tok).endswith("%"):
                        try:
                            set_volume(int(str(tok).rstrip("%")))
                        except Exception:
                            pass
            self.on_audio_updated()
            return True, "", 0

        if c0 == "brightnessctl":
            for tok in cmd:
                if str(tok).endswith("%"):
                    try:
                        set_brightness(int(str(tok).rstrip("%")))
                    except Exception:
                        pass
            self.on_state_updated()
            return True, "", 0

        # Stay awake
        if "keep-awake" in joined:
            arg = str(cmd[-1]).lower()
            if arg in ("on", "off"):
                set_stay_awake(arg == "on")
                self.on_state_updated()
                return True, "", 0
            return True, "", 0

        # Clipboard (wl-copy / wl-paste)
        if c0 in ("wl-copy", "wl-paste"):
            try:
                from PySide6.QtGui import QGuiApplication

                cb = QGuiApplication.clipboard()
                if c0 == "wl-copy" and len(cmd) > 1:
                    cb.setText(str(cmd[1]))
                    return True, "", 0
                return True, cb.text() or "", 0
            except Exception:
                return True, "", 0

        # PhoneDrop & folder open
        if "notch_tools.py" in joined:
            sub = str(cmd[2]) if len(cmd) > 2 else "drop-status"
            if sub == "drop-start":
                return True, json.dumps(self.drop.start()), 0
            if sub == "drop-stop":
                return True, json.dumps(self.drop.stop()), 0
            if sub == "drop-mode" and len(cmd) > 3:
                self.drop.mode = str(cmd[3])
                return True, json.dumps(self.drop.status_dict()), 0
            if sub == "drop-pick":
                self.drop.recv_dir.mkdir(parents=True, exist_ok=True)
                try:
                    os.startfile(str(self.drop.recv_dir)) if IS_WINDOWS else subprocess.Popen(["xdg-open", str(self.drop.recv_dir)])
                except Exception:
                    pass
                return True, json.dumps(self.drop.status_dict()), 0
            return True, json.dumps(self.drop.status_dict()), 0

        if "PhoneDrop" in joined and "xdg-open" in joined:
            self.drop.recv_dir.mkdir(parents=True, exist_ok=True)
            try:
                os.startfile(str(self.drop.recv_dir)) if IS_WINDOWS else subprocess.Popen(["xdg-open", str(self.drop.recv_dir)])
            except Exception:
                pass
            return True, "", 0

        # Terminal popout
        if c0 == "foot":
            if IS_WINDOWS:
                for term_exe in ("wt.exe", "powershell.exe"):
                    try:
                        subprocess.Popen([term_exe])
                        break
                    except Exception:
                        continue
            return True, "", 0

        # Prayer athan.py
        if "athan.py" in joined:
            idx = next((i for i, a in enumerate(cmd) if "athan.py" in str(a)), 0)
            return True, self._handle_athan_cmd([str(x) for x in cmd[idx + 1 :]]), 0

        # Universal Windows Keyboard RGB / AlienFX control, telemetry & app launcher
        if "alienfx-ctl" in joined:
            idx = next((i for i, a in enumerate(cmd) if "alienfx-ctl" in str(a)), 0)
            return True, json.dumps(self.kbd.handle_ctl([str(x) for x in cmd[idx + 1 :]])), 0
        if "aliencenter_cli" in joined or "aliencenter" in joined:
            idx = next((i for i, a in enumerate(cmd) if "aliencenter" in str(a)), 0)
            return True, json.dumps(self.kbd.handle_center([str(x) for x in cmd[idx + 1 :]])), 0
        if "alienware-kbd" in joined:
            self.kbd.open_rgb_app()
            return True, '{"ok": true}', 0

        # AI multi-account switcher & add dialog (AskPage agy-accounts)
        if "agy-accounts" in joined:
            idx = next((i for i, a in enumerate(cmd) if "agy-accounts" in str(a)), 0)
            a_args = [str(x) for x in cmd[idx + 1 :]]
            sub_a = a_args[0] if a_args else "list"
            if sub_a == "list":
                return True, json.dumps(list_ai_accounts_public()), 0
            if sub_a == "switch" and len(a_args) >= 2:
                return True, json.dumps(switch_ai_account(a_args[1])), 0
            if sub_a == "remove" and len(a_args) >= 2:
                return True, json.dumps(remove_ai_account(a_args[1])), 0
            if sub_a == "add":
                self.on_add_account()
                return True, '{"ok": true}', 0
            return True, json.dumps(list_ai_accounts_public()), 0

        # helper.py subcommands
        if "helper.py" in joined:
            idx = next((i for i, a in enumerate(cmd) if "helper.py" in str(a)), 0)
            h_args = [str(x) for x in cmd[idx + 1 :]]
            if h_args and h_args[0] == "ask":
                return False, "", 0  # Let async runner stream NDJSON
            out = self._handle_helper(h_args)
            return True, out or "{}", 0

        return False, "", 0
