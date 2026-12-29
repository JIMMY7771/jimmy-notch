#!/usr/bin/env python3
"""Spotify CDP + playerctl control and LRCLIB synced lyrics."""
from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import socket
import struct
import subprocess
import sys
import time
import urllib.parse
import urllib.request

from .config import LYRICS_DIR, emit


def parse_lrc(lrc_text: str) -> list[dict]:
    lines = []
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


def cmd_lyrics(args):
    title = (args.title or "").strip()
    artist = (args.artist or "").strip()
    album = (args.album or "").strip()
    dur = int(args.duration or 0)
    if not title:
        emit({"found": False, "lines": []})
        return

    LYRICS_DIR.mkdir(parents=True, exist_ok=True)
    key = hashlib.sha1(f"{artist}\0{title}\0{album}".encode("utf-8")).hexdigest()[:16]
    cache_file = LYRICS_DIR / f"{key}.json"
    if cache_file.exists():
        try:
            sys.stdout.write(cache_file.read_text())
            return
        except Exception:
            pass

    headers = {"User-Agent": "JimmyNotch/2.0"}
    data = None
    try:
        params = {"track_name": title, "artist_name": artist}
        if album:
            params["album_name"] = album
        if dur > 0:
            params["duration"] = str(dur)
        url = "https://lrclib.net/api/get?" + urllib.parse.urlencode(params)
        req = urllib.request.Request(url, headers=headers)
        with urllib.request.urlopen(req, timeout=8) as resp:
            data = json.loads(resp.read().decode("utf-8"))
    except Exception:
        data = None

    if not data or (not data.get("syncedLyrics") and not data.get("plainLyrics")):
        try:
            q = f"{artist} {title}".strip()
            url = "https://lrclib.net/api/search?" + urllib.parse.urlencode({"q": q})
            req = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(req, timeout=8) as resp:
                results = json.loads(resp.read().decode("utf-8"))
            if isinstance(results, list) and results:
                synced_hit = next((r for r in results if r.get("syncedLyrics")), None)
                data = synced_hit or results[0]
        except Exception:
            data = None

    result = {"found": False, "synced": False, "lines": []}
    if isinstance(data, dict):
        synced_raw = data.get("syncedLyrics") or ""
        plain_raw = data.get("plainLyrics") or ""
        if synced_raw:
            parsed = parse_lrc(synced_raw)
            if parsed:
                result = {"found": True, "synced": True, "lines": parsed}
        if not result["found"] and plain_raw:
            plain_lines = [{"t": -1, "text": ln.strip()} for ln in plain_raw.splitlines() if ln.strip()]
            result = {"found": bool(plain_lines), "synced": False, "lines": plain_lines}

    out = json.dumps(result, ensure_ascii=False)
    try:
        cache_file.write_text(out)
    except Exception:
        pass
    sys.stdout.write(out + "\n")


def _spotify_running() -> bool:
    return subprocess.run(["pgrep", "-x", "spotify"], capture_output=True).returncode == 0


def _sp_playerctl(*args: str) -> None:
    # playerctl can hang for seconds while Spotify registers on cold start.
    try:
        subprocess.run(["playerctl", "-p", "spotify", *args], capture_output=True, timeout=5)
    except (subprocess.TimeoutExpired, FileNotFoundError):
        pass


def _hide_spotify_windows() -> int:
    moved = 0
    try:
        out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=1.5).stdout
        for c in json.loads(out or "[]"):
            cls = str(c.get("class") or "").lower()
            ws = str((c.get("workspace") or {}).get("name") or "")
            addr = c.get("address")
            if cls == "spotify" and addr and not ws.startswith("special:"):
                subprocess.run(
                    ["hyprctl", "dispatch", "movetoworkspacesilent", f"special:music,address:{addr}"],
                    capture_output=True,
                    timeout=1.5,
                )
                moved += 1
    except Exception:
        pass
    return moved


class _SpotifyCDP:
    def __init__(self, timeout: float = 12.0):
        pages = json.loads(urllib.request.urlopen("http://127.0.0.1:9229/json", timeout=2.0).read())
        ws_url = next((p["webSocketDebuggerUrl"] for p in pages if "xpui.app.spotify.com" in p.get("url", "")), "")
        if not ws_url:
            raise RuntimeError("No Spotify xpui page")
        host_port, path = ws_url[5:].split("/", 1)
        host, port = host_port.split(":")
        self._sock = socket.create_connection((host, int(port)), timeout=timeout)
        self._id = 0
        key = base64.b64encode(os.urandom(16)).decode()
        self._sock.sendall(
            f"GET /{path} HTTP/1.1\r\nHost: {host_port}\r\nUpgrade: websocket\r\n"
            f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n".encode()
        )
        resp = b""
        while b"\r\n\r\n" not in resp:
            resp += self._sock.recv(4096)

    def _recv_exact(self, k: int) -> bytes:
        buf = b""
        while len(buf) < k:
            chunk = self._sock.recv(k - len(buf))
            if not chunk:
                raise EOFError()
            buf += chunk
        return buf

    def call(self, method: str, params: dict):
        self._id += 1
        cid = self._id
        payload = json.dumps({"id": cid, "method": method, "params": params}).encode("utf-8")
        mask = os.urandom(4)
        hdr = bytearray([0x81])
        n = len(payload)
        if n < 126:
            hdr.append(0x80 | n)
        elif n < 65536:
            hdr.append(0x80 | 126)
            hdr.extend(struct.pack("!H", n))
        else:
            hdr.append(0x80 | 127)
            hdr.extend(struct.pack("!Q", n))
        hdr.extend(mask)
        self._sock.sendall(bytes(hdr) + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))
        while True:
            _, b2 = self._recv_exact(2)
            ln = b2 & 0x7F
            if ln == 126:
                ln = struct.unpack("!H", self._recv_exact(2))[0]
            elif ln == 127:
                ln = struct.unpack("!Q", self._recv_exact(8))[0]
            msg = json.loads(self._recv_exact(ln).decode("utf-8", "ignore"))
            if msg.get("id") == cid:
                return msg

    def eval(self, js_expr: str):
        r = self.call("Runtime.evaluate", {"expression": js_expr, "awaitPromise": True, "returnByValue": True})
        return r.get("result", {}).get("result", {}).get("value")

    def close(self):
        try:
            self._sock.close()
        except Exception:
            pass


def _spotify_cdp_eval(js_expr: str):
    try:
        cdp = _SpotifyCDP()
        try:
            return cdp.eval(js_expr)
        finally:
            cdp.close()
    except Exception:
        return None


def _hide_spotify_later(duration: float = 6.0) -> None:
    import threading
    def _watch():
        steps = max(1, int(duration / 0.4))
        for _ in range(steps):
            _hide_spotify_windows()
            time.sleep(0.4)
    threading.Thread(target=_watch, daemon=True).start()


def _ensure_spotify_launched(uri: str = "") -> bool:
    if _spotify_running():
        return True
    from pathlib import Path
    cache_dir = Path.home() / ".cache" / "spotify"
    for lock_name in ("SingletonLock", "SingletonCookie", "SingletonSocket"):
        p = cache_dir / lock_name
        if p.is_symlink() or p.exists():
            try:
                p.unlink()
            except OSError:
                pass
    cmd_str = "/usr/bin/spotify --remote-debugging-port=9229" + (f" --uri={uri}" if uri else "")
    r = subprocess.run(
        ["hyprctl", "dispatch", "exec", f"[workspace special:music silent] {cmd_str}"],
        capture_output=True,
        timeout=2,
    )
    if r.returncode != 0:
        argv = ["/usr/bin/spotify", "--remote-debugging-port=9229"] + ([f"--uri={uri}"] if uri else [])
        subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    _hide_spotify_later(6.0)
    for _ in range(28):
        _hide_spotify_windows()
        res = subprocess.run(["playerctl", "-p", "spotify", "status"], capture_output=True, text=True)
        if res.returncode == 0:
            for _ in range(16):
                try:
                    raw = urllib.request.urlopen("http://127.0.0.1:9229/json", timeout=0.8).read()
                    if b"xpui.app.spotify.com" in raw:
                        ready = _spotify_cdp_eval("document.readyState === 'complete' && !!document.querySelector('input[data-testid=\"search-input\"], input[type=\"search\"]')")
                        if ready is True:
                            break
                except Exception:
                    pass
                time.sleep(0.25)
            _hide_spotify_windows()
            return True
        time.sleep(0.35)
    _hide_spotify_windows()
    return _spotify_running()


def _spotify_search_cdp(query: str) -> list[dict]:
    q = query.strip()
    if not q:
        return []
    try:
        cdp = _SpotifyCDP()
    except Exception:
        return []
    try:
        prep = cdp.eval(
            """
            (() => {
                const clr = document.querySelector('button[aria-label="Clear search field"]');
                if (clr) clr.click();
                const inp = document.querySelector('input[data-testid="search-input"], input[type="search"]');
                if (!inp) return null;
                inp.focus();
                inp.select();
                return document.querySelector('a[href*="/track/"]')?.getAttribute('href') || '';
            })()
            """
        )
        if prep is None:
            return []
        if cdp.eval("document.querySelector('input[data-testid=\"search-input\"]')?.value || ''"):
            cdp.call("Input.dispatchKeyEvent", {"type": "keyDown", "windowsVirtualKeyCode": 8, "key": "Backspace"})
            cdp.call("Input.dispatchKeyEvent", {"type": "keyUp", "windowsVirtualKeyCode": 8, "key": "Backspace"})
        cdp.call("Input.insertText", {"text": q})
        time.sleep(0.35)
        for i in range(18):
            cur = cdp.eval("document.querySelector('a[href*=\"/track/\"]')?.getAttribute('href') || ''")
            if i >= 2 and cur and cur != prep:
                break
            time.sleep(0.15)
        time.sleep(0.15)
        items = cdp.eval(
            """
            (() => {
                const items = [];
                const seen = new Set();
                for (const a of document.querySelectorAll('a[href*="/track/"]')) {
                    const m = (a.getAttribute('href') || '').match(/\\/track\\/([A-Za-z0-9]+)/);
                    if (!m || seen.has(m[1])) continue;
                    seen.add(m[1]);
                    const row = a.closest('[role="row"]') || a.closest('[data-testid="top-result-card"]') || a.closest('[data-testid="herocard-click-handler"]') || a.closest('li');
                    const artists = row ? [...row.querySelectorAll('a[href*="/artist/"]')].map(x => x.textContent.trim()).filter(Boolean) : [];
                    const img = row ? (row.querySelector('img[src*="ab67616d"]') || row.querySelector('img')) : null;
                    const art = (img?.src || '').replace('ab67616d000011eb', 'ab67616d00001e02');
                    items.push({
                        title: a.textContent.trim(),
                        artist: artists.join(', '),
                        uri: 'spotify:track:' + m[1],
                        art
                    });
                    if (items.length >= 6) break;
                }
                return items;
            })()
            """
        )
        return items if isinstance(items, list) else []
    except Exception:
        return []
    finally:
        cdp.close()


def _spotify_uri_from_arg(text: str) -> str:
    s = text.strip()
    if s.startswith("spotify:"):
        return s
    m = re.search(r"open\.spotify\.com/(track|album|playlist|artist|episode)/([A-Za-z0-9]+)", s)
    if m:
        return f"spotify:{m.group(1)}:{m.group(2)}"
    return "spotify:search:" + urllib.parse.quote(s)


def run_spotify_action(action: str, rest: list[str]) -> str:
    from pathlib import Path
    act = (action or "status").lower()
    arg = " ".join(rest).strip()
    was_running = _spotify_running()

    if act in ("launch", "open", "start"):
        ok = _ensure_spotify_launched()
        if ok and not was_running:
            time.sleep(0.35)
            _sp_playerctl("play")
        return "Spotify running in background" if ok else "Failed to launch Spotify"

    if act == "hide":
        n = _hide_spotify_windows()
        return f"Hidden {n} Spotify window(s)"

    if act == "toggle-window":
        if not was_running:
            _ensure_spotify_launched()
            return "Spotify running in background"
        if _hide_spotify_windows() > 0:
            return "Spotify tucked in background"
        subprocess.run(["hyprctl", "dispatch", "togglespecialworkspace", "music"], capture_output=True, timeout=2)
        return "Toggled Spotify window"

    if act == "online":
        prefs = Path.home() / ".config" / "spotify" / "prefs"
        if prefs.exists():
            txt = prefs.read_text(encoding="utf-8", errors="ignore")
            new_txt = re.sub(r"app\.force-offline-mode\s*=\s*true", "app.force-offline-mode=false", txt)
            if new_txt != txt:
                prefs.write_text(new_txt, encoding="utf-8")
            if _spotify_running():
                subprocess.run(["pkill", "-x", "spotify"], capture_output=True)
                time.sleep(0.8)
            _ensure_spotify_launched()
            return "Spotify switched to online mode"
        return "Spotify prefs not found"

    if act == "status":
        if not _spotify_running():
            return "Spotify is closed"
        p = subprocess.run(
            ["playerctl", "-p", "spotify", "metadata", "--format", "{{status}}: {{artist}} - {{title}}"],
            capture_output=True,
            text=True,
            timeout=2,
        )
        return p.stdout.strip() or "Spotify running (no active track)"

    if not _ensure_spotify_launched():
        return "Could not launch Spotify"

    if act == "play" and arg:
        _stop_ytmusic()
        if arg.startswith("spotify:") or "open.spotify.com/" in arg:
            uri = _spotify_uri_from_arg(arg)
            subprocess.run(["playerctl", "-p", "spotify", "open", uri], capture_output=True, timeout=4)
            _hide_spotify_windows()
            return f"Playing: {arg}"
        tracks = _spotify_search_cdp(arg)
        if tracks:
            top = tracks[0]
            subprocess.run(["playerctl", "-p", "spotify", "open", top["uri"]], capture_output=True, timeout=4)
            _hide_spotify_windows()
            return f"Playing: {top['artist']} - {top['title']}".strip(" -")
        return f"No Spotify match found for: {arg}"

    if act in ("play", "pause", "next", "previous", "prev", "play-pause", "toggle"):
        cmd_map = {"prev": "previous", "toggle": "play-pause"}
        sub = "play" if (not was_running and act in ("play", "toggle", "play-pause")) else cmd_map.get(act, act)
        _sp_playerctl(sub)
        if not was_running and sub == "play":
            time.sleep(0.45)
            st = subprocess.run(["playerctl", "-p", "spotify", "status"], capture_output=True, text=True).stdout.strip()
            if st != "Playing":
                _sp_playerctl("play")
            _hide_spotify_windows()
        return f"Spotify: {sub}"

    if act == "shuffle":
        val = arg.lower() if arg else "toggle"
        val = "On" if val in ("on", "true") else ("Off" if val in ("off", "false") else "Toggle")
        subprocess.run(["playerctl", "-p", "spotify", "shuffle", val], capture_output=True, timeout=3)
        return f"Spotify shuffle: {val}"

    if act == "loop":
        val = arg.capitalize() if arg else ""
        if val not in ("None", "Track", "Playlist"):
            cur = subprocess.run(["playerctl", "-p", "spotify", "loop"], capture_output=True, text=True).stdout.strip()
            order = ["None", "Playlist", "Track"]
            val = order[(order.index(cur) + 1) % len(order)] if cur in order else "Playlist"
        subprocess.run(["playerctl", "-p", "spotify", "loop", val], capture_output=True, timeout=3)
        return f"Spotify loop: {val}"

    if act in ("vol", "volume"):
        v = arg.lower()
        if v in ("up", "+"):
            subprocess.run(["playerctl", "-p", "spotify", "volume", "0.1+"], capture_output=True, timeout=3)
        elif v in ("down", "-"):
            subprocess.run(["playerctl", "-p", "spotify", "volume", "0.1-"], capture_output=True, timeout=3)
        elif v:
            try:
                num = float(v.rstrip("%"))
                if num > 1.0:
                    num = num / 100.0
                num = max(0.0, min(1.0, num))
                subprocess.run(["playerctl", "-p", "spotify", "volume", f"{num:.2f}"], capture_output=True, timeout=3)
            except Exception:
                return f"Invalid volume: {arg}"
        cur = subprocess.run(["playerctl", "-p", "spotify", "volume"], capture_output=True, text=True).stdout.strip()
        return f"Spotify volume: {cur}"

    if act in ("liked", "likes"):
        subprocess.run(["playerctl", "-p", "spotify", "open", "spotify:collection:tracks"], capture_output=True, timeout=3)
        subprocess.run(["playerctl", "-p", "spotify", "play"], capture_output=True, timeout=3)
        _hide_spotify_windows()
        return "Playing Liked Songs in background"

    if act in ("search", "uri", "play-uri", "open-uri"):
        if not arg:
            return "Usage: spotify search <song or URL>"
        _stop_ytmusic()
        if act in ("uri", "play-uri", "open-uri") or arg.startswith("spotify:") or "open.spotify.com/" in arg:
            uri = _spotify_uri_from_arg(arg)
            r = subprocess.run(["playerctl", "-p", "spotify", "open", uri], capture_output=True, timeout=4)
            if r.returncode != 0:
                _ensure_spotify_launched(uri)
            _hide_spotify_windows()
            return f"Playing in background Spotify: {arg}"
        tracks = _spotify_search_cdp(arg)
        if tracks:
            top = tracks[0]
            subprocess.run(["playerctl", "-p", "spotify", "open", top["uri"]], capture_output=True, timeout=4)
            _hide_spotify_windows()
            return f"Playing: {top['artist']} - {top['title']}".strip(" -")
        return f"No Spotify match found for: {arg}"

    return f"Unknown spotify action: {act}"


def _stop_ytmusic() -> None:
    """Stop any background YouTube Music mpv instance launched by Jimmy."""
    from pathlib import Path
    pid_file = Path("/tmp/jimmy_ytm.pid")
    if not pid_file.exists():
        return
    try:
        pid = int(pid_file.read_text(encoding="utf-8").strip())
        cmdline = Path(f"/proc/{pid}/cmdline").read_bytes()
        if b"mpv" in cmdline:
            os.kill(pid, 15)
    except Exception:
        pass
    try:
        pid_file.unlink()
    except OSError:
        pass


def _ytm_meta_path():
    from pathlib import Path
    cdir = Path("/tmp/jimmy_art_cache")
    cdir.mkdir(parents=True, exist_ok=True)
    return cdir / "ytm_meta.json"


def _ytm_meta_save(tracks: list[dict]) -> None:
    if not tracks:
        return
    try:
        p = _ytm_meta_path()
        data = json.loads(p.read_text(encoding="utf-8")) if p.exists() else {}
        if not isinstance(data, dict):
            data = {}
        for t in tracks:
            vid = str(t.get("vid") or "").strip()
            title = str(t.get("title") or "").strip()
            artist = str(t.get("artist") or "").strip()
            art = str(t.get("art") or "").strip()
            entry = {"vid": vid, "title": title, "artist": artist, "art": art}
            if vid:
                data[f"vid:{vid}"] = entry
            if title and artist:
                data[f"ta:{title.lower()}|{artist.lower()}"] = entry
            if title:
                data[f"title:{title.lower()}"] = entry
        if len(data) > 500:
            for k in list(data.keys())[:-360]:
                data.pop(k, None)
        tmp = p.with_suffix(".tmp.json")
        tmp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        tmp.replace(p)
    except Exception:
        pass


def _ytm_meta_lookup(vid: str = "", title: str = "", artist: str = "") -> dict | None:
    try:
        p = _ytm_meta_path()
        if not p.exists():
            return None
        data = json.loads(p.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            return None
        if vid:
            return data.get(f"vid:{vid}")
        tl = (title or "").strip().lower()
        al = (artist or "").strip().lower()
        if tl and al and f"ta:{tl}|{al}" in data:
            return data[f"ta:{tl}|{al}"]
        if tl and f"title:{tl}" in data:
            hit = data[f"title:{tl}"]
            hit_a = str(hit.get("artist") or "").strip().lower()
            if not al or not hit_a or al in hit_a or hit_a in al:
                return hit
    except Exception:
        pass
    return None


def _ytm_upgrade_art(url: str) -> str:
    if not url:
        return ""
    return re.sub(r"=w\d+-h\d+[^&]*$", "=w544-h544-l90-rj", url)


def _ytm_post(endpoint: str, payload: dict, timeout: float = 6.0) -> dict:
    body = {
        "context": {
            "client": {
                "clientName": "WEB_REMIX",
                "clientVersion": "1.20241120.01.00",
                "hl": "en",
                "gl": "US",
            }
        }
    }
    body.update(payload)
    req = urllib.request.Request(
        f"https://music.youtube.com/youtubei/v1/{endpoint}?prettyPrint=false",
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
            "Origin": "https://music.youtube.com",
            "Referer": "https://music.youtube.com/",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8", errors="ignore"))


def _ytm_search_innertube(query: str, songs_only: bool = True) -> list[dict]:
    payload: dict = {"query": query}
    if songs_only:
        payload["params"] = "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"
    data = _ytm_post("search", payload, timeout=6.0)

    def _walk(obj):
        if isinstance(obj, dict):
            if "musicResponsiveListItemRenderer" in obj:
                yield obj["musicResponsiveListItemRenderer"]
            for v in obj.values():
                yield from _walk(v)
        elif isinstance(obj, list):
            for x in obj:
                yield from _walk(x)

    tracks: list[dict] = []
    seen: set[str] = set()
    for item in _walk(data):
        vid = str((item.get("playlistItemData") or {}).get("videoId") or "").strip()
        if not vid:
            m = re.search(r'"videoId"\s*:\s*"([\w-]{11})"', json.dumps(item))
            if not m:
                continue
            vid = m.group(1)
        if vid in seen:
            continue
        cols = item.get("flexColumns") or []
        title = ""
        artist = ""
        if len(cols) > 0:
            runs = cols[0].get("musicResponsiveListItemFlexColumnRenderer", {}).get("text", {}).get("runs") or []
            title = "".join(str(x.get("text") or "") for x in runs).strip()
        if len(cols) > 1:
            runs = cols[1].get("musicResponsiveListItemFlexColumnRenderer", {}).get("text", {}).get("runs") or []
            # Skip leading "Song" / "Video" type label when songs_only=False
            parts = [str(x.get("text") or "").strip() for x in runs if str(x.get("text") or "").strip() not in ("", "•", "·", "Song", "Video", "EP", "Single")]
            artist = parts[0] if parts else ""
        thumbs = item.get("thumbnail", {}).get("musicThumbnailRenderer", {}).get("thumbnail", {}).get("thumbnails") or []
        art = _ytm_upgrade_art(str(thumbs[-1].get("url") or "")) if thumbs else f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg"
        if title:
            seen.add(vid)
            tracks.append({
                "title": title,
                "artist": artist,
                "uri": f"https://music.youtube.com/watch?v={vid}",
                "vid": vid,
                "art": art,
                "source": "ytmusic",
            })
        if len(tracks) >= 8:
            break
    return tracks


def _ytm_radio_queue(vid: str) -> list[dict]:
    try:
        data = _ytm_post("next", {"videoId": vid, "playlistId": f"RDAMVM{vid}", "isAudioOnly": True}, timeout=4.5)
    except Exception:
        return []

    def _walk(obj):
        if isinstance(obj, dict):
            if "playlistPanelVideoRenderer" in obj:
                yield obj["playlistPanelVideoRenderer"]
            for v in obj.values():
                yield from _walk(v)
        elif isinstance(obj, list):
            for x in obj:
                yield from _walk(x)

    out: list[dict] = []
    seen: set[str] = set()
    for item in _walk(data):
        v = str(item.get("videoId") or "").strip()
        if not v or v in seen:
            continue
        title = "".join(str(x.get("text") or "") for x in (item.get("title", {}).get("runs") or [])).strip()
        by = item.get("longBylineText", {}).get("runs") or []
        artist = str(by[0].get("text") or "").strip() if by else ""
        thumbs = item.get("thumbnail", {}).get("thumbnails") or []
        art = _ytm_upgrade_art(str(thumbs[-1].get("url") or "")) if thumbs else f"https://i.ytimg.com/vi/{v}/hqdefault.jpg"
        if title:
            seen.add(v)
            out.append({"vid": v, "title": title, "artist": artist, "art": art})
        if len(out) >= 15:
            break
    return out


def cmd_ytmusic_search(args):
    q = " ".join(args.query).strip()
    if not q:
        sys.stdout.write('{"tracks":[]}\n')
        return
    try:
        tracks = _ytm_search_innertube(q, songs_only=True)
        if len(tracks) < 2:
            more = _ytm_search_innertube(q, songs_only=False)
            seen = {t["vid"] for t in tracks}
            for t in more:
                if t["vid"] not in seen:
                    tracks.append(t)
                    seen.add(t["vid"])
                    if len(tracks) >= 8:
                        break
        _ytm_meta_save(tracks)
        sys.stdout.write(json.dumps({"tracks": tracks}, ensure_ascii=False) + "\n")
    except Exception:
        sys.stdout.write('{"tracks":[]}\n')


def cmd_ytmusic_play(args):
    from pathlib import Path
    target = str(args.target or "").strip()
    m = re.search(r"(?:[?&]v=|youtu\.be/|/shorts/)([\w-]{11})", target)
    vid = m.group(1) if m else (target if re.fullmatch(r"[\w-]{11}", target) else "")
    if not vid:
        sys.stdout.write(json.dumps({"ok": False, "error": "Invalid YouTube Music ID"}) + "\n")
        return

    title = str(getattr(args, "title", "") or "").strip()
    artist = str(getattr(args, "artist", "") or "").strip()
    art = _ytm_upgrade_art(str(getattr(args, "art", "") or "").strip())

    # Pause Spotify so they never overlap, and stop any previous YT Music mpv
    if _spotify_running():
        _sp_playerctl("pause")
    _stop_ytmusic()

    queue = _ytm_radio_queue(vid)
    if not queue or queue[0]["vid"] != vid:
        first = {"vid": vid, "title": title or vid, "artist": artist, "art": art or f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg"}
        queue = [first] + [x for x in queue if x["vid"] != vid]
    elif title or artist or art:
        if title:
            queue[0]["title"] = title
        if artist:
            queue[0]["artist"] = artist
        if art:
            queue[0]["art"] = art
    _ytm_meta_save(queue)

    m3u_path = Path("/tmp/jimmy_ytm_queue.m3u")
    lines = ["#EXTM3U"]
    for item in queue:
        lbl = item["title"] or item["vid"]
        lines.append(f"#EXTINF:-1,{lbl}")
        lines.append(f"https://music.youtube.com/watch?v={item['vid']}")
    m3u_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

    mpv_cmd = [
        "mpv",
        "--no-video",
        "--no-terminal",
        "--idle=no",
        "--ytdl-format=bestaudio/best",
    ]
    if title:
        mpv_cmd.extend([f"--force-media-title={title}", f"--title={title}"])
    mpris_so = Path("/usr/lib/mpv-mpris/mpris.so")
    if mpris_so.is_file() and not Path("/etc/mpv/scripts/mpris.so").exists():
        mpv_cmd.append(f"--script={mpris_so}")
    mpv_cmd.append(f"--playlist={m3u_path}")

    proc = subprocess.Popen(
        mpv_cmd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    Path("/tmp/jimmy_ytm.pid").write_text(str(proc.pid), encoding="utf-8")
    sys.stdout.write(json.dumps({"ok": True, "vid": vid, "pid": proc.pid, "queued": len(queue)}) + "\n")


def cmd_spotify_search(args):
    q = " ".join(args.query).strip()
    if not q:
        sys.stdout.write('{"tracks":[]}\n')
        return
    if _ensure_spotify_launched():
        tracks = _spotify_search_cdp(q)
        if tracks:
            sys.stdout.write(json.dumps({"tracks": tracks}, ensure_ascii=False) + "\n")
            return
    # Fallback to YouTube Music when Spotify isn't installed or logged in
    try:
        tracks = _ytm_search_innertube(q, songs_only=True) or _ytm_search_innertube(q, songs_only=False)
        for t in tracks:
            t["source"] = "ytmusic"
            if t.get("vid") and not t.get("uri"):
                t["uri"] = t["vid"]
        _ytm_meta_save(tracks)
        sys.stdout.write(json.dumps({"tracks": tracks}, ensure_ascii=False) + "\n")
    except Exception:
        sys.stdout.write('{"tracks":[]}\n')


def cmd_spotify(args):
    sys.stdout.write(run_spotify_action(args.action, args.rest) + "\n")


def _extract_accent_hex(img, fallback: str = "#bd95ff") -> str:
    import colorsys
    small = img.convert("RGB").resize((24, 24), img.__class__.Resampling.BILINEAR) if hasattr(img.__class__, "Resampling") else img.convert("RGB").resize((24, 24))
    best_score = -1.0
    best_rgb = None
    r_sum = g_sum = b_sum = cnt = 0
    for r, g, b in small.getdata():
        h, l, s = colorsys.rgb_to_hls(r / 255.0, g / 255.0, b / 255.0)
        if 0.14 < l < 0.88:
            r_sum += r; g_sum += g; b_sum += b; cnt += 1
        if l < 0.14 or l > 0.88 or s < 0.12:
            continue
        score = s * (1.0 - abs(l - 0.52))
        if score > best_score:
            best_score = score
            best_rgb = (r, g, b)
    if best_rgb is None:
        if cnt > 0:
            best_rgb = (r_sum // cnt, g_sum // cnt, b_sum // cnt)
        else:
            return fallback
    h, l, s = colorsys.rgb_to_hls(best_rgb[0] / 255.0, best_rgb[1] / 255.0, best_rgb[2] / 255.0)
    l = max(0.58, min(0.74, l))
    if s >= 0.12:
        s = max(0.48, min(0.88, s))
    nr, ng, nb = colorsys.hls_to_rgb(h, l, s)
    return f"#{int(nr * 255):02x}{int(ng * 255):02x}{int(nb * 255):02x}"


def _art_color_cache_save(url: str, hex_col: str) -> None:
    if not url or not hex_col:
        return
    try:
        from pathlib import Path
        cdir = Path("/tmp/jimmy_art_cache")
        cdir.mkdir(parents=True, exist_ok=True)
        cfile = cdir / "colors.json"
        data = json.loads(cfile.read_text(encoding="utf-8")) if cfile.exists() else {}
        if not isinstance(data, dict):
            data = {}
        data[url] = hex_col
        if len(data) > 256:
            for k in list(data.keys())[:-200]:
                data.pop(k, None)
        tmp = cdir / "colors.tmp.json"
        tmp.write_text(json.dumps(data), encoding="utf-8")
        tmp.replace(cfile)
    except Exception:
        pass


def cmd_art_color(args):
    url = (args.url or "").strip()
    fallback = "#bd95ff"
    if not url:
        sys.stdout.write(json.dumps({"color": fallback}) + "\n")
        return
    try:
        import io
        from pathlib import Path
        from PIL import Image

        cfile = Path("/tmp/jimmy_art_cache/colors.json")
        if cfile.exists():
            cached = json.loads(cfile.read_text(encoding="utf-8")).get(url)
            if cached:
                sys.stdout.write(json.dumps({"color": cached}) + "\n")
                return

        if url.startswith("file://"):
            raw = open(urllib.parse.unquote(url[7:]), "rb").read()
        elif url.startswith("/"):
            raw = open(url, "rb").read()
        else:
            req = urllib.request.Request(url, headers={"User-Agent": "JimmyNotch/2.0"})
            with urllib.request.urlopen(req, timeout=3.5) as resp:
                raw = resp.read(2_000_000)

        img = Image.open(io.BytesIO(raw))
        hex_col = _extract_accent_hex(img, fallback=fallback)
        _art_color_cache_save(url, hex_col)
        sys.stdout.write(json.dumps({"color": hex_col}) + "\n")
    except Exception:
        sys.stdout.write(json.dumps({"color": fallback}) + "\n")


def cmd_media_art(args):
    """Resolve channel avatar / live stream thumbnail for Kick, Twitch, and YouTube when MPRIS omits artUrl."""
    import io
    from pathlib import Path
    from PIL import Image

    title = str(getattr(args, "title", "") or "").strip()
    artist = str(getattr(args, "artist", "") or "").strip()
    media_url = str(getattr(args, "url", "") or "").strip()
    if not title and not media_url:
        sys.stdout.write(json.dumps({"ok": False, "url": ""}) + "\n")
        return

    cache_dir = Path("/tmp/jimmy_art_cache")
    cache_dir.mkdir(parents=True, exist_ok=True)
    hdrs = {
        "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        "Accept": "application/json,text/html,*/*",
    }

    def _download_jpg(img_url: str, cache_key: str, ttl: int = 1800) -> tuple[str, str]:
        out_p = cache_dir / f"{cache_key}.jpg"
        file_u = f"file://{out_p}"
        if out_p.exists() and (time.time() - out_p.stat().st_mtime) < ttl and out_p.stat().st_size > 500:
            col = ""
            try:
                cfile = cache_dir / "colors.json"
                if cfile.exists():
                    col = json.loads(cfile.read_text(encoding="utf-8")).get(file_u, "")
                if not col:
                    col = _extract_accent_hex(Image.open(out_p))
                    _art_color_cache_save(file_u, col)
            except Exception:
                col = ""
            return file_u, col
        req = urllib.request.Request(img_url, headers=hdrs)
        with urllib.request.urlopen(req, timeout=5) as resp:
            raw = resp.read(3_000_000)
        img = Image.open(io.BytesIO(raw)).convert("RGB")
        img.thumbnail((320, 320), Image.Resampling.LANCZOS)
        tmp = out_p.with_suffix(".tmp.jpg")
        img.save(tmp, "JPEG", quality=90)
        tmp.replace(out_p)
        col = _extract_accent_hex(img)
        _art_color_cache_save(file_u, col)
        return file_u, col

    try:
        # 1) Kick live stream / channel
        m_kick = re.search(r"^(.+?)\s+(?:Live\s+Stream\s*[-–—]\s*)?(?:Watch\s+Live\s+on\s+)?KICK\b", title, re.IGNORECASE)
        if not m_kick and "kick.com/" in media_url.lower():
            m_kick = re.search(r"kick\.com/([A-Za-z0-9_-]+)", media_url, re.IGNORECASE)
        if m_kick:
            slug = re.sub(r"[^a-zA-Z0-9_-]", "", m_kick.group(1).strip().split()[0]).lower()
            if slug:
                import html as _html
                req = urllib.request.Request(f"https://kick.com/api/v1/channels/{slug}", headers=hdrs)
                with urllib.request.urlopen(req, timeout=4.5) as resp:
                    d = json.loads(resp.read().decode("utf-8", errors="ignore"))
                ls = d.get("livestream") or {}
                usr = d.get("user") or {}
                pic = str(usr.get("profile_pic") or "").strip()
                thumb = ((ls.get("thumbnail") or {}).get("url") or "").strip()
                banner = str((d.get("banner_image") or {}).get("url") or "").strip()
                uname = str(usr.get("username") or slug)
                lbl = f"{uname} · Kick Live" if ls else f"{uname} · Kick"
                live_title = _html.unescape(str(ls.get("session_title") or "").strip())
                local_u = ""
                local_col = ""
                for img_u, tag, ttl in ((pic, "pic", 1800), (thumb, "live", 180), (banner, "banner", 1800)):
                    if not img_u:
                        continue
                    try:
                        local_u, local_col = _download_jpg(img_u, f"kick_{slug}_{tag}", ttl=ttl)
                        break
                    except Exception:
                        continue
                if local_u or live_title:
                    sys.stdout.write(json.dumps({"ok": True, "url": local_u, "color": local_col, "artist": lbl, "title": live_title}, ensure_ascii=False) + "\n")
                    return

        # 2) Twitch live stream
        m_tw = re.search(r"^(.+?)\s*[-–—]\s*Twitch\s*$", title, re.IGNORECASE)
        if not m_tw and "twitch.tv/" in media_url.lower():
            m_tw = re.search(r"twitch\.tv/([A-Za-z0-9_]+)", media_url, re.IGNORECASE)
        if m_tw:
            slug = re.sub(r"[^a-zA-Z0-9_]", "", m_tw.group(1).strip().split()[0]).lower()
            if slug:
                tw_url = f"https://static-cdn.jtvnw.net/previews-ttv/live_user_{slug}-320x180.jpg"
                local_u, local_col = _download_jpg(tw_url, f"twitch_{slug}", ttl=120)
                sys.stdout.write(json.dumps({"ok": True, "url": local_u, "color": local_col, "artist": f"{slug} · Twitch Live"}, ensure_ascii=False) + "\n")
                return

        # 3) YouTube Music cached metadata (only for YouTube URLs or empty-URL mpv tracks, never Spotify/Kick/Twitch)
        yt_id = ""
        m_yt = re.search(r"(?:[?&]v=|youtu\.be/|/live/|/shorts/)([\w-]{11})", media_url)
        if m_yt:
            yt_id = m_yt.group(1)
        is_yt_or_local = bool(yt_id) or not media_url
        if is_yt_or_local and "open.spotify.com" not in media_url.lower():
            ytm_hit = _ytm_meta_lookup(vid=yt_id, title=title, artist=artist)
            if not ytm_hit and yt_id:
                q_items = _ytm_radio_queue(yt_id)
                if q_items:
                    _ytm_meta_save(q_items)
                    ytm_hit = next((x for x in q_items if x.get("vid") == yt_id), None)
            if ytm_hit and (ytm_hit.get("art") or ytm_hit.get("vid")):
                yvid = ytm_hit.get("vid") or yt_id or hashlib.sha1(title.encode("utf-8")).hexdigest()[:10]
                yart = ytm_hit.get("art") or f"https://i.ytimg.com/vi/{yvid}/hqdefault.jpg"
                local_u, local_col = _download_jpg(yart, f"ytm_{yvid}", ttl=86400)
                sys.stdout.write(json.dumps({
                    "ok": True,
                    "url": local_u,
                    "color": local_col,
                    "artist": ytm_hit.get("artist") or artist or "YouTube Music",
                    "title": ytm_hit.get("title") or title,
                }, ensure_ascii=False) + "\n")
                return

        # 4) YouTube (URL or "- YouTube" title)
        if not yt_id and re.search(r"[-–—]\s*YouTube\s*$", title, re.IGNORECASE):
            q_clean = re.sub(r"\s*[-–—]\s*YouTube\s*$", "", title, flags=re.IGNORECASE).strip()
            q_clean = re.sub(r"^\(\d+\)\s*", "", q_clean).strip()
            if artist:
                q_clean = f"{q_clean} {artist}"
            if q_clean:
                surl = "https://www.youtube.com/results?search_query=" + urllib.parse.quote(q_clean)
                req = urllib.request.Request(surl, headers=hdrs)
                with urllib.request.urlopen(req, timeout=4.5) as resp:
                    html = resp.read(500_000).decode("utf-8", errors="ignore")
                m_vid = re.search(r'"videoId":"([\w-]{11})"', html)
                if m_vid:
                    yt_id = m_vid.group(1)
        if yt_id:
            local_u, local_col = _download_jpg(f"https://i.ytimg.com/vi/{yt_id}/hqdefault.jpg", f"yt_{yt_id}", ttl=3600)
            sys.stdout.write(json.dumps({"ok": True, "url": local_u, "color": local_col, "artist": artist or "YouTube"}, ensure_ascii=False) + "\n")
            return
    except Exception:
        pass

    sys.stdout.write(json.dumps({"ok": False, "url": ""}) + "\n")
