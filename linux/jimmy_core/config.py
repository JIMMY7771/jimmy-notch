#!/usr/bin/env python3
"""Centralized Configuration, Secret Redaction, and Signal Handling for Jimmy AI."""
from __future__ import annotations

import json
import os
import re
import signal
import sys
from pathlib import Path

BASE_DIR = Path.home() / ".config" / "quickshell" / "jimmy"
PLUGINS_DIR = BASE_DIR / "plugins"
DATA_DIR = Path.home() / ".local" / "share" / "jimmy"
ENV_FILE = DATA_DIR / ".env"


def _load_dotenv():
    """Load secrets from ~/.local/share/jimmy/.env enforcing strict 0600 file permissions."""
    if not ENV_FILE.exists():
        return
    try:
        ENV_FILE.chmod(0o600)
        for line in ENV_FILE.read_text(encoding="utf-8", errors="ignore").splitlines():
            s = line.strip()
            if not s or s.startswith("#") or "=" not in s:
                continue
            k, _, v = s.partition("=")
            os.environ.setdefault(k.strip(), v.strip().strip("'\""))
    except Exception:
        pass


_load_dotenv()


def _get_secret(key_name: str, default: str = "") -> str:
    """Retrieve secret from environment (.env loaded), system keyring, or fallback default."""
    val = os.environ.get(key_name)
    if val:
        return val.strip()
    try:
        import keyring
        kr_val = keyring.get_password("jimmy", key_name)
        if kr_val:
            return kr_val.strip()
    except Exception:
        pass
    return default


OMNIROUTE_URL = _get_secret("JIMMY_API_URL", "http://127.0.0.1:20128/v1/chat/completions")
OMNIROUTE_KEY = _get_secret("JIMMY_API_KEY", "")

PREFS_SCHEMA = {
    "minimalMode": (bool, False),
    "reducedAnimation": (bool, False),
    "pageIdx": (int, 0, 0, 12),
    "engineIdx": (int, 0, 0, 4),
    "modelIdx": (int, 0, 0, 10),
    "ttsOn": (bool, False),
    "langIdx": (int, 0, 0, 3),
    "notifVolume": (int, 35, 0, 100),
    "notifMuted": (bool, False),
    "dnd": (bool, False),
    "autoHide": (bool, False),
    "hoverDelayMs": (int, 240, 0, 1200),
}


def validate_prefs(raw: dict) -> dict:
    """Validate and clamp prefs.json against strict schema defaults."""
    clean = {}
    src = raw if isinstance(raw, dict) else {}
    for key, spec in PREFS_SCHEMA.items():
        typ, default = spec[0], spec[1]
        val = src.get(key, default)
        if typ is bool:
            clean[key] = bool(val) if isinstance(val, bool) else default
        elif typ is int:
            try:
                iv = int(val) if not isinstance(val, bool) else default
                lo, hi = spec[2], spec[3]
                clean[key] = max(lo, min(hi, iv))
            except Exception:
                clean[key] = default
    return clean
BACKUPS_DIR = DATA_DIR / "backups"
BACKUP_MANIFEST = BACKUPS_DIR / "manifest.json"
CACHE_DIR = Path.home() / ".cache" / "jimmy"

DB_FILE = DATA_DIR / "jimmy.db"
SHELF_FILE = DATA_DIR / "shelf.json"
PINS_FILE = DATA_DIR / "pins.json"
VOICE_VENV_PY = DATA_DIR / "voice-venv" / "bin" / "python"
MEMORY_FILE = DATA_DIR / "memory.md"
PREFS_FILE = DATA_DIR / "prefs.json"
FLOW_FILE = DATA_DIR / "flow.json"
RECAP_FILE = DATA_DIR / "recap.json"
WA_API_CFG_FILE = DATA_DIR / "whatsapp_api.json"
ACTIVITY_FILE = DATA_DIR / "activity.log"

FX_CACHE = CACHE_DIR / "fx.json"
LYRICS_DIR = CACHE_DIR / "lyrics"

RUNTIME_DIR = Path(f"/run/user/{os.getuid()}/jimmy")
POWER_FILE = RUNTIME_DIR / "power-pending.json"
TTS_FILE = RUNTIME_DIR / "tts.mp3"
TTS_PID = RUNTIME_DIR / "tts.pid"
SCREEN_FILE = RUNTIME_DIR / "screen.png"

_ACTIVE_CHILD = None

_SECRET_PATTERNS = [
    re.compile(r"\bsk-[A-Za-z0-9_-]{12,}\b"),
    re.compile(r"\bAIza[0-9A-Za-z_-]{20,}\b"),
    re.compile(r"\bgh[pousr]_[A-Za-z0-9_]{20,}\b"),
    re.compile(r"(?i)(Bearer\s+)[A-Za-z0-9._-]{12,}"),
    re.compile(r"(?i)(api[_-]?key|token|secret|password)\s*[:=]\s*['\"]?[A-Za-z0-9._-]{10,}['\"]?"),
]


def redact_secrets(text: str) -> str:
    """Strip API keys, Bearer tokens, and secrets before writing to logs or audit tables."""
    if not text:
        return ""
    out = str(text)
    if OMNIROUTE_KEY and len(OMNIROUTE_KEY) > 8 and OMNIROUTE_KEY in out:
        out = out.replace(OMNIROUTE_KEY, "sk-***REDACTED***")
    for pat in _SECRET_PATTERNS:
        out = pat.sub("[REDACTED_SECRET]", out)
    return out


def set_active_child(proc):
    global _ACTIVE_CHILD
    _ACTIVE_CHILD = proc


def kill_active_child(*_args):
    global _ACTIVE_CHILD
    p = _ACTIVE_CHILD
    if p is not None and p.poll() is None:
        try:
            os.killpg(p.pid, signal.SIGTERM)
        except Exception:
            try:
                p.terminate()
            except Exception:
                pass
    sys.exit(0)


def install_signal_handlers():
    signal.signal(signal.SIGTERM, kill_active_child)
    signal.signal(signal.SIGINT, kill_active_child)


def emit(obj: dict):
    from .ipc import ipc_emit
    ipc_emit(obj)


def format_size(size_bytes: int) -> str:
    if size_bytes < 1024:
        return f"{size_bytes} B"
    if size_bytes < 1024 * 1024:
        return f"{size_bytes / 1024:.0f} KB"
    if size_bytes < 1024 * 1024 * 1024:
        return f"{size_bytes / (1024 * 1024):.1f} MB"
    return f"{size_bytes / (1024 * 1024 * 1024):.1f} GB"
