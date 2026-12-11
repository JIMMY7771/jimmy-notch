#!/usr/bin/env python3
"""Voice STT (Groq Whisper + Darija Latinizer), Flow Dictation, and Edge-TTS."""
from __future__ import annotations

import json
import math
import os
import re
import signal
import struct
import subprocess
import sys
import time
import urllib.request
import uuid
from pathlib import Path

from .config import DATA_DIR, FLOW_FILE, OMNIROUTE_KEY, OMNIROUTE_URL, RUNTIME_DIR, TTS_FILE, TTS_PID


def llm_once(
    sys_msg: str,
    user_text: str,
    model: str = "gemini-3.8-flash-high",
    timeout: int = 60,
    max_tokens: int = 900,
) -> str:
    for candidate in (model, "gemini-3.8-flash-high", "agy/gemini-3.1-flash-lite", "agy/claude-sonnet-4-6"):
        body = json.dumps(
            {
                "model": candidate,
                "stream": False,
                "temperature": 0.2,
                "max_tokens": max_tokens,
                "messages": [
                    {"role": "system", "content": sys_msg},
                    {"role": "user", "content": user_text},
                ],
            }
        ).encode("utf-8")
        req = urllib.request.Request(
            OMNIROUTE_URL,
            data=body,
            headers={"Content-Type": "application/json", "Authorization": f"Bearer {OMNIROUTE_KEY}"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            out = (data.get("choices", [{}])[0].get("message", {}).get("content") or "").strip()
            if out:
                return out
        except Exception:
            continue
    return ""


def romanize_if_arabic(text: str) -> str:
    if not text or not re.search(r"[\u0600-\u06FF]", text):
        return text
    sys_msg = (
        "Convert Moroccan Darija speech transcription from Arabic script into natural Moroccan Darija "
        "written in Latin characters (use 3, 7, 9 where natural, e.g. 3lach, kifach, qad, bghit, wach). "
        "Keep English/French/technical words intact. Output ONLY the converted text, no quotes or explanations."
    )
    for model in ("agy/gemini-3.1-flash-lite", "gemini-3.8-flash-high"):
        out = llm_once(sys_msg, text, model=model, timeout=8, max_tokens=350)
        if out and not re.search(r"[\u0600-\u06FF]", out):
            return out
    return text


def _tts_stop():
    try:
        pid = int(TTS_PID.read_text().strip())
        os.killpg(pid, signal.SIGTERM)
    except Exception:
        pass
    try:
        TTS_PID.unlink(missing_ok=True)
    except Exception:
        pass


def cmd_tts_stop(_args):
    _tts_stop()
    sys.stdout.write('{"ok":true}\n')


def cmd_tts_say(args):
    text = " ".join(args.text).strip()
    if not text:
        return
    _tts_stop()
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    spoken = llm_once(
        "Convert this Moroccan Darija text to Arabic script. Keep names, numbers and English technical words. "
        "Output only the converted text.",
        text,
        model="agy/gemini-3.1-flash-lite",
        timeout=12,
        max_tokens=500,
    )
    if not spoken or not re.search(r"[\u0600-\u06FF]", spoken):
        spoken = text
    try:
        subprocess.run(
            ["edge-tts", "--voice", "ar-MA-JamalNeural", "--text", spoken, "--write-media", str(TTS_FILE)],
            capture_output=True,
            timeout=25,
        )
    except Exception:
        return
    if not TTS_FILE.exists():
        return
    proc = subprocess.Popen(
        ["mpv", "--no-video", "--really-quiet", "--no-terminal", str(TTS_FILE)],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    TTS_PID.write_text(str(proc.pid))
    try:
        proc.wait(timeout=120)
    except Exception:
        pass
    try:
        TTS_PID.unlink(missing_ok=True)
    except Exception:
        pass


def _transcribe_wav(wav_file: Path, prompt_hint: str = "") -> tuple[str, str]:
    if not wav_file.exists() or wav_file.stat().st_size < 1000:
        wav_file.unlink(missing_ok=True)
        return "", "No audio recorded"

    try:
        wav_bytes = wav_file.read_bytes()
        boundary = "----JimVoice" + uuid.uuid4().hex
        parts = [
            f'--{boundary}\r\nContent-Disposition: form-data; name="model"\r\n\r\ngroq/whisper-large-v3-turbo\r\n'.encode(),
        ]
        if prompt_hint:
            parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="prompt"\r\n\r\n{prompt_hint}\r\n'.encode("utf-8"))
        parts.append(
            f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="voice.wav"\r\nContent-Type: audio/wav\r\n\r\n'.encode()
        )
        body = b"".join(parts) + wav_bytes + f"\r\n--{boundary}--\r\n".encode()

        base = OMNIROUTE_URL.replace("/chat/completions", "/audio/transcriptions")
        req = urllib.request.Request(
            base,
            data=body,
            headers={
                "Authorization": f"Bearer {OMNIROUTE_KEY}",
                "Content-Type": f"multipart/form-data; boundary={boundary}",
            },
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            txt = romanize_if_arabic((data.get("text") or "").strip())
            if txt:
                return txt, ""
        except Exception as exc:
            return "", str(exc)
        return "", ""
    finally:
        wav_file.unlink(missing_ok=True)


def cmd_voice_start(_args):
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    pid_file = RUNTIME_DIR / "voice.pid"
    wav_file = RUNTIME_DIR / "voice.wav"
    if pid_file.exists():
        try:
            os.kill(int(pid_file.read_text().strip()), 15)
        except Exception:
            pass
    wav_file.unlink(missing_ok=True)
    proc = subprocess.Popen(
        ["pw-record", "--rate=16000", "--channels=1", "--format=s16", str(wav_file)],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    pid_file.write_text(str(proc.pid))
    sys.stdout.write('{"recording":true}\n')


def cmd_voice_stop(_args):
    pid_file = RUNTIME_DIR / "voice.pid"
    wav_file = RUNTIME_DIR / "voice.wav"
    if pid_file.exists():
        try:
            pid = int(pid_file.read_text().strip())
            os.kill(pid, signal.SIGINT)
            for _ in range(15):
                if not Path(f"/proc/{pid}").exists():
                    break
                time.sleep(0.04)
        except Exception:
            pass
        pid_file.unlink(missing_ok=True)

    txt, err = _transcribe_wav(wav_file)
    if err:
        sys.stdout.write(json.dumps({"text": "", "error": err}) + "\n")
    else:
        sys.stdout.write(json.dumps({"text": txt}, ensure_ascii=False) + "\n")


def cmd_voice_listen(_args):
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    pid_file = RUNTIME_DIR / "voice.pid"
    wav_file = RUNTIME_DIR / "voice.wav"
    if pid_file.exists():
        try:
            os.kill(int(pid_file.read_text().strip()), 15)
        except Exception:
            pass
    wav_file.unlink(missing_ok=True)
    proc = subprocess.Popen(
        ["pw-record", "--rate=16000", "--channels=1", "--format=s16", str(wav_file)],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    pid_file.write_text(str(proc.pid))
    t0 = time.time()
    heard_speech = False
    last_speech_ts = t0
    while proc.poll() is None:
        time.sleep(0.12)
        now = time.time()
        if now - t0 > 18.0:
            break
        try:
            if wav_file.exists() and wav_file.stat().st_size > 4844:
                data = wav_file.read_bytes()[-4800:]
                n = len(data) // 2
                if n > 0:
                    samples = struct.unpack(f"<{n}h", data[: n * 2])
                    rms = math.sqrt(sum(s * s for s in samples) / n)
                    if rms > 420:
                        heard_speech = True
                        last_speech_ts = now
                    elif heard_speech and (now - last_speech_ts) >= 1.35:
                        break
                    elif not heard_speech and (now - t0) >= 4.5:
                        break
        except Exception:
            pass
    if proc.poll() is None:
        try:
            os.kill(proc.pid, signal.SIGINT)
            proc.wait(timeout=1.0)
        except Exception:
            pass
    pid_file.unlink(missing_ok=True)
    txt, err = _transcribe_wav(wav_file)
    if err:
        sys.stdout.write(json.dumps({"text": "", "error": err}) + "\n")
    else:
        sys.stdout.write(json.dumps({"text": txt}, ensure_ascii=False) + "\n")


def load_flow_cfg() -> dict:
    default = {
        "words": ["Jimmy", "Caelestia", "Hyprland", "OmniRoute", "OpenCode", "Khouribga"],
        "snippets": {
            "my email": "jemiabdo11@gmail.com",
            "mon email": "jemiabdo11@gmail.com",
            "email dyali": "jemiabdo11@gmail.com",
        },
    }
    if not FLOW_FILE.exists():
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        FLOW_FILE.write_text(json.dumps(default, ensure_ascii=False, indent=2), encoding="utf-8")
        return default
    try:
        cfg = json.loads(FLOW_FILE.read_text(encoding="utf-8"))
        if isinstance(cfg, dict):
            return {
                "words": cfg.get("words") if isinstance(cfg.get("words"), list) else default["words"],
                "snippets": cfg.get("snippets") if isinstance(cfg.get("snippets"), dict) else default["snippets"],
            }
    except Exception:
        pass
    return default


def apply_flow_snippets(text: str, snippets: dict) -> str:
    if not text or not snippets:
        return text
    cleaned = text.strip().rstrip(".!?,;:").lower()
    for k, v in snippets.items():
        if cleaned == str(k).strip().lower():
            return str(v)
    out = text
    for k in sorted(snippets.keys(), key=len, reverse=True):
        ks = str(k).strip()
        if not ks:
            continue
        out = re.sub(rf"\b{re.escape(ks)}\b", lambda _m, rep=str(snippets[k]): rep, out, flags=re.IGNORECASE)
    return out


def _write_flow_state(rt: Path, state: str, **extra):
    rt.mkdir(parents=True, exist_ok=True)
    sf = rt / "flow-state.json"
    tmp = sf.with_suffix(".tmp")
    payload = {"id": time.time(), "state": state, **extra}
    tmp.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    tmp.replace(sf)


def send_key(mods: str, key: str):
    mod_list = [m.strip().lower() for m in mods.replace("+", " ").split() if m.strip()]
    cmd = ["wtype"]
    for m in mod_list:
        cmd.extend(["-M", m])
    if len(key) == 1 and mod_list:
        cmd.append(key.lower())
    else:
        cmd.extend(["-k", key])
    for m in reversed(mod_list):
        cmd.extend(["-m", m])
    r = subprocess.run(cmd, capture_output=True, timeout=2)
    if r.returncode != 0:
        lua = (
            f'hl.dispatch(hl.dsp.send_key_state({{ mods = "{mods}", key = "{key}", state = "down" }})); '
            f'hl.timer(function() hl.dispatch(hl.dsp.send_key_state({{ mods = "{mods}", key = "{key}", state = "up" }})) end, '
            f'{{ timeout = 50, type = "oneshot" }})'
        )
        subprocess.run(["hyprctl", "eval", lua], capture_output=True, timeout=2)


def paste_active_window():
    is_term = False
    try:
        out = subprocess.run(["hyprctl", "activewindow", "-j"], capture_output=True, text=True, timeout=1.5).stdout
        w = json.loads(out or "{}")
        cls = str(w.get("class") or "").lower()
        tags = [str(t).rstrip("*").lower() for t in (w.get("tags") or [])]
        if cls in ("foot", "kitty", "alacritty", "wezterm", "ghostty") or "terminal" in cls or "terminal" in tags:
            is_term = True
    except Exception:
        pass
    time.sleep(0.06)
    send_key("CTRL + SHIFT" if is_term else "CTRL", "v")


def cmd_paste(args):
    text = str(args.text or "")
    if not text:
        sys.stdout.write('{"ok":false,"error":"Empty text"}\n')
        return
    subprocess.run(["wl-copy", "--", text], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
    paste_active_window()
    if args.enter:
        time.sleep(0.14)
        send_key("", "Return")
    sys.stdout.write('{"ok":true}\n')


def cmd_flow_toggle(_args):
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    pid_file = RUNTIME_DIR / "flow.pid"
    wav_file = RUNTIME_DIR / "flow.wav"

    active_pid = None
    if pid_file.exists():
        try:
            p = int(pid_file.read_text().strip())
            os.kill(p, 0)
            active_pid = p
        except Exception:
            pid_file.unlink(missing_ok=True)

    if active_pid is None:
        wav_file.unlink(missing_ok=True)
        proc = subprocess.Popen(
            ["pw-record", "--rate=16000", "--channels=1", "--format=s16", str(wav_file)],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        pid_file.write_text(str(proc.pid))
        _write_flow_state(RUNTIME_DIR, "recording")
        sys.stdout.write('{"state":"recording"}\n')
        return

    _write_flow_state(RUNTIME_DIR, "transcribing")
    try:
        os.kill(active_pid, signal.SIGINT)
        for _ in range(20):
            if not Path(f"/proc/{active_pid}").exists():
                break
            time.sleep(0.04)
    except Exception:
        pass
    pid_file.unlink(missing_ok=True)

    cfg = load_flow_cfg()
    hint = ", ".join(str(w) for w in cfg.get("words", []) if w)
    txt, err = _transcribe_wav(wav_file, hint)
    if err or not txt:
        msg = err or "Nothing heard"
        _write_flow_state(RUNTIME_DIR, "error", error=msg)
        sys.stdout.write(json.dumps({"state": "error", "error": msg}, ensure_ascii=False) + "\n")
        return

    final_text = apply_flow_snippets(txt, cfg.get("snippets", {}))
    subprocess.run(["wl-copy", "--", final_text], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
    paste_active_window()
    _write_flow_state(RUNTIME_DIR, "done", text=final_text)
    sys.stdout.write(json.dumps({"state": "done", "text": final_text}, ensure_ascii=False) + "\n")
