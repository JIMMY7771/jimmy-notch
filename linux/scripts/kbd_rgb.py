#!/usr/bin/env python3
"""Universal Linux Keyboard RGB, Backlight & Thermal Telemetry controller.

Auto-detects the host PC's keyboard lighting and hardware sensors:
  1. Alienware FX (alienfx-ctl + aliencenter_cli.py)
  2. ASUS ROG / TUF (asusctl)
  3. OpenRGB (local SDK 127.0.0.1:6742 or openrgb CLI)
  4. OpenRazer sysfs (/sys/bus/hid/drivers/razerkbd/*)
  5. Linux Kernel sysfs keyboard LEDs (/sys/class/leds/*kbd_backlight* / *keyboard*)
     - Full RGB via multi_intensity/color, or brightness via sysfs / brightnessctl
  6. Universal CPU/GPU temps (/sys/class/hwmon, /sys/class/thermal, nvidia-smi),
     fan RPMs (hwmon fan*_input), and power profiles (powerprofilesctl).
"""
from __future__ import annotations

import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
from pathlib import Path
from typing import Any

HOME = Path.home()
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME") or (HOME / ".local" / "state")) / "jimmy"
STATE_FILE = STATE_DIR / "kbd-rgb.json"
ALIEN_STATE_FILE = Path(os.environ.get("XDG_STATE_HOME") or (HOME / ".local" / "state")) / "alienfx" / "state.json"

ALIENFX_CTL = HOME / ".local" / "bin" / "alienfx-ctl"
ALIENCENTER_CLI = HOME / ".local" / "bin" / "aliencenter_cli.py"
ALIENWARE_GUI = HOME / ".local" / "bin" / "alienware-kbd"

PRESETS = {
    "white": ("color", "#FFFFFF", "#FFFFFF"),
    "aurora": ("morph", "#00FF9C", "#7C3AED"),
    "cyberpunk": ("morph", "#FF1838", "#00D9FF"),
    "off": ("off", "#000000", "#000000"),
}


def parse_hex(col: str) -> tuple[int, int, int]:
    s = str(col or "#7C3AED").strip().lstrip("#")
    if len(s) == 3:
        s = "".join(c * 2 for c in s)
    if len(s) != 6:
        return (124, 58, 237)
    try:
        return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16))
    except Exception:
        return (124, 58, 237)


def scale_rgb(rgb: tuple[int, int, int], pct: int, on: bool) -> tuple[int, int, int]:
    if not on or pct <= 0:
        return (0, 0, 0)
    f = max(0.0, min(1.0, pct / 100.0))
    return (int(round(rgb[0] * f)), int(round(rgb[1] * f)), int(round(rgb[2] * f)))


def load_state() -> dict[str, Any]:
    default = {
        "on": True,
        "brightness": 100,
        "preset": "custom",
        "effect": "color",
        "tint": "#7C3AED",
    }
    for p in (ALIEN_STATE_FILE if ALIENFX_CTL.is_file() else STATE_FILE, STATE_FILE):
        if p.is_file():
            try:
                d = json.loads(p.read_text(encoding="utf-8"))
                if isinstance(d, dict):
                    default.update(d)
                    break
            except Exception:
                pass
    return default


def save_state(st: dict[str, Any]) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(st, indent=2), encoding="utf-8")
    tmp.replace(STATE_FILE)


def _find_sysfs_kbd_leds() -> list[Path]:
    leds_dir = Path("/sys/class/leds")
    if not leds_dir.is_dir():
        return []
    found = []
    for entry in sorted(leds_dir.iterdir()):
        nm = entry.name.lower()
        if any(k in nm for k in ("kbd_backlight", "keyboard", "rgb:kbd", "kbd_rgb", "kb_backlight")):
            found.append(entry)
    return found


def _find_openrazer_devs() -> list[Path]:
    base = Path("/sys/bus/hid/drivers/razerkbd")
    if not base.is_dir():
        return []
    return [p for p in base.iterdir() if (p / "matrix_effect_static").exists() or (p / "matrix_brightness").exists()]


def _openrgb_sdk_available() -> bool:
    try:
        with socket.create_connection(("127.0.0.1", 6742), timeout=0.25):
            return True
    except Exception:
        return False


def _openrgb_sdk_set(r: int, g: int, b: int) -> bool:
    def pkt(dev: int, pid: int, payload: bytes = b"") -> bytes:
        return struct.pack("<4sIII", b"ORGB", dev, pid, len(payload)) + payload

    def recv_pkt(s: socket.socket) -> tuple[int, int, bytes]:
        hdr = b""
        while len(hdr) < 16:
            ch = s.recv(16 - len(hdr))
            if not ch:
                raise EOFError
            hdr += ch
        _, dev, pid, sz = struct.unpack("<4sIII", hdr)
        body = b""
        while len(body) < sz:
            ch = s.recv(min(65536, sz - len(body)))
            if not ch:
                break
            body += ch
        return dev, pid, body

    try:
        with socket.create_connection(("127.0.0.1", 6742), timeout=0.5) as s:
            s.settimeout(0.8)
            s.sendall(pkt(0, 50, b"JimmyNotch\x00"))
            s.sendall(pkt(0, 0))
            _, _, cnt_b = recv_pkt(s)
            count = struct.unpack("<I", cnt_b[:4])[0] if len(cnt_b) >= 4 else 0
            if count <= 0:
                return False
            for dev in range(min(count, 16)):
                payload = struct.pack("<IH", 4 + 2 + 128 * 4, 128) + (bytes([r, g, b, 0]) * 128)
                s.sendall(pkt(dev, 1050, payload))
            return True
    except Exception:
        return False


def detect_hardware() -> dict[str, Any]:
    if ALIENFX_CTL.is_file():
        return {
            "backend": "alienfx",
            "title": "AlienFX",
            "device": "Alienware FX Keyboard",
            "has_rgb": True,
            "has_backlight": True,
            "has_app": ALIENWARE_GUI.is_file(),
            "app_cmd": str(ALIENWARE_GUI) if ALIENWARE_GUI.is_file() else "",
        }
    if shutil.which("asusctl"):
        return {
            "backend": "asusctl",
            "title": "ASUS Aura",
            "device": "ASUS ROG/TUF Keyboard",
            "has_rgb": True,
            "has_backlight": True,
            "has_app": bool(shutil.which("rog-control-center")),
            "app_cmd": shutil.which("rog-control-center") or "",
        }
    if _openrgb_sdk_available():
        return {
            "backend": "openrgb-sdk",
            "title": "OpenRGB",
            "device": "OpenRGB Keyboard",
            "has_rgb": True,
            "has_backlight": True,
            "has_app": bool(shutil.which("openrgb")),
            "app_cmd": shutil.which("openrgb") or "",
        }
    razer = _find_openrazer_devs()
    if razer:
        return {
            "backend": "openrazer",
            "title": "Razer Chroma",
            "device": "Razer Keyboard",
            "has_rgb": True,
            "has_backlight": True,
            "has_app": bool(shutil.which("polychromatic-controller")),
            "app_cmd": shutil.which("polychromatic-controller") or "",
        }
    leds = _find_sysfs_kbd_leds()
    if leds:
        led = leds[0]
        has_rgb = (led / "multi_intensity").exists() or (led / "color").exists() or (led / "rgb").exists()
        raw_name = led.name.split("::")[0].replace("_", " ").replace("-", " ").strip()
        nice = f"{raw_name.title()} Keyboard" if raw_name and raw_name.lower() not in ("platform", "kbd") else "Keyboard Light"
        return {
            "backend": "sysfs",
            "title": "Keyboard RGB" if has_rgb else "Key Light",
            "device": nice,
            "led_path": str(led),
            "led_name": led.name,
            "has_rgb": has_rgb,
            "has_backlight": True,
            "has_app": bool(shutil.which("openrgb")),
            "app_cmd": shutil.which("openrgb") or "",
        }
    if shutil.which("openrgb"):
        return {
            "backend": "openrgb-cli",
            "title": "OpenRGB",
            "device": "OpenRGB CLI",
            "has_rgb": True,
            "has_backlight": True,
            "has_app": True,
            "app_cmd": shutil.which("openrgb") or "",
        }
    return {
        "backend": "none",
        "title": "Hardware",
        "device": "No RGB keyboard detected",
        "has_rgb": False,
        "has_backlight": False,
        "has_app": False,
        "app_cmd": "",
    }


def _read_int(path: Path) -> int | None:
    try:
        return int(path.read_text().strip())
    except Exception:
        return None


def read_telemetry() -> dict[str, Any]:
    if ALIENCENTER_CLI.is_file():
        try:
            r = subprocess.run([sys.executable, str(ALIENCENTER_CLI), "state", "--json"], capture_output=True, text=True, timeout=2.5)
            if r.returncode == 0 and r.stdout.strip():
                d = json.loads(r.stdout)
                if isinstance(d, dict):
                    return d
        except Exception:
            pass

    cpu_temp = 0
    gpu_temp = 0
    fans: list[dict[str, Any]] = []

    hwmon_root = Path("/sys/class/hwmon")
    if hwmon_root.is_dir():
        for hm in sorted(hwmon_root.iterdir()):
            try:
                name = (hm / "name").read_text().strip().lower()
            except Exception:
                name = ""
            if any(k in name for k in ("coretemp", "k10temp", "zenpower", "thinkpad", "dell_smm", "nct", "it87")):
                for tf in sorted(hm.glob("temp*_input")):
                    val = _read_int(tf)
                    if val and 5000 < val < 130000:
                        t_c = round(val / 1000)
                        if t_c > cpu_temp:
                            cpu_temp = t_c
            if any(k in name for k in ("amdgpu", "nouveau", "i915", "xe")):
                for tf in sorted(hm.glob("temp*_input")):
                    val = _read_int(tf)
                    if val and 5000 < val < 130000:
                        gpu_temp = max(gpu_temp, round(val / 1000))
            for ff in sorted(hm.glob("fan*_input")):
                rpm = _read_int(ff)
                if rpm is not None and rpm >= 0:
                    lbl_f = ff.with_name(ff.name.replace("_input", "_label"))
                    try:
                        lbl = lbl_f.read_text().strip() if lbl_f.exists() else ff.stem
                    except OSError:
                        lbl = ff.stem
                    fans.append({"name": lbl, "rpm": rpm})

    if cpu_temp == 0:
        for tz in sorted(Path("/sys/class/thermal").glob("thermal_zone*/temp")):
            val = _read_int(tz)
            if val and 5000 < val < 130000:
                cpu_temp = max(cpu_temp, round(val / 1000))

    if gpu_temp == 0 and shutil.which("nvidia-smi"):
        try:
            out = subprocess.run(
                ["nvidia-smi", "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits"],
                capture_output=True, text=True, timeout=1.5,
            ).stdout.strip()
            if out.splitlines() and out.splitlines()[0].strip().isdigit():
                gpu_temp = int(out.splitlines()[0].strip())
        except Exception:
            pass

    profile = "balanced"
    if shutil.which("powerprofilesctl"):
        try:
            cur = subprocess.run(["powerprofilesctl", "get"], capture_output=True, text=True, timeout=1.5).stdout.strip().lower()
            if cur == "power-saver":
                profile = "quiet"
            elif cur == "performance":
                profile = "performance"
            elif cur == "balanced":
                profile = "balanced"
        except Exception:
            pass
    elif shutil.which("asusctl"):
        try:
            out = subprocess.run(["asusctl", "profile", "-p"], capture_output=True, text=True, timeout=1.5).stdout.lower()
            if "quiet" in out:
                profile = "quiet"
            elif "performance" in out:
                profile = "performance"
        except Exception:
            pass

    return {
        "cpu": {"temp": cpu_temp},
        "gpu": {"temp": gpu_temp},
        "fans": {"items": fans[:4]},
        "control": {
            "thermal_profile": profile,
            "boost_active": False,
            "can_thermal": bool(shutil.which("powerprofilesctl") or shutil.which("asusctl") or ALIENCENTER_CLI.is_file()),
            "can_boost": ALIENCENTER_CLI.is_file(),
        },
    }


def apply_keyboard(hw: dict[str, Any], st: dict[str, Any], action: str, args: list[str]) -> bool:
    backend = hw["backend"]
    if backend == "alienfx":
        cmd = [str(ALIENFX_CTL), action, *args]
        r = subprocess.run(cmd, capture_output=True, timeout=4)
        return r.returncode == 0

    on = bool(st.get("on", True))
    pct = max(0, min(100, int(st.get("brightness", 100))))
    rgb = parse_hex(str(st.get("tint", "#7C3AED")))
    sr, sg, sb = scale_rgb(rgb, pct, on)
    hex6 = f"{sr:02X}{sg:02X}{sb:02X}"
    eff = str(st.get("effect", "color"))

    if backend == "asusctl":
        lvl = "off" if (not on or pct <= 0) else ("low" if pct < 40 else ("med" if pct < 75 else "high"))
        subprocess.run(["asusctl", "-k", lvl], capture_output=True, timeout=3)
        if on and pct > 0:
            if eff == "rainbow":
                subprocess.run(["asusctl", "led-mode", "rainbow-cycle"], capture_output=True, timeout=3)
            elif eff == "breath":
                subprocess.run(["asusctl", "led-mode", "breathe", "-c", hex6], capture_output=True, timeout=3)
            else:
                subprocess.run(["asusctl", "led-mode", "static", "-c", hex6], capture_output=True, timeout=3)
        return True

    if backend == "openrgb-sdk":
        return _openrgb_sdk_set(sr, sg, sb)

    if backend == "openrgb-cli":
        mode = "rainbow" if (on and eff == "rainbow") else ("breathing" if (on and eff == "breath") else "static")
        r = subprocess.run(["openrgb", "--noautoconnect", "-m", mode, "-c", hex6], capture_output=True, timeout=5)
        return r.returncode == 0

    if backend == "openrazer":
        ok = False
        for dev in _find_openrazer_devs():
            try:
                if (dev / "matrix_brightness").exists():
                    (dev / "matrix_brightness").write_text(str(round(pct * 255 / 100) if on else 0))
                if on and eff == "rainbow" and (dev / "matrix_effect_wave").exists():
                    (dev / "matrix_effect_wave").write_bytes(b"\x01")
                elif (dev / "matrix_effect_static").exists():
                    (dev / "matrix_effect_static").write_bytes(bytes([sr, sg, sb]))
                ok = True
            except OSError:
                pass
        return ok

    if backend == "sysfs":
        led = Path(hw["led_path"])
        ok = False
        if (led / "multi_intensity").exists():
            try:
                (led / "multi_intensity").write_text(f"{rgb[0]} {rgb[1]} {rgb[2]}\n")
                ok = True
            except OSError:
                pass
        elif (led / "color").exists():
            try:
                (led / "color").write_text(f"{rgb[0]:02x}{rgb[1]:02x}{rgb[2]:02x}\n")
                ok = True
            except OSError:
                pass
        target_pct = pct if on else 0
        if shutil.which("brightnessctl"):
            r = subprocess.run(["brightnessctl", "-d", hw["led_name"], "set", f"{target_pct}%"], capture_output=True, timeout=2.5)
            if r.returncode == 0:
                ok = True
        if not ok:
            max_b = _read_int(led / "max_brightness") or 255
            val = int(round(max_b * target_pct / 100.0))
            try:
                (led / "brightness").write_text(f"{val}\n")
                ok = True
            except OSError:
                pass
        return ok

    return False


def apply_thermal(profile: str) -> bool:
    p = profile.strip().lower()
    if ALIENCENTER_CLI.is_file():
        r = subprocess.run([sys.executable, str(ALIENCENTER_CLI), "thermal", p], capture_output=True, timeout=3)
        return r.returncode == 0
    if shutil.which("asusctl"):
        amap = {"quiet": "Quiet", "balanced": "Balanced", "performance": "Performance"}
        r = subprocess.run(["asusctl", "profile", "-P", amap.get(p, "Balanced")], capture_output=True, timeout=3)
        return r.returncode == 0
    if shutil.which("powerprofilesctl"):
        pmap = {"quiet": "power-saver", "balanced": "balanced", "performance": "performance"}
        r = subprocess.run(["powerprofilesctl", "set", pmap.get(p, "balanced")], capture_output=True, timeout=3)
        return r.returncode == 0
    return False


def main() -> None:
    argv = sys.argv[1:]
    cmd = argv[0].lower() if argv else "state"
    rest = argv[1:]
    hw = detect_hardware()
    st = load_state()

    if cmd == "state":
        tel = read_telemetry()
        # Sync sysfs brightness into state if applicable
        if hw["backend"] == "sysfs":
            led = Path(hw["led_path"])
            cur_b = _read_int(led / "brightness")
            max_b = _read_int(led / "max_brightness") or 1
            if cur_b is not None and max_b > 0:
                bpct = round(cur_b * 100 / max_b)
                st["brightness"] = bpct
                st["on"] = bpct > 0
        out = {
            **tel,
            "keyboard": hw,
            "lighting": st,
        }
        print(json.dumps(out, ensure_ascii=False))
        return

    if cmd == "toggle":
        st["on"] = not bool(st.get("on", True))
        if st["on"] and int(st.get("brightness", 0)) == 0:
            st["brightness"] = 100
        save_state(st)
        ok = apply_keyboard(hw, st, "toggle", [])
        print(json.dumps({"ok": ok, "lighting": st, "keyboard": hw}))
        return

    if cmd == "brightness" and rest:
        v = max(0, min(100, int(round(float(rest[0])))))
        st["brightness"] = v
        st["on"] = v > 0
        save_state(st)
        ok = apply_keyboard(hw, st, "brightness", [str(v)])
        print(json.dumps({"ok": ok, "lighting": st, "keyboard": hw}))
        return

    if cmd == "preset" and rest:
        name = rest[0].lower()
        eff, c1, _ = PRESETS.get(name, ("color", "#FFFFFF", "#FFFFFF"))
        st["preset"] = name
        st["effect"] = eff
        st["tint"] = c1
        st["on"] = name != "off"
        save_state(st)
        ok = apply_keyboard(hw, st, "preset", [name])
        print(json.dumps({"ok": ok, "lighting": st, "keyboard": hw}))
        return

    if cmd == "effect" and rest:
        eff = rest[0].lower()
        st["preset"] = "custom"
        st["effect"] = eff
        if len(rest) > 1 and rest[1].startswith("#"):
            st["tint"] = rest[1]
        st["on"] = eff != "off"
        save_state(st)
        ok = apply_keyboard(hw, st, "effect", rest)
        print(json.dumps({"ok": ok, "lighting": st, "keyboard": hw}))
        return

    if cmd == "color" and rest:
        hx = rest[0]
        st["preset"] = "custom"
        st["effect"] = "color"
        st["tint"] = hx
        st["on"] = True
        save_state(st)
        ok = apply_keyboard(hw, st, "color", [hx])
        print(json.dumps({"ok": ok, "lighting": st, "keyboard": hw}))
        return

    if cmd == "thermal" and rest:
        ok = apply_thermal(rest[0])
        print(json.dumps({"ok": ok}))
        return

    if cmd == "fan" and rest:
        ok = False
        if ALIENCENTER_CLI.is_file():
            r = subprocess.run([sys.executable, str(ALIENCENTER_CLI), "fan", rest[0]], capture_output=True, timeout=3)
            ok = r.returncode == 0
        print(json.dumps({"ok": ok}))
        return

    print(json.dumps({"ok": False, "error": f"Unknown command: {cmd}"}))


if __name__ == "__main__":
    main()
