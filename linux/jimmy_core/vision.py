#!/usr/bin/env python3
"""Phase 2 Context Engine:
- Active window & application category detection
- Active coding project & git branch detection (from terminal/editor PID cwd & window title)
- Selected text (primary selection) vs Clipboard separation
- Screen OCR & Vision image encoding
- Context Privacy Controls (user-controlled sharing + automatic blocking of password managers/incognito/secrets).
"""
from __future__ import annotations

import base64
import json
import os
import re
import subprocess
import sys
from pathlib import Path

from .config import DATA_DIR, RUNTIME_DIR, SCREEN_FILE, redact_secrets
from .db import log_event

PRIVACY_CFG_FILE = DATA_DIR / "context_privacy.json"

DEFAULT_PRIVACY_CFG = {
    "enabled": True,
    "share_window": True,
    "share_clipboard": True,
    "share_selection": True,
    "share_ocr": True,
    "share_project": True,
    "blocked_apps": ["bitwarden", "1password", "keepassxc", "gnome-keyring", "pinentry"],
    "blocked_title_keywords": ["incognito", "private browsing", "password", "seed phrase", "bank"],
}


def get_privacy_config() -> dict:
    cfg = dict(DEFAULT_PRIVACY_CFG)
    if PRIVACY_CFG_FILE.exists():
        try:
            disk = json.loads(PRIVACY_CFG_FILE.read_text(encoding="utf-8"))
            if isinstance(disk, dict):
                cfg.update(disk)
        except Exception:
            pass
    return cfg


def update_privacy_config(patch: dict) -> dict:
    cfg = get_privacy_config()
    cfg.update(patch)
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    PRIVACY_CFG_FILE.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")
    return cfg


def _is_window_blocked(cls: str, title: str, cfg: dict) -> bool:
    c_low = (cls or "").lower()
    t_low = (title or "").lower()
    for b in cfg.get("blocked_apps", []):
        if b.lower() in c_low:
            return True
    for kw in cfg.get("blocked_title_keywords", []):
        if kw.lower() in t_low:
            return True
    return False


def _classify_app(cls: str, title: str) -> str:
    c = (cls or "").lower()
    t = (title or "").lower()
    if any(k in c for k in ("foot", "kitty", "alacritty", "wezterm", "ghostty", "konsole")):
        return "terminal"
    if any(k in c for k in ("code", "cursor", "zed", "nvim", "neovide", "jetbrains")) or "nvim" in t or "vim" in t:
        return "editor"
    if any(k in c for k in ("brave", "firefox", "chromium", "chrome", "zen")):
        return "browser"
    if any(k in c for k in ("zapzap", "whatsapp", "telegram", "discord", "vesktop", "slack")):
        return "communication"
    if any(k in c for k in ("spotify", "mpv", "vlc")):
        return "media"
    return "desktop"


def detect_active_project(pid: int = 0, title: str = "") -> dict:
    """Detect active project directory, git branch, and stack from window PID children or ~/Projects."""
    candidates: list[Path] = []
    if pid > 0:
        try:
            for p_path in [Path(f"/proc/{pid}/cwd")] + list(Path(f"/proc/{pid}/task").glob("*/children")):
                if p_path.name == "cwd" and p_path.exists():
                    candidates.append(p_path.resolve())
                elif p_path.name == "children" and p_path.exists():
                    for cpid in p_path.read_text().split():
                        c_cwd = Path(f"/proc/{cpid}/cwd")
                        if c_cwd.exists():
                            candidates.append(c_cwd.resolve())
        except Exception:
            pass

    proj_root = Path.home() / "Projects"
    if proj_root.exists() and title:
        t_low = title.lower()
        for d in proj_root.iterdir():
            if d.is_dir() and d.name.lower() in t_low:
                candidates.insert(0, d)

    chosen: Path | None = None
    for c in candidates:
        if c != Path.home() and c.exists():
            chosen = c
            break
    if chosen is None and proj_root.exists():
        dirs = sorted([d for d in proj_root.iterdir() if d.is_dir()], key=lambda x: x.stat().st_mtime, reverse=True)
        if dirs:
            chosen = dirs[0]

    if not chosen or not chosen.exists():
        return {"name": "", "path": "", "git_branch": ""}

    branch = ""
    if (chosen / ".git").exists():
        try:
            branch = subprocess.run(
                ["git", "-C", str(chosen), "rev-parse", "--abbrev-ref", "HEAD"],
                capture_output=True,
                text=True,
                timeout=1.0,
            ).stdout.strip()
        except Exception:
            branch = ""
    return {"name": chosen.name, "path": str(chosen), "git_branch": branch}


def find_image(prompt: str, img_arg: str = "") -> Path | None:
    if img_arg:
        p = Path(os.path.expanduser(img_arg.strip()))
        if p.is_file() and p.stat().st_size < 8_000_000:
            return p
    for m in re.finditer(r"((?:~|/)[^\n]*?\.(?:png|jpg|jpeg|webp|gif))\b", prompt, re.IGNORECASE):
        cand = Path(os.path.expanduser(m.group(1).strip()))
        if cand.is_file() and cand.stat().st_size < 8_000_000:
            return cand
    return None


def get_active_window_meta() -> dict:
    try:
        out = subprocess.run(["hyprctl", "activewindow", "-j"], capture_output=True, text=True, timeout=1.5).stdout
        w = json.loads(out or "{}")
        cls = str(w.get("class") or "").strip()
        title = str(w.get("title") or "").strip()
        ws = str((w.get("workspace") or {}).get("name") or "")
        pid = int(w.get("pid") or 0)
        at = w.get("at") or [0, 0]
        sz = w.get("size") or [0, 0]
        label = f"{cls}: {title}".strip(": ")[:64] if (cls or title) else ""
        return {
            "label": label,
            "class": cls,
            "title": title,
            "category": _classify_app(cls, title),
            "pid": pid,
            "workspace": ws,
            "geometry": f"{at[0]},{at[1]} {sz[0]}x{sz[1]}",
        }
    except Exception:
        return {"label": "", "class": "", "title": "", "category": "desktop", "pid": 0, "workspace": "", "geometry": ""}


def get_selection_and_clipboard(max_chars: int = 1400) -> tuple[str, str]:
    sel_txt = ""
    clip_txt = ""
    try:
        r1 = subprocess.run(["wl-paste", "-p", "--no-newline"], capture_output=True, text=True, timeout=1.2)
        sel_txt = redact_secrets((r1.stdout or "").strip())[:max_chars]
    except Exception:
        pass
    try:
        r2 = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, text=True, timeout=1.2)
        clip_txt = redact_secrets((r2.stdout or "").strip())[:max_chars]
    except Exception:
        pass
    return sel_txt, clip_txt


def capture_vision_context(
    include_screen: bool = False,
    region: bool = False,
    copy: bool = False,
    include_clipboard: bool = True,
) -> dict:
    """Unified Context & Vision Engine respecting user privacy controls."""
    priv = get_privacy_config()
    if not priv.get("enabled", True):
        return {
            "win": "Privacy Mode Active",
            "window": {},
            "project": {},
            "source": "privacy-disabled",
            "text": "",
            "ocr_text": "",
            "selection_text": "",
            "clipboard_text": "",
            "image": "",
            "copied": False,
            "privacy_filtered": True,
        }

    wmeta = get_active_window_meta() if priv.get("share_window", True) else {"label": "", "class": "", "title": "", "category": "", "pid": 0, "workspace": "", "geometry": ""}
    blocked = _is_window_blocked(wmeta.get("class", ""), wmeta.get("title", ""), priv)
    if blocked:
        wmeta["title"] = "[Private Window Redacted]"
        wmeta["label"] = f"{wmeta.get('class', 'App')}: [Private]"

    project = detect_active_project(wmeta.get("pid", 0), wmeta.get("title", "")) if (priv.get("share_project", True) and not blocked) else {"name": "", "path": "", "git_branch": ""}

    sel_text, clip_text = ("", "")
    if include_clipboard and not blocked:
        s_raw, c_raw = get_selection_and_clipboard()
        if priv.get("share_selection", True):
            sel_text = s_raw
        if priv.get("share_clipboard", True):
            clip_text = c_raw

    ocr_text = ""
    img_saved = ""
    geom = ""

    if include_screen and priv.get("share_ocr", True) and not blocked:
        if region:
            try:
                r = subprocess.run(["slurp"], capture_output=True, text=True, timeout=20)
                geom = (r.stdout or "").strip()
                if r.returncode != 0 or not geom:
                    return {
                        "win": "",
                        "source": "screen",
                        "text": "",
                        "image": "",
                        "cancelled": True,
                    }
            except Exception:
                pass
        grim_cmd = ["grim"] + (["-g", geom, "-"] if geom else ["-"])
        try:
            cap = subprocess.run(grim_cmd, capture_output=True, timeout=4)
            if cap.returncode == 0 and cap.stdout:
                RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
                SCREEN_FILE.write_bytes(cap.stdout)
                img_saved = str(SCREEN_FILE)
                ocr = subprocess.run(["tesseract", "stdin", "stdout"], input=cap.stdout, capture_output=True, timeout=8)
                if ocr.returncode == 0:
                    raw_ocr = re.sub(r"\n{3,}", "\n\n", ocr.stdout.decode("utf-8", "ignore")).strip()[:2000]
                    ocr_text = redact_secrets(raw_ocr)
        except Exception:
            pass

    copied = False
    primary_text = ocr_text if include_screen else (sel_text or clip_text)
    if copy and primary_text:
        subprocess.run(["wl-copy", "--", primary_text], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
        copied = True

    parts = []
    if project.get("name"):
        p_line = f"[Project: {project['name']} ({project['path']})" + (f" · branch:{project['git_branch']}" if project.get("git_branch") else "") + "]"
        parts.append(p_line)
    if ocr_text:
        parts.append(ocr_text)
    if sel_text and sel_text != ocr_text and (not include_screen or not copy):
        parts.append(f"[Selection]\n{sel_text[:800]}")
    elif clip_text and clip_text != ocr_text and (not include_screen or not copy):
        parts.append(f"[Clipboard]\n{clip_text[:800]}")

    combined_text = "\n\n".join(parts) if not copy else primary_text
    win_label = wmeta.get("label") or ""
    display_win = f"Screen ({win_label})"[:64] if (include_screen and win_label) else (win_label or ("Screen Region" if geom else "Full Screen"))
    source = "unified-vision" if include_screen else ("selection" if sel_text else "clipboard")

    log_event(
        "vision-context",
        f"screen={include_screen} app={wmeta.get('category','')} proj={project.get('name','')} ocr={len(ocr_text)} blocked={blocked}",
        engine="vision",
        level="Safe",
    )
    return {
        "win": display_win,
        "window": wmeta,
        "project": project,
        "source": source,
        "text": combined_text,
        "ocr_text": ocr_text,
        "selection_text": sel_text,
        "clipboard_text": clip_text,
        "image": img_saved,
        "copied": copied,
        "privacy_filtered": blocked,
    }


def encode_image_part(img_path: Path) -> dict | None:
    if not img_path or not img_path.is_file():
        return None
    ext = img_path.suffix.lstrip(".").lower() or "png"
    mime = "image/jpeg" if ext in ("jpg", "jpeg") else f"image/{ext}"
    b64_str = base64.b64encode(img_path.read_bytes()).decode("ascii")
    return {"type": "image_url", "image_url": {"url": f"data:{mime};base64,{b64_str}"}}


PREV_OCR_FILE = RUNTIME_DIR / "prev_screen_ocr.txt"


def capture_screen_diff() -> dict:
    """Capture current screen OCR and compute added/removed lines relative to previous capture."""
    prev_lines = []
    if PREV_OCR_FILE.exists():
        prev_lines = [ln.strip() for ln in PREV_OCR_FILE.read_text(encoding="utf-8", errors="ignore").splitlines() if ln.strip()]
    cur_ctx = capture_vision_context(include_screen=True, region=False, copy=False, include_clipboard=False)
    cur_ocr = cur_ctx.get("ocr_text") or ""
    cur_lines = [ln.strip() for ln in cur_ocr.splitlines() if ln.strip()]
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    PREV_OCR_FILE.write_text(cur_ocr, encoding="utf-8")

    prev_set = set(prev_lines)
    cur_set = set(cur_lines)
    added = [ln for ln in cur_lines if ln not in prev_set][:12]
    removed = [ln for ln in prev_lines if ln not in cur_set][:12]
    return {
        "win": cur_ctx.get("win", ""),
        "changed": bool(added or removed),
        "added": added,
        "removed": removed,
        "total_lines": len(cur_lines),
    }


def cmd_screen_grab(args):
    res = capture_vision_context(
        include_screen=True,
        region=bool(getattr(args, "region", False)),
        copy=bool(getattr(args, "copy", False)),
        include_clipboard=not bool(getattr(args, "copy", False)),
    )
    sys.stdout.write(json.dumps(res, ensure_ascii=False) + "\n")


def cmd_context_grab(_args):
    res = capture_vision_context(include_screen=False, region=False, copy=False, include_clipboard=True)
    sys.stdout.write(json.dumps(res, ensure_ascii=False) + "\n")
