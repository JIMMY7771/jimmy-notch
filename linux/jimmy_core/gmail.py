#!/usr/bin/env python3
"""Native Gmail IMAP/SMTP Backend for Jimmy Notch (zero external dependencies)."""
from __future__ import annotations

import base64
import concurrent.futures
import email
import hashlib
import html as html_mod
import imaplib
import json
import os
import re
import smtplib
import subprocess
import time
import urllib.request
from email.header import decode_header
from email.message import EmailMessage
from email.utils import parseaddr, parsedate_to_datetime
from pathlib import Path

from .config import DATA_DIR

GMAIL_CFG_FILE = DATA_DIR / "gmail.json"
GMAIL_AVATARS_DIR = DATA_DIR / "gmail-avatars"
GMAIL_RENDERS_DIR = DATA_DIR / "gmail-renders"
_PERSONAL_DOMAINS = {
    "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com",
    "msn.com", "yahoo.com", "yahoo.fr", "icloud.com", "me.com", "mac.com",
    "proton.me", "protonmail.com", "aol.com", "gmx.com", "yandex.com",
}


def _root_domain(addr: str) -> str:
    if "@" not in (addr or ""):
        return ""
    host = addr.split("@", 1)[1].strip().lower().strip(">")
    parts = [p for p in host.split(".") if p]
    if len(parts) < 2:
        return ""
    if len(parts) >= 3 and parts[-2] in {"co", "com", "org", "net", "gov", "edu"} and len(parts[-1]) == 2:
        return ".".join(parts[-3:])
    return ".".join(parts[-2:])


def _get_sender_avatar(addr: str) -> str:
    dom = _root_domain(addr)
    if not dom or dom in _PERSONAL_DOMAINS:
        return ""
    GMAIL_AVATARS_DIR.mkdir(parents=True, exist_ok=True)
    safe = re.sub(r"[^a-zA-Z0-9._-]", "_", dom)
    fp = GMAIL_AVATARS_DIR / f"{safe}.png"
    miss = GMAIL_AVATARS_DIR / f"{safe}.miss"
    if fp.exists() and fp.stat().st_size > 200:
        return f"file://{fp}"
    if miss.exists():
        return ""
    try:
        req = urllib.request.Request(
            f"https://www.google.com/s2/favicons?domain={dom}&sz=128",
            headers={"User-Agent": "Mozilla/5.0"},
        )
        with urllib.request.urlopen(req, timeout=3.5) as resp:
            data = resp.read()
        if len(data) > 250:
            fp.write_bytes(data)
            return f"file://{fp}"
        miss.write_text("0", encoding="utf-8")
    except Exception:
        pass
    return ""


def _render_html_email(acct_email: str, uid: str, raw_html: str, cid_map: dict[str, str]) -> tuple[str, str]:
    if not raw_html or not raw_html.strip():
        return "", ""
    GMAIL_RENDERS_DIR.mkdir(parents=True, exist_ok=True)
    acct_h = hashlib.sha1(acct_email.lower().encode("utf-8")).hexdigest()[:8]
    safe_uid = re.sub(r"[^a-zA-Z0-9_-]", "", uid) or "msg"
    html_fp = GMAIL_RENDERS_DIR / f"{acct_h}_{safe_uid}.html"
    png_fp = GMAIL_RENDERS_DIR / f"{acct_h}_{safe_uid}.png"
    if png_fp.exists() and png_fp.stat().st_size > 1000 and html_fp.exists():
        return f"file://{png_fp}", f"file://{html_fp}"

    body = raw_html
    for cid, data_uri in cid_map.items():
        body = body.replace(f"cid:{cid}", data_uri)
    style = (
        "<meta charset='utf-8'>"
        "<meta name='viewport' content='width=device-width,initial-scale=1'>"
        "<style>"
        "html,body{margin:0!important;padding:10px!important;max-width:100%!important;"
        "overflow-x:hidden!important;box-sizing:border-box!important;background:#ffffff;}"
        "img,table,td,div{max-width:100%!important;box-sizing:border-box!important;}"
        "img{height:auto!important;}"
        "</style>"
    )
    html_fp.write_text(style + body, encoding="utf-8")

    ff = "/usr/bin/firefox"
    if not Path(ff).exists():
        return "", f"file://{html_fp}"
    prof_dir = Path("/tmp/jimmy-mail-ff-profile")
    prof_dir.mkdir(parents=True, exist_ok=True)
    try:
        subprocess.run(
            [
                ff, "--headless", "--no-remote", "--profile", str(prof_dir),
                "--window-size=476,2200", "--screenshot", str(png_fp), f"file://{html_fp}",
            ],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=10,
        )
        if png_fp.exists() and png_fp.stat().st_size > 1000:
            try:
                from PIL import Image, ImageChops
                im = Image.open(png_fp).convert("RGB")
                bg = Image.new("RGB", im.size, im.getpixel((im.width - 2, im.height - 2)))
                bbox = ImageChops.difference(im, bg).getbbox()
                if bbox:
                    im = im.crop((0, 0, im.width, min(im.height, bbox[3] + 24)))
                    im.save(png_fp, optimize=True)
            except Exception:
                pass
            return f"file://{png_fp}", f"file://{html_fp}"
    except Exception:
        pass
    return "", f"file://{html_fp}"


def _load_store() -> dict:
    raw = {}
    if GMAIL_CFG_FILE.exists():
        try:
            raw = json.loads(GMAIL_CFG_FILE.read_text(encoding="utf-8")) or {}
        except Exception:
            raw = {}
    if isinstance(raw.get("accounts"), list):
        accts = [a for a in raw["accounts"] if isinstance(a, dict) and a.get("email") and a.get("password")]
        active = str(raw.get("active") or "").strip()
        if not any(a["email"] == active for a in accts):
            active = accts[0]["email"] if accts else ""
        return {"active": active, "accounts": accts}
    # Seamless migration from legacy single-account {email, password}
    em = str(raw.get("email") or "").strip()
    pw = str(raw.get("password") or "").strip()
    if em and pw:
        return {"active": em, "accounts": [{"email": em, "password": pw}]}
    return {"active": "", "accounts": []}


def _save_store(store: dict) -> None:
    GMAIL_CFG_FILE.parent.mkdir(parents=True, exist_ok=True)
    GMAIL_CFG_FILE.write_text(json.dumps(store), encoding="utf-8")
    os.chmod(GMAIL_CFG_FILE, 0o600)


def _load_cfg() -> dict:
    store = _load_store()
    active = store.get("active") or ""
    for a in store.get("accounts") or []:
        if a.get("email") == active:
            return a
    return (store.get("accounts") or [{}])[0] if store.get("accounts") else {}


def _save_cfg(email_addr: str, app_pass: str) -> None:
    store = _load_store()
    accts = [a for a in store["accounts"] if a.get("email", "").lower() != email_addr.lower()]
    accts.append({"email": email_addr, "password": app_pass})
    _save_store({"active": email_addr, "accounts": accts})


def _parse_date_ts(val: str) -> int:
    if not val:
        return 0
    try:
        return int(parsedate_to_datetime(val).timestamp())
    except Exception:
        return 0


def _decode_hdr(val: str) -> str:
    if not val:
        return ""
    parts = []
    for chunk, enc in decode_header(val):
        if isinstance(chunk, bytes):
            parts.append(chunk.decode(enc or "utf-8", errors="replace"))
        else:
            parts.append(str(chunk))
    return "".join(parts).strip()


def _html_to_readable(raw_html: str) -> str:
    s = re.sub(r"<!--.*?-->", "", raw_html, flags=re.S)
    s = re.sub(r"<(script|style|head|title|noscript)[^>]*>.*?</\1>", "", s, flags=re.S | re.I)
    s = re.sub(r"<br\s*/?>|<hr[^>]*>", "\n", s, flags=re.I)
    s = re.sub(r"</(?:p|div|tr|li|h[1-6]|section|article|header|footer|blockquote)>", "\n", s, flags=re.I)
    s = re.sub(r"</(?:td|th)>", "  ", s, flags=re.I)
    s = re.sub(r"<[^>]+>", "", s)
    return html_mod.unescape(s)


def _tidy_email_text(txt: str) -> str:
    txt = html_mod.unescape(txt)
    txt = re.sub(r"[\u200b-\u200f\u034f\u00ad\ufeff\u2060\u202a-\u202e]+", "", txt)
    txt = txt.replace("\r\n", "\n").replace("\r", "\n").replace("\xa0", " ")
    lines = [re.sub(r"[ \t]{2,}", "  ", ln).strip() for ln in txt.split("\n")]
    lines = [ln for ln in lines if ln]
    out = "\n".join(lines)
    out = re.sub(r":\n([^\n]{1,64})", r": \1", out)
    return out.strip()[:4500]


def _extract_body(msg: email.message.Message) -> str:
    plain = ""
    html_part = ""
    if msg.is_multipart():
        for part in msg.walk():
            ctype = part.get_content_type()
            disp = str(part.get("Content-Disposition") or "")
            if "attachment" in disp.lower():
                continue
            payload = part.get_payload(decode=True)
            if not payload:
                continue
            cs = part.get_content_charset() or "utf-8"
            txt = payload.decode(cs, errors="replace")
            if ctype == "text/plain" and not plain:
                plain = txt
            elif ctype == "text/html" and not html_part:
                html_part = txt
    else:
        payload = msg.get_payload(decode=True)
        if payload:
            cs = msg.get_content_charset() or "utf-8"
            txt = payload.decode(cs, errors="replace")
            if msg.get_content_type() == "text/html":
                html_part = txt
            else:
                plain = txt
    plain_clean = _tidy_email_text(plain) if plain.strip() else ""
    html_clean = _tidy_email_text(_html_to_readable(html_part)) if html_part.strip() else ""
    if html_clean and (not plain_clean or (plain_clean.count("\n") < 3 and len(plain_clean) > 220)):
        return html_clean
    if plain_clean:
        return plain_clean
    return html_clean


def gmail_status() -> dict:
    store = _load_store()
    cfg = _load_cfg()
    em = str(cfg.get("email") or "").strip()
    pw = str(cfg.get("password") or "").strip()
    accounts = [str(a.get("email") or "").strip() for a in store.get("accounts") or [] if a.get("email")]
    return {"connected": bool(em and pw), "email": em, "accounts": accounts}


def gmail_switch(email_addr: str) -> dict:
    target = str(email_addr or "").strip().lower()
    store = _load_store()
    for a in store["accounts"]:
        if str(a.get("email") or "").strip().lower() == target:
            store["active"] = a["email"]
            _save_store(store)
            return {"ok": True, **gmail_status()}
    return {"ok": False, "error": "Account not found", **gmail_status()}


def gmail_remove(email_addr: str) -> dict:
    target = str(email_addr or "").strip().lower()
    store = _load_store()
    accts = [a for a in store["accounts"] if str(a.get("email") or "").strip().lower() != target]
    active = store["active"] if any(a["email"] == store["active"] for a in accts) else (accts[0]["email"] if accts else "")
    _save_store({"active": active, "accounts": accts})
    return {"ok": True, **gmail_status()}


def gmail_login(email_addr: str, app_pass: str) -> dict:
    em = str(email_addr or "").strip()
    pw = str(app_pass or "").replace(" ", "").strip()
    if not em or not pw:
        return {"ok": False, "error": "Email and App Password required"}
    try:
        with imaplib.IMAP4_SSL("imap.gmail.com", 993, timeout=10) as imap:
            imap.login(em, pw)
        _save_cfg(em, pw)
        return {"ok": True, **gmail_status()}
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def gmail_inbox(limit: int = 25) -> dict:
    cfg = _load_cfg()
    em = str(cfg.get("email") or "").strip()
    pw = str(cfg.get("password") or "").strip()
    if not em or not pw:
        return {"ok": False, "chats": [], "error": "Not configured"}
    try:
        chats = []
        with imaplib.IMAP4_SSL("imap.gmail.com", 993, timeout=12) as imap:
            imap.login(em, pw)
            imap.select("INBOX")
            typ, data = imap.uid("search", None, "ALL")
            if typ != "OK" or not data or not data[0]:
                return {"ok": True, "chats": []}
            uids = data[0].split()[-int(limit):]
            uids.reverse()
            uid_set = b",".join(uids)
            typ2, fetched = imap.uid("fetch", uid_set, "(FLAGS BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)])")
            if typ2 != "OK":
                return {"ok": True, "chats": []}
            # Preserve newest-first order
            by_uid = {}
            for item in fetched:
                if not isinstance(item, tuple) or len(item) < 2:
                    continue
                m_uid = re.search(rb"UID\s+(\d+)", item[0])
                uid_str = m_uid.group(1).decode("ascii") if m_uid else ""
                if not uid_str:
                    continue
                is_seen = b"\\Seen" in item[0]
                hdr = email.message_from_bytes(item[1])
                frm_raw = _decode_hdr(hdr.get("From", ""))
                disp_name, addr = parseaddr(frm_raw)
                subj = _decode_hdr(hdr.get("Subject", "")) or "(No subject)"
                ts_val = _parse_date_ts(hdr.get("Date", ""))
                by_uid[uid_str] = {
                    "id": f"gm:{uid_str}",
                    "name": disp_name or addr or "Unknown",
                    "lastText": subj,
                    "replyTo": addr,
                    "subject": subj,
                    "unread": not is_seen,
                    "lastTs": ts_val,
                    "avatar": "",
                }
            for u in uids:
                us = u.decode("ascii")
                if us in by_uid:
                    chats.append(by_uid[us])
        # Fetch/load sender brand logos in parallel (cached on disk)
        unique_addrs = list({c.get("replyTo", "") for c in chats if c.get("replyTo")})
        addr_to_av: dict[str, str] = {}
        if unique_addrs:
            with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                futs = {pool.submit(_get_sender_avatar, a): a for a in unique_addrs}
                for f in concurrent.futures.as_completed(futs):
                    a = futs[f]
                    try:
                        addr_to_av[a] = f.result() or ""
                    except Exception:
                        addr_to_av[a] = ""
        for c in chats:
            c["avatar"] = addr_to_av.get(c.get("replyTo", ""), "")
        return {"ok": True, "chats": chats}
    except Exception as exc:
        return {"ok": False, "chats": [], "error": str(exc)}


def gmail_read(uid_str: str) -> dict:
    cfg = _load_cfg()
    em = str(cfg.get("email") or "").strip()
    pw = str(cfg.get("password") or "").strip()
    if not em or not pw:
        return {"ok": False, "messages": []}
    uid = uid_str[3:] if uid_str.startswith("gm:") else uid_str
    try:
        with imaplib.IMAP4_SSL("imap.gmail.com", 993, timeout=12) as imap:
            imap.login(em, pw)
            imap.select("INBOX")
            typ, data = imap.uid("fetch", uid, "(RFC822)")
            if typ != "OK" or not data or not isinstance(data[0], tuple):
                return {"ok": False, "messages": []}
            msg = email.message_from_bytes(data[0][1])
            frm_raw = _decode_hdr(msg.get("From", ""))
            disp_name, addr = parseaddr(frm_raw)
            subj = _decode_hdr(msg.get("Subject", "")) or "(No subject)"
            ts_val = _parse_date_ts(msg.get("Date", ""))
            body = _extract_body(msg) or "(Empty message)"
            raw_html = ""
            cid_map: dict[str, str] = {}
            if msg.is_multipart():
                for part in msg.walk():
                    ctype = part.get_content_type()
                    cid = str(part.get("Content-ID") or "").strip().strip("<>")
                    pl = part.get_payload(decode=True)
                    if not pl:
                        continue
                    if ctype == "text/html" and not raw_html:
                        cs = part.get_content_charset() or "utf-8"
                        raw_html = pl.decode(cs, errors="replace")
                    elif cid and ctype.startswith("image/"):
                        cid_map[cid] = f"data:{ctype};base64,{base64.b64encode(pl).decode('ascii')}"
            elif msg.get_content_type() == "text/html":
                pl = msg.get_payload(decode=True)
                if pl:
                    raw_html = pl.decode(msg.get_content_charset() or "utf-8", errors="replace")
            render_img, html_path = _render_html_email(em, uid, raw_html, cid_map)
            return {
                "ok": True,
                "chatId": f"gm:{uid}",
                "replyTo": addr,
                "subject": subj,
                "messages": [
                    {
                        "fromMe": False,
                        "sender": disp_name or addr,
                        "text": f"{subj}\n\n{body}",
                        "image": "",
                        "renderImage": render_img,
                        "htmlPath": html_path,
                        "audio": "",
                        "ts": ts_val,
                    }
                ],
            }
    except Exception as exc:
        return {"ok": False, "messages": [], "error": str(exc)}


def gmail_reply(to_addr: str, subject: str, body: str) -> dict:
    cfg = _load_cfg()
    em = str(cfg.get("email") or "").strip()
    pw = str(cfg.get("password") or "").strip()
    if not em or not pw:
        return {"ok": False, "error": "Not configured"}
    if not to_addr or not body.strip():
        return {"ok": False, "error": "Missing recipient or body"}
    try:
        m = EmailMessage()
        m["From"] = em
        m["To"] = to_addr
        m["Subject"] = subject if subject.lower().startswith("re:") else f"Re: {subject}"
        m.set_content(body.strip())
        with smtplib.SMTP_SSL("smtp.gmail.com", 465, timeout=12) as smtp:
            smtp.login(em, pw)
            smtp.send_message(m)
        return {"ok": True}
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


GMAIL_SEEN_FILE = DATA_DIR / "gmail_seen.json"


def gmail_poll_new() -> dict:
    """Check IMAP INBOX for brand-new unseen emails and push them to Jimmy Notch."""
    store = _load_store()
    accounts = [a for a in (store.get("accounts") or []) if a.get("email") and a.get("password")]
    if not accounts:
        return {"ok": True, "notified": 0}
    seen_map: dict[str, int] = {}
    if GMAIL_SEEN_FILE.exists():
        try:
            d = json.loads(GMAIL_SEEN_FILE.read_text(encoding="utf-8"))
            if isinstance(d, dict):
                seen_map = {str(k).lower(): int(v) for k, v in d.items()}
        except Exception:
            seen_map = {}

    runtime_dir = Path(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}") / "jimmy"
    runtime_dir.mkdir(parents=True, exist_ok=True)
    social_notif_path = runtime_dir / "social-notif.json"
    notified = 0
    changed = False

    for acct in accounts:
        em = str(acct.get("email") or "").strip()
        pw = str(acct.get("password") or "").strip()
        key = em.lower()
        try:
            with imaplib.IMAP4_SSL("imap.gmail.com", 993, timeout=10) as imap:
                imap.login(em, pw)
                imap.select("INBOX", readonly=True)
                typ, data = imap.uid("search", None, "ALL")
                if typ != "OK" or not data or not data[0]:
                    continue
                all_uids = [int(u) for u in data[0].split() if u.isdigit()]
                if not all_uids:
                    continue
                max_uid = max(all_uids)
                prev_uid = seen_map.get(key)
                if prev_uid is None:
                    seen_map[key] = max_uid
                    changed = True
                    continue
                if max_uid <= prev_uid:
                    continue
                typ_u, data_u = imap.uid("search", None, "UNSEEN")
                unseen_set = {int(u) for u in (data_u[0].split() if (typ_u == "OK" and data_u and data_u[0]) else []) if u.isdigit()}
                new_uids = sorted([u for u in all_uids if u > prev_uid and u in unseen_set])[-3:]
                seen_map[key] = max_uid
                changed = True
                if not new_uids:
                    continue
                uid_bytes = b",".join(str(u).encode("ascii") for u in new_uids)
                typ2, fetched = imap.uid("fetch", uid_bytes, "(BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)])")
                if typ2 != "OK":
                    continue
                for item in fetched:
                    if not isinstance(item, tuple) or len(item) < 2:
                        continue
                    m_uid = re.search(rb"UID\s+(\d+)", item[0])
                    uid_str = m_uid.group(1).decode("ascii") if m_uid else str(max_uid)
                    hdr = email.message_from_bytes(item[1])
                    frm_raw = _decode_hdr(hdr.get("From", ""))
                    disp_name, addr = parseaddr(frm_raw)
                    subj = _decode_hdr(hdr.get("Subject", "")) or "New email"
                    sender = disp_name or addr or "Gmail"
                    av = _get_sender_avatar(addr) if addr else ""
                    payload = json.dumps(
                        {
                            "ts": time.time(),
                            "notifId": f"gm:{uid_str}",
                            "platform": "Gmail",
                            "appName": "Gmail",
                            "summary": sender,
                            "sender": sender,
                            "body": subj,
                            "image": av,
                            "hasInlineReply": False,
                            "hasAction": False,
                        }
                    )
                    try:
                        social_notif_path.write_text(payload, encoding="utf-8")
                    except Exception:
                        pass
                    subprocess.run(
                        ["qs", "ipc", "-c", "jimmy", "call", "notch", "showSocial", payload],
                        stdin=subprocess.DEVNULL,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        timeout=2.5,
                    )
                    notified += 1
        except Exception:
            continue

    if changed:
        try:
            GMAIL_SEEN_FILE.write_text(json.dumps(seen_map, indent=2), encoding="utf-8")
        except Exception:
            pass
    return {"ok": True, "notified": notified}
