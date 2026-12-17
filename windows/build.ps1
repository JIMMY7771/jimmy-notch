# Build a standalone JimmyNotch.exe on Windows (PowerShell)
$ErrorActionPreference = "Stop"

python -m pip install --upgrade pip
pip install -r requirements.txt pyinstaller

pyinstaller `
  --noconfirm `
  --clean `
  --windowed `
  --name "JimmyNotch" `
  --add-data "qml;qml" `
  --add-data "assets;assets" `
  --collect-data "certifi" `
  --hidden-import "PySide6.QtMultimedia" `
  --hidden-import "PySide6.QtSvg" `
  --hidden-import "backend.term_win" `
  --hidden-import "backend.win_router" `
  --hidden-import "backend.gmail_win" `
  --hidden-import "backend.adhan_win" `
  --hidden-import "backend.kbd_rgb_win" `
  --hidden-import "pycaw.pycaw" `
  --hidden-import "comtypes.stream" `
  --hidden-import "winrt.windows.media.control" `
  --hidden-import "winrt.windows.storage.streams" `
  --hidden-import "winrt.windows.devices.geolocation" `
  main.py

Write-Host "`nDone! Run: dist\JimmyNotch\JimmyNotch.exe" -ForegroundColor Green
