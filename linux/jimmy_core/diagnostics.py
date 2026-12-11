#!/usr/bin/env python3
"""Phase 4 (#15 Command Center & #16 Searchable Timeline):
- Command Center aggregates System status, Active agents, Running tasks, AI model status,
  API quotas, Memory & KB stats, Automation status, Recent activity, and Error monitoring.
- Timeline provides a unified searchable chronological view across App activity,
  Completed AI tasks/plans, Project activity, and Important events with local privacy controls.
"""
from __future__ import annotations

import time

from .db import _connect, get_router_metrics_summary, list_memories, query_audit, query_events
from .plugins import list_plugins
from .proc import list_running_tasks
from .system import get_agents_snapshot


def get_command_center_snapshot() -> dict:
    """Unified Command Center dashboard payload."""
    agents = get_agents_snapshot()
    router = get_router_metrics_summary(limit=8)
    mems = list_memories(limit=200, include_meta=True)
    tasks = list_running_tasks()
    skills = list_plugins()
    recent_events = query_events(limit=12)

    with _connect() as conn:
        err_rows = conn.execute(
            "SELECT id, ts, cmd, engine, detail FROM events WHERE status != 'ok' ORDER BY id DESC LIMIT 8"
        ).fetchall()
        recent_errors = [dict(r) for r in err_rows]

    mem_by_cat: dict[str, int] = {}
    for m in mems:
        c = m.get("category", "general")
        mem_by_cat[c] = mem_by_cat.get(c, 0) + 1

    return {
        "ts": time.time(),
        "agents": {
            "claude": agents.get("claude", []),
            "opencode": agents.get("opencode", {}),
            "agy": agents.get("agy", {}),
            "recap": agents.get("recap", {}),
        },
        "tasks": {"running": tasks},
        "router": router,
        "memory": {
            "total": len(mems),
            "by_category": mem_by_cat,
        },
        "skills": {
            "total": len(skills),
            "enabled": sum(1 for s in skills if s.get("enabled")),
        },
        "recent_activity": recent_events[:8],
        "errors": recent_errors,
    }


def format_command_center_text() -> str:
    cc = get_command_center_snapshot()
    ag = cc["agents"]
    rt = cc["router"]
    mem = cc["memory"]
    sk = cc["skills"]
    quota = (ag.get("agy") or {}).get("quota_summary") or "Quota OK"
    lines = [
        f"Command Center · Quotas: {quota}",
        f"- Router: {rt['total_requests']} reqs · avg {rt['avg_latency_ms']} ms · ~{rt['total_tokens_est']} tok",
        f"- Memory: {mem['total']} memories",
        f"- Skills: {sk['enabled']}/{sk['total']} skills · {len(cc['tasks']['running'])} active tasks",
    ]
    if cc["errors"]:
        lines.append(f"- Recent errors: {len(cc['errors'])} (latest: {cc['errors'][0]['cmd']})")
    return "\n".join(lines)


def get_timeline(query: str = "", limit: int = 25) -> list[dict]:
    """Unified searchable timeline across App activity, Completed AI tasks, Project activity, and Security events (#16)."""
    q = (query or "").strip().lower()
    items: list[dict] = []

    with _connect() as conn:
        for r in conn.execute("SELECT id, ts, cmd, engine, level, status, detail FROM events ORDER BY ts DESC LIMIT 60").fetchall():
            kind = "project" if "project" in r["cmd"] else ("ai_task" if r["cmd"].startswith(("ask", "plan", "autopilot")) else "activity")
            entry = {
                "ts": float(r["ts"]),
                "time": time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(float(r["ts"]))),
                "kind": kind,
                "title": f"{r['cmd']} ({r['engine']})",
                "detail": r["detail"],
                "status": r["status"],
            }
            if not q or q in entry["title"].lower() or q in entry["detail"].lower() or q in kind:
                items.append(entry)

        for p in conn.execute("SELECT id, objective, status, updated_at, current_step, total_steps FROM task_plans ORDER BY updated_at DESC LIMIT 15").fetchall():
            entry = {
                "ts": float(p["updated_at"]),
                "time": time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(float(p["updated_at"]))),
                "kind": "completed_plan",
                "title": f"Plan {p['id']} [{p['status']}]",
                "detail": p["objective"],
                "status": p["status"],
            }
            if not q or q in entry["title"].lower() or q in entry["detail"].lower():
                items.append(entry)

    for a in query_audit(limit=15):
        entry = {
            "ts": float(a["ts"]),
            "time": time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(float(a["ts"]))),
            "kind": "security",
            "title": f"Security [{a['level']}] {a['action']}",
            "detail": f"{a['command']} ({a['decision']})",
            "status": a["decision"],
        }
        if not q or q in entry["title"].lower() or q in entry["detail"].lower():
            items.append(entry)

    items.sort(key=lambda x: x["ts"], reverse=True)
    return items[:limit]


def clear_timeline(older_than_sec: float = 0) -> dict:
    """Local privacy control to clear timeline history."""
    with _connect() as conn:
        if older_than_sec > 0:
            cutoff = time.time() - older_than_sec
            cur = conn.execute("DELETE FROM events WHERE ts < ?", (cutoff,))
        else:
            cur = conn.execute("DELETE FROM events")
        conn.commit()
        return {"ok": True, "deleted": cur.rowcount}
