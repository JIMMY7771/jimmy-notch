"""Windows System Media Transport Controls (SMTC) via winrt + media key fallback.

Works with Spotify, Chrome, Edge, YouTube, Apple Music, VLC, and any app
that registers with the Windows 11 media overlay.
"""
from __future__ import annotations

import asyncio
import sys
from typing import Any

from .win_native import send_media_key

IS_WINDOWS = sys.platform == "win32"


async def _query_smtc_async() -> dict[str, Any]:
    from winrt.windows.media.control import (
        GlobalSystemMediaTransportControlsSessionManager as MediaManager,
        GlobalSystemMediaTransportControlsSessionPlaybackStatus as PlaybackStatus,
    )

    mgr = await MediaManager.request_async()
    session = mgr.get_current_session()
    if session is None:
        return {"hasMedia": False, "playing": False, "title": "", "artist": "", "app": ""}

    info = await session.try_get_media_properties_async()
    pb = session.get_playback_info()
    playing = pb.playback_status == PlaybackStatus.PLAYING if pb else False
    app_id = (session.source_app_user_model_id or "").split("!")[0].replace(".exe", "")

    return {
        "hasMedia": bool(info and info.title),
        "playing": bool(playing),
        "title": (info.title or "").strip() if info else "",
        "artist": (info.artist or "").strip() if info else "",
        "album": (info.album_title or "").strip() if info else "",
        "app": app_id,
    }


async def _control_smtc_async(action: str) -> bool:
    from winrt.windows.media.control import (
        GlobalSystemMediaTransportControlsSessionManager as MediaManager,
    )

    mgr = await MediaManager.request_async()
    session = mgr.get_current_session()
    if session is None:
        return False
    if action == "play_pause":
        return bool(await session.try_toggle_play_pause_async())
    if action == "next":
        return bool(await session.try_skip_next_async())
    if action == "prev":
        return bool(await session.try_skip_previous_async())
    return False


def get_media_state() -> dict[str, Any]:
    """Return current media playback state safely from any thread."""
    empty = {"hasMedia": False, "playing": False, "title": "", "artist": "", "album": "", "app": ""}
    if not IS_WINDOWS:
        return empty
    try:
        return asyncio.run(_query_smtc_async())
    except Exception:
        return empty


def media_control(action: str) -> bool:
    """Trigger play_pause / next / prev via SMTC with Win32 media key fallback."""
    if not IS_WINDOWS:
        return False
    try:
        if asyncio.run(_control_smtc_async(action)):
            return True
    except Exception:
        pass
    return send_media_key(action)
