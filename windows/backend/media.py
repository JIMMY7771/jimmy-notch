"""Windows System Media Transport Controls (SMTC) via winrt + YouTube/iTunes cover & duration resolver.

Works with YouTube, YouTube Music, Spotify, Edge, Chrome, Brave, Apple Music, VLC, and any app
that registers with the Windows 11 media overlay.
"""
from __future__ import annotations

import asyncio
import colorsys
import datetime as dt
import hashlib
import io
import json
import re
import sys
import threading
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

from .ai import get_data_dir
from .win_native import send_media_key

IS_WINDOWS = sys.platform == "win32"

_HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    ),
    "Accept-Language": "en-US,en;q=0.9",
}

_CACHE_LOCK = threading.Lock()
_TRACK_META_CACHE: dict[str, dict[str, Any]] = {}
_RESOLVING_KEYS: set[str] = set()
_POS_TRACKER: dict[str, Any] = {"key": "", "pos": 0.0, "ts": 0.0, "playing": False}


def _art_cache_dir() -> Path:
    d = get_data_dir() / "runtime" / "art_cache"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _is_live_title(title: str) -> bool:
    t = (title or "").strip()
    return bool(
        re.search(r"\bKICK\b", t, re.I)
        or re.search(r"[-–—]\s*Twitch\s*$", t, re.I)
        or re.search(r"\bLIVE\s*(?:STREAM|NOW|RADIO)\b", t, re.I)
    )


def _clean_search_query(title: str, artist: str) -> str:
    t = re.sub(r"^\(\d+\)\s*", "", (title or "").strip())
    t = re.sub(r"\s*[-–—|]\s*YouTube(?:\s+Music)?\s*$", "", t, flags=re.I).strip()
    a = re.sub(r"\s*-\s*Topic\s*$", "", (artist or "").strip(), flags=re.I).strip()
    if a and a.lower() not in t.lower():
        return f"{a} {t}".strip()
    return t


def _parse_hms(text: str) -> float:
    parts = [int(p) for p in text.strip().split(":") if p.isdigit()]
    if len(parts) == 2:
        return float(parts[0] * 60 + parts[1])
    if len(parts) == 3:
        return float(parts[0] * 3600 + parts[1] * 60 + parts[2])
    return 0.0


def extract_cover_accent_hex(img_path_or_uri: str | Path, fallback: str = "#bd95ff") -> str:
    """Extract bright OLED-ready dominant accent hex using Linux HLS boost."""
    try:
        from PIL import Image

        if isinstance(img_path_or_uri, Path):
            p = img_path_or_uri
        else:
            s = str(img_path_or_uri or "").strip()
            if s.startswith("file:///") and len(s) > 10 and s[9] == ":":
                p = Path(urllib.parse.unquote(s[8:]))
            elif s.startswith("file://"):
                p = Path(urllib.parse.unquote(s[7:]))
            else:
                p = Path(s)
        img = Image.open(p).convert("RGB").resize((24, 24))
        pixels = img.get_flattened_data() if hasattr(img, "get_flattened_data") else img.getdata()
        best_score = -1.0
        best_rgb = None
        r_sum = g_sum = b_sum = cnt = 0
        for r_c, g_c, b_c in pixels:
            h, l, s_v = colorsys.rgb_to_hls(r_c / 255.0, g_c / 255.0, b_c / 255.0)
            if 0.14 < l < 0.88:
                r_sum += r_c
                g_sum += g_c
                b_sum += b_c
                cnt += 1
            if l < 0.14 or l > 0.88 or s_v < 0.12:
                continue
            score = s_v * (1.0 - abs(l - 0.52))
            if score > best_score:
                best_score = score
                best_rgb = (r_c, g_c, b_c)
        if best_rgb is None:
            if cnt > 0:
                best_rgb = (r_sum // cnt, g_sum // cnt, b_sum // cnt)
            else:
                return fallback
        h, l, s_v = colorsys.rgb_to_hls(best_rgb[0] / 255.0, best_rgb[1] / 255.0, best_rgb[2] / 255.0)
        l = max(0.58, min(0.74, l))
        if s_v >= 0.12:
            s_v = max(0.48, min(0.88, s_v))
        nr, ng, nb = colorsys.hls_to_rgb(h, l, s_v)
        return f"#{int(nr * 255):02x}{int(ng * 255):02x}{int(nb * 255):02x}"
    except Exception:
        return fallback


def _save_cover_bytes(raw: bytes, dest: Path, crop_yt_bars: bool = False) -> str:
    if not raw or len(raw) < 200:
        return ""
    try:
        from PIL import Image

        img = Image.open(io.BytesIO(raw)).convert("RGB")
        w, h = img.size
        # Standard 480x360 YouTube hqdefault has 45px top/bottom black bars; center-crop square for crisp cover art
        if crop_yt_bars and w > h:
            side = int(h * 0.75) if (w == 480 and h == 360) else h
            left = max(0, (w - side) // 2)
            top = max(0, (h - side) // 2)
            img = img.crop((left, top, left + side, top + side))
        img.thumbnail((360, 360))
        tmp = dest.with_suffix(".tmp.jpg")
        img.save(tmp, "JPEG", quality=91)
        tmp.replace(dest)
        return dest.resolve().as_uri()
    except Exception:
        return ""


def resolve_web_cover_and_duration(title: str, artist: str = "", media_url: str = "") -> dict[str, Any]:
    """Fetch local file:/// cover art + track duration from YouTube or iTunes (cached on disk)."""
    cache_dir = _art_cache_dir()
    key_hash = hashlib.sha1(f"{title}|{artist}|{media_url}".encode("utf-8")).hexdigest()[:14]
    out_jpg = cache_dir / f"web_{key_hash}.jpg"
    meta_json = cache_dir / f"web_{key_hash}.json"

    if out_jpg.exists() and out_jpg.stat().st_size > 400 and meta_json.exists():
        try:
            saved = json.loads(meta_json.read_text(encoding="utf-8"))
            saved["artUrl"] = out_jpg.resolve().as_uri()
            return saved
        except Exception:
            pass

    q = _clean_search_query(title, artist)
    art_uri = ""
    duration = 0.0
    resolved_artist = re.sub(r"\s*-\s*Topic\s*$", "", (artist or "").strip(), flags=re.I)

    # 1) Direct YouTube video ID from URL or YouTube search (works for every YT clip, remix, & YT Music track)
    vid = ""
    m_url = re.search(r"(?:[?&]v=|youtu\.be/|/shorts/)([\w-]{11})", media_url or "")
    if m_url:
        vid = m_url.group(1)
    if (not vid or duration <= 0) and q:
        try:
            s_url = "https://www.youtube.com/results?search_query=" + urllib.parse.quote(q)
            req = urllib.request.Request(s_url, headers=_HEADERS)
            with urllib.request.urlopen(req, timeout=4.5) as resp:
                html = resp.read(650_000).decode("utf-8", errors="ignore")
            m_vid = re.search(r'"videoRenderer":\{"videoId":"([\w-]{11})"(.*?)(?="videoRenderer":|$)', html)
            if m_vid:
                if not vid:
                    vid = m_vid.group(1)
                seg = m_vid.group(2)[:4500]
                m_len = re.search(r'"lengthText":\{[^{}]*"simpleText":"(\d+(?::\d+)+)"', seg)
                if m_len:
                    duration = _parse_hms(m_len.group(1))
            elif not vid:
                m_any = re.search(r'"videoId":"([\w-]{11})"', html)
                if m_any:
                    vid = m_any.group(1)
        except Exception:
            pass

    # 2) Prefer high-res square iTunes album art when exact song exists, else crisp YouTube cover
    if q:
        try:
            it_url = f"https://itunes.apple.com/search?term={urllib.parse.quote(q)}&entity=song&limit=3"
            with urllib.request.urlopen(it_url, timeout=4.0) as resp:
                it_data = json.loads(resp.read().decode("utf-8"))
            t_low = re.sub(r"[^a-z0-9]+", " ", (title or "").lower()).strip()
            for item in it_data.get("results") or []:
                tr_name = str(item.get("trackName") or "")
                tr_low = re.sub(r"[^a-z0-9]+", " ", tr_name.lower()).strip()
                if tr_low and (tr_low in t_low or t_low in tr_low):
                    img_u = str(item.get("artworkUrl100") or "").replace("100x100bb", "600x600bb")
                    if img_u:
                        req = urllib.request.Request(img_u, headers=_HEADERS)
                        with urllib.request.urlopen(req, timeout=4.0) as r_img:
                            art_uri = _save_cover_bytes(r_img.read(2_500_000), out_jpg, crop_yt_bars=False)
                    if duration <= 0 and item.get("trackTimeMillis"):
                        duration = round(float(item["trackTimeMillis"]) / 1000.0, 1)
                    if not resolved_artist and item.get("artistName"):
                        resolved_artist = str(item["artistName"])
                    if art_uri:
                        break
        except Exception:
            pass

    if not art_uri and vid:
        for variant, crop_bars in (("maxresdefault.jpg", True), ("hqdefault.jpg", True)):
            try:
                yt_img = f"https://i.ytimg.com/vi/{vid}/{variant}"
                req = urllib.request.Request(yt_img, headers=_HEADERS)
                with urllib.request.urlopen(req, timeout=4.0) as r_img:
                    art_uri = _save_cover_bytes(r_img.read(2_500_000), out_jpg, crop_yt_bars=crop_bars)
                if art_uri:
                    break
            except Exception:
                continue

    res = {
        "ok": bool(art_uri or duration > 0),
        "artUrl": art_uri,
        "duration": duration if not _is_live_title(title) else 0.0,
        "artist": resolved_artist,
        "title": title,
    }
    if art_uri:
        try:
            meta_json.write_text(json.dumps(res), encoding="utf-8")
        except Exception:
            pass
    return res


def _kick_background_resolve(track_key: str, title: str, artist: str) -> None:
    with _CACHE_LOCK:
        if track_key in _RESOLVING_KEYS:
            return
        _RESOLVING_KEYS.add(track_key)

    def worker():
        try:
            resolved = resolve_web_cover_and_duration(title, artist)
            with _CACHE_LOCK:
                cur = _TRACK_META_CACHE.setdefault(track_key, {})
                if resolved.get("artUrl") and not cur.get("smtcArt"):
                    cur["artUrl"] = resolved["artUrl"]
                if resolved.get("duration", 0) > 0 and cur.get("duration", 0) <= 0:
                    cur["duration"] = float(resolved["duration"])
                if resolved.get("artist") and not cur.get("artist"):
                    cur["artist"] = resolved["artist"]
        finally:
            with _CACHE_LOCK:
                _RESOLVING_KEYS.discard(track_key)

    threading.Thread(target=worker, daemon=True).start()


async def _read_smtc_thumbnail_uri(thumbnail_ref, track_key: str) -> str:
    if thumbnail_ref is None:
        return ""
    h = hashlib.sha1(track_key.encode("utf-8")).hexdigest()[:14]
    dest = _art_cache_dir() / f"smtc_{h}.jpg"
    if dest.exists() and dest.stat().st_size > 400:
        return dest.resolve().as_uri()
    try:
        from winrt.windows.storage.streams import DataReader

        stream = await thumbnail_ref.open_read_async()
        size = int(stream.size)
        if size <= 128 or size > 8_000_000:
            return ""
        reader = DataReader(stream)
        await reader.load_async(size)
        raw = b""
        try:
            buf = bytearray(size)
            reader.read_bytes(buf)
            raw = bytes(buf)
        except Exception:
            ibuf = reader.read_buffer(size)
            raw = bytes(ibuf)
        return _save_cover_bytes(raw, dest, crop_yt_bars=False)
    except Exception:
        return ""


def _update_estimated_position(track_key: str, playing: bool, smtc_pos: float, length: float) -> float:
    now = time.time()
    with _CACHE_LOCK:
        if _POS_TRACKER["key"] != track_key:
            _POS_TRACKER.update({"key": track_key, "pos": max(0.0, smtc_pos), "ts": now, "playing": playing})
            return max(0.0, smtc_pos)

        est = float(_POS_TRACKER["pos"])
        if _POS_TRACKER["playing"]:
            est += max(0.0, now - float(_POS_TRACKER["ts"]))

        # If SMTC gave a real non-zero position jump (seek or fresh report), sync to it
        if smtc_pos > 0.5 and abs(smtc_pos - est) > 2.2:
            est = smtc_pos

        if length > 0:
            if est > length:
                # Track looped / restarted
                est = smtc_pos if 0 < smtc_pos <= length else min(est, length)
            est = max(0.0, min(length, est))
        else:
            est = max(0.0, est)

        _POS_TRACKER.update({"pos": est, "ts": now, "playing": playing})
        return round(est, 2)


async def _query_smtc_async() -> dict[str, Any]:
    from winrt.windows.media.control import (
        GlobalSystemMediaTransportControlsSessionManager as MediaManager,
        GlobalSystemMediaTransportControlsSessionPlaybackStatus as PlaybackStatus,
    )

    mgr = await MediaManager.request_async()
    session = mgr.get_current_session()
    if session is None:
        return {
            "hasMedia": False,
            "playing": False,
            "title": "",
            "artist": "",
            "album": "",
            "app": "",
            "artUrl": "",
            "length": 0.0,
            "position": 0.0,
            "canSeek": False,
        }

    info = await session.try_get_media_properties_async()
    pb = session.get_playback_info()
    playing = bool(pb and pb.playback_status == PlaybackStatus.PLAYING)
    app_id = (session.source_app_user_model_id or "").split("!")[0].replace(".exe", "")

    title = (info.title or "").strip() if info else ""
    artist = (info.artist or "").strip() if info else ""
    album = (info.album_title or "").strip() if info else ""
    has_media = bool(title)
    if not has_media:
        return {
            "hasMedia": False,
            "playing": False,
            "title": "",
            "artist": "",
            "album": "",
            "app": app_id,
            "artUrl": "",
            "length": 0.0,
            "position": 0.0,
            "canSeek": False,
        }

    # 1) Read SMTC timeline (duration + position + live offset since last_updated_time)
    smtc_len = 0.0
    smtc_pos = 0.0
    can_seek = False
    try:
        tl = session.get_timeline_properties()
        if tl is not None:
            if getattr(tl, "end_time", None) is not None:
                smtc_len = max(0.0, float(tl.end_time.total_seconds()))
            if getattr(tl, "position", None) is not None:
                smtc_pos = max(0.0, float(tl.position.total_seconds()))
            lu = getattr(tl, "last_updated_time", None)
            if playing and smtc_pos > 0 and lu is not None and getattr(lu, "year", 1970) > 1971:
                now_utc = dt.datetime.now(dt.timezone.utc)
                lu_utc = lu if lu.tzinfo else lu.replace(tzinfo=dt.timezone.utc)
                delta = (now_utc - lu_utc).total_seconds()
                if 0.0 < delta < 3600.0:
                    smtc_pos += delta
        if pb and getattr(pb, "controls", None):
            can_seek = bool(getattr(pb.controls, "is_playback_position_enabled", False))
    except Exception:
        pass

    track_key = f"{title}|{artist}"
    with _CACHE_LOCK:
        cached = dict(_TRACK_META_CACHE.get(track_key) or {})

    # 2) Extract direct SMTC thumbnail stream once per track
    art_url = str(cached.get("artUrl") or "")
    if not art_url and info is not None and getattr(info, "thumbnail", None) is not None:
        smtc_uri = await _read_smtc_thumbnail_uri(info.thumbnail, track_key)
        if smtc_uri:
            art_url = smtc_uri
            with _CACHE_LOCK:
                c = _TRACK_META_CACHE.setdefault(track_key, {})
                c["artUrl"] = smtc_uri
                c["smtcArt"] = True

    # 3) If cover art OR duration is missing (common on browser YouTube tabs), resolve in background
    final_len = smtc_len if smtc_len > 1.0 else float(cached.get("duration") or 0.0)
    if (not art_url or (final_len <= 0.0 and not _is_live_title(title))):
        _kick_background_resolve(track_key, title, artist)

    if _is_live_title(title):
        final_len = 0.0

    final_pos = _update_estimated_position(track_key, playing, smtc_pos, final_len)
    if not artist and cached.get("artist"):
        artist = str(cached["artist"])

    art_color = str(cached.get("artColor") or "")
    if art_url and not art_color:
        art_color = extract_cover_accent_hex(art_url)
        with _CACHE_LOCK:
            _TRACK_META_CACHE.setdefault(track_key, {})["artColor"] = art_color

    return {
        "hasMedia": True,
        "playing": playing,
        "title": title,
        "artist": artist,
        "album": album,
        "app": app_id,
        "artUrl": art_url,
        "artColor": art_color,
        "length": round(final_len, 2),
        "position": final_pos,
        "canSeek": bool(can_seek and smtc_len > 1.0),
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


async def _seek_smtc_async(pos_sec: float) -> bool:
    from winrt.windows.media.control import (
        GlobalSystemMediaTransportControlsSessionManager as MediaManager,
    )

    mgr = await MediaManager.request_async()
    session = mgr.get_current_session()
    if session is None:
        return False
    ticks = max(0, int(round(pos_sec * 10_000_000)))
    ok = bool(await session.try_change_playback_position_async(ticks))
    if ok:
        with _CACHE_LOCK:
            _POS_TRACKER["pos"] = max(0.0, pos_sec)
            _POS_TRACKER["ts"] = time.time()
    return ok


def get_media_state() -> dict[str, Any]:
    """Return current media playback state safely from any thread."""
    empty = {
        "hasMedia": False,
        "playing": False,
        "title": "",
        "artist": "",
        "album": "",
        "app": "",
        "artUrl": "",
        "length": 0.0,
        "position": 0.0,
        "canSeek": False,
    }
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


def media_seek(pos_sec: float) -> bool:
    """Seek current SMTC session to pos_sec seconds."""
    if not IS_WINDOWS:
        return False
    try:
        return asyncio.run(_seek_smtc_async(pos_sec))
    except Exception:
        return False
