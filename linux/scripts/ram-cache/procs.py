#!/usr/bin/env python3
"""List running desktop apps & RAM usage for Jimmy MonitorPage (Hyprland + generic Linux fallback)."""
from __future__ import annotations

import json
import os
import subprocess
from pathlib import Path

PROTECTED_NAMES = {
    "hyprland", "quickshell", "qs", "systemd", "dbus-daemon", "dbus-broker",
    "pipewire", "pipewire-pulse", "wireplumber", "xdg-desktop-portal",
    "xdg-desktop-portal-hyprland", "polkit-gnome-authentication-agent-1",
    "hyprpolkitagent", "sddm", "athan.py", "sway", "niri", "kwin_wayland", "gnome-shell",
}


def total_mem_kb() -> int:
    try:
        for ln in Path("/proc/meminfo").read_text().splitlines():
            if ln.startswith("MemTotal:"):
                return max(1, int(ln.split()[1]))
    except Exception:
        pass
    return 16 * 1024 * 1024


def hypr_windows() -> list[dict]:
    try:
        out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=2.0).stdout
        data = json.loads(out or "[]")
        return data if isinstance(data, list) else []
    except Exception:
        return []


def read_procs() -> dict[int, dict]:
    my_uid = os.getuid()
    procs: dict[int, dict] = {}
    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        pid = int(entry.name)
        try:
            st = Path(entry.path, "status").read_text(errors="ignore")
        except OSError:
            continue
        uid = -1
        ppid = 0
        rss = 0
        comm = ""
        for ln in st.splitlines():
            if ln.startswith("Name:"):
                comm = ln.split(":", 1)[1].strip()
            elif ln.startswith("PPid:"):
                ppid = int(ln.split(":", 1)[1].strip() or 0)
            elif ln.startswith("Uid:"):
                uid = int(ln.split()[1])
            elif ln.startswith("VmRSS:"):
                rss = int(ln.split()[1])
        if uid != my_uid:
            continue
        try:
            for sln in Path(entry.path, "smaps_rollup").read_text(errors="ignore").splitlines():
                if sln.startswith("Pss:"):
                    rss = int(sln.split()[1])
                    break
        except OSError:
            pass
        try:
            raw_cmd = Path(entry.path, "cmdline").read_bytes().replace(b"\x00", b" ").decode("utf-8", "ignore").strip()
        except OSError:
            raw_cmd = ""
        procs[pid] = {"pid": pid, "ppid": ppid, "comm": comm, "cmd": raw_cmd, "rss": rss}
    return procs


def main() -> None:
    tot_kb = total_mem_kb()
    procs = read_procs()
    windows = hypr_windows()

    groups: dict[str, dict] = {}
    clean_map = {
        "brave-browser": "Brave",
        "firefox": "Firefox",
        "chromium": "Chromium",
        "spotify": "Spotify",
        "foot": "Foot",
        "kitty": "Kitty",
        "alacritty": "Alacritty",
        "ghostty": "Ghostty",
        "code": "VS Code",
        "discord": "Discord",
        "org.telegram.desktop": "Telegram",
        "telegramdesktop": "Telegram",
    }

    for w in windows:
        wpid = int(w.get("pid") or 0)
        wclass = str(w.get("class") or w.get("initialClass") or "").strip()
        title = str(w.get("title") or "").strip()
        addr = str(w.get("address") or "").strip()
        if wpid <= 0:
            continue
        key = (wclass or (procs.get(wpid, {}).get("comm") or str(wpid))).lower()
        nice_name = wclass or (procs.get(wpid, {}).get("comm") or "app")
        disp = clean_map.get(key, nice_name)
        if key not in groups:
            groups[key] = {
                "name": disp,
                "pid": wpid,
                "pids": set(),
                "rss": 0,
                "title": title,
                "address": addr,
                "wclass": wclass,
                "window": True,
                "mine": True,
                "protected": key in PROTECTED_NAMES or (procs.get(wpid, {}).get("comm", "").lower() in PROTECTED_NAMES),
            }
        groups[key]["pids"].add(wpid)

    if groups:
        pid_to_group = {p: key for key, g in groups.items() for p in g["pids"]}

        def find_group(pid: int) -> str | None:
            cur = pid
            seen = set()
            while cur > 1 and cur not in seen:
                if cur in pid_to_group:
                    return pid_to_group[cur]
                seen.add(cur)
                pinfo = procs.get(cur)
                if not pinfo:
                    break
                cur = pinfo["ppid"]
            pinfo = procs.get(pid)
            if pinfo:
                cl = pinfo["comm"].lower()
                cmdl = pinfo["cmd"].lower()
                for key in groups:
                    base = key.split("-")[0]
                    if len(base) >= 4 and (cl == key or cl.startswith(base) or f"/{base}" in cmdl):
                        return key
            return None

        for pid, pinfo in procs.items():
            gkey = find_group(pid)
            if gkey and gkey in groups:
                groups[gkey]["pids"].add(pid)
                groups[gkey]["rss"] += pinfo["rss"]
    else:
        # Non-Hyprland fallback: group top user processes by executable name
        for pid, pinfo in procs.items():
            comm = pinfo["comm"]
            key = comm.lower()
            if not key or key in PROTECTED_NAMES or pinfo["rss"] < 10240:
                continue
            if key not in groups:
                groups[key] = {
                    "name": clean_map.get(key, comm),
                    "pid": pid,
                    "pids": set(),
                    "rss": 0,
                    "title": "",
                    "address": "",
                    "wclass": key,
                    "window": True,
                    "mine": True,
                    "protected": False,
                }
            groups[key]["pids"].add(pid)
            groups[key]["rss"] += pinfo["rss"]

    out = []
    for g in groups.values():
        rss = int(g["rss"])
        pids = sorted(g["pids"])
        out.append({
            "name": g["name"],
            "pid": g["pid"],
            "pids": pids,
            "count": len(pids),
            "rss": rss,
            "pct": round((rss / tot_kb) * 100.0, 1),
            "title": g["title"],
            "address": g["address"],
            "wclass": g["wclass"],
            "window": True,
            "mine": True,
            "protected": bool(g["protected"]),
        })

    out.sort(key=lambda x: x["rss"], reverse=True)
    print(json.dumps({"procs": out}, ensure_ascii=False))


if __name__ == "__main__":
    main()
