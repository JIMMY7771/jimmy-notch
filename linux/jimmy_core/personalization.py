#!/usr/bin/env python3
"""Phase 5 (#20) Advanced Personalization:
- Personality modes: default (warm Darija), concise (lazy senior dev ponytail), coach (step-by-step), professional
- Languages: darija (Latin Arabizi), english, french
- Voice customization (voice name & rate)
- Quiet mode & Focus mode
- User-defined command shortcuts / aliases.
"""
from __future__ import annotations

import json

from .config import DATA_DIR
from .db import log_event

PERSONALIZATION_FILE = DATA_DIR / "personalization.json"

DEFAULT_PERSONALIZATION = {
    "personality": "default",  # "default" | "concise" | "coach" | "professional"
    "language": "darija",      # "darija" | "english" | "french"
    "voice": "ar-MA-JamalNeural",
    "voice_rate": "+0%",
    "quiet_mode": False,
    "focus_mode": False,
    "reduced_animation": False,
    "prefer_local_stt": False,
    "shortcuts": {
        "/gs": "/project status",
        "/cc": "/center",
        "/tl": "/timeline",
        "/p": "/plugins",
    },
}

PERSONALITY_PROMPTS = {
    "default": "Be warm and practical, with light humor when it fits (one short joke max, never forced).",
    "concise": "Ponytail senior dev mode: ultra-concise, 1-2 lines max, zero fluff, smallest complete answer.",
    "coach": "Explain step-by-step clearly like a patient senior mentor with concrete examples.",
    "professional": "Use a crisp, structured, executive engineering tone.",
}

LANGUAGE_PROMPTS = {
    "darija": (
        "When answering in Moroccan Darija, write EXCLUSIVELY in Latin characters (Arabizi like 3, 7, 9, e.g. kifach, mzyan, bghit). "
        "STRICT RULE: NEVER use Arabic script (not even one Arabic character U+0600-U+06FF) and NEVER use Fusha."
    ),
    "english": "Answer in clear, natural English.",
    "french": "Answer in clear, natural French.",
}


def get_personalization() -> dict:
    cfg = dict(DEFAULT_PERSONALIZATION)
    cfg["shortcuts"] = dict(DEFAULT_PERSONALIZATION["shortcuts"])
    if PERSONALIZATION_FILE.exists():
        try:
            disk = json.loads(PERSONALIZATION_FILE.read_text(encoding="utf-8"))
            if isinstance(disk, dict):
                sc = disk.get("shortcuts")
                cfg.update(disk)
                if isinstance(sc, dict):
                    merged_sc = dict(DEFAULT_PERSONALIZATION["shortcuts"])
                    merged_sc.update(sc)
                    cfg["shortcuts"] = merged_sc
        except Exception:
            pass
    return cfg


def update_personalization(patch: dict) -> dict:
    cfg = get_personalization()
    if "shortcuts" in patch and isinstance(patch["shortcuts"], dict):
        cfg["shortcuts"].update(patch["shortcuts"])
        patch = {k: v for k, v in patch.items() if k != "shortcuts"}
    cfg.update(patch)
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    tmp = PERSONALIZATION_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(PERSONALIZATION_FILE)
    log_event("personalization-set", json.dumps(patch, ensure_ascii=False), engine="personalization", level="Safe")
    return cfg


def expand_user_shortcut(prompt: str) -> str:
    """Expand user-defined shortcut aliases (e.g. '/gs' -> '/project status')."""
    s = (prompt or "").strip()
    if not s:
        return s
    cfg = get_personalization()
    shortcuts = cfg.get("shortcuts") or {}
    parts = s.split(None, 1)
    head = parts[0].lower()
    if head in shortcuts:
        target = shortcuts[head]
        return f"{target} {parts[1]}".strip() if len(parts) > 1 else target
    return s


def build_personalized_instructions() -> str:
    cfg = get_personalization()
    pers = PERSONALITY_PROMPTS.get(cfg.get("personality", "default"), PERSONALITY_PROMPTS["default"])
    lang = LANGUAGE_PROMPTS.get(cfg.get("language", "darija"), LANGUAGE_PROMPTS["darija"])
    focus = " Focus mode is ON: keep answers ultra-focused and direct." if cfg.get("focus_mode") else ""
    return f"{lang} {pers}{focus}"
