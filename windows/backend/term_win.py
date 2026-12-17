"""Interactive terminal bridge for Jimmy TermiNotch on Windows (and Linux fallback).

Speaks the exact JSON stdin/stdout protocol expected by TermiNotchPage.qml without
requiring tmux or external PTY DLLs on Windows.
"""
from __future__ import annotations

import html
import json
import os
import subprocess
import sys
import threading

IS_WINDOWS = sys.platform == "win32"


def _render_html(lines: list[str], prompt: str, buf: str, cursor_pos: int, rows: int) -> str:
    visible = list(lines[-(max(1, rows - 1)) :])
    out_html: list[str] = []
    for ln in visible:
        esc = html.escape(ln).replace(" ", "&nbsp;")
        out_html.append(f'<span style="color:#E5E5EA;">{esc}</span>' if esc else "&nbsp;")

    left = html.escape(buf[:cursor_pos]).replace(" ", "&nbsp;")
    cur_ch = html.escape(buf[cursor_pos : cursor_pos + 1] or " ").replace(" ", "&nbsp;")
    right = html.escape(buf[cursor_pos + 1 :]).replace(" ", "&nbsp;")
    p_esc = html.escape(prompt).replace(" ", "&nbsp;")
    prompt_html = (
        f'<span style="color:#30D158;font-weight:600;">{p_esc}</span>'
        f'<span style="color:#FFFFFF;">{left}</span>'
        f'<span style="color:#000000;background-color:#FFFFFF;">{cur_ch}</span>'
        f'<span style="color:#FFFFFF;">{right}</span>'
    )
    out_html.append(prompt_html)
    while len(out_html) < rows:
        out_html.append("&nbsp;")
    return "<br>".join(out_html[-rows:])


def main() -> None:
    cols = int(sys.argv[1]) if len(sys.argv) > 1 else 74
    rows = int(sys.argv[2]) if len(sys.argv) > 2 else 12
    cwd = os.path.expanduser("~")
    shell_name = "powershell" if IS_WINDOWS else "sh"
    screen_lines: list[str] = ["Jimmy Termi-Notch ready. Type commands below:"]
    line_buf = ""
    cursor = 0
    cmd_busy = False
    history: list[str] = []
    hist_idx = -1
    lock = threading.Lock()

    def short_prompt() -> str:
        tail = os.path.basename(cwd.rstrip("\\/")) or cwd
        return f"PS {tail}> " if IS_WINDOWS else f"{tail}$ "

    def emit() -> None:
        payload = {
            "html": _render_html(screen_lines, short_prompt(), line_buf, cursor, rows),
            "alt": False,
            "cmd": shell_name,
            "empty": len(line_buf) == 0,
            "cwd": cwd,
            "cols": cols,
            "rows": rows,
        }
        sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
        sys.stdout.flush()

    def run_cmd(raw_cmd: str) -> None:
        nonlocal cwd, cmd_busy
        cmd = raw_cmd.strip()
        screen_lines.append(short_prompt() + raw_cmd)
        if not cmd:
            cmd_busy = False
            emit()
            return
        cmd_busy = True
        emit()
        try:
            history.append(raw_cmd)
            low = cmd.lower()
            if low in ("cls", "clear"):
                screen_lines.clear()
                return
            if low == "cd" or low.startswith("cd "):
                target = cmd[2:].strip().strip('"').strip("'")
                new_dir = os.path.expanduser("~") if not target else os.path.abspath(os.path.join(cwd, os.path.expanduser(target)))
                if os.path.isdir(new_dir):
                    cwd = new_dir
                else:
                    screen_lines.append(f"cd: directory not found: {target}")
                return

            argv = (
                ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command", cmd]
                if IS_WINDOWS
                else ["sh", "-c", cmd]
            )
            flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            try:
                proc = subprocess.run(
                    argv,
                    cwd=cwd,
                    capture_output=True,
                    text=True,
                    timeout=20,
                    errors="replace",
                    creationflags=flags,
                )
                combined = ((proc.stdout or "") + ("\n" + proc.stderr if proc.stderr else "")).strip("\r\n")
                if combined:
                    for ln in combined.splitlines()[-80:]:
                        screen_lines.append(ln.rstrip("\r"))
            except subprocess.TimeoutExpired:
                screen_lines.append("[timed out after 20s]")
            except Exception as e:
                screen_lines.append(f"Error: {e}")
            if len(screen_lines) > 120:
                del screen_lines[:-120]
        finally:
            cmd_busy = False
            emit()

    emit()

    for raw in sys.stdin:
        s = raw.strip()
        if not s:
            continue
        try:
            msg = json.loads(s)
        except Exception:
            continue
        t = msg.get("type")
        with lock:
            if t == "resize":
                cols = max(30, min(160, int(msg.get("cols") or cols)))
                rows = max(6, min(50, int(msg.get("rows") or rows)))
                emit()
            elif t == "reset":
                screen_lines[:] = ["Session reset."]
                line_buf = ""
                cursor = 0
                cwd = os.path.expanduser("~")
                emit()
            elif t == "paste":
                txt = str(msg.get("text") or "").replace("\r\n", "\n")
                if "\n" in txt:
                    parts = txt.split("\n")
                    first = line_buf[:cursor] + parts[0] + line_buf[cursor:]
                    line_buf = ""
                    cursor = 0
                    run_cmd(first)
                    for extra in parts[1:-1]:
                        run_cmd(extra)
                    line_buf = parts[-1]
                    cursor = len(line_buf)
                else:
                    line_buf = line_buf[:cursor] + txt + line_buf[cursor:]
                    cursor += len(txt)
                emit()
            elif t == "key":
                hx = str(msg.get("hex") or "").strip()
                if not hx:
                    continue
                try:
                    data = bytes(int(tok, 16) for tok in hx.split())
                except Exception:
                    continue
                if data in (b"\r", b"\n"):
                    to_run = line_buf
                    line_buf = ""
                    cursor = 0
                    hist_idx = -1
                    threading.Thread(target=run_cmd, args=(to_run,), daemon=True).start()
                elif data in (b"\x7f", b"\x08"):
                    if cursor > 0:
                        line_buf = line_buf[: cursor - 1] + line_buf[cursor:]
                        cursor -= 1
                    emit()
                elif data == b"\x1b[3~":
                    if cursor < len(line_buf):
                        line_buf = line_buf[:cursor] + line_buf[cursor + 1 :]
                    emit()
                elif data == b"\x1b[D":
                    cursor = max(0, cursor - 1)
                    emit()
                elif data == b"\x1b[C":
                    cursor = min(len(line_buf), cursor + 1)
                    emit()
                elif data in (b"\x1b[H", b"\x01"):
                    cursor = 0
                    emit()
                elif data in (b"\x1b[F", b"\x05"):
                    cursor = len(line_buf)
                    emit()
                elif data == b"\x1b[A":
                    if history:
                        hist_idx = len(history) - 1 if hist_idx < 0 else max(0, hist_idx - 1)
                        line_buf = history[hist_idx]
                        cursor = len(line_buf)
                    emit()
                elif data == b"\x1b[B":
                    if history and hist_idx >= 0:
                        hist_idx += 1
                        if hist_idx >= len(history):
                            hist_idx = -1
                            line_buf = ""
                        else:
                            line_buf = history[hist_idx]
                        cursor = len(line_buf)
                    emit()
                elif data == b"\x03":
                    screen_lines.append(short_prompt() + line_buf + "^C")
                    line_buf = ""
                    cursor = 0
                    emit()
                elif data == b"\x0c":
                    screen_lines.clear()
                    emit()
                elif data == b"\x15":
                    line_buf = line_buf[cursor:]
                    cursor = 0
                    emit()
                else:
                    txt = data.decode("utf-8", errors="ignore")
                    printable = "".join(ch for ch in txt if ch >= " ")
                    if printable:
                        line_buf = line_buf[:cursor] + printable + line_buf[cursor:]
                        cursor += len(printable)
                        emit()


if __name__ == "__main__":
    main()
