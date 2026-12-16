"""Cross-platform Gmail IMAP/SMTP multi-account backend for Jimmy Notch Windows (zero extra dependencies)."""
from __future__ import annotations

import concurrent.futures
import email
import html as html_mod
import imaplib
import json
import os
import re
import smtplib
import urllib.request
from email.header import decode_header
from email.message import EmailMessage
from email.utils import parseaddr, parsedate_to_datetime
from pathlib import Path

from .ai import get_data_dir

_PERSONAL_DOMAINS = {
    "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com",
    "msn.com", "yahoo.com", "yahoo.fr", "icloud.com", "me.com", "mac.com",
    "proton.me", "protonmail.com", "aol.com", "gmx.com", "yandex.com",
}


def _cfg_file() -> Path:
    return get_data_dir() / "gmail.json"


def _avatars_dir() -> Path:
    return get_data_dir() / "gmail-avatars"


def _file_url(p: Path) -> str:
    s = str(p.resolve()).replace("\\", "/")
    return f"file:///{s}" if not s.startswith("/") else f"file://{s}"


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
    av_dir = _avatars_dir()
    av_dir.mkdir(parents=True, exist_ok=True)
    safe = re.sub(r"[^a-zA-Z0-9._-]", "_", dom)
    fp = av_dir / f"{safe}.png"
    miss = av_dir / f"{safe}.miss"
    if fp.exists() and fp.stat().st_size > 200:
        return _file_url(fp)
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
            return _file_url(fp)
        miss.write_text("0", encoding="utf-8")
    except Exception:
        pass
    return ""


def _load_store() -> dict:
    cf = _cfg_file()
    raw = {}
    if cf.exists():
        try:
            raw = json.loads(cf.read_text(encoding="utf-8")) or {}
        except Exception:
            raw = {}
    if isinstance(raw.get("accounts"), list):
        accts = [a for a in raw["accounts"] if isinstance(a, dict) and a.get("email") and a.get("password")]
        active = str(raw.get("active") or "").strip()
        if not any(a["email"] == active for a in accts):
            active = accts[0]["email"] if accts else ""
        return {"active": active, "accounts": accts}
    em = str(raw.get("email") or "").strip()
    pw = str(raw.get("password") or "").strip()
    if em and pw:
        return {"active": em, "accounts": [{"email": em, "password": pw}]}
    return {"active": "", "accounts": []}


def _save_store(store: dict) -> None:
    cf = _cfg_file()
    cf.parent.mkdir(parents=True, exist_ok=True)
    cf.write_text(json.dumps(store), encoding="utf-8")
    try:
        os.chmod(cf, 0o600)
    except Exception:
        pass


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
    txt = txt.replace("\r\n", "\n").replace("\r", "\n").replace("\xa0", " ")
    lines = [re.sub(r"[ \t]{2,}", "  ", ln).strip() for ln in txt.split("\n")]
    lines = [ln for ln in lines if ln]
    return "\n".join(lines).strip()[:4500]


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
    return html_clean if (html_clean and not plain_clean) else (plain_clean or html_clean)


def gmail_status() -> dict:
    store = _load_store()
    cfg = _load_cfg()
    em = str(cfg.get("email") or "").strip()
    pw = str(cfg.get("password") or "").strip()
    accounts = [str(a.get("email") or "").strip() for a in store.get("accounts") or [] if a.get("email")]
    return {"ok": True, "connected": bool(em and pw), "email": em, "accounts": accounts}


def gmail_switch(email_addr: str) -> dict:
    target = str(email_addr or "").strip().lower()
    store = _load_store()
    for a in store["accounts"]:
        if str(a.get("email") or "").strip().lower() == target:
            store["active"] = a["email"]
            _save_store(store)
            return {**gmail_status(), "ok": True}
    return {**gmail_status(), "ok": False, "error": "Account not found"}


def gmail_remove(email_addr: str) -> dict:
    target = str(email_addr or "").strip().lower()
    store = _load_store()
    accts = [a for a in store["accounts"] if str(a.get("email") or "").strip().lower() != target]
    active = store["active"] if any(a["email"] == store["active"] for a in accts) else (accts[0]["email"] if accts else "")
    _save_store({"active": active, "accounts": accts})
    return {**gmail_status(), "ok": True}


def gmail_login(email_addr: str, app_pass: str) -> dict:
    em = str(email_addr or "").strip()
    pw = str(app_pass or "").replace(" ", "").strip()
    if not em or not pw:
        return {"ok": False, "error": "Email and App Password required"}
    try:
        with imaplib.IMAP4_SSL("imap.gmail.com", 993, timeout=10) as imap:
            imap.login(em, pw)
        _save_cfg(em, pw)
        return {**gmail_status(), "ok": True}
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
            uids = data[0].split()[-int(limit) :]
            uids.reverse()
            uid_set = b",".join(uids)
            typ2, fetched = imap.uid("fetch", uid_set, "(FLAGS BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)])")
            if typ2 != "OK":
                return {"ok": True, "chats": []}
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
        unique_addrs = list({c.get("replyTo", "") for c in chats if c.get("replyTo")})
        addr_to_av: dict[str, str] = {}
        if unique_addrs:
            with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
                futs = {pool.submit(_get_sender_avatar, a): a for a in unique_addrs}
                for f in concurrent.futures.as_completed(futs):
                    try:
                        addr_to_av[futs[f]] = f.result() or ""
                    except Exception:
                        addr_to_av[futs[f]] = ""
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
                        "renderImage": "",
                        "htmlPath": "",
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
