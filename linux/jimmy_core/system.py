#!/usr/bin/env python3
"""System telemetry, Shelf, Clipboard, Agents monitor, Cursor Watcher, Prefs, and L2 Confirm handlers."""
from __future__ import annotations

import json
import math
import os
import re
import shutil
import socket
import subprocess
import sys
import time
import urllib.parse
from pathlib import Path

from .config import DATA_DIR, PINS_FILE, POWER_FILE, PREFS_FILE, RECAP_FILE, RUNTIME_DIR, SHELF_FILE, emit, format_size
from .db import log_event
from .voice import llm_once


def cpu_pct() -> int:
    def snap():
        vals = [int(x) for x in Path("/proc/stat").read_text().splitlines()[0].split()[1:]]
        return sum(vals), vals[3] + (vals[4] if len(vals) > 4 else 0)

    t1, i1 = snap()
    time.sleep(0.12)
    t2, i2 = snap()
    dt = t2 - t1
    return round(100 * (dt - (i2 - i1)) / dt) if dt > 0 else 0


def cpu_temp() -> str:
    try:
        for hw in Path("/sys/class/hwmon").iterdir():
            if (hw / "name").exists() and (hw / "name").read_text().strip() == "coretemp":
                t1 = hw / "temp1_input"
                if t1.exists():
                    return f"{int(t1.read_text().strip()) // 1000}°C"
        for tz in Path("/sys/class/thermal").glob("thermal_zone*"):
            if (tz / "type").exists() and (tz / "type").read_text().strip() in ("x86_pkg_temp", "TCPU"):
                return f"{int((tz / 'temp').read_text().strip()) // 1000}°C"
    except Exception:
        pass
    return ""


def ram_line() -> str:
    info = {}
    for line in Path("/proc/meminfo").read_text().splitlines():
        k, _, v = line.partition(":")
        info[k] = int(v.split()[0])
    total = info.get("MemTotal", 0) / 1048576
    used = total - info.get("MemAvailable", 0) / 1048576
    pct = round(100 * used / total) if total else 0
    return f"RAM {used:.1f}/{total:.1f} GB ({pct}%)"


def gpu_line() -> str:
    try:
        out = subprocess.run(
            [
                "nvidia-smi",
                "--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu",
                "--format=csv,noheader,nounits",
            ],
            capture_output=True,
            text=True,
            timeout=2,
        ).stdout.strip().splitlines()
        if out:
            u, mu, mt, t = [x.strip() for x in out[0].split(",")]
            return f"GPU {u}% · {int(float(mu))}/{int(float(mt))} MB · {round(float(t))}°C"
    except Exception:
        pass
    return "GPU n/a"


def disk_line() -> str:
    u = shutil.disk_usage("/")
    used = u.used / 1073741824
    total = u.total / 1073741824
    return f"Disk {used:.0f}/{total:.0f} GB ({round(100 * used / total)}%)"


def stats_text() -> str:
    temp = cpu_temp()
    cpu = f"CPU {cpu_pct()}%" + (f" · {temp}" if temp else "") + f" · load {os.getloadavg()[0]:.1f}"
    lines = [cpu, ram_line(), gpu_line(), disk_line()]
    try:
        ac_bin = Path.home() / ".local" / "bin" / "aliencenter_cli.py"
        if ac_bin.exists():
            raw = subprocess.run(["python3", str(ac_bin), "state", "--json"], capture_output=True, text=True, timeout=1.5).stdout
            st = json.loads(raw or "{}")
            fans = st.get("fans", {}).get("items", [])
            ctl = st.get("control", {})
            fan_str = " · ".join(f"{f.get('label','Fan')} {f.get('rpm',0)} RPM" for f in fans)
            prof = ctl.get("thermal_profile") or ""
            fmode = ctl.get("fan_mode") or ""
            if fan_str or prof:
                lines.append(f"Alienware: {prof}/{fmode}" + (f" · {fan_str}" if fan_str else ""))
    except Exception:
        pass
    return "\n".join(lines)


def salat_text() -> str:
    bar_file = Path.home() / ".local" / "share" / "jimmy" / "athan" / "bar.json"
    if not bar_file.exists():
        bar_file = Path.home() / ".local" / "share" / "caelestia-athan" / "bar.json"
    if not bar_file.exists():
        return "Salat data unavailable (open Prayer page to sync)."
    try:
        d = json.loads(bar_file.read_text(encoding="utf-8"))
        city = d.get("city") or "Khouribga"
        hijri = d.get("hijri") or ""
        nxt = d.get("next") or ""
        nxt_t = d.get("nextTime") or ""
        rem = d.get("remaining") or ""
        sched = d.get("all") or d.get("schedule") or {}
        times = " · ".join(f"{k} {sched[k]}" for k in ("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha") if k in sched)
        return f"Salat {city}" + (f" ({hijri})" if hijri else "") + f"\nNext: {nxt} {nxt_t} (ba9i {rem})\n{times}"
    except Exception as exc:
        return f"Salat error: {exc}"


def volume_text() -> str:
    r = subprocess.run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], capture_output=True, text=True)
    m = re.search(r"([\d.]+)", r.stdout or "")
    pct = round(float(m.group(1)) * 100) if m else 0
    return f"Volume {pct}%" + (" (muted)" if "MUTED" in (r.stdout or "") else "")


def volume_action(args: list[str]) -> str:
    a = args[0].lower() if args else ""
    if a in ("mute", "unmute", "toggle"):
        subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", {"mute": "1", "unmute": "0"}.get(a, "toggle")])
    elif re.fullmatch(r"\d{1,3}%?", a):
        subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", a.rstrip("%") + "%"])
    elif re.fullmatch(r"[+-]\d{1,2}%?", a):
        subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", a.lstrip("+-") + "%" + a[0]])
    elif a in ("up", "down"):
        subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "5%" + ("+" if a == "up" else "-")])
    return volume_text()


def brightness_value() -> int:
    try:
        out = subprocess.run(["brightnessctl", "-m"], capture_output=True, text=True).stdout.strip()
        m = re.search(r"(\d+)%", out.split(",")[3]) if out.count(",") >= 3 else None
        return int(m.group(1)) if m else 0
    except Exception:
        return 0


def brightness_action(args: list[str]) -> str:
    a = args[0].lower() if args else ""
    if re.fullmatch(r"\d{1,3}%?", a):
        subprocess.run(["brightnessctl", "set", a.rstrip("%") + "%"])
    elif re.fullmatch(r"[+-]\d{1,2}", a):
        subprocess.run(["brightnessctl", "set", a[1:] + "%" + a[0]])
    elif a in ("up", "down"):
        subprocess.run(["brightnessctl", "set", "5%+" if a == "up" else "5%-"])
    return f"Brightness {brightness_value()}%"


POWER_UNITS = {
    "shutdown": "poweroff",
    "poweroff": "poweroff",
    "restart": "reboot",
    "reboot": "reboot",
    "sleep": "suspend",
    "suspend": "suspend",
}


def cmd_power_do(args):
    action = args.action if args.action in POWER_UNITS else "shutdown"
    POWER_FILE.unlink(missing_ok=True)
    if args.behavior != "allow":
        log_event("power", f"{action} cancelled", level="L2", status="cancelled")
        emit({"delta": "Cancelled.", "done": True, "local": True})
        return
    log_event("power", action, level="L2", status="ok")
    subprocess.Popen(
        ["bash", "-c", f"sleep 1; systemctl {POWER_UNITS[action]}"],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    emit({"delta": f"{action.capitalize()} in 1s.", "done": True, "local": True})


def cmd_clean_do(args):
    POWER_FILE.unlink(missing_ok=True)
    if args.behavior != "allow":
        log_event("clean", "cancelled", level="L2", status="cancelled")
        emit({"delta": "Cancelled.", "done": True, "local": True})
        return
    clean_sh = Path.home() / ".local" / "bin" / "clean-caches.sh"
    if clean_sh.exists():
        subprocess.run([str(clean_sh)], capture_output=True, timeout=15)
    trash = Path.home() / ".local" / "share" / "Trash" / "files"
    if trash.exists():
        subprocess.run(["rm", "-rf", str(trash)], capture_output=True, timeout=10)
        trash.mkdir(parents=True, exist_ok=True)
    log_event("clean", "done", level="L2", status="ok")
    msg = f"Cleaned! {disk_line()}"
    subprocess.run(["qs", "ipc", "-c", "jimmy", "call", "notch", "showTimer", "Disk Cleaned", msg], capture_output=True, timeout=2)
    emit({"delta": msg, "done": True, "local": True})


def find_pdf(prompt: str) -> Path | None:
    for m in re.finditer(r"((?:~|/)[^\n]*?\.pdf)\b", prompt, re.IGNORECASE):
        cand = Path(os.path.expanduser(m.group(1).strip()))
        if cand.is_file():
            return cand
    return None


def summarize_pdf(path: Path):
    try:
        text = subprocess.run(["pdftotext", "-layout", str(path), "-"], capture_output=True, text=True, timeout=30).stdout
    except Exception:
        text = ""
    if len(text.strip()) < 10:
        emit({"error": "PDF: ma qdertch n9ra had l-fichier."})
        emit({"done": True})
        return
    clipped = text[:18000]
    out = llm_once(
        "You are Jimmy. Summarize the PDF text the user gives you in Moroccan Darija written in Latin letters "
        "(never Arabic script). Give 6-10 short bullet points: main idea, key numbers/names, and action items. "
        "No intro fluff.",
        clipped,
        max_tokens=900,
    )
    if not out:
        emit({"error": "Summary failed (API)."})
    else:
        emit({"delta": out})
    emit({"done": True})


def cmd_pdf(args):
    path = Path(os.path.expanduser(args.path))
    if not path.is_file():
        sys.stdout.write(json.dumps({"error": "PDF not found"}) + "\n")
        return
    log_event("pdf", str(path), engine="fast", level="L0")
    summarize_pdf(path)


# Shelf & Clipboard
def load_shelf() -> list[dict]:
    if not SHELF_FILE.exists():
        return []
    try:
        items = json.loads(SHELF_FILE.read_text())
        return items if isinstance(items, list) else []
    except Exception:
        return []


def save_shelf(items: list[dict]):
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    SHELF_FILE.write_text(json.dumps(items, ensure_ascii=False, indent=2))


def normalize_path(raw: str) -> str:
    s = raw.strip()
    if s.startswith("file://"):
        s = urllib.parse.unquote(urllib.parse.urlparse(s).path)
    return s


def shelf_metadata(path_str: str) -> dict | None:
    p = Path(path_str)
    if not p.exists():
        return None
    is_dir = p.is_dir()
    ext = "folder" if is_dir else (p.suffix.lstrip(".").lower() or "file")
    size_label = "Folder"
    if not is_dir:
        try:
            size_label = format_size(p.stat().st_size)
        except Exception:
            size_label = "File"
    return {
        "path": str(p),
        "name": p.name or str(p),
        "ext": ext[:6],
        "isDir": is_dir,
        "size": size_label,
    }


def cmd_shelf_list(_args):
    items = [m for it in load_shelf() if (m := shelf_metadata(it.get("path", "")))]
    save_shelf(items)
    sys.stdout.write(json.dumps(items, ensure_ascii=False) + "\n")


def cmd_shelf_add(args):
    items = load_shelf()
    existing = {it.get("path") for it in items}
    added = []
    for raw in args.paths:
        for line in raw.splitlines():
            p = normalize_path(line)
            if not p or p in existing:
                continue
            meta = shelf_metadata(p)
            if meta:
                items.insert(0, meta)
                existing.add(p)
                added.append(meta["name"])
    items = items[:24]
    save_shelf(items)
    sys.stdout.write(json.dumps({"items": items, "added": added}, ensure_ascii=False) + "\n")


def cmd_shelf_paste(_args):
    p = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, text=True, timeout=3)
    raw = (p.stdout or "").strip()
    if not raw:
        sys.stdout.write(json.dumps({"items": load_shelf(), "added": []}) + "\n")
        return

    class A:
        paths = [raw]

    cmd_shelf_add(A())


def cmd_shelf_remove(args):
    target = normalize_path(args.path)
    items = [it for it in load_shelf() if it.get("path") != target]
    save_shelf(items)
    sys.stdout.write(json.dumps(items, ensure_ascii=False) + "\n")


def cmd_shelf_clear(_args):
    save_shelf([])
    sys.stdout.write("[]\n")


def cmd_clip_list(_args):
    try:
        proc = subprocess.run(["cliphist", "list"], capture_output=True, text=True, timeout=3)
        out = proc.stdout or ""
    except Exception:
        out = ""
    items = []
    for line in out.splitlines():
        if "\t" not in line:
            continue
        cid, preview = line.split("\t", 1)
        if preview.startswith("[[ binary data"):
            continue
        items.append({"id": cid.strip(), "text": preview.strip()})
        if len(items) >= 15:
            break
    sys.stdout.write(json.dumps(items, ensure_ascii=False) + "\n")


def cmd_clip_copy(args):
    try:
        dec = subprocess.run(["cliphist", "decode", args.id], capture_output=True, timeout=3)
        if dec.returncode == 0:
            subprocess.run(["wl-copy"], input=dec.stdout, timeout=3)
            sys.stdout.write('{"ok":true}\n')
            return
    except Exception as exc:
        sys.stdout.write(json.dumps({"ok": False, "error": str(exc)}) + "\n")
        return
    sys.stdout.write('{"ok":false}\n')


# Feature 5: Smart Shelf Pinned Snippets & Instant File Actions (OCR / Compress / KB Index)
def load_pins() -> list[dict]:
    if not PINS_FILE.exists():
        return []
    try:
        items = json.loads(PINS_FILE.read_text(encoding="utf-8"))
        return items if isinstance(items, list) else []
    except Exception:
        return []


def save_pins(items: list[dict]):
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    tmp = PINS_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(items[:30], ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(PINS_FILE)


def cmd_pins_list(_args):
    sys.stdout.write(json.dumps(load_pins(), ensure_ascii=False) + "\n")


def cmd_pins_add(args):
    text = " ".join(args.text).strip()
    if not text:
        sys.stdout.write(json.dumps({"ok": False, "items": load_pins()}) + "\n")
        return
    items = load_pins()
    if not any(it.get("text") == text for it in items):
        label = (getattr(args, "label", "") or text.splitlines()[0][:28]).strip()
        items.insert(0, {"id": f"pin_{int(time.time()*1000)}", "label": label, "text": text[:2000], "ts": time.time()})
        save_pins(items)
    sys.stdout.write(json.dumps({"ok": True, "items": load_pins()}, ensure_ascii=False) + "\n")


def cmd_pins_paste(_args):
    p = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, text=True, timeout=3)
    raw = (p.stdout or "").strip()
    if not raw:
        sys.stdout.write(json.dumps({"ok": False, "items": load_pins(), "error": "Clipboard empty"}) + "\n")
        return

    class _A:
        text = [raw]
        label = ""

    cmd_pins_add(_A())


def cmd_pins_remove(args):
    pid = str(args.id or "").strip()
    items = [it for it in load_pins() if str(it.get("id")) != pid]
    save_pins(items)
    sys.stdout.write(json.dumps({"ok": True, "items": items}, ensure_ascii=False) + "\n")


def cmd_pins_copy(args):
    pid = str(args.id or "").strip()
    hit = next((it for it in load_pins() if str(it.get("id")) == pid), None)
    if hit:
        subprocess.run(["wl-copy", "--", str(hit.get("text") or "")], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
        sys.stdout.write('{"ok":true}\n')
        return
    sys.stdout.write('{"ok":false}\n')


def cmd_file_action(args):
    act = str(args.action or "").lower().strip()
    p = Path(normalize_path(args.path))
    if not p.is_file():
        sys.stdout.write(json.dumps({"ok": False, "error": "File not found"}) + "\n")
        return

    if act == "ocr":
        try:
            r = subprocess.run(["tesseract", str(p), "stdout"], capture_output=True, text=True, timeout=12)
            txt = (r.stdout or "").strip()
            if txt:
                subprocess.run(["wl-copy", "--", txt], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
                sys.stdout.write(json.dumps({"ok": True, "action": "ocr", "chars": len(txt), "preview": txt[:80]}, ensure_ascii=False) + "\n")
            else:
                sys.stdout.write(json.dumps({"ok": False, "action": "ocr", "error": "No text detected"}) + "\n")
        except Exception as exc:
            sys.stdout.write(json.dumps({"ok": False, "action": "ocr", "error": str(exc)}) + "\n")
        return

    if act == "compress":
        try:
            from PIL import Image
            orig_sz = p.stat().st_size
            img = Image.open(p)
            if img.mode in ("RGBA", "P", "LA"):
                img = img.convert("RGB")
            img.thumbnail((1920, 1920))
            out_p = p.with_name(f"{p.stem}_slim.jpg")
            img.save(out_p, "JPEG", quality=82, optimize=True)
            new_sz = out_p.stat().st_size
            pct = max(0, round(100 * (orig_sz - new_sz) / max(1, orig_sz)))
            # Auto-add compressed file to Shelf
            items = load_shelf()
            meta = shelf_metadata(str(out_p))
            if meta and not any(it.get("path") == str(out_p) for it in items):
                items.insert(0, meta)
                save_shelf(items[:24])
            sys.stdout.write(json.dumps({"ok": True, "action": "compress", "out": out_p.name, "savedPct": pct, "newSize": format_size(new_sz), "items": load_shelf()}, ensure_ascii=False) + "\n")
        except Exception as exc:
            sys.stdout.write(json.dumps({"ok": False, "action": "compress", "error": str(exc)}) + "\n")
        return

    sys.stdout.write(json.dumps({"ok": False, "error": f"Unknown file action: {act}"}) + "\n")


def get_agents_snapshot() -> dict:
    now = time.time()
    claude_file = RUNTIME_DIR / "claude-sessions.json"
    claude_list = []
    if claude_file.exists():
        try:
            raw = json.loads(claude_file.read_text())
            if isinstance(raw, dict):
                for s in raw.values():
                    if now - float(s.get("updated", 0)) < 7200:
                        claude_list.append(s)
                claude_list.sort(key=lambda x: float(x.get("updated", 0)), reverse=True)
        except Exception:
            pass

    def _fmt_rst(sec_val) -> str:
        s = max(0, int(sec_val or 0))
        d, rem_s = divmod(s, 86400)
        h, m = divmod(rem_s, 3600)
        m //= 60
        if d > 0:
            return f"{d}d{h}h"
        if h > 0:
            return f"{h}h{m:02d}m"
        return f"{m}m"

    oc = {}
    oc_bin = Path.home() / ".local" / "share" / "caelestia-opencode" / "opencode-stats"
    if oc_bin.exists():
        try:
            proc = subprocess.run([str(oc_bin)], capture_output=True, text=True, timeout=2)
            if proc.returncode == 0 and proc.stdout.strip():
                oc = json.loads(proc.stdout)
                hr = oc.get("hour") if isinstance(oc.get("hour"), dict) else {}
                ceil_v = int(hr.get("ceiling") or 0)
                reqs_v = int(hr.get("requests") or 0)
                if ceil_v > 0:
                    used_p = min(100, round(100 * reqs_v / ceil_v))
                    oc["used_pct"] = used_p
                    oc["left_pct"] = max(0, 100 - used_p)
                oc["hour_reqs"] = reqs_v
                oc["hour_ceiling"] = ceil_v
                ctx_u = int(oc.get("contextUsed") or 0)
                ctx_l = int(oc.get("contextLimit") or 0)
                if ctx_l > 0:
                    oc["context_pct"] = min(100, round(100 * ctx_u / ctx_l))
                oldest = hr.get("oldestAt")
                if oldest:
                    try:
                        from datetime import datetime, timezone
                        ts_old = datetime.fromisoformat(str(oldest).replace("Z", "+00:00")).timestamp()
                        rem_sec = max(0, int(ts_old + 3600 - time.time()))
                        oc["reset_str"] = _fmt_rst(rem_sec)
                    except Exception:
                        oc["reset_str"] = "1h"
                else:
                    oc["reset_str"] = "Ready"
        except Exception:
            pass

    # Live OpenCode sessions & recent tool calls from opencode.db (read-only)
    oc_db = Path.home() / ".local" / "share" / "opencode" / "opencode.db"
    if oc_db.exists():
        try:
            import sqlite3
            con = sqlite3.connect(f"file:{oc_db}?mode=ro", uri=True, timeout=0.6)
            cur = con.cursor()
            rows = cur.execute(
                "SELECT id, title, directory, summary_additions, summary_deletions, summary_files, cost, tokens_input, tokens_output, time_updated, time_busy, time_idle "
                "FROM session_v2 ORDER BY time_updated DESC LIMIT 4"
            ).fetchall()
            oc_sessions = []
            now_ms = int(now * 1000)
            for r in rows:
                sid, title, sdir, adds, dels, files, cost, tin, tout, t_upd, t_busy, t_idle = r
                t_upd = int(t_upd or 0)
                t_busy = int(t_busy or 0)
                t_idle = int(t_idle or 0)
                busy = bool(t_busy > t_idle and (now_ms - max(t_busy, t_upd)) < 120000)
                oc_sessions.append({
                    "id": sid,
                    "title": str(title or Path(str(sdir or "~")).name)[:46],
                    "dir": Path(str(sdir or "~")).name or "~",
                    "adds": int(adds or 0),
                    "dels": int(dels or 0),
                    "files": int(files or 0),
                    "cost": round(float(cost or 0.0), 3),
                    "tokens": int(tin or 0) + int(tout or 0),
                    "busy": busy,
                    "age_sec": max(0, int((now_ms - t_upd) / 1000)) if t_upd else 0,
                })
            oc["sessions"] = oc_sessions
            oc_tools = []
            oc_active = any(s["busy"] for s in oc_sessions)
            if oc_sessions:
                oc["session_title"] = oc_sessions[0]["title"]
                top_sid = oc_sessions[0]["id"]
                prows = cur.execute(
                    "SELECT data, time_updated FROM session_part WHERE session_id=? AND type='tool' ORDER BY time_updated DESC LIMIT 6",
                    (top_sid,),
                ).fetchall()
                for pd_raw, pt_upd in prows:
                    try:
                        pd = json.loads(pd_raw or "{}")
                        tname = str(pd.get("name") or "tool")
                        st_obj = pd.get("state") if isinstance(pd.get("state"), dict) else {}
                        st = str(st_obj.get("status") or "completed").lower()
                        inp = st_obj.get("input") if isinstance(st_obj.get("input"), dict) else {}
                        tgt = ""
                        for k in ("filePath", "path", "file", "command", "pattern", "query", "url"):
                            if inp.get(k):
                                v = str(inp[k]).strip().splitlines()[0]
                                if k in ("filePath", "path", "file"):
                                    v = Path(v).name
                                tgt = v[:44]
                                break
                        norm_st = "running" if st in ("running", "pending", "in_progress") else ("error" if st == "error" else "done")
                        if norm_st == "running" and (now_ms - int(pt_upd or 0)) < 120000:
                            oc_active = True
                        vmap = {"shell": "Run", "bash": "Run", "read": "Read", "edit": "Edit", "write": "Write", "grep": "Search", "glob": "Find"}
                        verb = vmap.get(tname.lower(), tname.replace("_", " ").title())
                        oc_tools.append({
                            "tool": tname,
                            "label": f"{verb} {tgt}".strip() if tgt else verb,
                            "target": tgt,
                            "status": norm_st,
                            "age_sec": max(0, int((now_ms - int(pt_upd or 0)) / 1000)) if pt_upd else 0,
                        })
                        if len(oc_tools) >= 4:
                            break
                    except Exception:
                        continue
            oc["recent_tools"] = oc_tools
            oc["is_active"] = oc_active
            oc["steps"] = len(oc_tools)
            if oc_sessions:
                oc["last_prompt"] = oc_sessions[0]["title"]
                oc["adds"] = oc_sessions[0]["adds"]
                oc["dels"] = oc_sessions[0]["dels"]
            if oc_tools:
                oc["live_tool"] = oc_tools[0]["label"]
            con.close()
        except Exception:
            pass

    agy = {}
    agy_home = Path.home() / ".gemini" / "antigravity-cli"
    agy_installed = agy_home.is_dir() or bool(shutil.which("agy")) or (Path.home() / ".local" / "bin" / "agy").is_file()
    agy["installed"] = agy_installed

    state_root = Path(os.environ.get("XDG_STATE_HOME") or (Path.home() / ".local" / "state"))
    agy_candidates = [
        state_root / "jimmy" / "agy-statusline.json",
        state_root / "omarchy" / "agents" / "agy-statusline.json",
    ]
    existing_agy = [p for p in agy_candidates if p.is_file()]
    agy_file = max(existing_agy, key=lambda p: p.stat().st_mtime) if existing_agy else None
    if agy_file:
        try:
            loaded = json.loads(agy_file.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                agy.update(loaded)
                agy["installed"] = True
            agy_age = max(0, int(now - agy_file.stat().st_mtime))
            agy["age_sec"] = agy_age
            agy["is_active"] = bool(agy_age < 45 and str(agy.get("agent_state") or "idle").lower() != "idle")
            cw = agy.get("context_window") if isinstance(agy.get("context_window"), dict) else {}
            if cw:
                c_used = int(cw.get("total_input_tokens") or 0)
                c_lim = int(cw.get("context_window_size") or 0)
                c_pct = cw.get("used_percentage")
                agy["context_used"] = c_used
                agy["context_limit"] = c_lim
                agy["context_pct"] = min(100, round(float(c_pct))) if c_pct is not None else (min(100, round(100 * c_used / c_lim)) if c_lim > 0 else 0)
                agy["output_tokens"] = int(cw.get("total_output_tokens") or 0)
        except Exception:
            pass

    # Fallback: read real Antigravity CLI session count & latest session from conversation_summaries.db
    agy_db = agy_home / "conversation_summaries.db"
    if agy_db.is_file():
        try:
            import sqlite3
            con = sqlite3.connect(f"file:{agy_db}?mode=ro", uri=True, timeout=1.0)
            cnt_row = con.execute(
                "SELECT COUNT(*) FROM conversation_summaries WHERE step_count > 0 AND (parent_conversation_id IS NULL OR parent_conversation_id = '')"
            ).fetchone()
            agy["session_count"] = int(cnt_row[0] or 0) if cnt_row else 0
            latest_row = con.execute(
                "SELECT conversation_id, title, step_count FROM conversation_summaries WHERE step_count > 0 AND (parent_conversation_id IS NULL OR parent_conversation_id = '') ORDER BY last_modified_time DESC LIMIT 1"
            ).fetchone()
            con.close()
            if latest_row:
                if not agy.get("session_id"):
                    agy["session_id"] = str(latest_row[0] or "")
                if not agy.get("conversation_title") and latest_row[1]:
                    agy["conversation_title"] = str(latest_row[1])[:72]
                if not agy.get("steps") and latest_row[2]:
                    agy["steps"] = int(latest_row[2] or 0)
        except Exception:
            pass

    # Live Antigravity prompt, step count & recent tool calls from transcript.jsonl tail
    agy_tools = []
    agy_last_prompt = ""
    agy_steps = 0
    try:
        cand_paths = []
        tp = str(agy.get("transcript_path") or "").strip()
        if tp:
            cand_paths.append(Path(tp))
        sid = str(agy.get("session_id") or agy.get("conversation_id") or "").strip()
        if sid:
            cand_paths.append(Path.home() / ".gemini" / "antigravity-cli" / "brain" / sid / ".system_generated" / "logs" / "transcript.jsonl")
            cand_paths.append(Path.home() / ".gemini" / "antigravity" / "brain" / sid / ".system_generated" / "logs" / "transcript.jsonl")
        tfile = next((p for p in cand_paths if p.exists()), None)
        if tfile:
            fsize = tfile.stat().st_size
            with tfile.open("rb") as fh:
                if fsize > 96000:
                    fh.seek(fsize - 96000)
                chunk = fh.read().decode("utf-8", errors="ignore")
            lines = chunk.splitlines()
            if fsize > 96000 and lines:
                lines = lines[1:]
            parsed = []
            for ln in lines:
                try:
                    parsed.append(json.loads(ln))
                except Exception:
                    continue
            last_user_pos = -1
            diff_by_file = {}
            for idx, ev in enumerate(parsed):
                if ev.get("source") == "USER_EXPLICIT" and ev.get("type") == "USER_INPUT":
                    raw_c = str(ev.get("content") or "")
                    m_req = re.search(r"<USER_REQUEST>\s*(.*?)\s*</USER_REQUEST>", raw_c, re.S)
                    txt = (m_req.group(1) if m_req else raw_c).strip().splitlines()[0]
                    if txt:
                        agy_last_prompt = txt[:72]
                        last_user_pos = idx
                elif ev.get("type") == "GENERIC":
                    c_str = str(ev.get("content") or "")
                    m_diff = re.search(r"in\s+([^\s]+)\s+\(\+(\d+)/-(\d+)\s+lines?\)", c_str)
                    if m_diff:
                        diff_by_file[Path(m_diff.group(1)).name] = (int(m_diff.group(2)), int(m_diff.group(3)))

            turn_events = parsed[last_user_pos + 1:] if last_user_pos >= 0 else parsed[-25:]
            vmap = {
                "read_file": "Read", "edit_file": "Edit", "write_file": "Write",
                "run_command": "Run", "search_web": "Search", "schedule": "Timer",
                "mcp_deja_deja": "Recall", "manage_task": "Task",
            }
            last_planner_idx = -1
            for ev in reversed(turn_events):
                tcs = ev.get("tool_calls")
                if not isinstance(tcs, list):
                    continue
                agy_steps += len(tcs)
                if last_planner_idx < 0:
                    last_planner_idx = int(ev.get("step_index") or 0)
                is_latest = int(ev.get("step_index") or 0) == last_planner_idx and bool(agy.get("is_active"))
                if len(agy_tools) >= 4:
                    continue
                for tc in reversed(tcs):
                    tname = str(tc.get("name") or "tool")
                    targs = tc.get("args") if isinstance(tc.get("args"), dict) else {}
                    tgt = ""
                    fname = ""
                    for k in ("Path", "TargetFile", "toolSummary", "CommandLine", "query", "q"):
                        if targs.get(k):
                            v = str(targs[k]).strip().strip('"').splitlines()[0]
                            if k in ("Path", "TargetFile"):
                                fname = Path(v).name
                                v = fname
                            tgt = v[:38]
                            break
                    verb = vmap.get(tname, tname.replace("_", " ").title())
                    adds, dels = diff_by_file.get(fname, (0, 0)) if tname in ("edit_file", "write_file") and fname else (0, 0)
                    agy_tools.append({
                        "tool": tname,
                        "label": f"{verb} {tgt}".strip() if tgt else verb,
                        "target": tgt,
                        "adds": adds,
                        "dels": dels,
                        "status": "running" if (is_latest and len(agy_tools) == 0) else "done",
                    })
                    if len(agy_tools) >= 4:
                        break
    except Exception:
        pass
    agy["recent_tools"] = agy_tools
    agy["last_prompt"] = agy_last_prompt
    agy["steps"] = agy_steps or len(agy_tools)
    if agy_tools:
        agy["live_tool"] = agy_tools[0]["label"]

    # Active Hyprland terminal windows for Antigravity & OpenCode
    agy_wins, oc_wins = [], []
    try:
        hout = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=1.2).stdout
        for c in json.loads(hout or "[]"):
            title = str(c.get("title") or "")
            tl = title.lower()
            ws = (c.get("workspace") or {}).get("id")
            entry = {"address": str(c.get("address") or ""), "title": title[:44], "ws": ws}
            if "agy" in tl or "antigravity" in tl:
                agy_wins.append(entry)
            elif "opencode" in tl:
                oc_wins.append(entry)
    except Exception:
        pass
    agy["windows"] = agy_wins
    oc["windows"] = oc_wins

    agy_settings = Path.home() / ".gemini" / "antigravity-cli" / "settings.json"
    if agy_settings.exists():
        try:
            st = json.loads(agy_settings.read_text(encoding="utf-8"))
            if st.get("model"):
                agy["active_model"] = str(st["model"])
        except Exception:
            pass

    def _pool_info(key: str, label: str) -> dict | None:
        b = q.get(key) if isinstance(q.get(key), dict) else None
        if not b:
            return None
        rem_frac = float(b.get("remaining_fraction", 1.0))
        rst_sec = int(b.get("reset_in_seconds") or 0)
        rst_iso = str(b.get("reset_time") or "").strip()
        if rst_iso:
            try:
                from datetime import datetime
                ts_rst = datetime.fromisoformat(rst_iso.replace("Z", "+00:00")).timestamp()
                live_sec = int(ts_rst - now)
                if live_sec <= 0:
                    # Quota window already reset since the statusline snapshot was written
                    rem_frac = 1.0
                    rst_sec = 0
                else:
                    rst_sec = live_sec
            except Exception:
                pass
        elif agy.get("age_sec") and rst_sec > 0:
            live_sec = rst_sec - int(agy.get("age_sec") or 0)
            if live_sec <= 0:
                rem_frac = 1.0
                rst_sec = 0
            else:
                rst_sec = live_sec
        rem = max(0, min(100, round(rem_frac * 100)))
        return {
            "key": key,
            "label": label,
            "remPct": rem,
            "usedPct": max(0, 100 - rem),
            "reset": _fmt_rst(rst_sec) if rst_sec > 0 else "Ready",
            "reset_sec": rst_sec,
        }

    active_model = str(agy.get("active_model") or (agy.get("model") or {}).get("display_name") or "")
    agy["active_model"] = active_model
    q = agy.get("quota") if isinstance(agy.get("quota"), dict) else {}
    pools = []
    if q:
        for pk, pl in (
            ("gemini-5h", "G-5h"),
            ("gemini-weekly", "G-Wk"),
            ("gemini-argon-wtu-weekly", "Argon"),
            ("3p-weekly", "3P-Wk"),
            ("3p-5h", "3P-5h"),
        ):
            info = _pool_info(pk, pl)
            if info:
                pools.append(info)
    agy["pools"] = pools
    agy["has_quota"] = bool(pools)
    if pools:
        pmap = {p["key"]: p for p in pools}
        m_low = active_model.lower()
        active_pool = None
        if "claude" in m_low or "opus" in m_low or "sonnet" in m_low:
            cands = [pmap[k] for k in ("3p-weekly", "3p-5h") if k in pmap]
            if cands:
                active_pool = min(cands, key=lambda x: x["remPct"])
        elif "argon" in m_low and "gemini-argon-wtu-weekly" in pmap:
            active_pool = pmap["gemini-argon-wtu-weekly"]
        if not active_pool:
            active_pool = pmap.get("gemini-5h") or pools[0]
        agy["model_remaining_pct"] = active_pool["remPct"]
        agy["model_used_pct"] = active_pool["usedPct"]
        agy["model_reset"] = active_pool["reset"]
        agy["quota_summary"] = " · ".join(f"{p['label']} {p['remPct']}%" for p in pools)

    agy_acc_bin = Path.home() / ".local" / "bin" / "agy-accounts"
    if agy_acc_bin.exists():
        try:
            aproc = subprocess.run([str(agy_acc_bin), "list"], capture_output=True, text=True, timeout=2.5)
            if aproc.returncode == 0 and aproc.stdout.strip():
                ad = json.loads(aproc.stdout)
                if ad.get("ok"):
                    if ad.get("active_email"):
                        agy["email"] = ad["active_email"]
                    if ad.get("plan"):
                        agy["plan_tier"] = ad["plan"]
                    if ad.get("quota_summary"):
                        qs_str = str(ad["quota_summary"])
                        agy["quota_summary"] = qs_str
                        m5 = re.search(r"G-5h\s+(\d+)%", qs_str)
                        m3 = re.search(r"3P\s+(\d+)%", qs_str)
                        if m5:
                            agy["live_g5h_pct"] = int(m5.group(1))
                        if m3:
                            agy["live_3p_pct"] = int(m3.group(1))
        except Exception:
            pass

    recap = {}
    today = time.strftime("%Y-%m-%d")
    if RECAP_FILE.exists():
        try:
            rc = json.loads(RECAP_FILE.read_text(encoding="utf-8"))
            if isinstance(rc, dict) and rc.get("date") == today:
                recap = rc
        except Exception:
            pass

    temp_str = cpu_temp().rstrip("°C")
    cpu_t = int(temp_str) if temp_str.isdigit() else 0
    u_disk = shutil.disk_usage("/")
    disk_pct = round(100 * u_disk.used / u_disk.total) if u_disk.total else 0

    center_meta = {}
    try:
        from .db import get_router_metrics_summary, list_memories
        from .plugins import list_plugins
        from .proc import list_running_tasks
        rm = get_router_metrics_summary(limit=1)
        center_meta = {
            "memories": len(list_memories(limit=200)),
            "skills": len(list_plugins()),
            "routerMs": rm.get("avg_latency_ms", 0),
            "tasks": len(list_running_tasks()),
        }
    except Exception:
        pass

    return {
        "claude": claude_list[:6],
        "opencode": oc,
        "agy": agy,
        "recap": recap,
        "health": {"cpuTemp": cpu_t, "diskPct": disk_pct},
        "center": center_meta,
    }


def cmd_agents(_args):
    sys.stdout.write(json.dumps(get_agents_snapshot(), ensure_ascii=False) + "\n")


def cmd_claude_decide(args):
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    dec_file = RUNTIME_DIR / f"claude-decision-{args.id}.json"
    tmp = dec_file.with_suffix(".tmp")
    payload = {"behavior": args.behavior}
    if getattr(args, "answer", ""):
        payload["answer"] = args.answer
    if getattr(args, "question", ""):
        payload["question"] = args.question
    tmp.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    tmp.replace(dec_file)
    (RUNTIME_DIR / "claude-pending.json").unlink(missing_ok=True)
    sys.stdout.write('{"ok":true}\n')


def cmd_focus_agent(args):
    target = args.target.strip()
    if target.startswith("0x"):
        subprocess.run(["hyprctl", "dispatch", "focuswindow", f"address:{target}"], capture_output=True)
        return
    target = target.lower()
    try:
        out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=2).stdout
        clients = json.loads(out or "[]")
        for c in clients:
            title = str(c.get("title") or "").lower()
            if (
                target in title
                or (target == "agy" and ("agy" in title or "antigravity" in title))
                or (target == "opencode" and "opencode" in title)
                or (target == "claude" and "claude" in title)
            ):
                addr = c.get("address")
                if addr:
                    subprocess.run(["hyprctl", "dispatch", "focuswindow", f"address:{addr}"], capture_output=True)
                    return
    except Exception:
        pass
    cmd_bin = str(Path.home() / ".local" / "bin" / target) if (Path.home() / ".local" / "bin" / target).exists() else target
    term = next((t for t in [os.environ.get("TERMINAL", ""), "foot", "kitty", "alacritty", "ghostty", "wezterm", "konsole", "gnome-terminal", "xterm"] if t and shutil.which(t)), "foot")
    subprocess.Popen([term, "-e", cmd_bin], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def _short_dir_label(path_str: str) -> str:
    home = str(Path.home())
    p = (path_str or "").strip()
    if not p or p == home:
        return ""
    if p.startswith(home + "/"):
        p = p[len(home) + 1 :]
    parts = [x for x in p.split("/") if x]
    return parts[-1] if parts else ""


def cmd_agent_sessions(args):
    import sqlite3
    from datetime import datetime

    agent = (args.agent or "").strip().lower()
    sessions = []
    home = str(Path.home())

    if agent == "agy":
        db_path = Path.home() / ".gemini" / "antigravity-cli" / "conversation_summaries.db"
        if db_path.exists():
            try:
                con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=1.5)
                rows = con.execute(
                    """
                    SELECT conversation_id, title, preview, last_modified_time, workspace_uris
                    FROM conversation_summaries
                    WHERE step_count > 0
                      AND (parent_conversation_id IS NULL OR parent_conversation_id = '')
                      AND (title != '' OR preview != '')
                      AND preview NOT LIKE '[Jimmy Desktop Assistant%'
                    ORDER BY last_modified_time DESC
                    LIMIT 16
                    """
                ).fetchall()
                con.close()
                for cid, title, preview, mtime, uris in rows:
                    label = (title or preview or "").strip().splitlines()[0][:72]
                    if not label:
                        continue
                    wdir = home
                    try:
                        arr = json.loads(uris or "[]")
                        if arr and isinstance(arr[0], str):
                            u = urllib.parse.urlparse(arr[0])
                            cand = urllib.parse.unquote(u.path) if u.scheme == "file" else arr[0]
                            if cand and os.path.isdir(cand):
                                wdir = cand
                    except Exception:
                        pass
                    ts_ms = 0
                    try:
                        # Handle nanosecond ISO timestamps like 2026-12-10 21:51:04.123456789+00:00
                        iso = re.sub(r"(\.\d{6})\d+", r"\1", str(mtime or "").strip().replace(" ", "T"))
                        ts_ms = int(datetime.fromisoformat(iso).timestamp() * 1000)
                    except Exception:
                        pass
                    sessions.append({
                        "id": str(cid),
                        "title": label,
                        "dir": wdir,
                        "dirLabel": _short_dir_label(wdir),
                        "ts": ts_ms,
                    })
            except Exception:
                pass
    elif agent == "opencode":
        db_path = Path.home() / ".local" / "share" / "opencode" / "opencode.db"
        if db_path.exists():
            try:
                con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=1.5)
                rows = con.execute(
                    """
                    SELECT id, title, directory, time_updated
                    FROM session_v2
                    WHERE (parent_id IS NULL OR parent_id = '')
                      AND title IS NOT NULL AND title != ''
                      AND (time_archived IS NULL OR time_archived = 0)
                    ORDER BY time_updated DESC
                    LIMIT 16
                    """
                ).fetchall()
                con.close()
                for sid, title, wdir, updated in rows:
                    label = str(title or "").strip().splitlines()[0][:72]
                    if not label:
                        continue
                    d = str(wdir or home)
                    if not os.path.isdir(d):
                        d = home
                    sessions.append({
                        "id": str(sid),
                        "title": label,
                        "dir": d,
                        "dirLabel": _short_dir_label(d),
                        "ts": int(updated or 0),
                    })
            except Exception:
                pass

    emit({"ok": True, "agent": agent, "sessions": sessions})


def cmd_resume_session(args):
    agent = (args.agent or "").strip().lower()
    sid = (args.session_id or "").strip()
    wdir = (args.dir or "").strip() or str(Path.home())
    if not os.path.isdir(wdir):
        wdir = str(Path.home())

    bin_name = "agy" if agent == "agy" else "opencode"
    local_bin = Path.home() / ".local" / "bin" / bin_name
    cmd_bin = str(local_bin) if local_bin.exists() else bin_name

    term = next((t for t in [os.environ.get("TERMINAL", ""), "foot", "kitty", "alacritty", "ghostty", "wezterm", "konsole", "gnome-terminal", "xterm"] if t and shutil.which(t)), "foot")
    args_tail = [cmd_bin] if (not sid or sid == "__new__") else ([cmd_bin, "--resume", sid] if agent == "agy" else [cmd_bin, "-s", sid])
    if term == "foot":
        cmd = [term, "-D", wdir, "-e", *args_tail]
    elif term in ("kitty", "alacritty"):
        cmd = [term, "--working-directory" if term == "alacritty" else "--directory", wdir, "-e", *args_tail]
    else:
        cmd = [term, "-e", *args_tail]

    subprocess.Popen(cmd, cwd=wdir, start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    emit({"ok": True})


def cmd_prefs_get(_args):
    from .config import validate_prefs
    if not PREFS_FILE.exists():
        sys.stdout.write(json.dumps(validate_prefs({})) + "\n")
        return
    try:
        data = json.loads(PREFS_FILE.read_text(encoding="utf-8"))
        sys.stdout.write(json.dumps(validate_prefs(data if isinstance(data, dict) else {})) + "\n")
    except Exception:
        sys.stdout.write(json.dumps(validate_prefs({})) + "\n")


def cmd_prefs_set(args):
    from .config import validate_prefs
    from .security import create_backup
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    cur = {}
    if PREFS_FILE.exists():
        create_backup(PREFS_FILE, reason="prefs-set")
        try:
            old = json.loads(PREFS_FILE.read_text(encoding="utf-8"))
            if isinstance(old, dict):
                cur = old
        except Exception:
            pass
    try:
        patch = json.loads(args.payload)
        if isinstance(patch, dict):
            cur.update(patch)
    except Exception:
        pass
    cur = validate_prefs(cur)
    tmp = PREFS_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(cur, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(PREFS_FILE)


def cmd_sys_hud(_args):
    temp_str = cpu_temp().rstrip("°C")
    cpu_t = int(temp_str) if temp_str.isdigit() else 0

    mem_tot = mem_avail = 0
    try:
        for ln in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            if ln.startswith("MemTotal:"):
                mem_tot = int(ln.split()[1])
            elif ln.startswith("MemAvailable:"):
                mem_avail = int(ln.split()[1])
    except Exception:
        pass
    ram_tot_gb = round(mem_tot / 1048576.0, 1) if mem_tot else 0.0
    ram_used_gb = round(max(0, mem_tot - mem_avail) / 1048576.0, 1) if mem_tot else 0.0
    ram_pct = round(100 * max(0, mem_tot - mem_avail) / mem_tot) if mem_tot else 0

    u_disk = shutil.disk_usage("/")
    disk_pct = round(100 * u_disk.used / u_disk.total) if u_disk.total else 0

    bat_pct = -1
    bat_ac = False
    try:
        for bdir in sorted(Path("/sys/class/power_supply").glob("BAT*")):
            cap = bdir / "capacity"
            st = bdir / "status"
            if cap.exists():
                bat_pct = int(cap.read_text().strip())
                bat_ac = st.exists() and st.read_text().strip().lower() in ("charging", "full", "not charging")
                break
    except Exception:
        pass

    vol_pct = 0
    vol_muted = False
    try:
        r = subprocess.run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], capture_output=True, text=True, timeout=1.5)
        m = re.search(r"Volume:\s*([\d.]+)", r.stdout or "")
        if m:
            vol_pct = min(150, round(float(m.group(1)) * 100))
        vol_muted = "MUTED" in (r.stdout or "")
    except Exception:
        pass

    bri_pct = brightness_value()

    aw = {"available": False, "thermal": "balanced", "fan": "auto"}
    try:
        from .controls import get_alienware_state
        aw = get_alienware_state()
    except Exception:
        pass

    sys.stdout.write(json.dumps({
        "cpuTemp": cpu_t,
        "ramUsedGb": ram_used_gb,
        "ramTotalGb": ram_tot_gb,
        "ramPct": ram_pct,
        "diskPct": disk_pct,
        "batPct": bat_pct,
        "batAc": bat_ac,
        "volPct": vol_pct,
        "volMuted": vol_muted,
        "briPct": bri_pct,
        "alienware": aw,
    }, ensure_ascii=False) + "\n")


def cmd_shelf_capture(args):
    mode = str(args.mode or "snap").lower().strip()
    time.sleep(0.25)
    try:
        sl = subprocess.run(["slurp"], capture_output=True, text=True, timeout=30)
        geom = (sl.stdout or "").strip()
        if sl.returncode != 0 or not geom:
            sys.stdout.write(json.dumps({"ok": False, "cancelled": True}) + "\n")
            return
    except Exception as exc:
        sys.stdout.write(json.dumps({"ok": False, "error": str(exc)}) + "\n")
        return

    ts = time.strftime("%Y%m%d_%H%M%S")
    if mode == "ocr":
        tmp_png = Path(f"/tmp/jimmy_ocr_{ts}.png")
        try:
            subprocess.run(["grim", "-g", geom, str(tmp_png)], check=True, timeout=5)
            r = subprocess.run(["tesseract", str(tmp_png), "stdout"], capture_output=True, text=True, timeout=12)
            txt = (r.stdout or "").strip()
            if txt:
                subprocess.run(["wl-copy", "--", txt], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
                sys.stdout.write(json.dumps({"ok": True, "mode": "ocr", "chars": len(txt), "preview": txt[:80]}, ensure_ascii=False) + "\n")
            else:
                sys.stdout.write(json.dumps({"ok": False, "mode": "ocr", "error": "No text detected"}) + "\n")
        except Exception as exc:
            sys.stdout.write(json.dumps({"ok": False, "mode": "ocr", "error": str(exc)}) + "\n")
        finally:
            tmp_png.unlink(missing_ok=True)
        return

    snaps_dir = DATA_DIR / "snaps"
    snaps_dir.mkdir(parents=True, exist_ok=True)
    out_p = snaps_dir / f"snap_{ts}.png"
    try:
        subprocess.run(["grim", "-g", geom, str(out_p)], check=True, timeout=5)
        with out_p.open("rb") as fh:
            subprocess.run(["wl-copy", "--type", "image/png"], stdin=fh, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
        items = load_shelf()
        meta = shelf_metadata(str(out_p))
        if meta and not any(it.get("path") == str(out_p) for it in items):
            items.insert(0, meta)
            save_shelf(items[:24])
        sys.stdout.write(json.dumps({"ok": True, "mode": "snap", "name": out_p.name, "path": str(out_p), "items": load_shelf()}, ensure_ascii=False) + "\n")
    except Exception as exc:
        sys.stdout.write(json.dumps({"ok": False, "mode": "snap", "error": str(exc)}) + "\n")
    sys.stdout.write(json.dumps(cur, ensure_ascii=False) + "\n")


def _find_hypr_socket():
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if not sig:
        return None
    rt = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    hypr_dir = Path(rt) / "hypr"
    if hypr_dir.exists():
        socks = sorted(hypr_dir.glob("*/.socket.sock"), key=lambda x: x.stat().st_mtime, reverse=True)
        if socks:
            return str(socks[0])
    return None


def cmd_cursor_watch(_args):
    from .proc import acquire_singleton, release_singleton
    if not acquire_singleton("cursor-watch", replace_existing=True):
        return
    sock_path = _find_hypr_socket()
    if not sock_path:
        release_singleton("cursor-watch")
        return
    last_x = last_y = None
    last_gx = last_gy = 0.0
    last_near = None
    idle_ticks = 0
    while True:
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                s.settimeout(0.5)
                s.connect(sock_path)
                s.sendall(b"cursorpos")
                raw = s.recv(128).decode("utf-8", errors="ignore").strip()
            parts = raw.split(",")
            if len(parts) == 2:
                x = float(parts[0].strip())
                y = float(parts[1].strip())
                if last_x is None or abs(x - last_x) >= 6.0 or abs(y - last_y) >= 6.0:
                    last_x, last_y = x, y
                    idle_ticks = 0
                    gx = round(max(-1.0, min(1.0, (x - 960.0) / 760.0)), 2)
                    gy = round(max(-0.25, min(1.0, (y - 24.0) / 760.0)), 2)
                    dist = math.hypot(x - 960.0, y - 24.0)
                    near = dist < 240.0
                    if last_near is None or near != last_near or abs(gx - last_gx) >= 0.03 or abs(gy - last_gy) >= 0.03:
                        last_gx, last_gy, last_near = gx, gy, near
                        emit({"gx": gx, "gy": gy, "near": near})
                else:
                    idle_ticks += 1
        except Exception:
            time.sleep(0.5)
            continue
        time.sleep(0.10 if idle_ticks < 12 else (0.30 if idle_ticks < 30 else 0.60))
