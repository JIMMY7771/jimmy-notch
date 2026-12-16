"""AI assistant client + multi-account manager + SQLite FTS5 memory for Jimmy Notch Windows.

Supports:
- Google Gemini API keys (`AIza...`) natively via generativelanguage.googleapis.com
- OpenAI (`sk-...`), Groq (`gsk_...`), OpenRouter (`sk-or-...`), or any OpenAI-compatible URL
- Local Ollama (`http://127.0.0.1:11434/v1/chat/completions`, no key needed)
- Multiple user accounts stored in `%APPDATA%\\JimmyNotch\\ai_accounts.json` or `.env`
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
    re.compile(r"\bgsk_[A-Za-z0-9_-]{12,}\b"),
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


# --- Multi-Account AI Store ---
def _accounts_path(data_dir: Path | None = None) -> Path:
    return (data_dir or get_data_dir()) / "ai_accounts.json"


def infer_provider(api_key: str, api_url: str = "", model: str = "") -> dict[str, str]:
    k = (api_key or "").strip()
    u = (api_url or "").strip()
    m = (model or "").strip()
    if k.startswith("AIza") or "generativelanguage.googleapis.com" in u:
        return {
            "provider": "gemini",
            "api_url": u or "https://generativelanguage.googleapis.com/v1beta",
            "model": m or "gemini-2.5-flash",
            "plan": "Google Gemini API",
        }
    if k.startswith("gsk_") or "groq.com" in u:
        return {
            "provider": "openai",
            "api_url": u or "https://api.groq.com/openai/v1/chat/completions",
            "model": m or "llama-3.3-70b-versatile",
            "plan": "Groq Cloud API",
        }
    if k.startswith("sk-or-") or "openrouter.ai" in u:
        return {
            "provider": "openai",
            "api_url": u or "https://openrouter.ai/api/v1/chat/completions",
            "model": m or "google/gemini-2.5-flash",
            "plan": "OpenRouter API",
        }
    if k.lower() == "ollama" or "11434" in u:
        return {
            "provider": "openai",
            "api_url": u or "http://127.0.0.1:11434/v1/chat/completions",
            "model": m or "llama3.2",
            "plan": "Local Ollama",
        }
    return {
        "provider": "openai",
        "api_url": u or "https://api.openai.com/v1/chat/completions",
        "model": m or "gpt-4o-mini",
        "plan": "OpenAI / Compatible API",
    }


def load_ai_accounts(data_dir: Path | None = None) -> dict[str, Any]:
    fp = _accounts_path(data_dir)
    if fp.exists():
        try:
            d = json.loads(fp.read_text(encoding="utf-8"))
            if isinstance(d, dict) and isinstance(d.get("accounts"), list):
                return d
        except Exception:
            pass
    return {"active": "", "accounts": []}


def save_ai_accounts(store: dict[str, Any], data_dir: Path | None = None) -> None:
    fp = _accounts_path(data_dir)
    fp.parent.mkdir(parents=True, exist_ok=True)
    fp.write_text(json.dumps(store, indent=2), encoding="utf-8")
    try:
        os.chmod(fp, 0o600)
    except Exception:
        pass


def add_ai_account(
    label: str,
    api_key: str,
    api_url: str = "",
    model: str = "",
    data_dir: Path | None = None,
) -> dict[str, Any]:
    key = (api_key or "").strip()
    if not key and not api_url:
        return {"ok": False, "error": "API key required"}
    meta = infer_provider(key, api_url, model)
    name = (label or "").strip() or f"{meta['plan']} ({key[:6]}...)" if len(key) > 6 else (label or meta["plan"])
    store = load_ai_accounts(data_dir)
    accts = [a for a in store["accounts"] if str(a.get("email") or "").lower() != name.lower()]
    accts.append(
        {
            "id": name,
            "email": name,
            "provider": meta["provider"],
            "api_key": key if key.lower() != "ollama" else "",
            "api_url": meta["api_url"],
            "model": meta["model"],
            "plan": f"{meta['plan']} · {meta['model']}",
        }
    )
    next_store = {"active": name, "accounts": accts}
    save_ai_accounts(next_store, data_dir)
    return list_ai_accounts_public(data_dir)


def switch_ai_account(target: str, data_dir: Path | None = None) -> dict[str, Any]:
    t = (target or "").strip().lower()
    store = load_ai_accounts(data_dir)
    for a in store["accounts"]:
        em = str(a.get("email") or a.get("id") or "")
        if em.lower() == t:
            store["active"] = em
            save_ai_accounts(store, data_dir)
            return {"ok": True, "active_email": em}
    return {"ok": False, "error": "Account not found"}


def remove_ai_account(target: str, data_dir: Path | None = None) -> dict[str, Any]:
    t = (target or "").strip().lower()
    store = load_ai_accounts(data_dir)
    accts = [a for a in store["accounts"] if str(a.get("email") or a.get("id") or "").lower() != t]
    act = store.get("active") or ""
    if not any(str(a.get("email") or "") == act for a in accts):
        act = accts[0]["email"] if accts else ""
    save_ai_accounts({"active": act, "accounts": accts}, data_dir)
    return list_ai_accounts_public(data_dir)


def list_ai_accounts_public(data_dir: Path | None = None) -> dict[str, Any]:
    store = load_ai_accounts(data_dir)
    active = str(store.get("active") or "")
    pub = []
    for a in store.get("accounts") or []:
        em = str(a.get("email") or a.get("id") or "")
        is_act = em == active or (not active and not pub)
        if is_act and not active:
            active = em
        pub.append(
            {
                "id": em,
                "email": em,
                "plan": str(a.get("plan") or a.get("model") or "API Key"),
                "active": is_act,
            }
        )
    summary = f"{len(pub)} configured" if pub else "Click + Add or type /key YOUR_KEY"
    return {"ok": True, "active_email": active, "quota_summary": summary, "accounts": pub}


def _active_ai_config(data_dir: Path | None = None) -> dict[str, str]:
    store = load_ai_accounts(data_dir)
    act = str(store.get("active") or "")
    accts = store.get("accounts") or []
    chosen = next((a for a in accts if a.get("email") == act), accts[0] if accts else None)
    if chosen:
        return {
            "provider": str(chosen.get("provider") or "openai"),
            "api_key": str(chosen.get("api_key") or ""),
            "api_url": str(chosen.get("api_url") or ""),
            "model": str(chosen.get("model") or ""),
        }
    load_env(data_dir)
    env_key = os.environ.get("JIMMY_API_KEY", "").strip()
    env_url = os.environ.get("JIMMY_API_URL", "").strip()
    env_mod = os.environ.get("JIMMY_MODEL", "").strip()
    if env_key or env_url:
        meta = infer_provider(env_key, env_url, env_mod)
        return {
            "provider": meta["provider"],
            "api_key": env_key,
            "api_url": meta["api_url"],
            "model": meta["model"],
        }
    return {"provider": "openai", "api_key": "", "api_url": "", "model": ""}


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


def _ask_gemini_native(api_key: str, base_url: str, model: str, sys_prompt: str, turns: list[dict[str, str]], prompt: str) -> dict[str, Any]:
    gem_model = model if model.startswith("gemini") else "gemini-2.5-flash"
    url = f"{base_url.rstrip('/')}/models/{gem_model}:generateContent?key={api_key}"
    contents = []
    for t in turns:
        role = "model" if t["role"] == "assistant" else "user"
        contents.append({"role": role, "parts": [{"text": t["content"]}]})
    contents.append({"role": "user", "parts": [{"text": prompt}]})
    body = {
        "systemInstruction": {"parts": [{"text": sys_prompt}]},
        "contents": contents,
        "generationConfig": {"maxOutputTokens": 700},
    }
    req = urllib.request.Request(
        url,
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        data = json.loads(resp.read().decode("utf-8", errors="ignore"))
    parts = (((data.get("candidates") or [{}])[0].get("content") or {}).get("parts")) or []
    reply = "".join(str(p.get("text") or "") for p in parts).strip()
    if not reply:
        return {"ok": False, "reply": "Gemini returned an empty response."}
    return {"ok": True, "reply": reply}


def ask_ai(prompt: str, memory: MemoryStore | None = None, data_dir: Path | None = None) -> dict[str, Any]:
    """Send a chat request using the active configured account (Gemini, OpenAI, Groq, OpenRouter, or Ollama)."""
    text = (prompt or "").strip()
    if not text:
        return {"ok": False, "reply": "Empty prompt."}

    mem = memory or MemoryStore()

    if text.lower().startswith("/key "):
        rest = text[5:].strip().split()
        if len(rest) == 1:
            res = add_ai_account("", rest[0], data_dir=data_dir)
        elif len(rest) >= 2:
            res = add_ai_account(" ".join(rest[:-1]), rest[-1], data_dir=data_dir)
        else:
            return {"ok": False, "reply": "Usage: /key <YOUR_GEMINI_OR_OPENAI_KEY>"}
        if res.get("ok"):
            return {"ok": True, "reply": f"Account saved and activated ({res.get('active_email')}). Ask me anything!"}
        return {"ok": False, "reply": str(res.get("error") or "Failed to save key")}

    if text.lower().startswith("/remember "):
        fact = text[10:].strip()
        if fact:
            mem.save_note(fact)
            return {"ok": True, "reply": f"Saved to memory: {fact}"}

    if text.lower() == "/clear":
        mem.clear_turns()
        return {"ok": True, "reply": "Conversation cleared."}

    cfg = _active_ai_config(data_dir)
    api_key = cfg["api_key"]
    api_url = cfg["api_url"]
    model = cfg["model"]

    if not api_key and "127.0.0.1" not in api_url and "localhost" not in api_url:
        return {
            "ok": False,
            "reply": "No AI key configured yet. Click the Accounts button (+ Add) or type `/key YOUR_GEMINI_OR_OPENAI_KEY` right here.",
        }

    notes = mem.search_notes(text)
    sys_prompt = "You are Jimmy Notch, a fast, concise Windows desktop assistant. Keep replies short and practical."
    if notes:
        sys_prompt += "\nRelevant saved memory:\n- " + "\n- ".join(notes)

    history = mem.recent_turns(limit=6)
    try:
        if cfg["provider"] == "gemini":
            out = _ask_gemini_native(api_key, api_url, model, sys_prompt, history, text)
        else:
            messages = [{"role": "system", "content": sys_prompt}, *history, {"role": "user", "content": text}]
            payload = json.dumps({"model": model, "messages": messages, "max_tokens": 700}).encode("utf-8")
            headers = {"Content-Type": "application/json"}
            if api_key:
                headers["Authorization"] = f"Bearer {api_key}"
            req = urllib.request.Request(api_url, data=payload, headers=headers, method="POST")
            with urllib.request.urlopen(req, timeout=30) as resp:
                data = json.loads(resp.read().decode("utf-8", errors="ignore"))
            reply = (data.get("choices", [{}])[0].get("message", {}).get("content", "")).strip()
            out = {"ok": bool(reply), "reply": reply or "Model returned an empty response."}

        if out["ok"]:
            mem.add_turn("user", text)
            mem.add_turn("assistant", out["reply"])
        return out
    except urllib.error.HTTPError as e:
        body = redact_secrets(e.read().decode("utf-8", errors="ignore")[:220])
        return {"ok": False, "reply": f"HTTP {e.code}: {body}"}
    except Exception as e:
        return {"ok": False, "reply": f"AI error: {redact_secrets(str(e))}"}
