#!/usr/bin/env python3
"""Phase 3 (#8) Skills & Plugins System:
- Modular skill architecture with Skill Manifest (name, version, category, permissions, description, enabled)
- Skill Activation / Deactivation persisted in ~/.local/share/jimmy/skills_state.json
- Skill Discovery & Error Isolation (faulty skills never crash core).
"""
from __future__ import annotations

import importlib.util
import json
import time
from dataclasses import dataclass
from typing import Callable

from .config import DATA_DIR, PLUGINS_DIR
from .db import log_event

SKILLS_STATE_FILE = DATA_DIR / "skills_state.json"


@dataclass
class SkillPlugin:
    name: str
    priority: int
    level: str  # "Safe" | "Normal" | "Sensitive" | "Critical"
    handler: Callable[[str], str | None]
    description: str = ""
    version: str = "1.0.0"
    category: str = "core"
    permissions: list[str] | None = None


_REGISTRY: list[SkillPlugin] = []
_LOADED = False


def _load_skills_state() -> dict[str, bool]:
    if not SKILLS_STATE_FILE.exists():
        return {}
    try:
        data = json.loads(SKILLS_STATE_FILE.read_text(encoding="utf-8"))
        return {str(k): bool(v) for k, v in data.items()} if isinstance(data, dict) else {}
    except Exception:
        return {}


def _save_skills_state(state: dict[str, bool]):
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    tmp = SKILLS_STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(SKILLS_STATE_FILE)


def is_skill_enabled(name: str) -> bool:
    st = _load_skills_state()
    return st.get(name, True)


def set_skill_enabled(name: str, enabled: bool) -> dict:
    load_all_plugins()
    known = {p.name for p in _REGISTRY}
    if name not in known:
        return {"ok": False, "error": f"Skill '{name}' not found. Known: {', '.join(sorted(known))}"}
    st = _load_skills_state()
    st[name] = bool(enabled)
    _save_skills_state(st)
    log_event("skill-toggle", f"{name} enabled={enabled}", engine="plugins", level="Safe")
    return {"ok": True, "name": name, "enabled": bool(enabled)}


def register_skill(
    name: str,
    handler: Callable[[str], str | None],
    priority: int = 50,
    level: str = "Safe",
    description: str = "",
    version: str = "1.0.0",
    category: str = "core",
    permissions: list[str] | None = None,
):
    from .security import LEVEL_ALIASES
    global _REGISTRY
    raw_lvl = str(level).strip()
    norm_level = LEVEL_ALIASES.get(raw_lvl.lower(), LEVEL_ALIASES.get(raw_lvl, "Safe"))
    _REGISTRY = [p for p in _REGISTRY if p.name != name]
    _REGISTRY.append(
        SkillPlugin(
            name=name,
            priority=priority,
            level=norm_level,
            handler=handler,
            description=description,
            version=version,
            category=category,
            permissions=permissions or ["local"],
        )
    )
    _REGISTRY.sort(key=lambda p: p.priority)


def load_all_plugins(force: bool = False) -> list[SkillPlugin]:
    global _LOADED
    if _LOADED and not force:
        return _REGISTRY
    _LOADED = True
    PLUGINS_DIR.mkdir(parents=True, exist_ok=True)
    for py_file in sorted(PLUGINS_DIR.glob("*.py")):
        if py_file.name.startswith("_"):
            continue
        mod_name = f"jimmy_plugin_{py_file.stem}"
        try:
            spec = importlib.util.spec_from_file_location(mod_name, str(py_file))
            if spec and spec.loader:
                mod = importlib.util.module_from_spec(spec)
                spec.loader.exec_module(mod)
                if hasattr(mod, "register"):
                    mod.register(register_skill)
                elif hasattr(mod, "SKILL") and isinstance(mod.SKILL, dict):
                    sk = mod.SKILL
                    register_skill(
                        name=str(sk.get("name") or py_file.stem),
                        handler=sk["run"],
                        priority=int(sk.get("priority", 50)),
                        level=str(sk.get("level", "Safe")),
                        description=str(sk.get("description", "")),
                        version=str(sk.get("version", "1.0.0")),
                        category=str(sk.get("category", "skill")),
                        permissions=list(sk.get("permissions") or ["local"]),
                    )
        except Exception as exc:
            log_event("plugin-load-err", f"{py_file.name}: {exc}", engine="plugins", level="Safe", status="err")
    return _REGISTRY


def list_plugins() -> list[dict]:
    load_all_plugins()
    st = _load_skills_state()
    return [
        {
            "name": p.name,
            "version": p.version,
            "category": p.category,
            "priority": p.priority,
            "level": p.level,
            "permissions": p.permissions or ["local"],
            "enabled": st.get(p.name, True),
            "description": p.description,
        }
        for p in _REGISTRY
    ]


def dispatch_plugin(prompt: str) -> tuple[str | None, SkillPlugin | None]:
    """Run prompt against enabled skill plugins in priority order with strict error isolation."""
    load_all_plugins()
    st = _load_skills_state()
    t0 = time.time()
    for plugin in _REGISTRY:
        if not st.get(plugin.name, True):
            continue
        try:
            res = plugin.handler(prompt)
            if res is not None:
                ms = int((time.time() - t0) * 1000)
                log_event(f"skill:{plugin.name}", prompt, engine="plugin", level=plugin.level, status="ok", latency_ms=ms)
                return res, plugin
        except Exception as exc:
            log_event(f"skill:{plugin.name}", f"isolated-err: {exc}", engine="plugin", level=plugin.level, status="err")
    return None, None
