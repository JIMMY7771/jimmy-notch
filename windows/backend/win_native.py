"""Native Windows (Win32) integrations via ctypes — zero extra dependencies.

Handles:
- HWND_TOPMOST z-order pinning & click-through hit-region support
- Fullscreen foreground window detection (auto-hides notch during games/videos)
- Stay Awake (SetThreadExecutionState)
- Global media keys fallback (Play/Pause, Next, Prev)
- Power actions (Lock, Sleep, Restart, Shutdown)
- Windows startup registry toggle (Run key)
- Monitor brightness via WMI (laptops)
"""
from __future__ import annotations

import ctypes
import subprocess
import sys
from ctypes import wintypes

IS_WINDOWS = sys.platform == "win32"

# Win32 constants
HWND_TOPMOST = -1
SWP_NOSIZE = 0x0001
SWP_NOMOVE = 0x0002
SWP_NOACTIVATE = 0x0010

GWL_EXSTYLE = -20
WS_EX_TOOLWINDOW = 0x00000080
WS_EX_TOPMOST = 0x00000008
WS_EX_NOACTIVATE = 0x08000000

ES_CONTINUOUS = 0x80000000
ES_SYSTEM_REQUIRED = 0x00000001
ES_DISPLAY_REQUIRED = 0x00000002

VK_MEDIA_NEXT_TRACK = 0xB0
VK_MEDIA_PREV_TRACK = 0xB1
VK_MEDIA_PLAY_PAUSE = 0xB3
KEYEVENTF_KEYUP = 0x0002

_IGNORED_FULLSCREEN_CLASSES = {"Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd"}


def _user32():
    return ctypes.windll.user32


def _kernel32():
    return ctypes.windll.kernel32


def pin_window_topmost(hwnd: int, no_activate: bool = False) -> None:
    """Keep the notch HWND pinned above normal windows and hidden from Alt+Tab."""
    if not IS_WINDOWS or not hwnd:
        return
    try:
        u32 = _user32()
        ex_style = u32.GetWindowLongW(hwnd, GWL_EXSTYLE)
        ex_style |= WS_EX_TOOLWINDOW | WS_EX_TOPMOST
        if no_activate:
            ex_style |= WS_EX_NOACTIVATE
        else:
            ex_style &= ~WS_EX_NOACTIVATE
        u32.SetWindowLongW(hwnd, GWL_EXSTYLE, ex_style)
        u32.SetWindowPos(
            hwnd,
            HWND_TOPMOST,
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
        )
    except Exception:
        pass


def is_foreground_fullscreen(own_hwnd: int = 0) -> bool:
    """Return True if another foreground app covers the full primary monitor."""
    if not IS_WINDOWS:
        return False
    try:
        u32 = _user32()
        fg = u32.GetForegroundWindow()
        if not fg or fg == own_hwnd:
            return False

        cls_buf = ctypes.create_unicode_buffer(128)
        u32.GetClassNameW(fg, cls_buf, 128)
        if cls_buf.value in _IGNORED_FULLSCREEN_CLASSES:
            return False

        rect = wintypes.RECT()
        if not u32.GetWindowRect(fg, ctypes.byref(rect)):
            return False

        screen_w = u32.GetSystemMetrics(0)
        screen_h = u32.GetSystemMetrics(1)
        win_w = rect.right - rect.left
        win_h = rect.bottom - rect.top
        return rect.left <= 0 and rect.top <= 0 and win_w >= screen_w and win_h >= screen_h
    except Exception:
        return False


def set_stay_awake(enabled: bool) -> bool:
    """Prevent Windows display/system sleep using SetThreadExecutionState."""
    if not IS_WINDOWS:
        return enabled
    try:
        flags = ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED if enabled else ES_CONTINUOUS
        _kernel32().SetThreadExecutionState(flags)
        return enabled
    except Exception:
        return False


def send_media_key(action: str) -> bool:
    """Send a hardware media key event (play_pause, next, prev)."""
    vk_map = {
        "play_pause": VK_MEDIA_PLAY_PAUSE,
        "next": VK_MEDIA_NEXT_TRACK,
        "prev": VK_MEDIA_PREV_TRACK,
    }
    vk = vk_map.get(action)
    if not vk or not IS_WINDOWS:
        return False
    try:
        u32 = _user32()
        u32.keybd_event(vk, 0, 0, 0)
        u32.keybd_event(vk, 0, KEYEVENTF_KEYUP, 0)
        return True
    except Exception:
        return False


def get_brightness() -> int:
    """Read current laptop display brightness (0-100), or -1 if unsupported."""
    if not IS_WINDOWS:
        return -1
    try:
        out = subprocess.check_output(
            [
                "powershell",
                "-NoProfile",
                "-WindowStyle",
                "Hidden",
                "-Command",
                "(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness).CurrentBrightness",
            ],
            stderr=subprocess.DEVNULL,
            timeout=3,
            text=True,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        ).strip()
        return max(0, min(100, int(out.splitlines()[0])))
    except Exception:
        return -1


def set_brightness(level: int) -> bool:
    """Set laptop display brightness (0-100) via WMI."""
    if not IS_WINDOWS:
        return False
    val = max(5, min(100, int(level)))
    try:
        subprocess.run(
            [
                "powershell",
                "-NoProfile",
                "-WindowStyle",
                "Hidden",
                "-Command",
                f"(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightnessMethods).WmiSetBrightness(1, {val})",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        return True
    except Exception:
        return False


def power_action(action: str) -> bool:
    """Run a Windows power action: lock, sleep, restart, shutdown."""
    if not IS_WINDOWS:
        return False
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    try:
        if action == "lock":
            _user32().LockWorkStation()
            return True
        if action == "sleep":
            ctypes.windll.powrprof.SetSuspendState(0, 1, 0)
            return True
        if action == "restart":
            subprocess.Popen(["shutdown", "/r", "/t", "0"], creationflags=flags)
            return True
        if action == "shutdown":
            subprocess.Popen(["shutdown", "/s", "/t", "0"], creationflags=flags)
            return True
    except Exception:
        pass
    return False


def get_autostart() -> bool:
    """Check if JimmyNotch is registered in HKCU Run key."""
    if not IS_WINDOWS:
        return False
    try:
        import winreg

        with winreg.OpenKey(
            winreg.HKEY_CURRENT_USER,
            r"Software\Microsoft\Windows\CurrentVersion\Run",
            0,
            winreg.KEY_READ,
        ) as key:
            val, _ = winreg.QueryValueEx(key, "JimmyNotch")
            return bool(val)
    except Exception:
        return False


def set_autostart(enabled: bool, command: str) -> bool:
    """Enable or disable JimmyNotch Windows startup entry."""
    if not IS_WINDOWS:
        return False
    try:
        import winreg

        with winreg.OpenKey(
            winreg.HKEY_CURRENT_USER,
            r"Software\Microsoft\Windows\CurrentVersion\Run",
            0,
            winreg.KEY_SET_VALUE,
        ) as key:
            if enabled:
                winreg.SetValueEx(key, "JimmyNotch", 0, winreg.REG_SZ, command)
            else:
                try:
                    winreg.DeleteValue(key, "JimmyNotch")
                except FileNotFoundError:
                    pass
        return True
    except Exception:
        return False
