#!/usr/bin/env python3
"""Real PTY terminal bridge for Jimmy TermiNotch backed by tmux."""
from __future__ import annotations

import html
import json
import os
import re
import subprocess
import sys
import threading
import time

SESSION = "jimmy_notch_term"

ANSI_16 = [
    "#1C1C1E", "#FF453A", "#30D158", "#FFD60A",
    "#0A84FF", "#BF5AF2", "#64D2FF", "#E5E5EA",
    "#636366", "#FF6961", "#5EEAD4", "#FFE66D",
    "#5AC8FA", "#DA8FFF", "#70D7FF", "#FFFFFF",
]


def color_256(n: int) -> str:
    if n < 0:
        return "#E5E7EB"
    if n < 16:
        return ANSI_16[n]
    if n < 232:
        n -= 16
        r = (n // 36) * 51
        g = ((n // 6) % 6) * 51
        b = (n % 6) * 51
        return f"#{r:02x}{g:02x}{b:02x}"
    v = 8 + (n - 232) * 10
    v = max(0, min(255, v))
    return f"#{v:02x}{v:02x}{v:02x}"


SGR_RE = re.compile(r"\x1b\[([0-9;:]*)m")
OTHER_ESC_RE = re.compile(r"\x1b(?:\][^\x07\x1b]*(?:\x07|\x1b\\)|\[[0-9;?]*[A-Za-ln-z]|[@-Z\\-_])")


def render_screen_html(raw: str, cx: int, cy: int, cursor_vis: bool, rows: int) -> str:
    lines = raw.split("\n")
    # tmux capture-pane appends trailing newline
    if len(lines) > rows:
        lines = lines[:rows]
    while len(lines) < rows:
        lines.append("")

    html_lines: list[str] = []
    fg: str | None = None
    bg: str | None = None
    bold = False
    dim = False
    inv = False

    def apply_sgr(params_str: str) -> None:
        nonlocal fg, bg, bold, dim, inv
        if not params_str:
            fg = None; bg = None; bold = False; dim = False; inv = False
            return
        parts = [int(p) if p.isdigit() else 0 for p in params_str.replace(":", ";").split(";")]
        i = 0
        n = len(parts)
        while i < n:
            c = parts[i]
            if c == 0:
                fg = None; bg = None; bold = False; dim = False; inv = False
            elif c == 1:
                bold = True
            elif c == 2:
                dim = True
            elif c == 7:
                inv = True
            elif c == 22:
                bold = False; dim = False
            elif c == 27:
                inv = False
            elif 30 <= c <= 37:
                fg = ANSI_16[c - 30 + (8 if bold else 0)]
            elif 90 <= c <= 97:
                fg = ANSI_16[c - 90 + 8]
            elif c == 39:
                fg = None
            elif 40 <= c <= 47:
                bg = ANSI_16[c - 40]
            elif 100 <= c <= 107:
                bg = ANSI_16[c - 100 + 8]
            elif c == 49:
                bg = None
            elif c in (38, 48) and i + 1 < n:
                mode = parts[i + 1]
                col = None
                if mode == 5 and i + 2 < n:
                    col = color_256(parts[i + 2])
                    i += 2
                elif mode == 2 and i + 4 < n:
                    r, g, b = parts[i + 2], parts[i + 3], parts[i + 4]
                    col = f"#{max(0,min(255,r)):02x}{max(0,min(255,g)):02x}{max(0,min(255,b)):02x}"
                    i += 4
                if col:
                    if c == 38:
                        fg = col
                    else:
                        bg = col
            i += 1

    def emit_span(text: str, e_fg: str | None, e_bg: str | None, e_bold: bool, e_dim: bool, e_inv: bool) -> str:
        if not text:
            return ""
        esc = html.escape(text).replace(" ", "&nbsp;")
        rfg = e_fg or "#E5E7EB"
        rbg = e_bg
        if e_inv:
            rfg, rbg = (rbg or "#09090B"), rfg
        styles = []
        if rfg != "#E5E7EB":
            styles.append(f"color:{rfg}")
        if rbg:
            styles.append(f"background-color:{rbg}")
        if e_bold:
            styles.append("font-weight:700")
        if e_dim and not e_inv:
            styles.append("color:#6B7280")
        if not styles:
            return esc
        return f"<span style='{';'.join(styles)}'>{esc}</span>"

    for row_idx, raw_line in enumerate(lines):
        clean_line = OTHER_ESC_RE.sub("", raw_line.replace("\r", ""))
        # Tokenize into (char, fg, bg, bold, dim, inv) only on cursor row for exact cursor placement
        if cursor_vis and row_idx == cy:
            cells: list[tuple[str, str | None, str | None, bool, bool, bool]] = []
            pos = 0
            for m in SGR_RE.finditer(clean_line):
                chunk = clean_line[pos:m.start()]
                for ch in chunk:
                    cells.append((ch, fg, bg, bold, dim, inv))
                apply_sgr(m.group(1))
                pos = m.end()
            for ch in clean_line[pos:]:
                cells.append((ch, fg, bg, bold, dim, inv))
            while len(cells) <= cx:
                cells.append((" ", None, None, False, False, False))
            # Render cells grouping contiguous styles
            out_parts: list[str] = []
            cur_style = None
            buf: list[str] = []
            for col_idx, (ch, c_fg, c_bg, c_bold, c_dim, c_inv) in enumerate(cells):
                if col_idx == cx:
                    st = ("#000000", "#FFFFFF", False, False, False)
                else:
                    st = (c_fg, c_bg, c_bold, c_dim, c_inv)
                if st != cur_style:
                    if buf and cur_style is not None:
                        out_parts.append(emit_span("".join(buf), *cur_style))
                        buf = []
                    cur_style = st
                buf.append(ch)
            if buf and cur_style is not None:
                out_parts.append(emit_span("".join(buf), *cur_style))
            html_lines.append("".join(out_parts) or "&nbsp;")
        else:
            out_parts = []
            pos = 0
            for m in SGR_RE.finditer(clean_line):
                chunk = clean_line[pos:m.start()]
                if chunk:
                    out_parts.append(emit_span(chunk, fg, bg, bold, dim, inv))
                apply_sgr(m.group(1))
                pos = m.end()
            tail = clean_line[pos:]
            if tail:
                out_parts.append(emit_span(tail, fg, bg, bold, dim, inv))
            html_lines.append("".join(out_parts) or "&nbsp;")

    return "<br>".join(html_lines)


def tmux_env() -> dict[str, str]:
    env = os.environ.copy()
    home = os.path.expanduser("~")
    extra = [
        f"{home}/.local/bin",
        f"{home}/.bun/bin",
        f"{home}/.local/share/mise/shims",
        "/usr/local/bin",
        "/usr/bin",
    ]
    cur = env.get("PATH", "")
    parts = [p for p in extra if p not in cur.split(":")]
    env["PATH"] = ":".join(parts + ([cur] if cur else []))
    env["TERM"] = "xterm-256color"
    env["COLORTERM"] = "truecolor"
    return env


def ensure_session(cols: int, rows: int) -> None:
    r = subprocess.run(["tmux", "has-session", "-t", SESSION], capture_output=True)
    if r.returncode == 0:
        return
    shell = os.environ.get("SHELL") or "/bin/bash"
    home = os.path.expanduser("~")
    subprocess.run(
        [
            "tmux", "new-session", "-d", "-s", SESSION,
            "-c", home, "-x", str(cols), "-y", str(rows),
            shell, "-l",
        ],
        env=tmux_env(),
        capture_output=True,
    )
    subprocess.run(["tmux", "set-option", "-t", SESSION, "status", "off"], capture_output=True)
    subprocess.run(["tmux", "set-option", "-t", SESSION, "default-terminal", "tmux-256color"], capture_output=True)


def main() -> None:
    cols = int(sys.argv[1]) if len(sys.argv) > 1 else 74
    rows = int(sys.argv[2]) if len(sys.argv) > 2 else 15
    ensure_session(cols, rows)

    lock = threading.Lock()
    wake = threading.Event()
    stop = threading.Event()
    size_state = {"cols": cols, "rows": rows}

    def stdin_loop() -> None:
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            try:
                msg = json.loads(raw)
            except Exception:
                continue
            t = msg.get("type")
            with lock:
                ensure_session(size_state["cols"], size_state["rows"])
                if t == "key":
                    hx = str(msg.get("hex") or "").strip()
                    if hx:
                        toks = hx.split()
                        subprocess.run(["tmux", "send-keys", "-t", SESSION, "-H", *toks], capture_output=True)
                elif t == "paste":
                    txt = str(msg.get("text") or "")
                    if txt:
                        p = subprocess.run(["tmux", "load-buffer", "-"], input=txt.encode("utf-8"), capture_output=True)
                        if p.returncode == 0:
                            subprocess.run(["tmux", "paste-buffer", "-d", "-t", SESSION], capture_output=True)
                elif t == "resize":
                    nc = max(30, min(160, int(msg.get("cols") or 74)))
                    nr = max(6, min(50, int(msg.get("rows") or 15)))
                    size_state["cols"] = nc
                    size_state["rows"] = nr
                    subprocess.run(["tmux", "resize-window", "-t", SESSION, "-x", str(nc), "-y", str(nr)], capture_output=True)
                elif t == "reset":
                    subprocess.run(["tmux", "kill-session", "-t", SESSION], capture_output=True)
                    ensure_session(size_state["cols"], size_state["rows"])
            wake.set()
        stop.set()
        wake.set()

    threading.Thread(target=stdin_loop, daemon=True).start()

    last_sig = ""
    active_until = time.time() + 1.5

    while not stop.is_set():
        with lock:
            ensure_session(size_state["cols"], size_state["rows"])
            meta_r = subprocess.run(
                [
                    "tmux", "display-message", "-t", SESSION, "-p",
                    "#{cursor_x}\t#{cursor_y}\t#{cursor_flag}\t#{alternate_on}\t#{pane_current_command}\t#{pane_current_path}\t#{pane_width}\t#{pane_height}",
                ],
                capture_output=True,
                text=True,
            )
            cap_r = subprocess.run(
                ["tmux", "capture-pane", "-t", SESSION, "-e", "-p"],
                capture_output=True,
                text=True,
            )

        meta_parts = (meta_r.stdout or "").rstrip("\n").split("\t")
        if len(meta_parts) >= 8:
            cx = int(meta_parts[0] or 0)
            cy = int(meta_parts[1] or 0)
            cvis = meta_parts[2] != "0"
            alt = meta_parts[3] == "1"
            cmd = meta_parts[4]
            cwd = meta_parts[5]
            pw = int(meta_parts[6] or size_state["cols"])
            ph = int(meta_parts[7] or size_state["rows"])
            raw_cap = cap_r.stdout or ""
            sig = f"{cx}:{cy}:{cvis}:{alt}:{cmd}:{cwd}:{pw}:{ph}:{raw_cap}"
            if sig != last_sig:
                last_sig = sig
                active_until = time.time() + 1.2
                rendered = render_screen_html(raw_cap, cx, cy, cvis, ph)
                payload = {
                    "html": rendered,
                    "alt": alt,
                    "cmd": cmd,
                    "cwd": cwd,
                    "cols": pw,
                    "rows": ph,
                }
                sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
                sys.stdout.flush()

        wait_s = 0.055 if time.time() < active_until else 0.14
        wake.wait(wait_s)
        wake.clear()


if __name__ == "__main__":
    main()
