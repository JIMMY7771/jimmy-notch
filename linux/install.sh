#!/usr/bin/env bash
# Jimmy Notch for Arch Linux + Hyprland (Quickshell) — One-line installer
set -euo pipefail

REPO="${JIMMY_REPO:-__GITHUB_REPOSITORY__}"
DEST="$HOME/.config/quickshell/jimmy"
DATA="$HOME/.local/share/jimmy"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[1/4] Downloading Jimmy Notch..."
if [[ "$REPO" == "__GITHUB_REPOSITORY__" ]] || [[ "$REPO" != *"/"* ]]; then
  echo "Error: set JIMMY_REPO='owner/jimmy-notch' or run install.sh from GitHub." >&2
  exit 1
fi

git clone --depth=1 "https://github.com/${REPO}.git" "$TMP_DIR/repo"

echo "[2/4] Installing to $DEST..."
if [[ -d "$DEST" ]]; then
  BACKUP="${DEST}.bak.$(date +%Y%m%d_%H%M%S)"
  echo "  -> Existing config backed up to $BACKUP"
  mv "$DEST" "$BACKUP"
fi
mkdir -p "$(dirname "$DEST")" "$DATA"
cp -r "$TMP_DIR/repo/linux" "$DEST"

echo "[3/4] Installing Python dependencies..."
python3 -m pip install --user --break-system-packages -r "$DEST/requirements.txt" 2>/dev/null \
  || python3 -m pip install --user -r "$DEST/requirements.txt" \
  || echo "  -> Tip: install python-pillow and python-keyring via pacman"

echo "[4/4] Checking Quickshell..."
if command -v qs >/dev/null 2>&1; then
  echo "Done! Launch with:  qs -c jimmy"
  echo "Optional AI config: $DATA/.env (JIMMY_API_URL & JIMMY_API_KEY)"
else
  echo "Done! Install 'quickshell' (AUR: quickshell-git), then run:  qs -c jimmy"
fi
