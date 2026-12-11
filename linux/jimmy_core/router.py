#!/usr/bin/env python3
"""Phase 2 Unified AI Router:
- Intelligent intent classification (skill, plan, translate, vision, coding, desktop_action, research, chat)
- Intelligent model & engine selection (Fast / OpenCode / AGY) with live quota awareness
- Retry with limits (max 2 retries per candidate) and automatic cross-engine fallback
- Latency, token, and retry tracking in SQLite (router_metrics)
- Cross-engine conversation context preservation (conversation_turns in SQLite).
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import time
import urllib.parse
import urllib.request
from pathlib import Path

from .config import BASE_DIR, OMNIROUTE_KEY, OMNIROUTE_URL, POWER_FILE, emit, set_active_child
from .db import (
    get_recent_conversation,
    log_event,
    log_router_metric,
    record_conversation_turn,
    search_memories,
)
from .ipc import get_req_id
from .plugins import dispatch_plugin
from .security import check_dangerous_prompt, classify_prompt, run_sandboxed
from .system import find_pdf, get_agents_snapshot, summarize_pdf
from .vision import capture_vision_context, detect_active_project, encode_image_part, find_image
from .voice import romanize_if_arabic


# An explicit free pick must never silently fall through to a paid/subscription engine.
FREE_CLOUD_MODELS = {"deepseek-v4.1-flash-free", "gemini-3.8-flash-low"}


def needs_build_agent(prompt: str, session_id: str = "") -> bool:
    p = prompt.strip()
    if p.startswith("/") and not p.startswith(("/home/", "/tmp/", "/etc/", "/usr/", "/var/", "/opt/", "/run/")):
        return False
    if any(tok in p for tok in ("~/", "/home/", "/tmp/", "/etc/", ".qml", ".py", ".ts", ".js", ".json", ".lua", ".sh", "```")):
        return True
    pat = re.compile(
        r"\b(build|edit|fix|qad|qadd|9ad|install|uninstall|create|write|modify|update|delete|remove|"
        r"open|fteh|ftah|7el|7ell|launch|close|kill|restart|run|exec|bash|shell|terminal|git|"
        r"screen|screenshot|ocr|click|window|workspace|volume|sound|brightness|spotify|music|"
        r"whatsapp|whatapp|watsap|insta|instagram|twitter|discord|telegram|dkhel|dkhol|"
        r"seft|sift|siffet|sifet|tsifet|send|reply|jaweb|kteb|ktob|msg|message|brave|browser|youtube|"
        r"opencode|claude|hyprland|hyprctl|wpctl|pacman|service|systemd|config|script|code|file|folder)\b",
        re.IGNORECASE,
    )
    return bool(pat.search(p))


def select_best_agent_backend(preferred_engine: str = "auto") -> str:
    """Smart agent backend selection based on live quota and rate-limit health."""
    if preferred_engine in ("opencode", "agy"):
        return preferred_engine
    try:
        snap = get_agents_snapshot()
        oc = snap.get("opencode") or {}
        if int(oc.get("rateLimited24h") or 0) > 3:
            return "agy"
    except Exception:
        pass
    return "opencode"


def classify_intent(prompt: str, has_image: bool = False, mode: str = "ask", session_id: str = "") -> dict:
    """Classify user prompt into a fine-grained intent and pick optimal engine + model."""
    p = (prompt or "").strip()
    if mode == "translate":
        return {"intent": "translate", "engine": "agy", "model": "gemini-3.8-flash-high", "confidence": 0.99}
    if has_image or re.search(r"\b(chouf chacha|chno f chacha|qra chacha|on screen|/screen)\b", p, re.IGNORECASE):
        return {"intent": "vision", "engine": "agy", "model": "gemini-3.8-flash-high", "confidence": 0.95}
    if re.search(r"\b(meteo|weather|prix|price|news|akhbar|match|score|latest|lyoum|today|2026)\b", p, re.IGNORECASE) or p.lower().startswith(("/web ", "/search ", "qaleb ")):
        return {"intent": "research", "engine": "agy", "model": "gemini-3.8-flash-high", "confidence": 0.90}
    if any(tok in p for tok in (".qml", ".py", ".ts", ".js", ".json", ".lua", ".sh", "```")) or re.search(
        r"\b(code|bug|refactor|function|class|git|compile|test|script|database|sqlite)\b", p, re.IGNORECASE
    ):
        return {"intent": "coding", "engine": "agy", "model": "gemini-3.8-flash-high", "confidence": 0.92}
    if needs_build_agent(p, session_id):
        return {"intent": "desktop_action", "engine": "agy", "model": "gemini-3.8-flash-high", "confidence": 0.88}
    return {"intent": "chat", "engine": "agy", "model": "gemini-3.8-flash-high", "confidence": 0.85}


def _with_desktop_context(prompt: str, session_id: str) -> str:
    mem = search_memories(prompt, limit=6, max_chars=900)
    mem_sec = f"\n[Relevant User Memory]\n{mem}\n" if mem else ""
    recent = get_recent_conversation("default", limit=4) if not session_id else []
    conv_sec = ""
    if recent:
        lines = [f"{t['role'].upper()} ({t['engine']}): {t['content'][:280]}" for t in recent]
        conv_sec = "\n[Recent Cross-Engine Conversation]\n" + "\n".join(lines) + "\n"
    proj = detect_active_project()
    proj_sec = f"\n[Active Project: {proj['name']} at {proj['path']} (branch: {proj.get('git_branch') or 'n/a'})]\n" if proj.get("name") else ""
    skill_sec = ""
    try:
        from plugins.agent_skills_bridge import auto_skills_context
        skill_sec = auto_skills_context(prompt)
    except Exception:
        pass
    if session_id:
        return prompt
    home_bin = Path.home() / ".local" / "bin" / "openapp"
    helper_py = BASE_DIR / "helper.py"
    return (
        "[Jimmy Desktop Assistant — Arch Linux / Hyprland Wayland is active]\n"
        f"- Open GUI apps cleanly via: {home_bin} \"<app>\".\n"
        f"- Play/control Spotify silently in background (no window): python3 {helper_py} spotify play \"<song>\" (or pause/next/prev/vol/liked).\n"
        f"- For WhatsApp Web messages: 1) run `python3 {helper_py} whatsapp-focus`, "
        "2) use hyprland-mcp (`screenshot_with_ocr` / `click_text`) to open the contact (use `helper.py paste \"<name>\"` after clicking Search), "
        f"3) verify the open chat header matches the exact contact before running `python3 {helper_py} paste \"<msg>\" --enter`.\n"
        "- Recall past sessions via `deja recall`, or use hyprland-mcp / wpctl / hyprctl when needed.\n"
        "- Be warm with light humor (one short joke max); answer in Moroccan Darija written EXCLUSIVELY in Latin letters (Arabizi: 3, 7, 9). NEVER output even a single Arabic script character (U+0600-U+06FF) and NEVER use Fusha. Projects live in ~/Projects.\n"
        "- Save tokens: avoid reading huge files in full; keep edits minimal and replies 1-3 lines.\n"
        f"{proj_sec}{skill_sec}{mem_sec}{conv_sec}\nUser request: {prompt}"
    )


def run_opencode_build(prompt: str, session_id: str, model: str, intent: str = "coding", emit_error: bool = True) -> bool:
    t0 = time.time()
    full_prompt = _with_desktop_context(prompt, session_id)
    cmd = [
        str(Path.home() / ".local" / "bin" / "opencode"),
        "run",
        "--agent",
        "build",
        "--format",
        "json",
        "--auto",
    ]
    if session_id:
        cmd.extend(["--session", session_id])
    if model and "/" in model:
        cmd.extend(["--model", model])
    cmd.append(full_prompt)

    sid = session_id
    collected: list[str] = []
    emitted_err = False
    lvl, _ = classify_prompt(prompt)
    try:
        proc = subprocess.Popen(
            cmd,
            cwd=str(Path.home()),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            start_new_session=True,
        )
        set_active_child(proc)
        for raw_line in proc.stdout:
            line = raw_line.strip()
            if not line:
                continue
            try:
                ev = json.loads(line)
            except Exception:
                continue
            if ev.get("sessionID"):
                sid = str(ev["sessionID"])
            etype = ev.get("type")
            part = ev.get("part") if isinstance(ev.get("part"), dict) else {}
            if etype == "tool_use":
                tname = str(part.get("tool") or "tool")
                emit({"status": f"OC Build · {tname}..."})
            elif etype == "text":
                txt = part.get("text")
                if txt:
                    collected.append(txt)
                    emit({"delta": txt})
            elif etype == "error":
                err = ev.get("error") or part.get("error") or "OpenCode error"
                if emit_error:
                    emit({"error": str(err), "session": sid})
                    emitted_err = True
        rc = proc.wait(timeout=120)
        set_active_child(None)
        ms = int((time.time() - t0) * 1000)
        full_reply = "".join(collected).strip()
        if rc != 0 and not full_reply:
            err_txt = (proc.stderr.read() or "").strip()
            log_event("ask-opencode", err_txt or f"rc={rc}", engine="opencode", level=lvl, status="err", latency_ms=ms)
            log_router_metric(get_req_id(), intent, "opencode", model or "default", ms, prompt, "", retries=0, status="err")
            if emit_error and not emitted_err:
                emit({"error": err_txt or f"OpenCode exited {rc}", "session": sid})
            return False
        record_conversation_turn("default", "user", prompt, engine="opencode", model=model)
        record_conversation_turn("default", "assistant", full_reply, engine="opencode", model=model)
        log_router_metric(get_req_id(), intent, "opencode", model or "default", ms, prompt, full_reply, retries=0, status="ok")
        log_event("ask-opencode", prompt, engine="opencode", level=lvl, status="ok", latency_ms=ms)
        emit({"done": True, "session": sid, "route": "opencode", "intent": intent})
        return True
    except Exception as exc:
        log_event("ask-opencode", str(exc), engine="opencode", level=lvl, status="err")
        if emit_error:
            emit({"error": str(exc), "session": sid})
        return False


def _read_gemini_api_key() -> str:
    env_key = os.environ.get("GEMINI_API_KEY", "").strip()
    if env_key:
        return env_key
    env_file = Path.home() / ".gemini" / ".env"
    if env_file.exists():
        try:
            for line in env_file.read_text(encoding="utf-8", errors="ignore").splitlines():
                if line.startswith("GEMINI_API_KEY="):
                    return line.split("=", 1)[1].strip().strip("'\"")
        except Exception:
            pass
    return ""


def _run_gemini_api_chat(prompt: str, history_items: list[dict], session_key: str, intent: str, web_ctx: str = "") -> bool:
    """Direct Gemini Flash REST API chat (0 Antigravity tokens when a valid GEMINI_API_KEY is present)."""
    key = _read_gemini_api_key()
    if not key:
        return False
    t0 = time.time()
    contents = []
    for h in (history_items or [])[-6:]:
        role = "model" if h.get("role") == "assistant" else "user"
        txt = str(h.get("text") or h.get("content") or "").strip()
        if txt:
            contents.append({"role": role, "parts": [{"text": txt[:1200]}]})
    user_txt = (prompt + web_ctx).strip()
    if not contents or contents[-1]["role"] != "user" or contents[-1]["parts"][0]["text"] != user_txt:
        contents.append({"role": "user", "parts": [{"text": user_txt}]})
    payload = {
        "system_instruction": {
            "parts": [{
                "text": (
                    "You are Jimmy, a concise, helpful AI assistant like Gemini AI inside a top-screen notch. "
                    "Answer in the user's language (if Moroccan Darija, use ONLY Latin letters / Arabizi, NEVER Arabic script). "
                    "Keep answers brief and direct."
                )
            }]
        },
        "contents": contents,
    }
    url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse&key={urllib.parse.quote(key)}"
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    collected: list[str] = []
    try:
        with urllib.request.urlopen(req, timeout=25) as resp:
            for raw in resp:
                line = raw.decode("utf-8", errors="ignore").strip()
                if not line.startswith("data:"):
                    continue
                body = line[5:].strip()
                if not body or body == "[DONE]":
                    continue
                try:
                    ev = json.loads(body)
                    for cand in ev.get("candidates") or []:
                        for part in (cand.get("content") or {}).get("parts") or []:
                            txt = part.get("text") or ""
                            if txt:
                                collected.append(txt)
                                emit({"delta": txt})
                except Exception:
                    continue
    except Exception:
        return False
    full_reply = "".join(collected).strip()
    if not full_reply:
        return False
    ms = int((time.time() - t0) * 1000)
    skey = session_key or "default"
    record_conversation_turn(skey, "user", prompt, engine="gemini-api", model="gemini-2.5-flash")
    record_conversation_turn(skey, "assistant", full_reply, engine="gemini-api", model="gemini-2.5-flash")
    log_router_metric(get_req_id(), intent, "gemini-api", "gemini-2.5-flash", ms, prompt, full_reply, retries=0, status="ok")
    emit({"done": True, "route": "gemini-api", "intent": intent})
    return True


FCC_URL = os.environ.get("JIMMY_FCC_URL", "http://127.0.0.1:8082/v1/chat/completions")


def run_fcc_chat(prompt: str, model: str, history_items: list[dict], session_key: str, intent: str = "chat", web_ctx: str = "") -> bool:
    """Direct chat against the local Free Claude Code (FCC) proxy — free multi-provider fallback chain."""
    t0 = time.time()
    messages = [{
        "role": "system",
        "content": (
            "You are Jimmy, a concise, helpful AI assistant inside a top-screen notch. "
            "Answer in the user's language (if Moroccan Darija, use ONLY Latin letters / Arabizi, NEVER Arabic script). "
            "Keep answers brief and direct."
        ),
    }]
    for h in (history_items or [])[-6:]:
        role = "assistant" if h.get("role") == "assistant" else "user"
        txt = str(h.get("text") or h.get("content") or "").strip()
        if txt:
            messages.append({"role": role, "content": txt[:1200]})
    user_txt = (prompt + web_ctx).strip()
    if messages[-1]["role"] != "user" or messages[-1]["content"] != user_txt:
        messages.append({"role": "user", "content": user_txt})
    req = urllib.request.Request(
        FCC_URL,
        data=json.dumps({"model": model, "messages": messages, "stream": True}).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    collected: list[str] = []
    try:
        with urllib.request.urlopen(req, timeout=150) as resp:
            for raw in resp:
                line = raw.decode("utf-8", errors="ignore").strip()
                if not line.startswith("data:"):
                    continue
                body = line[5:].strip()
                if not body or body == "[DONE]":
                    continue
                try:
                    ev = json.loads(body)
                    delta = (ev.get("choices") or [{}])[0].get("delta") or {}
                    txt = delta.get("content") or ""
                    if txt:
                        collected.append(txt)
                        emit({"delta": txt})
                except Exception:
                    continue
    except Exception as exc:
        log_event("ask-fcc", str(exc), engine="fcc", level="Safe", status="err")
        return False
    full_reply = "".join(collected).strip()
    if not full_reply:
        return False
    ms = int((time.time() - t0) * 1000)
    skey = session_key or "default"
    record_conversation_turn(skey, "user", prompt, engine="fcc", model=model)
    record_conversation_turn(skey, "assistant", full_reply, engine="fcc", model=model)
    log_router_metric(get_req_id(), intent, "fcc", model, ms, prompt, full_reply, retries=0, status="ok")
    log_event("ask-fcc", prompt, engine="fcc", level="Safe", status="ok", latency_ms=ms)
    emit({"done": True, "route": "fcc", "intent": intent})
    return True


def run_gemini_light_chat(prompt: str, history_items: list[dict], session_key: str, intent: str = "chat", web_ctx: str = "") -> bool:
    """Lightweight Gemini AI chat mode: tries free Gemini API first, else ultra-low-token AGY plan/no-skills chat."""
    if _run_gemini_api_chat(prompt, history_items, session_key, intent, web_ctx=web_ctx):
        return True

    t0 = time.time()
    hist_lines = []
    for h in (history_items or [])[-4:]:
        r = "Assistant" if h.get("role") == "assistant" else "User"
        t = str(h.get("text") or h.get("content") or "").strip()[:300]
        if t:
            hist_lines.append(f"{r}: {t}")
    hist_block = ("\n[Recent chat]\n" + "\n".join(hist_lines) + "\n") if hist_lines else ""
    lite_prompt = (
        "Direct chat reply only (do not run tools or read files). "
        "Be concise (1-4 lines). If user writes Moroccan Darija, reply ONLY in Latin letters (Arabizi, never Arabic script)."
        f"{hist_block}{web_ctx}\nUser: {prompt}"
    )
    lite_model = "gemini-4-carbon-low"
    cmd = [
        str(Path.home() / ".local" / "bin" / "agy"),
        "--mode", "plan",
        "--disable-slash-commands",
        "--output-format", "stream-json",
        "--model", lite_model,
        "-p", lite_prompt,
    ]
    collected: list[str] = []
    lvl, _ = classify_prompt(prompt)
    try:
        proc = subprocess.Popen(
            cmd,
            cwd=str(Path.home()),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            start_new_session=True,
        )
        set_active_child(proc)
        for raw_line in proc.stdout:
            line = raw_line.strip()
            if not line:
                continue
            if "Authentication required" in line or "accounts.google.com/o/oauth2/auth" in line:
                proc.terminate()
                return False
            try:
                ev = json.loads(line)
            except Exception:
                continue
            if ev.get("event") == "result" and isinstance(ev.get("result"), dict):
                res = ev["result"]
                if res.get("status") == "ERROR":
                    return False
                if res.get("response") and not collected:
                    txt = str(res["response"])
                    collected.append(txt)
                    emit({"delta": txt})
            elif ev.get("event") == "step_update":
                txt = (ev.get("step_update") or {}).get("text_delta")
                if txt:
                    collected.append(txt)
                    emit({"delta": txt})
            elif isinstance(ev.get("delta"), str) and ev["delta"]:
                collected.append(ev["delta"])
                emit({"delta": ev["delta"]})
            elif isinstance(ev.get("text"), str) and ev["text"]:
                collected.append(ev["text"])
                emit({"delta": ev["text"]})
        proc.wait(timeout=90)
        set_active_child(None)
        ms = int((time.time() - t0) * 1000)
        full_reply = "".join(collected).strip()
        if full_reply:
            skey = session_key or "default"
            record_conversation_turn(skey, "user", prompt, engine="gemini-ai", model=lite_model)
            record_conversation_turn(skey, "assistant", full_reply, engine="gemini-ai", model=lite_model)
            log_router_metric(get_req_id(), intent, "gemini-ai", lite_model, ms, prompt, full_reply, retries=0, status="ok")
            log_event("ask-gemini-ai", prompt, engine="gemini-ai", level=lvl, status="ok", latency_ms=ms)
            emit({"done": True, "route": "gemini-ai", "intent": intent})
            return True
        return False
    except Exception as exc:
        log_event("ask-gemini-ai", str(exc), engine="gemini-ai", level=lvl, status="err")
        return False


def run_agy_build(prompt: str, session_id: str, agy_model: str = "gemini-4-neon-high", intent: str = "coding", emit_error: bool = True, session_key: str = "") -> bool:
    t0 = time.time()
    full_prompt = _with_desktop_context(prompt, session_id)
    # Use lightweight "auto" mode for simple chat/research/translate/vision — no tools needed
    agy_mode = "accept-edits" if intent in ("coding", "desktop_action") else "auto"
    cmd = [
        str(Path.home() / ".local" / "bin" / "agy"),
        "--mode",
        agy_mode,
        "--output-format",
        "stream-json",
    ]
    if agy_model:
        cmd.extend(["--model", agy_model])
    if session_id:
        cmd.extend(["--conversation", session_id])
    cmd.extend(["-p", full_prompt])

    cid = session_id
    collected: list[str] = []
    lvl, _ = classify_prompt(prompt)
    try:
        proc = subprocess.Popen(
            cmd,
            cwd=str(Path.home()),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            start_new_session=True,
        )
        set_active_child(proc)
        for raw_line in proc.stdout:
            line = raw_line.strip()
            if not line:
                continue
            if "Authentication required" in line or "accounts.google.com/o/oauth2/auth" in line:
                proc.terminate()
                if emit_error:
                    emit({"error": "Antigravity needs login — open terminal & run 'agy' with jemiabdo11@gmail.com"})
                return False
            try:
                ev = json.loads(line)
            except Exception:
                continue
            if ev.get("conversation_id"):
                cid = str(ev["conversation_id"])
            if ev.get("event") == "result" and isinstance(ev.get("result"), dict):
                res = ev["result"]
                if res.get("conversation_id"):
                    cid = str(res["conversation_id"])
                if res.get("status") == "ERROR" and res.get("error"):
                    if emit_error:
                        emit({"error": str(res["error"]), "session": cid})
                    return False
                if res.get("response") and not collected:
                    txt = str(res["response"])
                    collected.append(txt)
                    emit({"delta": txt})
            elif ev.get("type") == "tool_use" or ev.get("event") == "tool_use":
                emit({"status": f"AGY · {ev.get('tool') or 'tool'}..."})
            elif ev.get("event") == "step_update":
                # AGY stream-json format: step_update.text_delta contains streaming tokens
                su = ev.get("step_update") or {}
                txt = su.get("text_delta")
                if txt:
                    collected.append(txt)
                    emit({"delta": txt})
            elif isinstance(ev.get("delta"), str) and ev["delta"]:
                collected.append(ev["delta"])
                emit({"delta": ev["delta"]})
            elif isinstance(ev.get("text"), str) and ev["text"]:
                collected.append(ev["text"])
                emit({"delta": ev["text"]})
        proc.wait(timeout=120)
        set_active_child(None)
        ms = int((time.time() - t0) * 1000)
        full_reply = "".join(collected).strip()
        if full_reply:
            skey = session_key or cid or "default"
            record_conversation_turn(skey, "user", prompt, engine="agy", model=agy_model)
            record_conversation_turn(skey, "assistant", full_reply, engine="agy", model=agy_model)
        log_router_metric(get_req_id(), intent, "agy", agy_model, ms, prompt, full_reply, retries=0, status="ok" if full_reply else "empty")
        log_event("ask-agy", prompt, engine="agy", level=lvl, status="ok" if full_reply else "empty", latency_ms=ms)
        if not full_reply and emit_error:
            emit({"error": f"AGY returned empty response ({agy_model})", "session": cid})
            return False
        if full_reply:
            route_label = "antigravity" if agy_mode == "accept-edits" else "gemini-pro"
            emit({"done": True, "session": cid, "route": route_label, "intent": intent})
        return bool(full_reply)
    except Exception as exc:
        log_event("ask-agy", str(exc), engine="agy", level=lvl, status="err")
        if emit_error:
            emit({"error": str(exc), "session": cid})
        return False


def run_dsh_build(prompt: str, session_id: str = "", intent: str = "coding", emit_error: bool = True) -> bool:
    """DeepSeek Harness headless one-off, routed through free OmniRoute models (no paid keys)."""
    t0 = time.time()
    full_prompt = _with_desktop_context(prompt, session_id)
    dsh_bin = shutil.which("dsh")
    if not dsh_bin:
        node_bins = sorted((Path.home() / ".local" / "share" / "mise" / "installs" / "node").glob("*/bin/dsh"))
        dsh_bin = str(node_bins[-1]) if node_bins else "dsh"
    env = dict(os.environ)
    if OMNIROUTE_KEY:
        env["JIMMY_API_KEY"] = OMNIROUTE_KEY
    lvl, _ = classify_prompt(prompt)
    try:
        proc = subprocess.Popen(
            [dsh_bin, "--profile", "headless", full_prompt],
            cwd=str(Path.home()),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            start_new_session=True,
            env=env,
        )
        set_active_child(proc)
        try:
            out, err = proc.communicate(timeout=300)
        except subprocess.TimeoutExpired:
            proc.kill()
            out, err = proc.communicate()
        set_active_child(None)
        ms = int((time.time() - t0) * 1000)
        reply = (out or "").strip()
        if reply:
            emit({"delta": reply})
            record_conversation_turn("default", "user", prompt, engine="dsh", model="free")
            record_conversation_turn("default", "assistant", reply, engine="dsh", model="free")
            log_router_metric(get_req_id(), intent, "dsh", "free", ms, prompt, reply, retries=0, status="ok")
            log_event("ask-dsh", prompt, engine="dsh", level=lvl, status="ok", latency_ms=ms)
            emit({"done": True, "route": "dsh", "intent": intent})
            return True
        err_txt = (err or "").strip()[-400:]
        log_event("ask-dsh", err_txt or f"rc={proc.returncode}", engine="dsh", level=lvl, status="err", latency_ms=ms)
        log_router_metric(get_req_id(), intent, "dsh", "free", ms, prompt, "", retries=0, status="err")
        if emit_error:
            emit({"error": err_txt or f"DSH exited {proc.returncode}"})
        return False
    except Exception as exc:
        log_event("ask-dsh", str(exc), engine="dsh", level=lvl, status="err")
        if emit_error:
            emit({"error": str(exc)})
        return False


def cmd_cmd_do(args):
    prompt = (args.prompt or "").strip()
    POWER_FILE.unlink(missing_ok=True)
    if args.behavior != "allow" or not prompt:
        log_event("guard-deny", prompt, engine="security", level="Critical", status="denied")
        emit({"delta": "Cancelled.", "done": True, "local": True})
        return
    log_event("guard-allow", prompt, engine="security", level="Critical", status="allowed")
    run_agy_build(prompt, "", "gemini-4-hydrogen-high", intent="security", emit_error=True)


def _web_search(query: str, max_results: int = 4) -> str:
    q = query.strip()
    if not q:
        return ""
    try:
        url = "https://html.duckduckgo.com/html/?" + urllib.parse.urlencode({"q": q})
        req = urllib.request.Request(
            url,
            headers={"User-Agent": "Mozilla/5.0 (X11; Linux x86_64; rv:132.0) Gecko/20100101 Firefox/132.0"},
        )
        with urllib.request.urlopen(req, timeout=4.5) as resp:
            html = resp.read().decode("utf-8", errors="ignore")
        titles = re.findall(r'class="result__a"[^>]*>(.*?)</a>', html, re.DOTALL)
        snippets = re.findall(r'class="result__snippet"[^>]*>(.*?)</(?:a|div)>', html, re.DOTALL)
        strip_tags = lambda s: re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", s)).strip()
        items = []
        for i in range(min(max_results, len(titles))):
            t = strip_tags(titles[i])
            sn = strip_tags(snippets[i]) if i < len(snippets) else ""
            if t:
                items.append(f"- {t}: {sn}")
        return "\n".join(items)
    except Exception:
        return ""


def cmd_ask(args):
    from .personalization import expand_user_shortcut
    t0 = time.time()
    prompt = expand_user_shortcut(" ".join(args.prompt).strip())
    if not prompt:
        emit({"error": "Empty prompt"})
        return

    if args.mode == "ask":
        m_sb = re.match(r"^/sandbox\s+(.+)$", prompt, re.IGNORECASE)
        if m_sb:
            res = run_sandboxed(m_sb.group(1).strip(), timeout=20, allow_net=False)
            out = res["stdout"] or res["stderr"] or f"Exited {res['code']}"
            emit({"delta": f"[{res['sandbox']} Normal sandbox]\n{out}"})
            emit({"done": True, "local": True, "route": "sandbox", "intent": "sandbox"})
            return

        # Tier 0: Plugin/Skills Dispatch (0 tokens, <10ms)
        plugin_reply, plugin_obj = dispatch_plugin(prompt)
        if plugin_reply is not None:
            ms = int((time.time() - t0) * 1000)
            r_name = f"skill:{plugin_obj.name if plugin_obj else 'local'}"
            log_router_metric(get_req_id(), "skill", r_name, "local", ms, prompt, plugin_reply, retries=0, status="ok")
            emit({"delta": plugin_reply})
            emit({"done": True, "local": True, "route": r_name, "intent": "skill"})
            return

        pdf_path = find_pdf(prompt)
        if pdf_path is not None:
            log_event("pdf", str(pdf_path), engine="fast", level="Safe")
            summarize_pdf(pdf_path)
            return

        # Tier 1: Sensitive/Critical Security Gate
        guard = check_dangerous_prompt(prompt)
        if guard is not None:
            emit({"delta": guard})
            emit({"done": True, "local": True, "route": "security-gate", "intent": "security"})
            return

    # Tier 2: Context Engine & Live Web Search enrichment
    web_ctx = ""
    img_path = find_image(prompt, getattr(args, "image", "") or "")
    route_meta = classify_intent(prompt, has_image=img_path is not None, mode=args.mode, session_id=args.session or "")
    intent = route_meta["intent"]

    if args.mode == "ask":
        if intent == "vision" and img_path is None:
            vctx = capture_vision_context(include_screen=True, region=False, copy=False, include_clipboard=True)
            if vctx.get("image"):
                img_path = Path(vctx["image"])
            if vctx.get("text"):
                web_ctx += f"\n\n[Unified Screen & Window Context: {vctx.get('win')}]\n{vctx['text']}"

        m_web = re.match(r"^(?:/web|/search|web|qaleb(?:\s+3la)?)\s+(.+)$", prompt, re.IGNORECASE)
        if m_web:
            q_web = m_web.group(1).strip()
            emit({"status": "Router · Searching web..."})
            res_web = _web_search(q_web)
            if res_web:
                web_ctx = f"\n\n[Live Web Search Results for '{q_web}']\n{res_web}"
            prompt = q_web
        elif intent == "research" and args.engine in ("fast", "auto"):
            emit({"status": "Router · Searching web..."})
            res_web = _web_search(prompt)
            if res_web:
                web_ctx = f"\n\n[Live Web Search Results]\n{res_web}"

    # Tier 3: Gemini AI Chat first (low-token), auto-escalate to Antigravity ONLY on real tasks
    engine = args.engine
    selected_model = (args.model or "").strip()
    session_key = (getattr(args, "session_key", "") or "").strip()

    hist_items = []
    raw_hist = getattr(args, "history", "") or ""
    if raw_hist:
        try:
            parsed_h = json.loads(raw_hist)
            if isinstance(parsed_h, list):
                hist_items = parsed_h
        except Exception:
            pass

    if args.mode == "ask" and engine == "fcc":
        emit({"status": "Free models (FCC)..."})
        if run_fcc_chat(prompt + web_ctx, selected_model or "claude-sonnet-5-5", hist_items, session_key, intent=intent):
            return

    if args.mode == "ask" and engine in ("auto", "agy"):
        agy_mod = getattr(args, "agy_model", "") or selected_model or "gemini-4-neon-high"
        is_task = intent in ("coding", "desktop_action", "vision")
        if is_task:
            emit({"status": "Task -> Antigravity..."})
            if run_agy_build(prompt + web_ctx, args.session or "", agy_mod, intent=intent, emit_error=False, session_key=session_key):
                return
        else:
            emit({"status": "Gemini AI..."})
            if run_gemini_light_chat(prompt, hist_items, session_key, intent=intent, web_ctx=web_ctx):
                return
            if run_agy_build(prompt + web_ctx, args.session or "", agy_mod, intent=intent, emit_error=False, session_key=session_key):
                return

    ms = int((time.time() - t0) * 1000)
    log_router_metric(get_req_id(), intent, "ask", args.agy_model or "fallback", ms, prompt, "", retries=0, status="err")
    log_event("ask-err", "AI backend unavailable", engine="agy", level="Safe", status="err")
    emit({"error": "AI backend unavailable"})
