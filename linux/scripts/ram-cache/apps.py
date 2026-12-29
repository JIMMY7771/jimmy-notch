#!/usr/bin/env python3
"""List & safely uninstall GUI apps for Jimmy MonitorPage."""
from __future__ import annotations

import argparse
import configparser
import json
import re
import subprocess
from pathlib import Path

PROTECTED_PKGS = {
    "hyprland", "hyprland-git", "quickshell", "quickshell-git", "systemd", "linux",
    "linux-zen", "linux-lts", "glibc", "pacman", "yay", "paru", "base", "base-devel",
    "pipewire", "pipewire-pulse", "wireplumber", "mesa", "nvidia", "nvidia-dkms",
    "nvidia-open", "nvidia-open-dkms", "sddm", "foot", "kitty", "alacritty", "bash",
    "fish", "zsh", "networkmanager", "bluez", "polkit", "xdg-desktop-portal",
    "xdg-desktop-portal-hyprland", "sudo", "openssh", "caelestia-shell",
}

DESKTOP_DIRS = [
    Path("/usr/share/applications"),
    Path.home() / ".local" / "share" / "applications",
]


def parse_desktop(path: Path) -> dict | None:
    cp = configparser.ConfigParser(interpolation=None, strict=False)
    try:
        cp.read(path, encoding="utf-8")
    except Exception:
        return None
    if "Desktop Entry" not in cp:
        return None
    ent = cp["Desktop Entry"]
    if ent.get("Type", "").strip() != "Application":
        return None
    if ent.get("NoDisplay", "").strip().lower() == "true":
        return None
    if ent.get("Hidden", "").strip().lower() == "true":
        return None
    name = ent.get("Name", "").strip()
    if not name:
        return None
    icon = ent.get("Icon", "").strip() or "application-x-executable"
    return {
        "path": str(path),
        "name": name,
        "icon": icon,
        "is_user": str(path).startswith(str(Path.home())),
    }


def map_pacman_owners(paths: list[str]) -> dict[str, str]:
    owners: dict[str, str] = {}
    if not paths:
        return owners
    try:
        res = subprocess.run(["pacman", "-Qo", *paths], capture_output=True, text=True, timeout=10.0)
        for ln in (res.stdout or "").splitlines():
            m = re.match(r"^(.+?)\s+is owned by\s+(\S+)\s+", ln)
            if m:
                owners[m.group(1).strip()] = m.group(2).strip()
    except Exception:
        pass
    return owners


def list_apps() -> dict:
    entries: list[dict] = []
    for d in DESKTOP_DIRS:
        if not d.is_dir():
            continue
        for p in sorted(d.glob("*.desktop")):
            parsed = parse_desktop(p)
            if parsed:
                entries.append(parsed)

    sys_paths = [e["path"] for e in entries if not e["is_user"]]
    owners = map_pacman_owners(sys_paths)

    apps: list[dict] = []
    seen_ids: set[str] = set()
    for e in entries:
        pkg = owners.get(e["path"], "")
        if pkg:
            kind = "pacman"
            aid = pkg
            protected = pkg.lower() in PROTECTED_PKGS
        elif e["is_user"]:
            kind = "desktop"
            aid = e["path"]
            protected = False
        else:
            continue
        if aid in seen_ids:
            continue
        seen_ids.add(aid)
        apps.append({
            "id": aid,
            "name": e["name"],
            "pkg": pkg or Path(e["path"]).stem,
            "kind": kind,
            "icon": e["icon"],
            "protected": protected,
        })

    apps.sort(key=lambda a: a["name"].lower())
    return {"ok": True, "apps": apps}


def remove_app(kind: str, app_id: str) -> dict:
    k = (kind or "").strip().lower()
    aid = (app_id or "").strip()
    if not aid:
        return {"ok": False, "message": "Missing app id"}

    if k == "pacman":
        if aid.lower() in PROTECTED_PKGS or not re.fullmatch(r"[A-Za-z0-9@._+-]+", aid):
            return {"ok": False, "message": "Protected or invalid package"}
        r = subprocess.run(["sudo", "-n", "pacman", "-Rns", "--noconfirm", aid], capture_output=True, text=True, timeout=120)
        if r.returncode == 0:
            return {"ok": True, "message": f"Removed {aid}"}
        err = (r.stderr or r.stdout or "Remove failed").strip().splitlines()[-1]
        return {"ok": False, "message": err[:80]}

    if k == "desktop":
        p = Path(aid).resolve()
        allowed_dir = (Path.home() / ".local" / "share" / "applications").resolve()
        if p.parent != allowed_dir or p.suffix != ".desktop" or not p.exists():
            return {"ok": False, "message": "Invalid desktop entry"}
        try:
            p.unlink()
            return {"ok": True, "message": f"Removed {p.stem}"}
        except OSError as exc:
            return {"ok": False, "message": str(exc)[:80]}

    return {"ok": False, "message": f"Unsupported kind: {k}"}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--remove", nargs=2, metavar=("KIND", "ID"))
    args = parser.parse_args()

    if args.list:
        print(json.dumps(list_apps(), ensure_ascii=False))
    elif args.remove:
        res = remove_app(args.remove[0], args.remove[1])
        print(json.dumps(res, ensure_ascii=False))
        raise SystemExit(0 if res.get("ok") else 1)
    else:
        print(json.dumps({"ok": False, "message": "Use --list or --remove"}))
        raise SystemExit(1)


if __name__ == "__main__":
    main()
