#!/usr/bin/env python3
"""Skill Plugin: Phase 2 Persistent SQLite Memory System
(Categories: preference, project, person, general; Deduplication; TTL Expiration; Edit/Delete/Export; Semantic Search).
"""
from __future__ import annotations

import re

from jimmy_core.db import (
    add_memory,
    edit_memory,
    export_memories,
    forget_memory,
    list_memories,
    search_memories,
)


def _parse_ttl(ttl_str: str) -> float | None:
    m = re.fullmatch(r"(\d+)\s*([smhd])", (ttl_str or "").strip().lower())
    if not m:
        return None
    val = int(m.group(1))
    unit = m.group(2)
    mult = {"s": 1, "m": 60, "h": 3600, "d": 86400}[unit]
    return float(val * mult)


def handle_memory_cmd(prompt: str) -> str | None:
    s = prompt.strip()
    low = s.lower()

    if low in ("/memory", "/memories"):
        rows = list_memories(30, include_meta=True)
        if not rows:
            return "Memory is empty. Say '/remember <fact>' or '3qel 3la <fact>'."
        return "\n".join(f"#{r['id']} [{r['category']}] {r['fact']}" for r in rows)

    m_cat = re.fullmatch(r"/memory\s+(preference|preferences|project|projects|person|people|general)", low)
    if m_cat:
        cat_raw = m_cat.group(1)
        cat_map = {"preferences": "preference", "projects": "project", "people": "person"}
        cat = cat_map.get(cat_raw, cat_raw)
        rows = list_memories(30, category=cat, include_meta=True)
        return "\n".join(f"#{r['id']} [{r['category']}] {r['fact']}" for r in rows) if rows else f"No memories in category '{cat}'."

    m_exp = re.match(r"^/memory\s+export(?:\s+(.+))?$", s, re.IGNORECASE)
    if m_exp:
        dest = (m_exp.group(1) or "").strip()
        res = export_memories(dest)
        return f"Exported {res['count']} memories to {res['path']}"

    m_edit = re.match(r"^/memory\s+edit\s+#?(\d+)\s+(.+)$", s, re.IGNORECASE | re.DOTALL)
    if m_edit:
        return edit_memory(int(m_edit.group(1)), m_edit.group(2))

    m_del = re.match(r"^/memory\s+(?:delete|rm|del)\s+(.+)$", s, re.IGNORECASE)
    if m_del:
        return forget_memory(m_del.group(1))

    m_search = re.match(r"^/memory\s+search\s+(.+)$", s, re.IGNORECASE)
    if m_search:
        q = m_search.group(1).strip()
        res = search_memories(q, limit=6)
        return res if res else f"No memory matched '{q}'."

    m_rem = re.match(
        r"^(?:/remember|remember(?:\s+that)?|3qel(?:\s+3la)?|39el(?:\s+3la)?|tqayyed|kayyed)\s+(.+)$",
        s,
        re.IGNORECASE | re.DOTALL,
    )
    if m_rem:
        body = m_rem.group(1).strip()
        ttl = None
        cat = ""
        m_ttl = re.match(r"^--ttl\s+(\d+[smhd])\s+(.+)$", body, re.IGNORECASE | re.DOTALL)
        if m_ttl:
            ttl = _parse_ttl(m_ttl.group(1))
            body = m_ttl.group(2).strip()
        m_c = re.match(r"^--cat\s+(preference|project|person|general)\s+(.+)$", body, re.IGNORECASE | re.DOTALL)
        if m_c:
            cat = m_c.group(1).lower()
            body = m_c.group(2).strip()
        return add_memory(body, category=cat, ttl_seconds=ttl)

    m_fgt = re.match(r"^/forget\s+(.+)$", s, re.IGNORECASE)
    if m_fgt:
        return forget_memory(m_fgt.group(1))

    return None


SKILL = {
    "name": "memory",
    "priority": 10,
    "level": "Safe",
    "description": "SQLite Memory v2 (categories, deduplication, TTL expiration, semantic search, edit/delete/export)",
    "run": handle_memory_cmd,
}
