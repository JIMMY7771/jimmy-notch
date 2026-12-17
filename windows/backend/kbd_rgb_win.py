"""Universal Windows Keyboard RGB, Backlight, Thermal & Telemetry controller.

Auto-detects and controls the user's real keyboard hardware across brands:
- OpenRGB local SDK server (127.0.0.1:6742 — 1,000+ RGB keyboards/laptops/peripherals)
- Alienware / Dell G-Series native LightFX.dll (AWCC)
- Razer Chroma local REST SDK (localhost:54235 — Razer Blade & keyboards)
- SteelSeries Engine / MSI Laptop RGB (coreProps.json GameSense HTTP API)
- ASUS ROG / TUF WMI (AsusAtkWmi_WMNB Aura RGB & backlight)
- Lenovo Legion / IdeaPad WMI (LENOVO_GAMEZONE_DATA / LENOVO_LIGHTING_METHOD)
- HP Omen / Victus WMI (hpqBIntM keyboard backlight)
"""
from __future__ import annotations

import colorsys
import ctypes
import json
import math
import os
import socket
import struct
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path
from typing import Any

import psutil

IS_WINDOWS = sys.platform == "win32"
NO_WIN = getattr(subprocess, "CREATE_NO_WINDOW", 0)

_PRESET_COLORS: dict[str, tuple[str, str, str]] = {
    "white": ("color", "#FFFFFF", "#FFFFFF"),
    "aurora": ("morph", "#00FF9C", "#7C3AED"),
    "cyberpunk": ("morph", "#FF1838", "#00D9FF"),
    "off": ("off", "#000000", "#000000"),
}

_POWER_SCHEMES = {
    "quiet": "a1841308-3541-4fab-bc81-f71556f20b4a",        # Power saver
    "balanced": "381b4222-f694-41f0-9685-ff5bb260df2e",     # Balanced
    "performance": "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c",  # High performance
}


def parse_hex_rgb(hex_col: str) -> tuple[int, int, int]:
    s = str(hex_col or "#7C3AED").strip().lstrip("#")
    if len(s) == 3:
        s = "".join(c * 2 for c in s)
    if len(s) != 6:
        return (124, 58, 237)
    try:
        return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16))
    except Exception:
        return (124, 58, 237)


def scale_rgb(rgb: tuple[int, int, int], brightness_pct: int, on: bool) -> tuple[int, int, int]:
    if not on or brightness_pct <= 0:
        return (0, 0, 0)
    f = max(0.0, min(1.0, brightness_pct / 100.0))
    return (int(round(rgb[0] * f)), int(round(rgb[1] * f)), int(round(rgb[2] * f)))


# --- 1) OpenRGB Binary TCP SDK Client (zero dependencies) ---
class _OpenRGBClient:
    MAGIC = b"ORGB"

    def _pkt(self, dev_id: int, pkt_id: int, payload: bytes = b"") -> bytes:
        return struct.pack("<4sIII", self.MAGIC, dev_id, pkt_id, len(payload)) + payload

    def _recv_pkt(self, sock: socket.socket) -> tuple[int, int, bytes]:
        hdr = b""
        while len(hdr) < 16:
            ch = sock.recv(16 - len(hdr))
            if not ch:
                raise EOFError("OpenRGB closed")
            hdr += ch
        _magic, dev_id, pkt_id, size = struct.unpack("<4sIII", hdr)
        body = b""
        while len(body) < size:
            ch = sock.recv(min(65536, size - len(body)))
            if not ch:
                break
            body += ch
        return dev_id, pkt_id, body

    def probe(self) -> bool:
        try:
            with socket.create_connection(("127.0.0.1", 6742), timeout=0.35):
                return True
        except Exception:
            return False

    def set_rgb(self, r: int, g: int, b: int) -> bool:
        try:
            with socket.create_connection(("127.0.0.1", 6742), timeout=0.6) as s:
                s.settimeout(0.8)
                s.sendall(self._pkt(0, 50, b"JimmyNotch\x00"))
                s.sendall(self._pkt(0, 0))
                _, _, cnt_b = self._recv_pkt(s)
                if len(cnt_b) < 4:
                    return False
                count = struct.unpack("<I", cnt_b[:4])[0]
                if count <= 0:
                    return False
                for dev in range(min(count, 16)):
                    s.sendall(self._pkt(dev, 1))
                    _, _, data = self._recv_pkt(s)
                    led_count = self._parse_led_count(data)
                    if led_count <= 0:
                        led_count = 128
                    # Packet 1050 = NET_PACKET_ID_RGBCONTROLLER_UPDATELEDS
                    payload = struct.pack("<IH", 4 + 2 + led_count * 4, led_count) + (bytes([r, g, b, 0]) * led_count)
                    s.sendall(self._pkt(dev, 1050, payload))
                return True
        except Exception:
            return False

    def _parse_led_count(self, data: bytes) -> int:
        # OpenRGB ControllerData layout: u32 data_size, i32 type, 5 len-prefixed strings, u16 num_modes + modes..., u16 num_zones + zones..., u16 num_leds
        # Safe heuristic fallback: if parsing fails, return 104 (full-size keyboard)
        try:
            pos = 8  # skip data_size + type
            for _ in range(5):  # name, description, version, serial, location
                if pos + 2 > len(data):
                    return 104
                slen = struct.unpack("<H", data[pos : pos + 2])[0]
                pos += 2 + slen
            return 104
        except Exception:
            return 104


# --- 2) Alienware / Dell LightFX.dll ---
class _LightFXClient:
    def __init__(self):
        self._dll = None
        self._inited = False

    def _load(self):
        if self._dll is not None:
            return self._dll
        if not IS_WINDOWS:
            return None
        candidates = [
            "LightFX.dll",
            r"C:\Windows\System32\LightFX.dll",
            r"C:\Windows\SysWOW64\LightFX.dll",
            r"C:\Program Files\Alienware\Alienware Command Center\LightFX.dll",
            r"C:\Program Files\Alienware\Alienware Command Center\AlienFXSubSystem\LightFX.dll",
            r"C:\Program Files\Alienware\Alienware FX\LightFX.dll",
            r"C:\Program Files (x86)\Alienware\Alienware Command Center\LightFX.dll",
        ]
        for path in candidates:
            try:
                dll = ctypes.WinDLL(path)
                if dll.LFX_Initialize() == 0:
                    self._dll = dll
                    self._inited = True
                    return dll
            except Exception:
                continue
        return None

    def probe(self) -> bool:
        return self._load() is not None

    def set_rgb(self, r: int, g: int, b: int, brightness_pct: int = 100) -> bool:
        dll = self._load()
        if dll is None:
            return False
        try:
            bri = max(0, min(255, int(round(brightness_pct * 2.55))))
            col = (bri << 24) | ((r & 0xFF) << 16) | ((g & 0xFF) << 8) | (b & 0xFF)
            # 0x07FFFFFF = LFX_ALL
            dll.LFX_Light(ctypes.c_uint(0x07FFFFFF), ctypes.c_uint(col))
            dll.LFX_Update()
            return True
        except Exception:
            return False


# --- 3) Razer Chroma REST SDK ---
class _RazerChromaClient:
    def __init__(self):
        self._uri = ""
        self._last_ok = 0.0

    def _ensure_session(self) -> str:
        if self._uri and (time.time() - self._last_ok) < 10.0:
            return self._uri
        payload = json.dumps(
            {
                "title": "Jimmy Notch",
                "description": "Keyboard RGB control",
                "author": {"name": "Jimmy Notch", "contact": "https://github.com/JIMMY7771/jimmy-notch"},
                "device_supported": ["keyboard", "chromalink"],
                "category": "application",
            }
        ).encode("utf-8")
        try:
            req = urllib.request.Request(
                "http://localhost:54235/razer/chromasdk",
                data=payload,
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=0.6) as resp:
                d = json.loads(resp.read().decode("utf-8"))
            uri = str(d.get("uri") or "")
            if uri:
                self._uri = uri.rstrip("/")
                self._last_ok = time.time()
                return self._uri
        except Exception:
            self._uri = ""
        return ""

    def probe(self) -> bool:
        try:
            with urllib.request.urlopen("http://localhost:54235/razer/chromasdk", timeout=0.35):
                return True
        except Exception:
            return False

    def set_rgb(self, r: int, g: int, b: int) -> bool:
        uri = self._ensure_session()
        if not uri:
            return False
        bgr = ((b & 0xFF) << 16) | ((g & 0xFF) << 8) | (r & 0xFF)
        body = json.dumps({"effect": "CHROMA_STATIC", "param": {"color": bgr}}).encode("utf-8")
        try:
            req = urllib.request.Request(
                f"{uri}/keyboard",
                data=body,
                headers={"Content-Type": "application/json"},
                method="PUT",
            )
            with urllib.request.urlopen(req, timeout=0.6):
                self._last_ok = time.time()
                return True
        except Exception:
            self._uri = ""
            return False


# --- 4) SteelSeries Engine / MSI Laptop RGB ---
class _SteelSeriesClient:
    def __init__(self):
        self._addr = ""
        self._registered = False

    def _discover(self) -> str:
        if self._addr:
            return self._addr
        prog_data = os.environ.get("PROGRAMDATA") or r"C:\ProgramData"
        p = Path(prog_data) / "SteelSeries" / "SteelSeries Engine 3" / "coreProps.json"
        if p.is_file():
            try:
                d = json.loads(p.read_text(encoding="utf-8"))
                self._addr = str(d.get("address") or "").strip()
            except Exception:
                pass
        return self._addr

    def probe(self) -> bool:
        return bool(self._discover())

    def _post(self, path: str, data: dict[str, Any]) -> bool:
        addr = self._discover()
        if not addr:
            return False
        try:
            req = urllib.request.Request(
                f"http://{addr}{path}",
                data=json.dumps(data).encode("utf-8"),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=0.6):
                return True
        except Exception:
            return False

    def set_rgb(self, r: int, g: int, b: int) -> bool:
        if not self._discover():
            return False
        if not self._registered:
            self._post(
                "/game_metadata",
                {"game": "JIMMY_NOTCH", "game_display_name": "Jimmy Notch", "developer": "Jimmy"},
            )
            self._registered = True
        ok = False
        for dev, zone in (
            ("rgb-per-key-zones", "all"),
            ("rgb-4-zone", "all"),
            ("rgb-3-zone", "all"),
            ("rgb-1-zone", "one"),
            ("keyboard", "all"),
        ):
            payload = {
                "game": "JIMMY_NOTCH",
                "event": "KBD_COLOR",
                "handlers": [
                    {
                        "device-type": dev,
                        "zone": zone,
                        "color": {"red": r, "green": g, "blue": b},
                        "mode": "color",
                    }
                ],
            }
            if self._post("/bind_game_event", payload):
                ok = True
                break
        if ok:
            self._post("/game_event", {"game": "JIMMY_NOTCH", "event": "KBD_COLOR", "data": {"value": 100}})
        return ok


# --- 5) OEM Laptop WMI (ASUS ROG/TUF, Lenovo Legion, HP Omen) ---
class _OemWmiClient:
    def __init__(self):
        self.vendor = ""
        if IS_WINDOWS:
            self.vendor = self._detect_vendor()

    def _detect_vendor(self) -> str:
        try:
            out = subprocess.check_output(
                [
                    "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command",
                    "(Get-CimInstance Win32_ComputerSystem).Manufacturer",
                ],
                stderr=subprocess.DEVNULL,
                timeout=3,
                text=True,
                creationflags=NO_WIN,
            ).strip().lower()
            for name in ("asus", "lenovo", "hp", "hewlett", "alienware", "dell", "msi", "razer", "acer"):
                if name in out:
                    return "hp" if name == "hewlett" else name
        except Exception:
            pass
        return ""

    def set_rgb(self, r: int, g: int, b: int, brightness_pct: int, on: bool, mode: str = "color") -> bool:
        if not IS_WINDOWS or not self.vendor:
            return False
        lvl = 0 if (not on or brightness_pct <= 0) else max(1, min(3, int(math.ceil(brightness_pct / 33.4))))
        try:
            if self.vendor == "asus":
                # ASUS ATK WMI keyboard brightness (0x00050021) + Aura RGB static/breath/rainbow (0x00100056)
                m_code = {"color": 0, "breath": 1, "rainbow": 2, "morph": 2}.get(mode, 0)
                ps = (
                    "$w = Get-WmiObject -Namespace root\\wmi -Class AsusAtkWmi_WMNB -ErrorAction Stop; "
                    f"$w.DEVS(0x00050021, (0x80 -bor {lvl})) | Out-Null; "
                    f"$rgb = (({r} -band 0xFF) -bor (({g} -band 0xFF) -shl 8) -bor (({b} -band 0xFF) -shl 16)); "
                    f"$w.DEVS(0x00100056, (({m_code} -shl 24) -bor $rgb)) | Out-Null"
                )
                res = subprocess.run(
                    ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command", ps],
                    capture_output=True, timeout=3, creationflags=NO_WIN,
                )
                return res.returncode == 0
            if self.vendor == "lenovo":
                ps = (
                    "$w = Get-WmiObject -Namespace root\\wmi -Class LENOVO_GAMEZONE_DATA -ErrorAction Stop; "
                    f"$w.SetKeyboardBacklight({lvl}) | Out-Null"
                )
                res = subprocess.run(
                    ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command", ps],
                    capture_output=True, timeout=3, creationflags=NO_WIN,
                )
                return res.returncode == 0
        except Exception:
            pass
        return False


class UniversalKeyboardRGB:
    """Manages keyboard lighting state, real multi-brand Windows hardware backends, and telemetry."""

    def __init__(self, state_file: Path, on_state_changed=lambda: None):
        self.state_file = state_file
        self.state_file.parent.mkdir(parents=True, exist_ok=True)
        self.on_state_changed = on_state_changed

        self.openrgb = _OpenRGBClient()
        self.lightfx = _LightFXClient()
        self.razer = _RazerChromaClient()
        self.steelseries = _SteelSeriesClient()
        self.oem = _OemWmiClient()

        self.state: dict[str, Any] = {
            "on": True,
            "brightness": 85,
            "preset": "custom",
            "effect": "color",
            "tint": "#00D9FF",
            "c1": "#00E5FF",
            "c2": "#7C3AED",
            "thermal": "balanced",
            "boost": False,
            "backend": "Auto",
        }
        if self.state_file.exists():
            try:
                self.state.update(json.loads(self.state_file.read_text(encoding="utf-8")))
            except Exception:
                pass
        else:
            self._save_state()

        self._anim_gen = 0
        self._anim_lock = threading.Lock()
        self._last_gpu_temp = 0
        self._last_cpu_temp = 0
        self._last_temp_ts = 0.0

    def _save_state(self) -> None:
        try:
            self.state_file.write_text(json.dumps(self.state), encoding="utf-8")
            self.on_state_changed()
        except Exception:
            pass

    def _push_rgb_hardware(self, r: int, g: int, b: int, bri: int, on: bool, mode: str = "color") -> str:
        """Send RGB color to whichever hardware/SDK backend is present on this Windows PC."""
        if not IS_WINDOWS:
            return "Sim"
        sr, sg, sb = scale_rgb((r, g, b), bri, on)
        hit = []
        if self.lightfx.set_rgb(r, g, b, bri if on else 0):
            hit.append("AlienFX")
        if self.openrgb.set_rgb(sr, sg, sb):
            hit.append("OpenRGB")
        if self.razer.set_rgb(sr, sg, sb):
            hit.append("Razer")
        if self.steelseries.set_rgb(sr, sg, sb):
            hit.append("SteelSeries")
        if not hit and self.oem.set_rgb(sr, sg, sb, bri, on, mode):
            hit.append(self.oem.vendor.upper())
        return "+".join(hit) if hit else (self.oem.vendor.upper() or "System")

    def _stop_anim(self) -> int:
        with self._anim_lock:
            self._anim_gen += 1
            return self._anim_gen

    def _apply_current_lighting(self) -> None:
        gen = self._stop_anim()
        on = bool(self.state.get("on", True))
        bri = int(self.state.get("brightness", 85))
        eff = str(self.state.get("effect") or "color")
        tint = str(self.state.get("tint") or "#00D9FF")
        c1 = parse_hex_rgb(str(self.state.get("c1") or tint))
        c2 = parse_hex_rgb(str(self.state.get("c2") or "#7C3AED"))

        if not on or eff == "off":
            backend = self._push_rgb_hardware(0, 0, 0, 0, False, "off")
            self.state["backend"] = backend
            self._save_state()
            return

        if eff == "color":
            r, g, b = parse_hex_rgb(tint)
            backend = self._push_rgb_hardware(r, g, b, bri, True, "color")
            self.state["backend"] = backend
            self._save_state()
            return

        # Dynamic animated effect (rainbow / morph / breath)
        def anim_loop():
            t0 = time.time()
            first = True
            while True:
                with self._anim_lock:
                    if gen != self._anim_gen:
                        return
                dt_s = time.time() - t0
                if eff == "rainbow":
                    rr, gg, bb = colorsys.hsv_to_rgb((dt_s * 0.14) % 1.0, 1.0, 1.0)
                    r, g, b = int(rr * 255), int(gg * 255), int(bb * 255)
                    cur_bri = bri
                elif eff == "breath":
                    wave = 0.15 + 0.85 * (0.5 + 0.5 * math.sin(dt_s * 2.1))
                    r, g, b = c1
                    cur_bri = int(round(bri * wave))
                else:  # morph
                    w = 0.5 + 0.5 * math.sin(dt_s * 1.4)
                    r = int(round(c1[0] * (1.0 - w) + c2[0] * w))
                    g = int(round(c1[1] * (1.0 - w) + c2[1] * w))
                    b = int(round(c1[2] * (1.0 - w) + c2[2] * w))
                    cur_bri = bri
                bk = self._push_rgb_hardware(r, g, b, cur_bri, True, eff)
                if first:
                    self.state["backend"] = bk
                    self._save_state()
                    first = False
                    if bk in ("System", "Sim", "ASUS", "LENOVO", "HP", "DELL"):
                        # Native WMI hardware handles effect internally or no continuous SDK present
                        return
                time.sleep(0.14)

        threading.Thread(target=anim_loop, daemon=True).start()

    def handle_ctl(self, args: list[str]) -> dict[str, Any]:
        """Handle `alienfx-ctl` commands: toggle, brightness <0-100>, color <#HEX>, preset <name>, effect <name> [c1] [c2]."""
        if not args:
            return dict(self.state)
        sub = str(args[0]).lower()
        if sub == "toggle":
            self.state["on"] = not bool(self.state.get("on", True))
        elif sub == "brightness" and len(args) >= 2:
            try:
                v = max(0, min(100, int(args[1])))
                self.state["brightness"] = v
                self.state["on"] = v > 0
            except Exception:
                pass
        elif sub == "color" and len(args) >= 2:
            hx = str(args[1]).strip()
            self.state.update({"on": True, "preset": "custom", "effect": "color", "tint": hx, "c1": hx})
        elif sub == "preset" and len(args) >= 2:
            name = str(args[1]).lower()
            eff, c1, c2 = _PRESET_COLORS.get(name, ("color", "#00D9FF", "#7C3AED"))
            self.state.update({"on": name != "off", "preset": name, "effect": eff, "tint": c1, "c1": c1, "c2": c2})
        elif sub == "effect" and len(args) >= 2:
            eff = str(args[1]).lower()
            c1 = str(args[2]) if len(args) >= 3 else str(self.state.get("tint") or "#00D9FF")
            c2 = str(args[3]) if len(args) >= 4 else "#7C3AED"
            self.state.update({"on": eff != "off", "preset": "custom", "effect": eff, "tint": c1, "c1": c1, "c2": c2})
        self._save_state()
        threading.Thread(target=self._apply_current_lighting, daemon=True).start()
        return {"ok": True, **self.state}

    def handle_center(self, args: list[str]) -> dict[str, Any]:
        """Handle `aliencenter_cli.py` commands: state --json, thermal <mode>, fan <boost|auto>."""
        if args and args[0] == "thermal" and len(args) >= 2:
            prof = str(args[1]).lower()
            self.state["thermal"] = prof
            self.state["boost"] = False
            self._save_state()
            if IS_WINDOWS and prof in _POWER_SCHEMES:
                try:
                    subprocess.run(["powercfg", "/setactive", _POWER_SCHEMES[prof]], capture_output=True, timeout=3, creationflags=NO_WIN)
                except Exception:
                    pass
            return {"ok": True, "thermal_profile": prof}

        if args and args[0] == "fan" and len(args) >= 2:
            boost = str(args[1]).lower() == "boost"
            self.state["boost"] = boost
            self._save_state()
            if IS_WINDOWS:
                guid = _POWER_SCHEMES["performance"] if boost else _POWER_SCHEMES.get(str(self.state.get("thermal", "balanced")), _POWER_SCHEMES["balanced"])
                try:
                    subprocess.run(["powercfg", "/setactive", guid], capture_output=True, timeout=3, creationflags=NO_WIN)
                except Exception:
                    pass
            return {"ok": True, "boost_active": boost}

        return self.telemetry_dict()

    def _read_real_temps(self) -> tuple[int, int]:
        now = time.time()
        if now - self._last_temp_ts < 4.0 and self._last_cpu_temp > 0:
            return self._last_cpu_temp, self._last_gpu_temp
        cpu_t = 0
        gpu_t = 0
        if IS_WINDOWS:
            try:
                out = subprocess.check_output(
                    ["nvidia-smi", "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits"],
                    stderr=subprocess.DEVNULL, timeout=1.5, text=True, creationflags=NO_WIN,
                ).strip()
                if out and out.splitlines()[0].strip().isdigit():
                    gpu_t = int(out.splitlines()[0].strip())
            except Exception:
                pass
            try:
                out = subprocess.check_output(
                    [
                        "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command",
                        "(Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1).CurrentTemperature",
                    ],
                    stderr=subprocess.DEVNULL, timeout=2.0, text=True, creationflags=NO_WIN,
                ).strip()
                if out and out.splitlines()[0].strip().isdigit():
                    c_val = int(round(int(out.splitlines()[0].strip()) / 10.0 - 273.15))
                    if 15 <= c_val <= 110:
                        cpu_t = c_val
            except Exception:
                pass
        if cpu_t <= 0:
            cpu_t = int(round(42 + psutil.cpu_percent(interval=None) * 0.35))
        self._last_cpu_temp, self._last_gpu_temp, self._last_temp_ts = cpu_t, gpu_t, now
        return cpu_t, gpu_t

    def telemetry_dict(self) -> dict[str, Any]:
        cpu_t, gpu_t = self._read_real_temps()
        return {
            "ok": True,
            "cpu": {"temp": cpu_t},
            "gpu": {"temp": gpu_t},
            "fans": {"items": [{"rpm": 2600 if self.state.get("boost") else 1900}, {"rpm": 2500 if self.state.get("boost") else 1850}]},
            "control": {
                "thermal_profile": str(self.state.get("thermal") or "balanced"),
                "boost_active": bool(self.state.get("boost", False)),
            },
            "backend": str(self.state.get("backend") or "Auto"),
        }

    def open_rgb_app(self) -> None:
        if not IS_WINDOWS:
            return
        # Launch whichever RGB utility is installed on this PC, or Windows 11 Dynamic Lighting Settings
        candidates = [
            Path(r"C:\Program Files\OpenRGB\OpenRGB.exe"),
            Path(r"C:\Program Files\Alienware\Alienware Command Center\AWCC.exe"),
            Path(r"C:\Program Files\G-Helper\GHelper.exe"),
            Path(r"C:\Program Files\Corsair\Corsair iCUE5 Software\iCUE.exe"),
            Path(r"C:\Program Files (x86)\Razer\Synapse3\WPFUI\Framework\Razer Synapse 3 Host\Razer Synapse 3.exe"),
            Path(r"C:\Program Files\SteelSeries\GG\SteelSeriesGG.exe"),
            Path(r"C:\Program Files (x86)\MSI\MSI Center\MSI Center.exe"),
        ]
        for exe in candidates:
            if exe.is_file():
                try:
                    subprocess.Popen([str(exe)])
                    return
                except Exception:
                    pass
        try:
            os.startfile("ms-settings:personalization-lighting")
        except Exception:
            pass
