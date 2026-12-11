#!/usr/bin/env python3
"""Skill Plugin: Coding Assistant & Project Awareness (#8 & #10)."""
from __future__ import annotations

import re

from jimmy_core.projects import (
    create_dev_environment,
    diagnose_terminal_error,
    inspect_project,
    list_all_projects,
)


def handle_coding_project(prompt: str) -> str | None:
    s = prompt.strip()
    low = s.lower()

    if low in ("/project", "/project status", "/proj"):
        info = inspect_project()
        if not info.get("found"):
            return info.get("error", "No project found.")
        g = info.get("git") or {}
        git_str = f"branch:{g.get('branch','n/a')} ({g.get('modified_count',0)} modified) · last: {g.get('last_commit','n/a')}" if g.get("is_git") else "not a git repo"
        exts = ", ".join(f"{k}({v})" for k, v in (info.get("top_extensions") or []))
        deps = ", ".join(f"{k}: {len(v)} pkgs" for k, v in (info.get("dependencies") or {}).items()) or "none detected"
        return (
            f"Project: {info['name']} ({info['path']})\n"
            f"- Files: {info['file_count']} [{exts}]\n"
            f"- Git: {git_str}\n"
            f"- Dependencies: {deps}"
            + (f"\n- README: {info['readme_excerpt'][:160]}" if info.get("readme_excerpt") else "")
        )

    if low in ("/projects", "/project list"):
        projs = list_all_projects()
        if not projs:
            return "No projects in ~/Projects."
        return "Projects in ~/Projects:\n" + "\n".join(
            f"- {p['name']} [{p['branch'] or 'no-git'}] ({p['modified']} dirty) {p['last_commit']}" for p in projs
        )

    m_insp = re.match(r"^/project\s+inspect\s+(.+)$", s, re.IGNORECASE)
    if m_insp:
        info = inspect_project(m_insp.group(1).strip())
        if not info.get("found"):
            return info.get("error", "Project not found.")
        return f"Project {info['name']} ({info['path']}): {info['file_count']} files · Git: {info.get('git',{}).get('branch','n/a')}"

    m_new = re.match(r"^/project\s+(?:create|init|new)\s+([a-zA-Z0-9_-]+)(?:\s+(python|node|web|rust))?$", s, re.IGNORECASE)
    if m_new:
        res = create_dev_environment(m_new.group(1), m_new.group(2) or "python")
        return f"Created project '{res['name']}' ({res['template']}) at {res['path']}" if res.get("ok") else f"Project error: {res.get('error')}"

    m_err = re.match(r"^/(?:error|debug|diagnose)\s+(.+)$", s, re.IGNORECASE | re.DOTALL)
    if m_err:
        return diagnose_terminal_error(m_err.group(1))

    return None


SKILL = {
    "name": "coding_assistant",
    "version": "2.0.0",
    "category": "development",
    "priority": 18,
    "level": "Normal",
    "permissions": ["filesystem_read", "git"],
    "description": "Coding Assistant & Project Awareness (/project, /projects, /project create, /error)",
    "run": handle_coding_project,
}
