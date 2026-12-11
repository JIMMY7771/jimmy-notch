#!/usr/bin/env python3
"""Phase 1 Security System:
1. Command Allowlist (SAFE_COMMAND_ALLOWLIST)
2. 4 Permission Levels: Safe (L0), Normal (L1), Sensitive (L2), Critical (L3)
3. Notch Confirmation Cards for Sensitive/Critical commands
4. Pre-execution Command Validation (validate_command)
5. Bubblewrap (bwrap) Sandbox for AI-generated / untrusted code
6. Enforced Execution Timeouts
7. Redacted Security Audit Log in SQLite (security_audit)
8. Automatic Backup before destructive/modifying operations (create_backup)
9. Secret / API Key Protection (redact_secrets)
10. Undo System (undo_last_operation).
"""
from __future__ import annotations

import json
import os
import re
import shlex
import shutil
import subprocess
import time
from pathlib import Path

from .config import BACKUP_MANIFEST, BACKUPS_DIR, POWER_FILE, RUNTIME_DIR, redact_secrets
from .db import log_audit, log_event

# 1. Explicit Command Allowlist for Safe / Normal Desktop & Media Operations
SAFE_COMMAND_ALLOWLIST = {
    "wpctl",
    "brightnessctl",
    "playerctl",
    "hyprctl",
    "grim",
    "slurp",
    "tesseract",
    "wl-copy",
    "wl-paste",
    "cliphist",
    "pdftotext",
    "edge-tts",
    "mpv",
    "pw-record",
    "qs",
    "openapp",
    "aliencenter_cli.py",
    "yt-dlp",
    "curl",
    "nvidia-smi",
    "du",
    "pgrep",
}

# 2. Four Permission Tiers: Safe (L0), Normal (L1), Sensitive (L2), Critical (L3)
LEVEL_ALIASES = {
    "l0": "Safe",
    "l1": "Normal",
    "l2": "Sensitive",
    "l3": "Critical",
    "safe": "Safe",
    "normal": "Normal",
    "sensitive": "Sensitive",
    "critical": "Critical",
    "L0": "Safe",
    "L1": "Normal",
    "L2": "Sensitive",
    "L3": "Critical",
    "Safe": "Safe",
    "Normal": "Normal",
    "Sensitive": "Sensitive",
    "Critical": "Critical",
}

CRITICAL_PAT = re.compile(
    r"(?:\brm\s+-[a-zA-Z]*[rf][a-zA-Z]*\b"
    r"|:\(\)\s*\{\s*:\s*\|\s*:\s*&\s*\}\s*;\s*:"
    r"|\bsudo\s+"
    r"|\bpkexec\b"
    r"|\b(?:pacman|yay|paru)\s+-[RSU][a-zA-Z]*\b"
    r"|\bmkfs(?:\.[a-z0-9]+)?\b"
    r"|\bdd\s+if="
    r"|\bchmod\s+-R\s+777\b"
    r"|\bchown\s+-R\b"
    r"|\bsystemctl\s+(?:poweroff|reboot|halt)\b"
    r"|\bcurl\s+[^|]+\|\s*(?:ba)?sh\b"
    r"|\bwget\s+[^|]+\|\s*(?:ba)?sh\b"
    r"|>\s*/dev/sd[a-z])",
    re.IGNORECASE,
)

SENSITIVE_PAT = re.compile(
    r"(?:\bsystemctl\s+(?:stop|disable|mask|restart)\b"
    r"|\bkillall\b"
    r"|\bpkill\s+-9\b"
    r"|\bclean-caches\b"
    r"|\bgit\s+push\s+--force\b"
    r"|\bgit\s+reset\s+--hard\b"
    r"|/etc/|~/.ssh|~/.gnupg)",
    re.IGNORECASE,
)

NORMAL_MUTATION_PAT = re.compile(
    r"\b(edit|write|create|modify|delete|remove|install|build|qad|qadd|9ad|git\s+commit|git\s+push|pip\s+install|npm\s+install)\b",
    re.IGNORECASE,
)


def classify_prompt(prompt: str) -> tuple[str, str]:
    """Classify prompt into ('Safe' | 'Normal' | 'Sensitive' | 'Critical', matched_rule)."""
    text = (prompt or "").strip()
    if not text:
        return "Safe", ""
    m_crit = CRITICAL_PAT.search(text)
    if m_crit:
        return "Critical", m_crit.group(0).strip()
    m_sens = SENSITIVE_PAT.search(text)
    if m_sens:
        return "Sensitive", m_sens.group(0).strip()
    m_norm = NORMAL_MUTATION_PAT.search(text)
    if m_norm:
        return "Normal", m_norm.group(0).strip()
    return "Safe", ""


def validate_command(cmd_or_prompt: str | list[str]) -> dict:
    """Validate a shell command or prompt against the allowlist and 4-tier security policy before execution."""
    if isinstance(cmd_or_prompt, list):
        raw = " ".join(str(x) for x in cmd_or_prompt)
        prog = Path(str(cmd_or_prompt[0])).name if cmd_or_prompt else ""
    else:
        raw = str(cmd_or_prompt or "").strip()
        try:
            tokens = shlex.split(raw)
            prog = Path(tokens[0]).name if tokens else ""
        except Exception:
            prog = raw.split()[0] if raw.split() else ""

    level, matched = classify_prompt(raw)
    allowlisted = prog in SAFE_COMMAND_ALLOWLIST and level in ("Safe", "Normal")
    requires_confirm = level in ("Sensitive", "Critical")
    return {
        "allowed": not requires_confirm,
        "level": level,
        "matched": matched,
        "program": prog,
        "allowlisted": allowlisted,
        "requires_confirm": requires_confirm,
    }


def dry_run_command(cmd_or_prompt: str) -> dict:
    """Dry-run inspector: shows permission level, matched rule, target files that would be backed up, and sandbox flags without executing."""
    v = validate_command(cmd_or_prompt)
    targets = []
    home_pat = re.escape(str(Path.home()))
    for m in re.finditer(rf"((?:~|{home_pat}|/tmp|/etc)/[^\s'\";|&]+)", cmd_or_prompt or ""):
        cand = Path(os.path.expanduser(m.group(1)))
        targets.append({"path": str(cand), "exists": cand.exists()})
    return {
        "dry_run": True,
        "command": redact_secrets(cmd_or_prompt),
        "level": v["level"],
        "allowlisted": v["allowlisted"],
        "requires_notch_confirm": v["requires_confirm"],
        "matched_rule": v["matched"] or "none",
        "affected_paths": targets,
        "sandbox_policy": "bwrap (--unshare-net --unshare-pid, ~/.ssh masked)" if not v["allowlisted"] else "direct-allowlisted",
    }


def _load_backup_manifest() -> list[dict]:
    if not BACKUP_MANIFEST.exists():
        return []
    try:
        data = json.loads(BACKUP_MANIFEST.read_text(encoding="utf-8"))
        return data if isinstance(data, list) else []
    except Exception:
        return []


def _save_backup_manifest(entries: list[dict]):
    BACKUPS_DIR.mkdir(parents=True, exist_ok=True)
    tmp = BACKUP_MANIFEST.with_suffix(".tmp")
    tmp.write_text(json.dumps(entries[-50:], ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(BACKUP_MANIFEST)


def create_backup(target_path: str | Path, reason: str = "pre-modify") -> str:
    """Create a timestamped backup of a file or directory before modification/deletion and register it for Undo."""
    src = Path(os.path.expanduser(str(target_path)))
    if not src.exists():
        return ""
    BACKUPS_DIR.mkdir(parents=True, exist_ok=True)
    ts = int(time.time() * 1000)
    dest = BACKUPS_DIR / f"undo_{ts}_{src.name}"
    try:
        if src.is_dir():
            shutil.copytree(src, dest, symlinks=True)
        else:
            shutil.copy2(src, dest)
        entries = _load_backup_manifest()
        entries.append(
            {
                "id": f"bk_{ts}",
                "ts": time.time(),
                "original": str(src),
                "backup": str(dest),
                "is_dir": src.is_dir(),
                "reason": reason,
            }
        )
        _save_backup_manifest(entries)
        log_audit("Normal", "backup-create", str(src), "created", reason=reason, backup_path=str(dest))
        return str(dest)
    except Exception as exc:
        log_audit("Normal", "backup-create", str(src), "error", reason=str(exc))
        return ""


def undo_last_operation(backup_id: str = "") -> dict:
    """Restore the most recent backup (or a specific backup_id) from the Undo manifest."""
    entries = _load_backup_manifest()
    if not entries:
        return {"ok": False, "error": "No backups available to undo."}
    target_entry = None
    if backup_id:
        for e in reversed(entries):
            if e.get("id") == backup_id:
                target_entry = e
                break
    else:
        for e in reversed(entries):
            if Path(e.get("backup", "")).exists():
                target_entry = e
                break
    if not target_entry:
        return {"ok": False, "error": "Backup file not found."}

    src_bk = Path(target_entry["backup"])
    orig = Path(target_entry["original"])
    try:
        orig.parent.mkdir(parents=True, exist_ok=True)
        if src_bk.is_dir():
            if orig.exists():
                shutil.rmtree(orig)
            shutil.copytree(src_bk, orig, symlinks=True)
        else:
            shutil.copy2(src_bk, orig)
        log_audit("Normal", "undo-restore", str(orig), "restored", reason=target_entry.get("id", ""), backup_path=str(src_bk))
        return {"ok": True, "restored": str(orig), "from_backup": str(src_bk), "id": target_entry.get("id")}
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def request_notch_approval(
    req_prefix: str,
    label: str,
    project: str,
    tool: str,
    preview: str,
    action: str,
    options: list[str] | None = None,
) -> dict:
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    payload = {
        "id": f"{req_prefix}:{int(time.time())}",
        "ts": time.time(),
        "label": label,
        "project": project,
        "tool": tool,
        "preview": redact_secrets(preview)[:90],
        "options": options if options is not None else ["Confirm"],
        "action": action,
    }
    POWER_FILE.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    return payload


def check_dangerous_prompt(prompt: str) -> str | None:
    v = validate_command(prompt)
    if not v["requires_confirm"]:
        return None
    level = v["level"]
    matched = v["matched"]

    # Auto-backup any existing local path mentioned in the risky command before asking confirmation
    bk_path = ""
    home_pat = re.escape(str(Path.home()))
    for m in re.finditer(rf"((?:~|{home_pat})/[^\s'\";|&]+)", prompt or ""):
        cand = Path(os.path.expanduser(m.group(1)))
        if cand.exists() and cand != Path.home():
            bk_path = create_backup(cand, reason=f"pre-{level.lower()}-cmd")
            break

    request_notch_approval(
        req_prefix="cmd",
        label=f"Security {level}",
        project="Confirm Action",
        tool=matched,
        preview=prompt.strip(),
        action=prompt.strip(),
    )
    log_audit(level, "prompt-intercept", prompt, "awaiting_confirm", reason=matched, backup_path=bk_path)
    log_event("guard-block", prompt, engine="security", level=level, status="pending")
    return f"[{level} Security Gate] Command khatir ({matched}) — confirm f notch qbel ma yt-executa."


def run_sandboxed(
    cmd: list[str] | str,
    cwd: str | Path | None = None,
    timeout: int = 25,
    allow_net: bool = False,
    writable_dir: str | Path | None = None,
) -> dict:
    """Run an untrusted command inside a Bubblewrap (bwrap) sandbox isolating ~/.ssh, ~/.gnupg, and root FS."""
    work_dir = Path(cwd) if cwd else (Path.home() / "Projects")
    if not work_dir.exists():
        work_dir = Path.home()
    rw_dir = Path(writable_dir) if writable_dir else work_dir

    shell_cmd = cmd if isinstance(cmd, list) else ["bash", "-c", cmd]
    cmd_str = redact_secrets(" ".join(shell_cmd))
    bwrap = shutil.which("bwrap")

    if bwrap:
        bwrap_cmd = [
            bwrap,
            "--ro-bind", "/usr", "/usr",
            "--ro-bind", "/bin", "/bin",
            "--ro-bind", "/lib", "/lib",
            "--ro-bind", "/lib64", "/lib64",
            "--ro-bind", "/etc", "/etc",
            "--proc", "/proc",
            "--dev", "/dev",
            "--tmpfs", "/tmp",
            "--tmpfs", str(Path.home()),
            "--bind", str(rw_dir), str(rw_dir),
            "--chdir", str(work_dir),
            "--setenv", "TERM", "dumb",
            "--unshare-pid",
            "--die-with-parent",
        ]
        if not allow_net:
            bwrap_cmd.append("--unshare-net")
        bwrap_cmd.extend(["--"] + shell_cmd)
        try:
            res = subprocess.run(bwrap_cmd, capture_output=True, text=True, timeout=timeout)
            if res.returncode == 0 or "bwrap:" not in (res.stderr or ""):
                log_audit("Normal", "sandbox-exec", cmd_str, "executed", reason=f"bwrap rc={res.returncode}")
                log_event("sandbox-run", cmd_str[:140], engine="bwrap", level="Normal", status="ok" if res.returncode == 0 else "err")
                return {
                    "ok": res.returncode == 0,
                    "sandbox": "bwrap",
                    "code": res.returncode,
                    "stdout": redact_secrets((res.stdout or "").strip())[:4000],
                    "stderr": redact_secrets((res.stderr or "").strip())[:2000],
                }
        except subprocess.TimeoutExpired:
            log_audit("Normal", "sandbox-exec", cmd_str, "timeout", reason=f"timeout={timeout}s")
            return {"ok": False, "sandbox": "bwrap", "code": -1, "stdout": "", "stderr": "Sandbox timed out"}
        except Exception:
            pass

    safe_env = {
        "PATH": "/usr/local/bin:/usr/bin:/bin",
        "HOME": str(work_dir),
        "LANG": os.environ.get("LANG", "C.UTF-8"),
    }
    try:
        res = subprocess.run(shell_cmd, cwd=str(work_dir), env=safe_env, capture_output=True, text=True, timeout=timeout)
        log_audit("Normal", "sandbox-exec", cmd_str, "executed_fallback", reason=f"rc={res.returncode}")
        log_event("sandbox-run", cmd_str[:140], engine="restricted-env", level="Normal", status="ok" if res.returncode == 0 else "err")
        return {
            "ok": res.returncode == 0,
            "sandbox": "restricted-env",
            "code": res.returncode,
            "stdout": redact_secrets((res.stdout or "").strip())[:4000],
            "stderr": redact_secrets((res.stderr or "").strip())[:2000],
        }
    except Exception as exc:
        return {"ok": False, "sandbox": "restricted-env", "code": -1, "stdout": "", "stderr": redact_secrets(str(exc))}
