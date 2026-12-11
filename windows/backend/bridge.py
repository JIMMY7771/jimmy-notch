"""Qt6 QObject bridge connecting Python Windows backend to QML UI."""
from __future__ import annotations

import datetime as dt
import json
import sys
import threading
from pathlib import Path
from typing import Any

from PySide6.QtCore import QObject, Property, QTimer, Signal, Slot
from PySide6.QtGui import QRegion

from .ai import MemoryStore, ask_ai, get_data_dir, load_env
from .audio import get_volume_state, set_volume, toggle_mute
from .extras import fetch_prayer_times, fetch_weather, run_shell_command, take_screenshot
from .media import get_media_state, media_control
from .system_info import get_system_hud, get_wifi_ssid
from .win_native import (
    get_autostart,
    get_brightness,
    is_foreground_fullscreen,
    pin_window_topmost,
    power_action,
    set_autostart,
    set_brightness,
    set_stay_awake,
)


class NotchBackend(QObject):
    """Reactive backend exposed to QML as `backend`."""

    hudChanged = Signal()
    mediaChanged = Signal()
    audioChanged = Signal()
    weatherChanged = Signal()
    prayerChanged = Signal()
    stateChanged = Signal()
    aiReplyReady = Signal(bool, str)
    shellOutputReady = Signal(str)
    peekRequested = Signal(str, str, str)  # title, subtitle, accentColor

    def __init__(self, window=None):
        super().__init__()
        load_env()
        self._window = window
        self._memory = MemoryStore()

        self._hud: dict[str, Any] = {
            "cpu": 0,
            "ramPct": 0,
            "ramText": "--",
            "diskPct": 0,
            "diskFree": "--",
            "hasBattery": False,
            "batteryPct": 100,
            "plugged": True,
            "uptime": "0h 00m",
        }
        self._media: dict[str, Any] = {
            "hasMedia": False,
            "playing": False,
            "title": "",
            "artist": "",
            "album": "",
            "app": "",
        }
        self._volume: int = 50
        self._muted: bool = False
        self._brightness: int = -1
        self._wifi: str = ""
        self._stay_awake: bool = False
        self._autostart: bool = get_autostart()
        self._fullscreen_hidden: bool = False
        self._clock: str = dt.datetime.now().strftime("%H:%M")
        self._weather_text: str = "Loading..."
        self._city: str = "Casablanca"
        self._prayer_json: str = json.dumps({"ok": False, "city": self._city, "nextName": "--", "nextTime": "--:--", "items": []})
        self._last_plugged: bool | None = None
        self._busy_ai: bool = False

        # Timers
        self._fast_timer = QTimer(self)
        self._fast_timer.setInterval(1200)
        self._fast_timer.timeout.connect(self._tick_fast)
        self._fast_timer.start()

        self._slow_timer = QTimer(self)
        self._slow_timer.setInterval(15000)
        self._slow_timer.timeout.connect(self._tick_slow)
        self._slow_timer.start()

        self._weather_timer = QTimer(self)
        self._weather_timer.setInterval(1800000)  # 30 min
        self._weather_timer.timeout.connect(self.refreshExtras)
        self._weather_timer.start()

        # Kick off initial async fetch
        QTimer.singleShot(150, self._tick_fast)
        QTimer.singleShot(300, self._tick_slow)
        QTimer.singleShot(500, self.refreshExtras)

    def attach_window(self, window) -> None:
        self._window = window
        self._pin_topmost(no_activate=True)

    def _own_hwnd(self) -> int:
        if self._window is None:
            return 0
        try:
            return int(self._window.winId())
        except Exception:
            return 0

    def _pin_topmost(self, no_activate: bool = True) -> None:
        pin_window_topmost(self._own_hwnd(), no_activate=no_activate)

    def _run_bg(self, fn) -> None:
        threading.Thread(target=fn, daemon=True).start()

    # --- Properties ---
    @Property(str, notify=hudChanged)
    def hudJson(self) -> str:
        return json.dumps(self._hud)

    @Property(str, notify=mediaChanged)
    def mediaJson(self) -> str:
        return json.dumps(self._media)

    @Property(int, notify=audioChanged)
    def volume(self) -> int:
        return self._volume

    @Property(bool, notify=audioChanged)
    def muted(self) -> bool:
        return self._muted

    @Property(int, notify=stateChanged)
    def brightness(self) -> int:
        return self._brightness

    @Property(str, notify=stateChanged)
    def wifiSsid(self) -> str:
        return self._wifi

    @Property(bool, notify=stateChanged)
    def stayAwake(self) -> bool:
        return self._stay_awake

    @Property(bool, notify=stateChanged)
    def autostart(self) -> bool:
        return self._autostart

    @Property(bool, notify=stateChanged)
    def fullscreenHidden(self) -> bool:
        return self._fullscreen_hidden

    @Property(str, notify=hudChanged)
    def clockText(self) -> str:
        return self._clock

    @Property(str, notify=weatherChanged)
    def weatherText(self) -> str:
        return self._weather_text

    @Property(str, notify=prayerChanged)
    def prayerJson(self) -> str:
        return self._prayer_json

    @Property(str, notify=stateChanged)
    def envPath(self) -> str:
        return str(get_data_dir() / ".env")

    @Property(bool, notify=stateChanged)
    def aiBusy(self) -> bool:
        return self._busy_ai

    # --- Polling ---
    def _tick_fast(self) -> None:
        self._clock = dt.datetime.now().strftime("%H:%M")
        fs = is_foreground_fullscreen(self._own_hwnd())
        if fs != self._fullscreen_hidden:
            self._fullscreen_hidden = fs
            self.stateChanged.emit()

        def worker():
            hud = get_system_hud()
            media = get_media_state()
            vol = get_volume_state()

            # Detect charger plug/unplug for Dynamic Island peek notification
            if hud["hasBattery"]:
                cur_plugged = hud["plugged"]
                if self._last_plugged is not None and cur_plugged != self._last_plugged:
                    if cur_plugged:
                        self.peekRequested.emit("Charging", f"{hud['batteryPct']}% · AC connected", "#4ade80")
                    else:
                        self.peekRequested.emit("On Battery", f"{hud['batteryPct']}% · Unplugged", "#c084fc")
                self._last_plugged = cur_plugged

            self._hud = hud
            self.hudChanged.emit()

            if media != self._media:
                self._media = media
                self.mediaChanged.emit()

            if vol["available"] and (vol["volume"] != self._volume or vol["muted"] != self._muted):
                self._volume = vol["volume"]
                self._muted = vol["muted"]
                self.audioChanged.emit()

        self._run_bg(worker)

    def _tick_slow(self) -> None:
        def worker():
            ssid = get_wifi_ssid()
            br = get_brightness()
            changed = False
            if ssid != self._wifi:
                self._wifi = ssid
                changed = True
            if br != self._brightness:
                self._brightness = br
                changed = True
            if changed:
                self.stateChanged.emit()

        self._run_bg(worker)

    # --- Slots called from QML ---
    @Slot(int, int, int, int, bool)
    def updateHitRegion(self, x: int, y: int, w: int, h: int, expanded: bool) -> None:
        """Clip native HWND hit-testing strictly to the visible notch pill/panel."""
        if self._window is None:
            return
        try:
            pad = 8
            rx = max(0, x - pad)
            ry = max(0, y)
            rw = max(40, w + pad * 2)
            rh = max(24, h + pad)
            self._window.setMask(QRegion(rx, ry, rw, rh))
            self._pin_topmost(no_activate=not expanded)
        except Exception:
            pass

    @Slot(str)
    def mediaAction(self, action: str) -> None:
        def worker():
            media_control(action)
            self._media = get_media_state()
            self.mediaChanged.emit()

        self._run_bg(worker)

    @Slot(int)
    def changeVolume(self, pct: int) -> None:
        self._volume = max(0, min(100, pct))
        self.audioChanged.emit()

        def worker():
            res = set_volume(pct)
            self._volume = res["volume"]
            self._muted = res["muted"]
            self.audioChanged.emit()

        self._run_bg(worker)

    @Slot()
    def toggleMute(self) -> None:
        def worker():
            res = toggle_mute()
            self._volume = res["volume"]
            self._muted = res["muted"]
            self.audioChanged.emit()
            label = "Muted" if res["muted"] else f"Volume {res['volume']}%"
            self.peekRequested.emit(label, "Audio", "#38bdf8")

        self._run_bg(worker)

    @Slot(int)
    def changeBrightness(self, level: int) -> None:
        self._brightness = max(5, min(100, level))
        self.stateChanged.emit()
        self._run_bg(lambda: set_brightness(level))

    @Slot()
    def toggleStayAwake(self) -> None:
        self._stay_awake = set_stay_awake(not self._stay_awake)
        self.stateChanged.emit()
        msg = "Display sleep blocked" if self._stay_awake else "Normal sleep restored"
        self.peekRequested.emit("Stay Awake" if self._stay_awake else "Sleep Normal", msg, "#facc15")

    @Slot()
    def toggleAutostart(self) -> None:
        target = not self._autostart
        if getattr(sys, "frozen", False):
            cmd = f'"{sys.executable}"'
        else:
            main_py = Path(__file__).resolve().parent.parent / "main.py"
            cmd = f'"{sys.executable}" "{main_py}"'
        if set_autostart(target, cmd):
            self._autostart = target
            self.stateChanged.emit()
            self.peekRequested.emit("Startup", "Enabled at login" if target else "Disabled", "#38bdf8")

    @Slot()
    def captureScreenshot(self) -> None:
        def worker():
            res = take_screenshot()
            if res.get("ok"):
                self.peekRequested.emit("Screenshot Saved", res["name"], "#4ade80")
            else:
                self.peekRequested.emit("Screenshot Failed", res.get("error", ""), "#f87171")

        self._run_bg(worker)

    @Slot(str)
    def runPower(self, action: str) -> None:
        self._run_bg(lambda: power_action(action))

    @Slot(str)
    def sendAiPrompt(self, prompt: str) -> None:
        if self._busy_ai or not prompt.strip():
            return
        self._busy_ai = True
        self.stateChanged.emit()

        def worker():
            try:
                res = ask_ai(prompt, self._memory)
                self.aiReplyReady.emit(bool(res["ok"]), str(res["reply"]))
            finally:
                self._busy_ai = False
                self.stateChanged.emit()

        self._run_bg(worker)

    @Slot(str)
    def runShell(self, cmd: str) -> None:
        def worker():
            out = run_shell_command(cmd)
            self.shellOutputReady.emit(out)

        self._run_bg(worker)

    @Slot(str)
    def setCity(self, city: str) -> None:
        c = city.strip()
        if c:
            self._city = c
            self.refreshExtras()

    @Slot()
    def refreshExtras(self) -> None:
        city = self._city

        def worker():
            w = fetch_weather(city)
            self._weather_text = w["text"]
            self.weatherChanged.emit()

            p = fetch_prayer_times(city)
            self._prayer_json = json.dumps(p)
            self.prayerChanged.emit()

        self._run_bg(worker)
