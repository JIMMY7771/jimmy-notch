"""AI assistant client + local SQLite FTS5 memory for Jimmy Notch Windows.

Reads configuration from %APPDATA%\\JimmyNotch\\.env (or ~/.local/share/jimmy-notch/.env on Linux):
  JIMMY_API_URL=https://api.openai.com/v1/chat/completions
  JIMMY_API_KEY=sk-...
  JIMMY_MODEL=gpt-4o-mini
"""
from __future__ import annotations

import json
import os
import re
import sqlite3
import sys
import time
import urllib.error
import urllib.request
from contextlib import contextmanager
from pathlib import Path
from typing import Any

_SECRET_PATTERNS = [
    re.compile(r"\bsk-[A-Za-z0-9_-]{12,}\b"),
    re.compile(r"\bAIza[0-9A-Za-z_-]{20,}\b"),
    re.compile(r"(?i)(Bearer\s+)[A-Za-z0-9._-]{12,}"),
]


def get_data_dir() -> Path:
    if sys.platform == "win32":
        base = Path(os.environ.get("APPDATA") or Path.home() / "AppData" / "Roaming")
        d = base / "JimmyNotch"
    else:
        d = Path.home() / ".local" / "share" / "jimmy-notch"
    d.mkdir(parents=True, exist_ok=True)
    return d


def load_env(data_dir: Path | None = None) -> dict[str, str]:
    d = data_dir or get_data_dir()
    env_file = d / ".env"
    loaded: dict[str, str] = {}
    if env_file.exists():
        for line in env_file.read_text(encoding="utf-8", errors="ignore").splitlines():
            s = line.strip()
            if not s or s.startswith("#") or "=" not in s:
                continue
            k, _, v = s.partition("=")
            k, v = k.strip(), v.strip().strip("'\"")
            loaded[k] = v
            os.environ.setdefault(k, v)
    return loaded


def redact_secrets(text: str) -> str:
    out = str(text or "")
    for pat in _SECRET_PATTERNS:
        out = pat.sub("[REDACTED]", out)
    return out


class MemoryStore:
    """Lightweight SQLite + FTS5 memory store for chat history & facts."""

    def __init__(self, db_path: Path | None = None):
        self.db_path = db_path or (get_data_dir() / "jimmy.db")
        self._init_db()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=5.0)
        conn.row_factory = sqlite3.Row
        return conn

    @contextmanager
    def _conn(self):
        # `with sqlite3.connect(...)` commits but never closes; Windows can't delete an open file.
        conn = self._connect()
        try:
            with conn:
                yield conn
        finally:
            conn.close()

    def _init_db(self) -> None:
        with self._conn() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS turns (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    ts REAL NOT NULL,
                    role TEXT NOT NULL,
                    content TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS notes (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    ts REAL NOT NULL,
                    fact TEXT NOT NULL
                );
                CREATE VIRTUAL TABLE IF NOT EXISTS notes_fts USING fts5(
                    fact, content='notes', content_rowid='id'
                );
                CREATE TRIGGER IF NOT EXISTS notes_ai AFTER INSERT ON notes BEGIN
                    INSERT INTO notes_fts(rowid, fact) VALUES (new.id, new.fact);
                END;
                CREATE TRIGGER IF NOT EXISTS notes_ad AFTER DELETE ON notes BEGIN
                    INSERT INTO notes_fts(notes_fts, rowid, fact) VALUES('delete', old.id, old.fact);
                END;
                """
            )

    def add_turn(self, role: str, content: str) -> None:
        clean = redact_secrets(content).strip()[:4000]
        if not clean:
            return
        with self._conn() as conn:
            conn.execute("INSERT INTO turns(ts, role, content) VALUES (?, ?, ?)", (time.time(), role, clean))

    def recent_turns(self, limit: int = 8) -> list[dict[str, str]]:
        with self._conn() as conn:
            rows = conn.execute(
                "SELECT role, content FROM turns ORDER BY id DESC LIMIT ?", (limit,)
            ).fetchall()
        return [{"role": r["role"], "content": r["content"]} for r in reversed(rows)]

    def clear_turns(self) -> None:
        with self._conn() as conn:
            conn.execute("DELETE FROM turns")

    def save_note(self, fact: str) -> None:
        clean = redact_secrets(fact).strip()[:1000]
        if not clean:
            return
        with self._conn() as conn:
            conn.execute("INSERT INTO notes(ts, fact) VALUES (?, ?)", (time.time(), clean))

    def search_notes(self, query: str, limit: int = 4) -> list[str]:
        tokens = [re.sub(r"[^a-zA-Z0-9_]", "", t) for t in query.split()]
        tokens = [t for t in tokens if len(t) >= 2][:6]
        if not tokens:
            return []
        fts_q = " OR ".join(f'"{t}"*' for t in tokens)
        try:
            with self._conn() as conn:
                rows = conn.execute(
                    "SELECT n.fact FROM notes_fts f JOIN notes n ON n.id = f.rowid "
                    "WHERE notes_fts MATCH ? ORDER BY rank LIMIT ?",
                    (fts_q, limit),
                ).fetchall()
            return [r["fact"] for r in rows]
        except Exception:
            return []


def ask_ai(prompt: str, memory: MemoryStore | None = None) -> dict[str, Any]:
    """Send a chat completion request to any OpenAI-compatible endpoint."""
    load_env()
    text = (prompt or "").strip()
    if not text:
        return {"ok": False, "reply": "Empty prompt."}

    mem = memory or MemoryStore()

    # Local memory shortcut: "/remember <fact>"
    if text.lower().startswith("/remember "):
        fact = text[10:].strip()
        if fact:
            mem.save_note(fact)
            return {"ok": True, "reply": f"Saved to memory: {fact}"}

    if text.lower() == "/clear":
        mem.clear_turns()
        return {"ok": True, "reply": "Conversation cleared."}

    api_url = os.environ.get("JIMMY_API_URL", "http://127.0.0.1:20128/v1/chat/completions").strip()
    api_key = os.environ.get("JIMMY_API_KEY", "").strip()
    model = os.environ.get("JIMMY_MODEL", "gpt-4o-mini").strip()

    if not api_key and "127.0.0.1" not in api_url and "localhost" not in api_url:
        env_path = get_data_dir() / ".env"
        return {
            "ok": False,
            "reply": f"Configure JIMMY_API_URL & JIMMY_API_KEY in {env_path}",
        }

    notes = mem.search_notes(text)
    sys_prompt = "You are Jimmy Notch, a fast, concise Windows desktop assistant. Keep replies short and practical."
    if notes:
        sys_prompt += "\nRelevant saved memory:\n- " + "\n- ".join(notes)

    messages = [{"role": "system", "content": sys_prompt}]
    messages.extend(mem.recent_turns(limit=6))
    messages.append({"role": "user", "content": text})

    payload = json.dumps({"model": model, "messages": messages, "max_tokens": 600}).encode("utf-8")
    headers = {"Content-Type": "application/json"}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"

    req = urllib.request.Request(api_url, data=payload, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.loads(resp.read().decode("utf-8", errors="ignore"))
        reply = (
            data.get("choices", [{}])[0]
            .get("message", {})
            .get("content", "")
            .strip()
        )
        if not reply:
            return {"ok": False, "reply": "Model returned an empty response."}
        mem.add_turn("user", text)
        mem.add_turn("assistant", reply)
        return {"ok": True, "reply": reply}
    except urllib.error.HTTPError as e:
        body = redact_secrets(e.read().decode("utf-8", errors="ignore")[:220])
        return {"ok": False, "reply": f"HTTP {e.code}: {body}"}
    except Exception as e:
        return {"ok": False, "reply": f"AI error: {redact_secrets(str(e))}"}
