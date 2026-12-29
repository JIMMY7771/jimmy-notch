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
1. Downloads the standalone `JimmyNotch-Windows.zip` (Python + Qt6 + shaders bundled inside `JimmyNotch.exe`).
2. Installs to `%LOCALAPPDATA%\JimmyNotch`, adds a Start Menu shortcut, and enables auto-start on Windows login.
3. Auto-detects your city for live Prayer Times & Weather and launches **Jimmy Notch** immediately — hover the top-center pill or press **`Alt + Space`** from any app!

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

#### One-Line Install (Recommended — Auto-installs Dependencies, Fonts & Service)
```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/JIMMY7771/jimmy-notch/main/linux/install.sh)"
```

What `install.sh` handles automatically on any Arch Linux PC:
1. Installs **all** required Qt6, icon themes, audio, hardware, and utility packages (`qt6-multimedia`, `qt6-multimedia-ffmpeg`, `qt6-svg`, `qt6-5compat`, `papirus-icon-theme`, `hicolor-icon-theme`, `adwaita-icon-theme`, `python-pillow`, `python-keyring`, `pipewire`, `wireplumber`, `pipewire-pulse`, `networkmanager`, `bluez`, `bluez-utils`, `brightnessctl`, `playerctl`, `wl-clipboard`, `fontconfig`, `noto-fonts`, `noto-fonts-emoji`, `libcanberra`, `libnotify`, `power-profiles-daemon`, `lm_sensors`, `openrgb`, `grim`, `slurp`, `tesseract`, `poppler`, `bubblewrap`, `yt-dlp`, `mpv`, `mpv-mpris`, `tmux`) and `quickshell-git` (via `yay`/`paru`).
2. Installs the bundled **`Material Symbols Rounded`** icon font and **`SF Pro`** UI fonts to both `~/.config/quickshell/jimmy/assets/fonts/` and `~/.local/share/fonts/jimmy-notch/` (so icons and typography align identically on every PC).
3. Auto-detects **any PC's keyboard lighting & RGB** (Alienware FX, ASUS ROG/TUF `asusctl`, OpenRGB, OpenRazer, and Linux kernel sysfs keyboard backlights) + universal CPU/GPU temps, fans, and power profiles.
4. Auto-wires real **Antigravity CLI** live quota & session telemetry (when `agy` is installed) + portable Prayer Times, RAM Monitor, Keep Awake, and `systemd --user` auto-start (`jimmy.service`).

#### Manual Install (from Git Clone)
```bash
git clone https://github.com/JIMMY7771/jimmy-notch.git
cd jimmy-notch
bash ./linux/install.sh --local
```

#### Useful Hyprland Config (optional)
```ini
# Prevent global blur/animation rules from drawing a box behind the notch
layerrule = noanim, jimmy-notch
layerrule = noblur, jimmy-notch

# Keybinds
bind = SUPER, N, exec, qs ipc -c jimmy call notch toggleIsland
bind = SUPER, A, exec, qs ipc -c jimmy call notch openAsk
bind = SUPER, H, exec, qs ipc -c jimmy call notch openPage hub
```

---

## Feature Matrix (100% Linux & Windows Parity — All 14 Pages)

| Feature | Linux (`linux/` · Quickshell) | Windows (`windows/` · PySide6 Qt6) |
| :--- | :---: | :---: |
| Obsidian Dynamic Notch + Peek Pills + Mascot Eyes | Yes (GLSL shader + cursor gaze) | Yes (identical GLSL `.qsb` shader + cursor gaze + `setMask`) |
| Fullscreen Auto-Hide (Games / Video) | Yes (Hyprland) | Yes (Win32 `GetForegroundWindow`) |
| Music Now-Playing, Synced Lyrics & Search | MPRIS / PipeWire + LRCLIB + Search | Windows SMTC (`winrt`) + LRCLIB + iTunes/YT Music |
| AI Assistant + Multi-Account + SQLite FTS5 Memory | Gemini / Claude / OpenAI + Vision + Voice | Gemini (`AIza...`), OpenAI, Groq, OpenRouter, Local Ollama |
| System Monitor (CPU / RAM / Cleaner / Apps) | Live rings + RAM trim + Cleaner + Apps | Live rings + Win32 `EmptyWorkingSet` + Cleaner + Registry Apps |
| Control Hub & PhoneDrop | `wpctl`, `nmcli`, Bluetooth, LAN Drop | `pycaw`, `netsh`, WMI Brightness, Awake, LAN PhoneDrop |
| Prayer Times & Weather (Worldwide Cities) | Aladhan + Open-Meteo | Auto-detected city + Worldwide City Search (Aladhan + Open-Meteo) |
| Social Inbox (Multi-Account Gmail) | Gmail IMAP/SMTP + WA/TG bridges | Native multi-account Gmail IMAP/SMTP inbox & reply + PIN lock |
| Stocks, Gold CFD, Calendar, Agents, AlienFX | Live charts, Agenda, HUD | Identical live charts, Agenda, Coding Agents & AlienFX HUD |
| Embedded Terminal (Termi-Notch) | `term_pty.py` (PTY) | Interactive PowerShell / CMD session inside the Notch |

---

## Connect Your Own Accounts (Zero Code Needed)

Every user's accounts and credentials are stored **locally on their own PC** outside the repository (`%APPDATA%\JimmyNotch\` on Windows, `~/.local/share/jimmy/` on Linux — never committed to Git):

1. **AI Accounts (Google Gemini, OpenAI, Groq, OpenRouter, or Local Ollama)**:
   - Open the **Ask AI** page and click the **Account** icon (`+ Add`), **or** right-click the **Jimmy Notch System Tray icon → `AI Accounts / API Key...`**, **or** type `/key YOUR_API_KEY` directly in chat.
   - Provider is auto-detected from your key prefix:
     - `AIza...` → **Google Gemini** (`gemini-2.5-flash`, free key at [aistudio.google.com](https://aistudio.google.com))
     - `sk-...` → **OpenAI** (`gpt-4o-mini`)
     - `gsk_...` → **Groq** (`llama-3.3-70b-versatile`)
     - `sk-or-...` → **OpenRouter** (`google/gemini-2.5-flash`)
     - `ollama` → **Local Ollama** (`http://127.0.0.1:11434`, no key required)
   - You can add multiple accounts and switch between them in one click.
2. **Gmail Multi-Account Inbox & Reply**:
   - Open the **Social** page → **Gmail** tab → sign in with your Gmail address and a [Google 16-character App Password](https://myaccount.google.com/apppasswords). Add and switch between multiple Gmail accounts anytime.
3. **Prayer Times & Weather City**:
   - Auto-detects your city on first launch; click the **Location** pin on the **Prayer** page and pick a preset or type **any city worldwide + Enter** to update both Prayer Times and Weather.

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
