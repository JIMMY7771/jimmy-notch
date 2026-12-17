"""Qt6 QObject bridge connecting Python Windows backend & Linux-parity command router to QML UI."""
from __future__ import annotations

import ctypes
import datetime as dt
import json
import os
import subprocess
import sys
import threading
from ctypes import wintypes
from pathlib import Path
from typing import Any

from PySide6.QtCore import QFileSystemWatcher, QObject, QProcess, QProcessEnvironment, Property, QTimer, QUrl, Signal, Slot
from PySide6.QtGui import QRegion

from .ai import MemoryStore, ask_ai, get_data_dir, load_env
from .audio import get_volume_state, set_volume, toggle_mute
from .extras import fetch_prayer_times, fetch_weather, run_shell_command, take_screenshot
from .media import get_media_state, media_control, media_seek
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
from .win_router import WinCommandRouter, norm_path, to_posix_env_path

IS_WINDOWS = sys.platform == "win32"


def _console_python_exe() -> str:
    """When launched via pythonw.exe, resolve sibling python.exe so child QProcess pipes have valid sys.stdout."""
    exe = Path(sys.executable)
    if not getattr(sys, "frozen", False) and exe.name.lower() == "pythonw.exe":
        cand = exe.with_name("python.exe")
        if cand.exists():
            return str(cand)
    return str(exe)


def _python_inline_argv(py_args: list[str]) -> list[str]:
    """Run `-c <code>` directly via python.exe when unfrozen, or via main.py wrapper when frozen."""
    return [_console_python_exe(), *py_args]


def _python_term_argv(cols: str, rows: str) -> list[str]:
    if getattr(sys, "frozen", False):
        return [sys.executable, "-u", "--term-pty", cols, rows]
    term_py = Path(__file__).resolve().parent / "term_win.py"
    return [_console_python_exe(), "-u", str(term_py), cols, rows]


class ProcessRunner(QObject):
    """Per-Process QML runner supporting sync Windows handlers, streaming NDJSON, and QProcess."""

    outReady = Signal(str)
    errReady = Signal(str)
    finished = Signal(int)

    def __init__(self, router: WinCommandRouter, parent: QObject | None = None):
        super().__init__(parent)
        self._router = router
        self._qproc: QProcess | None = None
        self._gen = 0

    @Slot("QVariantList")
    def start(self, cmd_list: list[Any]) -> None:
        self.stop()
        self._gen += 1
        gen = self._gen
        cmd = [str(x) for x in cmd_list if x is not None]
        if not cmd:
            self.finished.emit(0)
            return

        joined = " ".join(cmd)

        # 1) Streaming AskPage NDJSON handler
        if "helper.py" in joined and "ask" in cmd:
            idx = next((i for i, a in enumerate(cmd) if "helper.py" in a), 0)
            ask_args = cmd[idx + 2 :]

            def ask_worker():
                code = 0
                try:
                    code = self._router.stream_ask(
                        ask_args,
                        lambda line: self.outReady.emit(line + "\n") if gen == self._gen else None,
                    )
                except Exception as e:
                    if gen == self._gen:
                        self.outReady.emit(json.dumps({"error": str(e)}) + "\n")
                    code = 1
                if gen == self._gen:
                    self.finished.emit(code)

            threading.Thread(target=ask_worker, daemon=True).start()
            return

        # 2) Interactive Termi-Notch shell via QProcess
        if "term_pty.py" in joined:
            cols = cmd[-2] if len(cmd) >= 2 and cmd[-2].isdigit() else "74"
            rows = cmd[-1] if len(cmd) >= 1 and cmd[-1].isdigit() else "12"
            self._start_qprocess(_python_term_argv(cols, rows), gen)
            return

        # 3) Fast background thread check for Windows native command router
        c0 = os.path.basename(cmd[0]).lower()
        is_inline_py = c0 in ("python3", "python", "python.exe") and ("-c" in cmd)
        if not is_inline_py or "p.write_text(sys.argv[2])" in joined or "api.open-meteo.com/v1/forecast" in joined:
            def sync_worker():
                handled, out, code = self._router.try_handle_sync(cmd)
                if gen != self._gen:
                    return
                if handled:
                    if out:
                        self.outReady.emit(out if out.endswith("\n") else (out + "\n"))
                    self.finished.emit(code)
                else:
                    # Fallback external command
                    QTimer.singleShot(0, lambda: self._start_external(cmd, gen) if gen == self._gen else None)

            threading.Thread(target=sync_worker, daemon=True).start()
            return

        # 4) Inline cross-platform Python scripts (StocksPage streamScript, WidgetsPage weather, Monitor apps)
        py_args = [a for a in cmd[1:]]
        if "apps.py" in joined:
            # MonitorPage appsProc inline python wrapper — handle directly via router!
            def apps_worker():
                out = self._router._installed_apps_json()
                if gen == self._gen:
                    self.outReady.emit(out + "\n")
                    self.finished.emit(0)

            threading.Thread(target=apps_worker, daemon=True).start()
            return

        self._start_qprocess(_python_inline_argv(py_args), gen)

    def _start_external(self, cmd: list[str], gen: int) -> None:
        c0 = os.path.basename(cmd[0]).lower()
        if c0 in ("python3", "python"):
            self._start_qprocess(_python_inline_argv(cmd[1:]), gen)
            return
        if IS_WINDOWS and c0 in ("sh", "bash"):
            self.finished.emit(0)
            return
        self._start_qprocess(cmd, gen)

    def _start_qprocess(self, argv: list[str], gen: int) -> None:
        if not argv:
            self.finished.emit(0)
            return
        qp = QProcess(self)
        env = QProcessEnvironment.systemEnvironment()
        env.insert("PYTHONUTF8", "1")
        env.insert("PYTHONIOENCODING", "utf-8")
        qp.setProcessEnvironment(env)
        self._qproc = qp
        qp.setProgram(argv[0])
        qp.setArguments(argv[1:])

        def on_stdout():
            if gen != self._gen or self._qproc is not qp:
                return
            data = bytes(qp.readAllStandardOutput()).decode("utf-8", errors="replace")
            if data:
                self.outReady.emit(data)

        def on_stderr():
            if gen != self._gen or self._qproc is not qp:
                return
            data = bytes(qp.readAllStandardError()).decode("utf-8", errors="replace")
            if data:
                self.errReady.emit(data)

        def on_done(code: int, _status):
            if gen != self._gen:
                return
            on_stdout()
            on_stderr()
            if self._qproc is qp:
                self._qproc = None
            self.finished.emit(int(code))

        def on_err(_err):
            if gen == self._gen and self._qproc is qp:
                self._qproc = None
                self.finished.emit(1)

        qp.readyReadStandardOutput.connect(on_stdout)
        qp.readyReadStandardError.connect(on_stderr)
        qp.finished.connect(on_done)
        qp.errorOccurred.connect(on_err)
        qp.start()

    @Slot(str)
    def write(self, data: str) -> None:
        if self._qproc is not None and self._qproc.state() == QProcess.ProcessState.Running:
            self._qproc.write(data.encode("utf-8"))

    @Slot()
    def stop(self) -> None:
        self._gen += 1
        if self._qproc is not None:
            qp = self._qproc
            self._qproc = None
            try:
                qp.readyReadStandardOutput.disconnect()
                qp.readyReadStandardError.disconnect()
                qp.finished.disconnect()
            except Exception:
                pass
            if qp.state() != QProcess.ProcessState.NotRunning:
                qp.kill()
                qp.waitForFinished(150)
            qp.deleteLater()


class NotchBackend(QObject):
    """Reactive backend exposed to QML as `backend`."""

    hudChanged = Signal()
    mediaChanged = Signal()
    audioChanged = Signal()
    btChanged = Signal()
    weatherChanged = Signal()
    prayerChanged = Signal()
    stateChanged = Signal()
    aiReplyReady = Signal(bool, str)
    shellOutputReady = Signal(str)
    peekRequested = Signal(str, str, str)
    watchedFileChanged = Signal(str)
    cursorUpdated = Signal(float, float, bool)
    addAccountRequested = Signal()
    adhanPlayRequested = Signal(str)
    adhanStopRequested = Signal()

    def __init__(self, window=None):
        super().__init__()
        load_env()
        self._window = window
        self._memory = MemoryStore()
        self._watcher = QFileSystemWatcher(self)
        self._watcher.fileChanged.connect(self._on_fs_changed)
        self._runners: list[ProcessRunner] = []
        self._adhan_player = None
        self._adhan_audio = None
        self.adhanPlayRequested.connect(self._on_play_adhan)
        self.adhanStopRequested.connect(self._on_stop_adhan)

        self._router = WinCommandRouter(
            memory=self._memory,
            on_file_updated=lambda posix_p: self.watchedFileChanged.emit(posix_p),
            on_audio_updated=self._sync_audio_now,
            on_state_updated=lambda: self.stateChanged.emit(),
            on_add_account=lambda: self.addAccountRequested.emit(),
            on_play_adhan=lambda mp3_path: self.adhanPlayRequested.emit(mp3_path),
            on_stop_adhan=lambda: self.adhanStopRequested.emit(),
            on_peek=lambda t, s, a: self.peekRequested.emit(t, s, a),
        )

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
        self._bt_enabled: bool = False
        self._bt_devices: list[dict[str, Any]] = []
        self._stay_awake: bool = False
        self._autostart: bool = get_autostart()
        self._fullscreen_hidden: bool = False
        self._clock: str = dt.datetime.now().strftime("%H:%M")
        self._weather_text: str = "Loading..."
        self._city: str = str(self._router._load_athan_cfg().get("city") or "Casablanca")
        self._prayer_json: str = json.dumps({"ok": False, "city": self._city, "nextName": "--", "nextTime": "--:--", "items": []})
        self._last_plugged: bool | None = None
        self._busy_ai: bool = False
        self._last_cursor: tuple[int, int] = (-1, -1)

        self._fast_timer = QTimer(self)
        self._fast_timer.setInterval(1200)
        self._fast_timer.timeout.connect(self._tick_fast)
        self._fast_timer.start()

        self._slow_timer = QTimer(self)
        self._slow_timer.setInterval(15000)
        self._slow_timer.timeout.connect(self._tick_slow)
        self._slow_timer.start()

        self._weather_timer = QTimer(self)
        self._weather_timer.setInterval(900000)
        self._weather_timer.timeout.connect(self.refreshExtras)
        self._weather_timer.start()

        self._cursor_timer = QTimer(self)
        self._cursor_timer.setInterval(65)
        self._cursor_timer.timeout.connect(self._tick_cursor)
        self._cursor_timer.start()

        QTimer.singleShot(120, self._tick_fast)
        QTimer.singleShot(280, self._tick_slow)
        QTimer.singleShot(450, self.refreshExtras)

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

    def _on_fs_changed(self, raw_path: str) -> None:
        p = Path(raw_path)
        if p.exists():
            self._watcher.addPath(str(p))
        self.watchedFileChanged.emit(to_posix_env_path(p))

    def _ensure_adhan_player(self):
        if self._adhan_player is not None:
            return self._adhan_player
        try:
            from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer

            audio = QAudioOutput(self)
            audio.setVolume(1.0)
            player = QMediaPlayer(self)
            player.setAudioOutput(audio)

            def _on_media_status(st):
                if st in (
                    QMediaPlayer.MediaStatus.EndOfMedia,
                    QMediaPlayer.MediaStatus.InvalidMedia,
                ):
                    self._router.on_adhan_finished()

            def _on_err(_err, _msg=""):
                self._router.on_adhan_finished()

            player.mediaStatusChanged.connect(_on_media_status)
            player.errorOccurred.connect(_on_err)
            self._adhan_audio = audio
            self._adhan_player = player
            return player
        except Exception:
            return None

    @Slot(str)
    def _on_play_adhan(self, mp3_path: str) -> None:
        if not mp3_path or not os.path.isfile(mp3_path):
            return
        player = self._ensure_adhan_player()
        if player is not None:
            try:
                player.stop()
                player.setSource(QUrl.fromLocalFile(mp3_path))
                player.play()
                return
            except Exception:
                pass
        if IS_WINDOWS:
            try:
                winmm = ctypes.windll.winmm
                winmm.mciSendStringW("close jimmy_adhan", None, 0, None)
                winmm.mciSendStringW(f'open "{mp3_path}" type mpegvideo alias jimmy_adhan', None, 0, None)
                winmm.mciSendStringW("play jimmy_adhan", None, 0, None)
            except Exception:
                pass

    @Slot()
    def _on_stop_adhan(self) -> None:
        if self._adhan_player is not None:
            try:
                self._adhan_player.stop()
            except Exception:
                pass
        if IS_WINDOWS:
            try:
                ctypes.windll.winmm.mciSendStringW("stop jimmy_adhan", None, 0, None)
                ctypes.windll.winmm.mciSendStringW("close jimmy_adhan", None, 0, None)
            except Exception:
                pass

    def _sync_audio_now(self) -> None:
        def worker():
            vol = get_volume_state()
            if vol["available"]:
                self._volume = vol["volume"]
                self._muted = vol["muted"]
                self.audioChanged.emit()

        self._run_bg(worker)

    # --- Mascot eye gaze tracking via Win32 GetCursorPos ---
    def _tick_cursor(self) -> None:
        if not IS_WINDOWS or self._window is None:
            return
        try:
            pt = wintypes.POINT()
            if not ctypes.windll.user32.GetCursorPos(ctypes.byref(pt)):
                return
            if (pt.x, pt.y) == self._last_cursor:
                return
            self._last_cursor = (pt.x, pt.y)
            sw = max(1, ctypes.windll.user32.GetSystemMetrics(0))
            sh = max(1, ctypes.windll.user32.GetSystemMetrics(1))
            cx = sw * 0.5
            cy = 27.0
            dx = (pt.x - cx) / (sw * 0.35)
            dy = (pt.y - cy) / (sh * 0.45)
            gx = max(-1.0, min(1.0, dx))
            gy = max(-0.4, min(1.0, dy))
            near = abs(pt.x - cx) < 220 and pt.y < 140
            self.cursorUpdated.emit(float(gx), float(gy), bool(near))
        except Exception:
            pass

    @Slot(bool)
    def setMascotTracking(self, active: bool) -> None:
        if active and not self._cursor_timer.isActive():
            self._cursor_timer.start()
        elif not active and self._cursor_timer.isActive():
            self._cursor_timer.stop()

    # --- Quickshell compatibility slots ---
    @Slot(str, result=str)
    def qsEnv(self, name: str) -> str:
        if name == "HOME":
            return self._router.home_posix
        if name == "XDG_RUNTIME_DIR":
            return self._router.runtime_posix
        return os.environ.get(name, "")

    @Slot(result=QObject)
    def createRunner(self) -> ProcessRunner:
        r = ProcessRunner(self._router, self)
        self._runners.append(r)
        if len(self._runners) > 120:
            self._runners = [x for x in self._runners[-80:]]
        return r

    @Slot("QVariantList")
    def execDetached(self, argv: list[Any]) -> None:
        cmd = [str(x) for x in argv if x is not None]
        if not cmd:
            return

        def worker():
            handled, _out, _code = self._router.try_handle_sync(cmd)
            if not handled:
                c0 = os.path.basename(cmd[0]).lower()
                real = _python_inline_argv(cmd[1:]) if c0 in ("python3", "python") else cmd
                try:
                    subprocess.Popen(real, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
                except Exception:
                    pass

        self._run_bg(worker)

    @Slot(str, result="QVariantMap")
    def readFileView(self, path: str) -> dict[str, Any]:
        p = norm_path(path)
        if p.is_file():
            try:
                return {"ok": True, "text": p.read_text(encoding="utf-8", errors="replace")}
            except Exception:
                return {"ok": False, "text": ""}
        return {"ok": False, "text": ""}

    @Slot(str)
    def watchFileView(self, path: str) -> None:
        p = norm_path(path)
        if p.exists():
            self._watcher.addPath(str(p))
        elif p.parent.exists():
            self._watcher.addPath(str(p.parent))

    @Slot()
    def activateWindow(self) -> None:
        hwnd = self._own_hwnd()
        if IS_WINDOWS and hwnd:
            try:
                self._pin_topmost(no_activate=False)
                ctypes.windll.user32.SetForegroundWindow(hwnd)
            except Exception:
                pass

    @Slot(str)
    def playChime(self, kind: str) -> None:
        if not IS_WINDOWS:
            return

        def worker():
            try:
                import winsound

                alias = "SystemHand" if kind in ("error", "warning") else "SystemNotification"
                winsound.PlaySound(alias, winsound.SND_ALIAS | winsound.SND_ASYNC)
            except Exception:
                pass

        self._run_bg(worker)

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

    @Property(bool, notify=btChanged)
    def btEnabled(self) -> bool:
        return self._bt_enabled

    @Property(str, notify=btChanged)
    def btDevicesJson(self) -> str:
        return json.dumps(self._bt_devices)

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

            if hud["hasBattery"]:
                cur_plugged = hud["plugged"]
                if self._last_plugged is not None and cur_plugged != self._last_plugged:
                    if cur_plugged:
                        self.peekRequested.emit("Charging", f"{hud['batteryPct']}% · Charger connected", "#4ade80")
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
        if self._window is None:
            return
        try:
            rx = max(0, x)
            ry = max(0, y)
            rw = max(40, w)
            rh = max(24, h)
            self._window.setMask(QRegion(rx, ry, rw, rh))
            self._pin_topmost(no_activate=not expanded)
        except Exception:
            pass

    @Slot(bool)
    def setBtEnabled(self, enabled: bool) -> None:
        self._bt_enabled = bool(enabled)
        self.btChanged.emit()

    @Slot(str, bool)
    def btConnectDevice(self, address: str, connect: bool) -> None:
        for d in self._bt_devices:
            if d.get("address") == address:
                d["connected"] = bool(connect)
        self.btChanged.emit()

    @Slot(bool)
    def setStayAwakeState(self, enabled: bool) -> None:
        self._stay_awake = set_stay_awake(bool(enabled))
        self.stateChanged.emit()

    @Slot(str)
    def mediaAction(self, action: str) -> None:
        def worker():
            media_control(action)
            self._media = get_media_state()
            self.mediaChanged.emit()

        self._run_bg(worker)

    @Slot(float)
    def mediaSeek(self, pos_sec: float) -> None:
        def worker():
            media_seek(pos_sec)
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

        self._run_bg(worker)

    @Slot(int)
    def changeBrightness(self, level: int) -> None:
        self._brightness = max(5, min(100, level))
        self.stateChanged.emit()
        self._run_bg(lambda: set_brightness(level))

    @Slot()
    def toggleStayAwake(self) -> None:
        self.setStayAwakeState(not self._stay_awake)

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

    @Slot()
    def captureScreenshot(self) -> None:
        def worker():
            res = take_screenshot()
            if res.get("ok"):
                self.peekRequested.emit("Screenshot Saved", res["name"], "#4ade80")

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
            self._router._handle_athan_cmd(["--set-city", c])
            self.refreshExtras()

    @Slot()
    def refreshExtras(self) -> None:
        city = self._city

        def worker():
            w = fetch_weather(city)
            self._weather_text = w["text"]
            self.weatherChanged.emit()

            self._router.refresh_athan_bar()
            p = fetch_prayer_times(city)
            self._prayer_json = json.dumps(p)
            self.prayerChanged.emit()

        self._run_bg(worker)
