#!/usr/bin/env python3
"""Antigravity CLI status line hook — writes live quota & context telemetry for Jimmy Notch."""
import json
import os
import sys
from pathlib import Path

RESET = "\033[0m"
BOLD = "\033[1m"
DIM = "\033[90m"
RED = "\033[31m"
GREEN = "\033[32m"
YELLOW = "\033[33m"
BLUE = "\033[34m"
MAGENTA = "\033[35m"
CYAN = "\033[36m"

STATE_STYLE = {
    "idle": (GREEN, "\u25cf ready"),
    "working": (YELLOW, "\u2699 working"),
    "tool_use": (CYAN, "\U0001f527 tool"),
    "reviewing": (MAGENTA, "\U0001f441 review"),
    "authenticating": (BLUE, "\U0001f511 auth"),
    "initializing": (DIM, "\u2026 init"),
    "error": (RED, "\u2716 error"),
}

raw = sys.stdin.read()
try:
    data = json.loads(raw) if raw.strip() else {}
except Exception:
    data = {}

if data:
    try:
        state_dir = Path(os.environ.get("XDG_STATE_HOME") or (Path.home() / ".local" / "state")) / "jimmy"
        state_dir.mkdir(parents=True, exist_ok=True)
        tmp_path = state_dir / f".agy-statusline.{os.getpid()}.tmp"
        tmp_path.write_text(raw, encoding="utf-8")
        tmp_path.replace(state_dir / "agy-statusline.json")
    except Exception:
        pass

state = data.get("agent_state") or "idle"
color, label = STATE_STYLE.get(state, (DIM, state))
parts = [f"{BOLD}{color}{label}{RESET}"]

model = data.get("model") or {}
name = model.get("display_name")
if name:
    effort = model.get("effort")
    if effort:
        name = f"{name} \u00b7 {effort}"
    parts.append(f"{CYAN}{name}{RESET}")

ctx = data.get("context_window") or {}
pct = ctx.get("used_percentage")
if isinstance(pct, (int, float)):
    c = GREEN if pct < 50 else (YELLOW if pct < 80 else RED)
    parts.append(f"{c}ctx {pct:.0f}%{RESET}")

quota = data.get("quota") if isinstance(data.get("quota"), dict) else {}
if quota:
    m_low = (model.get("display_name") or model.get("id") or "").lower()
    b_key = "3p-5h" if ("claude" in m_low or "opus" in m_low or "sonnet" in m_low) else "gemini-5h"
    q_bucket = quota.get(b_key) if isinstance(quota.get(b_key), dict) else None
    if q_bucket and q_bucket.get("remaining_fraction") is not None:
        rem = float(q_bucket["remaining_fraction"])
        used_q = max(0.0, min(100.0, (1.0 - rem) * 100.0))
        sec = int(q_bucket.get("reset_in_seconds") or 0)
        h, m = sec // 3600, (sec % 3600) // 60
        rst_str = f"{h}h{m:02d}m" if h > 0 else f"{m}m"
        qc = GREEN if used_q < 60 else (YELLOW if used_q < 90 else RED)
        parts.append(f"{qc}5h:{used_q:.0f}% ({rst_str}){RESET}")

print(f" {DIM}|{RESET} ".join(parts))
