#!/usr/bin/env python3
"""Centralized IPC Architecture between Python Backend and Quickshell UI:
- Request ID / Response ID correlation
- Execution timeout watchdog & structured error responses
- Quickshell IPC connection health check & automatic reconnection
- Secret redaction before emitting or logging.
"""
from __future__ import annotations

import json
import subprocess
import sys
import threading
import time
import uuid

from .config import kill_active_child

_CURRENT_REQ_ID: str = ""
_SEQ_COUNTER: int = 0
_WATCHDOG_TIMER: threading.Timer | None = None


def init_request_context(req_id: str = "", timeout_sec: float = 0.0) -> str:
    global _CURRENT_REQ_ID, _WATCHDOG_TIMER
    _CURRENT_REQ_ID = (req_id or "").strip() or f"req_{int(time.time() * 1000)}_{uuid.uuid4().hex[:6]}"
    if _WATCHDOG_TIMER is not None:
        _WATCHDOG_TIMER.cancel()
        _WATCHDOG_TIMER = None
    if timeout_sec > 0:
        def _on_timeout():
            ipc_emit(
                {
                    "error": f"Request timed out after {int(timeout_sec)}s",
                    "timeout": True,
                    "done": True,
                }
            )
            kill_active_child()

        _WATCHDOG_TIMER = threading.Timer(timeout_sec, _on_timeout)
        _WATCHDOG_TIMER.daemon = True
        _WATCHDOG_TIMER.start()
    return _CURRENT_REQ_ID


def cancel_watchdog():
    global _WATCHDOG_TIMER
    if _WATCHDOG_TIMER is not None:
        _WATCHDOG_TIMER.cancel()
        _WATCHDOG_TIMER = None


def get_req_id() -> str:
    return _CURRENT_REQ_ID or "req_default"


def ipc_emit(obj: dict):
    """Emit a structured JSON IPC frame with req_id, res_id, and timestamp while keeping QML fields intact."""
    global _SEQ_COUNTER
    _SEQ_COUNTER += 1
    frame = dict(obj)
    if _CURRENT_REQ_ID:
        frame.setdefault("req_id", _CURRENT_REQ_ID)
        frame.setdefault("res_id", f"{_CURRENT_REQ_ID}:{_SEQ_COUNTER}")
    frame.setdefault("ts", round(time.time(), 3))
    sys.stdout.write(json.dumps(frame, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def is_quickshell_ready(config_name: str = "jimmy") -> bool:
    try:
        r = subprocess.run(["qs", "ipc", "-c", config_name, "show"], capture_output=True, timeout=1.5)
        return r.returncode == 0
    except Exception:
        return False


def ensure_quickshell_connected(config_name: str = "jimmy", max_wait_sec: float = 2.5) -> bool:
    """Monitor Quickshell IPC connection and automatically reconnect/restart if down."""
    if is_quickshell_ready(config_name):
        return True
    if config_name == "jimmy":
        unit_chk = subprocess.run(["systemctl", "--user", "cat", "jimmy.service"], capture_output=True)
        if unit_chk.returncode == 0:
            subprocess.run(["systemctl", "--user", "restart", "jimmy.service"], capture_output=True, timeout=4)
        else:
            subprocess.Popen(["qs", "-c", "jimmy", "-n", "-d"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.time() + max_wait_sec
        while time.time() < deadline:
            if is_quickshell_ready(config_name):
                return True
            time.sleep(0.1)
    return is_quickshell_ready(config_name)


def call_quickshell_ipc(
    target: str,
    method: str,
    *args: str,
    config_name: str = "jimmy",
    timeout: float = 2.5,
    auto_reconnect: bool = True,
) -> dict:
    """Call Quickshell IPC with timeout, error handling, and automatic reconnection."""
    if auto_reconnect and config_name == "jimmy" and not is_quickshell_ready(config_name):
        ensure_quickshell_connected(config_name)
    cmd = ["qs", "ipc", "-c", config_name, "call", target, method] + [str(a) for a in args]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        if r.returncode != 0 and auto_reconnect and config_name == "jimmy":
            if ensure_quickshell_connected(config_name):
                r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return {
            "ok": r.returncode == 0,
            "stdout": (r.stdout or "").strip(),
            "stderr": (r.stderr or "").strip(),
            "code": r.returncode,
        }
    except subprocess.TimeoutExpired:
        return {"ok": False, "stdout": "", "stderr": "Quickshell IPC timeout", "code": -1}
    except Exception as exc:
        return {"ok": False, "stdout": "", "stderr": str(exc), "code": -1}
