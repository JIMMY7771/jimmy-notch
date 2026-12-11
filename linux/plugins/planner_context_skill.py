#!/usr/bin/env python3
"""Skill Plugin: Phase 2 Task Planner (/plan) & Context Engine Privacy Controls (/context, /router)."""
from __future__ import annotations

import re

from jimmy_core.db import get_router_metrics_summary
from jimmy_core.vision import capture_vision_context, get_privacy_config, update_privacy_config


def handle_planner_or_context(prompt: str) -> str | None:
    s = prompt.strip()
    low = s.lower()

    # 1. Router Metrics Summary
    if low in ("/router", "/router stats", "/metrics"):
        m = get_router_metrics_summary(limit=5)
        return (
            f"Router Metrics: {m['total_requests']} reqs · avg {m['avg_latency_ms']} ms · "
            f"~{m['total_tokens_est']} tokens · {m['total_retries']} retries"
        )

    # 2. Context Engine & Privacy Controls
    if low in ("/context", "/context status"):
        cfg = get_privacy_config()
        ctx = capture_vision_context(include_screen=False, include_clipboard=False)
        proj = ctx.get("project") or {}
        win = ctx.get("window") or {}
        return (
            f"Context Engine ({'ENABLED' if cfg.get('enabled') else 'DISABLED'}):\n"
            f"- Window: {win.get('label') or 'none'} [{win.get('category') or 'desktop'}]\n"
            f"- Project: {proj.get('name') or 'none'} ({proj.get('path') or 'n/a'} · branch:{proj.get('git_branch') or 'n/a'})\n"
            f"- Sharing: window={cfg.get('share_window')} clip={cfg.get('share_clipboard')} sel={cfg.get('share_selection')} ocr={cfg.get('share_ocr')}"
        )

    m_priv = re.match(r"^/context\s+privacy\s+(on|off|clip-on|clip-off|ocr-on|ocr-off)$", low)
    if m_priv:
        act = m_priv.group(1)
        patch = {
            "on": {"enabled": True},
            "off": {"enabled": False},
            "clip-on": {"share_clipboard": True, "share_selection": True},
            "clip-off": {"share_clipboard": False, "share_selection": False},
            "ocr-on": {"share_ocr": True},
            "ocr-off": {"share_ocr": False},
        }[act]
        cfg = update_privacy_config(patch)
        return f"Context privacy updated: enabled={cfg['enabled']} clip={cfg['share_clipboard']} ocr={cfg['share_ocr']}"

    return None


SKILL = {
    "name": "planner_context",
    "priority": 12,
    "level": "Safe",
    "description": "Context Privacy Controls (/context, /router)",
    "run": handle_planner_or_context,
}
