"""Local calendar agenda storage (~/.local/share/jimmy/agenda.json)."""
from __future__ import annotations

import json
import re
import uuid
from pathlib import Path

AGENDA_FILE = Path.home() / ".local/share/jimmy/agenda.json"


def _load() -> list[dict]:
    if not AGENDA_FILE.exists():
        return []
    try:
        data = json.loads(AGENDA_FILE.read_text(encoding="utf-8"))
        return data if isinstance(data, list) else []
    except Exception:
        return []


def _save(events: list[dict]) -> None:
    AGENDA_FILE.parent.mkdir(parents=True, exist_ok=True)
    tmp = AGENDA_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(events, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(AGENDA_FILE)


def _sorted(events: list[dict]) -> list[dict]:
    return sorted(events, key=lambda e: (str(e.get("date", "")), str(e.get("time", "") or "99:99"), str(e.get("title", ""))))


def agenda_list() -> dict:
    return {"ok": True, "events": _sorted(_load())}


def agenda_add(date: str, text: str) -> dict:
    raw = (text or "").strip()
    if not raw or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", (date or "").strip()):
        return {"ok": False, "error": "invalid date or text"}
    m = re.match(r"^(\d{1,2}:\d{2})\s+(.+)$", raw)
    if m:
        hh, mm = m.group(1).split(":")
        t_str = f"{int(hh):02d}:{int(mm):02d}"
        title = m.group(2).strip()
    else:
        t_str = ""
        title = raw
    ev = {"id": uuid.uuid4().hex[:8], "date": date.strip(), "time": t_str, "title": title}
    events = _load()
    events.append(ev)
    events = _sorted(events)
    _save(events)
    return {"ok": True, "event": ev, "events": events}


def agenda_del(event_id: str) -> dict:
    eid = (event_id or "").strip()
    events = [e for e in _load() if str(e.get("id", "")) != eid]
    events = _sorted(events)
    _save(events)
    return {"ok": True, "events": events}
