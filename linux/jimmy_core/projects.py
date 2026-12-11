#!/usr/bin/env python3
"""Phase 3 (#10) Project Awareness Engine:
- Detects active coding projects in ~/Projects
- Analyzes project structure, README/docs, Git status (branch, dirty count, last commit), and dependencies
- Diagnoses terminal errors
- Scaffolds new development environments in ~/Projects/<name>.
"""
from __future__ import annotations

import json
import re
import subprocess
from pathlib import Path

from .db import add_memory, log_event, search_memories
from .vision import detect_active_project

PROJECTS_ROOT = Path.home() / "Projects"


def _detect_dependencies(proj_dir: Path) -> dict:
    deps: dict[str, list[str]] = {}
    if (proj_dir / "package.json").exists():
        try:
            pkg = json.loads((proj_dir / "package.json").read_text(encoding="utf-8", errors="ignore"))
            d = list((pkg.get("dependencies") or {}).keys()) + list((pkg.get("devDependencies") or {}).keys())
            deps["node"] = d[:15]
        except Exception:
            deps["node"] = []
    if (proj_dir / "pyproject.toml").exists():
        txt = (proj_dir / "pyproject.toml").read_text(encoding="utf-8", errors="ignore")
        deps["python"] = re.findall(r'"([a-zA-Z0-9_-]+)(?:[>=<~][^"]*)?"', txt)[:15]
    elif (proj_dir / "requirements.txt").exists():
        lines = [
            ln.split("=")[0].split(">")[0].strip()
            for ln in (proj_dir / "requirements.txt").read_text(encoding="utf-8", errors="ignore").splitlines()
            if ln.strip() and not ln.strip().startswith("#")
        ]
        deps["python"] = lines[:15]
    if (proj_dir / "Cargo.toml").exists():
        deps["rust"] = ["Cargo.toml"]
    if (proj_dir / "go.mod").exists():
        deps["go"] = ["go.mod"]
    if (proj_dir / "CMakeLists.txt").exists() or (proj_dir / "Makefile").exists():
        deps["c_cpp"] = ["Makefile/CMake"]
    return deps


def _git_summary(proj_dir: Path) -> dict:
    if not (proj_dir / ".git").exists():
        return {"is_git": False}
    try:
        branch = subprocess.run(
            ["git", "-C", str(proj_dir), "rev-parse", "--abbrev-ref", "HEAD"],
            capture_output=True,
            text=True,
            timeout=1.5,
        ).stdout.strip()
        status_lines = subprocess.run(
            ["git", "-C", str(proj_dir), "status", "--porcelain"],
            capture_output=True,
            text=True,
            timeout=1.5,
        ).stdout.splitlines()
        last_commit = subprocess.run(
            ["git", "-C", str(proj_dir), "log", "-1", "--pretty=format:%h %s (%cr)"],
            capture_output=True,
            text=True,
            timeout=1.5,
        ).stdout.strip()
        return {
            "is_git": True,
            "branch": branch,
            "modified_count": len(status_lines),
            "clean": len(status_lines) == 0,
            "last_commit": last_commit,
        }
    except Exception:
        return {"is_git": True, "branch": "unknown", "modified_count": 0}


def inspect_project(name_or_path: str = "") -> dict:
    """Inspect a project directory: structure, README summary, git status, dependencies, and project memories."""
    target: Path | None = None
    if name_or_path:
        cand = Path(name_or_path).expanduser()
        if cand.is_dir():
            target = cand
        elif (PROJECTS_ROOT / name_or_path).is_dir():
            target = PROJECTS_ROOT / name_or_path
    if target is None:
        active = detect_active_project()
        if active.get("path") and Path(active["path"]).is_dir():
            target = Path(active["path"])
    if target is None or not target.exists():
        return {"found": False, "error": "No project found in ~/Projects"}

    files = [p for p in target.rglob("*") if p.is_file() and ".git" not in p.parts and "node_modules" not in p.parts and "__pycache__" not in p.parts]
    ext_counts: dict[str, int] = {}
    for f in files[:600]:
        ext = f.suffix.lower() or "no_ext"
        ext_counts[ext] = ext_counts.get(ext, 0) + 1
    top_exts = sorted(ext_counts.items(), key=lambda x: x[1], reverse=True)[:5]

    readme_excerpt = ""
    for rname in ("README.md", "README.txt", "CLAUDE.md", "GEMINI.md"):
        rf = target / rname
        if rf.is_file():
            readme_excerpt = " ".join(rf.read_text(encoding="utf-8", errors="ignore").splitlines()[:8]).strip()[:320]
            break

    git_info = _git_summary(target)
    deps = _detect_dependencies(target)
    memories = search_memories(target.name, limit=4, category="project")

    info = {
        "found": True,
        "name": target.name,
        "path": str(target),
        "file_count": len(files),
        "top_extensions": top_exts,
        "git": git_info,
        "dependencies": deps,
        "readme_excerpt": readme_excerpt,
        "project_memories": memories,
    }
    log_event("project-inspect", f"{target.name} files={len(files)}", engine="projects", level="Safe")
    return info


def list_all_projects() -> list[dict]:
    if not PROJECTS_ROOT.exists():
        return []
    out = []
    for d in sorted(PROJECTS_ROOT.iterdir()):
        if d.is_dir() and not d.name.startswith("."):
            g = _git_summary(d)
            out.append(
                {
                    "name": d.name,
                    "path": str(d),
                    "branch": g.get("branch", ""),
                    "modified": g.get("modified_count", 0),
                    "last_commit": g.get("last_commit", ""),
                }
            )
    return out


def create_dev_environment(name: str, template: str = "python") -> dict:
    """Scaffold a new coding project in ~/Projects/<name> with git init, README, .gitignore, and starter code."""
    clean_name = re.sub(r"[^a-zA-Z0-9_-]", "-", name.strip()).strip("-")
    if not clean_name:
        return {"ok": False, "error": "Invalid project name"}
    proj_dir = PROJECTS_ROOT / clean_name
    if proj_dir.exists():
        return {"ok": False, "error": f"Project already exists: {proj_dir}"}

    proj_dir.mkdir(parents=True, exist_ok=True)
    tmpl = template.lower().strip()
    (proj_dir / "README.md").write_text(f"# {clean_name}\n\nCreated by Jimmy Project Awareness ({tmpl} template).\n", encoding="utf-8")
    (proj_dir / ".gitignore").write_text("__pycache__/\n*.pyc\n.venv/\nnode_modules/\ndist/\n.env\n", encoding="utf-8")

    if tmpl in ("node", "js", "ts", "web"):
        (proj_dir / "package.json").write_text(
            json.dumps({"name": clean_name, "version": "0.1.0", "private": True, "scripts": {"start": "node index.js"}}, indent=2) + "\n",
            encoding="utf-8",
        )
        (proj_dir / "index.js").write_text(f'console.log("{clean_name} ready");\n', encoding="utf-8")
    else:
        (proj_dir / "main.py").write_text(f'#!/usr/bin/env python3\n\ndef main():\n    print("{clean_name} ready")\n\nif __name__ == "__main__":\n    main()\n', encoding="utf-8")

    subprocess.run(["git", "init", "-q", str(proj_dir)], capture_output=True, timeout=3)
    add_memory(f"Project {clean_name} ({tmpl}) created at {proj_dir}", category="project", entity=clean_name)
    log_event("project-create", f"{clean_name} ({tmpl})", engine="projects", level="Normal")
    return {"ok": True, "name": clean_name, "path": str(proj_dir), "template": tmpl}


def diagnose_terminal_error(text: str) -> str:
    """Analyze a terminal error traceback or compiler error and provide a direct fix hint."""
    t = (text or "").strip()
    if not t:
        return "No error text provided."
    if "ModuleNotFoundError: No module named" in t:
        m = re.search(r"No module named ['\"]([^'\"]+)['\"]", t)
        pkg = m.group(1) if m else "<pkg>"
        return f"Python missing module '{pkg}' -> Run: pip install {pkg} (or activate virtualenv)."
    if "Address already in use" in t or "EADDRINUSE" in t:
        return "Port already in use -> Find process with `ss -tulpn` or `lsof -i :<port>` and stop it."
    if "Permission denied (publickey)" in t:
        return "SSH key auth failed -> Check `ssh-add -l` and `~/.ssh/config`."
    if "SyntaxError:" in t or "IndentationError:" in t:
        return "Python syntax/indentation error -> Check the file & line number shown in the traceback."
    return f"Detected error snippet ({len(t)} chars) — pass to `/ask` with Context Grab for full patch."
