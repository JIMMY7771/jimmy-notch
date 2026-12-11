#!/usr/bin/env python3
"""Skill Plugin: Bridge for ~/.agents/skills playbooks inside Jimmy Notch."""
from __future__ import annotations

import re
from pathlib import Path

SKILLS_DIR = Path.home() / ".agents" / "skills"

AGENT_SKILLS = {
    "task-observer": ("task-observer", "Logs task patterns, corrections & skill opportunities"),
    "find-skills": ("find-skills", "Discover and install agent skills"),
    "claude-code-setup": ("claude-code-setup", "Analyze repo and recommend Claude Code automations"),
    "context-mode": ("context-mode", "Sandboxed execution & SQLite FTS5 context optimization"),
    "skill-creator": ("skill-creator", "Create, edit, eval & optimize SKILL.md skills"),
    "playwright": ("playwright-cli", "Browser automation, E2E testing & Playwright CLI"),
    "context7": ("context7-cli", "Fetch live library/framework docs via ctx7 / Context7"),
    "perplexity": ("perplexity", "Web search and research via Perplexity AI"),
    "superpowers": ("using-superpowers", "Superpowers structured planning, TDD & debugging workflow"),
    "headroom": ("headroom", "Compress large tool outputs/logs for LLMs via headroom-ai"),
    "code-review": ("requesting-code-review", "Thorough code review for correctness, edge cases, and quality"),
    "frontend-design": ("frontend-design", "Production-grade UI/UX design for Web, React, CSS & QML"),
}

ALIASES = {
    "task observer": "task-observer",
    "task-observer": "task-observer",
    "find skills": "find-skills",
    "find-skills": "find-skills",
    "claude code setup": "claude-code-setup",
    "claude-code-setup": "claude-code-setup",
    "claude setup": "claude-code-setup",
    "context mode": "context-mode",
    "context-mode": "context-mode",
    "skill creator": "skill-creator",
    "skill-creator": "skill-creator",
    "playwright": "playwright",
    "context7": "context7",
    "perplexity": "perplexity",
    "superpowers": "superpowers",
    "headroom": "headroom",
    "code review": "code-review",
    "code-review": "code-review",
    "frontend design": "frontend-design",
    "frontend-design": "frontend-design",
}


SKILL_TRIGGERS = [
    ("code-review", re.compile(r"\b(review|audit|pr|diff|inspect\s*code|check\s*code|raj3)\b", re.I)),
    ("frontend-design", re.compile(r"\b(ui|ux|frontend|design|css|tailwind|qml|layout|page|button|theme|style|component)\b", re.I)),
    ("playwright", re.compile(r"\b(playwright|browser|scrape|e2e|click|dom|web\s*test|headless)\b", re.I)),
    ("context7", re.compile(r"\b(docs|documentation|api|sdk|library|framework|react|next|python|qt|qml|hyprland)\b", re.I)),
    ("perplexity", re.compile(r"\b(search|find|research|latest|news|akhbar|qaleb|google|web)\b", re.I)),
    ("superpowers", re.compile(r"\b(superpowers|plan|debug|bug|fix|tdd|test|refactor|architect|build|feature)\b", re.I)),
    ("context-mode", re.compile(r"\b(log|logs|json|csv|large|big\s*file|output|index)\b", re.I)),
    ("headroom", re.compile(r"\b(compress|tokens|context\s*window|trim)\b", re.I)),
    ("skill-creator", re.compile(r"\b(create\s*skill|new\s*skill|skill\.md|eval\s*skill)\b", re.I)),
    ("find-skills", re.compile(r"\b(find\s*skill|install\s*skill|search\s*skill)\b", re.I)),
    ("claude-code-setup", re.compile(r"\b(claude\s*code|hooks|mcp|automations|setup\s*claude)\b", re.I)),
]


def auto_skills_context(prompt: str) -> str:
    """Return compact auto-loaded skill guidance for Notch prompts."""
    matched: list[str] = ["task-observer"]  # always active
    for key, pat in SKILL_TRIGGERS:
        if pat.search(prompt) and key not in matched:
            matched.append(key)
    lines = []
    for k in matched[:4]:
        fld, desc = AGENT_SKILLS[k]
        p = SKILLS_DIR / fld / "SKILL.md"
        if p.exists():
            lines.append(f"- {k} ({p}): {desc}")
    return "\n[Auto-Active Skills — follow these SKILL.md playbooks when relevant]\n" + "\n".join(lines) + "\n" if lines else ""


def _read_skill_summary(folder: str) -> str:
    p = SKILLS_DIR / folder / "SKILL.md"
    if not p.exists():
        return f"Missing: {p}"
    try:
        lines = p.read_text(encoding="utf-8", errors="ignore").splitlines()
    except Exception as exc:
        return f"Read error: {exc}"
    body = [ln for ln in lines if ln.strip() and not ln.strip().startswith("---")]
    preview = "\n".join(body[:10])
    return f"Path: {p}\n{preview}"


def handle_agent_skills(prompt: str) -> str | None:
    raw = prompt.strip()
    low = raw.lower().strip(" .!?؟")

    if low in ("/agent-skills", "/agentskills", "agent skills"):
        lines = [f"- {k}: {desc} ({'OK' if (SKILLS_DIR / fld / 'SKILL.md').exists() else 'missing'})" for k, (fld, desc) in AGENT_SKILLS.items()]
        return f"Agent Skills in Notch ({len(AGENT_SKILLS)}):\n" + "\n".join(lines)

    m = re.fullmatch(r"/?(?:skill\s+)?([a-z0-9 _-]+)", low)
    if m:
        key = ALIASES.get(m.group(1).strip())
        if key:
            fld, desc = AGENT_SKILLS[key]
            return f"[{key}] {desc}\n{_read_skill_summary(fld)}"

    return None


SKILL = {
    "name": "agent_skills_bridge",
    "priority": 34,
    "level": "Safe",
    "description": "Notch bridge for 10 agent skills: Task Observer, find-skills, Claude Code Setup, context-mode, skill-creator, Playwright, Context7, Perplexity, Superpowers, Headroom",
    "run": handle_agent_skills,
}
