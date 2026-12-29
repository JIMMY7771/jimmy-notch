#!/usr/bin/env python3
"""Safe Disk Cache & Trash Cleaner for Jimmy MonitorPage."""
from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
from pathlib import Path

HOME = Path.home()

CATEGORIES = [
    {
        "id": "trash",
        "name": "Trash",
        "desc": "Deleted files",
        "icon": "delete_sweep",
        "paths": [HOME / ".local/share/Trash/files", HOME / ".local/share/Trash/info"],
        "sudo": False,
    },
    {
        "id": "browser_cache",
        "name": "Browser & Media Cache",
        "desc": "Browser & Spotify cache",
        "icon": "public",
        "paths": [
            HOME / ".cache/BraveSoftware/Brave-Browser/Default/Cache",
            HOME / ".cache/BraveSoftware/Brave-Browser/Default/Code Cache",
            HOME / ".cache/chromium/Default/Cache",
            HOME / ".cache/google-chrome/Default/Cache",
            HOME / ".cache/spotify/Storage",
            HOME / ".cache/spotify/Data",
        ],
        "sudo": False,
    },
    {
        "id": "dev_caches",
        "name": "Dev & Package Caches",
        "desc": "pip, uv, yay, npm, shaders",
        "icon": "terminal",
        "paths": [
            HOME / ".cache/pip",
            HOME / ".cache/uv",
            HOME / ".cache/yay",
            HOME / ".cache/paru",
            HOME / ".cache/npm",
            HOME / ".cache/go-build",
            HOME / ".cache/mesa_shader_cache",
            HOME / ".cache/fontconfig",
        ],
        "sudo": False,
    },
    {
        "id": "thumbnails",
        "name": "Thumbnails & Temp",
        "desc": "Image previews & notch cache",
        "icon": "image",
        "paths": [HOME / ".cache/thumbnails", Path("/tmp/jimmy_art_cache")],
        "sudo": False,
    },
    {
        "id": "pacman",
        "name": "Pacman Cache",
        "desc": "/var/cache/pacman/pkg",
        "icon": "inventory_2",
        "paths": [Path("/var/cache/pacman/pkg")],
        "sudo": True,
    },
]


def dir_size_kb(path: Path) -> int:
    if not path.exists():
        return 0
    total = 0
    stack = [path]
    while stack:
        cur = stack.pop()
        try:
            with os.scandir(cur) as it:
                for ent in it:
                    try:
                        if ent.is_symlink():
                            continue
                        if ent.is_file(follow_symlinks=False):
                            total += ent.stat(follow_symlinks=False).st_size
                        elif ent.is_dir(follow_symlinks=False):
                            stack.append(Path(ent.path))
                    except OSError:
                        pass
        except OSError:
            pass
    return total // 1024


def clear_dir_contents(path: Path) -> None:
    if not path.is_dir():
        return
    for ent in list(path.iterdir()):
        try:
            if ent.is_symlink() or ent.is_file():
                ent.unlink(missing_ok=True)
            elif ent.is_dir():
                shutil.rmtree(ent, ignore_errors=True)
        except OSError:
            pass


def scan() -> dict:
    items = []
    total_kb = 0
    for cat in CATEGORIES:
        kb = sum(dir_size_kb(p) for p in cat["paths"])
        total_kb += kb
        items.append({
            "id": cat["id"],
            "name": cat["name"],
            "desc": cat["desc"],
            "icon": cat["icon"],
            "kb": kb,
            "sudo": cat["sudo"],
        })
    items.sort(key=lambda x: x["kb"], reverse=True)
    return {"ok": True, "totalKb": total_kb, "items": items}


def clean(target: str) -> dict:
    before = scan()
    before_map = {x["id"]: x["kb"] for x in before["items"]}
    targets = [c for c in CATEGORIES if target == "all" or c["id"] == target]
    if not targets:
        return {"ok": False, "message": "Unknown category", **before}

    for cat in targets:
        if cat["sudo"]:
            if shutil.which("paccache"):
                subprocess.run(["sudo", "-n", "paccache", "-rk1"], capture_output=True, timeout=30)
            else:
                subprocess.run(["sudo", "-n", "pacman", "-Sc", "--noconfirm"], capture_output=True, timeout=30)
        else:
            for p in cat["paths"]:
                clear_dir_contents(p)

    after = scan()
    after_map = {x["id"]: x["kb"] for x in after["items"]}
    freed = sum(max(0, before_map.get(c["id"], 0) - after_map.get(c["id"], 0)) for c in targets)
    return {"ok": True, "freedKb": freed, "totalKb": after["totalKb"], "items": after["items"]}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--scan", action="store_true")
    parser.add_argument("--clean", metavar="TARGET")
    args = parser.parse_args()
    if args.clean:
        print(json.dumps(clean(args.clean), ensure_ascii=False))
    else:
        print(json.dumps(scan(), ensure_ascii=False))


if __name__ == "__main__":
    main()
