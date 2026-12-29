#!/usr/bin/env bash
# Jimmy Notch for Arch Linux (Wayland / Hyprland + Quickshell) — Universal Installer
set -euo pipefail

REPO="${JIMMY_REPO:-JIMMY7771/jimmy-notch}"
DEST="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/jimmy"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/jimmy"
FONT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/jimmy-notch"
SERVICE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

LOCAL_MODE=0
SKIP_DEPS=0
NO_SERVICE=0

for arg in "$@"; do
  case "$arg" in
    --local) LOCAL_MODE=1 ;;
    --skip-deps) SKIP_DEPS=1 ;;
    --no-service) NO_SERVICE=1 ;;
    -h|--help)
      echo "Usage: install.sh [--local] [--skip-deps] [--no-service]"
      exit 0
      ;;
  esac
done

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "=== Jimmy Notch — Arch Linux Installer ==="

# 1) Install Arch packages safely (never partial-upgrade qt6-base or conflict with Omarchy's iwd/power stack)
if [[ "$SKIP_DEPS" -eq 0 ]] && command -v pacman >/dev/null 2>&1; then
  echo "[1/5] Installing Arch Linux dependencies..."
  # Core non-conflicting packages (do NOT force qt6-base/networkmanager/power-profiles-daemon so Omarchy/iwd/Qt ABI stays intact)
  CORE_PKGS=(
    git
    python
    python-pillow
    python-keyring
    qt6-multimedia
    qt6-multimedia-ffmpeg
    qt6-svg
    qt6-5compat
    brightnessctl
    playerctl
    wl-clipboard
    fontconfig
    noto-fonts
    noto-fonts-emoji
    papirus-icon-theme
    hicolor-icon-theme
    adwaita-icon-theme
    libcanberra
    libnotify
    mpv
    mpv-mpris
    yt-dlp
  )
  OPTIONAL_PKGS=(
    grim
    slurp
    tesseract
    poppler
    bubblewrap
    tmux
    lm_sensors
    openrgb
  )

  # Only install packages that are NOT already installed (avoids accidental partial Qt6 upgrades on Arch/Omarchy!)
  MISSING_CORE=()
  for pkg in "${CORE_PKGS[@]}"; do
    pacman -Q "$pkg" >/dev/null 2>&1 || MISSING_CORE+=("$pkg")
  done
  MISSING_OPT=()
  for pkg in "${OPTIONAL_PKGS[@]}"; do
    pacman -Q "$pkg" >/dev/null 2>&1 || MISSING_OPT+=("$pkg")
  done

  if (( ${#MISSING_CORE[@]} > 0 )) || (( ${#MISSING_OPT[@]} > 0 )); then
    if [[ -r /dev/tty ]]; then
      sudo -v </dev/tty || true
    fi
    if (( ${#MISSING_CORE[@]} > 0 )); then
      echo "  -> Installing core packages: ${MISSING_CORE[*]}"
      if [[ -r /dev/tty ]]; then
        sudo pacman -S --needed --noconfirm "${MISSING_CORE[@]}" </dev/tty || echo "  ! Some core packages failed; continuing..." >&2
      else
        sudo pacman -S --needed --noconfirm "${MISSING_CORE[@]}" || echo "  ! Some core packages failed; continuing..." >&2
      fi
    fi
    if (( ${#MISSING_OPT[@]} > 0 )); then
      echo "  -> Installing optional packages: ${MISSING_OPT[*]}"
      if [[ -r /dev/tty ]]; then
        sudo pacman -S --needed --noconfirm "${MISSING_OPT[@]}" </dev/tty || echo "  ! Some optional packages skipped." >&2
      else
        sudo pacman -S --needed --noconfirm "${MISSING_OPT[@]}" || echo "  ! Some optional packages skipped." >&2
      fi
    fi
  else
    echo "  -> All Arch dependencies already installed."
  fi

  AUR_HELPER=""
  if command -v yay >/dev/null 2>&1; then
    AUR_HELPER="yay"
  elif command -v paru >/dev/null 2>&1; then
    AUR_HELPER="paru"
  fi

  if ! command -v qs >/dev/null 2>&1; then
    if [[ -n "$AUR_HELPER" ]]; then
      echo "  -> Installing quickshell-git via $AUR_HELPER..."
      if [[ -r /dev/tty ]]; then
        "$AUR_HELPER" -S --needed --noconfirm quickshell-git </dev/tty || true
      else
        "$AUR_HELPER" -S --needed --noconfirm quickshell-git || true
      fi
    else
      echo "  ! 'qs' (Quickshell) not found and no AUR helper (yay/paru) detected."
      echo "    Install it manually: yay -S quickshell-git"
    fi
  fi
  if [[ -n "$AUR_HELPER" ]] && ! fc-list | grep -qi "Material Symbols Rounded"; then
    if [[ -r /dev/tty ]]; then
      "$AUR_HELPER" -S --needed --noconfirm ttf-material-symbols-variable </dev/tty >/dev/null 2>&1 || true
    else
      "$AUR_HELPER" -S --needed --noconfirm ttf-material-symbols-variable >/dev/null 2>&1 || true
    fi
  fi
else
  echo "[1/5] Skipping system package installation."
fi

# 2) Obtain repository source
SRC_ROOT=""
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
if [[ "$LOCAL_MODE" -eq 1 ]] && [[ -n "$SCRIPT_DIR" ]] && [[ -f "$SCRIPT_DIR/shell.qml" ]]; then
  SRC_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
  echo "[2/5] Using local repository: $SRC_ROOT"
else
  echo "[2/5] Downloading Jimmy Notch ($REPO)..."
  git clone --depth=1 "https://github.com/${REPO}.git" "$TMP_DIR/repo"
  SRC_ROOT="$TMP_DIR/repo"
fi

# 3) Install config & bundled fonts (Material Symbols Rounded + SF Pro)
echo "[3/5] Installing to $DEST..."
if [[ -d "$DEST" ]]; then
  BACKUP="${DEST}.bak.$(date +%Y%m%d_%H%M%S)"
  echo "  -> Existing config backed up to $BACKUP"
  mv "$DEST" "$BACKUP"
fi
mkdir -p "$(dirname "$DEST")" "$DATA" "$FONT_DIR"
cp -r "$SRC_ROOT/linux" "$DEST"
rm -rf "$DEST/__pycache__" "$DEST/jimmy_core/__pycache__" "$DEST/plugins/__pycache__"

mkdir -p "$DEST/assets/fonts"
FONT_COUNT=0
for fdir in "$SRC_ROOT/windows/assets/fonts" "$SRC_ROOT/linux/assets/fonts"; do
  if [[ -d "$fdir" ]]; then
    for f in "$fdir"/*.ttf "$fdir"/*.otf; do
      [[ -f "$f" ]] || continue
      cp -f "$f" "$DEST/assets/fonts/"
      cp -f "$f" "$FONT_DIR/"
      FONT_COUNT=$((FONT_COUNT + 1))
    done
  fi
done

if [[ "$FONT_COUNT" -gt 0 ]]; then
  echo "  -> Installed $FONT_COUNT bundled font files (Material Symbols Rounded + SF Pro)"
  command -v fc-cache >/dev/null 2>&1 && fc-cache -f "$FONT_DIR" >/dev/null 2>&1 || true
else
  echo "  ! Warning: bundled fonts not found; install ttf-material-symbols-variable via AUR." >&2
fi

chmod +x \
  "$DEST/helper.py" \
  "$DEST/notch_tools.py" \
  "$DEST/term_pty.py" \
  "$DEST/scripts/keep-awake" \
  "$DEST/scripts/athan.py" \
  "$DEST/scripts/kbd_rgb.py" \
  "$DEST/scripts/agy-statusline.py" \
  "$DEST/scripts/ram-cache/procs.py" \
  "$DEST/scripts/ram-cache/apps.py" \
  "$DEST/scripts/ram-cache/cleaner.py" \
  "$DEST/scripts/ram-cache/free-cache.sh" \
  "$DEST/scripts/ram-cache/kill-proc.sh" 2>/dev/null || true

# Auto-wire Antigravity CLI statusLine hook for real live quota/context (only if not already configured)
AGY_SETTINGS="$HOME/.gemini/antigravity-cli/settings.json"
if [[ -d "$HOME/.gemini/antigravity-cli" ]] || command -v agy >/dev/null 2>&1; then
  python3 - "$AGY_SETTINGS" "$DEST/scripts/agy-statusline.py" <<'PY' || true
import json, sys
from pathlib import Path
sp, hook = Path(sys.argv[1]), sys.argv[2]
sp.parent.mkdir(parents=True, exist_ok=True)
data = {}
if sp.is_file():
    try:
        data = json.loads(sp.read_text(encoding="utf-8"))
    except Exception:
        data = {}
sl = data.get("statusLine")
if not isinstance(sl, dict) or not sl.get("command"):
    data["statusLine"] = {"type": "command", "command": hook, "enabled": True}
    sp.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    print("  -> Configured Antigravity CLI statusLine for live usage telemetry")
PY
fi

# Fallback Python deps via pip only if pacman packages weren't installed
if ! python3 -c "import PIL, keyring" 2>/dev/null; then
  echo "  -> Installing Python deps (Pillow, keyring) via pip..."
  python3 -m pip install --user --break-system-packages -r "$DEST/requirements.txt" 2>/dev/null \
    || python3 -m pip install --user -r "$DEST/requirements.txt" 2>/dev/null \
    || echo "  ! Install python-pillow and python-keyring via pacman." >&2
fi

# Bootstrap prayer times in background (best effort, safe offline)
python3 "$DEST/scripts/athan.py" --once >/dev/null 2>&1 &

# 4) Systemd user service (compatible with both uwsm and Omarchy / plain Hyprland)
if [[ "$NO_SERVICE" -eq 0 ]]; then
  echo "[4/5] Configuring systemd user service (jimmy.service)..."
  QS_BIN="$(command -v qs || echo /usr/bin/qs)"
  mkdir -p "$SERVICE_DIR"
  cat > "$SERVICE_DIR/jimmy.service" <<EOF
[Unit]
Description=Jimmy Dynamic Notch (Quickshell)
After=graphical-session.target

[Service]
Type=simple
KillMode=process
Environment=QML_DISABLE_DISTANCEFIELD=1
ExecStart=${QS_BIN} -c jimmy -n
Restart=on-failure
RestartSec=3

[Install]
WantedBy=graphical-session.target default.target
EOF
  if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    # Import live Wayland/Hyprland session env into systemd --user (critical on Omarchy / non-uwsm!)
    systemctl --user import-environment WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE HYPRLAND_INSTANCE_SIGNATURE 2>/dev/null || true
    command -v dbus-update-activation-environment >/dev/null 2>&1 \
      && dbus-update-activation-environment --systemd WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE HYPRLAND_INSTANCE_SIGNATURE 2>/dev/null || true
  fi
  if systemctl --user daemon-reload 2>/dev/null; then
    systemctl --user enable jimmy.service >/dev/null 2>&1 || true
    if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
      pkill -f 'qs .*-c jimmy' >/dev/null 2>&1 || true
      systemctl --user restart jimmy.service >/dev/null 2>&1 || true
      sleep 2
      if ! systemctl --user is-active --quiet jimmy.service; then
        echo "  ! jimmy.service failed to stay running. Recent logs:" >&2
        journalctl --user -u jimmy.service -n 15 --no-pager >&2 || true
        echo "  -> Trying direct launch fallback..." >&2
        nohup "$QS_BIN" -c jimmy -n >/tmp/jimmy-notch.log 2>&1 &
      fi
    fi
  fi
else
  echo "[4/5] Skipping systemd service setup."
fi

# 5) Compatibility self-check
echo "[5/5] Running compatibility self-check..."
WARN=0

if command -v qs >/dev/null 2>&1; then
  QS_OUT="$(qs --version 2>&1 || true)"
  echo "  [OK] Quickshell: $(echo "$QS_OUT" | head -n1)"
  if echo "$QS_OUT" | grep -qi "built against Qt"; then
    echo "  [WARN] Quickshell/Qt6 ABI mismatch detected! Rebuild Quickshell:"
    echo "         yay -S --rebuild quickshell-git"
    WARN=1
  fi
else
  echo "  [MISS] Quickshell ('qs') not installed -> run: yay -S quickshell-git"
  WARN=1
fi

if command -v fc-match >/dev/null 2>&1; then
  MAT_F="$(fc-match -f '%{family}' 'Material Symbols Rounded' 2>/dev/null || true)"
  SF_F="$(fc-match -f '%{family}' 'SF Pro Text' 2>/dev/null || true)"
  if [[ "$MAT_F" == *"Material Symbols"* ]]; then
    echo "  [OK] Icon font: $MAT_F"
  else
    echo "  [WARN] Material Symbols Rounded resolved to '$MAT_F' (icons may look broken!)"
    WARN=1
  fi
  if [[ "$SF_F" == *"SF Pro"* ]]; then
    echo "  [OK] UI font: $SF_F"
  else
    echo "  [WARN] SF Pro Text resolved to '$SF_F'"
  fi
fi

if [[ -f /usr/lib/qt6/qml/QtMultimedia/qmldir ]]; then
  echo "  [OK] Qt6 Multimedia QML module present"
else
  echo "  [WARN] Missing qt6-multimedia -> run: sudo pacman -S qt6-multimedia qt6-multimedia-ffmpeg"
  WARN=1
fi

if python3 -c "import PIL, keyring" 2>/dev/null; then
  echo "  [OK] Python dependencies (Pillow, keyring)"
else
  echo "  [WARN] Missing Python deps -> run: sudo pacman -S python-pillow python-keyring"
  WARN=1
fi

if [[ -f /usr/lib/mpv-mpris/mpris.so ]] || [[ -f /etc/mpv/scripts/mpris.so ]]; then
  echo "  [OK] mpv-mpris plugin present (Music & Adhan MPRIS display)"
else
  echo "  [WARN] Missing mpv-mpris -> run: sudo pacman -S mpv-mpris"
  WARN=1
fi

KBD_INFO="$(python3 "$DEST/scripts/kbd_rgb.py" state 2>/dev/null | python3 -c 'import sys,json; k=json.load(sys.stdin).get("keyboard",{}); print(k.get("title","Hardware") + " (" + k.get("device","none") + ")")' 2>/dev/null || true)"
[[ -n "$KBD_INFO" ]] && echo "  [OK] Keyboard RGB / Hardware: $KBD_INFO"

echo ""
if [[ "$WARN" -eq 0 ]]; then
  echo "Done! Jimmy Notch is installed and ready."
else
  echo "Done with warnings above — fix them if anything looks misaligned."
fi
echo "Launch manually:  qs -c jimmy -n"
echo "Auto-start:       systemctl --user enable --now jimmy.service"
echo "Hyprland tip (prevents blur/anim boxes on themes with global layer blur):"
echo "  layerrule = noanim, jimmy-notch"
echo "  layerrule = noblur, jimmy-notch"
