#!/usr/bin/env python3
"""Process Management & Lifecycle Control:
- Prevents duplicate background processes (singleton PID + flock locks for cursor-watch, voice, flow, tts)
- Tracks running tasks in /run/user/<uid>/jimmy/tasks.json
- Supports monitoring and cancelling running tasks cleanly.
"""
from __future__ import annotations

import fcntl
import json
import os
import signal
import subprocess
import time
from pathlib import Path

from .config import RUNTIME_DIR

LOCKS_DIR = RUNTIME_DIR / "locks"
TASKS_FILE = RUNTIME_DIR / "tasks.json"
_HELD_LOCK_FDS: dict[str, int] = {}


def _pid_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
        return Path(f"/proc/{pid}").exists()
    except Exception:
        return False


def acquire_singleton(name: str, replace_existing: bool = True) -> bool:
    """Ensure only one instance of a named worker (e.g., cursor-watch) runs at a time."""
    LOCKS_DIR.mkdir(parents=True, exist_ok=True)
    pid_file = LOCKS_DIR / f"{name}.pid"
    lock_file = LOCKS_DIR / f"{name}.lock"

    if pid_file.exists():
        try:
            old_pid = int(pid_file.read_text().strip())
        except Exception:
            old_pid = 0
        if old_pid and old_pid != os.getpid() and _pid_alive(old_pid):
            if not replace_existing:
                return False
            try:
                os.kill(old_pid, signal.SIGTERM)
                for _ in range(15):
                    if not _pid_alive(old_pid):
                        break
                    time.sleep(0.03)
                if _pid_alive(old_pid):
                    os.kill(old_pid, signal.SIGKILL)
            except Exception:
                pass

    fd = os.open(str(lock_file), os.O_CREAT | os.O_RDWR, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(fd)
        return False

    _HELD_LOCK_FDS[name] = fd
    pid_file.write_text(str(os.getpid()))
    return True


def release_singleton(name: str):
    pid_file = LOCKS_DIR / f"{name}.pid"
    try:
        if pid_file.exists() and pid_file.read_text().strip() == str(os.getpid()):
            pid_file.unlink(missing_ok=True)
    except Exception:
        pass
    fd = _HELD_LOCK_FDS.pop(name, None)
    if fd is not None:
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
        except Exception:
            pass


def _load_tasks() -> dict[str, dict]:
    if not TASKS_FILE.exists():
        return {}
    try:
        raw = json.loads(TASKS_FILE.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            return {}
        alive = {}
        for tid, info in raw.items():
            pid = int(info.get("pid") or 0)
            if _pid_alive(pid):
                alive[tid] = info
        return alive
    except Exception:
        return {}


def _save_tasks(tasks: dict[str, dict]):
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    tmp = TASKS_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(tasks, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(TASKS_FILE)


def register_task(task_id: str, cmd: str, detail: str = "", pid: int | None = None) -> dict:
    tasks = _load_tasks()
    entry = {
        "id": task_id,
        "pid": pid or os.getpid(),
        "cmd": cmd,
        "detail": detail[:140],
        "started_at": time.time(),
    }
    tasks[task_id] = entry
    _save_tasks(tasks)
    return entry


def unregister_task(task_id: str):
    tasks = _load_tasks()
    if task_id in tasks:
        tasks.pop(task_id, None)
        _save_tasks(tasks)


def list_running_tasks() -> list[dict]:
    tasks = _load_tasks()
    _save_tasks(tasks)
    now = time.time()
    out = []
    for t in tasks.values():
        item = dict(t)
        item["elapsed_s"] = round(now - float(t.get("started_at", now)), 1)
        out.append(item)
    out.sort(key=lambda x: x.get("started_at", 0), reverse=True)
    return out


def cancel_task(target_id: str = "all") -> dict:
    tasks = _load_tasks()
    cancelled = []
    for tid, info in list(tasks.items()):
        if target_id == "all" or tid == target_id or info.get("cmd") == target_id:
            pid = int(info.get("pid") or 0)
            if pid and pid != os.getpid() and _pid_alive(pid):
                try:
                    os.killpg(pid, signal.SIGTERM)
                except Exception:
                    try:
                        os.kill(pid, signal.SIGTERM)
                    except Exception:
                        pass
            cancelled.append(tid)
            tasks.pop(tid, None)
    _save_tasks(tasks)
    return {"ok": True, "cancelled": cancelled, "remaining": len(tasks)}
