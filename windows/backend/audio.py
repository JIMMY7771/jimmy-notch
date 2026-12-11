"""Windows Core Audio master volume & mute control via pycaw.

Handles COM initialization per-thread so background workers never raise
CO_E_NOTINITIALIZED on Windows.
"""
from __future__ import annotations

import sys
from contextlib import contextmanager

IS_WINDOWS = sys.platform == "win32"


@contextmanager
def _endpoint_volume():
    import comtypes
    from ctypes import POINTER, cast
    from pycaw.pycaw import AudioUtilities, IAudioEndpointVolume

    comtypes.CoInitialize()
    try:
        devices = AudioUtilities.GetSpeakers()
        interface = devices.Activate(IAudioEndpointVolume._iid_, comtypes.CLSCTX_ALL, None)
        yield cast(interface, POINTER(IAudioEndpointVolume))
    finally:
        comtypes.CoUninitialize()


def get_volume_state() -> dict:
    """Return master volume (0-100) and mute flag."""
    if not IS_WINDOWS:
        return {"volume": 50, "muted": False, "available": False}
    try:
        with _endpoint_volume() as vol:
            pct = int(round(vol.GetMasterVolumeLevelScalar() * 100))
            muted = bool(vol.GetMute())
            return {"volume": max(0, min(100, pct)), "muted": muted, "available": True}
    except Exception:
        return {"volume": 50, "muted": False, "available": False}


def set_volume(pct: int) -> dict:
    """Set master volume (0-100) and unmute if increasing above 0."""
    clamped = max(0, min(100, int(pct)))
    if not IS_WINDOWS:
        return {"volume": clamped, "muted": False, "available": False}
    try:
        with _endpoint_volume() as vol:
            vol.SetMasterVolumeLevelScalar(clamped / 100.0, None)
            if clamped > 0 and vol.GetMute():
                vol.SetMute(0, None)
            return {"volume": clamped, "muted": bool(vol.GetMute()), "available": True}
    except Exception:
        return {"volume": clamped, "muted": False, "available": False}


def toggle_mute() -> dict:
    """Toggle system mute state."""
    if not IS_WINDOWS:
        return {"volume": 50, "muted": False, "available": False}
    try:
        with _endpoint_volume() as vol:
            new_mute = 0 if vol.GetMute() else 1
            vol.SetMute(new_mute, None)
            pct = int(round(vol.GetMasterVolumeLevelScalar() * 100))
            return {"volume": max(0, min(100, pct)), "muted": bool(new_mute), "available": True}
    except Exception:
        return {"volume": 50, "muted": False, "available": False}
