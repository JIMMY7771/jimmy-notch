#!/usr/bin/env python3
"""WhatsApp Multi-Tier Bridge:
1. Official Meta WhatsApp Cloud API / Compatible Local REST API (WAHA / whatsmeow / baileys) if configured.
2. Native DBus Inline-Reply (ZapZap DBus Bridge / KDE Connect) — zero window popup.
3. Headless Hyprland fallback.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

from .config import WA_API_CFG_FILE
from .db import log_event
from .voice import send_key


def resolve_avatar_url(image_uri: str) -> str:
    """Normalize raw notification avatar URI (handles image://icon/, file://, local paths, and theme icons)."""
    if not image_uri:
        return ""
    s = str(image_uri).strip()
    if s.startswith("image://icon/"):
        sub = s[13:]
        if sub.startswith("file://"):
            return sub
        if sub.startswith("/"):
            return f"file://{sub}"
        return s
    if s.startswith(("file://", "http://", "https://")):
        return s
    if s.startswith("/"):
        return f"file://{s}"
    return f"image://icon/{s}"


def load_whatsapp_api_config() -> dict:
    """Load Official Cloud API or local REST bridge configuration if present."""
    cfg = {
        "provider": os.environ.get("JIMMY_WA_PROVIDER", ""),  # "meta_cloud" | "rest_bridge"
        "api_url": os.environ.get("JIMMY_WA_API_URL", ""),
        "token": os.environ.get("JIMMY_WA_TOKEN", ""),
        "phone_number_id": os.environ.get("JIMMY_WA_PHONE_ID", ""),
        "contacts": {},
    }
    if WA_API_CFG_FILE.exists():
        try:
            disk = json.loads(WA_API_CFG_FILE.read_text(encoding="utf-8"))
            if isinstance(disk, dict):
                cfg.update({k: v for k, v in disk.items() if v})
        except Exception:
            pass
    return cfg


def try_send_via_official_api(recipient: str, text: str) -> tuple[bool, str]:
    """Attempt sending message via Official WhatsApp Cloud API or local REST API bridge if configured."""
    cfg = load_whatsapp_api_config()
    contacts = cfg.get("contacts") if isinstance(cfg.get("contacts"), dict) else {}
    resolved_to = contacts.get(recipient.lower().strip(), recipient.strip())
    token = str(cfg.get("token") or "").strip()
    phone_id = str(cfg.get("phone_number_id") or "").strip()
    api_url = str(cfg.get("api_url") or "").strip()
    provider = str(cfg.get("provider") or "").lower().strip()

    # Tier 1a: Official Meta WhatsApp Cloud API (graph.facebook.com)
    if (provider == "meta_cloud" or phone_id) and token and phone_id and resolved_to.lstrip("+").isdigit():
        url = api_url or f"https://graph.facebook.com/v21.0/{phone_id}/messages"
        payload = {
            "messaging_product": "whatsapp",
            "recipient_type": "individual",
            "to": resolved_to.lstrip("+"),
            "type": "text",
            "text": {"preview_url": False, "body": text},
        }
        req = urllib.request.Request(
            url,
            data=json.dumps(payload).encode("utf-8"),
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=8) as resp:
                if 200 <= resp.status < 300:
                    log_event("whatsapp-send", f"to={resolved_to}", engine="meta-cloud-api", level="L1")
                    return True, "meta_cloud_api"
        except Exception as exc:
            log_event("whatsapp-send", f"meta-cloud err: {exc}", engine="meta-cloud-api", level="L1", status="err")

    # Tier 1b: Local WhatsApp REST API Bridge (WAHA / whatsmeow / Baileys REST endpoint)
    if api_url and provider in ("rest_bridge", "waha", "whatsmeow", ""):
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"
        payload = {"chatId": resolved_to, "recipient": resolved_to, "text": text}
        req = urllib.request.Request(api_url, data=json.dumps(payload).encode("utf-8"), headers=headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                if 200 <= resp.status < 300:
                    log_event("whatsapp-send", f"to={resolved_to}", engine="rest-bridge-api", level="L1")
                    return True, "rest_bridge_api"
        except Exception:
            pass

    return False, ""


def _cursor_pos():
    try:
        raw = subprocess.run(["hyprctl", "cursorpos"], capture_output=True, text=True, timeout=1).stdout.strip()
        x, y = [int(float(v.strip())) for v in raw.split(",")]
        return x, y
    except Exception:
        return None


def _move_cursor(x: int, y: int):
    subprocess.run(
        ["hyprctl", "eval", f"hl.dispatch(hl.dsp.cursor.move({{ x = {int(x)}, y = {int(y)} }}))"],
        capture_output=True,
        timeout=1.5,
    )


def _click_at(x: int, y: int):
    _move_cursor(x, y)
    time.sleep(0.05)
    env = dict(os.environ)
    env.setdefault("YDOTOOL_SOCKET", f"/run/user/{os.getuid()}/.ydotool_socket")
    subprocess.run(["ydotool", "click", "0xC0"], env=env, capture_output=True, timeout=2)


def _active_addr() -> str:
    try:
        w = json.loads(subprocess.run(["hyprctl", "activewindow", "-j"], capture_output=True, text=True, timeout=1.5).stdout or "{}")
        return str(w.get("address") or "")
    except Exception:
        return ""


def _find_window_addr(cls_sub: str) -> str:
    try:
        clients = json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=1.5).stdout or "[]")
        for c in clients:
            if cls_sub in str(c.get("class") or "").lower():
                return str(c.get("address") or "")
    except Exception:
        pass
    return ""


def _focus_whatsapp_composer():
    try:
        w = json.loads(subprocess.run(["hyprctl", "activewindow", "-j"], capture_output=True, text=True, timeout=1.5).stdout or "{}")
        at = w.get("at") or [56, 0]
        sz = w.get("size") or [924, 1078]
        wx, wy, ww, wh = int(at[0]), int(at[1]), int(sz[0]), int(sz[1])
        rx = wx + int(ww * 0.30)
        ry = wy + max(0, wh - 115)
        rw = int(ww * 0.65)
        rh = 110
        cap = subprocess.run(["grim", "-g", f"{rx},{ry} {rw}x{rh}", "-"], capture_output=True, timeout=2)
        if cap.returncode == 0 and cap.stdout:
            ocr = subprocess.run(["tesseract", "stdin", "stdout", "tsv"], input=cap.stdout, capture_output=True, timeout=3)
            if ocr.returncode == 0:
                for row in ocr.stdout.decode("utf-8", "ignore").splitlines()[1:]:
                    cols = row.split("\t")
                    if len(cols) >= 12:
                        word = cols[11].strip().lower()
                        if "message" in word or "typeamessage" in word:
                            cx = rx + int(cols[6]) + int(cols[8]) // 2
                            cy = ry + int(cols[7]) + int(cols[9]) // 2
                            _click_at(cx, cy)
                            return
        _click_at(wx + int(ww * 0.62), wy + wh - 36)
    except Exception:
        pass


def _open_whatsapp_sender_via_search(sender: str):
    if not sender:
        return
    try:
        w = json.loads(subprocess.run(["hyprctl", "activewindow", "-j"], capture_output=True, text=True, timeout=1.5).stdout or "{}")
        at = w.get("at") or [56, 0]
        sz = w.get("size") or [924, 1078]
        wx, wy, ww, _ = int(at[0]), int(at[1]), int(sz[0]), int(sz[1])
        cap = subprocess.run(["grim", "-g", f"{wx},{wy + 60} {int(ww * 0.42)}x140", "-"], capture_output=True, timeout=2)
        clicked = False
        if cap.returncode == 0 and cap.stdout:
            ocr = subprocess.run(["tesseract", "stdin", "stdout", "tsv"], input=cap.stdout, capture_output=True, timeout=3)
            if ocr.returncode == 0:
                for row in ocr.stdout.decode("utf-8", "ignore").splitlines()[1:]:
                    cols = row.split("\t")
                    if len(cols) >= 12 and "search" in cols[11].strip().lower():
                        _click_at(wx + int(cols[6]) + int(cols[8]) // 2, wy + 60 + int(cols[7]) + int(cols[9]) // 2)
                        clicked = True
                        break
        if not clicked:
            _click_at(wx + int(ww * 0.18), wy + 130)
        time.sleep(0.12)
        subprocess.run(["wl-copy", "--"], input=sender, text=True, capture_output=True, timeout=2)
        send_key("CTRL", "v")
        time.sleep(0.55)
        send_key("", "Return")
        time.sleep(0.25)
    except Exception:
        pass


def cmd_whatsapp_focus(_args):
    zap_addr = ""
    brave_addr = ""
    brave_has_wa = False
    try:
        clients = json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=2).stdout or "[]")
        for c in clients:
            cls = str(c.get("class") or "").lower()
            tit = str(c.get("title") or "").lower()
            addr = str(c.get("address") or "")
            if "zapzap" in cls or "zapzap" in tit:
                zap_addr = addr
            elif "brave" in cls:
                if not brave_addr or "whatsapp" in tit:
                    brave_addr = addr
                if "whatsapp" in tit:
                    brave_has_wa = True
    except Exception:
        pass

    zap_running = subprocess.run(["pgrep", "-f", "zapzap"], capture_output=True).returncode == 0
    zbin = Path.home() / ".local" / "bin" / "zapzap"
    if not zbin.exists():
        zbin = Path("/usr/bin/zapzap")
    has_zap = zbin.exists()

    if zap_addr:
        subprocess.run(["hyprctl", "eval", f'hl.dispatch(hl.dsp.focus({{ window = "address:{zap_addr}" }}))'], capture_output=True, timeout=2)
        time.sleep(0.18)
    elif has_zap and (zap_running or not brave_has_wa):
        subprocess.Popen([str(zbin)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        for _ in range(20):
            time.sleep(0.25)
            try:
                clients = json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=1.5).stdout or "[]")
                for c in clients:
                    if "zapzap" in str(c.get("class") or "").lower():
                        zap_addr = str(c.get("address") or "")
                        if zap_addr:
                            subprocess.run(["hyprctl", "eval", f'hl.dispatch(hl.dsp.focus({{ window = "address:{zap_addr}" }}))'], capture_output=True, timeout=2)
                            break
                if zap_addr:
                    break
            except Exception:
                pass
    elif not brave_addr:
        subprocess.Popen(
            ["brave", "https://web.whatsapp.com"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        time.sleep(2.5)
    else:
        subprocess.run(["hyprctl", "eval", f'hl.dispatch(hl.dsp.focus({{ window = "address:{brave_addr}" }}))'], capture_output=True, timeout=2)
        time.sleep(0.18)

    def _active_win():
        try:
            w = json.loads(subprocess.run(["hyprctl", "activewindow", "-j"], capture_output=True, text=True, timeout=1.5).stdout or "{}")
            return str(w.get("class") or ""), str(w.get("title") or "")
        except Exception:
            return "", ""

    cls, title = _active_win()
    if "zapzap" not in cls.lower() and "whatsapp" not in title.lower() and brave_addr:
        send_key("CTRL + SHIFT", "a")
        time.sleep(0.28)
        subprocess.run(["wl-copy", "--", "WhatsApp"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
        send_key("CTRL", "v")
        time.sleep(0.18)
        send_key("", "Return")
        time.sleep(0.45)
        cls, title = _active_win()

    on_wa = "zapzap" in cls.lower() or "whatsapp" in title.lower()
    sys.stdout.write(
        json.dumps(
            {
                "focused": on_wa or "brave" in cls.lower(),
                "on_whatsapp": on_wa,
                "app": "zapzap" if "zapzap" in cls.lower() else "brave",
                "title": title,
            },
            ensure_ascii=False,
        )
        + "\n"
    )


def wa_bridge_status() -> dict:
    try:
        with urllib.request.urlopen("http://127.0.0.1:20199/status", timeout=1.5) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return {"status": "stopped", "qrPath": ""}


def wa_bridge_start() -> dict:
    st = wa_bridge_status()
    if st.get("status") != "stopped":
        return st
    bridge_js = Path.home() / ".local" / "share" / "jimmy" / "wa-bridge" / "index.js"
    if not bridge_js.exists():
        return {"status": "missing", "error": "Bridge not installed"}
    subprocess.Popen(
        ["node", str(bridge_js)],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    time.sleep(0.8)
    return wa_bridge_status()


def _try_send_via_local_wa_bridge(target: str, text: str) -> bool:
    try:
        req = urllib.request.Request(
            "http://127.0.0.1:20199/send",
            data=json.dumps({"chatId": target, "text": text}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            return 200 <= resp.status < 300
    except Exception:
        return False


def tg_bridge_status() -> dict:
    try:
        with urllib.request.urlopen("http://127.0.0.1:20200/status", timeout=1.5) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return {"status": "stopped", "user": ""}


def tg_bridge_start() -> dict:
    st = tg_bridge_status()
    if st.get("status") != "stopped":
        return st
    bridge_py = Path.home() / ".local" / "share" / "jimmy" / "tg-bridge" / "index.py"
    if not bridge_py.exists():
        return {"status": "missing", "error": "TG bridge not installed"}
    subprocess.Popen(
        ["python3", str(bridge_py)],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    time.sleep(0.8)
    return tg_bridge_status()


def tg_bridge_login(api_id: str, api_hash: str, phone: str) -> dict:
    tg_bridge_start()
    try:
        req = urllib.request.Request(
            "http://127.0.0.1:20200/login",
            data=json.dumps({"api_id": int(api_id), "api_hash": api_hash, "phone": phone}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=16) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def tg_bridge_qr(api_id: str = "", api_hash: str = "") -> dict:
    tg_bridge_start()
    try:
        payload = {"api_id": int(api_id), "api_hash": api_hash} if (api_id and api_hash) else {}
        req = urllib.request.Request(
            "http://127.0.0.1:20200/qr",
            data=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=16) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def tg_bridge_logout() -> dict:
    tg_bridge_start()
    try:
        req = urllib.request.Request("http://127.0.0.1:20200/logout", data=b"{}", headers={"Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=22) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def tg_bridge_verify(code: str, password: str = "") -> dict:
    try:
        req = urllib.request.Request(
            "http://127.0.0.1:20200/verify",
            data=json.dumps({"code": code, "password": password}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=16) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def _try_send_via_local_tg_bridge(target: str, text: str) -> bool:
    try:
        req = urllib.request.Request(
            "http://127.0.0.1:20200/send",
            data=json.dumps({"chatId": target, "text": text}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=8) as resp:
            return 200 <= resp.status < 300
    except Exception:
        return False


def _bridge_base(platform: str) -> str:
    p = (platform or "").lower().strip()
    if p == "whatsapp":
        return "http://127.0.0.1:20199"
    if p == "telegram":
        return "http://127.0.0.1:20200"
    return ""


def social_chats(platform: str) -> dict:
    if (platform or "").lower().strip() == "gmail":
        from .gmail import gmail_inbox
        return gmail_inbox(limit=25)
    base = _bridge_base(platform)
    if not base:
        return {"ok": False, "chats": []}
    try:
        with urllib.request.urlopen(f"{base}/chats", timeout=5) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            chats = data.get("chats", [])
            if len(chats) > 60:
                chats.sort(key=lambda c: (1 if c.get("pinned") else 0, float(c.get("lastTs") or 0)), reverse=True)
                data["chats"] = chats[:60]
            return data
    except Exception as exc:
        return {"ok": False, "chats": [], "error": str(exc)}


def social_messages(platform: str, chat_id: str) -> dict:
    if (platform or "").lower().strip() == "gmail":
        from .gmail import gmail_read
        return gmail_read(chat_id)
    base = _bridge_base(platform)
    if not base or not chat_id:
        return {"ok": False, "messages": []}
    try:
        import urllib.parse
        q = urllib.parse.urlencode({"chatId": chat_id})
        with urllib.request.urlopen(f"{base}/messages?{q}", timeout=5) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        return {"ok": False, "messages": [], "error": str(exc)}


def social_rename(platform: str, chat_id: str, name: str) -> dict:
    base = _bridge_base(platform)
    if not base or not chat_id or not name.strip():
        return {"ok": False}
    try:
        req = urllib.request.Request(
            f"{base}/rename",
            data=json.dumps({"chatId": chat_id, "name": name.strip()}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def social_send(platform: str, chat_id: str, text: str) -> dict:
    base = _bridge_base(platform)
    if not base or not chat_id or not text.strip():
        return {"ok": False, "error": "Invalid arguments"}
    try:
        req = urllib.request.Request(
            f"{base}/send",
            data=json.dumps({"chatId": chat_id, "text": text.strip()}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=8) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def social_send_media(platform: str, chat_id: str, file_path: str, kind: str = "image") -> dict:
    base = _bridge_base(platform)
    if not base or not chat_id or not file_path:
        return {"ok": False, "error": "Invalid arguments"}
    fp = Path(file_path).expanduser()
    if not fp.exists():
        return {"ok": False, "error": "File not found"}
    send_path = str(fp)
    if kind == "audio" and fp.suffix.lower() == ".wav":
        ogg_path = fp.with_suffix(".ogg")
        conv = subprocess.run(
            ["ffmpeg", "-y", "-i", str(fp), "-c:a", "libopus", "-b:a", "32k", str(ogg_path)],
            capture_output=True,
            timeout=15,
        )
        if conv.returncode == 0 and ogg_path.exists():
            send_path = str(ogg_path)
    try:
        req = urllib.request.Request(
            f"{base}/send-media",
            data=json.dumps({"chatId": chat_id, "filePath": send_path, "kind": kind}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=20) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def cmd_notif_reply(args):
    nid = str(args.id)
    text = str(args.text or "").strip()
    platform = str(getattr(args, "platform", "") or "").lower()
    sender = str(getattr(args, "sender", "") or "").strip()
    if not text:
        sys.stdout.write('{"ok":false,"error":"Empty reply"}\n')
        return

    # Tier 0: Local Jimmy Baileys WhatsApp / Telethon Telegram Bridge (100% headless inside Notch)
    if platform == "whatsapp" and (nid.startswith("wa:") or sender):
        target = nid if nid.startswith("wa:") else sender
        if _try_send_via_local_wa_bridge(target, text):
            log_event("notif-reply", f"platform=whatsapp target={target} mode=baileys", engine="wa-bridge", level="L1")
            sys.stdout.write('{"ok":true,"mode":"baileys"}\n')
            return
    if platform == "telegram" and (nid.startswith("tg:") or sender):
        target = nid if nid.startswith("tg:") else sender
        if _try_send_via_local_tg_bridge(target, text):
            log_event("notif-reply", f"platform=telegram target={target} mode=telethon", engine="tg-bridge", level="L1")
            sys.stdout.write('{"ok":true,"mode":"telethon"}\n')
            return

    # Tier 1: Official WhatsApp Cloud API / Local REST API Bridge if configured
    if platform == "whatsapp" and sender:
        sent_api, api_mode = try_send_via_official_api(sender, text)
        if sent_api:
            subprocess.run(["qs", "ipc", "-c", "caelestia", "call", "notifs", "dismiss", nid], capture_output=True, timeout=2)
            sys.stdout.write(json.dumps({"ok": True, "mode": api_mode}) + "\n")
            return

    # Tier 2: DBus Native Inline-Reply (ZapZap bridge / KDE Connect)
    if args.inline:
        subprocess.run(["qs", "ipc", "-c", "caelestia", "call", "notifs", "reply", nid, text], capture_output=True, timeout=3)
        log_event("notif-reply", f"platform={platform} sender={sender} mode=inline", engine="dbus-inline", level="L1")
        sys.stdout.write('{"ok":true,"mode":"inline"}\n')
        return

    # Tier 3: Headless Window Fallback
    prev_addr = _active_addr()
    prev_pos = _cursor_pos()
    zap_was_visible = bool(_find_window_addr("zapzap"))

    op = subprocess.run(["qs", "ipc", "-c", "caelestia", "call", "notifs", "open", nid], capture_output=True, text=True, timeout=3)
    invoked = op.stdout.strip().lower() == "true"

    if platform == "whatsapp":
        zap_addr = _find_window_addr("zapzap")
        if invoked and not zap_addr:
            for _ in range(15):
                time.sleep(0.15)
                zap_addr = _find_window_addr("zapzap")
                if zap_addr:
                    break
        if zap_addr:
            subprocess.run(["hyprctl", "eval", f'hl.dispatch(hl.dsp.focus({{ window = "address:{zap_addr}" }}))'], capture_output=True, timeout=2)
            time.sleep(0.45)
        else:
            cmd_whatsapp_focus(args)
            time.sleep(0.45)
        if not invoked and sender:
            _open_whatsapp_sender_via_search(sender)
        _focus_whatsapp_composer()
        time.sleep(0.12)
    elif not invoked:
        addr = _find_window_addr("brave")
        if addr:
            subprocess.run(["hyprctl", "eval", f'hl.dispatch(hl.dsp.focus({{ window = "address:{addr}" }}))'], capture_output=True, timeout=2)
        time.sleep(0.28)

    subprocess.run(["wl-copy", "--"], input=text, text=True, capture_output=True, timeout=2)
    time.sleep(0.08)
    send_key("CTRL", "v")
    time.sleep(0.16)
    send_key("", "Return")

    if platform == "whatsapp" and not zap_was_visible:
        time.sleep(0.40)
        zap_addr = _find_window_addr("zapzap")
        if zap_addr:
            subprocess.run(["hyprctl", "eval", f'hl.dispatch(hl.dsp.window.close({{ window = "address:{zap_addr}" }}))'], capture_output=True, timeout=2)
        if prev_addr:
            subprocess.run(["hyprctl", "eval", f'hl.dispatch(hl.dsp.focus({{ window = "address:{prev_addr}" }}))'], capture_output=True, timeout=2)
    if prev_pos:
        _move_cursor(prev_pos[0], prev_pos[1])

    log_event("notif-reply", f"platform={platform} sender={sender} mode=fallback", engine="hypr-fallback", level="L1")
    sys.stdout.write('{"ok":true,"mode":"send"}\n')


def remote_perm_notify(payload_str: str) -> dict:
    try:
        data = json.loads(payload_str) if isinstance(payload_str, str) else payload_str
    except Exception:
        return {"ok": False, "error": "Invalid JSON"}
    
    tool = str(data.get("tool", data.get("action", "Agent Action")))
    question = str(data.get("question", data.get("detail", data.get("command", ""))))
    project = str(data.get("project", "Workspace"))
    
    msg_lines = [
        "🛡️ *Jimmy Agent Approval Required*",
        f"📁 Project: *{project}*",
        f"⚡ Action: `{tool}`",
    ]
    if question:
        msg_lines.append(f"📝 Details: {question[:260]}")
    msg_lines.extend([
        "",
        "👉 *Jaweb b:*",
        "• *1* ola *allow* (Mwafeq)",
        "• *2* ola *deny* (Refodh)",
    ])
    text = "\n".join(msg_lines)
    
    res = social_send("whatsapp", "212634838348@s.whatsapp.net", text)
    _try_send_via_local_tg_bridge("JIMMY_771", text)
    return {"ok": True, "res": res}

