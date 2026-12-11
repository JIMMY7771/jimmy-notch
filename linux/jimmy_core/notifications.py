#!/usr/bin/env python3
"""Feature 4: Persistent Notification Center History (SQLite Ring Buffer, max 50 items)."""
from __future__ import annotations

import hashlib
import json
import os
import secrets
import time

from .config import DATA_DIR, redact_secrets
from .db import _connect

SOCIAL_PIN_FILE = DATA_DIR / "social_pin.json"


def _ensure_notif_table(conn):
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS notifications_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts REAL NOT NULL,
            kind TEXT NOT NULL DEFAULT 'info',
            platform TEXT NOT NULL DEFAULT 'Jimmy',
            title TEXT NOT NULL,
            body TEXT NOT NULL DEFAULT '',
            icon TEXT NOT NULL DEFAULT 'notifications',
            accent TEXT NOT NULL DEFAULT '#bd95ff',
            notif_id TEXT NOT NULL DEFAULT '',
            sender TEXT NOT NULL DEFAULT '',
            has_inline_reply INTEGER NOT NULL DEFAULT 0,
            is_read INTEGER NOT NULL DEFAULT 0
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_notifs_ts ON notifications_history(ts DESC)")


def log_notification(
    title: str,
    body: str = "",
    kind: str = "info",
    platform: str = "Jimmy",
    icon: str = "notifications",
    accent: str = "#bd95ff",
    notif_id: str = "",
    sender: str = "",
    has_inline_reply: bool = False,
) -> dict:
    clean_title = redact_secrets((title or "").strip())[:120]
    clean_body = redact_secrets((body or "").strip())[:240]
    if not clean_title:
        return {"ok": False, "error": "Empty title"}
    now = time.time()
    with _connect() as conn:
        _ensure_notif_table(conn)
        # Avoid back-to-back duplicate logging within 3 seconds
        prev = conn.execute(
            "SELECT id, ts, title, body FROM notifications_history ORDER BY id DESC LIMIT 1"
        ).fetchone()
        if prev and (now - float(prev["ts"])) < 3.0 and prev["title"] == clean_title and prev["body"] == clean_body:
            return {"ok": True, "id": int(prev["id"]), "dedup": True}
        cur = conn.execute(
            """INSERT INTO notifications_history(ts, kind, platform, title, body, icon, accent, notif_id, sender, has_inline_reply, is_read)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)""",
            (now, kind, platform[:32], clean_title, clean_body, icon[:32], accent[:16], str(notif_id)[:64], sender[:64], 1 if has_inline_reply else 0),
        )
        # Keep ring buffer compact (max 50 items)
        conn.execute(
            "DELETE FROM notifications_history WHERE id NOT IN (SELECT id FROM notifications_history ORDER BY id DESC LIMIT 50)"
        )
        conn.commit()
        return {"ok": True, "id": int(cur.lastrowid)}


def _rel_time(ts: float) -> str:
    d = max(0, int(time.time() - ts))
    if d < 60:
        return "now"
    if d < 3600:
        return f"{d // 60}m"
    if d < 86400:
        return f"{d // 3600}h"
    return f"{d // 86400}d"


def list_notifications(limit: int = 25) -> dict:
    with _connect() as conn:
        _ensure_notif_table(conn)
        rows = conn.execute(
            "SELECT * FROM notifications_history ORDER BY ts DESC LIMIT ?",
            (int(limit),),
        ).fetchall()
        unread = conn.execute("SELECT COUNT(*) FROM notifications_history WHERE is_read = 0").fetchone()[0]
    items = []
    for r in rows:
        d = dict(r)
        d["relTime"] = _rel_time(float(d["ts"]))
        d["hasInlineReply"] = bool(d.get("has_inline_reply"))
        d["isRead"] = bool(d.get("is_read"))
        items.append(d)
    return {"items": items, "unread": int(unread)}


def mark_all_notifications_read() -> dict:
    with _connect() as conn:
        _ensure_notif_table(conn)
        conn.execute("UPDATE notifications_history SET is_read = 1 WHERE is_read = 0")
        conn.commit()
    return {"ok": True, "unread": 0}


def clear_notifications() -> dict:
    with _connect() as conn:
        _ensure_notif_table(conn)
        cur = conn.execute("DELETE FROM notifications_history")
        conn.commit()
    return {"ok": True, "deleted": cur.rowcount}


def delete_notification(row_id: int) -> dict:
    with _connect() as conn:
        _ensure_notif_table(conn)
        cur = conn.execute("DELETE FROM notifications_history WHERE id = ?", (int(row_id),))
        conn.commit()
    return {"ok": True, "deleted": cur.rowcount}


def social_pin_status() -> dict:
    if not SOCIAL_PIN_FILE.exists() or SOCIAL_PIN_FILE.stat().st_size == 0:
        return {"hasPin": False, "pinLen": 4}
    try:
        data = json.loads(SOCIAL_PIN_FILE.read_text(encoding="utf-8"))
        return {"hasPin": True, "pinLen": int(data.get("len") or 4)}
    except Exception:
        return {"hasPin": True, "pinLen": 4}


def social_pin_set(pin: str) -> dict:
    code = str(pin or "").strip()
    if not code.isdigit() or len(code) < 4:
        return {"ok": False, "error": "Use at least 4 digits (0-9)"}
    salt = secrets.token_hex(16)
    digest = hashlib.sha256(f"{salt}:{code}".encode("utf-8")).hexdigest()
    SOCIAL_PIN_FILE.parent.mkdir(parents=True, exist_ok=True)
    SOCIAL_PIN_FILE.write_text(json.dumps({"salt": salt, "hash": digest, "len": len(code)}), encoding="utf-8")
    os.chmod(SOCIAL_PIN_FILE, 0o600)
    return {"ok": True, "pinLen": len(code)}


def social_pin_verify(pin: str) -> dict:
    if not SOCIAL_PIN_FILE.exists():
        return {"ok": False, "error": "No PIN set"}
    try:
        data = json.loads(SOCIAL_PIN_FILE.read_text(encoding="utf-8"))
        salt = str(data.get("salt") or "")
        expected = str(data.get("hash") or "")
        got = hashlib.sha256(f"{salt}:{str(pin or '').strip()}".encode("utf-8")).hexdigest()
        return {"ok": secrets.compare_digest(got, expected)}
    except Exception:
        return {"ok": False, "error": "Invalid PIN store"}
