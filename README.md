<div align="center">

# Jimmy Notch

**A Dynamic Island / Obsidian Desktop Notch for Arch Linux (Hyprland) & Windows 11**

Built with **Qt6 QML**, custom **GLSL liquid-glass shaders**, and native **Linux / Windows** backends.

![Arch Linux](https://img.shields.io/badge/Arch%20Linux-Hyprland%20Wayland-1793D1?style=for-the-badge&logo=archlinux&logoColor=white)
![Windows 11](https://img.shields.io/badge/Windows%2011-Standalone%20.exe-0078D4?style=for-the-badge&logo=windows11&logoColor=white)
![Qt6 QML](https://img.shields.io/badge/UI-Qt6%20QML-41CD52?style=for-the-badge&logo=qt&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-a78bfa?style=for-the-badge)

<br/>

<img src="docs/screenshots/peek-charging.png" width="380" alt="Charging Peek Pill" />
<img src="docs/screenshots/peek-bluetooth.png" width="380" alt="Bluetooth Peek Pill" />

</div>

---

## Screenshots

| Control Hub | Music & Synced Lyrics |
| :---: | :---: |
| <img src="docs/screenshots/notch-hub.png" width="460" alt="Hub Controls" /> | <img src="docs/screenshots/notch-music.png" width="460" alt="Music Player" /> |

| Live System Monitor | Prayer Times & Arc Timeline |
| :---: | :---: |
| <img src="docs/screenshots/notch-monitor.png" width="460" alt="System Monitor" /> | <img src="docs/screenshots/notch-prayer.png" width="460" alt="Prayer Times" /> |

---

## Installation

### Windows 10 / 11 — One-Line Install (No Python Required!)

Open **PowerShell** and paste this single command:

```powershell
irm https://github.com/JIMMY7771/jimmy-notch/releases/latest/download/install.ps1 | iex
```

What it does automatically:
1. Downloads the standalone `JimmyNotch-Windows.zip` (Python + Qt6 bundled inside `JimmyNotch.exe`).
2. Installs to `%LOCALAPPDATA%\JimmyNotch` and adds a Start Menu shortcut.
3. Launches **Jimmy Notch** immediately — hover the top-center pill or press **`Alt + Space`** from any app!

#### Uninstall

Open **PowerShell** and paste:

```powershell
irm https://github.com/JIMMY7771/jimmy-notch/releases/latest/download/uninstall.ps1 | iex
```

It closes the app, removes the startup entry, the Start Menu shortcut, `%LOCALAPPDATA%\JimmyNotch` (the program) and `%APPDATA%\JimmyNotch` (your settings, API key and memory).

<details>
<summary>Windows manual / developer install (from source)</summary>

```powershell
git clone https://github.com/JIMMY7771/jimmy-notch.git
cd jimmy-notch\windows
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe main.py
```

Build your own standalone `.exe` locally:
```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```
</details>

---

### Arch Linux / Hyprland (Wayland)

#### Prerequisites
```bash
# Core dependencies (Arch Linux)
yay -S quickshell-git python-pillow python-keyring pipewire wireplumber networkmanager

# Optional (media, clipboard, screenshots, OCR, PDF, sandbox)
sudo pacman -S playerctl wl-clipboard grim slurp tesseract poppler bubblewrap yt-dlp
```

#### One-Line Install
```bash
JIMMY_REPO="JIMMY7771/jimmy-notch" bash -c "$(curl -fsSL https://raw.githubusercontent.com/JIMMY7771/jimmy-notch/main/linux/install.sh)"
```

#### Manual Install
```bash
git clone https://github.com/JIMMY7771/jimmy-notch.git
cp -r jimmy-notch/linux ~/.config/quickshell/jimmy
qs -c jimmy
```

#### Useful Hyprland Keybinds (optional)
```ini
bind = SUPER, N, exec, qs ipc -c jimmy call notch toggleIsland
bind = SUPER, A, exec, qs ipc -c jimmy call notch openAsk
bind = SUPER, H, exec, qs ipc -c jimmy call notch openPage hub
```

---

## Feature Matrix

| Feature | Linux (`linux/` · Quickshell) | Windows (`windows/` · PySide6 Qt6) |
| :--- | :---: | :---: |
| Obsidian Dynamic Notch + Peek Pills | Yes (GLSL shader) | Yes (same GLSL shader + click-through `setMask`) |
| Fullscreen Auto-Hide (Games / Video) | Yes (Hyprland) | Yes (Win32 `GetForegroundWindow`) |
| Music Now-Playing & Controls | MPRIS / PipeWire / Spotify + Lyrics | Windows SMTC (`winrt`) + Media Keys |
| AI Assistant + SQLite FTS5 Memory | Multi-engine Router + Vision + Voice | OpenAI-compatible + `/remember` |
| System Monitor (CPU / RAM / Disk / Bat) | Live rings + sparklines + Cleaner | Live cards + PowerShell terminal |
| Control Hub (Vol / Wi-Fi / Awake / Shot) | `wpctl`, `nmcli`, `grim`, Bluetooth | `pycaw`, WMI Brightness, `SetThreadExecutionState` |
| Prayer Times & Weather | Aladhan + Open-Meteo | Aladhan + Open-Meteo |
| Embedded Terminal | `term_pty.py` (PTY) | Quick PowerShell runner |
| Extra Modules | Social (Gmail/WA/TG), Stocks, Agents, AlienFX | System Tray, `Alt+Space`, Auto-Start Registry |

---

## AI Configuration (Optional)

Both versions keep secrets **outside** the repository:

- **Linux**: `~/.local/share/jimmy/.env` (auto-enforced `0600`)
- **Windows**: `%APPDATA%\JimmyNotch\.env`

```env
JIMMY_API_URL=https://api.openai.com/v1/chat/completions
JIMMY_API_KEY=sk-your-api-key-here
JIMMY_MODEL=gpt-4o-mini
```

---

## Repository Layout

```text
jimmy-notch/
├── docs/screenshots/          # Real notch screenshots
├── linux/                     # Arch Linux + Hyprland Quickshell version
│   ├── shell.qml              # Main notch window & IPC handlers
│   ├── components/            # NotchFrame, PeekPill, AnimeMascot, ...
│   ├── pages/                 # Hub, Music, Ask, Monitor, Prayer, Social, ...
│   ├── shaders/               # GLSL fragment shaders + .qsb binaries
│   ├── jimmy_core/            # Modular Python backend (db, router, security, ...)
│   ├── plugins/               # Local skills (timers, math, Hyprland, ...)
│   └── install.sh             # One-line Linux installer
├── windows/                   # Windows 10/11 PySide6 standalone version
│   ├── main.py                # Frameless topmost notch, tray icon, Alt+Space
│   ├── backend/               # Win32, SMTC media, pycaw audio, psutil, AI
│   ├── qml/                   # Pure Qt6 QML notch UI & tabs
│   ├── install.ps1            # One-line Windows installer (no Python needed)
│   └── build.ps1              # Local PyInstaller .exe builder
└── .github/workflows/
    └── build-windows.yml      # Auto-builds JimmyNotch.exe & publishes Releases
```

## License

MIT — see [LICENSE](LICENSE).
